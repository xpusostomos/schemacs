(define-library (schemacs eshell esh-var)
  ;; GNU Emacs's `lisp/eshell/esh-var.el' in the file's order.
  ;;
  ;; Named departures (the full list is in DEPARTURES.md):
  ;;   * Options are starred `define-custom` parameters; the hook keeps
  ;;     Emacs's unstarred name (`eshell-var-load-hook`).
  ;;   * `eshell-variable-aliases-list`'s entries hold Scheme procedures
  ;;     where Emacs holds byte-code functions; symbols naming Lisp
  ;;     variables are resolved through esh-cmd's evaluator variable
  ;;     registry (`eshell-eval-variable-value'), since there is no
  ;;     symbol-value obarray here.  An undeclared symbol set by
  ;;     `eshell/setq` or `eshell-set-variable` gets its global binding
  ;;     in `(schemacs data)`'s global variable table, Eshell's
  ;;     stand-in for `(set (intern NAME) VALUE)`.
  ;;   * `process-environment` is a buffer-local slot when
  ;;     `eshell-var-initialize` makes one (written with
  ;;     `set-buffer-local-value!`), falling back to the global
  ;;     `*process-environment*` parameter. `getenv`/`setenv` in
  ;;     `(schemacs env)` still read the parameter; esh-var's own lookups
  ;;     and `eshell-environment-variables` use the buffer-local list.
  ;;   * `eshell-insert-envvar`'s interactive spec uses `completing-read`
  ;;     over `eshell-envvar-names` (no C `read-envvar-name` here).
  ;;   * The `window-body-width`/`-height` alias getters pass the selected
  ;;     window and ignore Emacs's PIXELWISE 'remap argument.
  ;;   * Completion over "all bound symbols" uses `custom-variable-names`
  ;;     (no obarray); `pcomplete` exit-function advice is installed on the
  ;;     `*pcomplete-exit-function*` parameter directly.
  ;;   * `eshell-parse-variable-ref`'s `(` case reads Scheme data with
  ;;     `read-from-string` (no Elisp reader).

  (import
    (scheme base)
    (scheme write)
    (only (guile) catch throw while)
    (only (schemacs custom) define-custom defgroup custom-variable-names)
    (only (schemacs core syntax-macros)
          push pop dolist dotimes when-e unless-e cond-e)
    (only (schemacs core byte-run) make-obsolete)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs core warnings) display-warning)
    (only (schemacs core ring)
          ring-p ring-ref ring-length ring-elements
          ring-convert-sequence-to-ring)
    (only (schemacs core seq) seq-subseq)
    (only (schemacs core subr-x) string-join)
    (only (schemacs data) mod stringp)
    (only (schemacs character) char-to-string)
    (only (schemacs fns)
          concat mapcar mapconcat nreverse nconc nth %length %substring
          string-search string-lessp sort %assoc)
    (only (schemacs subr)
          with-temp-buffer split-string delete-dups last butlast ignore
          error-message-string kbd add-hook)
    (only (schemacs buffer)
          current-buffer with-current-buffer buffer-local-value
          set-buffer-local-value! local-variable-p)
    (only (schemacs editfns)
          point point-min point-max goto-char char-after eobp
          buffer-substring-no-properties insert insert-and-inherit format
          char-before)
    (only (schemacs search)
          string-match match-string match-end match-beginning regexp-quote
          looking-at)
    (only (schemacs lread) read-from-string)
    (only (schemacs eval) func-arity)
    (only (schemacs env)
          *process-environment* initial-environment getenv setenv
          setenv-internal getenv-internal)
    (only (schemacs fileio)
          path-separator file-user-uid file-group-gid file-directory-p)
    (only (schemacs frame)
          window-body-width window-body-height selected-window)
    (only (schemacs version) emacs-version)
    (only (schemacs files)
          *temporary-file-directory* make-temp-file delete-file
          get-file-buffer kill-buffer)
    (only (schemacs comint) *comint-pager*)
    (only (schemacs keymap) make-sparse-keymap define-key)
    (only (schemacs command) define-command)
    (only (schemacs minibuf) all-completions)
    (only (schemacs minibuffer) completing-read)
    (only (schemacs pcomplete)
          pcomplete-here pcomplete-actual-arg pcomplete-entries
          *pcomplete-stub* *pcomplete-index* *pcomplete-exit-function*
          *pcomplete-try-first-hook* register-pcomplete-function!)
    (only (schemacs eshell esh-util)
          eshell-stringify eshell-stringify-list eshell-list-to-string
          eshell-mark-numeric-string eshell--numeric-string-p
          eshell--range-string-p eshell--string-to-range
          eshell-range-p eshell-range-begin eshell-range-end
          eshell-find-delimiter eshell-with-temp-command
          eshell-get-path eshell-set-path eshell-copy-environment
          eshell-convert
          eshell-path-env-list set!eshell-path-env-list
          eshell-register-alias-function!)
    (only (schemacs eshell esh-arg)
          eshell-special-chars-inside-quoting
          set!eshell-special-chars-inside-quoting
          eshell-special-chars-outside-quoting
          set!eshell-special-chars-outside-quoting
          eshell-parse-argument-hook
          *eshell-current-quoted* *eshell-current-argument*
          eshell-splice-args eshell-parse-arguments
          eshell-parse-literal-quote eshell-parse-double-quote
          eshell-unescape-inner-double-quote eshell-arg-delimiter)
    (only (schemacs eshell esh-io)
          eshell-with-buffered-print eshell-buffered-print)
    (only (schemacs eshell esh-opt) eshell-eval-using-options)
    (only (schemacs eshell esh-module)
          eshell-using-module)
    (only (schemacs eshell esh-proc)
          *eshell-environment-variables-function*)
    (only (schemacs eshell esh-cmd)
          eshell-parse-command eshell-term-as-value
          eshell--eval eshell--local-vars *eshell--local-vars*
          eshell-subcommand-bindings set!eshell-subcommand-bindings
          eshell-complex-commands set!eshell-complex-commands
          eshell-prepare-command-hook eshell-named-command
          eshell-lisp-command eshell-this-command-hook
          eshell-register-eval-function!
          eshell-register-eval-variable!
          eshell-eval-variable-value eshell-eval-variable-set!
          eshell-eval-variable-bound?
          eshell-last-command-status set!eshell-last-command-status
          eshell-last-command-result set!eshell-last-command-result
          eshell-last-arguments set!eshell-last-arguments
          eshell-command-name set!eshell-command-name
          eshell-command-arguments set!eshell-command-arguments
          eshell-last-command-name set!eshell-last-command-name))

  (export
   *eshell-inside-emacs* eshell-inside-emacs set!eshell-inside-emacs
   eshell-var-load-hook
   *eshell-prefer-lisp-variables* *eshell-complete-export-definition*
   *eshell-modify-global-environment* *eshell-variable-name-regexp*
   *eshell-variable-aliases-list* eshell-variable-aliases-list
   set!eshell-variable-aliases-list
   eshell-var-mode-map eshell-var-mode
   *eshell-in-local-scope-p*
   eshell-local-variable-bindings
   eshell-var-initialize
   eshell-parse-local-variables eshell-handle-local-variables
   eshell-interpolate-variable
   eshell/define eshell/export pcomplete/eshell-mode/export
   eshell/unset pcomplete/eshell-mode/unset
   eshell/set pcomplete/eshell-mode/set
   eshell/setq pcomplete/eshell-mode/setq
   eshell/env eshell-insert-envvar
   eshell-envvar-names eshell-environment-variables
   eshell-parse-variable eshell-parse-variable-ref
   eshell-parse-indices eshell-parse-index
   eshell-eval-indices eshell-prepare-indices
   eshell-get-variable eshell-set-variable
   eshell-apply-indices eshell-index-value
   eshell-complete-variable-reference eshell-variables-list
   eshell-complete-variable-assignment)

  (begin

    ;;----------------------------------------------------------------
    ;; Small helpers
    ;;----------------------------------------------------------------

    (define (%non-nil? x)
      (and x (not (null? x)) #t))

    (define (%nil? x)
      (or (not x) (null? x)))

    (define (%car x) (and (pair? x) (car x)))
    (define (%cdr x) (and (pair? x) (cdr x)))
    (define (%cadr x) (and (pair? x) (pair? (cdr x)) (cadr x)))
    (define (%nth n lst)
      (let loop ((i n) (l lst))
        (cond ((or (not l) (null? l)) #f)
              ((= i 0) (car l))
              (else (loop (- i 1) (cdr l))))))

    ;;----------------------------------------------------------------
    ;; Options and variables
    ;;----------------------------------------------------------------

    (defgroup eshell-var ()
      "Variable interpolation is introduced whenever the `$' character
appears unquoted in any argument (except when that argument is
surrounded by single quotes).  It may be used to interpolate a
variable value, a subcommand, or even the result of a Lisp form."
      :tag "Variable handling"
      :group 'eshell)

    (define *eshell-inside-emacs* (make-parameter (concat emacs-version ",eshell")))
    (define (eshell-inside-emacs . rest)
      "Value for the `INSIDE_EMACS' environment variable."
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-inside-emacs
                            (*eshell-inside-emacs*))))
    (define (set!eshell-inside-emacs value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-inside-emacs value)))

    (define-custom eshell-var-load-hook '()
      "A list of functions to call when loading `eshell-var'."
      :version "24.1" :type 'hook :group 'eshell-var)

    (define-custom *eshell-prefer-lisp-variables* #f
      "If non-nil, prefer Lisp variables to environment variables."
      :type 'boolean :group 'eshell-var)

    (define-custom *eshell-complete-export-definition* #t
      "If non-nil, completing names for `export' shows current definition."
      :type 'boolean :group 'eshell-var)

    (define-custom *eshell-modify-global-environment* #f
      "If non-nil, using `export' changes Emacs's global environment."
      :type 'boolean :group 'eshell-var)

    (define-custom *eshell-variable-name-regexp* "[A-Za-z0-9_-]+"
      "A regexp identifying what constitutes a variable name reference.
Note that this only applies for `$NAME'.  If the syntax `$<NAME>' is
used, then NAME can contain any character, including angle brackets,
if they are quoted with a backslash."
      :type 'regexp :group 'eshell-var)

    ;; The process environment as Eshell sees it: a buffer-local copy
    ;; when `eshell-var-initialize' made one, the global parameter
    ;; otherwise.
    (define (%eshell-process-environment)
      (let ((b (current-buffer)))
        (if (and b (local-variable-p 'process-environment b))
            (buffer-local-value b 'process-environment)
            (*process-environment*))))

    (define (%eshell-set-process-environment! env)
      (let ((b (current-buffer)))
        (if (and b (local-variable-p 'process-environment b))
            (set-buffer-local-value! b 'process-environment env)
            (*process-environment* env)))
      env)

    (define (%eshell-copy-environment)
      (mapcar (lambda (s) (concat s)) (%eshell-process-environment)))

    (define (%eshell-getenv variable)
      (let ((found (getenv-internal variable (%eshell-process-environment))))
        (cond
         ((string? found) found)
         ((equal? variable "DISPLAY")
          (let ((initial (getenv-internal variable initial-environment)))
            (if initial initial #f)))
         (else #f))))

    (define (%eshell-setenv variable value)
      (when (string-search "=" variable)
        (error "Environment variable name `~a' contains `='" variable))
      (let ((env (setenv-internal (%eshell-process-environment)
                                  variable value #t)))
        (%eshell-set-process-environment! env)
        value))

    (define *eshell-variable-aliases-list*
      (make-parameter
       (list
        ;; for eshell.el
        (list "COLUMNS"
              (lambda () (window-body-width (selected-window)))
              #t #t)
        (list "LINES"
              (lambda () (window-body-height (selected-window)))
              #t #t)
        (list "INSIDE_EMACS" 'eshell-inside-emacs #t)
        (list "PAGER"
              (cons (lambda ()
                      (or (*comint-pager*) (%eshell-getenv "PAGER")))
                    (lambda (_ value)
                      (unless value (%eshell-setenv "PAGER" #f))
                      (*comint-pager* value)))
              #t #t)
        (list "UID" (lambda () (file-user-uid)) #f #t)
        (list "GID" (lambda () (file-group-gid)) #f #t)

        ;; for esh-ext.el
        (list "PATH"
              (cons (lambda ()
                      (string-join (eshell-get-path #t) path-separator))
                    (lambda (_ value)
                      (eshell-set-path value)
                      value))
              #t #t)

        ;; for esh-cmd.el
        (list "_"
              (lambda (indices quoted)
                (if (not indices)
                    (let ((cell (last (eshell-last-arguments))))
                      (and cell (car cell)))
                    (eshell-apply-indices (eshell-last-arguments)
                                          indices quoted)))
              #f #f)
        (list "?" (cons 'eshell-last-command-status #f))
        (list "$" (cons 'eshell-last-command-result #f))

        ;; for em-alias.el and em-script.el
        (list "0" 'eshell-command-name)
        (list "1" (lambda () (%nth 0 (eshell-command-arguments))) #f #t)
        (list "2" (lambda () (%nth 1 (eshell-command-arguments))) #f #t)
        (list "3" (lambda () (%nth 2 (eshell-command-arguments))) #f #t)
        (list "4" (lambda () (%nth 3 (eshell-command-arguments))) #f #t)
        (list "5" (lambda () (%nth 4 (eshell-command-arguments))) #f #t)
        (list "6" (lambda () (%nth 5 (eshell-command-arguments))) #f #t)
        (list "7" (lambda () (%nth 6 (eshell-command-arguments))) #f #t)
        (list "8" (lambda () (%nth 7 (eshell-command-arguments))) #f #t)
        (list "9" (lambda () (%nth 8 (eshell-command-arguments))) #f #t)
        (list "*" (cons 'eshell-command-arguments #f)))))

    (define (eshell-variable-aliases-list . rest)
      ;; `eshell-variable-aliases-list' is a defcustom that modes like
      ;; em-dirs `setq-local'; the parameter is the global default.
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-variable-aliases-list
                            (*eshell-variable-aliases-list*))))
    (define (set!eshell-variable-aliases-list value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-variable-aliases-list value)))

    (define eshell-var-mode-map
      (let ((map (make-sparse-keymap)))
        (define-key map (kbd "C-c M-v") 'eshell-insert-envvar)
        map))

    (define *eshell-in-local-scope-p* (make-parameter #f))

    (define eshell-local-variable-bindings
      '((eshell-in-local-scope-p #t)
        (process-environment (eshell-copy-environment))
        (eshell-variable-aliases-list eshell-variable-aliases-list)
        (eshell-path-env-list eshell-path-env-list)
        (comint-pager comint-pager)))

    (define-minor-mode eshell-var-mode
      "Minor mode for the esh-var module.

\\{eshell-var-mode-map}"
      :keymap eshell-var-mode-map)

    (define (eshell-var-initialize)     ;Called from `eshell-mode' via intern-soft!
      "Initialize the variable handle code."
      (unless (*eshell-modify-global-environment*)
        (set-buffer-local-value! (current-buffer) 'process-environment
                                 (%eshell-copy-environment)))
      ;; `make-local-variable 'comint-pager': its local value starts as
      ;; the global parameter's value.
      (set-buffer-local-value! (current-buffer) 'comint-pager
                               (*comint-pager*))
      (set!eshell-subcommand-bindings
       (append eshell-local-variable-bindings (eshell-subcommand-bindings)))
      (set!eshell-complex-commands
       (append '("env") (eshell-complex-commands)))
      (set!eshell-special-chars-inside-quoting
       (append (eshell-special-chars-inside-quoting) (list #\$)))
      (set!eshell-special-chars-outside-quoting
       (append (eshell-special-chars-outside-quoting) (list #\$)))
      (add-hook eshell-parse-argument-hook eshell-interpolate-variable #t #t)
      (add-hook eshell-prepare-command-hook eshell-handle-local-variables
                #f #t)
      (when-e (eshell-using-module 'eshell-cmpl)
        (add-hook *pcomplete-try-first-hook*
                  eshell-complete-variable-reference #t #t)
        (add-hook *pcomplete-try-first-hook*
                  eshell-complete-variable-assignment #t #t)))

    ;;----------------------------------------------------------------
    ;; Local variables and variable commands
    ;;----------------------------------------------------------------

    (define (eshell-parse-local-variables args)
      "Parse a list of ARGS, looking for variable assignments.
Variable assignments are of the form \"VAR=value\".  If ARGS
begins with any such assignments, throw `eshell-replace-command'
with a form that will temporarily set those variables.
Otherwise, return nil."
      (let ((setvar "\\`\\([A-Za-z_][A-Za-z0-9_]*\\)=\\(.*\\)\\'")
            (head (car args))
            (rest (cdr args)))
        (when-e (and (string? head) (string-match setvar head))
          (let ((locals '()))
            (while (and (string? head) (string-match setvar head))
              (push (list 'eshell-set-variable
                          (match-string 1 head)
                          (match-string 2 head))
                    locals)
              (set! head (if (pair? rest) (let ((h (car rest)))
                                            (set! rest (cdr rest))
                                            h)
                             #f)))
            (throw 'eshell-replace-command
                   (cons 'let
                         (cons eshell-local-variable-bindings
                               (append (nreverse locals)
                                       (list
                                        (list 'eshell-named-command head
                                              (list 'quote rest)))))))))))

    (define (eshell-handle-local-variables)
      "Allow for the syntax `VAR=val <command> <args>'."
      (eshell-parse-local-variables
       (cons (eshell-last-command-name) (eshell-last-arguments))))

    (define (eshell-interpolate-variable)
      "Parse a variable interpolation.
This function is explicit for adding to `eshell-parse-argument-hook'."
      (when-e (and (char=? (char-after) #\$)
                   (not (= (+ (point) 1) (point-max))))
        (goto-char (+ (point) 1))
        (eshell-parse-variable)))

    (define (eshell/define var-alias definition)
      "Define a VAR-ALIAS using DEFINITION."
      (make-obsolete 'eshell/define 'eshell/define "29.1")
      (if (not definition)
          (set!eshell-variable-aliases-list
           (let loop ((lst (eshell-variable-aliases-list)) (out '()))
             (cond ((null? lst) (nreverse out))
                   ((equal? (car (car lst)) var-alias)
                    (loop (cdr lst) out))
                   (else (loop (cdr lst) (cons (car lst) out))))))
          (let* ((def (%assoc var-alias (eshell-variable-aliases-list)))
                 (alias-def
                  (list var-alias
                        (list 'quote (if (= (%length definition) 1)
                                         (car definition)
                                         definition)))))
            (when def
              (set!eshell-variable-aliases-list
               (let loop ((lst (eshell-variable-aliases-list)) (out '()))
                 (cond ((null? lst) (nreverse out))
                       ((equal? (car (car lst)) var-alias)
                        (loop (cdr lst) out))
                       (else (loop (cdr lst) (cons (car lst) out)))))))
            (set!eshell-variable-aliases-list
             (cons alias-def (eshell-variable-aliases-list)))))
      #f)

    (define (eshell/export . sets)
      "This alias allows the `export' command to act as bash users expect."
      (dolist (set sets)
        (when (and (string? set)
                   (string-match "^\\([^=]+\\)=\\(.*\\)" set))
          (eshell-set-variable (match-string 1 set)
                               (match-string 2 set))))
      #f)

    (define (pcomplete/eshell-mode/export)
      "Completion function for Eshell's `export'."
      (while (pcomplete-here
              (if (*eshell-complete-export-definition*)
                  (%eshell-process-environment)
                  (eshell-envvar-names)))))

    (define (eshell/unset . args)
      "Unset one or more variables.
This is equivalent to calling `eshell/set' for all of ARGS with
the values of nil for each."
      (dolist (arg args)
        (eshell-set-variable arg #f))
      #f)

    (define (pcomplete/eshell-mode/unset)
      "Completion function for Eshell's `unset'."
      (while (pcomplete-here (eshell-envvar-names))))

    (define (eshell/set . args)
      "Allow command-ish use of `set'."
      (let ((last-value #f))
        (while (pair? args)
          (set! last-value (eshell-set-variable (car args)
                                                (%cadr args)))
          (set! args (cddr args)))
        last-value))

    (define (pcomplete/eshell-mode/set)
      "Completion function for Eshell's `set'."
      (while (pcomplete-here (eshell-envvar-names))))

    (define (eshell/setq . args)
      "Allow command-ish use of `setq'."
      (let ((last-value #f))
        (while (pair? args)
          (let ((sym (string->symbol (car args)))
                (val (%cadr args)))
            (set! last-value (eshell-eval-variable-set! sym val))
            (set! args (cddr args))))
        last-value))

    (define (pcomplete/eshell-mode/setq)
      "Completion function for Eshell's `setq'."
      (while (and (pcomplete-here (all-completions
                                   (*pcomplete-stub*)
                                   (map symbol->string
                                        custom-variable-names)))
                  (pcomplete-here))))

    (define (eshell/env . args)
      "Implementation of `env' in Lisp."
      (eshell-eval-using-options
       "env" args
       '((#\h "help" #f #f "show this usage screen")
         :external "env"
         :parse-leading-options-only
         :usage "[NAME=VALUE]... [COMMAND]...")
       (if (pair? args)
           (or (eshell-parse-local-variables args)
               (throw 'eshell-replace-command
                      (list 'eshell-named-command (car args)
                            (list 'quote (cdr args)))))
           (eshell-with-buffered-print
             (dolist (setting (sort (eshell-environment-variables)
                                    string-lessp))
               (eshell-buffered-print setting "\n"))))))

    (define-command (eshell-insert-envvar envvar-name)
      "Insert ENVVAR-NAME into the current buffer at point."
      (interactive
       (list (completing-read "Name of environment variable: "
                              (eshell-envvar-names) #f #t)))
      (insert-and-inherit "$" envvar-name))

    (define (eshell-envvar-names . rest)
      "Return a list of currently visible environment variable names."
      (let ((environment (if (pair? rest) (car rest) #f)))
        (delete-dups
         (append
          ;; Real environment variables
          (mapcar (lambda (x)
                    (let ((pos (string-search "=" x)))
                      (substring x 0 (or pos (%length x)))))
                  (or environment (%eshell-process-environment)))
          ;; Eshell variable aliases
          (mapcar (lambda (entry) (car entry))
                  (eshell-variable-aliases-list))))))

    (define (eshell-environment-variables)
      "Return a `process-environment', fully updated.
This involves setting any variable aliases which affect the
environment, as specified in `eshell-variable-aliases-list'."
      (let ((process-environment (%eshell-copy-environment)))
        (dolist (var-alias (eshell-variable-aliases-list))
          (if (nth 2 var-alias)
              (set! process-environment
                    (setenv-internal process-environment
                                     (car var-alias)
                                     (eshell-stringify
                                      (or (eshell-get-variable (car var-alias))
                                          ""))
                                     #t))))
        process-environment))

    ;;----------------------------------------------------------------
    ;; Variable reference parsing
    ;;----------------------------------------------------------------

    (define (eshell-parse-variable)
      "Parse the next variable reference at point.
The variable name could refer to either an environment variable, or a
Lisp variable.  The priority order depends on the setting of
`eshell-prefer-lisp-variables'.

Its purpose is to call `eshell-parse-variable-ref', and then to
process any indices that come after the variable reference."
      (let* ((get-len (if (eqv? (char-after) #\#)
                          (begin (goto-char (+ (point) 1)) #t)
                          #f))
             (splice (if (eqv? (char-after) #\@)
                         (begin (goto-char (+ (point) 1)) #t)
                         #f))
             (value (eshell-parse-variable-ref get-len))
             (indices (and (not (eobp))
                           (eqv? (char-after) #\[)
                           (eshell-parse-indices))))
        (set! value (list 'let
                          (list (list 'indices
                                      (eshell-prepare-indices indices)))
                          value))
        (when get-len
          (set! value (list 'length value)))
        (when (*eshell-current-quoted*)
          (if splice
              (begin
                (set! value (list 'eshell-list-to-string value))
                (set! splice #f))
              (set! value (list 'eshell-stringify value #t))))
        (when splice
          (set! value (list 'eshell-splice-args value)))
        value))

    (define (eshell-parse-variable-ref . rest)
      "Eval a variable reference.
Returns a Lisp form which, if evaluated, will return the value of the
variable.

If MODIFIER-P is non-nil, the value of the variable will be
modified by some function.  If MODIFIER-P is nil, the value will be
used as-is; this allows optimization of some kinds of variable
references."
      (let ((modifier-p (if (pair? rest) (car rest) #f)))
        (cond
         ((eqv? (char-after) #\{)
          (let ((end (eshell-find-delimiter #\{ #\})))
            (unless end
              (throw 'eshell-incomplete "${"))
            (goto-char (+ (point) 1))
            (let ((subcmd (or (eshell-unescape-inner-double-quote end)
                              (cons (point) end))))
              (let ((form (parameterize ((*eshell-current-quoted* #f))
                            (eshell-parse-command subcmd))))
                (goto-char (+ end 1))
                (list 'eshell-apply-indices
                      (list 'eshell-convert
                            (list 'eshell-command-to-value
                                  (list 'eshell-as-subcommand form))
                            (if (and (not modifier-p)
                                     (*eshell-current-quoted*))
                                (list 'not 'indices)
                                #f))
                      'indices
                      (*eshell-current-quoted*))))))
         ((eqv? (char-after) #\<)
          (let ((end (eshell-find-delimiter #\< #\>)))
            (unless end
              (throw 'eshell-incomplete "$<"))
            (goto-char (+ (point) 1))
            (let* ((temp (make-temp-file (*temporary-file-directory*)))
                   (subcmd (or (eshell-unescape-inner-double-quote end)
                               (cons (point) end))))
              (let ((parsed (parameterize ((*eshell-current-quoted* #f))
                              (eshell-parse-command subcmd))))
                (goto-char (+ end 1))
                (list 'eshell-with-handles
                      (list temp (list 'quote 'overwrite))
                      (list 'eshell-as-subcommand parsed)
                      (list 'ignore
                            (list 'nconc 'eshell-this-command-hook
                                  (list 'list
                                        (lambda ()
                                          (delete-file temp)
                                          (let ((buffer (get-file-buffer temp)))
                                            (when buffer
                                              (kill-buffer buffer)))))))
                      (list 'eshell-apply-indices temp 'indices
                            (*eshell-current-quoted*)))))))
         ((eqv? (char-after) #\()
          (guard (e ((error-object? e)
                     (let ((msg (error-object-message e)))
                       (if (and (string? msg)
                                (or (string-search "end of input" msg)
                                    (string-search "End of file" msg)))
                           (throw 'eshell-incomplete "$(")
                           (raise e)))))
            (let* ((here (point))
                   (unescaped (eshell-unescape-inner-double-quote (point-max)))
                   (str (or unescaped
                            (buffer-substring-no-properties here (point-max))))
                   (obj (read-from-string str)))
              (if unescaped
                  (goto-char (point-max))
                  (goto-char (+ here (cdr obj))))
              (list 'eshell-apply-indices
                    (list 'eshell-command-to-value
                          (list 'eshell-lisp-command
                                (list 'quote (car obj))))
                    'indices
                    (*eshell-current-quoted*)))))
         ((let ((c (char-after)))
            (and c
                 (or (eqv? c #\')
                     (if (*eshell-current-quoted*)
                         (and (eqv? c #\\)
                              (let ((n (char-after (+ (point) 1))))
                                (and n (eqv? n #\"))))
                         (eqv? c #\")))))
          (let ((unescaped (eshell-unescape-inner-double-quote (point-max))))
            (eshell-with-temp-command (or unescaped (cons (point) (point-max)))
              (let ((name #f))
                (let ((delim (catch 'eshell-incomplete
                               (lambda ()
                                 (set! name (if (eqv? (char-after) #\')
                                                (eshell-parse-literal-quote)
                                                (eshell-parse-double-quote)))
                                 #f)
                               (lambda (key . vals)
                                 (and (pair? vals) (car vals))))))
                  (when delim
                    (throw 'eshell-incomplete (concat "$" delim)))
                  (when name
                    (list 'eshell-get-variable (eshell--eval name)
                          'indices (*eshell-current-quoted*))))))))
         ((%assoc (char-to-string (char-after))
                 (eshell-variable-aliases-list))
          (goto-char (+ (point) 1))
          (list 'eshell-get-variable
                (char-to-string (char-before)) 'indices
                (*eshell-current-quoted*)))
         ((looking-at (*eshell-variable-name-regexp*))
          (let ((name (match-string 0)))
            (goto-char (match-end 0))
            (list 'eshell-get-variable name 'indices
                  (*eshell-current-quoted*))))
         (else
          (error "Invalid variable reference")))))

    (define (eshell-parse-indices)
      "Parse and return a list of index-lists.
This produces a series of Lisp forms to be processed by
`eshell-prepare-indices' and ultimately evaluated by
`eshell-do-eval'."
      (let ((indices '()))
        (while (eqv? (char-after) #\[)
          (let ((end (eshell-find-delimiter #\[ #\])))
            (if (not end)
                (throw 'eshell-incomplete "[")
                (begin
                  (goto-char (+ (point) 1))
                  (let ((cmd (or (eshell-unescape-inner-double-quote end)
                                 (cons (point) end))))
                    (eshell-with-temp-command cmd
                      (parameterize ((*eshell-current-quoted* #f))
                        (set! indices
                              (cons (eshell-parse-arguments
                                     (point-min) (point-max))
                                    indices)))))
                  (goto-char (+ end 1))))))
        (nreverse indices)))

    (define (eshell-parse-index index)
      "Parse a single INDEX in string form.
If INDEX looks like a number, return that number.

If INDEX looks like \"[BEGIN]..[END]\", where BEGIN and END look
like integers, return a cons cell of BEGIN and END as numbers;
BEGIN and/or END can be omitted here, in which case their value
in the cons is nil.

Otherwise (including if INDEX is not a string), return
the original value of INDEX."
      (cond
       ((and (stringp index) (eshell--numeric-string-p index))
        (string->number index))
       ((and (stringp index) (eshell--range-string-p index))
        (eshell--string-to-range index))
       (else index)))

    (define (eshell-eval-indices indices)
      "Evaluate INDICES, a list of index-lists generated by `eshell-parse-indices'."
      (make-obsolete 'eshell-eval-indices 'eshell-prepare-indices "30.1")
      (mapcar (lambda (i)
                (mapcar (lambda (f) (eshell--eval f)) i))
              indices))

    (define (eshell-prepare-indices indices)
      "Prepare INDICES to be evaluated by Eshell.
INDICES is a list of index-lists generated by `eshell-parse-indices'."
      (cons 'list
            (mapcar (lambda (idx-list)
                      (cons 'list
                            (mapcar eshell-term-as-value idx-list)))
                    indices)))

    ;;----------------------------------------------------------------
    ;; Getting and setting variables
    ;;----------------------------------------------------------------

    (define (%eshell-non-cons-target target)
      (if (and (not (procedure? target)) (pair? target))
          (car target)
          target))

    (define (eshell-get-variable name . rest)
      "Get the value for the variable NAME.
INDICES is a list of index-lists (see `eshell-parse-indices').
If QUOTED is non-nil, this was invoked inside double-quotes."
      (let ((indices (if (pair? rest) (car rest) #f))
            (quoted (if (and (pair? rest) (pair? (cdr rest)))
                        (cadr rest) #f)))
        (let ((alias (%assoc name (eshell-variable-aliases-list))))
          (if alias
              (let ((target (nth 1 alias)))
                (set! target (%eshell-non-cons-target target))
                (cond
                 ((procedure? target)
                  (if (nth 3 alias)
                      (eshell-apply-indices (target) indices quoted)
                      (let* ((arity (func-arity target))
                             (max-arity (cdr arity)))
                        (if (or (eq? max-arity 'many)
                                (and (number? max-arity) (>= max-arity 2)))
                            (target indices quoted)
                            (begin
                              (display-warning
                               '(eshell variable-alias)
                               (concat
                                "Function for `eshell-variable-aliases-list' "
                                "entry should accept two arguments: INDICES "
                                "AND QUOTED."))
                              (target indices))))))
                 ((symbol? target)
                  (eshell-apply-indices
                   (eshell-eval-variable-value target) indices quoted))
                 (else
                  (eshell-get-variable target indices quoted))))
              (begin
                (unless (stringp name)
                  (error "Unknown variable `~a'" (eshell-stringify name)))
                (eshell-apply-indices
                 (let ((sym (string->symbol name)))
                   (if (and (eshell-eval-variable-bound? sym)
                            (or (*eshell-prefer-lisp-variables*)
                                (memq sym (or (*eshell--local-vars*) '()))
                                (not (%eshell-getenv name))))
                       (eshell-eval-variable-value sym)
                       (%eshell-getenv name)))
                 indices quoted))))))

    (define (eshell-set-variable name value)
      "Set the variable named NAME to VALUE.
NAME can be a string (in which case it refers to an environment
variable or variable alias) or a symbol (in which case it refers
to a Lisp variable)."
      (let ((alias (%assoc name (eshell-variable-aliases-list))))
        (if alias
            (let ((target (nth 1 alias)))
              (cond
               ((procedure? target) (set! target #f))
               ((pair? target) (set! target (cdr target))))
              (cond
               ((procedure? target)
                (target #f value))
               ((%nil? target)
                (unless (*eshell-in-local-scope-p*)
                  (error "Variable `~a' is not settable"
                         (eshell-stringify name)))
                (set!eshell-variable-aliases-list
                 (cons (list name (lambda () value) #t #t)
                       (eshell-variable-aliases-list)))
                value)
               ((and (*eshell-prefer-lisp-variables*)
                     (stringp target))
                (eshell-set-variable (string->symbol target) value))
               (else
                (eshell-set-variable target value))))
            (cond
             ((stringp name)
              (%eshell-setenv name value))
             ((symbol? name)
              (eshell-eval-variable-set! name value))
             (else
              (error "Unknown variable `~a'" (eshell-stringify name)))))))

    (define (%eshell-seq-elt sequence index)
      (cond
       ((vector? sequence) (vector-ref sequence index))
       ((string? sequence) (string-ref sequence index))
       ((pair? sequence) (nth index sequence))
       ((null? sequence) #f)
       (else (error "Unknown sequence: ~a" sequence))))

    (define (%eshell-seq-subseq sequence start end)
      (if (%non-nil? end)
          (seq-subseq sequence start end)
          (seq-subseq sequence start)))

    (define (eshell-apply-indices value indices . rest)
      "Apply to VALUE all of the given INDICES, returning the sub-result.
The format of INDICES is:

  ((INT-OR-NAME-OR-OTHER INT-OR-NAME INT-OR-NAME ...)
   ...)

Each member of INDICES represents a level of nesting.  If the first
member of a sublist is not an integer or name, and the value it's
referencing is a string, that will be used as the regexp with which
is to divide the string into sub-parts.  The default is whitespace.
Otherwise, each INT-OR-NAME refers to an element of the list value.
Integers imply a direct index, and names, an associate lookup using
`assoc'.

If QUOTED is non-nil, this was invoked inside double-quotes.  This
affects the behavior of splitting strings: without quoting, the split
values are marked as numbers via `eshell-mark-numeric-string' if
possible; with quoting, they're left as plain strings."
      (let ((quoted (if (pair? rest) (car rest) #f)))
        (dolist (orig-refs indices value)
          (let ((refs orig-refs))
            ;; For string values, check if the first index looks like a
            ;; regexp, and if so, use that to split the string.
            (when (stringp value)
              (let ((separator #f)
                    (first (car refs)))
                (when (stringp (eshell-parse-index first))
                  (set! separator first)
                  (set! refs (cdr refs)))
                (set! value (split-string value separator))
                (unless quoted
                  (set! value (mapcar eshell-mark-numeric-string value)))))
            (cond
             ((< (%length refs) 0)
              (error "Invalid array variable index: ~a"
                     (eshell-stringify refs)))
             ((= (%length refs) 1)
              (set! value (eshell-index-value value (car refs))))
             (else
              (let ((new-value '()))
                (dolist (ref refs)
                  (push (eshell-index-value value ref) new-value))
                (set! value (nreverse new-value)))))))))

    (define (eshell-index-value value index)
      "Reference VALUE using the given INDEX."
      (let ((parsed-index (eshell-parse-index index)))
        (if (ring-p value)
            (cond
             ((integer? parsed-index)
              (ring-ref value parsed-index))
             ((eshell-range-p parsed-index)
              (let* ((len (ring-length value))
                     (begin (eshell-range-begin parsed-index))
                     (end (eshell-range-end parsed-index))
                     (real-begin (mod (or begin 0) len))
                     (real-end (mod (or end len) len)))
                (when (and (= real-end 0)
                           (not (and (number? end) (= end 0))))
                  (set! real-end len))
                (ring-convert-sequence-to-ring
                 (seq-subseq (ring-elements value) real-begin real-end))))
             (else
              (error "Invalid index for ring: ~a" index)))
            (cond
             ((integer? parsed-index)
              (when (< parsed-index 0)
                (set! parsed-index (+ parsed-index (%length value))))
              (%eshell-seq-elt value parsed-index))
             ((eshell-range-p parsed-index)
              (%eshell-seq-subseq value
                                  (or (eshell-range-begin parsed-index) 0)
                                  (eshell-range-end parsed-index)))
             (else
              ;; INDEX is some non-integer value, so treat VALUE as an alist.
              (let ((cell (%assoc parsed-index value)))
                (and cell (cdr cell))))))))

    ;;----------------------------------------------------------------
    ;; Variable name completion
    ;;----------------------------------------------------------------

    (define (eshell-complete-variable-reference)
      "If there is a variable reference, complete it."
      (let ((arg (pcomplete-actual-arg)))
        (let ((re (concat "\\$\\(?:[#@]\\)?\\(?:\\("
                          (*eshell-variable-name-regexp*)
                          "*\\)\\'\\|\\(['\"]\\)\\(.+\\)\\)")))
          (when-e (string-match re arg)
            (*pcomplete-stub* (substring arg (match-beginning 1)))
            (let ((delimiter (match-string 2 arg)))
              ;; When finished with completion, insert the trailing
              ;; delimiter, if any, and add a trailing slash if the
              ;; variable refers to a directory.
              (let ((old (*pcomplete-exit-function*)))
                (*pcomplete-exit-function*
                 (lambda (variable status)
                   (if (eq? status 'finished)
                       (begin
                         (when delimiter
                           (if (looking-at (regexp-quote delimiter))
                               (goto-char (match-end 0))
                               (insert delimiter)))
                         (let ((value (eshell-get-variable variable)))
                           (if (and (stringp value)
                                    (file-directory-p value))
                               (begin
                                 (insert "/")
                                 ;; Tell Pcomplete not to insert its own
                                 ;; termination string.
                                 #t)
                               (old variable status))))
                       (old variable status)))))
              (throw 'pcomplete-completions (eshell-variables-list)))))))

    (define (eshell-variables-list)
      "Generate list of applicable variables."
      (let ((argname (*pcomplete-stub*)))
        (sort
         (append (eshell-envvar-names)
                 (all-completions
                  argname
                  (map symbol->string custom-variable-names)))
         string-lessp)))

    (define (eshell-complete-variable-assignment)
      "If there is a variable assignment, allow completion of entries."
      (catch 'not-assignment
        (lambda ()
          ;; The current argument can only be a variable assignment if all
          ;; arguments leading up to it are also variable assignments.
          (dotimes (offset (+ (*pcomplete-index*) 1))
            (unless (string-match
                     (concat "\\`" (*eshell-variable-name-regexp*) "=")
                     (pcomplete-actual-arg 'first offset))
              (throw 'not-assignment #f)))
          ;; We have a variable assignment.  Handle it.
          (let ((arg (pcomplete-actual-arg))
                (pos (match-end 0)))
            (when (string-match "\\(:\\)[^:]*\\'" arg)
              (set! pos (match-end 1)))
            (*pcomplete-stub* (substring arg pos))
            (throw 'pcomplete-completions (pcomplete-entries))))
        (lambda (key val) val)))

    ;;----------------------------------------------------------------
    ;; Setup
    ;;----------------------------------------------------------------

    (eshell-register-eval-function! 'eshell-set-variable eshell-set-variable)
    (eshell-register-eval-function! 'eshell-get-variable eshell-get-variable)
    (eshell-register-eval-function! 'eshell-apply-indices
                                   eshell-apply-indices)
    (eshell-register-eval-function! 'eshell-copy-environment
                                   %eshell-copy-environment)
    (eshell-register-eval-function! 'eshell-list-to-string
                                   eshell-list-to-string)
    (eshell-register-eval-function! 'length %length)

    (define (%reg-param name param)
      (eshell-register-eval-variable! name
        (lambda () (param))
        (lambda (value) (param value))))

    (%reg-param 'eshell-in-local-scope-p *eshell-in-local-scope-p*)
    (%reg-param 'eshell-prefer-lisp-variables
                *eshell-prefer-lisp-variables*)
    (eshell-register-eval-variable! 'eshell-variable-aliases-list
      (lambda () (eshell-variable-aliases-list))
      (lambda (value) (set!eshell-variable-aliases-list value)))
    (%reg-param 'comint-pager *comint-pager*)

    (eshell-register-eval-variable! 'process-environment
      (lambda () (%eshell-process-environment))
      %eshell-set-process-environment!)

    (eshell-register-eval-variable! 'eshell-path-env-list
      (lambda () (eshell-path-env-list))
      (lambda (value) (set!eshell-path-env-list value)))

    (eshell-register-eval-variable! 'eshell-inside-emacs
      (lambda () (eshell-inside-emacs))
      (lambda (value) (set!eshell-inside-emacs value)))

    (*eshell-environment-variables-function* eshell-environment-variables)

    (eshell-register-alias-function! "define" eshell/define)
    (eshell-register-alias-function! "export" eshell/export)
    (eshell-register-alias-function! "unset" eshell/unset)
    (eshell-register-alias-function! "set" eshell/set)
    (eshell-register-alias-function! "setq" eshell/setq)
    (eshell-register-alias-function! "env" eshell/env)

    (register-pcomplete-function! 'pcomplete/eshell-mode/export
                                  pcomplete/eshell-mode/export)
    (register-pcomplete-function! 'pcomplete/eshell-mode/unset
                                  pcomplete/eshell-mode/unset)
    (register-pcomplete-function! 'pcomplete/eshell-mode/set
                                  pcomplete/eshell-mode/set)
    (register-pcomplete-function! 'pcomplete/eshell-mode/setq
                                  pcomplete/eshell-mode/setq)))
