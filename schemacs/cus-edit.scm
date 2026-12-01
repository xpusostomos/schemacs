(define-library (schemacs cus-edit)
  ;; GNU Emacs's `lisp/cus-edit.el', of which this tree carries the part
  ;; a caller outside Customize needs: `customize-set-variable',
  ;; `customize-save-variable', and the `custom-quote' helper they store
  ;; values with.
  ;;
  ;; **The Customize UI is not carried** - the buffers, the widgets,
  ;; `custom-prompt-variable` and the rest - for the reason
  ;; `custom.scm`'s header gives: this tree has no widget library.  What
  ;; is here is what `compilation-menu-map`'s Skip submenu calls, what
  ;; an init file's `(customize-set-variable 'x v)' would, and what
  ;; `warnings-suppress` calls when the user clicks the warning's stop
  ;; button.
  ;;
  ;; The theme recording is `theme.scm`'s (`custom-push-theme`): the
  ;; function records the `user' theme's setting exactly as Emacs does,
  ;; so a later `custom-theme-reset-variables' or `disable-theme` sees
  ;; it.
  ;;
  ;; **The custom-file writer is not carried** - `custom-file`,
  ;; `custom-save-all` and `custom-save-variables` (which need
  ;; `mapatoms`' obarray sweep, `pp`'s `indent-pp-sexp` and a reader
  ;; over the custom file). `customize-save-variable` is ported whole,
  ;; and its "save for future sessions" step goes through two seams
  ;; that a later custom-file tranche installs:
  ;;
  ;;   * `*custom-file-function*` - `custom-file`, the function;
  ;;   * `*custom-save-all-function*` - `custom-save-all`.
  ;;
  ;; With neither installed the value is set for *this session* only,
  ;; `saved-value` is recorded (so a later `define-custom`'s
  ;; initializer would honour it), and the echo area says so - the same
  ;; shape Emacs takes when `custom-file` answers nil, with a message
  ;; that names this tree's reason instead of pretending `-q`.
  ;;
  ;; **Not carried**: `custom-load-symbol` (there is no
  ;; `custom-autoload`, so the declaring library has been loaded by the
  ;; time anything names the variable), and the interactive spec - which
  ;; prompts through widgets this tree does not have.

  (import
    (scheme base)
    (only (schemacs intervals) get put)
    (only (schemacs data) set-default keywordp)
    (only (schemacs chartab) char-table?)
    (only (schemacs editfns) message)
    (only (schemacs theme) custom-push-theme))

  (export customize-set-variable customize-save-variable custom-quote
          *custom-file-function* *custom-save-all-function*)

  (begin

    (define (custom-quote sexp)
      "Quote SEXP iff it is not self quoting."
      ;; `cus-edit.el:1293'.  The self-quoting test is the C's list of
      ;; types; a Scheme *procedure* is not one of them, so a procedure
      ;; value is quoted like any other non-self-quoting object - which
      ;; is Emacs's answer for a compiled function value too.
      ;;--------------------------------------------------------------
      (if (or (eq? sexp #t)
              (eq? sexp #f)
              (keywordp sexp)
              (and (pair? sexp) (eq? (car sexp) 'lambda))
              (string? sexp)
              (number? sexp)
              (vector? sexp)
              (char? sexp)
              (char-table? sexp))
          sexp
          (list 'quote sexp)))

    (define (customize-set-variable variable value . rest)
      "Set the default for VARIABLE to VALUE, and return VALUE.
VALUE is a Lisp object.

If VARIABLE has a `custom-set' property, that is used for setting
VARIABLE, otherwise `set-default' is used."
      ;; `cus-edit.el:1046'.
      ;;
      ;; The `:set' functions this tree keeps are two-argument
      ;; procedures taking (SYMBOL VALUE) - the same call the
      ;; `custom-initialize-*' functions make - and `set-default'
      ;; (`data.c`) has that shape too.
      ;;--------------------------------------------------------------
      (let ((comment (and (pair? rest) (car rest))))
        ;; `custom-load-symbol`: no `custom-autoload` here; see the
        ;; library header.
        (custom-push-theme 'theme-value variable 'user 'set
                           (custom-quote value))
        ((or (get variable 'custom-set)
             (get variable 'custom-writer)
             set-default)
         variable value)
        (put variable 'customized-value (list (custom-quote value)))
        ;; Emacs's `(string= comment "")' is nil for a nil COMMENT;
        ;; Scheme's `string=?' would signal, so the type test is explicit.
        (cond ((and (string? comment) (string=? comment ""))
               (put variable 'variable-comment #f)
               (put variable 'customized-variable-comment #f))
              (comment
               (put variable 'variable-comment comment)
               (put variable 'customized-variable-comment comment)))
        value))

    (define *custom-file-function* #f)
    ;; ^ GNU Emacs's `custom-file`, the *function* (`cus-edit.el:5055'):
    ;; "Return the file name for saving customizations." The writer that
    ;; would install it is `custom-save-all`'s tranche (see the header).
    ;; A plain variable, not a parameter: it is a capability a library
    ;; installs once, like `*frame-creation-function*`.

    (define *custom-save-all-function* #f)
    ;; ^ GNU Emacs's `custom-save-all` (`cus-edit.el:5084`). Installed
    ;; with the custom-file writer.

    (define (customize-save-variable variable value . rest)
      "Set the default for VARIABLE to VALUE, and save it for future sessions.
Return VALUE.

If VARIABLE has a `custom-set' property, that is used for setting
VARIABLE, otherwise `set-default' is used.

If VARIABLE has a `variable-interactive' property, that is used as if
it were the arg to `interactive' (which see) to interactively read the value.

If VARIABLE has a `custom-type' property, it must be a widget and the
`:prompt-value' property of that widget will be used for reading the value.

If given a prefix (or a COMMENT argument), also prompt for a comment."
      ;; `cus-edit.el:1197'. **Without a custom-file writer the value is
      ;; saved for this session only** - see the library header; the
      ;; `saved-value' is still recorded, which is what the
      ;; `custom-initialize-*' functions read.
      ;;--------------------------------------------------------------
      (let ((comment (and (pair? rest) (car rest))))
        ;; The interactive spec is not carried (the header), so the
        ;; `custom-prompt-variable' half has no caller.
        ((or (get variable 'custom-set)
             (get variable 'custom-writer)
             set-default)
         variable value)
        (put variable 'saved-value (list (custom-quote value)))
        (custom-push-theme 'theme-value variable 'user 'set
                           (custom-quote value))
        (cond ((and (string? comment) (string=? comment ""))
               (put variable 'variable-comment #f)
               (put variable 'saved-variable-comment #f))
              (comment
               (put variable 'variable-comment comment)
               (put variable 'saved-variable-comment comment)))
        (put variable 'customized-value #f)
        (put variable 'customized-variable-comment #f)
        (if (and *custom-file-function* (*custom-file-function* #t)
                 *custom-save-all-function*)
            ((*custom-save-all-function*))
            (begin
              ;; Emacs's own fallback here is
              ;;   (message "Setting `%s' temporarily since \"emacs -q\"
              ;;            would overwrite customizations" variable)
              ;; and (set variable value). The first half of that is
              ;; true; the quoted reason is not ours, so the message says
              ;; what is: there is no custom-file writer here.
              (message "Setting `%s' temporarily: saving customizations is not carried yet"
                       variable)))
        value))
    ))
