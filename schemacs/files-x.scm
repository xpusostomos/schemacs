(define-library (schemacs files-x)
  ;; This library mirrors GNU Emacs's `lisp/files-x.el', the
  ;; directory-local half: the readers its interactive specs use,
  ;; `modify-dir-local-variable`, `dir-locals-to-string`,
  ;; `read-dir-locals-file`, `add-dir-local-variable`,
  ;; `delete-dir-local-variable` and `copy-file-locals-to-dir-locals`.
  ;; `(schemacs cus-edit)`'s `Custom-dirlocals-save` is the caller that
  ;; made this file necessary.
  ;;
  ;; **Not carried, and named rather than faked:**
  ;;
  ;;   * the file-local commands at the top of the file
  ;;     (`modify-file-local-variable`, `add-file-local-variable`,
  ;;     `delete-file-local-variable`, the two prop-line variants and
  ;;     `copy-dir-locals-to-file-locals`/`-prop-line`): they edit a
  ;;     buffer's `Local Variables:` block, which `files.scm`'s
  ;;     `hack-local-variables` reads but nothing here writes; the
  ;;     directory-local flow does not need them.
  ;;   * the connection-local variables at the bottom (~700 lines):
  ;;     they are criteria-keyed profiles for *remote* connections, and
  ;;     this tree has no remote file names (`file-remote-p` answers nil
  ;;     for everything), so no criteria can ever match. The one piece
  ;;     carried is `with-connection-local-variables` itself, expanding
  ;;     to its body - what the macro does when no profile applies -
  ;;     because `magit-git.scm`'s `magit-patch-id` calls it.
  ;;   * `read-dir-locals-file`'s `project-current` arm: project.el is
  ;;     not ported.
  ;;
  ;; `variable-at-point` is `help-fns.el`'s in this tree (the C's
  ;; `boundp` over the obarray is `custom-variable-p` here), and
  ;; `read-file-local-variable`'s DEFAULT is read through it.
  ;;
  ;; A `.dir-locals.scm` is written as Scheme data read by Scheme's
  ;; reader - **the file is this tree's, not Emacs's**. Emacs's
  ;; `.dir-locals.el` is Elisp syntax and is not read; the same decision
  ;; that makes this tree's init file `init.scm` and its custom file
  ;; `custom.scm` makes the directory-local file `.dir-locals.scm`. The
  ;; all-modes key is `#f` (Emacs's nil) and values are Scheme objects;
  ;; `dir-locals-to-string` writes them with `prin1-to-string`
  ;; (`(schemacs print)`, whose object printer is Guile's `write`).
  ;; `pp-to-string`'s line breaking is not reproduced; one long line
  ;; reads back the same.

  (import
    (scheme base)
    (only (scheme read) read)
    (only (guile) call/cc sort ftell)
    (only (schemacs buffer)
          bufferp current-buffer major-mode with-current-buffer
          buffer-file-name buffer-name)
    (only (schemacs files)
          *enable-local-variables* default-directory
          buffer-file-coding-system
          dir-locals-file dir-locals--file-names dir-locals-find-file
          dir-locals--all-files
          dir-locals--forget-directory-cache
          dir-local-variables-alist file-local-variables-alist
          locate-dominating-file read-file-name
          find-file expand-file-name)
    (only (schemacs print) prin1-to-string)
    (only (schemacs fileio)
          directory-name-p file-exists-p file-name-as-directory
          file-name-directory-part file-name-nondirectory-part)
    (only (schemacs editfns)
          point point-min point-max goto-char insert delete-region message
          buffer-substring-no-properties buffer-substring widen format
          eobp)
    (only (schemacs subr)
          ignore-errors last assoc-delete-all assq-delete-all
          replace-regexp-in-string *minor-mode-list*)
    (only (schemacs fns) nth mapcar mapconcat)
    (only (schemacs search) string-match-p)
    (only (schemacs custom)
          custom-variable-p custom-variable-names custom--getter
          custom--bound?)
    ;; the `safe-local-variable` symbol property the reader's predicate
    ;; accepts
    (only (schemacs symbol-props) get put)
    ;; `read-file-local-variable-value`'s `coding` arm
    (only (schemacs international mule-cmds) read-coding-system)
    ;; `read-file-local-variable`'s DEFAULT
    (only (schemacs help-fns) variable-at-point)
    (only (schemacs command) define-command current-prefix-arg
          *command-table* command-record-named)
    (only (schemacs minibuffer)
          completing-read read-from-minibuffer read--expression
          format-prompt make<history>)
    (only (schemacs xdisp) file-remote-p)
    ;; `indent-sexp` is `lisp-mode.el`'s and is the last step of
    ;; `modify-dir-local-variable`.
    (only (schemacs core lisp-mode) indent-sexp))

  (export read-file-local-variable read-file-local-variable-value
          read-file-local-variable-mode modify-dir-local-variable
          dir-locals-to-string read-dir-locals-file
          add-dir-local-variable delete-dir-local-variable
          copy-file-locals-to-dir-locals
          set-variable-value-history
          with-connection-local-variables)

  (begin

    (define set-variable-value-history (make<history> '()))
    ;; ^ GNU Emacs's `set-variable-value-history' (`simple.el'): the
    ;; history `read-file-local-variable-value` reads a value into. It
    ;; is `simple.el`'s in Emacs and lives here because this is the
    ;; library whose reader uses it - a named placement, like the
    ;; history records `minibuffer.scm` keeps for its own prompts.

    ;;----------------------------------------------------------------
    ;; The readers
    ;;----------------------------------------------------------------

    (define (read-file-local-variable prompt)
      ;; GNU Emacs's `read-file-local-variable' (`files-x.el:40`):
      ;; "Read the name of a file-local variable using PROMPT and
      ;; completion. Return the symbol of the variable, or nil if the
      ;; user entered empty or null name."
      ;;
      ;; The C completes over `obarray`; the collection here is
      ;; `custom-variable-names` plus the four pseudo-variables, which
      ;; is every name `custom-variable-p` or a `safe-local-variable`
      ;; property can accept.
      ;;--------------------------------------------------------------
      (let* ((default (variable-at-point))
             (default (and (symbol? default)
                           (custom--bound? default)
                           (symbol->string default)))
             (candidates (append (list 'mode 'eval 'coding 'unibyte)
                                 custom-variable-names))
             (answer (completing-read
                      (format-prompt prompt default)
                      candidates
                      (lambda (sym)
                        (or (custom-variable-p sym)
                            (get sym 'safe-local-variable)
                            (memq sym '(mode eval coding unibyte))))
                      #f #f #f #f)))
        (and (string? answer)
             (not (string=? answer ""))
             (string->symbol answer))))

    (define (read-file-local-variable-value variable)
      ;; GNU Emacs's `read-file-local-variable-value' (`files-x.el:61`):
      ;; "Read and return the value of a file-local VARIABLE using
      ;; completion."
      ;;--------------------------------------------------------------
      (cond
       ((eq? variable 'mode)
        (let* ((default (and (symbol? (major-mode))
                             (symbol->string (major-mode))))
               (names (mapcar car (*command-table*)))
               (candidates (map string->symbol
                                (let loop ((rest names) (acc '()))
                                  (cond ((null? rest) (reverse acc))
                                        ((and (string-match-p "-mode\\'" (car rest))
                                              (not (string-match-p
                                                    "-minor-mode\\'" (car rest)))
                                              (not (memq (string->symbol (car rest))
                                                         (*minor-mode-list*))))
                                         (loop (cdr rest) (cons (car rest) acc)))
                                        (else (loop (cdr rest) acc))))))
               (answer (completing-read
                        (format-prompt "Add %s with value" default variable)
                        candidates
                        (lambda (sym) (string-match-p "-mode\\'" (symbol->string sym)))
                        #f #f #f #f)))
          (and (string? answer)
               (string->symbol
                (replace-regexp-in-string "-mode\\'" "" answer)))))
       ((eq? variable 'eval)
        (read--expression (format "Add %s with expression: " variable)))
       ((eq? variable 'coding)
        (let ((default (and (string? (buffer-file-coding-system (current-buffer)))
                            (buffer-file-coding-system (current-buffer)))))
          ;; `buffer-file-coding-system` is `files.scm`'s; it is read as
          ;; the buffer-local slot the C's DEFAULT reads.
          (read-coding-system (format-prompt "Add %s with value" default variable)
                              default)))
       (else
        (let ((default
               (prin1-to-string
                (cond ((eq? variable 'unibyte) #t)
                      ;; Emacs's `(boundp variable)` + `(symbol-value
                      ;; variable)`: only a customizable variable has a
                      ;; reader here, and a non-custom safe-local
                      ;; variable reads as nil - the header's note.
                      ((custom-variable-p variable)
                       ;; `unless` there and not here: a parameter's
                       ;; getter is called with no arguments.
                       ((custom--getter variable)))
                      (else #f)))))
          ;; READ `t` is the C's "parse the answer": what is typed is a
          ;; Scheme object, and the file it is written to is Scheme data,
          ;; so `#t`/`#f` and lists need no translation.
          (read-from-minibuffer (format "Add %s with value: " variable)
                                #f #f #t set-variable-value-history
                                default)))))

    (define (read-file-local-variable-mode)
      ;; GNU Emacs's `read-file-local-variable-mode' (`files-x.el:94`):
      ;; "Read the name of a per-directory file-local variable's mode
      ;; using completion. Return the symbol of the variable, or nil if
      ;; the user entered empty or null name."
      ;;
      ;; The C's `(fboundp (intern mode))` test is this tree's command
      ;; table; a name that is not a command is returned as the *string*
      ;; the C returns when it is not a function there either.
      ;;--------------------------------------------------------------
      (let* ((default (and (symbol? (major-mode))
                           (symbol->string (major-mode))))
             (names (mapcar car (*command-table*)))
             (candidates (map string->symbol
                              (let loop ((rest names) (acc '()))
                                (cond ((null? rest) (reverse acc))
                                      ((and (string-match-p "-mode\\'" (car rest))
                                            (not (memq (string->symbol (car rest))
                                                       (*minor-mode-list*)))
                                            (not (string-match-p
                                                  "-minor-mode\\'" (car rest))))
                                       (loop (cdr rest) (cons (car rest) acc)))
                                      (else (loop (cdr rest) acc))))))
             (answer (completing-read
                      (format-prompt "Mode or subdirectory" default)
                      candidates
                      (lambda (sym)
                        (and (string-match-p "-mode\\'" (symbol->string sym))
                             (not (or (memq sym (*minor-mode-list*))
                                      (string-match-p
                                       "-minor-mode\\'" (symbol->string sym))))))
                      #f #f #f #f)))
        (cond ((equal? answer "nil") #f)
              ((and (string? answer)
                    (command-record-named answer))
               (string->symbol answer))
              (else answer))))

    ;;----------------------------------------------------------------
    ;; Writing a `.dir-locals.scm`
    ;;----------------------------------------------------------------

    (define (dir-locals-to-string variables)
      ;; GNU Emacs's `dir-locals-to-string' (`files-x.el:589`): "Output
      ;; alists of VARIABLES to string in dotted pair notation syntax."
      ;;
      ;; The C's `format "%S"` is `prin1-to-string`, which writes the
      ;; Scheme data a `.dir-locals.scm` holds (`#f` for Emacs's nil),
      ;; and its `(string-trim-right (pp-to-string ...))` is one line of
      ;; the same printer (the header's departure).
      ;;--------------------------------------------------------------
      (format "(%s)"
              (mapconcat
               (lambda (mode-variables)
                 (format "(%s . %s)"
                         (prin1-to-string (car mode-variables))
                         (format "(%s)"
                                 (mapconcat
                                  (lambda (variable-value)
                                    (format "(%s . %s)"
                                            (prin1-to-string (car variable-value))
                                            (prin1-to-string
                                             (cdr variable-value))))
                                  (cdr mode-variables) "\n"))))
               variables "\n")))

    (define (modify-dir-local-variable mode variable value op . file-arg)
      ;; GNU Emacs's `modify-dir-local-variable' (`files-x.el:480`):
      ;; "Modify directory-local VARIABLE in .dir-locals.scm depending on
      ;; operation OP." OP is `add-or-replace` or `delete`; FILE, when
      ;; given, is the expanded name of the file to edit.
      ;;
      ;; The C's `(catch 'exit ...)` becomes `call/cc`: a `message`
      ;; answer is thrown out of the walk, and is the function's value
      ;; exactly as in Emacs.
      ;;--------------------------------------------------------------
      (let ((file (and (pair? file-arg) (car file-arg))))
        (call/cc
         (lambda (exit)
           (unless (*enable-local-variables*)
             (exit (message "Directory-local variables are disabled")))
           (let ((variables-file
                  (if (string? file)
                      file
                      (let ((dir-or-cache
                             (and (buffer-file-name)
                                  (not (file-remote-p (buffer-file-name)))
                                  (dir-locals-find-file
                                   (buffer-file-name)))))
                        ;; "If there are several .dir-locals, the user
                        ;; probably wants to edit the last one (the
                        ;; highest priority)."
                        (cond
                         ((string? dir-or-cache)
                          (car (last (dir-locals--all-files dir-or-cache))))
                         ;; "If cache element has an mtime, assume it
                         ;; came from a file. Otherwise, assume it was
                         ;; set directly."
                         ((pair? dir-or-cache)
                          (if (nth 2 dir-or-cache)
                              (car (last (dir-locals--all-files
                                          (car dir-or-cache))))
                              (nth 1 dir-or-cache)))
                         (else (expand-file-name dir-locals-file))))))
                 (variables #f))
             ;; "I can't be bothered to handle this case right now. Dir
             ;; locals were set directly from a class. You need to
             ;; directly modify the class in `dir-locals-class-alist'."
             (and variables-file (not (string? variables-file))
                  (exit (message "Directory locals were not set from a file")))
             ;; "Don't create \".dir-locals.scm\" for the deletion
             ;; operation."
             (and (eq? op 'delete)
                  (or (not variables-file)
                      (not (file-exists-p variables-file)))
                  (exit (message "No .dir-locals.scm file was found")))
             ;; The C's `(let ((auto-insert nil)) (find-file
             ;; variables-file))`: `auto-insert` is not a variable here.
             (find-file variables-file)
             (widen)
             (goto-char (point-min))
             ;; "Read alist of directory-local variables." The C reads
             ;; one datum and deletes it, leaving a malformed file's
             ;; text alone (`ignore-errors`). The file is Scheme data, so
             ;; the datum is taken as it stands; `ftell` is the point
             ;; after it, because Scheme's reader does not move the
             ;; buffer's point.
             (ignore-errors
              (let* ((start (point))
                     (port (open-input-string
                            (buffer-substring-no-properties
                             (point) (point-max))))
                     (datum (read port)))
                (set! variables
                      (if (eof-object? datum) #f datum))
                ;; **`ftell`, not `port-column`**: the latter is the column
                ;; within the current line, so a datum spanning lines
                ;; counted only its last line and the delete removed a
                ;; prefix of the file (measured: the header's first 40
                ;; characters).
                (delete-region start (+ start (ftell port)))))
             ;; "Add or replace variable in alist of directory-local
             ;; variables."
             (let ((mode-assoc (and (pair? variables)
                                    (assoc mode variables))))
               (if mode-assoc
                   (set! variables
                         (cons (cons mode
                                     (if (eq? op 'delete)
                                         (assq-delete-all variable
                                                          (cdr mode-assoc))
                                         (cons (cons variable value)
                                               (if (memq variable '(mode eval))
                                                   (cdr mode-assoc)
                                                   (assq-delete-all
                                                    variable
                                                    (cdr mode-assoc))))))
                               (assoc-delete-all mode variables)))
                   ;; `(cons `(,mode . ((,variable . ,value))) variables)`:
                   ;; the entry is a DOTTED pair whose cdr is the list of
                   ;; settings, not a two-element list of the mode and a
                   ;; list of settings - `(list mode (list pair))` is one
                   ;; level too deep and writes
                   ;; `(((var . val) . nil))`.
                   (set! variables
                         (cons (cons mode (list (cons variable value)))
                               (if (pair? variables) variables '())))))
             ;; "Invalidate cache (may be needed if this .dir-locals.scm
             ;; file will be written with the same timestamp as is already
             ;; present in the cache, see bug#13860)."
             (dir-locals--forget-directory-cache
              (file-name-directory-part variables-file))
             ;; "Insert modified alist of directory-local variables."
             (insert ";;; Directory Local Variables\n")
             (insert ";;; This file is Scheme data; the all-modes entry is keyed by #f.\n\n")
             (insert (dir-locals-to-string
                      (sort (if (pair? variables) variables '())
                            (lambda (a b)
                              (cond ((not (car a)) #t)
                                    ((not (car b)) #f)
                                    ((and (symbol? (car a)) (string? (car b))) #t)
                                    ((and (symbol? (car b)) (string? (car a))) #f)
                                    (else
                                     (string<? (%dirlocals-mode-name (car a))
                                               (%dirlocals-mode-name (car b)))))))))
             (when (eobp) (insert "\n"))
             (goto-char (point-min))
             (indent-sexp))))))

    (define (%dirlocals-mode-name key)
      ;; Emacs's `(string< (car a) (car b))`, whose arguments may be
      ;; symbols or strings; Scheme's `string<?` takes strings.
      ;;--------------------------------------------------------------
      (if (symbol? key) (symbol->string key) key))

    (define (read-dir-locals-file)
      ;; GNU Emacs's `read-dir-locals-file' (`files-x.el:606`): "Read a
      ;; dir-locals filename using completion. Intended to be used in
      ;; the `interactive' spec of `add-dir-local-variable`,
      ;; `delete-dir-local-variable` and
      ;; `copy-file-locals-to-dir-locals`."
      ;;
      ;; The project.el arm ("when-let* ((proj (and (featurep 'project)
      ;; (project-current))))") is not carried.
      ;;--------------------------------------------------------------
      (let* ((files (dir-locals--file-names))
             (pri (nth 0 files))
             (sec (nth 1 files))
             (dir (or (locate-dominating-file (default-directory) pri)
                      (locate-dominating-file (default-directory) sec))))
        (expand-file-name
         (read-file-name
          "File: "
          (if dir dir #f)
          #f
          (lambda (fname)
            (member (file-name-nondirectory-part fname) (list pri sec)))
          dir-locals-file))))

    ;;----------------------------------------------------------------
    ;; The commands
    ;;----------------------------------------------------------------

    (define-command (add-dir-local-variable mode variable value . file-arg)
      ;; GNU Emacs's `add-dir-local-variable' (`files-x.el:628`): "Add
      ;; directory-local VARIABLE with its VALUE and MODE to
      ;; .dir-locals.scm. With a prefix argument, prompt for the file to
      ;; modify."
      ;;--------------------------------------------------------------
      (interactive
       (let ((variable #f))
         (list
          (read-file-local-variable-mode)
          (begin
            (set! variable (read-file-local-variable
                            "Add directory-local variable"))
            variable)
          (read-file-local-variable-value variable)
          (if current-prefix-arg (read-dir-locals-file) #f))))
      (modify-dir-local-variable mode variable value 'add-or-replace
                                 (and (pair? file-arg) (car file-arg))))

    (define-command (delete-dir-local-variable mode variable . file-arg)
      ;; GNU Emacs's `delete-dir-local-variable' (`files-x.el:645`):
      ;; "Delete all MODE settings of dir-local VARIABLE from
      ;; .dir-locals.scm. With a prefix argument, prompt for the file to
      ;; modify."
      ;;--------------------------------------------------------------
      (interactive
       (list
        (read-file-local-variable-mode)
        (read-file-local-variable "Delete directory-local variable")
        (if current-prefix-arg (read-dir-locals-file) #f)))
      (modify-dir-local-variable mode variable #f 'delete
                                 (and (pair? file-arg) (car file-arg))))

    (define-command (copy-file-locals-to-dir-locals . rest)
      ;; GNU Emacs's `copy-file-locals-to-dir-locals' (`files-x.el:661`):
      ;; "Copy file-local variables to .dir-locals.scm. With a prefix
      ;; argument, prompt for the file to modify."
      ;;--------------------------------------------------------------
      (interactive
       (list (if current-prefix-arg (read-dir-locals-file) #f)))
      (for-each
       (lambda (elt)
         (unless (assq (car elt) (dir-local-variables-alist))
           (add-dir-local-variable (major-mode) (car elt) (cdr elt)
                                   (and (pair? rest) (car rest)))))
       (file-local-variables-alist)))

    ;;----------------------------------------------------------------
    ;; Connection-local variables - `files-x.el:912'
    ;;----------------------------------------------------------------
    ;;
    ;; Only the macro is carried. `files-x.el''s profiles are keyed by
    ;; connection criteria and applied to *remote* buffers; this tree
    ;; has no remote file names (`file-remote-p` answers nil for
    ;; everything), so no profile can ever apply and the C's expansion
    ;; reduces to its body. That is what this expands to, with the
    ;; missing machinery named here rather than faked.

    (define-syntax with-connection-local-variables
      ;; GNU Emacs's `with-connection-local-variables'
      ;; (`files-x.el:912'): "Apply connection-local variables
      ;; according to `default-directory'. Execute BODY, and unwind
      ;; connection-local variables."
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ body ...)
         (begin body ...))))

    ))
