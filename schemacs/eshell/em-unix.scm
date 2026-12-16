(define-library (schemacs eshell em-unix)
  ;; GNU Emacs's `lisp/eshell/em-unix.el' in file order.
  ;;
  ;; Named departures:
  ;;   * Options are starred `define-custom' parameters.  The dynamic
  ;;     variables `em-interactive', `em-preview', `em-recursive',
  ;;     `em-verbose', `no-dereference' and `eshell-warn-dot-directories'
  ;;     are parameters bound by `parameterize' around the helpers.
  ;;   * `eshell-mvcpln-template' is a macro taking ARGS and FORCE as
  ;;     explicit trailing arguments (a Scheme macro cannot see the
  ;;     caller's lexical option bindings).
  ;;   * `eshell/man', `eshell/info', `eshell/locate', `grep-mode' and
  ;;     `pcmpl-unix-complete-hostname' depend on unported packages
  ;;     (`man', Info, `locate', grep's mode, pcmpl-unix).  They are
  ;;     seams: `*man-function*', `*info-find-node-function*',
  ;;     `*info-directory-function*', `*info-menu-function*',
  ;;     `*locate-with-filter-function*', `*grep-mode-function*' and
  ;;     `*pcmpl-unix-complete-hostname-function*', signalling until
  ;;     installed.
  ;;   * `resize-temp-buffer-window' is not ported; the poor-man's grep
  ;;     leaves it out (named gap).
  ;;   * Symbols naming functions (`rename-file', `copy-file', ...) are
  ;;     procedures here; `eshell-funcalln' receives the procedures.
  ;;   * `eshell-du-sum-directory' keeps `cl-defun' with quoted
  ;;     keywords at its call sites.
  ;;   * `eshell/locate' captures the `locate-history-list' dynamic
  ;;     binding through the seam call; no `locate-history-list' is
  ;;     kept.

  (import
    (scheme base)
    (only (guile) while catch throw set-car! set-cdr!)
    (only (schemacs custom) define-custom defgroup custom-set-default)
    (only (schemacs widget) define-widget)
    (only (schemacs core syntax-macros) dolist when-e unless-e cond-e)
    (only (schemacs core byte-run) make-obsolete-variable define-obsolete-function-alias)
    (only (schemacs core cl-macs) cl-defun)
    (only (schemacs core subr-x) when-let* string-pad)
    (only (schemacs core rx) rx)
    (only (schemacs core seq) seq-some)
    (only (schemacs data)
          stringp symbolp natnump number-to-string string-to-number /=)
    (only (schemacs fns)
          %length concat mapcar mapconcat nconc nthcdr nth
          make-hash-table gethash puthash copy-alist)
    (only (schemacs subr)
          flatten-tree with-temp-buffer ignore-errors last
          add-hook remove-hook intern
          shell-quote-argument user-error ignore)
    (only (schemacs editfns)
          format point point-min point-max goto-char eobp insert
          buffer-substring buffer-string save-excursion
          save-restriction format-message)
    (only (schemacs buffer)
          current-buffer bufferp generate-new-buffer get-buffer
          get-buffer-create buffer-live-p with-current-buffer
          kill-all-local-variables erase-buffer default-directory
          *inhibit-read-only*)
    (only (schemacs search) string-match match-beginning match-end)
    (only (schemacs textprop) set-text-properties)
    (only (schemacs window)
          pop-to-buffer save-selected-window save-window-excursion)
    (only (schemacs frame) window-buffer)
    (only (schemacs marker) marker-buffer marker-position)
    (only (schemacs subr)
          event-end posn-window posn-point)
    (only (schemacs keyboard) local-set-key)
    (only (schemacs character) kbd)
    (only (schemacs startup) system-type)
    (only (schemacs command)
          define-command define-alias call-interactively)
    (only (schemacs lread) unintern)
    (only (schemacs symbol-props) put)
    (only (schemacs eval) funcall)
    (only (schemacs fileio)
          file-name-directory file-name-nondirectory
          file-name-as-directory directory-file-name expand-file-name
          file-exists-p file-directory-p file-symlink-p file-user-uid
          make-symbolic-link add-name-to-file rename-file copy-file
          find-file-name-handler)
    (only (schemacs files)
          find-file-noselect file-attribute-file-identifier
          make-directory delete-directory delete-file y-or-n-p
          insert-file-contents)
    (only (schemacs diredc)
          directory-files file-attributes
          file-attribute-type file-attribute-device-number
          file-attribute-inode-number file-attribute-size
          file-attribute-modes)
    (only (schemacs xdisp) file-remote-p)
    (only (schemacs timefns) current-time-string float-time)
    (only (schemacs calendar time-date) time-since)
    (only (schemacs process) kill-process)
    (only (schemacs files) kill-buffer)
    (only (schemacs progmodes compile) compile compilation-mode)
    (only (schemacs vc diff) diff-no-select)
    (only (schemacs replace)
          occur occur-mode occur-mode-find-occurrence)
    (only (schemacs pcomplete)
          pcomplete-actual-arg *pcomplete-stub*
          pcomplete-last-completion-raw
          set!pcomplete-last-completion-raw
          pcomplete-read-host-names *pcomplete-try-first-hook*)
    (only (schemacs eshell esh-util)
          eshell-stringify-list eshell-flatten-and-stringify
          eshell-printable-size eshell-parse-ange-ls
          eshell-file-attributes eshell-directory-files-and-attributes
          eshell-under-windows-p eshell-user-login-name
          eshell-processp eshell-register-alias-function!
          *eshell-tar-regexp*)
    (only (schemacs eshell esh-opt) eshell-eval-using-options)
    (only (schemacs eshell esh-io)
          *eshell-current-handles* *eshell-buffered-print-size*
          *eshell-current-handles* eshell-print eshell-printn
          eshell-error eshell-errorn eshell-buffered-print
          eshell-with-buffered-print eshell-interactive-output-p)
    (only (schemacs eshell esh-proc)
          *eshell-in-pipeline-p* *eshell-current-subjob-p*)
    (only (schemacs eshell esh-cmd)
          *eshell-in-subcommand-p* eshell-complex-commands
          set!eshell-complex-commands
          *eshell-complex-commands* eshell-funcalln
          eshell-parse-command eshell-post-command-hook)
    (only (schemacs eshell esh-module) eshell-using-module)
    (only (schemacs eshell esh-ext)
          eshell-search-path eshell-external-command)
    (only (schemacs eshell esh-mode) eshell-interactive-print)
    )

  (export
   eshell-unix-load-hook *eshell-plain-grep-behavior*
   *eshell-no-grep-available* *eshell-plain-diff-behavior*
   *eshell-plain-locate-behavior* *eshell-rm-removes-directories*
   *eshell-rm-interactive-query* *eshell-mv-interactive-query*
   *eshell-mv-overwrite-files* *eshell-cp-interactive-query*
   *eshell-cp-overwrite-files* *eshell-ln-interactive-query*
   *eshell-ln-overwrite-files* *eshell-default-target-is-dot*
   *eshell-du-prefer-over-ange*
   eshell-unix-initialize eshell-interactive-query-p
   eshell/man eshell/info eshell-remove-entries eshell/rm
   eshell/mkdir eshell/rmdir eshell-shuffle-files
   eshell-shorthand-tar-command eshell-mvcpln-template
   eshell/mv eshell/cp eshell/ln eshell/cat eshell-compile
   eshell/compile eshell/make eshell-occur-mode-goto-occurrence
   eshell-occur-mode-mouse-goto eshell-poor-mans-grep eshell-grep
   eshell/grep eshell/egrep eshell/fgrep eshell/agrep eshell/rgrep
   eshell/glimpse eshell-complete-host-reference
   eshell-du-sum-directory eshell/du eshell-show-elapsed-time
   eshell/time eshell/whoami eshell-nil-blank-string eshell/diff
   eshell/locate eshell/occur
   *man-function* *info-find-node-function* *info-directory-function*
   *info-menu-function* *locate-with-filter-function*
   *grep-mode-function* *pcmpl-unix-complete-hostname-function*
   *em-interactive* *em-preview* *em-recursive* *em-verbose*
   *no-dereference* *eshell-warn-dot-directories*)

  (begin

    (define (%nil? x) (or (not x) (null? x)))
    (define (%non-nil? x) (and x (not (null? x)) #t))

    (defgroup eshell-unix ()
      "This module defines many of the more common UNIX utilities as
aliases implemented in Lisp.  These include mv, ln, cp, rm, etc.  If
the user passes arguments which are too complex, or are unrecognized
by the Lisp variant, the external version will be called (if
available).  The only reason not to use them would be because they are
usually much slower.  But in several cases their tight integration
with Eshell makes them more versatile than their traditional cousins
\(such as being able to use `kill' to kill Eshell background processes
by name)."
      :tag "UNIX commands in Lisp"
      :group 'eshell-module)

    (define-custom eshell-unix-load-hook '()
      "A list of functions to run when `eshell-unix' is loaded."
      :version "24.1"
      :type 'hook
      :group 'eshell-unix)

    (define-custom *eshell-plain-grep-behavior* #f
      "If non-nil, standalone \"grep\" commands will behave normally.
Standalone in this context means not redirected, and not on the
receiving side of a command pipeline."
      :type 'boolean
      :group 'eshell-unix)

    (define-custom *eshell-no-grep-available*
      (not (eshell-search-path "grep"))
      "If non-nil, no grep is available on the current machine."
      :type 'boolean
      :group 'eshell-unix)

    (define-custom *eshell-plain-diff-behavior* #f
      "If non-nil, standalone \"diff\" commands will behave normally.
Standalone in this context means not redirected, and not on the
receiving side of a command pipeline."
      :type 'boolean
      :group 'eshell-unix)

    (define-custom *eshell-plain-locate-behavior* #f
      "If non-nil, standalone \"locate\" commands will behave normally.
Standalone in this context means not redirected, and not on the
receiving side of a command pipeline."
      :type 'boolean
      :group 'eshell-unix)

    (define-custom *eshell-rm-removes-directories* #f
      "If non-nil, `rm' will remove directory entries.
Otherwise, `rmdir' is required."
      :type 'boolean
      :group 'eshell-unix)

    (define-widget 'eshell-interactive-query 'radio
      "When to interactively query the user about a particular operation.
If t, always query.  If nil, never query.  If `root', query when
the user is logged in as root (including when `default-directory'
is remote with a root user)."
      ':args '((const :tag "Never" nil)
               (const :tag "Always" t)
               (const :tag "When root" root)))

    (define-custom *eshell-rm-interactive-query* 'root
      "When `rm' should query before removing anything.
If t, always query.  If nil, never query.  If `root', query when
the user is logged in as root (including when `default-directory'
is remote with a root user)."
      :type 'eshell-interactive-query
      :group 'eshell-unix)

    (define-custom *eshell-mv-interactive-query* 'root
      "When `mv' should query before overwriting anything.
If t, always query.  If nil, never query.  If `root', query when
the user is logged in as root (including when `default-directory'
is remote with a root user)."
      :type 'eshell-interactive-query
      :group 'eshell-unix)

    (define-custom *eshell-mv-overwrite-files* #t
      "If non-nil, `mv' will overwrite files without warning."
      :type 'boolean
      :group 'eshell-unix)

    (define-custom *eshell-cp-interactive-query* 'root
      "When `cp' should query before overwriting anything.
If t, always query.  If nil, never query.  If `root', query when
the user is logged in as root (including when `default-directory'
is remote with a root user)."
      :type 'eshell-interactive-query
      :group 'eshell-unix)

    (define-custom *eshell-cp-overwrite-files* #t
      "If non-nil, `cp' will overwrite files without warning."
      :type 'boolean
      :group 'eshell-unix)

    (define-custom *eshell-ln-interactive-query* 'root
      "When `ln' should query before overwriting anything.
If t, always query.  If nil, never query.  If `root', query when
the user is logged in as root (including when `default-directory'
is remote with a root user)."
      :type 'eshell-interactive-query
      :group 'eshell-unix)

    (define-custom *eshell-ln-overwrite-files* #f
      "If non-nil, `ln' will overwrite files without warning."
      :type 'boolean
      :group 'eshell-unix)

    (define-custom *eshell-default-target-is-dot* #f
      "If non-nil, the default destination for cp, mv or ln is `.'."
      :type 'boolean
      :group 'eshell-unix)

    (define-custom *eshell-du-prefer-over-ange* #f
      "Use Eshell's du in ange-ftp remote directories.
Otherwise, Emacs will attempt to use rsh to invoke du on the remote machine."
      :type 'boolean
      :group 'eshell-unix)

    ;; Dynamic option variables (`defvar ... nil'), as parameters.
    (define *em-interactive* (make-parameter #f))
    (define *em-preview* (make-parameter #f))
    (define *em-recursive* (make-parameter #f))
    (define *em-verbose* (make-parameter #f))
    (define *no-dereference* (make-parameter #f))
    (define *eshell-warn-dot-directories* (make-parameter #t))

    ;; Unported-package seams.
    (define *man-function*
      (make-parameter (lambda args (error "man is not ported"))))
    (define *info-find-node-function*
      (make-parameter (lambda (file node) (error "Info is not ported"))))
    (define *info-directory-function*
      (make-parameter (lambda () (error "Info is not ported"))))
    (define *info-menu-function*
      (make-parameter (lambda (item) (error "Info is not ported"))))
    (define *locate-with-filter-function*
      (make-parameter (lambda (regexp filter) (error "locate is not ported"))))
    (define *grep-mode-function* (make-parameter #f))
    (define *pcmpl-unix-complete-hostname-function*
      (make-parameter (lambda () (error "pcmpl-unix is not ported"))))

    (define (eshell-unix-initialize)
      "Initialize the UNIX support/emulation code."
      (when (eshell-using-module 'eshell-cmpl)
        (add-hook *pcomplete-try-first-hook*
                  eshell-complete-host-reference #f #t))
      (set!eshell-complex-commands
       (append '("compile" "grep" "egrep" "fgrep" "agrep"
                 "rgrep" "glimpse" "locate" "cat" "time" "cp"
                 "mv" "make" "du" "diff")
               (or (eshell-complex-commands) '()))))

    (define-alias eshell/date current-time-string)
    (define-alias eshell/basename file-name-nondirectory)
    (define-alias eshell/dirname file-name-directory)

    (define (eshell-interactive-query-p value)
      "Return non-nil if a command should query the user according to VALUE.
If VALUE is nil, return nil (never query).  If `root', return
non-nil if the user is logged in as root (including when
`default-directory' is remote with a root user; see
`file-user-uid').  If VALUE is any other non-nil value, return
non-nil (always query)."
      (if (eq? value 'root)
          (= (file-user-uid) 0)
          value))

    (define (eshell/man . args)
      "Invoke man, flattening the arguments appropriately."
      (funcall (*man-function*)
               (apply eshell-flatten-and-stringify args)))

    (put 'eshell/man 'eshell-no-numeric-conversions #t)

    (define (eshell/info . args)
      "Run the info command in-frame with the same behavior as command-line `info'.
For example:
  `info'           => goes to top info window
  `info arg1'      => IF arg1 is a file, then visits arg1
  `info arg1'      => OTHERWISE goes to top info window and then menu item arg1
  `info arg1 arg2' => does action for arg1 (either visit-file or menu-item) and
                      then menu item arg2
  etc."
      (let ((file (cond
                   ((not (stringp (car args)))
                    #f)
                   ((file-exists-p (expand-file-name (car args)))
                    (expand-file-name (car args)))
                   ((file-exists-p (concat (expand-file-name (car args)) ".info"))
                    (concat (expand-file-name (car args)) ".info"))
                   (else #f))))
        ;; If the first arg is a file, then go to that file's Top node
        ;; Otherwise, go to the global directory
        (if file
            (begin
              (set! args (cdr args))
              ((*info-find-node-function*) file "Top"))
            ((*info-directory-function*)))
        ;; Treat all remaining args as menu references
        (while (pair? args)
          ((*info-menu-function*) (car args))
          (set! args (cdr args)))))

    (define (eshell-remove-entries files . rest)
      "Remove all of the given FILES, perhaps interactively."
      (let ((toplevel (and (pair? rest) (car rest))))
        (while (pair? files)
          (if (string-match "\\`\\.\\.?\\'"
                            (file-name-nondirectory (car files)))
              (if toplevel
                  (eshell-error "rm: cannot remove `.' or `..'\n"))
              (if (and (file-directory-p (car files))
                       (not (file-symlink-p (car files))))
                  (begin
                    (if (*em-verbose*)
                        (eshell-printn (format-message "rm: removing directory `%s'"
                                                       (car files))))
                    (unless
                        (or (*em-preview*)
                            (and (*em-interactive*)
                                 (not (y-or-n-p
                                       (format-message "rm: remove directory `%s'? "
                                                       (car files))))))
                      (eshell-funcalln delete-directory (car files) #t #t)))
                  (begin
                    (if (*em-verbose*)
                        (eshell-printn (format-message "rm: removing file `%s'"
                                                       (car files))))
                    (unless (or (*em-preview*)
                                (and (*em-interactive*)
                                     (not (y-or-n-p
                                           (format-message "rm: remove `%s'? "
                                                           (car files))))))
                      (eshell-funcalln delete-file (car files) #t)))))
          (set! files (cdr files)))))

    (define (eshell/rm . args)
      "Implementation of rm in Lisp.
This is implemented to call either `delete-file', `kill-buffer',
`kill-process', or `unintern', depending on the nature of the
argument."
      (set! args (flatten-tree args))
      (eshell-eval-using-options
       "rm" args
       '((#\h "help" #f #f "show this usage screen")
         (#\f "force" #f force-removal "force removal")
         (#\i "interactive" #f em-interactive "prompt before any removal")
         (#\n "preview" #f em-preview "don't change anything on disk")
         (#\r "recursive" #f em-recursive
              "remove the contents of directories recursively")
         (#\R #f #f em-recursive "(same)")
         (#\v "verbose" #f em-verbose "explain what is being done")
         :preserve-args
         :external "rm"
         :show-usage
         :usage "[OPTION]... FILE...
Remove (unlink) the FILE(s).")
       (unless em-interactive
         (set! em-interactive (eshell-interactive-query-p
                               (*eshell-rm-interactive-query*))))
       (if (and force-removal em-interactive)
           (set! em-interactive #f))
       (parameterize ((*em-interactive* em-interactive)
                      (*em-preview* em-preview)
                      (*em-recursive* em-recursive)
                      (*em-verbose* em-verbose))
         (while (pair? args)
           (let ((entry (if (stringp (car args))
                            (directory-file-name (car args))
                            (if (number? (car args))
                                (number-to-string (car args))
                                (car args)))))
             (cond
              ((bufferp entry)
               (if em-verbose
                   (eshell-printn (format-message "rm: removing buffer `%s'" entry)))
               (unless (or em-preview
                           (and em-interactive
                                (not (y-or-n-p (format-message
                                                "rm: delete buffer `%s'? "
                                                entry)))))
                 (eshell-funcalln kill-buffer entry)))
              ((eshell-processp entry)
               (if em-verbose
                   (eshell-printn (format-message "rm: killing process `%s'" entry)))
               (unless (or em-preview
                           (and em-interactive
                                (not (y-or-n-p (format-message
                                                "rm: kill process `%s'? "
                                                entry)))))
                 (eshell-funcalln kill-process entry)))
              ((symbolp entry)
               (if em-verbose
                   (eshell-printn (format-message
                                   "rm: uninterning symbol `%s'" entry)))
               (unless
                   (or em-preview
                       (and em-interactive
                            (not (y-or-n-p (format-message
                                            "rm: unintern symbol `%s'? "
                                            entry)))))
                 (eshell-funcalln unintern entry)))
              ((stringp entry)
               ;; -f should silently ignore missing files (bug#15373).
               (unless (and force-removal
                            (not (file-exists-p entry)))
                 (if (and (file-directory-p entry)
                          (not (file-symlink-p entry)))
                     (if (or em-recursive
                             (*eshell-rm-removes-directories*))
                         (if (or em-preview
                                 (not em-interactive)
                                 (y-or-n-p
                                  (format-message "rm: descend into directory `%s'? "
                                                  entry)))
                             (eshell-remove-entries (list entry) #t))
                         (eshell-error (format "rm: %s: is a directory\n" entry)))
                     (eshell-remove-entries (list entry) #t))))))
           (set! args (cdr args))))
       #f))

    (put 'eshell/rm 'eshell-no-numeric-conversions #t)
    (put 'eshell/rm 'eshell-filename-arguments #t)

    (define (eshell/mkdir . args)
      "Implementation of mkdir in Lisp."
      (eshell-eval-using-options
       "mkdir" args
       '((#\h "help" #f #f "show this usage screen")
         (#\p "parents" #f em-parents "make parent directories as needed")
         :external "mkdir"
         :show-usage
         :usage "[OPTION]... DIRECTORY...
Create the DIRECTORY(ies), if they do not already exist.")
       (while (pair? args)
         (eshell-funcalln make-directory (car args) em-parents)
         (set! args (cdr args)))
       #f))

    (put 'eshell/mkdir 'eshell-no-numeric-conversions #t)
    (put 'eshell/mkdir 'eshell-filename-arguments #t)

    (define (eshell/rmdir . args)
      "Implementation of rmdir in Lisp."
      (eshell-eval-using-options
       "rmdir" args
       '((#\h "help" #f #f "show this usage screen")
         :external "rmdir"
         :show-usage
         :usage "[OPTION]... DIRECTORY...
Remove the DIRECTORY(ies), if they are empty.")
       (while (pair? args)
         (eshell-funcalln delete-directory (car args))
         (set! args (cdr args)))
       #f))

    (put 'eshell/rmdir 'eshell-no-numeric-conversions #t)
    (put 'eshell/rmdir 'eshell-filename-arguments #t)

    (define (eshell-shuffle-files command action files target func deep . args)
      "Shuffle around some filesystem entries, using FUNC to do the work."
      (let ((attr-target (eshell-file-attributes target))
            (is-dir (or (file-directory-p target)
                        (and (*em-preview*) (not (*eshell-warn-dot-directories*)))))
            (attr #f))
        (if (and (not (*em-preview*)) (not is-dir)
                 (> (%length files) 1))
            (error "%s: when %s multiple files, last argument must be a directory"
                   command action))
        (while (pair? files)
          (set-car! files (directory-file-name (car files)))
          (cond
           ((string-match "\\`\\.\\.?\\'"
                          (file-name-nondirectory (car files)))
            (if (*eshell-warn-dot-directories*)
                (eshell-error (format "%s: %s: omitting directory\n"
                                      command (car files)))))
           ((and attr-target
                 (or (not (eshell-under-windows-p))
                     (eq? system-type 'ms-dos))
                 (begin (set! attr (eshell-file-attributes (car files))) attr)
                 (file-attribute-inode-number attr-target)
                 (file-attribute-inode-number attr)
                 (file-attribute-device-number attr-target)
                 (file-attribute-device-number attr)
                 (equal? (file-attribute-file-identifier attr-target)
                         (file-attribute-file-identifier attr)))
            (eshell-error (format-message "%s: `%s' and `%s' are the same file\n"
                                          command (car files) target)))
           (else
            (let ((source (car files))
                  (target (if is-dir
                              (expand-file-name
                               (file-name-nondirectory (car files)) target)
                              target))
                  (link #f))
              (if (and (file-directory-p source)
                       (or (not (*no-dereference*))
                           (not (file-symlink-p source)))
                       (not (memq func (list make-symbolic-link
                                             add-name-to-file))))
                  (if (and (eq? func copy-file)
                           (not (*em-recursive*)))
                      (eshell-error (format "%s: %s: omitting directory\n"
                                            command (car files)))
                      (parameterize ((*eshell-warn-dot-directories* #f))
                        (if (and (not deep)
                                 (eq? func rename-file)
                                 (equal? (file-attribute-device-number
                                          (eshell-file-attributes
                                           (file-name-directory
                                            (directory-file-name
                                             (expand-file-name source)))))
                                         (file-attribute-device-number
                                          (eshell-file-attributes
                                           (file-name-directory
                                            (directory-file-name
                                             (expand-file-name target)))))))
                            (apply eshell-funcalln (cons func (cons source (cons target args))))
                            (begin
                              (unless (file-directory-p target)
                                (if (*em-verbose*)
                                    (eshell-printn
                                     (format "%s: making directory %s"
                                             command target)))
                                (unless (*em-preview*)
                                  (eshell-funcalln make-directory target)))
                              (apply eshell-shuffle-files
                                     command action
                                     (mapcar
                                      (lambda (file)
                                        (concat source "/" file))
                                      (directory-files source))
                                     target func #t args)
                              (when (eq? func rename-file)
                                (if (*em-verbose*)
                                    (eshell-printn
                                     (format "%s: deleting directory %s"
                                             command source)))
                                (unless (*em-preview*)
                                  (eshell-funcalln delete-directory source)))))))
                  (begin
                    (if (*em-verbose*)
                        (eshell-printn (format "%s: %s -> %s" command
                                               source target)))
                    (unless (*em-preview*)
                      (if (and (*no-dereference*)
                               (begin (set! link (file-symlink-p source)) link))
                          (begin
                            (apply eshell-funcalln make-symbolic-link
                                   link target
                                   (list (car args)))
                            (if (eq? func rename-file)
                                (if (and (file-directory-p source)
                                         (not (file-symlink-p source)))
                                    (eshell-funcalln delete-directory source)
                                    (eshell-funcalln delete-file source))))
                          (apply eshell-funcalln (cons func (cons source (cons target args)))))))))))
          (set! files (cdr files)))))

    (define (eshell-shorthand-tar-command command args)
      "Rewrite `cp -v dir a.tar.gz' to `tar cvzf a.tar.gz dir'."
      (let* ((archive (car (last args)))
             (tar-args
              (cond-e
               ((string-match "z2" archive) "If")
               ((string-match "gz" archive) "zf")
               ((string-match "\\(az\\|Z\\)" archive) "Zf")
               (else "f"))))
        (if (file-exists-p archive)
            (set! tar-args (concat "u" tar-args))
            (set! tar-args (concat "c" tar-args)))
        (if (*em-verbose*)
            (set! tar-args (concat "v" tar-args)))
        (if (equal? command "mv")
            (set! tar-args (concat "--remove-files -" tar-args)))
        ;; truncate the archive name from the arguments
        (set-cdr! (last args 2) '())
        (throw 'eshell-replace-command
               (eshell-parse-command
                (format "tar %s %s" tar-args archive) args))))

    ;; this is to avoid duplicating code...
    (define (%eshell-mvcpln command action func query-var force-var
                             args force preserve-arg preserve?)
      (let ((len (%length args)))
        (if (or (= len 0)
                (and (= len 1) (not (*eshell-default-target-is-dot*))))
            (error "%s: missing destination file or directory" command))
        (if (= len 1)
            (set! args (nconc args '("."))))
        (set! args (eshell-stringify-list (flatten-tree args)))
        (if (and (not (equal? command "ln"))
                 (string-match (*eshell-tar-regexp*) (car (last args)))
                 (or (> (%length args) 2)
                     (and (file-directory-p (car args))
                          (or (not (*no-dereference*))
                              (not (file-symlink-p (car args)))))))
            (eshell-shorthand-tar-command command args)
            (let ((target (car (last args))))
              (set-cdr! (last args 2) '())
              (let ((extra (if (and (or (*em-interactive*) query-var)
                                    (not force))
                               1
                               (or force force-var))))
                (if preserve?
                    (apply eshell-shuffle-files command action args
                           target func #f extra preserve-arg '())
                    (apply eshell-shuffle-files command action args
                           target func #f (list extra))))))
        #f))

    (define-syntax eshell-mvcpln-template
      (syntax-rules ()
        ((_ command action func query-var force-var args force preserve)
         (%eshell-mvcpln command action func query-var force-var
                         args force preserve #t))
        ((_ command action func query-var force-var args force)
         (%eshell-mvcpln command action func query-var force-var
                         args force #f #f))))

    (define (eshell/mv . args)
      "Implementation of mv in Lisp."
      (eshell-eval-using-options
       "mv" args
       '((#\f "force" #f force
              "remove existing destinations, never prompt")
         (#\i "interactive" #f em-interactive
              "request confirmation if target already exists")
         (#\n "preview" #f em-preview
              "don't change anything on disk")
         (#\v "verbose" #f em-verbose
              "explain what is being done")
         (#f "help" #f #f "show this usage screen")
         :preserve-args
         :external "mv"
         :show-usage
         :usage "[OPTION]... SOURCE DEST
   or: mv [OPTION]... SOURCE... DIRECTORY
Rename SOURCE to DEST, or move SOURCE(s) to DIRECTORY.
[OPTION] DIRECTORY...")
       (parameterize ((*em-interactive* em-interactive)
                      (*em-preview* em-preview)
                      (*em-verbose* em-verbose)
                      (*no-dereference* #t))
         (eshell-mvcpln-template "mv" "moving" rename-file
                                 (eshell-interactive-query-p
                                  *eshell-mv-interactive-query*)
                                 (*eshell-mv-overwrite-files*)
                                 args force))))

    (put 'eshell/mv 'eshell-no-numeric-conversions #t)
    (put 'eshell/mv 'eshell-filename-arguments #t)

    (define (eshell/cp . args)
      "Implementation of cp in Lisp."
      (eshell-eval-using-options
       "cp" args
       '((#\a "archive" #f archive
              "same as -dpR")
         (#\d "no-dereference" #f no-dereference
              "preserve links")
         (#\f "force" #f force
              "remove existing destinations, never prompt")
         (#\i "interactive" #f em-interactive
              "request confirmation if target already exists")
         (#\n "preview" #f em-preview
              "don't change anything on disk")
         (#\p "preserve" #f preserve
              "preserve file attributes if possible")
         (#\r "recursive" #f em-recursive
              "copy directories recursively")
         (#\R #f #f em-recursive
              "as for -r")
         (#\v "verbose" #f em-verbose
              "explain what is being done")
         (#f "help" #f #f "show this usage screen")
         :preserve-args
         :external "cp"
         :show-usage
         :usage "[OPTION]... SOURCE DEST
   or: cp [OPTION]... SOURCE... DIRECTORY
Copy SOURCE to DEST, or multiple SOURCE(s) to DIRECTORY.")
       (if archive
           (begin
             (set! preserve #t)
             (set! no-dereference #t)
             (set! em-recursive #t)))
       (parameterize ((*em-interactive* em-interactive)
                      (*em-preview* em-preview)
                      (*em-verbose* em-verbose)
                      (*em-recursive* em-recursive)
                      (*no-dereference* no-dereference))
         (eshell-mvcpln-template "cp" "copying" copy-file
                                 (eshell-interactive-query-p
                                  *eshell-cp-interactive-query*)
                                 (*eshell-cp-overwrite-files*)
                                 args force preserve))))

    (put 'eshell/cp 'eshell-no-numeric-conversions #t)
    (put 'eshell/cp 'eshell-filename-arguments #t)

    (define (eshell/ln . args)
      "Implementation of ln in Lisp."
      (eshell-eval-using-options
       "ln" args
       '((#\h "help" #f #f "show this usage screen")
         (#\s "symbolic" #f symbolic
              "make symbolic links instead of hard links")
         (#\i "interactive" #f em-interactive
              "request confirmation if target already exists")
         (#\f "force" #f force "remove existing destinations, never prompt")
         (#\n "preview" #f em-preview
              "don't change anything on disk")
         (#\v "verbose" #f em-verbose "explain what is being done")
         :preserve-args
         :external "ln"
         :show-usage
         :usage "[OPTION]... TARGET LINK_NAME
   or: ln [OPTION]... TARGET... DIRECTORY
Create a link to the specified TARGET with LINK_NAME.  If there is more
than one TARGET, the last argument must be a directory;  create links in
DIRECTORY to each TARGET.  Create hard links by default, symbolic links
with `--symbolic'.  When creating hard links, each TARGET must exist.")
       (parameterize ((*em-interactive* em-interactive)
                      (*em-preview* em-preview)
                      (*em-verbose* em-verbose)
                      (*no-dereference* #t))
         (eshell-mvcpln-template "ln" "linking"
                                 (if symbolic
                                     make-symbolic-link
                                     add-name-to-file)
                                 (eshell-interactive-query-p
                                  *eshell-ln-interactive-query*)
                                 (*eshell-ln-overwrite-files*)
                                 args force))))

    (put 'eshell/ln 'eshell-no-numeric-conversions #t)
    (put 'eshell/ln 'eshell-filename-arguments #t)

    (define (eshell/cat . args)
      "Implementation of cat in Lisp.
If in a pipeline, or the file is not a regular file, directory or
symlink, then revert to the system's definition of cat."
      (set! args (eshell-stringify-list (flatten-tree args)))
      (if (or (*eshell-in-pipeline-p*)
              (catch 'special
                (lambda ()
                  (dolist (arg args)
                    (unless (or (and (stringp arg)
                                     (> (%length arg) 0)
                                     (char=? (string-ref arg 0) #\-))
                                (let ((attrs (eshell-file-attributes arg)))
                                  (and attrs
                                       (memv (string-ref (file-attribute-modes attrs) 0)
                                             '(#\d #\l #\-)))))
                      (throw 'special #t)))
                  #f)
                (lambda (key value) value)))
          (let ((ext-cat (eshell-search-path "cat")))
            (if ext-cat
                (throw 'eshell-external (eshell-external-command ext-cat args))
                (if (*eshell-in-pipeline-p*)
                    (error "Eshell's `cat' does not work in pipelines")
                    (error "Eshell's `cat' cannot display one of the files given"))))
          (eshell-eval-using-options
           "cat" args
           '((#\h "help" #f #f "show this usage screen")
             :external "cat"
             :show-usage
             :usage "[OPTION] FILE...
Concatenate FILE(s), or standard input, to standard output.")
           (dolist (file args)
             (if (string=? file "-")
                 (throw 'eshell-external
                        (eshell-external-command "cat" args))))
           (let ((curbuf (current-buffer)))
             (eshell-with-buffered-print
              (dolist (file args)
                (with-temp-buffer
                  (insert-file-contents file)
                  (goto-char (point-min))
                  (while (not (eobp))
                    (let* ((pos (min (+ (point) (*eshell-buffered-print-size*))
                                     (point-max)))
                           (str (buffer-substring (point) pos)))
                      (with-current-buffer curbuf
                        (eshell-buffered-print str))
                      (goto-char pos))))))))))

    (put 'eshell/cat 'eshell-no-numeric-conversions #t)
    (put 'eshell/cat 'eshell-filename-arguments #t)

    ;; special front-end functions for compilation-mode buffers

    (define (eshell-compile command args . rest)
      "Run an external COMMAND with ARGS using a compilation buffer when possible.
COMMAND should be a list of command-line arguments.  By default,
if the command is outputting to the screen and is not part of a
pipeline or subcommand, open an compilation buffer to hold the
results; otherwise, write the output on stdout.

If METHOD is `interactive', always open a compilation buffer.  If
METHOD is `plain', always write to stdout.

MODE, if specified, is the major mode to set in the compilation
buffer (see `compilation-start')."
      (let ((method (and (pair? rest) (car rest)))
            (mode (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (if (and (not (eq? method 'interactive))
                 (or (eq? method 'plain)
                     (*eshell-in-pipeline-p*)
                     (*eshell-in-subcommand-p*)
                     (not (eshell-interactive-output-p))))
            (throw 'eshell-replace-command
                   (eshell-parse-command (concat "*" command) args))
            (compile
             (mapconcat shell-quote-argument
                        (eshell-stringify-list (flatten-tree (cons command args)))
                        " ")
             mode))))

    (define (eshell/compile . args)
      "Run an external COMMAND using a compilation buffer when possible.
See `eshell-compile'."
      (eshell-eval-using-options
       "compile" args
       '((#\m "mode" #t mode "the mode to set in the compilation buffer")
         (#\i "interactive" 'interactive method "always open a compilation buffer")
         (#\p "plain" 'plain method "always write to stdout")
         :usage "[-p | -i] [-m MODE] COMMAND...
Run COMMAND in a compilation buffer when outputting to the screen and
not part of a pipeline or subcommand."
         :parse-leading-options-only)
       (when (stringp mode)
         (set! mode (intern mode)))
       (eshell-compile (car args) (cdr args) method mode)))

    (put 'eshell/compile 'eshell-no-numeric-conversions #t)

    (define (eshell/make . args)
      "Use `compile' to do background makes.
Fallback to standard make when called synchronously."
      (eshell-compile "make" args
                      (unless (*eshell-current-subjob-p*)
                        'plain)))

    (put 'eshell/make 'eshell-no-numeric-conversions #t)

    (define-command (eshell-occur-mode-goto-occurrence)
      "Go to the occurrence the current line describes."
      (interactive)
      (let ((pos (occur-mode-find-occurrence)))
        (pop-to-buffer (marker-buffer pos))
        (goto-char (marker-position pos))))

    (define-command (eshell-occur-mode-mouse-goto event)
      "In Occur mode, go to the occurrence whose line you click on."
      (interactive "e")
      (let ((pos #f))
        (with-current-buffer (window-buffer (posn-window (event-end event)))
          (save-excursion
            (goto-char (posn-point (event-end event)))
            (set! pos (occur-mode-find-occurrence))))
        (pop-to-buffer (marker-buffer pos))
        (goto-char (marker-position pos))))

    (define (eshell-poor-mans-grep args)
      "A poor version of grep that opens every file and uses `occur'.
This eats up memory, since it leaves the buffers open (to speed future
searches), and it's very slow.  But, if your system has no grep
available..."
      (save-selected-window
        (let ((default-dir (default-directory)))
          (with-current-buffer (get-buffer-create "*grep*")
            (let ((inhibit-read-only #t)
                  (default-directory default-dir))
              (parameterize ((*inhibit-read-only* #t))
                (erase-buffer)
                (occur-mode)
                (let ((files (eshell-stringify-list
                              (flatten-tree (cdr args))))
                      (inhibit-redisplay #t)
                      (string #f))
                  (when (car args)
                    (if (get-buffer "*Occur*")
                        (kill-buffer (get-buffer "*Occur*")))
                    (set! string #f)
                    (while (pair? files)
                      (with-current-buffer (find-file-noselect (car files))
                        (save-excursion
                          (ignore-errors
                            (occur (car args))))
                        (if (get-buffer "*Occur*")
                            (with-current-buffer "*Occur*"
                              (set! string (buffer-string))
                              (kill-buffer (current-buffer)))))
                      (if string (insert string))
                      (set! string #f)
                      (set! files (cdr files)))))
                (local-set-key (kbd "<mouse-2>") 'eshell-occur-mode-mouse-goto)
                (local-set-key (kbd "C-c C-c")
                               'eshell-occur-mode-goto-occurrence)
                (local-set-key (kbd "C-m")
                               'eshell-occur-mode-goto-occurrence)
                (local-set-key (kbd "RET") 'eshell-occur-mode-goto-occurrence)
                (pop-to-buffer (current-buffer) #t)
                (goto-char (point-min))
                ;; `resize-temp-buffer-window' is not ported.
                ))))))

    (define (eshell-grep command args . rest)
      "Generic service function for the various grep aliases.
It calls Emacs's grep utility if the command is not redirecting output,
and if it's not part of a command pipeline.  Otherwise, it calls the
external command."
      (let ((maybe-use-occur (and (pair? rest) (car rest))))
        (if (and maybe-use-occur (*eshell-no-grep-available*))
            (eshell-poor-mans-grep args)
            (eshell-compile command (cons "-n" args)
                            (when (*eshell-plain-grep-behavior*)
                              'plain)
                            (*grep-mode-function*)))))

    (define (eshell/grep . args)
      "Use Emacs grep facility instead of calling external grep."
      (eshell-grep "grep" (append '("-H") args) #t))

    (define (eshell/egrep . args)
      "Use Emacs grep facility instead of calling external grep -E."
      (eshell-grep "grep" (append '("-EH") args) #t))

    (define (eshell/fgrep . args)
      "Use Emacs grep facility instead of calling external grep -F."
      (eshell-grep "grep" (append '("-FH") args) #t))

    (define (eshell/agrep . args)
      "Use Emacs grep facility instead of calling external agrep."
      (eshell-grep "agrep" args))

    (define (eshell/rgrep . args)
      "Use Emacs grep facility instead of calling external rgrep."
      (eshell-grep "grep" (append '("-rH") args) #t))

    (define (eshell/glimpse . args)
      "Use Emacs grep facility instead of calling external glimpse."
      (eshell-grep "glimpse" (append '("-z" "-y") args)))

    ;; completions rules for some common UNIX commands

    (define (eshell-complete-host-reference)
      "If there is a host reference, complete it."
      (let ((arg (pcomplete-actual-arg)))
        (when (string-match
               (rx (or string-start (not "$")) "@"
                   (group (* (any "a-z."))) string-end)
               arg)
          (*pcomplete-stub* (substring arg (match-beginning 1)))
          (set!pcomplete-last-completion-raw #t)
          (throw 'pcomplete-completions (pcomplete-read-host-names)))))

    (cl-defun eshell-du-sum-directory (path depth-remaining &rest args
                                       &key print-function show-all
                                       dereference-links only-one-filesystem
                                       seen-files)
      "Summarize PATH, and its member directories."
      (let ((size 0.0))
        (dolist (entry (eshell-directory-files-and-attributes path))
          (unless (or (string-match "\\`\\.\\.?\\'" (car entry))
                      (gethash (file-attribute-file-identifier (cdr entry))
                               seen-files))
            (puthash (file-attribute-file-identifier (cdr entry)) #t seen-files)
            (let* ((file-name (concat path "/" (car entry)))
                   (file-type (file-attribute-type (cdr entry)))
                   (symlink (and (stringp file-type) file-type)))
              (unless (or (and symlink (not dereference-links))
                          (and only-one-filesystem
                               (/= only-one-filesystem
                                   (file-attribute-device-number (cdr entry)))))
                (when symlink
                  (set! file-name symlink))
                (set! size
                      (+ size
                         (if (eq? file-type #t)    ; This is a directory.
                             (apply eshell-du-sum-directory file-name
                                    (if depth-remaining
                                        (- depth-remaining 1)
                                        #f)
                                    args)
                             (let ((file-size (file-attribute-size (cdr entry))))
                               (when show-all
                                 (funcall print-function file-size file-name))
                               file-size))))))))
        (when (or (not depth-remaining)
                  (natnump depth-remaining))
          (funcall print-function size (directory-file-name path)))
        size))

    (define (eshell/du . args)
      "Implementation of \"du\" in Lisp, passing ARGS."
      (let ((original-args args))
        (eshell-eval-using-options
         "du" args
         '((#\a "all" #f show-all
                "write counts for all files, not just directories")
           (#f "block-size" #t block-size
                "use SIZE-byte blocks (i.e., --block-size SIZE)")
           (#\b "bytes" 1 block-size
                "print size in bytes")
           (#\c "total" #f grand-total
                "produce a grand total")
           (#\d "max-depth" #t max-depth
                "display data only this many levels of data")
           (#\h "human-readable" 1024 human-readable
                "print sizes in human readable format")
           (#\H "si" 1000 human-readable
                "likewise, but use powers of 1000 not 1024")
           (#\k "kilobytes" 1024 block-size
                "like --block-size 1024")
           (#\L "dereference" #f dereference-links
                "dereference all symbolic links")
           (#\m "megabytes" 1048576 block-size
                "like --block-size 1048576")
           (#\s "summarize" 0 max-depth
                "display only a total for each argument")
           (#\x "one-file-system" #f only-one-filesystem
                "skip directories on different file systems")
           (#f "help" #f #f
                "show this usage screen")
           :external "du"
           :usage "[OPTION]... FILE...
Summarize disk usage of each FILE, recursively for directories.")
         ;; If possible, use the external "du" command.
         (when-let* (((not (seq-some
                            (lambda (i) (and (stringp i) (file-remote-p i)))
                            args)))
                     (ext-du (eshell-search-path "du")))
           (throw 'eshell-external (eshell-external-command ext-du original-args)))
         (set! block-size (or block-size 1024))
         (when (stringp block-size)
           (set! block-size (string-to-number block-size)))
         (when (stringp max-depth)
           (set! max-depth (string-to-number max-depth)))
         ;; Filesystem support means nothing under MS-Windows.
         (when (eshell-under-windows-p)
           (set! only-one-filesystem #f))
         (let ((size 0.0)
               (seen-files (make-hash-table ':test 'equal))
               (print-function
                (lambda (size name)
                  (let ((size-str (eshell-printable-size size human-readable
                                                         block-size #t)))
                    (eshell-print (concat (string-pad size-str 8) name "\n"))))))
           (dolist (arg (or args '(".")))
             (when only-one-filesystem
               (set! only-one-filesystem
                     (file-attribute-device-number
                      (eshell-file-attributes (file-name-as-directory arg)))))
             (set! size (+ size (eshell-du-sum-directory
                                 (directory-file-name arg) max-depth
                                 ':print-function print-function
                                 ':show-all show-all
                                 ':dereference-links dereference-links
                                 ':only-one-filesystem only-one-filesystem
                                 ':seen-files seen-files))))
           (when grand-total
             (funcall print-function size "total"))))))

    (put 'eshell/du 'eshell-filename-arguments #t)

    (define *eshell-time-start* (make-parameter #f))

    (define (eshell-show-elapsed-time)
      (let ((elapsed (format "%.3f secs\n"
                             (float-time (time-since (*eshell-time-start*))))))
        (set-text-properties 0 (%length elapsed) '(face bold) elapsed)
        (eshell-interactive-print elapsed))
      (remove-hook eshell-post-command-hook eshell-show-elapsed-time #t))

    (define (eshell/time . args)
      "Implementation of \"time\" in Lisp."
      (let ((time-args (copy-alist args))
            (cont #t)
            (last-arg #f))
        (while (and cont (pair? args))
          (if (not (string-match "^-" (car args)))
              (begin
                (if last-arg
                    (set-cdr! last-arg '())
                    (set! args '("")))
                (set! cont #f))
              (begin
                (set! last-arg args)
                (set! args (cdr args)))))
        (eshell-eval-using-options
         "time" args
         '((#\h "help" #f #f "show this usage screen")
           :external "time"
           :show-usage
           :usage "COMMAND...
Show wall-clock time elapsed during execution of COMMAND.")
         (*eshell-time-start* (float-time))
         (add-hook eshell-post-command-hook eshell-show-elapsed-time #f #t)
         ;; after setting
         (throw 'eshell-replace-command
                (eshell-parse-command (car time-args)
                                      (eshell-stringify-list
                                       (flatten-tree (cdr time-args))))))))

    (define (eshell/whoami)
      "Make \"whoami\" Tramp aware."
      (eshell-user-login-name))

    (define (eshell-nil-blank-string string)
      "Return STRING, or nil if STRING contains only blank characters."
      (cond
       ((string-match "[^[:blank:]]" string) string)
       (else #f)))

    (define (eshell/diff . args)
      "Alias \"diff\" to call Emacs `diff' function."
      (let ((orig-args (eshell-stringify-list (flatten-tree args))))
        (if (or (*eshell-plain-diff-behavior*)
                (not (and (eshell-interactive-output-p)
                          (not (*eshell-in-pipeline-p*))
                          (not (*eshell-in-subcommand-p*)))))
            (throw 'eshell-replace-command
                   (eshell-parse-command "*diff" orig-args))
            (begin
              (set! args (append orig-args '()))
              (if (< (%length args) 2)
                  (throw 'eshell-replace-command
                         (eshell-parse-command "*diff" orig-args)))
              (let ((old (car (last args 2)))
                    (new (car (last args))))
                (if (= (%length args) 2)
                    (set! args '())
                    (set-cdr! (last args 3) '()))
                (with-current-buffer
                    (guard (e (else
                               (throw 'eshell-replace-command
                                      (eshell-parse-command "*diff" orig-args))))
                      (diff-no-select
                       old new
                       (eshell-nil-blank-string
                        (eshell-flatten-and-stringify args))))
                  (pop-to-buffer (current-buffer)))))))
      #f)

    (put 'eshell/diff 'eshell-no-numeric-conversions #t)
    (put 'eshell/diff 'eshell-filename-arguments #t)

    (define (eshell/locate . args)
      "Alias \"locate\" to call Emacs `locate' function."
      (if (or (*eshell-plain-locate-behavior*)
              (not (and (eshell-interactive-output-p)
                        (not (*eshell-in-pipeline-p*))
                        (not (*eshell-in-subcommand-p*))))
              (and (stringp (car args))
                   (string-match "^-" (car args))))
          (throw 'eshell-replace-command
                 (eshell-parse-command "*locate" (eshell-stringify-list
                                                  (flatten-tree args))))
          (save-selected-window
            (let ((locate-history-list (list (car args))))
              ((*locate-with-filter-function*)
               (car args) (cadr args))))))

    (put 'eshell/locate 'eshell-no-numeric-conversions #t)

    (define (eshell/occur . args)
      "Alias \"occur\" to call Emacs `occur' function."
      (let ((inhibit-read-only #t))
        (if (> (%length args) 2)
            (error "usage: occur: (REGEXP &optional NLINES)")
            (apply occur args))))

    (put 'eshell/occur 'eshell-no-numeric-conversions #t)

    (define-obsolete-function-alias nil-blank-string
      eshell-nil-blank-string "29.1")
    (define *eshell-diff-window-config* #f)
    (make-obsolete-variable '*eshell-diff-window-config* "no longer used." "30.1")
    (define-obsolete-function-alias eshell-diff-quit ignore "30.1")

    (eshell-register-alias-function! "date" eshell/date 'eshell-unix)
    (eshell-register-alias-function! "basename" eshell/basename 'eshell-unix)
    (eshell-register-alias-function! "dirname" eshell/dirname 'eshell-unix)
    (eshell-register-alias-function! "man" eshell/man 'eshell-unix)
    (eshell-register-alias-function! "info" eshell/info 'eshell-unix)
    (eshell-register-alias-function! "rm" eshell/rm 'eshell-unix)
    (eshell-register-alias-function! "mkdir" eshell/mkdir 'eshell-unix)
    (eshell-register-alias-function! "rmdir" eshell/rmdir 'eshell-unix)
    (eshell-register-alias-function! "mv" eshell/mv 'eshell-unix)
    (eshell-register-alias-function! "cp" eshell/cp 'eshell-unix)
    (eshell-register-alias-function! "ln" eshell/ln 'eshell-unix)
    (eshell-register-alias-function! "cat" eshell/cat 'eshell-unix)
    (eshell-register-alias-function! "compile" eshell/compile 'eshell-unix)
    (eshell-register-alias-function! "make" eshell/make 'eshell-unix)
    (eshell-register-alias-function! "grep" eshell/grep 'eshell-unix)
    (eshell-register-alias-function! "egrep" eshell/egrep 'eshell-unix)
    (eshell-register-alias-function! "fgrep" eshell/fgrep 'eshell-unix)
    (eshell-register-alias-function! "agrep" eshell/agrep 'eshell-unix)
    (eshell-register-alias-function! "rgrep" eshell/rgrep 'eshell-unix)
    (eshell-register-alias-function! "glimpse" eshell/glimpse 'eshell-unix)
    (eshell-register-alias-function! "du" eshell/du 'eshell-unix)
    (eshell-register-alias-function! "time" eshell/time 'eshell-unix)
    (eshell-register-alias-function! "whoami" eshell/whoami 'eshell-unix)
    (eshell-register-alias-function! "diff" eshell/diff 'eshell-unix)
    (eshell-register-alias-function! "locate" eshell/locate 'eshell-unix)
    (eshell-register-alias-function! "occur" eshell/occur 'eshell-unix)
    (eshell-register-alias-function! "compile" eshell/compile 'eshell-unix)))

