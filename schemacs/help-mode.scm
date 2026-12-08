(define-library (schemacs help-mode)
  ;; This library mirrors GNU Emacs's `lisp/help-mode.el' - the major
  ;; mode `*Help*' buffers are in, and the cross-reference ("xref")
  ;; buttons that make their links followable.
  ;;
  ;; **What is carried**: the xref stacks' navigation
  ;; (`help-xref-go-back`/`-forward`, `help-go-back`/`help-go-forward`,
  ;; `help-xref--navigation-buttons`), `help-do-xref`,
  ;; `help-button-action`, `help-xref-button`,
  ;; `help-insert-xref-button`, `help-make-xrefs`' tail,
  ;; `help-mode-revert-buffer`, the button types whose help functions
  ;; exist here (`help-xref`, `help-function`, `help-variable`,
  ;; `help-face`, `help-symbol`, `help-back`, `help-forward`) and the
  ;; mode's own keys (`n`/`p` page motions, `l`/`r` and `C-c C-b`/`C-c
  ;; C-f` back and forward).
  ;;
  ;; The theme button types (`help-theme-def`, `help-theme-edit`) are
  ;; `define-button-type` forms beside the commands they name, in
  ;; `cus-theme.scm`: their help functions are `find-file` and
  ;; `customize-create-theme`, and this library must not import either
  ;; (cus-theme imports *this* library). A placement departure, named
  ;; there.
  ;;
  ;; **What is not carried, and what each waits for**: `help-make-xrefs`'
  ;; docstring scan (it needs an obarray - `boundp`/`fboundp`/
  ;; `intern-soft` over every symbol - to turn `\\=`foo'' into a link;
  ;; the function here does the C's tail, which is the navigation
  ;; buttons); `help-follow-symbol` (the same scan, backwards);
  ;; `help-view-source` and the `help-function-def`/`-variable-def`/
  ;; `-face-def` types (find-func is not ported); `help-goto-info`,
  ;; `help-goto-lispref-info` and the mule/man/URL/info types (Info is
  ;; not ported); `help-customize` and the two customize types (a later
  ;; pass, with `boundp`/`facep` over options and a `customize-variable`
  ;; import); `help-mode-context-menu`, the tool bar map, the bookmark
  ;; record function and `isearch-fold-quotes-mode` (none of the four
  ;; has a home here yet); and `help-mode-map`'s parent is
  ;; `special-mode-map` composed with `button-buffer-map`, which is what
  ;; gives TAB/backtab and the mode's own scrolling.

  (import
    (scheme base)
    (only (schemacs custom) define-custom)
    (only (schemacs core derived) define-derived-mode derived-mode-p)
    (only (schemacs buffer) current-buffer set!buffer-read-only
          with-current-buffer buffer-modified-p set-buffer-modified-p
          set-buffer-local-value! call-with-buffer-local *inhibit-read-only*)
    ;; `help.el:37'-`:38' adds the two temp-buffer hooks; this library is
    ;; the one that is above `help.scm`, so the additions live here.
    (only (schemacs subr) add-hook user-error
          *temp-buffer-setup-hook* *temp-buffer-show-hook*)
    (only (schemacs simple) special-mode special-mode-map push-mark)
    (only (schemacs keymap) make-sparse-keymap make-composed-keymap
          define-key set-keymap-parent)
    (only (schemacs character) kbd)
    (only (schemacs command) define-command command-record-named command-api)
    ;; The button system: a help reference is a text-property button
    ;; whose type carries the `action`.
    (only (schemacs button) define-button-type make-text-button
          insert-text-button button-at button-get button-buffer-map)
    (only (schemacs help) *help-mode-function* help-buffer help-setup-xref
          help-xref-stack set!help-xref-stack
          help-xref-forward-stack set!help-xref-forward-stack
          help-xref-stack-item set!help-xref-stack-item
          *help-xref-following* *help-make-xrefs-function*
          *help-xref-stack-item*)
    ;; The describers the standard button types call, and the blank-line
    ;; helper `help-xref--navigation-buttons` spaces with.
    (only (schemacs help-fns) ensure-empty-lines
          describe-function describe-variable describe-face describe-symbol)
    (only (schemacs editfns) point point-min point-max goto-char
          save-excursion insert bolp bobp eobp forward-line delete-region)
    (only (schemacs cmds) delete-char)
    (only (schemacs search) match-beginning match-end looking-at looking-back)
    (only (schemacs window) get-buffer-window)
    (only (schemacs frame) set-window-point)
    (only (schemacs pages) forward-page backward-page))

  (export help-mode help-mode-map help-mode-hook
          help-mode-setup help-mode-finish help-mode-revert-buffer
          help-back-label help-forward-label help-clean-buttons
          help-do-xref help-button-action
          help-xref-button help-insert-xref-button help-make-xrefs
          help-xref--navigation-buttons
          help-xref-go-back help-xref-go-forward
          help-go-back help-go-forward
          help-goto-next-page help-goto-previous-page
          ;; The button types are symbols, not bindings - `help-xref`,
          ;; `help-back` and the rest are `define-button-type` names, so
          ;; nothing to export.
          )

  (begin

    (define help-back-label "[back]")
    ;; ^ GNU Emacs's `help-back-label' (`help-mode.el:451'): "Label to
    ;; use by `help-make-xrefs' for the go-back reference." A `defvar',
    ;; so a plain variable.
    (define help-forward-label "[forward]")
    ;; ^ `help-forward-label' (`help-mode.el:454').

    (define-custom help-clean-buttons #f
      "If non-nil, remove quotes around link buttons."
      :version "29.1" :type 'boolean :group 'help)

    ;;----------------------------------------------------------------
    ;; Following a reference - `help-do-xref', `help-button-action'
    ;;----------------------------------------------------------------

    (define (help-do-xref pos function args)
      ;; GNU Emacs's `help-do-xref' (`help-mode.el:896'): "Call the help
      ;; cross-reference function FUNCTION with args ARGS. Things are
      ;; set up properly so that the resulting help buffer has a proper
      ;; [back] button."
      ;;
      ;; **The Info arm is not carried** - `(eq function 'info)` needs
      ;; the obarray's symbol lookup, and Info is not ported - so every
      ;; call has a procedure here.
      ;;--------------------------------------------------------------
      (parameterize ((*help-xref-following* #t))
        (apply function args)))

    (define (help-button-action button)
      ;; GNU Emacs's `help-button-action' (`help-mode.el:160'): "Call
      ;; BUTTON's help function."
      ;;--------------------------------------------------------------
      (help-do-xref #f
                    (button-get button 'help-function)
                    (button-get button 'help-args)))

    ;;----------------------------------------------------------------
    ;; The xref stacks - `help-mode.el:818'-`:878'
    ;;----------------------------------------------------------------

    (define (%help-xref-function function)
      ;; An xref item is `(FUNCTION ARGS...)`, and FUNCTION is a *symbol*
      ;; in Emacs (`(list 'describe-theme theme)`) that `apply` resolves
      ;; through the obarray. There is no obarray here, so a symbol is
      ;; resolved through the command table - the command's *body*
      ;; (`command-api`), because an xref calls the function, not its
      ;; interactive entry - and a procedure is used as it stands.
      ;;--------------------------------------------------------------
      (if (procedure? function)
          function
          (let ((record (and (symbol? function)
                             (command-record-named (symbol->string function)))))
            (if record
                (command-api record)
                (error "Void function: ~a" function)))))

    (define (help-xref-go-back buffer)
      ;; GNU Emacs's `help-xref-go-back' (`help-mode.el:818'): "From
      ;; BUFFER, go back to previous help buffer text using
      ;; `help-xref-stack'."
      ;;--------------------------------------------------------------
      (let ((item #f) (position #f) (method #f) (args #f))
        (with-current-buffer buffer
          (set!help-xref-forward-stack
           (cons (cons (point) (help-xref-stack-item))
                 (help-xref-forward-stack)))
          (when (pair? (help-xref-stack))
            (set! item (car (help-xref-stack)))
            (set!help-xref-stack (cdr (help-xref-stack)))
            ;; "Clear the current item so that it won't get pushed by
            ;; the function we're about to call."
            (set!help-xref-stack-item #f)
            (set! position (car item))
            (set! method (cadr item))
            (set! args (cddr item))))
        (apply (%help-xref-function method) args)
        (with-current-buffer buffer
          (if (get-buffer-window buffer)
              (set-window-point (get-buffer-window buffer) position)
              (goto-char position)))))

    (define (help-xref-go-forward buffer)
      ;; GNU Emacs's `help-xref-go-forward' (`help-mode.el:843'): "From
      ;; BUFFER, go forward to next help buffer."
      ;;--------------------------------------------------------------
      (let ((item #f) (position #f) (method #f) (args #f))
        (with-current-buffer buffer
          (set!help-xref-stack
           (cons (cons (point) (help-xref-stack-item))
                 (help-xref-stack)))
          (when (pair? (help-xref-forward-stack))
            (set! item (car (help-xref-forward-stack)))
            (set!help-xref-forward-stack (cdr (help-xref-forward-stack)))
            (set!help-xref-stack-item #f)
            (set! position (car item))
            (set! method (cadr item))
            (set! args (cddr item))))
        (apply (%help-xref-function method) args)
        (with-current-buffer buffer
          (if (get-buffer-window buffer)
              (set-window-point (get-buffer-window buffer) position)
              (goto-char position)))))

    (define-command (help-go-back)
      "Go back to previous topic in this help buffer."
      (interactive '())
      ;; GNU Emacs's `help-go-back' (`help-mode.el:870').
      ;;--------------------------------------------------------------
      (if (pair? (help-xref-stack))
          (help-xref-go-back (current-buffer))
          (user-error "No previous help buffer")))

    (define-command (help-go-forward)
      "Go to the next topic in this help buffer."
      (interactive '())
      ;; GNU Emacs's `help-go-forward' (`help-mode.el:878').
      ;;--------------------------------------------------------------
      (if (pair? (help-xref-forward-stack))
          (help-xref-go-forward (current-buffer))
          (user-error "No next help buffer")))

    (define-command (help-goto-next-page)
      "Go to the next page (if any) in the current buffer.
The help buffers are divided into \"pages\" by the ^L character."
      (interactive '())
      (push-mark)
      (forward-page)
      (unless (eobp)
        (forward-line 1)))

    (define-command (help-goto-previous-page)
      "Go to the previous page (if any) in the current buffer.
\(If not at the start of a page, go to the start of the current page.)

The help buffers are divided into \"pages\" by the ^L character."
      (interactive '())
      (push-mark)
      (backward-page (if (looking-back "\f\n" (- (point) 5)) 2 1))
      (unless (bobp)
        (forward-line 1)))

    ;;----------------------------------------------------------------
    ;; Making a reference - `help-mode.el:711'-`:768'
    ;;----------------------------------------------------------------

    (define (help-xref-button match-number type . args)
      "Make a hyperlink for cross-reference text previously matched.
MATCH-NUMBER is the subexpression of interest in the last matched
regexp.  TYPE is the type of button to use.  Any remaining arguments are
passed to the button's help-function when it is invoked.
See `help-make-xrefs'.

This function removes quotes surrounding the match if the
variable `help-clean-buttons' is non-nil."
      ;; GNU Emacs's `help-xref-button' (`help-mode.el:713').
      ;;--------------------------------------------------------------
      (let ((beg (match-beginning match-number))
            (end (match-end match-number)))
        ;; "Don't mung properties we've added specially in some
        ;; instances."
        (unless (button-at beg)
          (make-text-button beg end 'type type 'help-args args)
          (when (and help-clean-buttons
                     (> beg (point-min))
                     (save-excursion
                       (goto-char (- beg 1))
                       (looking-at "['`‘]"))
                     (< end (point-max))
                     (save-excursion
                       (goto-char end)
                       (looking-at "['’]")))
            (delete-region end (+ end 1))
            (delete-region (- beg 1) beg)))))

    (define (help-insert-xref-button string type . args)
      "Insert STRING and make a hyperlink from cross-reference text on it.
TYPE is the type of button to use.  Any remaining arguments are passed
to the button's help-function when it is invoked.
See `help-make-xrefs'."
      ;; GNU Emacs's `help-insert-xref-button' (`help-mode.el:741').
      ;;--------------------------------------------------------------
      (unless (button-at (point))
        (insert-text-button string 'type type 'help-args args)))

    (define (help-xref--navigation-buttons)
      ;; GNU Emacs's `help-xref--navigation-buttons'
      ;; (`help-mode.el:687'): the [back] and [forward] buttons at the
      ;; end of a help buffer.
      ;;--------------------------------------------------------------
      (parameterize ((*inhibit-read-only* #t))
        (when (or (pair? (help-xref-stack))
                  (pair? (help-xref-forward-stack)))
          (ensure-empty-lines 1))
        ;; "Make a back-reference in this buffer if appropriate."
        (when (pair? (help-xref-stack))
          (help-insert-xref-button help-back-label 'help-back
                                   (current-buffer)))
        ;; "Make a forward-reference in this buffer if appropriate."
        (when (pair? (help-xref-forward-stack))
          (when (pair? (help-xref-stack))
            (insert "\t"))
          (help-insert-xref-button help-forward-label 'help-forward
                                   (current-buffer)))
        (unless (bolp)
          (insert "\n"))))

    (define-command (help-make-xrefs . rest)
      "Parse and hyperlink documentation cross-references in the given BUFFER.

Find cross-reference information in a buffer and activate such cross
references for selection.

A special reference `back' is made to return back through a stack of
help buffers.  Variable `help-back-label' specifies the text for
that."
      ;; GNU Emacs's `help-make-xrefs' (`help-mode.el:590').
      ;;
      ;; **The scan is not carried.** The C walks the buffer for
      ;; `\\=`symbol'' references and asks `intern-soft`/`boundp`/
      ;; `fboundp` about each; that is an obarray question this tree
      ;; cannot ask. What is ported is the C's tail: the trailing
      ;; newlines are trimmed, one is put back, and
      ;; `help-xref--navigation-buttons` adds [back]/[forward] - which is
      ;; the whole of what a `describe-theme` buffer needs.
      ;;--------------------------------------------------------------
      (interactive "b")
      (let ((buffer (or (and (pair? rest) (car rest)) (current-buffer))))
        (with-current-buffer buffer
          (save-excursion
            (let ((old-modified (buffer-modified-p)))
              (parameterize ((*inhibit-read-only* #t))
                (goto-char (point-max))
                ;; "Delete extraneous newlines at the end of the
                ;; docstring."
                (let loop ()
                  (when (and (not (bobp)) (bolp))
                    (delete-char -1)
                    (loop)))
                (insert "\n")
                (help-xref--navigation-buttons))
              (set-buffer-modified-p old-modified))))))

    (define (help-mode-revert-buffer ignore-auto noconfirm)
      ;; GNU Emacs's `help-mode-revert-buffer' (`help-mode.el:939'): "Re"
      ;; - actually: no docstring in the C; it re-runs the xref item that
      ;; built the buffer, with `help-xref-stack-item` bound to nil so
      ;; the re-run does not push a history entry.
      ;;
      ;; `help-xref-stack-item` is a buffer-local `let` in the C; here
      ;; that is `call-with-buffer-local`.
      ;;--------------------------------------------------------------
      (let ((pos (point))
            (item (help-xref-stack-item)))
        (call-with-buffer-local
         *help-xref-stack-item* #f
         (lambda ()
           (parameterize ((*help-xref-following* #t))
             (apply (%help-xref-function (car item)) (cdr item)))))
        (goto-char pos)))

    ;;----------------------------------------------------------------
    ;; Button types used by help - `help-mode.el:158'-`:224'
    ;;----------------------------------------------------------------

    (define-button-type 'help-xref
      'follow-link #t
      'action help-button-action)

    ;; The C's six generated types; `help-type` is not here (it needs
    ;; `cl-describe-type`, and cl-lib has no counterpart).
    (define-button-type 'help-function
      ':supertype 'help-xref
      'help-function describe-function
      'help-echo "mouse-2, RET: describe this function")

    (define-button-type 'help-variable
      ':supertype 'help-xref
      'help-function describe-variable
      'help-echo "mouse-2, RET: describe this variable")

    (define-button-type 'help-face
      ':supertype 'help-xref
      'help-function describe-face
      'help-echo "mouse-2, RET: describe this face")

    (define-button-type 'help-symbol
      ':supertype 'help-xref
      'help-function describe-symbol
      'help-echo "mouse-2, RET: describe this symbol")

    (define-button-type 'help-back
      ':supertype 'help-xref
      'help-function help-xref-go-back
      'help-echo "mouse-2, RET: go back to previous help buffer")

    (define-button-type 'help-forward
      ':supertype 'help-xref
      'help-function help-xref-go-forward
      'help-echo "mouse-2, RET: move forward to next help buffer")

    ;;----------------------------------------------------------------
    ;; The mode
    ;;----------------------------------------------------------------

    (define help-mode-map
      ;; GNU Emacs's `help-mode-map` (`help-mode.el:34`), whose
      ;; `:parent` is `(make-composed-keymap button-buffer-map
      ;; special-mode-map)` - TAB/backtab from the former, the scrolling
      ;; keys from the latter. The keys are bound at the end of the
      ;; library: a `define-key` resolves its command when the form
      ;; runs, and the commands are defined above and below this point.
      ;;--------------------------------------------------------------
      (make-sparse-keymap '*help-mode-map*))

    (set-keymap-parent help-mode-map
                       (make-composed-keymap
                        (list button-buffer-map special-mode-map)))

    (define-custom help-mode-hook '()
      "Hook run by `help-mode'."
      :type 'hook :group 'help)
    ;; ^ `help-mode-hook`, which Emacs's `define-derived-mode` invents.

    (define-derived-mode (help-mode special-mode "Help" help-mode-map
                                    help-mode-hook)
      "Major mode for viewing help text and navigating references in it.
Also see the `help-enable-variable-value-editing' variable.

Commands:
\\{help-mode-map}"
      ;; Emacs's body sets `revert-buffer-function' and
      ;; `help-mode--current-data`, adds the context menu and the tool
      ;; bar map, sets a bookmark record function and turns on
      ;; `isearch-fold-quotes-mode`. Only the first has a counterpart
      ;; here (the others need machinery this tree does not carry; the
      ;; file header names each).
      (set-buffer-local-value! (current-buffer) 'revert-buffer-function
                               help-mode-revert-buffer))

    (define (help-mode-setup)
      ;; GNU Emacs's `help-mode-setup' (`help-mode.el:430'): "Enter Help
      ;; mode in the current buffer."
      ;;--------------------------------------------------------------
      (help-mode)
      (set!buffer-read-only (current-buffer) #f))

    (define (help-mode-finish)
      ;; GNU Emacs's `help-mode-finish' (`help-mode.el:437'): "Finalize
      ;; Help mode setup in current buffer."
      ;;
      ;; `help-make-xrefs` is the reduced one (see its docstring): the
      ;; navigation buttons are added, the docstring scan is not.
      ;;--------------------------------------------------------------
      (when (derived-mode-p 'help-mode)
        (set!buffer-read-only (current-buffer) #t)
        (help-make-xrefs (current-buffer))))

    ;; `help.el:37'-`:38':
    ;;
    ;;   (add-hook 'temp-buffer-setup-hook 'help-mode-setup)
    ;;   (add-hook 'temp-buffer-show-hook 'help-mode-finish)
    ;;
    ;; Emacs's `help.el` does this; that library is below this one here,
    ;; so the two additions live beside the functions they name.
    (add-hook *temp-buffer-setup-hook* help-mode-setup)
    (add-hook *temp-buffer-show-hook* help-mode-finish)

    ;; The mode's own keys - `define-key` after the commands, as the
    ;; tree requires (a binding resolves when the form runs).
    (define-key help-mode-map (kbd "n") help-goto-next-page)
    (define-key help-mode-map (kbd "p") help-goto-previous-page)
    (define-key help-mode-map (kbd "l") help-go-back)
    (define-key help-mode-map (kbd "r") help-go-forward)
    (define-key help-mode-map (kbd "C-c C-b") help-go-back)
    (define-key help-mode-map (kbd "C-c C-f") help-go-forward)
    (define-key help-mode-map (kbd "<XF86Back>") help-go-back)
    (define-key help-mode-map (kbd "<XF86Forward>") help-go-forward)

    ;; The seams `help.scm`'s `with-help-window` and `help-mode-finish`
    ;; call. Installed here, where the mode and the xrefs are -
    ;; help.el cannot import this library because this library is above
    ;; it, and Emacs reaches the mode the same way, through an autoload.
    (*help-mode-function* help-mode)
    (*help-make-xrefs-function* help-make-xrefs)))
