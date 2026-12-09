(define-library (schemacs vc diff)
  ;; GNU Emacs's `lisp/vc/diff.el' (Emacs 31.1), whole: the options and
  ;; the data other libraries read (`diff-command`, `diff-check-labels`,
  ;; `diff-file-local-copy`), `diff-no-select` and the process filter,
  ;; the sentinel, and the commands `diff`, `diff-backup`,
  ;; `diff-buffer-with-file` and `diff-buffers`.
  ;;
  ;; **diff-mode is not ported.** `diff-no-select` calls `(diff-mode)`
  ;; for its buffer and `diff-sentinel` calls `diff-setup-whitespace`;
  ;; both arrive through parameter seams whose defaults signal by name,
  ;; which a `diff-mode.scm` installs when it lands. Everything else -
  ;; the command construction, the temp copies, the async/sync process
  ;; handling and the sentinel's text - is the C's.
  ;;
  ;; **Departures.**
  ;;
  ;;   * `diff-no-select`'s `(fboundp 'make-process)` test is the
  ;;     constant true: `make-process` is ported and there is no
  ;;     function obarray. The fallback arm is kept, unreachable.
  ;;   * `diff-latest-backup-file`'s file-name-handler arm has nothing
  ;;     to dispatch to (no handlers are registered here);
  ;;     `find-file-name-handler` answers nil and the answer is
  ;;     `file-newest-backup`'s.
  ;;   * The options are starred parameters read by calling. The Lisp-2
  ;;     pair `diff-switches` (variable and function) splits: the option
  ;;     is `*diff-switches*`, the function keeps Emacs's name.
  ;;   * `(setq default-directory ...)` inside the diff buffer is
  ;;     `set!buffer-default-directory`, a buffer slot here.
  ;;--------------------------------------------------------------
  (import
    (scheme base)
    (only (guile) parameterize)
    (only (schemacs buffer) get-buffer-create current-buffer bufferp
          *inhibit-read-only* get-buffer
          set!buffer-read-only buffer-file-name
          with-current-buffer buffer-base-buffer erase-buffer
          default-directory set!buffer-default-directory
          set-buffer-local-value! call-with-buffer-local)
    (only (schemacs subr) with-temp-buffer)
    (only (schemacs files) temporary-file-directory)
    (only (schemacs editfns) point point-min point-max point-marker
          goto-char insert format save-excursion)
    (only (schemacs files) file-local-copy write-region make-temp-file
          with-file-modes file-newest-backup file-name-sans-versions
          backup-file-name-p read-file-name delete-file)
    (only (schemacs fileio) expand-file-name file-name-directory
          file-name-nondirectory file-exists-p find-file-name-handler)
    (only (schemacs search) search-backward)
    (only (schemacs fns) mapconcat identity)
    (only (schemacs subr) shell-quote-argument ensure-list)
    (only (schemacs simple) buffer-disable-undo buffer-enable-undo)
    (only (schemacs process) start-process set-process-filter
          set-process-sentinel process-buffer process-exit-status
          process-mark)
    (only (schemacs marker) set-marker)
    (only (schemacs callproc) call-process shell-file-name
          shell-command-switch)
    (only (schemacs coding) *coding-system-for-write*)
    (only (schemacs timefns) current-time-string)
    (only (schemacs window) display-buffer)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs minibuffer) read-string read-buffer format-prompt)
    (only (schemacs print) prin1-to-string))
  (export *diff-switches* diff-switches *diff-command*
          *diff-entire-buffers* diff-use-labels diff-check-labels
          diff-file-local-copy diff-no-select diff-process-filter
          diff-sentinel diff diff-backup diff-latest-backup-file
          diff-buffer-with-file diff-buffers *diff-mode-function*
          *diff-setup-whitespace-function* diff-default-directory
          diff--coding-system-for-buffer)
  (begin

    (defgroup diff ()
      "Comparing files with `diff'."
      :group 'tools)

    ;; `diff-switches` (`diff.el:41')
    (define-custom *diff-switches* (list "-u" "-r")
      "A string or list of strings specifying switches to be passed to diff."
      :type '(choice string (repeat string))
      :version "32.1")

    (define-custom *diff-command* "diff"
      "The command to use to run diff."
      :type 'string)

    (define-custom *diff-entire-buffers* #t
      "If non-nil, diff the entire buffers, not just the visible part.
If nil, only use the narrowed-to parts of the buffers."
      :type 'boolean
      :version "29.1")

    (define (diff-switches)
      ;; "Prompt if prefix arg present." (`diff.el:63')
      (if (current-prefix-arg)
          (read-string "Diff switches: "
                       (if (string? (*diff-switches*))
                           (*diff-switches*)
                           (mapconcat identity (*diff-switches*) " ")))
          #f))

    (define diff-use-labels 'check)
    ;; ^ `(defvar diff-use-labels 'check ...)' (`diff.el:140').

    (define diff-default-directory #f)
    ;; ^ `(defvar diff-default-directory)' (`diff.el:147'): void in
    ;; Emacs until `diff-no-select' sets it; #f is this tree's unset.

    (define diff--coding-system-for-buffer #f)
    ;; ^ `(defvar diff--coding-system-for-buffer nil)' (`diff.el:122').

    ;; The seams to `diff-mode' - not ported (see the header).
    (define *diff-setup-whitespace-function*
      (make-parameter
       (lambda ()
         (error "diff-setup-whitespace is not ported (diff-mode.scm)"))))
    (define *diff-mode-function*
      (make-parameter
       (lambda () (error "diff-mode is not ported (diff-mode.scm)"))))

    (define (diff-sentinel code . rest)
      ;; "Code run when the diff process exits. ..."
      (let ((old-temp-file (and (pair? rest) (car rest)))
            (new-temp-file (and (pair? rest) (pair? (cdr rest))
                                (cadr rest))))
        (if old-temp-file (delete-file old-temp-file))
        (if new-temp-file (delete-file new-temp-file))
        ((*diff-setup-whitespace-function*))
        (goto-char (point-min))
        (save-excursion
          (goto-char (point-max))
          (parameterize ((*inhibit-read-only* #t))
            (insert (format "\nDiff finished%s.  %s\n"
                            (cond ((equal? 0 code) " (no differences)")
                                  ((equal? 2 code) " (diff error)")
                                  (else ""))
                            (current-time-string)))))))

    (define (diff-no-select old new . rest)
      ;; "Compare the OLD and NEW file/buffer. ..."
      (let ((switches (and (pair? rest) (car rest)))
            (no-async (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (buf (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                      (car (cddr rest)))))
        (if (not (bufferp new)) (set! new (expand-file-name new)))
        (if (not (bufferp old)) (set! old (expand-file-name old)))
        (or switches (set! switches (*diff-switches*))) ; default
        (set! switches (ensure-list switches))
        (or buf (set! buf (get-buffer-create "*Diff*")))
        (diff-check-labels)
        (let* ((old-alt (diff-file-local-copy old))
               (new-alt (diff-file-local-copy new))
               (command
                (mapconcat identity
                           (append
                            (list (*diff-command*))
                            ;; Use explicitly specified switches
                            switches
                            (map shell-quote-argument
                                 (append
                                  (or (and (or old-alt new-alt)
                                           (eq? diff-use-labels #t)
                                           (list "--label"
                                                 (if (string? old) old
                                                     (prin1-to-string old))
                                                 "--label"
                                                 (if (string? new) new
                                                     (prin1-to-string new))))
                                      '())
                                  (list (or old-alt old)
                                        (or new-alt new)))))
                           " "))
               (thisdir (default-directory)))
          (with-current-buffer buf
            (set!buffer-read-only (current-buffer) #t)
            (buffer-disable-undo (current-buffer))
            (parameterize ((*inhibit-read-only* #t))
              (erase-buffer))
            (buffer-enable-undo (current-buffer))
            ((*diff-mode-function*))
            (set-buffer-local-value!
             (current-buffer) 'revert-buffer-function
             (lambda (ignore-auto noconfirm)
               (diff-no-select old new switches no-async (current-buffer))))
            (set!buffer-default-directory (current-buffer) thisdir)
            (set-buffer-local-value! (current-buffer) 'diff-default-directory
                                     (default-directory))
            (parameterize ((*inhibit-read-only* #t))
              (insert command "\n"))
            (with-file-modes #o600
              (if (and (not no-async) #t) ; `(fboundp 'make-process)`
                  (call-with-buffer-local
                   'default-directory (temporary-file-directory)
                   (lambda ()
                     (let ((proc (start-process
                                  "Diff" buf shell-file-name
                                  shell-command-switch command)))
                       (set-process-filter proc diff-process-filter)
                       (set-process-sentinel
                        proc (lambda (proc msg)
                               (with-current-buffer (process-buffer proc)
                                 (diff-sentinel
                                  (process-exit-status proc)
                                  old-alt new-alt)))))))
                  ;; Async processes aren't available.
                  (call-with-buffer-local
                   'default-directory (temporary-file-directory)
                   (lambda ()
                     (parameterize ((*inhibit-read-only* #t))
                       (diff-sentinel
                        (call-process shell-file-name #f buf #f
                                      shell-command-switch command)
                        old-alt new-alt)))))))
          buf)))

    (define (diff-process-filter proc string)
      (with-current-buffer (process-buffer proc)
        (let ((moving (= (point) (process-mark proc))))
          (save-excursion
            ;; Insert the text, advancing the process marker.
            (goto-char (process-mark proc))
            (parameterize ((*inhibit-read-only* #t))
              (insert string))
            (set-marker (process-mark proc) (point)))
          (if moving (goto-char (process-mark proc))))))

    (define-command (diff old new . rest)
      "Find and display the differences between OLD and NEW files.
When called interactively, read NEW, then the OLD file (defaulting to
its newest backup), using the minibuffer; with a prefix argument,
prompt for diff switches."
      (interactive
       (let* ((newf (if (and (buffer-file-name)
                             (file-exists-p (buffer-file-name)))
                        (read-file-name
                         (format-prompt "Diff new file"
                                        (file-name-nondirectory
                                         (buffer-file-name)))
                         #f (buffer-file-name) #t)
                        (read-file-name "Diff new file: " #f #f #t)))
              (oldf (file-newest-backup newf)))
         (set! oldf
               (if (and oldf (file-exists-p oldf))
                   (read-file-name
                    (format-prompt "Diff original file"
                                   (file-name-nondirectory oldf))
                    (file-name-directory oldf) oldf #t)
                   (read-file-name "Diff original file: "
                                   (file-name-directory newf) #f #t)))
         (list oldf newf (diff-switches))))
      (let ((switches (and (pair? rest) (car rest)))
            (no-async (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (display-buffer (diff-no-select old new switches no-async))))

    (define (diff-buffer-with-file . rest)
      ;; "View the differences between BUFFER and its associated file."
      (let ((buf (get-buffer (or (and (pair? rest) (car rest))
                                 (current-buffer)))))
        (with-current-buffer (or (buffer-base-buffer buf) buf)
          (if (not (buffer-file-name))
              (error "Buffer is not visiting a file"))
          (diff (buffer-file-name) (current-buffer) #f 'noasync))))

    (define (diff-buffers old new . rest)
      ;; "Find and display the differences between OLD and NEW buffers."
      (let ((switches (and (pair? rest) (car rest)))
            (no-async (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (diff (get-buffer old) (get-buffer new) switches no-async)))

    (define (diff-backup file . rest)
      ;; "Diff this file with its backup file or vice versa. ..."
      (let ((switches (and (pair? rest) (car rest)))
            (bak #f) (ori #f))
        (if (backup-file-name-p file)
            (begin (set! bak file)
                   (set! ori (file-name-sans-versions file)))
            (begin (set! bak (or (diff-latest-backup-file file)
                                 (error "No backup found for ~a" file)))
                   (set! ori file)))
        (diff bak ori switches)))

    (define (diff-latest-backup-file fn)
      ;; "Return the latest existing backup of file FN, or nil."
      (let ((handler (find-file-name-handler fn 'diff-latest-backup-file)))
        (if handler
            (handler 'diff-latest-backup-file fn)
            (file-newest-backup fn))))

    (define (diff-file-local-copy file-or-buf)
      ;; "Like `file-local-copy' but also supports a buffer as the
      ;; argument."
      (if (bufferp file-or-buf)
          (with-current-buffer file-or-buf
            (let ((tempfile (make-temp-file "buffer-content-")))
              (parameterize ((*coding-system-for-write*
                              (if diff--coding-system-for-buffer
                                  diff--coding-system-for-buffer
                                  (*coding-system-for-write*))))
                (if (*diff-entire-buffers*)
                    (write-region #f #f tempfile #f 'nomessage)
                    (write-region (point-min) (point-max) tempfile #f
                                  'nomessage)))
              tempfile))
          (file-local-copy file-or-buf)))

    (define (diff-check-labels . rest)
      ;; "Check whether `diff-command' understands the \"--label\"
      ;; option."
      (let ((force (and (pair? rest) (car rest))))
        (if (not (or force (eq? 'check diff-use-labels)))
            diff-use-labels
            (begin
              (set! diff-use-labels
                    (with-temp-buffer
                      (if (guard (e (else #f))
                            (call-process (*diff-command*) #f #t #f
                                          "--help"))
                          (if (search-backward "--label" #f #t) #t #f)
                          #f)))
              diff-use-labels))))))
