(define-library (schemacs xdg)
  ;; GNU Emacs's `lisp/xdg.el', in file order.
  ;;
  ;; Named departures:
  ;;   * `(cl-loop ...)' uses the `cl-loop' subset of `(schemacs core cl-macs)'.
  ;;   * `(hash-table-contains-p subtype table)' is `subr.el''s function, in
  ;;     `(schemacs subr)'.
  ;;   * Characters from `following-char' / `char-after' are character objects
  ;;     here where Emacs's are integer codes; the comparisons use `char=?'.
  ;;   * `xdg-mime-collect-associations`'s `(cl-pushnew STR (pcase-exhaustive
  ;;     SEC ...))` is a `case` over SEC dispatching to `cl-pushnew` on each of
  ;;     the four variables: `gv-get` has no macroexpansion arm, so it cannot
  ;;     turn a `pcase-exhaustive` place into its target variable.  The
  ;;     `pcase-exhaustive: no clause matching` error is raised on any other
  ;;     character, as the C's macro does.

  (import (scheme base)
          (scheme char)
          (only (guile) while)
          (only (schemacs core syntax-macros) dolist)
          (only (schemacs subr)
                string-replace split-string string-split string-trim-left
                hash-table-contains-p with-temp-buffer delete-dups delq)
          (only (schemacs fns)
                md5 delete make-hash-table gethash puthash)
          (only (schemacs symbol-props) get put)
          (only (schemacs env) getenv)
          (only (schemacs fileio)
                expand-file-name file-name-absolute-p
                file-readable-p file-directory-p)
          (only (schemacs files)
                parse-colon-path locate-file
                insert-file-contents insert-file-contents-literally)
          (only (schemacs diredc)
                file-attributes file-attribute-modification-time)
          (only (schemacs buffer) current-buffer)
          (only (schemacs editfns)
                point point-min goto-char following-char char-after
                forward-line eobp eolp insert
                buffer-substring line-end-position format)
          (only (schemacs syntax) skip-chars-forward)
          (only (schemacs search)
                looking-at re-search-forward string-match string-match-p
                match-string regexp-quote)
          (only (schemacs timefns) current-time float-time time-less-p)
          (only (schemacs custom) defgroup)
          (only (schemacs core cl-lib) cl-pushnew)
          (only (schemacs core cl-macs) cl-loop))

  (export xdg-config-home xdg-cache-home xdg-data-home xdg-state-home
          xdg-runtime-dir xdg-config-dirs xdg-data-dirs
          xdg-thumb-uri xdg-thumb-name xdg-thumb-mtime
          xdg-line-regexp xdg-user-dirs
          xdg-user-dir
          xdg-desktop-group-regexp xdg-desktop-entry-regexp
          xdg-desktop-read-file xdg-desktop-strings xdg-current-desktop
          xdg-mime-table xdg-mime-apps-files
          xdg-mime-collect-associations xdg-mime-apps
          xdg-session-type)

  (begin

    ;; XDG Base Directory Specification.

    (define (xdg--dir-home environ default-path)
      ;; GNU Emacs's `xdg--dir-home' (`xdg.el:45').
      (let ((env (getenv environ)))
        (if (or (not env) (not (file-name-absolute-p env)))
            (expand-file-name default-path)
            env)))

    (define (xdg-config-home)
      "Return the base directory for user specific configuration files."
      ;; `xdg.el:51'.
      (xdg--dir-home "XDG_CONFIG_HOME" "~/.config"))

    (define (xdg-cache-home)
      "Return the base directory for user specific cache files."
      ;; `xdg.el:63'.
      (xdg--dir-home "XDG_CACHE_HOME" "~/.cache"))

    (define (xdg-data-home)
      "Return the base directory for user specific data files."
      ;; `xdg.el:75'.
      (xdg--dir-home "XDG_DATA_HOME" "~/.local/share"))

    (define (xdg-state-home)
      "Return the base directory for user-specific state data."
      ;; `xdg.el:87'.
      (xdg--dir-home "XDG_STATE_HOME" "~/.local/state"))

    (define (xdg-runtime-dir)
      "Return the value of $XDG_RUNTIME_DIR."
      ;; `xdg.el:104'.
      (getenv "XDG_RUNTIME_DIR"))

    (define (xdg-config-dirs)
      "Return the config directory search path as a list."
      ;; `xdg.el:116'.
      (let ((env (getenv "XDG_CONFIG_DIRS")))
        (if (or (not env) (string=? env ""))
            '("/etc/xdg")
            (parse-colon-path env))))

    (define (xdg-data-dirs)
      "Return the data directory search path as a list."
      ;; `xdg.el:134'.
      (let ((env (getenv "XDG_DATA_DIRS")))
        (if (or (not env) (string=? env ""))
            '("/usr/local/share/" "/usr/share/")
            (parse-colon-path env))))

    ;; Thumbnail Managing Standard.

    (define (xdg-thumb-uri filename)
      "Return the canonical URI for FILENAME."
      ;; `xdg.el:156'.
      (string-append "file://" (expand-file-name filename)))

    (define (xdg-thumb-name filename)
      "Return the appropriate thumbnail filename for FILENAME."
      ;; `xdg.el:162'.
      (string-append (md5 (xdg-thumb-uri filename)) ".png"))

    (define (xdg-thumb-mtime filename)
      "Return modification time of FILENAME as an Emacs timestamp."
      ;; `xdg.el:166'.
      (file-attribute-modification-time (file-attributes filename)))

    ;; XDG User Directories.

    (define xdg-line-regexp
      "XDG_\\(DESKTOP\\|DOWNLOAD\\|TEMPLATES\\|PUBLICSHARE\\|DOCUMENTS\\|MUSIC\\|PICTURES\\|VIDEOS\\)_DIR=\"\\(\\(?:/\\|\\$HOME/\\)[^\"]*\\)\""
      ;; ^ `xdg.el:174''s `rx' expression.
      )

    (define xdg-user-dirs #f)
    ;; ^ `xdg.el:183': "Alist of directory keys and values."

    (define (xdg--substitute-home-env str)
      ;; `xdg.el:186'.
      (if (file-name-absolute-p str)
          str
          (let ((m (string-match "^\\$HOME/" str)))
            (and m
                 (string-append "~/" (substring str 6))))))

    (define (xdg--user-dirs-parse-line)
      "Return pair of user-dirs key to directory value in LINE, otherwise nil."
      ;; `xdg.el:192'.
      (skip-chars-forward " \t")
      (when (and (not (char=? (following-char) #\#))
                 (looking-at xdg-line-regexp))
        (let ((k (match-string 1))
              (v (match-string 2)))
          (when (and k v) (cons k (xdg--substitute-home-env v))))))

    (define (xdg--user-dirs-parse-file filename)
      "Return alist of `xdg-user-dirs' from FILENAME."
      ;; `xdg.el:202'.
      (let ((elt #f) (res '()))
        (when (file-readable-p filename)
          (with-temp-buffer
            (insert-file-contents filename)
            (goto-char (point-min))
            (while (not (eobp))
              (set! elt (xdg--user-dirs-parse-line))
              (when (pair? elt) (set! res (cons elt res)))
              (forward-line))))
        res))

    (define (xdg-user-dir name)
      "Return the directory referred to by NAME."
      ;; `xdg.el:215'.
      (when (not xdg-user-dirs)
        (set! xdg-user-dirs
              (xdg--user-dirs-parse-file
               (expand-file-name "user-dirs.dirs" (xdg-config-home)))))
      (let ((cell (assoc name xdg-user-dirs)))
        (let ((dir (and cell (cdr cell))))
          (when dir (expand-file-name dir)))))

    ;; Desktop Entry Specification.

    (define xdg-desktop-group-regexp
      "\\[\\([^]]+\\)\\]"
      ;; ^ `xdg.el:228''s `rx'.
      )

    (define xdg-desktop-entry-regexp
      "\\([A-Za-z0-9-]+\\)[[:blank:]]*=[[:blank:]]*\\(.*\\)"
      ;; ^ `xdg.el:234''s `rx'.
      )

    (define (xdg-desktop-read-group)
      "Return hash table of group of desktop entries in the current buffer."
      ;; `xdg.el:241'.
      (let ((res (make-hash-table)))
        (while (not (or (eobp) (looking-at xdg-desktop-group-regexp)))
          (skip-chars-forward " \t")
          (cond
           ((eolp) #f)
           ((char=? (following-char) #\#) #f)
           ((looking-at xdg-desktop-entry-regexp)
            (puthash (match-string 1) (match-string 2) res))
           ((looking-at
             "\\([A-Za-z0-9-]+\\)[[:blank:]]*\\[")
            #f)
           (else
            (error "Malformed line: ~a"
                   (buffer-substring (point) (line-end-position)))))
          (forward-line))
        res))

    (define (xdg-desktop-read-file filename . rest)
      "Return group contents of desktop file FILENAME as a hash table.
Optional argument GROUP defaults to the string \"Desktop Entry\"."
      ;; `xdg.el:258'.
      (let ((group (if (pair? rest) (car rest) #f)))
        (with-temp-buffer
          (insert-file-contents-literally filename)
          (goto-char (point-min))
          (while (and (skip-chars-forward " \t" (line-end-position))
                      (or (eolp) (char=? (following-char) #\#)))
            (forward-line))
          (unless (looking-at xdg-desktop-group-regexp)
            (error "Expected group name!  Instead saw: ~a"
                   (buffer-substring (point) (line-end-position))))
          (when group
            (while (and (re-search-forward xdg-desktop-group-regexp #f #t)
                        (not (equal? (match-string 1) group)))))
          (forward-line)
          (xdg-desktop-read-group))))

    (define (xdg-desktop-strings value)
      "Partition VALUE into elements delimited by unescaped semicolons."
      ;; `xdg.el:276'.
      (let ((res '())
            (value (string-trim-left value)))
        (dolist (x (split-string (string-replace "\\;" (string (integer->char 0)) value) ";"))
          (set! res (cons (string-replace (string (integer->char 0)) ";" x) res)))
        (when (not (string-match-p "[^ \t]" (car res))) (set! res (cdr res)))
        (reverse res)))

    (define (xdg-current-desktop)
      "Return a list of strings identifying the current desktop environment."
      ;; `xdg.el:285'.
      (let ((ret (getenv "XDG_CURRENT_DESKTOP")))
        (when ret (string-split ret ":"))))

    ;; MIME apps specification.

    (define xdg-mime-table #f)
    ;; ^ `xdg.el:301'.

    (define (xdg-mime-apps-files)
      "Return a list of files containing MIME/Desktop associations."
      ;; `xdg.el:307'.
      (let ((xdg-data-dirs (xdg-data-dirs))
            (desktop (getenv "XDG_CURRENT_DESKTOP"))
            (res '()))
        (when desktop
          (set! desktop (list (format "~a-mimeapps.list" desktop))))
        (dolist (name (cons "mimeapps.list" (or desktop '())))
          (set! res (cons (expand-file-name name (xdg-config-home)) res))
          (set! res (cons (expand-file-name
                           (format "applications/~a" name)
                           (xdg-data-home))
                          res))
          (dolist (dir (xdg-config-dirs))
            (set! res (cons (expand-file-name name dir) res)))
          (dolist (dir xdg-data-dirs)
            (set! res (cons (expand-file-name
                             (format "applications/~a" name) dir)
                            res))))
        (dolist (dir xdg-data-dirs)
          (set! res (cons (expand-file-name "applications/mimeinfo.cache" dir)
                          res)))
        (reverse res)))

    (define (xdg-mime-collect-associations mime files)
      "Return a list of desktop file names associated with MIME."
      ;; `xdg.el:328'.
      (let ((regexp (string-append (regexp-quote mime)
                                   "=\\([^[:cntrl:]]*\\)$"))
            (res '()) (sec #f) (defaults '()) (added '()) (removed '())
            (cached '()))
        (with-temp-buffer
          (for-each
           (lambda (f)
             (when (file-readable-p f)
               (insert-file-contents-literally f #f #f #f #t)
               (goto-char (point-min))
               (while (not (eobp))
                 (if (char=? (following-char) #\[)
                     (begin
                       (set! sec (char-after (+ (point) 1)))
                       (forward-line))
                     (if (not (looking-at regexp))
                         (forward-line)
                         (begin
                           (dolist (str (xdg-desktop-strings (match-string 1)))
                             (case sec
                               ((#\D) (cl-pushnew str defaults ':test equal?))
                               ((#\A) (cl-pushnew str added ':test equal?))
                               ((#\R) (cl-pushnew str removed ':test equal?))
                               ((#\M) (cl-pushnew str cached ':test equal?))
                               (else
                                (error "pcase-exhaustive: no clause matching ~a"
                                       sec))))
                           (while (and (= (forward-line) 0)
                                       (not (char=? (following-char) #\[))))))))
               (dolist (f cached)
                 (when (not (member f removed))
                   (cl-pushnew f res ':test equal?)))
               (dolist (f added)
                 (when (not (member f removed))
                   (set! res (cons f res))))
               (dolist (f removed)
                 (set! res (delete f res)))
               (dolist (f defaults)
                 (set! res (cons f res)))
               (set! defaults '())
               (set! added '())
               (set! removed '())
               (set! cached '())))
           (reverse files)))
        (delete-dups res)))

    (define (xdg-mime-apps mime)
      "Return list of desktop files associated with MIME, otherwise nil."
      ;; `xdg.el:369'.
      (let* ((parts (split-string mime "/"))
             (type (car parts))
             (subtype (cadr parts))
             (xdg-data-dirs (xdg-data-dirs))
             (caches (xdg-mime-apps-files))
             (mtim1 (get 'xdg-mime-table 'mtime))
             (mtim2 (cl-loop for f in caches
                             when (file-readable-p f)
                             maximize
                             (float-time
                              (file-attribute-modification-time
                               (file-attributes f))))))
        (when (or (not mtim1) (time-less-p mtim1 mtim2))
          (set! xdg-mime-table #f))
        (let* ((cell (assoc type (or xdg-mime-table '())))
               (table (if cell
                          (cdr cell)
                          (let ((p (cons type (make-hash-table))))
                            (set! xdg-mime-table
                                  (cons p (or xdg-mime-table '())))
                            p))))
          (if (hash-table-contains-p subtype table)
              (gethash subtype table)
              (let ((files '())
                    (dirs (map (lambda (dir)
                                 (expand-file-name "applications" dir))
                               (cons (xdg-data-home) xdg-data-dirs))))
                (dolist (f (reverse (xdg-mime-collect-associations mime caches)))
                  (set! files (cons (locate-file f dirs) files)))
                (when files
                  (put 'xdg-mime-table 'mtime (current-time)))
                (puthash subtype (delq #f files) table))))))

    ;; Unofficial extension from systemd.

    (define (xdg-session-type)
      "Return the value of $XDG_SESSION_TYPE."
      ;; `xdg.el:404'.
      (getenv "XDG_SESSION_TYPE"))

    ))
