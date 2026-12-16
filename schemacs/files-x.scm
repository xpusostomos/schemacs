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
  ;;   * `read-dir-locals-file`'s `project-current` arm reads the
  ;;     project root through `*files-x-project-root-function*`, which
  ;;     `(schemacs progmodes project)` installs as it loads: project.el
  ;;     imports cus-edit and cus-edit imports this library, so the edge
  ;;     cannot point back up.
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
    (only (guile) call/cc sort ftell while)
    (only (schemacs buffer)
          bufferp current-buffer major-mode with-current-buffer
          buffer-file-name buffer-name buffer-local-variables buffer-local-value
          local-variable-p kill-local-variable set-buffer-local-value!
          call-with-buffer-local)
    (only (schemacs files)
          *enable-local-variables* *ignored-local-variables* default-directory
          buffer-file-coding-system
          dir-locals-file dir-locals--file-names dir-locals-find-file
          dir-locals--all-files
          dir-locals--forget-directory-cache
          dir-local-variables-alist file-local-variables-alist
          locate-dominating-file read-file-name
          find-file expand-file-name
          hack-local-variables-filter hack-local-variables-apply)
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
          replace-regexp-in-string *minor-mode-list*
          delete-dups copy-tree intern)
    (only (schemacs fns) nth mapcar mapconcat plist-get concat symbol-name nreverse)
    (only (schemacs search) string-match-p)
    (only (schemacs custom)
          define-custom custom-variable-p custom-variable-names
          custom--getter custom--bound?)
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
    (only (schemacs intervals) plist-member)
    (only (schemacs theme) custom-set-variables)
    ;; `indent-sexp` is `lisp-mode.el`'s and is the last step of
    ;; `modify-dir-local-variable`.
    (only (schemacs core lisp-mode) indent-sexp))

  (export read-file-local-variable read-file-local-variable-value
          read-file-local-variable-mode modify-dir-local-variable
          dir-locals-to-string read-dir-locals-file
          *files-x-project-root-function*
          add-dir-local-variable delete-dir-local-variable
          copy-file-locals-to-dir-locals
          set-variable-value-history
          *enable-connection-local-variables*
          connection-local-variables-alist set!connection-local-variables-alist
          connection-local-profile-alist connection-local-criteria-alist
          connection-local-criteria *connection-local-profile-name-for-setq*
          *connection-local-default-application*
          connection-local-normalize-criteria connection-local-get-profiles
          connection-local-set-profiles connection-local-get-profile-variables
          connection-local-set-profile-variables
          connection-local-update-profile-variables
          hack-connection-local-variables hack-connection-local-variables-apply
          connection-local-criteria-for-default-directory
          connection-local-profile-name-for-criteria
          with-connection-local-variables-1
          with-connection-local-variables
          with-connection-local-application-variables
          connection-local-p connection-local-value)

  (begin

    (define *files-x-project-root-function* (make-parameter #f))
    ;; ^ `read-dir-locals-file`'s project-root fallback: project.scm
    ;; installs a thunk returning the current project's root (or #f).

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
      ;; The project.el arm asks `project-current` when no dominating
      ;; file was found, as `files-x.el:608` does.
      ;;--------------------------------------------------------------
      (let* ((files (dir-locals--file-names))
             (pri (nth 0 files))
             (sec (nth 1 files))
             (dir (or (locate-dominating-file (default-directory) pri)
                      (locate-dominating-file (default-directory) sec)
                      (and (*files-x-project-root-function*)
                           ((*files-x-project-root-function*))))))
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
    ;; Connection-local variables - `files-x.el:687'-`:1050'
    ;;----------------------------------------------------------------
    ;;
    ;; The profiles and criteria are keyed by remote connection criteria;
    ;; `file-remote-p' now asks the file-name handlers (TRAMP installs
    ;; one), so this machinery is live. The `setq-connection-local' macro
    ;; is not carried: it needs Emacs's generic `set' over a symbol, and
    ;; this tree has no symbol-value cell - the one caller ported so far
    ;; (`esh-util') writes its buffer-local variable through its setter.
    ;; `connection-local-p' and `connection-local-value' take the
    ;; variable as a literal symbol, as Emacs's macros do.

    (define *enable-connection-local-variables* (make-parameter #t))
    ;; ^ `files-x.el:692': "Non-nil means enable use of connection-local
    ;; variables." It is `let`-bound in
    ;; `with-connection-local-variables-1`, hence a parameter.

    (define *connection-local-variables-alist* (make-parameter '()))
    ;; ^ `files-x.el:693', a `defvar-local`: "Alist of connection-local
    ;; variable settings in the current buffer." The parameter is the
    ;; global default; the accessor pair is the buffer-local half.

    (define (connection-local-variables-alist)
      (buffer-local-value (current-buffer) 'connection-local-variables-alist
                          (*connection-local-variables-alist*)))
    (define (set!connection-local-variables-alist value)
      (set-buffer-local-value! (current-buffer) 'connection-local-variables-alist
                               value))

    ;; `(setq ignored-local-variables (cons 'connection-local-variables-alist
    ;; ignored-local-variables))' (`files-x.el:701').
    (*ignored-local-variables*
     (cons 'connection-local-variables-alist (*ignored-local-variables*)))

    (define-custom connection-local-profile-alist '()
      "Alist mapping connection profiles to variable lists.
Each element in this list has the form (PROFILE VARIABLES).
PROFILE is the name of a connection profile (a symbol).
VARIABLES is a list that declares connection-local variables for
PROFILE.  An element in VARIABLES is an alist whose elements are
of the form (VAR . VALUE)."
      :type '(repeat (cons (symbol :tag "Profile")
                           (repeat :tag "Variables"
                                   (cons (symbol :tag "Variable")
                                         (sexp :tag "Value")))))
      :group 'files
      :group 'tramp
      :version "29.1")

    (define-custom connection-local-criteria-alist '()
      "Alist mapping connection criteria to connection profiles.
Each element in this list has the form (CRITERIA PROFILES).
CRITERIA is a plist identifying a connection and the application
using this connection.  Property names might be `:application',
`:protocol', `:user' and `:machine'.  The property value of
`:application' is a symbol, all other property values are
strings.  All properties are optional; if CRITERIA is nil, it
always applies.
PROFILES is a list of connection profiles (symbols)."
      :type '(repeat (cons (plist :tag "Criteria"
                                 :options (((const :format "%v " :application)
                                            symbol)
                                           ((const :format "%v " :protocol) string)
                                           ((const :format "%v " :user) string)
                                           ((const :format "%v " :machine) string)))
                           (repeat :tag "Profiles"
                                   (symbol :tag "Profile"))))
      :group 'files
      :group 'tramp
      :version "29.1")

    (define *connection-local-criteria* (make-parameter #f))
    ;; ^ `files-x.el:744': "The current connection-local criteria, or
    ;; nil. This is set while executing the body of
    ;; `with-connection-local-variables'."

    (define *connection-local-profile-name-for-setq* (make-parameter #f))
    ;; ^ `files-x.el:749'.

    (define *connection-local-default-application* (make-parameter 'tramp))
    ;; ^ `files-x.el:889': "Default application in connection-local
    ;; functions, a symbol. This variable must not be changed globally."
    ;; A parameter: `with-connection-local-application-variables'
    ;; `let`-binds it.

    (define (connection-local-normalize-criteria criteria)
      ;; GNU Emacs's `connection-local-normalize-criteria'
      ;; (`files-x.el:759'): "Normalize plist CRITERIA according to
      ;; properties. Return a reordered plist."
      ;;--------------------------------------------------------------
      (let loop ((props '(:application :protocol :user :machine)) (out '()))
        (if (null? props)
            (nreverse out)
            (let* ((prop (car props))
                   (value (plist-get criteria prop)))
              (if value
                  (loop (cdr props) (cons value (cons prop out)))
                  (loop (cdr props) out))))))

    (define (connection-local-get-profiles criteria)
      ;; GNU Emacs's `connection-local-get-profiles' (`files-x.el:770'):
      ;; "Return the connection profiles list for CRITERIA."
      ;;--------------------------------------------------------------
      (let ((criteria (connection-local-normalize-criteria criteria))
            (profiles '()))
        (for-each
         (lambda (crit-alist)
           (let ((crit criteria)
                 (match #t))
             (while (and (pair? crit) match)
               (when (plist-member (car crit-alist) (car crit))
                 (set! match (equal? (plist-get (car crit-alist) (car crit))
                                     (plist-get criteria (car crit)))))
               (set! crit (cddr crit)))
             (when match
               (set! profiles (append profiles (cdr crit-alist))))))
         (connection-local-criteria-alist))
        (delete-dups profiles)))

    (define (connection-local-set-profiles criteria . profiles)
      ;; GNU Emacs's `connection-local-set-profiles' (`files-x.el:789'):
      ;; "Add PROFILES for CRITERIA." CRITERIA is a plist.
      ;;--------------------------------------------------------------
      (unless (or (null? criteria) (pair? criteria))
        (error "Wrong criteria `~a'" criteria))
      (for-each
       (lambda (profile)
         (unless (assq profile (connection-local-profile-alist))
           (error "No such connection profile `~a'" (symbol-name profile))))
       profiles)
      (let* ((saved-value (get 'connection-local-criteria-alist 'saved-value))
             (criteria (connection-local-normalize-criteria criteria))
             (slot (assoc criteria (connection-local-criteria-alist))))
        (if slot
            (set-cdr! slot (delete-dups (append (cdr slot) profiles)))
            (connection-local-criteria-alist
             (cons (cons criteria (delete-dups profiles))
                   (connection-local-criteria-alist))))
        (custom-set-variables
         (list 'connection-local-criteria-alist
               (list 'quote (connection-local-criteria-alist))
               'now))
        (unless saved-value
          (put 'connection-local-criteria-alist 'saved-value #f))))

    (define (connection-local-get-profile-variables profile)
      ;; GNU Emacs's `connection-local-get-profile-variables'
      ;; (`files-x.el:817'): "Return the connection-local variable list
      ;; for PROFILE."
      ;;--------------------------------------------------------------
      (cdr (assq profile (connection-local-profile-alist))))

    (define (connection-local-set-profile-variables profile variables)
      ;; GNU Emacs's `connection-local-set-profile-variables'
      ;; (`files-x.el:829'): "Map the symbol PROFILE to a list of variable
      ;; settings."
      ;;--------------------------------------------------------------
      (let ((saved-value (get 'connection-local-profile-alist 'saved-value)))
        (let ((slot (assq profile (connection-local-profile-alist))))
          (if slot
              (set-cdr! slot variables)
              (connection-local-profile-alist
               (cons (cons profile variables)
                     (connection-local-profile-alist)))))
        (custom-set-variables
         (list 'connection-local-profile-alist
               (list 'quote (connection-local-profile-alist))
               'now))
        (unless saved-value
          (put 'connection-local-profile-alist 'saved-value #f))))

    (define (connection-local-update-profile-variables profile variables)
      ;; GNU Emacs's `connection-local-update-profile-variables'
      ;; (`files-x.el:853'): "Update the variable settings for PROFILE
      ;; in-place."
      ;;--------------------------------------------------------------
      (let ((existing-variables
             (nreverse (connection-local-get-profile-variables profile))))
        (when (pair? existing-variables)
          (for-each
           (lambda (var)
             (let ((cell (assq (car var) existing-variables)))
               (if cell
                   (set-cdr! cell (cdr var))
                   (set! existing-variables
                         (cons var existing-variables)))))
           variables)
          (set! variables (nreverse existing-variables))))
      (connection-local-set-profile-variables profile variables))

    (define (hack-connection-local-variables criteria)
      ;; GNU Emacs's `hack-connection-local-variables' (`files-x.el:868'):
      ;; "Read connection-local variables according to CRITERIA. Store
      ;; the connection-local variables in buffer local variable
      ;; `connection-local-variables-alist'."
      ;;--------------------------------------------------------------
      (when (*enable-connection-local-variables*)
        (for-each
         (lambda (profile)
           (for-each
            (lambda (variable)
              (unless (assq (car variable) (connection-local-variables-alist))
                (set!connection-local-variables-alist
                 (cons variable (connection-local-variables-alist)))))
            (connection-local-get-profile-variables profile)))
         (connection-local-get-profiles criteria))
        (parameterize ((*enable-local-variables* ':all))
          (hack-local-variables-filter (connection-local-variables-alist) #f))))

    (define (hack-connection-local-variables-apply criteria)
      ;; GNU Emacs's `hack-connection-local-variables-apply'
      ;; (`files-x.el:886'): "Apply connection-local variables identified
      ;; by CRITERIA. Other local variables ... will not be changed."
      ;;--------------------------------------------------------------
      (hack-connection-local-variables criteria)
      (let ((file-local-variables-alist
             (copy-tree (connection-local-variables-alist))))
        (call-with-buffer-local
         'file-local-variables-alist file-local-variables-alist
         hack-local-variables-apply)))

    (define (connection-local-criteria-for-default-directory . rest)
      ;; GNU Emacs's `connection-local-criteria-for-default-directory'
      ;; (`files-x.el:893'): "Return a connection-local criteria, which
      ;; represents `default-directory'."
      ;;--------------------------------------------------------------
      (let ((application (if (pair? rest) (car rest) #f)))
        (if (file-remote-p (default-directory))
            (list ':application
                  (or application (*connection-local-default-application*))
                  ':protocol (file-remote-p (default-directory) 'method)
                  ':user (file-remote-p (default-directory) 'user)
                  ':machine (file-remote-p (default-directory) 'host))
            #f)))

    (define (connection-local-profile-name-for-criteria criteria)
      ;; GNU Emacs's `connection-local-profile-name-for-criteria'
      ;; (`files-x.el:902'): "Get a connection-local profile name based on
      ;; CRITERIA."
      ;;--------------------------------------------------------------
      (if criteria
          (intern (concat
                   "autogenerated-connection-local-profile/"
                   (prin1-to-string
                    (connection-local-normalize-criteria criteria))))
          #f))

    (define (with-connection-local-variables-1 body-fun)
      ;; GNU Emacs's `with-connection-local-variables-1'
      ;; (`files-x.el:924'): "Apply connection-local variables according
      ;; to `default-directory'. Call BODY-FUN with no args, and then
      ;; unwind connection-local variables."
      ;;--------------------------------------------------------------
      (if (file-remote-p (default-directory))
          (let* ((*enable-connection-local-variables* #t)
                 (*connection-local-criteria*
                  (connection-local-criteria-for-default-directory))
                 (*connection-local-profile-name-for-setq*
                  (connection-local-profile-name-for-criteria
                   *connection-local-criteria*))
                 (old-buffer-local-variables (buffer-local-variables)))
            (call-with-buffer-local
             'connection-local-variables-alist '()
             (lambda ()
               (hack-connection-local-variables-apply *connection-local-criteria*)
               (dynamic-wind
                 (lambda () #f)
                 body-fun
                 (lambda ()
                   (for-each
                    (lambda (variable)
                      (let ((elt (assq (car variable) old-buffer-local-variables)))
                        (if elt
                            (set-buffer-local-value! (current-buffer) (car elt) (cdr elt))
                            (kill-local-variable (car variable)))))
                    (connection-local-variables-alist)))))))
          (body-fun)))

    (define-syntax with-connection-local-variables
      ;; GNU Emacs's `with-connection-local-variables'
      ;; (`files-x.el:912'): "Apply connection-local variables according
      ;; to `default-directory'. Execute BODY, and unwind connection-local
      ;; variables."
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ body ...)
         (with-connection-local-variables-1 (lambda () body ...)))))

    (define-syntax with-connection-local-application-variables
      ;; GNU Emacs's `with-connection-local-application-variables'
      ;; (`files-x.el:920'): "Apply connection-local variables for
      ;; APPLICATION in `default-directory'. Execute BODY, and unwind
      ;; connection-local variables."
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ application body ...)
         (parameterize ((*connection-local-default-application* application))
           (with-connection-local-variables-1 (lambda () body ...))))))

    (define (%connection-local-p variable application)
      (let ((criteria (connection-local-criteria-for-default-directory
                       application)))
        (if (not criteria)
            #f
            (call-with-buffer-local
             'connection-local-variables-alist '()
             (lambda ()
               (call-with-buffer-local
                'file-local-variables-alist '()
                (lambda ()
                  (hack-connection-local-variables criteria)
                  (and (assq variable (connection-local-variables-alist)) #t))))))))

    (define (%connection-local-value variable application default-thunk)
      (let ((criteria (connection-local-criteria-for-default-directory
                       application)))
        (if (not criteria)
            (default-thunk)
            (call-with-buffer-local
             'connection-local-variables-alist '()
             (lambda ()
               (call-with-buffer-local
                'file-local-variables-alist '()
                (lambda ()
                  (hack-connection-local-variables criteria)
                  (let ((result (assq variable
                                      (connection-local-variables-alist))))
                    (if result (cdr result) (default-thunk))))))))))

    (define-syntax connection-local-p
      ;; GNU Emacs's `connection-local-p' (`files-x.el:995'): "Non-nil if
      ;; VARIABLE has a connection-local binding in `default-directory'."
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ variable) (%connection-local-p 'variable #f))
        ((_ variable application) (%connection-local-p 'variable application))))

    (define-syntax connection-local-value
      ;; GNU Emacs's `connection-local-value' (`files-x.el:1011'):
      ;; "Return connection-local VARIABLE for APPLICATION in
      ;; `default-directory'. ... If VARIABLE does not have a
      ;; connection-local binding, the return value is the default
      ;; binding of the variable."
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ variable)
         (%connection-local-value 'variable #f (lambda () variable)))
        ((_ variable application)
         (%connection-local-value 'variable application (lambda () variable)))))

    ))
