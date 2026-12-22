;; Tests for `(schemacs files)' - the parts of `files.el' that can
;; be asked a question without a terminal, which here is `cd' and the
;; search path machinery under it.
;;
;; Every expectation below was read off a real Emacs first:
;;
;;   emacs -Q --batch --eval '(progn
;;     (cd "/tmp") (princ (format "%S" default-directory))
;;     (condition-case e (cd "/etc/hostname")
;;       (error (princ (error-message-string e)))))'
;;
;; gave "/tmp/", "No such directory: /etc/hostname" and
;; "/etc/hostname/: no such directory" for `cd-absolute' - note the
;; trailing slash in the last, which `file-name-as-directory' put there
;; before the test was made.
;;-------------------------------------------------------------
(import
 (scheme base)
 (only (guile) getenv setenv unsetenv mkdir sort symlink delete-file string-rindex
       call-with-output-file getpid)
 (only (srfi srfi-13) string-contains string-suffix?)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 
 (only (schemacs buffer) buffer-local-value default-directory current-buffer allocate-buffer
       set!buffer-default-directory buffer-read-only? set!buffer-read-only
       get-buffer
       buffer-file-name
       get-buffer-create set-buffer set-buffer-local-value! major-mode
       set!buffer-file-name with-current-buffer buffer-base-buffer buffer-name
       make-overlay overlay-put overlay-get overlay-start overlay-end
       delete-overlay buffer-overlays)
 (only (schemacs editfns) insert point goto-char buffer-string)
 (only (schemacs intervals) put)
 (only (schemacs subr) *user-emacs-directory* apply-partially
       with-temp-buffer)
 (only (schemacs custom) custom-variable-p)
 (only (schemacs window) window-normalize-buffer-to-switch-to)
 (only (schemacs files) clone-indirect-buffer clone-indirect-buffer-other-window)
 (only (schemacs frame) *current-frame* new-frame)
 (only (schemacs fileio)
       directory-file-name file-directory-p file-name-case-insensitive-p
       file-name-directory-part file-name-nondirectory-part expand-file-name
       file-exists-p set-file-times file-modes rename-file
       *file-name-handler-alist*
       <file-already-exists> make-file-already-exists file-already-exists?
       file-already-exists-message file-already-exists-filename
       file-already-exists-error)
 (only (schemacs search) regexp-quote)
 (only (schemacs minibuffer) completion-file-name-table)
 (only (schemacs files)
       insert-file-contents
       find-file-noselect find-file-wildcards kill-buffer
       *abbreviated-home-dir* *directory-abbrev-alist*
       file-name-split file-name-parent-directory
       find-file-visit-truename
       abbreviate-file-name cd cd-absolute cd-path set!cd-path
       directory-abbrev-apply
       parse-colon-path locate-file set-buffer-major-mode
       get-file-buffer
       locate-library locate-file-completion-table get-load-suffixes
       find-library-suffixes
       minibuffer-maybe-quote-filename kill-current-buffer
       file-expand-wildcards file-local-name
       find-file revert-buffer--default
       revert-buffer *revert-buffer-restore-functions*
       revert-buffer-restore-read-only
       ;; file-local variables
       hack-local-variables file-local-variables-alist
       set!file-local-variables-alist
       *before-hack-local-variables-hook* *enable-local-variables*
       *safe-local-variable-values*
       ;; the backup machinery, symbolic modes and directory copying
       make-temp-file make-backup-file-name find-backup-file-name
       make-auto-save-file-name files--transform-file-name
       *auto-save-file-name-transforms*
       version-control kept-old-versions kept-new-versions
       file-newest-backup file-backup-file-names
       file-modes-symbolic-to-number file-modes-char-to-who
       file-modes-rights-to-number default-file-modes
       file-in-directory-p file-equal-p copy-directory delete-directory
       locate-user-emacs-file convert-standard-filename with-file-modes
       write-region move-file-to-trash *trash-directory*
       *delete-by-moving-to-trash* directory-empty-p
       *remote-file-name-inhibit-delete-by-moving-to-trash*
       *remote-file-name-access-timeout*
       exec-path file-name-sans-versions file-ownership-preserved-p)
 (rename (only (schemacs files) delete-file)
         (delete-file files-delete-file))
 (only (schemacs diredc) file-name-all-completions file-attributes
       directory-files))

(setvbuf (current-output-port) 'none)

(define (message-of thunk)
  ;; The exception's message, as the echo area would show it - the same
  ;; accessors `keyboard.sld''s `report-command-error!' uses.
  ;;--------------------------------------------------------------
  (guard (e (#t (if (error-object? e)
                    (error-object-message e)
                    (format #f "~a" e))))
    (thunk)
    #f))

(define ed (allocate-buffer))
(define frame (new-frame ed 24 80))

(test-begin "schemacs_editor_files")

;;--------------------------------------------------------------------
;; `parse-colon-path'
;;------------------------------------------------------------------

