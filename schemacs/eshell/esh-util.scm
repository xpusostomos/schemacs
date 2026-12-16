(define-library (schemacs eshell esh-util)
  ;; GNU Emacs's `lisp/eshell/esh-util.el' in the file's order: the
  ;; general utilities Eshell is built on.
  ;;
  ;; Named departures and gaps (the full list is in DEPARTURES.md):
  ;;
  ;;   * `eshell-condition-case` is a macro over `guard`: the Emacs
  ;;     handler clauses are translated to predicates on the condition
  ;;     symbols this tree uses (`error?`, `quit-condition?`, ...);
  ;;     `condition-case-unless-debug` has no debugger switch here.
  ;;   * Connection-local variables are `(schemacs files-x)`'s now
  ;;     (they arrived with the TRAMP prerequisites).  The one
  ;;     `setq-connection-local` in `eshell-get-path` is written as a
  ;;     direct buffer-local setter for `eshell-path-env-list`, because
  ;;     this tree has no generic `set` over a symbol; `files-x.scm`'s
  ;;     header records that macro as not carried.
  ;;   * `eshell-parse-ange-ls' waits on ange-ftp and TRAMP; it signals
  ;;     by name until those libraries arrive.  `eshell-file-attributes`
  ;;     and `eshell-directory-files-and-attributes` have their non-FTP
  ;;     arms (FTP is unreachable while `file-remote-p' is always nil).
  ;;   * `eshell-read-passwd' takes the variable symbols Emacs hands it
  ;;     but has no `symbol-value`/`set`; a small table of the two
  ;;     cache variables it is called with stands in.
  ;;   * `eshell-command-output-properties` stores the two hook symbols
  ;;     (Emacs `#'` on a symbol yields the symbol); this tree's
  ;;     `report_interval_modification` is not carried, so insertion
  ;;     hooks do not run yet.
  ;;   * `eshell--mark-yanked-as-output` adds its hook to the buffer's
  ;;     local `after-change-functions` through the tree's parameter.
  ;;--------------------------------------------------------------

  (import
    (scheme base)
    (scheme char)
    (only (guile) call/cc caddr cadddr cdddr syntax-case syntax quasisyntax
          unsyntax unsyntax-splicing datum->syntax syntax->datum identifier? while
          make-hash-table hashq-ref hashq-set! hash-map->list)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core byte-run)
          make-obsolete define-obsolete-function-alias
          make-obsolete-variable)
    (only (schemacs core rx) rx)
    (only (schemacs core pp) pp-to-string)
    (only (schemacs core seq) seq-every-p seq-subseq seq-uniq)
    (only (schemacs core eieio) cl-defgeneric)
    (only (schemacs core syntax-macros) unwind-protect when-e)
    (only (schemacs data)
          number-to-string string-to-number symbolp aref)
    (only (schemacs fns)
          concat mapcar mapcan mapconcat mapc nth nthcdr nreverse nconc
          rassoc string-equal length> plist-get plist-put symbol-name
          string-search %substring)
    (only (schemacs subr)
          string-trim-right string-prefix-p flatten-tree split-string
          user-error copy-tree with-temp-buffer add-hook remove-hook butlast
          with-silent-modifications delete-dups)
    (only (schemacs buffer)
          current-buffer default-directory buffer-local-value
          set-buffer-local-value! with-current-buffer
          get-buffer-create erase-buffer *inhibit-read-only*)
    (only (schemacs editfns)
          point point-min point-max goto-char insert delete-region
          eobp forward-line char-after char-before buffer-substring format
          format-message message propertize save-excursion
          save-restriction narrow-to-region widen user-login-name)
    (only (schemacs cmds) forward-char backward-char end-of-line)
    (only (schemacs indentc) current-column)
    (only (schemacs textprop)
          add-text-properties remove-list-of-text-properties
          put-text-property get-text-property text-property-not-all
          text-property-any next-single-property-change
          get-char-property)
    (only (schemacs marker) number-or-marker-p)
    (only (schemacs search)
          string-match string-match-p replace-match match-string)
    (only (schemacs files)
          make-directory insert-file-contents file-size-human-readable
          with-file-modes exec-path parse-colon-path)
    (only (schemacs fileio)
          file-name-directory file-name-nondirectory file-name-as-directory
          path-separator expand-file-name file-readable-p file-directory-p
          file-exists-p)
    (only (schemacs diredc)
          file-attribute-modification-time file-attributes
          directory-files directory-files-and-attributes)
    (only (schemacs timefns) current-time time-less-p encode-time decode-time)
    (only (schemacs calendar parse-time) parse-time-string)
    (only (schemacs simple)
          decoded-time-second decoded-time-year decoded-time-minute
          decoded-time-hour string-empty-p *last-command*)
    (only (schemacs core gv) setf)
    (only (schemacs floatfns) float)
    (only (schemacs xdisp) file-remote-p)
    (only (schemacs env) getenv *process-environment*)
    (only (schemacs process) processp process-list process-status)
    (only (schemacs insdel) *after-change-functions*)
    (only (schemacs minibuffer)
          read-from-minibuffer minibuffer-history-search-history
          history-entries set!history-entries)
    (only (schemacs command)
          current-prefix-arg prefix-numeric-value quit-condition?)
    (only (schemacs pcomplete)
          pcomplete-read-hosts-file pcomplete-read-hosts
          pcomplete-read-host-names)
    (only (schemacs symbol-props) get put)
    (only (schemacs files-x) with-connection-local-application-variables))

  (export
   *eshell-stringify-t* *eshell-group-file* *eshell-passwd-file*
   *eshell-hosts-file* *eshell-handle-errors*
   *eshell-private-file-modes* *eshell-private-directory-modes*
   *eshell-tar-regexp* *eshell-convert-numeric-arguments*
   *eshell-ange-ls-uids* *eshell-debug-command*
   eshell-number-regexp eshell-integer-regexp
   eshell-group-names eshell-group-timestamp
   eshell-user-names eshell-user-timestamp
   eshell-command-output-properties eshell-debug-command-buffer
   *eshell-path-env* eshell-path-env set!eshell-path-env
   *eshell-path-env-list* eshell-path-env-list set!eshell-path-env-list
   eshell-under-windows-p eshell-condition-case
   eshell-pipe-broken? make-eshell-pipe-broken eshell-pipe-broken-target
   eshell-debug-command-start eshell-always-debug-command
   eshell-debug-command
   eshell--mark-as-output eshell--mark-yanked-as-output
   eshell--unmark-string-as-output eshell--region-p
   eshell-with-temp-command eshell-find-delimiter
   eshell-convertible-to-number-p eshell--do-mark-numeric-string
   eshell-mark-numeric-string eshell--numeric-string-p
   eshell-convert-to-number eshell-range eshell-range-p
   eshell-range-begin eshell-range-end eshell-range-create
   eshell--range-string-p eshell--string-to-range eshell-convert
   eshell-convert-args eshell-get-path eshell-set-path
   eshell-parse-colon-path eshell-split-filename eshell-split-path
   eshell-flatten-list
   eshell-to-flat-string eshell-stringify eshell-stringify-list
   eshell-list-to-string eshell-flatten-and-stringify
   eshell-directory-files eshell-regexp-arg eshell-printable-size
   eshell-winnow-list eshell-user-login-name
   eshell-read-passwd-file eshell-read-passwd
   eshell-read-group-names eshell-group-id eshell-group-name
   eshell-read-user-names eshell-user-id
   eshell-read-hosts-file eshell-read-hosts eshell-read-host-names
   eshell-copy-environment eshell-subgroups
   eshell-uniquify-list eshell-uniqify-list eshell-copy-tree eshell-user-name
   eshell-with-file-modes eshell-with-private-file-modes
   eshell-make-private-directory eshell-substring
   eshell-directory-files-and-attributes eshell-current-ange-uids
   eshell-parse-ange-ls eshell-file-attributes eshell-processp
   eshell-task-p eshell-task-status eshell-task-active-p
   eshell-task-list-p eshell-process-list-p
   eshell-make-task-list eshell-make-process-list
   eshell-register-alias-function! eshell-alias-function-info
   eshell-alias-function-names
   eshell-sublist)

  (begin

    (defgroup eshell-util ()
      "This is general utility code, meant for use by Eshell itself."
      :tag "General utilities" :group 'eshell)

    ;;----------------------------------------------------------------
    ;; User Variables
    ;;----------------------------------------------------------------

    (define-custom *eshell-stringify-t* #t
      "If non-nil, the string representation of t is \"t\".
If nil, t will be represented only in the exit code of the function,
and not printed as a string.  This causes Lisp functions to behave
similarly to external commands, as far as successful result output."
      :type 'boolean :group 'eshell-util)

    (define-custom *eshell-group-file* "/etc/group"
      "If non-nil, the name of the group file on your system."
      :type '(choice (const :tag "No group file" nil) file)
      :group 'eshell-util)

    (define-custom *eshell-passwd-file* "/etc/passwd"
      "If non-nil, the name of the passwd file on your system."
      :type '(choice (const :tag "No passwd file" nil) file)
      :group 'eshell-util)

    (define-custom *eshell-hosts-file* "/etc/hosts"
      "The name of the /etc/hosts file.
Use `pcomplete-hosts-file' instead; this variable is obsolete and
has no effect."
      :type '(choice (const :tag "No hosts file" nil) file)
      :group 'eshell-util)
    (make-obsolete-variable '*eshell-hosts-file* #f "28.1")

    (define-custom *eshell-handle-errors* #t
      "If non-nil, Eshell will handle errors itself.
Setting this to nil is offered as an aid to debugging only."
      :type 'boolean :group 'eshell-util)

    (define-custom *eshell-private-file-modes* #o600
      "The file-modes value to use for creating \"private\" files.
This is decimal, not octal.  The default is 384 (0600 in octal)."
      :type 'integer :group 'eshell-util)

    (define-custom *eshell-private-directory-modes* #o700
      "The file-modes value to use for creating \"private\" directories.
This is decimal, not octal.  The default is 448 (0700 in octal)."
      :type 'integer :group 'eshell-util)

    (define-custom *eshell-tar-regexp*
      "\\.t\\(ar\\(\\.\\(gz\\|bz2\\|xz\\|Z\\)\\)?\\|gz\\|a[zZ]\\|z2\\)\\'"
      "Regular expression used to match tar file names."
      :version "24.1" :type 'regexp :group 'eshell-util)

    (define-custom *eshell-convert-numeric-arguments* #t
      "If non-nil, converting arguments of numeric form to Lisp numbers.
Numeric form is tested using the regular expression
`eshell-number-regexp'."
      :type 'boolean :group 'eshell-util)

    (define-custom *eshell-ange-ls-uids* '()
      "List of user/host/id strings, used to determine remote ownership."
      :type '(repeat (cons :tag "Host for User/UID map"
                           (string :tag "Hostname")
                           (repeat (cons :tag "User/UID List"
                                         (string :tag "Username")
                                         (repeat :tag "UIDs" string)))))
      :group 'eshell-util)

    (define-custom *eshell-debug-command* '()
      "A list of debug features to enable when running Eshell commands.
Possible entries are `form', to log the manipulation of Eshell
command forms, and `process', to log external process operations.

If nil, don't debug commands at all."
      :version "30.1"
      :type '(set (const :tag "Form manipulation" form)
                  (const :tag "Process operations" process))
      :group 'eshell-util)

    ;;----------------------------------------------------------------
    ;; Internal Variables
    ;;----------------------------------------------------------------

    (define eshell-number-regexp
      (rx (? "-")
          (or (seq (+ digit) (? "." (* digit)))
              (seq (* digit) "." (+ digit)))
          (? (or "e" "E")
             (or "+INF" "+NaN"
                 (seq (? (or "+" "-")) (+ digit)))))
      ;; ^ "Regular expression used to match numeric arguments.
      ;; If `eshell-convert-numeric-arguments' is non-nil, and an
      ;; argument matches this regexp, it will be converted to a Lisp
      ;; number, using the function `string-to-number'."
      )

    (define eshell-integer-regexp (rx (? "-") (+ digit))
      ;; "Regular expression used to match integer arguments."
      )

    (define eshell-group-names #f)       ; "A cache to hold the names of groups."
    (define eshell-group-timestamp #f)   ; "A timestamp of when the group file was read."
    (define eshell-user-names #f)        ; "A cache to hold the names of users."
    (define eshell-user-timestamp #f)    ; "A timestamp of when the user file was read."

    (define eshell-command-output-properties
      (list 'field 'command-output
            'front-sticky '(field)
            'rear-nonsticky '(field)
            ;; Text inserted by a user in the middle of process output
            ;; should be marked as output.  The hooks are symbols here,
            ;; as Emacs's `#'symbol' evaluates to the symbol.
            'insert-in-front-hooks
            (list 'eshell--mark-as-output
                  'eshell--mark-yanked-as-output))
      ;; ^ GNU Emacs's `eshell-command-output-properties' (`:147`).
      )

    (define eshell-debug-command-buffer "*eshell last cmd*")

    ;;----------------------------------------------------------------
    ;; Functions
    ;;----------------------------------------------------------------

    (define (eshell-under-windows-p)
      "Return non-nil if we are running under MS-DOS/Windows."
      ;; `system-type` is `gnu/linux` in this tree; the Emacs answer for
      ;; a GNU/Linux host is nil.  There is no `system-type` variable
      ;; here (that belongs to the OS port), so this is the constant.
      #f)

    (define (%eshell-syntax-list stx)
      (let loop ((s stx) (out '()))
        (syntax-case s ()
          (() (reverse out))
          ((a . d) (loop (syntax d) (cons (syntax a) out)))
          (_ (reverse out)))))

    ;; `define-error 'eshell-pipe-broken "Pipe broken"' (esh-io.el:47).
    ;; There is no `define-error' in this tree; a condition is a record
    ;; the raising primitive makes, and `%eshell-condition-matches?'
    ;; tests the predicate.
    (define-record-type <eshell-pipe-broken>
      (make-eshell-pipe-broken target)
      eshell-pipe-broken?
      (target eshell-pipe-broken-target))

    (define (%eshell-condition-matches? object condition)
      (cond ((eq? condition 'error) #t)
            ((eq? condition 'quit) (quit-condition? object))
            ((eq? condition 'eshell-pipe-broken) (eshell-pipe-broken? object))
            (else #f)))

    (define-syntax eshell-condition-case
      (lambda (stx)
        (syntax-case stx ()
          ((_ tag form handler ...)
           (let* ((handlers (%eshell-syntax-list #'(handler ...))))
             (quasisyntax
              (if (*eshell-handle-errors*)
                  (guard (e (else
                             (cond
                              #,@(map
                                  (lambda (h)
                                    (let ((items (%eshell-syntax-list h)))
                                      (let ((cond-id (car items))
                                            (body (cdr items)))
                                        (quasisyntax
                                         ((%eshell-condition-matches? e '#,cond-id)
                                          (let ((tag e))
                                            #,@body))))))
                                  handlers)
                              (else (raise e)))))
                    form)
                  form)))))))

    (define (eshell-debug-command-start command)
      "Start debugging output for the command string COMMAND.
If debugging is enabled (see `eshell-debug-command'), this will
start logging to `*eshell last cmd*'."
      (when (*eshell-debug-command*)
        (with-current-buffer (get-buffer-create eshell-debug-command-buffer)
          (erase-buffer)
          (insert "command: \"" command "\"\n"))))

    (define (eshell-always-debug-command kind string . objects)
      "Output a debugging message to `*eshell last cmd*'.
KIND is the kind of message to log.  STRING and OBJECTS are as
`format-message' (which see)."
      (with-current-buffer (get-buffer-create eshell-debug-command-buffer)
        (insert "\n\f\n[" (symbol-name kind) "] "
                (apply format-message string objects))))

    (define-syntax eshell-debug-command
      ;; "Output a debugging message to `*eshell last cmd*' if debugging is
      ;; enabled.  KIND is the kind of message to log (either `form' or
      ;; `process').  If present in `eshell-debug-command', output this
      ;; message; otherwise, ignore it."
      (syntax-rules ()
        ((_ kind string objects ...)
         (let ((%kind kind))
           (when (memq %kind (*eshell-debug-command*))
             (eshell-always-debug-command %kind string objects ...))))))

    (define (eshell--mark-as-output start end . args)
      "Mark the text from START to END as Eshell output.
OBJECT can be a buffer or string.  If nil, mark the text in the
current buffer."
      (let ((object (if (pair? args) (car args) #f)))
        (with-silent-modifications
          (apply add-text-properties start end
                 eshell-command-output-properties
                 (if object (list object) '())))))

    (define (eshell--mark-yanked-as-output start end)
      "Mark yanked text from START to END as Eshell output."
      (letrec ((hook
                (lambda (start1 end1 len1)
                  (remove-hook *after-change-functions* hook #f #t)
                  (when (and (= start start1) (= end end1))
                    (eshell--mark-as-output start1 end1)))))
        (add-hook *after-change-functions* hook #f #t)))

    (define (eshell--unmark-string-as-output string)
      "Unmark STRING as Eshell output."
      (remove-list-of-text-properties
       0 (string-length string)
       '(rear-nonsticky front-sticky field insert-in-front-hooks)
       string)
      string)

    (define (eshell--region-p object)
      "Return non-nil if OBJECT is a pair of numbers or markers."
      (and (pair? object)
           (number-or-marker-p (car object))
           (number-or-marker-p (cdr object))))

    (define-syntax eshell-with-temp-command
      ;; "Temporarily insert COMMAND into the buffer and execute the forms
      ;; in BODY.  COMMAND can be a string to insert, a cons cell
      ;; (START . END) specifying a region in the current buffer, or
      ;; (:file . FILENAME) to temporarily insert the contents of FILENAME.
      ;; Before executing BODY, narrow the buffer to the text for COMMAND
      ;; and set point to the beginning of the narrowed region.  The value
      ;; returned is the last form in BODY."
      (syntax-rules ()
        ((_ command body ...)
         (let ((%command command))
           (if (eshell--region-p %command)
               (save-restriction
                 (narrow-to-region (car %command) (cdr %command))
                 (goto-char (car %command))
                 body ...)
               (let ((%begin (point)) (%end #f))
                 (with-silent-modifications
                   (if (string? %command)
                       (insert %command)
                       (forward-char (cadr (insert-file-contents (cdr %command)))))
                   (set! %end (point))
                   (unwind-protect
                       (save-restriction
                         (narrow-to-region %begin %end)
                         (goto-char %begin)
                         body ...)
                     (delete-region %begin %end)))))))))

    (define (%eshell-as-char c)
      (if (integer? c) (integer->char c) c))

    (define (eshell-find-delimiter
             open close . args)
      "From point, find the CLOSE delimiter corresponding to OPEN.
The matching is bounded by BOUND.  If REVERSE-P is non-nil,
process the region backwards.

If BACKSLASH-P is non-nil, or OPEN and CLOSE are different
characters, then a backslash can be used to escape a delimiter
(or another backslash).  Otherwise, the delimiter is escaped by
doubling it up."
      (let* ((open (%eshell-as-char open))
             (close (%eshell-as-char close))
             (bound (if (and (pair? args) (car args)) (car args) #f))
             (reverse-p (if (and (pair? args) (pair? (cdr args)))
                            (cadr args)
                            #f))
             (backslash-p (if (and (pair? args) (pair? (cdr args))
                                   (pair? (cddr args)))
                              (caddr args)
                              #f)))
        (save-excursion
          (let ((depth 1)
                (bound (or bound (point-max))))
            (when (if reverse-p
                      (let ((c (char-before)))
                        (and c (char=? c close)))
                      (let ((c (char-after)))
                        (and c (char=? c open))))
              (forward-char (if reverse-p -1 1)))
            (while (and (> depth 0)
                        (if reverse-p (> (point) bound) (< (point) bound)))
              (let ((c (if reverse-p (char-before) (char-after))))
                (cond
                 ((and (not reverse-p)
                       (or (not (char=? open close)) backslash-p)
                       c (char=? c #\\)
                       (let ((n (char-after (+ (point) 1))))
                         (and n (memv n (list open close #\\)))))
                  (forward-char 1))
                 ((and reverse-p
                       (or (not (char=? open close)) backslash-p)
                       (let ((p (char-before (- (point) 1))))
                         (and p (char=? p #\\)))
                       c (memv c (list open close #\\)))
                  (forward-char -1))
                 ((char=? open close)
                  (when (and c (char=? c open))
                    (let ((n (if reverse-p
                                 (char-before (- (point) 1))
                                 (char-after (+ (point) 1)))))
                      (if (and (not backslash-p) n (char=? n open))
                          (forward-char (if reverse-p -1 1))
                          (set! depth (- depth 1))))))
                 ((and c (char=? c open))
                  (set! depth (+ depth (if reverse-p -1 1))))
                 ((and c (char=? c close))
                  (set! depth (+ depth (if reverse-p 1 -1))))))
              (forward-char (if reverse-p -1 1)))
            (if (= depth 0)
                (if reverse-p (point) (- (point) 1))
                #f)))))

    (define (eshell-convertible-to-number-p string)
      "Return non-nil if STRING can be converted to a number.
If `eshell-convert-numeric-arguments', always return nil."
      (and (*eshell-convert-numeric-arguments*)
           (string-match
            (concat "\\`\\s-*" eshell-number-regexp "\\s-*\\'")
            string)))

    (define (eshell--do-mark-numeric-string string)
      (put-text-property 0 (string-length string) 'number #t string))

    (define (eshell-mark-numeric-string string)
      "If STRING is convertible to a number, add a text property indicating so.
See `eshell-convertible-to-number-p'."
      (when (eshell-convertible-to-number-p string)
        (eshell--do-mark-numeric-string string))
      string)

    (define (eshell--numeric-string-p string)
      "Return non-nil if STRING has been marked as numeric."
      (and (string? string)
           (> (string-length string) 0)
           (not (text-property-not-all 0 (string-length string)
                                      'number #t string))))

    (define (eshell-convert-to-number string)
      "Try to convert STRING to a number.
If STRING doesn't look like a number (or
`eshell-convert-numeric-arguments' is nil), just return STRING
unchanged."
      (if (eshell-convertible-to-number-p string)
          (string-to-number string)
          string))

    ;; `eshell-range' - `cl-defstruct` with the extra constructor
    ;; `eshell-range-create`.
    (define-record-type <eshell-range>
      (eshell-range-create begin end)
      eshell-range-p
      (begin eshell-range-begin)
      (end eshell-range-end))

    (define (eshell--range-string-p string)
      "Return non-nil if STRING has been marked as a range."
      (and (string? string)
           (text-property-any 0 (string-length string)
                              'eshell-range #t string)))

    (define (eshell--string-to-range string)
      "Convert STRING to an `eshell-range' object."
      (let* ((len (string-length string))
             (startpos (text-property-any 0 len 'eshell-range #t string))
             (endpos (next-single-property-change
                      startpos 'eshell-range string len))
             (range-begin #f)
             (range-end #f))
        (unless (= startpos 0)
          (set! range-begin (%substring string 0 startpos))
          (unless (eshell--numeric-string-p range-begin)
            (user-error "range begin `%s' is not a number" range-begin))
          (set! range-begin (string-to-number range-begin)))
        (unless (= endpos len)
          (set! range-end (%substring string endpos))
          (unless (eshell--numeric-string-p range-end)
            (user-error "range end `%s' is not a number" range-end))
          (set! range-end (string-to-number range-end)))
        (eshell-range-create range-begin range-end)))

    (define (eshell-convert string . args)
      "Convert STRING into a more-native Lisp object.
If TO-STRING is non-nil, always return a single string with
trailing newlines removed.  Otherwise, this behaves as follows:

* Return non-strings as-is.

* Split multiline strings by line.

* If `eshell-convert-numeric-arguments' is non-nil and every line
  of output looks like a number, convert them to numbers."
      (let ((to-string (if (pair? args) (car args) #f)))
        (cond
         ((not (string? string))
          (if to-string
              (eshell-stringify string #t)
              string))
         (to-string (string-trim-right string "\n+"))
         (else
          (let ((len (string-length string)))
            (if (= len 0)
                string
                (begin
                  (when (= (aref string (- len 1)) 10)
                    (set! string (%substring string 0 (- len 1))))
                  (if (string-search "\n" string)
                      (let ((lines (split-string string "\n")))
                        (when (seq-every-p eshell-convertible-to-number-p lines)
                          (mapc eshell--do-mark-numeric-string lines))
                        lines)
                      (eshell-mark-numeric-string string)))))))))

    (define (eshell-convert-args args function)
      "Convert ARGS to their preferred forms when calling FUNCTION.
This consults the properties `eshell-no-numeric-conversions' and
`eshell-filename-arguments' on FUNCTION to determine the appropriate
conversions to apply to each string argument in ARGS."
      (or (and (symbol? function)
               (let ((numeric (not (get function
                                        'eshell-no-numeric-conversions)))
                     (fname-args (get function 'eshell-filename-arguments)))
                 (when-e (or numeric fname-args)
                   (mapcar (lambda (arg)
                             (cond
                              ((and numeric (eshell--numeric-string-p arg))
                               (string-to-number arg))
                              ((and fname-args (string? arg)
                                    (string-equal arg "~"))
                               (concat "./" arg))
                              (else arg)))
                           args))))
          args))

    ;;----------------------------------------------------------------
    ;; PATH and filenames
    ;;----------------------------------------------------------------

    (define *eshell-path-env* (make-parameter (getenv "PATH")))
    (define (eshell-path-env)
      (buffer-local-value (current-buffer) 'eshell-path-env
                          (*eshell-path-env*)))
    (define (set!eshell-path-env value)
      (set-buffer-local-value! (current-buffer) 'eshell-path-env value))
    (make-obsolete 'eshell-path-env 'eshell-get-path "29.1")

    (define *eshell-path-env-list* (make-parameter #f))
    (define (eshell-path-env-list)
      (buffer-local-value (current-buffer) 'eshell-path-env-list
                          (*eshell-path-env-list*)))
    (define (set!eshell-path-env-list value)
      (set-buffer-local-value! (current-buffer) 'eshell-path-env-list value))

    (define (eshell-get-path . args)
      "Return $PATH as a list.
If LITERAL-P is nil, return each directory of the path as a full,
possibly-remote file name; on MS-Windows, add the current
directory as the first directory in the path as well.

If LITERAL-P is non-nil, return the local part of each directory,
as the $PATH was actually specified."
      (with-connection-local-application-variables 'eshell
        (let* ((literal-p (if (pair? args) (car args) #f))
               (remote (file-remote-p (default-directory)))
               (path (or (eshell-path-env-list)
                         (let ((v (butlast (exec-path))))
                           (set!eshell-path-env-list v)
                           v))))
          (when (and (not literal-p)
                     (not remote)
                     (eshell-under-windows-p)
                     (not (member "." path)))
            (set! path (cons "." path)))
          (if (and remote (not literal-p))
              (mapcar (lambda (x) (concat remote x)) path)
              path))))

    (define (eshell-set-path path)
      "Set the Eshell $PATH to PATH.
PATH can be either a list of directories or a string of
directories separated by `path-separator'."
      (with-connection-local-application-variables 'eshell
        (set!eshell-path-env-list
         (if (list? path)
             path
             (split-string path path-separator)))))

    (define (eshell-parse-colon-path path-env)
      "Split string with `parse-colon-path'.
Prepend remote identification of `default-directory', if any."
      (let ((remote (file-remote-p (default-directory))))
        (if remote
            (mapcar (lambda (x) (concat remote x))
                    (parse-colon-path path-env))
            (parse-colon-path path-env))))

    (define (eshell-split-filename filename)
      "Split a FILENAME into a list of file/directory components."
      (let* ((remote (file-remote-p filename))
             (filename (or (file-remote-p filename 'localname 'never)
                           filename))
             (len (string-length filename))
             (index 0)
             (curr-start 0)
             (parts '()))
        (when (and (eshell-under-windows-p)
                   (string-prefix-p "//" filename))
          (set! index 2))
        (while (< index len)
          (when (char=? (string-ref filename index) #\/)
            (set! parts
                  (cons (if (= curr-start index)
                            "/"
                            (%substring filename curr-start (+ 1 index)))
                        parts))
            (set! curr-start (+ 1 index)))
          (set! index (+ 1 index)))
        (when (< curr-start len)
          (set! parts (cons (%substring filename curr-start) parts)))
        (set! parts (nreverse parts))
        (when (and (eshell-under-windows-p)
                   (pair? parts)
                   (string-match "\\`[A-Za-z]:\\'" (car parts)))
          (set-car! parts (concat (car parts) "/")))
        (if remote (cons remote parts) parts)))

    (define-obsolete-function-alias eshell-split-path
      eshell-split-filename "30.1")

    (define (eshell-to-flat-string value)
      "Make value a string.  If separated by newlines change them to spaces."
      (let ((text (eshell-stringify value)))
        (if (string-match "\n+\\'" text)
            (set! text (replace-match "" #t #t text)))
        (while (string-match "\n+" text)
          (set! text (replace-match " " #t #t text)))
        text))

    (define-obsolete-function-alias eshell-flatten-list flatten-tree "27.1")

    (define (eshell-stringify object . args)
      "Convert OBJECT into a string value."
      (let ((quoted (if (pair? args) (car args) #f)))
        (cond
         ((string? object) object)
         ((number? object)
          (if quoted
              (number-to-string object)
              (propertize (number-to-string object) 'number #t)))
         ((and (eq? object #t) (not (*eshell-stringify-t*)))
          #f)
         ((eq? object #t) "t")
         ((or (not object) (null? object)) "nil")
         (else
          (string-trim-right (pp-to-string object))))))

    (define (eshell-stringify-list args . rest)
      "Convert each element of ARGS into a string value."
      (let ((quoted (if (pair? rest) (car rest) #f)))
        (mapcar (lambda (i) (eshell-stringify i quoted)) args)))

    (define (eshell-list-to-string list)
      "Convert LIST into a single string separated by spaces."
      (mapconcat (lambda (i) (eshell-stringify i #t)) list " "))

    (define (eshell-flatten-and-stringify . args)
      "Flatten and stringify all of the ARGS into a single string."
      (eshell-list-to-string (flatten-tree args)))

    (define (eshell-directory-files regexp . args)
      "Return a list of files in the given DIRECTORY matching REGEXP."
      (let ((directory (if (pair? args) (car args) #f)))
        ;; Emacs passes `(directory-files (or directory default-directory)
        ;; nil regexp)' - NOSORT is the argument named `directory`? The
        ;; C's call is `(directory-files DIRECTORY FULL MATCH)` with FULL
        ;; nil, so the third argument is MATCH.
        (directory-files (or directory (default-directory)) #f regexp)))

    (define (eshell-regexp-arg prompt)
      "Return list of regexp and prefix arg using PROMPT."
      (let* ((last-command (*last-command*))
             (regexp (read-from-minibuffer
                      prompt #f #f #f
                      minibuffer-history-search-history)))
        (list (if (string-equal regexp "")
                  (or (let ((entries
                             (history-entries
                              minibuffer-history-search-history)))
                        (and (pair? entries) (car entries)))
                      regexp)
                  regexp)
              (prefix-numeric-value (current-prefix-arg)))))

    (define (eshell-printable-size filesize . args)
      "Return a printable FILESIZE."
      (let ((human-readable (if (pair? args) (car args) #f))
            (block-size (if (and (pair? args) (pair? (cdr args)))
                            (cadr args)
                            #f))
            (use-colors (if (and (pair? args) (pair? (cdr args))
                                 (pair? (cddr args)))
                            (caddr args)
                            #f)))
        (when (and human-readable
                   (not (= human-readable 1000))
                   (not (= human-readable 1024)))
          (error "human-readable must be 1000 or 1024"))
        (let ((size (float (or filesize 0))))
          (if human-readable
              (let* ((flavor (and (= human-readable 1000) 'si))
                     (str (file-size-human-readable size flavor)))
                (if (not use-colors)
                    str
                    (cond ((> size (expt human-readable 3))
                           (propertize str 'face 'bold-italic))
                          ((> size (expt human-readable 2))
                           (propertize str 'face 'bold))
                          (else str))))
              (begin
                (if block-size
                    (set! size (/ size block-size)))
                (format "%.0f" size))))))

    (define (eshell-winnow-list entries exclude . args)
      "Pare down the ENTRIES list using the EXCLUDE regexp, and PREDICATES.
The original list is not affected.  If the result is only one element
long, it will be returned itself, rather than returning a one-element
list."
      (let ((predicates (if (pair? args) (car args) #f))
            (listified #f)
            (result '()))
        (unless (or (null? entries) (pair? entries))
          (set! entries (list entries))
          (set! listified #t))
        (for-each
         (lambda (entry)
           (unless (and exclude (string-match exclude entry))
             (let ((valid #t)
                   (p predicates))
               (while (and (pair? p) valid)
                 (if ((car p) entry)
                     (set! p (cdr p))
                     (begin (set! valid #f) (set! p #f))))
               (when valid
                 (set! result (cons entry result))))))
         entries)
        (set! result (reverse result))
        (if listified
            (if (pair? result) (car result) #f)
            result)))

    (define (eshell-user-login-name)
      "Return the connection-aware value of the user's login name.
See also `user-login-name'."
      (or (file-remote-p (default-directory) 'user) (user-login-name)))

    (define (eshell-read-passwd-file file)
      "Return an alist correlating gids to group names in FILE."
      (let ((names '()))
        (when (file-readable-p file)
          (with-temp-buffer
            (insert-file-contents file)
            (goto-char (point-min))
            (while (not (eobp))
              (let* ((line (buffer-substring
                            (point) (save-excursion (end-of-line) (point))))
                     (fields (split-string line ":")))
                (if (and (pair? fields)
                         (nth 0 fields)
                         (nth 2 fields)
                         (not (assq (string-to-number (nth 2 fields)) names)))
                    (set! names
                          (cons (cons (string-to-number (nth 2 fields))
                                      (nth 0 fields))
                                names))))
              (forward-line))))
        names))

    (define (eshell-read-passwd file result-var timestamp-var)
      "Read the contents of /etc/passwd for user names."
      (let ((ref (lambda (sym)
                   (cond ((eq? sym 'eshell-group-names) eshell-group-names)
                         ((eq? sym 'eshell-group-timestamp) eshell-group-timestamp)
                         ((eq? sym 'eshell-user-names) eshell-user-names)
                         ((eq? sym 'eshell-user-timestamp) eshell-user-timestamp)
                         (else #f))))
            (set (lambda (sym val)
                   (cond ((eq? sym 'eshell-group-names)
                          (set! eshell-group-names val))
                         ((eq? sym 'eshell-group-timestamp)
                          (set! eshell-group-timestamp val))
                         ((eq? sym 'eshell-user-names)
                          (set! eshell-user-names val))
                         ((eq? sym 'eshell-user-timestamp)
                          (set! eshell-user-timestamp val))
                         (else #f)))))
        (if (or (not (ref result-var))
                (not (ref timestamp-var))
                (time-less-p (ref timestamp-var)
                             (file-attribute-modification-time
                              (file-attributes file))))
            (begin
              (set result-var (eshell-read-passwd-file file))
              (set timestamp-var (current-time))))
        (ref result-var)))

    (define (eshell-read-group-names)
      "Read the contents of /etc/group for group names."
      (if (*eshell-group-file*)
          (eshell-read-passwd (*eshell-group-file*)
                              'eshell-group-names
                              'eshell-group-timestamp)
          #f))

    (define (eshell-group-id name)
      "Return the user id for user NAME."
      (let ((entry (rassoc name (eshell-read-group-names))))
        (and entry (car entry))))

    (define (eshell-group-name gid)
      "Return the group name for the given GID."
      (let ((entry (assoc gid (eshell-read-group-names))))
        (and entry (cdr entry))))

    (define (eshell-read-user-names)
      "Read the contents of /etc/passwd for user names."
      (if (*eshell-passwd-file*)
          (eshell-read-passwd (*eshell-passwd-file*)
                              'eshell-user-names
                              'eshell-user-timestamp)
          #f))

    (define (eshell-user-id name)
      "Return the user id for user NAME."
      (let ((entry (rassoc name (eshell-read-user-names))))
        (and entry (car entry))))

    (define-obsolete-function-alias eshell-read-hosts-file
      pcomplete-read-hosts-file "28.1")
    (define-obsolete-function-alias eshell-read-hosts
      pcomplete-read-hosts "28.1")
    (define-obsolete-function-alias eshell-read-host-names
      pcomplete-read-host-names "28.1")

    (define (eshell-copy-environment)
      "Return an unrelated copy of `process-environment'."
      (mapcar (lambda (s) (concat s)) (*process-environment*)))

    (define (eshell-subgroups groupsym)
      "Return all of the subgroups of GROUPSYM."
      (let ((subgroups (get groupsym 'custom-group))
            (subg '()))
        (while (pair? subgroups)
          (if (eq? (cadr (car subgroups)) 'custom-group)
              (set! subg (append subg (list (caar subgroups)))))
          (set! subgroups (cdr subgroups)))
        subg))

    (define-syntax eshell-with-file-modes
      (syntax-rules ()
        ((_ modes forms ...)
         (with-file-modes modes forms ...))))

    (define-syntax eshell-with-private-file-modes
      (syntax-rules ()
        ((_ forms ...)
         (with-file-modes (*eshell-private-file-modes*) forms ...))))

    (define (eshell-make-private-directory dir . args)
      "Make DIR with file-modes set to `eshell-private-directory-modes'."
      (let ((parents (if (pair? args) (car args) #f)))
        (with-file-modes (*eshell-private-directory-modes*)
          (make-directory dir parents))))

    (define (eshell-substring string sublen)
      "Return the beginning of STRING, up to SUBLEN bytes."
      (if string
          (if (> (string-length string) sublen)
              (%substring string 0 sublen)
              string)
          #f))

    (define (eshell-directory-files-and-attributes dir . args)
      "Make sure to use the handler for `directory-files-and-attributes'."
      (let* ((full (if (pair? args) (car args) #f))
             (match (if (and (pair? args) (pair? (cdr args))) (cadr args) #f))
             (nosort (if (and (pair? args) (pair? (cdr args))
                              (pair? (cddr args)))
                         (caddr args)
                         #f))
             (id-format (if (and (pair? args) (pair? (cdr args))
                                 (pair? (cddr args))
                                 (pair? (cdddr args)))
                            (cadddr args)
                            #f))
             (dir (expand-file-name dir)))
        (if (let ((m (file-remote-p dir 'method)))
              (and m (string-equal m "ftp")))
            (let ((files (directory-files dir full match nosort)))
              (mapcar
               (lambda (file)
                 (cons file (eshell-file-attributes
                             (expand-file-name file dir))))
               files))
            (directory-files-and-attributes dir full match nosort id-format))))

    (define (eshell-current-ange-uids)
      (if (string-match "/\\([^@]+\\)@\\([^:]+\\):"
                        (default-directory))
          (let* ((host (match-string 2 (default-directory)))
                 (user (match-string 1 (default-directory)))
                 (host-users (assoc host (*eshell-ange-ls-uids*))))
            (when host-users
              (set! host-users (cdr host-users))
              (cdr (assoc user host-users))))
          #f))

    (define (eshell-parse-ange-ls dir)
      ;; GNU Emacs's `eshell-parse-ange-ls' (`esh-util.el:787`) needs
      ;; `ange-ftp` and `tramp`, neither of which is ported yet.
      (error "eshell-parse-ange-ls: ange-ftp and tramp are not ported"))

    (define (eshell-file-attributes file . args)
      "Return the attributes of FILE, playing tricks if it's over ange-ftp.
The optional argument ID-FORMAT specifies the preferred uid and
gid format.  Valid values are `string' and `integer', defaulting to
`integer'.  See `file-attributes'."
      (let* ((id-format (if (pair? args) (car args) #f))
             (expanded-file (expand-file-name file))
             (entry #f))
        (if (let ((m (file-remote-p expanded-file 'method)))
              (and m (string-equal m "ftp")))
            (let ((base (file-name-nondirectory expanded-file))
                  (dir (file-name-directory expanded-file)))
              (if (string-equal "" base) (set! base "."))
              (unless entry
                (set! entry (eshell-parse-ange-ls dir))
                (if entry
                    (let ((fentry (assoc base (cdr entry))))
                      (if fentry
                          (set! entry (cdr fentry))
                          (set! entry #f)))))
              entry)
            (file-attributes file id-format))))

    ;; Eshell's `eshell/NAME' functions, in a registry.  GNU Emacs finds
    ;; them through the obarray (`intern-soft (concat "eshell/" name)' and
    ;; `symbol-file' for the defining module); this tree has no function
    ;; obarray, so each library registers its `eshell/NAME' commands here
    ;; as it loads.  The value is `(FUNCTION . MODULE-SYMBOL)'; MODULE-SYMBOL
    ;; is the `em-NAME' module it belongs to (nil for the core sh-* ones),
    ;; which `eshell-find-alias-function' tests against the enabled modules.
    (define %eshell-alias-functions (make-hash-table))

    (define (eshell-register-alias-function! name function . rest)
      "Register FUNCTION as the Eshell command NAME.
NAME is the command name without the \"eshell/\" prefix."
      (let ((module (if (pair? rest) (car rest) #f)))
        (hashq-set! %eshell-alias-functions
                    (string->symbol (concat "eshell/" name))
                    (cons function module))
        #t))

    (define (eshell-alias-function-info name)
      "The `(FUNCTION . MODULE-SYMBOL)' registered for command NAME, or nil."
      (hashq-ref %eshell-alias-functions
                 (if (symbol? name)
                     name
                     (string->symbol (concat "eshell/" name)))))

    (define (eshell-alias-function-names)
      "Return the names of all registered `eshell/NAME' functions, as strings."
      (hash-map->list (lambda (sym _val) (symbol->string sym))
                      %eshell-alias-functions))

    (define (eshell-processp proc)
      "If the `processp' function does not exist, PROC is not a process."
      (and (processp proc) #t))

    (cl-defgeneric eshell-task-p (object)
      "Return non-nil if OBJECT is a task.
A \"task\" is a process or process-like object."
      #f)

    (cl-defgeneric eshell-task-status (task)
      "Return the status for TASK, similar to `process-status' (which see)."
      #f)

    (cl-defgeneric eshell-task-active-p (task)
      "Return non-nil if TASK is still active in Eshell.
An active task is any task that still has work left to do before being
cleaned up."
      #f)

    (define (eshell-task-list-p procs)
      "Return non-nil if PROCS is a list of process objects."
      (and (or (null? procs) (pair? procs))
           (seq-every-p eshell-task-p procs)
           #t))

    (define-obsolete-function-alias eshell-process-list-p
      eshell-task-list-p "31.1")

    (define (eshell-make-task-list procs)
      "Make a list of process objects from PROCS if possible.
PROCS can be a single process or a list thereof.  If PROCS is
anything else, return nil instead."
      (cond ((eshell-task-p procs) (list procs))
            ((eshell-task-list-p procs) procs)
            (else #f)))

    (define-obsolete-function-alias eshell-make-process-list
      eshell-make-task-list "31.1")

    (define-obsolete-function-alias eshell-uniquify-list
      seq-uniq "28.1")
    (define-obsolete-function-alias eshell-uniqify-list
      seq-uniq "28.1")
    (define-obsolete-function-alias eshell-copy-tree copy-tree "28.1")
    (define-obsolete-function-alias eshell-user-name user-login-name "28.1")

    (define (eshell-sublist l . args)
      "Return from LIST the N to M elements.
If N or M is nil, it means the end of the list."
      (let ((n (if (pair? args) (car args) #f))
            (m (if (and (pair? args) (pair? (cdr args))) (cadr args) #f)))
        (seq-subseq l (or n 0) (+ 1 m))))

    ;; `eshell-redisplay` is an obsolete alias for `redisplay`; that
    ;; primitive is not ported here, so the alias is not carried.
    ))
