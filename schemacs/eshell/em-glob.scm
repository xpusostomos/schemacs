(define-library (schemacs eshell em-glob)
  ;; GNU Emacs's `lisp/eshell/em-glob.el' in file order.
  ;;
  ;; Named departures:
  ;;   * Options are starred `define-custom' parameters; hooks keep
  ;;     Emacs's unstarred names.  `eshell-glob-chars-list' and
  ;;     `eshell-glob-translate-alist' keys are Scheme characters.
  ;;   * `eshell-glob-matches' and `message-shown' are parameters
  ;;     (`*eshell-glob-matches*', `*message-shown*') because
  ;;     `eshell-expand-glob' dynamically let-binds them.
  ;;   * `eshell-glob-chars-regexp' is both a defvar and a defsubst in
  ;;     Emacs (Lisp-2); in a Lisp-1 the cache is the private parameter
  ;;     `*eshell-glob-chars-regexp-cache*` and the function has the
  ;;     Emacs name.
  ;;   * `eshell-parse-glob-chars' is a hook function and returns `#f`
  ;;     when the character is not a glob character (Emacs's `when`
  ;;     returns nil there).

  (import
    (scheme base)
    (only (guile) while)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core byte-run) make-obsolete)
    (only (schemacs core rx) rx-to-string)
    (only (schemacs core syntax-macros) when-e unless-e cond-e dolist)
    (only (schemacs data) aref)
    (only (schemacs fns)
          concat %length %substring string< sort string-search
          rassq substring-no-properties nreverse)
    (only (schemacs subr)
          with-temp-buffer string-suffix-p string-trim-right
          ignore-errors string-prefix-p add-hook)
    (only (schemacs editfns)
          point point-min point-max goto-char char-after
          delete-region buffer-string propertize insert)
    (only (schemacs character) char-to-string)
    (only (schemacs cmds) forward-char)
    (only (schemacs search) string-match match-beginning match-end
          re-search-forward regexp-quote)
    (only (schemacs textprop)
          get-text-property put-text-property remove-text-properties
          text-property-any text-property-not-all)
    (only (schemacs buffer)
          current-buffer buffer-local-value set-buffer-local-value!
          *case-fold-search*)
    (only (schemacs fileio)
          directory-file-name file-name-absolute-p file-symlink-p file-name-as-directory)
    (only (schemacs diredc) file-name-all-completions)
    (only (schemacs editfns) message)
    (only (schemacs eshell esh-util)
          eshell-under-windows-p eshell-split-filename)
    (only (schemacs eshell esh-arg)
          eshell-special-chars-outside-quoting
          set!eshell-special-chars-outside-quoting
          *eshell-current-modifiers* eshell-parse-argument-hook
          eshell-splice-args)
    (only (schemacs eshell esh-cmd) eshell-pre-rewrite-command-hook))

  (export
   eshell-glob-load-hook *eshell-glob-splice-results*
   *eshell-glob-include-dot-files* *eshell-glob-include-dot-dot*
   *eshell-glob-case-insensitive* *eshell-glob-show-progress*
   *eshell-error-if-no-glob* *eshell-glob-chars-list*
   *eshell-glob-translate-alist* eshell-glob-initialize
   eshell-no-command-globbing eshell-add-glob-modifier
   eshell-parse-glob-chars *eshell-glob-chars-regexp-cache*
   eshell-glob-chars-regexp eshell-parse-glob-string
   *eshell-glob-matches* *message-shown*
   eshell-glob-recursive-alist eshell--glob-char-p
   eshell--contains-glob-char-p eshell--all-glob-chars-p
   eshell-glob-regexp eshell-glob-p eshell-glob-convert-1
   eshell-glob-convert eshell-expand-glob eshell-extended-glob
   eshell--glob-anything eshell-glob-entries)

  (begin
    (define (%nil? x) (or (not x) (null? x)))

    (defgroup eshell-glob ()
      "This module provides extended globbing syntax, similar what is used
by zsh for filename generation."
      :tag "Extended filename globbing"
      :group 'eshell-module)

    (define-custom eshell-glob-load-hook '()
      "A list of functions to run when `eshell-glob' is loaded."
      :version "24.1" :type 'hook :group 'eshell-glob)

    (define-custom *eshell-glob-splice-results* #f
      "If non-nil, the results of glob patterns will be spliced in-place.
When splicing, the resulting command is as though the user typed
each result individually.  Otherwise, the glob results a single
argument as a list."
      :version "30.1" :type 'boolean :group 'eshell-glob)

    (define-custom *eshell-glob-include-dot-files* #f
      "If non-nil, glob patterns will match files beginning with a dot."
      :type 'boolean :group 'eshell-glob)

    (define-custom *eshell-glob-include-dot-dot* #t
      "If non-nil, glob patterns that match dots will match . and .."
      :type 'boolean :group 'eshell-glob)

    (define-custom *eshell-glob-case-insensitive*
      (not (not (eshell-under-windows-p)))
      "If non-nil, glob pattern matching will ignore case."
      :type 'boolean :group 'eshell-glob)

    (define-custom *eshell-glob-show-progress* #f
      "If non-nil, display progress messages during a recursive glob.
This option slows down recursive glob processing by quite a bit."
      :type 'boolean :group 'eshell-glob)

    (define-custom *eshell-error-if-no-glob* #f
      "If non-nil, it is an error for a glob pattern not to match.
This mimics the behavior of zsh if non-nil, but bash if nil."
      :type 'boolean :group 'eshell-glob)

    (define-custom *eshell-glob-chars-list*
      '(#\] #\[ #\* #\? #\~ #\( #\) #\| #\# #\^)
      "List of additional characters used in extended globbing."
      :type '(repeat character) :group 'eshell-glob)

    (define-custom *eshell-glob-translate-alist*
      (list
       (cons #\] "]") (cons #\[ "[") (cons #\^ "^") (cons #\? ".")
       (cons #\* ".*") (cons #\~ "~") (cons #\( "\\(")
       (cons #\) "\\)") (cons #\| "\\|")
       (cons #\# (lambda (str pos)
                   (if (and (< (+ 1 pos) (%length str))
                            (memv (integer->char (aref str (+ 1 pos)))
                                  (list #\* #\# #\+ #\?)))
                       (cons (if (char=? (integer->char (aref str (+ 1 pos))) #\?)
                                 "?"
                                 (if (char=? (integer->char (aref str (+ 1 pos))) #\*)
                                     "*" "+"))
                             (+ pos 2))
                       (cons "*" (+ 1 pos))))))
      "An alist for translation of extended globbing characters."
      :type '(alist :key-type character
                    :value-type (choice string function))
      :group 'eshell-glob)

    (define (eshell-glob-initialize)
      "Initialize the extended globbing code."
      ;; it's important that `eshell-glob-chars-list' come first
      (set!eshell-special-chars-outside-quoting
       (append (*eshell-glob-chars-list*)
               (eshell-special-chars-outside-quoting)))
      (add-hook eshell-parse-argument-hook eshell-parse-glob-chars 90 #t)
      (add-hook eshell-pre-rewrite-command-hook
                eshell-no-command-globbing #f #t))

    (define (eshell-no-command-globbing terms)
      "Don't glob the command argument.  Reflect this by modifying TERMS."
      (let ((term (car terms)))
        (cond
          ((and (pair? term)
                (eq? (car term) 'eshell-expand-glob))
           (set-car! terms (cadr term)))
          ((and (pair? term)
                (eq? (car term) 'eshell-splice-args)
                (pair? (cdr term))
                (pair? (cadr term))
                (eq? (car (cadr term)) 'eshell-expand-glob))
           (set-car! terms (cadr (cadr term)))))
        #f))

    (define (eshell-add-glob-modifier)
      "Add `eshell-expand-glob' to the argument modifier list."
      (when (*eshell-glob-splice-results*)
        (add-hook *eshell-current-modifiers* eshell-splice-args 99))
      (add-hook *eshell-current-modifiers* eshell-expand-glob))

    (define (eshell-parse-glob-chars)
      "Parse a globbing character."
      (if (and (char? (char-after))
               (memv (char-after) (*eshell-glob-chars-list*)))
          (begin
            (eshell-add-glob-modifier)
            (let ((c (propertize (char-to-string (char-after))
                                 'eshell-glob-char #t)))
              (forward-char)
              c))
          #f))

    (define *eshell-glob-chars-regexp-cache* (make-parameter #f))

    (define (eshell-glob-chars-regexp)
      "Return the lazily-created value for `eshell-glob-chars-regexp'."
      (let ((buf (current-buffer)))
        (or (and buf
                 (buffer-local-value buf 'eshell-glob-chars-regexp #f))
            (let ((regexp
                   (rx-to-string
                    `(+ (any ,@(map char->integer (*eshell-glob-chars-list*))))
                    #t)))
              (when buf
                (set-buffer-local-value! buf 'eshell-glob-chars-regexp regexp))
              regexp))))

    (define (eshell-parse-glob-string glob)
      "Add text properties to glob characters in GLOB and return the result."
      (let ((regexp
             (rx-to-string
              `(or (seq (group-n 1 "\\") anychar)
                   (group-n 2 (regexp ,(eshell-glob-chars-regexp))))
              #t)))
        (with-temp-buffer
          (insert glob)
          (goto-char (point-min))
          (while (re-search-forward regexp #f #t)
            (cond
             ((match-beginning 1)
              (delete-region (match-beginning 1) (match-end 1)))
             ((match-beginning 2)
              (put-text-property (match-beginning 2) (match-end 2)
                                 'eshell-glob-char #t))))
          (buffer-string))))

    (define *eshell-glob-matches* (make-parameter #f))
    (define *message-shown* (make-parameter #f))
    (set! *eshell-glob-matches* *eshell-glob-matches*)
    (set! *message-shown* *message-shown*)

    (define eshell-glob-recursive-alist
      '(("**/" . recurse) ("***/" . recurse-symlink)))

    (define (eshell--glob-char-p string index)
      (get-text-property index 'eshell-glob-char string))

    (define (eshell--contains-glob-char-p string)
      (text-property-any 0 (%length string) 'eshell-glob-char #t string))

    (define (eshell--all-glob-chars-p string)
      (and (> (%length string) 0)
           (not (text-property-not-all
                 0 (%length string) 'eshell-glob-char #t string))))

    (define (eshell-glob-regexp pattern)
      "Convert glob-pattern PATTERN to a regular expression."
      (let ((matched-in-pattern 0) (regexp ""))
        (while (string-match (eshell-glob-chars-regexp)
                             pattern matched-in-pattern)
          (let* ((op-begin (match-beginning 0))
                 (op-char (integer->char (aref pattern op-begin))))
            (set! regexp
                  (concat regexp
                          (regexp-quote
                           (%substring pattern matched-in-pattern op-begin))))
            (if (not (eshell--glob-char-p pattern op-begin))
                (begin
                  (set! regexp (concat regexp (regexp-quote (char-to-string op-char))))
                  (set! matched-in-pattern (+ 1 op-begin)))
                (let ((xlat (assq op-char (*eshell-glob-translate-alist*))))
                  (if (not xlat)
                      (error "Unrecognized globbing character `%c'" op-char)
                      (if (string? (cdr xlat))
                          (begin
                            (set! regexp (concat regexp (cdr xlat)))
                            (set! matched-in-pattern (+ 1 op-begin)))
                          (let ((result ((cdr xlat) pattern op-begin)))
                            (set! regexp (concat regexp (car result)))
                            (set! matched-in-pattern (cdr result)))))))))
        (concat "\\`" regexp
                (regexp-quote (%substring pattern matched-in-pattern))
                "\\'")))

    (define (eshell-glob-p pattern)
      "Return non-nil if PATTERN has any special glob characters."
      (let ((start (if (string-prefix-p "~" pattern) 1 0)))
        (string-match (eshell-glob-chars-regexp) pattern start)))
    (make-obsolete 'eshell-glob-p #f "31.1")

    (define (eshell-glob-convert-1 glob . rest)
      "Convert a GLOB matching a single element of a file name to regexps."
      (let* ((last (if (pair? rest) (car rest) #f))
             (len (%length glob))
             (index 1)
             (incl glob)
             (excl #f))
        (let ((last-idx (- (%length incl) 1)))
          (when (char=? (string-ref incl last-idx) #\/)
            (set! incl (%substring incl 0 last-idx))))
        (let loop ()
          (let ((found (and (eq? incl glob)
                            (string-search "~" glob index))))
            (when found
              (set! index found)
              (if (or (not (eshell--glob-char-p glob index))
                      (= (+ index 1) len))
                  (begin (set! index (+ index 1)) (loop))
                  (begin
                    (set! incl (%substring glob 0 index))
                    (set! excl (%substring glob (+ index 1))))))))
        (set! incl (eshell-glob-regexp incl))
        (set! excl (and excl (eshell-glob-regexp excl)))
        (if (or (*eshell-glob-include-dot-files*)
                (char=? (string-ref glob 0) #\.))
            (unless (or (*eshell-glob-include-dot-dot*) (not last))
              (set! excl (if excl
                             (concat "\\(\\`\\.\\.?\\'\\|" excl "\\)")
                             "\\`\\.\\.?\\'")))
            (set! excl (if excl
                           (concat "\\(\\`\\.\\|" excl "\\)")
                           "\\`\\.")))
        (cons incl excl)))

    (define (eshell-glob-convert glob)
      "Convert an Eshell glob-pattern GLOB to regexps."
      (let ((globs (eshell-split-filename glob))
            (isdir (string-suffix-p "/" glob))
            (start-dir #f)
            (result '())
            (last-saw-recursion #f))
        (if (and (pair? (cdr globs))
                 (file-name-absolute-p (car globs)))
            (begin
              (set! start-dir (car globs))
              (set! globs (cdr globs)))
            (set! start-dir (file-name-as-directory ".")))
        (while (pair? globs)
          (let ((component (car globs)))
            (when (eqv? (aref component 0) (char->integer #\~))
              (remove-text-properties 0 1 '(eshell-glob-char) component))
            (let ((recurse-cell (assoc component eshell-glob-recursive-alist)))
             (let ((recurse (and recurse-cell (cdr recurse-cell))))
              (if (and recurse
                       (eshell--all-glob-chars-p (string-trim-right component "/")))
                  (if last-saw-recursion
                      (set-car! result recurse)
                      (begin
                        (set! result (cons recurse result))
                        (set! last-saw-recursion #t)))
                  (begin
                    (if (or (pair? result)
                            (eshell--contains-glob-char-p component))
                        (set! result
                              (cons (eshell-glob-convert-1
                                     component (null? (cdr globs)))
                                    result))
                        (set! start-dir (concat start-dir component)))
                    (set! last-saw-recursion #f)))))
            (set! globs (cdr globs))))
        (list start-dir (nreverse result) isdir)))

    (define (eshell-expand-glob glob)
      "Return a list of files matched by GLOB."
      (let ((globs (eshell-glob-convert glob)))
        (parameterize ((*eshell-glob-matches* #f) (*message-shown* #f))
          (dynamic-wind
            (lambda () #f)
            (lambda ()
              (when (pair? (cadr globs))
                (apply eshell-glob-entries globs)))
            (lambda ()
              (when (*message-shown*) (message #f))))
          (cond
           ((*eshell-glob-matches*)
            (sort (*eshell-glob-matches*) string<))
           ((and (*eshell-error-if-no-glob*) (pair? (cadr globs)))
            (error "No matches found: ~a" glob))
           (else
            (let ((result (substring-no-properties glob)))
              (if (*eshell-glob-splice-results*) (list result) result)))))))

    (define (eshell-extended-glob glob)
      "Return a list of files matched by GLOB."
      (eshell-expand-glob (eshell-parse-glob-string glob)))

    (define eshell--glob-anything (eshell-parse-glob-string "*"))

    (define (eshell-glob-entries path globs only-dirs)
      "Match the entries in PATH against GLOBS."
      (let* ((entries (ignore-errors
                        (file-name-all-completions "" path)))
             (glob #f) (glob-remainder #f) (recurse-p #f))
        (parameterize ((*case-fold-search* (*eshell-glob-case-insensitive*)))
          (if (rassq (car globs) eshell-glob-recursive-alist)
              (begin
                (set! recurse-p (car globs))
                (set! glob (or (and (pair? (cdr globs)) (cadr globs))
                               (eshell-glob-convert-1
                                eshell--glob-anything #t)))
                (set! glob-remainder (if (pair? (cdr globs)) (cddr globs) '())))
              (begin
                (set! glob (car globs))
                (set! glob-remainder (cdr globs))))
          (when (and recurse-p (*eshell-glob-show-progress*))
            (message "Building file list...%d so far: %s"
                     (if (*eshell-glob-matches*)
                         (%length (*eshell-glob-matches*))
                         0)
                     path)
            (*message-shown* #t))
          (when (equal? path "./") (set! path ""))
          (let ((incl (car glob))
                (excl (cdr glob))
                (dirs '())
                (rdirs '()))
            (dolist (name entries)
              (let* ((len (%length name))
                     (isdir (char=? (string-ref name (- len 1)) #\/))
                     (pathname #f))
                (when (let ((fname (directory-file-name name)))
                        (and (not (and excl (string-match excl fname)))
                             (string-match incl fname)))
                  (if (pair? glob-remainder)
                      (when isdir
                        (set! dirs (cons (concat path name) dirs)))
                      (when (or (not only-dirs)
                                (and isdir
                                     (not (and (eq? recurse-p 'recurse)
                                               (file-symlink-p
                                                (directory-file-name
                                                 (concat path name)))))))
                        (*eshell-glob-matches*
                         (cons (concat path name) (or (*eshell-glob-matches*) '()))))))
                (when (and recurse-p isdir
                           (not (member name '("./" "../")))
                           (begin
                             (set! pathname (concat path name))
                             pathname)
                           (not (and (eq? recurse-p 'recurse)
                                     (file-symlink-p
                                      (directory-file-name pathname)))))
                  (set! rdirs (cons pathname rdirs)))))
            (dolist (dir (nreverse dirs))
              (eshell-glob-entries dir glob-remainder only-dirs))
            (dolist (rdir (nreverse rdirs))
              (eshell-glob-entries rdir globs only-dirs))))))

    ))
