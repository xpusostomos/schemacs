(define-library (schemacs env)
  ;; This library mirrors GNU Emacs's `lisp/env.el' - the environment
  ;; variable layer: `setenv-internal', `setenv', `getenv',
  ;; `with-environment-variables' and `substitute-env-vars'.
  ;;
  ;; **`process-environment' lives here.** In Emacs it is a DEFVAR in
  ;; `process.c' (and `initial-environment' one in `emacs.c'), with
  ;; `env.el' defining the two accessors over it. The variable's home
  ;; in this tree was `(schemacs process)'; it moved down here because
  ;; `getenv`/`setenv` are its only readers that must sit below
  ;; `process.scm` - `env.scm` is what `fileio.scm` and `files.scm`
  ;; import - and it is `process.scm` that imports and re-exports it
  ;; now (a named placement departure). The parameter keeps its stars;
  ;; `initial-environment', which inherits no stars, is the plain
  ;; variable the boot's environment answers.
  ;;
  ;; **What is not carried**: `setenv''s interactive specification
  ;; (`read-envvar-name` is `minibuf.c`'s and the minibuffer is above
  ;; this library), the `locale-coding-system` re-encoding of names and
  ;; values (strings here are Unicode and the child environment is
  ;; written as UTF-8), `setenv'''s `TZ' arm (`set-time-zone-rule` is
  ;; not ported), and `getenv'''s frame-`display' arm (`#ifndef
  ;; HAVE_PGTK` in the C as well - this tree's frames have no such
  ;; parameter). `getenv'''s `initial-environment' fallback for
  ;; `DISPLAY' is carried.

  (import
    (scheme base)
    (scheme char)
    (only (guile) environ syntax syntax-case)
    (only (schemacs fns) string-search concat make-hash-table gethash puthash)
    (only (schemacs search)
          match-beginning match-end match-string replace-match string-match
          string-match-p regexp-quote)
    (only (schemacs buffer) *case-fold-search*)
    )

  (export
   *process-environment* initial-environment
   %child-environment
   setenv-internal setenv getenv getenv-internal with-environment-variables
   env--substitute-vars-regexp
   substitute-env-vars
   )

  (begin

    ;;----------------------------------------------------------------
    ;; The environment list - `process.c''s DEFVAR, here
    ;;----------------------------------------------------------------

    (define initial-environment (environ))
    (set! initial-environment initial-environment)
    ;; ^ GNU Emacs's `initial-environment' (`emacs.c'): "List of
    ;; environment variables inherited from the parent process." A
    ;; plain `defvar` a user may `setq`, with the self-assignment
    ;; against the compiler's constant folding.

    (define *process-environment* (make-parameter initial-environment))
    ;; ^ `process-environment': "List of overridden environment
    ;; variables... Each element of this list is a string of the form
    ;; `NAME=VALUE' (the variable `NAME' is set to `VALUE') or just
    ;; `NAME' (the variable `NAME' is removed)." A parameter: the C
    ;; `let`-binds it around code that reads it frames down, which is
    ;; this tree's test for one.

    ;;----------------------------------------------------------------
    ;; `setenv-internal' - `env.el:106'
    ;;----------------------------------------------------------------

    (define (setenv-internal env variable value keep-empty)
      "Set VARIABLE to VALUE in ENV, adding empty entries if KEEP-EMPTY.
Changes ENV by side-effect, and returns its new value."
      ;; GNU Emacs's `setenv-internal' (`env.el:106'). The C's `while'
      ;; over the string entries is a named loop; the `prev' splice is
      ;; the `setcdr', and the head deletion is the special case the C
      ;; handles before the loop. `case-fold-search` is nil in the C -
      ;; here the parameter, bound around the matches.
      ;;--------------------------------------------------------------
      (let ((pattern (concat "\\`" (regexp-quote variable)
                             "\\(=\\|\\'\\)")))
        (parameterize ((*case-fold-search* #f))
          (if (and (not value)
                   (not keep-empty)
                   (pair? env)
                   (string? (car env))
                   (string-match-p pattern (car env)))
              (cdr env)
              (let ((finish
                     (lambda (found)
                       (if (and (not found) (or value keep-empty))
                           (cons (if value
                                     (concat variable "=" value)
                                     variable)
                                 env)
                           env))))
                (let loop ((scan env) (prev #f))
                  (cond
                   ((or (not (pair? scan)) (not (string? (car scan))))
                    (finish #f))
                   ((string-match-p pattern (car scan))
                    (if value
                        (set-car! scan (concat variable "=" value))
                        (if keep-empty
                            (set-car! scan variable)
                            (set-cdr! prev (cdr scan))))
                    (finish #t))
                   (else (loop (cdr scan) scan)))))))))

    ;;----------------------------------------------------------------
    ;; `setenv' and `getenv' - `env.el:142', `:198'
    ;;----------------------------------------------------------------

    (define (setenv variable . rest)
      "Set the value of the environment variable named VARIABLE to VALUE.
VARIABLE should be a string.  VALUE is optional; if not provided or
nil, the environment variable VARIABLE will be removed.

SUBSTITUTE-ENV-VARS, if non-nil, means to substitute environment
variables in VALUE with `substitute-env-vars', which see.

The return value is the new value of VARIABLE, or nil if
it was removed from the environment.

This function works by modifying `process-environment'."
      ;; GNU Emacs's `setenv' (`env.el:142'). Not carried: the
      ;; interactive specification (`read-envvar-name` is the
      ;; minibuffer's), the `locale-coding-system` re-encoding, and the
      ;; `TZ' arm (`set-time-zone-rule` is not ported).
      ;;--------------------------------------------------------------
      (let ((value (and (pair? rest) (car rest)))
            (substitute (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (when (and value substitute)
          (set! value (substitute-env-vars value)))
        (when (string-search "=" variable)
          (error "Environment variable name `~a' contains `='" variable))
        (*process-environment*
         (setenv-internal (*process-environment*) variable value #t))
        value))

    (define (%getenv-internal-1 variable env)
      ;; `getenv_internal_1' (`callproc.c:1680'): the value as a
      ;; string, the symbol `negative` for a lone `NAME' entry (which
      ;; means the variable is removed), or #f when ENV names it not.
      ;;--------------------------------------------------------------
      (let ((len (string-length variable)))
        (let loop ((env env))
          (cond
           ((not (pair? env)) #f)
           ((let ((entry (car env)))
              (and (string? entry)
                   (>= (string-length entry) len)
                   (string=? (substring entry 0 len) variable)))
            (let ((entry (car env)))
              (if (> (string-length entry) len)
                  (if (char=? (string-ref entry len) #\=)
                      (substring entry (+ len 1))
                      (loop (cdr env)))
                  'negative)))
           (else (loop (cdr env)))))))

    (define (getenv variable . rest)
      "Get the value of environment variable VARIABLE.
VARIABLE should be a string.  Value is nil if VARIABLE is undefined in
the environment.  Otherwise, value is a string.

Otherwise, this function searches `process-environment' for
VARIABLE and returns its value if found.  If not found, and VARIABLE
is \"DISPLAY\", it searches the `initial-environment' list."
      ;; GNU Emacs's `getenv' (`env.el:198'). The optional FRAME is
      ;; read and ignored: its `display' parameter arm is excluded in
      ;; the C too when the build is PGTK (`#ifndef HAVE_PGTK`), and
      ;; this tree's frames carry no such parameter.
      ;;--------------------------------------------------------------
      (let ((found (%getenv-internal-1 variable (*process-environment*))))
        (cond
         ((eq? found 'negative) #f)
         ((string? found) found)
         ((equal? variable "DISPLAY")
          (let ((initial (%getenv-internal-1 variable initial-environment)))
            (if (eq? initial 'negative) #f initial)))
         (else #f))))

    (define (getenv-internal variable . env-arg)
      ;; GNU Emacs's `getenv-internal' (`callproc.c') - the C function
      ;; `getenv' stands on - answers the value in ENV (or
      ;; `process-environment'), with no fallback and with a removed
      ;; variable answering nil.
      (let* ((env (if (pair? env-arg) (car env-arg) #f))
             (found (%getenv-internal-1
                     variable
                     (if env env (*process-environment*)))))
        (if (eq? found 'negative) #f found)))

    (define-syntax with-environment-variables
      ;; GNU Emacs's `with-environment-variables' (`env.el:228'): "Set
      ;; VARIABLES in the environment and execute BODY. VARIABLES is a
      ;; list of variable settings of the form (VAR VALUE), where VAR
      ;; is the name of the variable (a string) and VALUE is its value
      ;; (also a string). The previous values will be restored upon
      ;; exit." A `let` of a copied `process-environment` and one
      ;; `setenv` per setting; the copy is `list-copy` ((scheme base)),
      ;; `copy-sequence` living above this library.
      ;;--------------------------------------------------------------
      (lambda (stx)
        (syntax-case stx ()
          ((_ ((var val) ...) body ...)
           #'(parameterize ((*process-environment*
                             (list-copy (*process-environment*))))
               (setenv var val) ...
               body ...)))))

    (define env--substitute-vars-regexp
      ;; GNU Emacs's `env--substitute-vars-regexp' (env.el:60):
      ;;
      ;;   "\\$\\(?:\\(?1:[[:alnum:]_]+\\)\\|{\\(?1:[^{}]+\\)}\\|\\$\\)"
      ;;
      ;; which is `$NAME', `${NAME}' or `$$' - NAME in group 1 for the
      ;; first two, and group 1 unset for the third, which is how
      ;; `substitute-env-vars' tells "a variable to look up" from "a
      ;; literal dollar sign".
      ;;
      ;; Emacs spells the outer group *shy* (`\(?:') and the inner ones
      ;; *numbered* (`\(?1:') so that both alternatives share group 1.
      ;; glibc's ERE, which is the engine underneath this tree, has no
      ;; spelling for either - our translator rejects `\(?' outright.
      ;; The same match is spelled here with plain groups in an order
      ;; that keeps the distinction: `$$' first and matching no group,
      ;; then the bare name as group 1 and the braced one as group 2.
      ;; A caller asking `(match-beginning 1)' and `(match-beginning 2)'
      ;; gets the same three-way answer the C does.
      ;;
      ;; `[{]' and `[}]' are how a literal brace is written here: an
      ;; unescaped `{' is an interval operator to ERE, and a bracket
      ;; expression is copied through the translation verbatim.
      ;;
      ;; The pattern is written in the *Emacs* dialect, as the original
      ;; is, because that is what `string-match' reads - `\|' for
      ;; alternation and `\(' `\)' for a group. Writing it in ERE
      ;; syntax instead gets `|' escaped by the translation into a
      ;; literal and the pattern matches nothing at all.
      ;;--------------------------------------------------------------
      "\\$\\$\\|\\$\\([[:alnum:]_]+\\)\\|\\$[{]\\([^{}]+\\)[}]")

    (define (substitute-env-vars string . rest)
      ;; GNU Emacs's `substitute-env-vars' (env.el:63): "Substitute
      ;; environment variables referred to in STRING. `$FOO' where FOO
      ;; is an environment variable name means to substitute the value of
      ;; that variable. The variable name should be terminated with a
      ;; character not a letter, digit or underscore; otherwise, enclose
      ;; the entire variable name in braces. ... Use `$$' to insert a
      ;; single dollar sign."
      ;;
      ;; WHEN-UNDEFINED: nil replaces an undefined variable with the
      ;; empty string; a function is called with the name and should
      ;; answer the replacement or nil to leave the reference alone; any
      ;; other non-nil leaves it alone.
      ;;--------------------------------------------------------------
      (let ((when-undefined (if (pair? rest) (car rest) #f)))
        (let loop ((start 0) (string string))
          (if (not (string-match env--substitute-vars-regexp string start))
              string
              (let ((whole (match-string 0 string)))
                (if (string=? whole "$$")
                    ;; a literal dollar sign, and on past it
                    (loop (+ 1 (match-beginning 0))
                          (replace-match "$" #t #t string))
                    (let* ((var (or (match-string 1 string)
                                    (match-string 2 string)))
                           (value (getenv var)))
                      (cond
                       ;; an undefined variable, when the caller asked for
                       ;; the reference to be left standing
                       ((and (not value)
                             (if (procedure? when-undefined)
                                 (let ((answered (when-undefined var)))
                                   (set! value answered)
                                   (not answered))
                                 when-undefined))
                        (loop (match-end 0) string))
                       (else
                        (let ((value (or value "")))
                          ;; on past what was put in, so that a value
                          ;; holding a `$' is not substituted again -
                          ;; the C's `(+ (match-beginning 0) (length
                          ;; value))'
                          (loop (+ (match-beginning 0) (string-length value))
                                (replace-match value #t #t string))))))))))))


    ;;----------------------------------------------------------------
    ;; `make_environment_block' - `callproc.c:1816'
    ;;----------------------------------------------------------------
    ;;
    ;; The child environment is `process-environment', deduplicated the
    ;; C's way: `add_env' keeps the *first* definition of each name.
    ;; Passing duplicate `NAME=VALUE' entries to execve is not the same
    ;; thing - bash resolves a repeated `TERM=dumb' against a later
    ;; `TERM=xterm-256color' to the last one, where Emacs's C block
    ;; has only the first.  `PWD' is prepended with the directory being
    ;; used, if the initial environment had a `PWD'; entries without
    ;; `=' are placeholders removed at the end (the C's "Remove
    ;; variable names without values", `:1931'), but a lone name that
    ;; comes before a `NAME=VALUE' entry hides the latter's value, as
    ;; `add_env' compares names up to `=' or end.

    (define (%pwd-value dir)
      ;; The C's `pwd_var`: DIR without trailing slashes, leaving "/"
      ;; and "//" alone (`callproc.c:1836').
      (let ((len (string-length dir)))
        (let loop ((i len))
          (if (and (> i 2) (char=? (string-ref dir (- i 1)) #\/))
              (loop (- i 1))
              (substring dir 0 i)))))

    (define (%env-name entry)
      (let ((eq (string-search "=" entry)))
        (if eq (substring entry 0 eq) entry)))

    (define (%child-environment dir)
      ;; `add_env`'s duplicate check is quadratic in the C too, but the
      ;; C's inner loop runs in machine code; the same scan interpreted
      ;; here cost most of a second per `call-process` with ~200
      ;; variables.  A hash of the names kept answers the same
      ;; question: an entry with `=' is dropped when any earlier kept
      ;; entry (a lone name included) has the same name, while a lone
      ;; name is always kept and removed by the final pass.
      (let* ((has-pwd (getenv-internal "PWD" initial-environment))
             (seen (make-hash-table))
             (out '()))
        (define (add! entry)
          (let ((name (%env-name entry)))
            (if (and (string-search "=" entry) (gethash name seen))
                #f
                (begin
                  (puthash name #t seen)
                  (set! out (cons entry out))))))
        (when has-pwd
          (add! (string-append "PWD=" (%pwd-value dir))))
        (let loop ((env (*process-environment*)))
          (if (and (pair? env) (string? (car env)))
              (begin (add! (car env)) (loop (cdr env)))))
        (let loop ((l (reverse out)) (res '()))
          (cond ((null? l) (reverse res))
                ((not (string-search "=" (car l)))
                 (loop (cdr l) res))
                (else (loop (cdr l) (cons (car l) res)))))))

    ))
