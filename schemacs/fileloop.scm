(define-library (schemacs fileloop)
  ;; GNU Emacs's `lisp/fileloop.el' in the file's order.
  ;;
  ;; Representation conventions: dynamic variables are parameters where
  ;; Emacs `let`-binds them; `fileloop-revert-buffers` is a
  ;; `define-custom` option.  `fileloop--list-to-iterator` is an
  ;; `iter-defun' on `(schemacs core generator)' (Scheme delimited
  ;; continuations rather than Emacs's CPS expansion).  The
  ;; `condition-case` around `iter-next` catches the generator's record
  ;; condition via `guard` and `iter-end-of-sequence?`; `iter-next`
  ;; raises that record where Emacs signals the `iter-end-of-sequence`
  ;; error symbol.
  ;;
  ;; Named departure: `switch-to-buffer-preserve-window-point` is not
  ;; carried by this tree's `switch-to-buffer`, so the `let` that
  ;; disables it is omitted.

  (import
    (scheme base)
    (only (guile) memq)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs command) define-command)
    (only (schemacs core generator)
          iter-defun iter-yield iter-next iter-empty
          iter-end-of-sequence? iter-end-of-sequence-value)
    (only (schemacs core syntax-macros) while-e dolist pop)
    (only (schemacs data) functionp)
    (only (schemacs subr)
          condition-case error-message-string ignore user-error)
    (only (schemacs fns)
          make-hash-table gethash puthash string-search)
    (only (schemacs search)
          re-search-forward string-match-p match-beginning)
    (only (schemacs buffer)
          current-buffer with-current-buffer set-buffer
          get-buffer get-buffer-create buffer-file-name
          buffer-modified-p kill-all-local-variables erase-buffer)
    (only (schemacs editfns)
          point point-min point-max goto-char save-restriction widen
          message format)
    (only (schemacs fileio) verify-visited-file-modtime)
    (only (schemacs files)
          revert-without-query y-or-n-p revert-buffer
          find-file-noselect get-file-buffer kill-buffer
          insert-file-contents)
    (only (schemacs simple) push-mark)
    (only (schemacs window) switch-to-buffer)
    (only (schemacs replace)
          perform-replace *multi-query-replace-map*)
    (only (schemacs isearch)
          *search-upper-case* *search-slow-speed* isearch-no-upper-case-p)
    (only (schemacs core warnings) delay-warning)
    (only (schemacs dispnew) *baud-rate*)
    (only (schemacs buffer) *case-fold-search*))

  (export
   *fileloop-revert-buffers*
   fileloop--list-to-iterator
   fileloop--iterator fileloop--scan-function fileloop--operate-function
   fileloop--freshly-initialized
   fileloop-initialize fileloop-next-file fileloop-continue
   fileloop-initialize-search fileloop--case-fold
   fileloop-initialize-replace)

  (begin

    (defgroup fileloop ()
      "Operations on multiple files."
      :group 'tools)

    (define-custom *fileloop-revert-buffers* 'silent
      "Whether to revert files during fileloop operation.
This can be one of:
  `silent' means to only do it if `revert-without-query' is applicable;
  t        means to offer to do it for all applicable files;
  nil      means never to do it"
      :type '(choice (const silent) (const t) (const nil)))

    ;; FIXME: This already exists in GNU ELPA's iterator.el.  Maybe it should
    ;; move to generator.el?
    (iter-defun fileloop--list-to-iterator (list)
      (while-e (pair? list)
        (iter-yield (pop list))))

    (define fileloop--iterator iter-empty)
    (define fileloop--scan-function
      (lambda () (user-error "No operation in progress")))
    ;; If the default value below is changed, the `:enable' form of
    ;; `tags-continue' and `tags-repl-continue' in menu-bar.el will have
    ;; to be updated accordingly.
    (define fileloop--operate-function ignore)
    (define fileloop--freshly-initialized #f)

    (define (fileloop-initialize files scan-function operate-function)
      "Initialize a new round of operation on several files.
FILES can be either a list of file names, or an iterator (used with
`iter-next') which returns a file name at each step.
SCAN-FUNCTION is a function called with no argument inside a buffer
and it should return non-nil if that buffer has something on which to
operate.
OPERATE-FUNCTION is a function called with no argument; it is expected
to perform the operation on the current file buffer and when done
should return non-nil to mean that we should immediately continue
operating on the next file and nil otherwise."
      (set! fileloop--iterator
            (if (and (or (not files) (null? files) (pair? files))
                     (not (functionp files)))
                (fileloop--list-to-iterator files)
                files))
      (set! fileloop--scan-function scan-function)
      (set! fileloop--operate-function operate-function)
      (set! fileloop--freshly-initialized #t)
      #t)

    (define (%fileloop-iter-next iterator)
      (guard (e ((iter-end-of-sequence? e) #f)
                (else (raise e)))
        (iter-next iterator)))

    (define (fileloop-next-file . args)
      ;; FIXME: Should we provide an interactive command, like tags-next-file?
      (let ((novisit (if (pair? args) (car args) #f)))
        (let ((next (%fileloop-iter-next fileloop--iterator)))
          (unless next
            (when novisit
              (let ((buf (get-buffer " *next-file*")))
                (when buf (kill-buffer buf))))
            (user-error "All files processed"))
          (let* ((buffer (get-file-buffer next))
                 (new (not buffer)))
            ;; Optionally offer to revert buffers
            ;; if the files have changed on disk.
            (when (and buffer (*fileloop-revert-buffers*)
                       (not (verify-visited-file-modtime buffer)))
              (when
               (if (eq? (*fileloop-revert-buffers*) 'silent)
                   (and (not (buffer-modified-p buffer))
                        (let ((revertible #f))
                          (dolist (re (revert-without-query))
                            (when (string-match-p re next)
                              (set! revertible #t)))
                          revertible))
                   (y-or-n-p
                    (format
                     (if (buffer-modified-p buffer)
                         "File %s changed on disk.  Discard your edits? "
                         "File %s changed on disk.  Reread from disk? ")
                     next)))
                (with-current-buffer buffer
                  (revert-buffer #t #t))))
            (if (not (and new novisit))
                (set-buffer (find-file-noselect next))
                (begin
                  ;; Like find-file, but avoids random warning messages.
                  (set-buffer (get-buffer-create " *next-file*"))
                  (kill-all-local-variables)
                  (erase-buffer)
                  (set! new next)
                  (condition-case err
                      (insert-file-contents new #f)
                    (file-missing
                     (fileloop-next-file novisit))
                    (file-error
                     ;; See bug#79356 for discussion.
                     (let ((msg (error-message-string err)))
                       (unless (string-search new msg)
                         (set! msg (format "%s: %s" new msg)))
                       (delay-warning 'file-error msg ':error))))))
            new))))

    (define-command (fileloop-continue)
      "Continue last multi-file operation."
      (interactive)
      (let ((new #f)
            ;; Non-nil means we have finished one file
            ;; and should not scan it again.
            (file-finished #f)
            (original-point #f)
            (messaged #f))
        (while-e
            (begin
              ;; Scan files quickly for the first or next interesting one.
              ;; This starts at point in the current buffer.
              (while-e
                  (or fileloop--freshly-initialized file-finished
                      (save-restriction
                        (widen)
                        (not (fileloop--scan-function))))
                ;; If nothing was found in the previous file, and
                ;; that file isn't in a temp buffer, restore point to
                ;; where it was.
                (when original-point
                  (goto-char original-point))
                (set! file-finished #f)
                (set! new (fileloop-next-file #t))
                ;; If NEW is non-nil, we got a temp buffer,
                ;; and NEW is the file name.
                (when (or messaged
                          (and (not fileloop--freshly-initialized)
                               (> (*baud-rate*) (*search-slow-speed*))
                               (begin (set! messaged #t) #t)))
                  (message "Scanning file %s..."
                           (if new new (buffer-file-name (current-buffer)))))
                (set! fileloop--freshly-initialized #f)
                (set! original-point (if new #f (point)))
                (goto-char (point-min)))
              ;; If we visited it in a temp buffer, visit it now for real.
              (if new
                  (let ((pos (point)))
                    (erase-buffer)
                    (set-buffer (find-file-noselect new))
                    (set! new #f)      ; No longer in a temp buffer.
                    (widen)
                    (goto-char pos))
                  (push-mark original-point #t))
              ;; `switch-to-buffer-preserve-window-point` is not carried
              ;; here, so the C's `let` binding it around the switch is
              ;; omitted.
              (switch-to-buffer (current-buffer))
              ;; Now operate on the file.
              ;; If value is non-nil, continue to scan the next file.
              (save-restriction
                (widen)
                (fileloop--operate-function)))
          (set! file-finished #t))))

    (define (fileloop-initialize-search regexp files case-fold)
      (let ((last-buffer (current-buffer)))
        (fileloop-initialize
         files
         (lambda ()
           (parameterize ((*case-fold-search*
                           (fileloop--case-fold regexp case-fold)))
             (re-search-forward regexp #f #t)))
         (lambda ()
           (unless (eq? last-buffer (current-buffer))
             (set! last-buffer (current-buffer))
             (message "Scanning file %s...found"
                      (buffer-file-name (current-buffer))))
           #f))))

    (define (fileloop--case-fold regexp case-fold)
      (let ((value
             (cond
              ((eq? case-fold #t) #t)
              ((or (eq? case-fold #f) (null? case-fold)) #f)
              (else (*case-fold-search*)))))
        (if (and value (*search-upper-case*))
            (isearch-no-upper-case-p regexp #t)
            value)))

    (define (fileloop-initialize-replace from to files case-fold . rest)
      "Initialize a new round of query&replace on several files.
FROM is a regexp and TO is the replacement to use.
FILES describes the files, as in `fileloop-initialize'.
CASE-FOLD can be t, nil, or `default':
  if it is nil, matching of FROM is case-sensitive.
  if it is t, matching of FROM is case-insensitive, except
     when `search-upper-case' is non-nil and FROM includes
     upper-case letters.
  if it is `default', the function uses the value of
     `case-fold-search' instead.
DELIMITED if non-nil means replace only word-delimited matches."
      ;; FIXME: Not sure how the delimited-flag interacts with the regexp-flag in
      ;; `perform-replace', so I just try to mimic the old code.
      (let ((delimited (if (pair? rest) (car rest) #f))
            (mstart (make-hash-table ':test 'eq)))
        (fileloop-initialize
         files
         (lambda ()
           (parameterize ((*case-fold-search*
                           (fileloop--case-fold from case-fold)))
             (if (re-search-forward from #f #t)
                 ;; When we find a match, save its beginning for
                 ;; `perform-replace' (we used to just set point, but
                 ;; this is unreliable in the face of
                 ;; `switch-to-buffer-preserve-window-point').
                 (puthash (current-buffer) (match-beginning 0) mstart)
                 #f)))
         (lambda ()
           (parameterize ((*case-fold-search*
                           (fileloop--case-fold from case-fold)))
             (perform-replace from to #t #t delimited
                              #f *multi-query-replace-map*
                              (gethash (current-buffer) mstart (point-min))
                              (point-max))))))))
)
