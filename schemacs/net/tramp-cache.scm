(define-library (schemacs net tramp-cache)
  ;; GNU Emacs's `lisp/net/tramp-cache.el' in the file's order: the
  ;; per-connection property cache, the file-property cache with its
  ;; expiry, the with-tramp-* property macros, connection listing and
  ;; the persistency file.
  ;;
  ;; Named departures and gaps:
  ;;   * Options are starred `define-custom` parameters, read by calling
  ;;     (`*tramp-connection-properties*', `*tramp-persistency-file-name*',
  ;;     `*tramp-completion-use-cache*'),
  ;;   * `tramp-cache-read-persistent-data' is a parameter too
  ;;     (`*tramp-cache-read-persistent-data*'), because tramp-sudoedit
  ;;     let-binds it; its default is `(or (*init-file-user*) #f)'
  ;;     (`site-run-file' is not ported).
  ;;   * `tramp-make-tramp-file-name', `tramp-file-local-name',
  ;;     `tramp-get-method-parameter' and `tramp-file-name-unify' are
  ;;     seams (`*...-function*') until `tramp.scm' lands; the defaults
  ;;     are minimal local implementations (`tramp-file-name-unify' is
  ;;     `tramp-message.scm''s export over its seam).
  ;;   * `time-stamp-string' is `time-stamp.el`'s, not ported; the dump
  ;;     header uses `(format-time-string "%y/%m/%d %H:%M:%S")' - the
  ;;     same digits for `%02y/%02m/%02d %02H:%02M:%02S'.
  ;;   * The per-property `tramp-cache-get-count-PROPERTY' symbols the
  ;;     C interns at `tramp-verbose' >= 10 are two hash tables here
  ;;     (`tramp-cache-get-counts'/`tramp-cache-set-counts'), there
  ;;     being no symbol-value/unintern for library interned symbols.
  ;;   * `condition-case' with `file-error' and `error' arms collapses
  ;;     to one `guard' (the tree has one error type); a private marker
  ;;     record separates the silent (missing file / version mismatch)
  ;;     arm from the corrupted-file message.
  ;;   * The persistency file is written and read with Scheme syntax
  ;;     (the tree's reader is Scheme's); an empty cache prints `()'
  ;;     where Elisp prints `(nil)'.
  ;;   * `tramp-cache-unload-hook' is a registered parameter; the
  ;;     `unload-feature' call in the `tramp-unload-hook' entry is not
  ;;     carried (no unload machinery here).  The
  ;;     `eshell-pre-command-hook' registration happens only when the
  ;;     hook name is already registered (`hook-name-bound?'), so this
  ;;     library need not load Eshell.
  ;;   * `cl-struct-slot-info''s `cl-tag-slot' entry is skipped when
  ;;     stripping properties from a `tramp-file-name' key (this tree's
  ;;     `cl-struct-slot-offset' does not index the tag slot).
  ;;--------------------------------------------------------------

  (import
    (scheme base)
    (only (guile) while hash-clear!)
    (only (schemacs custom) define-custom)
    (only (schemacs core gv) setf)
    (only (schemacs core cl-macs) cl-struct-slot-info cl-struct-slot-value)
    (only (schemacs core seq) seq-keep seq-uniq)
    (only (schemacs core subr-x) hash-table-keys)
    (only (schemacs core pp) pp)
    (only (schemacs print) prin1-to-string *print-length* *print-level*)
    (only (schemacs fns)
          concat string-equal nth mapcar
          make-hash-table hash-table-p gethash puthash remhash maphash hash-table-count
          copy-hash-table clrhash substring-no-properties string-search)
    (only (schemacs subr)
          ignore-errors error-message-string string-prefix-p
          add-hook remove-hook with-temp-buffer)
    (only (schemacs data) string-to-number)
    (only (schemacs editfns)
          format propertize with-output-to-string buffer-string insert)
    (only (schemacs buffer)
          bufferp buffer-name buffer-file-name current-buffer
          with-current-buffer default-directory)
    (only (schemacs files)
          locate-user-emacs-file with-temp-file insert-file-contents-literally
          file-name-unquote
          *remote-file-name-inhibit-cache*
          *before-revert-hook* *kill-emacs-hook*)
    (only (schemacs buffer) *kill-buffer-hook*)
    (only (schemacs fileio) directory-file-name expand-file-name file-name-absolute-p file-name-directory)
    (only (schemacs textprop) get-text-property)
    (only (schemacs process) processp process-live-p)
    (only (schemacs minibuffer) *minibuffer-completing-file-name*)
    (only (schemacs search) string-match-p save-match-data)
    (only (schemacs timefns)
          current-time format-time-string time-less-p time-add time-subtract)
    (only (schemacs lread) read-from-string)
    (only (schemacs startup) *init-file-user*)
    (only (schemacs dispnew) noninteractive)
    (only (schemacs hook-table) register-hook! hook-name-bound?)
    (only (schemacs net trampver) tramp-version)
    (only (schemacs net tramp-message)
          *tramp-verbose*
          make-tramp-file-name tramp-file-name-p tramp-null-hop
          tramp-file-name-method tramp-file-name-user tramp-file-name-domain
          tramp-file-name-host tramp-file-name-port tramp-file-name-localname
          tramp-file-name-unify tramp-message
          *tramp-tramp-file-p-function* *tramp-dissect-file-name-function*))

  (export tramp-cache-data
          *tramp-connection-properties* *tramp-persistency-file-name*
          tramp-cache-version tramp-cache-data-changed
          tramp-cache-undefined
          tramp-get-hash-table
          tramp-suppress-remote-file-name-inhibit-cache
          tramp-get-file-property tramp-set-file-property
          tramp-file-property-p tramp-flush-file-property
          tramp-flush-file-upper-properties tramp-flush-file-properties
          tramp-flush-directory-properties tramp-flush-file-function
          tramp-flush-file-function
          with-tramp-file-property with-tramp-saved-file-property
          with-tramp-saved-file-properties
          tramp-get-connection-property tramp-set-connection-property
          tramp-connection-property-p tramp-flush-connection-property
          tramp-flush-connection-properties
          with-tramp-connection-property with-tramp-saved-connection-property
          with-tramp-saved-connection-properties
          tramp-cache-print tramp-list-connections
          tramp-dump-connection-properties
          *tramp-completion-use-cache* tramp-parse-connection-properties
          *tramp-cache-read-persistent-data*
          *tramp-make-tramp-file-name-function*
          *tramp-file-local-name-function*
          *tramp-get-method-parameter-function*
          tramp-cache-get-counts tramp-cache-set-counts
          tramp-cache-unload-hook)

  (begin

    ;;------------------------------------------------------------------
    ;; Cache variables and options
    ;;------------------------------------------------------------------

    (define tramp-cache-data (make-hash-table ':test equal?))
    ;; ^ `tramp-cache.el:117'.  A Guile hash table with `equal?' test is
    ;;   Emacs's `(make-hash-table :test #'equal)'.

    (define-custom *tramp-connection-properties* '()
      "List of static connection properties.
Every entry has the form (REGEXP PROPERTY VALUE).  The regexp
matches remote file names.  It can be nil.  PROPERTY is a string,
and VALUE the corresponding value.  They are used, if there is no
matching entry for PROPERTY in `tramp-cache-data'.

PROPERTY can also be a string representing a parameter in
`tramp-methods'.  For more details see the Info node `(tramp) Predefined
connection information'."
      :group 'tramp
      :version "24.4"
      :type '(repeat (list (choice :tag "File Name regexp" regexp (const nil))
                           (choice :tag "        Property" string)
                           (choice :tag "           Value" sexp))))

    (define-custom *tramp-persistency-file-name*
      (locate-user-emacs-file "tramp")
      "File which keeps connection history for Tramp connections."
      :group 'tramp
      :type 'file)

    (define tramp-cache-version (make-tramp-file-name ':method "cache"))
    ;; ^ "Virtual connection vector for Tramp version."

    (define tramp-cache-data-changed #f)
    ;; ^ "Whether persistent cache data have been changed."

    (define tramp-cache-undefined 'undef)
    ;; ^ "The symbol marking undefined hash keys and values."

    (define tramp-cache-get-counts (make-hash-table ':test equal?))
    (define tramp-cache-set-counts (make-hash-table ':test equal?))
    ;; ^ Stand-ins for the C's interned `tramp-cache-get/set-count-*' vars.

    ;; Seams to `tramp.scm' (and `tramp-sh.scm').
    (define *tramp-make-tramp-file-name-function*
      (make-parameter
       (lambda (vec . rest)
         "Construct a Tramp file name from VEC (a minimal local stand-in)."
         (let* ((localname (if (pair? rest) (car rest) #f))
                (local (cond ((eq? localname 'noloc) #f)
                             ((string? localname) localname)
                             (else (tramp-file-name-localname vec)))))
           (concat "/" (or (tramp-file-name-method vec) "")
                   ":" (or (tramp-file-name-user vec) "")
                   (if (tramp-file-name-domain vec)
                       (concat "%" (tramp-file-name-domain vec))
                       #f)
                   (if (or (tramp-file-name-host vec) (tramp-file-name-port vec))
                       (concat "@" (or (tramp-file-name-host vec) "")
                               (if (tramp-file-name-port vec)
                                   (concat "#" (tramp-file-name-port vec))
                                   #f))
                       #f)
                   ":" (or local ""))))))

    (define *tramp-file-local-name-function*
      (make-parameter
       (lambda (name)
         "Return the local-name part of the Tramp file NAME (minimal stand-in)."
         (if (or (not (string? name)) (not (string-prefix-p "/" name)))
             name
             (let ((i (string-search ":" name)))
               (if (not i)
                   name
                   (let ((j (string-search ":" name (+ i 1))))
                     (if j (substring name (+ j 1)) name))))))))

    (define *tramp-get-method-parameter-function*
      (make-parameter
       (lambda (vec param . default)
         (if (pair? default) (car default) #f))))

    (define (%nil? object) (or (not object) (null? object)))

    ;;------------------------------------------------------------------
    ;; The hash table for KEY
    ;;------------------------------------------------------------------

    (define (tramp-get-hash-table key)
      "Return the hash table for KEY.
If it doesn't exist yet, it is created and initialized with
matching entries of `tramp-connection-properties'.
If KEY is `tramp-cache-undefined', don't create anything, and return nil."
      ;; `tramp-cache.el:153'.
      (parameterize ((*tramp-verbose* 0))
        (if (eq? key tramp-cache-undefined) #f
            (or (gethash key tramp-cache-data)
                (let ((hash (make-hash-table ':test equal?)))
                  (puthash key hash tramp-cache-data)
                  (when (tramp-file-name-p key)
                    (for-each
                     (lambda (elt)
                       (when (string-match-p
                              (or (nth 0 elt) "")
                              ((*tramp-make-tramp-file-name-function*)
                               key 'noloc))
                         ;; Mark it as taken from `tramp-connection-properties'.
                         (tramp-set-connection-property
                          key (propertize (nth 1 elt) 'tramp-default #t)
                          (nth 2 elt))))
                     (*tramp-connection-properties*)))
                  hash)))))

    (define (tramp-suppress-remote-file-name-inhibit-cache)
      "Weaken `remote-file-name-inhibit-cache'."
      ;; `tramp-cache.el:191'.
      (let ((inhibit (*remote-file-name-inhibit-cache*)))
        (cond
         ((pair? inhibit) inhibit)
         ((number? inhibit) (time-subtract #f inhibit))
         (else (current-time)))))

    ;;------------------------------------------------------------------
    ;; File properties
    ;;------------------------------------------------------------------

    (define (tramp-get-file-property key file property . default-arg)
      "Get the PROPERTY of FILE from the cache context of KEY.
Return DEFAULT if not set."
      ;; `tramp-cache.el:208'.
      (let ((default (if (pair? default-arg) (car default-arg) #f))
            (inhibit (*remote-file-name-inhibit-cache*)))
        (set! key (tramp-file-name-unify key file))
        (if (eq? key tramp-cache-undefined) default
            (let* ((hash (tramp-get-hash-table key))
                   (cached (and (hash-table-p hash) (gethash property hash)))
                   (cached-at
                    (and (pair? cached)
                         (format-time-string "%T" (car cached))))
                   (value default)
                   (cache-used #f))
              (when
                  ;; We take the value only if there is any, and
                  ;; `remote-file-name-inhibit-cache' indicates that it is
                  ;; still valid.  Otherwise, DEFAULT is set.
                  (and (pair? cached)
                       (or (%nil? inhibit)
                           (and (exact-integer? inhibit)
                                (time-less-p
                                 #f
                                 (time-add (car cached) inhibit)))
                           (and (pair? inhibit)
                                (time-less-p inhibit (car cached)))))
                (set! value (cdr cached))
                (set! cache-used #t))
              (tramp-message
               key 8 "%s %s %s; inhibit: %s; cache used: %s; cached at: %s"
               (tramp-file-name-localname key)
               property value inhibit cache-used cached-at)
              ;; For analysis purposes, count the number of getting this
              ;; file attribute.
              (when (>= (*tramp-verbose*) 10)
                (let* ((val (or (gethash property tramp-cache-get-counts) 0)))
                  (puthash property (+ 1 val) tramp-cache-get-counts)))
              value))))

    (define (tramp-set-file-property key file property value)
      "Set the PROPERTY of FILE to VALUE, in the cache context of KEY.
Return VALUE."
      ;; `tramp-cache.el:247'.
      (set! key (tramp-file-name-unify key file))
      (if (eq? key tramp-cache-undefined) value
          (let ((hash (tramp-get-hash-table key)))
            ;; We put the timestamp there.
            (puthash property (cons (current-time) value) hash)
            (tramp-message
             key 8 "%s %s %s" (tramp-file-name-localname key) property value)
            ;; For analysis purposes, count the number of setting this
            ;; file attribute.
            (when (>= (*tramp-verbose*) 10)
              (let* ((val (or (gethash property tramp-cache-set-counts) 0)))
                (puthash property (+ 1 val) tramp-cache-set-counts)))
            value)))

    (define tramp-cache-unload-hook (make-parameter '()))
    (register-hook! 'tramp-cache-unload-hook
                    (lambda (symbol) (tramp-cache-unload-hook))
                    (lambda (symbol value) (tramp-cache-unload-hook value))
                    tramp-cache-unload-hook)

    (add-hook tramp-cache-unload-hook
              (lambda ()
                ;; Emacs `apropos-internal`s and `unintern`s the
                ;; `tramp-cache-get/set-count-*' symbols.
                (hash-clear! tramp-cache-get-counts)
                (hash-clear! tramp-cache-set-counts)))

    (define (tramp-file-property-p key file property)
      "Check whether PROPERTY of FILE is defined in the cache context of KEY."
      ;; `tramp-cache.el:279'.
      (and
       (not (eq? key tramp-cache-undefined))
       (not (eq? (tramp-get-file-property key file property tramp-cache-undefined)
                 tramp-cache-undefined))))

    (define (tramp-flush-file-property key file property)
      "Remove PROPERTY of FILE in the cache context of KEY."
      ;; `tramp-cache.el:288'.
      (set! key (tramp-file-name-unify key file))
      (unless (eq? key tramp-cache-undefined)
        (remhash property (tramp-get-hash-table key))
        (tramp-message key 8 "%s %s" (tramp-file-name-localname key) property)
        (when (>= (*tramp-verbose*) 10)
          (remhash property tramp-cache-set-counts))))

    (define (tramp-flush-file-upper-properties key file)
      "Remove some properties of FILE's upper directory."
      ;; `tramp-cache.el:298'.
      (let ((upper (and (file-name-absolute-p file)
                        (file-name-directory file))))
        (when upper
          (let ((file (directory-file-name upper)))
            (set! key (tramp-file-name-unify key file))
            (unless (eq? key tramp-cache-undefined)
              (for-each
               (lambda (property)
                 (when (string-match-p
                        "\\`\\(?:directory-\\|file-\\(?:\\(?:entrie\\|name-all-completion\\)s\\)\\)"
                        property)
                   (tramp-flush-file-property key file property)))
               (hash-table-keys (tramp-get-hash-table key))))))))

    (define (tramp-flush-file-properties key file)
      "Remove all properties of FILE in the cache context of KEY."
      ;; `tramp-cache.el:315'.
      (let ((truename (tramp-get-file-property key file "file-truename")))
        (set! key (tramp-file-name-unify key file))
        (unless (eq? key tramp-cache-undefined)
          (tramp-message key 8 "%s" (tramp-file-name-localname key))
          (remhash key tramp-cache-data)
          ;; Remove file properties of symlinks.
          (when (and (string? truename)
                     (not (string-equal file (directory-file-name truename))))
            (tramp-flush-file-properties key truename))
          ;; Remove selected properties of upper directory.
          (tramp-flush-file-upper-properties key file))))

    (define (tramp-flush-directory-properties key directory)
      "Remove all properties of DIRECTORY in the cache context of KEY.
Remove also properties of all files in subdirectories."
      ;; `tramp-cache.el:333'.
      (let* ((directory (directory-file-name (file-name-unquote directory)))
             (truename (tramp-get-file-property key directory "file-truename")))
        (tramp-message key 8 "%s" directory)
        (for-each
         (lambda (k)
           (when (and (tramp-file-name-p k)
                      (string? (tramp-file-name-localname k))
                      (string-search directory (tramp-file-name-localname k)))
             (remhash k tramp-cache-data)))
         (hash-table-keys tramp-cache-data))
        ;; Remove file properties of symlinks.
        (when (and (string? truename)
                   (not (string-equal directory (directory-file-name truename))))
          (tramp-flush-directory-properties key truename))
        ;; Remove selected properties of upper directory.
        (tramp-flush-file-upper-properties key directory)))

    (define (tramp-flush-file-function)
      "Flush all Tramp cache properties from `buffer-file-name'.
This is suppressed for temporary buffers."
      ;; `tramp-cache.el:357'.
      (let ((bn (buffer-name)))
        (unless (or (not bn)
                    (null? bn)
                    (string-match-p "\\`[*[:blank:]]" bn))
          (save-match-data
            (let ((bfn (let ((name (buffer-file-name)))
                         (if (string? name) name (default-directory)))))
              (parameterize ((*tramp-verbose* 0))
                (when ((*tramp-tramp-file-p-function*) bfn)
                  (tramp-flush-file-properties
                   ((*tramp-dissect-file-name-function*) bfn)
                   ((*tramp-file-local-name-function*) bfn)))))))))

    (add-hook *before-revert-hook* tramp-flush-file-function)
    (if (hook-name-bound? 'eshell-pre-command-hook)
        (add-hook 'eshell-pre-command-hook tramp-flush-file-function))
    (add-hook *kill-buffer-hook* tramp-flush-file-function)
    (add-hook tramp-cache-unload-hook
              (lambda ()
                (remove-hook *before-revert-hook* tramp-flush-file-function)
                (if (hook-name-bound? 'eshell-pre-command-hook)
                    (remove-hook 'eshell-pre-command-hook
                                 tramp-flush-file-function))
                (remove-hook *kill-buffer-hook* tramp-flush-file-function)))

    ;;------------------------------------------------------------------
    ;; The file-property macros
    ;;------------------------------------------------------------------

    (define-syntax with-tramp-file-property
      (syntax-rules ()
        ((_ key file property body ...)
         (let ((value (tramp-get-file-property
                       key file property tramp-cache-undefined)))
           (when (eq? value tramp-cache-undefined)
             ;; We cannot pass BODY as parameter to
             ;; `tramp-set-file-property' because it mangles our debug
             ;; messages.
             (set! value (begin body ...))
             (tramp-set-file-property key file property value))
           value))))

    (define-syntax with-tramp-saved-file-property
      (syntax-rules ()
        ((_ key file property body ...)
         (let* ((key (tramp-file-name-unify key file))
                (hash (tramp-get-hash-table key))
                (cached (and (hash-table-p hash) (gethash property hash))))
           (dynamic-wind
             (lambda () #f)
             (lambda () body ...)
             (lambda ()
               ;; Reset PROPERTY.  Recompute hash, it could have been flushed.
               (let ((hash (tramp-get-hash-table key)))
                 (if (pair? cached)
                     (puthash property cached hash)
                     (remhash property hash)))))))))

    (define-syntax with-tramp-saved-file-properties
      (syntax-rules ()
        ((_ key file properties body ...)
         (let* ((key (tramp-file-name-unify key file))
                (hash (tramp-get-hash-table key))
                (values
                 (and (hash-table-p hash)
                      (mapcar
                       (lambda (property) (cons property (gethash property hash)))
                       properties))))
           (dynamic-wind
             (lambda () #f)
             (lambda () body ...)
             (lambda ()
               ;; Reset PROPERTIES.  Recompute hash, it could have been flushed.
               (let ((hash (tramp-get-hash-table key)))
                 (for-each
                  (lambda (value)
                    (if (pair? (cdr value))
                        (puthash (car value) (cdr value) hash)
                        (remhash (car value) hash)))
                  values))))))))

    ;;------------------------------------------------------------------
    ;; Connection properties
    ;;------------------------------------------------------------------

    (define (tramp-get-connection-property key property . default-arg)
      "Get the named PROPERTY for the connection.
KEY identifies the connection, it is either a process or a
`tramp-file-name' structure.  A special case is nil, which is
used to cache connection properties of the local machine.
If KEY is `tramp-cache-undefined', or if the value is not set for
the connection, return DEFAULT."
      ;; `tramp-cache.el:400'.
      (let ((default (if (pair? default-arg) (car default-arg) #f)))
        (set! key (tramp-file-name-unify key))
        (let* ((hash (tramp-get-hash-table key))
               (cached (if (hash-table-p hash)
                           (gethash property hash tramp-cache-undefined)
                           tramp-cache-undefined))
               (value default)
               (cache-used #f))
          (when (and (not (eq? cached tramp-cache-undefined))
                     ;; If the key is an auxiliary process object, check
                     ;; whether the process is still alive.
                     (not (and (processp key) (not (process-live-p key)))))
            (set! value cached)
            (set! cache-used #t))
          (unless (eq? key tramp-cache-version)
            (tramp-message key 7 "%s %s; cache used: %s"
                           property value cache-used))
          value)))

    (define (tramp-set-connection-property key property value)
      "Set the named PROPERTY of a connection to VALUE.
KEY identifies the connection, it is either a process or a
`tramp-file-name' structure.  A special case is nil, which is
used to cache connection properties of the local machine.  If KEY
is `tramp-cache-undefined', nothing is set.
PROPERTY is set persistent when KEY is a `tramp-file-name' structure.
Return VALUE."
      ;; `tramp-cache.el:435'.
      (set! key (tramp-file-name-unify key))
      (let ((hash (tramp-get-hash-table key)))
        (when hash
          (puthash property value hash)))
      (set! tramp-cache-data-changed
            (or tramp-cache-data-changed (tramp-file-name-p key)))
      (unless (eq? key tramp-cache-version)
        (tramp-message key 7 "%s %s" property value))
      value)

    (define (tramp-connection-property-p key property)
      "Check whether named PROPERTY of a connection is defined.
KEY identifies the connection, it is either a process or a
`tramp-file-name' structure.  A special case is nil, which is
used to cache connection properties of the local machine."
      ;; `tramp-cache.el:456'.
      (not (eq? (tramp-get-connection-property key property tramp-cache-undefined)
                tramp-cache-undefined)))

    (define (tramp-flush-connection-property key property)
      "Remove the named PROPERTY of a connection identified by KEY."
      ;; `tramp-cache.el:473'.
      (set! key (tramp-file-name-unify key))
      (let ((hash (tramp-get-hash-table key)))
        (when hash
          (remhash property hash)))
      (set! tramp-cache-data-changed
            (or tramp-cache-data-changed (tramp-file-name-p key)))
      (tramp-message key 7 "%s" property))

    (define (tramp-flush-connection-properties key)
      "Remove all properties identified by KEY."
      ;; `tramp-cache.el:489'.
      (set! key (tramp-file-name-unify key))
      (tramp-message
       key 7 "%s %s" key
       (let ((hash (gethash key tramp-cache-data)))
         (and hash (hash-table-keys hash))))
      (set! tramp-cache-data-changed
            (or tramp-cache-data-changed (tramp-file-name-p key)))
      (remhash key tramp-cache-data))

    (define-syntax with-tramp-connection-property
      (syntax-rules ()
        ((_ key property body ...)
         (let ((value (tramp-get-connection-property
                       key property tramp-cache-undefined)))
           (when (eq? value tramp-cache-undefined)
             ;; We cannot pass BODY as parameter to
             ;; `tramp-set-connection-property' because it mangles our
             ;; debug messages.
             (set! value (begin body ...))
             (tramp-set-connection-property key property value))
           value))))

    (define-syntax with-tramp-saved-connection-property
      (syntax-rules ()
        ((_ key property body ...)
         (let* ((key (tramp-file-name-unify key))
                (hash (tramp-get-hash-table key))
                (cached (and (hash-table-p hash)
                             (gethash property hash tramp-cache-undefined))))
           (tramp-message key 7 "Saved %s %s" property cached)
           (dynamic-wind
             (lambda () #f)
             (lambda () body ...)
             (lambda ()
               ;; Reset PROPERTY.  Recompute hash, it could have been flushed.
               (tramp-message key 7 "Restored %s %s" property cached)
               (let ((hash (tramp-get-hash-table key)))
                 (if (not (eq? cached tramp-cache-undefined))
                     (puthash property cached hash)
                     (remhash property hash)))))))))

    (define-syntax with-tramp-saved-connection-properties
      (syntax-rules ()
        ((_ key properties body ...)
         (let* ((key (tramp-file-name-unify key))
                (hash (tramp-get-hash-table key))
                (values
                 (mapcar
                  (lambda (property)
                    (cons property
                          (gethash property hash tramp-cache-undefined)))
                  properties)))
           ;; Avoid superfluous debug buffers during host name completion.
           (parameterize ((*tramp-verbose*
                           (if (*minibuffer-completing-file-name*)
                               (min 6 (*tramp-verbose*))
                               (*tramp-verbose*))))
             (tramp-message key 7 "Saved %s" values)
             (dynamic-wind
               (lambda () #f)
               (lambda () body ...)
               (lambda ()
                 ;; Reset PROPERTIES.  Recompute hash, it could have been flushed.
                 (tramp-message key 7 "Restored %s" values)
                 (let ((hash (tramp-get-hash-table key)))
                   (for-each
                    (lambda (value)
                      (if (not (eq? (cdr value) tramp-cache-undefined))
                          (puthash (car value) (cdr value) hash)
                          (remhash (car value) hash)))
                    values)))))))))

    ;;------------------------------------------------------------------
    ;; Printing and listing
    ;;------------------------------------------------------------------

    (define (%tramp-cache-clean-key key)
      ;; Remove text properties from a `tramp-file-name' key's slots.
      (for-each
       (lambda (slot)
         (if (not (eq? slot 'cl-tag-slot))
             (let ((value (cl-struct-slot-value 'tramp-file-name slot key)))
               (when (string? value)
                 (setf (cl-struct-slot-value 'tramp-file-name slot key)
                       (substring-no-properties value))))))
       (mapcar car (cdr (cl-struct-slot-info 'tramp-file-name))))
      key)

    (define (tramp-cache-print table)
      "Print hash table TABLE."
      ;; `tramp-cache.el:563'.
      (when (hash-table-p table)
        (let ((result #f))
          (maphash
           (lambda (key value)
             ;; Remove text properties from KEY and VALUE.
             (when (tramp-file-name-p key)
               (set! key (%tramp-cache-clean-key key)))
             (when (string? key)
               (set! key (substring-no-properties key)))
             (when (string? value)
               (set! value (substring-no-properties value)))
             ;; Dump.
             (let ((tmp (format
                         "(%s %s)"
                         (if (processp key)
                             (prin1-to-string (prin1-to-string key))
                             (prin1-to-string key))
                         (if (hash-table-p value)
                             (tramp-cache-print value)
                             (if (bufferp value)
                                 (prin1-to-string (prin1-to-string value))
                                 (prin1-to-string value))))))
               (set! result (if result (concat result " " tmp) tmp))))
           table)
          result)))

    (define (tramp-list-connections)
      "Return all active `tramp-file-name' structs according to `tramp-cache-data'."
      ;; `tramp-cache.el:609'.
      (parameterize ((*tramp-verbose* 0))
        (seq-keep
         (lambda (key)
           (and (tramp-file-name-p key)
                (%nil? (tramp-file-name-localname key))
                (tramp-connection-property-p key " connected")
                key))
         (hash-table-keys tramp-cache-data))))

    ;;------------------------------------------------------------------
    ;; Persistency
    ;;------------------------------------------------------------------

    (define (tramp-dump-connection-properties)
      "Write persistent connection properties into file \
`tramp-persistency-file-name'."
      ;; `tramp-cache.el:621'.
      ;; We shouldn't fail, otherwise Emacs might not be able to be closed.
      (ignore-errors
        (let ((path (*tramp-persistency-file-name*)))
          (when (and (hash-table-p tramp-cache-data)
                     (not (= 0 (hash-table-count tramp-cache-data)))
                     tramp-cache-data-changed
                     (string? path))
            (let ((cache (copy-hash-table tramp-cache-data)))
              ;; Remove `tramp-null-hop'.
              (remhash tramp-null-hop cache)
              ;; If there is the key "login-as", we don't save, because all
              ;; other properties might depend on the login name, and we
              ;; want to give the possibility to use another login name
              ;; later on.
              (maphash
               (lambda (key value)
                 (if (and (tramp-file-name-p key) (hash-table-p value)
                          (%nil? (tramp-file-name-localname key))
                          (not (gethash "login-as" value)))
                     (begin
                       (for-each
                        (lambda (k)
                          ;; Suppress ephemeral properties.
                          (when (or (string-prefix-p " " k)
                                    (get-text-property 0 'tramp-default k))
                            (remhash k value)))
                        (hash-table-keys value))
                       (unless (hash-table-keys value)
                         (remhash key cache)))
                     (remhash key cache)))
               cache)
              ;; Dump it.
              (parameterize ((*print-length* #f) (*print-level* #f))
                (with-temp-file path
                  (insert
                   (format ";; -*- lisp-data -*- <%s %s>\n"
                           (format-time-string "%y/%m/%d %H:%M:%S")
                           path)
                   ";; Tramp connection history.  Don't change this file.\n"
                   ";; Run `M-x tramp-cleanup-all-connections' instead.\n\n"
                   (with-output-to-string
                     (let ((printed (tramp-cache-print cache)))
                       (pp (car (read-from-string
                                 (format "(%s)" (or printed "()")))))))))))))))

    (unless noninteractive
      (add-hook *kill-emacs-hook* tramp-dump-connection-properties))
    (add-hook tramp-cache-unload-hook
              (lambda ()
                (remove-hook *kill-emacs-hook*
                             tramp-dump-connection-properties)))

    (define-custom *tramp-completion-use-cache* #t
      "Whether to use the Tramp cache for completion of user and host names.
Set it to nil if there are invalid entries in the cache, for
example if the host configuration changes often, or if you plug
your laptop to different networks frequently."
      :group 'tramp
      :version "29.1"
      :type 'boolean)

    (define (tramp-parse-connection-properties method)
      "Return a list of (user host) tuples allowed to access for METHOD.
This function is added always in `tramp-get-completion-function'
for all methods.  Resulting data are derived from connection history."
      ;; `tramp-cache.el:701'.
      (seq-uniq
       (seq-keep
        (lambda (key)
          (parameterize ((*tramp-verbose* 0))
            (and (tramp-file-name-p key)
                 (string-equal method (tramp-file-name-method key))
                 (%nil? (tramp-file-name-localname key))
                 ((*tramp-get-method-parameter-function*)
                  key 'tramp-completion-use-cache
                  (*tramp-completion-use-cache*))
                 (list (tramp-file-name-user key)
                       (tramp-file-name-host key)))))
        (hash-table-keys tramp-cache-data))))

    ;; When "emacs -Q" has been called, both variables are nil.  We do not
    ;; load the persistency file then, in order to have a clean test
    ;; environment.
    (define *tramp-cache-read-persistent-data*
      (make-parameter (or (*init-file-user*) #f)))

    (define-record-type <tramp-cache-file-error>
      (make-tramp-cache-file-error) tramp-cache-file-error?)

    ;; Read persistent connection history.
    (when (and (string? (*tramp-persistency-file-name*))
               (= 0 (hash-table-count tramp-cache-data))
               *tramp-cache-read-persistent-data*)
      (guard (err
              (else
               (cond
                ((tramp-cache-file-error? err)
                 ;; Most likely because the file doesn't exist yet, or the
                 ;; Tramp version doesn't match.  No message.
                 (clrhash tramp-cache-data))
                (else
                 ;; File is corrupted.
                 (error
                  "Tramp persistency file `~a' is corrupted: ~a"
                  (*tramp-persistency-file-name*)
                  (error-message-string err))
                 (clrhash tramp-cache-data)))))
        (with-temp-buffer
          (guard (e (else (raise (make-tramp-cache-file-error))))
            (insert-file-contents-literally (*tramp-persistency-file-name*)))
          (let ((list (car (read-from-string (buffer-string)))))
            (parameterize ((*tramp-verbose* 0))
              (let loop ((lst list))
                (when (pair? lst)
                  (let ((element (car lst)))
                    (let ((key (car element))
                          (items (cdr element)))
                      (when (tramp-file-name-p key)
                        (let inner ((rest items))
                          (when (pair? rest)
                            (let* ((item (car rest))
                                   (prop (car item))
                                   (value (cadr item)))
                              ;; We set only values which are not contained in
                              ;; `tramp-connection-properties'.  The cache is
                              ;; initialized properly by side effect.
                              (unless (tramp-connection-property-p key prop)
                                (tramp-set-connection-property key prop value))
                              (inner (cdr rest)))))))
                    (loop (cdr lst)))))
              ;; Check Tramp version.  Clear cache in case of mismatch.
              (unless (string-equal
                       (tramp-get-connection-property
                        tramp-cache-version "tramp-version" "")
                       tramp-version)
                (raise (make-tramp-cache-file-error)))
              (set! tramp-cache-data-changed #f))))))

    ;; Initialize the cache version.
    (tramp-set-connection-property
     tramp-cache-version "tramp-version" tramp-version)

    ;; The `tramp-unload-hook' entry that calls `unload-feature' is not
    ;; carried: this tree has no unload machinery.
    ))
