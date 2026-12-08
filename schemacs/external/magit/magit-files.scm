(define-library (schemacs external magit magit-files)
  ;; GNU Magit's `lisp/magit-files.el' (Magit 4.7.2), ported in the
  ;; file's order: viewing blobs and file versions, the blob buffer
  ;; machinery and cache, and later the index/config/dispatch sections.
  ;;
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **What a reader has to know.**
  ;;
  ;;   * `defcustom' -> a starred parameter; plain `defvar`s that are
  ;;     only `setq`-ed stay plain (the blob cache).
  ;;   * `defvar-local' -> the accessor pair.
  ;;   * **This library installs the seams the rest of the tree has been
  ;;     signalling on**: `*magit-find-file-noselect-function*`
  ;;     (magit-diff), and as later sections land
  ;;     `*magit-read-file-from-rev-function*` and
  ;;     `*magit-blob-visit-function*` (magit-log).
  ;;
  ;; **Named gaps**: `bookmark.el` (three seams below); the C's four
  ;; `advice-add`s on `diff-hl', `eglot` and `lsp` (unported - pending
  ;; advice nothing installs).
  ;;
  ;; Ported so far: Find Blob and Blob Bookmarks (`:38-359').
  (export
   magit-find-blob-hook magit-buffer-blob-oid--init
   set!magit-buffer-blob-oid--init magit-buffer--volatile
   set!magit-buffer--volatile
   magit-find-file magit-find-file-other-window magit-find-file-other-frame
   magit-find-file-read-args magit-find-file-noselect
   magit--get-blob-buffer magit--blob-buffer-name magit--revert-blob-buffer
   magit--refresh-blob-buffer magit--blob-normal-mode
   magit-find-file--position magit-find-file--restore-position
   *magit--blob-cache-limit* *magit--blob-cache-timeout*
   *magit--blob-cache-interval* magit--blob-cache magit--blob-cache-timer
   magit--blob-cache-put magit--blob-cache-remove magit--blob-cache-start
   magit--blob-cache-prune magit--blob-cache-zap
   magit--inhibit-in-blob-buffers
   magit--make-blob-bookmark magit--handle-blob-bookmark
   *bookmark-make-record-default-function* *bookmark-prop-set-function*
   *bookmark-prop-get-function*)

  (import
    (scheme base)
    (only (guile) parameterize make-parameter)
    (rename (only (guile) format) (format %gformat))
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let)
            (cond-let--while-let* while-let*)
            (cond-let--while-let while-let) (cond-let--and> cond-let--and>))
    (only (schemacs custom) define-custom)
    (only (schemacs data) atom string-to-number number-to-string)
    (only (schemacs subr) ensure-list user-error delq run-hooks
          subst-char-in-string)
    (only (schemacs fns) mapcar mapconcat concat mapc nth
          line-number-at-pos sort substring-no-properties take length=
          nconc nreverse nthcdr length>)
    (only (schemacs core byte-run) define-obsolete-variable-alias)
    (only (schemacs core syntax-macros) dolist)
    (only (schemacs core seq) seq-filter)
    (only (schemacs core timer) run-with-timer cancel-timer)
    (only (schemacs timefns) current-time time-subtract time-less-p
          float-time)
    (only (schemacs core nadvice) advice-add advice-remove)
    (only (schemacs command) define-command call-interactively)
    (only (schemacs subr) run-hooks)

    (only (schemacs symbol-props) put)
    (only (schemacs buffer) current-buffer buffer-local-value
          set-buffer-local-value! with-current-buffer default-directory
          set!buffer-default-directory buffer-name buffer-live-p
          erase-buffer *inhibit-read-only* buffer-file-name
          set!buffer-file-name set!buffer-read-only
          set-buffer-modified-p rename-buffer get-buffer-create
          find-buffer-visiting)
    (only (schemacs editfns) insert point point-min goto-char forward-line
          save-excursion format)
    (only (schemacs window) pop-to-buffer-same-window
          switch-to-buffer-other-window switch-to-buffer-other-frame
          get-buffer-window)
    (only (schemacs files) find-file-noselect file-relative-name
          file-exists-p kill-buffer read-file-name expand-file-name
          file-in-directory-p revert-without-query
          *enable-local-variables* normal-mode)
    (only (schemacs fileio) file-name-directory)
    (only (schemacs simple) buffer-enable-undo)
    (only (schemacs indentc) current-column move-to-column)
    (only (schemacs core eieio) oref)
    (only (schemacs external magit magit-base) magit--separate
          magit--find-buffer)
    (only (schemacs external magit magit-mode)
          magit-buffer-blob-oid set!magit-buffer-blob-oid
          magit-buffer-revision set!magit-buffer-revision
          magit-buffer-revision-oid set!magit-buffer-revision-oid)
    (only (schemacs external magit magit-git)
          magit-toplevel magit--abbrev-if-oid magit-blob-p magit-rev-parse
          magit-blob-oid magit-commit-oid magit--file-index-stages
          magit--insert-blob-contents magit-file-relative-name
          magit-read-branch-or-commit magit-buffer-file-name)
    (only (schemacs external magit magit-diff)
          *magit-find-file-noselect-function* magit-diff-visit--offset))

  (begin

    (define (%magit-files-opt rest n)
      (let loop ((l rest) (i 0))
        (cond ((null? l) #f) ((= i n) (car l)) (else (loop (cdr l) (+ i 1))))))
    ;;----------------------------------------------------------------
    ;; Find Blob (`magit-files.el:38-335').
    ;;----------------------------------------------------------------

    (define-obsolete-variable-alias 'magit-find-file-hook
      'magit-find-blob-hook "Magit 4.6.0")
    (define-obsolete-variable-alias 'magit-find-index-hook
      'magit-find-blob-hook "Magit 4.6.0")

    ;; `(defvar magit-find-blob-hook (list #'magit-blob-mode))' - the
    ;; mode is defined in this library further down; installed then.
    (define magit-find-blob-hook (make-parameter '()))

    (define (magit-buffer-blob-oid--init)
      (buffer-local-value (current-buffer) 'magit-buffer-blob-oid--init #f))
    (define (set!magit-buffer-blob-oid--init value)
      (set-buffer-local-value! (current-buffer) 'magit-buffer-blob-oid--init
                               value))
    (define (magit-buffer--volatile)
      (buffer-local-value (current-buffer) 'magit-buffer--volatile #f))
    (define (set!magit-buffer--volatile value)
      (set-buffer-local-value! (current-buffer) 'magit-buffer--volatile value))
    (put 'magit-buffer--volatile 'permanent-local #t)

    (define-command (magit-find-file rev file)
      "View FILE from REV.
Switch to a buffer visiting blob REV:FILE, creating one if none
already exists.  If prior to calling this command the current
buffer and/or cursor position is about the same file, then go
to the line and column corresponding to that location."
      (interactive (magit-find-file-read-args "Find file"))
      (pop-to-buffer-same-window (magit-find-file-noselect rev file)))

    (define-command (magit-find-file-other-window rev file)
      "View FILE from REV, in another window.
See `magit-find-file' for more information."
      (interactive (magit-find-file-read-args "Find file in other window"))
      (switch-to-buffer-other-window (magit-find-file-noselect rev file)))

    (define-command (magit-find-file-other-frame rev file)
      "View FILE from REV, in another frame.
See `magit-find-file' for more information."
      (interactive (magit-find-file-read-args "Find file in other frame"))
      (switch-to-buffer-other-frame (magit-find-file-noselect rev file)))

    (define (magit-find-file-read-args prompt)
      (list (magit-read-branch-or-commit
             (concat prompt " from rev")
             (magit-rev-parse "--verify" "HEAD"))
            (let ((default-directory (magit-toplevel)))
              (read-file-name (concat prompt ": ")))))

    (define (magit-find-file-noselect rev file . rest-arg)
      "Read FILE from REV into a buffer and return the buffer.
REV is a revision or one of \"{worktree}\" or \"{index}\".
Non-interactively REV can also be a blob object."
      (let ((no-restore-position (%magit-files-opt rest-arg 0))
            (volatile (%magit-files-opt rest-arg 1)))
        (set! rev
              (cond ((not rev) "{worktree}")
                    ((and (equal? rev "{index}")
                          (length> (magit--file-index-stages file) 1))
                     "{worktree}")
                    (else rev)))
        (let* ((topdir (magit-toplevel))
               (file (expand-file-name file topdir))
               (buffer
                (cond
                 ((equal? rev "{worktree}")
                  (let ((revert-without-query
                         (if (let ((b (find-buffer-visiting file)))
                               (and b (buffer-local-value b 'auto-revert-mode #f)))
                             (cons "." (revert-without-query))
                             (revert-without-query))))
                    ;; This tree's `find-file-noselect` takes only the name; Emacs's
                    ;; optional NOWARN (which the C's call passes VOLATILE
                    ;; as) has no counterpart here (a named departure).
                    (find-file-noselect file)))
                 ((not topdir)
                  (error "%s is not inside a Git repository" file))
                 (else
                  (let* ((defdir (file-name-directory file))
                         (rev (magit--abbrev-if-oid rev)))
                    (unless (file-in-directory-p file topdir)
                      (error "%s is not inside Git repository %s" file topdir))
                    (with-current-buffer (magit--get-blob-buffer rev file volatile)
                      (if (magit-blob-p rev)
                          (set!magit-buffer-blob-oid--init (magit-rev-parse rev))
                          (set!magit-buffer-revision rev))
                      (set!buffer-file-name (current-buffer) file)
                      (set!buffer-default-directory
                       (current-buffer)
                       (if (file-exists-p defdir) defdir topdir))
                      (set-buffer-local-value! (current-buffer)
                                               'revert-buffer-function
                                               magit--revert-blob-buffer)
                      (set!buffer-read-only (current-buffer) #t)
                      (set-buffer-local-value! (current-buffer)
                                               'read-only-mode--state #t)
                      (magit--refresh-blob-buffer)
                      (current-buffer)))))))
          (when (and (not no-restore-position)
                     (equal? (magit-buffer-file-name) file))
            (let ((pos (magit-find-file--position)))
              (with-current-buffer buffer
                (apply magit-find-file--restore-position pos))))
          buffer)))

    (define (magit--get-blob-buffer obj file . rest-arg)
      ;; If OBJ is a commit, it is assumed to be abbreviated.
      ;; FILE is assumed to be relative to the top-level.
      (let ((volatile (%magit-files-opt rest-arg 0)))
        (let ((buf (if (magit-blob-p obj)
                       (magit--find-buffer 'magit-buffer-blob-oid
                                           (magit-rev-parse obj)
                                           'magit-buffer-file-name file)
                       (magit--find-buffer 'magit-buffer-revision obj
                                           'magit-buffer-file-name file))))
          (if buf
              (begin
                (with-current-buffer buf
                  (when (and (not volatile) (magit-buffer--volatile))
                    (set!magit-buffer--volatile #f)
                    (rename-buffer (magit--blob-buffer-name obj file))
                    (magit--blob-cache-remove buf)))
                buf)
              (let ((buf (get-buffer-create (magit--blob-buffer-name obj file volatile))))
                (with-current-buffer buf
                  (set!magit-buffer--volatile volatile)
                  (magit--blob-cache-put buf))
                (buffer-enable-undo buf)
                buf)))))

    (define (magit--blob-buffer-name obj file . rest-arg)
      (let ((volatile (%magit-files-opt rest-arg 0))
            (relative (%magit-files-opt rest-arg 1)))
        (format "%s%s.~%s~"
                (if volatile " " "")
                (or (if relative
                        (file-relative-name file (magit-toplevel))
                        file)
                    (and (magit-blob-p obj) "{blob}"))
                (subst-char-in-string #\/ #\_ obj))))

    (define (magit--revert-blob-buffer ignore-auto noconfirm)
      (let ((pos (magit-find-file--position)))
        (magit--refresh-blob-buffer #t)
        (apply magit-find-file--restore-position pos)))

    (define (magit--refresh-blob-buffer . force-arg)
      (let ((force (%magit-files-opt force-arg 0))
            (old-blob-oid (magit-buffer-blob-oid)))
        (cond ((magit-buffer-revision)
               (set!magit-buffer-revision-oid
                (magit-commit-oid (magit-buffer-revision) #t))
               (set!magit-buffer-blob-oid
                (magit-blob-oid (magit-buffer-revision)
                                (magit-buffer-file-name))))
              ((magit-buffer-blob-oid--init)
               (set!magit-buffer-blob-oid (magit-buffer-blob-oid--init))
               (set!magit-buffer-blob-oid--init #f)))
        (when (or force (not (equal? old-blob-oid (magit-buffer-blob-oid))))
          (parameterize ((*inhibit-read-only* #t))
            (erase-buffer)
            (save-excursion
              (magit--insert-blob-contents (magit-buffer-revision)
                                           (magit-file-relative-name))))
          (magit--blob-normal-mode))))

    (define (magit--blob-normal-mode)
      (let ((buffer-file-name (magit-buffer-file-name))
            (buf-name (buffer-name)))
        ;; `font-lock-mode' has a hardcoded condition that prevents it
        ;; from being enabled in hidden buffers; a fake `buffer-name'
        ;; tricks it into believing the buffer is not hidden.
        (if (eq? (string-ref buf-name 0) #\space)
            (let ((adv (lambda (fn . rest)
                         (let ((name (apply fn rest)))
                           (if (equal? name buf-name)
                               (substring name 1)
                               name)))))
              (advice-add 'buffer-name ':around adv)
              (dynamic-wind
               (lambda () #f)
               (lambda () (normal-mode (not (*enable-local-variables*))))
               (lambda () (advice-remove 'buffer-name adv))))
            ;; We want `normal-mode' to respect nil `enable-local-variables'.
            (normal-mode (not (*enable-local-variables*))))
        (set-buffer-local-value! (current-buffer)
                                 'bookmark-make-record-function
                                 magit--make-blob-bookmark)
        (set-buffer-modified-p #f)
        (run-hooks (magit-find-blob-hook))))

    (define (magit-find-file--position)
      (list (or (magit-buffer-revision-oid) (magit-buffer-revision)
                "{worktree}")
            (magit-buffer-blob-oid)
            (line-number-at-pos)
            (current-column)))

    (define (magit-find-file--restore-position before blob line col)
      (let ((file (magit-file-relative-name))
            (rev (or (magit-buffer-revision-oid) (magit-buffer-revision)
                     "{worktree}")))
        (goto-char (point-min))
        (forward-line
         (- (cond
             ((equal? (magit-buffer-blob-oid) blob) line)
             ((and (equal? before "{worktree}") (equal? rev "{worktree}")) line)
             ((and (equal? before "{worktree}") (equal? rev "{index}"))
              (magit-diff-visit--offset line file "-R"))
             ((equal? before "{worktree}")
              (magit-diff-visit--offset line file "-R" rev))
             ((and (equal? before "{index}") (equal? rev "{worktree}"))
              (magit-diff-visit--offset line file))
             ((and (equal? before "{index}") (equal? rev "{index}"))
              (magit-diff-visit--offset line (list blob (magit-buffer-blob-oid) file)))
             ((equal? before "{index}")
              (magit-diff-visit--offset line file "-R" "--cached"))
             ((equal? rev "{worktree}")
              (magit-diff-visit--offset line file before))
             ((equal? rev "{index}")
              (magit-diff-visit--offset line file "--cached"))
             (else
              (magit-diff-visit--offset line file before rev)))
            1))
        (move-to-column col)))

    ;; The volatile blob buffer cache.
    (define-custom *magit--blob-cache-limit* 100
      "Limit number of volatile blob buffers to be kept alive.
If nil, only use `magit--blob-cache-timeout'."
      :group 'magit-miscellaneous
      :type 'integer)

    (define-custom *magit--blob-cache-timeout* 1800
      "Limit age, since last access, of volatile blob buffers to be kept alive.
Age is tracked in seconds.  If nil, only use `magit--blob-cache-limit'."
      :group 'magit-miscellaneous
      :type 'integer)

    (define-custom *magit--blob-cache-interval* 600
      "Seconds between volatile blob buffer pruning runs."
      :group 'magit-miscellaneous
      :type 'integer)

    (define magit--blob-cache-timer #f)
    (define magit--blob-cache '())

    (define (magit--blob-cache-put buffer)
      (let ((elt (assq buffer magit--blob-cache)))
        (if elt
            (set-cdr! elt (current-time))
            (set! magit--blob-cache
                  (cons (cons buffer (current-time)) magit--blob-cache))))
      (magit--blob-cache-start))

    (define (magit--blob-cache-remove buffer)
      (let ((elt (assq buffer magit--blob-cache)))
        (if elt
            (set! magit--blob-cache (delq elt magit--blob-cache))
            #f)))

    (define (magit--blob-cache-start)
      (when (and (*magit--blob-cache-interval*)
                 (not magit--blob-cache-timer))
        (set! magit--blob-cache-timer
              (run-with-timer (*magit--blob-cache-interval*) #f
                              magit--blob-cache-prune))))

    (define (magit--blob-cache-prune)
      (when magit--blob-cache-timer
        (cancel-timer magit--blob-cache-timer)
        (set! magit--blob-cache-timer #f))
      (let* ((split (magit--separate
                     (lambda (elt)
                       (let ((buffer (car elt)))
                         (or (get-buffer-window buffer #t)
                             (not (eq? (buffer-local-value
                                        buffer 'magit-buffer--volatile #f)
                                       #t)))))
                     magit--blob-cache))
             (active (car split))
             (rest (cadr split)))
        (when (*magit--blob-cache-timeout*)
          (set! rest
                (seq-filter
                 (lambda (elt)
                   (let ((buffer (car elt))
                         (time (cdr elt)))
                     (cond ((not (buffer-live-p buffer)) #f)
                           ((time-less-p
                             (time-subtract (current-time) time)
                             (*magit--blob-cache-timeout*))
                            buffer)
                           (else (kill-buffer buffer) #f))))
                 rest)))
        (let ((ceiling (and (*magit--blob-cache-limit*)
                            (- (*magit--blob-cache-limit*) (length active)))))
          (when (and ceiling (length> rest ceiling))
            (let ((sorted (sort rest (lambda (a b)
                                       (< (float-time (cdr a))
                                          (float-time (cdr b)))))))
              (when (< ceiling 0) (set! ceiling 0))
              (dolist (kill (nthcdr ceiling sorted))
                (kill-buffer (car kill)))
              (set! rest (take sorted ceiling)))))
        ;; `ntake' mutates; `take' borrows the prefix, which is enough
        ;; here because `rest' is replaced either way.
        (set! magit--blob-cache (nconc active rest)))
      (magit--blob-cache-start))

    (define (magit--blob-cache-zap)
      (dolist (elt magit--blob-cache)
        (kill-buffer (car elt)))
      (set! magit--blob-cache '()))

    (define (magit--inhibit-in-blob-buffers fn . args)
      "Prevent the advised function from doing anything in Magit blob buffers."
      (unless (magit-buffer-blob-oid)
        (apply fn args)))

    ;; Blob bookmarks. bookmark.el is not ported; its three helpers
    ;; arrive through seams and the unported call names it.
    (define *bookmark-make-record-default-function* (make-parameter #f))
    (define *bookmark-prop-set-function* (make-parameter #f))
    (define *bookmark-prop-get-function* (make-parameter #f))

    (define (magit--make-blob-bookmark)
      (let* ((obj (or (magit-buffer-revision) (magit-buffer-blob-oid)))
             (make-default (*bookmark-make-record-default-function*))
             (set-prop (*bookmark-prop-set-function*)))
        (unless (and make-default set-prop)
          (error "bookmark-make-record-default: (schemacs bookmark) is not ported"))
        (let ((bookmark (cons #f (make-default 'no-file))))
          (set-prop bookmark 'handler magit--handle-blob-bookmark)
          (set-prop bookmark 'revision obj)
          (set-prop bookmark 'filename (magit-buffer-file-name))
          ;; Determine buffer name anew to avoid using volatile name.
          ;; These are offered to the user when they name the bookmark.
          (set-prop bookmark 'defaults
                    (list (magit--blob-buffer-name obj (magit-buffer-file-name) #f #t)
                          (magit--blob-buffer-name obj (magit-buffer-file-name))))
          bookmark)))

    (define (magit--handle-blob-bookmark bookmark)
      (let ((get-prop (*bookmark-prop-get-function*)))
        (unless get-prop
          (error "bookmark-prop-get: (schemacs bookmark) is not ported"))
        (pop-to-buffer-same-window
         (magit-find-file-noselect (get-prop bookmark 'revision)
                                   (get-prop bookmark 'filename)
                                   #t))))


    ;; `magit-diff.scm' declares this seam (it is below this library);
    ;; the real function is installed as this library loads.
    (*magit-find-file-noselect-function* magit-find-file-noselect)
  ))