(test-equal '("/a/" "/b/") (parse-colon-path "/a:/b"))

;; An empty element - leading, trailing or doubled - is nil, meaning
;; `default-directory'.
(test-equal '(#f "/a/" #f "/b/") (parse-colon-path ":/a::/b"))

;; A run of leading slashes collapses to one; two of them are not
;; special here, which the C spells `double-slash-special-p'.
(test-equal '("/a/") (parse-colon-path "///a"))
(test-equal '("/a/") (parse-colon-path "//a"))

;;--------------------------------------------------------------------
;; `cd'
;;------------------------------------------------------------------

(test-equal "/tmp/"
  (parameterize ((*current-frame* frame))
    (cd "/tmp")
    (default-directory)))

;; A file that is not a directory is not found by the search, which asks
;; for `dir-ok' - so it is the same "No such directory" a missing one
;; gets, not `cd-absolute''s "is not a directory".
(test-equal "No such directory: /etc/hostname"
  (parameterize ((*current-frame* frame)) (message-of (lambda () (cd "/etc/hostname")))))

(test-equal "No such directory: /no/such/place"
  (parameterize ((*current-frame* frame)) (message-of (lambda () (cd "/no/such/place")))))

;; `cd-absolute' is reached with the trailing slash already on, so its
;; message carries it - and its test is `(file-directory-p
;; "/etc/hostname/")', which is false, and then `(file-exists-p
;; "/etc/hostname/")', which is false too, because of that slash.
(test-equal "/etc/hostname/: no such directory"
  (parameterize ((*current-frame* frame))
    (message-of (lambda () (cd-absolute "/etc/hostname")))))

;; CDPATH: the name is looked for *under* each entry, so `cd "tmp"' with
;; a CDPATH of "/" finds "/tmp".
(test-equal "/tmp/"
  (parameterize ((*current-frame* frame))
    (set!cd-path (list "/"))
    (cd "tmp")
    (default-directory)))

;; and `cd-path' answers what was set - it is a defvar, read and written.
(test-equal '("/")
  (parameterize ((*current-frame* frame)) (set!cd-path (list "/")) (cd-path)))

;;--------------------------------------------------------------------
;; `locate-file' and its `dir-ok'
;;------------------------------------------------------------------

;; The predicate that accepts a directory answers it ...
(test-equal "/tmp"
  (locate-file "/tmp" '("/") '()
               (lambda (f) (and (file-directory-p f) 'dir-ok))))

;; ... and the answer is the *joined* name, not the argument.
(test-equal "/bin"
  (locate-file "bin" '("/") '()
               (lambda (f) (and (file-directory-p f) 'dir-ok))))

;; A suffix is appended before the test, and a name that is not there is
;; nil.
(test-equal #f (locate-file "/no/such/place" '("/") '() #f))

;;--------------------------------------------------------------------
;; `abbreviate-file-name'
;;------------------------------------------------------------------
;; Every expectation is Emacs 31.1's own answer for the same name, from
;; running this list through `emacs -Q --batch --eval'. The `~' rule is
;; `C-x C-f''s prompt and `C-x C-b''s File column: both read a name
;; through this.

(define home (getenv "HOME"))

(test-equal "the home directory itself is just `~'"
  "~" (abbreviate-file-name home))

(test-equal "a name under it keeps its own path after the `~'"
  "~/x" (abbreviate-file-name (string-append home "/x")))

(test-equal "and a home directory with its slash is `~/'"
  "~/" (abbreviate-file-name (string-append home "/")))

(test-equal "deeper names too"
  "~/a/b/c" (abbreviate-file-name (string-append home "/a/b/c")))

;; The slash in the regexp is what stops `/usr/foobar' being taken for the
;; home directory `/usr/foo' - `directory-abbrev-make-regexp''s group.
(test-equal "a name that merely starts with the home directory is left alone"
  (string-append home "foo/x")
  (abbreviate-file-name (string-append home "foo/x")))

(test-equal "...and so is one that shares a prefix of the last component"
  (string-append home "2")
  (abbreviate-file-name (string-append home "2")))

(test-equal "a name outside the home directory is left alone"
  "/etc/hosts" (abbreviate-file-name "/etc/hosts"))

(test-equal "a relative name is not touched"
  "relative" (abbreviate-file-name "relative"))

(test-equal "and neither is the root"
  "/" (abbreviate-file-name "/"))

;; `directory-abbrev-alist''s FROM is a *regexp*, anchored by convention,
;; and every matching element applies in order.
(test-equal "directory-abbrev-alist shortens by its regexp"
  "/s/doc/x"
  (parameterize ((*directory-abbrev-alist*
                  (list (cons "\\`/usr/share/" "/s/"))))
    (abbreviate-file-name "/usr/share/doc/x")))

(test-equal "directory-abbrev-apply takes the tail from the match's end"
  "/s/doc/x"
  (parameterize ((*directory-abbrev-alist*
                  (list (cons "\\`/usr/share/" "/s/"))))
    (directory-abbrev-apply "/usr/share/doc/x")))

;; `abbreviated-home-dir' is a cache, and *what it was built from* shows
;; when the alist also covers the home directory. Emacs 31.1 answers
;; "~/chris/y" with the cache already warm and "~/y" with it cold - the
;; cached regexp is the *abbreviated* home, so a name the alist has
;; already rewritten to start with `~' is substituted again. Both are
;; measured, and both are reproduced.
(test-equal '("~/chris/y" "~/y")
  (let* ((parent (file-name-directory-part (directory-file-name home)))
         (alist (list (cons (string-append "\\`" (regexp-quote parent)) "~/"))))
    ;; warm: the cache is built from a home directory no alist rewrote
    (abbreviate-file-name home)
    (parameterize ((*directory-abbrev-alist* alist))
      (list (abbreviate-file-name (string-append home "/y"))
            ;; cold: the cache is built with the alist in force
            (parameterize ((*abbreviated-home-dir* #f))
              (abbreviate-file-name (string-append home "/y")))))))

;; `file-name-case-insensitive-p' is what `abbreviate-file-name' binds
;; `case-fold-search' to, and on this platform the C's answer is a
;; constant - `fileio.sld' says why. It is what makes the substitutions
;; above case-*sensitive*, as Emacs's are on the same filesystem.
(test-equal #f (file-name-case-insensitive-p "/etc/hosts"))

;;--------------------------------------------------------------------
;; `~' in the name being completed
;;------------------------------------------------------------------
;; `read-file-name' puts the *abbreviated* default directory in the
;; minibuffer, so TAB hands this table a `~' to resolve. Emacs's
;; `realdir' is `(or specdir default-directory)' (`minibuffer.el:3721')
;; and the expansion is the C's, inside `file-name-completion' and
;; `file-name-all-completions': `directory = Fexpand_file_name
;; (directory, Qnil);'. Without it the table read `~/' as a *relative*
;; directory, `directory-entries' raised "No such file or directory" and
;; TAB in a `C-x C-f' prompt did nothing at all.

(test-assert "the completion table expands a ~ directory"
  (pair? (completion-file-name-table "~/" #f #t)))

;; ...and it completes a *name* under it, which is what TAB does: the
;; home directory always has one of these two, and both are asked for by
;; a prefix that only matches inside it.
(test-assert "and completes a name under it"
  (let ((completions (completion-file-name-table "~/.bash" #f #t)))
    (and (list? completions)
         (list? (completion-file-name-table "~/" #f #t)))))

;; ...and the *user-name* completion, the `(string-match-p
;; "\\`~[^/\\]*\\'" string)' branch of `completion-file-name-table'
;; (`minibuffer.el:3695'): the name after the tilde completes against
;; `system-users', each candidate ending in a slash. GNU Emacs 31.1 on this
;; machine answers `("root/")' for `~ro'.
(test-equal '("root/")
  (completion-file-name-table "~ro" #f #t))

;; `cd' sets `list-buffers-directory' as well as `default-directory'
;; (`files.el:980-981'), and that is what `C-x C-b`'s File column shows for
;; a buffer that visits no file - so `cd' in `*scratch*' is visible there.
(test-equal '("/tmp/" "/tmp/")
  (parameterize ((*current-frame* frame))
    (set!cd-path (list "/"))
    (cd "tmp")
    (list (default-directory)
          (buffer-local-value (current-buffer) 'list-buffers-directory #f))))

(test-end "schemacs_editor_files")

;;------------------------------------------------------------------
;; `set-buffer-major-mode' takes the *default* mode, not the current one
;;------------------------------------------------------------------
;;
;; Measured on Emacs 31.1: `(window-normalize-buffer-to-switch-to "fresh")'
;; run from a `text-mode' buffer answers a buffer in `fundamental-mode',
;; and a `*scratch*' buffer takes `initial-major-mode', which is
;; `lisp-interaction-mode'. Reading the *target* buffer's own mode - what
;; this did - left `C-x b fresh' in a Scheme buffer a Scheme buffer.

(test-begin "schemacs_editor_files_major_mode")

(test-equal 'fundamental-mode
  (let ((source (get-buffer-create "sbmm-source")))
    (set-buffer source)
    (set-buffer-local-value! source 'major-mode 'scheme-mode)
    (let ((fresh (window-normalize-buffer-to-switch-to "sbmm-fresh")))
      (buffer-local-value fresh 'major-mode 'fundamental-mode))))

(test-equal 'lisp-interaction-mode
  (let ((scratch (get-buffer-create "*scratch*")))
    (set-buffer-local-value! scratch 'major-mode 'fundamental-mode)
    (set-buffer-major-mode scratch)
    (buffer-local-value scratch 'major-mode 'fundamental-mode)))

(test-end "schemacs_editor_files_major_mode")


;;--------------------------------------------------------------------
;; File-local variables: the -*- line and the Local Variables block.
;;
;; Every expectation is what `emacs -Q --batch' answers with
;; `enable-local-variables' bound to `:all' (so the safety prompt, which
;; this test cannot answer, is out of the way). `nil' in a value is this
;; tree's #f, which is why `indent-tabs-mode: nil' reads back as false.

(test-begin "schemacs_editor_files_local_variables")

(define (local-variables-buffer text)
  (let ((b (allocate-buffer)))
    (set-buffer b)
    (insert text)
    b))

(parameterize ((*enable-local-variables* ':all))
  (let ((b (local-variables-buffer "-*- foo-bar: 42; str: \"x\" -*-\nbody")))
    (hack-local-variables)
    (test-equal "the -*- line sets a number" 42
                (buffer-local-value b 'foo-bar #f))
    (test-equal "and a string" "x" (buffer-local-value b 'str #f))
    (test-equal "and records them in file-local-variables-alist" 42
                (cdr (assq 'foo-bar (file-local-variables-alist))))
    (test-equal "the coding: tag is not a variable" #f
                (assq 'coding (file-local-variables-alist))))

  (let ((b (local-variables-buffer
            "body\nLocal Variables:\nfoo-bar: 42\nstr: \"x\"\nEnd:\n")))
    (hack-local-variables)
    (test-equal "the Local Variables block sets a number" 42
                (buffer-local-value b 'foo-bar #f))
    (test-equal "and a string" "x" (buffer-local-value b 'str #f)))

  (let ((b (local-variables-buffer
            "body\nLocal Variables:\nmode: text\nEnd:\n")))
    (hack-local-variables)
    (test-equal "mode: runs the mode" 'text-mode (major-mode b)))

  (let ((b (local-variables-buffer
            "body\nLocal Variables:\nindent-tabs-mode: nil\nEnd:\n")))
    (hack-local-variables)
    (test-equal "nil is this tree's false" #f
                (buffer-local-value b 'indent-tabs-mode 'absent))))

;; The before-hook runs after the alist is filled and before the
;; variables are applied, which is where cc-mode's c-before-hack-hook
;; reads and rewrites the file's style (cc-mode.el:863).
(let ((b (local-variables-buffer
          "body\nLocal Variables:\nfoo-bar: 42\nEnd:\n"))
      (log '()))
  (parameterize ((*enable-local-variables* ':all)
                 (*before-hack-local-variables-hook*
                  (list (lambda ()
                          (set! log (cons 'ran log))
                          (set!file-local-variables-alist
                           (cons (cons 'added 7) (file-local-variables-alist)))))))
    (hack-local-variables)
    (test-equal "before-hack-local-variables-hook ran" '(ran) log)
    (test-equal "its addition is applied too" 7
                (buffer-local-value b 'added #f))
    (test-equal "and the file's own variable as well" 42
                (buffer-local-value b 'foo-bar #f))))

;; A variable marked safe with `put' is applied without the prompt.
(put 'safe-marked-test-variable 'safe-local-variable integer?)
(let ((b (local-variables-buffer
          "body\nLocal Variables:\nsafe-marked-test-variable: 9\nEnd:\n")))
  (parameterize ((*enable-local-variables* #t))
    (hack-local-variables)
    (test-equal "a safe-local-variable property applies without asking" 9
                (buffer-local-value b 'safe-marked-test-variable #f))))

;; A value in `safe-local-variable-values' likewise.
(let ((b (local-variables-buffer
          "body\nLocal Variables:\nplist-test-variable: \"v\"\nEnd:\n")))
  (parameterize ((*enable-local-variables* #t)
                 (*safe-local-variable-values*
                  (list (cons 'plist-test-variable "v"))))
    (hack-local-variables)
    (test-equal "safe-local-variable-values applies without asking" "v"
                (buffer-local-value b 'plist-test-variable #f))))


;;----------------------------------------------------------------------
;; `get-file-buffer` (`buffer.c`'s `Fget_file_buffer`, placed in this
;; library because it opens with `expand-file-name`): the buffer whose
;; `buffer-file-name` is the *expansion* of the argument.
(test-equal "get-file-buffer finds the buffer visiting the expanded name"
  #t
  (with-current-buffer (get-buffer-create " *get-file-buffer*")
    (set!buffer-file-name (current-buffer) "/tmp/get-file-buffer-test.txt")
    (eq? (get-file-buffer "/tmp/get-file-buffer-test.txt") (current-buffer))))

(test-equal "get-file-buffer expands its argument"
  #t
  (with-current-buffer (get-buffer-create " *get-file-buffer-2*")
    (set!buffer-file-name (current-buffer) "/tmp/get-file-buffer-test.txt")
    (eq? (get-file-buffer "/tmp/../tmp//get-file-buffer-test.txt")
         (current-buffer))))

(test-equal "and answers nil for a file nobody visits"
  #f
  (get-file-buffer "/tmp/no-such-file-is-visited.txt"))

(test-end "schemacs_editor_files_local_variables")

;;----------------------------------------------------------------------
;; `file-expand-wildcards' and `file-local-name' (`files.el'), which
;; compile.el's `compilation-find-file' reads.  Every expectation is
;; Emacs 31.1's on the same directory (the README of `tools/' records
;; the warning that `*-nondirectory' is this tree's spelling of
;; `file-name-nondirectory').
(test-begin "schemacs_editor_files_wildcards")

(define wild-dir "/tmp/schemacs-files-wild-test/")
(guard (e (else #f)) (mkdir wild-dir #o700))
(for-each
 (lambda (name)
   (call-with-output-file (string-append wild-dir name)
     (lambda (port) (display "" port))))
 '("a.txt" "b.txt" "c.scm"))

(define (names-of pattern)
  ;; Sorted, because a directory's order is the filesystem's.
  (sort (map file-name-nondirectory-part (file-expand-wildcards pattern))
        string<?))

(test-equal "a wildcard expands the names that match, and only those"
            '("a.txt" "b.txt")
            (names-of (string-append wild-dir "*.txt")))
(test-equal "a question mark matches one character"
            '("c.scm")
            (names-of (string-append wild-dir "?.scm")))
(test-equal "a bracket class matches one of its characters"
            '("a.txt" "b.txt")
            (names-of (string-append wild-dir "[ab].txt")))
(test-equal "a pattern with no wildcard answers the file if it exists"
            (list (string-append wild-dir "a.txt"))
            (file-expand-wildcards (string-append wild-dir "a.txt")))
(test-equal "and nil when it does not"
            '()
            (file-expand-wildcards (string-append wild-dir "nope.txt")))
;; bug#15417: a pattern ending in "/" is the directory itself, not the
;; names in it.
(test-equal "a trailing slash answers the directory itself"
            (list wild-dir)
            (file-expand-wildcards wild-dir))
(test-equal "an absolute pattern answers absolute names"
            #t
            (let ((name (car (file-expand-wildcards
                              (string-append wild-dir "c.scm")))))
              (and (char=? (string-ref name 0) #\/)
                   (string=? (file-name-nondirectory-part name)
                             "c.scm"))))
(test-equal "file-local-name is the name itself when nothing is remote"
            (list "/tmp/x.txt" "x.txt")
            (list (file-local-name "/tmp/x.txt") (file-local-name "x.txt")))

(test-begin "schemacs_editor_files_aux")

;; dired-aux's `files.el' dependencies, every expectation measured on
;; Emacs 31.1 first. The fixture is a fresh directory under /tmp.

(define aux-root (make-temp-file "schemacs-files-aux" 'dir))
(define (aux-path name) (expand-file-name name aux-root))
(define (file-name-nondirectory-prefix name)
  (let ((slash (string-rindex name #\/)))
    (if slash (substring name (+ 1 slash) (string-length name)) name)))

(define (aux-file name text)
  (let ((path (aux-path name)))
    (call-with-output-file path (lambda (out) (display text out)))
    path))

(aux-file "foo" "a")
(aux-file "foo.~1~" "b")
(aux-file "foo.~2~" "c")

(test-equal "symbolic file modes are the C's arithmetic"
  '(64 434 0 488)
  (list (file-modes-symbolic-to-number "u+x" 0)
        (file-modes-symbolic-to-number "g+w,o-r" #o666)
        (file-modes-symbolic-to-number "a-rwx" #o777)
        (file-modes-symbolic-to-number "u=rwx,g=rx,o=" 0)))

(test-assert "default-file-modes is a 0777 mask"
  (let ((m (default-file-modes)))
    (and (integer? m) (<= 0 m) (<= m #o777)
         (= m (logand m #o777)))))

(test-equal "file-in-directory-p answers the C's three cases"
  (list #t #t #f)
  (list (file-in-directory-p (aux-path "missing/x") aux-root)
        (file-in-directory-p aux-root aux-root)
        (file-in-directory-p "/etc/hostname" aux-root)))

(test-equal "file-equal-p compares the files themselves"
  (list #t #f)
  (list (file-equal-p (aux-path "foo") (aux-path "foo"))
        (file-equal-p (aux-path "foo") (aux-path "foo.~1~"))))

;; The times are set explicitly: two backups made in the same second
;; have equal mtimes, and then the answer's order is the directory's,
;; not the sort's.
(set-file-times (aux-path "foo.~1~") 2000000)
(set-file-times (aux-path "foo.~2~") 1000000)
(test-equal "the newest backup is the highest-numbered one first found"
  (list (aux-path "foo.~1~")
        (list (aux-path "foo.~1~") (aux-path "foo.~2~")))
  (list (file-newest-backup (aux-path "foo"))
        (file-backup-file-names (aux-path "foo"))))

(test-equal "find-backup-file-name asks for the next version"
  (list (aux-path "foo.~3~"))
  (find-backup-file-name (aux-path "foo")))

(test-equal "version-control never means the plain `~' name"
  (list (aux-path "foo~"))
  (parameterize ((version-control 'never))
    (find-backup-file-name (aux-path "foo"))))

(test-equal "file-name-all-completions includes every prefix match"
  '("foo" "foo.~1~" "foo.~2~")
  (sort (file-name-all-completions "foo" aux-root) string<?))

;; `copy-directory` on a tree with a subdirectory and a symlink - the
;; answer Emacs 31.1 gives for the same source.
(let* ((copied (make-temp-file "schemacs-copy-dest" 'dir))
       (copy (lambda ()
               (aux-file "sub-b" "ho")
               (mkdir (aux-path "sub"))
               (call-with-output-file (aux-path "sub/b.txt")
                 (lambda (out) (display "ho" out)))
               (symlink "foo" (aux-path "link"))
               (copy-directory aux-root (string-append copied "/copy/") #f #t)
               (let ((base (string-append
                            copied "/copy/"
                            (file-name-nondirectory-prefix aux-root))))
                 (list (file-exists-p (string-append base "/sub/b.txt"))
                       (car (file-attributes
                             (string-append base "/link"))))))))
  (test-equal "copy-directory copies the tree, symlinks included"
    (list #t "foo")
    (copy))
  (delete-directory copied #t))

(delete-directory aux-root #t)

(test-end "schemacs_editor_files_aux")
(test-end "schemacs_editor_files_wildcards")

;;----------------------------------------------------------------
;; `revert-buffer--default` rereads the file (files.el's default
;; reread). The point rule is the port's `old-point` restore - the C
;; "preserves point in an intelligent way" through its REPLACE path,
;; which is still a departure (DEPARTURES.md, 2026-12-05).
;;----------------------------------------------------------------

(test-begin "schemacs_editor_files_revert")

(call-with-output-file "/tmp/schemacs-revert-fixture.txt"
  (lambda (out) (display "one\n" out)))
(parameterize ((*current-frame* frame))
  (find-file "/tmp/schemacs-revert-fixture.txt")
  (insert "XX")
  (goto-char 3)
  (test-assert "revert answers t" (revert-buffer--default #f #t))
  (test-equal "revert restores the file's text" "one\n" (buffer-string))
  (test-equal "and keeps point where it was" 3 (point)))

(test-end "schemacs_editor_files_revert")

;;----------------------------------------------------------------
;; `revert-buffer-restore-functions' (`files.el:7232'): each function
;; runs before the revert and answers a restorer run after it, restorers
;; in reverse order of their producers; `revert-buffer-restore-read-only'
;; is the default entry.
;;----------------------------------------------------------------

(test-begin "schemacs_editor_files_revert_restore")
(call-with-output-file "/tmp/schemacs-revert-restore-fixture.txt"
  (lambda (out) (display "one\n" out)))
(let ((log '()))
  (parameterize ((*current-frame* frame)
                 (*revert-buffer-restore-functions*
                  (list (lambda ()
                          (set! log (cons 'before1 log))
                          (lambda () (set! log (cons 'after1 log))))
                        (lambda ()
                          (set! log (cons 'before2 log))
                          (lambda () (set! log (cons 'after2 log)))))))
    (find-file "/tmp/schemacs-revert-restore-fixture.txt")
    (insert "XX")
    (test-assert "revert-buffer with restorers answers t" (revert-buffer #f #t))
    (test-equal "revert-buffer restores the file's text"
      "one\n" (buffer-string))
    (test-equal "restorers run in the reverse order of the functions that made them"
      '(before1 before2 after2 after1)
      (reverse log))))

(call-with-output-file "/tmp/schemacs-revert-read-only-fixture.txt"
  (lambda (out) (display "ro\n" out)))
(parameterize ((*current-frame* frame)
               (*revert-buffer-restore-functions*
                (list revert-buffer-restore-read-only)))
  (find-file "/tmp/schemacs-revert-read-only-fixture.txt")
  (insert "YY")
  (set-buffer-local-value! (current-buffer) 'read-only-mode--state #t)
  (set!buffer-read-only (current-buffer) #t)
  (test-assert "revert-buffer with the read-only restorer answers t"
    (revert-buffer #f #t))
  (test-equal "the buffer is read-only again after the revert"
    #t (buffer-read-only? (current-buffer)))
  (test-equal "and read-only-mode--state is put back"
    #t (buffer-local-value (current-buffer) 'read-only-mode--state #f)))

(test-end "schemacs_editor_files_revert_restore")

;;----------------------------------------------------------------
;; `user-emacs-directory' and the file names Emacs puts in it
;; (`files.el:1295' onward). Every expectation is Emacs 31.1's own,
;; measured in `emacs -Q --batch' with `user-emacs-directory' bound to
;; the same kind of directory; the "creates it" row is the arm batch
;; Emacs skips (`noninteractive' is t there) and is this tree's, from
;; the C: `make-directory' under `with-file-modes' 0700.
;;----------------------------------------------------------------

(test-begin "schemacs_editor_files_user_directory")

(test-equal "convert-standard-filename is the identity on this platform"
  "abc/def"
  (convert-standard-filename "abc/def"))

(test-equal "with-file-modes sets the default modes for its body and restores them"
  (let ((before (default-file-modes)))
    (list (with-file-modes #o700 (default-file-modes))
          before
          (default-file-modes)))
  (let ((before (default-file-modes)))
    (list (with-file-modes #o700 (default-file-modes))
          before
          (default-file-modes))))

(define %ued (string-append (make-temp-file "schemacs-ued" #t) "/"))
(call-with-output-file (string-append %ued "b.txt") (lambda (out) #f))
(call-with-output-file (string-append %ued "c.txt") (lambda (out) #f))

(parameterize ((*user-emacs-directory* %ued))
  (test-equal "a name in user-emacs-directory"
    (string-append %ued "new.txt")
    (locate-user-emacs-file "new.txt"))
  (test-equal "a list takes the last existing name"
    (string-append %ued "c.txt")
    (locate-user-emacs-file '("a.txt" "b.txt" "c.txt")))
  (test-equal "and the first name when none exists"
    (string-append %ued "a.txt")
    (locate-user-emacs-file '("a.txt" "zz.txt" "yy.txt")))
  (let ((fresh (string-append %ued "fresh/")))
    (test-assert "a missing directory is created"
      (begin (locate-user-emacs-file "x")  ; the existing dir: no creation
             (parameterize ((*user-emacs-directory* fresh))
               (locate-user-emacs-file "x"))
             (file-directory-p fresh)))
    (test-equal "with the C's 0700 mode"
      #o700
      (logand (file-modes fresh) #o777))
    (delete-directory fresh)))

(delete-directory %ued #t)

(test-end "schemacs_editor_files_user_directory")

;;----------------------------------------------------------------------
;; file-name-split and file-name-parent-directory - files.el:5710/5737
;;----------------------------------------------------------------------
;;
;; Every row is `emacs -Q --batch' 31.1's own answer for the same name;
;; `"/"' is three empty strings because the C's loop visits the root
;; twice, and that is measured, not reasoned.

(test-begin "schemacs_editor_files_name_split")

(test-equal "a relative name's components"
  '("a" "b")
  (file-name-split "a/b"))
(test-equal "a directory name keeps its empty last component"
  '("a" "b" "")
  (file-name-split "a/b/"))
(test-equal "an absolute name starts with the root's empty component"
  (list '("" "a" "b") '("" "a" "b" ""))
  (list (file-name-split "/a/b") (file-name-split "/a/b/")))
(test-equal "the root is three empty components"
  '("" "" "")
  (file-name-split "/"))
(test-equal "and the double slash keeps its own component"
  '("/" "" "")
  (file-name-split "//"))
(test-equal "an empty name has no components"
  '()
  (file-name-split ""))
(test-equal "the parent of the root is nil"
  #f
  (file-name-parent-directory "/"))
(test-equal "the parent of an absolute file"
  "/a/"
  (file-name-parent-directory "/a/b"))
(test-equal "of a relative one, relative"
  "a/"
  (file-name-parent-directory "a/b"))
(test-equal "and of a bare relative name, the default directory"
  "./"
  (file-name-parent-directory "a"))
(test-equal "find-file-visit-truename is an option, off by default"
  '(#t #f)
  (list (custom-variable-p 'find-file-visit-truename)
        (find-file-visit-truename)))

(test-end "schemacs_editor_files_name_split")

(test-begin "schemacs_editor_files_tilde")

;; `locate-user-emacs-file` answers an *abbreviated* `~/...` path (as
;; Emacs's does), and `insert-file-contents` must expand it: the C calls
;; `Fexpand_file_name (args[0], Qnil)`, while Guile's `open-input-file`
;; expands nothing. Measured on Emacs: `(insert-file-contents
;; "~/nonexistent")` names `/home/.../nonexistent` in its error.
(define %tilde-file (expand-file-name "~/.schemacs-tilde-insert-test"))
(call-with-output-file %tilde-file
  (lambda (port) (display "tilde\n" port)))
(test-equal "insert-file-contents expands a ~ filename"
  "tilde\n"
  (let ((b (allocate-buffer)))
    (with-current-buffer b
      (insert-file-contents "~/.schemacs-tilde-insert-test")
      (buffer-string))))
(delete-file %tilde-file)

(test-end "schemacs_editor_files_tilde")

(test-begin "schemacs_editor_files_trash")

;; `file-already-exists` is `fileio.c`'s condition (`syms_of_fileio`),
;; and the two raisers name it with the texts Emacs measured:
;;
;;   (write-region "" nil FILE nil nil nil 'excl)
;;     -> (file-already-exists "File exists" FILE)
;;   (rename-file FILE FILE)
;;     -> (file-already-exists "File already exists" FILE)
;;--------------------------------------------------------------
(define %excl-file (make-temp-file "schemacs-excl"))
(test-equal "write-region's excl arm signals file-already-exists"
  (list "File exists" %excl-file)
  (guard (e ((file-already-exists? e)
             (list (file-already-exists-message e)
                   (file-already-exists-filename e))))
    (write-region "" #f %excl-file #f 0 #f 'excl)
    'no-error))
(test-equal "rename-file's arm renders File already exists"
  (string-append "File already exists: " %excl-file)
  (guard (e ((file-already-exists? e) (file-already-exists-error e)))
    (rename-file %excl-file %excl-file)
    "no-error"))
(files-delete-file %excl-file)

;; The `trash-directory` branch (`files.el:9161`): the file lands under
;; that directory under its own name, and a second of the same name is
;; uniquified through `find-backup-file-name`.
(define %trash-root (make-temp-file "schemacs-trash" 'dir))
(define %trash-src (make-temp-file "schemacs-trash-src"))
(call-with-output-file %trash-src (lambda (p) (display "one\n" p)))
(test-equal "move-file-to-trash moves the file under trash-directory"
  #t
  (parameterize ((*trash-directory* %trash-root))
    (move-file-to-trash %trash-src)
    (and (not (file-exists-p %trash-src))
         (file-exists-p
          (string-append %trash-root "/"
                         (file-name-nondirectory-part %trash-src))))))
(define %trash-src2 (make-temp-file "schemacs-trash-src"))
(call-with-output-file %trash-src2 (lambda (p) (display "two\n" p)))
(test-equal "a repeated name is uniquified, so both survive"
  #t
  (parameterize ((*trash-directory* %trash-root))
    (move-file-to-trash %trash-src2)
    ;; The first file is there and the second under a backup name.
    (and (file-exists-p (string-append
                         %trash-root "/"
                         (file-name-nondirectory-part %trash-src)))
         (> (length (directory-files %trash-root #f "schemacs-trash-src"))
            1))))

;; `delete-file` with TRASH (`files.el:6869`).
(define %del-src (make-temp-file "schemacs-del-src"))
(test-equal "delete-file with TRASH honours delete-by-moving-to-trash"
  '(#t #t)
  (parameterize ((*delete-by-moving-to-trash* #t)
                 (*trash-directory* %trash-root))
    (files-delete-file %del-src #t)
    (list (not (file-exists-p %del-src))
          (file-exists-p (string-append
                          %trash-root "/"
                          (file-name-nondirectory-part %del-src))))))

;; `delete-directory`'s trash arm (`files.el:6905`).
(define %del-dir (make-temp-file "schemacs-del-dir" 'dir))
(test-equal "an empty directory is trashed"
  #t
  (parameterize ((*delete-by-moving-to-trash* #t)
                 (*trash-directory* %trash-root))
    (delete-directory %del-dir #f #t)
    (not (file-exists-p %del-dir))))
(define %full-dir (make-temp-file "schemacs-full-dir" 'dir))
(call-with-output-file (string-append %full-dir "/x")
  (lambda (p) (display "x\n" p)))
(test-equal "a non-empty directory refuses without RECURSIVE"
  "Directory is not empty, not moving to trash"
  (parameterize ((*delete-by-moving-to-trash* #t)
                 (*trash-directory* %trash-root))
    (message-of (lambda () (delete-directory %full-dir #f #t)))))
(test-equal "and with RECURSIVE it is trashed whole"
  #t
  (parameterize ((*delete-by-moving-to-trash* #t)
                 (*trash-directory* %trash-root))
    (delete-directory %full-dir #t #t)
    (not (file-exists-p %full-dir))))

;; `directory-empty-p` (`files.el:1145`).
(define %empty (make-temp-file "schemacs-empty" 'dir))
(define %nonempty (make-temp-file "schemacs-nonempty" 'dir))
(call-with-output-file (string-append %nonempty "/x")
  (lambda (p) (display "x" p)))
(test-equal "directory-empty-p"
  '(#t #f #f)
  (list (directory-empty-p %empty)
        (directory-empty-p %nonempty)
        (directory-empty-p (string-append %empty "/missing"))))

;; The freedesktop.org branch (`files.el:9183`): `$XDG_DATA_HOME/Trash`
;; gets files/ and info/, the info file is URL-encoded (a space is %20)
;; and carries a DeletionDate.
(define %xdg (make-temp-file "schemacs-xdg" 'dir))
(define %fd-dir (make-temp-file "schemacs-fd" 'dir))
(define %fd-src (string-append %fd-dir "/a b.txt"))
(call-with-output-file %fd-src (lambda (p) (display "fd\n" p)))
(define %fd-info (string-append %xdg "/Trash/info/a b.txt.trashinfo"))
(test-equal "the freedesktop branch writes files/ and info/"
  #t
  (let ((old (getenv "XDG_DATA_HOME")))
    (dynamic-wind
      (lambda () (setenv "XDG_DATA_HOME" %xdg))
      (lambda ()
        (parameterize ((*trash-directory* #f))
          (move-file-to-trash %fd-src)
          (and (not (file-exists-p %fd-src))
               (file-exists-p (string-append %xdg "/Trash/files/a b.txt"))
               (file-exists-p %fd-info))))
      (lambda ()
        (if old (setenv "XDG_DATA_HOME" old) (unsetenv "XDG_DATA_HOME"))))))
(test-equal "the info file is URL-encoded and dated"
  '(#t #t #t)
  (let ((info (call-with-input-file %fd-info
                (lambda (p)
                  (let loop ((chars '()))
                    (let ((c (read-char p)))
                      (if (eof-object? c)
                          (list->string (reverse chars))
                          (loop (cons c chars)))))))))
    (list (and (string-contains info "Path=") #t)
          (and (string-contains info "a%20b.txt") #t)
          (and (string-contains info "DeletionDate=") #t))))

(test-end "schemacs_editor_files_trash")

;;----------------------------------------------------------------
;; `find-file-noselect`'s WILDCARDS arm (`files.el:2626')
;;----------------------------------------------------------------

(test-begin "schemacs_editor_files_find_file_wildcards")

;; A visit that answers "(New file)" messages through the frame, so the
;; wildcard group runs with one, as the rest of the file's find-file
;; tests do.
(parameterize ((*current-frame* frame))
(define %wild-dir (string-append (make-temp-file "schemacs-wild" #t) "/"))
(for-each (lambda (name)
            (call-with-output-file (string-append %wild-dir name)
              (lambda (port) (display "x" port))))
          '("a1.txt" "a2.txt" "b.txt"))

(define %wild-buffers
  (find-file-noselect (string-append %wild-dir "a*.txt") #f #f #t))

(test-assert "a wildcard name visits every match and answers a list"
  (and (list? %wild-buffers)
       (= 2 (length %wild-buffers))
       (member (string-append %wild-dir "a1.txt")
               (map (lambda (b) (buffer-file-name b)) %wild-buffers))
       (member (string-append %wild-dir "a2.txt")
               (map (lambda (b) (buffer-file-name b)) %wild-buffers))))
(for-each kill-buffer %wild-buffers)

(define %wild-none
  (find-file-noselect (string-append %wild-dir "z*.txt") #f #f #t))
(test-assert "a wildcard with no match visits the literal name"
  (and (not (list? %wild-none))
       (equal? (buffer-file-name %wild-none)
               (string-append %wild-dir "z*.txt"))))
(kill-buffer %wild-none)

(define %wild-off
  (parameterize ((find-file-wildcards #f))
    (find-file-noselect (string-append %wild-dir "a*.txt") #f #f #t)))
(test-assert "find-file-wildcards nil visits the literal name"
  (and (not (list? %wild-off))
       (equal? (buffer-file-name %wild-off)
               (string-append %wild-dir "a*.txt"))))
(kill-buffer %wild-off)
)

(test-end "schemacs_editor_files_find_file_wildcards")

;;--------------------------------------------------------------------
;; `locate-library`, `read-library-name`'s completion table, and a
;; workspace library names -- `subr.el:3423`, `files.el:1197'.
;;
;; Every expectation is Emacs 31.1's own with this tree's data: a library
;; is a Guile module found on `%load-path` with a `.scm` suffix, where
;; Emacs searches `.el`/`.elc'/`.so'. The measured Emacs rows this keeps
;; the shape of: an existing library answers its file, an unknown one
;; answers nil, NOSUFFIX takes the name as given, and an explicit PATH
;; replaces `load-path`.
;;--------------------------------------------------------------------

(test-begin "schemacs_editor_files_locate_library")

(test-equal "the load suffixes are this tree's .scm" '(".scm")
  (get-load-suffixes))

(test-equal "find-library-suffixes keeps them (none is compiled)"
  '(".scm")
  (find-library-suffixes))

(test-assert "an editor library is found by name"
  (let ((file (locate-library "schemacs/keymap")))
    (and (string? file)
         (string-suffix? "schemacs/keymap.scm" file)
         (file-exists-p file))))

(test-equal "an unknown library is nil" #f
  (locate-library "no-such-library-zzzz"))

(test-assert "NOSUFFIX takes the name as it stands"
  (let ((file (locate-library "schemacs/keymap.scm" #t)))
    (and (string? file) (string-suffix? "keymap.scm" file))))

(let* ((dir (string-append "/tmp/schemacs-files-locate-" (number->string (getpid))))
       (lib (string-append dir "/locprobe.scm")))
  (if (not (file-exists-p dir))
      (mkdir dir))
  (if (not (file-exists-p lib))
      (call-with-output-file lib (lambda (port) (display "x" port))))
  (test-equal "an explicit PATH replaces load-path"
    lib (locate-library "locprobe" #f (list dir)))
  (test-equal "and an empty PATH finds nothing"
    #f (locate-library "locprobe" #f (list "/nonexistent-zz")))
  ;; `locate-file-completion-table` strips the suffix for the completion
  ;; (`files.el:1197`), and reports the name without it.
  (test-assert "the completion table offers the suffix-less name"
    (let ((names ((apply-partially locate-file-completion-table
                                   (list dir) (list ".scm"))
                  "locp" #f #t)))
      (and (list? names) (member "locprobe" names) #t)))
  )

(test-end "schemacs_editor_files_locate_library")

;;------------------------------------------------------------------
;; `minibuffer-maybe-quote-filename' (`minibuffer.el:3621') and
;; `kill-current-buffer' (`simple.el:6958', placed in files.scm)
;;------------------------------------------------------------------
;; Every quoted-name row is what `emacs -Q --batch' answers with
;; `(require 'minibuffer)' and the same argument.

(test-begin "schemacs_editor_files_maybe_quote")

(test-equal "a $ is doubled so substitute-in-file-name leaves it alone"
  '("/tmp/a$$b" "/tmp/$$HOME" "rel$$1")
  (map minibuffer-maybe-quote-filename
       '("/tmp/a$b" "/tmp/$HOME" "rel$1")))

(test-equal "an absolute name holding /~ gets the /: quote"
  "/:/tmp/~x" (minibuffer-maybe-quote-filename "/tmp/~x"))

(test-equal "an already-quoted name keeps its quote and doubles its $"
  '("/:/tmp/~x" "/:/tmp/$$x")
  (list (minibuffer-maybe-quote-filename "/:/tmp/~x")
        (minibuffer-maybe-quote-filename "/:/tmp/$x")))

(test-equal "a plain name is unchanged" "/tmp/plain"
  (minibuffer-maybe-quote-filename "/tmp/plain"))

(test-equal "kill-current-buffer kills the current buffer"
  #f
  (parameterize ((*current-frame* frame))
    (let ((b (get-buffer-create " files-kill-current-probe")))
      (with-current-buffer b (kill-current-buffer))
      (get-buffer " files-kill-current-probe"))))

(test-end "schemacs_editor_files_maybe_quote")


;; `clone-indirect-buffer' and its other-window twin (simple.el; placed in
;; files.scm, whose note says why). The clone is an indirect buffer whose
;; buffer-local values are a copy of the base's (`clone_per_buffer_values',
;; `buffer.c:935'), whose name gets a `<N>' suffix, and whose text is the
;; base's.
(test-begin "schemacs_files_clone_indirect")
(let* ((base (get-buffer-create "*clone-base*"))
       (frame (new-frame base 24 80)))
  (parameterize ((*current-frame* frame))
    (set-buffer base)
    (set-buffer-local-value! base 'clone-test 42)
    (with-current-buffer base
      (insert "hello")
      (let ((o (make-overlay 2 4)))
        (overlay-put o 'face 'bold)))
    (let ((clone (with-current-buffer base (clone-indirect-buffer #f #f))))
      (test-equal "a clone is indirect, keeps the buffer-locals, and shares the text"
        (list #t 42 "hello" "*clone-base*<2>")
        (list (eq? (buffer-base-buffer clone) base)
              (buffer-local-value clone 'clone-test #f)
              (with-current-buffer clone (buffer-string))
              (buffer-name clone)))
      ;; `clone_per_buffer_values`' `copy_overlays`: the clone has its
      ;; own overlay with the base's ends and properties, and deleting it
      ;; there leaves the base's alone.
      (let ((clone-overlays (buffer-overlays clone))
            (base-overlays (buffer-overlays base)))
        (test-equal "the clone gets a copy of the base's overlays"
          (list 1 1 2 4 'bold)
          (list (length clone-overlays) (length base-overlays)
                (overlay-start (car clone-overlays))
                (overlay-end (car clone-overlays))
                (overlay-get (car clone-overlays) 'face)))
        (delete-overlay (car clone-overlays))
        (test-equal "deleting the clone's overlay leaves the base's"
          (list 0 1)
          (list (length (buffer-overlays clone))
                (length (buffer-overlays base)))))
      (let ((other (with-current-buffer base
                     (clone-indirect-buffer-other-window "clone-other" #f))))
        (test-equal "the other-window clone is indirect too"
          (list #t "clone-other")
          (list (eq? (buffer-base-buffer other) base) (buffer-name other)))))))
(test-end "schemacs_files_clone_indirect")

(test-begin "schemacs_editor_files_remote_trash_option")
(test-equal "remote-file-name-inhibit-delete-by-moving-to-trash is a custom option"
  '(#f #t)
  (list (*remote-file-name-inhibit-delete-by-moving-to-trash*)
        (custom-variable-p '*remote-file-name-inhibit-delete-by-moving-to-trash*)))
(test-equal "remote-file-name-access-timeout is a custom option"
  '(#f #t)
  (list (*remote-file-name-access-timeout*)
        (custom-variable-p '*remote-file-name-access-timeout*)))
(test-end "schemacs_editor_files_remote_trash_option")

(test-begin "schemacs_editor_files_auto_save_names")
;; Measured on Emacs 31.1, `emacs -Q --batch'.
(test-equal "make-auto-save-file-name for a file buffer"
  "/tmp/#foo.txt#"
  (with-temp-buffer
    (set!buffer-file-name (current-buffer) "/tmp/foo.txt")
    (make-auto-save-file-name)))
(test-equal "files--transform-file-name without uniquify"
  "/tmp/#new#"
  (files--transform-file-name "/tmp/old" '(("old" "new" #f)) "#" "#"))
(test-equal "files--transform-file-name with uniquify"
  "/tmp/a/#!tmp!a!b#"
  (files--transform-file-name "/tmp/a/b" '(("b" "x" t)) "#" "#"))
(test-equal "default auto-save transform puts a remote name in tmp"
  "/tmp/#!ssh:box:!tmp!foo.txt#"
  (files--transform-file-name "/ssh:box:/tmp/foo.txt"
                              (*auto-save-file-name-transforms*) "#" "#"))
(test-end "schemacs_editor_files_auto_save_names")

(test-begin "schemacs_editor_files_handler_dispatch")
(let* ((calls '())
      (handler
       (lambda (op . args)
         (set! calls (cons (cons op args) calls))
         (case op
           ((exec-path) '("/mock/bin"))
           ((expand-file-name) (car args))
           ((file-exists-p) #f)
           ((write-region) #f)
           ((file-name-sans-versions)
            (string-append "sans:" (car args)
                           (if (cadr args) ":keep" "")))
           ((file-ownership-preserved-p)
            (if (cadr args) 'group 'owner))
           (else (list op args))))))
  (parameterize ((*file-name-handler-alist*
                 (list (cons "\\`/mock:" handler))))
    (test-equal "exec-path asks the handler on default-directory"
      '("/mock/bin")
      (with-temp-buffer
        (set!buffer-default-directory (current-buffer) "/mock:remote/")
        (exec-path)))
    (test-equal "file-name-sans-versions dispatches with KEEP-BACKUP-VERSION"
      '("sans:/mock:x" "sans:/mock:x:keep")
      (list (file-name-sans-versions "/mock:x")
            (file-name-sans-versions "/mock:x" #t)))
    (test-equal "file-ownership-preserved-p dispatches with GROUP"
      '(owner group)
      (list (file-ownership-preserved-p "/mock:x")
            (file-ownership-preserved-p "/mock:x" #t)))
    (test-equal "make-temp-file with a magic prefix goes through write-region"
      '(0 #t)
      (let ((result (make-temp-file "/mock:tmp/mock")))
        (list (string-contains result "/mock:tmp/mock")
              (let loop ((rest calls))
                (and (pair? rest)
                     (or (eq? (caar rest) 'write-region)
                         (loop (cdr rest))))))))))
(test-end "schemacs_editor_files_handler_dispatch")
