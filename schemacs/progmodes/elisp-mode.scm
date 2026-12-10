(define-library (schemacs progmodes elisp-mode)
  ;; This library mirrors GNU Emacs's `lisp/progmodes/elisp-mode.el' -
  ;; `emacs-lisp-mode' and `lisp-interaction-mode', their syntax table
  ;; and keymaps, and the syntax-propertize function the mode installs.
  ;;
  ;; Emacs 31 keeps `emacs-lisp-mode' in `elisp-mode.el' and the keyword
  ;; tables it uses in `lisp-mode.el'; both files have a library here,
  ;; and this one is the mode.
  ;;
  ;; Not carried, each named against what it waits for:
  ;;
  ;;   * `syntax-propertize-rules', the macro, is not ported (see
  ;;     `syntax.scm`'s header); `elisp-mode-syntax-propertize' is here,
  ;;     written out as the four scans the macro would build.
  ;;   * the eldoc, xref, flymake, completion-at-point, electric-pair and
  ;;     context-menu entries the mode adds to their hooks: none of those
  ;;     subsystems exists here.
  ;;   * the `lexical-binding' mode-line construct
  ;;     (`elisp-enable-lexical-binding' and its mouse map): the mode line
  ;;     is a list of `mode-line-format' constructs here and this one is
  ;;     a `:propertize' form, which the renderer does not read.
  ;;   * `eval-defun', `elisp-eval-region-or-buffer' and the byte/native
  ;;     compilation commands - `eval-region' exists, `eval-defun' does
  ;;     not.

  (import
    (scheme base)
    (scheme char)
    (only (guile) caddr logand)
    (prefix (schemacs keymap) km:)
    (only (schemacs core derived) define-derived-mode)
    (only (schemacs buffer)
          current-buffer set-buffer-local-value! set-point buffer-pt)
    (only (schemacs syntax) modify-syntax-entry string-to-syntax
          syntax-ppss)
    (only (schemacs search)
          re-search-forward match-beginning match-end
          syntax-propertize-rules)
    (only (schemacs buffer) *case-fold-search*)
    (only (schemacs character)
          event-basic-type event-modifiers char-shift)
    (only (schemacs casefiddle) upcase)
    (only (schemacs fns) symbol-name mapconcat concat)
    (only (schemacs data) aref)
    (only (schemacs subr) eventp)
    (only (schemacs textprop) put-text-property)
    (only (schemacs subr) make-syntax-table)
    (only (schemacs core lisp-mode) lisp-data-mode lisp-data-mode-syntax-table
          lisp-mode-shared-map lisp-mode-variables)
    (only (schemacs custom) define-custom)
    (only (schemacs core lisp)
          forward-sexp beginning-of-defun end-of-defun)
    (only (schemacs editfns)
          point point-marker point-min point-max goto-char insert
          buffer-substring save-excursion message char-equal
          region-beginning region-end)
    (only (schemacs buffer) buffer-name)
    (only (schemacs print) print-object-to-string terpri *standard-output*)
    (only (schemacs simple)
          use-region-p eval-region eval-buffer)
    (only (schemacs minibuffer)
          eval-expression-print-format eval-expression-get-print-arguments)
    (only (schemacs loadup) open-user-environment!)
    (only (schemacs command)
          define-command current-prefix-arg uarg->integer)
    (only (schemacs keymap) define-key)
    (only (schemacs subr) kbd)
    (only (scheme eval) eval)
    (only (scheme read) read)
    (only (scheme write) write))

  (export emacs-lisp-mode emacs-lisp-mode-map emacs-lisp-mode-hook
          emacs-lisp-mode-syntax-table elisp-mode-syntax-propertize
          eval-last-sexp eval-print-last-sexp eval-defun
          elisp-eval-region-or-buffer
          prin1-char elisp--preceding-sexp
          lisp-interaction-mode lisp-interaction-mode-map
          lisp-interaction-mode-hook)

  (begin

    (define emacs-lisp-mode-syntax-table
      ;; GNU Emacs's `emacs-lisp-mode-syntax-table' (elisp-mode.el:41):
      ;; `lisp-data-mode-syntax-table' with the "p" flag taken off `@',
      ;; because `,@' is handled precisely by `syntax-propertize' there
      ;; (`elisp-mode-syntax-propertize', below).
      ;;--------------------------------------------------------------
      (let ((table (make-syntax-table lisp-data-mode-syntax-table)))
        (modify-syntax-entry #\@ "_" table)
        table))

    (define emacs-lisp-mode-map
      ;; GNU Emacs's `emacs-lisp-mode-map' (elisp-mode.el:50). The keys
      ;; whose commands exist here are bound; the rest are named in this
      ;; library's header.
      ;;--------------------------------------------------------------
      (km:keymap '*emacs-lisp-mode-map*))

    ;; ":parent lisp-mode-shared-map" (`elisp-mode.el:53`), which is
    ;; where `C-M-q' (`indent-sexp') lives.
    (km:set-keymap-parent emacs-lisp-mode-map lisp-mode-shared-map)

    (define (elisp-mode-syntax-propertize start end)
      ;; GNU Emacs's `elisp-mode-syntax-propertize' (`elisp-mode.el:259'):
      ;; "Add syntax-table properties to Emacs Lisp code between START
      ;; and END. Used as the value of `syntax-propertize-function' in
      ;; `emacs-lisp-mode'."
      ;;
      ;; The C is one call to `(syntax-propertize-rules ...)', whose
      ;; rules are the four below; the engine (`syntax.el') lives in
      ;; `(schemacs search)' - see its placement note - and gives
      ;; the **single scan** the rules need.
      ;;
      ;; Each action refuses to fire inside a string or comment, which
      ;; is what `(nth 8 (syntax-ppss))` answers - at point for the
      ;; first three (the C's `(unless (nth 8 (syntax-ppss)) ...)`,
      ;; where point is the match end) and at the match start for the
      ;; last (`(save-excursion (nth 8 (syntax-ppss (match-beginning
      ;; 0))))`).
      ;;--------------------------------------------------------------
      (set-point (current-buffer) start)
      (parameterize ((*case-fold-search* #f))
        ((syntax-propertize-rules
          (list
           ;; "Empty symbol."
           (list "##"
                 (list 0 (lambda ()
                           (if (list-ref (syntax-ppss) 8)
                               #f
                               (string-to-syntax "_")))))
           ;; "Prevent the @ from becoming part of a following symbol."
           (list ",@"
                 (list 0 (lambda ()
                           (if (list-ref (syntax-ppss) 8)
                               #f
                               (string-to-syntax "'")))))
           ;; "Unicode character names. (The longest name is 88
           ;; characters long.)"
           (list "\\?\\\\N{[-A-Za-z0-9 ]\\{,100\\}}"
                 (list 0 (lambda ()
                           (if (list-ref (syntax-ppss) 8)
                               #f
                               (string-to-syntax "_")))))
           ;; "Bool-vector (`#&N"'), record (`#s(') and char-table
           ;; (`#^^['): the part after the `#' gets quote syntax."
           (list "#\\(?:\\(?1:&[0-9]+\\)\"\\|\\(?1:s\\)(\\|\\(?1:\\^+\\)\\[\\)"
                 (list 1 (lambda ()
                           (if (save-excursion
                                 (list-ref (syntax-ppss (match-beginning 0)) 8))
                               #f
                               (string-to-syntax "'")))))))
         (buffer-pt (current-buffer))
         end))
      #f)

    (define-custom emacs-lisp-mode-hook '()
      "Hook run when entering Emacs Lisp mode."
      :type 'hook
      :group 'lisp)

    (define-derived-mode (emacs-lisp-mode lisp-data-mode "Elisp"
                                          emacs-lisp-mode-map
                                          emacs-lisp-mode-hook
                                          emacs-lisp-mode-syntax-table)
      "Major mode for editing Lisp code to run in Emacs."
      ;; "(lisp-mode-variables nil nil t)" - LISP-SYNTAX nil keeps the
      ;; table the parent mode set, KEYWORDS-CASE-INSENSITIVE nil (Elisp
      ;; keywords are case sensitive), ELISP t.
      (lisp-mode-variables #f #f #t)
      ;; "(setq-local syntax-propertize-function
      ;;   #'elisp-mode-syntax-propertize)" (`elisp-mode.el:763').
      (set-buffer-local-value! (current-buffer) 'syntax-propertize-function
                               elisp-mode-syntax-propertize))

    (define lisp-interaction-mode-map
      ;; GNU Emacs's `lisp-interaction-mode-map' (elisp-mode.el:1756).
      ;;--------------------------------------------------------------
      (km:keymap '*lisp-interaction-mode-map*))
    ;; ":parent lisp-mode-shared-map" (`elisp-mode.el:1759').
    (km:set-keymap-parent lisp-interaction-mode-map lisp-mode-shared-map)

    (define-custom lisp-interaction-mode-hook '()
      "Hook run when entering Lisp Interaction mode."
      :type 'hook :group 'lisp)

    (define-derived-mode (lisp-interaction-mode emacs-lisp-mode
                                                "Lisp Interaction"
                                                lisp-interaction-mode-map
                                                lisp-interaction-mode-hook)
      "Major mode for typing and evaluating Lisp forms.
Like Lisp mode except that \\[eval-print-last-sexp] evals the Lisp
expression before point, inserting the value into the buffer as text."
      #t)

    (define (prin1-char char)
      "Return a string representing CHAR as a character rather than as an integer.
If CHAR is not a character, return nil."
      ;; GNU Emacs's `prin1-char' (`elisp-mode.el:1920'): "Return a
      ;; string representing CHAR as a character rather than as an
      ;; integer. If CHAR is not a character, return nil."
      ;;
      ;; Events are integers both places; a *character* here is an
      ;; Emacs integer event, so the cased forms convert through
      ;; `integer->char' (casefiddle's `upcase' takes a character).
      ;; `?\S-\^@' is the shift bit, `character.scm''s `char-shift'.
      ;; **The C's final read-back check is not carried**: it re-reads
      ;; the built string with Elisp's `?X' syntax, which this tree's
      ;; reader has no form of - the same departure `eval-expression'
      ;; and `elisp--preceding-sexp' carry. What it builds is the
      ;; string Emacs's own paths hand to `insert'.
      ;;--------------------------------------------------------------
      (and (integer? char)
           (eventp char)
           (let ((c (event-basic-type char))
                 (mods (event-modifiers char))
                 ;; Emacs's local is named `string`; in a Lisp-1 that
                 ;; hides the `string` constructor the body calls, so
                 ;; it is `str` here (the `tab-bar-separator-string`
                 ;; precedent).
                 (str #f))
             ;; Prevent ?A from turning into ?\S-a.
             ;; `c' is a character here where Emacs's is an integer -
             ;; `event-basic-type' answers a character (its own
             ;; docstring: "the value is a printing character (not
             ;; upper case)").
             (if (and (memq 'shift mods)
                      (zero? (logand char char-shift))
                      (not (parameterize ((*case-fold-search* #f))
                             (char-equal c (char-upcase c)))))
                 (begin
                   (set! c (char-upcase c))
                   (set! mods '())))
             (guard (e (#t #f))
               (set! str
                     (concat
                      "?"
                      (mapconcat
                       (lambda (modif)
                         (cond ((eq? modif 'super) "\\s-")
                               ;; `aref` of a string answers its
                               ;; character *code* (`data.c`), and
                               ;; casefiddle's `upcase` takes a
                               ;; character.
                               (else (string #\\
                                             (upcase (integer->char
                                                      (aref (symbol-name modif) 0)))
                                             #\-))))
                       mods)
                      (cond
                       ((memv c (list #\; #\( #\) #\{ #\} #\[ #\]
                                      #\" #\' #\\))
                        (string #\\ c))
                       ((char=? c (integer->char 127)) "\\C-?")
                       (else (string c))))))
             str)))

    ;; ---------------------------------------------------------------
    ;; `eval-last-sexp', `eval-print-last-sexp' and `eval-defun'
    ;; (elisp-mode.el:1859-2245).
    ;;
    ;; **The evaluator is Scheme's**, the departure `eval-expression' and
    ;; `eval-region' already carry: Emacs's `eval' runs Emacs Lisp, and
    ;; this editor has no Lisp evaluator under it. What is read is the
    ;; text the sexp motions land on, and what runs is that expression.
    ;;
    ;; Not carried, each named against what it waits for:
    ;;
    ;;   * `elisp--preceding-sexp''s Emacs-reader syntax - the `...'' and
    ;;     ‘...’ quote stripping, the `?\e' character literal, `#s' hash
    ;;     tables and `#N=' labels - because the reader is Scheme's.
    ;;   * `eval-sexp-add-defvars', `elisp--eval-defun-1' and
    ;;     `eval-defun-1': they exist to re-run a `defvar'/`defcustom'/
    ;;     `defface' initializer. Scheme has no `defvar'.
    ;;   * `lexical-binding' and the `macroexpand-all' the C does first.
    ;;   * `eval-expression-insert-value', `eval-expression-print-length'
    ;;     and `-print-level': this tree's printer has no truncation to
    ;;     bind.
    ;; ---------------------------------------------------------------
    (define (elisp--preceding-sexp)
      ;; GNU Emacs's `elisp--preceding-sexp' (`elisp-mode.el:1956'):
      ;; "Return sexp before the point."
      ;;--------------------------------------------------------------
      (save-excursion
        (let ((opoint (point)))
          (forward-sexp -1)
          (read (open-input-string (buffer-substring (point) opoint))))))

    (define (%eval-last-sexp-value->string value)
      ;; Emacs's value printer - `prin1` with `print-length` and
      ;; `print-level` bound - is `print.scm`'s `print_object` port;
      ;; the operation's output is Emacs data (nil is `nil`, a symbol
      ;; is bare), not a Scheme datum.
      (print-object-to-string value))

    (define (elisp--eval-last-sexp-print-value value output no-truncate
                                               char-print-limit)
      ;; GNU Emacs's `elisp--eval-last-sexp-print-value'
      ;; (`elisp-mode.el:2042'): "print value in the echo area", or into
      ;; the buffer when OUTPUT is one. `last-sexp-setup-props' - the
      ;; text properties that make the echoed value clickable - is not
      ;; carried.
      ;;--------------------------------------------------------------
      (let ((str (%eval-last-sexp-value->string value))
            (suffix (and char-print-limit
                         (eval-expression-print-format value))))
        (if (eq? output #t)
            (message "%s" (if suffix (string-append str suffix) str))
            (begin
              (insert str)
              (if suffix (insert suffix))))))

    (define (elisp--eval-last-sexp eval-last-sexp-arg-internal)
      ;; GNU Emacs's `elisp--eval-last-sexp' (`elisp-mode.el:2021').
      ;;--------------------------------------------------------------
      (let ((args (eval-expression-get-print-arguments
                   eval-last-sexp-arg-internal)))
        (let ((insert-value (list-ref args 0))
              (no-truncate (list-ref args 1))
              (char-print-limit (list-ref args 2)))
          (let ((output (if insert-value (current-buffer) #t)))
          (elisp--eval-last-sexp-print-value
             (eval (elisp--preceding-sexp) (open-user-environment!))
             output no-truncate char-print-limit)))))

    (define-command (eval-last-sexp arg)
      "Evaluate sexp before point; print value in the echo area."
      (interactive (list (current-prefix-arg)))
      (elisp--eval-last-sexp arg))

    (define-command (eval-print-last-sexp . rest)
      "Evaluate sexp before point; print value into current buffer.

Interactively, EVAL-LAST-SEXP-ARG-INTERNAL is the prefix numeric
argument.  Zero means no truncation and the integer formats.
If `eval-expression-debug-on-error' is non-nil, which is the
default, this command arranges for all errors to enter the debugger."
      ;; `elisp-mode.el:1859' - EVAL-LAST-SEXP-ARG-INTERNAL is the
      ;; prefix argument, and `(or ARG t)' is what makes the value be
      ;; *inserted*: `eval-expression-get-print-arguments' reads any
      ;; non-nil, non-`-' argument as "insert into the buffer". The
      ;; newlines are `terpri' to `standard-output', bound to the
      ;; current buffer, exactly as the C binds it.
      (interactive (list (current-prefix-arg)))
      (let ((arg (if (pair? rest) (car rest) #f)))
        (parameterize ((*standard-output* (current-buffer)))
          (terpri)
          (eval-last-sexp (or arg #t))
          (terpri))))

    (define (elisp--eval-defun)
      ;; GNU Emacs's `elisp--eval-defun' (`elisp-mode.el:2159'):
      ;; "Evaluate defun that point is in or before. The value is
      ;; displayed in the echo area."
      ;;--------------------------------------------------------------
      (save-excursion
        ;; "Read the form from the buffer, and record where it ends."
        (end-of-defun)
        (let ((end (point)))
          (beginning-of-defun)
          (let* ((beg (point))
                 (form (read (open-input-string
                              (buffer-substring beg end)))))
            (let ((result (eval form (open-user-environment!))))
              (let ((str (eval-expression-print-format result)))
                (when str (message "%s" str)))
              result)))))

    (define-command (eval-defun . rest)
      "Evaluate top-level form around point and instrument it if EDEBUG-IT is non-nil."
      (interactive (list (current-prefix-arg)))
      ;; EDEBUG-IT - the prefix argument - would instrument the form
      ;; first; there is no Edebug here, so it is read and unused.
      (let ((edebug-it (if (pair? rest) (car rest) #f)))
        edebug-it
        (elisp--eval-defun)))

    (define-key km:*default-keymap* (kbd "C-x C-e") eval-last-sexp)
    (define-key km:*default-keymap* (kbd "C-M-x") eval-defun)

    (define-command (elisp-eval-region-or-buffer)
      "Evaluate the forms in the active region or the whole current buffer.
In Transient Mark mode when the mark is active, call `eval-region'.
Otherwise, call `eval-buffer'."
      ;; `elisp-mode.el:2846'.
      (interactive '())
      (if (use-region-p)
          (eval-region (region-beginning) (region-end))
          (eval-buffer))
      (message "Evaluated the %s%s buffer"
               (if (use-region-p) "region in the " "")
               (buffer-name)))

    ;;----------------------------------------------------------------
    ;; The mode maps' keys - `elisp-mode.el:50', `:1756'
    ;;----------------------------------------------------------------
    ;;
    ;; Emacs's maps also bind `M-TAB' (`completion-at-point', COMPLETION-
    ;; PLAN step G), `C-c C-f'/`C-c C-b' (the byte compiler, which this
    ;; tree does not have) and `C-c C-e'/`C-M-q'. Of those this tree has
    ;; `C-M-x', `C-c C-e', `C-M-q' (`indent-pp-sexp`, whose command lives
    ;; in `(schemacs core pp)`; it is bound as a *symbol* with an autoload
    ;; entry because `elisp-mode' cannot import that library - pp imports
    ;; this one) and, in the interaction map, `C-j'.
    (define-key emacs-lisp-mode-map (kbd "C-M-x") eval-defun)
    (define-key emacs-lisp-mode-map (kbd "C-c C-e") elisp-eval-region-or-buffer)
    (define-key emacs-lisp-mode-map (kbd "C-M-q") 'indent-pp-sexp)

    (define-key lisp-interaction-mode-map (kbd "C-M-x") eval-defun)
    (define-key lisp-interaction-mode-map (kbd "C-M-q") 'indent-pp-sexp)
    (define-key lisp-interaction-mode-map (kbd "C-c C-e")
      elisp-eval-region-or-buffer)
    (define-key lisp-interaction-mode-map (kbd "C-j") eval-print-last-sexp)

    ))
