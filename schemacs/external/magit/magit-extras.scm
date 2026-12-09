(define-library (schemacs external magit magit-extras)
  ;; GNU Magit's `lisp/magit-extras.el' (Magit 4.7.2), ported whole.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **Named gaps**, each because its package is not ported here:
  ;; * `magit-generate-changelog` needs `vc-git-command` and
  ;;   `diff-add-log-current-defuns` (`vc-git`/`diff-mode`), seams whose
  ;;   defaults signal below;
  ;; * `magit-project-status`/`magit-project-dispatch` need `project.el`;
  ;;   they take the C's own `fboundp` fallback (a `user-error`),
  ;; * `magit-reshelve-since` needs `date-to-time` and `decode-time`
  ;;   (`time-date.el`'s parsing half, not ported) - seams below;
  ;; * `magit-insert-nested-repositories` needs
  ;;   `magit--insert-modules-overview` (`magit-submodule.el`) - a seam;
  ;; * the shift-selection line commands need `shift-select-mode`, which
  ;;   is not ported: the C's test is therefore always false and the
  ;;   commands behave as their plain `previous-line`/`next-line`.
  (export *magit-gitk-executable* *magit-reshelve-since-committer-only*
          *magit-pop-revision-stack-format* *magit-copy-revision-abbreviated*
          *magit-revision-stack* set!*magit-revision-stack*
          *vc-git-command-function* *diff-add-log-current-defuns-function*
          *vc-file-clearprops-function*
          *date-to-time-function* *decode-time-function*
          *magit--insert-modules-overview-function*
          magit-git-mergetool magit-git-mergetool:--tool
          magit-merge.guitool magit-merge.tool magit--read-mergetool
          magit-mergetool.hideResolved magit-mergetool.keepBackup
          magit-mergetool.keepTemporaries magit-mergetool.writeToTemp
          magit-run-git-gui-blame magit-run-git-gui magit-run-gitk
          magit-run-gitk-branches magit-run-gitk-all
          magit-project-status magit-project-dispatch
          magit--turn-on-shift-select-mode-p magit-previous-line
          magit-next-line magit-clean magit-generate-changelog
          magit-add-change-log-entry magit-add-change-log-entry-other-window
          magit-edit-line-commit magit-diff-edit-hunk-commit
          magit-reshelve-since *magit--reshelve-history*
          magit-pop-revision-stack magit-copy-section-value
          magit-copy-buffer-revision magit-display-repository-buffer
          magit-switch-to-repository-buffer
          magit-switch-to-repository-buffer-other-window
          magit-switch-to-repository-buffer-other-frame
          magit--read-repository-buffer magit-abort-dwim
          magit-back-to-indentation magit-insert-nested-repositories)

  (import
    (scheme base)
    (only (guile) make-parameter caddr)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let))
    (schemacs external llama llama)
    (only (schemacs custom) define-custom)
    (only (schemacs core syntax-macros) push dolist prog1 while-e)
    (only (schemacs core pcase) pcase pcase-let pcase-setq)
    (only (schemacs core eieio) oref)
    (only (schemacs core derived) derived-mode-p)
    (only (schemacs core cl-macs) cl-flet* cl-case)
    (only (schemacs core subr-x) thread-last)
    (only (schemacs core gv) incf)
    (only (schemacs fns) concat mapcar mapconcat %length nth string-search
          substring-no-properties)
    (only (schemacs subr) string-prefix-p user-error ignore-errors
          with-temp-buffer last replace-regexp-in-string string-replace
          string-trim)
    (only (schemacs data) string-to-number)
    (only (schemacs cmds) delete-char beginning-of-line)
    (only (schemacs syntax) skip-syntax-forward backward-prefix-chars)
    (only (schemacs editfns) format message line-number-at-pos point
          buffer-string save-excursion region-beginning region-end
          point-min point-max buffer-substring-no-properties insert
          pos-eol pos-bol goto-char propertize bolp)
    (only (schemacs search) string-match string-match-p re-search-backward
          looking-at match-end)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs buffer) buffer-file-name buffer-read-only? mark-active
          current-buffer with-current-buffer default-directory major-mode
          get-buffer set!buffer-default-directory)
    (only (schemacs simple) kill-new copy-region-as-kill previous-line
          next-line push-mark transient-mark-mode use-region-p
          deactivate-mark)
    (only (schemacs files) expand-file-name read-file-name
          find-file file-equal-p delete-file executable-find)
    (only (schemacs fileio) file-name-directory file-name-as-directory
          file-executable-p)
    (only (schemacs minibuffer) yes-or-no-p make<history> read-buffer
          read-from-minibuffer)
    (only (schemacs timefns) float-time format-time-string)
    (only (schemacs env) with-environment-variables)
    (only (schemacs newcomment) comment-start)
    (only (schemacs external magit magit-transient)
          magit--git-variable <magit--git-variable>
          magit--git-variable:boolean <magit--git-variable:boolean>)
    (only (schemacs window) switch-to-buffer switch-to-buffer-other-window
          switch-to-buffer-other-frame)
    (only (schemacs process) set-process-sentinel process-status
          process-exit-status process-put)
    (only (schemacs command) define-command current-prefix-arg
          call-interactively prefix-numeric-value)
    (only (schemacs transient) transient-define-prefix
          transient-define-infix transient-setup transient-args
          transient-arg-value transient-current-command
          transient-read-number-N+)
    (only (schemacs external magit magit-files)
          magit-read-unmerged-file magit-read-file-from-rev)
    (only (schemacs external magit magit-commit)
          magit-commit-message-buffer)
    (only (schemacs external magit magit-repos) magit-read-repository)
    (only (schemacs external magit magit-base)
          magit-completing-read magit-confirm magit-y-or-n-p
          magit-read-string-ns magit--with-temp-position
          magit-set-header-line-format)
    (only (schemacs external magit magit-section)
          magit-section-match magit-section-case magit-section-parent-value
          magit-section-position-in-heading-p magit-insert-section
          magit-insert-section-body magit-insert-heading
          magit-current-section magit-section-internal-region-p)
    (only (schemacs external magit magit-git)
          magit-git-lines magit-git-string magit-git-insert magit-rev-parse
          magit-rev-parse-safe magit-rev-format magit-rev-insert-format
          magit-rev-ancestor-p magit-rev-branch magit-get-current-branch
          magit-toplevel magit-with-toplevel magit-file-relative-name
          magit-read-branch-or-commit
          magit-list-module-names magit-ref-p magit-anything-staged-p
          magit-staged-files magit-commit-p magit-revision-history
          magit-process-file)
    (only (schemacs external magit magit-process)
          magit-run-git-async magit-run-git magit-process-git
          magit-process-sentinel magit-this-process
          magit-sequencer-process-sentinel)
    (only (schemacs callproc) process-lines)
    (only (schemacs external magit magit-mode)
          magit-status-setup-buffer magit-display-buffer magit-refresh
          magit-repository-local-set magit-repository-local-get
          magit-repository-local-exists-p magit-buffer-revision
          magit-buffer-file-name-value magit-get-mode-buffer)
    (only (schemacs external magit magit-log) magit-log-select)
    (only (schemacs external magit magit-diff)
          magit-diff-inside-hunk-body-p magit-diff-visit-file--noselect
          magit-diff-visit-file--internal magit-diff-arguments
          magit-buffer-diff-range)
    (only (schemacs external magit magit-branch) magit--checkout)
    (only (schemacs external magit magit-apply)
          magit-run-before-change-functions)
    (only (schemacs external magit magit-merge)
          magit-merge-in-progress-p magit-merge-abort)
    (only (schemacs external magit magit-sequence)
          magit-rebase-in-progress-p magit-rebase-arguments
          magit-rebase-edit-commit magit-rebase-abort magit-am-in-progress-p
          magit-am-abort magit-sequencer-in-progress-p magit-sequencer-abort)
    (only (schemacs external magit magit-bisect)
          magit-bisect-in-progress-p magit-bisect-reset)
    (only (schemacs external magit magit-blame)
          magit-current-blame-chunk magit-blame-mode-variable
          magit-blame-type magit-blame--pre-blame-setup magit-blame-mode
          magit-blame--run magit-blame-arguments)
    (only (schemacs external magit git-commit)
          git-commit-filename-regexp git-commit--insert-trailer-1)
    (only (schemacs vc add-log)
          change-log-insert-entries add-change-log-entry
          prompt-for-change-log-name))

  (begin

    ;;----------------------------------------------------------------
    ;; Named seams (`:30-38' and the file header's gaps).
    ;;----------------------------------------------------------------

    (define *vc-git-command-function*
      (make-parameter
       (lambda args (error "vc-git-command is not ported (vc-git.el)"))))
    (define *diff-add-log-current-defuns-function*
      (make-parameter
       (lambda () (error "diff-add-log-current-defuns is not ported (diff-mode.el)"))))
    (define *vc-file-clearprops-function*
      (make-parameter
       (lambda (file) (error "vc-file-clearprops is not ported (vc-hooks.el)"))))
    (define *date-to-time-function*
      (make-parameter
       (lambda (string) (error "date-to-time is not ported (calendar/time-date.el)"))))
    (define *decode-time-function*
      (make-parameter
       (lambda args (error "decode-time is not ported (timefns.c)"))))
    (define *magit--insert-modules-overview-function*
      (make-parameter
       (lambda args (error "magit--insert-modules-overview is not ported (magit-submodule.el)"))))

    (define-custom *magit-gitk-executable*
      (or (executable-find "gitk") "gitk")
      "The Gitk executable."
      :group 'magit-extras
      :type 'string)

    ;;----------------------------------------------------------------
    ;; Git Tools - `:40-153'.
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-git-mergetool (file args &optional transient)
      "Resolve conflicts in FILE using \"git mergetool --gui\".
With a prefix argument allow changing ARGS using a transient
popup.  See info node `(magit) Ediffing' for information about
alternative commands."
      :man-page "git-mergetool"
      #("Settings"
        ("-t" magit-git-mergetool:--tool)
        ("=t" magit-merge.guitool)
        ("=T" magit-merge.tool)
        ("-r" magit-mergetool.hideResolved)
        ("-b" magit-mergetool.keepBackup)
        ("-k" magit-mergetool.keepTemporaries)
        ("-w" magit-mergetool.writeToTemp))
      #("Actions"
        (" m" "Invoke mergetool" magit-git-mergetool))
      (interactive
       (if (and (not (eq? (transient-current-command) 'magit-git-mergetool))
                (current-prefix-arg))
           (list #f #f #t)
           (list (magit-read-unmerged-file "Resolve")
                 (transient-args 'magit-git-mergetool))))
      (if transient
          (transient-setup 'magit-git-mergetool)
          (magit-run-git-async "mergetool" "--gui" args "--" file)))

    ;; The reader sits above the infixes that name it (a `:reader`
    ;; slot value is the procedure and must exist when the macro runs).
    (define (magit--read-mergetool prompt _initial-input history)
      (let ((choices '())
            (lines (cdr (magit-git-lines "mergetool" "--tool-help"))))
        (while-e (and (pair? lines) (string-prefix-p "\t\t" (car lines)))
          (push (substring (car lines) 2) choices)
          (set! lines (cdr lines)))
        (set! choices (reverse choices))
        (magit-completing-read (or prompt "Select mergetool")
                               choices #f #t #f history)))

    (transient-define-infix magit-git-mergetool:--tool ()
      :description "Override mergetool"
      :class 'transient-option
      :shortarg "-t"
      :argument "--tool="
      :reader magit--read-mergetool)

    (transient-define-infix magit-merge.guitool ()
      :class 'magit--git-variable
      :variable "merge.guitool"
      :global #t
      :reader magit--read-mergetool)

    (transient-define-infix magit-merge.tool ()
      :class 'magit--git-variable
      :variable "merge.tool"
      :global #t
      :reader magit--read-mergetool)

    (transient-define-infix magit-mergetool.hideResolved ()
      :class 'magit--git-variable:boolean
      :variable "mergetool.hideResolved"
      :default "false"
      :global #t)

    (transient-define-infix magit-mergetool.keepBackup ()
      :class 'magit--git-variable:boolean
      :variable "mergetool.keepBackup"
      :default "true"
      :global #t)

    (transient-define-infix magit-mergetool.keepTemporaries ()
      :class 'magit--git-variable:boolean
      :variable "mergetool.keepTemporaries"
      :default "false"
      :global #t)

    (transient-define-infix magit-mergetool.writeToTemp ()
      :class 'magit--git-variable:boolean
      :variable "mergetool.writeToTemp"
      :default "false"
      :global #t)

    (define-command (magit-run-git-gui-blame commit filename . linenum-arg)
      "Run \"git gui blame\" on the given FILENAME and COMMIT."
      (interactive
       (let ((revision #f) (filename #f))
         (when (or (current-prefix-arg)
                   (begin
                     (set! revision "HEAD")
                     (not (set! filename (magit-file-relative-name #f 'tracked)))))
           (set! revision (magit-read-branch-or-commit "Blame from revision"))
           (set! filename (magit-read-file-from-rev revision "Blame file")))
         (list revision filename
               (and (equal? filename
                            (ignore-errors
                              (magit-file-relative-name
                               (buffer-file-name (current-buffer)))))
                    (line-number-at-pos)))))
      (magit-with-toplevel
        (magit-process-git 0 "gui" "blame"
                           (and linenum-arg
                                (list (format "--line=%d" linenum-arg)))
                           commit
                           filename)))

    (define-command (magit-run-git-gui)
      "Run \"git gui\" for the current git repository."
      (interactive '())
      (magit-with-toplevel (magit-process-git 0 "gui")))

    (define-command (magit-run-gitk)
      "Run `gitk' in the current repository."
      (interactive '())
      (magit-process-file (*magit-gitk-executable*) #f 0))

    (define-command (magit-run-gitk-branches)
      "Run `gitk --branches' in the current repository."
      (interactive '())
      (magit-process-file (*magit-gitk-executable*) #f 0 #f "--branches"))

    (define-command (magit-run-gitk-all)
      "Run `gitk --all' in the current repository."
      (interactive '())
      (magit-process-file (*magit-gitk-executable*) #f 0 #f "--all"))

    ;;----------------------------------------------------------------
    ;; Emacs Tools - `:155-233'.
    ;;----------------------------------------------------------------

    (define-command (magit-project-status)
      "Run `magit-status' in the current project's root."
      (interactive '())
      ;; `project.el' is not ported; the C's `fboundp` fallback is the
      ;; whole behaviour.
      (user-error "`magit-project-status' requires `project' 0.3.0 or greater"))

    (define-command (magit-project-dispatch)
      "Run `magit-dispatch' in the current project's root."
      (interactive '())
      (user-error "`magit-project-status' requires `project' 0.3.0 or greater"))

    ;; Shift Selection - `:237-282'.

    (define (magit--turn-on-shift-select-mode-p)
      ;; `shift-select-mode' and `this-command-keys-shift-translated'
      ;; are not ported; the C's test is therefore false.
      #f)

    (define-command (magit-previous-line . args)
      "Like `previous-line' but with Magit-specific shift-selection."
      (interactive "p\np")
      (let ((arg (and (pair? args) (car args)))
            (try-vscroll (and (pair? args) (pair? (cdr args)) (cadr args))))
        (unless arg (set! arg 1))
        (let ((stay (or (magit-diff-inside-hunk-body-p)
                        (magit-section-position-in-heading-p))))
          (if (and stay (= arg 1) (magit--turn-on-shift-select-mode-p))
              (push-mark #f #f #t)
              (previous-line (if stay (max (- arg 1) 1) arg))))))

    (define-command (magit-next-line . args)
      "Like `next-line' but with Magit-specific shift-selection."
      (interactive "p\np")
      (let ((arg (and (pair? args) (car args)))
            (try-vscroll (and (pair? args) (pair? (cdr args)) (cadr args))))
        (unless arg (set! arg 1))
        (let ((stay (or (magit-diff-inside-hunk-body-p)
                        (magit-section-position-in-heading-p))))
          (if (and stay (= arg 1) (magit--turn-on-shift-select-mode-p))
              (push-mark #f #f #t)
              (next-line (if stay (max (- arg 1) 1) arg))))))

    ;;----------------------------------------------------------------
    ;; Clean - `:284-301'.
    ;;----------------------------------------------------------------

    (define-command (magit-clean . arg-arg)
      "Remove untracked files from the working tree.
With a prefix argument also remove ignored files,
with two prefix arguments remove ignored files only.
\n(git clean -f -d [-x|-X])"
      (interactive "p")
      (let ((arg (if (pair? arg-arg) (car arg-arg) 1)))
        (when (yes-or-no-p (format "Remove %s files? "
                                   (pcase arg
                                     (1 "untracked")
                                     (4 "untracked and ignored")
                                     (_ "ignored"))))
          (magit-run-before-change-functions #f "clean")
          (magit-run-git "clean" "-f" "-d"
                         (pcase arg (4 "-x") (16 "-X"))))))

    ;;----------------------------------------------------------------
    ;; ChangeLog - `:303-359'.
    ;;----------------------------------------------------------------

    (define-command (magit-generate-changelog . amending-arg)
      "Insert ChangeLog entries into the current buffer."
      (interactive "P")
      (let ((amending (and (pair? amending-arg) (car amending-arg))))
        (unless (magit-commit-message-buffer)
          (user-error "No commit in progress"))
        (set!buffer-default-directory (current-buffer) (magit-toplevel))
        (let ((rev1 (if amending "HEAD^1" "HEAD"))
              (rev2 #f))
          (for-each (lambda (file) ((*vc-file-clearprops-function*) file))
                    (magit-staged-files))
          (change-log-insert-entries
           (with-temp-buffer
             ((*vc-git-command-function*)
              (current-buffer) 1 #f
              "diff-index" "--exit-code" "--patch"
              (and (magit-anything-staged-p) "--cached")
              rev1 "--")
             ((*diff-add-log-current-defuns-function*)))))))

    (define-command (magit-add-change-log-entry . args)
      "Find change log file and add date entry and item for current change.
This differs from `add-change-log-entry' (which see) in that
it acts on the current hunk in a Magit buffer instead of on
a position in a file-visiting buffer."
      (interactive (list current-prefix-arg
                         (prompt-for-change-log-name)))
      (let* ((buf-pos (magit-diff-visit-file--noselect))
             (buf (car buf-pos))
             (pos (cadr buf-pos))
             (whoami (and (pair? args) (car args)))
             (file-name (and (pair? args) (pair? (cdr args)) (cadr args)))
             (other-window (and (pair? args) (pair? (cdr args)) (pair? (cddr args))
                                (car (cddr args)))))
        (magit--with-temp-position buf pos
          (lambda ()
            (let ((add-log-buffer-file-name-function
                   (lambda () (magit-buffer-file-name-value))))
              (add-change-log-entry whoami file-name other-window #f #f))))))

    (define-command (magit-add-change-log-entry-other-window . args)
      "Find change log file in other window and add entry and item."
      (interactive (and (current-prefix-arg)
                        (list current-prefix-arg
                              (prompt-for-change-log-name))))
      (magit-add-change-log-entry (and (pair? args) (car args))
                                  (and (pair? args) (pair? (cdr args)) (cadr args))
                                  #t))

    ;;----------------------------------------------------------------
    ;; Edit Line Commit - `:361-431'.
    ;;----------------------------------------------------------------

    (define-command (magit-edit-line-commit . type-arg)
      "Edit the commit that added the current line."
      (interactive (list (and (current-prefix-arg) 'removal)))
      (let* ((type (or (and (pair? type-arg) (car type-arg)) 'addition))
             (chunk (magit-current-blame-chunk type))
             (rev (oref chunk orig-rev)))
        (if (string-match-p "\\`0\\{40,\\}\\'" rev)
            (message "This line has not been committed yet")
            (let ((rebase (magit-rev-ancestor-p rev "HEAD"))
                  (file (expand-file-name (oref chunk orig-file)
                                          (magit-toplevel))))
              (if rebase
                  (let ((magit--rebase-published-symbol 'edit-published))
                    (magit-rebase-edit-commit rev (magit-rebase-arguments)))
                  (magit--checkout (or (magit-rev-branch rev) rev)))
              (unless (and (buffer-file-name (current-buffer))
                           (file-equal-p file (buffer-file-name (current-buffer))))
                (let ((blame-type (and (magit-blame-mode-variable)
                                       (magit-blame-type))))
                  (if rebase
                      (set-process-sentinel
                       magit-this-process
                       (lambda (process event)
                         (magit-sequencer-process-sentinel process event)
                         (when (eq? (process-status process) 'exit)
                           (find-file file)
                           (when blame-type
                             (magit-blame--pre-blame-setup blame-type)
                             (magit-blame--run (magit-blame-arguments))))))
                      (begin
                        (find-file file)
                        (when blame-type
                          (magit-blame--pre-blame-setup blame-type)
                          (magit-blame--run (magit-blame-arguments)))))))))))

    (define-command (magit-diff-edit-hunk-commit)
      "From a hunk, edit the respective commit and visit the file."
      (interactive '())
      (let ((magit-diff-visit-previous-blob #f))
        (with-current-buffer
            (magit-diff-visit-file--internal #f 'pop-to-buffer-same-window)
          (magit-edit-line-commit))))

    ;;----------------------------------------------------------------
    ;; Reshelve - `:433-560'.
    ;;----------------------------------------------------------------

    (define-custom *magit-reshelve-since-committer-only* #f
      "Whether `magit-reshelve-since' changes only the committer dates.
Otherwise the author dates are also changed."
      :package-version '(magit . "3.0.0")
      :group 'magit-commands
      :type 'boolean)

    (define *magit--reshelve-history* (make<history> '()))

(define-command (magit-reshelve-since commit keyid)
  "Change the author and committer dates of the commits since COMMIT."
  (interactive (list #f
                     (transient-arg-value "--gpg-sign="
                                          (magit-rebase-arguments))))
  (let* ((current (or (magit-get-current-branch)
                      (user-error "Refusing to reshelve detached head")))
         (backup (concat "refs/original/refs/heads/" current)))
    (cond
      ((not commit)
       (when (and (magit-ref-p backup)
                  (not (magit-y-or-n-p
                        (format "Backup ref %s already exists.  Override? "
                                backup))))
         (user-error "Abort"))
       (magit-log-select
        (lambda (rev)
          (magit-reshelve-since rev keyid))
        "Type %p on a commit to reshelve it and the commits above it,"))
      (else
       (let* ((adjust (lambda (time offset)
                        (format-time-string
                         "%F %T %z"
                         (+ (floor time)
                            (* offset 60)
                            (- (car ((*decode-time-function*) time)))))))
              (start (concat commit "^"))
              (range (concat start ".." current))
              (time-rev (adjust (float-time
                                 (string-to-number
                                  (magit-rev-format "%at" start)))
                                1))
              (time-now (adjust (float-time)
                                (- (string-to-number
                                    (magit-git-string "rev-list" "--count"
                                                      range))))))
         (push time-rev *magit--reshelve-history*)
         (let ((date (floor
                      (float-time
                       ((*date-to-time-function*)
                        (read-from-minibuffer "Date for first commit: "
                                          time-now #f
                                          '*magit--reshelve-history*))))))
           (with-environment-variables (("FILTER_BRANCH_SQUELCH_WARNING" "1"))
             (magit-with-toplevel
               (magit-run-git-async
                "filter-branch" "--force" "--env-filter"
                (format
                 "case $GIT_COMMIT in %s\nesac"
                 (mapconcat
                  (lambda (rev)
                    (prog1
                        (concat
                         (format "%s) " rev)
                         (and (not (*magit-reshelve-since-committer-only*))
                              (format "export GIT_AUTHOR_DATE=\"%s\"; " date))
                         (format "export GIT_COMMITTER_DATE=\"%s\";;" date))
                      (incf date 60)))
                  (magit-git-lines "rev-list" "--reverse" range)
                  " "))
                (and keyid
                     (list "--commit-filter"
                           (format "git commit-tree --gpg-sign=%s \"$@\";"
                                   keyid)))
                range "--")
               (set-process-sentinel
                magit-this-process
                (lambda (process event)
                  (when (memq (process-status process) '(exit signal))
                    (if (> (process-exit-status process) 0)
                        (magit-process-sentinel process event)
                        (begin
                          (process-put process 'inhibit-refresh #t)
                          (magit-process-sentinel process event)
                          (magit-run-git "update-ref" "-d" backup))))))))))))))

    ;;----------------------------------------------------------------
    ;; Revision Stack - `:564-700'.
    ;;----------------------------------------------------------------

    (define *magit-revision-stack* '())
    (define (set!*magit-revision-stack* value)
      (set! *magit-revision-stack* value))

    (define-custom *magit-pop-revision-stack-format*
      '("[%N: %h] "
        "%N: %cs %H\n   %s\n"
        "\\[\\([0-9]+\\)[]:]")
      "Control how `magit-pop-revision-stack' inserts a revision.

The command `magit-pop-revision-stack' inserts a representation
of the revision last pushed to the `magit-revision-stack' into
the current buffer."
      :package-version '(magit . "3.2.0")
      :group 'magit-commands
      :type 'sexp)

    (define-custom *magit-copy-revision-abbreviated* #f
      "Whether to save abbreviated revision to `kill-ring' and `magit-revision-stack'."
      :package-version '(magit . "3.0.0")
      :group 'magit-miscellaneous
      :type 'boolean)

(define-command (magit-pop-revision-stack rev toplevel)
  "Insert a representation of a revision into the current buffer."
  (interactive
   (if (or (current-prefix-arg) (not *magit-revision-stack*))
       (let ((default-directory
              (or (and (not (= (prefix-numeric-value (current-prefix-arg)) 16))
                       (or (magit-toplevel)
                           (cadr (car *magit-revision-stack*))))
                  (magit-read-repository))))
         (list (magit-read-branch-or-commit "Insert revision")
               default-directory))
       (begin
         (push (caar *magit-revision-stack*) magit-revision-history)
         (pop *magit-revision-stack*))))
  (unless rev
    (user-error "Revision stack is empty"))
  (let* ((fmt *magit-pop-revision-stack-format*)
         (pnt-format (car fmt))
         (eob-format (cadr fmt))
         (idx-format (and (pair? (cddr fmt)) (caddr fmt)))
         (default-directory toplevel)
         (idx (and idx-format
                   (if (save-excursion
                         (re-search-backward idx-format #f #t))
                       (number->string
                        (+ 1 (string-to-number (match-str 1))))
                       "1")))
         (pnt-args '())
         (eob-args '()))
    (when (pair? pnt-format)
      (set! pnt-args (cdr pnt-format))
      (set! pnt-format (car pnt-format)))
    (when (pair? eob-format)
      (set! eob-args (cdr eob-format))
      (set! eob-format (car eob-format)))
    (when pnt-format
      (when idx-format
        (set! pnt-format (string-replace "%N" idx pnt-format)))
      (when (and (bolp) (comment-start) (looking-at (comment-start)))
        (save-excursion (insert "\n")))
      (magit-rev-insert-format pnt-format rev pnt-args)
      (delete-char -1))
    (when eob-format
      (when idx-format
        (set! eob-format (string-replace "%N" idx eob-format)))
      (git-commit--insert-trailer-1
       (string-trim
        (with-temp-buffer
          (magit-rev-insert-format eob-format rev eob-args)
          (buffer-string)))
       #t))))

(define-command (magit-copy-section-value . arg-arg)
  "Save the value of the current section for later use."
  (interactive "P")
  (let ((arg (and (pair? arg-arg) (car arg-arg))))
    (cond-let*
      ((and arg
            (magit-section-internal-region-p)
            (magit-section-match 'hunk))
       (kill-new
        (thread-last (buffer-substring-no-properties
                      (region-beginning)
                      (region-end))
          (replace-regexp-in-string
           (format "^\\%c.*\n?" (if (< (prefix-numeric-value arg) 0) #\+ #\-))
           "")
          (replace-regexp-in-string "^[ +-]" "")))
       (deactivate-mark))
      ((use-region-p)
       (call-interactively 'copy-region-as-kill))
      (#(section (magit-current-section))
       #(value (oref section value))
       (magit-section-case
         ((branch commit module-commit tag)
          (let ((default-directory (default-directory)) (ref #f))
            (magit-section-case
              ((branch tag)
               (set! ref value))
              (module-commit
               (set! default-directory
                     (file-name-as-directory
                      (expand-file-name (magit-section-parent-value section)
                                        (magit-toplevel))))))
            (set! value (magit-rev-parse
                         (and (*magit-copy-revision-abbreviated*) "--short")
                         value))
            (push (list value default-directory) *magit-revision-stack*)
            (kill-new (message "%s" (or (and (current-prefix-arg) ref)
                                        value)))))
         (else (kill-new (message "%s" value))))))))

(define-command (magit-copy-buffer-revision)
  "Save the revision of the current buffer for later use."
  (interactive '())
  (cond-let*
    ((use-region-p)
     (call-interactively 'copy-region-as-kill))
    (#(rev (or (magit-buffer-revision)
               (cl-case (major-mode)
                 ((magit-diff-mode)
                  (let ((range (magit-buffer-diff-range)))
                    (if (string-match "\\.\\.\\.?\\(.+\\)" range)
                        (match-str 1 range)
                        range)))
                 ((magit-status-mode) "HEAD"))))
     #(_ (magit-commit-p rev))
     (set! rev (magit-rev-parse
                (and (*magit-copy-revision-abbreviated*) "--short")
                rev))
     (push (list rev (default-directory)) *magit-revision-stack*)
     (kill-new (message "%s" rev)))))

    ;;----------------------------------------------------------------
    ;; Buffer Switching - `:704-762'.
    ;;----------------------------------------------------------------

    (define-command (magit-display-repository-buffer buffer)
      "Display a Magit buffer belonging to the current Git repository."
      (interactive (list (magit--read-repository-buffer
                          "Display magit buffer: ")))
      (magit-display-buffer (get-buffer buffer)))

    (define-command (magit-switch-to-repository-buffer buffer)
      "Switch to a Magit buffer belonging to the current Git repository."
      (interactive (list (magit--read-repository-buffer
                          "Switch to magit buffer: ")))
      (switch-to-buffer buffer))

    (define-command (magit-switch-to-repository-buffer-other-window buffer)
      "Switch to a Magit buffer belonging to the current Git repository."
      (interactive (list (magit--read-repository-buffer
                          "Switch to magit buffer in another window: ")))
      (switch-to-buffer-other-window buffer))

    (define-command (magit-switch-to-repository-buffer-other-frame buffer)
      "Switch to a Magit buffer belonging to the current Git repository."
      (interactive (list (magit--read-repository-buffer
                          "Switch to magit buffer in another frame: ")))
      (switch-to-buffer-other-frame buffer))

    (define (magit--read-repository-buffer prompt)
      (let ((topdir (magit-rev-parse-safe "--show-toplevel")))
        (if topdir
            (read-buffer
             prompt (magit-get-mode-buffer 'magit-status-mode) #t
             (lambda (cell)
               (let ((buf (cdr cell)))
                 (and buf
                      (with-current-buffer buf
                        (and (or (derived-mode-p 'magit-mode
                                                 'magit-repolist-mode
                                                 'magit-submodule-list-mode
                                                 'git-rebase-mode)
                                 (and (buffer-file-name (current-buffer))
                                      (string-match-p git-commit-filename-regexp
                                                      (buffer-file-name (current-buffer)))))
                             (equal? (magit-rev-parse-safe "--show-toplevel")
                                     topdir)))))))
            (user-error "Not inside a Git repository"))))

    ;;----------------------------------------------------------------
    ;; Miscellaneous - `:766-880'.
    ;;----------------------------------------------------------------

    (define-command (magit-abort-dwim)
      "Abort current operation."
      (interactive '())
      (cond ((magit-merge-in-progress-p)     (magit-merge-abort))
            ((magit-rebase-in-progress-p)    (magit-rebase-abort))
            ((magit-am-in-progress-p)        (magit-am-abort))
            ((magit-sequencer-in-progress-p) (magit-sequencer-abort))
            ((magit-bisect-in-progress-p)    (magit-bisect-reset))))

    (define-command (magit-back-to-indentation)
      "Move point to the first non-whitespace character on this line.
In Magit diffs, also skip over - and + at the beginning of the line."
      (interactive "^")
      (beginning-of-line 1)
      (when (and (magit-section-match 'hunk)
                 (looking-at (if (oref (magit-current-section) combined)
                                 "^ ?[-+]+"
                                 "^[-+]")))
        (goto-char (match-end 0)))
      (skip-syntax-forward " " (pos-eol))
      (backward-prefix-chars))

    (define (magit-insert-nested-repositories)
      "Insert repositories below the current repository."
      (unless (magit-list-module-names)
        (unless (magit-repository-local-exists-p 'nested-repos)
          (magit-repository-local-set
           'nested-repos
           (mapcar (lambda (%)
                     (file-name-directory (substring % 2)))
                   (process-lines "find" "-name" ".git" "-mindepth" "2"))))
        (let ((repos (magit-repository-local-get 'nested-repos)))
          (when repos
            (magit-insert-section (list 'repos repos #t)
              (magit-insert-heading
                (format "%s (%s)"
                        (propertize "Nested repositories"
                                    'font-lock-face 'magit-section-heading)
                        (%length repos)))
              (magit-insert-section-body
                (lambda ()
                  ((*magit--insert-modules-overview-function*) #f repos))))))))))
