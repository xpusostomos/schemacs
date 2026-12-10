(define-library (schemacs core pp)
  ;; GNU Emacs's `lisp/emacs-lisp/pp.el', ported whole: the pretty
  ;; printers (`pp-28', `pp-fill', `pp-emacs-lisp-code' and the
  ;; `pp-29' dispatcher), the entry points (`pp', `pp-to-string',
  ;; `pp-buffer', `pp-display-expression') and the commands
  ;; (`pp-eval-expression', `pp-macroexpand-expression',
  ;; `pp-eval-last-sexp', `pp-macroexpand-last-sexp').
  ;;
  ;; **The printer is `print.scm`'s and the reader is Scheme's, the
  ;; recurrence of the departure `eval-expression' names.** pp prints a
  ;; value with `prin1' and reads the printed text back to reformat it;
  ;; what follows from that, each named where it shows:
  ;;
  ;;   * `print-escape-newlines' and `print-quoted', bound in the C's
  ;;     `pp--object' and `pp--insert-lisp', **have no counterpart**:
  ;;     print.scm does not carry the `print_*' variables (its own
  ;;     header says so), Guile's `write' always escapes newlines in
  ;;     strings, and a quoted form prints `(quote a)' rather than
  ;;     `'a'. The text is still readable by this tree's reader, which
  ;;     is what pp's output is for here. `pp-escape-newlines' is
  ;;     carried for the custom interface.
  ;;   * `(read (current-buffer))' is `read-from-string' over the
  ;;     buffer's text with point advanced past the datum
  ;;     (`%pp-read-from-buffer', below) - a datum is what both
  ;;     readers answer.
  ;;   * `pp--quoting-syntaxes' holds the *Scheme* reader's symbols
  ;;     (`quasiquote', `unquote', `unquote-splicing', and `syntax'
  ;;     for `#''), where Emacs's holds `backquote-backquote-symbol'
  ;;     and friends.
  ;;   * `macroexpand-1' **does not exist in Guile**, and neither does
  ;;     a public one-step expansion of psyntax macros: Guile's
  ;;     `macroexpand' answers an internal expansion record, not a
  ;;     form (measured). `pp-macroexpand-expression' and
  ;;     `pp-macroexpand-last-sexp' therefore signal, naming the gap
  ;;     (`%pp-macroexpand-1'), rather than answering something that
  ;;     is not Emacs's. Nothing in this tree calls them; transient's
  ;;     use of pp is the printer alone.
  ;;   * `elisp--eval-defun-1' (the pre-pass `pp-eval-last-sexp' runs
  ;;     before `eval', which re-runs a `defvar'/`defcustom'
  ;;     initializer) is not carried - Scheme has no `defvar', the
  ;;     same gap `elisp-mode.scm''s header names - so the form is
  ;;     evaluated as read.
  ;;   * `lexical-binding' does not exist; `pp-display-expression'
  ;;     drops the two lines that save and restore it.
  ;;   * the `(require 'edebug)' in `pp-emacs-lisp-code' is not
  ;;     carried (edebug is not ported); the `edebug-form-spec'
  ;;     properties the formatter reads are a property nothing here
  ;;     writes.
  ;;
  ;; **`pp-default-function` is declared after `pp-fill`**, a
  ;; placement departure: its standard value is the *procedure*, and
  ;; this tree's `define-custom' evaluates STANDARD when the
  ;; declaration runs (Elisp's defcustom keeps the form unread). The
  ;; name is Emacs's, unstarred, because transient.el `let'-binds it
  ;; (`transient--pp-to-file') and a ported `let' of a dynamic
  ;; variable is a `parameterize' of its name.
  ;;
  ;; **Markers coerce in Emacs's arithmetic and not in Scheme's.**
  ;; `pp-fill' hands `1+'/`1-' and `char-after' a marker (`copy-marker'),
  ;; and `scan-sexps' one too; `%pp-pos' is the
  ;; `CHECK_FIXNUM_COERCE_MARKER' those C functions apply.

  (import
    (scheme base)
    (scheme eval)
    (only (guile) most-positive-fixnum)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core byte-run) make-obsolete-variable)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs buffer)
          current-buffer with-current-buffer bufferp set!buffer-read-only
          save-current-buffer set-buffer call-with-buffer-local)
    (only (schemacs editfns)
          point point-min point-max point-marker goto-char insert
          insert-into-buffer buffer-substring buffer-string delete-region
          bolp bobp eobp eolp char-after char-before save-excursion
          save-restriction narrow-to-region
          with-restriction forward-line message format)
    (only (schemacs print)
          *standard-output* prin1 princ)
    (only (schemacs search)
          re-search-backward re-search-forward looking-at looking-at-p
          looking-back match-beginning match-end match-string
          replace-match search-backward string-match)
    (only (schemacs syntax)
          scan-sexps forward-comment skip-chars-forward skip-chars-backward
          skip-syntax-forward set-syntax-table syntax-table
          with-syntax-table)
    (only (schemacs core lisp)
          forward-sexp down-list up-list backward-up-list)
    (only (schemacs core lisp-mode)
          lisp-mode-variables lisp-indent-line indent-sexp)
    (only (schemacs progmodes elisp-mode)
          emacs-lisp-mode emacs-lisp-mode-syntax-table prin1-char)
    (only (schemacs indent)
          indent-according-to-mode indent-rigidly indent-line-function)
    (only (schemacs indentc) current-column)
    (only (schemacs textmodes fill) fill-column)
    (only (schemacs simple) count-lines)
    (only (schemacs subr)
          with-temp-buffer run-hooks plusp intern-soft
          *temp-buffer-show-function* *temp-buffer-show-hook*)
    (only (schemacs fns) proper-list-p concat string-search)
    (only (schemacs data) type-of keywordp natnump stringp)
    (only (schemacs symbol-props) get)
    (only (schemacs marker) copy-marker markerp marker-position)
    (only (schemacs character) string-width)
    (only (schemacs cmds) forward-char backward-char beginning-of-line
          end-of-line delete-char)
    (only (schemacs core cl-macs) cl-case)
    (only (schemacs core syntax-macros) progn)
    (only (schemacs core gv) decf)
    (only (schemacs button) insert-text-button)
    (only (schemacs frame)
          selected-window selected-frame select-window window-frame
          window-live-p frame-width make-frame-visible window-body-width)
    (only (schemacs window) display-buffer)
    (only (schemacs help) with-output-to-temp-buffer)
    (only (schemacs font-lock) *font-lock-verbose*)
    (only (schemacs minibuffer)
          read--expression %eval-expression-environment)
    (only (schemacs lread) read-from-string values--store-value))

  (export pp-escape-newlines pp-max-width pp-use-max-width
          indent-pp-sexp
          pp-default-function *pp--inhibit-function-formatting*
          pp--object pp--region pp-29 pp-to-string pp--within-fill-column-p
          pp-fill pp-buffer pp-28 pp pp-display-expression
          pp-insert-short-sexp pp-eval-expression pp-macroexpand-expression
          pp-last-sexp pp-eval-last-sexp pp-macroexpand-last-sexp
          pp-emacs-lisp-code pp--quoting-syntaxes
          pp--quoted-or-unquoted-form-p pp--insert-lisp pp--format-vector
          pp--format-list pp--format-function pp--format-definition
          pp--insert-binding pp--insert pp--max-width pp--indent-buffer)

  (begin

    ;;----------------------------------------------------------------
    ;; The group and the options - `pp.el:29'-`:76'
    ;;----------------------------------------------------------------

    (defgroup pp ()
      "Pretty printer for Emacs Lisp."
      :prefix "pp-"
      :group 'lisp)

    (define-custom pp-escape-newlines #t
      "Value of `print-escape-newlines' used by pp-* functions."
      ;; GNU Emacs's `pp-escape-newlines' (`pp.el:34'). **Unused
      ;; here**: the printer is `print.scm`'s, which has no
      ;; `print-escape-newlines' to bind (see the header).
      :type 'boolean)

    (define-custom pp-max-width #t
      "Max width to use when formatting.
If nil, there's no max width.  If t, use the window width.
Otherwise this should be a number."
      ;; `:38', `:version "29.1"'.
      :type '(choice (const :tag "none" nil)
                     (const :tag "window width" t)
                     number)
      :version "29.1")

    (define-custom pp-use-max-width #f
      "If non-nil, `pp'-related functions will try to fold lines.
The target width is given by the `pp-max-width' variable.
Note that this could slow down `pp' considerably when formatting
large lists."
      ;; `:47', `:version "29.1"'.
      :type 'boolean
      :version "29.1")
    (make-obsolete-variable 'pp-use-max-width 'pp-default-function "30.1")

    ;; `pp-default-function' (`:56') is after `pp-fill' - a placement
    ;; departure; see the header.

    (define *pp--inhibit-function-formatting* (make-parameter #f))
    ;; ^ GNU Emacs's `pp--inhibit-function-formatting' (`:76'): a
    ;; `defvar` `pp-29` `let`-binds, so a parameter.

    ;;----------------------------------------------------------------
    ;; The two APIs - `pp.el:89'-`:121'
    ;;----------------------------------------------------------------

    (define (pp--object object region-function)
      "Pretty-print OBJECT at point.
The prettifying is done by REGION-FUNCTION which is
called with two positions as arguments and should fold lines
within that region.  Returns the result as a string."
      ;; `:92'. The C's `print-escape-newlines`/`print-quoted`
      ;; bindings have no counterpart (header).
      ;;--------------------------------------------------------------
      (let ((beg (point)))
        (prin1 object (current-buffer))
        (region-function beg (point))))

    (define (%pp-read-from-buffer)
      ;; The C's `(read (current-buffer))' in `pp--region' and
      ;; `pp-last-sexp': one datum read, point moved past it. The
      ;; reader is Scheme's, so the datum is read from the buffer's
      ;; text and point advanced by what it consumed.
      ;;--------------------------------------------------------------
      (let ((pair (read-from-string
                   (buffer-substring (point) (point-max)))))
        (goto-char (+ (point) (cdr pair)))
        (car pair)))

    (define (pp--region beg end object-function)
      "Pretty-print the object(s) contained within BEG..END.
OBJECT-FUNCTION is called with a single object as argument
and should pretty print it at point into the current buffer."
      ;; `:104'. **The C's `(ignore-error end-of-buffer ...)' never
      ;; fires**: Emacs's `read' signals `end-of-file' when it runs
      ;; out of input (measured, with and without a narrowing), and
      ;; `end-of-file' is not `end-of-buffer'. The wrapper list is
      ;; always a cons, so the loop only ends by that error - which
      ;; means `pp-emacs-lisp-code' over a region, and `pp-29' with
      ;; `pp-use-max-width' non-nil, signal for every region in Emacs
      ;; 31.1 and in Emacs 32's source alike. The loop is copied as
      ;; it stands; the error's text is the Scheme reader's.
      ;;--------------------------------------------------------------
      (save-excursion
        (with-restriction beg end
          (goto-char (point-min))
          (let loop ()
            (forward-comment (point-max))
            (let ((b (point))
                  (object (list (%pp-read-from-buffer))))
              (when (pair? object)
                (delete-region b (point))
                (object-function (car object))
                (loop)))))))

    (define (%pp-pos thing)
      ;; Emacs's `CHECK_FIXNUM_COERCE_MARKER`: `1+`, `1-`,
      ;; `char-after` and `scan-sexps` take a marker in the C and
      ;; here do not.
      ;;--------------------------------------------------------------
      (if (markerp thing) (marker-position thing) thing))

    (define (%pp-nil? x)
      ;; Emacs's nil test, where the value can be either of this
      ;; tree's two empties. Used on the values `get` answers and on
      ;; `(car sexp)` where the list may have ended.
      ;;--------------------------------------------------------------
      (or (not x) (null? x)))

    (define-command (pp-29 beg-or-sexp . rest)
      "Prettify the current region with printed representation of a Lisp object.
Uses the pretty-printing algorithm that was standard in Emacs 29,
which, depending on `pp-use-max-width', will either use `pp-28'
or `pp-emacs-lisp-code'."
      ;; `:124'.
      ;;--------------------------------------------------------------
      (interactive "r")
      (let ((end (and (pair? rest) (car rest))))
        (if (pp-use-max-width)
            (parameterize ((*pp--inhibit-function-formatting* #t))
              (pp-emacs-lisp-code beg-or-sexp end))
            (pp-28 beg-or-sexp end))))

    (define (pp-to-string object . rest)
      "Return a string containing the pretty-printed representation of OBJECT.
OBJECT can be any Lisp object.  Quoting characters are used as needed
to make output that `read' can handle, whenever this is possible.
Optional argument PP-FUNCTION overrides `pp-default-function'."
      ;; `:135'.
      ;;--------------------------------------------------------------
      (let ((pp-function (and (pair? rest) (car rest))))
        (with-temp-buffer
          (lisp-mode-variables #f)
          (set-syntax-table emacs-lisp-mode-syntax-table)
          ((or pp-function (pp-default-function)) object)
          ;; Preserve old behavior of (usually) finishing with a
          ;; newline.
          (unless (bolp) (insert "\n"))
          (buffer-string))))

    (define (pp--within-fill-column-p)
      "Return non-nil if point is within `fill-column'."
      ;; `:148'.
      ;;--------------------------------------------------------------
      (and (save-excursion
             (re-search-backward
              "^\\|\n" (max (point-min) (- (point) (fill-column))) #t))
           (<= (current-column) (fill-column))))

    (define-command (pp-fill beg . rest)
      "Break lines in Lisp code between BEG and END so it fits within `fill-column'.
Presumes the current buffer has syntax and indentation properly
configured for that.
Designed under the assumption that the region occupies a single line,
tho it should also work if that's not the case.
Can also be called with a single argument, in which case
it inserts and pretty-prints that arg at point."
      ;; `:158'.
      ;;--------------------------------------------------------------
      (interactive "r")
      (let ((end (and (pair? rest) (car rest))))
        (if (not end)
            (pp--object beg pp-fill)
            (begin
              (goto-char beg)
              (let* ((end (copy-marker end #t))
                     (avoid-unbreakable
                      (lambda ()
                        (and (memv (char-before) (list #\# #\s #\f))
                             (memv (char-after) (list #\[ #\())
                             (looking-back "#[sf]?" (- (point) 2))
                             (goto-char (match-beginning 0)))))
                     (newline
                      (lambda ()
                        (skip-chars-forward ")]}")
                        (unless (save-excursion
                                  (skip-chars-forward " \t") (eolp))
                          (avoid-unbreakable)
                          (insert "\n")
                          (indent-according-to-mode)))))
                (let loop ()
                  (when (begin (forward-comment (point-max))
                               ;; Emacs's `<` coerces the marker END;
                               ;; Scheme's does not.
                               (< (point) (%pp-pos end)))
                    (let ((beg (point))
                          (paired
                           ;; An `if`, not a `when`: a `when` whose
                           ;; test fails answers the *unspecified*
                           ;; value, which is true, and it would reach
                           ;; `scan-sexps` as a position.
                           (if (looking-at
                                "['`,#]*[[:alpha:]^]*\\([({[\"]\\)")
                               (match-beginning 1)
                               #f)))
                      ;; Go to the end of the sexp.
                      (goto-char
                       (or (scan-sexps (%pp-pos (or paired (point))) 1)
                           (%pp-pos end)))
                      (unless
                          (and
                           ;; The sexp is all on a single line.
                           (save-excursion
                             (not (search-backward "\n" beg #t)))
                           ;; And its end is within `fill-column'.
                           (or (pp--within-fill-column-p)
                               ;; If the end of the sexp is beyond
                               ;; `fill-column', try to move the sexp
                               ;; to its own line.
                               (and
                                (save-excursion
                                  (goto-char beg)
                                  ;; We skip backward over open parens
                                  ;; because cutting the line right
                                  ;; after an open paren does not help
                                  ;; reduce the indentation depth.
                                  ;; Similarly, we prefer to cut
                                  ;; before a "." than after it
                                  ;; because it reduces the indentation
                                  ;; depth.
                                  (let while ()
                                    (when (begin
                                            (avoid-unbreakable)
                                            (let ((pos (point)))
                                              (skip-chars-backward
                                               " \t({[',.")
                                              (let move ()
                                                (when (and
                                                       (memv (char-after)
                                                             (list #\. #\{))
                                                       (not (memv
                                                             (char-before)
                                                             (list #f #\newline
                                                                   #\) #\"
                                                                   #\]))))
                                                  (forward-char 1)
                                                  (move)))
                                              (not (= pos (point)))))
                                      (while)))
                                  (if (bolp)
                                      ;; The sexp already starts on its
                                      ;; own line.
                                      (begin (goto-char beg) #f)
                                      (begin
                                        (set! beg (copy-marker beg #t))
                                        (when paired
                                          (set! paired
                                                (copy-marker paired #t)))
                                        ;; We could try to undo this
                                        ;; insertion if it doesn't
                                        ;; reduce the indentation depth,
                                        ;; but I'm not sure it's worth
                                        ;; the trouble.
                                        (insert "\n")
                                        (indent-according-to-mode)
                                        #t)))
                                ;; Check again if we moved the whole
                                ;; exp to a new line.
                                (pp--within-fill-column-p))))
                        ;; The sexp is spread over several lines,
                        ;; and/or its end is (still) beyond
                        ;; `fill-column'.
                        (when (and paired
                                   (not (char=?
                                         #\"
                                         (char-after (%pp-pos paired)))))
                          ;; The sexp has sub-parts, so let's try and
                          ;; spread them over several lines.
                          (save-excursion
                            (goto-char beg)
                            (when (looking-at
                                   "(\\([^][()\" \t\n;']+\\)")
                              ;; Inside an expression of the form (SYM
                              ;; ARG1 ARG2 ... ARGn) where SYM has a
                              ;; `lisp-indent-function' property that's
                              ;; a number, insert a newline after the
                              ;; corresponding ARGi, because it tends
                              ;; to lead to more natural and less
                              ;; indented code.
                              (let* ((sym (intern-soft (match-string 1)))
                                     (lif (and sym
                                               (get sym
                                                    'lisp-indent-function))))
                                (if (eq? lif 'defun) (set! lif 2))
                                (when (natnump lif)
                                  (goto-char (match-end 0))
                                  ;; Do nothing if there aren't enough
                                  ;; args.
                                  (guard (e (#t #f))
                                    (forward-sexp lif)
                                    (newline))))))
                          (save-excursion
                            (pp-fill (+ 1 (%pp-pos paired))
                                     (- (%pp-pos (point)) 1))))
                        ;; Now the sexp either ends beyond
                        ;; `fill-column' or is spread over several lines
                        ;; (or both).  Either way, the rest of the line
                        ;; should be moved to its own line.
                        (newline)))
                    (loop))))))))

    ;; `pp-default-function` (`:56') - after `pp-fill` (see the
    ;; header).
    (define-custom pp-default-function pp-fill
      "Function that `pp' should dispatch to for pretty printing.
That function can be called in one of two ways:
- with a single argument, which it should insert and pretty-print at point.
- with two arguments which delimit a region containing Lisp sexps
  which should be pretty-printed.
In both cases, the function can presume that the buffer is setup for
Lisp syntax."
      :type '(choice
              (const :tag "Fit within `fill-column'" pp-fill)
              (const :tag "Emacs<29 algorithm, fast and good enough" pp-28)
              (const :tag "Work hard for code (slow on large inputs)"
                     pp-emacs-lisp-code)
              (const :tag "Work hard for code if `pp-use-max-width' non-nil, else as in Emacs<29"
                     pp-29)
              (function :tag "Custom function"))
      :version "30.1")

    (define-command (pp-buffer)
      "Prettify the current buffer with printed representation of a Lisp object."
      ;; `:261'.
      ;;--------------------------------------------------------------
      (interactive '())
      ;; The old code used `indent-sexp' which mostly works "anywhere",
      ;; so let's make sure we also work right in buffers that aren't
      ;; setup specifically for Lisp.
      (if (and (eq? (syntax-table) emacs-lisp-mode-syntax-table)
               (eq? (indent-line-function) lisp-indent-line))
          ((pp-default-function) (point-min) (point-max))
          (with-syntax-table
            emacs-lisp-mode-syntax-table
            (lambda ()
              ;; The C's `(let ((indent-line-function
              ;; #'lisp-indent-line)) ...)': `indent-line-function` is
              ;; a buffer-local here, and a `let` of its name would
              ;; shadow the reader instead of binding it.
              (call-with-buffer-local
               'indent-line-function lisp-indent-line
               (lambda ()
                 ((pp-default-function) (point-min) (point-max)))))))
      ;; Preserve old behavior of (usually) finishing with a newline
      ;; and with point at BOB.
      (goto-char (point-max))
      (unless (bolp) (insert "\n"))
      (goto-char (point-min)))

    (define-command (pp-28 beg . rest)
      "Prettify the current region with printed representation of a Lisp object.
Uses the pretty-printing algorithm that was standard before Emacs 30.
Non-interactively can also be called with a single argument, in which
case that argument will be inserted pretty-printed at point."
      ;; `:279'.
      ;;--------------------------------------------------------------
      (interactive "r")
      (let ((end (and (pair? rest) (car rest))))
        (if (not end)
            (pp--object beg pp-29)
            (with-restriction beg end
              (goto-char (point-min))
              (let loop ()
                (unless (eobp)
                  (cond
                   ((guard (e (#t #f)) (down-list 1) #t)
                    (save-excursion
                      (backward-char 1)
                      (skip-chars-backward "'`#^")
                      (when (and (not (bobp))
                                 (memv (char-before)
                                       (list #\space #\tab #\newline)))
                        (delete-region
                         (point)
                         (begin (skip-chars-backward " \t\n") (point)))
                        (insert "\n"))))
                   ((guard (e (#t #f)) (up-list 1) #t)
                    (skip-syntax-forward ")")
                    (delete-region
                     (point)
                     (begin (skip-chars-forward " \t\n") (point)))
                    (insert "\n"))
                   (else (goto-char (point-max))))
                  (loop)))
              (goto-char (point-min))
              (indent-sexp)))))

    (define (pp object . rest)
      "Output the pretty-printed representation of OBJECT, any Lisp object.
Quoting characters are printed as needed to make output that `read'
can handle, whenever this is possible.

Uses the pretty-printing code specified in `pp-default-function'.

Output stream is STREAM, or value of `standard-output' (which see)."
      ;; `:310'.
      ;;--------------------------------------------------------------
      (let ((stream (or (and (pair? rest) (car rest)) (*standard-output*))))
        (cond
         ((and (eq? stream (current-buffer))
               ;; Make sure the current buffer is setup sanely.
               (eq? (syntax-table) emacs-lisp-mode-syntax-table)
               (eq? (indent-line-function) lisp-indent-line))
          ;; Skip the buffer->string->buffer middle man.
          ((pp-default-function) object)
          ;; Preserve old behavior of (usually) finishing with a
          ;; newline.
          (unless (bolp) (insert "\n")))
         (else
          ;; `save-current-buffer` is a procedure of a thunk here, where
          ;; Emacs's macro takes the body.
          (save-current-buffer
           (lambda ()
             (when (bufferp stream) (set-buffer stream))
             (let ((begin (point))
                   (cols (current-column)))
               (princ (pp-to-string object) (or stream (*standard-output*)))
               (when (and (> cols 0) (bufferp stream))
                 (indent-rigidly begin (point) cols)))))))))

    (define (pp-display-expression expression out-buffer-name . rest)
      "Prettify and display EXPRESSION in an appropriate way, depending on length.
If LISP, format with `pp-emacs-lisp-code'; use `pp' otherwise.

If a temporary buffer is needed for representation, it will be named
after OUT-BUFFER-NAME."
      ;; `:338'. `lexical-binding` is not carried (header).
      ;;--------------------------------------------------------------
      (let ((lisp (and (pair? rest) (car rest))))
        (let ((old-show-function (*temp-buffer-show-function*)))
          ;; Use this function to display the buffer. This function
          ;; either decides not to display it at all or displays it in
          ;; the usual way.
          (parameterize
              ((*temp-buffer-show-function*
                (lambda (buf)
                  (with-current-buffer buf
                    (goto-char (point-min))
                    (end-of-line 1)
                    (if (or (< (+ 1 (point)) (point-max))
                            (>= (- (point) (point-min))
                                (frame-width (selected-frame))))
                        ;; The C's `(let ((temp-buffer-show-function
                        ;; old-show-function) ...)') covers the
                        ;; `display-buffer` call too.
                        (parameterize
                            ((*temp-buffer-show-function*
                              old-show-function))
                          (let ((old-selected (selected-window))
                                (window (display-buffer buf)))
                            ;; expected by some hooks ...
                            (goto-char (point-min))
                            (make-frame-visible (window-frame window))
                            (dynamic-wind
                              (lambda () #f)
                              (lambda ()
                                (select-window window)
                                (run-hooks (*temp-buffer-show-hook*)))
                              (lambda ()
                                (when (window-live-p old-selected)
                                  (select-window old-selected))))))
                        (message "%s"
                                 (buffer-substring (point-min)
                                                   (point))))))))
            (with-output-to-temp-buffer out-buffer-name
              (if lisp
                  (with-current-buffer (*standard-output*)
                    (pp-emacs-lisp-code expression))
                  (pp expression))
              (with-current-buffer (*standard-output*)
                (emacs-lisp-mode)
                ;; The C's `(setq lexical-binding lexical)' is not
                ;; carried (header).
                (set!buffer-read-only (current-buffer) #f)
                (parameterize ((*font-lock-verbose* #f))
                  #f)))))))

    (define (pp-insert-short-sexp sexp . rest)
      "Insert a short description of SEXP in the current buffer.
WIDTH is the maximum width to use for it and it defaults to the
space available between point and the window margin."
      ;; `:379'.
      ;;--------------------------------------------------------------
      (let ((width (and (pair? rest) (car rest))))
        (let ((printed (format "%S" sexp)))
          (if (and (not (string-search "\n" printed))
                   (<= (string-width printed)
                       (or width
                           (- (window-body-width (selected-window))
                              (current-column)))))
              (insert printed)
              (insert-text-button
               "[Show]"
               'follow-link #t
               'action (lambda ignore-args
                         ;; FIXME: Why "eval output"?
                         (pp-display-expression sexp "*Pp Eval Output*"))
               'help-echo
               "mouse-2, RET: pretty print value in another buffer")))))

    (define-command (pp-eval-expression expression . rest)
      "Evaluate EXPRESSION and pretty-print its value.
Also add the value to the front of the list in the variable `values'.
When called interactively, read an Emacs Lisp expression.
With a prefix argument (when called from Lisp, with optional argument
INSERT-VALUE non-nil), insert the value into the current buffer instead
of displaying it in the echo area or a temporary buffer."
      ;; `:397'. The evaluator is Scheme's (header).
      ;;--------------------------------------------------------------
      (interactive (list (read--expression "Eval: ") (current-prefix-arg)))
      (let ((insert-value (and (pair? rest) (car rest))))
        (message "Evaluating...")
        (let ((result (eval expression (%eval-expression-environment))))
          (values--store-value result)
          (if insert-value
              ;; The C's `(let (deactivate-mark) ...)'.
              (call-with-buffer-local
               'deactivate-mark #f
               (lambda () (insert (pp-to-string result))))
              (pp-display-expression result "*Pp Eval Output*"
                                     (pp-use-max-width))))))

    (define (%pp-macroexpand-1 form)
      ;; Emacs's `macroexpand-1' expands one macro step through its
      ;; obarray. **Not carried**: Guile's macro table is psyntax's
      ;; and has no public one-step expansion - its `macroexpand`
      ;; answers an internal expansion record, not a form (measured).
      ;; The two commands signal, naming the gap, rather than answer
      ;; something that is not Emacs's. Transient's use of pp is the
      ;; printer alone.
      ;;--------------------------------------------------------------
      (error "macroexpand-1 is not available for Scheme forms: ~s" form))

    (define-command (pp-macroexpand-expression expression)
      "Macroexpand EXPRESSION and pretty-print its value."
      ;; `:415'. `macroexpand-1' is not carried (header).
      ;;--------------------------------------------------------------
      (interactive (list (read--expression "Macroexpand: ")))
      (pp-display-expression (%pp-macroexpand-1 expression)
                             "*Pp Macroexpand Output*"
                             (pp-use-max-width)))

    (define (pp-last-sexp)
      "Read sexp before point.  Ignore leading comment characters."
      ;; `:422'. `with-syntax-table` is a procedure of a thunk here.
      ;;--------------------------------------------------------------
      (with-syntax-table
        emacs-lisp-mode-syntax-table
        (lambda ()
          (let ((pt (point)))
            (save-excursion
              (forward-sexp -1)
              ;; Make `pp-eval-last-sexp' work the same way
              ;; `eval-last-sexp' does.
              (when (looking-at ",@?")
                (goto-char (match-end 0)))
              (car
               (read-from-string
                ;; If first line is commented, ignore all leading
                ;; comments:
                (if (save-excursion (beginning-of-line)
                                    (looking-at-p "[ \t]*;"))
                    (let ((exp (buffer-substring (point) pt))
                          (start #f))
                      (let loop ()
                        (when (string-match "\n[ \t]*;+" exp start)
                          (set! start (+ 1 (match-beginning 0)))
                          (set! exp (concat (substring exp 0 start)
                                            (substring exp (match-end 0))))
                          (loop)))
                      exp)
                    (buffer-substring (point) (point-max))))))))))

    (define-command (pp-eval-last-sexp arg)
      "Run `pp-eval-expression' on sexp before point.
With ARG, pretty-print output into current buffer.
Ignores leading comment characters."
      ;; `:445'. `elisp--eval-defun-1` and `macroexpand` are not
      ;; carried (header), so the form is evaluated as read.
      ;;--------------------------------------------------------------
      (interactive "P")
      (let ((form (pp-last-sexp)))
        (if arg
            (insert (pp-to-string
                     (eval form (%eval-expression-environment))))
            (pp-eval-expression form))))

    (define-command (pp-macroexpand-last-sexp arg)
      "Run `pp-macroexpand-expression' on sexp before point.
With ARG, pretty-print output into current buffer.
Ignores leading comment characters."
      ;; `:458'. `macroexpand-1` is not carried (header).
      ;;--------------------------------------------------------------
      (interactive "P")
      (let ((form (pp-last-sexp)))
        (if arg
            (insert (pp-to-string (%pp-macroexpand-1 form)))
            (pp-macroexpand-expression form))))

    (define (pp-emacs-lisp-code sexp . rest)
      "Insert SEXP into the current buffer, formatted as Emacs Lisp code.
Use the `pp-max-width' variable to control the desired line length.
Note that this could be slow for large SEXPs.
Can also be called with two arguments, in which case they're taken to be
the bounds of a region containing Lisp code to pretty-print."
      ;; `:468'. The `(require 'edebug)` is not carried (header).
      ;;--------------------------------------------------------------
      (let ((end (and (pair? rest) (car rest))))
        (if end
            (pp--region sexp end pp-emacs-lisp-code)
            (let ((obuf (current-buffer)))
              (with-temp-buffer
                (emacs-lisp-mode)
                (pp--insert-lisp sexp)
                (insert "\n")
                (goto-char (point-min))
                (indent-sexp)
                (let loop ()
                  (when (re-search-forward " +$" #f #t)
                    (replace-match "")
                    (loop)))
                (insert-into-buffer obuf))))))

    (define pp--quoting-syntaxes
      ;; GNU Emacs's `pp--quoting-syntaxes' (`:487'). Emacs's reader
      ;; symbols are `backquote-backquote-symbol' and its siblings;
      ;; the Scheme reader answers `quasiquote', `unquote' and
      ;; `unquote-splicing', and `#'` reads as `(syntax ...)'.
      (list (cons 'quote "'")
            (cons 'syntax "#'")
            (cons 'quasiquote "`")
            (cons 'unquote ",")
            (cons 'unquote-splicing ",@")))

    (define (pp--quoted-or-unquoted-form-p cons)
      ;; Return non-nil when CONS has one of the forms 'X, `X, ,X or ,@X
      ;; `:494'.
      ;;--------------------------------------------------------------
      (let ((head (car cons)))
        (and (symbol? head)
             (assq head pp--quoting-syntaxes)
             (let ((rest (cdr cons)))
               (and (pair? rest) (null? (cdr rest)))))))

    (define (pp--insert-lisp sexp)
      ;; `:502'.
      ;;--------------------------------------------------------------
      (cl-case (type-of sexp)
        ((vector) (pp--format-vector sexp))
        ((cons)
         (cond
          ((pair? (cdr sexp))
           (let ((head (car sexp)))
             (if (and (null? (cddr sexp))
                      (assq head pp--quoting-syntaxes))
                 (begin
                   (insert (cdr (assq head pp--quoting-syntaxes)))
                   (pp--insert-lisp (cadr sexp)))
                 (pp--format-list sexp))))
          (else (pp--format-list sexp))))
        ((integer)
         ;; Print some of the smaller integers as characters, perhaps?
         (if (<= 48 sexp 122)
             (princ (prin1-char sexp) (current-buffer))
             (prin1 sexp (current-buffer))))
        ((string)
         ;; The C's `(let ((print-escape-newlines t)) (prin1 ...))` -
         ;; the variable has no counterpart (header).
         (prin1 sexp (current-buffer)))
        (otherwise (prin1 sexp (current-buffer)))))

    (define (pp--format-vector sexp)
      ;; `:526'.
      ;;--------------------------------------------------------------
      (insert "[")
      (do ((i 0 (+ i 1)))
          ((>= i (vector-length sexp)))
        (pp--insert (and (> i 0) " ") (vector-ref sexp i)))
      (insert "]"))

    (define (pp--format-list sexp . rest)
      ;; `:533'.
      ;;--------------------------------------------------------------
      (let ((start (and (pair? rest) (car rest))))
        (if (not (let ((head (car sexp)))
                   (or (*pp--inhibit-function-formatting*)
                       (not (symbol? head))
                       (keywordp head)
                       (call/cc
                        (lambda (throw)
                          (let loop ((l sexp))
                            (cond
                             ((%pp-nil? l) #f)
                             ((not (pair? l))
                              ;; SEXP is a dotted list.
                              (throw #t))
                             ;; Does SEXP have a form like
                             ;; (ELT... . ,X) ?
                             ((pp--quoted-or-unquoted-form-p l)
                              (throw #t))
                             (else (loop (cdr l))))))))))
            (pp--format-function sexp)
            (begin
              (insert "(")
              (pp--insert start (car sexp))
              (set! sexp (cdr sexp))
              (let loop ()
                (unless (%pp-nil? sexp)
                  (if (pair? sexp)
                      (if (not (pp--quoted-or-unquoted-form-p sexp))
                          (begin
                            (pp--insert " " (car sexp))
                            (set! sexp (cdr sexp)))
                          (begin
                            (pp--insert " . " sexp)
                            (set! sexp #f)))
                      (begin
                        (pp--insert " . " sexp)
                        (set! sexp #f)))
                  (loop)))
              (insert ")")))))

    (define (pp--format-function sexp)
      ;; `:561'.
      ;;--------------------------------------------------------------
      (let* ((sym (car sexp))
             (edebug (get sym 'edebug-form-spec))
             (indent (get sym 'lisp-indent-function))
             (doc (get sym 'doc-string-elt)))
        (when (eq? indent 'defun)
          (set! indent 2))
        ;; We probably want to keep all the elements before the doc
        ;; string on a single line.
        (unless (%pp-nil? doc)
          (set! indent (- doc 1)))
        ;; Special-case closures -- these shouldn't really exist in
        ;; actual source code, so there's no indentation information.
        ;; But make them output slightly better.
        (when (and (%pp-nil? indent)
                   (eq? sym 'closure))
          (set! indent 0))
        (pp--insert "(" sym)
        (set! sexp (cdr sexp))
        ;; Get the first entries on the first line.
        (if (%pp-nil? indent)
            (let ((prev 0))
              (let loop ()
                (unless (%pp-nil? sexp)
                  (let ((start (point)))
                    ;; Don't put sexps on the same line as a multi-line
                    ;; sexp preceding it.
                    (pp--insert (if (> prev 1) "\n" " ") (car sexp))
                    (set! sexp (cdr sexp))
                    (set! prev (count-lines start (point))))
                  (loop))))
            (pp--format-definition sexp indent edebug))
        (insert ")")))

    (define (pp--format-definition sexp indent edebug)
      ;; `:593'.
      ;;--------------------------------------------------------------
      (let loop ()
        (when (and (plusp indent) (pair? sexp))
          (insert " ")
          ;; We don't understand all the edebug specs.
          (unless (pair? edebug)
            (set! edebug #f))
          (if (and (pair? edebug)
                   (pair? (car edebug))
                   (eq? (car (car edebug)) '&rest)
                   (proper-list-p (car sexp)))
              (begin
                (pp--insert-binding (car sexp))
                (set! sexp (cdr sexp)))
              (begin
                (if (%pp-nil? (car sexp))
                    (insert "()")
                    (pp--insert-lisp (car sexp)))
                (set! sexp (cdr sexp))))
          (set! edebug (if (pair? edebug) (cdr edebug) #f))
          (decf indent)
          (loop)))
      (when (and (pair? sexp) (stringp (car sexp)))
        (insert "\n")
        (prin1 (car sexp) (current-buffer))
        (set! sexp (cdr sexp)))
      ;; Then insert the rest with line breaks before each form.
      (let loop ()
        (when (pair? sexp)
          (insert "\n")
          (if (keywordp (car sexp))
              (begin
                (pp--insert-lisp (car sexp))
                (set! sexp (cdr sexp))
                (when (pair? sexp)
                  (pp--insert " " (car sexp))
                  (set! sexp (cdr sexp))))
              (begin
                (pp--insert-lisp (car sexp))
                (set! sexp (cdr sexp))))
          (loop))))

    (define (pp--insert-binding sexp)
      ;; `:623'.
      ;;--------------------------------------------------------------
      (insert "(")
      (let loop ()
        (when (pair? sexp)
          (if (pair? (car sexp))
              ;; Newlines after each (...) binding.
              (begin
                (pp--insert-lisp (car sexp))
                (when (pair? (cdr sexp))
                  (insert "\n")))
              ;; Keep plain symbols on the same line.
              (pp--insert " " (car sexp)))
          (set! sexp (cdr sexp))
          (loop)))
      (insert ")"))

    (define (pp--insert delim . things)
      ;; `:637'.
      ;;--------------------------------------------------------------
      (let ((start (if (markerp delim)
                       (let ((m delim))
                         (set! delim #f)
                         m)
                       (point-marker))))
        (when delim
          (insert delim))
        (for-each pp--insert-lisp things)
        ;; We need to indent what we have so far to see if we have to
        ;; fold.
        (pp--indent-buffer)
        (when (> (current-column) (pp--max-width))
          (save-excursion
            (goto-char start)
            (unless (looking-at "[ \t]+$")
              (insert "\n"))
            (pp--indent-buffer)
            (goto-char (point-max))
            ;; If we're still too wide, then go up one step and try to
            ;; insert a newline there.
            (when (> (current-column) (pp--max-width))
              ;; The C's `(condition-case () BODY (:success ...)
              ;; (error nil))' - a normal return runs the success
              ;; form, an error does nothing.
              (guard (e (#t #f))
                (backward-up-list 1)
                (when (and (not (bobp)) (looking-back " " 2))
                  (insert "\n"))))))))

    (define (pp--max-width)
      ;; `:665'.
      ;;--------------------------------------------------------------
      (let ((max-width (pp-max-width)))
        (cond ((number? max-width) max-width)
              ((%pp-nil? max-width) most-positive-fixnum)
              ((eq? max-width #t)
               (window-body-width (selected-window)))
              (else
               (error "Invalid pp-max-width value: ~a" max-width)))))

    (define (pp--indent-buffer)
      ;; `:675'.
      ;;--------------------------------------------------------------
      (goto-char (point-min))
      (let loop ()
        (unless (eobp)
          (lisp-indent-line)
          (forward-line 1)
          (loop))))

    (define-command (indent-pp-sexp arg)
      "Indent each line of the list starting just after point, or prettyprint it.
A prefix argument specifies pretty-printing."
      ;; `lisp-mode.el:1503'. A placement departure: Emacs has it in
      ;; `lisp-mode.el`, whose library here is below `pp.el` (this
      ;; library imports `indent-sexp` from it and `pp-buffer` is here),
      ;; so the command lives beside the pretty-printer it drives.
      ;;--------------------------------------------------------------
      (interactive (list (current-prefix-arg)))
      (when arg
        (save-excursion
          (save-restriction
            (narrow-to-region (point) (progn (forward-sexp 1) (point)))
            (pp-buffer)
            (goto-char (point-max))
            (if (char=? (char-before) #\newline)
                (delete-char -1)))))
      (indent-sexp))



    ))
