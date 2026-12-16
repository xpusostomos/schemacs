(define-library (schemacs eshell esh-arg)
  ;; GNU Emacs's `lisp/eshell/esh-arg.el' in the file's order:
  ;; argument parsing, hooks and special `#<...>' references.
  ;;
  ;; Named departures (the full list is in DEPARTURES.md):
  ;;
  ;;   * Emacs's dynamic parsing state (`eshell-current-argument' and
  ;;     friends) are parameters, named `*...*'; other modules
  ;;     `parameterize' them.
  ;;   * A `defcustom' that other modules `setq-local' is a starred
  ;;     parameter plus a buffer-local accessor pair under Emacs's name
  ;;     (`eshell-special-chars-inside-quoting' and `-outside-`).
  ;;     `eshell-special-ref-alist' is a buffer-local accessor pair over a
  ;;     plain global default, and the default is built after the
  ;;     creation/insertion/completion procedures it names are defined.
  ;;   * `eshell-special-ref-alist' stores procedures where Emacs stores
  ;;     function names (the tree has no function obarray).
  ;;   * The three regexp cache variables cannot share their Emacs
  ;;     `defsubst' names with the functions in a Lisp-1; the caches are
  ;;     buffer-local slots keyed by the function's Emacs name.
  ;;   * `eshell-parse-argument-hook' is a hook parameter and its standard
  ;;     list of procedures is installed after the definitions, since a
  ;;     `define-custom' evaluates its standard when declared.
  ;;   * `eshell-term-as-value' (esh-cmd.el) is `*eshell-term-as-value-function*'
  ;;     until `esh-cmd' installs it.
  ;;   * Option and switch data use Scheme characters; `rx' takes
  ;;     integers as its Emacs character codes, so lists are converted
  ;;     with `char->integer'.  `eshell-arg-mode' and its keymap are
  ;;     defined after the commands they bind (a binding is a value here).
  ;;   * `pcomplete-exit-function' advice is a wrapper procedure stored
  ;;     back into the parameter `*pcomplete-exit-function*'.
  ;;   * `func-arity' is `(schemacs eval)'s.
  ;;--------------------------------------------------------------

  (import
    (scheme base)
    (only (guile) catch throw syntax-case syntax quasisyntax while)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core byte-run) make-obsolete)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs core subr-x) if-let*)
    (only (schemacs core syntax-macros) when-e unless-e cond-e push dolist)
    (only (schemacs core cl-macs) cl-assert)
    (only (schemacs core rx) rx rx-to-string)
    (only (schemacs keymap) defvar-keymap)
    (only (schemacs character) char-to-string)
    (only (schemacs data) listp number-to-string string-to-number)
    (only (schemacs fns)
          concat mapcar mapconcat %length length> %assq nth nthcdr nconc nreverse)
    (only (schemacs subr)
          flatten-tree copy-tree user-error delete-dups delq car-safe
          butlast last
          with-silent-modifications add-hook remove-hook
          run-hook-with-args-until-success string-prefix-p)
    (only (schemacs editfns)
          point point-min point-max goto-char insert char-after
          char-before buffer-substring buffer-substring-no-properties
          format format-message save-excursion save-restriction
          narrow-to-region insert-and-inherit delete-region eobp
          propertize)
    (only (schemacs cmds) forward-char)
    (only (schemacs search)
          string-match looking-at looking-at-p match-end match-beginning
          match-string replace-match re-search-forward save-match-data)
    (only (schemacs textprop)
          add-text-properties remove-text-properties
          set-text-properties)
    (only (schemacs buffer)
          current-buffer get-buffer-create buffer-local-value
          set-buffer-local-value! buffer-name buffer-list)
    (only (schemacs marker) make-marker set-marker)
    (only (schemacs minibuffer) completing-read format-prompt)
    (only (schemacs command) define-command call-interactively)
    (only (schemacs pcomplete)
          pcomplete-actual-arg pcomplete-begin pcomplete-arg
          pcomplete-here pcomplete-parse-arguments
          pcomplete-default-exit-function
          *pcomplete-exit-function* *pcomplete-args*
          *pcomplete-begins* *pcomplete-last* *pcomplete-index*
          pcomplete-expand-before-complete
          *pcomplete-try-first-hook*)
    (only (schemacs eval) func-arity)
    (only (schemacs eshell esh-util)
          eshell-stringify eshell-stringify-list
          eshell--numeric-string-p eshell-mark-numeric-string
          eshell-find-delimiter eshell-debug-command
          eshell-number-regexp eshell-integer-regexp
          eshell-with-temp-command)
    (only (schemacs eshell esh-module) eshell-using-module))

  (export
   eshell-arg-load-hook
   *eshell-delimiter-argument-list*
   *eshell-special-chars-inside-quoting*
   eshell-special-chars-inside-quoting
   set!eshell-special-chars-inside-quoting
   *eshell-special-chars-outside-quoting*
   eshell-special-chars-outside-quoting
   set!eshell-special-chars-outside-quoting
   eshell-parse-argument-hook
   eshell-special-ref-alist set!eshell-special-ref-alist
   *eshell-special-ref-default*
   *eshell-term-as-value-function*
   *eshell-current-argument* *eshell-current-modifiers*
   *eshell-arg-listified* *eshell-nested-argument*
   *eshell-current-quoted* *eshell-current-argument-plain*
   eshell-arg-mode-map eshell-arg-mode
   eshell-arg-delimiter
   eshell-escape-arg
   eshell-concat eshell-concat-1 eshell-concat-groups
   eshell-resolve-current-argument eshell-finish-arg
   eshell-quote-argument eshell-quote-backslash
   eshell-parse-arguments eshell-parse-argument
   eshell-operator eshell-splice-args
   eshell-parse-number eshell-parse-integer
   eshell-unmark-range-token eshell-parse-range-token
   eshell-parse-non-special eshell-parse-whitespace
   eshell-parse-comment
   eshell-looking-at-backslash-return
   eshell-parse-backslash eshell-parse-literal-quote
   eshell-parse-double-quote eshell-unescape-inner-double-quote
   eshell-parse-delimiter eshell-prepare-splice
   eshell--special-ref-function
   eshell-parse-special-reference eshell-insert-special-reference
   eshell-complete-special-reference
   eshell-get-buffer eshell-insert-buffer-name
   eshell-complete-buffer-ref
   eshell-get-marker eshell-insert-marker
   eshell-complete-marker-ref
   eshell--non-special-inside-quote-regexp
   eshell--non-special-outside-quote-regexp
   eshell--after-range-token-regexp
   eshell-arg-initialize)

  (begin

    (defgroup eshell-arg ()
      "Argument parsing involves transforming the arguments passed on the
command line into equivalent Lisp forms that, when evaluated, will
yield the values intended."
      :tag "Argument parsing"
      :group 'eshell)

    (define (%non-nil? x)
      (and x (not (null? x)) #t))

    (define (%nil? x)
      (or (not x) (null? x)))

    ;;----------------------------------------------------------------
    ;; Internal Variables
    ;;----------------------------------------------------------------

    (define *eshell-current-argument* (make-parameter #f))
    (define *eshell-current-modifiers* (make-parameter #f))
    (define *eshell-arg-listified* (make-parameter #f))
    (define *eshell-nested-argument* (make-parameter #f))
    (define *eshell-current-quoted* (make-parameter #f))
    (define *eshell-current-argument-plain* (make-parameter #f))

    ;;----------------------------------------------------------------
    ;; User Variables
    ;;----------------------------------------------------------------

    (define-custom eshell-arg-load-hook '()
      "A hook that gets run when `eshell-arg' is loaded."
      :version "24.1"                    ; removed eshell-arg-initialize
      :type 'hook
      :group 'eshell-arg)

    (define-custom *eshell-delimiter-argument-list*
      (list #\; #\& #\| #\> #\space #\tab #\newline)
      "List of characters to recognize as argument separators."
      :type '(repeat character)
      :group 'eshell-arg)

    (define-custom *eshell-special-chars-inside-quoting*
      (list #\\ #\")
      "Characters which are still special inside double quotes."
      :type '(repeat character)
      :group 'eshell-arg)

    (define (eshell-special-chars-inside-quoting . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-special-chars-inside-quoting
                            (*eshell-special-chars-inside-quoting*))))
    (define (set!eshell-special-chars-inside-quoting value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value!
         buffer 'eshell-special-chars-inside-quoting value)))

    (define-custom *eshell-special-chars-outside-quoting*
      (append (*eshell-delimiter-argument-list*)
              (list #\# #\! #\\ #\" #\'))
      "Characters that require escaping outside of double quotes.
Without escaping them, they will introduce a change in the argument."
      :type '(repeat character)
      :group 'eshell-arg)

    (define (eshell-special-chars-outside-quoting . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-special-chars-outside-quoting
                            (*eshell-special-chars-outside-quoting*))))
    (define (set!eshell-special-chars-outside-quoting value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value!
         buffer 'eshell-special-chars-outside-quoting value)))

    (define (eshell-arg-delimiter . rest)
      "Return non-nil if POS is an argument delimiter.
If POS is nil, the location of point is checked."
      (let* ((pos-arg (if (pair? rest) (car rest) #f))
             (pos (or pos-arg (point))))
        (or (= pos (point-max))
            (memq (char-after pos) (*eshell-delimiter-argument-list*)))))

    (define-custom eshell-parse-argument-hook '()
      "Define how to process Eshell command line arguments.
When each function on this hook is called, point will be at the
current position within the argument list.  The function should either
return nil, meaning that it did no argument parsing, or it should
return the result of the parse as a sexp.  If the function did do
argument parsing, but the result was nothing at all, it should return
`eshell-empty-token'.  The function is also responsible for moving the
point forward to reflect the amount of input text that was parsed.

If the hook determines that it has reached the end of an argument, it
should call `eshell-finish-arg' to complete processing of the current
argument and proceed to the next.

If no function handles the current character at point, it will be
treated as a literal character."
      :type 'hook
      :group 'eshell-arg)

    ;; `eshell-special-ref-alist' is a buffer-local variable in Eshell
    ;; (`esh-proc' adds the `"process"' type with `setq-local'); its
    ;; global default is built at the end of this file, after the
    ;; procedures it names are defined.
    (define eshell-special-ref-alist-default '())
    (define (eshell-special-ref-alist . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-special-ref-alist
                            eshell-special-ref-alist-default)))
    (define (set!eshell-special-ref-alist value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-special-ref-alist value)))

    (define-custom *eshell-special-ref-default* "buffer"
      "The default type for special references when the type keyword is omitted.
This should be a key in `eshell-special-ref-alist' (which see).
Eshell will expand special refs like \"#<ARG...>\" into
\"#<`eshell-special-ref-default' ARG...>\"."
      :version "30.1"
      :type 'string
      :group 'eshell-arg)

    ;; Seam installed by `(schemacs eshell esh-cmd)'.
    (define *eshell-term-as-value-function*
      (make-parameter
       (lambda (term)
         (error "esh-cmd is not ported"))))

    ;;----------------------------------------------------------------
    ;; Functions
    ;;----------------------------------------------------------------

    (define (eshell-arg-initialize)
      "Initialize the argument parsing code."
      (eshell-arg-mode)
      (when (eshell-using-module 'eshell-cmpl)
        (add-hook *pcomplete-try-first-hook*
                  eshell-complete-special-reference #f #t)))

    ;; The three regexp caches are buffer-local in Emacs via `setq-local'
    ;; inside the `defsubst' of the same name; the function and variable
    ;; cannot share a name in a Lisp-1, so the slot's key is the Emacs name.
    (define (eshell--non-special-inside-quote-regexp)
      (let ((buf (current-buffer)))
        (or (and buf
                 (buffer-local-value buf
                                     'eshell--non-special-inside-quote-regexp
                                     #f))
            (let ((regexp
                   (rx-to-string
                    `(+ (not (any ,@(mapcar char->integer
                                            (eshell-special-chars-inside-quoting)))))
                    #t)))
              (when buf
                (set-buffer-local-value!
                 buf 'eshell--non-special-inside-quote-regexp regexp))
              regexp))))

    (define (eshell--non-special-outside-quote-regexp)
      (let ((buf (current-buffer)))
        (or (and buf
                 (buffer-local-value buf
                                     'eshell--non-special-outside-quote-regexp
                                     #f))
            (let ((regexp
                   (rx-to-string
                    `(+ (not (any ,@(mapcar char->integer
                                            (eshell-special-chars-outside-quoting)))))
                    #t)))
              (when buf
                (set-buffer-local-value!
                 buf 'eshell--non-special-outside-quote-regexp regexp))
              regexp))))

    (define (eshell--after-range-token-regexp)
      (let ((buf (current-buffer)))
        (or (and buf
                 (buffer-local-value buf
                                     'eshell--after-range-token-regexp
                                     #f))
            (let ((regexp
                   (rx-to-string
                    `(or (any ,@(mapcar char->integer
                                        (eshell-special-chars-outside-quoting)))
                         (regexp ,eshell-integer-regexp))
                    #t)))
              (when buf
                (set-buffer-local-value!
                 buf 'eshell--after-range-token-regexp regexp))
              regexp))))

    (define (eshell-escape-arg string)
      "Return STRING with the `escaped' property on it."
      (if (string? string)
          (add-text-properties 0 (string-length string) '(escaped #t) string))
      string)
    (make-obsolete 'eshell-escape-arg #f "31.1")

    (define (eshell-concat quoted . rest)
      "Concatenate all the arguments in REST and return the result.
If QUOTED is nil, the resulting value(s) may be converted to
numbers (see `eshell-concat-1').

If each argument in REST is a non-list value, the result will be
a single value, as if (mapconcat #\\='eshell-stringify REST) had been
called, possibly converted to a number.

If there is at least one (non-nil) list argument, the result will
be a list, with \"adjacent\" elements of consecutive arguments
concatenated as strings (again, possibly converted to numbers).
For example, concatenating \"a\", (\"b\"), and (\"c\" \"d\")
would produce (\"abc\" \"d\")."
      (let ((result #f))
        (dolist (i rest result)
          (when (%non-nil? i)
            (cond
             ((%nil? result)
              (set! result i))
             ((listp result)
              (let ((curr-head #f) (curr-tail #f))
                (if (listp i)
                    (begin
                      (set! curr-head (car i))
                      (set! curr-tail (cdr i)))
                    (begin
                      (set! curr-head i)
                      (set! curr-tail '())))
                (set! result
                      (append
                       (butlast result 1)
                       (list (eshell-concat-1 quoted (car (last result))
                                              curr-head))
                       curr-tail))))
             ((listp i)
              (set! result
                    (cons (eshell-concat-1 quoted result (car i))
                          (cdr i))))
             (else
              (set! result (eshell-concat-1 quoted result i))))))))

    (define (eshell-concat-1 quoted first second)
      "Concatenate FIRST and SECOND.
If QUOTED is nil and either FIRST or SECOND are numberlike, try to mark
the result as a number as well."
      (let ((result (concat (eshell-stringify first quoted)
                            (eshell-stringify second quoted))))
        (when (and (not quoted)
                   (or (number? first) (eshell--numeric-string-p first)
                       (number? second) (eshell--numeric-string-p second)))
          (eshell-mark-numeric-string result))
        result))

    (define (eshell-concat-groups quoted . args)
      "Concatenate groups of arguments in ARGS and return the result.
QUOTED is passed to `eshell-concat' (which see) and, if non-nil,
allows values to be converted to numbers where appropriate.

ARGS should be a list of lists of arguments, such as that
produced by `eshell-prepare-splice'.  \"Adjacent\" values of
consecutive arguments will be passed to `eshell-concat'.  For
example, if ARGS is

  ((list a) (list b) (list c d e) (list f g)),

then the result will be:

  ((eshell-concat QUOTED a b c)
   d
   (eshell-concat QUOTED e f)
   g)."
      (let ((result '())
            (current-arg '()))
        (dolist (arg args)
          (when (%non-nil? arg)
            (push (car arg) current-arg)
            (when (length> arg 1)
              (push (apply eshell-concat quoted (nreverse current-arg))
                    result)
              (dolist (inner (butlast (cdr arg)))
                (push inner result))
              (set! current-arg (list (car (last arg)))))))
        (when (pair? current-arg)
          (push (apply eshell-concat quoted (nreverse current-arg))
                result))
        (nreverse result)))

    (define (eshell-resolve-current-argument)
      "If there are pending modifications to be made, make them now."
      (when (%non-nil? (*eshell-current-argument*))
        (when (*eshell-arg-listified*)
          (if-let* ((grouped-terms
                     (eshell-prepare-splice (*eshell-current-argument*))))
              (*eshell-current-argument*
               `(eshell-splice-args
                 (eshell-concat-groups ,(*eshell-current-quoted*)
                                       ,@grouped-terms)))
              ;; If no terms are spliced, use a simpler command form.
              (*eshell-current-argument*
               (append (list 'eshell-concat (*eshell-current-quoted*))
                       (*eshell-current-argument*))))
          (*eshell-arg-listified* #f))
        (when (*eshell-current-modifiers*)
          (eshell-debug-command 'form
            "applying modifiers %S\n\n%s" (*eshell-current-modifiers*)
            (eshell-stringify (*eshell-current-argument*))))
        (dolist (modifier (*eshell-current-modifiers*))
          (*eshell-current-argument*
           (list modifier (*eshell-current-argument*)))))
      (*eshell-current-modifiers* #f)
      #f)

    (define (eshell-finish-arg . arguments)
      "Finish the current argument being processed.
If any ARGUMENTS are specified, they will be added to the final
argument list in place of the value of the current argument."
      (when (pair? arguments)
        (if (= (length arguments) 1)
            (*eshell-current-argument* (car arguments))
            (begin
              (cl-assert (and (not (*eshell-arg-listified*))
                              (not (%non-nil? (*eshell-current-modifiers*)))))
              (*eshell-current-argument*
               (cons 'eshell-splice-immediately arguments)))))
      (throw 'eshell-arg-done #t))

    (define (eshell-quote-argument string)
      "Return STRING with magic characters quoted.
Magic characters are those in `eshell-special-chars-outside-quoting'.
For consistent results, only call this function within an Eshell buffer."
      (let ((index 0))
        (mapconcat (lambda (c)
                     (let ((res (or (eshell-quote-backslash string index)
                                    (char-to-string c))))
                       (set! index (+ index 1))
                       res))
                   string)))

    ;; Argument parsing

    (define (eshell-parse-arguments beg end)
      "Parse all of the arguments at point from BEG to END.
Returns the list of arguments in their raw form.
Point is left at the end of the arguments."
      (save-excursion
        (save-restriction
          (goto-char beg)
          (narrow-to-region beg end)
          (let ((args (list #t))
                (delim #f))
            (with-silent-modifications
              (remove-text-properties (point-min) (point-max)
                                      '(arg-begin nil arg-end nil))
              (set! delim
                    (catch 'eshell-incomplete
                      (lambda ()
                        (while (not (eobp))
                          (let* ((here (point))
                                 (arg (eshell-parse-argument)))
                            (if (= (point) here)
                                (error "Failed to parse argument `~a'"
                                       (buffer-substring here (point-max)))
                                #f)
                            (when (%non-nil? arg)
                              (nconc args
                                     (if (eq? (car-safe arg)
                                              'eshell-splice-immediately)
                                         (cdr arg)
                                         (list arg)))))))
                      (lambda (key value) value)))
              (if delim
                  (throw 'eshell-incomplete
                         (if (listp delim)
                             delim
                             (list delim (point) (cdr args))))
                  (cdr args)))))))

    (define (eshell-parse-argument)
      "Get the next argument.  Leave point after it."
      (let* ((outer (not (*eshell-nested-argument*)))
             (arg-begin (and outer (point))))
        (parameterize ((*eshell-nested-argument* #t)
                       (*eshell-current-argument* #f)
                       (*eshell-current-modifiers* #f)
                       (*eshell-arg-listified* #f))
          (catch 'eshell-arg-done
            (lambda ()
              (while (not (eobp))
                (let* ((hook-result
                        (run-hook-with-args-until-success
                         eshell-parse-argument-hook))
                       (result
                        (if (%non-nil? hook-result)
                            hook-result
                            (let ((c (char-to-string (char-after))))
                              (forward-char)
                              c))))
                  (unless (eq? result 'eshell-empty-token)
                    (if (not (%non-nil? (*eshell-current-argument*)))
                        (*eshell-current-argument* result)
                        (begin
                          (unless (*eshell-arg-listified*)
                            (*eshell-current-argument*
                             (list (*eshell-current-argument*)))
                            (*eshell-arg-listified* #t))
                          (*eshell-current-argument*
                           (nconc (*eshell-current-argument*)
                                  (list result)))))))))
            (lambda (key value) value))
          (when (and outer (%non-nil? (*eshell-current-argument*)))
            (add-text-properties
             arg-begin (+ arg-begin 1)
             '(arg-begin #t rear-nonsticky (arg-begin arg-end)))
            (add-text-properties
             (- (point) 1) (point)
             '(arg-end #t rear-nonsticky (arg-end arg-begin))))
          (eshell-resolve-current-argument)
          (*eshell-current-argument*))))

    (define (eshell-operator . _args)
      "A stub function that generates an error if a floating operator is found."
      (error "Unhandled operator in input text"))

    (define (eshell-splice-args . _args)
      "A stub function that generates an error if a floating splice is found."
      (error "Splice operator is not permitted in this context"))

    (define eshell--range-token (propertize ".." 'eshell-range #t))

    (define (eshell-parse-number)
      "Parse a numeric argument.
Eshell can treat unquoted arguments matching `eshell-number-regexp' as
their numeric values."
      (when-e (and (not (%non-nil? (*eshell-current-argument*)))
                   (not (*eshell-current-quoted*))
                   (looking-at eshell-number-regexp)
                   (eshell-arg-delimiter (match-end 0)))
        (goto-char (match-end 0))
        (let ((str (match-string 0)))
          (add-text-properties 0 (string-length str) '(number #t) str)
          str)))

    (define (eshell-parse-integer)
      "Parse an integer argument."
      (unless-e (*eshell-current-quoted*)
        (let* ((prev-token (if (*eshell-arg-listified*)
                               (car (last (*eshell-current-argument*)))
                               (*eshell-current-argument*))))
          (when-e (and (or (%nil? prev-token)
                           (eq? prev-token eshell--range-token))
                       (looking-at eshell-integer-regexp)
                       (or (eshell-arg-delimiter (match-end 0))
                           (save-excursion
                             (goto-char (match-end 0))
                             (looking-at-p (rx "..")))))
            (goto-char (match-end 0))
            (let ((str (match-string 0)))
              (add-text-properties 0 (string-length str) '(number #t) str)
              str)))))

    (define (eshell-unmark-range-token string)
      (remove-text-properties 0 (string-length string)
                              '(eshell-range) string))

    (define (eshell-parse-range-token)
      "Parse a range token.
This separates two integers (possibly as dollar expansions) and denotes
a half-open range."
      (when-e (and (not (*eshell-current-quoted*))
                   (looking-at (rx ".."))
                   (or (eshell-arg-delimiter (match-end 0))
                       (save-excursion
                         (goto-char (match-end 0))
                         (looking-at
                          (eshell--after-range-token-regexp)))))
        ;; If we parse multiple range tokens for a single argument, then
        ;; they can't actually be range tokens.  Unmark the result to
        ;; indicate this.
        (when (memq eshell--range-token
                    (if (*eshell-arg-listified*)
                        (*eshell-current-argument*)
                        (list (*eshell-current-argument*))))
          (add-hook *eshell-current-modifiers*
                    eshell-unmark-range-token))
        (forward-char 2)
        eshell--range-token))

    (define (eshell-parse-non-special)
      "Parse any non-special characters, depending on the current context."
      (when-e (looking-at (if (*eshell-current-quoted*)
                              (eshell--non-special-inside-quote-regexp)
                              (eshell--non-special-outside-quote-regexp)))
        (goto-char (match-end 0))
        (let ((str (match-string 0)))
          (when str
            (set-text-properties 0 (string-length str) #f str))
          str)))

    (define (eshell-parse-whitespace)
      "Parse any whitespace, finishing the current argument.
These are treated as argument delimiters and so finish the current argument."
      (when-e (looking-at "[ \t]+")
        (goto-char (match-end 0))
        (eshell-finish-arg)))

    (define (eshell-parse-comment)
      "Parse a comment, finishing the current argument."
      (when-e (and (not (%non-nil? (*eshell-current-argument*)))
                   (looking-at "#\\([^<'].*\\|$\\)"))
        (add-text-properties (match-beginning 0) (match-end 0)
                             '(comment #t))
        (goto-char (match-end 0))
        (eshell-finish-arg)))

    (define (eshell-looking-at-backslash-return pos)
      "Test whether a backslash-return sequence occurs at POS."
      (and (eqv? (char-after pos) #\\)
           (or (= (+ pos 1) (point-max))
               (and (eqv? (char-after (+ pos 1)) #\newline)
                    (= (+ pos 2) (point-max))))))
    (make-obsolete 'eshell-looking-at-backslash-return #f "30.1")

    (define (eshell-quote-backslash string . rest)
      "Intelligently backslash the character occurring in STRING at INDEX.
If the character is itself a backslash, it needs no escaping.  If the
character is a newline, quote it using single-quotes."
      (let* ((index (if (pair? rest) (car rest) #f))
             (char (string-ref string (or index 0))))
        (cond-e
         ((eqv? char #\\) (char-to-string char))
         ((eqv? char #\newline) "'\n'")
         ((memv char (eshell-special-chars-outside-quoting))
          (string-append "\\" (char-to-string char))))))

    (define (eshell-parse-backslash)
      "Parse a single backslash (\\) character and the character after.
If the character after the backslash is special, always ignore
the backslash and return the escaped character.

Otherwise, if the backslash is not in quoted string, the
backslash is ignored and the character after is returned.  If the
backslash is in a quoted string, the backslash and the character
after are both returned."
      (when-e (eqv? (char-after) #\\)
        (when (= (+ (point) 1) (point-max))
          (throw 'eshell-incomplete "\\"))
        (forward-char 2)                ; Move one char past the backslash.
        (cond
         ;; Escaped newlines are extra-special: they expand to an empty
         ;; token to allow for continuing Eshell commands across
         ;; multiple lines.
         ((eqv? (char-before) #\newline)
          'eshell-empty-token)
         ;; If the char is in a quote, backslash only has special
         ;; meaning if it is escaping a special char.  Otherwise, the
         ;; result is the literal string "\c".
         ((and (*eshell-current-quoted*)
               (not (memq (char-before)
                          (eshell-special-chars-inside-quoting))))
          (concat "\\" (char-to-string (char-before))))
         (else
          (char-to-string (char-before))))))

    (define (eshell-parse-literal-quote)
      "Parse a literally quoted string.  Nothing has special meaning!"
      (when-e (eqv? (char-after) #\')
        (let ((end (eshell-find-delimiter #\' #\')))
          (unless end
            (throw 'eshell-incomplete "'"))
          (let ((string (buffer-substring-no-properties (+ (point) 1) end)))
            (goto-char (+ end 1))
            (while (string-match "''" string)
              (set! string (replace-match "'" #t #t string)))
            string))))

    (define (eshell-parse-double-quote)
      "Parse a double quoted string, which allows for variable interpolation."
      (when-e (eqv? (char-after) #\")
        (let ((end (eshell-find-delimiter #\" #\" #f #f #t)))
          (parameterize ((*eshell-current-quoted* #t))
            (unless end
              (throw 'eshell-incomplete "\""))
            (let ((result
                   (save-restriction
                     (forward-char)
                     (narrow-to-region (point) end)
                     (let ((parsed (eshell-parse-argument)))
                       (if (%non-nil? parsed) parsed "")))))
              (goto-char (+ end 1))
              result)))))

    (define (eshell-unescape-inner-double-quote bound)
      "Unescape escaped characters inside a double-quoted string.
The string to parse starts at point and ends at BOUND.

If Eshell is currently parsing a quoted string and there are any
backslash-escaped characters, this will return the unescaped
string, updating point to BOUND.  Otherwise, this returns nil and
leaves point where it was."
      (when-e (*eshell-current-quoted*)
        (let ((strings '())
              (start (point))
              (special-char
               (rx-to-string
                `(seq "\\" (group (any ,@(mapcar
                                          char->integer
                                          (eshell-special-chars-inside-quoting)))))
                #t)))
          (while (re-search-forward special-char bound #t)
            (push (concat (buffer-substring start (match-beginning 0))
                          (match-string 1))
                  strings)
            (set! start (match-end 0)))
          (when (pair? strings)
            (push (buffer-substring start bound) strings)
            (goto-char bound)
            (apply concat (nreverse strings))))))

    (define (eshell-parse-delimiter)
      "Parse a command delimiter, which is essentially a command operator."
      ;; this `eshell-operator' keyword gets parsed out by
      ;; `eshell-split-commands'.  Right now the only possibility for
      ;; error is an incorrect output redirection specifier.
      (when-e (looking-at
               (rx-to-string
                '(seq (group (or "&" "|" ";" "\n" "&&" "||")) (* (syntax whitespace)))
                #t))
        (if (%non-nil? (*eshell-current-argument*))
            (eshell-finish-arg)
            (let* ((operator (match-string 1))
                   (operator (if (string=? operator "\n") ";" operator))
                   (form (list 'eshell-operator operator)))
              (goto-char (match-end 0))
              (eshell-finish-arg form)))))

    (define (eshell-prepare-splice args)
      "Prepare a list of ARGS for splicing, if any arg requested a splice.
This looks for `eshell-splice-args' as the CAR of each argument,
and if found, returns a grouped list like:

  ((list arg-1) (list arg-2) spliced-arg-3 ...)

This allows callers of this function to build the final spliced
list by concatenating each element together, e.g. with

   (apply #\\='append grouped-list)

If no argument requested a splice, return nil."
      (let* ((splicep #f)
             ;; Group each arg like ((list arg-1) (list arg-2) ...),
             ;; splicing in `eshell-splice-args' args.  This lets us
             ;; apply spliced args correctly elsewhere.
             (grouped-args
              (mapcar (lambda (i)
                        (if (eq? (car-safe i) 'eshell-splice-args)
                            (begin
                              (set! splicep #t)
                              (cadr i))
                            (list 'list i)))
                      args)))
        (if splicep grouped-args #f)))

    ;; Special references

    (define (eshell--special-ref-function type function)
      "Get the specified FUNCTION for a particular special ref TYPE.
If TYPE is nil, get the FUNCTION for the `eshell-special-ref-default'."
      (let* ((key (if (%non-nil? type) type (*eshell-special-ref-default*)))
             (entry (assoc key (eshell-special-ref-alist))))
        (and entry
             (let ((pair (%assq function entry)))
               (and pair (cdr pair))))))

    (define (eshell-parse-special-reference)
      "Parse a special syntax reference, of the form `#<args>'.

args           := `type' `whitespace' `arbitrary-args' | `arbitrary-args'
type           := one of the keys in `eshell-special-ref-alist'
arbitrary-args := any number of Eshell arguments

If the form has no `type', the syntax is parsed as if `type' were
`eshell-special-ref-default'."
      (let ((here (point))
            (special-ref-types (mapcar car (eshell-special-ref-alist))))
        (when-e (and (not (%non-nil? (*eshell-current-argument*)))
                     (not (*eshell-current-quoted*))
                     (looking-at
                      (rx-to-string
                       `(seq "#<" (? (group (or ,@special-ref-types))
                                     (+ space)))
                       #t)))
          (goto-char (match-end 0))       ; Go to the end of the match.
          (let* ((end (eshell-find-delimiter #\< #\>))
                 (creation-fun (eshell--special-ref-function
                                (match-string 1) 'creation-function)))
            (unless end
              (when (match-beginning 1)
                (goto-char (match-beginning 1)))
              (throw 'eshell-incomplete "#<"))
            (if (eshell-arg-delimiter (+ end 1))
                (let ((result
                       (cons creation-fun
                             (parameterize
                                 ((*eshell-current-argument-plain* #t))
                               (mapcar (lambda (term)
                                         ((*eshell-term-as-value-function*)
                                          term))
                                       (eshell-parse-arguments (point) end))))))
                  (goto-char (+ end 1))
                  result)
                (begin (goto-char here) #f))))))

    (define-command (eshell-insert-special-reference type . args)
      "Insert a special reference of the specified TYPE.
ARGS is a list of arguments to pass to the insertion function for
TYPE (see `eshell-special-ref-alist')."
      (interactive
       (let* ((type (completing-read
                     (format-prompt "Type" (*eshell-special-ref-default*))
                     (mapcar car (eshell-special-ref-alist))
                     #f 'require-match #f #f
                     (*eshell-special-ref-default*)))
              (insertion-fun (eshell--special-ref-function
                              type 'insertion-function)))
         (list ':interactive (call-interactively insertion-fun))))
      (if (eq? type ':interactive)
          (car args)
          (apply (eshell--special-ref-function type 'insertion-function) args)))

    (define (eshell-complete-special-reference)
      "If there is a special reference, complete it."
      (when-e (string-prefix-p "#<" (pcomplete-actual-arg))
        (let ((special-ref-types (mapcar car (eshell-special-ref-alist)))
              (num-args #f)
              (explicit-type #f))
          ;; When finished with completion, add a trailing ">" when
          ;; appropriate.
          (let ((old-exit (*pcomplete-exit-function*)))
            (*pcomplete-exit-function*
             (lambda (value status)
               (when (eq? status 'finished)
                 ;; Don't count the special reference type (e.g. "buffer").
                 (when (or explicit-type
                           (and (= num-args 1)
                                (member value special-ref-types)))
                   (set! num-args (- num-args 1)))
                 (let ((creation-fun (eshell--special-ref-function
                                      explicit-type 'creation-function)))
                   ;; Check if we already have the maximum number of
                   ;; arguments for this special ref type.  If so, finish
                   ;; the ref with ">".  Otherwise, insert a space and set
                   ;; the completion status to `sole'.
                   (if (eq? (cdr (func-arity creation-fun)) num-args)
                       (if (looking-at ">")
                           (goto-char (match-end 0))
                           (insert ">"))
                       (begin
                         (pcomplete-default-exit-function value status)
                         (set! status 'sole)))
                   (old-exit value status))))))
          ;; Parse the arguments to this special reference and call the
          ;; appropriate completion function.
          (save-excursion
            (eshell-with-temp-command
                (cons (+ 2 (pcomplete-begin)) (point))
              (goto-char (point-max))
              (parameterize ((*pcomplete-args* #f)
                             (*pcomplete-last* #f)
                             (*pcomplete-index* #f)
                             (*pcomplete-begins* #f))
                (when (parameterize ((*eshell-current-argument-plain* #t))
                        (pcomplete-parse-arguments
                         (pcomplete-expand-before-complete)))
                  (set! num-args (%length (*pcomplete-args*)))
                  (if (= (*pcomplete-index*) (*pcomplete-last*))
                      ;; Call the default special ref completion function,
                      ;; and also add the known special ref types as
                      ;; possible completions.
                      (throw 'pcomplete-completions
                             (nconc
                              (mapcar car (eshell-special-ref-alist))
                              (catch 'pcomplete-completions
                                (lambda ()
                                  ((eshell--special-ref-function
                                    #f 'completion-function)))
                                (lambda (key value) value))))
                      ;; Get the special ref type and call its completion
                      ;; function.
                      (begin
                        (let ((first (pcomplete-arg 'first)))
                          (when (member first special-ref-types)
                            ;; "Complete" the ref type (which we already
                            ;; completed above).
                            (pcomplete-here)
                            (set! explicit-type first)))
                        ((eshell--special-ref-function
                          explicit-type 'completion-function)))))))))))

    (define (eshell-get-buffer buffer-or-name)
      "Return the buffer specified by BUFFER-OR-NAME, creating a new one if needed.
This is equivalent to `get-buffer-create', but only accepts a
single argument."
      (get-buffer-create buffer-or-name))

    (define-command (eshell-insert-buffer-name buffer-name)
      "Insert BUFFER-NAME into the current buffer at point."
      (interactive "BName of buffer: ")
      (insert-and-inherit "#<buffer " (eshell-quote-argument buffer-name) ">"))

    (define (eshell-complete-buffer-ref)
      "Perform completion for buffer references."
      (pcomplete-here (mapcar buffer-name (buffer-list))))

    (define (eshell-get-marker position buffer-or-name)
      "Return the marker for character number POSITION in BUFFER-OR-NAME.
BUFFER-OR-NAME can be a buffer or a string.  If a string and a
live buffer with that name exists, use that buffer.  If no such
buffer exists, create a new buffer with that name and use it."
      (let ((marker (make-marker)))
        (set-marker marker (string-to-number position)
                    (get-buffer-create buffer-or-name))
        marker))

    (define-command (eshell-insert-marker position buffer-name)
      "Insert a marker into the current buffer at point.
This marker will point to POSITION in BUFFER-NAME."
      (interactive "nPosition: \nBName of buffer: ")
      (insert-and-inherit "#<marker " (number-to-string position) " "
                          (eshell-quote-argument buffer-name) ">"))

    (define (eshell-complete-marker-ref)
      "Perform completion for marker references."
      (pcomplete-here)
      (pcomplete-here (mapcar buffer-name (buffer-list))))

    ;; The minor mode and its keymap come after the commands they name,
    ;; since a key binding here is the command procedure itself.
    (defvar-keymap eshell-arg-mode-map
      "C-c M-b" 'eshell-insert-buffer-name)

    (define-minor-mode eshell-arg-mode
      "Minor mode for the arg eshell module.

\\{eshell-arg-mode-map}"
      :keymap eshell-arg-mode-map)

    ;; Build the default alist now that the procedures it names exist.
    (set! eshell-special-ref-alist-default
          (list
           (list "buffer"
                 (cons 'creation-function eshell-get-buffer)
                 (cons 'insertion-function eshell-insert-buffer-name)
                 (cons 'completion-function eshell-complete-buffer-ref))
           (list "marker"
                 (cons 'creation-function eshell-get-marker)
                 (cons 'insertion-function eshell-insert-marker)
                 (cons 'completion-function eshell-complete-marker-ref))))

    ;; The parse hook's standard list, installed after the functions
    ;; it names have been defined.
    (eshell-parse-argument-hook
     (list
      ;; A term such as #<buffer NAME>, or #<process NAME> is a buffer
      ;; or process reference.
      eshell-parse-special-reference
      ;; Numbers convert to numbers if they stand alone.
      eshell-parse-number
      ;; Integers convert to numbers if they stand alone or are part of a
      ;; range expression.
      eshell-parse-integer
      ;; Range tokens go between integers and denote a half-open range.
      eshell-parse-range-token
      ;; Parse any non-special characters, based on the current context.
      eshell-parse-non-special
      ;; Whitespace is an argument delimiter.
      eshell-parse-whitespace
      ;; ... so is a comment.
      eshell-parse-comment
      ;; Parse backslash and the character after.
      eshell-parse-backslash
      ;; Text beginning with ' is a literally quoted.
      eshell-parse-literal-quote
      ;; Text beginning with " is interpolably quoted.
      eshell-parse-double-quote
      ;; Delimiters that separate individual commands.
      eshell-parse-delimiter))

    ))
