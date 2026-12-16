(define-library (schemacs eshell em-cmpl)
  ;; GNU Emacs's `lisp/eshell/em-cmpl.el' in file order.
  ;;
  ;; Named departures:
  ;;   * Options are starred `define-custom' parameters; hooks keep
  ;;     Emacs's unstarred names.  Functions that options name as their
  ;;     defaults are defined before the options (the Scheme options hold
  ;;     procedures, not symbols).
  ;;   * `eshell-complete-lisp-symbol', the `(`/`$(` arm of
  ;;     `eshell-complete-parse-arguments' and `eshell--complete-commands-list`
  ;;     use a small completion helper over the command table and
  ;;     `custom-variable-names' where Emacs calls `elisp-completion-at-point'
  ;;     and the function obarray; those primitives are not ported here.
  ;;   * `eshell-cmpl-man-function' defaults to a signalling stub naming
  ;;     the unported `man' package.
  ;;   * `pcomplete-quote-arg-hook' is an obsolete hook Emacs's
  ;;     `add-hook` creates on demand; here it is a private parameter.
  ;;   * `eshell-external-command-p` substitutes the command table for
  ;;     `intern-soft`/`fboundp`.
  ;;   * `eshell-complete-parse-arguments` uses `%pos` for marker
  ;;     arithmetic and `call-with-buffer-local` for the binding of
  ;;     `eshell-parse-argument-hook`.

  (import
    (scheme base)
    (scheme char)
    (only (guile) catch throw while)
    (only (schemacs custom) define-custom defgroup custom-variable-names)
    (only (schemacs core syntax-macros) when-e unless-e cond-e dolist)
    (only (schemacs core cl-macs) cl-assert)
    (only (schemacs core cl-extra) cl-mapc)
    (only (schemacs core byte-run) define-obsolete-function-alias
          make-obsolete)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs doc) documentation-property)
    (only (schemacs symbol-props) get put)
    (only (schemacs data) symbolp)
    (only (schemacs fns)
          concat %length %substring nth nthcdr nreverse nconc mapcar
          string-equal string<)
    (only (schemacs subr)
          add-hook remq run-hook-with-args with-temp-buffer ignore)
    (only (schemacs character) char-to-string)
    (only (schemacs cmds) beginning-of-line end-of-line)
    (only (schemacs editfns)
          point point-min point-max point-marker goto-char char-after
          char-before insert insert-and-inherit delete-region propertize
          save-excursion format message buffer-substring
          buffer-substring-no-properties)
    (only (schemacs search) string-match match-beginning match-end)
    (only (schemacs syntax) char-syntax skip-chars-backward)
    (only (schemacs textprop)
          get-text-property put-text-property)
    (only (schemacs marker) markerp marker-position)
    (only (schemacs buffer)
          current-buffer default-directory buffer-local-value
          set-buffer-local-value! call-with-buffer-local hook-value)
    (only (schemacs fileio)
          file-name-nondirectory file-name-directory file-name-as-directory
          expand-file-name file-directory-p file-executable-p
          file-readable-p file-accessible-directory-p
          file-newer-than-file-p)
    (only (schemacs files) file-name-sans-extension)
    (only (schemacs minibuf) all-completions)
    (only (schemacs minibuffer)
          completion-table-dynamic completion-at-point
          completion-help-at-point *completion-at-point-functions*)
    (only (schemacs comint)
          comint-file-name-quote-list set!comint-file-name-quote-list)
    (only (schemacs keymap) defvar-keymap)
    (only (schemacs simple) *this-command*)
    (only (schemacs diredc) file-name-all-completions)
    (only (schemacs command)
          define-command call-interactively command-record-named
          *command-table*)
    (only (schemacs help) describe-prefix-bindings)
    (only (schemacs core warnings) lwarn)
    (only (schemacs pcomplete)
          pcomplete-here pcomplete-arg pcomplete-reverse
          pcomplete-expand-and-complete pcomplete-expand pcomplete-help
          pcomplete-completions-at-point pcomplete-executables
          pcomplete-dirs-or-entries pcomplete-uniquify-list
          pcomplete-command-completion-function
          set!pcomplete-command-completion-function
          pcomplete-command-name-function set!pcomplete-command-name-function
          pcomplete-default-completion-function
          set!pcomplete-default-completion-function
          pcomplete-parse-arguments-function
          set!pcomplete-parse-arguments-function
          pcomplete-file-ignore set!pcomplete-file-ignore
          pcomplete-dir-ignore set!pcomplete-dir-ignore
          pcomplete-remote-file-ignore set!pcomplete-remote-file-ignore
          pcomplete-autolist set!pcomplete-autolist
          pcomplete-recexact set!pcomplete-recexact
          pcomplete-man-function set!pcomplete-man-function
          pcomplete-compare-entry-function set!pcomplete-compare-entry-function
          pcomplete-expand-before-complete set!pcomplete-expand-before-complete
          pcomplete-cycle-completions set!pcomplete-cycle-completions
          pcomplete-cycle-cutoff-length set!pcomplete-cycle-cutoff-length
          pcomplete-restore-window-delay set!pcomplete-restore-window-delay
          pcomplete-use-paring set!pcomplete-use-paring
          *pcomplete-allow-modifications* *pcomplete-stub*)
    (only (schemacs eshell esh-util)
          eshell-under-windows-p eshell-get-path eshell-winnow-list
          eshell-stringify eshell-alias-function-names
          *eshell-handle-errors*)
    (only (schemacs eshell esh-arg)
          eshell-parse-arguments eshell-parse-argument-hook
          eshell-special-chars-outside-quoting eshell-quote-backslash)
    (only (schemacs eshell esh-ext)
          eshell-search-path *eshell-force-execution*
          *eshell-explicit-command-char*)
    (only (schemacs eshell esh-proc) *eshell-in-pipeline-p*)
    (only (schemacs eshell esh-cmd)
          eshell-find-alias-function *eshell-prefer-lisp-functions*
          eshell-foreground-command
          *eshell-allow-commands* eshell-do-eval
          eshell-commands-forbidden? eshell-commands-forbidden-kind)
    (only (schemacs eshell esh-mode)
          eshell-last-output-end eshell-mode-hook
          eshell-expand-input-functions)
    (only (schemacs eshell em-dirs) eshell-expand-multiple-dots)
    (only (schemacs eshell em-glob) eshell-parse-glob-chars)
    (only (schemacs eshell em-alias) eshell-alias-completions))

  (export
   eshell-cmpl-load-hook *eshell-show-lisp-completions*
   *eshell-show-lisp-alternatives* *eshell-no-completion-during-jobs*
   *eshell-command-completions-alist* *eshell-cmpl-file-ignore*
   *eshell-cmpl-dir-ignore* *eshell-cmpl-remote-file-ignore*
   *eshell-cmpl-ignore-case* *eshell-cmpl-autolist* *eshell-cmpl-recexact*
   *eshell-cmpl-man-function* *eshell-cmpl-compare-entry-function*
   *eshell-cmpl-expand-before-complete* *eshell-cmpl-cycle-completions*
   *eshell-cmpl-cycle-cutoff-length* *eshell-cmpl-restore-window-delay*
   *eshell-command-completion-function* *eshell-cmpl-command-name-function*
   *eshell-default-completion-function* *eshell-cmpl-use-paring*
   eshell-complete-lisp-symbol eshell-cmpl-mode-map eshell-cmpl-mode
   eshell-cmpl--custom-variable-docstring
   eshell-cmpl-initialize eshell-completion-command-name
   eshell-completion-help eshell--pcomplete-insert-tab
   eshell-complete--eval-argument-form eshell-external-command-p
   eshell-complete-parse-arguments eshell--complete-commands-list)

  (begin

    (define (%nil? x) (or (not x) (null? x)))
    (define (%non-nil? x) (and x (not (null? x)) #t))
    (define (%pos p) (if (markerp p) (marker-position p) p))

    (defgroup eshell-cmpl ()
      "This module provides a programmable completion function bound to
the TAB key, which allows for completing command names, file names,
variable names, arguments, etc."
      :tag "Argument completion"
      :group 'eshell-module)

    ;;----------------------------------------------------------------
    ;; Functions used by the options below
    ;;----------------------------------------------------------------

    (define (%eshell-cmpl-man-stub name)
      (error "the `man' package is not ported"))

    (define (eshell-completion-command-name)
      "Return the command name, possibly sans globbing."
      (let ((cmd (file-name-nondirectory (pcomplete-arg 'first))))
        (set! cmd
              (if (and (> (%length cmd) 0)
                       (char=? (string-ref cmd 0)
                               (*eshell-explicit-command-char*)))
                  (%substring cmd 1)
                  cmd))
        (if (eshell-under-windows-p)
            (file-name-sans-extension cmd)
            cmd)))

    (define (%eshell-cmpl-custom-type pcomplete-var)
      (let* ((name (symbol->string pcomplete-var))
             (starred (string->symbol (string-append "*" name "*"))))
        (or (get starred 'custom-type)
            (get pcomplete-var 'custom-type))))

    (define (eshell-cmpl--custom-variable-docstring pcomplete-var)
      "Generate the docstring of a variable derived from a pcomplete-* variable."
      (let* ((name (symbol->string pcomplete-var))
             (starred (string->symbol (string-append "*" name "*")))
             (doc (or (documentation-property
                       starred 'variable-documentation #t)
                      (documentation-property
                       pcomplete-var 'variable-documentation #t)
                      (and (eq? pcomplete-var 'completion-ignore-case)
                           "Non-nil means don't consider case significant in completion.
For file-name completion, `read-file-name-completion-ignore-case'
controls the behavior, rather than this variable.
For buffer name completion, `read-buffer-completion-ignore-case'
controls the behavior, rather than this variable.")
                      "")))
        (format "%s\n\nIts value is assigned to `%s' locally after eshell starts."
                doc name)))

    ;;----------------------------------------------------------------
    ;; User Variables
    ;;----------------------------------------------------------------

    (define-custom eshell-cmpl-load-hook '()
      "A list of functions to run when `eshell-cmpl' is loaded."
      :version "24.1"                   ; removed eshell-cmpl-initialize
      :type 'hook
      :group 'eshell-cmpl)

    (define-custom *eshell-show-lisp-completions* #f
      "If non-nil, include Lisp functions in the command completion list.
If this variable is nil, Lisp completion can still be done in command
position by using M-TAB instead of TAB."
      :type 'boolean
      :group 'eshell-cmpl)

    (define-custom *eshell-show-lisp-alternatives* #t
      "If non-nil, and no other completions found, show Lisp functions.
Setting this variable means nothing if `eshell-show-lisp-completions'
is non-nil."
      :type 'boolean
      :group 'eshell-cmpl)

    (define-custom *eshell-no-completion-during-jobs* #t
      "If non-nil, don't allow completion while a process is running."
      :type 'boolean
      :group 'eshell-cmpl)

    (define-custom *eshell-command-completions-alist*
      '(("acroread" . "\\.pdf\\'")
        ("xpdf"     . "\\.pdf\\'")
        ("gunzip"   . "\\.t?gz\\'")
        ("bunzip2"  . "\\.t?bz2\\'")
        ("unxz"     . "\\.t?xz\\'")
        ("ar"       . "\\.[ao]\\'")
        ("gcc"      . "\\.[Cc]\\([Cc]\\|[Pp][Pp]\\)?\\'")
        ("g++"      . "\\.[Cc]\\([Cc]\\|[Pp][Pp]\\)?\\'")
        ("cc"       . "\\.[Cc]\\([Cc]\\|[Pp][Pp]\\)?\\'")
        ("CC"       . "\\.[Cc]\\([Cc]\\|[Pp][Pp]\\)?\\'")
        ("acc"      . "\\.[Cc]\\([Cc]\\|[Pp][Pp]\\)?\\'")
        ("bcc"      . "\\.[Cc]\\([Cc]\\|[Pp][Pp]\\)?\\'")
        ("readelf"  . "\\(\\`[^.]*\\|\\.\\([ao]\\|so\\)\\)\\'")
        ("objdump"  . "\\(\\`[^.]*\\|\\.\\([ao]\\|so\\)\\)\\'")
        ("nm"       . "\\(\\`[^.]*\\|\\.\\([ao]\\|so\\)\\)\\'")
        ("gdb"      . "\\`\\([^.]*\\|a\\.out\\)\\'")
        ("dbx"      . "\\`\\([^.]*\\|a\\.out\\)\\'")
        ("sdb"      . "\\`\\([^.]*\\|a\\.out\\)\\'")
        ("adb"      . "\\`\\([^.]*\\|a\\.out\\)\\'"))
      "An alist that defines simple argument type correlations.
This is provided for common commands, as a simplistic alternative
to writing a completion function."
      :type '(repeat (cons string regexp))
      :group 'eshell-cmpl)

    (define-custom *eshell-cmpl-file-ignore* "~\\'"
      (eshell-cmpl--custom-variable-docstring 'pcomplete-file-ignore)
      :type (%eshell-cmpl-custom-type 'pcomplete-file-ignore)
      :group 'eshell-cmpl)

    (define-custom *eshell-cmpl-dir-ignore* "\\`\\(\\.\\.?\\|CVS\\)/\\'"
      (eshell-cmpl--custom-variable-docstring 'pcomplete-dir-ignore)
      :type (%eshell-cmpl-custom-type 'pcomplete-dir-ignore)
      :group 'eshell-cmpl)

    (define-custom *eshell-cmpl-remote-file-ignore* #f
      (eshell-cmpl--custom-variable-docstring 'pcomplete-remote-file-ignore)
      :type (%eshell-cmpl-custom-type 'pcomplete-remote-file-ignore)
      :version "30.1"
      :group 'eshell-cmpl)

    (define-custom *eshell-cmpl-ignore-case* (eshell-under-windows-p)
      (eshell-cmpl--custom-variable-docstring 'completion-ignore-case)
      :type '(choice (const :tag "Case sensitive" nil) (const :tag "Case insensitive" t))
      :group 'eshell-cmpl)

    (define-custom *eshell-cmpl-autolist* #f
      (eshell-cmpl--custom-variable-docstring 'pcomplete-autolist)
      :type (%eshell-cmpl-custom-type 'pcomplete-autolist)
      :group 'eshell-cmpl)

    (define-custom *eshell-cmpl-recexact* #f
      (eshell-cmpl--custom-variable-docstring 'pcomplete-recexact)
      :type (%eshell-cmpl-custom-type 'pcomplete-recexact)
      :group 'eshell-cmpl)

    (define-custom *eshell-cmpl-man-function* %eshell-cmpl-man-stub
      (eshell-cmpl--custom-variable-docstring 'pcomplete-man-function)
      :type (%eshell-cmpl-custom-type 'pcomplete-man-function)
      :group 'eshell-cmpl)

    (define-custom *eshell-cmpl-compare-entry-function* file-newer-than-file-p
      (eshell-cmpl--custom-variable-docstring 'pcomplete-compare-entry-function)
      :type (%eshell-cmpl-custom-type 'pcomplete-compare-entry-function)
      :group 'eshell-cmpl)

    (define-custom *eshell-cmpl-expand-before-complete* #f
      (eshell-cmpl--custom-variable-docstring 'pcomplete-expand-before-complete)
      :type (%eshell-cmpl-custom-type 'pcomplete-expand-before-complete)
      :group 'eshell-cmpl)

    (define-custom *eshell-cmpl-cycle-completions* #t
      (eshell-cmpl--custom-variable-docstring 'pcomplete-cycle-completions)
      :type (%eshell-cmpl-custom-type 'pcomplete-cycle-completions)
      :group 'eshell-cmpl)

    (define-custom *eshell-cmpl-cycle-cutoff-length* 5
      (eshell-cmpl--custom-variable-docstring 'pcomplete-cycle-cutoff-length)
      :type (%eshell-cmpl-custom-type 'pcomplete-cycle-cutoff-length)
      :group 'eshell-cmpl)

    (define-custom *eshell-cmpl-restore-window-delay* 1
      (eshell-cmpl--custom-variable-docstring 'pcomplete-restore-window-delay)
      :type (%eshell-cmpl-custom-type 'pcomplete-restore-window-delay)
      :group 'eshell-cmpl)

    (define-custom *eshell-command-completion-function*
      (lambda ()
        (pcomplete-here (eshell--complete-commands-list)))
      (eshell-cmpl--custom-variable-docstring 'pcomplete-command-completion-function)
      :type (%eshell-cmpl-custom-type 'pcomplete-command-completion-function)
      :group 'eshell-cmpl)

    (define-custom *eshell-cmpl-command-name-function*
      eshell-completion-command-name
      (eshell-cmpl--custom-variable-docstring 'pcomplete-command-name-function)
      :type (%eshell-cmpl-custom-type 'pcomplete-command-name-function)
      :group 'eshell-cmpl)

    (define-custom *eshell-default-completion-function*
      (lambda ()
        (while (pcomplete-here
                (pcomplete-dirs-or-entries
                 (let ((cell (assoc ((*eshell-cmpl-command-name-function*))
                                    (*eshell-command-completions-alist*))))
                   (and cell (cdr cell)))))))
      (eshell-cmpl--custom-variable-docstring 'pcomplete-default-completion-function)
      :type (%eshell-cmpl-custom-type 'pcomplete-default-completion-function)
      :group 'eshell-cmpl)

    (define-custom *eshell-cmpl-use-paring* #t
      (eshell-cmpl--custom-variable-docstring 'pcomplete-use-paring)
      :type (%eshell-cmpl-custom-type 'pcomplete-use-paring)
      :group 'eshell-cmpl)

    ;;----------------------------------------------------------------
    ;; Functions
    ;;----------------------------------------------------------------

    (define (%eshell-lisp-symbol-completion-at-point)
      ;; Named departure: Emacs calls `elisp-completion-at-point'; this
      ;; tree has no obarray.  Complete over the command table and the
      ;; custom variables it knows.
      (let* ((end (point))
             (beg (save-excursion
                    (skip-chars-backward "^-a-zA-Z0-9_*+/:?")
                    (point)))
             (names (append (mapcar car (*command-table*))
                            (map symbol->string
                                 custom-variable-names))))
        (list beg end names)))

    (define-command (eshell-complete-lisp-symbol)
      "Try to complete the text around point as a Lisp symbol."
      (interactive)
      (parameterize ((*completion-at-point-functions*
                      (list %eshell-lisp-symbol-completion-at-point)))
        (completion-at-point)))

    (defvar-keymap eshell-cmpl-mode-map
      "C-i"       'completion-at-point
      ;; jww (1999-10-19): Will this work on anything but X?
      "<backtab>" 'pcomplete-reverse
      "M-?"       'completion-help-at-point
      "C-M-i"     'eshell-complete-lisp-symbol
      ;; C-c prefix:
      "C-c M-h"   'eshell-completion-help
      "C-c TAB"   'pcomplete-expand-and-complete
      "C-c C-i"   'pcomplete-expand-and-complete
      "C-c SPC"   'pcomplete-expand)

    (define-minor-mode eshell-cmpl-mode
      "Minor mode that provides a keymap when `eshell-cmpl' active.

\\{eshell-cmpl-mode-map}"
      :keymap eshell-cmpl-mode-map)

    (define *eshell--pcomplete-quote-arg-hook* (make-parameter '()))

    (define (eshell-cmpl-initialize)    ;Called from `eshell-mode' via intern-soft!
      "Initialize the completions module."
      (set!pcomplete-command-completion-function
       (*eshell-command-completion-function*))
      (set!pcomplete-command-name-function
       (*eshell-cmpl-command-name-function*))
      (set!pcomplete-default-completion-function
       (*eshell-default-completion-function*))
      (set!pcomplete-parse-arguments-function eshell-complete-parse-arguments)
      (set!pcomplete-file-ignore (*eshell-cmpl-file-ignore*))
      (set!pcomplete-dir-ignore (*eshell-cmpl-dir-ignore*))
      (set!pcomplete-remote-file-ignore (*eshell-cmpl-remote-file-ignore*))
      (set-buffer-local-value! (current-buffer) 'completion-ignore-case
                               (*eshell-cmpl-ignore-case*))
      (set!pcomplete-autolist (*eshell-cmpl-autolist*))
      (set!pcomplete-recexact (*eshell-cmpl-recexact*))
      (set!pcomplete-man-function (*eshell-cmpl-man-function*))
      (set!pcomplete-compare-entry-function
       (*eshell-cmpl-compare-entry-function*))
      (set!pcomplete-expand-before-complete
       (*eshell-cmpl-expand-before-complete*))
      (set!pcomplete-cycle-completions (*eshell-cmpl-cycle-completions*))
      (set!pcomplete-cycle-cutoff-length (*eshell-cmpl-cycle-cutoff-length*))
      (set!pcomplete-restore-window-delay
       (*eshell-cmpl-restore-window-delay*))
      (set!pcomplete-use-paring (*eshell-cmpl-use-paring*))
      ;; `comint-file-name-quote-list' should only be set after all the
      ;; load-hooks for any other extension modules have been run, which
      ;; is true at the time `eshell-mode-hook' is run
      (add-hook eshell-mode-hook
                (lambda ()
                  (set!comint-file-name-quote-list
                   (eshell-special-chars-outside-quoting)))
                #f #t)
      (add-hook *eshell--pcomplete-quote-arg-hook*
                eshell-quote-backslash #f #t)
      (add-hook *completion-at-point-functions*
                pcomplete-completions-at-point #f #t)
      (eshell-cmpl-mode))

    (define-command (eshell-completion-help)
      (interactive)
      (let ((end (eshell-last-output-end)))
        (if (and end (= (point) (%pos end)))
            (describe-prefix-bindings)
            (call-interactively pcomplete-help))))

    (define (eshell--pcomplete-insert-tab)
      (if (not (*pcomplete-allow-modifications*))
          (throw 'pcompleted #f)
          (begin
            (insert-and-inherit "\t")
            (throw 'pcompleted #t))))

    (define (eshell-complete--eval-argument-form arg)
      "Evaluate a single Eshell argument form ARG for the purposes of completion."
      (guard (err
              (else
               (if (eshell-commands-forbidden? err)
                   (propertize (string (integer->char 0))
                               'eshell-argument-stub
                               (string->symbol
                                (string-append
                                 (let ((kind (eshell-commands-forbidden-kind err)))
                                   (if (symbol? kind)
                                       (symbol->string kind)
                                       (format "~a" kind)))
                                 "-command")))
                   (begin
                     (lwarn 'eshell ':error
                            "Failed to evaluate argument form during completion: %S"
                            arg)
                     (propertize (string (integer->char 0))
                                 'eshell-argument-stub 'error)))))
        (let* ((result (parameterize ((*eshell-allow-commands* #f)
                                      (*eshell-handle-errors* #f))
                         (eshell-do-eval (list 'eshell-commands arg) #t))))
          (cl-assert (eq? (car result) 'quote))
          (cadr result))))

    ;; Code stolen from `eshell-plain-command'.
    (define (eshell-external-command-p command)
      "Whether an external command shall be called."
      (let* ((esym (eshell-find-alias-function command))
             (sym (or esym
                      (and (command-record-named command)
                           (string->symbol command)))))
        (not (and sym
                  (or esym
                      (*eshell-prefer-lisp-functions*)
                      (not (eshell-search-path command)))))))

    (define (eshell-complete-parse-arguments)
      "Parse the command line arguments for `pcomplete-argument'."
      (when (and (*eshell-no-completion-during-jobs*)
                 (eshell-foreground-command))
        (eshell--pcomplete-insert-tab))
      (let ((end (point-marker))
            (begin (save-excursion (beginning-of-line) (point)))
            (args #f) (posns '()) (delim #f) (incomplete-arg #f))
        (when (and (*pcomplete-allow-modifications*)
                   (memq (*this-command*)
                         (list pcomplete-expand
                               pcomplete-expand-and-complete)))
          (run-hook-with-args eshell-expand-input-functions begin (%pos end))
          (if (= begin (%pos end))
              (end-of-line))
          (set! end (point-marker)))
        ;; Don't expand globs when parsing arguments; we want to pass any
        ;; globs to Pcomplete unaltered.
        (call-with-buffer-local
         eshell-parse-argument-hook
         (remq eshell-parse-glob-chars (hook-value eshell-parse-argument-hook))
         (lambda ()
           (set! delim
                 (catch 'eshell-incomplete
                   (lambda ()
                     (set! args (eshell-parse-arguments begin (%pos end)))
                     #f)
                   (lambda (key value) value)))
           (if delim
               (cond
                 ((member (car delim) '("{" "${" "$<"))
                  (set! begin (+ 1 (nth 1 delim)))
                  (set! args (eshell-parse-arguments begin (%pos end))))
                 ((member (car delim) '("$'" "$\"" "#<"))
                  ;; Add the (incomplete) argument to our arguments, and
                  ;; note its position.
                  (set! args (append (nth 2 delim) (list (car delim))))
                  (set! incomplete-arg #t)
                  (set! posns (cons (- (nth 1 delim) 2) posns)))
                 ((member (car delim) '("(" "$("))
                  (throw 'pcompleted (%eshell-lisp-symbol-completion-at-point)))
                 (else
                  (eshell--pcomplete-insert-tab))))))
        (when (and (< begin (%pos end))
                   (get-text-property (- (%pos end) 1) 'comment))
          (eshell--pcomplete-insert-tab))
        (let ((pos (- (%pos end) 1)))
          (while (>= pos begin)
            (when (get-text-property pos 'arg-begin)
              (set! posns (cons pos posns)))
            (set! pos (- pos 1))))
        (cl-assert (= (%length args) (%length posns)))
        (let ((a args) (i 0) (new-start #f))
          (while (pair? a)
            ;; If there's an unreplaced `eshell-operator' sigil, consider
            ;; the token after it the new start of our arguments.
            (when (and (pair? (car a))
                       (eq? (car (car a)) 'eshell-operator))
              (set! new-start i))
            (set! a (cdr a))
            (set! i (+ i 1)))
          (when new-start
            (set! args (nthcdr (+ 1 new-start) args))
            (set! posns (nthcdr (+ 1 new-start) posns))))
        (cl-assert (= (%length args) (%length posns)))
        (when (and args (not incomplete-arg)
                   (char=? (char-syntax (char-before (%pos end))) #\space)
                   (not (char=? (char-before (- (%pos end) 1)) #\\)))
          (set! args (nconc args (list "")))
          (set! posns (nconc posns (list (point)))))
        ;; Evaluate and expand Eshell forms.
        (let ((evaled-args '()) (evaled-posns '()))
          (cl-mapc
           (lambda (arg posn)
             (cond
               ((and (pair? arg) (eq? (car arg) 'eshell-splice-args))
                (dolist (subarg (eshell-complete--eval-argument-form (cadr arg)))
                  (set! evaled-args (cons subarg evaled-args))
                  (set! evaled-posns (cons posn evaled-posns))))
               ((or (not arg) (null? arg) (pair? arg))
                (set! evaled-args
                      (cons (eshell-complete--eval-argument-form arg)
                            evaled-args))
                (set! evaled-posns (cons posn evaled-posns)))
               (else
                (set! evaled-args (cons arg evaled-args))
                (set! evaled-posns (cons posn evaled-posns)))))
           args posns)
          (set! args (nreverse evaled-args))
          (set! posns (nreverse evaled-posns)))
        ;; Determine, whether remote file names shall be completed.
        (set!pcomplete-remote-file-ignore
         (if (or (%non-nil? (*eshell-cmpl-remote-file-ignore*))
                 (%non-nil? (*eshell-in-pipeline-p*))
                 (eshell-external-command-p (car args)))
             #t #f))
        ;; Convert arguments to forms that Pcomplete can understand.
        (cons
         (mapcar
          (lambda (arg)
            (cond
              ((and (string? arg)
                    (string-match "\\`\\.\\.\\.+/" arg))
               ;; Expand ".../" etc that only Eshell understands to
               ;; the standard "../../".
               (propertize (eshell-expand-multiple-dots arg)
                           'pcomplete-arg-value arg))
              ((string? arg) arg)
              ((or (not arg) (null? arg))
               (propertize "" 'pcomplete-arg-value arg))
              (else
               (propertize (eshell-stringify arg #t)
                           'pcomplete-arg-value arg))))
          args)
         posns)))

    (define (eshell--complete-commands-list)
      "Generate list of applicable, visible commands."
      ;; Building the commands list can take quite a while, especially over Tramp
      ;; (bug#41423), so do it lazily.
      (let* ((stub (*pcomplete-stub*))
             (glob-name
              ;; When a command is specified using `eshell-explicit-command-char',
              ;; that char is not part of the command and hence not part of what
              ;; we complete.  Adjust `pcomplete-stub' accordingly!
              (if (and (> (%length stub) 0)
                       (char=? (string-ref stub 0)
                               (*eshell-explicit-command-char*)))
                  (let ((new (%substring stub 1)))
                    (*pcomplete-stub* new)
                    new)
                  #f))
             (filename (pcomplete-arg)))
        ;; Do not use `completion-table-dynamic' when completing a command file
        ;; name since it doesn't know about boundaries and would end up doing silly
        ;; things like adding a SPC char when completing to "/usr/sbin/".
        ;;
        ;; If you work on this function, be careful not to reintroduce bug#48995.
        (if (and (string? filename) (file-name-directory filename))
            (if (*eshell-force-execution*)
                (pcomplete-dirs-or-entries #f file-readable-p)
                (pcomplete-executables))
            (completion-table-dynamic
             (lambda (filename)
               (let* ((paths (eshell-get-path))
                      (cwd (file-name-as-directory
                            (expand-file-name (default-directory))))
                      (filepath "") (completions '()))
                 ;; Go thru each path in the search path, finding completions.
                 (dolist (path paths)
                   (set! path (file-name-as-directory
                               (expand-file-name (if (%nil? path) "." path))))
                   ;; Go thru each completion found, to see whether it should
                   ;; be used.
                   (let ((files (and (file-accessible-directory-p path)
                                     (file-name-all-completions filename path))))
                     (if (pair? files)
                         (dolist (file files)
                           (set! filepath (concat path file))
                           (if (and (not (member file completions))
                                    (or (string-equal path cwd)
                                        (not (file-directory-p filepath)))
                                    (if (*eshell-force-execution*)
                                        (file-readable-p filepath)
                                        (file-executable-p filepath)))
                               (set! completions (cons file completions)))))))
                 ;; Add aliases which are currently visible, and Lisp functions.
                 (pcomplete-uniquify-list
                  (if glob-name
                      completions
                      (begin
                        (set! completions
                              (append (eshell-alias-completions filename)
                                      (eshell-winnow-list
                                       (mapcar (lambda (name) (%substring name 7))
                                               (all-completions
                                                (concat "eshell/" filename)
                                                (eshell-alias-function-names)
                                                #f))
                                       #f
                                       (list eshell-find-alias-function))
                                      completions))
                        (append (if (or (*eshell-show-lisp-completions*)
                                        (and (*eshell-show-lisp-alternatives*)
                                             (null? completions)))
                                    (all-completions
                                     filename
                                     (mapcar car (*command-table*))
                                     #f)
                                    '())
                                completions))))))))))

    (define-obsolete-function-alias eshell-pcomplete completion-at-point
      "27.1")))

