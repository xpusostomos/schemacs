(define-library (schemacs core warnings)
  ;; GNU Emacs's `lisp/emacs-lisp/warnings.el': "This file implements
  ;; the entry points `warn', `lwarn' and `display-warning'."
  ;;
  ;; The whole file is ported - the levels, the suppression lists, the
  ;; `*Warnings*' buffer with its buttons, the fill and series
  ;; machinery, and the suppressions that save through
  ;; `customize-save-variable'.
  ;;
  ;; **Placement departure: the delayed-warnings machinery.** Emacs puts
  ;; `delayed-warnings-list`, `delayed-warnings-hook`,
  ;; `collapse-delayed-warnings`, `display-delayed-warnings` and
  ;; `delay-warning` in `subr.el`. They are here, because
  ;; `display-delayed-warnings` calls `display-warning` and `subr.scm`
  ;; is below this library; `startup.scm` runs the hook at the place
  ;; `startup.el:1721` runs it.
  ;;
  ;; **Named departures**, each where it is not obvious in the body:
  ;;
  ;;   * `with-suppressed-warnings` around the level-alias rewrite is a
  ;;     byte-compiler declaration with no reader here; the body is
  ;;     carried without it.
  ;;   * The daemon arm of `display-warning` is not carried:
  ;;     `(daemonp)` is constant nil in this tree and `terminal-frame`
  ;;     is not a thing it has, so the arm is unreachable, and the
  ;;     non-daemon display arm below is the code path Emacs takes.
  ;;   * `customize-save-variable`'s save step has no custom-file writer
  ;;     yet; see `cus-edit.scm`. `saved-value` is still recorded.
  ;;   * The icon's Windows branch cannot be taken here (`system-type`
  ;;     is `gnu/linux` and there is no `window-system` variable), so
  ;;     the symbol entry is the sunken square, as measured.
  ;;
  ;; `warning-series`, `warning-prefix-function`, `warning-fill-prefix`
  ;; and `warning-inhibit-types` are parameters: Emacs's docstrings say
  ;; programs `let`-bind them. `warning-levels`,
  ;; `warning-level-aliases`, `warning-fill-column` and
  ;; `warning-type-format` are plain variables: Emacs only reads them,
  ;; and its own code never `let`-binds them.

  (import
    (scheme base)
    (only (schemacs buffer)
          *inhibit-read-only* buffer-read-only? current-buffer
          get-buffer get-buffer-create set!buffer-read-only
          with-current-buffer)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs dispnew) after-init-time daemonp noninteractive ding)
    (only (schemacs editfns)
          bolp buffer-substring char-after char-before eobp format
          format-message forward-line goto-char insert message point
          point-marker point-max save-excursion)
    (only (schemacs fns) string-search)
    ;; `forward-char` is `cmds.c`'s and is the noninteractive branch's
    ;; "don't include the final newline".
    (only (schemacs cmds) forward-char)
    (only (schemacs frame) recenter set-window-start)
    (only (schemacs keyboard) sit-for)
    (only (schemacs marker) marker-buffer markerp)
    (only (schemacs button) buttonize)
    (only (schemacs core icons) define-icon icon-string)
    (only (schemacs core rmc) read-multiple-choice)
    (only (schemacs core subr-x) when-let*)
    (only (schemacs core byte-run) make-obsolete-variable
          define-obsolete-variable-alias)
    (only (schemacs symbol-props) put)
    (only (schemacs window) display-buffer with-selected-window)
    (only (schemacs xdisp) fit-window-to-buffer)
    (only (schemacs simple) buffer-disable-undo insert-newline special-mode)
    (only (schemacs indent) *fill-prefix*)
    ;; `fill-column` is a buffer slot behind an accessor here; Elisp's
    ;; `(let ((fill-column N)) ...)` is `*fill-column-override*`, the
    ;; fill library's own spelling.
    (only (schemacs textmodes fill) fill-region *fill-column-override*)
    ;; `cdr-safe` is `subr.el`'s and answers Elisp's `(cdr nil)`; the
    ;; level-alias lookup asks it of an `assq` that may be nil.
    (only (schemacs subr) cdr-safe))

  (export display-warning lwarn warn warnings-suppress
          *customize-save-variable-function*
          warning-numeric-level warning-suppress-p
          warning-levels warning-level-aliases
          display-warning-minimum-level log-warning-minimum-level
          warning-minimum-level warning-minimum-log-level
          warning-suppress-log-types warning-suppress-types
          warning-display-at-bottom
          *warning-prefix-function* *warning-series*
          *warning-fill-prefix* warning-fill-column
          warning-type-format *warning-inhibit-types*
          delay-warning delayed-warnings-list *delayed-warnings-hook*
          collapse-delayed-warnings display-delayed-warnings)

  (begin

    (defgroup warnings ()
      "Log and display warnings."
      :version "22.1"
      :group 'lisp)
    ;; ^ GNU Emacs's `defgroup warnings` (`warnings.el:32').

    (define %message message)
    ;; ^ `message` is ALSO `display-warning`'s second parameter in
    ;; Emacs, and the C's argument order requires that name. In Elisp the
    ;; function and the variable are separate; here a parameter binding
    ;; shadows the imported procedure, so the function is kept under
    ;; `%message` for the one call inside `display-warning` - which is
    ;; exactly the bug that was in the 44-line stand-in this file used to
    ;; be (`(message ...)` applied the warning text).

    (define warning-levels
      ;; GNU Emacs's `warning-levels` (`warnings.el:37'): "List of
      ;; severity level definitions for `display-warning'." Each element
      ;; is (LEVEL STRING FUNCTION); STRING gets the type information
      ;; where its `%s' is, and the optional FUNCTION is called to get
      ;; the user's attention.
      ;;
      ;; A plain variable, as Emacs `defvar`s it. The FUNCTION slot holds
      ;; the procedure here, where Emacs holds its symbol - a function in
      ;; this tree is a value.
      ;;--------------------------------------------------------------
      (list (list ':emergency "Emergency%s: " ding)
            (list ':error "Error%s: ")
            (list ':warning "Warning%s: ")
            (list ':debug "Debug%s: ")))
    (put 'warning-levels 'risky-local-variable #t)
    ;; ^ `(put 'warning-levels 'risky-local-variable t)`
    ;; (`warnings.el:55').

    (define warning-level-aliases
      ;; GNU Emacs's `warning-level-aliases` (`warnings.el:60'): "Alist
      ;; of aliases for severity levels for `display-warning'." Kept for
      ;; compatibility with XEmacs, as the C says.
      ;;--------------------------------------------------------------
      '((emergency . :emergency)
        (error . :error)
        (warning . :warning)
        (notice . :warning)
        (info . :warning)
        (critical . :emergency)
        (alarm . :emergency)))
    (make-obsolete-variable 'warning-level-aliases 'warning-levels "28.1")
    ;; ^ `(make-obsolete-variable 'warning-level-aliases
    ;; 'warning-levels "28.1")` (`warnings.el:72').

    (define-custom warning-minimum-level ':warning
      "Minimum severity level for displaying the warning buffer.
If a warning's severity level is lower than this,
the warning is logged in the warnings buffer, but the buffer
is not immediately displayed.  See also `warning-minimum-log-level'."
      :type '(choice (const :emergency) (const :error)
                     (const :warning) (const :debug))
      :version "22.1")
    ;; ^ GNU Emacs's `warning-minimum-level` (`warnings.el:76'). A
    ;; defcustom, and a parameter here, read as
    ;; `(warning-minimum-level)`.

    (define-obsolete-variable-alias
      display-warning-minimum-level warning-minimum-level "28.1")
    ;; ^ `(define-obsolete-variable-alias 'display-warning-minimum-level
    ;; 'warning-minimum-level "28.1")` (`warnings.el:74').
    ;;
    ;; **The alias is declared after its target here**, where Emacs
    ;; declares it before: the C's `defvaralias` can name an unbound
    ;; symbol and this tree's alias shares the parameter *object*, which
    ;; must exist. The saved-value copy the C does at alias time is
    ;; therefore one-way only for a declaration that precedes its
    ;; target, which cannot arise.

    (define-custom warning-minimum-log-level ':warning
      "Minimum severity level for logging a warning.
If a warning severity level is lower than this,
the warning is completely ignored.
Value must be lower or equal than `warning-minimum-level',
because warnings not logged aren't displayed either."
      :type '(choice (const :emergency) (const :error)
                     (const :warning) (const :debug))
      :version "22.1")
    ;; ^ GNU Emacs's `warning-minimum-log-level` (`warnings.el:87').

    (define-obsolete-variable-alias
      log-warning-minimum-level warning-minimum-log-level "28.1")
    ;; ^ `(define-obsolete-variable-alias 'log-warning-minimum-level
    ;; 'warning-minimum-log-level "28.1")` (`warnings.el:85').

    (define-custom warning-suppress-log-types '()
      "List of warning types that should not be logged.
If any element of this list matches the TYPE argument to `display-warning',
the warning is completely ignored.
The element must match the first elements of TYPE.
Thus, (foo bar) as an element matches (foo bar)
or (foo bar ANYTHING...) as TYPE.
If TYPE is a symbol FOO, that is equivalent to the list (FOO),
so only the element (FOO) will match it."
      :type '(repeat (repeat symbol))
      :version "22.1")
    ;; ^ GNU Emacs's `warning-suppress-log-types` (`warnings.el:97').

    (define-custom warning-suppress-types '()
      "List of warning types not to display immediately.
If any element of this list matches the TYPE argument to `display-warning',
the warning is logged nonetheless, but the warnings buffer is
not immediately displayed.
The element must match an initial segment of the list TYPE.
Thus, (foo bar) as an element matches (foo bar)
or (foo bar ANYTHING...) as TYPE.
If TYPE is a symbol FOO, that is equivalent to the list (FOO),
so only the element (FOO) will match it.
See also `warning-suppress-log-types'."
      :type '(repeat (repeat symbol))
      :version "22.1")
    ;; ^ GNU Emacs's `warning-suppress-types` (`warnings.el:110').

    (define-custom warning-display-at-bottom #t
      "Whether to display the warning buffer at the bottom of the screen.
If this is non-nil (the default), Emacs will attempt to display the
window showing the warning buffer at the bottom of the selected
frame, whether by reusing the bottom-most window or by creating a
new window at the bottom of the frame.  The resulting window will be
scrolled to the bottom of the buffer to show the last warning message.

If the value of this variable is nil, Emacs will display the warning
buffer in some window, as determined by `display-buffer' and its
customizations.  In particular, the category designated by the
symbol `warning' can be used in `display-buffer-alist' to customize
the display of this buffer.

This option affects display of all the buffers shown by `display-warning',
including warnings from byte-compiler and native-compiler,
from `check-declare', etc."
      :type 'boolean
      :version "30.1")
    ;; ^ GNU Emacs's `warning-display-at-bottom` (`warnings.el:124').

    (define *warning-prefix-function* (make-parameter #f))
    ;; ^ GNU Emacs's `warning-prefix-function` (`warnings.el:149'):
    ;; "Function to generate warning prefixes." "The warnings buffer is
    ;; current when this function is called and the function can insert
    ;; text in it." A parameter: the C's autoload cookie is there so
    ;; programs can `let`-bind it safely.

    (define *warning-series* (make-parameter #f))
    ;; ^ GNU Emacs's `warning-series` (`warnings.el:162'): "Non-nil
    ;; means treat multiple `display-warning' calls as a series." A
    ;; parameter: `let`-bound by programs (bytecomp and ibuf-ext do) and
    ;; the C's `setq` stores the marker here.
    (put 'warning-series 'risky-local-variable #t)

    (define *warning-fill-prefix* (make-parameter #f))
    ;; ^ GNU Emacs's `warning-fill-prefix` (`warnings.el:176'):
    ;; "Non-nil means fill each warning text using this string as
    ;; `fill-prefix'." A parameter, for the reason above.

    (define warning-fill-column 78)
    ;; ^ GNU Emacs's `warning-fill-column` (`warnings.el:181'): "Value
    ;; to use for `fill-column' when filling warnings." A plain
    ;; variable - Emacs reads it beside `fill-column` and nothing binds
    ;; it.

    (define warning-type-format " (%s)")
    ;; ^ GNU Emacs's `warning-type-format` (`warnings.el:188'): "Format
    ;; for displaying the warning type in the warning message."

    (define *warning-inhibit-types* (make-parameter '()))
    ;; ^ GNU Emacs's `warning-inhibit-types` (`warnings.el:193'): "Like
    ;; `warning-suppress-log-types', but intended for programs to
    ;; let-bind." A parameter, as its own docstring says.

    (define (warning-numeric-level level)
      "Return a numeric measure of the warning severity level LEVEL."
      ;; `warnings.el:196`. The C's `(length link)` of nil is 0.
      ;;--------------------------------------------------------------
      (let* ((elt (assq level warning-levels))
             (link (memq elt warning-levels)))
        (if (pair? link) (length link) 0)))

    (define (warning-suppress-p type suppress-list)
      "Non-nil if a warning with type TYPE should be suppressed.
SUPPRESS-LIST is the list of kinds of warnings to suppress."
      ;; `warnings.el:202`.
      ;;
      ;; A symbol TYPE matches only an element `(TYPE)`; a list TYPE is
      ;; matched by an element that is an initial segment of it. The
      ;; C's `(car tem1)` of nil is nil, which is why the comparison's
      ;; no-more-elements arm tests the other side for nil too.
      ;;--------------------------------------------------------------
      (let ((some-match #f))
        (let loop ((rest (if (pair? suppress-list) suppress-list '())))
          (when (pair? rest)
            (let ((elt (car rest)))
              (if (symbol? type)
                  ;; If TYPE is a symbol, the ELT must be (TYPE).
                  (when (and (pair? elt)
                             (eq? (car elt) type)
                             (null? (cdr elt)))
                    (set! some-match #t))
                  ;; If TYPE is a list, ELT must match it or some initial
                  ;; segment of it.
                  (let inner ((tem1 type) (tem2 elt) (match #t))
                    (if (pair? tem2)
                        (inner (if (pair? tem1) (cdr tem1) '())
                               (cdr tem2)
                               (if (if (pair? tem1)
                                       (equal? (car tem1) (car tem2))
                                       (or (not (car tem2))
                                           (null? (car tem2))))
                                   match
                                   #f))
                        ;; If ELT is an initial segment of TYPE, MATCH
                        ;; is t now.
                        (when match (set! some-match #t))))))
              (loop (cdr rest))))
        some-match))

    (define-icon warnings-suppress #f
      `((emoji "⛔")
        ;; Many MS-Windows console fonts don't have good glyphs for
        ;; U+25A0. **The Windows branch cannot be taken here**:
        ;; `system-type` is `gnu/linux` in this tree and it has no
        ;; `window-system` variable, so the symbol entry is the
        ;; sunken square, as measured.
        (symbol " ■ ")
        (text " stop "))
      "Suppress warnings."
      :version "29.1"
      :help-echo "Click to suppress this warning type")
    ;; ^ GNU Emacs's `(define-icon warnings-suppress button ...)`
    ;; (`warnings.el:231'). Icon images are not carried - see
    ;; `core/icons.scm` - so the `symbol` form is what a display can
    ;; draw.

    (define *customize-save-variable-function* #f)
    ;; ^ GNU Emacs autoloads `customize-save-variable` (`cus-edit.el`):
    ;; `warnings-suppress` calls it and the autoload loads the file. This
    ;; tree has no autoload and `(schemacs cus-edit)` sits *above* this
    ;; library - it needs the widget library, and the widget library
    ;; needs this one for `display-warning` - so the call is a seam that
    ;; `cus-edit` installs as it loads, the way an autoload would have
    ;; supplied it.

    (define (warnings-suppress type)
      ;; GNU Emacs's `warnings-suppress` (`warnings.el:243`): the button
      ;; the `*Warnings*' buffer puts in front of a warning. "yes" stops
      ;; logging it entirely, "no" only stops the buffer being shown,
      ;; and both are saved for future sessions through
      ;; `customize-save-variable` - which records them for *this*
      ;; session until the custom-file writer lands (`cus-edit.scm`).
      ;;
      ;; `read-multiple-choice` answers the chosen `(CHAR NAME)` entry,
      ;; and its car is the character, which is the C's `(car ...)`.
      ;;--------------------------------------------------------------
      (let ((answer (car (read-multiple-choice
                          (format "Suppress `%s' warnings? " type)
                          (list (list #\y
                                      (format "yes, ignore `%s' warnings completely"
                                              type))
                                (list #\n "no, just disable showing them")
                                (list #\q "quit and do nothing"))))))
        (cond
         ((char=? answer #\y)
          ((or *customize-save-variable-function*
               (error "Loading `cus-edit' was needed to save the choice"))
           'warning-suppress-log-types
           (cons (if (pair? type) type (list type))
                 (or (warning-suppress-log-types) '()))))
         ((char=? answer #\n)
          ((or *customize-save-variable-function*
               (error "Loading `cus-edit' was needed to save the choice"))
           'warning-suppress-types
           (cons (if (pair? type) type (list type))
                 (or (warning-suppress-types) '()))))
         (else (message "Exiting")))))

    (define (display-warning type message . rest)
      "Display a warning message, MESSAGE.
TYPE is the warning type: either a custom group name (a symbol),
or a list of symbols whose first element is a custom group name.
\(The rest of the symbols represent subcategories, for warning purposes
only, and you can use whatever symbols you like.)

LEVEL should be either :debug, :warning, :error, or :emergency
\(but see `warning-minimum-level' and `warning-minimum-log-level').
Default is :warning.

:emergency -- a problem that will seriously impair Emacs operation soon
	      if you do not attend to it promptly.
:error     -- data or circumstances that are inherently wrong.
:warning   -- data or circumstances that are not inherently wrong,
	      but raise suspicion of a possible problem.
:debug     -- info for debugging only.

BUFFER-NAME, if specified, is the name of the buffer for logging
the warning.  By default, it is `*Warnings*'.  If this function
has to create the buffer, it disables undo in the buffer.

See the `warnings' custom group for user customization features.

See also `warning-series', `warning-prefix-function',
`warning-fill-prefix', and `warning-fill-column' for additional
programming features.

This will also display buttons allowing the user to permanently
disable automatic display of the warning or disable the warning
entirely by setting `warning-suppress-types' or
`warning-suppress-log-types' on their behalf."
      ;; `warnings.el:263`, line for line until the daemon arm (the
      ;; header names that omission).
      ;;--------------------------------------------------------------
      (let ((level (and (pair? rest) (car rest)))
            (buffer-name (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (if (not (or after-init-time noninteractive (daemonp)))
            (or (warning-suppress-p type (*warning-inhibit-types*))
                ;; Ensure warnings that happen early in the startup
                ;; sequence are visible when startup completes.
                (delay-warning type message level buffer-name))
            (begin
              (unless level
                (set! level ':warning))
              (unless buffer-name
                (set! buffer-name "*Warnings*"))
              ;; The C wraps this in `with-suppressed-warnings` only to
              ;; silence its own byte compiler about the obsolete
              ;; `warning-level-aliases`; there is no such reader here.
              (when-let* ((new (cdr-safe (assq level warning-level-aliases))))
                (warn "Warning level `%s' is obsolete; use `%s' instead"
                      level new)
                (set! level new))
              (or (< (warning-numeric-level level)
                     (warning-numeric-level (warning-minimum-log-level)))
                  (warning-suppress-p type (*warning-inhibit-types*))
                  (warning-suppress-p type (warning-suppress-log-types))
                  (let* ((typename (if (pair? type) (car type) type))
                         (old (get-buffer buffer-name))
                         (buffer (or old (get-buffer-create buffer-name)))
                         (level-info (assq level warning-levels))
                         ;; `newline` may be unbound during bootstrap in
                         ;; the C; here it always exists.
                         (newline (lambda () (insert-newline))))
                    (with-current-buffer buffer
                      ;; If we created the buffer, disable undo.
                      (unless old
                        (special-mode)
                        (set!buffer-read-only (current-buffer) #t)
                        (buffer-disable-undo))
                      (goto-char (point-max))
                      ;; The C's `(and warning-series (symbolp
                      ;; warning-series))` - a symbol there is `t` or a
                      ;; function; here it is `#t` or a procedure.
                      (let ((series (*warning-series*)))
                        (when (or (eq? series #t) (procedure? series))
                          (*warning-series* (point-marker))
                          (unless (eq? series #t)
                            (series))))
                      (parameterize ((*inhibit-read-only* #t))
                        (unless (bolp)
                          (newline))
                        (let ((start (point)))
                          ;; Don't output the button when doing batch
                          ;; compilation and similar.
                          (unless (or noninteractive (eq? type 'bytecomp))
                            (insert (buttonize (icon-string 'warnings-suppress)
                                               warnings-suppress type)
                                    " "))
                          (when (*warning-prefix-function*)
                            (set! level-info
                                  ((*warning-prefix-function*) level level-info)))
                          (insert (format (list-ref level-info 1)
                                          (format warning-type-format typename))
                                  message)
                          (newline)
                          (when (and (*warning-fill-prefix*)
                                     (not (string-search "\n" message))
                                     (not noninteractive))
                            (parameterize ((*fill-prefix* (*warning-fill-prefix*))
                                           (*fill-column-override*
                                            warning-fill-column))
                              (fill-region start (point))))
                          (let ((end (point)))
                            (when (and (markerp (*warning-series*))
                                       (eq? (marker-buffer (*warning-series*))
                                            buffer))
                              (goto-char (*warning-series*)))
                            ;; The C's `(nth 2 level-info)` of a
                            ;; two-element entry is nil.
                            (when (>= (length level-info) 3)
                              ((list-ref level-info 2)))
                            (cond
                             (noninteractive
                              ;; Noninteractively, take the text we
                              ;; inserted in the warnings buffer and print
                              ;; it. Do this unconditionally, since there
                              ;; is no way to view logged messages unless
                              ;; we output them.
                              (with-current-buffer buffer
                                (save-excursion
                                  ;; Don't include the final newline in
                                  ;; the arg to `message'.
                                  (goto-char end)
                                  (if (bolp)
                                      (forward-char -1))
                                  (%message "%s"
                                            (buffer-substring start (point))))))
                             ;; Interactively, decide whether the warning
                             ;; merits display.
                             ((or (< (warning-numeric-level level)
                                     (warning-numeric-level
                                      (warning-minimum-level)))
                                  (warning-suppress-p
                                   type (warning-suppress-types)))
                              ;; Don't display the warning.
                              #f)
                             (else
                              ;; Display immediately.
                              (warning--display-buffer buffer)))))))))))))

    (define (warning--display-buffer buffer)
      ;; GNU Emacs's `warning--display-buffer` (`warnings.el:403`):
      ;; "Display the warning buffer, and if `warning-series` names a
      ;; marker in it, put the window's start there; scroll to the last
      ;; warning when the buffer is shown at the bottom."
      ;;
      ;; The action alist's function name
      ;; (`display-buffer--maybe-at-bottom`) is not dispatched on by
      ;; this tree's one-policy `display-buffer`, but its
      ;; `window-height` entry *is* honoured by
      ;; `window--display-buffer` - which is what sizes the window to
      ;; ten lines through `fit-window-to-buffer`.
      ;;--------------------------------------------------------------
      (let ((window (display-buffer
                     buffer
                     (and (warning-display-at-bottom)
                          (list 'display-buffer--maybe-at-bottom
                                (cons 'window-height
                                      (lambda (window)
                                        (fit-window-to-buffer window 10)))
                                (cons 'category 'warning))))))
        (when (and window
                   (markerp (*warning-series*))
                   (eq? (marker-buffer (*warning-series*)) buffer))
          (set-window-start window (*warning-series*)))
        (when (and window (warning-display-at-bottom))
          (with-selected-window window
            (goto-char (point-max))
            (forward-line -1)
            (recenter -1)))
        (sit-for 0)))

    (define (lwarn type level message . args)
      "Display a warning message made from (format-message MESSAGE ARGS...).
Aside from generating the message with `format-message',
this is equivalent to `display-warning'.

TYPE is the warning type: either a custom group name (a symbol),
or a list of symbols whose first element is a custom group name.
\(The rest of the symbols represent subcategories and
can be whatever you like.)

LEVEL should be either :debug, :warning, :error, or :emergency
\(but see `warning-minimum-level' and `warning-minimum-log-level').

:emergency -- a problem that will seriously impair Emacs operation soon
	      if you do not attend to it promptly.
:error     -- invalid data or circumstances.
:warning   -- suspicious data or circumstances.
:debug     -- info for debugging only."
      ;; `warnings.el:426`.
      ;;--------------------------------------------------------------
      (display-warning type (apply format-message message args) level))

    (define (warn message . args)
      "Display a warning message made from (format-message MESSAGE ARGS...).
Aside from generating the message with `format-message',
this is equivalent to `display-warning', using
`emacs' as the type and `:warning' as the level."
      ;; `warnings.el:448`.
      ;;--------------------------------------------------------------
      (display-warning 'emacs (apply format-message message args)))

    ;;----------------------------------------------------------------
    ;; The delayed warnings (`subr.el:6462-6505')
    ;;----------------------------------------------------------------
    ;;
    ;; **Placement departure** - see the header. A warning raised before
    ;; `after-init-time` is delayed rather than displayed, so that the
    ;; window configuration is settled; `startup.scm` runs the hook just
    ;; after the init file and `after-init-hook`.

    (define delayed-warnings-list '())
    ;; ^ GNU Emacs's `delayed-warnings-list` (`subr.el:6462`): "List of
    ;; warnings to display after startup, in reverse order of their
    ;; addition." A plain variable, as Emacs `defvar`s it.

    (define (delay-warning type message . rest)
      "Display a delayed warning.
Aside from going through `delayed-warnings-list', this is equivalent
to `display-warning'."
      ;; `subr.el:6500`.
      ;;--------------------------------------------------------------
      (set! delayed-warnings-list
            (cons (list type message
                        (and (pair? rest) (car rest))
                        (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
                  delayed-warnings-list)))

    (define (collapse-delayed-warnings)
      "Remove duplicates from `delayed-warnings-list'.
Collapse identical adjacent warnings into one (plus count).
Used from `delayed-warnings-hook' (which see)."
      ;; `subr.el:6471`. The C's `(pop delayed-warnings-list)` and its
      ;; `(car delayed-warnings-list)` of nil are a pair test here.
      ;;--------------------------------------------------------------
      (let loop ((count 1) (collapsed '()))
        (if (not (pair? delayed-warnings-list))
            (set! delayed-warnings-list (reverse collapsed))
            (let ((warning (car delayed-warnings-list)))
              (set! delayed-warnings-list (cdr delayed-warnings-list))
              (if (and (pair? delayed-warnings-list)
                       (equal? warning (car delayed-warnings-list)))
                  (loop (+ count 1) collapsed)
                  (begin
                    (when (> count 1)
                      (set-cdr! warning
                                (cons (format "%s [%d times]"
                                              (list-ref warning 1) count)
                                      (cddr warning))))
                    (loop 1 (cons warning collapsed))))))))

    (define (display-delayed-warnings)
      "Display delayed warnings from `delayed-warnings-list'.
Used from `delayed-warnings-hook' (which see)."
      ;; `subr.el:6464`.
      ;;--------------------------------------------------------------
      (for-each (lambda (warning) (apply display-warning warning))
                (reverse delayed-warnings-list))
      (set! delayed-warnings-list '()))

    (define *delayed-warnings-hook*
      (make-parameter (list collapse-delayed-warnings
                           display-delayed-warnings)))
    ;; ^ GNU Emacs's `delayed-warnings-hook` (`subr.el:6487`): "Normal
    ;; hook run to process and display delayed warnings." A parameter,
    ;; like every hook here; `startup.scm` runs it with the init hook
    ;; (`startup.el:1721`).

    ))
