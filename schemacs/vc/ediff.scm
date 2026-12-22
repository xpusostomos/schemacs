(define-library (schemacs vc ediff)
  ;; GNU Emacs's `lisp/vc/ediff.el' (Emacs 31.1) - **tranche 1**: the
  ;; file and buffer comparison commands, the merge commands that run on
  ;; the same machinery, and `ediff-version'.
  ;;
  ;; **What is not here yet, with what each waits on** - the rest of the
  ;; file, in its order: the directory and file-group commands
  ;; (`ediff-directories', `ediff-directory-revisions', the merge-
  ;; directories family; they are ediff-mult's machinery), the
  ;; region/window comparison commands (`ediff-regions-wordwise/linewise',
  ;; `ediff-windows-wordwise/linewise'),
  ;; the revision commands
  ;; (`ediff-revision'; vc is not ported), the patch commands
  ;; (`ediff-patch-file/buffer'; ediff-ptch is its own file),
  ;; `ediff-documentation' (Info is not ported), and the eight
  ;; command-line `*-command' functions (they need
  ;; `command-line-args-left', which startup.el declares and this tree
  ;; does not carry).
  ;;
  ;; **Departures.** `ediff-version' is a function and a string in Emacs
  ;; (Lisp-2); the string is `ediff-version-number' here. `(set
  ;; LAST-DIR ...)' in `ediff-find-file' writes one of five plain
  ;; variables by symbol, and `%set-ediff-last-dir!' is that set's
  ;; dispatch. `*ediff--startup-hook*' is a parameter (Emacs `let`-binds
  ;; it), and `ediff-merge-on-startup' is passed as the procedure it is
  ;; rather than as a symbol for `mapc' to `funcall'. The interactive
  ;; specs' `(add-to-history 'file-name-history ...)' is this tree's
  ;; history record (`%ediff-add-file-name-history!').
  (import
    (scheme base)
    (only (guile) parameterize)
    (only (schemacs buffer) get-buffer get-buffer-create buffer-file-name
          buffer-live-p buffer-modified-p set-buffer-modified-p
          buffer-name current-buffer *current-buffer* with-current-buffer
          set-buffer set!buffer-read-only default-directory)
    (only (schemacs editfns) message goto-char point-min point-max widen
          format point region-beginning region-end eobp save-excursion)
    (only (schemacs files) find-file-noselect file-truename
          backup-file-name-p insert-file-contents delete-file
          read-file-name find-file y-or-n-p save-buffer)
    (only (schemacs fileio) file-readable-p expand-file-name
          file-name-directory file-name-nondirectory file-directory-p
          file-exists-p)
    (only (schemacs fns) nth elt nconc string-equal concat)
    (only (schemacs cmds) beginning-of-line end-of-line forward-char)
    (only (schemacs marker) make-marker move-marker)
    (only (schemacs frame) window-buffer window-start selected-window
          select-window window-live-p display-mouse-p)
    (only (schemacs xdisp) window-end)
    (only (schemacs keyboard) sit-for)
    (only (schemacs subr) add-hook run-hooks user-error add-to-history)
    (only (schemacs window) other-window save-window-excursion)
    (only (schemacs minibuffer) read-buffer read-string format-prompt
          file-name-history history-entries set!history-entries)
    (only (schemacs command) called-interactively? define-command
          call-interactively define-alias prefix-numeric-value
          current-prefix-arg)
    (only (schemacs custom) define-custom)
    (only (schemacs buffer) major-mode)
    (only (schemacs dired) dired-get-filename dired-get-marked-files)
    (only (schemacs vc ediff-init)
          ediff-with-current-buffer ediff-buffer-A ediff-buffer-B
          ediff-buffer-C ediff-buffer-live-p ediff-job-name
          ediff-3way-comparison-job ediff-abbreviate-file-name
          ediff-version-control-package ediff-get-next-window
          ediff-tmp-buffer)
    (only (schemacs vc ediff-diff) ediff-wordify ediff-copy-to-buffer)
    (only (schemacs vc ediff-wind) ediff-get-window-by-clicking)
    (only (schemacs vc ediff-util)
          ediff-setup ediff-read-file-name ediff-make-temp-file
          ediff-verify-file-buffer ediff-other-buffer
          ediff-file-compressed-p *ediff-version-function*
          ediff-clone-buffer-for-region-comparison
          ediff-clone-buffer-for-window-comparison
          ediff-make-bullet-proof-overlay
          *ediff-regions-internal-function*)
    (only (schemacs vc ediff-merg) ediff-do-merge))
  (export ediff-version ediff-version-number ediff-files ediff3
          ediff-files3 ediff-buffers ebuffers ediff-buffers3 ebuffers3
          ediff-merge ediff-merge-files ediff-merge-files-with-ancestor
          ediff-merge-with-ancestor ediff-merge-buffers
          ediff-merge-buffers-with-ancestor ediff-merge-on-startup
          ediff-files-internal ediff-buffers-internal ediff-find-file
          ediff-windows-wordwise ediff-windows-linewise ediff-windows
          ediff-regions-wordwise ediff-regions-linewise
          ediff-regions-internal
          ediff--buffer-file-name ediff-set-read-only-in-buf-A
          ediff-get-default-file-name ediff-patch-file ediff-patch-buffer
          epatch epatch-buffer
          ediff-revision erevision ediff-merge-revisions
          ediff-merge-revisions-with-ancestor ediff-load-version-control
          *ediff-version-control-internal-functions*
          *ediff-load-version-control-function*
          *ediff-get-patch-buffer-function*
          *ediff-dispatch-file-patching-job-function*
          *ediff-patch-buffer-internal-function*
          *ediff-last-dir-patch-value-function*
          *ediff-patch-default-directory-value-function*
          *ediff-extra-last-dir-setter*
          *ediff-use-last-dir* *ediff-last-dir-A* *ediff-last-dir-B*
          *ediff-last-dir-C* *ediff-last-dir-ancestor*
          *ediff-last-merge-autostore-dir* *ediff--startup-hook*
          *ediff--magic-file-name*)
  (begin

    (define ediff-version-number "2.81.6")
    ;; ^ `(defconst ediff-version "2.81.6" ...)' (`ediff.el:9'), renamed
    ;; because the function of that name keeps Emacs's name (Lisp-1).

    (define-custom *ediff-use-last-dir* #f
      "If t, Ediff will use previous directory as default when reading file name."
      :type 'boolean)

    ;; Last directory used by an Ediff command for file-A/B/C and the
    ;; ancestor, and as the output directory for merge. These are
    ;; plain variables in Emacs and nothing `let`-binds them, so they are
    ;; plain here too; `ediff-find-file' writes one *by symbol*, which is
    ;; what the dispatch below is for.
    (define *ediff-last-dir-A* #f)
    (define *ediff-last-dir-B* #f)
    (define *ediff-last-dir-C* #f)
    (define *ediff-last-dir-ancestor* #f)
    (define *ediff-last-merge-autostore-dir* #f)

    ;; The function `%set-ediff-last-dir!' calls for a last-dir symbol
    ;; whose variable lives in a library above this one (a departure:
    ;; Emacs's `set' needs no such indirection, but a Scheme binding of
    ;; another library cannot be written from here). ediff-ptch.scm
    ;; installs it for `ediff-last-dir-patch'.
    (define *ediff-extra-last-dir-setter* (make-parameter #f))

    (define (%set-ediff-last-dir! symbol value)
      (cond ((eq? symbol 'ediff-last-dir-A) (set! *ediff-last-dir-A* value))
            ((eq? symbol 'ediff-last-dir-B) (set! *ediff-last-dir-B* value))
            ((eq? symbol 'ediff-last-dir-C) (set! *ediff-last-dir-C* value))
            ((eq? symbol 'ediff-last-dir-ancestor)
             (set! *ediff-last-dir-ancestor* value))
            ((eq? symbol 'ediff-last-merge-autostore-dir)
             (set! *ediff-last-merge-autostore-dir* value))
            (else
             ;; A variable another library owns - `ediff-last-dir-patch'
             ;; is ediff-ptch.el's - is set through the function that
             ;; library installs. Emacs's `set' reaches any symbol.
             (let ((f (*ediff-extra-last-dir-setter*)))
               (if f (f symbol value))))))

    ;; The function `%set-ediff-last-dir!' calls for a last-dir symbol
    ;; whose variable lives in a library above this one (a departure:
    ;; Emacs's `set' needs no such indirection, but a Scheme binding of
    ;; another library cannot be written from here).


    ;; Emacs `let`-binds `ediff--startup-hook' around a comparison.
    (define *ediff--startup-hook* (make-parameter '()))

    (define (%ediff-add-file-name-history! file)
      ;; `(add-to-history 'file-name-history FILE)' - the tree's history
      ;; is a record, and its entries are set through the record.
      (set!history-entries
       file-name-history
       (add-to-history (history-entries file-name-history) file)))

    ;; Used as a startup hook to set `_orig' patch file read-only.
    (define (ediff-set-read-only-in-buf-A)
      (ediff-with-current-buffer
          (ediff-buffer-A)
        (lambda () (set!buffer-read-only (current-buffer) #t))))

    ;; Return a plausible default for ediff's first file: in dired, the
    ;; file number FILENO (or 0) in the list (all-selected-files,
    ;; filename under the cursor), directories ignored; otherwise
    ;; DEFAULT, or the current buffer's file's nondirectory.
    (define (ediff-get-default-file-name . rest)
      (let ((default (and (pair? rest) (car rest)))
            (fileno (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (cond ((eq? (major-mode) 'dired-mode)
               (let ((current (dired-get-filename #f 'no-error))
                     (marked (guard (e (else '()))
                               (dired-get-marked-files 'no-dir)))
                     (aux-list '()) (choices '()) (result #f))
                 (unless (integer? fileno) (set! fileno 0))
                 (if (string? default)
                     (set! aux-list (cons default aux-list)))
                 (if (and (string? current) (not (file-directory-p current)))
                     (set! aux-list (cons current aux-list)))
                 (set! choices (nconc marked aux-list))
                 (set! result (elt choices fileno))
                 (or result default)))
              ((string? default) default)
              ((buffer-file-name (current-buffer))
               (file-name-nondirectory
                (buffer-file-name (current-buffer))))
              (else #f))))

    ;; Compare files/buffers

    (define-command (ediff-files file-A file-B . rest)
      ;; "Run Ediff on a pair of files, FILE-A and FILE-B."
      (interactive
       (let* ((dir-A (if (*ediff-use-last-dir*)
                         *ediff-last-dir-A*
                         (default-directory)))
              (f (ediff-read-file-name
                  "File A to compare" dir-A
                  (ediff-get-default-file-name) 'no-dirs))
              (dir-B (if (*ediff-use-last-dir*)
                         *ediff-last-dir-B*
                         (file-name-directory f))))
         (list f
               (ediff-read-file-name
                "File B to compare" dir-B
                (begin
                  (%ediff-add-file-name-history!
                   (ediff-abbreviate-file-name
                    (expand-file-name (file-name-nondirectory f) dir-B)))
                  (ediff-get-default-file-name f 1))))))
      (let ((startup-hooks (and (pair? rest) (car rest))))
        (ediff-files-internal
         file-A
         (if (file-directory-p file-B)
             (expand-file-name (file-name-nondirectory file-A) file-B)
             file-B)
         #f ; file-C
         startup-hooks
         'ediff-files)))

    (define-command (ediff-files3 file-A file-B file-C . rest)
      ;; "Run Ediff on three files, FILE-A, FILE-B, and FILE-C."
      (interactive
       (let* ((dir-A (if (*ediff-use-last-dir*)
                         *ediff-last-dir-A*
                         (default-directory)))
              (f (ediff-read-file-name
                  "File A to compare" dir-A
                  (ediff-get-default-file-name) 'no-dirs))
              (dir-B (if (*ediff-use-last-dir*)
                         *ediff-last-dir-B*
                         (file-name-directory f)))
              (ff (ediff-read-file-name
                   "File B to compare" dir-B
                   (begin
                     (%ediff-add-file-name-history!
                      (ediff-abbreviate-file-name
                       (expand-file-name (file-name-nondirectory f) dir-B)))
                     (ediff-get-default-file-name f 1))))
              (dir-C (if (*ediff-use-last-dir*)
                         *ediff-last-dir-C*
                         (file-name-directory ff))))
         (list f ff
               (ediff-read-file-name
                "File C to compare" dir-C
                (begin
                  (%ediff-add-file-name-history!
                   (ediff-abbreviate-file-name
                    (expand-file-name (file-name-nondirectory ff) dir-C)))
                  (ediff-get-default-file-name ff 2))))))
      (let ((startup-hooks (and (pair? rest) (car rest))))
        (ediff-files-internal
         file-A
         (if (file-directory-p file-B)
             (expand-file-name (file-name-nondirectory file-A) file-B)
             file-B)
         file-C
         startup-hooks
         'ediff-files3)))

    (define-alias ediff3 ediff-files3)

    (define *ediff--magic-file-name* #f)
    ;; ^ `(defvar-local ediff--magic-file-name nil ...)': one comparison
    ;; at a time runs `ediff-find-file', and the value is read straight
    ;; after it by `ediff--buffer-file-name'; a plain variable is the
    ;; same fact without a buffer slot nothing else reads.

    (define (ediff-find-file file . rest)
      ;; "Visit FILE and arrange its buffer to Ediff's liking."
      (let* ((last-dir (and (pair? rest) (car rest)))
             (file-magic (or (ediff-file-compressed-p file)
                             #f)) ; `file-remote-p' is nil for everything
             (temp-file-name-prefix (file-name-nondirectory file)))
        (cond ((not (file-readable-p file))
               (user-error "File `%s' does not exist or is not readable"
                           file))
              ((file-directory-p file)
               (user-error "File `%s' is a directory" file)))

        ;; some of the commands, below, require full file name
        (set! file (expand-file-name file))

        ;; Record the directory of the file
        (if last-dir
            (%set-ediff-last-dir!
             last-dir (expand-file-name (file-name-directory file))))

        ;; Setup the buffer
        (with-current-buffer
            (find-file-noselect file)
          (widen)                       ; Make sure the entire file is seen
          (set! *ediff--magic-file-name* #f)
          (cond (file-magic ; a file-name handler's temp file
                 (ediff-verify-file-buffer 'magic)
                 (let ((file
                        (ediff-make-temp-file (current-buffer)
                                              temp-file-name-prefix)))
                   (add-hook *ediff--startup-hook*
                             (lambda () (delete-file file)))
                   (set! *ediff--magic-file-name* file)))
                ;; file processed via auto-mode-alist, a la uncompress.el
                ((not (string-equal (file-truename file)
                                    (file-truename (buffer-file-name))))
                 (let ((file
                        (ediff-make-temp-file (current-buffer)
                                              temp-file-name-prefix)))
                   (add-hook *ediff--startup-hook*
                             (lambda () (delete-file file)))
                   (set! *ediff--magic-file-name* file)))
                (else ; plain file---just check that the file matches
                 (ediff-verify-file-buffer)))
          (current-buffer))))

    (define (ediff--buffer-file-name buf)
      (when buf
        (with-current-buffer
            buf
          (or *ediff--magic-file-name* (buffer-file-name)))))

    ;; MERGE-BUFFER-FILE is the file to be associated with the merge buffer
    (define (ediff-files-internal file-A file-B file-C startup-hooks job-name
                                  . rest)
      (let ((merge-buffer-file (and (pair? rest) (car rest))))
        (if (string-equal file-A file-B)
            (error "Files A and B are the same"))
        (if (string? file-C)
            (or (and (string-equal file-A file-C)
                     (error "Files A and C are the same"))
                (and (string-equal file-B file-C)
                     (error "Files B and C are the same"))))
        (parameterize ((*ediff--startup-hook* startup-hooks))
          (let ((buf-A #f) (buf-B #f) (buf-C #f))

            (message "Reading file %s ... " file-A)
            (set! buf-A (ediff-find-file file-A 'ediff-last-dir-A))
            (message "Reading file %s ... " file-B)
            (set! buf-B (ediff-find-file file-B 'ediff-last-dir-B))
            (when (string? file-C)
              (message "Reading file %s ... " file-C)
              (set! buf-C
                    (ediff-find-file
                     file-C
                     (if (eq? job-name 'ediff-merge-files-with-ancestor)
                         'ediff-last-dir-ancestor
                         'ediff-last-dir-C))))
            (ediff-setup buf-A (ediff--buffer-file-name buf-A)
                         buf-B (ediff--buffer-file-name buf-B)
                         buf-C (ediff--buffer-file-name buf-C)
                         (*ediff--startup-hook*)
                         (list (cons 'ediff-job-name job-name))
                         merge-buffer-file)))))

    (define-alias ediff ediff-files)

    (define-command (ediff-buffers buffer-A buffer-B . rest)
      ;; "Run Ediff on a pair of buffers, BUFFER-A and BUFFER-B."
      (interactive
       (let* ((bf (read-buffer "Buffer A to compare: "
                               (ediff-other-buffer "") #t)))
         (list bf
               (read-buffer
                "Buffer B to compare: "
                (begin
                  ;; realign buffers so that two visible bufs will be at
                  ;; the top
                  (save-window-excursion (other-window 1))
                  (ediff-other-buffer bf))
                #t))))
      (let ((startup-hooks (and (pair? rest) (car rest)))
            (job-name (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (or job-name (set! job-name 'ediff-buffers))
        (ediff-buffers-internal buffer-A buffer-B #f startup-hooks job-name)))

    (define-alias ebuffers ediff-buffers)

    (define-command (ediff-buffers3 buffer-A buffer-B buffer-C . rest)
      ;; "Run Ediff on three buffers, BUFFER-A, BUFFER-B, and BUFFER-C."
      (interactive
       (let* ((bf (read-buffer "Buffer A to compare: "
                               (ediff-other-buffer "") #t))
              (bff (read-buffer
                    "Buffer B to compare: "
                    (begin
                      (save-window-excursion (other-window 1))
                      (ediff-other-buffer bf))
                    #t)))
         (list bf bff
               (read-buffer
                "Buffer C to compare: "
                (begin
                  (save-window-excursion (other-window 1))
                  (ediff-other-buffer (list bf bff)))
                #t))))
      (let ((startup-hooks (and (pair? rest) (car rest)))
            (job-name (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (or job-name (set! job-name 'ediff-buffers3))
        (ediff-buffers-internal buffer-A buffer-B buffer-C startup-hooks
                                job-name)))

    (define-alias ebuffers3 ediff-buffers3)

    ;; MERGE-BUFFER-FILE is the file to be associated with the merge buffer
    (define (ediff-buffers-internal buf-A buf-B buf-C startup-hooks job-name
                                    . rest)
      (let ((merge-buffer-file (and (pair? rest) (car rest))))
        (let* ((buf-A-file-name (buffer-file-name (get-buffer buf-A)))
               (buf-B-file-name (buffer-file-name (get-buffer buf-B)))
               (buf-C-is-alive (ediff-buffer-live-p buf-C))
               ;; the C's own slip: B's file name for C. Kept, as the C
               ;; has it (`ediff.el:490').
               (buf-C-file-name (if buf-C-is-alive
                                    (buffer-file-name (get-buffer buf-B))
                                    #f))
               (file-A #f) (file-B #f) (file-C #f))
          (dynamic-wind
            (lambda () #f)
            (lambda ()
              (if (not (ediff-buffer-live-p buf-A))
                  (user-error "Buffer %S doesn't exist" buf-A))
              (if (not (ediff-buffer-live-p buf-B))
                  (user-error "Buffer %S doesn't exist" buf-B))
              (let ((ediff-job-name job-name))
                (if (and (ediff-3way-comparison-job)
                         (not buf-C-is-alive))
                    (user-error "Buffer %S doesn't exist" buf-C)))
              (if (string? buf-A-file-name)
                  (set! buf-A-file-name
                        (file-name-nondirectory buf-A-file-name)))
              (if (string? buf-B-file-name)
                  (set! buf-B-file-name
                        (file-name-nondirectory buf-B-file-name)))
              (if (string? buf-C-file-name)
                  (set! buf-C-file-name
                        (file-name-nondirectory buf-C-file-name)))

              (set! file-A (ediff-make-temp-file buf-A buf-A-file-name))
              (set! file-B (ediff-make-temp-file buf-B buf-B-file-name))
              (if buf-C-is-alive
                  (set! file-C (ediff-make-temp-file buf-C buf-C-file-name)))

              (ediff-setup (get-buffer buf-A) file-A
                           (get-buffer buf-B) file-B
                           (if buf-C-is-alive (get-buffer buf-C) #f)
                           file-C
                           (cons (lambda ()
                                   (delete-file file-A)
                                   (delete-file file-B)
                                   (if (string? file-C) (delete-file file-C)))
                                 (or startup-hooks '()))
                           (list (cons 'ediff-job-name job-name))
                           merge-buffer-file))
            (lambda ()
              (if (and (string? file-A) (file-exists-p file-A))
                  (delete-file file-A))
              (if (and (string? file-B) (file-exists-p file-B))
                  (delete-file file-B))
              (if (and (string? file-C) (file-exists-p file-C))
                  (delete-file file-C)))))))

    ;; Compare regions and windows (`ediff.el:912'-`:1131')

    (define-command (ediff-windows-wordwise dumb-mode . rest)
      "Compare WIND-A and WIND-B, which are selected by clicking, wordwise.
This compares the portions of text visible in each of the two windows.
With prefix argument, DUMB-MODE, or on a non-graphical display, works as
follows:
If WIND-A is nil, use selected window.
If WIND-B is nil, use window next to WIND-A.
STARTUP-HOOKS is a list of functions that Emacs calls without
arguments after setting up the Ediff buffers."
      (interactive (list (current-prefix-arg)))
      (ediff-windows dumb-mode
                     (and (pair? rest) (car rest))
                     (and (pair? rest) (pair? (cdr rest)) (cadr rest))
                     (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                          (car (cddr rest)))
                     'ediff-windows-wordwise 'word-mode))

    (define-command (ediff-windows-linewise dumb-mode . rest)
      "Compare WIND-A and WIND-B, which are selected by clicking, linewise.
This compares the portions of text visible in each of the two windows.
With prefix argument, DUMB-MODE, or on a non-graphical display, works as
follows:
If WIND-A is nil, use selected window.
If WIND-B is nil, use window next to WIND-A.
STARTUP-HOOKS is a list of functions that Emacs calls without
arguments after setting up the Ediff buffers."
      (interactive (list (current-prefix-arg)))
      (ediff-windows dumb-mode
                     (and (pair? rest) (car rest))
                     (and (pair? rest) (pair? (cdr rest)) (cadr rest))
                     (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                          (car (cddr rest)))
                     'ediff-windows-linewise #f))

    ;; Compare visible portions of text in WIND-A and WIND-B, which are
    ;; selected by clicking.
    ;; With prefix argument, DUMB-MODE, or on a non-graphical display,
    ;; works as follows:
    ;; If WIND-A is nil, use selected window.
    ;; If WIND-B is nil, use window next to WIND-A.
    (define (ediff-windows dumb-mode wind-A wind-B startup-hooks job-name
                           word-mode)
      (if (or dumb-mode (not (display-mouse-p)))
          (begin
            (set! wind-A (ediff-get-next-window wind-A #f))
            (set! wind-B (ediff-get-next-window wind-B wind-A)))
          (begin
            (set! wind-A (ediff-get-window-by-clicking wind-A #f 1))
            (set! wind-B (ediff-get-window-by-clicking wind-B wind-A 2))))

      (let ((buffer-A (window-buffer wind-A))
            (buffer-B (window-buffer wind-B))
            (beg-A #f) (end-A #f) (beg-B #f) (end-B #f))
        (save-excursion
          (save-window-excursion
            (sit-for 0) ; sync before using window-start/end -- a precaution
            (select-window wind-A)
            (set! beg-A (window-start wind-A))
            (set! end-A (window-end wind-A))
            (select-window wind-B)
            (set! beg-B (window-start wind-B))
            (set! end-B (window-end wind-B))))
        (set! buffer-A
              (ediff-clone-buffer-for-window-comparison
               buffer-A wind-A "-Window.A-"))
        (set! buffer-B
              (ediff-clone-buffer-for-window-comparison
               buffer-B wind-B "-Window.B-"))
        (ediff-regions-internal
         buffer-A beg-A end-A buffer-B beg-B end-B
         startup-hooks job-name word-mode #f)))

    (define-command (ediff-regions-wordwise buffer-A buffer-B . rest)
      "Run Ediff on a pair of regions in specified buffers.
BUFFER-A and BUFFER-B are the buffers to be compared.
Regions (i.e., point and mark) can be set in advance or marked interactively.
This function might be slow for large regions.  If you find it slow,
use `ediff-regions-linewise' instead.
STARTUP-HOOKS is a list of functions that Emacs calls without
arguments after setting up the Ediff buffers."
      (interactive
       (let (bf)
         (list (begin
                 (set! bf (read-buffer "Region A's buffer: "
                                       (ediff-other-buffer "") #t))
                 bf)
               (read-buffer "Region B's buffer: "
                            (begin
                              ;; realign buffers so that two visible bufs will be
                              ;; at the top
                              (save-window-excursion (other-window 1))
                              (ediff-other-buffer bf))
                            #t))))
      (let ((startup-hooks (and (pair? rest) (car rest))))
        (if (not (ediff-buffer-live-p buffer-A))
            (user-error "Buffer %S doesn't exist" buffer-A))
        (if (not (ediff-buffer-live-p buffer-B))
            (user-error "Buffer %S doesn't exist" buffer-B))

        (let ((buffer-A
               (ediff-clone-buffer-for-region-comparison buffer-A "-Region.A-"))
              (buffer-B
               (ediff-clone-buffer-for-region-comparison buffer-B "-Region.B-"))
              (reg-A-beg #f) (reg-A-end #f) (reg-B-beg #f) (reg-B-end #f))
          (with-current-buffer buffer-A
            (set! reg-A-beg (region-beginning))
            (set! reg-A-end (region-end))
            (set-buffer buffer-B)
            (set! reg-B-beg (region-beginning))
            (set! reg-B-end (region-end)))

          (ediff-regions-internal
           (get-buffer buffer-A) reg-A-beg reg-A-end
           (get-buffer buffer-B) reg-B-beg reg-B-end
           startup-hooks 'ediff-regions-wordwise 'word-mode #f))))

    (define-command (ediff-regions-linewise buffer-A buffer-B . rest)
      "Run Ediff on a pair of regions in specified buffers.
BUFFER-A and BUFFER-B are the buffers to be compared.
Regions (i.e., point and mark) can be set in advance or marked interactively.
Each region is enlarged to contain full lines.
This function is effective for large regions, over 100-200
lines.  For small regions, use `ediff-regions-wordwise'.
STARTUP-HOOKS is a list of functions that Emacs calls without
arguments after setting up the Ediff buffers."
      (interactive
       (let (bf)
         (list (begin
                 (set! bf (read-buffer "Region A's buffer: "
                                       (ediff-other-buffer "") #t))
                 bf)
               (read-buffer "Region B's buffer: "
                            (begin
                              ;; realign buffers so that two visible bufs will be
                              ;; at the top
                              (save-window-excursion (other-window 1))
                              (ediff-other-buffer bf))
                            #t))))
      (let ((startup-hooks (and (pair? rest) (car rest))))
        (if (not (ediff-buffer-live-p buffer-A))
            (user-error "Buffer %S doesn't exist" buffer-A))
        (if (not (ediff-buffer-live-p buffer-B))
            (user-error "Buffer %S doesn't exist" buffer-B))

        (let ((buffer-A
               (ediff-clone-buffer-for-region-comparison buffer-A "-Region.A-"))
              (buffer-B
               (ediff-clone-buffer-for-region-comparison buffer-B "-Region.B-"))
              (reg-A-beg #f) (reg-A-end #f) (reg-B-beg #f) (reg-B-end #f))
          (with-current-buffer buffer-A
            (set! reg-A-beg (region-beginning))
            (set! reg-A-end (region-end))
            ;; enlarge the region to hold full lines
            (goto-char reg-A-beg)
            (beginning-of-line)
            (set! reg-A-beg (point))
            (goto-char reg-A-end)
            (end-of-line)
            (or (eobp) (forward-char)) ; include the newline char
            (set! reg-A-end (point))

            (set-buffer buffer-B)
            (set! reg-B-beg (region-beginning))
            (set! reg-B-end (region-end))
            ;; enlarge the region to hold full lines
            (goto-char reg-B-beg)
            (beginning-of-line)
            (set! reg-B-beg (point))
            (goto-char reg-B-end)
            (end-of-line)
            (or (eobp) (forward-char)) ; include the newline char
            (set! reg-B-end (point)))

          (ediff-regions-internal
           (get-buffer buffer-A) reg-A-beg reg-A-end
           (get-buffer buffer-B) reg-B-beg reg-B-end
           startup-hooks 'ediff-regions-linewise #f #f))))

    ;; compare region beg-A to end-A of buffer-A
    ;; to regions beg-B -- end-B in buffer-B.
    (define (ediff-regions-internal buffer-A beg-A end-A buffer-B beg-B end-B
                                    startup-hooks job-name word-mode
                                    setup-parameters)
      (let ((tmp-buffer (get-buffer-create ediff-tmp-buffer))
            (overl-A #f) (overl-B #f)
            (file-A #f) (file-B #f))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            ;; in case beg/end-A/B aren't markers--make them into markers
            (ediff-with-current-buffer
                buffer-A
              (lambda ()
                (set! beg-A (move-marker (make-marker) beg-A))
                (set! end-A (move-marker (make-marker) end-A))))
            (ediff-with-current-buffer
                buffer-B
              (lambda ()
                (set! beg-B (move-marker (make-marker) beg-B))
                (set! end-B (move-marker (make-marker) end-B))))

            ;; make file-A
            (if word-mode
                (ediff-wordify beg-A end-A buffer-A tmp-buffer)
                (ediff-copy-to-buffer beg-A end-A buffer-A tmp-buffer))
            (set! file-A (ediff-make-temp-file tmp-buffer "regA"))

            ;; make file-B
            (if word-mode
                (ediff-wordify beg-B end-B buffer-B tmp-buffer)
                (ediff-copy-to-buffer beg-B end-B buffer-B tmp-buffer))
            (set! file-B (ediff-make-temp-file tmp-buffer "regB"))

            (set! overl-A (ediff-make-bullet-proof-overlay beg-A end-A buffer-A))
            (set! overl-B (ediff-make-bullet-proof-overlay beg-B end-B buffer-B))
            (ediff-setup buffer-A file-A
                         buffer-B file-B
                         #f #f ; buffer & file C
                         (cons (lambda ()
                                 (delete-file file-A)
                                 (delete-file file-B))
                               (or startup-hooks '()))
                         (append
                          (list (cons 'ediff-word-mode word-mode)
                                (cons 'ediff-narrow-bounds (list overl-A overl-B))
                                (cons 'ediff-job-name job-name))
                          (or setup-parameters '()))))
          (lambda ()
            (if (and (string? file-A) (file-exists-p file-A))
                (delete-file file-A))
            (if (and (string? file-B) (file-exists-p file-B))
                (delete-file file-B))))))

    ;; Merge commands (`ediff.el:1134'-`:1332')


    (define (ediff-merge-on-startup)
      (ediff-do-merge 0)
      ;; Can't remember why this is here, but it may cause the
      ;; automatically merged buffer to be lost. So, keep the buffer
      ;; modified.
      )

    (define-command (ediff-merge-files file-A file-B . rest)
      ;; "Merge two files without ancestor."
      (interactive
       (let* ((dir-A (if (*ediff-use-last-dir*)
                         *ediff-last-dir-A*
                         (default-directory)))
              (f (ediff-read-file-name
                  "File A to merge" dir-A
                  (ediff-get-default-file-name) 'no-dirs))
              (dir-B (if (*ediff-use-last-dir*)
                         *ediff-last-dir-B*
                         (file-name-directory f))))
         (list f
               (ediff-read-file-name
                "File B to merge" dir-B
                (begin
                  (%ediff-add-file-name-history!
                   (ediff-abbreviate-file-name
                    (expand-file-name (file-name-nondirectory f) dir-B)))
                  (ediff-get-default-file-name f 1))))))
      (let ((startup-hooks (and (pair? rest) (car rest)))
            (merge-buffer-file (and (pair? rest) (pair? (cdr rest))
                                    (cadr rest))))
        (set! startup-hooks
              (cons ediff-merge-on-startup (or startup-hooks '())))
        (ediff-files-internal file-A
                              (if (file-directory-p file-B)
                                  (expand-file-name
                                   (file-name-nondirectory file-A) file-B)
                                  file-B)
                              #f ; file-C
                              startup-hooks
                              'ediff-merge-files
                              merge-buffer-file)))

    (define-command (ediff-merge-files-with-ancestor file-A file-B file-ancestor
                                                     . rest)
      ;; "Merge two files with ancestor."
      (interactive
       (let* ((dir-A (if (*ediff-use-last-dir*)
                         *ediff-last-dir-A*
                         (default-directory)))
              (f (ediff-read-file-name
                  "File A to merge" dir-A
                  (ediff-get-default-file-name) 'no-dirs))
              (dir-B (if (*ediff-use-last-dir*)
                         *ediff-last-dir-B*
                         (file-name-directory f)))
              (ff (ediff-read-file-name
                   "File B to merge" dir-B
                   (begin
                     (%ediff-add-file-name-history!
                      (ediff-abbreviate-file-name
                       (expand-file-name (file-name-nondirectory f) dir-B)))
                     (ediff-get-default-file-name f 1))))
              (dir-ancestor (if (*ediff-use-last-dir*)
                                *ediff-last-dir-ancestor*
                                (file-name-directory ff))))
         (list f ff
               (ediff-read-file-name
                "Ancestor file" dir-ancestor
                (begin
                  (%ediff-add-file-name-history!
                   (ediff-abbreviate-file-name
                    (expand-file-name (file-name-nondirectory ff)
                                      dir-ancestor)))
                  (ediff-get-default-file-name ff 2))))))
      (let ((startup-hooks (and (pair? rest) (car rest)))
            (merge-buffer-file (and (pair? rest) (pair? (cdr rest))
                                    (cadr rest))))
        (set! startup-hooks
              (cons ediff-merge-on-startup (or startup-hooks '())))
        (ediff-files-internal file-A
                              (if (file-directory-p file-B)
                                  (expand-file-name
                                   (file-name-nondirectory file-A) file-B)
                                  file-B)
                              file-ancestor
                              startup-hooks
                              'ediff-merge-files-with-ancestor
                              merge-buffer-file)))

    (define-alias ediff-merge-with-ancestor ediff-merge-files-with-ancestor)
    (define-alias ediff-merge ediff-merge-files)

    (define-command (ediff-merge-buffers buffer-A buffer-B . rest)
      ;; "Merge buffers without ancestor."
      (interactive
       (let* ((bf (read-buffer "Buffer A to merge: "
                               (ediff-other-buffer "") #t)))
         (list bf
               (read-buffer
                "Buffer B to merge: "
                (begin
                  (save-window-excursion (other-window 1))
                  (ediff-other-buffer bf))
                #t))))
      (let ((startup-hooks (and (pair? rest) (car rest)))
            (job-name (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (merge-buffer-file (and (pair? rest) (pair? (cdr rest))
                                    (pair? (cddr rest)) (car (cddr rest)))))
        (set! startup-hooks
              (cons ediff-merge-on-startup (or startup-hooks '())))
        (or job-name (set! job-name 'ediff-merge-buffers))
        (ediff-buffers-internal buffer-A buffer-B #f startup-hooks job-name
                                merge-buffer-file)))

    (define-command (ediff-merge-buffers-with-ancestor buffer-A buffer-B
                                                       buffer-ancestor
                                                       . rest)
      ;; "Merge buffers with ancestor."
      (interactive
       (let* ((bf (read-buffer "Buffer A to merge: "
                               (ediff-other-buffer "") #t))
              (bff (read-buffer
                    "Buffer B to merge: "
                    (begin
                      (save-window-excursion (other-window 1))
                      (ediff-other-buffer bf))
                    #t)))
         (list bf bff
               (read-buffer
                "Ancestor buffer: "
                (begin
                  (save-window-excursion (other-window 1))
                  (ediff-other-buffer (list bf bff)))
                #t))))
      (let ((startup-hooks (and (pair? rest) (car rest)))
            (job-name (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (merge-buffer-file (and (pair? rest) (pair? (cdr rest))
                                    (pair? (cddr rest)) (car (cddr rest)))))
        (set! startup-hooks
              (cons ediff-merge-on-startup (or startup-hooks '())))
        (or job-name (set! job-name 'ediff-merge-buffers-with-ancestor))
        (ediff-buffers-internal buffer-A buffer-B buffer-ancestor
                                startup-hooks job-name merge-buffer-file)))

    ;;----------------------------------------------------------------
    ;; Apply patch - `ediff-patch-file' and `ediff-patch-buffer'
    ;; (`ediff.el:1404'-`:1472')
    ;;----------------------------------------------------------------
    ;;
    ;; **The ptch library is reached through seams.** Emacs's commands
    ;; `(require 'ediff-ptch)' inside their bodies, and ediff-ptch.el is
    ;; the library that requires ediff.el - so this file cannot import
    ;; it without a load cycle. Ediff-ptch.scm installs these as it
    ;; loads, the pattern every ediff seam in this tree follows.
    (define (%ediff-ptch-missing name)
      (error "%s is not ported (or ediff-ptch.scm is not loaded)" name))
    (define *ediff-get-patch-buffer-function*
      (make-parameter
       (lambda rest (%ediff-ptch-missing "ediff-get-patch-buffer"))))
    (define *ediff-dispatch-file-patching-job-function*
      (make-parameter
       (lambda rest (%ediff-ptch-missing "ediff-dispatch-file-patching-job"))))
    (define *ediff-patch-buffer-internal-function*
      (make-parameter
       (lambda rest (%ediff-ptch-missing "ediff-patch-buffer-internal"))))
    (define *ediff-last-dir-patch-value-function*
      (make-parameter (lambda () #f)))
    (define *ediff-patch-default-directory-value-function*
      (make-parameter (lambda () #f)))

    ;; `ediff-patch-file' (`ediff.el:1417')
    (define-command (ediff-patch-file . rest)
      "Query for a file name, and then run Ediff by patching that file.
If optional PATCH-BUF is given, use the patch in that buffer
and don't ask the user.
If prefix argument ARG, then: if even argument, assume that the
patch is in a buffer.  If odd -- assume it is in a file."
      (interactive "P")
      (let ((arg (and (pair? rest) (car rest)))
            (patch-buf (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (source-dir #f) (source-file #f))
        (set! patch-buf
              ((*ediff-get-patch-buffer-function*)
               (and arg (prefix-numeric-value arg))
               (and patch-buf (get-buffer patch-buf))))
        (set! source-dir
              (cond ((*ediff-use-last-dir*)
                     ((*ediff-last-dir-patch-value-function*)))
                    ((and (not ((*ediff-patch-default-directory-value-function*)))
                          (buffer-file-name patch-buf))
                     (file-name-directory
                      (expand-file-name (buffer-file-name patch-buf))))
                    (else (default-directory))))
        (set! source-file
              (read-file-name
               "File to patch (directory, if multifile patch): "
               ;; use an explicit initial file
               source-dir #f #f (ediff-get-default-file-name)))
        ((*ediff-dispatch-file-patching-job-function*) patch-buf source-file)))

    ;; `ediff-patch-buffer' (`ediff.el:1448')
    (define-command (ediff-patch-buffer . rest)
      "Run Ediff by patching the buffer specified at prompt.
Without the optional prefix ARG, asks if the patch is in some buffer and
prompts for the buffer or a file, depending on the answer.
With ARG=1, assumes the patch is in a file and prompts for the file.
With ARG=2, assumes the patch is in a buffer and prompts for the buffer.
PATCH-BUF is an optional argument, which specifies the buffer that contains the
patch.  If not given, the user is prompted according to the prefix argument."
      (interactive "P")
      (let ((arg (and (pair? rest) (car rest)))
            (patch-buf (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (set! patch-buf
              ((*ediff-get-patch-buffer-function*)
               (if arg (prefix-numeric-value arg) #f)
               patch-buf))
        ((*ediff-patch-buffer-internal-function*)
         patch-buf
         (read-buffer "Which buffer to patch? " (ediff-other-buffer patch-buf)
                      'require-match))))

    (define-alias epatch ediff-patch-file)
    (define-alias epatch-buffer ediff-patch-buffer)

    ;;----------------------------------------------------------------
    ;; Revisions - `ediff-revision' and the two revision merges
    ;; (`ediff.el:1300'-`:1523')
    ;;----------------------------------------------------------------
    ;;
    ;; **`ediff-load-version-control' loads ediff-vers at run time in
    ;; Emacs**, and ediff-vers requires ediff - so this file cannot
    ;; import it. The loader is a seam ediff-vers installs; until then
    ;; Emacs's "package not found" error is what it says.
    (define *ediff-version-control-internal-functions* (make-parameter '()))
    ;; ^ `(intern (format "ediff-%S-internal" ...))' has no obarray to
    ;; intern into here; ediff-vers registers its four internals by the
    ;; symbol Emacs would intern (a departure with the obarray).
    (define *ediff-load-version-control-function*
      (make-parameter
       (lambda rest
         (user-error "Version control package %s.el not found.  Use vc.el instead"
                     (symbol->string (ediff-version-control-package))))))

    (define (%ediff-call-version-control-internal name args)
      (let ((cell (assq (string->symbol (format "~a" name))
                        (*ediff-version-control-internal-functions*))))
        (if cell
            (apply (cdr cell) args)
            (user-error "Version control function %a is not available"
                        name))))

    (define (ediff-load-version-control . rest)
      ;; "Test if version control package is loaded and load if not. If
      ;; SILENT is non-nil, don't report error if package is not found."
      ((*ediff-load-version-control-function*) (and (pair? rest) (car rest))))

    ;; `ediff-revision' (`ediff.el:1478')
    (define-command (ediff-revision . rest)
      "Run Ediff by comparing versions of a file.
The file is an optional FILE argument or the file entered at the prompt.
Default: the file visited by the current buffer.
Uses `vc.el' or `rcs.el' depending on `ediff-version-control-package'.
STARTUP-HOOKS is a list of functions that Emacs calls without
arguments after setting up the Ediff buffers."
      (interactive "P")
      (let ((file (and (pair? rest) (car rest)))
            (startup-hooks (and (pair? rest) (pair? (cdr rest))
                                (cadr rest))))
        (if (not (string? file))
            (set! file
                  (ediff-read-file-name
                   "Compare revisions for file"
                   (if (*ediff-use-last-dir*)
                       *ediff-last-dir-A*
                       (default-directory))
                   (ediff-get-default-file-name)
                   'no-dirs)))
        (find-file file)
        (if (and (buffer-modified-p)
                 (y-or-n-p (format "Buffer %s is modified.  Save buffer? "
                                   (buffer-name))))
            (save-buffer))
        (let ((rev1 #f) (rev2 #f))
          (set! rev1
                (read-string (format-prompt
                              "Revision 1 to compare"
                              (concat (file-name-nondirectory file)
                                      "'s latest revision"))))
          (set! rev2
                (read-string
                 (format-prompt
                  "Revision 2 to compare"
                  (concat (file-name-nondirectory file)
                          "'s current state"))))
          (ediff-load-version-control)
          (%ediff-call-version-control-internal
           (string-append "ediff-" (symbol->string
                                    (ediff-version-control-package))
                          "-internal")
           (list rev1 rev2 startup-hooks)))))

    (define-alias erevision ediff-revision)

    ;; `ediff-merge-revisions' (`ediff.el:1313')
    (define-command (ediff-merge-revisions . rest)
      "Run Ediff by merging two revisions of a file.
The file is the optional FILE argument or the file visited by the
current buffer.  STARTUP-HOOKS is a list of functions that Emacs
calls without arguments after setting up the Ediff buffers.
MERGE-BUFFER-FILE is the name of the file to be associated with
the merge buffer."
      (interactive '())
      (let ((file (and (pair? rest) (car rest)))
            (startup-hooks (and (pair? rest) (pair? (cdr rest))
                                (cadr rest)))
            (merge-buffer-file (and (pair? rest) (pair? (cdr rest))
                                    (pair? (cddr rest)) (car (cddr rest)))))
        (if (string? file) (find-file file))
        (let ((rev1 #f) (rev2 #f))
          (set! rev1
                (read-string
                 (format-prompt
                  "Version 1 to merge"
                  (concat
                   (if (string? file)
                       (file-name-nondirectory file)
                       "current buffer")
                   "'s working version"))))
          (set! rev2
                (read-string
                 (format-prompt
                  "Version 2 to merge"
                  (if (string? file)
                      (file-name-nondirectory file)
                      "current buffer"))))
          (ediff-load-version-control)
          ;; ancestor-revision=nil
          (%ediff-call-version-control-internal
           (string-append "ediff-" (symbol->string
                                    (ediff-version-control-package))
                          "-merge-internal")
           (list rev1 rev2 #f startup-hooks merge-buffer-file)))))

    ;; `ediff-merge-revisions-with-ancestor' (`ediff.el:1334')
    (define-command (ediff-merge-revisions-with-ancestor . rest)
      "Run Ediff by merging two revisions of a file with a common ancestor.
The file is the optional FILE argument or the file visited by the
current buffer.  STARTUP-HOOKS is a list of functions that Emacs
calls without arguments after setting up the Ediff buffers.
MERGE-BUFFER-FILE is the name of the file to be associated with
the merge buffer."
      (interactive '())
      (let ((file (and (pair? rest) (car rest)))
            (startup-hooks (and (pair? rest) (pair? (cdr rest))
                                (cadr rest)))
            (merge-buffer-file (and (pair? rest) (pair? (cdr rest))
                                    (pair? (cddr rest)) (car (cddr rest)))))
        (if (string? file) (find-file file))
        (let ((rev1 #f) (rev2 #f) (ancestor-rev #f))
          (set! rev1
                (read-string
                 (format-prompt
                  "Version 1 to merge"
                  (concat
                   (if (string? file)
                       (file-name-nondirectory file)
                       "current buffer")
                   "'s working version"))))
          (set! rev2
                (read-string
                 (format-prompt
                  "Version 2 to merge"
                  (if (string? file)
                      (file-name-nondirectory file)
                      "current buffer"))))
          (set! ancestor-rev
                (read-string (format-prompt
                              "Ancestor version"
                              (concat
                               (if (string? file)
                                   (file-name-nondirectory file)
                                   "current buffer")
                               "'s base revision"))))
          (ediff-load-version-control)
          (%ediff-call-version-control-internal
           (string-append "ediff-" (symbol->string
                                    (ediff-version-control-package))
                          "-merge-internal")
           (list rev1 rev2 ancestor-rev startup-hooks merge-buffer-file)))))

    ;; `ediff-version' (`ediff.el:1536')
    (define-command (ediff-version)
      ;; "Return string describing the version of Ediff. When called
      ;; interactively, displays the version."
      (interactive '())
      (if (called-interactively? ediff-version)
          (message "%s" (ediff-version))
          (format "Ediff %s" ediff-version-number)))

    ;; The composition the seam `*ediff-version-function*' was waiting
    ;; for.
    (*ediff-version-function*
     (lambda () (format "Ediff %s" ediff-version-number)))

    ;; `ediff-inferior-compare-regions` in ediff-util calls this through
    ;; its seam - ediff-util is above this library (the `ediff-ptch`
    ;; pattern).
    (*ediff-regions-internal-function* ediff-regions-internal)))
