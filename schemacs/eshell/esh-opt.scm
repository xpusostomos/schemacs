(define-library (schemacs eshell esh-opt)
  ;; GNU Emacs's `lisp/eshell/esh-opt.el' in the file's order: the
  ;; option-parsing macro `eshell-eval-using-options' and its support
  ;; functions.
  ;;
  ;; Named departures (the full list is in DEPARTURES.md):
  ;;
  ;;   * `esh-ext' is required only at run time in Emacs.  This tree's
  ;;     libraries are loaded by import, and `esh-ext' imports this one,
  ;;     so the two functions used here - `eshell-external-command' and
  ;;     `eshell-search-path' - are seam parameters whose defaults signal
  ;;     until `esh-ext' installs them.
  ;;   * Emacs's dynamic `eshell--args' is the parameter `*eshell--args*'.
  ;;     `(pop (nthcdr AI *eshell--args*))' is `%eshell--pop-at!', which
  ;;     follows `gv.el''s `nthcdr' place setter.
  ;;   * Option SHORT values are Scheme characters (`#\n') rather than
  ;;     Emacs's character codes; `eshell--split-switch' reads the first
  ;;     character with `string-ref' and the `characterp' test is `char?'.
  ;;   * `catch'/'throw' are Guile's (a key, a thunk and a handler).
  ;;   * `eshell-eval-using-options' builds its expansion with the call
  ;;     site's lexical context for the names it binds (`args' and the
  ;;     option symbols), the way Emacs's backquote binds them
  ;;     unhygienically.
  ;;--------------------------------------------------------------

  (import
    (scheme base)
    (only (guile)
          while syntax-case syntax quasisyntax unsyntax unsyntax-splicing
          syntax->datum datum->syntax catch throw)
    (only (schemacs custom) defgroup)
    (only (schemacs core syntax-macros) pop)
    (only (schemacs fns)
          %length concat mapcar nth nthcdr nconc)
    (only (schemacs subr)
          flatten-tree copy-tree user-error delete-dups delq)
    (only (schemacs editfns) format format-message)
    (only (schemacs search)
          string-match match-string save-match-data)
    (only (schemacs eshell esh-util)
          eshell-stringify-list eshell--numeric-string-p))

  (export
   eshell-eval-using-options
   *eshell--args*
   *eshell-external-command-function* *eshell-search-path-function*
   eshell--get-option-symbols
   eshell--do-opts
   eshell-show-usage
   eshell--split-switch
   eshell--set-option
   eshell--process-option
   eshell--process-args)

  (begin

    (defgroup eshell-opt ()
      "Functions for argument parsing in Eshell commands."
      :tag "Option parsing"
      :group 'eshell)

    ;;----------------------------------------------------------------
    ;; User Functions
    ;;----------------------------------------------------------------

    (define-syntax eshell-eval-using-options
      ;; GNU Emacs's `eshell-eval-using-options' (`esh-opt.el:37'):
      ;; "Process NAME's MACRO-ARGS using a set of command line OPTIONS.
      ;; After doing so, stores settings in local symbols as declared by
      ;; OPTIONS; then evaluates BODY-FORMS -- assuming all was OK."
      ;;
      ;; Emacs binds the option variables by name from the quoted OPTIONS
      ;; data.  That is unhygienic in Scheme, so each generated binding
      ;; identifier is given the macro call's lexical context
      ;; (`datum->syntax' on STX), which is what the body's references
      ;; have.
      ;;
      ;; Returns the value of the last form in BODY-FORMS.  If instead an
      ;; external command is run (because of an unknown option), the tag
      ;; `eshell-external' will be thrown with the new process for its
      ;; value.
      ;;
      ;; Lastly, any remaining arguments will be available in the locally
      ;; let-bound variable `args'.
      ;;--------------------------------------------------------------
      (lambda (stx)
        (define (%slist s)
          (let loop ((s s) (out '()))
            (syntax-case s ()
              (() (reverse out))
              ((a . d) (loop (syntax d) (cons (syntax a) out)))
              (_ (reverse out)))))
        (syntax-case stx ()
          ((_ name macro-args options body ...)
           (let* ((options-datum (syntax->datum (syntax options)))
                  (opt-list (if (and (pair? options-datum)
                                     (eq? (car options-datum) 'quote))
                                (cadr options-datum)
                                #f))
                  (option-syms (eshell--get-option-symbols opt-list))
                  (args-id (datum->syntax stx 'args))
                  (temp-id (datum->syntax stx 'temp-args))
                  (body-forms (%slist (syntax (body ...))))
                  (bindings
                   (map (lambda (sym)
                          (let ((id (datum->syntax stx sym)))
                            (quasisyntax (#,id (pop #,args-id)))))
                        option-syms))
                  (quoted-option-syms
                   (datum->syntax stx (list 'quote option-syms)))
                  (temp-expr
                   (if (memq ':preserve-args opt-list)
                       (quasisyntax (copy-tree macro-args))
                       (quasisyntax
                        (eshell-stringify-list
                         (flatten-tree macro-args)))))
                  (do-opts
                   (quasisyntax
                    (eshell--do-opts name #,temp-id macro-args
                                     options #,quoted-option-syms))))
             (quasisyntax
              (let* ((#,temp-id #,temp-expr)
                     (#,args-id #,do-opts)
                     #,@bindings)
                #,@body-forms)))))))

    ;;----------------------------------------------------------------
    ;; Internal Functions
    ;;----------------------------------------------------------------

    ;; Documented part of the interface; see eshell-eval-using-options.
    (define *eshell--args* (make-parameter '()))

    ;; Seams installed by `(schemacs eshell esh-ext)' when it loads.
    (define *eshell-external-command-function*
      (make-parameter
       (lambda (command args)
         (error "esh-ext is not ported"))))
    (define *eshell-search-path-function*
      (make-parameter
       (lambda (name)
         (error "esh-ext is not ported"))))

    (define (%eshell--pop-at! ai)
      ;; Emacs's `(pop (nthcdr AI *eshell--args*))': the gv `nthcdr'
      ;; place's getter and setter (`gv.el:394`).  At AI 0 the binding
      ;; itself is set; otherwise the preceding cell's cdr.
      ;;--------------------------------------------------------------
      (let ((args (*eshell--args*)))
        (if (= ai 0)
            (if (pair? args)
                (let ((v (car args)))
                  (*eshell--args* (cdr args))
                  v)
                (begin
                  (*eshell--args* (if args args '()))
                  #f))
            (let ((cell (nthcdr (- ai 1) args)))
              (if (pair? cell)
                  (let* ((tail (cdr cell))
                         (v (and (pair? tail) (car tail))))
                    (set-cdr! cell (if (pair? tail) (cdr tail) '()))
                    v)
                  (error "Wrong type argument: consp, nil"))))))

    (define (eshell--get-option-symbols options)
      "Get a list of symbols for the specified OPTIONS.
OPTIONS is a list of command-line options from
`eshell-eval-using-options' (which see)."
      (delete-dups
       (delq #f (mapcar (lambda (opt)
                          (and (pair? opt) (list? opt) (nth 3 opt)))
                        options))))

    (define (eshell--do-opts name args orig-args options option-syms)
      "Helper function for `eshell-eval-using-options'.
This code doesn't really need to be macro expanded everywhere."
      (let ((ext-command
             (catch 'eshell-ext-command
               (lambda ()
                 (let ((usage-msg
                        (catch 'eshell-usage
                          (lambda ()
                            (if (and (= (%length args) 0)
                                     (memq ':show-usage options))
                                (eshell-show-usage name options)
                              (begin
                                (set! args (eshell--process-args
                                            name args options option-syms))
                                #f)))
                          (lambda (key value) value))))
                   (if usage-msg
                       (user-error "~a" usage-msg)
                       #f)))
               (lambda (key value) value))))
        (if ext-command
            (throw 'eshell-external
                   ((*eshell-external-command-function*)
                    ext-command orig-args))
            args)))

    (define (eshell-show-usage name options)
      "Display the usage message for NAME, using OPTIONS."
      (let* ((usage-mem (memq ':usage options))
             (usage (format "usage: %s %s\n\n" name
                            (and usage-mem (pair? (cdr usage-mem))
                                 (cadr usage-mem))))
             (extcmd (memq ':external options))
             (post-usage (memq ':post-usage options))
             (had-option #f))
        (while (pair? options)
          (when (or (null? (car options)) (pair? (car options)))
            (let ((opt (car options)))
              (set! had-option #t)
              (cond ((and (nth 0 opt) (nth 1 opt))
                     (set! usage
                           (concat usage
                                   (format "    %-20s %s\n"
                                           (format "-%c, --%s"
                                                   (nth 0 opt) (nth 1 opt))
                                           (nth 4 opt)))))
                    ((nth 0 opt)
                     (set! usage
                           (concat usage
                                   (format "    %-20s %s\n"
                                           (format "-%c" (nth 0 opt))
                                           (nth 4 opt)))))
                    ((nth 1 opt)
                     (set! usage
                           (concat usage
                                   (format "    %-20s %s\n"
                                           (format "    --%s" (nth 1 opt))
                                           (nth 4 opt)))))
                    (else (set! had-option #f)))))
          (set! options (cdr options)))
        (if post-usage
            (set! usage (concat usage
                                (if had-option "\n" "")
                                (and (pair? (cdr post-usage))
                                     (cadr post-usage)))))
        (when extcmd
          (set! extcmd ((*eshell-search-path-function*)
                        (and (pair? (cdr extcmd)) (cadr extcmd))))
          (if extcmd
              (set! usage
                    (concat usage
                            (format-message
                             "
This command is implemented in Lisp.  If an unrecognized option is
passed to this command, the external version `%s'
will be called instead." extcmd)))))
        (throw 'eshell-usage usage)))

    (define (eshell--split-switch switch kind)
      "Split SWITCH into its option name and potential value, if any.
KIND should be the integer 0 if SWITCH is a short option, or 1 if it's
a long option."
      (if (eq? kind 0)
          ;; Short option
          (cons (string-ref switch 0)
                (and (> (%length switch) 1) (substring switch 1)))
        ;; Long option
        (save-match-data
          (string-match "\\([^=]*\\)\\(?:=\\(.*\\)\\)?" switch)
          (cons (match-string 1 switch) (match-string 2 switch)))))

    (define (eshell--set-option name ai opt value options opt-vals)
      "Using NAME's remaining args (index AI), set the OPT within OPTIONS.
VALUE is the potential value of the OPT, coming from args like
\"-fVALUE\" or \"--foo=VALUE\", or nil if no value was supplied.  If
OPT doesn't consume a value, return VALUE unchanged so that it can be
processed later; otherwise, return nil.

If the OPT consumes an argument for its value and VALUE is nil, the
argument list will be modified."
      (if (not (nth 3 opt))
          (eshell-show-usage name options)
        (if (eq? (nth 2 opt) #t)
            (begin
              (set-cdr! (assq (nth 3 opt) opt-vals)
                        (or value
                            (if (> ai (%length (*eshell--args*)))
                                (error "~a: missing option argument" name)
                                (%eshell--pop-at! ai))))
              #f)
            (begin
              (set-cdr! (assq (nth 3 opt) opt-vals)
                        (let ((v (nth 2 opt)))
                          (if (or (not v) (null? v)) #t v)))
              value))))

    (define (eshell--process-option name switch kind ai options opt-vals)
      "For NAME, process SWITCH (of type KIND), from args at index AI.
The SWITCH will be looked up in the set of OPTIONS.

SWITCH should be a string starting with the option to process,
possibly followed by its value, e.g. \"u\" or \"uUSER\".  KIND should
be the integer 0 if it's a short option, or 1 if it's a long option.

The SWITCH is then be matched against OPTIONS.  If KIND is 0 and the
SWITCH matches an option that doesn't take a value, return the
remaining characters in SWITCH to be processed later as further short
options.

If no matching handler is found, and an :external command is defined
\(and available), it will be called; otherwise, an error will be
triggered to say that the switch is unrecognized."
      (let ((switch (eshell--split-switch switch kind))
            (opts options)
            (found #f)
            (remaining #f))
        (while (pair? opts)
          (if (and (or (null? (car opts)) (pair? (car opts)))
                   (equal? (car switch) (nth kind (car opts))))
              (begin
                (set! remaining (eshell--set-option
                                 name ai (car opts) (cdr switch)
                                 options opt-vals))
                (when (and remaining (eq? kind 1))
                  (error "~a: option --~a doesn't allow an argument"
                         name (car switch)))
                (set! found #t)
                (set! opts #f))
              (set! opts (cdr opts))))
        (if found
            remaining
            (let ((extcmd (memq ':external options)))
              (when extcmd
                (set! extcmd ((*eshell-search-path-function*)
                              (and (pair? (cdr extcmd)) (cadr extcmd)))))
              (if extcmd
                  (throw 'eshell-ext-command extcmd)
                  (error (if (char? (car switch))
                             "~a: unrecognized option -~a"
                             "~a: unrecognized option --~a")
                         name (car switch)))))))

    (define (eshell--process-args name args options option-syms)
      "Process the given ARGS for the command NAME using OPTIONS.
OPTION-SYMS is a list of symbols that will hold the processed arguments.

Return a list of values corresponding to each element in OPTION-SYMS,
followed by any additional positional arguments."
      (parameterize ((*eshell--args* args))
        (let* ((opt-vals (mapcar (lambda (sym) (cons sym #f)) option-syms))
               (ai 0)
               (arg #f)
               (pos-argument-found #f))
        (while (and (< ai (%length (*eshell--args*)))
                    ;; Abort if we saw the first pos argument and option is set
                    (not (and pos-argument-found
                              (memq ':parse-leading-options-only options))))
          (set! arg (nth ai (*eshell--args*)))
          (if (not (and (string? arg)
                        ;; A string of length 1 can't be an option; (if
                        ;; it's "-", that generally means stdin).
                        (> (%length arg) 1)
                        (string-match "^-\\(-\\)?\\(.*\\)" arg)))
              ;; Positional argument found, skip
              (begin
                (set! ai (+ ai 1))
                (set! pos-argument-found #t))
            ;; dash or switch argument found, parse
            (let* ((dash (match-string 1 arg))
                   (switch (match-string 2 arg)))
              (%eshell--pop-at! ai)
              (if dash
                  (if (> (%length switch) 0)
                      (eshell--process-option
                       name switch 1 ai options opt-vals)
                      (set! ai (%length (*eshell--args*))))
                  (while (and switch (> (%length switch) 0))
                    (set! switch (eshell--process-option
                                  name switch 0 ai options opt-vals)))))))
        (nconc (mapcar cdr opt-vals) (*eshell--args*)))))

    ))
