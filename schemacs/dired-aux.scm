(define-library (schemacs dired-aux)
  ;; This library mirrors GNU Emacs's `lisp/dired-aux.el'. It is being
  ;; ported in the file's order; what is here now is:
  ;;
  ;;   * the `*`/`?` substitution's own helpers (`dired-isolated-string-re`
  ;;     through `dired--no-subst-confirm`);
  ;;   * `dired-bunch-files`;
  ;;   * `dired-mark-read-string`;
  ;;   * the shell-command machinery: `dired-shell-stuff-it`,
  ;;     `dired-run-shell-command`, `dired-check-process` and
  ;;     `dired-shell-command`;
  ;;   * the chmod family (`dired-do-chxxx` through `dired-do-touch`);
  ;;   * the relist/add-entry machinery (`dired-do-redisplay` through
  ;;     `dired-relist-entry`);
  ;;   * the shell-command commands and the guess tables
  ;;     (`dired-aux.el:676'-`:1512');
  ;;   * the copy/rename/symlink cluster and its `dired-create-files`
  ;;     core (`:2239'-`:3380'): the backup and destination-dir
  ;;     machinery, `dired-rename-file`/`dired-rename-subdir*`,
  ;;     `dired-create-files`/`dired-do-create-files`, the dwim-target
  ;;     family, `dired-create-directory`/`-empty-file`, the five
  ;;     copy/rename/link commands and their regexp variants, and
  ;;     `dired-upcase`/`dired-downcase`;
  ;;   * the subdirectory machinery (`:3347'-`:3806'): insertion
  ;;     (`dired-maybe-insert-subdir`/`dired-insert-subdir` and the
  ;;     alist/position helpers), the tree motions, `dired-goto-subdir`,
  ;;     the subdir mark/kill commands and the hide/unhide commands;
  ;;   * `dired-do-print` (`:628'), over `lpr.el` (ported as
  ;;     `schemacs/lpr.scm`).
  ;;
  ;;   * the search/replace cluster (`dired-aux.el:3881'-`:4044'): the
  ;;     `fileloop'-based searches and the `xref' directory searches.
  ;;
  ;; **Not yet ported** (each waits on the named piece; DEPARTURES.md's
  ;; "dired-aux foundation" section has the inventory): byte-compile/load
  ;; (no byte compiler), the multi-isearch commands (multi-isearch is not
  ;; ported) and the diff family.
  ;;
  ;; The Windows/DOS arms of `dired-shell-stuff-it` are not carried
  ;; (`system-type` is not a variable here), and neither is the
  ;; file-name-handler arm of `dired-run-shell-command` - no handler is
  ;; registered in this tree.
  (import
    (scheme base)
    (scheme char)
    (rename (only (guile) format) (format %gformat))
    (only (guile) sort catch throw)
    (only (schemacs dired)
          dired-mark-pop-up dired-mark-prompt dired-log dired-uncache
          dired-get-marked-files dired-get-filename dired-mark
          dired-insert-directory dired-move-to-filename
          dired-current-directory dired-make-absolute dired-make-relative
          dired-goto-file dired-goto-next-nontrivial-file
          dired-get-subdir dired-subdir-alist *dired-kill-subdir-function*
          dired-switches-alist set!dired-switches-alist!
          dired-actual-switches dired-directory set!dired-directory!
          dired-map-over-marks
          dired-subdir-switches dired-chown-program dired-touch-program
          dired-fun-in-all-buffers dired-remove-entry
          dired-post-do-command dired-log-summary
          dired-re-dir dired-subdir-regexp dired-normalize-subdir
          dired-advertise dired-unadvertise dired-in-this-tree-p
          dired-file-marker dired-string-replace-match
          dired-regexp-history
          dired-keep-marker-rename dired-keep-marker-copy
          dired-keep-marker-hardlink dired-keep-marker-symlink
          dired-keep-marker-relsymlink
          dired-dwim-target dired-copy-preserve-time dired-copy-dereference
          dired-recursive-copies
          dired-guess-shell-case-fold-search dired-guess-shell-alist-user
          dired-guess-shell-gnutar dired-guess-shell-gzip-quiet
          dired-guess-shell-znew-switches
          *dired-marker-char* *dired-del-marker* *dired-after-readin-hook*
          *dired-no-confirm*
          *dired-listing-switches* set!dired-subdir-alist!
          *dired-goto-subdir-function* *dired-insert-subdir-function*
          *dired-hide-subdir-function* *dired-prev-subdir-function*
          ;; the subdirectory machinery's dired.el half (`:3347'-`:3806')
          dired-alist-add-1 dired-build-subdir-alist dired-get-subdir-max
          dired-initial-position dired-insert-set-properties
          dired-mark-files-in-region dired-next-subdir dired-readin-insert
          dired-remember-marks dired-mark-remembered dired-subdir-max
          dired-subdir-min dired-subdir-hidden-p dired-switches-escape-p
          dired-auto-toggle-b-switch dired--check-use-ls-dired
          dired--display-filename-with-newline-warning
          dired--filename-with-newline-p dired--hide dired--unhide)
    (only (schemacs minibuffer)
          completing-read read-from-minibuffer read-char-choice
          read-string yes-or-no-p minibuffer-with-setup-hook assoc-string
          dired-query
          shell-command format-prompt make<history> read-shell-command)
    (only (schemacs replace) read-regexp query-replace-read-args)
    (only (schemacs help) substitute-command-keys)
    (only (schemacs editfns)
          format format-message message ngettext
          propertize insert save-excursion
          bolp buffer-string
          char-after delete-region eobp eolp following-char forward-line
          goto-char line-beginning-position narrow-to-region point
          point-marker point-min point-max save-restriction
          subst-char-in-region)
    (only (schemacs textprop)
          add-face-text-property put-text-property
          remove-list-of-text-properties text-properties-at
          set-text-properties text-property-any)
    (only (schemacs search)
          string-match string-match-p looking-at-p looking-at
          match-beginning match-end match-string replace-match regexp-quote
          re-search-forward)
    (only (schemacs subr)
          shell-quote-argument delq last split-string string-prefix-p
          string-replace run-hooks make-progress-reporter
          progress-reporter-done delete-dups ensure-list
          replace-regexp-in-string error-message-string user-error
          with-silent-modifications with-temp-buffer ignore-errors)
    (only (schemacs core byte-run) make-obsolete)
    (only (schemacs core syntax-macros) when-e dolist)
    (only (schemacs core seq) seq-filter seq-reduce seq-every-p seq-find)
    ;; the compression rules' search (`dired-aux.el:1710', `:1695')
    (only (schemacs core cl-seq) cl-find-if)
    ;; `dired-do-compress-to`'s `%i`/`%o` substitution (`format-spec.el`)
    (only (schemacs format-spec) format-spec)
    (only (schemacs fns)
          concat delete identity mapconcat mapcan mapcar nconc nreverse nth nthcdr
          string-equal string-lessp string-search substring-no-properties
          symbol-name)
    (only (schemacs print) prin1-to-string)
    ;; `dired-do-print` (`dired-aux.el:628'): its shell command's default
    ;; comes from `lpr.el`'s options, and the C's `(require 'lpr)` is the
    ;; import. The parameters are read as `(name)` and the `let*` that
    ;; binds `lpr-switches` is a `parameterize`.
    (only (schemacs lpr)
          lpr-command lpr-switches lpr-printer-switch printer-name)
    (only (schemacs eval) funcall run-hook-wrapped)
    (only (schemacs buffer)
          get-buffer-create get-buffer current-buffer erase-buffer set-buffer
          with-current-buffer default-directory *inhibit-read-only*
          *case-fold-search* buffer-list buffer-file-name buffer-modified-p
          buffer-read-only?
          set-buffer-modified-p rename-buffer major-mode
          restore-buffer-modified-p set!buffer-default-directory
          call-with-buffer-local)
    (only (schemacs window)
          save-window-excursion display-buffer pop-to-buffer quit-window)
    (only (schemacs frame)
          window-list-1 next-window selected-window window-buffer
          window-use-time window-list)
    (only (schemacs files)
          kill-buffer expand-file-name revert-buffer file-relative-name
          file-modes-symbolic-to-number dired-kept-versions
          kept-old-versions kept-new-versions file-name-sans-versions
          backup-extract-version *backup-extract-version-start*
          executable-find file-name-sans-extension
          read-file-name read-directory-name find-backup-file-name
          file-in-directory-p
          copy-directory get-file-buffer set-visited-file-name make-directory
          make-empty-file delete-file delete-directory
          ;; the compression commands (`dired-aux.el:1695'-`:1985')
          file-local-name abbreviate-file-name y-or-n-p)
    (only (schemacs fileio)
          directory-file-name file-name-directory file-name-nondirectory
          file-name-as-directory file-modes set-file-modes
          file-exists-p file-directory-p file-symlink-p
          file-name-case-insensitive-p directory-name-p
          find-file-name-handler
          copy-file rename-file make-symbolic-link add-name-to-file)
    (only (schemacs diredc)
          directory-files file-attributes file-attribute-type
          file-attribute-modes
          file-attribute-modification-time file-attribute-user-id
          file-attribute-group-id system-users system-groups
          file-name-all-completions)
    (only (schemacs marker) marker-position set-marker)
    ;; the newline-in-filename warning `dired-insert-subdir' pops
    (only (schemacs core warnings) display-warning)
    (only (schemacs timefns) format-time-string)
    (only (schemacs data) string-to-number)
    (only (schemacs cmds)
          beginning-of-line end-of-line forward-char delete-char)
    (only (schemacs simple) push-mark string-empty-p)
    (only (schemacs casefiddle) upcase downcase capitalize)
    (only (schemacs command) define-command current-prefix-arg
          prefix-numeric-value quit-condition? uarg->integer)
    (only (schemacs custom) define-custom custom--standard-value)
    (only (schemacs process) process-file)
    (only (schemacs fileloop)
          fileloop-initialize-search fileloop-continue
          fileloop-initialize-replace)
    (only (schemacs progmodes project) project--files-in-directory)
    (only (schemacs progmodes grep)
          grep-find-ignored-files rgrep-find-ignored-directories)
    (only (schemacs progmodes xref)
          xref-matches-in-files xref-show-xrefs
          xref-query-replace-in-results *xref-show-xrefs-function*
          *xref-auto-jump-to-first-xref*)
    (only (schemacs callproc) shell-file-name shell-command-switch
          call-process)
    (only (schemacs mouse) mouse-event-p mouse-set-point)
    (only (schemacs keyboard) *last-nonmenu-event* *help-form*))

  (export
   *dired-create-files-failures*
   dired-star-subst-regexp dired-quark-subst-regexp
   dired-isolated-string-re dired--star-or-qmark-p
   dired--need-confirm-positions dired--mark-positions
   dired--highlight-no-subst-chars dired--no-subst-explain
   dired--no-subst-ask dired--no-subst-confirm
   dired-bunch-files dired-mark-read-string
   dired-do-print
   ;; compression (`dired-aux.el:1548'-`:1985'), and the two generic
   ;; command drivers it is run through
   dired-compress dired-compress-file-suffixes
   *dired-compress-file-default-suffix* dired-compress-file-alist
   *dired-compress-directory-default-suffix* dired-compress-files-alist
   dired-do-compress-to dired-compress-file
   dired-mark-confirm dired-map-over-marks-check dired-do-compress
   ;; the `file' command (`dired-aux.el:4046'-`:4061')
   dired-nondirectory-p dired-show-file-type
   dired-do-search dired-do-query-replace-regexp
   dired-do-find-regexp dired-do-find-regexp-and-replace
   dired-mark-prefix dired-mark-postfix dired-mark-separator
   dired-shell-stuff-it dired-run-shell-command
   dired-check-process dired-shell-command
   ;; cleaning a directory and shell commands, and the guess tables
   ;; (`dired-aux.el:676'-`:1512')
   dired-clean-directory dired-map-dired-file-lines
   dired-collect-file-versions dired-trample-file-versions
   dired-read-shell-command dired-do-shell-command
   dired-do-async-shell-command dired-do-open
   dired-shell-command-history
   *man-support-local-filenames-function* *vc-responsible-backend-function*
   *dired-guess-shell-alist-default* *dired-guess-shell-alist-optional*
   dired-guess-default dired-guess-shell-command
   *shell-command-guess-functions* shell-command-guess
   shell-command-guess-dired-user shell-command-guess-dired-default
   shell-command-guess-dired-optional shell-command-guess-mailcap
   shell-command-guess-xdg
   *shell-command-guess-open* shell-command-guess-open
   shell-command-do-open
   *dired-confirm-shell-command*
   ;; the chmod family (`dired-aux.el:428'-`:585')
   dired-do-chxxx dired-do-chmod dired-do-chgrp dired-do-chown
   dired-do-touch
   ;; relisting, adding and removing entries (`:1997'-`:2238')
   dired-do-redisplay dired-reset-subdir-switches dired-update-file-line
   dired-add-file dired-add-entry dired-after-subdir-garbage
   dired-remove-file dired-relist-file dired-relist-entry
   *dired-insert-subdir-function*
   ;; the copy/rename/symlink cluster and its `dired-create-files' core
   ;; (`dired-aux.el:2239'-`:3380')
   dired-backup-overwrite *dired-overwrite-confirmed*
   dired-handle-overwrite dired-copy-file
   dired-create-destination-dirs dired-create-destination-dirs-on-trailing-dirsep
   dired-maybe-create-dirs dired-copy-file-recursive dired-vc-rename-file
   dired-rename-file dired-rename-subdir dired-rename-subdir-1
   dired-rename-subdir-2
   *overwrite-query* *overwrite-backup-query*
   dired-create-files dired-do-revert-buffer
   dired-do-create-files dired-mark-read-file-name
   dired-dwim-target-directories dired-dwim-target-next
   dired-dwim-target-next-visible dired-dwim-target-recent
   dired-dwim-target-directory dired-dwim-target-defaults
   dired--find-topmost-parent-dir dired-create-directory
   dired-create-empty-file-in-current-directory dired-create-empty-file
   dired-into-dir-with-symlinks dired-copy-how-to-fn
   dired-do-copy dired-do-symlink dired-do-relsymlink
   dired-make-relative-symlink dired-do-hardlink dired-hardlink
   dired-do-rename
   *rename-regexp-query* dired-do-create-files-regexp dired-mark-read-regexp
   dired-do-rename-regexp dired-do-copy-regexp dired-do-hardlink-regexp
   dired-do-symlink-regexp dired-do-relsymlink-regexp
   *rename-non-directory-query* dired-create-files-non-directory
   dired-rename-non-directory dired-upcase dired-downcase
   *vc-backend-function* *vc-root-dir-function* *vc-rename-file-function*
   *vc-delete-file-function* *vc-state-refresh-function*
   *vc-register-function* *vc-file-tree-walk-function*
   ;; the subdirectory machinery (`dired-aux.el:3347'-`:3806')
   dired-maybe-insert-subdir dired-insert-subdir
   dired-insert-subdir-validate dired-alist-add dired-alist-sort
   dired-kill-tree dired-insert-subdir-newpos dired-insert-subdir-del
   dired-insert-subdir-doinsert dired-insert-subdir-doupdate
   dired-tree-lessp dired-split dired-prev-subdir dired-goto-subdir
   dired-mark-subdir-files dired-kill-subdir dired-unsubdir
   dired-tree-up dired-tree-down dired-hide-subdir dired-hide-all)

  (begin

    (define *dired-create-files-failures* (make-parameter '()))
    ;; ^ `dired-aux.el:41`'s `defvar`: "Variable where
    ;; `dired-create-files' records failing file names." Emacs
    ;; `let`-binds it inside `dired-create-files`, so it is a parameter
    ;; here (`dired-copy-file-recursive` pushes onto the binding).

    (define *dired-overwrite-confirmed* (make-parameter #f))
    ;; ^ `dired-aux.el:2253`'s `dired-overwrite-confirmed`: "This is a
    ;; fluid var used in dired-handle-overwrite. It should be let-bound
    ;; whenever dired-copy-file etc are called. See dired-create-files
    ;; for an example."

    (define *overwrite-query* (make-parameter #f))
    (define *overwrite-backup-query* (make-parameter #f))
    (define *rename-regexp-query* (make-parameter #f))
    (define *rename-non-directory-query* (make-parameter #f))
    ;; ^ `dired-aux.el`'s `overwrite-query`, `overwrite-backup-query`,
    ;; `rename-regexp-query` and `rename-non-directory-query`
    ;; (`:2516`, `:2517`, `:3169`, `:3291`): the remembered answer
    ;; `dired-query` stores, one per question, each `let`-bound around
    ;; the operation that asks it.

    (define dired-star-subst-regexp "\\(^\\|[ \t]\\)\\*\\([ \t]\\|$\\)")
    (define dired-quark-subst-regexp "\\(^\\|[ \t]\\)\\?\\([ \t]\\|$\\)")
    ;; ^ `dired-aux.el:49`. Emacs marks both obsolete (`:52`), and
    ;; `make-obsolete-variable` is not ported yet
    ;; (`core/byte-run.scm`), so the marking is a named departure.

    (define (dired-isolated-string-re string)
      "Return a regexp to match STRING isolated.
Isolated means that STRING is surrounded by spaces or at the beginning/end
of a string followed/prefixed with an space.
The regexp capture the preceding blank, STRING and the following blank as
the groups 1, 2 and 3 respectively."
      ;; `dired-aux.el:54`.
      ;;--------------------------------------------------------------
      (%gformat #f "\\(?1:\\`\\|[ \t]\\)\\(?2:~a\\)\\(?3:[ \t]\\|\\'\\)"
              string))

    (define (dired--star-or-qmark-p string match . rest)
      "Return non-nil if STRING contains isolated MATCH or `\\=`?\\=`'.
MATCH should be the strings \"?\", `\\=`?\\=`', \"*\" or nil.  The latter
means STRING contains either \"?\" or `\\=`?\\=`' or \"*\".
If optional arg KEEP is non-nil, then preserve the match data.  Otherwise,
this function changes it and saves MATCH as the second match group.
START is the position to start matching from."
      ;; `dired-aux.el:62`. The C's `(cl-callf concat regexp ...)` is a
      ;; `set!`; its two matching functions are `string-match-p` for
      ;; KEEP and `string-match` otherwise, which is the whole point of
      ;; the flag.
      ;;--------------------------------------------------------------
      (let ((keep (and (pair? rest) (car rest)))
            (start (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (regexp (dired-isolated-string-re
                     (if match (regexp-quote match) "[*?]"))))
        (when (or (not match) (string=? match "?"))
          (set! regexp (concat regexp "\\|\\(?1:\\)\\(?2:`\\?`\\)\\(?3:\\)")))
        ((if keep string-match-p string-match) regexp string start)))

    (define (dired--need-confirm-positions command string)
      "Search for non-isolated matches of STRING in COMMAND.
Return a list of positions that match STRING, but would not be
considered \"isolated\" by `dired--star-or-qmark-p'."
      ;; `dired-aux.el:78`. The C's `cl-assert` on the length is the
      ;; caller's contract and is kept as an error.
      ;;--------------------------------------------------------------
      (when (not (= (string-length string) 1))
        (error "Assertion failed: (= (length string) 1)"))
      (let ((start 0)
            (isolated-char-positions '())
            (confirm-positions '())
            (regexp (regexp-quote string)))
        ;; Collect all ? and * surrounded by spaces and `?`.
        (let loop ()
          (when (dired--star-or-qmark-p command string #f start)
            (set! isolated-char-positions
                  (cons (cons (match-beginning 2) (match-end 2))
                        isolated-char-positions))
            (set! start (match-end 2))
            (loop)))
        ;; Now collect any remaining ? and *.
        (set! start 0)
        (let loop ()
          (when (string-match regexp command start)
            (unless (let inner ((rest isolated-char-positions))
                      (cond ((null? rest) #f)
                            ((<= (car (car rest)) (match-beginning 0)
                                 (cdr (car rest)))
                             #t)
                            (else (inner (cdr rest)))))
              (set! confirm-positions
                    (cons (match-beginning 0) confirm-positions)))
            (set! start (match-end 0))
            (loop)))
        confirm-positions))

    (define (dired--mark-positions positions)
      ;; `dired-aux.el:102`.
      ;;--------------------------------------------------------------
      (let* ((markers (make-string (+ 1 (apply max positions)) #\space)))
        (for-each (lambda (pos) (string-set! markers pos #\^)) positions)
        markers))

    (define (dired--highlight-no-subst-chars positions command mark)
      ;; `dired-aux.el:110`.
      ;;--------------------------------------------------------------
      (let ((command (substring-no-properties command)))
        (for-each (lambda (pos)
                    (add-face-text-property pos (+ 1 pos) 'warning #f command))
                  positions)
        (if mark
            (concat command "\n" (dired--mark-positions positions))
            command)))

    (define (dired--no-subst-explain buf char-positions command mark-positions)
      ;; `dired-aux.el:118`.
      ;;--------------------------------------------------------------
      (with-current-buffer buf
        (erase-buffer)
        (insert
         (format-message "\
If your command contains occurrences of `*' surrounded by
whitespace, `dired-do-shell-command' substitutes them for the
entire file list to process.  Otherwise, if your command contains
occurrences of `?' surrounded by whitespace or `%s', Dired will
run the command once for each file, substituting `?' for each
file name.

Your command contains occurrences of `%s' that will not be
substituted, and will be passed through normally to the shell.

%s

(Press ^ to %s markers below these occurrences.)
"
                         "`"
                         (string (string-ref command (car char-positions)))
                         (dired--highlight-no-subst-chars
                          char-positions command mark-positions)
                         (if mark-positions "remove" "add")))))

    (define (dired--no-subst-ask char nb-occur details)
      ;; `dired-aux.el:142`.
      ;;--------------------------------------------------------------
      (let ((hilit-char (propertize (string char) 'face 'warning))
            (choices (append (list #\y #\n #\?)
                             (if details (list #\^) '()))))
        (read-char-choice
         (format-message
          (ngettext
           "%d occurrence of `%s' will not be substituted.  Proceed? (%s) "
           "%d occurrences of `%s' will not be substituted.  Proceed? (%s) "
           nb-occur)
          nb-occur hilit-char (mapconcat string choices ", "))
         choices)))

    (define (dired--no-subst-confirm char-positions command)
      ;; `dired-aux.el:154`. The C's `unwind-protect` is a
      ;; `dynamic-wind`, and `cl-case` a `cond` on characters.
      ;;--------------------------------------------------------------
      (let ((help-buf (get-buffer-create "*Dired help*"))
            (char (string-ref command (car char-positions)))
            (nb-occur (length char-positions))
            (done #f)
            (details #f)
            (markers #f)
            (proceed #f))
        (dynamic-wind
            (lambda () #f)
            (lambda ()
              (save-window-excursion
                (let loop ()
                  (unless done
                    (let ((answer (dired--no-subst-ask char nb-occur details)))
                      (cond
                       ((char=? answer #\y)
                        (set! done #t) (set! proceed #t))
                       ((char=? answer #\n)
                        (set! done #t) (set! proceed #f))
                       ((char=? answer #\?)
                        (if details
                            (begin (quit-window #f details) (set! details #f))
                            (begin
                              (dired--no-subst-explain
                               help-buf char-positions command markers)
                              (set! details (display-buffer help-buf)))))
                       ((char=? answer #\^)
                        (set! markers (not markers))
                        (dired--no-subst-explain
                         help-buf char-positions command markers))))
                    (loop)))))
            (lambda () (kill-buffer help-buf)))
        proceed))

    ;;----------------------------------------------------------------
    ;; Changing file attributes: the chmod family (`dired-aux.el:428')
    ;;------------------------------------------------------------------

    (define %dired-system-configuration-gnu? #t)
    ;; ^ GNU Emacs's `dired-do-chxxx' adds the `--' option sentinel to a
    ;; chown/chgrp/touch command line when `system-configuration' contains
    ;; "gnu" (`dired-aux.el:470'). There is no `system-type' or
    ;; `system-configuration' in this tree; this host's configuration is
    ;; x86_64-pc-linux-gnu, so the answer here is what Emacs on the same
    ;; machine gives. Named departure.

    (define (dired-do-chxxx attribute-name program op-symbol arg)
      ;; Change file attributes (group, owner, timestamp) of marked files
      ;; and refresh their file lines.
      ;; ATTRIBUTE-NAME is a string describing the attribute to the user.
      ;; PROGRAM is the program used to change the attribute.
      ;; OP-SYMBOL is the type of operation (for use in `dired-mark-pop-up').
      ;; ARG describes which files to use, as in `dired-get-marked-files'.
      ;; `dired-aux.el:428'.
      ;;--------------------------------------------------------------
      (let* ((files (dired-get-marked-files #t arg #f #f #t))
             ;; "The source of default file attributes is the file at
             ;; point."
             (default-file (dired-get-filename #t #t))
             (default (if default-file
                          (cond ((eq? op-symbol 'touch)
                                 (format-time-string
                                  "%Y%m%d%H%M.%S"
                                  (file-attribute-modification-time
                                   (file-attributes default-file))))
                                ((eq? op-symbol 'chown)
                                 (file-attribute-user-id
                                  (file-attributes default-file 'string)))
                                ((eq? op-symbol 'chgrp)
                                 (file-attribute-group-id
                                  (file-attributes default-file 'string)))
                                (else #f))
                          #f))
             (prompt (format-prompt
                      "Change %s of %%s to"
                      (if (eq? op-symbol 'touch) "now" #f)
                      attribute-name))
             (new-attribute (dired-mark-read-string
                             prompt #f op-symbol arg files default
                             (cond ((eq? op-symbol 'chown) (system-users))
                                   ((eq? op-symbol 'chgrp) (system-groups))
                                   (else #f))))
             (operation (concat program " " new-attribute))
             (failures #f))
        ;; "When file-name-coding-system is set to something different
        ;; from locale-coding-system..." - `coding-system-for-write' is
        ;; not carried, because the subprocess layer encodes its
        ;; arguments itself and there is no file-name coding system here.
        (set! failures
              (dired-bunch-files
               10000
               dired-check-process
               (append
                (list operation program)
                (if (or (string-equal new-attribute "")
                        ;; "Use `eq' instead of `equal' to detect empty
                        ;; input (bug#12399)."
                        (eq? new-attribute default))
                    '()
                    (if (eq? op-symbol 'touch)
                        (list "-t" new-attribute)
                        (list new-attribute)))
                (if %dired-system-configuration-gnu? '("--") '()))
               files))
        (dired-do-redisplay arg)      ; moves point if ARG is an integer
        (if (pair? failures)
            (dired-log-summary (format "%s: error" operation) #f)))
      (dired-post-do-command))

    (define-command (dired-do-chmod . rest)
      "Change the mode of the marked (or next ARG) files.
Both octal numeric modes like `644' and symbolic modes like `g+w'
are supported.
After invoking the command, type \\<minibuffer-local-completion-map>\\[next-history-element] to pull the file attributes
of the file at point into the minibuffer.

See Info node `(coreutils)File permissions' for more information.
Alternatively, see the man page for \"chmod(1)\".

Note that on MS-Windows only the `w' (write) bit is meaningful:
resetting it makes the file read-only.  Changing any other bit
has no effect on MS-Windows."
      (interactive (list (current-prefix-arg)))
      ;; `dired-aux.el:493'. The octal string is `string-to-number' in
      ;; base 8, as the C's `(string-to-number modes 8)'.
      ;;--------------------------------------------------------------
      (let* ((arg (and (pair? rest) (car rest)))
             (files (dired-get-marked-files #t arg #f #f #t))
             ;; "The source of default file attributes is the file at
             ;; point."
             (default-file (dired-get-filename #t #t))
             (modestr (if default-file
                          (file-attribute-modes (file-attributes default-file))
                          #f))
             (default
              (if (and (string? modestr)
                       (string-match "^.\\(...\\)\\(...\\)\\(...\\)$" modestr))
                  (string-replace
                   "-" ""
                   (format "u=%s,g=%s,o=%s"
                           (match-string 1 modestr)
                           (match-string 2 modestr)
                           (match-string 3 modestr)))
                  #f))
             (modes (dired-mark-read-string
                     "Change mode of %s to: "
                     #f 'chmod arg files default))
             (num-modes #f))
        (cond ((or (string-equal modes "")
                   ;; "Use `eq' instead of `equal' to detect empty input
                   ;; (bug#12399). We used to treat empty input as
                   ;; DEFAULT, but that is not such a good idea
                   ;; (Bug#9361)."
                   (eq? modes default))
               (error "No file mode specified"))
              ((string-match-p "^[0-7]+" modes)
               (set! num-modes (string-to-number modes 8))))
        (for-each
         (lambda (file)
           (set-file-modes
            file
            (if num-modes
                num-modes
                (file-modes-symbolic-to-number modes (file-modes file 'nofollow)))
            'nofollow))
         files)
        (dired-do-redisplay arg))
      (dired-post-do-command))

    (define-command (dired-do-chgrp . rest)
      "Change the group of the marked (or next ARG) files.
After invoking the command, type \\<minibuffer-local-completion-map>\\[next-history-element] to pull the file attributes
of the file at point into the minibuffer."
      (interactive (list (current-prefix-arg)))
      ;; `dired-aux.el:547'. The C's `(memq system-type '(ms-dos
      ;; windows-nt))' guard has no counterpart here: there is no
      ;; system-type, and this tree runs on GNU/Linux.
      ;;--------------------------------------------------------------
      (dired-do-chxxx "Group" "chgrp" 'chgrp (and (pair? rest) (car rest))))

    (define-command (dired-do-chown . rest)
      "Change the owner of the marked (or next ARG) files.
After invoking the command, type \\<minibuffer-local-completion-map>\\[next-history-element] to pull the file attributes
of the file at point into the minibuffer."
      (interactive (list (current-prefix-arg)))
      ;; `dired-aux.el:560'; the system-type guard is the same omission
      ;; as `dired-do-chgrp''s.
      ;;--------------------------------------------------------------
      (dired-do-chxxx "Owner" (dired-chown-program) 'chown
                      (and (pair? rest) (car rest))))

    (define-command (dired-do-touch . rest)
      "Change the timestamp of the marked (or next ARG) files.
This calls touch.
After invoking the command, type \\<minibuffer-local-completion-map>\\[next-history-element] to pull the file attributes
of the file at point into the minibuffer."
      (interactive (list (current-prefix-arg)))
      ;; `dired-aux.el:573'.
      ;;--------------------------------------------------------------
      (dired-do-chxxx "Timestamp" (dired-touch-program) 'touch
                      (and (pair? rest) (car rest))))

    (define (dired-bunch-files max function args files)
      ;; Process all the files in FILES in batches of a convenient size,
      ;; by means of (FUNCALL FUNCTION ARGS... SOME-FILES...).
      ;; Batches are chosen to need less than MAX chars for the file names,
      ;; allowing 3 extra characters of separator per file name.
      ;; `dired-aux.el:587`.
      ;;--------------------------------------------------------------
      (let ((pending '())
            (past '())
            (pending-length 0)
            (failures '()))
        (let loop ()
          (unless (null? files)
            (let* ((thisfile (car files))
                   (thislength (+ (string-length thisfile) 3))
                   (rest (cdr files)))
              ;; If we have at least 1 pending file and this file won't
              ;; fit in the length limit, process now.
              (when (and (pair? pending)
                         (> (+ thislength pending-length) max))
                (set! pending (nreverse pending))
                (set! failures (nconc (apply function (append args pending))
                                      failures))
                (set! past (nconc past pending))
                (set! pending '())
                (set! pending-length 0))
              ;; Do (setq pending (cons thisfile pending)) but reuse the
              ;; cons that was in `files`.
              (set-cdr! files pending)
              (set! pending files)
              (set! pending-length (+ thislength pending-length))
              (set! files rest)
              (loop))))
        (set! pending (nreverse pending))
        (let ((answer (nconc (apply function (append args pending))
                             failures)))
          ;; Now the original list FILES has been put back as it was.
          (nconc past pending)
          answer)))

    (define-command (dired-do-print . rest)
      "Print the marked (or next ARG) files.
Uses the shell command coming from variables `lpr-command' and
`lpr-switches' as default."
      ;; `dired-aux.el:628`. The C's `(require 'lpr)` is the import; its
      ;; `let*` binds the whole `lpr-switches` variable around the
      ;; command's computation and the shell run, which is
      ;; `parameterize` here. The `defvar lpr-printer-switch` above the
      ;; C's function is `lpr.scm`'s definition.
      ;;--------------------------------------------------------------
      (interactive "P")
      (let* ((arg (and (pair? rest) (car rest)))
             (file-list (dired-get-marked-files #t arg #f #f #t))
             (printer-switches
              (if (and (string? (printer-name))
                       (string-lessp "" (printer-name)))
                  (cons (concat (lpr-printer-switch) (printer-name))
                        (lpr-switches))
                  (lpr-switches)))
             (command #f))
        (parameterize ((lpr-switches printer-switches))
          (set! command
                (dired-mark-read-string
                 "Print %s with: "
                 (mapconcat identity
                            (cons (lpr-command)
                                  (if (string? (lpr-switches))
                                      (list (lpr-switches))
                                      (lpr-switches)))
                            " ")
                 'print arg file-list))
          (dired-run-shell-command
           (dired-shell-stuff-it command file-list #f))))
      (dired-post-do-command))

    (define (dired-mark-read-string prompt initial op-symbol arg files
                                   . rest)
      "Read args for a Dired marked-files command, prompting with PROMPT.
Return the user input (a string).

INITIAL, if non-nil, is the initial minibuffer input.
OP-SYMBOL is an operation symbol (see `dired-no-confirm').
ARG is normally the prefix argument for the calling command;
it is passed as the first argument to `dired-mark-prompt'.
FILES should be a list of marked files' names.

Optional arg DEFAULT-VALUE is a default value or list of default
values, passed as the seventh arg to `completing-read'.

Optional arg COLLECTION is a collection of possible completions,
passed as the second arg to `completing-read'."
      ;; `dired-aux.el:653`. The C applies a *function symbol*; here the
      ;; procedures are passed, and the argument lists are the C's.
      ;;--------------------------------------------------------------
      (let ((default-value (and (pair? rest) (car rest)))
            (collection (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (apply dired-mark-pop-up
               #f op-symbol files
               (if (eq? op-symbol 'touch)
                   read-from-minibuffer
                   completing-read)
               (format prompt (dired-mark-prompt arg files))
               (if (eq? op-symbol 'touch)
                   (list initial #f #f #f default-value)
                   (list collection #f #f initial #f default-value #f)))))

    ;; Might use {,} for bash or csh:
    (define dired-mark-prefix "")
    (define dired-mark-postfix "")
    (define dired-mark-separator " ")
    ;; ^ `dired-aux.el:924`-`:928`'s three `defvar`s, setq-able, so each
    ;; is self-assigned against the compiler's folding.
    (set! dired-mark-prefix dired-mark-prefix)
    (set! dired-mark-postfix dired-mark-postfix)
    (set! dired-mark-separator dired-mark-separator)

    ;;----------------------------------------------------------------
    ;; Cleaning a directory: flagging some backups for deletion
    ;; (`dired-aux.el:676'-`:760')
    ;;------------------------------------------------------------------

    (define *dired-file-version-alist* (make-parameter '()))
    ;; ^ `(defvar dired-file-version-alist)`. The C `let`-binds it in
    ;; `dired-clean-directory', so it is a parameter; the self-assignment
    ;; is not needed - a parameter is not folded.

    (define-command (dired-clean-directory keep)
      "Flag numerical backups for deletion.
Spares `dired-kept-versions' latest versions, `kept-old-versions' oldest.
Positive prefix arg KEEP overrides `dired-kept-versions';
Negative prefix arg KEEP overrides `kept-old-versions' with KEEP made positive.

To clear the flags on these files, you can use \\[dired-flag-backup-files]
with a prefix argument."
      (interactive (list (current-prefix-arg)))
      ;; `dired-aux.el:681'.
      ;;--------------------------------------------------------------
      (let* ((keep (if keep (prefix-numeric-value keep) (dired-kept-versions)))
             (early-retention (if (< keep 0) (- keep) (kept-old-versions)))
             (late-retention (if (<= keep 0) (dired-kept-versions) keep)))
        (parameterize ((*dired-file-version-alist* '()))
          (message "Cleaning numerical backups (keeping %d late, %d old)..."
                   late-retention early-retention)
          ;; "Look at each file. If the file has numeric backup versions,
          ;; put on `dired-file-version-alist` an element of the form
          ;; (FILENAME . VERSION-NUMBER-LIST)"
          (dired-map-dired-file-lines dired-collect-file-versions)
          ;; "Sort each VERSION-NUMBER-LIST, and remove the versions not
          ;; to be deleted."
          (let ((fval (*dired-file-version-alist*)))
            (let loop ()
              (unless (null? fval)
                (let* ((sorted-v-list (cons 'q (sort (cdr (car fval)) <)))
                       (v-count (length sorted-v-list)))
                  (if (> v-count (+ early-retention late-retention))
                      (begin
                        (set-cdr! (nthcdr early-retention sorted-v-list)
                                  (nthcdr (- v-count late-retention)
                                          sorted-v-list))))
                  (set-cdr! (car fval) (cdr sorted-v-list)))
                (set! fval (cdr fval))
                (loop))))
          ;; "Look at each file. If it is a numeric backup file, find it
          ;; in a VERSION-NUMBER-LIST and maybe flag it for deletion."
          (dired-map-dired-file-lines dired-trample-file-versions)
          (message "Cleaning numerical backups...done"))))

    ;; Subroutines of `dired-clean-directory'.

    (define (dired-map-dired-file-lines fun)
      ;; Perform FUN with point at the end of each non-directory line.
      ;; FUN takes one argument (the absolute filename).
      ;; `dired-aux.el:720'.
      ;;--------------------------------------------------------------
      (save-excursion
        (let ((file #f))
          (parameterize ((*inhibit-read-only* #t))
            (goto-char (point-min))
            (let loop ()
              (unless (eobp)
                (save-excursion
                  (if (and (not (looking-at-p dired-re-dir))
                           (not (eolp)))
                      (begin
                        (set! file (dired-get-filename #f #t)) ; nil on non-file
                        (when file
                          (end-of-line)
                          (fun file)))))
                (forward-line 1)
                (loop)))))))

    (define (dired-collect-file-versions fn)
      ;; `dired-aux.el:740'.
      ;;--------------------------------------------------------------
      (let ((fn (file-name-sans-versions fn)))
        ;; "Only do work if this file is not already in the alist."
        (if (assoc fn (*dired-file-version-alist*))
            #f
            ;; "If it looks like file FN has versions, return a list of
            ;; the versions."
            (let* ((base-versions
                    (concat (file-name-nondirectory fn) ".~"))
                   ;; The C's `let*' binds `backup-extract-version-start'
                   ;; around *both* the completion call and the `mapcar'
                   ;; that consumes it; the parameterize must cover both
                   ;; or every version comes back 0.
                   (versions
                    (parameterize
                        ((*backup-extract-version-start*
                          (string-length base-versions)))
                      (map backup-extract-version
                           (file-name-all-completions
                            base-versions
                            (file-name-directory fn))))))
              (if versions
                  (*dired-file-version-alist*
                   (cons (cons fn versions)
                         (*dired-file-version-alist*))))))))

    (define (dired-trample-file-versions fn)
      ;; `dired-aux.el:762`.
      ;;--------------------------------------------------------------
      (let* ((start-vn (string-match-p "\\.~[0-9]+~$" fn))
             (base-version-list #f))
        (and start-vn
             ;; "there was a base version to which this looks like a
             ;; subversion"
             (begin
               (set! base-version-list
                     (assoc (substring fn 0 start-vn)
                            (*dired-file-version-alist*)))
               base-version-list)
             ;; "this one doesn't make the cut"
             (not (memv (string-to-number (substring fn (+ 2 start-vn)))
                        base-version-list))
             (begin
               (beginning-of-line)
               (delete-char 1)
               (insert (*dired-del-marker*))))))

    ;;----------------------------------------------------------------
    ;; Shell commands (`dired-aux.el:772'-`:890')
    ;;------------------------------------------------------------------

    (define (dired-read-shell-command prompt arg files)
      "Read a Dired shell command.
PROMPT should be a format string with one \"%s\" format sequence,
which is replaced by the value returned by `dired-mark-prompt',
with ARG and FILES as its arguments.  FILES should be a list of
file names.  The result is used as the prompt.

Use `dired-guess-shell-command' to offer a smarter default choice
of shell command."
      ;; `dired-aux.el:778'.
      ;;--------------------------------------------------------------
      (set! prompt (format prompt (dired-mark-prompt arg files)))
      (dired-mark-pop-up #f 'shell files
                         dired-guess-shell-command prompt files))

    (define-custom *dired-confirm-shell-command* #t
      "Whether `dired-do-shell-command' should prompt for confirmation.
If non-nil, prompt for confirmation if the shell command contains
potentially unsafe wildcard characters.  If nil, never prompt for
confirmation."
      :type 'boolean
      :group 'dired
      :version "29.1")

    (define-command (dired-do-async-shell-command command . rest)
      "Run a shell command COMMAND on the marked files asynchronously.

Like `dired-do-shell-command', but adds `&' at the end of COMMAND
to execute it asynchronously.

When operating on multiple files, asynchronous commands
are executed in the background on each file in parallel.
In shell syntax this means separating the individual commands
with `&'.  However, when COMMAND ends in `;&' then commands
are executed in the background on each file sequentially waiting
for each command to terminate before running the next command.
In shell syntax this means separating the individual commands with `;'.

The output appears in the buffer named by `shell-command-buffer-name-async'.

Commands that are run asynchronously do not accept user input."
      (interactive
       (let ((files (dired-get-marked-files #t (current-prefix-arg) #f #f #t)))
         (list
          ;; "Want to give feedback whether this file or marked files are
          ;; used."
          (dired-read-shell-command "& on %s: " (current-prefix-arg) files)
          (current-prefix-arg)
          files)))
      ;; `dired-aux.el:802'.
      ;;--------------------------------------------------------------
      (let ((arg (and (pair? rest) (car rest)))
            (file-list (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (unless (string-match-p "&[ \t]*\\'" command)
          (set! command (concat command " &")))
        (dired-do-shell-command command arg file-list)))

    (define-command (dired-do-shell-command command . rest)
      "Run a shell command COMMAND on the marked files.
If no files are marked or a numeric prefix arg is given,
the next ARG files are used.  Just \\[universal-argument] means the current file.
The prompt mentions the file(s) or the marker, as appropriate.

If there is a `*' in COMMAND, surrounded by whitespace, this runs
COMMAND just once with the entire file list substituted there.

If there is no `*', but there is a `?' in COMMAND, surrounded by
whitespace, or a `\\=`?\\=`' this runs COMMAND on each file
individually with the file name substituted for `?' or `\\=`?\\=`'.

Otherwise, this runs COMMAND on each file individually with the
file name added at the end of COMMAND (separated by a space).

`*' and `?' when not surrounded by whitespace nor `\\=`' have no special
significance for `dired-do-shell-command', and are passed through
normally to the shell, but you must confirm first.

If you want to use `*' as a shell wildcard with whitespace around
it, write `*\"\"' in place of just `*'.  This is equivalent to just
`*' in the shell, but avoids Dired's special handling.

If COMMAND ends in `&', `;', or `;&', it is executed in the
background asynchronously, and the output appears in the buffer named
by `shell-command-buffer-name-async'.  When operating on multiple files
and COMMAND ends in `&', the shell command is executed on each file
in parallel.  However, when COMMAND ends in `;' or `;&', then commands
are executed in the background on each file sequentially waiting for
each command to terminate before running the next command.  You can
also use `dired-do-async-shell-command' that automatically adds `&'.

Otherwise, COMMAND is executed synchronously, and the output
appears in the buffer named by `shell-command-buffer-name'.

This feature does not try to redisplay Dired buffers afterward, as
there's no telling what files COMMAND may have changed.
Type \\[dired-do-redisplay] to redisplay the marked files.

When COMMAND runs, its working directory is the top-level directory
of the Dired buffer, so output files usually are created there
instead of in a subdir.

In a noninteractive call (from Lisp code), you must specify
the list of file names explicitly with the FILE-LIST argument, which
can be produced by `dired-get-marked-files', for example.

`dired-guess-shell-alist-default', `dired-guess-shell-alist-optional'
and `dired-guess-shell-alist-user' are consulted when the user is
prompted for the shell command to use interactively.

Also see the `dired-confirm-shell-command' variable."
      (interactive
       (let ((files (dired-get-marked-files #t (current-prefix-arg) #f #f #t)))
         (list
          (dired-read-shell-command "! on %s: " (current-prefix-arg) files)
          (current-prefix-arg)
          files)))
      ;; `dired-aux.el:832'. "Functions `dired-run-shell-command` and
      ;; `dired-shell-stuff-it` do the actual work and can be redefined
      ;; for customization."
      ;;--------------------------------------------------------------
      (let* ((arg (and (pair? rest) (car rest)))
             (file-list (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (on-each (not (dired--star-or-qmark-p command "*" 'keep)))
             (no-subst (not (dired--star-or-qmark-p command "?" 'keep)))
             (confirmations #f)
             ;; "Get confirmation for wildcards that may have been meant
             ;; to control substitution of a file name or the file name
             ;; list."
             (ok (cond
                  ((not (or on-each no-subst))
                   (error "You can not combine `*' and `?' substitution marks"))
                  ((not (*dired-confirm-shell-command*)) #t)
                  ;; The C's `(setq confirmations ...)' as a test is a
                  ;; nil test; `dired--need-confirm-positions' answers
                  ;; the empty list when there is nothing to confirm,
                  ;; and `'()` is true in Scheme - hence `pair?'.
                  ((begin
                     (set! confirmations
                           (dired--need-confirm-positions command "*"))
                     (pair? confirmations))
                   (dired--no-subst-confirm confirmations command))
                  ((begin
                     (set! confirmations
                           (dired--need-confirm-positions command "?"))
                     (pair? confirmations))
                   (dired--no-subst-confirm confirmations command))
                  (else #t))))
        (cond ((not ok) (message "Command canceled"))
              (else
               (if on-each
                   (dired-bunch-files
                    (- 10000 (string-length command))
                    (lambda files
                      (dired-run-shell-command
                       (dired-shell-stuff-it command files #t arg)))
                    '() file-list)
                   ;; "execute the shell command"
                   (dired-run-shell-command
                    (dired-shell-stuff-it command file-list #f arg))))))
      (dired-post-do-command))

    (define (dired-shell-stuff-it command file-list on-each . rest)
      ;; "Make up a shell command line from COMMAND and FILE-LIST.
      ;; If ON-EACH is t, COMMAND should be applied to each file, else
      ;; simply concat all files and apply COMMAND to this.
      ;; FILE-LIST's elements will be quoted for the shell."
      ;; `dired-aux.el:931`. The Windows `w32-shell-dos-semantics` and
      ;; `file-remote-p` arms are not carried (`system-type` does not
      ;; exist here); `cmd-prefix` is "" and `cmd-sep` is the C's
      ;; POSIX choice, which is what those arms reduce to on Unix.
      ;;--------------------------------------------------------------
      (let* ((in-background (string-match "[ \t]*&[ \t]*\\'" command))
             (command (if in-background
                          (substring command 0 (match-beginning 0))
                          command))
             (sequentially (string-match "[ \t]*;[ \t]*\\'" command))
             (command (if sequentially
                          (substring command 0 (match-beginning 0))
                          command))
             (parallel-in-background (and in-background (not sequentially)))
             (cmd-prefix "")
             (cmd-sep (if (not parallel-in-background) "; " "& "))
             (stuff-it
              (if (dired--star-or-qmark-p command #f 'keep)
                  (lambda (x)
                    (let ((retval (concat cmd-prefix command)))
                      (let loop ()
                        (when (dired--star-or-qmark-p retval #f)
                          (set! retval (replace-match x #t #t retval 2))
                          (loop)))
                      retval))
                  (lambda (x)
                    (concat cmd-prefix command dired-mark-separator x)))))
        ;; "If a file name starts with "-", add a "./" to avoid the
        ;; command interpreting it as a command line switch."
        (set! file-list
              (map (lambda (file)
                     (if (string-prefix-p "-" file)
                         (concat "./" file)
                         file))
                   file-list))
        (concat
         (cond
          (on-each
           (concat
            (mapconcat stuff-it
                       (map shell-quote-argument file-list)
                       cmd-sep)
            ;; "Add 'wait' to force those POSIX shells to wait until all
            ;; commands finish."
            (if parallel-in-background " & wait" "")))
          (else
           (let ((files (mapconcat shell-quote-argument file-list
                                   dired-mark-separator)))
             (when (pair? (cdr file-list))
               (set! files (concat dired-mark-prefix files
                                   dired-mark-postfix)))
             (concat
              (funcall stuff-it files)
              (if in-background " & wait" "")))))
         (if in-background "& " ""))))

    (define (dired-run-shell-command command)
      ;; `dired-aux.el:1010`. The C's file-name-handler arm is not
      ;; carried - no handler is registered in this tree, so `handler`
      ;; is always nil and the else arm is the whole function.
      ;;--------------------------------------------------------------
      (shell-command command)
      ;; "Return nil for sake of nconc in dired-bunch-files."
      #f)

    (define (dired-check-process msg program . arguments)
      "Display MSG, then run PROGRAM, and log any error messages from it.
ARGUMENTS should be strings to be passed to PROGRAM as command-line
arguments.

If PROGRAM exits successfully, display \"MSG...done\" and return nil.
If PROGRAM exits abnormally, save in `dired-log-buffer' the command
that invoked PROGRAM and the messages it emitted, and return either
the offending ARGUMENTS or PROGRAM if no ARGUMENTS were provided."
      ;; `dired-aux.el:1020`.
      ;;--------------------------------------------------------------
      (let ((dir (default-directory))
            (reporter (make-progress-reporter msg))
            (err-buffer #f)
            (err #f))
        (save-excursion
          ;; Get a clean buffer for error output:
          (set! err-buffer (get-buffer-create " *dired-check-process output*"))
          (set-buffer err-buffer)
          (erase-buffer)
          ;; The C's `(setq default-directory dir)' in the error buffer:
          ;; the file names DIRED-DO-CHXXX hands over are relative to the
          ;; Dired buffer's directory (`dired-get-filename' with LOCALP
          ;; t), so the program must run there. Without it `touch -- a.txt'
          ;; ran in the *process's* directory - it created a stray a.txt in
          ;; whatever directory the editor started in.
          (set! err (not (= 0 (call-with-buffer-local
                               'default-directory dir
                               (lambda ()
                                 (apply process-file program #f #t #f
                                        arguments))))))
          (dired-uncache dir)
          (if err
              (begin
                (dired-log (concat program " " (prin1-to-string arguments)
                                   "\n"))
                (dired-log err-buffer)
                (or arguments program #t))
              (begin
                (kill-buffer err-buffer)
                (progress-reporter-done reporter)
                #f)))))

    (define (dired-shell-command cmd)
      "Run CMD, and check for output.
On error, pop up the log buffer.
Return the result of `process-file' - zero for success."
      ;; `dired-aux.el:1049`. `with-connection-local-variables` is not
      ;; carried (no connection-local variables in this tree).
      ;;--------------------------------------------------------------
      (let ((out-buffer " *dired-check-process output*")
            (dir (default-directory)))
        (with-current-buffer (get-buffer-create out-buffer)
          (erase-buffer)
          (let ((res (process-file shell-file-name #f #t #f
                                   shell-command-switch cmd)))
            (dired-uncache dir)
            (unless (= 0 res)
              (pop-to-buffer out-buffer))
            res))))

    ;;----------------------------------------------------------------
    ;; Guess shell command (`dired-aux.el:1092'-`:1512')
    ;;------------------------------------------------------------------
    ;;
    ;; COMMAND entries in these alists are strings, or - where Emacs
    ;; holds a quoted Lisp form evaluated with `file' bound - procedures
    ;; of the file name. That is the tree's usual translation of an
    ;; Emacs `eval' of a form (`cc-fonts`' matcher data does the same).

    (define dired-shell-command-history (make<history> '()))
    ;; ^ `dired-shell-command-history` (`dired-aux.el:1092`): "History
    ;; list for commands that read dired-shell commands."

    (define *man-support-local-filenames-function*
      (make-parameter (lambda () 'man-db)))
    ;; ^ `Man-support-local-filenames` (`man.el`), which the C's man
    ;; guesses consult. man.el is not ported; the measured answer on
    ;; this machine is `man-db` (`emacs -Q --batch` -> `man-db`), and a
    ;; seam is what lets man.el install the real function later.

    (define *vc-responsible-backend-function* (make-parameter #f))
    ;; ^ `vc-responsible-backend` (`vc.el`), consulted by the `.patch'
    ;; guess inside an ignore-errors form. vc is not ported, so the
    ;; default is nil - which is the C's answer when the call errors, and
    ;; yields the non-Git command.

    (define *dired-guess-shell-alist-default* (make-parameter '()))
    (define *dired-guess-shell-alist-optional* (make-parameter '()))
    ;; ^ `dired-guess-shell-alist-default` and `-optional`
    ;; (`dired-aux.el:1106`, `:1267`); `shell-command-guess-dired-*`
    ;; `let`-binds them, so they are parameters.

    (*dired-guess-shell-alist-default*
     (list
      (list "\\.tar\\'"
            (lambda (file)
              (if (dired-guess-shell-gnutar)
                  (concat (dired-guess-shell-gnutar) " xvf")
                  "tar xvf"))
            ;; "Extract files into a separate subdirectory"
            (lambda (file)
              (if (dired-guess-shell-gnutar)
                  (concat "mkdir " (file-name-sans-extension file)
                          "; " (dired-guess-shell-gnutar) " -C "
                          (file-name-sans-extension file) " -xvf")
                  (concat "mkdir " (file-name-sans-extension file)
                          "; tar -C " (file-name-sans-extension file)
                          " -xvf")))
            ;; "List archive contents."
            (lambda (file)
              (if (dired-guess-shell-gnutar)
                  (concat (dired-guess-shell-gnutar) " tvf")
                  "tar tvf")))

      ;; "REGEXPS for compressed archives must come before the .Z rule
      ;; to be recognized:"
      (list "\\.tar\\.Z\\'"
            ;; "Untar it."
            (lambda (file)
              (if (dired-guess-shell-gnutar)
                  (concat (dired-guess-shell-gnutar) " zxvf")
                  (concat "zcat * | tar xvf -")))
            ;; "Optional conversion to gzip format."
            (lambda (file)
              (concat "znew" (if (dired-guess-shell-gzip-quiet) " -q" "")
                      " " (or (dired-guess-shell-znew-switches) ""))))

      ;; "gzip'ed archives"
      (list "\\.t\\(ar\\.\\)?gz\\'"
            (lambda (file)
              (if (dired-guess-shell-gnutar)
                  (concat (dired-guess-shell-gnutar) " zxvf")
                  (concat "gunzip -qc * | tar xvf -")))
            (lambda (file)
              (if (dired-guess-shell-gnutar)
                  (concat "mkdir " (file-name-sans-extension file)
                          "; " (dired-guess-shell-gnutar) " -C "
                          (file-name-sans-extension file) " -zxvf")
                  (concat "mkdir " (file-name-sans-extension file)
                          "; gunzip -qc * | tar -C "
                          (file-name-sans-extension file) " -xvf -")))
            (lambda (file)
              (concat "gunzip"
                      (if (dired-guess-shell-gzip-quiet) " -q" "")))
            (lambda (file)
              (if (dired-guess-shell-gnutar)
                  (concat (dired-guess-shell-gnutar) " ztvf")
                  (concat "gunzip -qc * | tar tvf -"))))

      ;; "bzip2'ed archives"
      (list "\\.t\\(ar\\.bz2\\|bz\\)\\'"
            "bunzip2 -c * | tar xvf -"
            (lambda (file)
              (concat "mkdir " (file-name-sans-extension file)
                      "; bunzip2 -c * | tar -C "
                      (file-name-sans-extension file) " -xvf -"))
            "bunzip2")

      ;; "xz'ed archives"
      (list "\\.t\\(ar\\.\\)?xz\\'"
            "unxz -c * | tar xvf -"
            (lambda (file)
              (concat "mkdir " (file-name-sans-extension file)
                      "; unxz -c * | tar -C "
                      (file-name-sans-extension file) " -xvf -"))
            "unxz")

      ;; "zstandard archives"
      '("\\(?:\\.tar\\.zst\\|\\.tzst\\)\\'" "unzstd -c ? | tar -xf -")
      '("\\.zst\\'" "unzstd --rm")

      '("\\.shar\\.Z\\'" "zcat * | unshar")
      '("\\.shar\\.g?z\\'" "gunzip -qc * | unshar")

      '("\\.e?ps\\'" "ghostview" "xloadimage" "lpr")
      (list "\\.e?ps\\.g?z\\'" "gunzip -qc * | ghostview -"
            (lambda (file)
              (concat "gunzip"
                      (if (dired-guess-shell-gzip-quiet) " -q" ""))))
      (list "\\.e?ps\\.Z\\'" "zcat * | ghostview -"
            (lambda (file)
              (concat "znew" (if (dired-guess-shell-gzip-quiet) " -q" "")
                      " " (or (dired-guess-shell-znew-switches) ""))))

      (list "\\.patch\\'"
            (lambda (file)
              ;; `(ignore-errors (vc-responsible-backend
              ;; default-directory))' with no vc: nil, so not Git.
              (if (eq? (let ((f (*vc-responsible-backend-function*)))
                         (and f (guard (e (#t #f))
                                (f (default-directory)))))
                       'Git)
                  "cat * | git apply"
                  "cat * | patch")))
      (list "\\.patch\\.g?z\\'" "gunzip -qc * | patch"
            (lambda (file)
              (concat "gunzip"
                      (if (dired-guess-shell-gzip-quiet) " -q" ""))))
      (list "\\.patch\\.Z\\'" "zcat * | patch"
            (lambda (file)
              (concat "znew" (if (dired-guess-shell-gzip-quiet) " -q" "")
                      " " (or (dired-guess-shell-znew-switches) ""))))

      ;; "The following four extensions are useful with dired-man".
      (list "\\.\\(?:[0-9]\\|man\\)\\'"
            (lambda (file)
              (let ((loc ((*man-support-local-filenames-function*))))
                (cond ((eq? loc 'man-db) "man -l")
                      ((eq? loc 'man) "man ./")
                      (else
                       "cat * | tbl | nroff -man -h | col -b")))))
      (list "\\.\\(?:[0-9]\\|man\\)\\.g?z\\'"
            (lambda (file)
              (let ((loc ((*man-support-local-filenames-function*))))
                (cond ((eq? loc 'man-db) "man -l")
                      ((eq? loc 'man) "man ./")
                      (else "gunzip -qc * | tbl | nroff -man -h | col -b"))))
            (lambda (file)
              (concat "gunzip"
                      (if (dired-guess-shell-gzip-quiet) " -q" ""))))
      (list "\\.[0-9]\\.Z\\'"
            (lambda (file)
              (let ((loc ((*man-support-local-filenames-function*))))
                (cond ((eq? loc 'man-db) "man -l")
                      ((eq? loc 'man) "man ./")
                      (else "zcat * | tbl | nroff -man -h | col -b"))))
            (lambda (file)
              (concat "znew" (if (dired-guess-shell-gzip-quiet) " -q" "")
                      " " (or (dired-guess-shell-znew-switches) ""))))
      '("\\.pod\\'" "perldoc" "pod2man * | nroff -man")

      '("\\.uu\\'" "uudecode")          ; "for uudecoded files"
      '("\\.sh\\'" "sh")                ; "execute shell scripts"
      '("\\.tex\\'" "latex" "tex")
      '("\\.texi\\(nfo\\)?\\'" "makeinfo" "texi2dvi")
      '("\\.rpm\\'" "rpm -qilp" "rpm -ivh")
      '("\\.dia\\'" "dia")
      '("\\.mgp\\'" "mgp")

      ;; "Some other popular archivers."
      (list "\\.zip\\'" "unzip" "unzip -l"
            (lambda (file)
              (concat "unzip" (if (dired-guess-shell-gzip-quiet) " -q" "")
                      " -d " (file-name-sans-extension file))))
      '("\\.zoo\\'" "zoo x//")
      '("\\.lzh\\'" "lharc x")
      '("\\.arc\\'" "arc x")
      '("\\.shar\\'" "unshar")
      '("\\.rar\\'" "unrar x")
      '("\\.7z\\'" "7z x")

      ;; "Compression."
      (list "\\.g?z\\'"
            (lambda (file)
              (concat "gunzip"
                      (if (dired-guess-shell-gzip-quiet) " -q" ""))))
      '("\\.dz\\'" "dictunzip")
      '("\\.bz2\\'" "bunzip2")
      '("\\.xz\\'" "unxz")
      (list "\\.Z\\'" "uncompress"
            (lambda (file)
              (concat "znew" (if (dired-guess-shell-gzip-quiet) " -q" "")
                      " " (or (dired-guess-shell-znew-switches) ""))))

      '("\\.sign?\\'" "gpg --verify")))

    (*dired-guess-shell-alist-optional*
     (list
      '("\\.dvi\\'" "xdvi" "dvips")     ; "preview and printing"
      '("\\.au\\'" "play")              ; "play Sun audiofiles"
      '("\\.mpe?g\\'\\|\\.avi\\'" "xine -p")
      '("\\.ogg\\'" "ogg123")
      '("\\.mp3\\'" "mpg123")
      '("\\.wav\\'" "play")
      '("\\.hqx\\'" "mcvert")
      '("\\.xbm\\'" "bitmap")           ; "view X11 bitmaps"
      '("\\.gp\\'" "gnuplot")
      '("\\.p[bgpn]m\\'" "xloadimage")
      '("\\.gif\\'" "xloadimage")       ; "view gif pictures"
      '("\\.tif\\'" "xloadimage")
      '("\\.png\\'" "display")          ; "xloadimage 4.1 doesn't grok PNG"
      '("\\.jpe?g\\'" "xloadimage")
      '("\\.fig\\'" "xfig")             ; "edit fig pictures"
      '("\\.out\\'" "xgraph")           ; "for plotting purposes."
      '("\\.pdf\\'" "xpdf")
      '("\\.doc\\'" "antiword" "strings")))

    (define (dired-guess-default files)
      "Return a shell command, or a list of commands, appropriate for FILES.
See `dired-guess-shell-alist-user'."
      ;; `dired-aux.el:1296'.
      ;;--------------------------------------------------------------
      (parameterize ((*case-fold-search*
                      (dired-guess-shell-case-fold-search)))
        (let* ((programs
                (delete-dups
                 (map (lambda (command)
                        (if (procedure? command)
                            (command (car files))
                            command))
                      (seq-reduce
                       append
                       (map cdr
                            (seq-filter
                             (lambda (elem)
                               (seq-every-p
                                (lambda (file)
                                  (string-match-p (car elem) file))
                                files))
                             (append (dired-guess-shell-alist-user)
                                     (*dired-guess-shell-alist-default*)
                                     (*dired-guess-shell-alist-optional*))))
                       '())))))
          (if (= (length programs) 1)
              (car programs)
              programs))))

    (define (dired-guess-shell-command prompt files)
      "Ask user with PROMPT for a shell command, guessing a default from FILES."
      ;; `dired-aux.el:1322'.
      ;;--------------------------------------------------------------
      (let ((default (shell-command-guess files))
            (default-list #f)
            (val #f))
        (if (null? default)             ; "Nothing to guess"
            (read-shell-command prompt #f dired-shell-command-history)
            (begin
              (set! prompt (replace-regexp-in-string ": $" " " prompt))
              (if (list? default)
                  ;; "More than one guess"
                  (begin
                    (set! default-list default)
                    (set! default (car default))
                    (set! prompt
                          (concat prompt
                                  (format "{%d guesses} "
                                          (length default-list)))))
                  ;; "Just one guess"
                  (set! default-list (list default)))
              ;; "Put the first guess in the prompt but not in the initial
              ;; value."
              (set! prompt (concat prompt (format "[%s]: " default)))
              ;; "All guesses can be retrieved with M-n"
              (set! val (read-shell-command prompt #f
                                            dired-shell-command-history
                                            default-list))
              ;; "If we got a return, then return default."
              (if (equal? val "") default val)))))

    (define (shell-command-guess files)
      "Return a list of shell commands, appropriate for FILES.
The list is populated by calling functions from
`shell-command-guess-functions'.  Each function receives the list
of commands and the list of file names and returns the same list
after adding own commands to the composite list."
      ;; `dired-aux.el:1371'.
      ;;--------------------------------------------------------------
      (let ((commands '()))
        (run-hook-wrapped (*shell-command-guess-functions*)
                          (lambda (fun)
                            (set! commands (fun commands files))
                            #f))
        commands))

    (define (shell-command-guess-dired-user commands files)
      "Populate COMMANDS using `dired-guess-shell-alist-user'.
This excludes `dired-guess-shell-alist-default' and
`dired-guess-shell-alist-optional'."
      ;; `dired-aux.el:1384'.
      ;;--------------------------------------------------------------
      (parameterize ((*dired-guess-shell-alist-default* '())
                     (*dired-guess-shell-alist-optional* '()))
        (append (ensure-list (dired-guess-default files)) commands)))

    (define (shell-command-guess-dired-default commands files)
      "Populate COMMANDS using `dired-guess-shell-alist-default'.
This excludes `dired-guess-shell-alist-user' and
`dired-guess-shell-alist-optional'."
      ;; `dired-aux.el:1392'.
      ;;--------------------------------------------------------------
      (parameterize ((dired-guess-shell-alist-user '())
                     (*dired-guess-shell-alist-optional* '()))
        (append (ensure-list (dired-guess-default files)) commands)))

    (define (shell-command-guess-dired-optional commands files)
      "Populate COMMANDS using `dired-guess-shell-alist-optional'.
This excludes `dired-guess-shell-alist-user' and
`dired-guess-shell-alist-default'."
      ;; `dired-aux.el:1400'.
      ;;--------------------------------------------------------------
      (parameterize ((dired-guess-shell-alist-user '())
                     (*dired-guess-shell-alist-default* '()))
        (append (ensure-list (dired-guess-default files)) commands)))

    (define (shell-command-guess-mailcap commands files)
      "Populate COMMANDS by MIME types of FILES."
      ;; `dired-aux.el:1410'. The C's `(require 'mailcap)` and
      ;; `mailcap-file-default-commands`; mailcap.el is not ported.
      ;;--------------------------------------------------------------
      (error "shell-command-guess-mailcap: mailcap.el is not ported"))

    (define (shell-command-guess-xdg commands files)
      "Populate COMMANDS by XDG configuration for FILES."
      ;; `dired-aux.el:1418`. The C's `xdg-mime`/`xdg-desktop-read-file`;
      ;; xdg.el is not ported.
      ;;--------------------------------------------------------------
      (error "shell-command-guess-xdg: xdg.el is not ported"))

    ;; **Declared after the functions it lists**, not where the C's
    ;; `defcustom` stands: Emacs's value is a quoted list of *symbols*
    ;; resolved through the obarray at call time, and this tree's list
    ;; holds the procedures themselves - so each must be defined before
    ;; the declaration evaluates (a binding is a value, the
    ;; `define-key` rule). `shell-command-guess-mailcap`/`-xdg` are the
    ;; C's entries between these; both need unported packages
    ;; (mailcap.el, xdg.el), so they are named gaps rather than
    ;; functions that always fail.
    (define-custom *shell-command-guess-functions*
      (list shell-command-guess-dired-optional
            shell-command-guess-dired-default
            shell-command-guess-dired-user)
      "List of functions that guess shell commands for files.
Each function receives a list of commands and a list of file names
and should return the same list of commands with changes
such as new commands added to the beginning of the list.
In this case the commands from the last entry
will be at the top of the resulted list."
      :type '(repeat
              (choice (function-item shell-command-guess-dired-user)
                      (function-item shell-command-guess-dired-default)
                      (function-item shell-command-guess-dired-optional)
                      (function-item shell-command-guess-mailcap)
                      (function-item shell-command-guess-xdg)
                      (function-item shell-command-guess-open)
                      (function :tag "Custom function")))
      :group 'dired
      :version "30.1")

    (define-custom *shell-command-guess-open*
      (cond ((executable-find "xdg-open") "xdg-open")
            ;; `(memq system-type '(gnu/linux darwin))' - this tree is
            ;; GNU/Linux, and there is no system-type; the arm is taken.
            (#t "open"))
      "A shell command to open a file externally."
      ;; Emacs has a *variable* and a *function* both named
      ;; `shell-command-guess-open' (a Lisp-2); the function keeps the
      ;; name and the variable is the tree's starred parameter, as
      ;; `comment-add`'s split does.
      :type '(choice (const :tag "None" nil) string)
      :group 'dired
      :version "30.1")

    (define (shell-command-guess-open commands files)
      "Populate COMMANDS by the `open' command."
      ;; `dired-aux.el:1456'.
      ;;--------------------------------------------------------------
      (append (ensure-list (*shell-command-guess-open*)) commands))

    (define (shell-command-do-open files)
      "Open each of FILES using an external program.
This \"opens\" the file(s) using the external command that is most
appropriate for the file(s) according to the system conventions."
      ;; `dired-aux.el:1464'. The C's system-type cond is a GNU/Linux
      ;; `(call-process command nil 0 nil file)' here (DESTINATION 0 =
      ;; discard output; this tree's `call-process` takes 0 the same
      ;; way); the ms-dos/windows-nt/cygwin/darwin arms cannot arise on
      ;; this platform and are not carried. The C's Windows "start" ->
      ;; "open" rewrite is likewise unreachable.
      ;;--------------------------------------------------------------
      (let ((command (*shell-command-guess-open*)))
        (if command
            (for-each (lambda (file)
                        (call-process command #f 0 #f file))
                      files)
            (error "Open not supported on this system"))))

    (define-command (dired-do-open arg)
      "Open all marked (or next ARG) files using an external program.
This \"opens\" the file(s) using the external command that is most
appropriate for the file(s) according to the system conventions.
If files are marked, run the command on each marked file.  Otherwise,
run it on the next ARG files, or on the file at mouse-click, or on the
file at point.  The appropriate command to \"open\" a file on each
system is determined by `shell-command-guess-open'."
      (interactive (list (current-prefix-arg)))
      ;; `dired-aux.el:1489'. `mouse-event-p`/`mouse-set-point` are
      ;; `mouse.el`'s; the last nonmenu event is `keyboard.scm`'s.
      ;;--------------------------------------------------------------
      (shell-command-do-open
       (if (mouse-event-p (*last-nonmenu-event*))
           (save-excursion
             (mouse-set-point (*last-nonmenu-event*))
             (dired-get-marked-files #f arg))
           (dired-get-marked-files #f arg))))

    ;;----------------------------------------------------------------
    ;; Compression (`dired-aux.el:1548'-`:1985')
    ;;------------------------------------------------------------------

    (define (dired-compress)
      ;; Compress or uncompress the current file.
      ;; Return nil for success, offending filename else.
      ;; `dired-aux.el:1548'.
      ;;
      ;; Emacs's `(let* (buffer-read-only ...) ...)` binds the
      ;; buffer-local to nil; `*inhibit-read-only*` is how this tree
      ;; spells that binding.
      ;;--------------------------------------------------------------
      (parameterize ((*inhibit-read-only* #t))
        (let* ((from-file (dired-get-filename))
               (new-file (dired-compress-file from-file)))
          (if new-file
              (let ((start (point)))
                ;; Remove any preexisting entry for the name NEW-FILE.
                (ignore-errors (dired-remove-entry new-file))
                (goto-char start)
                ;; Now replace the current line with an entry for NEW-FILE,
                ;; if it exists.  But don't remove the current line if
                ;; either FROM-FILE or NEW-FILE is a directory, because
                ;; compressing/uncompressing directories doesn't remove the
                ;; original.  If NEW-FILE doesn't exist, assume that we are
                ;; out of sync with the current directory, and revert it.
                (if (file-exists-p new-file)
                    (if (or (file-directory-p from-file)
                            (file-directory-p new-file))
                        (dired-add-entry new-file #f #t)
                        (dired-update-file-line new-file))
                    (dired-fun-in-all-buffers (dired-current-directory)
                                              #f revert-buffer))
                #f)
              (begin
                (dired-log (concat "Failed to (un)compress " from-file))
                from-file)))))

    (define dired-compress-file-suffixes
      '(("\\.tar\\.gz\\'" "" "gzip -dc %i | tar -xf -")
        ("\\.tar\\.xz\\'" "" "xz -dc %i | tar -xf -")
        ("\\.tgz\\'" "" "gzip -dc %i | tar -xf -")
        ("\\.gz\\'" "" "gzip -d")
        ("\\.lz\\'" "" "lzip -d")
        ("\\.Z\\'" "" "uncompress")
        ;; For .z, try gunzip.  It might be an old gzip file,
        ;; or it might be from compact? pack? (which?) but gunzip handles both.
        ("\\.z\\'" "" "gzip -d")
        ("\\.dz\\'" "" "dictunzip")
        ("\\.tbz\\'" ".tar" "bunzip2")
        ("\\.bz2\\'" "" "bunzip2")
        ("\\.xz\\'" "" "unxz")
        ("\\.zip\\'" "" "unzip -o -d %o %i")
        ("\\.tar\\.zst\\'" "" "unzstd -c %i | tar -xf -")
        ("\\.tzst\\'" "" "unzstd -c %i | tar -xf -")
        ("\\.zst\\'" "" "unzstd --rm")
        ("\\.7z\\'" "" "7z x -aoa -o%o %i")
        ;; This item controls naming for compression.
        ("\\.tar\\'" ".tgz" #f)))
    ;; ^ GNU Emacs's `dired-compress-file-suffixes' (`dired-aux.el:1571'):
    ;; "Control changes in file name suffixes for compression and
    ;; uncompression. Each element specifies one transformation rule, and
    ;; has the form: (REGEXP NEW-SUFFIX PROGRAM). The rule applies when
    ;; the old file name matches REGEXP. The new file name is computed by
    ;; deleting the part that matches REGEXP (as well as anything after
    ;; that), then adding NEW-SUFFIX in its place. If PROGRAM is
    ;; non-nil, the rule is an uncompression rule, and uncompression is
    ;; done by running PROGRAM. Within PROGRAM, %i denotes the input
    ;; file, and %o denotes the output file. Otherwise, the rule is a
    ;; compression rule, and compression is done with gzip. ARGS are
    ;; command switches passed to PROGRAM."
    ;; A user is meant to `setq' this (`dired-compress-file` reads it),
    ;; so the self-assignment marks it mutable against the compiler's
    ;; constant folding - the `*enable-disabled-menus-and-buttons*' rule.
    (set! dired-compress-file-suffixes dired-compress-file-suffixes)

    (define-custom *dired-compress-file-default-suffix* #f
      "Default suffix for compressing a single file.
If nil, \".gz\" will be used."
      :type '(choice (const :tag ".gz" nil) string)
      :group 'dired
      :version "28.1")

    (define dired-compress-file-alist
      '(("\\.gz\\'" . "gzip -9f %i")
        ("\\.bz2\\'" . "bzip2 -9f %i")
        ("\\.xz\\'" . "xz -9f %i")
        ("\\.zst\\'" . "zstd -qf -19 --rm -o %o %i")))
    ;; ^ GNU Emacs's `dired-compress-file-alist' (`dired-aux.el:1655'):
    ;; "Controls the compression shell command for `dired-do-compress-to'.
    ;; Each element is (REGEXP . CMD), where REGEXP is the name of the
    ;; archive to which you want to compress, and CMD is the corresponding
    ;; command. Within CMD, %i denotes the input file(s), and %o denotes
    ;; the output file. %i path(s) are relative, while %o is absolute."
    (set! dired-compress-file-alist dired-compress-file-alist)

    (define-custom *dired-compress-directory-default-suffix* #f
      "Default suffix for compressing a directory.
If nil, \".tar.gz\" will be used."
      :type '(choice (const :tag ".tar.gz" nil) string)
      :group 'dired
      :version "28.1")

    (define dired-compress-files-alist
      '(("\\.tar\\.gz\\'" . "tar -cf - %i | gzip -c9 > %o")
        ("\\.tar\\.bz2\\'" . "tar -cf - %i | bzip2 -c9 > %o")
        ("\\.tar\\.xz\\'" . "tar -cf - %i | xz -c9 > %o")
        ("\\.tar\\.zst\\'" . "tar -cf - %i | zstd -19 -o %o")
        ("\\.tar\\.lz\\'" . "tar -cf - %i | lzip -c9 > %o")
        ("\\.tar\\.lzo\\'" . "tar -cf - %i | lzop -c9 > %o")
        ("\\.zip\\'" . "zip %o -r --filesync %i")
        ("\\.pax\\'" . "pax -wf %o %i")))
    ;; ^ GNU Emacs's `dired-compress-files-alist' (`dired-aux.el:1681'):
    ;; "Controls the compression shell command for `dired-do-compress-to'.
    ;; Each element is (REGEXP . CMD), where REGEXP is the name of the
    ;; archive to which you want to compress, and CMD is the corresponding
    ;; command. Within CMD, %i denotes the input file(s), and %o denotes
    ;; the output file. %i path(s) are relative, while %o is absolute."
    (set! dired-compress-files-alist dired-compress-files-alist)

    (define-command (dired-do-compress-to)
      "Compress selected files and directories to an archive.
Prompt for the archive file name.
Choose the archiving command based on the archive file-name extension
and `dired-compress-files-alist'."
      (interactive)
      ;; `dired-aux.el:1695'.
      ;;--------------------------------------------------------------
      (let* ((in-files (dired-get-marked-files #f #f #f #f #t))
             (out-file (expand-file-name (read-file-name "Compress to: ")))
             (rule (cl-find-if
                    (lambda (x)
                      (string-match (car x) out-file))
                    dired-compress-files-alist)))
        (cond ((not rule)
               (error "No compression rule found for ~a, see `dired-compress-files-alist'"
                      out-file))
              ((and (file-exists-p out-file)
                    (not (y-or-n-p
                          (format "%s exists, overwrite?"
                                  (abbreviate-file-name out-file)))))
               (message "Compression aborted"))
              (else
               (when (zero?
                      (dired-shell-command
                       (format-spec
                        (cdr rule)
                        (list
                         (cons #\o (shell-quote-argument
                                    (file-local-name out-file)))
                         (cons #\i (mapconcat
                                    (lambda (in-file)
                                      (shell-quote-argument
                                       (file-relative-name in-file)))
                                    in-files " "))))))
                 (message (ngettext "Compressed %d file to %s"
                                    "Compressed %d files to %s"
                                    (length in-files))
                          (length in-files)
                          (file-name-nondirectory out-file))))))
        (dired-post-do-command))

    (define (%dired-compress-fallback file)
      ;; The C's `(file-error ...)' handler of `dired-compress-file`'s
      ;; last arm: the platform has no `gzip' (the program search is a
      ;; `file-error'), so try the old `compress' program.
      ;;
      ;; Emacs's `condition-case' catches `file-error' only; this tree
      ;; has one error condition, so the guard that reaches here is
      ;; broad and re-raises a quit - the `find-backup-file-name'
      ;; rule. The guard is also narrower than Emacs's: it wraps the
      ;; shell command (and the rename) rather than the whole `cond',
      ;; so that the `user-error' calls above it are not swallowed.
      ;;--------------------------------------------------------------
      (if (not (dired-check-process (concat "Compressing " file)
                                    "compress" "-f"
                                    (file-local-name file)))
          ;; Don't use NEWNAME with `compress'.
          (concat file ".Z")
          #f))

    (define (dired-compress-file file)
      "Compress or uncompress FILE.
Return the name of the compressed or uncompressed file.
Return nil if no change in files."
      ;; `dired-aux.el:1723'.
      ;;--------------------------------------------------------------
      (let ((handler (find-file-name-handler file 'dired-compress-file))
            (suffix #f)
            (newname #f)
            (suffixes dired-compress-file-suffixes)
            (command #f))
        ;; See if any suffix rule matches this file name.
        ;;
        ;; Emacs's `(let (case-fold-search) ...)` binds the match's case
        ;; folding off; `parameterize` is this tree's dynamic binding.
        (parameterize ((*case-fold-search* #f))
          (let loop ((rest suffixes))
            (cond ((null? rest) #f)
                  ((string-match (car (car rest)) file)
                   (set! suffix (car rest)))
                  (else (loop (cdr rest))))))
        ;; If so, compute desired new name.
        (if suffix
            (set! newname (concat (substring file 0 (match-beginning 0))
                                  (nth 1 suffix))))
        (cond (handler
               (handler 'dired-compress-file file))
              ((file-symlink-p file)
               #f)
              ((and suffix
                    (begin (set! command (nth 2 suffix)) command))
               (if (string-match "%[io]" command)
                   (begin
                     (set! newname (file-name-as-directory newname))
                     (dired-shell-command
                      (replace-regexp-in-string
                       "%o" (shell-quote-argument (file-local-name newname))
                       (replace-regexp-in-string
                        "%i" (shell-quote-argument (file-local-name file))
                        command #f #t)
                       #f #t)))
                   ;; We found an uncompression rule.
                   (let ((match (string-search " " command))
                         (msg (concat "Uncompressing " file)))
                     (if (if match
                             (dired-check-process
                              msg
                              (substring command 0 match)
                              (substring command (+ match 1))
                              (file-local-name file))
                             (dired-check-process msg
                                                  command
                                                  (file-local-name file)))
                         #f
                         newname))))
              (else
               ;; We don't recognize the file as compressed, so compress it.
               ;; Try gzip; if we don't have that, use compress.
               (if (file-directory-p file)
                   (let* ((suffix (or (*dired-compress-directory-default-suffix*)
                                      ".tar.gz"))
                          (rule (cl-find-if
                                 (lambda (x)
                                   (string-match-p (car x) suffix))
                                 dired-compress-files-alist)))
                     (if rule
                         (guard (e ((quit-condition? e) (raise e))
                                   (else (%dired-compress-fallback file)))
                           (let ((out-name (concat file suffix)))
                             (call-with-buffer-local
                              'default-directory (file-name-directory file)
                              (lambda ()
                                (dired-shell-command
                                 (replace-regexp-in-string
                                  "%o" (shell-quote-argument
                                        (file-local-name out-name))
                                  (replace-regexp-in-string
                                   "%i" (shell-quote-argument
                                         (file-name-nondirectory file))
                                   (cdr rule)
                                   #f #t)
                                  #f #t))))
                             out-name))
                         (user-error
                          "No compression rule found for `dired-compress-directory-default-suffix' ~a, see `dired-compress-files-alist' for the supported suffixes list"
                          (or (*dired-compress-directory-default-suffix*)
                              'nil))))
                   (let* ((suffix (or (*dired-compress-file-default-suffix*)
                                      ".gz"))
                          (out-name (concat file suffix))
                          (rule (cl-find-if
                                 (lambda (x)
                                   (string-match-p (car x) suffix))
                                 dired-compress-file-alist)))
                     (if (not rule)
                         (user-error
                          "No compression rule found for suffix ~a, see `dired-compress-file-alist' for the supported suffixes list"
                          (or (*dired-compress-file-default-suffix*) 'nil))
                         (guard (e ((quit-condition? e) (raise e))
                                   (else (%dired-compress-fallback file)))
                           (and (file-exists-p file)
                                (or (not (file-exists-p out-name))
                                    (y-or-n-p
                                     (format
                                      "File %s already exists.  Really compress? "
                                      out-name)))
                                (dired-shell-command
                                 (replace-regexp-in-string
                                  "%o" (shell-quote-argument
                                        (file-local-name out-name))
                                  (replace-regexp-in-string
                                   "%i" (shell-quote-argument
                                         (file-local-name file))
                                   (cdr rule)
                                   #f #t)
                                  #f #t))
                                (or (file-exists-p out-name)
                                    (begin
                                      (set! out-name (concat file ".z"))
                                      out-name))
                                ;; Rename the compressed file to
                                ;; NEWNAME if it hasn't got that name
                                ;; already.
                                (if (and newname
                                         (not (equal? newname out-name)))
                                    (begin
                                      (rename-file out-name newname #t)
                                      newname)
                                    out-name))))))))))

    (define (dired-mark-confirm op-symbol arg)
      ;; Request confirmation from the user that the operation described
      ;; by OP-SYMBOL is to be performed on the marked files.
      ;; Confirmation consists in a y-or-n question with a file list
      ;; pop-up unless OP-SYMBOL is a member of `dired-no-confirm'.
      ;; The files used are determined by ARG (as in
      ;; `dired-get-marked-files').
      ;; `dired-aux.el:2010'.
      ;;--------------------------------------------------------------
      (or (eq? (*dired-no-confirm*) #t)
          (and (pair? (*dired-no-confirm*))
               (memq op-symbol (*dired-no-confirm*)))
          ;; Pass t for DISTINGUISH-ONE-MARKED so that a single file
          ;; which is marked pops up a window.  That will help the user
          ;; see it isn't the current line file.
          (let ((files (dired-get-marked-files #t arg #f #t #t))
                (string (if (eq? op-symbol 'compress)
                            "Compress or uncompress"
                            (capitalize (symbol-name op-symbol)))))
            (dired-mark-pop-up #f op-symbol files y-or-n-p
                               (concat string " "
                                       (dired-mark-prompt arg files) "? ")))))

    (define (dired-map-over-marks-check fun arg op-symbol . rest)
      ;; Map FUN over marked files (with second ARG like in
      ;; `dired-map-over-marks') and display failures.
      ;;
      ;; FUN takes zero args.  It returns non-nil (the offending object,
      ;; e.g. the short form of the filename) for a failure and probably
      ;; logs a detailed error explanation using function `dired-log'.
      ;;
      ;; OP-SYMBOL is a symbol describing the operation performed (e.g.
      ;; `compress').  It is used with `dired-mark-pop-up' to prompt the
      ;; user (e.g. with `Compress * [2 files]? ') and to display errors
      ;; (e.g. "Failed to compress 1 of 2 files - type W to see why
      ;; (\"foo\")").
      ;;
      ;; SHOW-PROGRESS if non-nil means redisplay dired after each
      ;; file.  `dired-aux.el:2017'; FUN is a procedure here where
      ;; Emacs passes a symbol to `funcall' (`eval.scm`'s rule).
      ;;--------------------------------------------------------------
      (let ((show-progress (and (pair? rest) (car rest))))
        (if (dired-mark-confirm op-symbol arg)
            (let* ((total-list        ; all of FUN's return values
                    (dired-map-over-marks (fun) arg show-progress))
                   (total (length total-list))
                   (failures (delq #f total-list))
                   (count (length failures))
                   (string (if (eq? op-symbol 'compress)
                               "Compress or uncompress"
                               (capitalize (symbol-name op-symbol)))))
              (if (not (pair? failures))
                  (message (ngettext "%s: %d file." "%s: %d files." total)
                           string total)
                  ;; end this bunch of errors:
                  (dired-log-summary
                   (format (ngettext "Failed to %s %d of %d file"
                                     "Failed to %s %d of %d files"
                                     total)
                           (downcase string) count total)
                   failures)))
            #f)))

    (define-command (dired-do-compress . rest)
      "Compress or uncompress marked (or next ARG) files.
If invoked on a directory, compress all of the files in
the directory and all of its subdirectories, recursively,
into a .tar.gz archive.
If invoked on a .tar.gz or a .tgz or a .zip or a .7z archive,
uncompress and unpack all the files in the archive.

When called from Lisp, if ARG is the symbol `marked', compress
only the marked files, or none if no files are marked."
      (interactive "P")
      ;; `dired-aux.el:1931'.
      ;;--------------------------------------------------------------
      (dired-map-over-marks-check dired-compress
                                  (and (pair? rest) (car rest))
                                  'compress #t))

    ;;----------------------------------------------------------------
    ;; Relisting and adding entries (`dired-aux.el:1997'-`:2238')
    ;;------------------------------------------------------------------

    ;; `*dired-insert-subdir-function*` is `dired.scm`'s seam (declared
    ;; there beside `*dired-goto-subdir-function*`, because
    ;; `dired-insert-old-subdirs` - dired.el's - is a caller too). This
    ;; library installs it at the end, beside the other two.

    (define-command (dired-do-redisplay . rest)
      "Redisplay all marked (or next ARG) files.
If on a subdir line, redisplay that subdirectory.  In that case,
a prefix arg lets you edit the `ls' switches used for the new listing.

Dired remembers switches specified with a prefix arg, so that reverting
the buffer will not reset them.  However, using `dired-undo' to re-insert
or delete subdirectories can bypass this machinery.  Hence, you sometimes
may have to reset some subdirectory switches after a `dired-undo'.
You can reset all subdirectory switches to the default using
\\<dired-mode-map>\\[dired-reset-subdir-switches].
See Info node `(emacs)Subdir switches' for more details.

When called from Lisp, if ARG is the symbol `marked', redisplay
only the marked files, or none if no files are marked."
      ;; "Moves point if the next ARG files are redisplayed."
      ;; `dired-aux.el:1997'.
      ;;--------------------------------------------------------------
      (interactive (list (current-prefix-arg) #t))
      (let ((arg (and (pair? rest) (car rest)))
            (test-for-subdir (and (pair? rest) (pair? (cdr rest))
                                  (cadr rest))))
        (if (and test-for-subdir (dired-get-subdir))
            (let* ((dir (dired-get-subdir))
                   ;; The C's `(assoc-string dir dired-switches-alist)':
                   ;; `assoc-string' is not ported and the alist's keys
                   ;; are ordinary strings, so `assoc' is the same test
                   ;; here. `(cdr nil)' is nil in Elisp and an error in
                   ;; Scheme, hence the test.
                   (entry (assoc dir (dired-switches-alist)))
                   (switches (and entry (cdr entry))))
              ((or (*dired-insert-subdir-function*)
                   (error "dired-insert-subdir is not ported yet"))
               dir
               (if arg
                   (read-from-minibuffer
                    "Switches for listing: "
                    (or switches
                        (dired-subdir-switches)
                        (dired-actual-switches)))
                   #f)))
            (begin
              (message "Redisplaying...")
              ;; "message much faster than making dired-map-over-marks
              ;; show progress"
              (dired-uncache
               (let ((d (dired-directory)))
                 (if (pair? d) (car d) d)))
              (dired-map-over-marks
               ;; "Postpone readin hook till we map over all marked files
               ;; (Bug#6810)."
               (parameterize ((*dired-after-readin-hook* '()))
                 (let ((fname (dired-get-filename #f #t)))
                   (if (not fname)
                       (error "No file on this line")
                       (begin
                         (message "Redisplaying... %s" fname)
                         (dired-update-file-line fname)))))
               arg)
              (run-hooks *dired-after-readin-hook*)
              (dired-move-to-filename)
              (message "Redisplaying...done")))))

    (define-command (dired-reset-subdir-switches)
      "Set `dired-switches-alist' to nil and revert Dired buffer."
      ;; `dired-aux.el:2042'.
      ;;--------------------------------------------------------------
      (interactive '())
      (set!dired-switches-alist! '())
      (revert-buffer))

    (define (dired-update-file-line file)
      ;; Delete the current line, and insert an entry for FILE.
      ;; If FILE is nil, then just delete the current line.
      ;; Keeps any marks that may be present in column one (doing this
      ;; here is faster than with dired-add-entry's optional arg).
      ;; Does not update other dired buffers.  Use dired-relist-entry for that.
      ;; `dired-aux.el:2048'.
      ;;--------------------------------------------------------------
      (let* ((opoint (line-beginning-position))
             (char (char-after opoint)))
        ;; Emacs's `(let (buffer-read-only) ...)' - the whole line
        ;; rewrite, `dired-add-entry' included, runs with the read-only
        ;; check inhibited.
        (parameterize ((*inhibit-read-only* #t))
          (delete-region opoint (begin (forward-line 1) (point)))
          (if file
              (begin
                (dired-add-entry file #f #t)
                ;; "Replace space by old marker without moving point.
                ;; Faster than goto+insdel inside a save-excursion?"
                (if char
                    (subst-char-in-region opoint (+ opoint 1) #\space char)))))
        (dired-move-to-filename)))

    (define (dired-add-file filename . rest)
      "Add a new Dired entry for FILENAME.
Optionally mark it with MARKER-CHAR (a character, else uses
`dired-marker-char')."
      ;; `dired-aux.el:2068'.
      ;;--------------------------------------------------------------
      (dired-fun-in-all-buffers
       (file-name-directory filename) (file-name-nondirectory filename)
       dired-add-entry filename (and (pair? rest) (car rest))))

    (define (dired-add-entry filename . rest)
      "Add a new Dired entry for FILENAME.
Optionally mark it with MARKER-CHAR (a character, else uses
`dired-marker-char').  Note that this adds the entry `out of order'
if files are sorted by time, etc.
Skips files that match `dired-trivial-filenames'.
Exposes hidden subdirectories if a file is added there."
      ;; `dired-aux.el:2077'. "If `dired-x' is loaded and
      ;; `dired-omit-mode' is enabled, skips files matching
      ;; `dired-omit-regexp'." - dired-x is not ported, so Emacs's
      ;; `(not (featurep 'dired-x))' is true and the entry is always
      ;; added; the omit arm is the only code left out of this function.
      ;;
      ;; `(if (dired--hidden-p) (dired-unhide-subdir))' is not carried
      ;; either: `dired-hide-subdir' is not ported, and
      ;; `dired--hidden-p' answers false for every position today, so
      ;; the C's unhide never runs.
      ;;--------------------------------------------------------------
      (let ((marker-char (and (pair? rest) (car rest)))
            (relative (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        ;; "Do it!"
        (set! filename (directory-file-name filename))
        ;; "Entry is always for files, even if they happen to also be
        ;; directories"
        (let* ((opoint (point))
               (cur-dir (dired-current-directory))
               (directory (if relative
                              cur-dir
                              (file-name-directory filename)))
               (reason #f))
          (set! filename
                (if relative
                    (file-relative-name filename directory)
                    (file-name-nondirectory filename)))
          (set! reason
                (call-with-current-continuation
                 (lambda (not-found)
                   (if (string=? directory cur-dir)
                       (begin
                         (end-of-line)
                         ;; "We are already where we should be, except
                         ;; when point is before the subdir line or its
                         ;; total line."
                         (let ((p (dired-after-subdir-garbage cur-dir)))
                           (if (< (point) p) (goto-char p))))
                       ;; "else try to find correct place to insert"
                       (if (dired-goto-subdir directory)
                           ;; "found - skip subdir and `total' line and
                           ;; uninteresting files like . and .
                           ;; This better not move into the next subdir!"
                           (dired-goto-next-nontrivial-file)
                           (not-found "Subdir not found")))
                   (parameterize ((*inhibit-read-only* #t))
                     (let ((opoint (point)))
                       (beginning-of-line)
                       (set! opoint (point))
                       ;; "Don't expand `.'. Show just the file name
                       ;; within directory."
                       (call-with-buffer-local
                        'default-directory directory
                        (lambda ()
                          (dired-insert-directory
                           directory
                           (concat (dired-actual-switches) " -d")
                           (list filename))))
                       (goto-char opoint)
                       ;; "Put in desired marker char."
                       (if marker-char
                           (parameterize
                               ((*dired-marker-char*
                                 (if (char? marker-char)
                                     marker-char
                                     (*dired-marker-char*))))
                             (dired-mark #f #f)))
                       ;; "Compensate for a bug in ange-ftp. It inserts
                       ;; the file's absolute name, rather than the
                       ;; relative one."
                       (goto-char opoint)
                       (let ((inserted-name (dired-get-filename 'verbatim)))
                         (if (file-name-directory inserted-name)
                             (let ((props #f))
                               (end-of-line)
                               (forward-char (- (string-length inserted-name)))
                               (set! props (text-properties-at (point)))
                               (delete-char (string-length inserted-name))
                               (let ((pt (point)))
                                 (insert filename)
                                 (set-text-properties pt (point) props))
                               (forward-char 1))
                             (forward-line 1)))
                       (forward-line -1)
                       (if (pair? (*dired-after-readin-hook*))
                           ;; "The subdir-alist is not affected... so we
                           ;; can run it right now:"
                           (save-excursion
                             (save-restriction
                               (beginning-of-line)
                               (narrow-to-region (point)
                                                 (line-beginning-position 2))
                               (run-hooks *dired-after-readin-hook*))))
                       (dired-move-to-filename))
                     ;; "return nil if all went well"
                     #f))))
          (if reason    ; "don't move away on failure"
              (goto-char opoint))
          (not reason))))                ; "return t on success, nil else"

    (define (dired-after-subdir-garbage dir)
      ;; Return pos of first file line of DIR, skipping header and total
      ;; or wildcard lines.
      ;; Important: never moves into the next subdir.
      ;; DIR is assumed to be unhidden.
      ;; `dired-aux.el:2191'.
      ;;--------------------------------------------------------------
      (save-excursion
        (or (dired-goto-subdir dir) (error "This cannot happen"))
        (forward-line 1)
        (let loop ()
          (if (and (not (eolp))           ; "don't cross subdir boundary"
                   (not (dired-move-to-filename)))
              (begin
                (forward-line 1)
                (loop))))
        (point)))

    (define (dired-remove-file file)
      "Remove entry FILE on each Dired buffer.
Note this doesn't delete FILE in the file system.
See `dired-delete-file' in case you wish that."
      ;; `dired-aux.el:2205'.
      ;;--------------------------------------------------------------
      (dired-fun-in-all-buffers
       (file-name-directory file) (file-name-nondirectory file)
       dired-remove-entry file))

    (define (dired-relist-file file)
      "Create or update the line for FILE in all Dired buffers it would belong in."
      ;; `dired-aux.el:2214'.
      ;;--------------------------------------------------------------
      (dired-fun-in-all-buffers (file-name-directory file)
                                (file-name-nondirectory file)
                                dired-relist-entry file))

    (define (dired-relist-entry file)
      ;; Relist the line for FILE, or just add it if it did not exist.
      ;; FILE must be an absolute file name.
      ;; `dired-aux.el:2220'.
      ;;--------------------------------------------------------------
      (let ((marker #f))
        ;; Emacs's `(let (buffer-read-only ...) ...)'.
        (parameterize ((*inhibit-read-only* #t))
          (save-excursion
            ;; "If cursor is already on FILE's line delete-region will
            ;; cause save-excursion to fail because of floating makers,
            ;; moving point to beginning of line.  Sigh."
            (if (dired-goto-file file)
                (begin
                  (beginning-of-line)
                  (set! marker (following-char))
                  (delete-region (point) (line-beginning-position 2))))
            (set! file (directory-file-name file))
            (dired-add-entry
             file
             (if (and marker (char=? marker #\space)) #f marker))))))

    ;;----------------------------------------------------------------
    ;; The copy/rename/symlink cluster and its `dired-create-files'
    ;; core (`dired-aux.el:2239'-`:3380')
    ;;------------------------------------------------------------------
    ;;
    ;; Ported in Emacs's file order. `dired-create-files` is the
    ;; workhorse behind cp/mv/ln/ln -s; everything after it is a command
    ;; that spells one call to it. The two functions that ask questions
    ;; (`dired-query`) take the remembered answer through a parameter
    ;; (`*overwrite-query*` and friends), because Emacs holds them in
    ;; dynamic variables and this tree spells dynamic binding with
    ;; `parameterize`.

    (define-custom dired-backup-overwrite #f
      "If non-nil, Dired makes backups of files before overwriting them.
By default, Dired asks whether to make a backup file for a file that
is about to be overwritten, but if this variable's value is `always',
that suppresses the confirmation, and backup files are always created."
      :type '(choice (const :tag "Do not backup files to be overwritten" nil)
                     (const :tag "Always backup files to be overwritten" always)
                     (other :tag
                            "Ask whether to backup files to be overwritten" t))
      :group 'dired)
    ;; ^ GNU Emacs's `dired-backup-overwrite' (`dired-aux.el:2239').

    (define (dired-handle-overwrite to)
      ;; GNU Emacs's `dired-handle-overwrite' (`dired-aux.el:2255'):
      ;; "Save old version of file TO that is to be overwritten."
      ;;
      ;; `dired-overwrite-confirmed' and `dired-backup-overwrite' are
      ;; the fluid variables dired-create-files binds.
      ;;--------------------------------------------------------------
      (let ((backup #f))
        (when (and (dired-backup-overwrite)
                   (*dired-overwrite-confirmed*)
                   (let ((names (find-backup-file-name to)))
                     (and (pair? names)
                          (begin (set! backup (car names)) backup)))
                   (or (eq? 'always (dired-backup-overwrite))
                       (dired-query *overwrite-backup-query*
                                    "Make backup for existing file `%s'? "
                                    to)))
          (rename-file to backup 0)     ; confirm overwrite of old backup
          (dired-relist-entry backup))))

    (define (dired-copy-file from to ok-flag)
      ;; GNU Emacs's `dired-copy-file' (`dired-aux.el:2271').
      ;;--------------------------------------------------------------
      (dired-handle-overwrite to)
      (dired-copy-file-recursive from to ok-flag
                                 (dired-copy-preserve-time) #t
                                 (dired-recursive-copies)
                                 (dired-copy-dereference)))

    (define-custom dired-create-destination-dirs #f
      "Whether Dired should create destination dirs when copying/moving files.
If nil, don't create non-existent destination directories.
If `ask', ask the user whether to create them.
If `always', create them without asking.

Also see `dired-create-destination-dirs-on-trailing-dirsep'."
      :type '(choice (const :tag "Never create non-existent dirs" nil)
                     (const :tag "Always create non-existent dirs" always)
                     (const :tag "Ask whether to create non-existent dirs" ask))
      :group 'dired
      :version "27.1")
    ;; ^ GNU Emacs's `dired-create-destination-dirs' (`dired-aux.el:2278').

    (define-custom dired-create-destination-dirs-on-trailing-dirsep #f
      "If non-nil, consider a file name ending in a slash as a directory to create.

If this variable is non-nil and a single destination file name of
a Dired command ends in a directory separator (/), that file name
will be treated as a non-existent directory, and that directory
will be created if the variable `dired-create-destination-dirs'
says so.

For example, if both `dired-create-destination-dirs' and this
option are non-nil, renaming a directory named `old_name' to
`new_name/' (note the trailing directory separator) will
create `new_name' if it does not already exist, and will
move `old_name' into it.  By contrast, if only `new_name'
(without the trailing /) is given, or this option or
`dired-create-destination-dirs' is nil, `old_name' will be
renamed to `new_name'."
      :type '(choice
              (const :tag "Create directories when destination ends in a slash" t)
              (const :tag "Do not create destination directories" nil))
      :group 'dired
      :version "29.1")
    ;; ^ GNU Emacs's `dired-create-destination-dirs-on-trailing-dirsep'
    ;; (`dired-aux.el:2291'). The docstring's escaped backslash is
    ;; Emacs's own `(\)' inside the doc string.

    (define (dired-maybe-create-dirs dir)
      ;; GNU Emacs's `dired-maybe-create-dirs' (`dired-aux.el:2314'):
      ;; "Create DIR if doesn't exist according to
      ;; `dired-create-destination-dirs'."
      ;;--------------------------------------------------------------
      (when (and (dired-create-destination-dirs)
                 (not (file-exists-p dir)))
        (if (or (eq? (dired-create-destination-dirs) 'always)
                (yes-or-no-p (format "Create destination dir `%s'? " dir)))
            (dired-create-directory dir))))

    (define (dired-copy-file-recursive from to ok-flag . rest)
      ;; GNU Emacs's `dired-copy-file-recursive' (`dired-aux.el:2321').
      ;;
      ;; **The `file-date-error` arm is not carried**: it catches the C
      ;; `copy-file`'s failure to set a kept modification time, and this
      ;; tree's `copy-file` treats that as best-effort instead of
      ;; signalling (one error type, no `file-date-error`; DEPARTURES.md).
      ;;--------------------------------------------------------------
      (let ((preserve-time (and (pair? rest) (car rest)))
            (top (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (recursive (and (pair? rest) (pair? (cdr rest))
                            (pair? (cdr (cdr rest)))
                            (car (cdr (cdr rest)))))
            (dereference (and (pair? rest) (pair? (cdr rest))
                              (pair? (cdr (cdr rest)))
                              (pair? (cdr (cdr (cdr rest))))
                              (car (cdr (cdr (cdr rest)))))))
        (when (and (eq? #t (file-attribute-type (file-attributes from)))
                   (file-in-directory-p to from))
          (error "Cannot copy `~a' into its subdirectory `~a'" from to))
        (let ((attrs (file-attributes from)))
          (if (and recursive
                   (eq? #t (file-attribute-type attrs))
                   (or (eq? recursive 'always)
                       (yes-or-no-p (format "Copy %s recursively? " from))))
              (copy-directory from to preserve-time)
              (begin
                (or top (dired-handle-overwrite to))
                (if (and (not dereference)
                         (string? (file-attribute-type attrs)))
                    ;; It is a symlink
                    (make-symbolic-link (file-attribute-type attrs) to ok-flag)
                    (begin
                      (dired-maybe-create-dirs (file-name-directory to))
                      (copy-file from to ok-flag preserve-time))))))))

    (define-custom dired-vc-rename-file #f
      "Whether Dired should register file renaming in underlying VC system.
If nil, Dired renames files using `rename-file'.
If non-nil, and the renamed files are under version control,
Dired renames them using `vc-rename-file'."
      :type '(choice (const :tag "Rename all files directly" nil)
                     (const :tag "Rename versioned files via version control" t))
      :group 'dired
      :version "27.1")
    ;; ^ GNU Emacs's `dired-vc-rename-file' (`dired-aux.el:2346').

    ;; The VC seams: vc.el is not ported, so each `vc-*` function the
    ;; branch below calls arrives through a parameter, all #f by
    ;; default. With `dired-vc-rename-file` nil - its default - the
    ;; branch is not entered at all, and with the seams unset a non-nil
    ;; value falls back to a plain `rename-file` (named departure).

    (define *vc-backend-function* (make-parameter #f))
    (define *vc-root-dir-function* (make-parameter #f))
    (define *vc-rename-file-function* (make-parameter #f))
    (define *vc-delete-file-function* (make-parameter #f))
    (define *vc-state-refresh-function* (make-parameter #f))
    (define *vc-register-function* (make-parameter #f))
    (define *vc-file-tree-walk-function* (make-parameter #f))

    (define (dired-rename-file file newname ok-if-already-exists)
      "Rename FILE to NEWNAME.
Signal a `file-already-exists' error if a file NEWNAME already exists
unless OK-IF-ALREADY-EXISTS is non-nil."
      ;; GNU Emacs's `dired-rename-file' (`dired-aux.el:2359').
      ;;
      ;; **The VC branch is carried behind seams**; the C's
      ;; `handler-bind` - which deletes a half-copied NEWNAME if
      ;; `vc-delete-file` fails - is not carried (no condition classes
      ;; to bind; DEPARTURES.md).
      ;;--------------------------------------------------------------
      (let* ((file-is-dir-p (file-directory-p file))
             (file-base (file-name-nondirectory file))
             (newname (if (string-empty-p (file-name-nondirectory newname))
                          (concat newname file-base)
                          newname)))
        (dired-handle-overwrite newname)
        (dired-maybe-create-dirs (file-name-directory newname))
        (let* ((vc? (dired-vc-rename-file))
               (file-backend
                (and vc?
                     (if file-is-dir-p
                         (and (*vc-responsible-backend-function*)
                              (guard (e (#t #f))
                                ((*vc-responsible-backend-function*) file)))
                         (and (*vc-backend-function*)
                              ((*vc-backend-function*) file)))))
               (file-root
                (and file-backend
                     (*vc-root-dir-function*)
                     ((*vc-root-dir-function*)
                      file-backend (file-name-directory file)))))
          (if (and vc? file-backend file-root)
              (let* ((newname-backend
                      (guard (e (#t #f))
                        (and (*vc-responsible-backend-function*)
                             ((*vc-responsible-backend-function*) newname))))
                     (newname-root
                      (and newname-backend
                           (*vc-root-dir-function*)
                           ((*vc-root-dir-function*)
                            newname-backend (file-name-directory newname)))))
                (if (equal? file-root newname-root)
                    ((*vc-rename-file-function*)
                     file newname ok-if-already-exists)
                    (let ((already-exists (file-exists-p newname)))
                      ;; "The delete commands for several VCS (at least
                      ;; Git and Mercurial) will fail if asked to remove
                      ;; a directory containing only untracked files."
                      (if (and file-is-dir-p
                               (*vc-file-tree-walk-function*)
                               (catch 'done
                                 (lambda ()
                                   ((*vc-file-tree-walk-function*)
                                    file (lambda (f) (throw 'done #f)))
                                   #t)
                                 (lambda args #f)))
                          (rename-file file newname ok-if-already-exists)
                          (let ((target (file-attribute-type
                                         (file-attributes file))))
                            (cond ((string? target)
                                   (make-symbolic-link target newname
                                                       ok-if-already-exists))
                                  (file-is-dir-p
                                   (copy-directory file newname #t))
                                  (else
                                   (when (and ok-if-already-exists
                                              (file-symlink-p newname))
                                     (delete-file newname))
                                   (copy-file file newname
                                              ok-if-already-exists #t #t #t)))
                            ((*vc-delete-file-function*)
                             file 'noconfirm 'keep)))
                      (when newname-backend
                        (let ((new (expand-file-name newname newname-root))
                              (saved (default-directory)))
                          (set!buffer-default-directory (current-buffer)
                                                        newname-root)
                          (dynamic-wind
                            (lambda () #f)
                            (lambda ()
                              (if already-exists
                                  (when (*vc-state-refresh-function*)
                                    ((*vc-state-refresh-function*)
                                     new newname-backend))
                                  (when (*vc-register-function*)
                                    ((*vc-register-function*)
                                     (list newname-backend (list new))))))
                            (lambda ()
                              (set!buffer-default-directory
                               (current-buffer) saved))))))))
              ;; error is caught in -create-files
              (rename-file file newname ok-if-already-exists)))
        ;; Silently rename the visited file of any buffer visiting this file.
        (let ((buffer (get-file-buffer file)))
          (when buffer
            (with-current-buffer buffer
              (set-visited-file-name newname #t #t))))
        (dired-remove-file file)
        ;; See if it's an inserted subdir, and rename that, too.
        (when file-is-dir-p
          (dired-rename-subdir file newname))))

    (define (dired-rename-subdir from-dir to-dir)
      ;; GNU Emacs's `dired-rename-subdir' (`dired-aux.el:2434').
      ;;--------------------------------------------------------------
      (set! from-dir (file-name-as-directory from-dir))
      (set! to-dir (file-name-as-directory to-dir))
      (dired-fun-in-all-buffers from-dir #f
                                dired-rename-subdir-1 from-dir to-dir)
      ;; Update visited file name of all affected buffers
      (let ((expanded-from-dir (expand-file-name from-dir)))
        (for-each
         (lambda (buffer)
           (with-current-buffer buffer
             (if (and (buffer-file-name)
                      (dired-in-this-tree-p (buffer-file-name) expanded-from-dir))
                 (let ((modflag (buffer-modified-p))
                       (to-file (replace-regexp-in-string
                                 (concat "^" (regexp-quote from-dir))
                                 to-dir
                                 (buffer-file-name))))
                   (set-visited-file-name to-file)
                   (set-buffer-modified-p modflag)))))
         (buffer-list))))

    (define (dired-rename-subdir-1 dir to)
      ;; GNU Emacs's `dired-rename-subdir-1' (`dired-aux.el:2455'):
      ;; "Rename DIR to TO in headerlines and dired-subdir-alist, if DIR
      ;; or one of its subdirectories is expanded in this buffer."
      ;;--------------------------------------------------------------
      (let ((expanded-dir (expand-file-name dir)))
        (for-each
         (lambda (elt)
           (if (dired-in-this-tree-p (car elt) expanded-dir)
               ;; ELT's subdir is affected by the rename
               (dired-rename-subdir-2 elt dir to)))
         (dired-subdir-alist))
        (if (equal? dir (default-directory))
            ;; if top level directory was renamed, lots of things have to
            ;; be updated:
            (begin
              (dired-unadvertise dir)   ; we no longer dired DIR...
              (set!buffer-default-directory (current-buffer) to)
              (set!dired-directory!
               (expand-file-name          ; this is correct
                ;; with and without wildcards
                (file-name-nondirectory
                 (let ((directory (dired-directory)))
                   (if (string? directory) directory (car directory))))
                to))
              (let ((new-name
                     (file-name-nondirectory
                      (directory-file-name
                       (let ((directory (dired-directory)))
                         (if (string? directory) directory (car directory)))))))
                ;; try to rename buffer, but just leave old name if new
                ;; name would already exist (don't try appending "<%d>")
                (or (get-buffer new-name)
                    (rename-buffer new-name)))
              ;; ... we dired TO now:
              (dired-advertise)))))

    (define (dired-rename-subdir-2 elt dir to)
      ;; GNU Emacs's `dired-rename-subdir-2' (`dired-aux.el:2490'):
      ;; "Update the headerline and dired-subdir-alist element, as well
      ;; as dired-switches-alist element, of directory described by
      ;; alist-element ELT to reflect the moving of DIR to TO."
      ;;--------------------------------------------------------------
      (save-excursion
        (let ((regexp (regexp-quote (directory-file-name dir)))
              (newtext (directory-file-name to)))
          (parameterize ((*inhibit-read-only* #t))
            (goto-char (cdr elt))
            ;; Update subdir headerline in buffer
            (if (not (looking-at dired-subdir-regexp))
                (error "~a not found where expected - dired-subdir-alist broken?"
                       dir)
                (begin
                  (goto-char (match-beginning 1))
                  (if (re-search-forward regexp (match-end 1) #t)
                      (replace-match newtext #t #t)
                      (error "Expected to find `~a' in headerline of ~a"
                             dir (car elt)))))
            ;; Update buffer-local dired-subdir-alist and
            ;; dired-switches-alist
            (let ((cons (assoc-string (car elt) (dired-switches-alist)))
                  (cur-dir (dired-normalize-subdir
                            (replace-regexp-in-string regexp newtext (car elt)))))
              (set-car! elt cur-dir)
              (when cons (set-car! cons cur-dir)))))))

    (define (dired-create-files file-creator operation fn-list
                                name-constructor . rest)
      "Create one or more new files from a list of existing files FN-LIST.
This function also handles querying the user, updating Dired
buffers, and displaying a success or failure message.

FILE-CREATOR should be a function.  It is called once for each
file in FN-LIST, and must create a new file, querying the user
and updating Dired buffers as necessary.  It should accept three
arguments: the old file name, the new name, and an argument
OK-IF-ALREADY-EXISTS with the same meaning as in `copy-file'.

OPERATION should be a capitalized string describing the operation
performed (e.g. `Copy').  It is used for error logging.

FN-LIST is the list of files to copy (full absolute file names).

NAME-CONSTRUCTOR should be a function accepting a single
argument, the name of an old file, and returning either the
corresponding new file name or nil to skip.

If optional argument MARKER-CHAR is non-nil, mark each
newly-created file's Dired entry with the character MARKER-CHAR,
or with the current marker character if MARKER-CHAR is t."
      ;; GNU Emacs's `dired-create-files' (`dired-aux.el:2522'). The C's
      ;; `let`s over `dired-create-files-failures`, `overwrite-query` and
      ;; `overwrite-backup-query` are `parameterize`s here, and the
      ;; condition-case catches what a file-creator raises - the C's
      ;; `file-error`, this tree's single error type, with a quit
      ;; re-raised rather than logged.
      ;;--------------------------------------------------------------
      (let ((marker-char (and (pair? rest) (car rest))))
        (parameterize ((*dired-create-files-failures* '()))
          (let ((failures '())
                (skipped '())
                (success-count 0)
                (total (length fn-list)))
            (parameterize ((*overwrite-query* #f)
                           (*overwrite-backup-query* #f)) ; for dired-handle-overwrite
              (for-each
               (lambda (from)
                 ;; "Position point on the current file -- this is useful
                 ;; if handling a number of files to show where we're
                 ;; working at."
                 (dired-goto-file from)
                 (let ((to (name-constructor from)))
                   (if (equal? to from)
                       (begin
                         (set! to #f)
                         (dired-log "Cannot %s to same file: %s\n"
                                    (downcase operation) from)))
                   (if (not to)
                       (set! skipped
                             (cons (dired-make-relative from) skipped))
                       (let* ((overwrite (file-exists-p to))
                              (confirmed
                               (and overwrite
                                    (parameterize
                                        ((*help-form*
                                          (format-message
                                           (substitute-command-keys "\
Type \\`SPC' or \\`y' to overwrite file `%s',
\\`DEL' or \\`n' to skip to next,
\\`ESC' or \\`q' to not overwrite any of the remaining files,
\\`!' to overwrite all remaining files with no more questions.") to)))
                                      (dired-query *overwrite-query*
                                                   "Overwrite `%s'?" to))))
                              ;; "must determine if FROM is marked
                              ;; before file-creator gets a chance to
                              ;; delete it (in case of a move)"
                              (actual-marker-char
                               (cond ((or (char? marker-char)
                                          (integer? marker-char))
                                      marker-char)
                                     (marker-char (dired-file-marker from))
                                     (else #f))))
                         (parameterize ((*dired-overwrite-confirmed* confirmed))
                           ;; "Handle the `dired-copy-file' file-creator
                           ;; specially. When copying a directory to
                           ;; another directory or possibly to itself or
                           ;; one of its subdirectories."
                           (let ((destname (file-name-directory to)))
                             (when (and (file-directory-p from)
                                        (file-directory-p to)
                                        (eq? file-creator dired-copy-file))
                               (set! to destname))
                             ;; "If DESTNAME is a subdirectory of FROM,
                             ;; not a symlink, and the method in use is
                             ;; copying, signal an error."
                             (when (and (eq? #t (file-attribute-type
                                                 (file-attributes destname)))
                                        (eq? file-creator dired-copy-file)
                                        (file-in-directory-p destname from))
                               (error "Cannot copy `~a' into its subdirectory `~a'"
                                      from to)))
                           ;; "Check, that `dired-do-symlink' does not
                           ;; create symlinks on different hosts." - no
                           ;; file-name handler exists here, so
                           ;; `file-remote-p` is nil on both sides and the
                           ;; C's test can never fire (named departure).
                           (guard (e ((quit-condition? e) (raise e))
                                     (else
                                      (set! failures
                                            (cons (dired-make-relative from)
                                                  failures))
                                      (dired-log
                                       "%s: `%s' to `%s' failed:\n%s\n"
                                       operation from to
                                       (error-message-string e))))
                             (file-creator from to confirmed)
                             (if overwrite
                                 ;; "If we get here, file-creator hasn't
                                 ;; been aborted and the old entry (if
                                 ;; any) has to be deleted before adding
                                 ;; the new entry."
                                 (dired-remove-file to))
                             (set! success-count (+ success-count 1))
                             (message "%s: %d of %d" operation
                                      success-count total)
                             (dired-add-file to actual-marker-char)))))))
               fn-list))
            (let ((create-failures (*dired-create-files-failures*)))
              (cond
               (create-failures
                (set! failures (nconc failures create-failures))
                (dired-log-summary
                 (format (ngettext "%s failed for %d file in %d requests"
                                   "%s failed for %d files in %d requests"
                                   (length failures))
                         operation (length failures) total)
                 failures))
               (failures
                (dired-log-summary
                 (format (ngettext "%s: %d of %d file failed"
                                   "%s: %d of %d files failed"
                                   total)
                         operation (length failures) total)
                 failures))
               (skipped
                (dired-log-summary
                 (format (ngettext "%s: %d of %d file skipped"
                                   "%s: %d of %d files skipped"
                                   total)
                         operation (length skipped) total)
                 skipped))
               (else
                (message (ngettext "%s: %d file done"
                                   "%s: %d files done"
                                   success-count)
                         operation success-count))))
            (dired-move-to-filename)))))

    (define-custom dired-do-revert-buffer #f
      "Automatically revert Dired buffers after `dired-do' operations.
This option controls whether to refresh the directory listing in a
Dired buffer that is the destination of one of these operations:
`dired-do-copy', `dired-do-rename', `dired-do-symlink', `dired-do-hardlink'.
If the value is t, always revert the Dired buffer updated in the result
of these operations.
If the value is a function, it is called with the destination directory name
as a single argument, and the buffer is reverted after Dired operations
if the function returns non-nil."
      :type '(choice
              (const :tag "Don't revert Dired buffers of destination directories"
                     nil)
              (const :tag "Always revert buffers of destination directories" t)
              (const :tag "Revert only Dired buffers showing local directories"
                     (lambda (dir) (not (file-remote-p dir))))
              (function :tag "Predicate function to determine whether to revert"))
      :group 'dired
      :version "28.1")
    ;; ^ GNU Emacs's `dired-do-revert-buffer' (`dired-aux.el:2658').

    (define (dired-do-create-files op-symbol file-creator operation arg
                                   . rest)
      "Create a new file for each marked file.
Prompt user for a target directory in which to create the new
  files.  The target may also be a non-directory file, if only
  one file is marked.  The initial suggestion for target is the
  Dired buffer's current directory (or, if `dired-dwim-target' is
  non-nil, the current directory of a neighboring Dired window).

OP-SYMBOL is the symbol for the operation.  Function `dired-mark-pop-up'
  will determine whether pop-ups are appropriate for this OP-SYMBOL.

FILE-CREATOR and OPERATION as in `dired-create-files'.

ARG as in `dired-get-marked-files'.

Optional arg MARKER-CHAR as in `dired-create-files'.

Optional arg OP1 is an alternate form for OPERATION if there is
  only one file.

Optional arg HOW-TO determines how to treat the target.
  If HOW-TO is nil, use `file-directory-p' to determine if the
   target is a directory.  If so, the marked file(s) are created
   inside that directory.
  If HOW-TO is t, target is always treated as a plain file.
  Otherwise, HOW-TO should be a function of one argument, TARGET."
      ;; GNU Emacs's `dired-do-create-files' (`dired-aux.el:2678'). The
      ;; C's `minibuffer-with-setup-hook` around the read only disables
      ;; `minibuffer-default-add-function`, a variable this minibuffer
      ;; does not have (named departure).
      ;;--------------------------------------------------------------
      (let ((marker-char (and (pair? rest) (car rest)))
            (op1 (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (how-to (and (pair? rest) (pair? (cdr rest))
                         (pair? (cdr (cdr rest)))
                         (car (cdr (cdr rest)))))
            (ret #f))
        (unless op1 (set! op1 operation))
        (let* ((fn-list (dired-get-marked-files #f arg #f #f #t))
               (rfn-list (map dired-make-relative fn-list))
               (dired-one-file        ; fluid variable inside dired-create-files
                (and (pair? fn-list) (null? (cdr fn-list)) (car fn-list)))
               (target-dir (dired-dwim-target-directory))
               (defaults (dired-dwim-target-defaults fn-list target-dir))
               (target (expand-file-name ; fluid variable inside dired-create-files
                        (dired-mark-read-file-name
                         (format "%s %%s %s: "
                                 (if dired-one-file op1 operation)
                                 (if (memq op-symbol '(symlink hardlink))
                                     ;; "Linking operations create links
                                     ;; from the prompted file name; the
                                     ;; other operations copy (etc) to
                                     ;; the prompted file name."
                                     "from" "to"))
                         target-dir op-symbol arg rfn-list defaults)))
               (into-dir
                (begin
                  (when (or (not dired-one-file)
                            (and (dired-create-destination-dirs-on-trailing-dirsep)
                                 (directory-name-p target)))
                    (dired-maybe-create-dirs target))
                  (cond
                   ((not how-to)
                    ;; "Allow users to change the letter case of a
                    ;; directory on a case-insensitive filesystem. If we
                    ;; don't test these conditions up front,
                    ;; file-directory-p below will return t on a
                    ;; case-insensitive filesystem, and Emacs will try to
                    ;; move foo -> foo/foo, which fails."
                    (if (and (file-name-case-insensitive-p (car fn-list))
                             (eq? op-symbol 'move)
                             dired-one-file
                             (string=? (downcase
                                        (expand-file-name (car fn-list)))
                                       (downcase
                                        (expand-file-name target)))
                             (not (string=?
                                   (file-name-nondirectory (car fn-list))
                                   (file-name-nondirectory target))))
                        #f
                        (file-directory-p target)))
                   ((eq? how-to #t) #f)
                   (else (how-to target))))))
          (set! ret
                (if (and (pair? into-dir) (procedure? (car into-dir)))
                    (apply (car into-dir) operation rfn-list fn-list target
                           (cdr into-dir))
                    (begin
                      (if (not (or dired-one-file into-dir))
                          (error "Marked ~a: target must be a directory: ~a"
                                 operation target))
                      (if (and (not (file-directory-p (car fn-list)))
                               (not (file-directory-p target))
                               (directory-name-p target))
                          (error "~a: Target directory does not exist: ~a"
                                 operation target))
                      ;; "rename-file bombs when moving directories
                      ;; unless we do this"
                      (unless into-dir
                        (set! target (directory-file-name target)))
                      (let ((result
                             (dired-create-files
                              file-creator operation fn-list
                              (if into-dir ; target is a directory
                                  ;; "This function uses fluid variable
                                  ;; target when called inside
                                  ;; dired-create-files"
                                  (lambda (from)
                                    (expand-file-name
                                     (file-name-nondirectory from) target))
                                  (lambda (_from) target))
                              marker-char)))
                        (when (or (eq? (dired-do-revert-buffer) #t)
                                  (and (procedure? (dired-do-revert-buffer))
                                       ((dired-do-revert-buffer) target)))
                          (dired-fun-in-all-buffers
                           (file-name-directory target) #f
                           revert-buffer))
                        result))))
          (dired-post-do-command)
          ;; "The return value isn't very well defined but is used by
          ;; `dired-test-bug30624'."
          ret)))

    (define (dired-mark-read-file-name prompt dir op-symbol arg files . rest)
      ;; GNU Emacs's `dired-mark-read-file-name' (`dired-aux.el:2819').
      ;;--------------------------------------------------------------
      (let ((default (and (pair? rest) (car rest))))
        (dired-mark-pop-up
         #f op-symbol files
         read-file-name
         (format prompt (dired-mark-prompt arg files)) dir default)))

    (define (dired-dwim-target-directories)
      ;; GNU Emacs's `dired-dwim-target-directories'
      ;; (`dired-aux.el:2826').
      ;;--------------------------------------------------------------
      (if (procedure? (dired-dwim-target))
          ((dired-dwim-target))
          (dired-dwim-target-next)))

    (define (dired-dwim-target-next . args)
      ;; GNU Emacs's `dired-dwim-target-next' (`dired-aux.el:2831'):
      ;; "Return directories from all next windows with dired-mode
      ;; buffers."
      ;;--------------------------------------------------------------
      (let ((all-frames (and (pair? args) (car args))))
        (mapcan
         (lambda (w)
           (with-current-buffer (window-buffer w)
             (if (eq? (major-mode) 'dired-mode)
                 (list (dired-current-directory))
                 '())))
         (delq (selected-window)
               (window-list-1 (next-window #f 'nomini all-frames)
                              'nomini all-frames)))))

    (define (dired-dwim-target-next-visible . args)
      ;; GNU Emacs's `dired-dwim-target-next-visible'
      ;; (`dired-aux.el:2841').
      ;;--------------------------------------------------------------
      (dired-dwim-target-next 'visible))

    (define (dired-dwim-target-recent)
      ;; GNU Emacs's `dired-dwim-target-recent' (`dired-aux.el:2845'):
      ;; "Return directories from all visible windows with dired-mode
      ;; buffers ordered by most-recently-used."
      ;;--------------------------------------------------------------
      (map cdr
           (sort (mapcan
                  (lambda (w)
                    (with-current-buffer (window-buffer w)
                      (if (eq? (major-mode) 'dired-mode)
                          (list (cons (window-use-time w)
                                      (dired-current-directory)))
                          '())))
                  (delq (selected-window)
                        (window-list-1 #f 'nomini 'visible)))
                 (lambda (a b) (> (car a) (car b))))))

    (define (dired-dwim-target-directory)
      ;; GNU Emacs's `dired-dwim-target-directory' (`dired-aux.el:2857'):
      ;; "Try to guess which target directory the user may want."
      ;;--------------------------------------------------------------
      (let ((this-dir (and (eq? (major-mode) 'dired-mode)
                           (dired-current-directory))))
        ;; "non-dired buffer may want to profit from this function, e.g.
        ;; vm-uudecode"
        (if (dired-dwim-target)
            (or (car (dired-dwim-target-directories)) this-dir)
            this-dir)))

    (define (dired-dwim-target-defaults fn-list target-dir)
      "Return a list of default values for file-reading functions in Dired.

This list may contain directories from Dired buffers in other windows.
FN-LIST is a list of file names used to build a list of defaults.
When nil or more than one element, a list of defaults will
contain only directory names.

TARGET-DIR should be the initial input in the minibuffer for the
file-reading function.  For Dired operations that support
`dired-dwim-target', TARGET-DIR should have the value returned from
`dired-dwim-target-directory'."
      ;; GNU Emacs's `dired-dwim-target-defaults' (`dired-aux.el:2868').
      ;;--------------------------------------------------------------
      (let* ((dired-one-file
              (and (pair? fn-list) (null? (cdr fn-list)) (car fn-list)))
             (current-dir (and (eq? (major-mode) 'dired-mode)
                               (dired-current-directory)))
             ;; "Get a list of directories of visible buffers in
             ;; dired-mode."
             (dired-dirs (dired-dwim-target-directories)))
        ;; "Force TARGET-DIR then CURRENT-DIR to be first in the list."
        (set! dired-dirs
              (delete-dups (delq #f (cons target-dir
                                          (cons current-dir dired-dirs)))))
        ;; "Return a list of default values."
        (if dired-one-file
            ;; "For one file operation, provide a list that contains
            ;; other directories, other directories with the appended
            ;; filename and the current directory with the appended
            ;; filename."
            (append dired-dirs
                    (map (lambda (dir)
                           (expand-file-name
                            (file-name-nondirectory (car fn-list)) dir))
                         (reverse dired-dirs)))
            ;; "For multi-file operation, return only a list of other
            ;; directories."
            dired-dirs)))

    (define (dired--find-topmost-parent-dir filename)
      "Return the topmost nonexistent parent dir of FILENAME.
FILENAME is a full file name."
      ;; GNU Emacs's `dired--find-topmost-parent-dir'
      ;; (`dired-aux.el:2909'). "We use this function in
      ;; `dired-create-directory' and `dired-create-empty-file'; the
      ;; return value is the new entry in the updated Dired buffer."
      ;;--------------------------------------------------------------
      (let loop ((try filename) (new #f))
        (if (and try
                 (not (file-exists-p try))
                 (not (equal? new try)))
            (loop (directory-file-name (file-name-directory try)) try)
            new)))

    (define-command (dired-create-directory directory)
      "Create a directory called DIRECTORY.
Parent directories of DIRECTORY are created as needed.
If DIRECTORY already exists, signal an error."
      ;; GNU Emacs's `dired-create-directory' (`dired-aux.el:2919').
      ;;--------------------------------------------------------------
      (interactive
       (list (read-file-name "Create directory: " (dired-current-directory))))
      (let* ((expanded (directory-file-name (expand-file-name directory)))
             (new (if (file-exists-p expanded)
                      (error "Cannot create directory %s: file exists" expanded)
                      (dired--find-topmost-parent-dir expanded))))
        (make-directory expanded #t)
        (when new
          (dired-add-file new)
          (dired-move-to-filename))))

    (define-custom dired-create-empty-file-in-current-directory #f
      "Whether `dired-create-empty-file' acts on the current directory.
If non-nil, `dired-create-empty-file' creates a new empty file and adds
an entry for it (or its topmost new parent directory if created) under
the current subdirectory in the Dired buffer by default (otherwise, it
adds the new file (and new subdirectories if provided) to whichever
directory the user enters at the prompt).  If nil,
`dired-create-empty-file' acts on the default directory by default."
      :type 'boolean
      :group 'dired
      :version "31.1")
    ;; ^ GNU Emacs's `dired-create-empty-file-in-current-directory'
    ;; (`dired-aux.el:2936').

    (define-command (dired-create-empty-file file)
      "Create an empty file called FILE.
Parent directories of FILE are created as needed.
Add an entry in the Dired buffer for the topmost new parent
directory of FILE, if created, otherwise for the new file.
If user option `dired-create-empty-file-in-current-directory' is
non-nil, act on the current subdirectory by default, otherwise act on
the default directory by default.
If FILE already exists, signal an error."
      ;; GNU Emacs's `dired-create-empty-file' (`dired-aux.el:2949').
      ;;--------------------------------------------------------------
      (interactive
       (list (read-file-name
              "Create empty file: "
              (and (dired-create-empty-file-in-current-directory)
                   (dired-current-directory)))))
      (let* ((expanded (expand-file-name file))
             (new (if (file-exists-p expanded)
                      (error "Cannot create file %s: file exists" expanded)
                      (dired--find-topmost-parent-dir expanded))))
        (make-empty-file file 'parents)
        (when new
          (dired-add-file new)
          (dired-move-to-filename))))

    (define (dired-into-dir-with-symlinks target)
      ;; GNU Emacs's `dired-into-dir-with-symlinks' (`dired-aux.el:2973').
      ;;--------------------------------------------------------------
      (and (file-directory-p target)
           (not (file-symlink-p target))))
    ;; "This may not always be what you want, especially if target is
    ;; your home directory and it happens to be a symbolic link, as is
    ;; often the case with NFS and automounters. ... So we don't use this
    ;; function as value for HOW-TO in `dired-do-symlink'."

    (define dired-copy-how-to-fn #f)
    ;; ^ GNU Emacs's `dired-copy-how-to-fn' (`dired-aux.el:2989'), a
    ;; `defvar`: "Either nil or a function used by `dired-do-copy' to
    ;; determine target."

    (define-command (dired-do-copy . rest)
      "Copy all marked (or next ARG) files, or copy the current file.
ARG has to be numeric for above functionality.  See
`dired-get-marked-files' for more details.

When operating on just the current file, prompt for the new name.

When operating on multiple or marked files, prompt for a target
directory, and make the new copies in that directory, with the
same names as the original files.  The initial suggestion for the
target directory is the Dired buffer's current directory (or, if
`dired-dwim-target' is non-nil, the current directory of a
neighboring Dired window).

If `dired-copy-preserve-time' is non-nil, this command preserves
the modification time of each old file in the copy, similar to
the \"-p\" option for the \"cp\" shell command.

The `dired-keep-marker-copy' user option controls how this
command handles file marking.  The default is to mark all new
copies of files with a \"C\" mark.

This command copies symbolic links by creating new ones,
similar to the \"-d\" option for the \"cp\" shell command.
But if `dired-copy-dereference' is non-nil, the symbolic
links are dereferenced and then copied, similar to the \"-L\"
option for the \"cp\" shell command.  If ARG is a cons with
element 4 (\\[universal-argument]), the inverted value of
`dired-copy-dereference' will be used.

Also see `dired-do-revert-buffer'."
      ;; GNU Emacs's `dired-do-copy' (`dired-aux.el:2994').
      ;;--------------------------------------------------------------
      (interactive (list (current-prefix-arg)))
      (let* ((arg (and (pair? rest) (car rest)))
             (recursive (dired-recursive-copies))
             (dereference (if (equal? arg '(4))
                              (not (dired-copy-dereference))
                              (dired-copy-dereference))))
        (parameterize ((dired-recursive-copies recursive)
                       (dired-copy-dereference dereference))
          (dired-do-create-files 'copy dired-copy-file
                                 "Copy"
                                 arg (dired-keep-marker-copy)
                                 #f dired-copy-how-to-fn))))

    (define-command (dired-do-symlink . rest)
      "Make symbolic links to current file or all marked (or next ARG) files.
When operating on just the current file, you specify the new name.
When operating on multiple or marked files, you specify a directory
and new symbolic links are made in that directory
with the same names that the files currently have.  The default
suggested for the target directory depends on the value of
`dired-dwim-target', which see.

For relative symlinks, use \\[dired-do-relsymlink].

Also see `dired-do-revert-buffer'."
      ;; GNU Emacs's `dired-do-symlink' (`dired-aux.el:3036').
      ;;--------------------------------------------------------------
      (interactive (list (current-prefix-arg)))
      (dired-do-create-files 'symlink make-symbolic-link
                             "Symlink"
                             (and (pair? rest) (car rest))
                             (dired-keep-marker-symlink)))

    (define-command (dired-do-relsymlink . rest)
      "Relative symlink all marked (or next ARG) files into a directory.
Otherwise make a relative symbolic link to the current file.
This creates relative symbolic links like

    foo -> ../bar/foo

not absolute ones like

    foo -> /ugly/file/name/that/may/change/any/day/bar/foo

For absolute symlinks, use \\[dired-do-symlink]."
      ;; GNU Emacs's `dired-do-relsymlink' (`dired-aux.el:3053').
      ;;--------------------------------------------------------------
      (interactive (list (current-prefix-arg)))
      (dired-do-create-files 'relsymlink dired-make-relative-symlink
                             "RelSymLink"
                             (and (pair? rest) (car rest))
                             dired-keep-marker-relsymlink))

    (define-command (dired-make-relative-symlink file1 file2 . rest)
      "Make a symbolic link (pointing to FILE1) in FILE2.
The link is relative (if possible), for example

    \"/vol/tex/bin/foo\" \"/vol/local/bin/foo\"

results in

    \"../../tex/bin/foo\" \"/vol/local/bin/foo\""
      ;; GNU Emacs's `dired-make-relative-symlink' (`dired-aux.el:3069').
      ;;--------------------------------------------------------------
      (interactive "FRelSymLink: \nFRelSymLink %s: \np")
      (let ((ok-if-already-exists (and (pair? rest) (car rest)))
            (name1 #f) (name2 #f) (index 0) (sub #f))
        (set! file1 (expand-file-name file1))
        (set! file2 (expand-file-name file2))
        (let ((len1 (string-length file1))
              (len2 (string-length file2)))
          ;; Find common initial file name components:
          (let loop ()
            (let ((next (string-search "/" file1 index)))
              (when next
                (set! next (+ next 1))
                (when (and (< next (min len1 len2))
                           ;; "For the comparison, both substrings must
                           ;; end in `/`, so NEXT is *one plus* the
                           ;; result of the string-search."
                           (string-equal (substring file1 0 next)
                                         (substring file2 0 next)))
                  (set! index next)
                  (loop)))))
          (set! name2 file2)
          (set! sub (substring file1 0 index))
          (set! name1 (substring file1 index))
          (if (string-equal sub "/")
              ;; No common initial file name found
              (set! name1 file1)
              ;; Else they have a common parent directory
              (let ((tem (substring file2 index))
                    (start 0)
                    (count 0))
                ;; "Count number of slashes we must compensate for ..."
                (let loop ((at (string-search "/" tem start)))
                  (if at
                      (begin
                        (set! count (+ count 1))
                        (set! start (+ at 1))
                        (loop (string-search "/" tem start)))))
                ;; "... and prepend a \"../\" for each slash found:"
                (let loop ((n count))
                  (unless (= n 0)
                    (set! name1 (concat "../" name1))
                    (loop (- n 1))))))
          (make-symbolic-link
           (directory-file-name name1)  ; "must not link to foo/"
                                        ; "(trailing slash!)"
           name2 ok-if-already-exists))))

    (define-command (dired-do-hardlink . rest)
      "Add names (hard links) current file or all marked (or next ARG) files.
When operating on just the current file, you specify the new name.
When operating on multiple or marked files, you specify a directory
and new hard links are made in that directory
with the same names that the files currently have.  The default
suggested for the target directory depends on the value of
`dired-dwim-target', which see.

Also see `dired-do-revert-buffer'."
      ;; GNU Emacs's `dired-do-hardlink' (`dired-aux.el:3120').
      ;;--------------------------------------------------------------
      (interactive (list (current-prefix-arg)))
      (dired-do-create-files 'hardlink dired-hardlink
                             "Hardlink"
                             (and (pair? rest) (car rest))
                             (dired-keep-marker-hardlink)))

    (define (dired-hardlink file newname . rest)
      ;; GNU Emacs's `dired-hardlink' (`dired-aux.el:3134').
      ;;--------------------------------------------------------------
      (let ((ok-if-already-exists (and (pair? rest) (car rest))))
        (dired-handle-overwrite newname)
        ;; "error is caught in -create-files"
        (add-name-to-file file newname ok-if-already-exists)
        ;; "Update the link count"
        (dired-relist-file file)))

    (define-command (dired-do-rename . rest)
      "Rename current file or all marked (or next ARG) files.
When renaming just the current file, you specify the new name.
When renaming multiple or marked files, you specify a directory.
This command also renames any buffers that are visiting the files.
The default suggested for the target directory depends on the value
of `dired-dwim-target', which see.

Also see `dired-do-revert-buffer'."
      ;; GNU Emacs's `dired-do-rename' (`dired-aux.el:3142').
      ;;--------------------------------------------------------------
      (interactive (list (current-prefix-arg)))
      (let ((arg (and (pair? rest) (car rest))))
        (when (seq-find (lambda (file)
                          (member (file-name-nondirectory file) '("." "..")))
                        (dired-get-marked-files #f arg))
          (user-error "Can't rename \".\" or \"..\" files"))
        (dired-do-create-files 'move dired-rename-file
                               "Move" arg (dired-keep-marker-rename) "Rename")
        (dired-post-do-command)))

    ;; Operate on files matched by regexp

    (define (dired-do-create-files-regexp file-creator operation arg
                                          regexp newname . rest)
      ;; GNU Emacs's `dired-do-create-files-regexp'
      ;; (`dired-aux.el:3165'). "Create a new file for each marked file
      ;; using regexps." The C's `help-form` let is a `parameterize`
      ;; around each `dired-query` here.
      ;;--------------------------------------------------------------
      (let ((whole-name (and (pair? rest) (car rest)))
            (marker-char (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (fn-list (dired-get-marked-files #f arg))
            (operation-prompt (concat operation " `%s' to `%s'?"))
            (rename-regexp-help-form
             (format-message
              (substitute-command-keys "\
Type \\`SPC' or \\`y' to %s one match, \\`DEL' or \\`n' to skip to next,
\\`!' to %s all remaining matches with no more questions.")
              (downcase operation)
              (downcase operation))))
        (let ((regexp-name-constructor
               ;; "Function to construct new filename using REGEXP and
               ;; NEWNAME:"
               (if whole-name             ; easy (but rare) case
                   (lambda (from)
                     (let ((to (dired-string-replace-match regexp from newname)))
                       (if to
                           (and (parameterize
                                    ((*help-form* rename-regexp-help-form))
                                  (dired-query *rename-regexp-query*
                                               operation-prompt
                                               from
                                               to))
                                to)
                           (dired-log "%s: %s did not match regexp %s\n"
                                      operation from regexp))))
                   ;; not whole-name, replace non-directory part only
                   (lambda (from)
                     (let* ((new (dired-string-replace-match
                                  regexp (file-name-nondirectory from) newname))
                            (to (and new ; nil means there was no match
                                     (expand-file-name
                                      new (file-name-directory from)))))
                       (if to
                           (and (parameterize
                                    ((*help-form* rename-regexp-help-form))
                                  (dired-query *rename-regexp-query*
                                               operation-prompt
                                               (dired-make-relative from)
                                               (dired-make-relative to)))
                                to)
                           (dired-log
                            "%s: %s did not match regexp %s\n"
                            operation (file-name-nondirectory from)
                            regexp)))))))
          (parameterize ((*rename-regexp-query* #f))
            (dired-create-files file-creator operation fn-list
                                regexp-name-constructor marker-char)))))

    (define (dired-mark-read-regexp operation)
      ;; GNU Emacs's `dired-mark-read-regexp' (`dired-aux.el:3219'):
      ;; "Prompt user about performing OPERATION. Read and return list
      ;; of: regexp newname arg whole-name."
      ;;--------------------------------------------------------------
      (let* ((whole-name
              (= 0 (prefix-numeric-value (current-prefix-arg))))
             (arg
              (if whole-name #f (current-prefix-arg)))
             (regexp
              (read-regexp
               (concat (if whole-name "Abs. " "") operation " from (regexp): ")
               #f dired-regexp-history))
             (newname
              (read-string
               (concat (if whole-name "Abs. " "") operation " " regexp " to: "))))
        (list regexp newname arg whole-name)))

    (define-command (dired-do-rename-regexp regexp newname . rest)
      "Rename selected files whose names match REGEXP to NEWNAME.

With non-zero prefix argument ARG, the command operates on the next ARG
files.  Otherwise, it operates on all the marked files, or the current
file if none are marked.

As each match is found, the user must type a character saying
  what to do with it.  For directions, type \\[help-command] at that time.
NEWNAME may contain \\=\\<n> or \\& as in `query-replace-regexp'.
REGEXP defaults to the last regexp used.

With a zero prefix arg, renaming by regexp affects the absolute file name.
Normally, only the non-directory part of the file name is used and changed."
      ;; GNU Emacs's `dired-do-rename-regexp' (`dired-aux.el:3236').
      ;;--------------------------------------------------------------
      (interactive (dired-mark-read-regexp "Rename"))
      (let ((arg (and (pair? rest) (car rest)))
            (whole-name (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (dired-do-create-files-regexp
         dired-rename-file
         "Rename" arg regexp newname whole-name (dired-keep-marker-rename))))

    (define-command (dired-do-copy-regexp regexp newname . rest)
      "Copy selected files whose names match REGEXP to NEWNAME.
See function `dired-do-rename-regexp' for more info."
      ;; GNU Emacs's `dired-do-copy-regexp' (`dired-aux.el:3256').
      ;;--------------------------------------------------------------
      (interactive (dired-mark-read-regexp "Copy"))
      (let ((arg (and (pair? rest) (car rest)))
            (whole-name (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (parameterize ((dired-recursive-copies #f)) ; "No recursive copies"
          (dired-do-create-files-regexp
           dired-copy-file
           (if (dired-copy-preserve-time) "Copy [-p]" "Copy")
           arg regexp newname whole-name (dired-keep-marker-copy)))))

    (define-command (dired-do-hardlink-regexp regexp newname . rest)
      "Hardlink selected files whose names match REGEXP to NEWNAME.
See function `dired-do-rename-regexp' for more info."
      ;; GNU Emacs's `dired-do-hardlink-regexp' (`dired-aux.el:3267').
      ;;--------------------------------------------------------------
      (interactive (dired-mark-read-regexp "HardLink"))
      (let ((arg (and (pair? rest) (car rest)))
            (whole-name (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (dired-do-create-files-regexp
         add-name-to-file
         "HardLink" arg regexp newname whole-name
         (dired-keep-marker-hardlink))))

    (define-command (dired-do-symlink-regexp regexp newname . rest)
      "Symlink selected files whose names match REGEXP to NEWNAME.
See function `dired-do-rename-regexp' for more info."
      ;; GNU Emacs's `dired-do-symlink-regexp' (`dired-aux.el:3276').
      ;;--------------------------------------------------------------
      (interactive (dired-mark-read-regexp "SymLink"))
      (let ((arg (and (pair? rest) (car rest)))
            (whole-name (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (dired-do-create-files-regexp
         make-symbolic-link
         "SymLink" arg regexp newname whole-name
         (dired-keep-marker-symlink))))

    (define-command (dired-do-relsymlink-regexp regexp newname . rest)
      "RelSymlink all marked files containing REGEXP to NEWNAME.
See functions `dired-do-rename-regexp' and `dired-do-relsymlink'
for more info."
      ;; GNU Emacs's `dired-do-relsymlink-regexp' (`dired-aux.el:3285').
      ;;--------------------------------------------------------------
      (interactive (dired-mark-read-regexp "RelSymLink"))
      (let ((arg (and (pair? rest) (car rest)))
            (whole-name (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (dired-do-create-files-regexp
         dired-make-relative-symlink
         "RelSymLink" arg regexp newname whole-name
         dired-keep-marker-relsymlink)))

    ;; Change case of file names

    (define (dired-create-files-non-directory file-creator
                                              basename-constructor
                                              operation arg)
      ;; GNU Emacs's `dired-create-files-non-directory'
      ;; (`dired-aux.el:3299'): "Perform FILE-CREATOR on the
      ;; non-directory part of marked files using function
      ;; BASENAME-CONSTRUCTOR, with query for each file."
      ;;--------------------------------------------------------------
      (parameterize ((*rename-non-directory-query* #f))
        (dired-create-files
         file-creator
         operation
         (dired-get-marked-files #f arg)
         (lambda (from)
           (let ((to (concat (file-name-directory from)
                             (basename-constructor
                              (file-name-nondirectory from)))))
             (and (parameterize
                      ((*help-form*
                        (format-message
                         (substitute-command-keys "\
Type \\`SPC' or \\`y' to %s one file, \\`DEL' or \\`n' to skip to next,
\\`!' to %s all remaining matches with no more questions.")
                         (downcase operation)
                         (downcase operation))))
                    (dired-query *rename-non-directory-query*
                                 (concat operation " `%s' to `%s'")
                                 (dired-make-relative from)
                                 (dired-make-relative to)))
                  to)))
         (dired-keep-marker-rename))))

    (define (dired-rename-non-directory basename-constructor operation arg)
      ;; GNU Emacs's `dired-rename-non-directory' (`dired-aux.el:3324').
      ;;--------------------------------------------------------------
      (dired-create-files-non-directory
       dired-rename-file
       basename-constructor operation arg))

    (define-command (dired-upcase . rest)
      "Rename all marked (or next ARG) files to upper case."
      ;; GNU Emacs's `dired-upcase' (`dired-aux.el:3332').
      ;;--------------------------------------------------------------
      (interactive (list (current-prefix-arg)))
      (dired-rename-non-directory upcase "Rename upcase"
                                  (and (pair? rest) (car rest))))

    (define-command (dired-downcase . rest)
      "Rename all marked (or next ARG) files to lower case."
      ;; GNU Emacs's `dired-downcase' (`dired-aux.el:3338').
      ;;--------------------------------------------------------------
      (interactive (list (current-prefix-arg)))
      (dired-rename-non-directory downcase "Rename downcase"
                                  (and (pair? rest) (car rest))))

  (define-command (dired-maybe-insert-subdir dirname . rest)
    "Insert this subdirectory into the same Dired buffer.
If it is already present, just move to it (type \\[dired-do-redisplay] to refresh),
  else inserts it at its natural place (as `ls -lR' would have done).
With a prefix arg, you may edit the ls switches used for this listing.
  You can add `R' to the switches to expand the whole tree starting at
  this subdirectory.
This function takes some pains to conform to `ls -lR' output.

Dired remembers switches specified with a prefix arg, so that reverting
the buffer will not reset them.  However, using `dired-undo' to re-insert
or delete subdirectories can bypass this machinery.  Hence, you sometimes
may have to reset some subdirectory switches after a `dired-undo'.
You can reset all subdirectory switches to the default using
\\<dired-mode-map>\\[dired-reset-subdir-switches].
See Info node `(emacs)Subdir switches' for more details."
    ;; GNU Emacs's `dired-maybe-insert-subdir' (`dired-aux.el:3347').
    ;;
    ;; The switches prompt is the C's `read-string'; `read-from-minibuffer'
    ;; is the same call without the name `read-string' that `(scheme base)`
    ;; shadows here (the tree's rule), and it is what `dired-do-redisplay`'s
    ;; identical prompt already uses.
    ;;--------------------------------------------------------------
    (interactive
     (list (dired-get-filename)
           (if (current-prefix-arg)
               (read-from-minibuffer "Switches for listing: "
                                     (or (dired-subdir-switches)
                                         (dired-actual-switches)))
               #f)))
    (let ((switches (and (pair? rest) (car rest)))
          (no-error-if-not-dir-p (and (pair? rest) (pair? (cdr rest))
                                      (cadr rest)))
          (opoint (point)))
      ;; "We don't need a marker for opoint as the subdir is always
      ;; inserted *after* opoint."
      (set! dirname (file-name-as-directory dirname))
      (or (and (not switches)
               (when-e (dired-goto-subdir dirname)
                 (unless (dired-subdir-hidden-p dirname)
                   (dired-initial-position dirname))
                 #t))
          (dired-insert-subdir dirname switches no-error-if-not-dir-p))
      ;; "Push mark so that it's easy to find back. Do this after the
      ;; insert message so that the user sees the `Mark set' message."
      (push-mark opoint)))

  (define-command (dired-insert-subdir dirname . rest)
    "Insert this subdirectory into the same Dired buffer.
If it is already present, overwrite the previous entry;
  otherwise, insert it at its natural place (as `ls -lR' would
  have done).
With a prefix arg, you may edit the `ls' switches used for this listing.
  You can add `R' to the switches to expand the whole tree starting at
  this subdirectory.
This function takes some pains to conform to `ls -lR' output."
    ;; GNU Emacs's `dired-insert-subdir' (`dired-aux.el:3385').
    ;;
    ;; "NO-ERROR-IF-NOT-DIR-P needed for special filesystems like
    ;; Prospero where dired-ls does the right thing, but
    ;; file-directory-p has not been redefined."
    ;;
    ;; **`buffer-read-only` and `case-fold-search`**: the C's `let` of
    ;; both is a `parameterize` here - `*inhibit-read-only*` for the
    ;; first, since this tree's read-only test is `inhibit-read-only`
    ;; and a buffer's flag. The local the C names `cons` is
    ;; `switches-cons`: in a Lisp-1 a local `cons` shadows the
    ;; procedure, and this body calls it (the C's `push`).
    ;;--------------------------------------------------------------
    (interactive
     (list (dired-get-filename)
           (if (current-prefix-arg)
               (read-from-minibuffer "Switches for listing: "
                                     (or (dired-subdir-switches)
                                         (dired-actual-switches)))
               #f)))
    (let ((switches (and (pair? rest) (car rest)))
          (no-error-if-not-dir-p (and (pair? rest) (pair? (cdr rest))
                                      (cadr rest))))
      (set! dirname (file-name-as-directory (expand-file-name dirname)))
      (or no-error-if-not-dir-p
          (file-directory-p dirname)
          (error "Attempt to insert a non-directory: ~a" dirname))
      (let* ((elt (assoc dirname (dired-subdir-alist)))
           (switches-cons (assoc-string dirname (dired-switches-alist)))
           (modflag (buffer-modified-p))
           (old-switches switches)
           (switches-have-R #f)
           (mark-alist #f))
      (when (and (not switches) switches-cons)
        (set! switches (cdr switches-cons)))
      ;; "FIXME: Since the bug results is a bad Dired display, we warn
      ;; the user; remove this warning when an acceptable fix is
      ;; installed."
      (when (and (dired-auto-toggle-b-switch) (dired-switches-alist)
                 (directory-files (car (car (dired-switches-alist))) #f "\n")
                 (dired-switches-escape-p (dired-actual-switches))
                 (not (dired-switches-escape-p
                       (cdr (car (dired-switches-alist))))))
        (display-warning
         'dired
         "
You have encountered a known Emacs bug
for which there is currently no acceptable solution;
see <https://debbugs.gnu.org/cgi/bugreport.cgi?bug=81295#56>
and the related messages for details."))
      ;; The C's `buffer-read-only` and `case-fold-search` bindings,
      ;; which wrap everything from here to the end: the insert, the
      ;; deletes and the property writes are all on a read-only buffer.
      (parameterize ((*inhibit-read-only* #t) (*case-fold-search* #f))
      (dired-insert-subdir-validate dirname switches)
      ;; "case-fold-search is nil now, so we can test for capital `R'"
      (when (set! switches-have-R (and switches (string-match-p "R" switches)))
        ;; "avoid duplicated subdirs"
        (set! mark-alist (dired-kill-tree dirname #t)))
      (if elt
          ;; "If subdir is already present, remove it and remember its
          ;; marks"
          (set! mark-alist (nconc (dired-insert-subdir-del elt) mark-alist))
          (dired-insert-subdir-newpos dirname)) ; else compute new position
      (dired-insert-subdir-doupdate
       dirname elt (dired-insert-subdir-doinsert dirname switches))
      (when old-switches
        (if switches-cons
            (set-cdr! switches-cons switches)
            (set!dired-switches-alist!
             (cons (cons dirname switches) (dired-switches-alist)))))
      (when switches-have-R
        (dired-build-subdir-alist switches)
        (set! switches (string-replace "R" "" switches))
        (for-each
         (lambda (cur-ass)
           (let ((cur-dir (car cur-ass)))
             (when (dired-in-this-tree-p cur-dir dirname)
               (let ((cur-cons (assoc-string cur-dir (dired-switches-alist))))
                 (if cur-cons
                     (set-cdr! cur-cons switches)
                     (set!dired-switches-alist!
                      (cons (cons cur-dir switches)
                            (dired-switches-alist))))))))
         (dired-subdir-alist)))
      ;; "Since we insert subdirs without calling
      ;; `dired-internal-noselect' we also have to test here whether the
      ;; subdir contains a file name with a newline, and if so, pop up a
      ;; warning."
      (unless (or (dired-auto-toggle-b-switch)
                  (dired-switches-escape-p (*dired-listing-switches*))
                  (dired-switches-escape-p (dired-actual-switches)))
        (when (and (pair? (dired--filename-with-newline-p))
                   (dired--check-use-ls-dired))
          (dired--display-filename-with-newline-warning (current-buffer))))
      (dired-initial-position dirname)
      (save-excursion (dired-mark-remembered mark-alist))
      (restore-buffer-modified-p modflag)))))

  (define (dired-insert-subdir-validate dirname . rest)
    ;; GNU Emacs's `dired-insert-subdir-validate' (`dired-aux.el:3471`):
    ;; "Check that it is valid to insert DIRNAME with SWITCHES. Signal an
    ;; error if invalid (e.g. user typed `i' on `..')."
    ;;--------------------------------------------------------------
    (let ((switches (and (pair? rest) (car rest))))
      (or (dired-in-this-tree-p dirname (expand-file-name (default-directory)))
          (error "~a: Not in this directory tree" dirname))
      (let ((real-switches (or switches (dired-subdir-switches))))
        (when real-switches
          (parameterize ((*case-fold-search* #f))
            ;; "all switches that make a difference to
            ;; dired-get-filename:"
            (for-each
             (lambda (x)
               (or (eq? (not (string-match-p x real-switches))
                        (not (string-match-p x (dired-actual-switches))))
                   (error "Can't have dirs with and without -~a switches together"
                          x)))
             '("F" "b")))))))

  (define (dired-alist-add dir new-marker)
    ;; GNU Emacs's `dired-alist-add' (`dired-aux.el:3488`): "Add new DIR
    ;; at NEW-MARKER. Sort alist."
    ;;--------------------------------------------------------------
    (dired-alist-add-1 dir new-marker)
    (dired-alist-sort))

  (define (dired-alist-sort)
    ;; GNU Emacs's `dired-alist-sort' (`dired-aux.el:3493`): "Keep the
    ;; alist sorted on buffer position." The C compares the markers with
    ;; `>' - the coercion `marker.c` gives a marker in arithmetic; here
    ;; the positions are read out.
    ;;--------------------------------------------------------------
    (set!dired-subdir-alist!
     (sort (dired-subdir-alist)
           (lambda (elt1 elt2)
             (> (marker-position (cdr elt1))
                (marker-position (cdr elt2)))))))

  (define-command (dired-kill-tree dirname . rest)
    "Kill all proper subdirs of DIRNAME, excluding DIRNAME itself.
Interactively, you can kill DIRNAME as well by using a prefix argument.
In interactive use, the command prompts for DIRNAME.

When called from Lisp, if REMEMBER-MARKS is non-nil, return an alist
of marked files.  If KILL-ROOT is non-nil, kill DIRNAME as well."
    ;; GNU Emacs's `dired-kill-tree' (`dired-aux.el:3501').
    ;;--------------------------------------------------------------
    (interactive
     (list (read-directory-name "Kill tree below directory: ")
           #f
           (current-prefix-arg)))
    (let ((remember-marks (and (pair? rest) (car rest)))
          (kill-root (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
      (set! dirname (file-name-as-directory (expand-file-name dirname)))
      (let ((s-alist (dired-subdir-alist))
            (m-alist '()))
      (let loop ()
        (when (pair? s-alist)
          (let ((dir (car (car s-alist))))
            (set! s-alist (cdr s-alist))
            (when (and (or kill-root (not (string=? dir dirname)))
                       (dired-in-this-tree-p dir dirname)
                       (dired-goto-subdir dir))
              (set! m-alist
                    (nconc (dired-kill-subdir remember-marks) m-alist)))
            (loop))))
        m-alist)))

  (define (dired-insert-subdir-newpos new-dir)
    ;; GNU Emacs's `dired-insert-subdir-newpos' (`dired-aux.el:3520`):
    ;; "Find pos for new subdir, according to tree order."
    ;;--------------------------------------------------------------
    (let ((alist (dired-subdir-alist))
          (new-pos #f))
      (let loop ()
        (when (pair? alist)
          (let ((elt (car alist)))
            (set! alist (cdr alist))
            (if (dired-tree-lessp (car elt) new-dir)
                ;; "Insert NEW-DIR after DIR"
                (set! new-pos (dired-get-subdir-max elt))
                (loop)))))
      (goto-char new-pos))
    ;; "want a separating newline between subdirs"
    (or (eobp)
        (forward-line -1))
    (insert "\n")
    (point))

  (define (dired-insert-subdir-del element)
    ;; GNU Emacs's `dired-insert-subdir-del' (`dired-aux.el:3539`):
    ;; "Erase an already present subdir (given by ELEMENT) from buffer.
    ;; Move to that buffer position. Return a mark-alist."
    ;;--------------------------------------------------------------
    (let ((begin-marker (cdr element)))
      (goto-char begin-marker)
      ;; "Are at beginning of subdir (and inside it!). Now determine its
      ;; end:"
      (goto-char (dired-subdir-max))
      (or (eobp)  ;; "want a separating newline _between_ subdirs"
          (forward-char -1))
      (let ((marks (dired-remember-marks begin-marker (point))))
        (delete-region begin-marker (point))
        marks)))

  (define (dired-insert-subdir-doinsert dirname switches)
    ;; GNU Emacs's `dired-insert-subdir-doinsert' (`dired-aux.el:3552`):
    ;; "Insert ls output after point. Return the boundary of the
    ;; inserted text (as list of BEG and END)." The C's `let` of
    ;; `dired-actual-switches` - a buffer-local - is
    ;; `call-with-buffer-local`, the tree's spelling of that binding.
    ;;--------------------------------------------------------------
    (save-excursion
      (let ((begin (point)))
        (call-with-buffer-local
         '*dired-actual-switches*
         (or switches
             (dired-subdir-switches)
             (string-replace "R" "" (dired-actual-switches)))
         (lambda ()
           (if (equal? dirname (car (car (last (dired-subdir-alist)))))
               ;; "If doing the top level directory of the buffer, redo
               ;; it as specified in dired-directory."
               (dired-readin-insert)
               (dired-insert-directory dirname (dired-actual-switches)
                                       #f #f #t))))
        (list begin (point)))))

  (define (dired-insert-subdir-doupdate dirname elt beg-end)
    ;; GNU Emacs's `dired-insert-subdir-doupdate' (`dired-aux.el:3568`):
    ;; "Point is at the correct subdir alist position for ELT, BEG-END is
    ;; the subdir-region (as list of begin and end)."
    ;;--------------------------------------------------------------
    (if elt
        ;; "update its position (should actually be unchanged)"
        (set-marker (cdr elt) (point-marker))
        (dired-alist-add dirname (point-marker)))
    ;; "The hook may depend on the subdir-alist containing the just
    ;; inserted subdir, so run it after dired-alist-add:"
    (when (pair? (*dired-after-readin-hook*))
      (save-excursion
        (let ((begin (nth 0 beg-end))
              (end (nth 1 beg-end)))
          (goto-char begin)
          (save-restriction
            (narrow-to-region begin end)
            ;; "hook may add or delete lines, but the subdir boundary
            ;; marker floats"
            (run-hooks *dired-after-readin-hook*))))))

  (define (dired-tree-lessp dir1 dir2)
    ;; GNU Emacs's `dired-tree-lessp' (`dired-aux.el:3588'):
    ;; "Lexicographic order on file name components, like `ls -lR':
    ;; DIR1 < DIR2 if DIR1 comes *before* DIR2 in an `ls -lR' listing,
    ;;   i.e., if DIR1 is a (grand)parent dir of DIR2,
    ;;   or DIR1 and DIR2 are in the same parentdir and their last
    ;;   components are string-lessp.
    ;; Thus (\"/usr/\" \"/usr/bin\") and (\"/usr/a/\" \"/usr/b/\") are
    ;; tree-lessp."
    ;;--------------------------------------------------------------
    (set! dir1 (file-name-as-directory dir1))
    (set! dir2 (file-name-as-directory dir2))
    (let ((components-1 (split-string dir1 "/"))
          (components-2 (split-string dir2 "/")))
      (let loop ()
        (when (and (pair? components-1)
                   (pair? components-2)
                   (string=? (car components-1) (car components-2)))
          (set! components-1 (cdr components-1))
          (set! components-2 (cdr components-2))
          (loop)))
      (let ((c1 (and (pair? components-1) (car components-1)))
            (c2 (and (pair? components-2) (car components-2))))
        (cond ((and c1 c2)
               (string-lessp c1 c2))
              ((and (not c1) (not c2))
               #f)                      ; "they are equal, not lessp"
              ((not c1)                 ; "c2 is a subdir of c1: c1<c2"
               #t)
              ((not c2)                 ; "c1 is a subdir of c2: c1>c2"
               #f)
              (else (error "This can't happen"))))))

  (define (dired-split pat str . rest)
    "Splitting on regexp PAT, turn string STR into a list of substrings.
Optional third arg LIMIT (>= 1) is a limit to the length of the
resulting list.
Thus, if SEP is a regexp that only matches itself,

   (mapconcat #\\='identity (dired-split SEP STRING) SEP)

is always equal to STRING."
    ;; GNU Emacs's `dired-split' (`dired-aux.el:3619'), obsolete since
    ;; 29.1 in favour of `split-string'. The `(declare (obsolete ...))'
    ;; is `make-obsolete' at the end of the definition.
    ;;--------------------------------------------------------------
    (let* ((limit (and (pair? rest) (car rest)))
           (start (string-match pat str))
           (result (list (substring str 0 (or start (string-length str)))))
           (count 1)
           (end (and start (match-end 0))))
      (when end                          ; "else nothing left"
        (let loop ()
          (when (and (or (not (integer? limit)) (< count limit))
                     (string-match pat str end))
            (let ((start (match-beginning 0)))
              (set! count (+ count 1))
              (set! result (cons (substring str end start) result))
              (set! end (match-end 0))
              (loop)))))
      (if (and (or (not (integer? limit)) (< count limit))
               end)                      ; "else nothing left"
          (set! result (cons (substring str end) result)))
      (nreverse result)))

  (make-obsolete 'dired-split 'split-string "29.1")

  (define-command (dired-prev-subdir arg . rest)
    "Go to previous subdirectory, regardless of level.
When called interactively and not on a subdir line, go to this subdir's line."
    ;; GNU Emacs's `dired-prev-subdir' (`dired-aux.el:3654'). Its
    ;; interactive spec is the C's `(list (if current-prefix-arg
    ;; (prefix-numeric-value current-prefix-arg) (if (dired-get-subdir)
    ;; 1 0)))'.
    ;;--------------------------------------------------------------
    (interactive
     (list (if (current-prefix-arg)
               (prefix-numeric-value (current-prefix-arg))
               ;; "if on subdir start already, don't stay there!"
               (if (dired-get-subdir) 1 0))))
    (apply dired-next-subdir (- arg) rest))

  (define-command (dired-goto-subdir dir)
    "Go to end of header line of inserted directory DIR in this Dired buffer.
When called interactively, prompt for the inserted subdirectory
to go to.

Return value of point on success, otherwise return nil.
The next char is \\n."
    ;; GNU Emacs's `dired-goto-subdir' (`dired-aux.el:3667'), in its
    ;; Emacs position (it was placed earlier while the subdir tranche
    ;; was unported - `dired-add-entry' calls it too).
    ;;--------------------------------------------------------------
    (interactive
     (list (begin
             ;; "let push-mark display its message"
             (prog1
                 (expand-file-name
                  (completing-read "Goto inserted directory: "
                                   (dired-subdir-alist) #f t
                                   (dired-current-directory)))
               (push-mark)))))
    (set! dir (file-name-as-directory dir))
    (let ((elt (assoc dir (dired-subdir-alist))))
      (and elt
           (goto-char (cdr elt))
           ;; "dired-subdir-hidden-p and dired-add-entry depend on point
           ;; being at \n after this function succeeds."
           (begin (end-of-line) (point)))))

  (define-command (dired-mark-subdir-files)
    "Mark all files except `.' and `..' in current subdirectory.
If the Dired buffer shows multiple directories, this command
marks the files listed in the subdirectory that point is in."
    ;; GNU Emacs's `dired-mark-subdir-files' (`dired-aux.el:3692').
    ;;--------------------------------------------------------------
    (interactive)
    (let ((p-min (dired-subdir-min)))
      (dired-mark-files-in-region p-min (dired-subdir-max))))

  (define-command (dired-kill-subdir . rest)
    "Remove all lines of current subdirectory.
Lower levels are unaffected."
    ;; GNU Emacs's `dired-kill-subdir' (`dired-aux.el:3701').
    ;;
    ;; "With optional REMEMBER-MARKS, return a mark-alist." The C's
    ;; `cons` and `buffer-read-only` are `switches-cons` and
    ;; `*inhibit-read-only*` here (the Lisp-1 rename again).
    ;;--------------------------------------------------------------
    (interactive)
    (let* ((remember-marks (and (pair? rest) (car rest)))
           (beg (dired-subdir-min))
           (end (dired-subdir-max))
           (modflag (buffer-modified-p))
           (cur-dir (dired-current-directory))
           (switches-cons (assoc-string cur-dir (dired-switches-alist))))
      (when (equal? cur-dir (expand-file-name (default-directory)))
        (error "Attempt to kill top level directory"))
      (let ((marks (if remember-marks (dired-remember-marks beg end) #f)))
        (parameterize ((*inhibit-read-only* #t))
          (delete-region beg end)
          (if (eobp)                    ; "don't leave final blank line"
              (delete-char -1))
          (dired-unsubdir cur-dir)
          (when switches-cons
            (set!dired-switches-alist!
             (delete switches-cons (dired-switches-alist))))
          (restore-buffer-modified-p modflag))
        marks)))

  (define (dired-unsubdir dir)
    ;; GNU Emacs's `dired-unsubdir' (`dired-aux.el:3724`): "Remove DIR
    ;; from the alist."
    ;;--------------------------------------------------------------
    (set!dired-subdir-alist!
     (delq (assoc dir (dired-subdir-alist)) (dired-subdir-alist))))

  (define-command (dired-tree-up arg)
    "Go up ARG levels in the Dired tree."
    ;; GNU Emacs's `dired-tree-up' (`dired-aux.el:3730').
    ;;--------------------------------------------------------------
    (interactive (list (uarg->integer 1 (current-prefix-arg))))
    (let ((dir (dired-current-directory)))
      (let loop ()
        (when (>= arg 1)
          (set! arg (- arg 1))
          (set! dir (file-name-directory (directory-file-name dir)))
          (loop)))
      (or (dired-goto-subdir dir)
          (error "Cannot go up to ~a - not in this tree" dir))))

  (define-command (dired-tree-down)
    "Go down in the Dired tree."
    ;; GNU Emacs's `dired-tree-down' (`dired-aux.el:3742`).
    ;;--------------------------------------------------------------
    (interactive)
    (let ((dir (dired-current-directory)) ; "has slash"
          (pos #f))
      (parameterize ((*case-fold-search* #f)) ; "filenames are case sensitive"
        (let loop ((rest (reverse (dired-subdir-alist))))
          (if (pair? rest)
              (let ((elt (car rest)))
                (if (dired-in-this-tree-p (directory-file-name (car elt)) dir)
                    (set! pos (dired-goto-subdir (car elt)))
                    (loop (cdr rest)))))))
      (if pos
          (goto-char pos)
          (error "At the bottom"))))

  (define-command (dired-hide-subdir arg)
    "Hide or unhide the current subdirectory and move to next directory.
Optional prefix arg is a repeat factor.
Use \\[dired-hide-all] to (un)hide all directories."
    ;; GNU Emacs's `dired-hide-subdir' (`dired-aux.el:3762').
    ;;
    ;; The C's `(setq arg (1- arg))' in the `while`'s test is a named
    ;; let here, and `buffer-read-only` is `*inhibit-read-only*`.
    ;;--------------------------------------------------------------
    (interactive (list (uarg->integer 1 (current-prefix-arg))))
    (with-silent-modifications
      (let loop ((arg (- arg 1)))
        (when (>= arg 0)
          (let* ((cur-dir (dired-current-directory))
                 (hidden-p (dired-subdir-hidden-p cur-dir))
                 (elt (assoc cur-dir (dired-subdir-alist)))
                 (end-pos (- (dired-get-subdir-max elt) 1)))
            ;; "keep header line visible, hide rest"
            (parameterize ((*inhibit-read-only* #t))
              (goto-char (cdr elt))
              (end-of-line)
              (if hidden-p
                  (dired--unhide (point) end-pos)
                  (dired--hide (point) end-pos))))
          (dired-next-subdir 1 #t)
          (loop (- arg 1))))))

  (define-command (dired-hide-all ignored)
    "Hide all subdirectories, leaving only their header lines.
If there is already something hidden, make everything visible again.
Use \\[dired-hide-subdir] to (un)hide a particular subdirectory."
    ;; GNU Emacs's `dired-hide-all' (`dired-aux.el:3783').
    ;;--------------------------------------------------------------
    (interactive (list (current-prefix-arg)))
    (with-silent-modifications
      (if (text-property-any (point-min) (point-max) 'invisible 'dired)
          (dired--unhide (point-min) (point-max))
          ;; "hide"
          (let ((pos (point-max)))      ; "pos of end of last directory"
            (for-each
             (lambda (subdir)
               (let ((start (cdr subdir)) ; "pos of prev dir"
                     (end (save-excursion
                            (goto-char pos) ; "current dir"
                            ;; "we're somewhere on current dir's line"
                            (forward-line -1)
                            (point))))
                 (dired--hide start end))
               (set! pos (cdr subdir))) ; "prev dir gets current dir"
             (dired-subdir-alist))))))

    ;;----------------------------------------------------------------
    ;; Searching in tags style among marked files (`dired-aux.el:3881')
    ;;----------------------------------------------------------------

    ;; `dired-do-isearch` and `dired-do-isearch-regexp` (`dired-aux.el:3881')
    ;; are not carried: they call `multi-isearch-files` / `-regexp`, which
    ;; wait on `multi-isearch.el` (unported).

    (define-command (dired-do-search regexp)
      "Search through all marked files for a match for REGEXP.
If no files are marked, search through the file under point.

Stops when a match is found.

To continue searching for next match, use command \\[fileloop-continue]."
      ;; GNU Emacs's `dired-do-search' (`dired-aux.el:3901').
      ;;--------------------------------------------------------------
      (interactive "sSearch marked files (regexp): ")
      (fileloop-initialize-search
       regexp
       (dired-get-marked-files #f #f dired-nondirectory-p)
       'default)
      (dired-post-do-command)
      (fileloop-continue))

    (define-command (dired-do-query-replace-regexp from to . rest)
      "Do `query-replace-regexp' of FROM with TO, on all marked files.
As each match is found, the user must type a character saying
what to do with it.  Type SPC or `y' to replace the match,
DEL or `n' to skip and go to the next match.  For more directions,
type \\[help-command] at that time.

Third arg DELIMITED (prefix arg) means replace only word-delimited matches.
If you exit the query-replace loop (\\[keyboard-quit], RET or q), you can
resume the query replace with the command \\[fileloop-continue]."
      ;; GNU Emacs's `dired-do-query-replace-regexp' (`dired-aux.el:3917').
      ;;--------------------------------------------------------------
      (interactive
       (let ((common
              (query-replace-read-args
               "Query replace regexp in marked files" #t #t #t)))
         (list (nth 0 common) (nth 1 common) (nth 2 common))))
      (let ((delimited (and (pair? rest) (car rest))))
        (dolist (file (dired-get-marked-files #f #f
                                              dired-nondirectory-p #f #t))
          (let ((buffer (get-file-buffer file)))
            (if (and buffer (with-current-buffer buffer
                              (buffer-read-only? (current-buffer))))
                (error "File `~a' is visited read-only" file))))
        (dired-post-do-command)
        (fileloop-initialize-replace
         from to (dired-get-marked-files #f #f dired-nondirectory-p)
         (if (equal? from (downcase from)) #f 'default)
         delimited)
        (fileloop-continue)))

    ;; `dired-do-replace-regexp-as-diff` (`dired-aux.el:3942') is not
    ;; carried: it calls `multi-file-replace-regexp-as-diff`, which waits
    ;; on `misearch.el` (unported).

    (define-command (dired-do-find-regexp regexp)
      "Find all matches for REGEXP in all marked files.

If no files are marked, use the file under point.

For any marked directory, all of its files are searched recursively.
However, files matching `grep-find-ignored-files' and subdirectories
matching `grep-find-ignored-directories' are skipped in the marked
directories.

REGEXP should use constructs supported by your local `grep' command."
      ;; GNU Emacs's `dired-do-find-regexp' (`dired-aux.el:3965').
      ;;--------------------------------------------------------------
      (interactive "sSearch marked files (regexp): ")
      (let* ((marks (dired-get-marked-files #f #f #f #f #t))
             (ignores (nconc (mapcar
                              file-name-as-directory
                              (rgrep-find-ignored-directories
                               (default-directory)))
                             (grep-find-ignored-files
                              (default-directory))))
             (fetcher
              (lambda ()
                (let ((files '())
                      (xrefs #f))
                  (for-each
                   (lambda (mark)
                     (if (file-directory-p mark)
                         (set! files
                               (nconc (project--files-in-directory
                                       mark ignores "*")
                                      files))
                         (set! files (cons mark files))))
                   (reverse marks))
                  (message "Searching...")
                  (set! xrefs (xref-matches-in-files regexp files))
                  (unless xrefs
                    (user-error "No matches for: ~a" regexp))
                  (message "Searching...done")
                  xrefs))))
        (dired-post-do-command)
        (xref-show-xrefs fetcher #f)))

    (define-command (dired-do-find-regexp-and-replace from to)
      "Replace matches of FROM with TO, in all marked files.

As each match is found, the user must type a character saying
what to do with it.  Type SPC or `y' to replace the match,
DEL or `n' to skip and go to the next match.  For more directions,
type \\[help-command] at that time.

If no files are marked, use the file under point.

For any marked directory, matches in all of its files are replaced,
recursively.  However, files matching `grep-find-ignored-files'
and subdirectories matching `grep-find-ignored-directories' are skipped
in the marked directories.

REGEXP should use constructs supported by your local `grep' command.

Also see `query-replace' for user options that affect how this
function works."
      ;; GNU Emacs's `dired-do-find-regexp-and-replace' (`dired-aux.el:4008').
      ;;--------------------------------------------------------------
      (interactive
       (let ((common
              (query-replace-read-args
               "Query replace regexp in marked files" #t #t #t)))
         (list (nth 0 common) (nth 1 common))))
      (let ((xref-buffer
             (parameterize
                 ((*xref-show-xrefs-function*
                   (custom--standard-value '*xref-show-xrefs-function*))
                  (*xref-auto-jump-to-first-xref* #f))
               (dired-do-find-regexp from))))
        (with-current-buffer xref-buffer
          (xref-query-replace-in-results from to))))

    (define (dired-nondirectory-p file)
      ;; `dired-aux.el:4046'.
      (not (file-directory-p file)))

    (define-command (dired-show-file-type file . rest)
      "Print the type of FILE, according to the `file' command.
If you give a prefix argument \\[universal-argument] to this command, and
FILE is a symbolic link, then the command will print the type
of the target of the link instead."
      (interactive (list (dired-get-filename #t) (current-prefix-arg)))
      ;; `dired-aux.el:4053'.
      ;;
      ;; Emacs's `(let (process-file-side-effects) ...)` binds the
      ;; defvar that suppresses TRAMP's cache flush; there is no TRAMP
      ;; here and no such variable, so the binding is not carried.
      ;;--------------------------------------------------------------
      (let ((deref-symlinks (and (pair? rest) (car rest))))
        (with-temp-buffer
          (if deref-symlinks
              (process-file "file" #f #t #t "-L" "--" file)
              (process-file "file" #f #t #t "--" file))
          (when (bolp)
            (delete-char -1))
          (message "%s" (buffer-string)))))

  ;; The four seams `dired.scm` declared, installed as this library
  ;; loads. `dired-view-file` (through `*dired-goto-subdir-function*`)
  ;; and `dired-add-entry` need the goto; `dired-insert-old-subdirs` and
  ;; `dired-revert` the insert; `dired-get-filename` and `dired-revert`
  ;; the hide; `dired-subdir-min` the prev.
  (*dired-goto-subdir-function* dired-goto-subdir)
  (*dired-kill-subdir-function* dired-kill-subdir)
  (*dired-insert-subdir-function* dired-insert-subdir)
  (*dired-hide-subdir-function* dired-hide-subdir)
  (*dired-prev-subdir-function* dired-prev-subdir)
    ))
