(define-library (schemacs pcomplete)
  ;; GNU Emacs's `lisp/pcomplete.el', the programmable completion engine
  ;; `shell.el' is built on. Ported in Emacs's order.
  ;;
  ;; Representation notes, all the tree's usual ones:
  ;;   * a `defcustom' is a parameter with a starred name, read by
  ;;     calling; the ones a mode `setq-local's are a parameter plus a
  ;;     buffer-local accessor pair (the starred name is the default);
  ;;   * Emacs's nil is `#f' or `'()' as the context requires;
  ;;   * `catch'/`throw' are Guile's `(catch 'tag thunk handler)', the
  ;;     handler taking the key and the thrown value;
  ;;   * there is no function obarray: `pcomplete/...' completion
  ;;     functions are found through `*pcomplete-functions*', a registry
  ;;     (`register-pcomplete-function!'), not `intern-soft'/`fboundp'.
  ;;
  ;; Named gaps:
  ;;   * `pcomplete-from-help''s `with-memoization' is written out as
  ;;     `gethash'/`puthash' (the file's only use of it);
  ;;   * the native cycling UI (`pcomplete', `pcomplete-expand', ...)
  ;;     needs the completions buffer's key loop; it is carried over the
  ;;     tree's completion display where the primitives exist.

  (import
    (scheme base)
    (scheme char)
    (only (guile) string-index while catch throw current-module
          hashq-set! hashq-ref caddr cadddr cdddr)
    (only (schemacs buffer)
          current-buffer *case-fold-search* hook-value
          buffer-local-value set-buffer-local-value! call-with-buffer-local
          local-variable-p buffer-live-p get-buffer bury-buffer major-mode)
    (scheme eval)
    (only (schemacs editfns)
          buffer-substring buffer-substring-no-properties
          point point-min point-max goto-char save-excursion eobp bobp
          insert delete-region char-after char-before
          format insert-and-inherit message point-marker
          line-beginning-position line-end-position eolp
          narrow-to-region widen)
    (only (schemacs search)
          string-match match-string match-beginning match-end
          re-search-forward regexp-quote looking-at)
    (only (schemacs subr)
          string-prefix-p string-suffix-p string-equal-ignore-case
          string-trim split-string apply-partially last butlast delq
          run-hooks add-hook remove-hook with-temp-buffer)
    (only (schemacs fns)
          concat nconc nth nthcdr plist-get mapconcat
          string-search sort make-hash-table gethash puthash take
          string-lessp string-equal copy-sequence)
    (only (schemacs core subr-x) string-clean-whitespace)
    (only (schemacs simple) string-empty-p)
    (only (schemacs diredc) file-attributes file-attribute-modification-time
          *completion-ignored-extensions*)
    (only (schemacs data)
          string-to-number stringp)
    (only (schemacs files)
          file-exists-p file-truename expand-file-name
          insert-file-contents)
    (only (schemacs fileio)
          file-name-nondirectory file-name-directory file-executable-p
          file-directory-p directory-file-name substitute-in-file-name
          )
    (only (schemacs minibuf) try-completion all-completions test-completion
          *completion-ignore-case*)
    (only (schemacs minibuffer)
          complete-with-action completion-boundaries
          completion-table-subvert completion-table-with-quoting
          completion-table-with-predicate completion-table-case-fold
          completion-in-region minibuffer-message
          completion-file-name-table display-completion-list)
    (only (schemacs comint)
          comint-bol comint-completion-file-name-table
          comint-dynamic-complete-functions set!comint-dynamic-complete-functions
          comint--unquote-argument comint--requote-argument
          comint-quote-filename comint-file-name-quote-list)
    (only (schemacs simple) fundamental-mode *last-command* *this-command*)
    (only (schemacs command) define-command call-interactively)
    (only (schemacs cmds) delete-char forward-char)
    (only (schemacs syntax) skip-chars-forward skip-chars-backward)
    (only (schemacs textprop) get-text-property put-text-property)
    (only (schemacs help) with-output-to-temp-buffer)
    
    (only (schemacs core seq) seq-uniq seq-some)
    (only (schemacs lread) read-from-string)
    (only (schemacs callproc) call-process shell-file-name
          shell-command-switch)
    (only (schemacs env) getenv)
    (only (schemacs timefns) current-time time-less-p)
    (only (schemacs core timer) run-with-timer cancel-timer)
    (only (schemacs window) display-buffer get-buffer-window
          set-window-configuration current-window-configuration)
    (only (schemacs xdisp) pos-visible-in-window-p)
    (only (schemacs frame) window-live-p selected-window window-minibuffer-p)
    (only (schemacs core cl-macs) cl-assert)
    (only (schemacs custom) define-custom))

  (export
   *pcomplete-file-ignore* *pcomplete-dir-ignore*
   pcomplete-file-ignore set!pcomplete-file-ignore
   pcomplete-dir-ignore set!pcomplete-dir-ignore
   pcomplete-remote-file-ignore set!pcomplete-remote-file-ignore
   pcomplete-autolist set!pcomplete-autolist
   *pcomplete-suffix-list* pcomplete-recexact set!pcomplete-recexact
   pcomplete-man-function set!pcomplete-man-function
   pcomplete-compare-entry-function set!pcomplete-compare-entry-function
   pcomplete-expand-before-complete set!pcomplete-expand-before-complete
   pcomplete-cycle-completions set!pcomplete-cycle-completions
   pcomplete-cycle-cutoff-length set!pcomplete-cycle-cutoff-length
   pcomplete-restore-window-delay set!pcomplete-restore-window-delay
   pcomplete-use-paring set!pcomplete-use-paring
   pcomplete-command-name-function set!pcomplete-command-name-function
      *pcomplete-man-function* *pcomplete-compare-entry-function*
   pcomplete-help
   *pcomplete-expand-before-complete* *pcomplete-allow-modifications*
   pcomplete-parse-arguments-function
   set!pcomplete-parse-arguments-function *pcomplete-cycle-completions*
   *pcomplete-cycle-cutoff-length* *pcomplete-restore-window-delay*
   *pcomplete-try-first-hook* pcomplete-executables pcomplete-here
   pcomplete-command-completion-function set!pcomplete-command-completion-function
   *pcomplete-command-name-function* pcomplete-command-name-function
   set!pcomplete-command-name-function pcomplete-default-completion-function
   set!pcomplete-default-completion-function *pcomplete-use-paring*
   pcomplete-termination-string set!pcomplete-termination-string
   *pcomplete-hosts-file* pcomplete-current-completions
   pcomplete-last-completion-length pcomplete-last-completion-stub
   pcomplete-last-completion-raw set!pcomplete-last-completion-raw
   pcomplete-last-window-config
   pcomplete-window-restore-timer pcomplete-default-exit-function
   *pcomplete-exit-function* *pcomplete-unquote-argument-function*
   pcomplete-unquote-argument *pcomplete-requote-argument-function*
   *pcomplete-args* *pcomplete-begins* *pcomplete-last*
   *pcomplete-index* *pcomplete-stub* *pcomplete-seen*
   *pcomplete-norm-func* *pcomplete-show-help* *pcomplete-show-list*
   *pcomplete-expand-only-p*
   pcomplete--common-suffix pcomplete-completions-at-point pcomplete-std-complete pcomplete
   pcomplete-reverse pcomplete-expand-and-complete pcomplete-continue
   pcomplete-expand pcomplete-help pcomplete-list pcomplete-actual-arg
   pcomplete-arg pcomplete-begin pcomplete-next-arg pcomplete-command-name
   pcomplete-match pcomplete-match-string pcomplete-test
   pcomplete-parse-buffer-arguments pcomplete-comint-setup
   pcomplete-shell-setup pcomplete-parse-comint-arguments
   pcomplete-parse-arguments pcomplete-dirs-or-entries pcomplete--entries
   pcomplete-entries pcomplete-all-entries pcomplete-dirs
   pcomplete-find-completion-function pcomplete-completions pcomplete-opt
   pcomplete--here pcomplete-here* pcomplete-insert-entry
   pcomplete-do-complete pcomplete-stub pcomplete-uniquify-list
   pcomplete-process-result pcomplete-read-hosts-file pcomplete-read-hosts
   pcomplete-read-host-names pcomplete-long-option-completion-table
   pcomplete-from-help pcomplete-here-using-help register-pcomplete-function!)

  (begin
    (define-custom *pcomplete-file-ignore* #f
      "A regexp of filenames to be disregarded during file completion."
      :type '(choice regexp (const :tag "None" nil)) :group 'pcomplete)
    (define (pcomplete-file-ignore)
      (buffer-local-value (current-buffer) 'pcomplete-file-ignore (*pcomplete-file-ignore*)))
    (define (set!pcomplete-file-ignore v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-file-ignore v))
    (define-custom *pcomplete-dir-ignore* #f
      "A regexp of names to be disregarded during directory completion."
      :type '(choice regexp (const :tag "None" nil)) :group 'pcomplete)
    (define (pcomplete-dir-ignore)
      (buffer-local-value (current-buffer) 'pcomplete-dir-ignore (*pcomplete-dir-ignore*)))
    (define (set!pcomplete-dir-ignore v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-dir-ignore v))
    (define (pcomplete-remote-file-ignore)
      (buffer-local-value (current-buffer) 'pcomplete-remote-file-ignore
                          (*pcomplete-remote-file-ignore*)))
    (define (set!pcomplete-remote-file-ignore v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-remote-file-ignore v))
    (define-custom *pcomplete-remote-file-ignore* #f
      "Whether to ignore remote file names."
      :type 'boolean :group 'pcomplete :version "30.1")
    (define-custom *pcomplete-autolist* #f
      "If non-nil, automatically list possibilities on partial completion."
      :type 'boolean :group 'pcomplete)
    (define (pcomplete-autolist)
      (buffer-local-value (current-buffer) 'pcomplete-autolist (*pcomplete-autolist*)))
    (define (set!pcomplete-autolist v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-autolist v))
    (define-custom *pcomplete-suffix-list* (list #\/ #\:)
      "A list of characters which constitute a proper suffix."
      :type '(repeat character) :group 'pcomplete)
    (define-custom *pcomplete-recexact* #f
      "If non-nil, use shortest completion if characters cannot be added."
      :type 'boolean :group 'pcomplete)
    (define (pcomplete-recexact)
      (buffer-local-value (current-buffer) 'pcomplete-recexact (*pcomplete-recexact*)))
    (define (set!pcomplete-recexact v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-recexact v))
    (define-custom *pcomplete-man-function*
      (lambda (name) (error "the `man' package is not ported"))
      "A function to that will be called to display a manual page."
      :type 'function :group 'pcomplete)
    (define (pcomplete-man-function)
      (buffer-local-value (current-buffer) 'pcomplete-man-function (*pcomplete-man-function*)))
    (define (set!pcomplete-man-function v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-man-function v))
    (define-custom *pcomplete-compare-entry-function* string-lessp
      "This function is used to order file entries for completion."
      :type '(radio (function-item string-lessp)
                    (function-item file-newer-than-file-p)
                    (function :tag "Other")) :group 'pcomplete)
    (define (pcomplete-compare-entry-function)
      (buffer-local-value (current-buffer) 'pcomplete-compare-entry-function (*pcomplete-compare-entry-function*)))
    (define (set!pcomplete-compare-entry-function v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-compare-entry-function v))
    (define-custom *pcomplete-help* #f
      "A string or function (or nil) used for context-sensitive help."
      :type '(choice string sexp (const :tag "Use man page" nil))
      :group 'pcomplete)
    (define-custom *pcomplete-expand-before-complete* #f
      "If non-nil, expand the current argument before completing it."
      :type 'boolean :group 'pcomplete)
    (define (pcomplete-expand-before-complete)
      (buffer-local-value (current-buffer) 'pcomplete-expand-before-complete (*pcomplete-expand-before-complete*)))
    (define (set!pcomplete-expand-before-complete v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-expand-before-complete v))
    (define *pcomplete-allow-modifications* (make-parameter #f))

    (define *pcomplete-parse-arguments-function* (make-parameter #f))
    (define (pcomplete-parse-arguments-function)
      (buffer-local-value (current-buffer) 'pcomplete-parse-arguments-function
                          (*pcomplete-parse-arguments-function*)))
    (define (set!pcomplete-parse-arguments-function v)
      (set-buffer-local-value! (current-buffer)
                               'pcomplete-parse-arguments-function v))

    (define-custom *pcomplete-cycle-completions* #t
      "If non-nil, hitting the TAB key cycles through the completion list."
      :type 'boolean :group 'pcomplete)
    (define (pcomplete-cycle-completions)
      (buffer-local-value (current-buffer) 'pcomplete-cycle-completions (*pcomplete-cycle-completions*)))
    (define (set!pcomplete-cycle-completions v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-cycle-completions v))
    (define-custom *pcomplete-cycle-cutoff-length* 5
      "If the number of completions is greater than this, don't cycle."
      :type '(choice integer (const :tag "Always cycle" nil))
      :group 'pcomplete)
    (define (pcomplete-cycle-cutoff-length)
      (buffer-local-value (current-buffer) 'pcomplete-cycle-cutoff-length (*pcomplete-cycle-cutoff-length*)))
    (define (set!pcomplete-cycle-cutoff-length v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-cycle-cutoff-length v))
    (define-custom *pcomplete-restore-window-delay* 1
      "The number of seconds to wait before restoring completion windows."
      :type '(choice integer (const :tag "Never restore" nil))
      :group 'pcomplete)
    (define (pcomplete-restore-window-delay)
      (buffer-local-value (current-buffer) 'pcomplete-restore-window-delay (*pcomplete-restore-window-delay*)))
    (define (set!pcomplete-restore-window-delay v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-restore-window-delay v))
    (define-custom *pcomplete-try-first-hook* '()
      "A list of functions which are called before completing an argument."
      :type 'hook :group 'pcomplete)

    (define (pcomplete-executables . rest)
      "Complete amongst a list of directories and executables."
      (pcomplete-entries #f file-executable-p))

    (define-syntax pcomplete-here
      (syntax-rules ()
        ((_)
         (pcomplete--here (lambda () #f) #f #f #f))
        ((_ form stub paring form-only)
         (pcomplete--here (lambda () form) stub paring form-only))
        ((_ form stub paring)
         (pcomplete--here (lambda () form) stub paring #f))
        ((_ form stub)
         (pcomplete--here (lambda () form) stub #f #f))
        ((_ form)
         (pcomplete--here (lambda () form) #f #f #f))))

    (define *pcomplete-command-completion-function*
      (make-parameter (lambda () (pcomplete-here (pcomplete-executables)))))
    (define (pcomplete-command-completion-function)
      (buffer-local-value (current-buffer) 'pcomplete-command-completion-function
                          (*pcomplete-command-completion-function*)))
    (define (set!pcomplete-command-completion-function v)
      (set-buffer-local-value! (current-buffer)
                               'pcomplete-command-completion-function v))
    (define-custom *pcomplete-command-name-function* #f
      "Function called for determining the current command name."
      :type 'function :group 'pcomplete)
    (define (pcomplete-command-name-function)
      (buffer-local-value (current-buffer) 'pcomplete-command-name-function (*pcomplete-command-name-function*)))
    (define (set!pcomplete-command-name-function v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-command-name-function v))
    (define *pcomplete-default-completion-function*
      (make-parameter (lambda () (while (pcomplete-here (pcomplete-entries))))))
    (define (pcomplete-default-completion-function)
      (buffer-local-value (current-buffer) 'pcomplete-default-completion-function
                          (*pcomplete-default-completion-function*)))
    (define (set!pcomplete-default-completion-function v)
      (set-buffer-local-value! (current-buffer)
                               'pcomplete-default-completion-function v))
    (define-custom *pcomplete-use-paring* #t
      "If t, pare alternatives that have already been used."
      :type 'boolean :group 'pcomplete)
    (define (pcomplete-use-paring)
      (buffer-local-value (current-buffer) 'pcomplete-use-paring (*pcomplete-use-paring*)))
    (define (set!pcomplete-use-paring v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-use-paring v))
    (define *pcomplete-termination-string* (make-parameter " "))
    (define (pcomplete-termination-string)
      (buffer-local-value (current-buffer) 'pcomplete-termination-string
                          (*pcomplete-termination-string*)))
    (define (set!pcomplete-termination-string v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-termination-string v))
    (define-custom *pcomplete-hosts-file* "/etc/hosts"
      "The name of the /etc/hosts file."
      :type '(choice (const :tag "No hosts file" nil) file)
      :group 'pcomplete)

    ;; Internal variables. The ones Emacs `let'-binds dynamically are
    ;; parameters here, read by calling; the rest are plain.
    (define (pcomplete-current-completions)
      (buffer-local-value (current-buffer) 'pcomplete-current-completions #f))
    (define (set!pcomplete-current-completions v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-current-completions v))
    (define (pcomplete-last-completion-length)
      (buffer-local-value (current-buffer) 'pcomplete-last-completion-length #f))
    (define (set!pcomplete-last-completion-length v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-last-completion-length v))
    (define (pcomplete-last-completion-stub)
      (buffer-local-value (current-buffer) 'pcomplete-last-completion-stub #f))
    (define (set!pcomplete-last-completion-stub v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-last-completion-stub v))
    (define (pcomplete-last-completion-raw)
      (buffer-local-value (current-buffer) 'pcomplete-last-completion-raw #f))
    (define (set!pcomplete-last-completion-raw v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-last-completion-raw v))
    (define (pcomplete-last-window-config)
      (buffer-local-value (current-buffer) 'pcomplete-last-window-config #f))
    (define (set!pcomplete-last-window-config v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-last-window-config v))
    (define (pcomplete-window-restore-timer)
      (buffer-local-value (current-buffer) 'pcomplete-window-restore-timer #f))
    (define (set!pcomplete-window-restore-timer v)
      (set-buffer-local-value! (current-buffer) 'pcomplete-window-restore-timer v))

    (define *pcomplete-show-help* (make-parameter #f))
    (define *pcomplete-show-list* (make-parameter #f))
    (define *pcomplete-expand-only-p* (make-parameter #f))
    (define *pcomplete-args* (make-parameter #f))
    (define *pcomplete-begins* (make-parameter #f))
    (define *pcomplete-last* (make-parameter #f))
    (define *pcomplete-index* (make-parameter #f))
    (define *pcomplete-stub* (make-parameter #f))
    (define *pcomplete-seen* (make-parameter #f))
    (define *pcomplete-norm-func* (make-parameter #f))

    ;; The `pcomplete/...' function registry: Emacs finds these with
    ;; `intern-soft'/`fboundp' over its obarray.
    (define *pcomplete-functions* (make-hash-table))
    (define (register-pcomplete-function! name proc)
      (hashq-set! *pcomplete-functions* name proc))
    (define (pcomplete--find-function-by-name name)
      (hashq-ref *pcomplete-functions* name #f))

    (define *pcomplete-unquote-argument-function*
      (make-parameter comint--unquote-argument))
    (define *pcomplete-requote-argument-function*
      (make-parameter comint--requote-argument))
    (define (pcomplete-unquote-argument s)
      ((*pcomplete-unquote-argument-function*) s))

    (define (pcomplete--common-suffix s1 s2)
      ;; GNU Emacs's `pcomplete--common-suffix' (`pcomplete.el:413').
      ;;--------------------------------------------------------------
      (parameterize ((*case-fold-search* #f))
        (let ((sep (string (integer->char #x10FFFD))))
          (string-match
           (concat "\\(?:.\\|\n\\)*?\\(\\(?:.\\|\n\\)*\\)"
                   sep
                   "\\(?:.\\|\n\\)*\\1\\'")
           (concat s1 sep s2)))
        (- (match-end 1) (match-beginning 1))))

    (define (%pcomplete-completion-ignore-case)
      "The buffer's `completion-ignore-case', else the global value."
      (let ((buf (current-buffer)))
        (if (and buf (local-variable-p 'completion-ignore-case buf))
            (buffer-local-value buf 'completion-ignore-case)
            (*completion-ignore-case*))))

    (define (pcomplete-completions-at-point)
      "Provide standard completion using pcomplete's completion tables."
      (catch 'pcompleted
        (lambda ()
          (call-with-buffer-local 'pcomplete-autolist (pcomplete-autolist)
           (lambda ()
          (parameterize ((*pcomplete-stub* #f)
                         (*pcomplete-allow-modifications*
                          (if (*pcomplete-allow-modifications*) #t #f))
                         (*pcomplete-seen* #f)
                         (*pcomplete-norm-func* #f)
                         (*pcomplete-args* #f)
                         (*pcomplete-last* #f)
                         (*pcomplete-index* #f)
                         (*pcomplete-exit-function* (*pcomplete-exit-function*))
                         (*pcomplete-suffix-list* (*pcomplete-suffix-list*)))
            (let* ((completions (pcomplete-completions))
                   (argbeg (pcomplete-begin))
                   (beg (max (- (point) (string-length (*pcomplete-stub*)))
                             argbeg))
                   (end (point))
                   (buftext #f))
              (while (let ((b (pcomplete-unquote-argument
                               (buffer-substring beg end))))
                       (set! buftext b)
                       (and (> beg argbeg)
                            (> (string-length (*pcomplete-stub*))
                               (string-length buftext))))
                (set! beg (max argbeg
                               (- beg (- (string-length (*pcomplete-stub*))
                                         (string-length buftext))))))
              (while (and (< (string-length buftext)
                             (string-length (*pcomplete-stub*)))
                          (< end (point-max))
                          (begin
                            (set! buftext (pcomplete-unquote-argument
                                           (buffer-substring beg (+ end 1))))
                            (string-prefix-p buftext (*pcomplete-stub*))))
                (set! end (+ end 1)))
              (when completions
                (let* ((table
                        (completion-table-with-quoting
                         (if (string=? (*pcomplete-stub*) buftext)
                             completions
                             (let ((suf-len (pcomplete--common-suffix
                                             (*pcomplete-stub*) buftext)))
                               (completion-table-subvert
                                completions
                                (substring buftext 0
                                           (- (string-length buftext) suf-len))
                                (substring (*pcomplete-stub*) 0
                                           (- (string-length (*pcomplete-stub*))
                                              suf-len)))))
                         (*pcomplete-unquote-argument-function*)
                         (*pcomplete-requote-argument-function*)))
                       (pred
                        (if (and (pcomplete-use-paring) (*pcomplete-seen*))
                            (let ((norm-func (*pcomplete-norm-func*))
                                  (seen (map (lambda (f)
                                               ((*pcomplete-norm-func*)
                                                (directory-file-name f)))
                                             (*pcomplete-seen*))))
                              (lambda (f)
                                (not (member
                                      (norm-func (directory-file-name f))
                                      seen))))
                            #f)))
                  (set! table (completion-table-case-fold table
                                                          (not (%pcomplete-completion-ignore-case))))
                  (list beg end table
                        ':annotation-function
                        (lambda (cand)
                          (when (string? cand)
                            (get-text-property 0 'pcomplete-annotation cand)))
                        ':company-docsig
                        (lambda (cand)
                          (when (string? cand)
                            (get-text-property 0 'pcomplete-help cand)))
                        ':predicate pred
                        ':exit-function (*pcomplete-exit-function*)))))))))
        (lambda (key value) value)))

    (define (pcomplete-std-complete)
      (let ((data (pcomplete-completions-at-point)))
        (completion-in-region (nth 0 data) (nth 1 data) (nth 2 data)
                              (plist-get (nthcdr 3 data) ':predicate))))

    (define (pcomplete-default-exit-function _s status)
      "The default exit function to use in `pcomplete-completions-at-point'."
      (unless (zero? (string-length (pcomplete-termination-string)))
        (when (eq? status 'finished)
          (if (looking-at (regexp-quote (pcomplete-termination-string)))
              (goto-char (match-end 0))
              (insert (pcomplete-termination-string))))))

    (define *pcomplete-exit-function* (make-parameter
                                       pcomplete-default-exit-function))

    (define (pcomplete . rest)
      "Support extensible programmable completion. Obsolete; use
`completion-at-point' and `pcomplete-completions-at-point'."
      (let ((interactively (and (pair? rest) (car rest))))
        (if (and interactively
                 (pcomplete-cycle-completions)
                 (pcomplete-current-completions)
                 (memq (*last-command*)
                       (list pcomplete pcomplete-expand-and-complete
                             pcomplete-reverse)))
            (begin
              (delete-char (- (pcomplete-last-completion-length)))
              (if (eq? (*this-command*) pcomplete-reverse)
                  (begin
                    (set!pcomplete-current-completions
                     (cons (car (last (pcomplete-current-completions)))
                           (pcomplete-current-completions)))
                    (set-cdr! (last (pcomplete-current-completions) 2) '()))
                  (begin
                    (set!pcomplete-current-completions
                     (nconc (pcomplete-current-completions)
                            (list (car (pcomplete-current-completions)))))
                    (set!pcomplete-current-completions
                     (cdr (pcomplete-current-completions)))))
              (pcomplete-insert-entry (pcomplete-last-completion-stub)
                                      (car (pcomplete-current-completions))
                                      #f (pcomplete-last-completion-raw)))
            (begin
              (set!pcomplete-current-completions #f)
              (set!pcomplete-last-completion-raw #f)
              (catch 'pcompleted
                (lambda ()
                  (call-with-buffer-local 'pcomplete-autolist (pcomplete-autolist)
                   (lambda ()
                  (parameterize ((*pcomplete-stub* #f)
                                 (*pcomplete-allow-modifications* #t)
                                 (*pcomplete-seen* #f)
                                 (*pcomplete-norm-func* #f)
                                 (*pcomplete-args* #f)
                                 (*pcomplete-last* #f)
                                 (*pcomplete-index* #f)
                                 (*pcomplete-suffix-list* (*pcomplete-suffix-list*)))
                    (let* ((completions (pcomplete-completions))
                           (result (pcomplete-do-complete (*pcomplete-stub*)
                                                          completions)))
                      (and result
                           (not (eq? (car result) 'listed))
                           (cdr result)
                           (pcomplete-insert-entry (*pcomplete-stub*) (cdr result)
                                                   (memq (car result)
                                                         '(sole shortest))
                                                   (pcomplete-last-completion-raw))))))))
                (lambda (key value) value))))))

    (define-command (pcomplete-reverse)
      "If cycling completion is in use, cycle backwards."
      (interactive '())
      (call-interactively pcomplete))

    (define-command (pcomplete-expand-and-complete)
      "Expand the textual value of the current argument.
This will modify the current buffer."
      (interactive '())
      (parameterize ((*pcomplete-allow-modifications* #t))
        (call-with-buffer-local 'pcomplete-expand-before-complete #t
         (lambda () (pcomplete)))))

    (define-command (pcomplete-continue)
      "Complete without reference to any cycling completions."
      (interactive '())
      (set!pcomplete-current-completions #f)
      (set!pcomplete-last-completion-raw #f)
      (call-interactively pcomplete))

    (define-command (pcomplete-expand)
      "Expand the textual value of the current argument.
This will modify the current buffer."
      (interactive '())
      (parameterize ((*pcomplete-allow-modifications* #t)
                     (*pcomplete-expand-only-p* #t))
        (call-with-buffer-local 'pcomplete-expand-before-complete #t
         (lambda ()
        (pcomplete)
        (when (and (pcomplete-current-completions)
                   (> (length (pcomplete-current-completions)) 0))
          (delete-char (- (pcomplete-last-completion-length)))
          (while (pair? (pcomplete-current-completions))
            (unless (pcomplete-insert-entry
                     "" (car (pcomplete-current-completions)) #t
                     (pcomplete-last-completion-raw))
              (insert-and-inherit (pcomplete-termination-string)))
            (set!pcomplete-current-completions
             (cdr (pcomplete-current-completions)))))))))

    (define-command (pcomplete-help)
      "Display any help information relative to the current argument."
      (interactive '())
      (parameterize ((*pcomplete-show-help* #t))
        (pcomplete)))

    (define-command (pcomplete-list)
      "Show the list of possible completions for the current argument."
      (interactive '())
      (when (and (pcomplete-cycle-completions)
                 (pcomplete-current-completions)
                 (eq? (*last-command*) 'pcomplete-argument))
        (delete-char (- (pcomplete-last-completion-length)))
        (set!pcomplete-current-completions #f)
        (set!pcomplete-last-completion-raw #f))
      (parameterize ((*pcomplete-show-list* #t))
        (pcomplete)))

    (define (pcomplete-actual-arg . rest)
      "Return the actual text representation of the last argument."
      (let ((index (and (pair? rest) (car rest)))
            (offset (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (buffer-substring (pcomplete-begin index offset) (point))))

    (define (pcomplete-arg . rest)
      "Return the textual content of the INDEXth argument."
      (let ((index (and (pair? rest) (car rest)))
            (offset (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (nth (+ (cond ((eq? index 'first) 0)
                      ((eq? index 'last) (*pcomplete-last*))
                      (else (- (*pcomplete-index*) (or index 0))))
                (or offset 0))
             (*pcomplete-args*))))

    (define (pcomplete-begin . rest)
      "Return the beginning position of the INDEXth argument."
      (let ((index (and (pair? rest) (car rest)))
            (offset (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (let ((index (cond ((eq? index 'first) 0)
                           ((eq? index 'last) (*pcomplete-last*))
                           (else (- (*pcomplete-index*) (or index 0))))))
          (if offset (set! index (+ index offset)))
          (nth index (*pcomplete-begins*)))))

    (define (pcomplete-next-arg)
      "Move the various pointers to the next argument."
      (*pcomplete-index* (+ (*pcomplete-index*) 1))
      (*pcomplete-stub* (pcomplete-arg))
      (if (> (*pcomplete-index*) (*pcomplete-last*))
          (begin
            (message "No completions")
            (throw 'pcompleted #f))))

    (define (pcomplete-command-name)
      "Return the command name of the first argument."
      (file-name-nondirectory (pcomplete-arg 'first)))

    (*pcomplete-command-name-function* pcomplete-command-name)

    (define (pcomplete-match regexp . rest)
      "Like `string-match', but on the current completion argument."
      (let ((index (and (pair? rest) (car rest)))
            (offset (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (start (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                        (caddr rest))))
        (let ((arg (pcomplete-arg (or index 1) offset)))
          (if arg
              (string-match regexp arg start)
              (throw 'pcompleted #f)))))

    (define (pcomplete-match-string which . rest)
      "Like `match-string', but on the current completion argument."
      (let ((index (and (pair? rest) (car rest)))
            (offset (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (let ((arg (pcomplete-arg (or index 1) offset)))
          (if arg
              (match-string which arg)
              (throw 'pcompleted #f)))))

    (define (%pcomplete--test pred arg)
      "Perform a programmable completion predicate match."
      (and pred
           (cond ((eq? pred #t) #t)
                 ((procedure? pred) (pred arg))
                 ((string? pred) (string-match (concat "^" pred "$") arg)))
           pred))

    (define (pcomplete-test predicates . rest)
      "Predicates to test the current programmable argument with."
      (let ((index (and (pair? rest) (car rest)))
            (offset (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (let ((arg (pcomplete-arg (or index 1) offset)))
          (if (null? predicates)
              #f
              (if (not (list? predicates))
                  (%pcomplete--test predicates arg)
                  (let loop ((pred predicates) (found #f))
                    (if (or (not (pair? pred)) found)
                        found
                        (loop (cdr pred)
                              (%pcomplete--test (car pred) arg)))))))))

    (define (pcomplete-parse-buffer-arguments)
      "Parse whitespace separated arguments in the current region."
      (let ((begin (point-min))
            (end (point-max))
            (begins '())
            (args '()))
        (save-excursion
          (goto-char begin)
          (while (< (point) end)
            (skip-chars-forward " \t\n")
            (set! begins (cons (point) begins))
            (skip-chars-forward "^ \t\n")
            (set! args (cons (buffer-substring-no-properties
                              (car begins) (point))
                             args)))
          (cons (reverse args) (reverse begins)))))

    (*pcomplete-parse-arguments-function* pcomplete-parse-buffer-arguments)

    (define (pcomplete-comint-setup completef-sym)
      "Setup a comint buffer to use pcomplete."
      (set!pcomplete-parse-arguments-function
       pcomplete-parse-comint-arguments)
      (add-hook (hook-value 'completion-at-point-functions)
                pcomplete-completions-at-point #f #t)
      (let ((funs (buffer-local-value (current-buffer) completef-sym #f)))
        (set-buffer-local-value! (current-buffer) completef-sym
                                 (copy-sequence (or funs '())))
        (let* ((funs (buffer-local-value (current-buffer) completef-sym '()))
               (elem (or (memq 'comint-filename-completion funs)
                         (memq 'shell-filename-completion funs)
                         (memq 'shell-dynamic-complete-filename funs)
                         (memq 'comint-dynamic-complete-filename funs))))
          (if elem
              (set-car! elem pcomplete)
              (set-buffer-local-value!
               (current-buffer) completef-sym
               (cons pcomplete (or funs '())))))))

    (define (pcomplete-shell-setup)
      "Setup `shell-mode' to use pcomplete."
      (pcomplete-comint-setup 'comint-dynamic-complete-functions))

    (define (pcomplete-parse-comint-arguments)
      "Parse whitespace separated arguments in the current region."
      (let ((begin (save-excursion (comint-bol #f) (point)))
            (end (point))
            (begins '())
            (args '()))
        (save-excursion
          (goto-char begin)
          (while (< (point) end)
            (skip-chars-forward " \t\n")
            (set! begins (cons (point) begins))
            (let loop ((again #t))
              (when again
                (skip-chars-forward "^ \t\n\\\\")
                (if (eqv? (char-after) #\\)
                    (begin
                      (forward-char 1)
                      (unless (eolp)
                        (forward-char 1)
                        (loop #t)))
                    #f)))
            (set! args (cons (buffer-substring-no-properties
                              (car begins) (point))
                             args)))
          (cons (reverse args) (reverse begins)))))

    (define (pcomplete-parse-arguments . rest)
      "Parse the command line arguments. Most completions need this info."
      (let* ((expand-p (and (pair? rest) (car rest)))
             (results ((pcomplete-parse-arguments-function))))
        (when results
          (*pcomplete-args* (or (car results) (list "")))
          (*pcomplete-begins* (or (cdr results) (list (point))))
          (*pcomplete-last* (- (length (*pcomplete-args*)) 1))
          (*pcomplete-index* 0)
          (*pcomplete-stub* (pcomplete-arg 'last))
          ;; Emacs binds this `begin'; a Scheme binding of `begin' shadows
          ;; the special form and `(begin ...)` becomes an application.
          (let ((beg (pcomplete-begin 'last)))
            (if (and (list? (*pcomplete-stub*))
                     (not (*pcomplete-expand-only-p*)))
                (if (not (*pcomplete-allow-modifications*))
                    (let ((completions (*pcomplete-stub*)))
                      (*pcomplete-stub* (buffer-substring beg (point)))
                      (throw 'pcomplete-completions completions))
                    (let* ((completions (*pcomplete-stub*))
                           (common-prefix (try-completion "" completions))
                           (len (string-length common-prefix)))
                      (*pcomplete-stub* common-prefix)
                      (set!pcomplete-autolist #t)
                      (when (and beg (> len 0) (not (*pcomplete-show-list*)))
                        (delete-region beg (point))
                        (pcomplete-insert-entry "" (*pcomplete-stub*)))
                      (throw 'pcomplete-completions completions)))
                (begin
                  (when expand-p
                    (if (string? (*pcomplete-stub*))
                        (when beg
                          (delete-region beg (point))
                          (insert-and-inherit (*pcomplete-stub*)))
                        (if (and (list? (*pcomplete-stub*))
                                 (*pcomplete-expand-only-p*))
                            (begin
                              (set!pcomplete-last-completion-length
                               (- (point) beg))
                              (set!pcomplete-current-completions
                               (*pcomplete-stub*)))
                            (error "Cannot expand argument"))))
                  (if (*pcomplete-expand-only-p*)
                      (throw 'pcompleted #t)
                      (*pcomplete-args*))))))))

    (define (pcomplete-dirs-or-entries . rest)
      "Return either directories, or qualified entries."
      (let ((regexp (and (pair? rest) (car rest)))
            (predicate (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (pcomplete-entries
         #f
         (lambda (f)
           (or (file-directory-p f)
               (and (or (not regexp) (string-match regexp f))
                    (or (not predicate) (predicate f))))))))

    (define (pcomplete--entries . rest)
      "Like `pcomplete-entries' but without env-var handling."
      (let* ((regexp (and (pair? rest) (car rest)))
             (predicate (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (ign-pred
              (if (or (pcomplete-file-ignore) (pcomplete-dir-ignore))
                  (let ((file-ignore (pcomplete-file-ignore))
                        (dir-ignore (pcomplete-dir-ignore)))
                    (lambda (file)
                      (not
                       (if (string-suffix-p "/" file)
                           (and dir-ignore (string-match dir-ignore file))
                           (and file-ignore (string-match file-ignore file))))))
                  #f))
             (reg-pred (if regexp (lambda (file) (string-match regexp file)) #f))
             (pred (if (or ign-pred reg-pred)
                       (lambda (f)
                         (and (or (not reg-pred) (reg-pred f))
                              (or (not ign-pred) (ign-pred f))
                              ((or predicate file-exists-p) f)))
                       predicate)))
        (lambda (s p a)
          (if (and (eq? a 'metadata) (pcomplete-compare-entry-function))
              (append (list 'metadata
                            (cons 'cycle-sort-function
                                  (lambda (comps)
                                    (sort comps (pcomplete-compare-entry-function)))))
                      (cdr (completion-file-name-table s p a)))
              (parameterize ((*completion-ignored-extensions* #f)
                             (*completion-ignore-case*
                              (%pcomplete-completion-ignore-case)))
                (completion-table-with-predicate
                 comint-completion-file-name-table pred 'strict s p a))))))

    (define %pcomplete--env-regexp
      "\\(?:\\`\\|[^\\]\\)\\(?:\\\\\\\\\\)*\\(\\$\\(?:{\\([^}]+\\)}\\|\\(?2:[[:alnum:]_]+\\)\\)\\)")

    (define (pcomplete-entries . rest)
      "Complete against a list of directory candidates."
      (let ((regexp (and (pair? rest) (car rest)))
            (predicate (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (let ((table (pcomplete--entries regexp predicate)))
          (lambda (string pred action)
            (let ((strings '())
                  (orig-length (string-length string)))
              (let ((m (string-match %pcomplete--env-regexp string)))
                (while m
                  (set! strings (cons (substring string 0 (match-beginning 1)) strings))
                  (set! strings (cons (getenv (match-string 2 string)) strings))
                  (set! string (substring string (match-end 1)))
                  (set! m (string-match %pcomplete--env-regexp string))))
              (if (not (and (pair? strings)
                            (or (eq? action #t)
                                (and (pair? action)
                                     (eq? (car action) 'boundaries)))))
                  (let ((newstring
                         (mapconcat (lambda (x) x)
                                    (reverse (cons string strings)) "")))
                    (complete-with-action action table newstring pred))
                  (let* ((envpos (apply + (map string-length strings)))
                         (newstring
                          (mapconcat (lambda (x) x)
                                     (reverse (cons string strings)) ""))
                         (bounds (completion-boundaries
                                  newstring table pred
                                  (or (and (pair? action) (cdr action)) ""))))
                    (if (>= (car bounds) envpos)
                        (if (eq? action #t)
                            (complete-with-action action table newstring pred)
                            (cons 'boundaries
                                  (cons (+ (car bounds)
                                           (- orig-length
                                              (string-length newstring)))
                                        (cdr bounds))))
                        (if (eq? action #t)
                            (let ((comps (complete-with-action
                                          action table newstring pred))
                                  (len (- envpos (car bounds))))
                              (map (lambda (s) (substring s len)) comps))
                            (cons 'boundaries
                                  (cons (+ envpos
                                           (- orig-length
                                              (string-length newstring)))
                                        (cdr bounds))))))))))))

    (define (pcomplete-all-entries . rest)
      "Like `pcomplete-entries', but doesn't ignore any entries."
      (let ((regexp (and (pair? rest) (car rest)))
            (predicate (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (call-with-buffer-local 'pcomplete-file-ignore #f
         (lambda ()
           (call-with-buffer-local 'pcomplete-dir-ignore #f
            (lambda () (pcomplete-entries regexp predicate)))))))

    (define (pcomplete-dirs . rest)
      "Complete amongst a list of directories."
      (pcomplete-entries (and (pair? rest) (car rest)) file-directory-p))

    (define (pcomplete-find-completion-function command)
      "Find the completion function to call for the given COMMAND."
      (or (pcomplete--find-function-by-name
           (string->symbol (concat "pcomplete/" (symbol->string (major-mode))
                                   "/" command)))
          (pcomplete--find-function-by-name
           (string->symbol (concat "pcomplete/" command)))
          #f))

    (define (pcomplete-completions)
      "Return a list of completions for the current argument position."
      (catch 'pcomplete-completions
        (lambda ()
          (when (pcomplete-parse-arguments (pcomplete-expand-before-complete))
            (if (= (*pcomplete-index*) (*pcomplete-last*))
                ((pcomplete-command-completion-function))
                (let ((sym (or (pcomplete-find-completion-function
                                ((pcomplete-command-name-function)))
                               (pcomplete-default-completion-function))))
                  (pcomplete-next-arg)
                  (sym)))))
        (lambda (key value) value)))

    (define (pcomplete-opt options . rest)
      (let ((prefix (and (pair? rest) (car rest))))
        (if (and (= (*pcomplete-index*) (*pcomplete-last*))
                 (string=? (pcomplete-arg) "-"))
            (let ((len (string-length options))
                  (index 0)
                  (choices '()))
              (while (< index len)
                (let ((char (string-ref options index)))
                  (if (char=? char #\()
                      (let ((result (read-from-string options index)))
                        (set! index (cdr result)))
                      (begin
                        (unless (memv char (list #\/ #\* #\? #\.))
                          (set! choices (cons (string char) choices)))
                        (set! index (+ index 1))))))
              (throw 'pcomplete-completions
                     (map (lambda (opt) (concat "-" opt))
                          (pcomplete-uniquify-list choices))))
            (let ((arg (pcomplete-arg)))
              (when (and (string? arg) (> (string-length arg) 1)
                         (char=? (string-ref arg 0)
                                 (let ((p (or prefix #\-)))
                                   (if (char? p) p (string-ref p 0)))))
                (pcomplete-next-arg)
                (let ((char (string-ref arg 1))
                      (len (string-length options))
                      (index 0))
                  (while (< (+ 1 index) len)
                    (let* ((opt-char (string-ref options index))
                           (arg-char (string-ref options (+ index 1)))
                           (result (if (char=? arg-char #\()
                                       (car (read-from-string options (+ index 1)))
                                       #f)))
                      (when (char=? arg-char #\()
                        (set! index (cdr (read-from-string options (+ index 1)))))
                      (when (and (char=? char opt-char)
                                 (memv arg-char (list #\( #\/ #\* #\? #\.)))
                        (if (< (*pcomplete-index*) (*pcomplete-last*))
                            (pcomplete-next-arg)
                            (throw 'pcomplete-completions
                                   (cond ((char=? arg-char #\/) (pcomplete-dirs))
                                         ((char=? arg-char #\*) (pcomplete-executables))
                                         ((char=? arg-char #\?) #f)
                                         ((char=? arg-char #\.) (pcomplete-entries))
                                         ((char=? arg-char #\() (eval result (current-module)))))))
                      (set! index (+ index 1)))))))))
    )

    (define (pcomplete--here . rest)
      "Complete against the current argument, if at the end."
      (let ((form (and (pair? rest) (car rest)))
            (stub (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (paring (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                         (caddr rest)))
            (form-only (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                            (pair? (cdddr rest)) (cadddr rest))))
        (if (< (*pcomplete-index*) (*pcomplete-last*))
            (begin
              (if (eqv? paring 0)
                  (*pcomplete-seen* #f)
                  (unless (eq? paring #t)
                    (let ((arg (pcomplete-arg)))
                      (when (string? arg)
                        ;; Emacs's `(push X nil)` makes a proper list;
                        ;; `*pcomplete-seen*` starts as `#f`, so cons
                        ;; onto `'()` (a `(cons X #f)` is a dotted pair).
                        (*pcomplete-seen*
                         (cons (if paring
                                   (paring arg)
                                   (file-truename arg))
                               (or (*pcomplete-seen*) '())))))))
              (pcomplete-next-arg)
              #t)
            (begin
              (when (*pcomplete-show-help*)
                (pcomplete--help)
                (throw 'pcompleted #t))
              (if stub (*pcomplete-stub* stub))
              (if (or (eq? paring #t) (eqv? paring 0))
                  (*pcomplete-seen* #f)
                  (*pcomplete-norm-func* (or paring file-truename)))
              (unless form-only
                (run-hooks (*pcomplete-try-first-hook*)))
              (throw 'pcomplete-completions
                     (if (procedure? form)
                         (form)
                         (eval form (current-module))))))))

    (define-syntax pcomplete-here*
      (syntax-rules ()
        ((_ form stub form-only)
         (pcomplete-here form stub #t form-only))
        ((_ form stub)
         (pcomplete-here form stub #t #f))
        ((_ form)
         (pcomplete-here form #f #t #f))))

    (define (pcomplete-restore-windows)
      "If the only window change was due to Completions, restore things."
      (if (pcomplete-last-window-config)
          (let* ((cbuf (get-buffer "*Completions*"))
                 (cwin (and cbuf (get-buffer-window cbuf))))
            (when (window-live-p cwin)
              (bury-buffer cbuf)
              (set-window-configuration (pcomplete-last-window-config)))))
      (set!pcomplete-last-window-config #f)
      (set!pcomplete-window-restore-timer #f))

    (define (pcomplete-show-completions completions)
      "List in help buffer sorted COMPLETIONS."
      ;; **Named gap**: Emacs's key loop (SPC flushes, TAB scrolls) is
      ;; not carried here; the list is displayed through the tree's
      ;; completion display and the old cycling UI is obsolete.
      (when (pcomplete-window-restore-timer)
        (cancel-timer (pcomplete-window-restore-timer))
        (set!pcomplete-window-restore-timer #f))
      (unless (pcomplete-last-window-config)
        (set!pcomplete-last-window-config (current-window-configuration)))
      (with-output-to-temp-buffer "*Completions*"
        (display-completion-list completions #f))
      (minibuffer-message "Hit space to flush"))

    (define (%pcomplete-char-member? c list)
      (and c list
           (memv (if (char? c) (char->integer c) c)
                 (map (lambda (x) (if (char? x) (char->integer x) x)) list))))

    (define (pcomplete-insert-entry stub entry . rest)
      "Insert a completion entry at point.
Returns non-nil if a space was appended at the end."
      (let ((addsuffix (and (pair? rest) (car rest)))
            (raw-p (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (here (point))
            (space-added #f))
        (if (not (%pcomplete-completion-ignore-case))
            (insert-and-inherit
             (if raw-p
                 (substring entry (string-length stub))
                 (comint-quote-filename
                  (substring entry (string-length stub)))))
            (begin
              (delete-char (- (string-length (comint-quote-filename stub))))
              (when (eqv? (char-before) #\\)
                (insert-and-inherit (substring entry 0 1))
                (set! entry (substring entry 1)))
              (insert-and-inherit (if raw-p
                                      entry
                                      (comint-quote-filename entry)))))
        (when (and (not (%pcomplete-char-member? (char-before)
                                                 (*pcomplete-suffix-list*)))
                   addsuffix)
          (insert-and-inherit (pcomplete-termination-string))
          (set! space-added #t))
        (set!pcomplete-last-completion-length (- (point) here))
        (set!pcomplete-last-completion-stub stub)
        space-added))

    (define (pcomplete-do-complete stub completions)
      "Dynamically complete at point using STUB and COMPLETIONS."
      (unless (string? stub)
        (message "Cannot complete argument")
        (throw 'pcompleted #f))
      (if (null? completions)
          (if (and stub (> (string-length stub) 0))
              (message "No completions of %s" stub)
              (message "No completions"))
          (begin
            (when (and (pcomplete-use-paring) (*pcomplete-seen*))
              (*pcomplete-seen*
               (map directory-file-name (*pcomplete-seen*)))
              (for-each (lambda (p)
                          (let ((norm ((*pcomplete-norm-func*) p)))
                            (unless (member norm (*pcomplete-seen*))
                              (*pcomplete-seen*
                               (cons norm (*pcomplete-seen*))))))
                        (*pcomplete-seen*))
              (set! completions
                    (apply-partially
                     completion-table-with-predicate
                     completions
                     (lambda (f)
                       (not (member
                             ((*pcomplete-norm-func*) (directory-file-name f))
                             (*pcomplete-seen*))))
                     'strict)))
            (if (*pcomplete-show-list*)
                (pcomplete-show-completions (all-completions stub completions))
                (pcomplete-stub stub completions)))))

    (define (pcomplete-stub stub candidates . rest)
      "Dynamically complete STUB from CANDIDATES list."
      (let* ((cycle-p (and (pair? rest) (car rest)))
             (completions (all-completions stub candidates))
             (entry (try-completion stub candidates))
             (result #f))
        (cond
         ((not entry)
          (if (and stub (> (string-length stub) 0))
              (message "No completions of %s" stub)
              (message "No completions")))
         ((eq? entry #t)
          (set! entry stub)
          (message "Sole completion")
          (set! result 'sole))
         ((= 1 (length completions))
          (set! result 'sole))
         ((and (pcomplete-cycle-completions)
               (or cycle-p
                   (not (pcomplete-cycle-cutoff-length))
                   (<= (length completions) (pcomplete-cycle-cutoff-length))))
          (let ((bound (car (completion-boundaries stub candidates #f ""))))
            (unless (zero? bound)
              (set! completions
                    (map (lambda (c) (concat (substring stub 0 bound) c))
                         completions)))
            (set! entry (car completions))
            (set!pcomplete-current-completions completions)))
         ((and (pcomplete-recexact)
               (string-equal stub entry)
               (member entry completions))
          (message "Completed shortest")
          (set! result 'shortest))
         ((or (pcomplete-autolist) (string-equal stub entry))
          (pcomplete-show-completions completions)
          (set! result 'listed))
         (else
          (message "Partially completed")
          (set! result 'partial)))
        (cons result entry)))

    (define (pcomplete--help)
      "Produce context-sensitive help for the current argument."
      (if (and (*pcomplete-help*)
               (list? (*pcomplete-help*)))
          (message "%s" (eval (*pcomplete-help*) (current-module)))
          (if (pcomplete-man-function)
              (let ((cmd ((pcomplete-command-name-function))))
                (if (and cmd (> (string-length cmd) 0))
                    ((pcomplete-man-function) cmd)))
              (message "No context-sensitive help available"))))

    (define (pcomplete-uniquify-list sequence)
      "Sort and remove multiples in SEQUENCE."
      (sort (seq-uniq sequence) string-lessp))

    (define (pcomplete-process-result cmd . args)
      "Call CMD using `call-process' and return the simplest result."
      (with-temp-buffer
        (apply call-process cmd #f #t #f args)
        (skip-chars-backward "\n")
        (buffer-substring (point-min) (point))))

    (define *pcomplete--host-name-cache* (make-parameter #f))
    (define *pcomplete--host-name-cache-timestamp* (make-parameter #f))

    (define (pcomplete-read-hosts-file . rest)
      "Read in the hosts from FILENAME, default `pcomplete-hosts-file'."
      (let ((filename (and (pair? rest) (car rest)))
            (hosts '()))
        (with-temp-buffer
          (insert-file-contents (or filename (*pcomplete-hosts-file*)))
          (goto-char (point-min))
          (while (re-search-forward
                  "^[ \t]*\\([^# \t\n]+\\)[ \t]+\\([^ \t\n].+\\)" #f #t)
            (set! hosts (cons (cons (match-string 1)
                                    (split-string (match-string 2)))
                              hosts))))
        (reverse hosts)))

    (define (pcomplete-read-hosts file result-var timestamp-var)
      "Read the contents of /etc/hosts for host names."
      ;; The two VAR arguments are Emacs symbols naming the cache cells;
      ;; here they are parameters, and the only call site passes these
      ;; two names.
      (let ((result (*pcomplete--host-name-cache*))
            (timestamp (*pcomplete--host-name-cache-timestamp*)))
        (if (or (not result) (not timestamp)
                (time-less-p
                 timestamp
                 (file-attribute-modification-time (file-attributes file))))
            (begin
              (*pcomplete--host-name-cache*
               (apply nconc (pcomplete-read-hosts-file file)))
              (*pcomplete--host-name-cache-timestamp* (current-time))))
        (*pcomplete--host-name-cache*)))

    (define (pcomplete-read-host-names)
      "Read the contents of /etc/hosts for host names."
      (if (*pcomplete-hosts-file*)
          (pcomplete-read-hosts (*pcomplete-hosts-file*)
                                'pcomplete--host-name-cache
                                'pcomplete--host-name-cache-timestamp)
          #f))

    (define (pcomplete-long-option-completion-table options)
      "Make a completion table for a list of OPTIONS."
      (lambda (string pred action)
        (cond
         ((not action)
          (let ((result (try-completion string options pred)))
            (if (and (eq? result #t) (string-suffix-p "=" string))
                string
                result)))
         ((eq? action #t)
          (unless (and (string-suffix-p "=" string)
                       (member string options))
            (all-completions string options pred)))
         ((eq? action 'lambda)
          (test-completion string options pred))
         ((and (pair? action) (eq? (car action) 'boundaries))
          (let ((suffix (cdr action)))
            (if (and (string-suffix-p "=" string)
                     (member string options))
                (cons 'boundaries
                      (cons (string-length string) (string-length suffix)))
                (completion-boundaries string options pred suffix))))
         (else #f))))

    (define *pcomplete-from-help* (make-hash-table))

    (define (pcomplete-from-help command . args)
      "Parse output of COMMAND into a list of completion candidates."
      (let* ((margin (or (plist-get args ':margin) "^ +"))
             (argument (or (plist-get args ':argument) "-[-[:alnum:]]+=?"))
             (metavar
              (or (plist-get args ':metavar)
                  " ?\\(?:[[:alnum:]_-]+\\|\\[[^
]+?\\]\\|<[^
]+?>\\|{[^
]+?}\\)"))
             (separator (or (plist-get args ':separator) ", \\_<"))
             (description
              (or (plist-get args ':description)
                  "[^
]*\\(
 \\{9,\\}[^
]*\\)*"))
             (narrow-start (plist-get args ':narrow-start))
             (narrow-end (plist-get args ':narrow-end))
             (key (cons command args)))
        (or (gethash key *pcomplete-from-help*)
            (let ((result
                   (with-temp-buffer
                     (let ((case-fold-search #f)
                           (default-directory (expand-file-name "~/"))
                           (command (if (string? command)
                                        (list (shell-file-name)
                                              (shell-command-switch)
                                              command)
                                        command))
                           (i 0)
                           (result '()))
                       (apply call-process (car command) #f #t #f (cdr command))
                       (goto-char (point-min))
                       (narrow-to-region
                        (or (and narrow-start
                                 (re-search-forward narrow-start #f #t)
                                 (or (match-beginning 1) (match-beginning 0)))
                            (point-min))
                        (or (and narrow-end
                                 (re-search-forward narrow-end #f #t)
                                 (or (match-beginning 1) (match-beginning 0)))
                            (point-max)))
                       (goto-char (point-min))
                       (while (re-search-forward margin #f #t)
                         (goto-char (or (match-end 1) (match-end 0)))
                         (set! i 0)
                         (while (and (or (zero? i)
                                         (and (looking-at separator)
                                              (goto-char (or (match-end 1)
                                                             (match-end 0)))))
                                     (looking-at argument))
                           (set! i (+ i 1))
                           (goto-char (%pcomplete-seq-some-match-end '(2 1 0)))
                           (set! result (cons (or (match-string 1)
                                                  (match-string 0))
                                              result))
                           (when (looking-at metavar)
                             (goto-char (%pcomplete-seq-some-match-end '(2 1 0)))
                             (put-text-property 0 1
                                                'pcomplete-annotation
                                                (or (match-string 1)
                                                    (match-string 0))
                                                (car result))))
                         (when (looking-at description)
                           (goto-char (%pcomplete-seq-some-match-end '(2 1 0)))
                           (let ((help (string-clean-whitespace
                                        (or (match-string 1)
                                            (match-string 0))))
                                 (items (take i result)))
                             (while (pair? items)
                               (put-text-property 0 1 'pcomplete-help help
                                                  (car items))
                               (set! items (cdr items))))))
                       (reverse result)))))
                  (puthash key result *pcomplete-from-help*)
                  result))))

    (define (%pcomplete-seq-some-match-end indexes)
      (let loop ((rest indexes))
        (if (not (pair? rest))
            #f
            (let ((v (match-end (car rest))))
              (if v v (loop (cdr rest)))))))

    (define (pcomplete-here-using-help command . args)
      "Perform completion for a simple command."
      (let loop ((more #t))
        (when more
          (loop
           (cond
            ((equal? "--" (pcomplete-arg 1))
             (while (pcomplete-here (pcomplete-entries))) #f)
            ((pcomplete-match "\\`--[^=]+=\\(.*\\)" 0)
             (pcomplete-here (pcomplete-entries)
                             (pcomplete-match-string 1 0)) #f)
            ((string-prefix-p "-" (pcomplete-arg 0))
             (pcomplete-here (pcomplete-long-option-completion-table
                              (apply pcomplete-from-help command args)))
             #f)
            (else (pcomplete-here* (pcomplete-entries)) #f))))))

    ))
