(define-library (schemacs vc ediff-ptch)
  ;; GNU Emacs's `lisp/vc/ediff-ptch.el' (Emacs 31.1) - **tranche 1**:
  ;; the options, the patch scanner (`ediff-map-patch-buffer' and its
  ;; regexp), the prompt readers and `ediff-get-patch-buffer', and the
  ;; diagnostics shower.
  ;;
  ;; **What is not here yet, in the file's order**: `ediff-fixup-patch-map'
  ;; (`:258'), `ediff-dispatch-file-patching-job' (`:575'),
  ;; `ediff-patch-buffer-internal' (`:602'), `ediff-patch-file-internal'
  ;; (`:668') and `ediff-multi-patch-internal' (`:831'). Everything they
  ;; need exists - `call-process-region', `rename-file', `getenv'/`setenv',
  ;; `ediff-exec-process', ediff-mult's meta-list and prepare/show
  ;; functions, ediff.scm's `ediff-find-file'/`ediff-buffers-internal' -
  ;; and the sizes above are the resume.
  ;;
  ;; **Departures**: `diff-file-junk-re' is a constant here - it is
  ;; `diff-mode.el''s and that library is not ported, so its value is the
  ;; one a running Emacs answered. `ediff-test-patch-utility' runs at load
  ;; as the C's defcustom initializer does. The `(boundp
  ;; 'buffer-file-coding-system)' test of `ediff-patch-file-internal' is
  ;; for the resume.
  (import
    (scheme base)
    (only (guile) parameterize)
    (only (schemacs custom) define-custom)
    (only (guile) parameterize)
    (only (schemacs coding) *coding-system-for-write*)
    (only (schemacs core syntax-macros) while-e)
    (only (schemacs buffer) current-buffer *current-buffer* get-buffer
          get-buffer-create buffer-file-name set!buffer-file-name
          buffer-modified-p set-buffer-modified-p buffer-name
          default-directory set!buffer-default-directory
          set-buffer-local-value! rename-buffer bury-buffer
          call-with-buffer-local with-current-buffer)
    (only (schemacs editfns) point point-min point-max goto-char eobp
          insert buffer-substring buffer-string message format
          format-message insert-buffer-substring save-excursion)
    (only (schemacs cmds) forward-char)
    (only (schemacs files) null-device read-file-name y-or-n-p
          find-file-noselect write-region set-visited-file-name
          delete-file file-truename buffer-file-coding-system)
    (only (schemacs fileio) expand-file-name file-directory-p
          file-exists-p file-name-directory file-name-nondirectory
          file-name-as-directory file-name-absolute-p
          set-visited-file-modtime rename-file)
    (only (schemacs fns) nreverse string-equal concat mapc mapcar %length)
    
    (only (schemacs search) re-search-forward re-search-backward
          save-match-data regexp-quote string-match string-match-p match-beginning match-end)
    (only (schemacs marker) make-marker move-marker)
    (only (schemacs window) save-window-excursion other-window
          pop-to-buffer display-buffer switch-to-buffer
          switch-to-buffer-other-window get-buffer-window)
    (only (schemacs frame) set-window-buffer! window-live-p select-window)
    (only (schemacs minibuffer) read-buffer format-prompt)
    (only (schemacs keyboard) sit-for)
    (only (schemacs command) define-command)
    (only (schemacs subr) shell-quote-argument user-error)
    (only (schemacs env) getenv setenv)
    (only (schemacs xdisp) file-remote-p)
    (only (schemacs dispnew) ding)
    (only (schemacs callproc) call-process call-process-region
          shell-command-switch)
    (only (schemacs vc ediff-init)
          ediff-defvar-local ediff-buffer-live-p ediff-with-current-buffer
          ediff-msg-buffer ediff-buffer-A ediff-buffer-B)
    (only (schemacs vc ediff-util) ediff-other-buffer ediff-make-temp-file
          ediff-unique-buffer-name ediff-maybe-checkout)
    (only (schemacs vc ediff-diff) *ediff-unique-buffer-name-function*
          ediff-shell)
    (only (schemacs vc ediff-wind) ediff-get-visible-buffer-window
          ediff-window-A ediff-window-B)
    (only (schemacs vc ediff-mult) ediff-make-new-meta-list-element
          ediff-get-session-objA ediff-get-session-objA-name
          ediff-prepare-meta-buffer ediff-make-new-meta-list-header
          ediff-filegroup-action ediff-redraw-directory-group-buffer
          ediff-show-meta-buffer ediff-patch-file-form-meta
          set!ediff-session-action-function set!ediff-meta-patchbufer)
    (only (schemacs vc ediff)
          *ediff--startup-hook* *ediff--magic-file-name* *ediff-use-last-dir*
          ediff-find-file ediff-buffers-internal ediff-set-read-only-in-buf-A
          ediff--buffer-file-name
          *ediff-extra-last-dir-setter*
          *ediff-last-dir-patch-value-function*
          *ediff-patch-default-directory-value-function*
          *ediff-get-patch-buffer-function*
          *ediff-dispatch-file-patching-job-function*
          *ediff-patch-buffer-internal-function*)
    (only (schemacs help) substitute-command-keys with-output-to-temp-buffer)
    (only (schemacs print) princ *standard-output*)
    (only (schemacs simple) fundamental-mode))
  (export ediff-patch-program ediff-patch-options *ediff-last-dir-patch*
          ediff-default-backup-extension ediff-backup-extension
          ediff-backup-specs ediff-patch-default-directory
          ediff-context-diff-label-regexp diff-file-junk-re
          ediff-file-name-sans-prefix ediff-count-matches
          ediff-map-patch-buffer ediff-fixup-patch-map ediff-show-patch-diagnostics
          ediff-dispatch-file-patching-job ediff-patch-buffer-internal
          ediff-patch-file-internal ediff-multi-patch-internal
          ediff-patchbufer ediff-patch-diagnostics set!ediff-patchbufer
          set!ediff-patch-diagnostics ediff-patch-map set!ediff-patch-map
          ediff-test-patch-utility ediff-file-name-sans-prefix
          ediff-count-matches ediff-map-patch-buffer
          ediff-show-patch-diagnostics ediff-prompt-for-patch-file
          ediff-prompt-for-patch-buffer ediff-get-patch-buffer
          ediff-patch-return-code-ok)
  (begin

    (define-custom ediff-patch-program "patch"
      "Name of the program that applies patches.
It is recommended to use GNU-compatible versions."
      :type 'string)

    (define-custom ediff-patch-options "-f"
      "Options to pass to ediff-patch-program.

Note: the `-b' option should be specified in `ediff-backup-specs'.

It is recommended to pass the `-f' option to the patch program, so it won't ask
questions.  However, some implementations don't accept this option, in which
case the default value for this variable should be changed."
      :type 'string)

    (define *ediff-last-dir-patch* #f)
    ;; ^ `(defvar ediff-last-dir-patch nil ...)': a plain variable, and
    ;; ediff.scm/ediff.el read the name by symbol in one place
    ;; (`ediff-find-file' takes it as LAST-DIR), so it goes through that
    ;; library's dispatch there.

    ;; the default backup extension
    (define ediff-default-backup-extension ".orig")

    (define-custom ediff-backup-extension ediff-default-backup-extension
      "Backup extension used by the patch program.
See also `ediff-backup-specs'."
      :type 'string)

    (define (ediff-test-patch-utility)
      (guard (e (else 'traditional))
        (cond ((eqv? 0 (call-process (ediff-patch-program) #f #f #f
                                     "-z." "-b"))
               'gnu)
              ((eqv? 0 (call-process (ediff-patch-program) #f #f #f "-b"))
               'posix)
              (else 'traditional))))

    (define-custom ediff-backup-specs
      (let ((type (ediff-test-patch-utility)))
        (cond ((eq? type 'gnu)
               ;; GNU `patch' v. >= 2.2
               (format "-z%s -b" (ediff-backup-extension)))
              ((eq? type 'posix)
               ;; POSIX `patch' -- extension must be ".orig"
               (ediff-backup-extension ediff-default-backup-extension)
               "-b")
              (else
               ;; traditional `patch'
               (format "-b %s" (ediff-backup-extension)))))
      "Backup directives to pass to the patch program.
Ediff requires that the old version of the file (before applying the patch)
be saved in a file named `the-patch-file.extension'."
      :type 'string)

    (define-custom ediff-patch-default-directory #f
      "Default directory to look for patches."
      :type '(choice (const nil) string))

    ;; diff-mode.el's, not ported; the value a running Emacs 31.1 answered.
    (define diff-file-junk-re
      "Index: \\|Prereq: \\|=\\{20,\\}\\|diff \\|index \\|deleted file\\|new\\(?: file\\)?\\|old mode\\|=== modified file")

    (define-custom ediff-context-diff-label-regexp
      (let ((stuff "\\([^ \t\n]+\\)"))
        (concat "\\("    ; context diff 2-liner
                "^\\*\\*\\* +" stuff "[^*]+\n--- +" stuff
                "\\|"    ; unified format diff 2-liner
                "^--- +" stuff ".*\n\\+\\+\\+ +" stuff
                "\\)"))
      "Regexp matching filename 2-liners at the start of each context diff."
      :type 'regexp)

    (ediff-defvar-local ediff-patchbufer #f)
    (ediff-defvar-local ediff-patch-diagnostics #f)
    (ediff-defvar-local ediff-patch-map #f)

    ;; strip prefix from filename; returns /null/... if it cannot
    (define (ediff-file-name-sans-prefix filename prefix)
      (if prefix
          (save-match-data
           (if (string-match (concat "^" (if (string? prefix)
                                             (regexp-quote prefix)
                                             ""))
                             filename)
               (substring filename (match-end 0))
               (concat "/null/" filename)))
          filename))

    ;; no longer used
    (define (ediff-count-matches regexp buf)
      (ediff-with-current-buffer
          buf
        (lambda ()
        (let ((count 0) (opoint #f))
          (save-excursion
            (goto-char (point-min))
            (while-e (and (not (eobp))
                          (begin
                            (set! opoint (point))
                            (re-search-forward regexp #f #t)))
              (if (= opoint (point))
                  (forward-char 1)
                  (set! count (+ count 1)))))
          count))))

    ;; Scan BUF (which is supposed to contain a patch) and make the map
    ;; ((nil nil filename-spec1 marker1 marker2) ...).
    (define (ediff-map-patch-buffer buf)
      (ediff-with-current-buffer
          buf
        (lambda ()
        (let ((count 0)
              (mark1 (make-marker))
              (mark1-end (point-min))
              (possible-file-names (cons null-device null-device))
              (mark2 #f) (mark2-end #f) (filenames #f)
              (beg1 #f) (beg2 #f) (end1 #f) (end2 #f)
              (patch-map '()) (opoint #f))
          (move-marker mark1 (point-min))
          (save-excursion
            (goto-char (point-min))
            (set! opoint (point))
            (while-e (and (not (eobp))
                          (re-search-forward
                           (ediff-context-diff-label-regexp) #f #t))
              (if (= opoint (point))
                  (forward-char 1) ; ensure progress towards the end
                  (begin
                    (set! mark2 (move-marker (make-marker)
                                             (match-beginning 0)))
                    (set! mark2-end (match-end 0))
                    (set! beg1 (or (match-beginning 2) (match-beginning 4)))
                    (set! end1 (or (match-end 2) (match-end 4)))
                    (set! beg2 (or (match-beginning 3) (match-beginning 5)))
                    (set! end2 (or (match-end 3) (match-end 5)))
                    ;; possible-file-names holds the new file names until
                    ;; the old file name is inserted in the patch map
                    (set! possible-file-names
                          (cons (if (and beg1 end1)
                                    (buffer-substring beg1 end1)
                                    null-device)
                                (if (and beg2 end2)
                                    (buffer-substring beg2 end2)
                                    null-device)))
                    ;; Remove file junk (Bug#26084).
                    (while-e (re-search-backward
                              (concat "^\\(?:" diff-file-junk-re "\\)")
                              mark1-end #t)
                      (move-marker mark2 (match-beginning 0)))
                    (goto-char mark2-end)
                    (if filenames
                        (set! patch-map
                              (cons (ediff-make-new-meta-list-element
                                     filenames mark1 mark2)
                                    patch-map)))
                    (set! mark1 mark2)
                    (set! mark1-end mark2-end)
                    (set! filenames possible-file-names)))
              (set! opoint (point))
              (set! count (+ count 1))))
          (set! mark2 (make-marker))
          (move-marker mark2 (point-max))
          (set! patch-map (cons (ediff-make-new-meta-list-element
                                 possible-file-names mark1 mark2)
                                patch-map))
          (set!ediff-patch-map (nreverse patch-map))
          count))))

    ;;----------------------------------------------------------------
    ;; Fixing up the target file names in the patch map
    ;;----------------------------------------------------------------

    (define (ediff-fixup-patch-map filename)
      (set! filename (expand-file-name filename))
      (let ((actual-dir (if (file-directory-p filename)
                            ;; directory part of filename
                            (file-name-as-directory filename)
                            (file-name-directory filename)))
            (multi-patch-p (pair? (cdr (ediff-patch-map))))
            ;; In case 2 files are possible patch targets, the user will
            ;; be offered to choose file1 or file2. In a multifile patch,
            ;; if the user chooses 1 or 2, this choice is preserved to
            ;; decide future alternatives.
            (chosen-alternative #f))

        ;; chop off base-dirs
        (mapc
         (lambda (session-info)
           (let* ((proposed-file-names
                   ;; Filename-spec is objA; it is represented as
                   ;; (file1 . file2).
                   (ediff-get-session-objA-name session-info))
                  ;; base-dir1 is the dir part of the 1st file in the patch
                  (base-dir1
                   (or (file-name-directory (car proposed-file-names))
                       ""))
                  ;; directory part of the 2nd file in the patch
                  (base-dir2
                   (or (file-name-directory (cdr proposed-file-names))
                       "")))
             ;; If both base-dir1 and base-dir2 are relative and exist,
             ;; assume that these dirs lead to the actual files starting
             ;; at the present directory. So, we don't strip these
             ;; relative dirs from the file names. This is a heuristic
             ;; intended to improve guessing
             (call-with-buffer-local
              'default-directory (file-name-directory filename)
              (lambda ()
                (if (not (or (file-name-absolute-p base-dir1)
                             (file-name-absolute-p base-dir2)))
                    (if (and (file-exists-p base-dir1)
                             (file-exists-p base-dir2))
                        (begin
                          (set! base-dir1 "")
                          (set! base-dir2 ""))
                        ;; Strip possible source/destination prefixes
                        ;; such as a/ and b/ from dir names.
                        (save-match-data
                          (let ((m1 (if (string-match "^[^/]+/" base-dir1)
                                        (cons (substring base-dir1 0 (match-end 0))
                                              (substring base-dir1 (match-end 0)))
                                        #f))
                                (m2 (if (string-match "^[^/]+/" base-dir2)
                                        (cons (substring base-dir2 0 (match-end 0))
                                              (substring base-dir2 (match-end 0)))
                                        #f)))
                            (if (and m1 m2
                                     (file-exists-p (cdr m1))
                                     (file-exists-p (cdr m2)))
                                (begin
                                  (set! base-dir1 (car m1))
                                  (set! base-dir2 (car m2))))))))))
             (if (not (string-equal (car proposed-file-names) null-device))
                 (set-car! proposed-file-names
                           (ediff-file-name-sans-prefix
                            (car proposed-file-names) base-dir1)))
             (if (not (string-equal (cdr proposed-file-names) null-device))
                 (set-cdr! proposed-file-names
                           (ediff-file-name-sans-prefix
                            (cdr proposed-file-names) base-dir2)))))
         (ediff-patch-map))

        ;; take the given file name into account
        (if (not (or (file-directory-p filename)
                     (string-equal null-device filename)))
            (set-car! (ediff-get-session-objA (car (ediff-patch-map)))
                      (cons (file-name-nondirectory filename)
                            (file-name-nondirectory filename))))

        ;; prepend actual-dir
        (mapc
         (lambda (session-info)
           (let ((proposed-file-names
                  (ediff-get-session-objA-name session-info)))
             (if (and (string-match-p "^/null/" (car proposed-file-names))
                      (string-match-p "^/null/" (cdr proposed-file-names)))
                 ;; couldn't intuit the file name to patch, so
                 ;; something is amiss
                 (begin
                   (with-output-to-temp-buffer ediff-msg-buffer
                     (ediff-with-current-buffer (*standard-output*)
                       (lambda () (fundamental-mode)))
                     (princ
                      (format-message
                       "
The patch file contains a context diff for
	%s
	%s
However, Ediff cannot infer the name of the actual file
to be patched on your system.  If you know the correct file name,
please enter it now.

If you don't know and still would like to apply patches to
other files, enter `/dev/null'.
"
                       (substring (car proposed-file-names) 6)
                       (substring (cdr proposed-file-names) 6))))
                   (let ((directory #t)
                         (user-file #f))
                     (while-e directory
                       (set! user-file
                             (read-file-name
                              "Please enter file name: "
                              actual-dir actual-dir #t))
                       (if (not (file-directory-p user-file))
                           (set! directory #f)
                           (begin
                             (set! directory #t)
                             (ding)
                             (message "%s is a directory" user-file)
                             (sit-for 2))))
                     (set-car! (ediff-get-session-objA session-info)
                               (cons user-file user-file))))
                 (begin
                   (set-car!
                    proposed-file-names
                    (expand-file-name
                     (concat actual-dir (car proposed-file-names))))
                   (set-cdr!
                    proposed-file-names
                    (expand-file-name
                     (concat actual-dir (cdr proposed-file-names))))))))
         (ediff-patch-map))
        ;; Check for the existing files in each pair and discard the
        ;; nonexistent ones. If both exist, ask the user.
        (mapcar
         (lambda (session-info)
           (let* ((file1 (car (ediff-get-session-objA-name session-info)))
                  (file2 (cdr (ediff-get-session-objA-name session-info)))
                  (session-file-object
                   (ediff-get-session-objA session-info))
                  (f1-exists (file-exists-p file1))
                  (f2-exists (file-exists-p file2)))
             (cond
              ((and
                ;; The patch program prefers the shortest file as the
                ;; patch target. However, this is a questionable
                ;; heuristic. In an interactive program, like ediff, we
                ;; can offer the user a choice.
                (not f1-exists)
                f2-exists)
               ;; replace file-pair with the winning file2
               (set-car! session-file-object file2))
              ((and (not f2-exists) f1-exists)
               ;; replace file-pair with the winning file1
               (set-car! session-file-object file1))
              ((and f1-exists f2-exists
                    (string-equal file1 file2))
               (set-car! session-file-object file1))
              ((and f1-exists f2-exists (eqv? chosen-alternative 1))
               (set-car! session-file-object file1))
              ((and f1-exists f2-exists (eqv? chosen-alternative 2))
               (set-car! session-file-object file2))
              ((and f1-exists f2-exists)
               (with-output-to-temp-buffer ediff-msg-buffer
                 (ediff-with-current-buffer (*standard-output*)
                   (lambda () (fundamental-mode)))
                 (with-current-buffer (*standard-output*)
                   (insert (format-message
                            (substitute-command-keys "
Ediff has inferred that
	%s
	%s
are two possible targets for applying the patch.
Both files seem to be plausible alternatives.

Please advise:
    Type \\`y' to use %s as the target;
    Type \\`n' to use %s as the target.
")
                            file1 file2 file1 file2))))
               (set-car! session-file-object
                         (if (y-or-n-p (format "Use %s ? " file1))
                             (begin
                               (set! chosen-alternative 1)
                               file1)
                             (begin
                               (set! chosen-alternative 2)
                               file2))))
              (f2-exists (set-car! session-file-object file2))
              (f1-exists (set-car! session-file-object file1))
              (else
               ;; TODO: Often for multi-patches the file doesn't exist
               ;; because the directory part is wrong ...
               (with-output-to-temp-buffer ediff-msg-buffer
                 (ediff-with-current-buffer (*standard-output*)
                   (lambda () (fundamental-mode)))
                 (princ "\nEdiff has inferred that")
                 (if (string-equal file1 file2)
                     (princ (format "
	%s
is assumed to be %s target for this %spatch.  However, this file does not exist."
                                    file1
                                    (if multi-patch-p "one" "the")
                                    (if multi-patch-p "multi-" "")))
                     (princ (format "
	%s
	%s
are two possible targets for this %spatch.  However, these files do not exist."
                                    file1 file2 (if multi-patch-p "multi-" ""))))
                 (princ "
\nPlease enter an alternative patch target ...\n"))
               (if (and (string-equal file1 file2)
                        (y-or-n-p (format "Create %s?" file1)))
                   (write-region (point-min) (point-min) file1))
               (let ((directory #t)
                     (target #f))
                 (while-e directory
                   (set! target (read-file-name
                                 "Please enter a patch target: "
                                 actual-dir actual-dir #t))
                   (if (not (file-directory-p target))
                       (set! directory #f)
                       (begin
                         (ding)
                         (message "%s is a directory" target)
                         (sit-for 2))))
                 (set-car! session-file-object target))))))
         (ediff-patch-map))))

    (define-command (ediff-show-patch-diagnostics)
      (interactive '())
      (cond ((window-live-p (ediff-window-A))
             (set-window-buffer! (ediff-window-A) (ediff-patch-diagnostics)))
            ((window-live-p (ediff-window-B))
             (set-window-buffer! (ediff-window-B) (ediff-patch-diagnostics)))
            (else (display-buffer (ediff-patch-diagnostics) 'not-this-window))))

    ;; prompt for file, get the buffer
    (define (ediff-prompt-for-patch-file)
      (let ((dir (cond ((*ediff-use-last-dir*) *ediff-last-dir-patch*)
                       ((ediff-patch-default-directory))
                       (else (default-directory))))
            (patch-file-name #f))
        (set! patch-file-name
              (read-file-name
               (format-prompt "Patch is in file"
                              (and (buffer-file-name)
                                   (string-equal
                                    (expand-file-name dir)
                                    (file-name-directory (buffer-file-name)))
                                   (file-name-nondirectory
                                    (buffer-file-name))))
               dir (buffer-file-name) 'must-match))
        (if (file-directory-p patch-file-name)
            (error "Patch file cannot be a directory: %s" patch-file-name)
            (find-file-noselect patch-file-name))))

    ;; Try current buffer, then the other window's buffer. Else, give up.
    (define (ediff-prompt-for-patch-buffer)
      (get-buffer
       (read-buffer
        "Buffer that holds the patch: "
        (cond ((save-excursion
                 (goto-char (point-min))
                 (re-search-forward (ediff-context-diff-label-regexp) #f #t))
               (current-buffer))
              ((save-window-excursion
                 (other-window 1)
                 (save-excursion
                   (goto-char (point-min))
                   (and (re-search-forward
                         (ediff-context-diff-label-regexp) #f #t)
                        (current-buffer)))))
              ((save-window-excursion
                 (other-window -1)
                 (save-excursion
                   (goto-char (point-min))
                   (and (re-search-forward
                         (ediff-context-diff-label-regexp) #f #t)
                        (current-buffer)))))
              (else (ediff-other-buffer (current-buffer))))
        'must-match)))

    (define (ediff-get-patch-buffer . rest)
      ;; "Obtain patch buffer."
      (let ((arg (and (pair? rest) (car rest)))
            (patch-buf (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (cond ((ediff-buffer-live-p patch-buf) #t)
              ;; even prefix arg: patch in buffer
              ((and (integer? arg) (even? arg))
               (set! patch-buf (ediff-prompt-for-patch-buffer)))
              ;; odd prefix arg: get patch from a file
              ((and (integer? arg) (odd? arg))
               (set! patch-buf (ediff-prompt-for-patch-file)))
              (else
               (set! patch-buf
                     (if (y-or-n-p "Is the patch already in a buffer? ")
                         (ediff-prompt-for-patch-buffer)
                         (ediff-prompt-for-patch-file)))))

        (ediff-with-current-buffer
            patch-buf
          (lambda ()
            (goto-char (point-min))
            (or (ediff-get-visible-buffer-window patch-buf)
                (begin
                  (pop-to-buffer patch-buf 'other-window)
                  ;; `(previous-window)' is a window.c DEFUN this tree
                  ;; does not port; from the window pop-to-buffer
                  ;; selected, `other-window -1' is the same window.
                  (other-window -1)))))
        (ediff-map-patch-buffer patch-buf)
        patch-buf))

    ;; Dispatch the right patch file function: regular or meta-level,
    ;; depending on how many patches are in the patch file.
    ;; At present, there is no support for meta-level patches.
    ;; Should return either the ctl buffer or the meta-buffer
    (define (ediff-dispatch-file-patching-job patch-buf filename . rest)
      (let ((startup-hooks (and (pair? rest) (car rest))))
        (ediff-with-current-buffer
            patch-buf
          (lambda ()
            ;; relativize names in the patch with respect to source-file
            (ediff-fixup-patch-map filename)
            (let ((m (ediff-patch-map)))
              (if (< (%length m) 2)
                  (ediff-patch-file-internal
                   patch-buf
                   (if (and (pair? m)
                            (not (string-match-p
                                  (concat "^" null-device)
                                  ;; this is the file to patch
                                  (ediff-get-session-objA-name (car m))))
                            (> (%length
                                (ediff-get-session-objA-name (car m)))
                               1))
                       (ediff-get-session-objA-name (car m))
                       filename)
                   startup-hooks)
                  (ediff-multi-patch-internal patch-buf startup-hooks)))))))

    ;; When patching a buffer, never change the orig file.  Instead,
    ;; create a new buffer, ***_patched, even if the buff visits a file.
    ;; Users who want to actually patch the buffer should use
    ;; `ediff-patch-file', not `ediff-patch-buffer'.
    (define (ediff-patch-buffer-internal patch-buf buf-to-patch-name . rest)
      (let* ((startup-hooks (and (pair? rest) (car rest)))
             (buf-to-patch (get-buffer buf-to-patch-name))
             (visited-file (if buf-to-patch (buffer-file-name buf-to-patch) #f))
             (buf-mod-status (buffer-modified-p buf-to-patch))
             (multifile-patch-p
              (> (%length
                  (ediff-with-current-buffer
                      patch-buf
                    (lambda () (ediff-patch-map))))
                 1))
             (default-dir #f) (file-name #f) (ctl-buf #f))
        (if multifile-patch-p
            (error "To apply multi-file patches, please use `ediff-patch-file'"))
        ;; create a temp file to patch
        (with-current-buffer buf-to-patch
          (set! default-dir (default-directory))
          (set! file-name (ediff-make-temp-file buf-to-patch))
          ;; temporarily switch visited file name, if any
          (set-visited-file-name file-name)
          ;; don't create auto-save file, if buff was visiting a file
          (if (not visited-file)
              (set-buffer-local-value! (current-buffer)
                                       'buffer-auto-save-file-name #f))
          ;; don't confuse the user with a new bufname
          (rename-buffer buf-to-patch-name)
          (set-buffer-modified-p #f)
          (set-visited-file-modtime) ; sync buffer and temp file
          (set!buffer-default-directory (current-buffer) default-dir))
        ;; dispatch a patch function
        (set! ctl-buf (ediff-dispatch-file-patching-job
                       patch-buf file-name startup-hooks))
        (ediff-with-current-buffer
            ctl-buf
          (lambda ()
            (delete-file (buffer-file-name (ediff-buffer-A)))
            (delete-file (buffer-file-name (ediff-buffer-B)))
            (ediff-with-current-buffer
                (ediff-buffer-A)
              (lambda ()
                (if default-dir
                    (set!buffer-default-directory (current-buffer) default-dir))
                (set-visited-file-name visited-file) ; visited-file might be #f
                (rename-buffer buf-to-patch-name)
                (set-buffer-modified-p buf-mod-status)))
            (ediff-with-current-buffer
                (ediff-buffer-B)
              (lambda ()
                (set-buffer-local-value! (current-buffer)
                                         'buffer-auto-save-file-name #f)
                (if default-dir
                    (set!buffer-default-directory (current-buffer) default-dir))
                (set-visited-file-name #f)
                (rename-buffer ((*ediff-unique-buffer-name-function*)
                                (concat buf-to-patch-name "_patched") ""))
                (set-buffer-modified-p #t)))))))

    ;; Traditional patch has weird return codes. GNU and Posix return 1
    ;; if some hunks failed and 2 in case of trouble; 0 is a good code in
    ;; all cases. We'll do the conservative thing.
    (define (ediff-patch-return-code-ok code)
      (eqv? code 0))

    ;; `ediff-patch-file-internal' (`ediff-ptch.el:668')
    (define (ediff-patch-file-internal patch-buf source-filename . rest)
      (let ((startup-hooks (and (pair? rest) (car rest))))
        (set! source-filename (expand-file-name source-filename))
        (let* ((patch-diagnostics (get-buffer-create "*ediff patch diagnostics*"))
               ;; ediff-find-file may use a temp file to do the patch so,
               ;; we save source-filename and true-source-filename as a
               ;; var that initially is source-filename but may be
               ;; changed to a temp file for the purpose of patching.
               (true-source-filename source-filename)
               (target-filename source-filename)
               (target-buf #f) (buf-to-patch #f) (magic-file-name #f)
               (patch-return-code #f) (ctl-buf #f) (backup-style #f)
               (aux-wind #f))
          (if (string-match-p "V" (ediff-patch-options))
              (error "Ediff doesn't take the -V option in `ediff-patch-options'--sorry"))

          ;; Make a temp file, if source-filename has a magic file name
          ;; handler (or if it is handled via auto-mode-alist and similar
          ;; magic). Check if there is a buffer visiting source-filename
          ;; and if they are in sync; arrange for the deletion of temp
          ;; file.
          (set! buf-to-patch
                (ediff-find-file true-source-filename 'ediff-last-dir-patch))
          (set! startup-hooks (*ediff--startup-hook*))

          ;; Check if source file name has triggered black magic, such as
          ;; file name handlers or auto mode alist, and make a note of it.
          (set! magic-file-name
                (with-current-buffer buf-to-patch
                  *ediff--magic-file-name*))

          ;; Checkout orig file, if necessary, so that the patched file
          ;; could be checked back in.
          (ediff-maybe-checkout buf-to-patch)

          (ediff-with-current-buffer
              patch-diagnostics
            (lambda ()
              (insert-buffer-substring patch-buf)
              (message "Applying patch ... ")
              ;; fix environment for gnu patch, so it won't make
              ;; numbered extensions
              (set! backup-style (getenv "VERSION_CONTROL"))
              (setenv "VERSION_CONTROL" #f)
              (parameterize ((*coding-system-for-write*
                              (and buf-to-patch
                                   (buffer-file-coding-system buf-to-patch))))
                (set! patch-return-code
                      (call-process-region
                       (point-min) (point-max)
                       (ediff-shell)
                       #t   ; delete region (which contains the patch)
                       #t   ; insert output (patch diagnostics) here
                       #f   ; don't redisplay
                       shell-command-switch ; usually -c
                       (format "%s %s %s %s"
                               (shell-quote-argument (ediff-patch-program))
                               (ediff-patch-options)
                               (ediff-backup-specs)
                               (shell-quote-argument
                                (ediff--buffer-file-name buf-to-patch))))))
              ;; restore environment for gnu patch
              (setenv "VERSION_CONTROL" backup-style)))

          (message "Applying patch ... done")
          (message "")

          (switch-to-buffer patch-diagnostics)
          (sit-for 0) ; synchronize - let the user see diagnostics

          (if (not (and (ediff-patch-return-code-ok patch-return-code)
                        (file-exists-p
                         (concat (ediff--buffer-file-name buf-to-patch)
                                 (ediff-backup-extension)))))
              (begin
                (with-output-to-temp-buffer ediff-msg-buffer
                  (ediff-with-current-buffer
                      (*standard-output*)
                    (lambda () (fundamental-mode)))
                  (princ (format-message
                          "Patch program has failed due to a bad patch file,
it couldn't apply all hunks, OR
it couldn't create the backup for the file being patched.

The former could be caused by a corrupt patch file or because the %S
program doesn't understand the format of the patch file in use.

The second problem might be due to an incompatibility among these settings:
    ediff-patch-program    = %S             ediff-patch-options    = %S
    ediff-backup-extension = %S             ediff-backup-specs     = %S

See Ediff manual for more details on these variables.
In particular, check the documentation for `ediff-backup-specs'.

In any of the above cases, Ediff doesn't compare files automatically.
However, if the patch was applied partially and the backup file was created,
you can still examine the changes via M-x ediff-files"
                          (ediff-patch-program)
                          (ediff-patch-program)
                          (ediff-patch-options)
                          (ediff-backup-extension)
                          (ediff-backup-specs))))
                (ding 1)
                (if (set! aux-wind (get-buffer-window ediff-msg-buffer))
                    (begin
                      (select-window aux-wind)
                      (goto-char (point-max))))
                (switch-to-buffer-other-window patch-diagnostics)
                (user-error "Patch appears to have failed")))

          ;; If black magic is involved, apply patch to a temp copy of
          ;; the file. Otherwise, apply patch to the orig copy. If patch
          ;; is applied to temp copy, we name the result old-name_patched
          ;; for local files and temp-copy_patched for remote files. The
          ;; orig file name isn't changed, and the temp copy of the
          ;; original is later deleted. Without magic, the original file
          ;; is renamed (usually into old-name_orig) and the result of
          ;; patching will have the same name as the original.
          (if (not magic-file-name)
              (with-current-buffer buf-to-patch
                (set-visited-file-name
                 (concat source-filename (ediff-backup-extension)))
                (set-buffer-modified-p #f))
              ;; Black magic in effect. If orig file was remote, put the
              ;; patched file in the temp directory. If orig file is
              ;; local, put the patched file in the directory of the
              ;; orig file.
              (begin
                (set! target-filename
                      (concat
                       (if (file-remote-p (file-truename source-filename))
                           magic-file-name
                           source-filename)
                       "_patched"))
                (rename-file magic-file-name target-filename #t)
                ;; arrange that the temp copy of orig will be deleted
                (rename-file (concat magic-file-name
                                     (ediff-backup-extension))
                             magic-file-name #t)))

          ;; make orig buffer read-only
          (set! startup-hooks
                (cons ediff-set-read-only-in-buf-A (or startup-hooks '())))

          ;; set up a buf for the patched file
          (set! target-buf (find-file-noselect target-filename))

          (set! ctl-buf
                (ediff-buffers-internal
                 buf-to-patch target-buf #f
                 startup-hooks 'epatch))
          (ediff-with-current-buffer
              ctl-buf
            (lambda ()
              (set!ediff-patchbufer patch-buf)
              (set!ediff-patch-diagnostics patch-diagnostics)))
          (bury-buffer patch-diagnostics)
          (message (substitute-command-keys
                    "Type \\`P', if you need to see patch diagnostics"))
          ctl-buf)))

    ;; `ediff-multi-patch-internal' (`ediff-ptch.el:831')
    (define (ediff-multi-patch-internal patch-buf . rest)
      (let ((startup-hooks (and (pair? rest) (car rest)))
            (meta-buf #f))
        ;; this sets various vars in the meta buffer inside
        ;; ediff-prepare-meta-buffer
        (set! startup-hooks
              (cons (lambda ()
                      ;; tell what to do if the user clicks on a session
                      ;; record
                      (set!ediff-session-action-function
                       ediff-patch-file-form-meta)
                      (set!ediff-meta-patchbufer patch-buf))
                    (or startup-hooks '())))
        (set! meta-buf
              (ediff-prepare-meta-buffer
               ediff-filegroup-action
               (ediff-with-current-buffer
                   patch-buf
                 (lambda ()
                   (cons (ediff-make-new-meta-list-header
                          #f                      ; regexp
                          (format "%S" patch-buf) ; obj A
                          #f #f                   ; objects B,C
                          #f                      ; merge-auto-store-dir
                          #f)                     ; comparison-func
                         (ediff-patch-map))))
               "*Ediff Session Group Panel"
               ediff-redraw-directory-group-buffer
               'ediff-multifile-patch
               startup-hooks))
        (ediff-show-meta-buffer meta-buf)))

    ;;----------------------------------------------------------------
    ;; The seams this library fills as it loads
    ;;----------------------------------------------------------------
    (*ediff-extra-last-dir-setter*
     (lambda (symbol value)
       (if (eq? symbol 'ediff-last-dir-patch)
           (set! *ediff-last-dir-patch* value))))
    (*ediff-last-dir-patch-value-function*
     (lambda () *ediff-last-dir-patch*))
    (*ediff-patch-default-directory-value-function*
     (lambda () (ediff-patch-default-directory)))
    (*ediff-get-patch-buffer-function* ediff-get-patch-buffer)
    (*ediff-dispatch-file-patching-job-function*
     ediff-dispatch-file-patching-job)
    (*ediff-patch-buffer-internal-function* ediff-patch-buffer-internal))

)
