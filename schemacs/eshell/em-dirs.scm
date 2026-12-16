(define-library (schemacs eshell em-dirs)
  ;; GNU Emacs's `lisp/eshell/em-dirs.el' in file order.
  ;;
  ;; Named departures:
  ;;   * Options are starred `define-custom' parameters; hooks keep
  ;;     Emacs's unstarred names.  `eshell-dirstack' and
  ;;     `eshell-last-dir-ring' are buffer-local accessor pairs over the
  ;;     parameters `*eshell-dirstack*' and `*eshell-last-dir-ring*'.
  ;;   * `eshell-variable-aliases-list' and `eshell-interpreter-alist'
  ;;     are buffer-local accessor pairs (stars are the global defaults),
  ;;     matching `setq-local' in `eshell-dirs-initialize'.
  ;;   * `case-fold-search' is the parameter `*case-fold-search*'
  ;;     (parameterized around the `cd' matching).
  ;;   * Completion's `pcomplete-stub' is the parameter
  ;;     `*pcomplete-stub*'; `pcomplete-last-completion-raw` is its
  ;;     buffer-local accessor/setter.  Emacs's `pcode' completion table
  ;;     is written as the equivalent four-action lambda.

  (import
    (scheme base)
    (only (guile) throw while)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core syntax-macros) when-e unless-e cond-e dolist)
    (only (schemacs core rx) rx)
    (only (schemacs core ring)
          make-ring ring-empty-p ring-ref ring-remove ring-length
          ring-insert ring-insert-at-beginning ring-elements
          ring-convert-sequence-to-ring ring-p)
    (only (schemacs core subr-x) string-join)
    (only (schemacs data) string-to-number stringp)
    (only (schemacs fns)
          concat %length %substring nth nthcdr length> mapcar
          string-search identity)
    (only (schemacs subr)
          flatten-tree replace-regexp-in-string with-temp-buffer)
    (only (schemacs character) char-to-string)
    (only (schemacs cmds) forward-char)
    (only (schemacs editfns)
          point point-min point-max goto-char char-after char-before
          insert message format-message buffer-substring)
    (only (schemacs search)
          string-match match-string match-end looking-at
          re-search-backward replace-match)
    (only (schemacs buffer)
          current-buffer default-directory
          buffer-local-value set-buffer-local-value! buffer-list buffer-name
          buffer-live-p with-current-buffer call-with-buffer-local
          *case-fold-search*)
    (only (schemacs fileio)
          file-directory-p file-readable-p file-writable-p
          expand-file-name file-name-directory file-name-as-directory
          directory-file-name)
    (only (schemacs files) cd insert-file-contents write-region y-or-n-p
          file-local-name file-truename)
    (only (schemacs files) *kill-emacs-query-functions*)
    (only (schemacs minibuf)
          try-completion all-completions test-completion)
    (only (schemacs pcomplete)
          pcomplete-actual-arg *pcomplete-stub*
          set!pcomplete-last-completion-raw pcomplete-uniquify-list
          *pcomplete-try-first-hook*)
    (only (schemacs subr) add-hook run-hooks)
    (only (schemacs symbol-props) put)
    (only (schemacs eshell esh-util)
          eshell-under-windows-p eshell-read-user-names eshell-user-names
          eshell-with-private-file-modes eshell-register-alias-function!)
    (only (schemacs eshell esh-arg)
          eshell-parse-argument-hook *eshell-current-argument*
          *eshell-current-quoted* *eshell-current-modifiers*)
    (only (schemacs eshell esh-ext)
          eshell-search-path eshell-interpreter-alist
          set!eshell-interpreter-alist)
    (only (schemacs eshell esh-module) eshell-using-module)
    (only (schemacs eshell esh-var)
          eshell-variable-aliases-list set!eshell-variable-aliases-list
          eshell-apply-indices)
    (only (schemacs eshell esh-io)
          eshell-printn eshell-buffered-print eshell-with-buffered-print)
    (only (schemacs eshell esh-cmd)
          eshell-parse-command eshell-plain-command)
    (only (schemacs eshell esh-mode)
          eshell-mode-variable *eshell-directory-name* eshell-exit-hook))

  (export
   eshell-dirs-load-hook *eshell-pwd-convert-function*
   *eshell-ask-to-save-last-dir* *eshell-cd-shows-directory*
   *eshell-cd-on-directory* eshell-directory-change-hook
   *eshell-list-files-after-cd* *eshell-pushd-tohome*
   *eshell-pushd-dextract* *eshell-pushd-dunique*
   *eshell-dirtrack-verbose* *eshell-last-dir-ring-file-name*
   *eshell-last-dir-ring-size* *eshell-last-dir-unique*
   *eshell-dirstack* eshell-dirstack set!eshell-dirstack
   *eshell-last-dir-ring* eshell-last-dir-ring set!eshell-last-dir-ring
   eshell-dirs-initialize eshell-save-some-last-dir
   eshell-lone-directory-p eshell-dirs-substitute-cd
   eshell-expand-user-reference eshell-parse-user-reference
   eshell-parse-drive-letter eshell-complete-user-reference
   eshell/pwd eshell-expand-multiple-dots eshell-find-previous-directory
   eshell/cd eshell-add-to-dir-ring eshell/pushd eshell/popd eshell/dirs
   eshell-read-last-dir-ring eshell-write-last-dir-ring)

  (begin

    (define (%nil? x)
      (or (not x) (null? x)))

    (define (%non-nil? x)
      (and x (not (null? x)) #t))

    (defgroup eshell-dirs ()
      "Directory navigation involves changing directories, examining the
current directory, maintaining a directory stack, and also keeping
track of a history of the last directory locations the user was in.
Emacs does provide standard Lisp definitions of `pwd' and `cd', but
they lack somewhat in feel from the typical shell equivalents."
      :tag "Directory navigation"
      :group 'eshell-module)

    (define-custom eshell-dirs-load-hook '()
      "A hook that gets run when `eshell-dirs' is loaded."
      :version "24.1"
      :type 'hook)

    (define-custom *eshell-pwd-convert-function* expand-file-name
      "The function used to normalize the value of Eshell's `pwd'.
The value returned by `pwd' is also used when recording the
last-visited directory in the last-dir-ring, so it will affect the
form of the list used by `cd ='."
      :type '(radio (function-item file-truename)
                    (function-item expand-file-name)
                    (function-item identity)
                    (function :tag "Other"))
      :version "31.1")

    (define-custom *eshell-ask-to-save-last-dir* 'always
      "Determine if the last-dir-ring should be automatically saved.
The last-dir-ring is always preserved when exiting an Eshell buffer.
However, when Emacs is being shut down, this variable determines
whether to prompt the user, or just save the ring.
If set to nil, it means never ask whether to save the last-dir-ring.
If set to t, always ask if any Eshell buffers are open at exit time.
If set to `always', the list-dir-ring will always be saved, silently."
      :type '(choice (const :tag "Never" nil)
                     (const :tag "Ask" t)
                     (const :tag "Always save" always)))

    (define-custom *eshell-cd-shows-directory* #f
      "If non-nil, using `cd' will report the directory it changes to."
      :type 'boolean)

    (define-custom *eshell-cd-on-directory* #t
      "If non-nil, do a cd if a directory is in command position."
      :type 'boolean)

    (define-custom eshell-directory-change-hook '()
      "A hook to run when the current directory changes."
      :type 'hook)

    (define-custom *eshell-list-files-after-cd* #f
      "If non-nil, call \"ls\" with any remaining args after doing a cd.
This is provided for convenience, since the same effect is easily
achieved by adding a function to `eshell-directory-change-hook' that
calls \"ls\" and references `eshell-last-arguments'."
      :type 'boolean)

    (define-custom *eshell-pushd-tohome* #f
      "If non-nil, make pushd with no arg behave as `pushd ~' (like `cd').
This mirrors the optional behavior of tcsh."
      :type 'boolean)

    (define-custom *eshell-pushd-dextract* #f
      "If non-nil, make \"pushd +n\" pop the nth dir to the stack top.
This mirrors the optional behavior of tcsh."
      :type 'boolean)

    (define-custom *eshell-pushd-dunique* #f
      "If non-nil, make pushd only add unique directories to the stack.
This mirrors the optional behavior of tcsh."
      :type 'boolean)

    (define-custom *eshell-dirtrack-verbose* #t
      "If non-nil, show the directory stack following directory change.
This is effective only if directory tracking is enabled."
      :type 'boolean)

    (define-custom *eshell-last-dir-ring-file-name*
      (expand-file-name "lastdir" (*eshell-directory-name*))
      "If non-nil, name of the file to read/write the last-dir-ring.
See also `eshell-read-last-dir-ring' and `eshell-write-last-dir-ring'.
If it is nil, the last-dir-ring will not be written to disk."
      :type 'file)

    (define-custom *eshell-last-dir-ring-size* 32
      "If non-nil, the size of the directory history ring.
This ring is added to every time `cd' or `pushd' is used.  It simply
stores the most recent directory locations Eshell has been in.  To
return to the most recent entry, use `cd -' (equivalent to `cd -0').
To return to an older entry, use `cd -N', where N is an integer less
than `eshell-last-dir-ring-size'.  To return to the last directory
matching a particular regexp, use `cd =REGEXP'.  To display the
directory history list, use `cd ='.

This mechanism is very similar to that provided by `pushd', except
it's far more automatic.  `pushd' allows the user to decide which
directories gets pushed, and its size is unlimited.

`eshell-last-dir-ring' is meant for users who don't use `pushd'
explicitly very much, but every once in a while would like to return to
a previously visited directory without having to type in the whole
thing again."
      :type 'integer)

    (define-custom *eshell-last-dir-unique* #t
      "If non-nil, `eshell-last-dir-ring' contains only unique entries."
      :type 'boolean)

    ;; Internal Variables

    (define *eshell-dirstack* (make-parameter #f))
    (define *eshell-last-dir-ring* (make-parameter #f))

    (define (eshell-dirstack . rest)
      "List of directories saved by pushd in the Eshell buffer.
Thus, this does not include the current directory."
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-dirstack (*eshell-dirstack*))))
    (define (set!eshell-dirstack value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-dirstack value)))

    (define (eshell-last-dir-ring . rest)
      "The last directory that Eshell was in."
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-last-dir-ring
                            (*eshell-last-dir-ring*))))
    (define (set!eshell-last-dir-ring value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-last-dir-ring value)))

    ;; Functions

    (define (eshell-dirs-initialize)    ;Called from `eshell-mode' via intern-soft!
      "Initialize the builtin functions for Eshell."
      (set!eshell-variable-aliases-list
       (append
        (eshell-variable-aliases-list)
        (list
         (list "-"
               (lambda (indices quoted)
                 (if (not indices)
                     (unless (ring-empty-p (eshell-last-dir-ring))
                       (expand-file-name
                        (ring-ref (eshell-last-dir-ring) 0)))
                     ;; Apply the first index, expand the file name,
                     ;; and then apply the rest of the indices.
                     (eshell-apply-indices
                      (expand-file-name
                       (eshell-apply-indices (eshell-last-dir-ring)
                                             (list (car indices)) quoted))
                      (cdr indices) quoted))))
         (list "+" "PWD")
         (list "PWD" (lambda () (expand-file-name (eshell/pwd)))
               #t #t)
         (list "OLDPWD" (lambda ()
                          (unless (ring-empty-p (eshell-last-dir-ring))
                            (expand-file-name
                             (ring-ref (eshell-last-dir-ring) 0))))
               #t #t))))

      (when (*eshell-cd-on-directory*)
        (set!eshell-interpreter-alist
         (cons (cons (lambda (file _args)
                       (eshell-lone-directory-p file))
                     'eshell-dirs-substitute-cd)
               (eshell-interpreter-alist))))

      (add-hook eshell-parse-argument-hook
                eshell-parse-user-reference #f #t)
      (if (eshell-under-windows-p)
          (add-hook eshell-parse-argument-hook
                    eshell-parse-drive-letter #f #t))

      (when (eshell-using-module 'eshell-cmpl)
        (add-hook *pcomplete-try-first-hook*
                  eshell-complete-user-reference #f #t))

      (set!eshell-dirstack (eshell-dirstack))
      (set!eshell-last-dir-ring (eshell-last-dir-ring))

      (if (*eshell-last-dir-ring-file-name*)
          (eshell-read-last-dir-ring))
      (unless (eshell-last-dir-ring)
        (set!eshell-last-dir-ring
         (make-ring (*eshell-last-dir-ring-size*))))

      (add-hook eshell-exit-hook eshell-write-last-dir-ring #f #t)

      (add-hook *kill-emacs-query-functions* eshell-save-some-last-dir))

    (define (eshell-save-some-last-dir)
      "Save the list-dir-ring for any open Eshell buffers."
      (dolist (buf (buffer-list))
        (if (buffer-live-p buf)
            (with-current-buffer buf
              (if (and (eshell-mode-variable)
                       (*eshell-ask-to-save-last-dir*)
                       (or (eq? (*eshell-ask-to-save-last-dir*) 'always)
                           (y-or-n-p
                            (format-message
                             "Save last dir ring for Eshell buffer `%s'? "
                             (buffer-name buf)))))
                  (eshell-write-last-dir-ring)))))
      #t)

    (define (eshell-lone-directory-p file)
      "Test whether FILE is just a directory name, and not a command name."
      (and (file-directory-p file)
           (or (file-name-directory file)
               (not (eshell-search-path file)))))

    (define (eshell-dirs-substitute-cd . args)
      "Substitute the given command for a call to `cd' on that name."
      (if (> (%length args) 1)
          (error "~a: command not found" (car args))
          (throw 'eshell-replace-command
                 (eshell-parse-command "cd" (flatten-tree args)))))

    (define (eshell-expand-user-reference file)
      "Expand a user reference in FILE to its real directory name."
      (replace-regexp-in-string
       (rx bos (group "~" (*? anychar)) (or "/" eos))
       expand-file-name file))

    (define (eshell-parse-user-reference)
      "An argument beginning with ~ is a filename to be expanded."
      (if (and (not (*eshell-current-argument*))
               (not (*eshell-current-quoted*))
               (eqv? (char-after) #\~))
          (begin
            ;; Apply this modifier fairly early so it happens before things
            ;; like glob expansion.
            (add-hook *eshell-current-modifiers*
                      eshell-expand-user-reference -50)
            (forward-char 1)
            (char-to-string (char-before)))
          #f))

    (define (eshell-parse-drive-letter)
      "An argument beginning with X:[^/] is a drive letter reference."
      (if (and (not (*eshell-current-argument*))
               (looking-at "\\([A-Za-z]:\\)\\([^/\\]\\|\\'\\)"))
          (begin
            (goto-char (match-end 1))
            (let* ((letter (match-string 1))
                   (regexp (concat "\\`" letter))
                   (path (eshell-find-previous-directory regexp)))
              (concat (or path letter) "/")))
          #f))

    (define (eshell-complete-user-reference)
      "If there is a user reference, complete it."
      (let ((arg (pcomplete-actual-arg)))
        (if (string-match "\\`~[a-z]*\\'" arg)
          (begin
          (*pcomplete-stub* (substring arg 1))
          (set!pcomplete-last-completion-raw #t)
          (eshell-read-user-names)
          (let ((names (pcomplete-uniquify-list
                        (mapcar (lambda (user)
                                  (file-name-as-directory (cdr user)))
                                eshell-user-names))))
            (throw 'pcomplete-completions
                   ;; Provide a programmed completion table.  This works
                   ;; just like completing over the list of names, except
                   ;; it always returns the completed string for
                   ;; `try-completion', never `t'.  That's because this is
                   ;; only completing a directory name, and so the
                   ;; completion isn't actually finished yet.
                   (lambda (string pred action)
                     (cond
                      ((%nil? action)       ; try-completion
                       (let ((result (try-completion string names pred)))
                         (if (eq? result #t) string result)))
                      ((eq? action #t)      ; all-completions
                       (all-completions string names pred))
                      ((eq? action 'lambda) ; test-completion
                       (test-completion string names pred))
                      ((eq? action 'metadata)
                       '(metadata (category . file)))
                      ((and (pair? action)
                            (eq? (car action) 'boundaries))
                       (let ((suffix (cdr action)))
                         (cons 'boundaries
                               (cons 0 (string-search "/" suffix)))))
                      (else #f)))))))))

    (define (eshell/pwd)
      "Change output from `pwd' to be cleaner."
      (let ((dir (default-directory)))
        (when (and (eqv? (string-ref dir (- (string-length dir) 1)) #\/)
                   (not (and (eshell-under-windows-p)
                             (string-match "\\`[A-Za-z]:[\\/]\\'" dir)))
                   (length> (file-local-name dir) 1))
          (set! dir (%substring dir 0 -1)))
        (let ((fn (or (*eshell-pwd-convert-function*) identity)))
          (fn dir))))

    (define (eshell-expand-multiple-dots filename)
      ;; FIXME: This advice recommendation is rather odd: it's somewhat
      ;; dangerous and it claims not to work with minibuffer-completion, which
      ;; makes it much less interesting.
      "Convert `...' to `../..', `....' to `../../..', etc..

With the following piece of advice, you can make this functionality
available in most of Emacs, with the exception of filename completion
in the minibuffer:

    (advice-add \\='expand-file-name :around #\\='my-expand-multiple-dots)
    (defun my-expand-multiple-dots (orig-fun filename &rest args)
      (apply orig-fun (eshell-expand-multiple-dots filename) args))"
      (while (string-match "\\(?:\\`\\|/\\)\\.\\.\\(\\.+\\)\\(?:\\'\\|/\\)"
                           filename)
        (let* ((extra-dots (match-string 1 filename))
               (len (string-length extra-dots))
               (replace-text ""))
          (while (> len 0)
            (set! replace-text (concat replace-text "/.."))
            (set! len (- len 1)))
          (set! filename
                (replace-match replace-text #t #t filename 1))))
      filename)

    (define (eshell-find-previous-directory regexp)
      "Find the most recent last-dir matching REGEXP."
      (let ((index 0)
            (len (ring-length (eshell-last-dir-ring)))
            (oldpath #f))
        (if (> (string-length regexp) 0)
            (while (< index len)
              (set! oldpath (ring-ref (eshell-last-dir-ring) index))
              (if (string-match regexp oldpath)
                  (set! index len)
                  (begin
                    (set! oldpath #f)
                    (set! index (+ index 1))))))
        oldpath))

    (define (eshell/cd . args)           ; all but first ignored
      "Alias to extend the behavior of `cd'."
      (set! args (flatten-tree args))
      (parameterize ((*case-fold-search* (eshell-under-windows-p)))
        (let ((path (if (pair? args) (car args) #f))
              (subpath (and (pair? args) (pair? (cdr args)) (cadr args)))
              (handled #f))
          (if (number? path)
              (set! path (number->string path)))
          (if (number? subpath)
              (set! subpath (number->string subpath)))
          (cond
           (subpath
            (let ((curdir (eshell/pwd)))
              (if (string-match path curdir)
                  (set! path (replace-match subpath #f #f curdir))
                  (error "Path substring `~a' not found" path))))
           ((and path (string-match "^-\\([0-9]*\\)$" path))
            (let ((index (match-string 1 path)))
              (set! path
                    (ring-remove (eshell-last-dir-ring)
                                 (if index
                                     (string-to-number index)
                                     0)))))
           ((and path (string-match "^=\\(.*\\)$" path))
            (let ((oldpath (eshell-find-previous-directory
                            (match-string 1 path))))
              (if oldpath
                  (set! path oldpath)
                  (let ((len (ring-length (eshell-last-dir-ring)))
                        (index 0))
                    (if (= len 0)
                        (error "Directory ring empty"))
                    (eshell-with-buffered-print
                     (while (< index len)
                       (eshell-buffered-print
                        (concat (number->string index) ": "
                                (ring-ref (eshell-last-dir-ring) index)
                                "\n"))
                       (set! index (+ index 1))))
                    (set! handled #t)))))
           (path
            (set! path (eshell-expand-multiple-dots path))))
          (unless-e handled
            (let ((curdir (eshell/pwd))
                  (newdir (if (%nil? path) "~" path)))
              (unless (equal? curdir newdir)
                (eshell-add-to-dir-ring curdir))
              (let ((result (cd newdir)))
                ;; If we're in "/" and cd to ".." or the like, make things
                ;; less confusing by changing "/.." to "/".
                (when (equal? (file-truename result) "/")
                  (set! result (cd "/")))
                (and (*eshell-cd-shows-directory*)
                     (eshell-printn result)))
              (run-hooks eshell-directory-change-hook)
              (when (*eshell-list-files-after-cd*)
                ;; Call "ls", but don't update the last-command information.
                (call-with-buffer-local
                 'eshell-last-command-name #f
                 (lambda ()
                   (call-with-buffer-local
                    'eshell-last-command-status #f
                    (lambda ()
                      (call-with-buffer-local
                       'eshell-last-arguments #f
                       (lambda ()
                         (eshell-plain-command "ls" (cdr args)))))))))
              #f)))))

    (put 'eshell/cd 'eshell-no-numeric-conversions #t)
    (put 'eshell/cd 'eshell-filename-arguments #t)

    (define (eshell-add-to-dir-ring path)
      "Add PATH to the last-dir-ring, if applicable."
      (unless (and (not (ring-empty-p (eshell-last-dir-ring)))
                   (equal? path (ring-ref (eshell-last-dir-ring) 0)))
        (if (*eshell-last-dir-unique*)
            (let ((index 0)
                  (len (ring-length (eshell-last-dir-ring))))
              (while (< index len)
                (if (equal? (ring-ref (eshell-last-dir-ring) index) path)
                    (ring-remove (eshell-last-dir-ring) index)
                    (set! index (+ index 1))))))
        (ring-insert (eshell-last-dir-ring) path)))

    ;; pushd [+n | dir]
    (define (eshell/pushd . args)        ; all but first ignored
      "Implementation of pushd in Lisp."
      (let ((path (if (pair? args) (car args) #f)))
        (cond
         ((%nil? path)
          ;; no arg -- swap pwd and car of stack unless eshell-pushd-tohome
          (cond (*eshell-pushd-tohome*
                 (eshell/pushd "~"))
                ((%non-nil? (eshell-dirstack))
                 (let ((old (eshell/pwd)))
                   (eshell/cd (car (eshell-dirstack)))
                   (set!eshell-dirstack
                    (cons old (cdr (eshell-dirstack))))
                   (eshell/dirs #t)))
                (else
                 (error "pushd: No other directory"))))
         ((string-match "^\\+\\([0-9]\\)" path)
          ;; pushd +n
          (set! path (string-to-number (match-string 1 path)))
          (cond ((> path (%length (eshell-dirstack)))
                 (error "Directory stack not that deep"))
                ((= path 0)
                 (error "Couldn't cd"))
                (*eshell-pushd-dextract*
                 (let ((dir (nth (- path 1) (eshell-dirstack))))
                   (eshell/popd path)
                   (eshell/pushd (eshell/pwd))
                   (eshell/cd dir)
                   (eshell/dirs #t)))
                (else
                 (let* ((ds (cons (eshell/pwd) (or (eshell-dirstack) '())))
                        (dslen (%length ds))
                        (front (nthcdr path ds))
                        (back (reverse (nthcdr (- dslen path) (reverse ds))))
                        (new-ds (append front back)))
                   (eshell/cd (car new-ds))
                   (set!eshell-dirstack (cdr new-ds))
                   (eshell/dirs #t)))))
         (else
          ;; pushd <dir>
          (let ((old-wd (eshell/pwd)))
            (eshell/cd path)
            (if (or (not (*eshell-pushd-dunique*))
                    (not (member old-wd (or (eshell-dirstack) '()))))
                (set!eshell-dirstack
                 (cons old-wd (or (eshell-dirstack) '()))))
            (eshell/dirs #t)))))
      #f)

    (put 'eshell/pushd 'eshell-no-numeric-conversions #t)
    (put 'eshell/pushd 'eshell-filename-arguments #t)

    ;; popd [+n]
    (define (eshell/popd . args)
      "Implementation of popd in Lisp."
      (let ((ref (if (and (pair? args) (car args)) (car args) "+0")))
        (unless (and (string? ref)
                     (string-match "\\`\\([+-][0-9]+\\)\\'" ref))
          (error "popd: bad arg `~a'" ref))
        (set! ref (string-to-number (match-string 1 ref)))
        (cond ((= ref 0)
               (unless (%non-nil? (eshell-dirstack))
                 (error "popd: Directory stack empty"))
               (eshell/cd (car (eshell-dirstack)))
               (set!eshell-dirstack (cdr (eshell-dirstack)))
               (eshell/dirs #t))
              ((<= (abs ref) (%length (eshell-dirstack)))
               (let* ((ds (cons #f (eshell-dirstack)))
                      (cell (nthcdr (if (> ref 0)
                                        (- ref 1)
                                        (+ (%length (eshell-dirstack)) ref))
                                    ds))
                      (dir (cadr cell)))
                 (eshell/cd dir)
                 (set-cdr! cell (cdr (cdr cell)))
                 (set!eshell-dirstack (cdr ds))
                 (eshell/dirs #t)))
              (else
               (error "Couldn't popd"))))
      #f)

    (put 'eshell/popd 'eshell-no-numeric-conversions #t)
    (put 'eshell/pop 'eshell-filename-arguments #t)

    (define (eshell/dirs . rest)
      "Implementation of dirs in Lisp."
      (let ((if-verbose (if (pair? rest) (car rest) #f)))
        (when (or (not if-verbose) (*eshell-dirtrack-verbose*))
          (let* ((msg "")
                 (ds (cons (eshell/pwd) (or (eshell-dirstack) '())))
                 (home (expand-file-name "~/"))
                 (homelen (%length home)))
            (while (pair? ds)
              (let ((dir (car ds)))
                (and (>= (%length dir) homelen)
                     (string=? home (%substring dir 0 homelen))
                     (set! dir (concat "~/" (%substring dir homelen))))
                (set! msg (concat msg (directory-file-name dir) " "))
                (set! ds (cdr ds))))
            msg))))

    (define (eshell-read-last-dir-ring)
      "Set the buffer's `eshell-last-dir-ring' from a history file."
      (let ((file (*eshell-last-dir-ring-file-name*)))
        (cond
         ((or (%nil? file)
              (equal? file "")
              (not (file-readable-p file)))
          #f)
         (else
          (let* ((count 0)
                 (size (*eshell-last-dir-ring-size*))
                 (ring (make-ring size)))
            (with-temp-buffer
              (insert-file-contents file)
              ;; Save restriction in case file is already visited...
              ;; Watch for those date stamps in history files!
              (goto-char (point-max))
              (while (and (< count size)
                          (re-search-backward "^\\([^\n].*\\)$" #f #t))
                (ring-insert-at-beginning ring (match-string 1))
                (set! count (+ count 1)))
              ;; never allow the top element to equal the current
              ;; directory
              (while (and (not (ring-empty-p ring))
                          (equal? (ring-ref ring 0) (eshell/pwd)))
                (ring-remove ring 0)))
            (set!eshell-last-dir-ring ring))))))

    (define (eshell-write-last-dir-ring)
      "Write the buffer's `eshell-last-dir-ring' to a history file."
      (let* ((file (*eshell-last-dir-ring-file-name*))
             (resolved-file (if (stringp file) (file-truename file) #f)))
        (cond
         ((or (%nil? file)
              (equal? file "")
              (%nil? (eshell-last-dir-ring))
              (ring-empty-p (eshell-last-dir-ring)))
          #f)
         ((not (file-writable-p resolved-file))
          (message "Cannot write last-dir-ring file %s" resolved-file))
         (else
          (let* ((ring (eshell-last-dir-ring))
                 (index (ring-length ring)))
            (with-temp-buffer
              (while (> index 0)
                (set! index (- index 1))
                (insert (ring-ref ring index) #\newline))
              (insert (eshell/pwd) #\newline)
              (eshell-with-private-file-modes
               (write-region (point-min) (point-max) resolved-file #f
                             'no-message))))))))

    ;; Register the alias commands with the esh-util registry (Emacs's
    ;; obarray/`symbol-file' lookup of `eshell/NAME').
    (eshell-register-alias-function! "pwd" eshell/pwd 'eshell-dirs)
    (eshell-register-alias-function! "cd" eshell/cd 'eshell-dirs)
    (eshell-register-alias-function! "pushd" eshell/pushd 'eshell-dirs)
    (eshell-register-alias-function! "popd" eshell/popd 'eshell-dirs)
    (eshell-register-alias-function! "dirs" eshell/dirs 'eshell-dirs)))
