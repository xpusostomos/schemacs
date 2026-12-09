(define-library (schemacs external magit magit-bisect)
  ;; GNU Magit's `lisp/magit-bisect.el' (Magit 4.7.2), ported whole.
  ;; Upstream: https://github.com/magit/magit
  (export *magit-bisect-show-graph* magit-bisect magit-bisect:--term-old
          magit-bisect:--term-new magit-bisect-start
          magit-bisect-start-read-args magit-bisect-start--assert
          magit-bisect-reset magit-bisect-good magit-bisect-bad
          magit-bisect-mark magit-bisect-skip magit-bisect-run
          magit-git-bisect magit-bisect-in-progress-p magit-bisect-terms
          magit-insert-bisect-output magit-insert-bisect-rest
          magit-insert-bisect-log magit-wash-bisect-log)

  (import
    (scheme base)
    (only (guile) make-parameter)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let))
    (schemacs external llama llama)
    (only (schemacs core syntax-macros) prog1)
    (only (schemacs custom) define-custom)
    (only (schemacs faces) defface)
    (only (schemacs core syntax-macros) push dolist)
    (only (schemacs core pcase) pcase pcase-let)
    (only (schemacs core seq) seq-find)
    (only (schemacs fns) concat mapcar %length)
    (only (schemacs subr) string-prefix-p apply-partially)
    (only (schemacs editfns) insert propertize point point-min point-marker
          goto-char format message)
    (only (schemacs core eieio) oref)
    (only (schemacs core syntax-macros) while-e)
    (only (schemacs fileio) file-exists-p expand-file-name)
    (only (schemacs subr) user-error ignore-errors)
    (only (schemacs editfns) buffer-substring-no-properties)
    (only (schemacs search) string-match re-search-forward)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs files) delete-file with-temp-file)
    (only (schemacs process) process-put process-status process-buffer
          process-exit-status set-process-sentinel)
    (only (schemacs buffer) buffer-live-p)
    (only (schemacs buffer) with-current-buffer)
    (only (schemacs editfns) save-restriction narrow-to-region)
    (only (schemacs files-x) with-connection-local-variables)
    (only (schemacs callproc) shell-file-name shell-command-switch)
    (only (schemacs minibuffer) read-char-choice read-shell-command)
    (only (schemacs command) define-command)
    (only (schemacs transient) transient-define-prefix
          transient-define-argument transient-args transient-arg-value)
    (only (schemacs external magit magit-base)
          magit-confirm magit-bind-match-strings magit-file-lines
          magit-delete-match)
    (only (schemacs external magit magit-section)
          magit-insert-section magit-insert-heading magit-section-at
          magit-region-values magit-wash-sequence)
    (only (schemacs external magit magit-process)
          magit-process-git magit-run-git-async magit-process-sentinel
          magit-this-process)
    (only (schemacs external magit magit-git)
          magit-get-current-branch magit-anything-modified-p
          magit-list-worktrees magit-get-current-branch
          magit-gitdir magit-read-branch-or-commit
          magit-read-other-branch-or-commit magit-merge-base
          magit-git-version>= magit-git-executable magit-git-wash
          magit-abbrev-length magit-with-toplevel magit-rev-ancestor-p)
    (only (schemacs external magit magit-process) magit-run-git)
    (only (schemacs external magit magit-mode)
          magit-refresh magit-repository-local-set magit-repository-local-get
          magit-repository-local-delete)
    (only (schemacs external magit magit-log)
          magit-log-wash-log magit-log-wash-rev
          magit-log-bisect-vis-re magit-log-bisect-log-re)
))

  (begin

    ;;----------------------------------------------------------------
    ;; Options - `:31-46'.
    ;;----------------------------------------------------------------

    (define-custom *magit-bisect-show-graph* #t
      "Whether to use \"--graph\" in the log showing commits yet to be bisected."
      :package-version '(magit . "2.8.0")
      :group 'magit-status
      :type 'boolean)

    (defface 'magit-bisect-good
      '((t :foreground "DarkOliveGreen"))
      "Face for good bisect revisions."
      ':group 'magit-faces)

    (defface 'magit-bisect-skip
      '((t :foreground "DarkGoldenrod"))
      "Face for skipped bisect revisions."
      ':group 'magit-faces)

    (defface 'magit-bisect-bad
      '((t :foreground "IndianRed4"))
      "Face for bad bisect revisions."
      ':group 'magit-faces)

    ;;----------------------------------------------------------------
    ;; Commands - `:50-283'.
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-bisect ()
      "Narrow in on the commit that introduced a bug."
      :man-page "git-bisect"
      #(:class transient-subgroups
        :if-not magit-bisect-in-progress-p
        #("Arguments"
          ("-n" "Don't checkout commits"              "--no-checkout")
          ("-p" "Follow only first parent of a merge" "--first-parent"
           :if (llama magit-git-version>= "2.29"))
          (magit-bisect:--term-old :level 6)
          (magit-bisect:--term-new :level 6))
        #("Actions"
          ("B" "Start"        magit-bisect-start)
          ("s" "Start script" magit-bisect-run)))
      #("Actions"
        :if magit-bisect-in-progress-p
        ("B" "Bad"          magit-bisect-bad)
        ("g" "Good"         magit-bisect-good)
        ("m" "Mark"         magit-bisect-mark :level 6)
        ("k" "Skip"         magit-bisect-skip)
        ("r" "Reset"        magit-bisect-reset)
        ("s" "Run script"   magit-bisect-run)))

    (transient-define-argument magit-bisect:--term-old ()
      :description "Old/good term"
      :class 'transient-option
      :key "=o"
      :argument "--term-old=")

    (transient-define-argument magit-bisect:--term-new ()
      :description "New/bad term"
      :class 'transient-option
      :key "=n"
      :argument "--term-new=")

    (define-command (magit-bisect-start bad good args)
      "Start a bisect session.

Bisecting a bug means to find the commit that introduced it.
This command starts such a bisect session by asking for a known
good and a known bad commit.  To move the session forward use the
other actions from the bisect transient command (\
\\<magit-status-mode-map>\\[magit-bisect])."
      (interactive (if (magit-bisect-in-progress-p)
                       (user-error "Already bisecting")
                       (magit-bisect-start-read-args)))
      (magit-bisect-start--assert bad good args)
      (magit-repository-local-set 'bisect--first-parent
                                  (transient-arg-value "--first-parent" args))
      (magit-git-bisect "start" (list args bad good) #t))

    (define (magit-bisect-start-read-args)
      (let ((args (transient-args 'magit-bisect))
            (revs (magit-region-values '(commit branch) #t)))
        (or (and revs
                 (let ((a (car revs))
                       (b (car (reverse revs))))
                   (cond ((magit-rev-ancestor-p a b) (list b a args))
                         ((magit-rev-ancestor-p b a) (list a b args)))))
            (let ((bad (magit-read-branch-or-commit
                        (format "Start bisect with %s revision"
                                (or (transient-arg-value "--term-new=" args)
                                    "bad")))))
              (list bad
                    (magit-read-other-branch-or-commit
                     (format "%s revision"
                             (or (transient-arg-value "--term-old=" args)
                                 "Good"))
                     bad)
                    args)))))

    (define (magit-bisect-start--assert bad good args)
      (unless (magit-merge-base bad good)
        (user-error
         "%s `%s' or merge-base has to be an ancestor of %s `%s')"
         (or (transient-arg-value "--term-old=" args) "Good")
         good
         (or (transient-arg-value "--term-new=" args) "bad")
         bad))
      (when (magit-anything-modified-p)
        (user-error "Cannot bisect with uncommitted changes")))

    (define-command (magit-bisect-reset)
      "After bisecting, cleanup bisection state and return to original `HEAD'."
      (interactive '())
      (magit-confirm 'reset-bisect)
      (magit-run-git "bisect" "reset")
      (magit-repository-local-delete 'bisect--first-parent)
      (ignore-errors
        (delete-file (expand-file-name "BISECT_CMD_OUTPUT" (magit-gitdir)))))

    (define-command (magit-bisect-good)
      "While bisecting, mark the current commit as good.
Use this after you have asserted that the commit does not contain
the bug in question."
      (interactive '())
      (magit-git-bisect (or (cadr (magit-bisect-terms))
                            (user-error "Not bisecting"))))

    (define-command (magit-bisect-bad)
      "While bisecting, mark the current commit as bad.
Use this after you have asserted that the commit does contain the
bug in question."
      (interactive '())
      (magit-git-bisect (or (car (magit-bisect-terms))
                            (user-error "Not bisecting"))))

    (define-command (magit-bisect-mark)
      "While bisecting, mark the current commit with a bisect term."
      (interactive '())
      (magit-git-bisect
       (let* ((terms (or (magit-bisect-terms)
                         (user-error "Not bisecting")))
              (term-new (car terms))
              (term-old (cadr terms)))
         (pcase (read-char-choice
                 (format "Mark HEAD as %s ([n]ew) or %s ([o]ld)"
                         term-new term-old)
                 (list #\n #\o))
           (#\n term-new)
           (#\o term-old)))))

    (define-command (magit-bisect-skip)
      "While bisecting, skip the current commit.
Use this if for some reason the current commit is not a good one
to test.  This command lets Git choose a different one."
      (interactive '())
      (magit-git-bisect "skip"))

    (define-command (magit-bisect-run cmdline . rest)
      "Bisect automatically by running commands after each step.

Unlike \"git bisect run\" this can be used before bisecting has begun.
In that case it behaves like \"git bisect start; git bisect run\"."
      (interactive (let ((args (and (not (magit-bisect-in-progress-p))
                                    (magit-bisect-start-read-args))))
                     (cons (read-shell-command "Bisect shell command: ") args)))
      (let ((bad (and (pair? rest) (car rest)))
            (good (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (args (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                       (car (cddr rest)))))
        (when (and bad good)
          (magit-bisect-start--assert bad good args)
          ;; Avoid `magit-git-bisect' because it's asynchronous, but the
          ;; next "git bisect run" call requires the bisect to be started.
          (magit-with-toplevel
            (magit-process-git
             (list ':file (expand-file-name "BISECT_CMD_OUTPUT" (magit-gitdir)))
             "bisect" "start" bad good args)
            (magit-refresh)))
        (with-connection-local-variables
          (magit-git-bisect "run" (list shell-file-name
                                        shell-command-switch cmdline)))))

    (define (magit-git-bisect subcommand . rest)
      (let ((args (and (pair? rest) (car rest)))
            (no-assert (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (unless (or no-assert (magit-bisect-in-progress-p))
          (user-error "Not bisecting"))
        (message "Bisecting...")
        (magit-with-toplevel
          (magit-run-git-async "bisect" subcommand args))
        (set-process-sentinel
         magit-this-process
         (lambda (process event)
           (when (memq (process-status process) '(exit signal))
             (if (> (process-exit-status process) 0)
                 (magit-process-sentinel process event)
                 (begin
                   (process-put process 'inhibit-refresh #t)
                   (magit-process-sentinel process event)
                   (when (buffer-live-p (process-buffer process))
                     (with-current-buffer (process-buffer process)
                       (let ((section (magit-section-at)))
                         (when section
                           (with-temp-file
                               (expand-file-name "BISECT_CMD_OUTPUT"
                                                 (magit-gitdir))
                             (insert (buffer-substring-no-properties
                                      (oref section content)
                                      (oref section end))))))))
                   (magit-refresh))))
           (message "Bisecting...done")))))

    ;;----------------------------------------------------------------
    ;; Sections - `:287-340'.
    ;;----------------------------------------------------------------

    (define (magit-bisect-in-progress-p)
      (file-exists-p (expand-file-name "BISECT_LOG" (magit-gitdir))))

    (define (magit-bisect-terms)
      (magit-file-lines (expand-file-name "BISECT_TERMS" (magit-gitdir))))

    (define (magit-insert-bisect-output)
      "While bisecting, insert section with output from \"git bisect\"."
      (when (magit-bisect-in-progress-p)
        (let* ((lines
                (or (magit-file-lines
                     (expand-file-name "BISECT_CMD_OUTPUT" (magit-gitdir)))
                    (list "Bisecting: (no saved bisect output)"
                          "It appears you have invoked \"git bisect\" from a shell."
                          "There is nothing wrong with that, we just cannot display"
                          "anything useful here.  Consult the shell output instead.")))
               (done-re "^\\([a-z0-9]\\{40,\\}\\) is the first bad commit$")
               (bad-line (or (and (pair? lines)
                                  (string-match done-re (car lines))
                                  (prog1 (car lines) (set! lines (cdr lines))))
                             (seq-find (lambda (%) (string-match done-re %)) lines))))
          (magit-insert-section ((eval (if bad-line 'commit 'bisect-output))
                                 (and bad-line (match-str 1 bad-line)))
            (magit-insert-heading
             (propertize (or bad-line (prog1 (car lines) (set! lines (cdr lines))))
                         'font-lock-face 'magit-section-heading))
            (dolist (line lines)
              (insert line "\n"))))
        (insert "\n")))

    (define (magit-insert-bisect-rest)
      "While bisecting, insert section visualizing the bisect state."
      (when (magit-bisect-in-progress-p)
        (magit-insert-section (bisect-view)
          (magit-insert-heading #t "Bisect Rest")
          (magit-git-wash (apply-partially magit-log-wash-log 'bisect-vis)
            "bisect" "visualize" "git" "log"
            "--format=%h%x00%D%x00%s" "--decorate=full"
            (and (*magit-bisect-show-graph*) "--graph")
            (and (magit-repository-local-get 'bisect--first-parent)
                 "--first-parent")))))

    (define (magit-insert-bisect-log)
      "While bisecting, insert section logging bisect progress."
      (when (magit-bisect-in-progress-p)
        (magit-insert-section (bisect-log)
          (magit-insert-heading #t "Bisect Log")
          (magit-git-wash magit-wash-bisect-log "bisect" "log")
          (insert "\n"))))

    (define (magit-wash-bisect-log _args)
      (let ((beg #f))
        (while-e (begin (set! beg (point-marker))
                      (re-search-forward
                       "^\\(\\(?:git bisect\\|# status:\\) [^\n]+\n\\)" #f #t))
          (if (string-prefix-p "# status:" (match-str 1))
              (magit-delete-match)
              (magit-bind-match-strings (heading) #f
                (magit-delete-match)
                (save-restriction
                  (narrow-to-region beg (point))
                  (goto-char (point-min))
                  (magit-insert-section (bisect-item heading #t)
                    (magit-insert-heading
                     (propertize heading 'font-lock-face
                                 'magit-section-secondary-heading))
                    (magit-wash-sequence
                     (apply-partially magit-log-wash-rev 'bisect-log
                                      (magit-abbrev-length)))
                    (insert "\n"))))))
        (when (re-search-forward
               "# first bad commit: \\[\\([a-z0-9]\\{40,\\}\\)\\] [^\n]+\n" #f #t)
          (magit-bind-match-strings (hash) #f
            (magit-delete-match)
            (magit-insert-section (bisect-item)
              (insert hash " is the first bad commit\n")))))))
