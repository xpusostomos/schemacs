(define-library (schemacs vc add-log)
  ;; This library mirrors GNU Emacs's `lisp/vc/add-log.el' as far as
  ;; this tree needs it: the Change Log commands and the readers
  ;; `log-edit.el' builds on - `add-change-log-entry',
  ;; `find-change-log', the Change Log mode, the defun guesser and the
  ;; entry readers.
  ;;
  ;; **The parts that are not carried**, each because what it stands on
  ;; is not ported:
  ;;
  ;;  * `change-log-goto-source' and its four helpers
  ;;    (`change-log-goto-source-1'/`-internal', `change-log-next-error')
  ;;    search a diff buffer with `diff-find-source-location', from
  ;;    `diff-mode.el'. No diff mode is ported, so the Change Log menu's
  ;;    "Go To Source" is absent and `C-c C-c' is not bound.
  ;;  * `change-log-version-number-search''s `vc-working-revision' arm -
  ;;    vc.el is not ported. The regexp-list arm is ported and is what
  ;;    runs when `change-log-version-info-enabled' is set.
  ;;  * the old-style-date arm of `change-log-sortable-date-at'
  ;;    (`timezone-make-date-sortable', timezone.el is not ported): an
  ;;    entry whose date is not `YYYY-MM-DD ...' answers nil, which is
  ;;    what Emacs's `ignore-errors' answers when the call fails.
  ;;  * `change-log-next-buffer' (multi-isearch's
  ;;    `multi-isearch-next-buffer-function' has no reader here).
  ;;
  ;; `change-log-merge' and `change-log-resolve-conflict' are carried,
  ;; and `change-log-mode' installs `change-log-resolve-conflict' as the
  ;; buffer's `smerge-resolve-function' (the slot is written directly,
  ;; as the mode already does for `version-control'; smerge-mode owns
  ;; the reader).
  ;;  * `change-log-time-zone-rule''s obsolete alias (the byte-run
  ;;    alias machinery is there, but the variable is a plain one here;
  ;;    the alias would name a variable that does not exist as a
  ;;    binding, and `define-alias` is for commands).
  ;;
  ;; **Two representation departures**: the defcustoms are parameters
  ;; read by calling them (the tree's convention), and
  ;; `change-log-default-name' - which Emacs makes buffer-local with
  ;; `setq-local' - is the parameter plus a buffer-local accessor pair,
  ;; the `paragraph-start' shape. A mode that `setq-local`s a variable
  ;; this tree keeps as a bare parameter (`indent-tabs-mode',
  ;; `tab-width', `show-trailing-whitespace') gets its slot written and
  ;; the reader still sees the global value; those three are named in
  ;; DEPARTURES.md.
  ;;
  ;; **`change-log-font-lock-keywords' is registered with font-lock**,
  ;; because a keyword variable is named by symbol in `font-lock-defaults`
  ;; and a symbol has no value here.

  (import
    (scheme base)
    (only (guile) format)
    (only (srfi srfi-13) string-prefix?)
    (only (schemacs buffer)
          current-buffer set-buffer with-current-buffer buffer-file-name
          set!buffer-file-name get-buffer-create buffer-name buffer-live-p
          local-variable-p buffer-local-value
          set-buffer-local-value! kill-local-variable
          buffer-fill-column set!buffer-fill-column
          buffer-left-margin set!buffer-left-margin call-with-buffer-local
          bufferp generate-new-buffer
          *case-fold-search* default-directory)
    (only (schemacs custom) define-custom)
    (only (schemacs textmodes text-mode) text-mode)
    (only (schemacs cmds) beginning-of-line end-of-line delete-char)
    (only (schemacs editfns)
          point point-min point-max goto-char insert insert-buffer-substring
          insert-before-markers buffer-substring buffer-substring-no-properties
          delete-region user-full-name system-name forward-line bolp eobp bobp
          line-end-position line-beginning-position char-after char-before
          message buffer-size
          narrow-to-region widen save-restriction point-marker save-excursion)
    (only (schemacs search)
          re-search-forward re-search-backward search-forward looking-at
          looking-back match-beginning match-end match-string
          match-string-no-properties regexp-quote save-match-data
          string-match replace-match)
    (only (schemacs fileio)
          file-exists-p file-directory-p file-name-as-directory
          file-name-directory file-name-nondirectory expand-file-name)
    (only (schemacs files)
          find-file-noselect locate-dominating-file file-chase-links
          file-relative-name file-truename file-name-sans-versions
          backup-file-name-p read-file-name abbreviate-file-name
          get-file-buffer find-file kill-buffer)
    (only (schemacs frame) window-buffer window-dedicated-p selected-window)
    (only (schemacs window)
          switch-to-buffer switch-to-buffer-other-window)
    (only (schemacs marker) marker-position set-marker)
    (only (schemacs simple) hard-newline *use-hard-newlines*
          *last-command* mark set-mark)
    (only (schemacs indent)
          indent-relative-first-indent-point current-left-margin
          indent-line-to indent-rigidly indent-region)
    (only (schemacs indentc) indent-to current-column)
    (only (schemacs textmodes paragraphs) forward-paragraph
          *paragraph-start* paragraph-start set!paragraph-start)
    (only (schemacs pages) forward-page)
    (only (schemacs core derived) define-derived-mode derived-mode-p)
    (only (schemacs syntax)
          skip-syntax-backward skip-syntax-forward skip-chars-backward
          skip-chars-forward char-syntax modify-syntax-entry)
    (only (schemacs undo) undo-boundary)
    (only (schemacs minibuffer) read-string format-prompt)
    (only (schemacs textmodes fill)
          fill-column fill-forward-paragraph-function
          set!fill-forward-paragraph-function fill-indent-according-to-mode
          set!fill-indent-according-to-mode set!adaptive-fill-regexp
          *fill-nobreak-predicate*)
    (only (schemacs faces) defface)
    (only (schemacs core seq) seq-random-elt)
    (only (schemacs startup) user-mail-address)
    (only (schemacs subr) run-hooks add-hook kbd
          string-prefix-p make-syntax-table split-string)
    (only (schemacs core easymenu) easy-menu-define)
    (only (schemacs core syntax-macros) while-e)
    (only (schemacs core lisp) backward-sexp up-list)
    (only (schemacs font-lock) font-lock-register-keyword-variable!
          set!font-lock-defaults!)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs timefns) format-time-string)
    (only (schemacs keymap) make-sparse-keymap define-key)
    
    (only (schemacs env) getenv)
    (only (schemacs eval) funcall)
    (only (schemacs fns) concat %length string<))

  (export
   change-log-default-name set!change-log-default-name
   *change-log-mode-hook* *add-log-current-defun-function*
   add-log-current-defun-function set!add-log-current-defun-function
   *add-log-full-name* *add-log-mailing-address* *add-log-time-format*
   *add-log-keep-changes-together* *add-log-always-start-new-record*
   add-log-buffer-file-name-function *add-log-file-name-function*
   *change-log-version-info-enabled* *change-log-version-number-regexp-list*
   *change-log-directory-files*
   change-log-file-names-re change-log-start-entry-re
   change-log-unindented-file-names-re change-log-tag-re
   *change-log-font-lock-keywords*
   change-log-search-file-name change-log-read-defuns change-log-insert-entries
   change-log-find-file
   add-log-time-zone-rule add-log-iso8601-with-time-zone
   add-log-iso8601-time-string change-log-name
   add-log-edit-prev-comment add-log-edit-next-comment
   *log-edit-previous-comment-function*
   prompt-for-change-log-name change-log-version-number-search
   find-change-log add-log-file-name *add-log-dont-create-changelog-file*
   add-log--pseudo-changelog-buffer-name add-log--changelog-buffer-p
   add-log-find-changelog-buffer add-change-log-entry
   add-change-log-entry-other-window change-log-indent
   change-log-fill-parenthesized-list change-log-fill-file-list
   change-log-mode-syntax-table change-log-mode
   change-log-fill-forward-paragraph
   *add-log-current-defun-header-regexp* add-log-current-defun
   change-log-beginning-of-defun change-log-end-of-defun
   change-log-sortable-date-at change-log-resolve-conflict
   change-log-merge
   change-log-mode-map change-log-mode-menu)

  (begin

    ;;----------------------------------------------------------------
    ;; The options (`add-log.el:49-171').
    ;;----------------------------------------------------------------

    (define-custom *change-log-default-name* #f
      "Name of a change log file for \\[add-change-log-entry]."
      :type '(choice (const :tag "default" nil) string))
    ;; ^ A buffer-local variable in Emacs (`setq-local`). Here the
    ;; parameter is the default and the slot is the buffer's value.
    (define (change-log-default-name)
      (buffer-local-value (current-buffer) 'change-log-default-name
                          (*change-log-default-name*)))
    (define (set!change-log-default-name value)
      (set-buffer-local-value! (current-buffer) 'change-log-default-name value))

    (define-custom *change-log-mode-hook* '()
      "Normal hook run by `change-log-mode'."
      :type 'hook)

    (define-custom *add-log-current-defun-function* #f
      "If non-nil, function to guess name of surrounding function.
It is called by `add-log-current-defun' with no argument, and
should return the function's name as a string, or nil if point is
outside a function."
      :type '(choice (const nil) function))
    ;; Emacs makes it buffer-local in every mode (`setq-local`), so the
    ;; parameter is the default and the accessor pair carries the slot.
    (define (add-log-current-defun-function)
      (buffer-local-value (current-buffer) 'add-log-current-defun-function
                          (*add-log-current-defun-function*)))
    (define (set!add-log-current-defun-function value)
      (set-buffer-local-value! (current-buffer)
                               'add-log-current-defun-function value))

    (define-custom *add-log-full-name* #f
      "Full name of user, for inclusion in ChangeLog daily headers.
This defaults to the value returned by the function `user-full-name'."
      :type '(choice (const :tag "Default" nil) string))

    (define-custom *add-log-mailing-address* #f
      "Email addresses of user, for inclusion in ChangeLog headers.
This defaults to the value of `user-mail-address'.  In addition to
being a simple string, this value can also be a list.  All elements
will be recognized as referring to the same user; when creating a new
ChangeLog entry, one element will be chosen at random."
      :type '(choice (const :tag "Default" nil)
                     (string :tag "String")
                     (repeat :tag "List of Strings" string)))

    ;;----------------------------------------------------------------
    ;; Time (`add-log.el:593-613').
    ;;----------------------------------------------------------------

    (define add-log-time-zone-rule #f)
    (define add-log-iso8601-with-time-zone #f)

    (define (add-log-iso8601-time-string . args)
      ;; GNU Emacs's `add-log-iso8601-time-string' (`add-log.el:606').
      (let ((time (if (pair? args) (car args) #f))
            (zone (if (and (pair? args) (pair? (cdr args))) (cadr args) #f)))
        (format-time-string
         (if add-log-iso8601-with-time-zone "%Y-%m-%d %:::z" "%Y-%m-%d")
         time zone)))


    (define-custom *add-log-time-format* add-log-iso8601-time-string
      "Function that defines the time format.
For example, `add-log-iso8601-time-string', which gives the
date in international ISO 8601 format,
and `current-time-string' are two valid values."
      :type '(radio (const :tag "International ISO 8601 format"
                           add-log-iso8601-time-string)
                    (function :tag "Other")))
    ;; ^ The STANDARD is evaluated when the declaration runs, so the
    ;; function must be bound first - hence the `add-log-iso8601-time-
    ;; string' definition above this option. It is put there by a
    ;; forward `define` in the file's order below; the reader is a
    ;; procedure either way.

    (define-custom *add-log-keep-changes-together* #f
      "If non-nil, normally keep day's log entries for one file together."
      :type 'boolean)

    (define-custom *add-log-always-start-new-record* #f
      "If non-nil, `add-change-log-entry' will always start a new record."
      :type 'boolean)

    (define add-log-buffer-file-name-function buffer-file-name)
    ;; ^ GNU Emacs's `add-log-buffer-file-name-function' (`add-log.el:135'),
    ;; a plain defvar holding a function. Here the function is the
    ;; procedure itself.

    (define-custom *add-log-file-name-function* #f
      "If non-nil, function to call to identify the filename for a ChangeLog entry."
      :type '(choice (const nil) function))

    (define-custom *change-log-version-info-enabled* #f
      "If non-nil, enable recording version numbers with the changes."
      :type 'boolean)

    (define-custom *change-log-version-number-regexp-list*
        (let ((re "\\([0-9]+\\.[0-9.]+\\)"))
          (list
           ;;  (defconst ad-version "2.15"
           (string-append "^(def[^ \t\n]+[ \t]+[^ \t\n][ \t]\"" re)
           ;; Revision: pcl-cvs.el,v 1.72 1999/09/05 20:21:54 monnier Exp
           (string-append "^;+ *Revision: +[^ \t\n]+[ \t]+" re)))
      "List of regexps to search for version number.
The version number must be in group 1."
      :type '(repeat regexp))

    (define-custom *change-log-directory-files* '(".bzr" ".git" ".hg" ".svn")
      "List of files that cause `find-change-log' to stop in containing directory."
      :type '(repeat file))

    ;;----------------------------------------------------------------
    ;; The faces (`add-log.el:173-212').
    ;;----------------------------------------------------------------

    (defface 'change-log-date
      '((t (:inherit font-lock-string-face)))
      "Face used to highlight dates in date lines." ':version "21.1")
    (defface 'change-log-name
      '((t (:inherit font-lock-constant-face)))
      "Face for highlighting author names." ':version "21.1")
    (defface 'change-log-email
      '((t (:inherit font-lock-variable-name-face)))
      "Face for highlighting author email addresses." ':version "21.1")
    (defface 'change-log-file
      '((t (:inherit font-lock-function-name-face)))
      "Face for highlighting file names." ':version "21.1")
    (defface 'change-log-list
      '((t (:inherit font-lock-keyword-face)))
      "Face for highlighting parenthesized lists of functions or variables."
      ':version "21.1")
    (defface 'change-log-conditionals
      '((t (:inherit font-lock-variable-name-face)))
      "Face for highlighting conditionals of the form `[...]'." ':version "21.1")
    (defface 'change-log-function
      '((t (:inherit font-lock-variable-name-face)))
      "Face for highlighting items of the form `<....>'." ':version "21.1")
    (defface 'change-log-acknowledgment
      '((t (:inherit font-lock-comment-face)))
      "Face for highlighting acknowledgments." ':version "21.1")

    ;;----------------------------------------------------------------
    ;; The regexps and the font-lock data (`add-log.el:213-261').
    ;;----------------------------------------------------------------

    (define change-log-file-names-re
      "^\\( +\\|\t\\)\\* \\([^ ,:([\n]+\\)")
    (define change-log-start-entry-re "^\\sw.........[0-9:+ ]*")

    (define *change-log-font-lock-keywords*
      ;; The C's `change-log-font-lock-keywords' - including the nested
      ;; anchored forms, which font-lock's compiler reads.
      `((,(concat "^[0-9-]+ +\\|^ \\{11,\\}\\|^\t \\{3,\\}\\|"
                  "^\\(Sun\\|Mon\\|Tue\\|Wed\\|Thu\\|Fri\\|Sat\\) "
                  "[A-Z][a-z][a-z] [0-9:+ ]+")
         (0 'change-log-date)
         ;; Name and e-mail; some people put e-mail in parens, not angles.
         ("\\([^<(]+?\\)[ \t]*[(<]\\([A-Za-z0-9_.+-]+@[A-Za-z0-9_.-]+\\)[>)]"
          nil nil
          (1 'change-log-name)
          (2 'change-log-email)))
        ;;
        ;; File names.
        (,change-log-file-names-re
         (2 'change-log-file)
         ;; Possibly further names in a list:
         ("\\=, \\([^ ,:([\n]+\\)" nil nil (1 'change-log-file))
         ;; Possibly a parenthesized list of names:
         ("\\= (\\([^(),\n]+\\|(\\(setf\\|SETF\\) [^() ,\n]+)\\)"
          nil nil (1 'change-log-list))
         ("\\=, *\\([^(),\n]+\\|(\\(setf\\|SETF\\) [^() ,\n]+)\\)"
          nil nil (1 'change-log-list)))
        ;;
        ;; Function or variable names.
        ("^\\( +\\|\t\\)(\\([^(),\n]+\\|(\\(setf\\|SETF\\) [^() ,\n]+)\\)"
         (2 'change-log-list)
         ("\\=, *\\([^(),\n]+\\|(\\(setf\\|SETF\\) [^() ,\n]+)\\)" nil nil
          (1 'change-log-list)))
        ;;
        ;; Conditionals.
        ("\\[!?\\([^]\n]+\\)\\]\\(:\\| (\\)" (1 'change-log-conditionals))
        ;;
        ;; Function of change.
        ("<\\([^>\n]+\\)>\\(:\\| (\\)" (1 'change-log-function))
        ;;
        ;; Acknowledgments.
        ("\\(^\\( +\\|\t\\)\\|  \\)\\(Thanks to\\|Patch\\(es\\)? by\\|Report\\(ed by\\| from\\)\\|Suggest\\(ed by\\|ion from\\)\\)"
         3 'change-log-acknowledgment)))
    (font-lock-register-keyword-variable!
     'change-log-font-lock-keywords *change-log-font-lock-keywords*)

    ;;----------------------------------------------------------------
    ;; Reading entries (`add-log.el:263-330').
    ;;----------------------------------------------------------------

    (define (change-log-search-file-name where)
      ;; GNU Emacs's `change-log-search-file-name' (`add-log.el:263').
      (save-excursion
        (goto-char where)
        (beginning-of-line 1)
        (if (looking-at change-log-start-entry-re)
            (begin
              (re-search-forward change-log-file-names-re #f #t)
              (match-string-no-properties 2))
            (if (looking-at change-log-file-names-re)
                (match-string-no-properties 2)
                (if (re-search-backward
                     (string-append "\\(" change-log-start-entry-re
                                    "\\)\\|\\("
                                    change-log-file-names-re "\\)")
                     #f #t)
                    (if (match-beginning 1)
                        (begin
                          (re-search-forward change-log-file-names-re #f #t)
                          (match-string-no-properties 2))
                        (match-string-no-properties 4))
                    (begin
                      (re-search-forward change-log-file-names-re #f #t)
                      (match-string-no-properties 2)))))))

    (define change-log-unindented-file-names-re "^[*] \\([^ ,:([\n]+\\)")

    (define change-log-tag-re
      "(\\(\\(?:\\sw\\|\\s_\\)+\\(?:[, \t]+\\(?:\\sw\\|\\s_\\)+\\)*\\))")

    (define (change-log-read-defuns . end-arg)
      ;; GNU Emacs's `change-log-read-defuns' (`add-log.el:306'): "Read
      ;; ChangeLog formatted function names at point until END. Move
      ;; point to the end of names read and return the function names as
      ;; a list of strings."
      ;;
      ;; The C's `cl-loop` is a named `let`; `skip-chars-forward`'s 0 is
      ;; true in Scheme as in Elisp, so the first conjunct never stops
      ;; the loop and the two that follow do.
      ;;--------------------------------------------------------------
      (let ((end (if (pair? end-arg) (car end-arg) #f)))
        (let loop ((acc '()))
          (if (and (begin (skip-chars-forward ":\n[:blank:]" end) #t)
                   (or (not end) (< (point) end))
                   (looking-at change-log-tag-re))
              (let ((names (save-match-data
                             (goto-char (match-end 0))
                             (split-string (match-string-no-properties 1)
                                           ",[[:blank:]]*" #t))))
                (loop (append acc names)))
              (begin
                (skip-chars-backward "\n[:blank:]")
                acc)))))

    (define (change-log-insert-entries changelogs)
      ;; GNU Emacs's `change-log-insert-entries' (`add-log.el:318'):
      ;; "Format and insert CHANGELOGS into current buffer."
      ;;--------------------------------------------------------------
      (for-each
       (lambda (entry)
         (let ((file (car entry))
               (defuns (cdr entry)))
           (insert "* " file)
           (if (not defuns)
               (insert ":\n")
               (begin
                 (insert " ")
                 (for-each
                  (lambda (def)
                    (insert "(" def "):\n"))
                  defuns)))))
       changelogs))

    (define-command (change-log-find-file)
      ;; GNU Emacs's `change-log-find-file' (`add-log.el:331').
      (interactive "")
      (let ((file (change-log-search-file-name (point))))
        (if (and file (file-exists-p file))
            (find-file file)
            (message "No such file or directory: ~a" file))))

    (define (change-log-name)
      ;; GNU Emacs's `change-log-name' (`add-log.el:610').
      (or (change-log-default-name)
          "ChangeLog"))

    (define *log-edit-previous-comment-function* (make-parameter #f))
    ;; ^ The seam `add-log-edit-prev-comment` uses to reach
    ;; `log-edit-previous-comment`, which is log-edit.el's (its Emacs
    ;; body tests `fboundp`; here the function is in a library *above*
    ;; this one, so it installs itself at load).

    (define-command (add-log-edit-prev-comment arg)
      ;; GNU Emacs's `add-log-edit-prev-comment' (`add-log.el:615').
      (interactive "*p")
      (save-restriction
        (narrow-to-region (point)
                          (if (memq (*last-command*) '(add-log-edit-prev-comment
                                                       add-log-edit-next-comment))
                              (mark) (point)))
        (when (*log-edit-previous-comment-function*)
          ((*log-edit-previous-comment-function*) arg)
          (indent-region (point-min) (point-max))
          (goto-char (point-min))
          (unless (save-restriction (widen) (bolp))
            (delete-region (point) (begin (skip-chars-forward " \t\n") (point))))
          (set-mark (point-min))
          (goto-char (point-max))
          (delete-region (point) (begin (skip-chars-backward " \t\n") (point))))))

    (define-command (add-log-edit-next-comment arg)
      ;; GNU Emacs's `add-log-edit-next-comment' (`add-log.el:634').
      (interactive "*p")
      (add-log-edit-prev-comment (- arg)))

    ;;----------------------------------------------------------------
    ;; Finding the ChangeLog and naming the entry
    ;; (`add-log.el:641-818').
    ;;----------------------------------------------------------------

    (define-command (prompt-for-change-log-name)
      ;; GNU Emacs's `prompt-for-change-log-name' (`add-log.el:641').
      (interactive "")
      (let* ((default (change-log-name))
             (name (expand-file-name
                    (read-file-name (format-prompt "Log file" default)
                                    #f default))))
        (if (string=? (file-name-nondirectory name) "")
            (expand-file-name (file-name-nondirectory default) name)
            (if (file-directory-p name)
                (expand-file-name (file-name-nondirectory default)
                                  (file-name-as-directory name))
                name))))

    (define (change-log-version-number-search)
      ;; GNU Emacs's `change-log-version-number-search'
      ;; (`add-log.el:658'). The `vc-working-revision` arm is a named
      ;; gap (vc.el is not ported).
      (let* ((size (buffer-size))
             (limit (if (> size (* 100 80)) (+ (point) (quotient size 10)))))
        (save-restriction
          (widen)
          (let ((regexps (*change-log-version-number-regexp-list*))
                (version #f))
            (let loop ()
              (when (pair? regexps)
                (save-excursion
                  (goto-char (point-min))
                  (when (re-search-forward (car regexps) limit #t)
                    (set! version (match-string 1))
                    (set! regexps '())))
                (set! regexps (cdr regexps))
                (loop)))
            version))))

    (define (find-change-log . args)
      ;; GNU Emacs's `find-change-log' (`add-log.el:688'): "Find a
      ;; change log file for \\[add-change-log-entry] and return the
      ;; name." The C's diff-mode arm is a named gap: no diff mode is
      ;; ported, so the current buffer is used.
      ;;--------------------------------------------------------------
      (let ((file-name (if (pair? args) (car args) #f))
            (buffer-file (if (and (pair? args) (pair? (cdr args))) (cadr args) #f)))
        (with-current-buffer (current-buffer)
          (or file-name
              (begin
                (set! file-name (and (change-log-default-name)
                                     (file-name-directory (change-log-default-name))
                                     (change-log-default-name)))
                #f)
              (begin
                ;; Chase links in the source file and use the change log
                ;; in the dir where it points.
                (set! file-name (or (and (or buffer-file (buffer-file-name))
                                         (file-name-directory
                                          (file-chase-links
                                           (or buffer-file (buffer-file-name)))))
                                    (default-directory)))
                (if (file-directory-p file-name)
                    (set! file-name (expand-file-name (change-log-name) file-name)))
                ;; Chase links before visiting the file.
                (set! file-name (file-chase-links file-name))
                (set! file-name (expand-file-name file-name))
                (let* ((cbase (file-name-nondirectory (change-log-name)))
                       (root
                        (locate-dominating-file
                         file-name
                         (lambda (dir)
                           (or
                            (let ((clog (expand-file-name cbase dir)))
                              (or (get-file-buffer clog) (file-exists-p clog)))
                            ;; Stop at VCS root?
                            (and (*change-log-directory-files*)
                                 (let ((files (*change-log-directory-files*))
                                       (found #f))
                                   (let loop ()
                                     (when (and (pair? files) (not found))
                                       (set! found
                                             (file-exists-p
                                              (expand-file-name (car files) dir)))
                                       (if (not found)
                                           (begin
                                             (set! files (cdr files))
                                             (loop)))))
                                   found)))))))
                  (if root (set! file-name (expand-file-name cbase root))))
            ;; Make a local variable in this buffer so we needn't search again.
            (set!change-log-default-name file-name))
          file-name))))

    (define (add-log-file-name buffer-file log-file)
      ;; GNU Emacs's `add-log-file-name' (`add-log.el:760').
      (unless (or (not buffer-file) (string=? buffer-file log-file))
        (if (*add-log-file-name-function*)
            ((*add-log-file-name-function*) buffer-file)
            (begin
              (set! buffer-file
                    (let* ((dir (file-name-directory log-file))
                           (rel (file-relative-name buffer-file dir)))
                      (if (not (string-prefix-p "../" rel))
                          rel
                          (let ((new (file-relative-name (file-truename buffer-file)
                                                         (file-truename dir))))
                            (if (< (string-length new) (string-length rel))
                                new rel)))))
              ;; If we have a backup file, it's presumably because we're
              ;; comparing old and new versions (e.g. for deleted
              ;; functions) and we'll want to use the original name.
              (if (backup-file-name-p buffer-file)
                  (file-name-sans-versions buffer-file)
                  buffer-file)))))

    (define-custom *add-log-dont-create-changelog-file* #t
      "If non-nil, don't create ChangeLog files for log entries.
If a ChangeLog file does not already exist, a non-nil value
means to put log entries in a suitably named buffer."
      :type 'boolean
      :version "27.1")

    (define (add-log--pseudo-changelog-buffer-name changelog-file-name)
      ;; GNU Emacs's `add-log--pseudo-changelog-buffer-name'
      ;; (`add-log.el:793').
      (format #f "*changes to ~a*"
              (abbreviate-file-name
               (file-name-directory changelog-file-name))))

    (define (add-log--changelog-buffer-p changelog-file-name buffer)
      ;; GNU Emacs's `add-log--changelog-buffer-p' (`add-log.el:801').
      (with-current-buffer buffer
        (if (buffer-file-name)
            (string=? (buffer-file-name) changelog-file-name)
            (string=? (add-log--pseudo-changelog-buffer-name changelog-file-name)
                      (buffer-name)))))

    (define (add-log-find-changelog-buffer changelog-file-name)
      ;; GNU Emacs's `add-log-find-changelog-buffer' (`add-log.el:809').
      (if (or (file-exists-p changelog-file-name)
              (not *add-log-dont-create-changelog-file*))
          (find-file-noselect changelog-file-name)
          (get-buffer-create
           (add-log--pseudo-changelog-buffer-name changelog-file-name))))

    ;;----------------------------------------------------------------
    ;; The entry command (`add-log.el:819-1033').
    ;;----------------------------------------------------------------

    (define-command (add-change-log-entry whoami changelog-file-name
                                          other-window new-entry
                                          put-new-entry-on-new-line)
      ;; GNU Emacs's `add-change-log-entry' (`add-log.el:819').
      ;; `use-hard-newlines` and `hard-newline` are simple.el's.
      (interactive
       (list (current-prefix-arg) (prompt-for-change-log-name) #f #f #f))
      (let* ((defun (add-log-current-defun))
             (version (and (*change-log-version-info-enabled*)
                           (change-log-version-number-search)))
             (buf-file-name (funcall add-log-buffer-file-name-function))
             (buffer-file (if buf-file-name (expand-file-name buf-file-name) #f))
             (changelog-file-name (expand-file-name
                                   (find-change-log changelog-file-name buffer-file)))
             (item (add-log-file-name buffer-file changelog-file-name)))
        ;; don't add entries from the ChangeLog file/buffer to itself.
        (unless (string=? changelog-file-name (buffer-file-name))
          (cond
           ((add-log--changelog-buffer-p changelog-file-name
                                          (window-buffer (selected-window)))
            (set-buffer (window-buffer (selected-window))))
           ((or other-window (window-dedicated-p (selected-window)))
            (switch-to-buffer-other-window
             (add-log-find-changelog-buffer changelog-file-name)))
           (else
            (switch-to-buffer
             (add-log-find-changelog-buffer changelog-file-name)))))
        (or (derived-mode-p 'change-log-mode)
            (change-log-mode))
        (undo-boundary)
        (goto-char (point-min))
        (let ((full-name (or (*add-log-full-name*) (user-full-name)))
              (mailing-address (or (*add-log-mailing-address*) (user-mail-address))))
          (when whoami
            (set! full-name (read-string "Full name: " full-name))
            (set! mailing-address
                  (read-string "Mailing address: " mailing-address)))
          ;; If file starts with a copyright and permission notice, skip them.
          ;; Assume they end at first blank line.
          (when (looking-at "Copyright")
            (search-forward "\n\n")
            (skip-chars-forward "\n"))
          ;; Advance into first entry if it is usable; else make new one.
          (let ((new-entries
                 (map (lambda (addr)
                        (string-append
                         (funcall (*add-log-time-format*)
                                  #f add-log-time-zone-rule)
                         "  " full-name
                         "  <" addr ">"))
                      (if (pair? mailing-address)
                          mailing-address
                          (list mailing-address)))))
            (if (and (not (*add-log-always-start-new-record*))
                     (let ((hit #f))
                       (for-each
                        (lambda (entry)
                          (and (looking-at (regexp-quote entry))
                               ;; Reject multiple author entries.  (Bug#8645)
                               (save-excursion
                                 (forward-line 1)
                                 (not (looking-at "[ \t]+.*<.*$")))
                               (set! hit #t)))
                        new-entries)
                       hit))
                (forward-line 1)
                (begin
                  (if (pair? new-entries)
                      (insert (seq-random-elt new-entries)))
                  (if (*use-hard-newlines*) (insert hard-newline) (insert "\n"))
                  (if (*use-hard-newlines*) (insert hard-newline) (insert "\n"))
                  (forward-line -1)))))
        ;; Determine where we should stop searching for a usable
        ;; item to add to, within this entry.
        (let ((bound
               (save-excursion
                 (if (looking-at "\n*[^\n* \t]")
                     (skip-chars-forward "\n")
                     (if (*add-log-keep-changes-together*)
                         (forward-page)      ; page delimits entries for date
                         (forward-paragraph))) ; paragraph delimits entries for file
                 (point))))
          ;; Now insert the new line for this item.
          (cond ((re-search-forward "^\\s *\\* *$" bound #t)
                 ;; Put this file name into the existing empty item.
                 (if item (insert item)))
                ((and (not new-entry)
                      (let ((case-fold-search #f))
                        (parameterize ((*case-fold-search* #f))
                          (re-search-forward
                           (string-append (regexp-quote (string-append "* " item))
                                          ;; Don't accept `foo.bar' when
                                          ;; looking for `foo':
                                          "\\(\\s \\|[(),:]\\)")
                           bound #t))))
                 ;; Add to the existing item for the same file.
                 (if (re-search-forward "^\\s *$\\|^\\s \\*" #f #t)
                     (goto-char (match-beginning 0))
                     (begin
                       (goto-char (point-max))
                       (insert "\n")))
                 ;; Delete excess empty lines; make just 2.
                 (let loop ()
                   (when (and (not (eobp)) (looking-at "^\\s *$"))
                     (delete-region (point) (line-beginning-position 2))
                     (loop)))
                 (if (*use-hard-newlines*) (insert hard-newline) (insert "\n"))
                 (if (*use-hard-newlines*) (insert hard-newline) (insert "\n"))
                 (forward-line -2)
                 (indent-relative-first-indent-point))
                (else
                 ;; Make a new item.
                 (let loop ()
                   (when (looking-at "\\sW")
                     (forward-line 1)
                     (loop)))
                 (let loop ()
                   (when (and (not (eobp)) (looking-at "^\\s *$"))
                     (delete-region (point) (line-beginning-position 2))
                     (loop)))
                 (if (*use-hard-newlines*) (insert hard-newline) (insert "\n"))
                 (if (*use-hard-newlines*) (insert hard-newline) (insert "\n"))
                 (if (*use-hard-newlines*) (insert hard-newline) (insert "\n"))
                 (forward-line -2)
                 (indent-to (buffer-left-margin (current-buffer)))
                 (insert "* ")
                 (if item (insert item)))))
        ;; Now insert the function name, if we have one.
        ;; Point is at the item for this file,
        ;; either at the end of the line or at the first blank line.
        (if (not defun)
            ;; No function name, so put in a colon unless we have just a star.
            (unless (save-excursion
                      (beginning-of-line 1)
                      (looking-at "\\s *\\(\\* *\\)?$"))
              (insert ": ")
              (if version (insert version " ")))
            ;; Make it easy to get rid of the function name.
            (begin
              (undo-boundary)
              (unless (save-excursion
                        (beginning-of-line 1)
                        (looking-at "\\s *$"))
                (insert " "))
              ;; See if the prev function name has a message yet or not.
              ;; If not, merge the two items.
              (let ((pos (point-marker)))
                (skip-syntax-backward " ")
                (skip-chars-backward "):")
                (if (and (not put-new-entry-on-new-line)
                         (looking-at "):")
                         (let ((pos (save-excursion (backward-sexp 1) (point))))
                           (when (string=? (buffer-substring pos (point)) defun)
                             (delete-region pos (point)))
                           (> (fill-column) (+ (current-column) (string-length defun) 4))))
                    (begin
                      (skip-chars-backward ", ")
                      (delete-region (point) pos)
                      (unless (memv (char-before) (list #\( )) (insert ", ")))
                    (begin
                      (when (and (not put-new-entry-on-new-line) (looking-at "):"))
                        (delete-region (+ 1 (point)) (line-end-position)))
                      (goto-char pos)
                      (insert "(")))
                (set-marker pos #f))
              (insert defun "): ")
              (if version (insert version " "))))))

    (define-command (add-change-log-entry-other-window whoami file-name)
      ;; GNU Emacs's `add-change-log-entry-other-window'
      ;; (`add-log.el:1022').
      (interactive
       (if (current-prefix-arg)
           (list (current-prefix-arg) (prompt-for-change-log-name))
           '(#f #f)))
      (add-change-log-entry whoami file-name #t #f #f))

    ;;----------------------------------------------------------------
    ;; Indentation (`add-log.el:1035-1104').
    ;;----------------------------------------------------------------

    (define change-log-indent-text 0)

    (define (change-log-fill-parenthesized-list)
      ;; GNU Emacs's `change-log-fill-parenthesized-list'
      ;; (`add-log.el:1037').
      (save-excursion
        (end-of-line 0)
        (skip-chars-backward " \t")
        (when (and (char=? (char-before) #\,)
                   (> (point) (+ 1 (point-min))))
          (guard (e (#t #f))
            (when (save-excursion
                    (and (begin
                           (up-list -1)
                           (char=? (char-after) #\()
                           (skip-chars-backward " \t"))
                         (or (bolp)
                             ;; Skip everything but a whitespace or asterisk.
                             (and (not (zero? (skip-chars-backward "^ \t\n*")))
                                  (skip-chars-backward " \t")
                                  ;; We want one asterisk here.
                                  (= (skip-chars-backward "*") -1)
                                  (skip-chars-backward " \t")
                                  (bolp)))))
              ;; Delete the comma.
              (delete-char -1)
              ;; Close list on previous line.
              (insert ")")
              (skip-chars-forward " \t\n")
              ;; Start list on new line.
              (insert-before-markers "("))))))

    (define (change-log-fill-file-list)
      ;; GNU Emacs's `change-log-fill-file-list' (`add-log.el:1074').
      (save-excursion
        (unless (bobp)
          (forward-line -1)
          (when (looking-at change-log-file-names-re)
            (goto-char (match-end 0))
            (let loop ()
              (when (looking-at "\\=, \\([^ ,:([\n]+\\)")
                (goto-char (match-end 0))
                (loop)))
            (when (looking-at ", *\n")
              (replace-match ":\n *" #t #t))))))

    (define (change-log-indent)
      ;; GNU Emacs's `change-log-indent' (`add-log.el:1085').
      (change-log-fill-parenthesized-list)
      (change-log-fill-file-list)
      (let* ((indent
              (save-excursion
                (beginning-of-line)
                (skip-chars-forward " \t")
                (cond
                 ((and (looking-at "\\(.*\\)  [^ \n].*[^ \n]  <.*>\\(?: +(.*)\\)? *$")
                       ;; Matching the output of add-log-time-format is difficult,
                       ;; but I'll get it has at least two adjacent digits.
                       (string-match "[[:digit:]][[:digit:]]" (match-string 1)))
                  0)
                 ((looking-at "[^*(]")
                  (+ (current-left-margin) change-log-indent-text))
                 (else (current-left-margin)))))
             (pos (save-excursion (indent-line-to indent) (point))))
        (if (> pos (point)) (goto-char pos))))

    (define change-log-mode-syntax-table
      (let ((table (make-syntax-table)))
        (modify-syntax-entry #\` "'   " table)
        (modify-syntax-entry #\' "'   " table)
        table))

    ;;----------------------------------------------------------------
    ;; The mode map and menu (`add-log.el:571-590').
    ;;----------------------------------------------------------------

    (define change-log-mode-map
      (let ((map (make-sparse-keymap)))
        (define-key map (kbd "C-c C-p") add-log-edit-prev-comment)
        (define-key map (kbd "C-c C-n") add-log-edit-next-comment)
        (define-key map (kbd "C-c C-f") change-log-find-file)
        map))

    (easy-menu-define change-log-mode-menu change-log-mode-map
      "Menu for Change Log major mode."
      '("ChangeLog"
        #("Previous Log-Edit Comment" add-log-edit-prev-comment
         :help "Cycle backward through Log-Edit mode comment history")
        #("Next Log-Edit Comment" add-log-edit-next-comment
         :help "Cycle forward through Log-Edit mode comment history")
        "---"
        #("Find File" change-log-find-file
         :help "Visit the file for the change under point")))

    (define-derived-mode (change-log-mode text-mode "Change Log"
                                          change-log-mode-map
                                          *change-log-mode-hook*)
      "Major mode for editing change logs; like Indented Text mode.
Prevents numeric backups and sets `left-margin' to 8 and `fill-column' to 74.
New log entries are usually made with \\[add-change-log-entry] or \\[add-change-log-entry-other-window].
Each entry behaves as a paragraph, and the entries for one day as a page.
Runs `change-log-mode-hook'.

\\{change-log-mode-map}"
      (set!buffer-left-margin (current-buffer) 8)
      (set!buffer-fill-column (current-buffer) 74)
      ;; `indent-tabs-mode`, `tab-width` and `show-trailing-whitespace`
      ;; are parameters here with no buffer-local reader yet; the slots
      ;; are written, and the departure is named in the header.
      (set-buffer-local-value! (current-buffer) 'indent-tabs-mode #t)
      (set-buffer-local-value! (current-buffer) 'tab-width 8)
      (set-buffer-local-value! (current-buffer) 'show-trailing-whitespace #t)
      (set!fill-forward-paragraph-function change-log-fill-forward-paragraph)
      (set-buffer-local-value! (current-buffer) 'comment-start #f)
      ;; Make sure we call `change-log-indent' when filling.
      (set!fill-indent-according-to-mode #t)
      ;; Avoid that filling leaves behind a single "*" on a line.
      (add-hook *fill-nobreak-predicate*
                (lambda ()
                  (looking-back "^\\s *\\*\\s *" (line-beginning-position)))
                #f #t)
      (set-buffer-local-value! (current-buffer) 'indent-line-function
                               change-log-indent)
      (set-buffer-local-value! (current-buffer) 'tab-always-indent #f)
      (set-buffer-local-value! (current-buffer) 'copyright-at-end-flag #t)
      ;; We really do want "^" in paragraph-start below: it is only the
      ;; lines that begin at column 0 (despite the left-margin of 8) that
      ;; we are looking for.  Adding `* ' allows eliding the blank line
      ;; between entries for different files.
      (set!paragraph-start "\\s *$\\|\f\\|^\\<")
      (set-buffer-local-value! (current-buffer) 'paragraph-separate
                               (paragraph-start))
      ;; Match null string on the date-line so that the date-line
      ;; is grouped with what follows.
      (set-buffer-local-value! (current-buffer) 'page-delimiter "^\\<\\|^\f")
      ;; `version-control 'never` and `smerge-resolve-function` are
      ;; written to the buffer's slots; the latter is read by
      ;; smerge-mode's resolver (a buffer-local accessor pair there).
      (set-buffer-local-value! (current-buffer) 'version-control 'never)
      (set-buffer-local-value! (current-buffer) 'smerge-resolve-function
                               change-log-resolve-conflict)
      (set!adaptive-fill-regexp "\\s *")
      (set!font-lock-defaults!
       (list 'change-log-font-lock-keywords #t #f #f 'backward-paragraph))
      (set-buffer-local-value! (current-buffer)
                               'multi-isearch-next-buffer-function #f)
      (set-buffer-local-value! (current-buffer) 'beginning-of-defun-function
                               change-log-beginning-of-defun)
      (set-buffer-local-value! (current-buffer) 'end-of-defun-function
                               change-log-end-of-defun)
      ;; next-error function glue
      ;; `next-error-function` would be `change-log-next-error`, which
      ;; needs the unported diff-mode arm of `change-log-goto-source`;
      ;; it is not set (the header's named gap).
      )

    (define (change-log-fill-forward-paragraph n)
      ;; GNU Emacs's `change-log-fill-forward-paragraph'
      ;; (`add-log.el:1202').
      (let (;; Add lines starting with whitespace followed by a left paren or an
            ;; asterisk.
            (paragraph-start (string-append (paragraph-start)
                                            "\\|\\s *\\(?:\\s(\\|\\*\\)")))
        (call-with-buffer-local
         'paragraph-start paragraph-start
         (lambda () (forward-paragraph n)))))

    ;;----------------------------------------------------------------
    ;; The defun guesser (`add-log.el:1209-1248').
    ;;----------------------------------------------------------------

    (define-custom *add-log-current-defun-header-regexp*
        "^\\([[:upper:]][[:upper:]_ ]*[[:upper:]_]\\|[-_[:alnum:]]*[[:alpha:]][-_[:alnum:]]*\\)[ \t]*[:=]"
      "Heuristic regexp used by `add-log-current-defun' for unknown major modes."
      :type 'regexp)

    (define (add-log-current-defun)
      ;; GNU Emacs's `add-log-current-defun' (`add-log.el:1220').
      (guard (e (#t #f))
        (save-excursion
          (if (add-log-current-defun-function)
              ((add-log-current-defun-function))
              ;; If all else fails, try heuristics
              (let ((case-fold-search #f)
                    (result #f))
                (parameterize ((*case-fold-search* #f))
                  (end-of-line)
                  (if (re-search-backward (*add-log-current-defun-header-regexp*)
                                          (- (point) 10000) #t)
                      (begin
                        (set! result (or (match-string-no-properties 1)
                                         (match-string-no-properties 0)))
                        ;; Strip whitespace away
                        (when (string-match "\\([^ \t\n\r\f].*[^ \t\n\r\f]\\)"
                                            result)
                          (set! result (match-string-no-properties 1 result)))
                        result)
                      ;; Emacs's `when` answers nil here; Scheme's answers
                      ;; the unspecified value, which `which-function`
                      ;; would take as a name.
                      #f)))))))

    (define (change-log-beginning-of-defun)
      ;; GNU Emacs's `change-log-beginning-of-defun' (`add-log.el:1370').
      (re-search-backward change-log-start-entry-re #f 'move))

    (define (change-log-end-of-defun)
      ;; GNU Emacs's `change-log-end-of-defun' (`add-log.el:1373').
      (unless (save-excursion (re-search-backward change-log-start-entry-re #f #t))
        (re-search-forward change-log-start-entry-re #f #t))
      (forward-line 1)
      (when (looking-at change-log-start-entry-re)
        (goto-char (match-end 0))
        (forward-line 1))
      (when (re-search-forward change-log-start-entry-re #f 'move)
        (goto-char (match-beginning 0))
        (forward-line -1)))

    
    ;;----------------------------------------------------------------
    ;; Merging ChangeLog entries (`add-log.el:1282'-`:1365')
    ;;----------------------------------------------------------------

    (define (change-log-sortable-date-at)
      "Return date of log entry in a consistent form for sorting.
Point is assumed to be at the start of the entry."
      (if (looking-at change-log-start-entry-re)
          (let ((date (match-string-no-properties 0)))
            (if date
                (if (string-match "\\(....\\)-\\(..\\)-\\(..\\)\\s-+" date)
                    (concat (match-string 1 date) (match-string 2 date)
                            (match-string 3 date))
                    ;; `(ignore-errors (timezone-make-date-sortable date))'
                    ;; - timezone.el is not ported, so an old-style date
                    ;; answers nil (a named gap; the caller then inserts
                    ;; at the start, which is what a nil date comparison
                    ;; does in Emacs too).
                    #f)
                #f))
          (error "Bad date")))

    (define (change-log-resolve-conflict)
      "Function to be used in `smerge-resolve-function'."
      (save-excursion
        (save-restriction
          (narrow-to-region (match-beginning 0) (match-end 0))
          (let ((mb1 (match-beginning 1))
                (me1 (match-end 1))
                (mb3 (match-beginning 3))
                (me3 (match-end 3))
                (tmp1 (generate-new-buffer " *changelog-resolve-1*"))
                (tmp2 (generate-new-buffer " *changelog-resolve-2*")))
            (dynamic-wind
              (lambda () #f)
              (lambda ()
                (let ((buf (current-buffer)))
                  (with-current-buffer tmp1
                    (change-log-mode)
                    (insert-buffer-substring buf mb1 me1))
                  (with-current-buffer tmp2
                    (change-log-mode)
                    (insert-buffer-substring buf mb3 me3)
                    ;; Do the merge here instead of inside `buf' so as
                    ;; to be more robust in case change-log-merge fails.
                    (change-log-merge tmp1))
                  (goto-char (point-max))
                  ;; `(delete-region (point-min) (prog1 (point)
                  ;;   (insert-buffer-substring tmp2)))'.
                  (delete-region
                   (point-min)
                   (let ((p (point)))
                     (insert-buffer-substring tmp2)
                     p))))
              (lambda ()
                (kill-buffer tmp1)
                (kill-buffer tmp2)))))))

    (define-command (change-log-merge other-log)
      "Merge the contents of change log file OTHER-LOG with this buffer.
Both must be found in Change Log mode (since the merging depends on
the appropriate motion commands).  OTHER-LOG can be either a file name
or a buffer.

Entries are inserted in chronological order.  Both the current and
old-style time formats for entries are supported."
      (interactive "*fLog file name to merge: ")
      (if (not (derived-mode-p 'change-log-mode))
          (error "Not in Change Log mode"))
      (let ((other-buf (if (bufferp other-log)
                           other-log
                           (find-file-noselect other-log)))
            (buf (current-buffer))
            (date1 #f) (start #f) (end #f))
        (save-excursion
          (goto-char (point-min))
          (set-buffer other-buf)
          (goto-char (point-min))
          (if (not (derived-mode-p 'change-log-mode))
              (error "~a not found in Change Log mode" other-log))
          ;; Loop through all the entries in OTHER-LOG.
          (while-e (not (eobp))
            (set! date1 (change-log-sortable-date-at))
            (set! start (point))
            (set! end (begin (forward-page) (point)))
            ;; Look for an entry in original buffer that isn't later.
            (with-current-buffer buf
              (while-e (and (not (eobp))
                            (string< date1 (change-log-sortable-date-at)))
                (forward-page))
              (if (not (eobp))
                  (insert-buffer-substring other-buf start end)
                  ;; At the end of the original buffer, insert a
                  ;; newline to separate entries and then the rest of
                  ;; the file being merged. Emacs's `if' takes several
                  ;; ELSE forms; Scheme's needs a `begin'.
                  (begin
                    (if (not (or (bobp)
                                 (and (char=? (char-before) #\newline)
                                      (or (<= (- (point) 1) (point-min))
                                          (char=? (char-before (- (point) 1))
                                                  #\newline)))))
                        (insert (if (*use-hard-newlines*) hard-newline "\n")))
                    ;; Move to the end of it to terminate outer loop.
                    (with-current-buffer other-buf
                      (goto-char (point-max)))
                    (insert-buffer-substring other-buf start))))))))

    ))
