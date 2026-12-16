(define-library (schemacs eshell em-alias)
  ;; GNU Emacs's `lisp/eshell/em-alias.el' in file order.
  ;;
  ;; Named departures:
  ;;   * Options are starred `define-custom' parameters; hooks keep
  ;;     Emacs's unstarred names.
  ;;   * `eshell-command-aliases-list' is dynamically let-bound in
  ;;     `eshell-read-aliases-list', so it is the parameter
  ;;     `*eshell-command-aliases-list*'.
  ;;   * `eshell-failed-commands-alist' is buffer-local via
  ;;     `make-local-variable' in Emacs; here it is a buffer-local
  ;;     accessor pair over the parameter `*eshell-failed-commands-alist*'.
  ;;   * `eshell-prevent-alias-expansion' is a parameter because generated
  ;;     forms `let'-bind it, and it is registered with the evaluator's
  ;;     variable registry under its unstarred Emacs name.
  ;;   * `eshell/alias' is registered in the alias-function registry
  ;;     (esh-util) with the `eshell-alias' module symbol, because this
  ;;     tree has no obarray/`symbol-file' lookup for `eshell/NAME'.
  ;;   * `eshell-fix-bad-commands` reads with `read-from-minibuffer`, as
  ;;     Emacs's `read-string` does; `(scheme base)`'s `read-string` would
  ;;     otherwise shadow the prompt-reading one in this tree.

  (import
    (scheme base)
    (only (guile) throw while)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core syntax-macros) when-e unless-e cond-e dolist)
    (only (schemacs data) stringp)
    (only (schemacs fns)
          concat %length %substring nth sort nreverse string<)
    (only (schemacs subr)
          delq flatten-tree with-temp-buffer add-hook ignore)
    (only (schemacs editfns) format forward-line eobp)
    (only (schemacs search) string-match match-string re-search-forward)
    (only (schemacs textprop) set-text-properties)
    (only (schemacs buffer)
          current-buffer buffer-local-value set-buffer-local-value!)
    (only (schemacs fileio)
          file-readable-p file-writable-p file-name-directory
          expand-file-name)
    (only (schemacs files) insert-file-contents)
    (only (schemacs minibuffer) read-from-minibuffer)
    (only (schemacs command) define-command)
    (only (schemacs symbol-props) put)
    (only (schemacs pcomplete)
          pcomplete-here *pcomplete-stub* register-pcomplete-function!)
    (only (schemacs eshell esh-util)
          eshell-flatten-and-stringify eshell-register-alias-function!)
    (only (schemacs eshell esh-io)
          eshell-print eshell-create-handles eshell-close-handles
          *eshell-current-handles*)
    (only (schemacs eshell esh-ext) eshell-alternate-command-hook)
    (only (schemacs eshell esh-cmd)
          eshell-last-command-name eshell-last-arguments
          eshell-parse-command eshell-set-exit-info
          eshell-named-command-hook
          eshell-complex-commands set!eshell-complex-commands
          eshell-register-eval-variable! eshell-register-eval-function!)
    (only (schemacs eshell esh-mode)
          *eshell-directory-name*))

  (export
   *eshell-aliases-file* *eshell-bad-command-tolerance*
   eshell-alias-load-hook
   *eshell-command-aliases-list*
   *eshell-failed-commands-alist* eshell-failed-commands-alist
   set!eshell-failed-commands-alist
   eshell-alias-initialize eshell-command-aliased-p eshell/alias
   pcomplete/eshell-mode/alias eshell-read-aliases-list
   eshell-write-aliases-list eshell-lookup-alias
   eshell-maybe-replace-by-alias--which eshell-maybe-replace-by-alias
   *eshell-prevent-alias-expansion* eshell-alias-completions
   eshell-fix-bad-commands)

  (begin

    (define (%nil? x)
      (or (not x) (null? x)))

    (define (%non-nil? x)
      (and x (not (null? x)) #t))

    (defgroup eshell-alias ()
      "Command aliases allow for easy definition of alternate commands."
      :tag "Command aliases"
      :group 'eshell-module)

    (define-custom *eshell-aliases-file*
      (expand-file-name "alias" (*eshell-directory-name*))
      "The file in which aliases are kept.
Whenever an alias is defined by the user, using the `alias' command,
it will be written to this file.  Thus, alias definitions (and
deletions) are always permanent.  This approach was chosen for the
sake of simplicity, since that's pretty much the only benefit to be
gained by using this module."
      :version "30.1"
      :type '(choice (const :tag "Don't save aliases" nil)
                     file)
      :group 'eshell-alias)

    (define-custom *eshell-bad-command-tolerance* 3
      "The number of failed commands to ignore before creating an alias."
      :type 'integer
      :group 'eshell-alias)

    (define-custom eshell-alias-load-hook '()
      "A hook that gets run when `eshell-alias' is loaded."
      :version "24.1"
      :type 'hook
      :group 'eshell-alias)

    (define *eshell-command-aliases-list* (make-parameter '()))
    ;; Emacs's `defvar eshell-command-aliases-list nil`; the parameter is
    ;; the storage, and the starred name is this tree's convention.

    (define *eshell-failed-commands-alist* (make-parameter '()))

    (define (eshell-failed-commands-alist . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-failed-commands-alist
                            (*eshell-failed-commands-alist*))))
    (define (set!eshell-failed-commands-alist value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-failed-commands-alist value)))

    (define (eshell-alias-initialize)
      "Initialize the alias handling code."
      (add-hook eshell-alternate-command-hook eshell-fix-bad-commands #t #t)
      (eshell-read-aliases-list)
      (add-hook eshell-named-command-hook eshell-maybe-replace-by-alias
                #t #t)
      (set!eshell-complex-commands
       (let ((cmds (eshell-complex-commands)))
         (if (member 'eshell-command-aliased-p cmds)
             cmds
             (cons 'eshell-command-aliased-p cmds)))))

    (define (eshell-command-aliased-p name)
      (assoc name (*eshell-command-aliases-list*)))

    (define (eshell/alias . args)
      "Define an ALIAS in the user's alias list using DEFINITION."
      (let ((alias (if (pair? args) (car args) #f))
            (definition (if (pair? args) (cdr args) '())))
        (if (not alias)
            (dolist (alias (*eshell-command-aliases-list*))
              (eshell-print
               (apply format "alias %s %s\n" alias)))
            (begin
              (if (%nil? definition)
                  (*eshell-command-aliases-list*
                   (delq (assoc alias (*eshell-command-aliases-list*))
                         (*eshell-command-aliases-list*)))
                  (begin
                    (when (stringp definition)
                      (set-text-properties 0 (%length definition) #f
                                           definition))
                    (let ((def (assoc alias (*eshell-command-aliases-list*)))
                          (alias-def
                           (list alias
                                 (eshell-flatten-and-stringify definition))))
                      (if def
                          (*eshell-command-aliases-list*
                           (delq def (*eshell-command-aliases-list*))))
                      (*eshell-command-aliases-list*
                       (sort (cons alias-def (*eshell-command-aliases-list*))
                             (lambda (a b)
                               (string< (car a) (car b))))))))
              (eshell-write-aliases-list)))
        #f))

    (define (pcomplete/eshell-mode/alias)
      "Completion function for Eshell's `alias' command."
      (pcomplete-here (eshell-alias-completions (*pcomplete-stub*))))

    (define-command (eshell-read-aliases-list)
      "Read in an aliases list from `eshell-aliases-file'.
This is useful after manually editing the contents of the file."
      (interactive)
      (when-e (and (*eshell-aliases-file*)
                   (file-readable-p (*eshell-aliases-file*)))
        (*eshell-command-aliases-list*
         (with-temp-buffer
           (parameterize ((*eshell-command-aliases-list* '()))
             (insert-file-contents (*eshell-aliases-file*))
             (while (not (eobp))
               (if (re-search-forward "^alias\\s-+\\(\\S-+\\)\\s-+\\(.+\\)")
                   (*eshell-command-aliases-list*
                    (cons (list (match-string 1) (match-string 2))
                          (*eshell-command-aliases-list*))))
               (forward-line 1))
             (nreverse (*eshell-command-aliases-list*)))))))

    (define (eshell-write-aliases-list)
      "Write out the current aliases into `eshell-aliases-file'."
      (when-e (and (*eshell-aliases-file*)
                   (file-writable-p
                    (file-name-directory (*eshell-aliases-file*))))
        (parameterize ((*eshell-current-handles*
                        (eshell-create-handles
                         (*eshell-aliases-file*) 'overwrite)))
          (dynamic-wind
            (lambda () #f)
            (lambda ()
              (eshell/alias)
              (eshell-set-exit-info 0 #f))
            (lambda ()
              (eshell-close-handles))))))

    (define (eshell-lookup-alias name)
      "Check whether NAME is aliased.  Return the alias if there is one."
      (assoc name (*eshell-command-aliases-list*)))

    (define *eshell-prevent-alias-expansion* (make-parameter '()))

    (define (eshell-maybe-replace-by-alias--which command)
      (if (and (%non-nil? (*eshell-prevent-alias-expansion*))
               (member command (*eshell-prevent-alias-expansion*)))
          #f
          (let ((alias (eshell-lookup-alias command)))
            (if alias
                (concat command " is an alias, defined as \""
                        (nth 1 alias) "\"")
                #f))))

    (define (eshell-maybe-replace-by-alias command _args)
      "Call COMMAND's alias definition, if it exists."
      (if (and (%non-nil? (*eshell-prevent-alias-expansion*))
               (member command (*eshell-prevent-alias-expansion*)))
          #f
          (let ((alias (eshell-lookup-alias command)))
            (if alias
                (throw 'eshell-replace-command
                       (list 'let
                             (list
                              (list 'eshell-command-name
                                    (list 'quote (eshell-last-command-name)))
                              (list 'eshell-command-arguments
                                    (list 'quote (eshell-last-arguments)))
                              (list 'eshell-prevent-alias-expansion
                                    (list 'quote
                                          (cons command
                                                (*eshell-prevent-alias-expansion*)))))
                             (eshell-parse-command (nth 1 alias))))
                #f))))

    (put 'eshell-maybe-replace-by-alias 'eshell-which-function
         eshell-maybe-replace-by-alias--which)

    (define (eshell-alias-completions name)
      "Find all possible completions for NAME.
These are all the command aliases which begin with NAME."
      (let ((completions '()))
        (dolist (alias (*eshell-command-aliases-list*))
          (if (string-match (concat "^" name) (car alias))
              (set! completions (cons (car alias) completions))))
        completions))

    (define (eshell-fix-bad-commands name)
      "If the user repeatedly a bad command NAME, make an alias for them."
      (ignore
       (unless (file-name-directory name)
         (let ((entry (assoc name (eshell-failed-commands-alist))))
           (if (not entry)
               (set!eshell-failed-commands-alist
                (cons (cons name 1) (eshell-failed-commands-alist)))
               (if (< (cdr entry) (*eshell-bad-command-tolerance*))
                   (set-cdr! entry (+ 1 (cdr entry)))
                   (let ((alias (concat
                                 (read-from-minibuffer
                                  (format "Define alias for \"%s\": " name))
                                 " $*")))
                     (eshell/alias name alias)
                     (throw 'eshell-replace-command
                            (list
                             'let
                             (list
                              (list 'eshell-command-name
                                    (list 'quote name))
                              (list 'eshell-command-arguments
                                    (list 'quote (eshell-last-arguments)))
                              (list 'eshell-prevent-alias-expansion
                                    (list 'quote
                                          (cons name
                                                (*eshell-prevent-alias-expansion*)))))
                             (eshell-parse-command alias))))))))))

    ;; Register the evaluator variable and the alias command function.
    (eshell-register-eval-variable!
     'eshell-prevent-alias-expansion
     (lambda () (*eshell-prevent-alias-expansion*))
     (lambda (value) (*eshell-prevent-alias-expansion* value)))
    (eshell-register-eval-function! 'eshell-command-aliased-p
                                    eshell-command-aliased-p)
    (eshell-register-alias-function! "alias" eshell/alias 'eshell-alias)
    (register-pcomplete-function! 'pcomplete/eshell-mode/alias
                                  pcomplete/eshell-mode/alias)))
