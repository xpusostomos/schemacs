(define-library (schemacs eshell em-ls)
  ;; GNU Emacs's `lisp/eshell/em-ls.el' in file order.
  ;;
  ;; Named departures:
  ;;   * Options are starred `define-custom' parameters, read by calling.
  ;;     The dynamic variables `eshell-ls.el' declares with `defvar' and
  ;;     `let`-binds are starred parameters too (`*block-size*',
  ;;     `*insert-func*', ...); `eshell-do-ls' binds the option macro's
  ;;     lexical values into them with `parameterize' before listing.
  ;;   * `eshell-ls-applicable' is a procedure taking FUNC as a procedure
  ;;     rather than a macro evaluating a quoted symbol.
  ;;   * `eshell-ls-filetype-p' and `eshell-ls-applicable' read the mode
  ;;     string with `string-ref' and characters, where Emacs indexes it
  ;;     with `aref' and character-code integers.
  ;;   * The dired integration (`eshell-ls-enable-in-dired',
  ;;     `eshell-ls-disable-in-dired', `eshell-ls-use-in-dired') is
  ;;     placed after `eshell-ls--insert-directory' / `eshell-ls--dired'
  ;;     so the `:set' function of the option sees the procedures when
  ;;     the declaration runs.  `require ''dired' is an import.
  ;;   * `dired' is a command record in this tree, so advice on its
  ;;     module variable does not change what the command table's record
  ;;     runs; only `insert-directory''s advice is live.  Named gap.
  ;;   * `file-truename', `file-relative-name', `expand-file-name',
  ;;     `file-name-directory' and friends are from files/fileio as
  ;;     elsewhere.
  ;;   * `em-ls' registers `eshell/ls' in the Eshell alias registry
  ;;     (there is no function obarray).
  ;;   * `eshell-ls--insert-directory' disables font-lock through
  ;;     `font-lock-mode' and `set!font-lock-defaults!' (no dynamic
  ;;     `font-lock-mode' variable let-binding is carried).

  (import
    (scheme base)
    (only (guile) while make-list ceiling set-car! set-cdr! caddr)
    (only (schemacs custom) define-custom defgroup custom-set-default)
    (only (schemacs core syntax-macros) dolist cond-e when-e)
    (only (schemacs core cl-macs) cl-assert)
    (only (schemacs core cl-seq) cl-remove-if)
    (only (schemacs data) atom aref aset stringp /=)
    (only (schemacs fns)
          %length %substring concat mapcar nconc nreverse nth nthcdr
          string-lessp sort)
    (only (schemacs subr) split-string user-error)
    (only (schemacs editfns)
          format point point-min buffer-string insert save-excursion goto-char
          forward-line)
    (only (schemacs search) string-match match-string)
    (only (schemacs textprop) add-text-properties set-text-properties)
    (only (schemacs faces) defface)
    (only (schemacs buffer)
          default-directory call-with-buffer-local with-current-buffer
          current-buffer *inhibit-read-only*)
    (only (schemacs marker) copy-marker)
    (only (schemacs command) define-command)
    (only (schemacs eval) funcall)
    (only (schemacs floatfns) float)
    (only (schemacs timefns)
          decode-time format-time-string time-less-p)
    (only (schemacs simple) decoded-time-year)
    (only (schemacs fileio)
          file-name-directory file-name-nondirectory directory-file-name
          find-file-name-handler
          expand-file-name file-exists-p file-directory-p file-name-absolute-p file-user-uid
          file-readable-p file-writable-p file-executable-p
          directory-file-name)
    (only (schemacs files)
          file-name-extension file-truename file-relative-name
          insert-directory insert-directory-wildcard-in-dir-p)
    (only (schemacs diredc)
          file-attributes
          file-attribute-modes file-attribute-size
          file-attribute-link-number file-attribute-user-id
          file-attribute-group-id file-attribute-access-time
          file-attribute-modification-time
          file-attribute-status-change-time)
    (only (schemacs dired)
          dired dired-read-dir-and-switches dired-goto-next-file
          dired-directory)
    (only (schemacs core nadvice) advice-add advice-remove)
    (only (schemacs symbol-props) put)
    (only (schemacs font-core) font-lock-mode)
    (only (schemacs font-lock) set!font-lock-defaults!)
    (only (schemacs frame) window-body-width)
    (only (schemacs eshell esh-util)
          eshell-printable-size eshell-user-login-name eshell-substring
          eshell-directory-files-and-attributes eshell-current-ange-uids
          eshell-file-attributes eshell-under-windows-p
          eshell-register-alias-function!)
    (only (schemacs eshell esh-opt) eshell-eval-using-options)
    (only (schemacs eshell esh-proc)
          *eshell-in-pipeline-p* *eshell-current-subjob-p*)
    (only (schemacs eshell esh-io)
          *eshell-current-handles* eshell-buffered-print
          eshell-with-buffered-print eshell-error)
    (only (schemacs eshell esh-cmd)
          eshell-set-exit-info)
    (only (schemacs eshell esh-module) eshell-using-module)
    (only (schemacs eshell em-glob)
          eshell-extended-glob eshell-glob-regexp
          *eshell-error-if-no-glob* *eshell-glob-splice-results*))

  (export
   eshell-ls-enable-in-dired eshell-ls-disable-in-dired
   *eshell-ls-date-format* *eshell-ls-initial-args*
   *eshell-ls-dired-initial-args* *eshell-ls-use-in-dired*
   *eshell-ls-default-blocksize* *eshell-ls-exclude-regexp*
   *eshell-ls-exclude-hidden* *eshell-ls-use-colors*
   *eshell-ls-archive-regexp* *eshell-ls-backup-regexp*
   *eshell-ls-product-regexp* *eshell-ls-clutter-regexp*
   *eshell-ls-highlight-alist*
   eshell-ls-filetype-p eshell-ls-applicable
   eshell-ls--expand-wildcards eshell-ls--insert-directory
   eshell-ls--dired
   eshell/ls eshell-do-ls
   eshell-ls-printable-size eshell-ls-size-string eshell-ls-annotate
   eshell-ls-file eshell-ls-dir eshell-ls-compare-entries
   eshell-ls-sort-entries eshell-ls-files eshell-ls-entries
   eshell-ls-find-column-widths eshell-ls-find-column-lengths
   eshell-ls-decorated-name em-ls-unload-function
   *block-size* *dereference-links* *dir-literal* *error-func*
   *human-readable* *ignore-pattern* *insert-func* *listing-style*
   *numeric-uid-gid* *reverse-list* *show-all* *show-almost-all*
   *show-recursive* *show-size* *sort-method* *dired-flag*)

  (begin

    (defgroup eshell-ls ()
      "This module implements the \"ls\" utility fully in Lisp.
If it is passed any unrecognized command switches, it will revert
to the operating system's version.  This version of \"ls\" uses
text properties to colorize its output based on the setting of
`eshell-ls-use-colors'."
      :tag "Implementation of `ls' in Lisp"
      :group 'eshell-module)

    ;; The dynamic option variables (`defvar ... nil' in Emacs).
    (define *block-size* (make-parameter #f))
    (define *dereference-links* (make-parameter #f))
    (define *dir-literal* (make-parameter #f))
    (define *error-func* (make-parameter #f))
    (define *human-readable* (make-parameter #f))
    (define *ignore-pattern* (make-parameter #f))
    (define *insert-func* (make-parameter #f))
    (define *listing-style* (make-parameter #f))
    (define *numeric-uid-gid* (make-parameter #f))
    (define *reverse-list* (make-parameter #f))
    (define *show-all* (make-parameter #f))
    (define *show-almost-all* (make-parameter #f))
    (define *show-recursive* (make-parameter #f))
    (define *show-size* (make-parameter #f))
    (define *sort-method* (make-parameter #f))
    (define *dired-flag* (make-parameter #f))

    (define-custom *eshell-ls-date-format* "%Y-%m-%d"
      "How to display time information in `eshell-ls-file'.
This is passed to `format-time-string' as a format string.
To display the date using the current locale, use \"%b %e\"."
      :version "24.1"
      :type 'string)

    (define-custom *eshell-ls-initial-args* '()
      "If non-nil, this list of args is included before any call to `ls'.
This is useful for enabling human-readable format (-h), for example."
      :type '(repeat :tag "Arguments" string))

    (define-custom *eshell-ls-dired-initial-args* '()
      "If non-nil, args is included before any call to `ls' in Dired.
This is useful for enabling human-readable format (-h), for example."
      :type '(repeat :tag "Arguments" string))

    (define-custom *eshell-ls-default-blocksize* 1024
      "The default blocksize to use when display file sizes with -s."
      :type 'integer)

    (define-custom *eshell-ls-exclude-regexp* #f
      "Unless -a is specified, files matching this regexp will not be shown."
      :type '(choice regexp (const nil)))

    (define-custom *eshell-ls-exclude-hidden* #t
      "Unless -a is specified, files beginning with . will not be shown.
Using this boolean, instead of `eshell-ls-exclude-regexp', is both
faster and conserves more memory."
      :type 'boolean)

    (define-custom *eshell-ls-use-colors* #t
      "If non-nil, use colors in file listings."
      :type 'boolean)

    (defface 'eshell-ls-directory
      '((#t :inherit font-lock-function-name-face))
      "The face used for highlighting directories."
      ':version "29.1")

    (defface 'eshell-ls-symlink
      '((#t :inherit font-lock-keyword-face))
      "The face used for highlighting symbolic links."
      ':version "29.1")

    (defface 'eshell-ls-executable
      '((((class color) (background light)) :foreground "ForestGreen" :weight bold)
        (((class color) (background dark)) :foreground "Green" :weight bold))
      "The face used for highlighting executables (not directories, though).")

    (defface 'eshell-ls-readonly
      '((((class color) (background light)) :foreground "Brown")
        (((class color) (background dark)) :foreground "Pink"))
      "The face used for highlighting read-only files.")

    (defface 'eshell-ls-unreadable
      '((((class color) (background light)) :foreground "Grey30")
        (((class color) (background dark)) :foreground "DarkGrey"))
      "The face used for highlighting unreadable files.")

    (defface 'eshell-ls-special
      '((((class color) (background light)) :foreground "Magenta" :weight bold)
        (((class color) (background dark)) :foreground "Magenta" :weight bold))
      "The face used for highlighting non-regular files.")

    (defface 'eshell-ls-missing
      '((((class color) (background light)) :foreground "Red" :weight bold)
        (((class color) (background dark)) :foreground "Red" :weight bold))
      "The face used for highlighting non-existent file names.")

    (define-custom *eshell-ls-archive-regexp*
      (concat "\\.\\(t\\(a[rz]\\|gz\\)\\|arj\\|lzh\\|"
              "zip\\|[zZ]\\|gz\\|bz2\\|xz\\|deb\\|rpm\\)\\'")
      "A regular expression that matches names of file archives.
This typically includes both traditional archives and compressed
files."
      :version "24.1"                    ; added xz
      :type 'regexp)

    (defface 'eshell-ls-archive
      '((((class color) (background light)) :foreground "Orchid" :weight bold)
        (((class color) (background dark)) :foreground "Orchid" :weight bold))
      "The face used for highlighting archived and compressed file names.")

    (define-custom *eshell-ls-backup-regexp*
      "\\(\\`\\.?#\\|\\(\\.bak\\|~\\)\\'\\)"
      "A regular expression that matches names of backup files."
      :type 'regexp)

    (defface 'eshell-ls-backup
      '((((class color) (background light)) :foreground "OrangeRed")
        (((class color) (background dark)) :foreground "LightSalmon"))
      "The face used for highlighting backup file names.")

    (define-custom *eshell-ls-product-regexp*
      "\\.\\(elc\\|o\\(bj\\)?\\|a\\|lib\\|res\\)\\'"
      "A regular expression that matches names of product files.
Products are files that get generated from a source file, and hence
ought to be recreatable if they are deleted."
      :type 'regexp)

    (defface 'eshell-ls-product
      '((((class color) (background light)) :foreground "OrangeRed")
        (((class color) (background dark)) :foreground "LightSalmon"))
      "The face used for highlighting files that are build products.")

    (define-custom *eshell-ls-clutter-regexp*
      "\\(^texput\\.log\\|^core\\)\\'"
      "A regular expression that matches names of junk files.
These are mainly files that get created for various reasons, but don't
really need to stick around for very long."
      :type 'regexp)

    (defface 'eshell-ls-clutter
      '((((class color) (background light)) :foreground "OrangeRed" :weight bold)
        (((class color) (background dark)) :foreground "OrangeRed" :weight bold))
      "The face used for highlighting junk file names.")

    (define (eshell-ls-filetype-p attrs type)
      "Test whether ATTRS specifies a file of type TYPE."
      (if (file-attribute-modes attrs)
          (char=? (string-ref (file-attribute-modes attrs) 0) type)
          #f))

    (define (eshell-ls-applicable attrs index func file)
      "Test whether, for ATTRS, the user can do what corresponds to INDEX.
ATTRS is a string of file modes.  See `file-attributes'.
If we cannot determine the answer using ATTRS (e.g., if we need
to know what group the user is in), compute the return value by
calling FUNC with FILE as an argument."
      (let ((owner (file-attribute-user-id attrs))
            (modes (file-attribute-modes attrs)))
        (cond-e
         ((cond-e
           ((number? owner)
            (= owner (file-user-uid)))
           ((string? owner)
            (or (string=? owner (or (eshell-user-login-name) ""))
                (member owner (or (eshell-current-ange-uids) '()))))
           (else #f))
          ;; The user owns this file.
          (not (char=? (string-ref modes index) #\-)))
         ((char=? (string-ref modes (+ index 3))
                  (string-ref modes (+ index 6)))
          ;; If the "group" and "other" fields give identical
          ;; results, use that.
          (not (char=? (string-ref modes (+ index 3)) #\-)))
         (else
          ;; Otherwise call FUNC.
          (funcall func file)))))

    (define-custom *eshell-ls-highlight-alist* '()
      "This alist correlates test functions to color.
The format of the members of this alist is

  (TEST-SEXP . FACE)

If TEST-SEXP evals to non-nil, that face will be used to highlight the
name of the file.  The first match wins.  `file' and `attrs' are in
scope during the evaluation of TEST-SEXP."
      :type '(repeat (cons function face)))

    (define (eshell-ls--expand-wildcards file)
      "Expand the shell wildcards in FILE if any."
      (if (and (atom file)
               (not (file-exists-p file)))
          (parameterize ((*eshell-error-if-no-glob* #t)
                         (*eshell-glob-splice-results* #t))
            (mapcar (lambda (f) (file-relative-name f))
                    (eshell-extended-glob file)))
          (list (file-relative-name file))))

    (define (eshell-ls--insert-directory orig-fun file switches . rest)
      "Insert directory listing for FILE, formatted according to SWITCHES.
Leaves point after the inserted text.
SWITCHES may be a string of options, or a list of strings.
Optional third arg WILDCARD means treat FILE as shell wildcard.
Optional fourth arg FULL-DIRECTORY-P means file is a directory and
switches do not contain `d', so that a full listing is expected.

This version of the function uses `eshell/ls'.  If any of the switches
passed are not recognized, the operating system's version will be used
instead."
      (let ((wildcard (and (pair? rest) (car rest)))
            (full-directory-p (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (if (not (*eshell-ls-use-in-dired*))
            (funcall orig-fun file switches wildcard full-directory-p)
            (let ((handler (find-file-name-handler file 'insert-directory)))
              (if handler
                  (funcall handler 'insert-directory file switches
                           wildcard full-directory-p)
                  (begin
                    (if (stringp switches)
                        (set! switches (split-string switches)))
                    (parameterize ((*eshell-current-handles* #f)
                                   (*eshell-current-subjob-p* #f))
                      ;; use the fancy highlighting in `eshell-ls' rather than font-lock
                      (when (*eshell-ls-use-colors*)
                        (font-lock-mode -1)
                        (set!font-lock-defaults! #f))
                      (let* ((insert-func insert)
                             (error-func insert)
                             (target (eshell-ls--expand-wildcards file))
                             (switches
                              (append (or (*eshell-ls-dired-initial-args*) '())
                                      (if (or (pair? (dired-directory)) wildcard)
                                          (list "-d")
                                          '())
                                      switches)))
                        (parameterize ((*insert-func* insert-func)
                                       (*error-func* error-func))
                          (eshell-do-ls (nconc switches (list target))))))))))))

    (define-command (eshell-ls--dired orig-fun dir-or-list . rest)
      "Advice for `dired' when `eshell-ls-use-in-dired' is non-nil."
      (interactive (dired-read-dir-and-switches ""))
      (let ((switches (and (pair? rest) (car rest))))
        (if (pair? dir-or-list)
            (funcall orig-fun dir-or-list switches)
            (let ((dir-wildcard (insert-directory-wildcard-in-dir-p
                                 (expand-file-name dir-or-list))))
              (if (not dir-wildcard)
                  (funcall orig-fun dir-or-list switches)
                  (let ((dir (car dir-wildcard)))
                    (call-with-buffer-local
                     'default-directory dir
                     (lambda ()
                       (let ((files (eshell-extended-glob (cdr dir-wildcard))))
                         (if files
                             (let ((buf
                                    (parameterize ((*inhibit-read-only* #t))
                                      (if switches
                                          (apply orig-fun (cons dir files) (list switches))
                                          (apply orig-fun (cons dir files))))))
                               (with-current-buffer buf
                                 (save-excursion
                                   (goto-char (point-min))
                                   (dired-goto-next-file)
                                   (forward-line 0)
                                   (insert "  wildcard " (cdr dir-wildcard) "\n"))))
                             (user-error "No files matching regexp")))))))))))

    (define (eshell-ls-enable-in-dired)
      "Use `eshell-ls' to read directories in Dired."
      (advice-add 'insert-directory ':around eshell-ls--insert-directory)
      (advice-add 'dired ':around eshell-ls--dired))

    (define (eshell-ls-disable-in-dired)
      "Stop using `eshell-ls' to read directories in Dired."
      (advice-remove 'insert-directory eshell-ls--insert-directory)
      (advice-remove 'dired eshell-ls--dired))

    (define-custom *eshell-ls-use-in-dired* #f
      "If non-nil, use `eshell-ls' to read directories in Dired.
Changing this without using customize has no effect."
      :set (lambda (symbol value)
             (if value
                 (eshell-ls-enable-in-dired)
                 (eshell-ls-disable-in-dired))
             (custom-set-default symbol value))
      :type 'boolean
      :require 'em-ls)

    (define (eshell/ls . args)
      "An alias version of `eshell-do-ls'."
      (eshell-with-buffered-print
       (parameterize ((*insert-func* eshell-buffered-print)
                      (*error-func* (lambda (s)
                                      (eshell-error s)
                                      (eshell-set-exit-info 2))))
         (apply eshell-do-ls args))))

    (put 'eshell/ls 'eshell-no-numeric-conversions #t)
    (put 'eshell/ls 'eshell-filename-arguments #t)

    (define (eshell-do-ls . args)
      "Implementation of \"ls\" in Lisp, passing ARGS."
      ;; Process the command arguments, and begin listing files.
      (eshell-eval-using-options
       "ls" (if (pair? (*eshell-ls-initial-args*))
                (list (*eshell-ls-initial-args*) args)
                args)
       '((#\a "all" #f show-all
              "do not ignore entries starting with .")
         (#\A "almost-all" #f show-almost-all
              "do not list implied . and ..")
         (#\c #f by-ctime sort-method
              "sort by last status change time")
         (#\d "directory" #f dir-literal
              "list directory entries instead of contents")
         (#\k "kilobytes" 1024 block-size
              "using 1024 as the block size")
         (#\h "human-readable" 1024 human-readable
              "print sizes in human readable format")
         (#\H "si" 1000 human-readable
              "likewise, but use powers of 1000 not 1024")
         (#\I "ignore" #t ignore-pattern
              "do not list implied entries matching pattern")
         (#\l #f long-listing listing-style
              "use a long listing format")
         (#\n "numeric-uid-gid" #f numeric-uid-gid
              "list numeric UIDs and GIDs instead of names")
         (#\r "reverse" #f reverse-list
              "reverse order while sorting")
         (#\s "size" #f show-size
              "print size of each file, in blocks")
         (#\t #f by-mtime sort-method
              "sort by modification time")
         (#\u #f by-atime sort-method
              "sort by last access time")
         (#\x #f by-lines listing-style
              "list entries by lines instead of by columns")
         (#\C #f by-columns listing-style
              "list entries by columns")
         (#\L "dereference" #f dereference-links
              "list entries pointed to by symbolic links")
         (#\R "recursive" #f show-recursive
              "list subdirectories recursively")
         (#\S #f by-size sort-method
              "sort by file size")
         (#\U #f unsorted sort-method
              "do not sort; list entries in directory order")
         (#\X #f by-extension sort-method
              "sort alphabetically by entry extension")
         (#\1 #f single-column listing-style
              "list one file per line")
         (#f "dired" #f dired-flag
              "Here for compatibility with GNU ls.")
         (#f "help" #f #f
              "show this usage display")
         :external "ls"
         :usage "[OPTION]... [FILE]...
List information about the FILEs (the current directory by default).
Sort entries alphabetically across.")
       ;; setup some defaults, based on what the user selected
       (if (not block-size)
           (set! block-size (*eshell-ls-default-blocksize*)))
       (if (not listing-style)
           (set! listing-style 'by-columns))
       (if (null? args)
           (set! args (list ".")))
       (let ((eshell-ls-exclude-regexp (*eshell-ls-exclude-regexp*)))
         (when ignore-pattern
           (if (not (eshell-using-module 'eshell-glob))
               (error (concat "-I option requires that `eshell-glob'"
                              " be a member of `eshell-modules-list'")))
           (set-text-properties 0 (%length ignore-pattern) '() ignore-pattern)
           (set! eshell-ls-exclude-regexp
                 (if eshell-ls-exclude-regexp
                     (concat "\\(" eshell-ls-exclude-regexp "\\|"
                             (eshell-glob-regexp ignore-pattern) "\\)")
                     (eshell-glob-regexp ignore-pattern))))
         ;; list the files!
         (parameterize ((*block-size* block-size)
                        (*dereference-links* dereference-links)
                        (*dir-literal* dir-literal)
                        (*human-readable* human-readable)
                        (*ignore-pattern* ignore-pattern)
                        (*listing-style* listing-style)
                        (*numeric-uid-gid* numeric-uid-gid)
                        (*reverse-list* reverse-list)
                        (*show-all* show-all)
                        (*show-almost-all* show-almost-all)
                        (*show-recursive* show-recursive)
                        (*show-size* show-size)
                        (*sort-method* sort-method)
                        (*dired-flag* dired-flag)
                        (*eshell-ls-exclude-regexp* eshell-ls-exclude-regexp))
           (eshell-ls-entries
            (mapcar (lambda (arg)
                      (cons (if (and (eshell-under-windows-p)
                                     (file-name-absolute-p arg))
                                (expand-file-name arg)
                                arg)
                            (eshell-file-attributes
                             arg (if numeric-uid-gid 'integer 'string))))
                    args)
            #t (expand-file-name (default-directory)))))))

    (define (eshell-ls-printable-size filesize . rest)
      "Return a printable FILESIZE."
      (let ((by-blocksize (and (pair? rest) (car rest))))
        (eshell-printable-size filesize (*human-readable*)
                               (and by-blocksize (*block-size*))
                               (*eshell-ls-use-colors*))))

    (define (eshell-ls-size-string attrs size-width)
      "Return the size string for ATTRS length, using SIZE-WIDTH."
      (let* ((str (eshell-ls-printable-size (file-attribute-size attrs) #t))
             (len (%length str)))
        (if (< len size-width)
            (concat (make-string (- size-width len) #\space) str)
            str)))

    (define (eshell-ls-annotate fileinfo)
      "Given a FILEINFO object, return a resolved, decorated FILEINFO.
This means resolving any symbolic links, determining what face the
name should be displayed as, etc.  Think of it as cooking a FILEINFO."
      (if (not (and (stringp (cadr fileinfo))
                    (or (*dereference-links*)
                        (eq? (*listing-style*) 'long-listing))))
          (set-car! fileinfo (eshell-ls-decorated-name fileinfo))
          (let ((dir #f) (attr #f))
            (if (not (file-name-absolute-p (cadr fileinfo)))
                (set! dir (file-truename
                           (file-name-directory
                            (expand-file-name (car fileinfo))))))
            (set! attr
                  (eshell-file-attributes
                   (let ((target (if dir
                                     (expand-file-name (cadr fileinfo) dir)
                                     (cadr fileinfo))))
                     (if (*dereference-links*)
                         (file-truename target)
                         target))))
            (if (or (*dereference-links*)
                    (string-match "^\\.\\.?$" (car fileinfo)))
                (begin
                  (set-cdr! fileinfo attr)
                  (set-car! fileinfo (eshell-ls-decorated-name fileinfo)))
                (begin
                  (cl-assert (eq? (*listing-style*) 'long-listing))
                  (set-car! fileinfo
                            (concat (eshell-ls-decorated-name fileinfo) " -> "
                                    (eshell-ls-decorated-name
                                     (cons (cadr fileinfo) attr))))))))
      fileinfo)

    (define (eshell-ls-file fileinfo . rest)
      "Output FILEINFO in long format.
FILEINFO may be a string, or a cons cell whose car is the
filename and whose cdr is the list of file attributes."
      (let ((size-width (and (pair? rest) (car rest)))
            (copy-fileinfo (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (if (not (cdr fileinfo))
            ((*error-func*) (format "%s: No such file or directory\n"
                                    (car fileinfo)))
            (begin
              (set! fileinfo
                    (eshell-ls-annotate (if copy-fileinfo
                                            (cons (car fileinfo)
                                                  (cdr fileinfo))
                                            fileinfo)))
              (let ((file (car fileinfo))
                    (attrs (cdr fileinfo)))
                (if (not (eq? (*listing-style*) 'long-listing))
                    (if (*show-size*)
                        ((*insert-func*) (eshell-ls-size-string attrs size-width)
                         " " file "\n")
                        ((*insert-func*) file "\n"))
                    (let ((line
                           (concat
                            (if (*show-size*)
                                (concat (eshell-ls-size-string attrs size-width) " ")
                                "")
                            (format
                             (if (*numeric-uid-gid*)
                                 "%s%4d %-8s %-8s "
                                 "%s%4d %-14s %-8s ")
                             (or (file-attribute-modes attrs) "??????????")
                             (or (file-attribute-link-number attrs) 0)
                             (or (let ((user (file-attribute-user-id attrs)))
                                   (and (stringp user)
                                        (eshell-substring user 14)))
                                 (file-attribute-user-id attrs)
                                 "")
                             (or (let ((group (file-attribute-group-id attrs)))
                                   (and (stringp group)
                                        (eshell-substring group 8)))
                                 (file-attribute-group-id attrs)
                                 ""))
                            (let* ((str (eshell-ls-printable-size
                                         (file-attribute-size attrs)))
                                   (len (%length str)))
                              ;; Let file sizes shorter than 9 align neatly.
                              (if (< len (or size-width 8))
                                  (concat (make-string
                                           (- (or size-width 8) len) #\space)
                                          str)
                                  str))
                            " " (format-time-string
                                 (concat
                                  (*eshell-ls-date-format*) " "
                                  (if (= (decoded-time-year (decode-time))
                                         (decoded-time-year
                                          (decode-time
                                           (nth (cond
                                                 ((eq? (*sort-method*) 'by-atime) 4)
                                                 ((eq? (*sort-method*) 'by-ctime) 6)
                                                 (else 5))
                                                attrs))))
                                      "%H:%M"
                                      " %Y"))
                                 (nth (cond
                                       ((eq? (*sort-method*) 'by-atime) 4)
                                       ((eq? (*sort-method*) 'by-ctime) 6)
                                       (else 5))
                                      attrs))
                                 " ")))
                      ((*insert-func*) line file "\n"))))))))

    (define (eshell-ls-dir dirinfo . rest)
      "Output the entries in DIRINFO.
If INSERT-NAME is non-nil, the name of DIRINFO will be output.  If
ROOT-DIR is also non-nil, and a directory name, DIRINFO will be output
relative to that directory."
      (let ((insert-name (and (pair? rest) (car rest)))
            (root-dir (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (size-width (and (pair? rest) (pair? (cdr rest))
                             (pair? (cddr rest)) (caddr rest))))
        (let ((dir (car dirinfo)))
          (if (not (cdr dirinfo))
              ((*error-func*) (format "%s: No such file or directory\n" dir))
              (if (*dir-literal*)
                  (eshell-ls-file dirinfo size-width)
                  (begin
                    (if insert-name
                        ((*insert-func*)
                         (eshell-ls-decorated-name
                          (cons (concat
                                 (if root-dir
                                     (file-relative-name dir root-dir)
                                     (expand-file-name dir)))
                                (cdr dirinfo)))
                         ":\n"))
                    (let ((entries
                           (eshell-directory-files-and-attributes
                            dir #f (and (not (or (*show-all*) (*show-almost-all*)))
                                        (*eshell-ls-exclude-hidden*)
                                        "\\`[^.]")
                            #t
                            ;; Asking for UID and GID as
                            ;; strings saves another syscall
                            ;; later when we are going to
                            ;; display user and group names.
                            (if (*numeric-uid-gid*) 'integer 'string))))
                      (when (and (*show-almost-all*)
                                 (not (*show-all*)))
                        (set! entries
                              (cl-remove-if
                               (lambda (entry)
                                 (member (car entry) '("." "..")))
                               entries)))
                      (when (and (not (or (*show-all*) (*show-almost-all*)))
                                 (*eshell-ls-exclude-regexp*))
                        (while (and (pair? entries)
                                    (string-match (*eshell-ls-exclude-regexp*)
                                                  (caar entries)))
                          (set! entries (cdr entries)))
                        (let ((e entries))
                          (while (and (pair? e) (pair? (cdr e)))
                            (if (string-match (*eshell-ls-exclude-regexp*)
                                              (car (cadr e)))
                                (set-cdr! e (cddr e))
                                (set! e (cdr e))))))
                      (when (or (eq? (*listing-style*) 'long-listing) (*show-size*))
                        (let ((total 0.0))
                          (set! size-width 0)
                          (dolist (e entries)
                            (if (file-attribute-size (cdr e))
                                (begin
                                  (set! total (+ total (file-attribute-size (cdr e))))
                                  (set! size-width
                                        (max size-width
                                             (%length (eshell-ls-printable-size
                                                       (file-attribute-size (cdr e))
                                                       (not
                                                        ;; If we are under -l, count length
                                                        ;; of sizes in bytes, not in blocks.
                                                        (eq? (*listing-style*) 'long-listing)))))))))
                          ((*insert-func*) "total "
                                           (eshell-ls-printable-size total #t) "\n")))
                      (call-with-buffer-local
                       'default-directory (expand-file-name dir)
                       (lambda ()
                         (if (*show-recursive*)
                             (eshell-ls-entries
                              (let ((e entries) (good-entries (list #t)))
                                (while (pair? e)
                                  (unless (let ((len (%length (caar e))))
                                            (and (char=? (string-ref (caar e) 0) #\.)
                                                 (or (= len 1)
                                                     (and (= len 2)
                                                          (char=? (string-ref (caar e) 1) #\.)))))
                                    (set! good-entries
                                          (nconc good-entries (list (car e)))))
                                  (set! e (cdr e)))
                                (cdr good-entries))
                              #f root-dir)
                             (eshell-ls-files (eshell-ls-sort-entries entries)
                                              size-width)))))))))))

    (define (eshell-ls-compare-entries l r inx func)
      "Compare the time of two files, L and R, the attribute indexed by INX."
      (let ((lt (nth inx (cdr l)))
            (rt (nth inx (cdr r))))
        (if (equal? lt rt)
            (string-lessp (directory-file-name (car l))
                          (directory-file-name (car r)))
            (funcall func rt lt))))

    (define (eshell-ls-sort-entries entries)
      "Sort the given ENTRIES, which may be files, directories or both.
In Eshell's implementation of ls, ENTRIES is always reversed."
      (if (eq? (*sort-method*) 'unsorted)
          (nreverse entries)
          (sort entries
                (lambda (l r)
                  (let ((result
                         (cond
                          ((eq? (*sort-method*) 'by-atime)
                           (eshell-ls-compare-entries l r 4 time-less-p))
                          ((eq? (*sort-method*) 'by-mtime)
                           (eshell-ls-compare-entries l r 5 time-less-p))
                          ((eq? (*sort-method*) 'by-ctime)
                           (eshell-ls-compare-entries l r 6 time-less-p))
                          ((eq? (*sort-method*) 'by-size)
                           (eshell-ls-compare-entries l r 7 <))
                          ((eq? (*sort-method*) 'by-extension)
                           (let ((lx (file-name-extension
                                      (directory-file-name (car l))))
                                 (rx (file-name-extension
                                      (directory-file-name (car r)))))
                             (cond
                              ((or (and (not lx) (not rx))
                                   (equal? lx rx))
                               (string-lessp (directory-file-name (car l))
                                             (directory-file-name (car r))))
                              ((not lx) #t)
                              ((not rx) #f)
                              (else
                               (string-lessp lx rx)))))
                          (else
                           (string-lessp (directory-file-name (car l))
                                         (directory-file-name (car r)))))))
                    (if (*reverse-list*)
                        (not result)
                        result))))))

    (define (eshell-ls-files files . rest)
      "Output a list of FILES.
Each member of FILES is either a string or a cons cell of the form
\(FILE .  ATTRS)."
      ;; Mimic behavior of coreutils ls, which lists a single file per
      ;; line when output is not a tty.  Exceptions: if -x was supplied,
      ;; or if we are the _last_ command in a pipeline.
      ;; FIXME Not really the same since not testing output destination.
      (let ((size-width (and (pair? rest) (car rest)))
            (copy-fileinfo (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (if (or (and (*eshell-in-pipeline-p*)
                     (not (eq? (*eshell-in-pipeline-p*) 'last))
                     (not (eq? (*listing-style*) 'by-lines)))
                (memq (*listing-style*) '(long-listing single-column)))
            (dolist (file files)
              (if file
                  (eshell-ls-file file size-width copy-fileinfo)))
            (let ((f files)
                  (last-f #f)
                  (display-files '()))
              (while (pair? f)
                (if (cdar f)
                    (begin
                      (set! last-f f)
                      (set! f (cdr f)))
                    (begin
                      ((*error-func*)
                       (format "%s: No such file or directory\n" (caar f)))
                      (if (eq? f files)
                          (begin
                            (set! files (cdr files))
                            (set! f files))
                          (if (not (pair? (cdr f)))
                              (begin
                                (set-cdr! last-f '())
                                (set! f #f))
                              (begin
                                (set-car! f (cadr f))
                                (set-cdr! f (cddr f))))))))
              (if (not (*show-size*))
                  (set! display-files (mapcar eshell-ls-annotate files))
                  (begin
                    (dolist (file files)
                      (let* ((str (eshell-ls-printable-size
                                   (file-attribute-size (cdr file)) #t))
                             (len (%length str)))
                        (if (< len size-width)
                            (set! str (concat (make-string (- size-width len) #\space)
                                              str)))
                        (begin
                          (set! file (eshell-ls-annotate file))
                          (set! display-files
                                (cons (cons (concat str " " (car file))
                                            (cdr file))
                                      display-files)))))
                    (set! display-files (nreverse display-files))))
              (let* ((col-vals
                      (if (eq? (*listing-style*) 'by-columns)
                          (eshell-ls-find-column-widths display-files)
                          (begin
                            (cl-assert (eq? (*listing-style*) 'by-lines))
                            (eshell-ls-find-column-lengths display-files))))
                     (col-widths (car col-vals))
                     (display-files (cdr col-vals))
                     (columns (%length col-widths))
                     (col-index 1)
                     (need-return #f))
                (dolist (file display-files)
                  (let ((name
                         (if (car file)
                             (if (*show-size*)
                                 (concat (%substring (car file) 0 size-width)
                                         (eshell-ls-decorated-name
                                          (cons (%substring (car file) size-width)
                                                (cdr file))))
                                 (eshell-ls-decorated-name file))
                             "")))
                    (if (< col-index columns)
                        (begin
                          (set! need-return
                                (concat need-return name
                                        (make-string
                                         (max 0 (- (aref col-widths (- col-index 1))
                                                   (%length name)))
                                         #\space)))
                          (set! col-index (+ col-index 1)))
                        (begin
                          ((*insert-func*) need-return name "\n")
                          (set! col-index 1)
                          (set! need-return #f)))))
                (if need-return
                    ((*insert-func*) need-return "\n")))))))

    (define (eshell-ls-entries entries . rest)
      "Output PATH's directory ENTRIES.
Each member of ENTRIES may either be a string or a cons cell, the car
of which is the file name, and the cdr of which is the list of
attributes.
If SEPARATE is non-nil, directories name will be entirely separated
from the filenames.  This is the normal behavior, except when doing a
recursive listing.
ROOT-DIR, if non-nil, specifies the root directory of the listing, to
which non-absolute directory names will be made relative if ever they
need to be printed."
      (let ((separate (and (pair? rest) (car rest)))
            (root-dir (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (dirs '())
            (files '())
            (show-names #f)
            (need-return #f)
            (size-width 0))
        (dolist (entry entries)
          (if (and (not (*dir-literal*))
                   (or (eshell-ls-filetype-p (cdr entry) #\d)
                       (and (eshell-ls-filetype-p (cdr entry) #\l)
                            (file-directory-p (car entry)))))
              (begin
                (unless separate
                  (set! files (cons entry files))
                  (if (*show-size*)
                      (set! size-width
                            (max size-width
                                 (%length (eshell-ls-printable-size
                                           (file-attribute-size (cdr entry)) #t))))))
                (set! dirs (cons entry dirs)))
              (begin
                (set! files (cons entry files))
                (if (*show-size*)
                    (set! size-width
                          (max size-width
                               (%length (eshell-ls-printable-size
                                         (file-attribute-size (cdr entry)) #t))))))))
        (when (pair? files)
          (eshell-ls-files (eshell-ls-sort-entries files)
                           size-width (*show-recursive*))
          (set! need-return #t))
        (set! show-names (or (*show-recursive*)
                             (> (+ (%length files) (%length dirs)) 1)))
        (dolist (dir (eshell-ls-sort-entries dirs))
          (if (and need-return (not (*dir-literal*)))
              ((*insert-func*) "\n"))
          (eshell-ls-dir dir show-names
                         (if (not (file-name-absolute-p (car dir)))
                             root-dir
                             #f)
                         size-width)
          (set! need-return #t))))

    (define (eshell-ls-find-column-widths files)
      "Find the best fitting column widths for FILES.
It will be returned as a vector, whose length is the number of columns
to use, and each member of which is the width of that column
\(including spacing)."
      (let* ((numcols 0)
             (width 0)
             (widths
              (mapcar
               (lambda (file)
                 (+ 2 (%length (car file))))
               files))
             ;; must account for the added space...
             (max-width (+ (window-body-width #f 'remap) 2))
             (best-width 0)
             (col-widths #f))
        ;; determine the largest number of columns in the first row
        (let ((w widths))
          (while (and (pair? w) (< width max-width))
            (set! width (+ width (car w)))
            (set! numcols (+ numcols 1))
            (set! w (cdr w))))
        ;; refine it based on the following rows
        (while (> numcols 0)
          (let ((i 0)
                (colw (make-vector numcols 0))
                (w widths))
            (while (pair? w)
              (if (= i numcols)
                  (set! i 0))
              (aset colw i (max (aref colw i) (car w)))
              (set! w (cdr w))
              (set! i (+ i 1)))
            (set! i 0)
            (set! width 0)
            (while (< i numcols)
              (set! width (+ width (aref colw i)))
              (set! i (+ i 1)))
            (if (and (< width max-width)
                     (> width best-width))
                (begin
                  (set! col-widths colw)
                  (set! best-width width))))
          (set! numcols (- numcols 1)))
        (cons (or col-widths (vector max-width)) files)))

    (define (eshell-ls-find-column-lengths files)
      "Find the best fitting column lengths for FILES.
It will be returned as a vector, whose length is the number of columns
to use, and each member of which is the width of that column
\(including spacing)."
      (let* ((numcols 1)
             (width 0)
             (widths
              (mapcar
               (lambda (file)
                 (+ 2 (%length (car file))))
               files))
             (max-width (+ (window-body-width #f 'remap) 2))
             (col-widths #f)
             (colw #f))
        ;; refine it based on the following rows
        (while numcols
          (let* ((rows (ceiling (/ (%length widths)
                                   (float numcols))))
                 (w widths)
                 (len (* rows numcols))
                 (index 0)
                 (i 0))
            (set! width 0)
            (unless (or (= rows 0)
                        (<= (/ (%length widths) (float rows))
                            (float (- numcols 1))))
              (set! colw (make-vector numcols 0))
              (while (> len 0)
                (if (= i numcols)
                    (begin
                      (set! i 0)
                      (set! index (+ index 1))))
                (aset colw i
                      (max (aref colw i)
                           (or (nth (+ (* i rows) index) w) 0)))
                (set! len (- len 1))
                (set! i (+ i 1)))
              (set! i 0)
              (while (< i numcols)
                (set! width (+ width (aref colw i)))
                (set! i (+ i 1))))
            (if (>= width max-width)
                (set! numcols #f)
                (begin
                  (if colw
                      (set! col-widths colw))
                  (if (>= numcols (%length widths))
                      (set! numcols #f)
                      (set! numcols (+ numcols 1)))))))
        (if (not col-widths)
            (cons (vector max-width) files)
            (begin
              (set! numcols (%length col-widths))
              (let* ((rows (ceiling (/ (%length widths)
                                       (float numcols))))
                     (len (* rows numcols))
                     (newfiles (make-list len #f))
                     (index 0)
                     (i 0)
                     (j 0))
                (while (< j len)
                  (if (= i numcols)
                      (begin
                        (set! i 0)
                        (set! index (+ index 1))))
                  (set-car! (nthcdr j newfiles)
                          (nth (+ (* i rows) index) files))
                  (set! j (+ j 1))
                  (set! i (+ i 1)))
                (cons col-widths newfiles))))))

    (define (eshell-ls-decorated-name file)
      "Return FILE, possibly decorated."
      (if (*eshell-ls-use-colors*)
          (let ((face
                 (cond
                  ((not (cdr file))
                   'eshell-ls-missing)
                  ((stringp (cadr file))
                   'eshell-ls-symlink)
                  ((eq? (cadr file) #t)
                   'eshell-ls-directory)
                  ((not (eshell-ls-filetype-p (cdr file) #\-))
                   'eshell-ls-special)
                  ((and (/= (file-user-uid) 0)      ; root can execute anything
                        (eshell-ls-applicable (cdr file) 3
                                              file-executable-p (car file)))
                   'eshell-ls-executable)
                  ((not (eshell-ls-applicable (cdr file) 1
                                              file-readable-p (car file)))
                   'eshell-ls-unreadable)
                  ((string-match (*eshell-ls-archive-regexp*) (car file))
                   'eshell-ls-archive)
                  ((string-match (*eshell-ls-backup-regexp*) (car file))
                   'eshell-ls-backup)
                  ((string-match (*eshell-ls-product-regexp*) (car file))
                   'eshell-ls-product)
                  ((string-match (*eshell-ls-clutter-regexp*) (car file))
                   'eshell-ls-clutter)
                  ((not (eshell-ls-applicable (cdr file) 2
                                              file-writable-p (car file)))
                   'eshell-ls-readonly)
                  ((pair? (*eshell-ls-highlight-alist*))
                   (let ((tests (*eshell-ls-highlight-alist*))
                         (value #f))
                     (while tests
                       (if (funcall (caar tests) (car file) (cdr file))
                           (begin
                             (set! value (cdar tests))
                             (set! tests #f))
                           (set! tests (cdr tests))))
                     value))
                  (else #f))))
            (if face
                (add-text-properties 0 (%length (car file))
                                     (list 'font-lock-face face)
                                     (car file)))))
      (car file))

    (define (em-ls-unload-function)
      (eshell-ls-disable-in-dired))

    (eshell-register-alias-function! "ls" eshell/ls 'eshell-ls)))

