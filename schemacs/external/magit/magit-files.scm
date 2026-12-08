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
   *bookmark-prop-get-function*
   ;; Update Index, Find Config File
   magit-update-index magit-find-git-config-file
   magit-find-git-config-file-other-window
   magit-find-git-config-file-other-frame
   ;; File Dispatch, Blob Mode
   magit-file-dispatch magit-blob-mode magit-blob-mode-map
   magit-blob-mode-variable set!magit-blob-mode-variable!
   magit-blob-mode-hook magit-bury-buffer magit-bury-or-kill-buffer
   magit-kill-this-buffer magit-blob-visit-file magit-blob-visit
   magit-blob-ancestor magit-blob-successor magit-blob-previous
   magit-blob-next
   ;; File Commands
   magit-file-stage magit-file-unstage magit-file-untrack
   magit-file-rename magit-file-delete magit-file-checkout
   ;; Read File and the obsolete names
   magit-read-file-hist magit-read-file-from-rev magit-read-file
   magit-read-tracked-file magit-read-unmerged-file magit-read-file-choice
   magit-read-changed-file magit-stage-buffer-file magit-unstage-buffer-file
   magit-find-file-noselect-1 magit-find-file--internal
   magit-find-file-index-noselect)

  (import
    (scheme base)
    (only (guile) parameterize make-parameter catch throw)
    (rename (only (guile) format) (format %gformat))
    (only (schemacs external cond-let cond-let) cond-let)
    (schemacs external llama llama)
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
          subst-char-in-string ignore-errors)
    (only (schemacs core subr-x) string-join)
    (only (schemacs fns) mapcar mapconcat concat mapc nth
          line-number-at-pos sort substring-no-properties take length=
          nconc nreverse nthcdr length> string<)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs coding) *coding-system-for-write*)
    (only (schemacs core byte-run) define-obsolete-variable-alias
          define-obsolete-function-alias make-obsolete)
    (only (schemacs core syntax-macros) dolist)
    (only (schemacs core seq) seq-filter seq-partition)
    (only (schemacs core timer) run-with-timer cancel-timer)
    (only (schemacs timefns) current-time time-subtract time-less-p
          float-time)
    (only (schemacs core nadvice) advice-add advice-remove)
    (only (schemacs command) define-command call-interactively
          current-prefix-arg)
    (only (schemacs eval) funcall)
    (only (schemacs minibuffer) make<history>
          confirm-nonexistent-file-or-buffer yes-or-no-p)
    (only (schemacs transient) transient-define-prefix
          transient-define-suffix)
    (only (schemacs keymap) defvar-keymap)
    (only (schemacs subr) run-hooks)

    (only (schemacs symbol-props) put)
    (only (schemacs buffer) current-buffer buffer-local-value
          set-buffer-local-value! with-current-buffer default-directory
          set!buffer-default-directory buffer-name buffer-live-p
          erase-buffer *inhibit-read-only* buffer-file-name
          set!buffer-file-name set!buffer-read-only
          set-buffer-modified-p rename-buffer get-buffer-create
          find-buffer-visiting call-with-buffer-local buffer-modified-p
          bury-buffer)
    (only (schemacs editfns) insert point point-min goto-char forward-line
          save-excursion format message insert-buffer-substring)
    (only (schemacs window) pop-to-buffer-same-window
          switch-to-buffer-other-window switch-to-buffer-other-frame
          get-buffer-window get-buffer-window-list)
    (only (schemacs files) find-file-noselect file-relative-name
          file-exists-p kill-buffer read-file-name expand-file-name
          file-in-directory-p revert-without-query
          *enable-local-variables* normal-mode find-file
          find-file-other-window find-file-other-frame find-file-read-args
          set-visited-file-name revert-buffer file-name-parent-directory
          delete-file delete-directory with-temp-file
          buffer-file-coding-system get-file-buffer y-or-n-p)
    (only (schemacs fileio) file-name-directory file-name-nondirectory
          file-directory-p make-temp-name rename-file directory-name-p)
    (only (schemacs simple) buffer-enable-undo)
    (only (schemacs indentc) current-column move-to-column)
    (only (schemacs core eieio) oref)
    (only (schemacs external magit magit-base) magit--separate
          magit--find-buffer magit-completing-read magit-confirm-files)
    (only (schemacs external magit magit-apply) magit-stage-1
          magit-unstage-1 magit-run-before-change-functions
          magit-run-after-apply-functions)
    (only (schemacs external magit magit-process) magit-call-git
          magit-run-git)
    (only (schemacs external magit magit-margin) magit--age)
    (only (schemacs external magit magit-log) *magit-blob-visit-function*
          *magit-read-file-from-rev-function*)
    (only (schemacs external magit magit-mode)
          magit-buffer-blob-oid set!magit-buffer-blob-oid
          magit-buffer-revision set!magit-buffer-revision
          magit-buffer-revision-oid set!magit-buffer-revision-oid
          magit-refresh magit-get-mode-buffer)
    (only (schemacs external magit magit-git)
          magit-with-toplevel magit-toplevel magit--abbrev-if-oid magit-blob-p magit-rev-parse
          magit-blob-oid magit-commit-oid magit--file-index-stages
          magit--insert-blob-contents magit-file-relative-name
          magit-read-branch-or-commit magit-buffer-file-name
          magit-gitdir magit-git-string magit-git-lines magit-rev-format
          magit-rev-abbrev magit-anything-staged-p magit-current-file
          magit-revision-files magit-revision-directories
          magit-changed-files magit-unmerged-files magit-untracked-files
          magit-list-files magit-file-tracked-p magit-file-ignored-p
          magit-convert-filename-for-git)
    (only (schemacs external magit magit-section) magit-region-values
          magit-section-value-if)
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

    ;;----------------------------------------------------------------
    ;; Update Index (`magit-files.el:362')
    ;;----------------------------------------------------------------

    (define-command (magit-update-index)
      "Update the index with the contents of the current buffer.
The current buffer has to be visiting a file in the index, which
is done using `magit-find-index-noselect'."
      (interactive '())
      (let ((file (magit-file-relative-name)))
        (unless (equal? (magit-buffer-revision) "{index}")
          (user-error "~a isn't visiting the index" file))
        (if (y-or-n-p (format "Update index with contents of %s?" (buffer-name)))
            (let ((index (make-temp-name
                          (expand-file-name "magit-update-index-"
                                            (magit-gitdir))))
                  (buffer (current-buffer)))
              (magit-run-before-change-functions file "un-/stage")
              ;; Emacs's `unwind-protect': the temp file is cleaned up on
              ;; the way out whether or not git accepted it.
              (dynamic-wind
                (lambda () #f)
                (lambda ()
                  (parameterize ((*coding-system-for-write*
                                  (buffer-file-coding-system (current-buffer))))
                    (with-temp-file index
                      (insert-buffer-substring buffer)))
                  (magit-with-toplevel
                    (magit-call-git
                     "update-index" "--cacheinfo"
                     (substring (magit-git-string "ls-files" "-s" file) 0 6)
                     (magit-git-string "hash-object" "-t" "blob" "-w"
                                       (concat "--path=" file)
                                       "--"
                                       (magit-convert-filename-for-git index))
                     file)))
                (lambda () (ignore-errors (delete-file index))))
              (set-buffer-modified-p #f)
              (magit-run-after-apply-functions file "un-/stage"))
            (message "Abort")))
      (when$ (magit-get-mode-buffer 'magit-status-mode)
        (with-current-buffer $
          (magit-refresh)))
      #t)

    ;;----------------------------------------------------------------
    ;; Find Config File (`magit-files.el:398')
    ;;----------------------------------------------------------------

    (define-command (magit-find-git-config-file filename . rest)
      "Edit a file located in the current repository's git directory.

When \".git\", located at the root of the working tree, is a
regular file, then that makes it cumbersome to open a file
located in the actual git directory.

This command is like `find-file', except that it temporarily
binds `default-directory' to the actual git directory, while
reading the FILENAME."
      (interactive
       (call-with-buffer-local 'default-directory (magit-gitdir)
         (lambda ()
           (find-file-read-args "Find file: "
                                (confirm-nonexistent-file-or-buffer)))))
      (find-file filename))

    (define-command (magit-find-git-config-file-other-window filename . rest)
      "Edit a file located in the current repo's git directory, in another window.

When \".git\", located at the root of the working tree, is a
regular file, then that makes it cumbersome to open a file
located in the actual git directory.

This command is like `find-file-other-window', except that it
temporarily binds `default-directory' to the actual git
directory, while reading the FILENAME."
      (interactive
       (call-with-buffer-local 'default-directory (magit-gitdir)
         (lambda ()
           (find-file-read-args "Find file in other window: "
                                (confirm-nonexistent-file-or-buffer)))))
      (find-file-other-window filename))

    (define-command (magit-find-git-config-file-other-frame filename . rest)
      "Edit a file located in the current repo's git directory, in another frame.

When \".git\", located at the root of the working tree, is a
regular file, then that makes it cumbersome to open a file
located in the actual git directory.

This command is like `find-file-other-frame', except that it
temporarily binds `default-directory' to the actual git
directory, while reading the FILENAME."
      (interactive
       (call-with-buffer-local 'default-directory (magit-gitdir)
         (lambda ()
           (find-file-read-args "Find file in other frame: "
                                (confirm-nonexistent-file-or-buffer)))))
      (find-file-other-frame filename))

    ;;----------------------------------------------------------------
    ;; File Dispatch (`magit-files.el:450')
    ;;
    ;; The action keys that name commands from libraries not yet ported
    ;; (`magit-dired-*', `magit-blame-*', `magit-log-buffer-file',
    ;; `magit-status-here', `magit-edit-line-commit') are stored as
    ;; symbols, as Emacs's autoloads are: the key is inert until the
    ;; library that defines the command is ported and loaded.
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-file-dispatch ()
      "Invoke a Magit command that acts on the visited file.
When invoked outside a file-visiting buffer, then fall back
to `magit-dispatch'."
      :info-manual "(magit) Minor Mode for Buffers Visiting Files"
      #(:if magit-file-relative-name
        #("File actions"
          ("  s" "Stage"    magit-file-stage :if-not-derived dired-mode)
          ("  s" "Stage"    magit-dired-stage :if-derived dired-mode)
          ("  u" "Unstage"  magit-file-unstage :if-not-derived dired-mode)
          ("  u" "Unstage"  magit-dired-unstage :if-derived dired-mode)
          (", x" "Untrack"  magit-file-untrack)
          (", r" "Rename"   magit-file-rename)
          (", k" "Delete"   magit-file-delete)
          (", c" "Checkout" magit-file-checkout))
        #("Inspect"
          ("D" "Diff..."    magit-diff)
          ("d" "Diff"       magit-diff-buffer-file))
        #(""
          ("L" "Log..."     magit-log)
          ("l" "Log"        magit-log-buffer-file :if-not-derived dired-mode)
          ("l" "Log"        magit-dired-log :if-derived dired-mode)
          ("t" "Trace"      magit-log-trace-definition)
          ("M" "Merged"     magit-log-merged :level 7))
        #(""
          ("B" "Blame..."   magit-blame)
          ("b" "Blame"      magit-blame-addition)
          ("r" "...removal" magit-blame-removal)
          ("f" "...reverse" magit-blame-reverse)
          ("m" "Blame echo" magit-blame-echo)
          ("q" "Quit blame" magit-blame-quit))
        #("Navigate"
          ("p" "Prev blob"   magit-blob-previous)
          ("n" "Next blob"   magit-blob-next)
          ("v" "Goto blob"   magit-find-file)
          ("V" "Goto file"   magit-blob-visit-file)
          ("g" "Goto status" magit-status-here)
          ("G" "Goto magit"  magit-display-repository-buffer))
        #("More actions"
          ("c" "Commit"     magit-commit)
          ("e" "Edit line"  magit-edit-line-commit)))
      #(:if-not magit-file-relative-name
        #("File actions"
          ("s" "Stage"    magit-stage-files)
          ("u" "Unstage"  magit-unstage-files)
          ("x" "Untrack"  magit-file-untrack)
          ("r" "Rename"   magit-file-rename)
          ("k" "Delete"   magit-file-delete)
          ("c" "Checkout" magit-file-checkout))
        #("Navigate"
          ("g" "Goto status" magit-status-here :if-not-mode magit-status-mode)
          ("G" "Goto magit"  magit-display-repository-buffer))))

    ;;----------------------------------------------------------------
    ;; Blob Mode (`magit-files.el:504')
    ;;----------------------------------------------------------------

    (define-minor-mode magit-blob-mode
      "Enable key bindings, which are useful in blob-visiting buffers.

\\{magit-blob-mode-map}
When the user disables `read-only-mode', these bindings would conflict
with bindings for `self-insert-command'.  To avoid this conflict,
`read-only-mode' is remapped to `magit-blob-mode' and disabling the
latter disables both modes.  Likewise, enabling it, also enables
`read-only-mode'.

When this mode is disabled, many of the commands, for which it would
single-character bindings, are accessible via \\[magit-file-dispatch]."
      ;; Don't actually call `read-only-mode'.  Because
      ;; that could enable the incompatible `view-mode'.
      (set!buffer-read-only (current-buffer) (magit-blob-mode-variable))
      (set-buffer-local-value! (current-buffer) 'read-only-mode--state
                               (magit-blob-mode-variable)))

    ;; The two Ediff arms are `(bound-and-true-p
    ;; ediff-this-buffer-ediff-sessions)' in the C; Ediff is not
    ;; ported, so the arm is dead here (a named departure).
    (define-command (magit-bury-buffer . rest)
      "Bury the current buffer, or with a prefix argument kill it.

If the buffer is used by an Ediff session, refuse to kill or bury just
that buffer.  That former would break the session and the latter makes
little sense in this context.  Instead offer to quit the whole session."
      (interactive "P")
      (cond
       ((and (pair? rest) (car rest)) (kill-buffer))
       (else (bury-buffer))))

    (define-command (magit-bury-or-kill-buffer . rest)
      "Bury the current buffer if displayed in multiple windows, else kill it.

With a prefix argument only bury the buffer even if it is only
displayed in a single window.

If the buffer is used by an Ediff session, refuse to kill or bury just
that buffer.  That former would break the session and the latter makes
little sense in this context.  Instead offer to quit the whole session."
      (interactive "P")
      (let ((bury-p (and (pair? rest) (car rest))))
        (if (or bury-p (cdr (get-buffer-window-list #f #f #t)))
            (bury-buffer)
            (kill-buffer))))

    (define-command (magit-kill-this-buffer)
      "Kill the current buffer."
      (interactive '())
      (kill-buffer))

    (define (magit-blob-visit-file)
      "View the file from the worktree corresponding to the current blob.
When visiting a blob or the version from the index, then go to
the same location in the respective file in the working tree."
      (let ((file (magit-file-relative-name)))
        (if file
            (pop-to-buffer-same-window
             (magit-find-file-noselect "{worktree}" file))
            (user-error "Not visiting a blob"))))

    (define (magit-blob-visit rev file)
      (magit-find-file rev file)
      (unless (member rev '("{worktree}" "{index}"))
        (apply message "%s (%s %s ago)"
               (cons (magit-rev-format "%s" rev)
                     (magit--age (magit-rev-format "%ct" rev))))))

    (define (magit-blob-ancestor rev file)
      (cond
       ((and (equal? rev "{worktree}")
             (magit-anything-staged-p #f file))
        (list "{index}" file))
       ((or (equal? rev "{worktree}") (equal? rev "{index}"))
        (list (magit-rev-abbrev "HEAD") file))
       (else
        (nth (if rev 1 0)
             (magit-with-toplevel
               (seq-partition
                (magit-git-lines "log" "-2" "--format=%h" "--name-only"
                                 "--follow" (or rev "HEAD") "--" file)
                2))))))

    (define (magit-blob-successor rev file)
      (cond
       ((equal? rev "{worktree}") #f)
       ((equal? rev "{index}") (list "{worktree}" file))
       (else
        (let ((lines (magit-with-toplevel
                       (magit-git-lines "log" "--format=%h" "--name-only"
                                        "--follow" "HEAD" "--" file))))
          (catch 'found
            (lambda ()
              (let loop ((lines lines))
                (if (pair? lines)
                    (if (equal? (nth 2 lines) rev)
                        (throw 'found (list (nth 0 lines) (nth 1 lines)))
                        (loop (nthcdr 2 lines)))
                    (list (if (magit-anything-staged-p #f file)
                              "{index}"
                              "{worktree}")
                          file))))
            (lambda (_key . args) (car args)))))))

    (transient-define-suffix magit-blob-previous ()
      "Visit the previous blob which modified the current file."
      :inapt-if-not (llama and$ (magit-buffer-file-name)
                            (magit-blob-ancestor (magit-buffer-revision) %))
      (interactive '())
      (cond-let
        #(#(rev (or (magit-buffer-revision) "{worktree}"))
          #(file (magit-buffer-file-name)))
        ((not file)
         (user-error "Buffer isn't visiting a file or blob"))
        (#(prev (magit-blob-ancestor rev file))
         (apply magit-blob-visit prev))
        (#t
         (user-error "You have reached the beginning of time"))))

    (transient-define-suffix magit-blob-next ()
      "Visit the next blob which modified the current file."
      :inapt-if-nil 'magit-buffer-file-name
      (interactive '())
      (cond-let
        #(#(rev (or (magit-buffer-revision) "{worktree}"))
          #(file (magit-buffer-file-name)))
        ((not file)
         (user-error "Buffer isn't visiting a file or blob"))
        (#(next (magit-blob-successor rev file))
         (apply magit-blob-visit next))
        (#t
         (user-error "You have reached the end of time"))))

    ;; **Placement**: the map is where Emacs has it, at the top of the
    ;; section, but its `define-key`s are emitted by `defvar-keymap`
    ;; when the form runs and the commands above must exist by then.
    (defvar-keymap magit-blob-mode-map
      :doc "Keymap for `magit-blob-mode'."
      "<remap> <read-only-mode>" magit-blob-mode
      "g" revert-buffer
      "p" magit-blob-previous
      "n" magit-blob-next
      "b" 'magit-blame-addition
      "r" 'magit-blame-removal
      "f" 'magit-blame-reverse
      "q" magit-bury-or-kill-buffer)

    ;; The two seams magit-log declared (it is below this library):
    ;; the real functions are installed as this library loads.
    (*magit-blob-visit-function* magit-blob-visit)

    ;;----------------------------------------------------------------
    ;; File Commands (`magit-files.el:640')
    ;;----------------------------------------------------------------

    (define-command (magit-file-stage)
      "Stage all changes to the file being visited in the current buffer."
      (interactive '())
      (unless (buffer-file-name)
        (user-error "Not visiting a file"))
      (magit-with-toplevel
        (magit-stage-1 (and (magit-file-ignored-p (buffer-file-name))
                            (if (y-or-n-p "Visited file is ignored; stage anyway?")
                                "--force"
                                (user-error "Abort")))
                       (list (magit-file-relative-name)))))

    (define-command (magit-file-unstage)
      "Unstage all changes to the file being visited in the current buffer."
      (interactive '())
      (unless (buffer-file-name)
        (user-error "Not visiting a file"))
      (magit-with-toplevel
        (magit-unstage-1 (list (magit-file-relative-name)))))

    (define-command (magit-file-untrack files . rest)
      "Untrack the selected FILES or one file read in the minibuffer.

With a prefix argument FORCE do so even when the files have
staged as well as unstaged changes."
      (interactive
       (let ((region-files (magit-region-values 'file #t)))
         (list (if (pair? region-files)
                   (if (magit-file-tracked-p (car region-files))
                       (magit-confirm-files 'untrack region-files "Untrack")
                       (user-error "Already untracked"))
                   (list (magit-read-tracked-file "Untrack file" #t)))
               (current-prefix-arg))))
      (magit-with-toplevel
        (magit-run-git "rm" "--cached" (and (pair? rest) (car rest)
                                            "--force")
                       "--" files)))

    (define-command (magit-file-rename file newname)
      "Rename or move FILE to NEWNAME.
NEWNAME may be a file or directory name.  If FILE isn't tracked in
Git, fallback to using `rename-file'."
      (interactive
       (let* ((file (magit-read-file "Rename file" #f #t))
              (path (expand-file-name file (magit-toplevel))))
         (list path (expand-file-name
                     (read-file-name (format "Move %s to destination: " file)
                                     (file-name-directory path))))))
      (let ((oldbuf (get-file-buffer file))
            (dstdir (file-name-directory newname))
            (dstfile (if (directory-name-p newname)
                         (concat newname (file-name-nondirectory file))
                         newname)))
        (when (and oldbuf (buffer-modified-p oldbuf))
          (user-error "Save %s before moving it" file))
        (when (file-exists-p dstfile)
          (user-error "%s already exists" dstfile))
        (unless (file-exists-p dstdir)
          (user-error "Destination directory %s does not exist" dstdir))
        (if (magit-file-tracked-p file)
            (magit-call-git "mv"
                            (magit-convert-filename-for-git file)
                            (magit-convert-filename-for-git newname))
            (rename-file file newname (current-prefix-arg)))
        (when oldbuf
          (with-current-buffer oldbuf
            (set-visited-file-name dstfile #f #t)
            ;; `vc-refresh-state' / `vc-find-file-hook' are not ported
            ;; (vc.el is not in the tree), so neither is called.
            )))
      (magit-refresh))

    (define-command (magit-file-delete files . rest)
      "Delete the selected FILES or one file read in the minibuffer.

With a prefix argument FORCE do so even when the files have
uncommitted changes.  When the files aren't being tracked in
Git, then fallback to using `delete-file'."
      (interactive
       (let ((region-files (magit-region-values 'file #t)))
         (list (if (pair? region-files)
                   (magit-confirm-files 'delete region-files "Delete")
                   (list (magit-read-file "Delete file" #f #t)))
               (current-prefix-arg))))
      (let ((args (and (pair? rest) (car rest) (list "--force"))))
        (let ((dirs (seq-filter file-directory-p files)))
          (when (pair? dirs)
            (if (yes-or-no-p (format "Recursively delete %s %S:"
                                     (if (length= dirs 1)
                                         "directory"
                                         "directories")
                                     (string-join dirs ",")))
                (set! args (cons "-r" (or args '())))
                (user-error "Abort"))))
        (if (magit-file-tracked-p (car files))
            (magit-call-git "rm" args "--" files)
            (let ((topdir (magit-toplevel)))
              (dolist (file files)
                (set! file (expand-file-name file topdir))
                (if (file-directory-p file)
                    (delete-directory file #t)
                    (delete-file file #t))))))
      (magit-refresh))

    (define-command (magit-file-checkout rev file)
      "Checkout FILE from REV."
      (interactive
       (let ((rev (magit-read-branch-or-commit
                   "Checkout from revision" (magit-buffer-revision))))
         (list rev (magit-read-file-from-rev rev "Checkout file" #f #t))))
      (magit-with-toplevel
        (magit-run-git "checkout" rev "--" file)))

    ;;----------------------------------------------------------------
    ;; Read File (`magit-files.el:756')
    ;;----------------------------------------------------------------

    (define magit-read-file-hist (make<history> '()))

    (define (magit-read-file-from-rev rev prompt . rest)
      (let ((default (and (pair? rest) (car rest)))
            (include-dirs (and (pair? rest) (pair? (cdr rest))
                               (cadr rest))))
        (let ((files (magit-revision-files rev)))
          (when include-dirs
            (set! files (sort (nconc files (magit-revision-directories rev))
                              string<)))
          (magit-completing-read
           prompt files #f #t #f magit-read-file-hist
           (car (member (or default (magit-current-file)) files))))))

    (define (magit-read-file prompt . rest)
      (let ((tracked-only (and (pair? rest) (car rest)))
            (include-dirs (and (pair? rest) (pair? (cdr rest))
                               (cadr rest))))
        (let* ((files (nconc (magit-list-files)
                             (and (not tracked-only)
                                  (magit-untracked-files))))
               (choices
                (if include-dirs
                    (let ((dirs '()))
                      (dolist (file files)
                        (let loop ((file file))
                          (let ((next (and file
                                           (file-name-parent-directory file))))
                            (when (and file next (not (equal? next "./")))
                              (set! file next)
                              (unless (member file dirs)
                                (set! dirs (cons file dirs)))
                              (loop file)))))
                      (sort (nconc dirs files) string<))
                    files)))
          (magit-completing-read
           prompt choices #f #t #f #f
           (car (member (or (magit-section-value-if '(file submodule))
                            (magit-file-relative-name #f tracked-only))
                        choices))))))

    (define (magit-read-tracked-file prompt . rest)
      (magit-read-file prompt #t (and (pair? rest) (car rest))))

    (define (magit-read-unmerged-file . rest)
      (let ((prompt (and (pair? rest) (car rest)))
            (current (magit-current-file))
            (unmerged (magit-unmerged-files)))
        (unless (pair? unmerged)
          (user-error "There are no unresolved conflicts"))
        (magit-completing-read (or prompt "Resolve file")
                               unmerged #f #t #f #f
                               (car (member current unmerged)))))

    (define (magit-read-file-choice prompt files . rest)
      ;; GNU Magit's `magit-read-file-choice' (`magit-files.el:801').
      ;; A history argument here is the `<history>' record (see
      ;; magit-base's header), not Emacs's history symbol.
      (let ((error-message (and (pair? rest) (car rest)))
            (default (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (case (length files)
          ((0) (user-error "~a" (or error-message "No file choices")))
          ((1) (car files))
          (else (magit-completing-read
                 prompt files #f #t #f magit-read-file-hist
                 (car (member (or default (magit-current-file)) files)))))))

    (define (magit-read-changed-file rev-or-range prompt . rest)
      (magit-read-file-choice
       prompt
       (magit-changed-files rev-or-range)
       (and (pair? rest) (car rest))
       (concat "No file changed in " rev-or-range)))

    ;; `magit-log.scm' declared this seam (it is below this library);
    ;; the real function is installed as this library loads.
    (*magit-read-file-from-rev-function* magit-read-file-from-rev)

    ;;----------------------------------------------------------------
    ;; `;;; _' (`magit-files.el:844')
    ;;----------------------------------------------------------------

    (define-obsolete-function-alias magit-stage-buffer-file
      magit-file-stage "Magit 4.3.2")

    (define-obsolete-function-alias magit-unstage-buffer-file
      magit-file-unstage "Magit 4.3.2")

    (define-obsolete-function-alias magit-find-file-noselect-1
      magit-find-file-noselect "Magit 4.4.0")

    (define (magit-find-file--internal rev file display)
      (let ((buf (magit-find-file-noselect rev file)))
        (funcall display buf)
        buf))

    (make-obsolete 'magit-find-file--internal
                   'magit-find-file-noselect "Magit 4.6.0")

    (define (magit-find-file-index-noselect file)
      "Read FILE from the index into a buffer and return the buffer."
      (magit-find-file-noselect "{index}" file #t))

    (make-obsolete 'magit-find-file-index-noselect
                   'magit-find-file-noselect "Magit 4.6.0")
  ))
