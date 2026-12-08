(define-library (schemacs external magit magit-sequence)
  ;; GNU Magit's `lisp/magit-sequence.el' (Magit 4.7.2), ported whole:
  ;; the faces, the sequencer/cherry-pick/revert/am/rebase commands and
  ;; their prefixes, and the four section inserters.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **Placement**: Emacs's file defines the in-progress predicates and
  ;; the `magit--cherry-*' helpers after the commands that call them;
  ;; here they come first, because a Scheme library compiles in order.
  ;; The prefixes stay where they are, after the argument definitions
  ;; whose call forms they contain.
  ;;
  ;; **Seams** (`declare-function`s in Emacs, signalling parameters
  ;; here until their libraries are ported): `magit-commit-amend-assert'
  ;; (magit-commit), `magit-pull--pushbranch-description',
  ;; `magit--select-push-remote' (magit-pull), `magit-branch-read-args'
  ;; (magit-branch).
  (export magit-sequencer-continue magit-sequencer-skip
          magit-sequencer-abort magit-sequencer-in-progress-p
          magit-perl-executable
          magit-cherry-pick magit-cherry-pick:--mainline
          magit-cherry-pick-read-args magit--cherry-move-read-args
          magit--cherry-spinoff-read-args magit-cherry-copy
          magit-cherry-apply magit-cherry-harvest magit-cherry-donate
          magit-cherry-spinout magit-cherry-spinoff magit--cherry-move
          magit--cherry-pick magit-cherry-pick-in-progress-p
          magit-revert magit-revert-read-args magit-revert-and-commit
          magit-revert-no-commit magit-revert-in-progress-p
          magit-am magit-am-arguments magit-apply:-p
          magit-am-apply-patches magit-am-apply-maildir magit-am-continue
          magit-am-skip magit-am-abort magit-am-in-progress-p
          magit-rebase magit-rebase:--exec
          magit-rebase-merges-select-mode magit-rebase-arguments
          magit-git-rebase magit-rebase-onto-pushremote
          magit-rebase-onto-upstream magit-rebase--upstream-description
          magit-rebase-branch magit-rebase-subset
          magit-rebase-interactive-1 magit-rebase-interactive-assert
          magit-rebase--target-commit magit-rebase-interactive-include-selected
          magit-rebase-interactive magit-rebase-autosquash
          magit-rebase-edit-commit magit-rebase-reword-commit
          magit-rebase-remove-commit magit-rebase--perl-editor
          magit-rebase-continue magit-rebase-skip magit-rebase-edit
          magit-rebase-abort magit-rebase-in-progress-p
          magit--rebase-resume-command magit-rebase--get-state-lines
          magit-insert-sequencer-sequence magit-insert-am-sequence
          magit-sequence-insert-am-patch magit-insert-rebase-sequence
          magit-rebase--todo magit-rebase-insert-merge-sequence
          magit-rebase-insert-apply-sequence magit-rebase-patches
          magit-sequence-insert-sequence magit-sequence-insert-commit
          magit-sequence-insert-step
          *magit-commit-amend-assert-function*
          *magit-pull--pushbranch-description-function*
          *magit--select-push-remote-function*
          *magit-branch-read-args-function*)

  (import
    (scheme base)
    (only (guile) make-parameter catch throw)
    (rename (only (guile) format) (format %gformat))
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let)
            (cond-let--while-let* while-let*)
            (cond-let--while-let while-let))
    (only (schemacs external cond-let cond-let) cond-let cond-let*)
    (schemacs external llama llama)
    (only (schemacs core cl-lib) cl-pushnew)
    (only (schemacs core cl-macs) cl-case cl-assert)
    (only (schemacs core gv) decf)
    (only (schemacs core eieio) oref oset)
    (only (schemacs core subr-x) thread-first)
    (only (schemacs subr) user-error string-prefix-p string-suffix-p
          split-string all with-temp-buffer last kbd)
    (only (schemacs fns) mapcar concat nconc nreverse delete
          string-search mapconcat)
    (only (schemacs casefiddle) capitalize)
    (only (schemacs core seq) seq-filter seq-remove seq-find seq-some)
    (only (schemacs core cl-seq) cl-set-difference)
    (only (schemacs core pcase) pcase-dolist)
    (only (schemacs core syntax-macros) dolist)
    (only (schemacs faces) defface)
    (only (schemacs editfns) insert point point-min point-max goto-char
          buffer-substring-no-properties pos-bol pos-eol format message
          save-excursion forward-line eobp delete-and-extract-region
          propertize)
    (only (schemacs simple) use-region-p atomic-change-group)
    (only (schemacs search) string-match string-match-p looking-at
          re-search-forward match-string match-string-no-properties)
    (only (schemacs buffer) current-buffer buffer-local-value
          set-buffer-local-value! with-current-buffer major-mode
          *inhibit-read-only*)
    (only (schemacs files) expand-file-name insert-file-contents
          read-file-name file-exists-p)
    (only (schemacs fileio) file-name-nondirectory file-directory-p)
    (only (schemacs diredc) directory-files)
    (only (schemacs data) string-to-number)
    (only (schemacs env) with-environment-variables setenv
          *process-environment*)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs transient) transient-define-prefix
          transient-define-argument transient-define-suffix
          transient-args transient-read-number-N+)
    (only (schemacs minibuffer) read-shell-command read-number)
    (only (schemacs files) read-file-name)

    (only (schemacs process) set-process-sentinel process-status
          process-exit-status process-put)
    (only (schemacs external magit magit)
          magit-hash magit-branch-local)
    (only (schemacs external magit magit-base)
          magit-confirm magit-file-line magit-file-lines magit-read-char-case
          magit-bind-match-strings
          magit--eol-substring magit-completing-read)
    (only (schemacs external magit magit-git)
          magit-gitdir magit-toplevel magit-get-current-branch
          magit-rev-parse magit-rev-verify magit-rev-ancestor-p
          magit-rev-equal magit-rev-abbrev magit-rev-name
          magit-rev-format magit-get-shortname magit-merge-base
          magit-commit-oid magit-commit-parents magit-merge-commit-p
          magit-patch-id magit-commit-tree magit-commit-worktree
          magit-ref-fullname magit-list-refs magit-git-lines
          magit-git-string magit-git-version magit-git-global-arguments
          magit-read-branch-or-commit magit-read-other-branch
          magit-read-other-branch-or-commit
          magit-read-other-branches-or-commits
          magit-read-other-local-branch magit-list-containing-branches
          magit-get-upstream-branch magit-get-indirect-upstream-branch
          magit-set-upstream-branch magit-read-upstream-branch
          magit--unnamed-upstream-p magit--valid-upstream-p
          magit-anything-unstaged-p magit-anything-staged-p
          magit-anything-unmerged-p magit-anything-modified-p
          magit-list-modified-modules magit-format-rev-summary
          magit-branch-p magit-git magit-commit-at-point
          magit-git-version< magit-commit-parents magit-get
          *magit--refresh-cache*
          magit-list-publishing-branches magit-file-at-point
          magit-current-file magit-convert-filename-for-git)
    (only (schemacs external magit magit-process)
          magit-run-git magit-call-git magit-run-git-async
          magit-run-git-sequencer magit-sequencer-process-sentinel
          magit-this-process magit-process-sentinel
          *magit-process-raise-error*)
    (only (schemacs external magit magit-mode)
          magit-refresh)
    (only (schemacs external magit magit-section)
          magit-insert-section magit-insert-heading magit--propertize-face
          magit-register-section-hook! magit-region-values)
    (only (schemacs external magit magit-log)
          magit-log-select)
    (only (schemacs external magit git-rebase)
          git-rebase-current-line)
    (only (schemacs external magit magit-merge)
          magit-merge:--strategy magit-merge:--strategy-option
          magit-merge-squash)
    (only (schemacs external magit magit-diff)
          magit-diff:--diff-algorithm)
    (only (schemacs external magit magit)
          magit:--gpg-sign magit:--signoff))

  (begin

    (define (%opt rest n)
      (let loop ((l rest) (i 0))
        (cond ((null? l) #f) ((= i n) (car l)) (else (loop (cdr l) (+ i 1))))))

    (define (%nil? x) (or (not x) (null? x)))

    (define (%match-str n) (match-string-no-properties n))

    ;;----------------------------------------------------------------
    ;; Faces (`magit-sequence.el:49-92')
    ;;----------------------------------------------------------------

    (defface 'magit-sequence-pick
      '((#t :inherit default))
      "Face used in sequence sections."
      ':group 'magit-faces)

    (defface 'magit-sequence-stop
      '((((class color) (background light)) :foreground "DarkOliveGreen4")
        (((class color) (background dark)) :foreground "DarkSeaGreen2"))
      "Face used in sequence sections."
      ':group 'magit-faces)

    (defface 'magit-sequence-part
      '((((class color) (background light)) :foreground "Goldenrod4")
        (((class color) (background dark)) :foreground "LightGoldenrod2"))
      "Face used in sequence sections."
      ':group 'magit-faces)

    (defface 'magit-sequence-head
      '((((class color) (background light)) :foreground "SkyBlue4")
        (((class color) (background dark)) :foreground "LightSkyBlue1"))
      "Face used in sequence sections."
      ':group 'magit-faces)

    (defface 'magit-sequence-drop
      '((((class color) (background light)) :foreground "IndianRed")
        (((class color) (background dark)) :foreground "IndianRed"))
      "Face used in sequence sections."
      ':group 'magit-faces)

    (defface 'magit-sequence-done
      '((#t :inherit magit-hash))
      "Face used in sequence sections."
      ':group 'magit-faces)

    (defface 'magit-sequence-onto
      '((#t :inherit magit-sequence-done))
      "Face used in sequence sections."
      ':group 'magit-faces)

    (defface 'magit-sequence-exec
      '((#t :inherit magit-hash))
      "Face used in sequence sections."
      ':group 'magit-faces)

    ;;----------------------------------------------------------------
    ;; Variables and seams (`magit-sequence.el:135-139', `:550-556')
    ;;----------------------------------------------------------------

    ;; "The Perl executable." - `magit-sequence.el:136'.
    (define magit-perl-executable "perl")

    (define *magit-commit-amend-assert-function* (make-parameter #f))
    (define *magit-pull--pushbranch-description-function*
      (make-parameter #f))
    (define *magit--select-push-remote-function* (make-parameter #f))
    (define *magit-branch-read-args-function* (make-parameter #f))

    (define (%magit-commit-amend-assert . rest)
      (let ((f (*magit-commit-amend-assert-function*)))
        (if f
            (apply f rest)
            (error "magit-commit-amend-assert: (schemacs external magit magit-commit) is not ported"))))

    (define (magit-pull--pushbranch-description)
      (let ((f (*magit-pull--pushbranch-description-function*)))
        (if f (f) "push-remote")))

    (define (%magit--select-push-remote what)
      (let ((f (*magit--select-push-remote-function*)))
        (if f
            (f what)
            (error "magit--select-push-remote: (schemacs external magit magit-pull) is not ported"))))

    (define (%magit-branch-read-args prompt default-start)
      (let ((f (*magit-branch-read-args-function*)))
        (if f
            (f prompt default-start)
            (error "magit-branch-read-args: (schemacs external magit magit-branch) is not ported"))))

    ;;----------------------------------------------------------------
    ;; In-progress predicates (`magit-sequence.el:362-369', `:419-426',
    ;; `:520-522', `:873-881'), moved up - see the header
    ;;----------------------------------------------------------------

    (define (magit-cherry-pick-in-progress-p)
      ;; .git/sequencer/todo does not exist when there is only one
      ;; commit left.
      (let ((dir (magit-gitdir)))
        (or (file-exists-p (expand-file-name "CHERRY_PICK_HEAD" dir))
            ;; And CHERRY_PICK_HEAD does not exist when a conflict
            ;; happens while picking a series of commits with
            ;; --no-commit.
            (let ((line (magit-file-line
                         (expand-file-name "sequencer/todo" dir))))
              (and line (string-prefix-p "pick" line))))))

    (define (magit-revert-in-progress-p)
      ;; .git/sequencer/todo does not exist when there is only one
      ;; commit left.
      (let ((dir (magit-gitdir)))
        (or (file-exists-p (expand-file-name "REVERT_HEAD" dir))
            ;; And REVERT_HEAD does not exist when a conflict happens
            ;; while reverting a series of commits with --no-commit.
            (let ((line (magit-file-line
                         (expand-file-name "sequencer/todo" dir))))
              (and line (string-prefix-p "revert" line))))))

    (define (magit-am-in-progress-p)
      (file-exists-p (expand-file-name "rebase-apply/applying"
                                       (magit-gitdir))))

    (define (magit-rebase-in-progress-p)
      "Return t if a rebase is in progress."
      (let ((dir (magit-gitdir)))
        (or (file-exists-p (expand-file-name "rebase-merge" dir))
            (file-exists-p (expand-file-name "rebase-apply/onto" dir)))))

    (define (magit-sequencer-in-progress-p)
      (or (magit-cherry-pick-in-progress-p)
          (magit-revert-in-progress-p)))

    ;;----------------------------------------------------------------
    ;; Common (`magit-sequence.el:93-133')
    ;;----------------------------------------------------------------

    (define-command (magit-sequencer-continue)
      "Resume the current cherry-pick or revert sequence."
      (interactive '())
      (cond
       ((not (magit-sequencer-in-progress-p))
        (user-error "No cherry-pick or revert in progress"))
       ((magit-anything-unmerged-p)
        (user-error "Cannot continue due to unresolved conflicts"))
       (else
        (magit-run-git-sequencer
         (if (magit-revert-in-progress-p) "revert" "cherry-pick")
         "--continue"))))

    (define-command (magit-sequencer-skip)
      "Skip the stopped at commit during a cherry-pick or revert sequence."
      (interactive '())
      (unless (magit-sequencer-in-progress-p)
        (user-error "No cherry-pick or revert in progress"))
      (magit-call-git "reset" "--hard")
      (magit-sequencer-continue))

    (define-command (magit-sequencer-abort)
      "Abort the current cherry-pick or revert sequence.
This discards all changes made since the sequence started."
      (interactive '())
      (cond
       ((not (magit-sequencer-in-progress-p))
        (user-error "No cherry-pick or revert in progress"))
       ((magit-revert-in-progress-p)
        (magit-confirm 'abort-revert "Really abort revert")
        (magit-run-git-sequencer "revert" "--abort"))
       ((magit-confirm 'abort-cherry-pick "Really abort cherry-pick")
        (magit-run-git-sequencer "cherry-pick" "--abort"))))

    ;;----------------------------------------------------------------
    ;; Cherry-Pick (`magit-sequence.el:134-369')
    ;;----------------------------------------------------------------

    (define (magit-cherry-pick-read-args prompt)
      (list (or (nreverse (magit-region-values 'commit))
                (magit-read-other-branch-or-commit prompt))
            (transient-args 'magit-cherry-pick)))

    (define (magit--cherry-move-read-args verb away fn . rest)
      (let ((allow-detached (and (pair? rest) (car rest))))
        (let ((commits (or (nreverse (magit-region-values 'commit))
                           (list (let ((reader (if away
                                                   magit-read-branch-or-commit
                                                   magit-read-other-branch-or-commit)))
                                   (reader (format "%s cherry" (capitalize verb)))))))
              (current (or (magit-get-current-branch)
                           (and allow-detached (magit-rev-parse "HEAD")))))
          (unless current
            (user-error "Cannot ~a cherries while HEAD is detached" verb))
          (let ((reachable (magit-rev-ancestor-p (car commits) current))
                (msg "Cannot ~a cherries that ~a reachable from HEAD"))
            (cond ((and (not away) reachable)
                   (user-error msg verb "are"))
                  ((and away (not reachable))
                   (user-error msg verb "are not"))))
          (append (list commits)
                  (fn commits)
                  (list (transient-args 'magit-cherry-pick))))))

    (define (magit--cherry-spinoff-read-args verb)
      (magit--cherry-move-read-args
       verb #t
       (lambda (commits)
         (%magit-branch-read-args
          (format "Create branch from ~a cherries" (length commits))
          (magit-get-upstream-branch)))))

    (define-command (magit-cherry-copy commits . rest)
      "Copy COMMITS from another branch onto the current branch.
Prompt for a commit, defaulting to the commit at point.  If
the region selects multiple commits, then pick all of them,
without prompting."
      (interactive (magit-cherry-pick-read-args "Cherry-pick"))
      (magit--cherry-pick commits (and (pair? rest) (car rest))))

    (define-command (magit-cherry-apply commits . rest)
      "Apply the changes in COMMITS but do not commit them.
Prompt for a commit, defaulting to the commit at point.  If
the region selects multiple commits, then apply all of them,
without prompting."
      (interactive (magit-cherry-pick-read-args "Apply changes from commit"))
      (magit--cherry-pick commits
                         (cons "--no-commit"
                               (delete "--ff"
                                       (or (and (pair? rest) (car rest)) '())))))

    (define-command (magit-cherry-harvest commits branch . rest)
      "Move COMMITS from another BRANCH onto the current branch.
Remove the COMMITS from BRANCH and stay on the current branch.
If a conflict occurs, then you have to fix that and finish the
process manually."
      (interactive
       (magit--cherry-move-read-args
        "harvest" #f
        (lambda (commits)
          (list (let ((branches (magit-list-containing-branches
                                 (car commits))))
                  (case (length branches)
                    ((0) #f)
                    ((1) (car branches))
                    (else (magit-completing-read
                           (let ((len (length commits)))
                             (if (= len 1)
                                 "Remove 1 cherry from branch"
                                 (format "Remove ~a cherries from branch"
                                         len)))
                           branches #f #t))))))))
      (magit--cherry-move commits branch (magit-get-current-branch)
                          (and (pair? rest) (car rest)) #f #t))

    (define-command (magit-cherry-donate commits branch . rest)
      "Move COMMITS from the current branch onto another existing BRANCH.
Remove COMMITS from the current branch and stay on that branch.
If a conflict occurs, then you have to fix that and finish the
process manually.  `HEAD' is allowed to be detached initially."
      (interactive
       (magit--cherry-move-read-args
        "donate" #t
        (lambda (commits)
          (list (magit-read-other-branch
                 (let ((len (length commits)))
                   (if (= len 1)
                       "Move 1 cherry to branch"
                       (format "Move ~a cherries to branch" len))))))
        'allow-detached))
      (magit--cherry-move commits
                          (or (magit-get-current-branch)
                              (magit-rev-parse "HEAD"))
                          branch (and (pair? rest) (car rest))))

    (define-command (magit-cherry-spinout commits branch start-point . rest)
      "Move COMMITS from the current branch onto a new BRANCH.
Remove COMMITS from the current branch and stay on that branch.
If a conflict occurs, then you have to fix that and finish the
process manually."
      (interactive (magit--cherry-spinoff-read-args "spinout"))
      (magit--cherry-move commits (magit-get-current-branch) branch
                          (and (pair? rest) (car rest)) start-point))

    (define-command (magit-cherry-spinoff commits branch start-point . rest)
      "Move COMMITS from the current branch onto a new BRANCH.
Remove COMMITS from the current branch and checkout BRANCH.
If a conflict occurs, then you have to fix that and finish
the process manually."
      (interactive (magit--cherry-spinoff-read-args "spinoff"))
      (magit--cherry-move commits (magit-get-current-branch) branch
                          (and (pair? rest) (car rest)) start-point #t))

    (define (magit--cherry-move commits src dst args
                                . rest)
      (let ((start-point (and (pair? rest) (car rest)))
            (checkout-dst (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (let ((current (magit-get-current-branch)))
          (unless (magit-branch-p dst)
            (parameterize ((*magit-process-raise-error* #t))
              (magit-call-git "branch" dst start-point))
            (let ((upstream (magit-get-indirect-upstream-branch start-point)))
              (when upstream
                (magit-call-git "branch" "--set-upstream-to" upstream dst))))
          (unless (equal? dst current)
            (parameterize ((*magit-process-raise-error* #t))
              (magit-call-git "checkout" dst)))
          (if (not src) ; harvest only
              (magit--cherry-pick commits args)
              (let ((tip (car (last commits)))
                    (keep (concat (car commits) "^")))
                (magit--cherry-pick commits args)
                (set-process-sentinel
                 magit-this-process
                 (lambda (process event)
                   (when (memq (process-status process) '(exit signal))
                     (if (> (process-exit-status process) 0)
                         (magit-process-sentinel process event)
                         (begin
                           (process-put process 'inhibit-refresh #t)
                           (magit-process-sentinel process event)
                           (cond
                            ((magit-rev-equal tip src)
                             (magit-call-git "update-ref"
                                             "-m" (format "reset: moving to ~a" keep)
                                             (magit-ref-fullname src)
                                             keep tip)
                             (if (not checkout-dst)
                                 (magit-run-git "checkout" src)
                                 (magit-refresh)))
                            (else
                             (magit-git "checkout" src)
                             (with-environment-variables
                                 (("GIT_SEQUENCE_EDITOR"
                                   (format "~a -i -ne '/^pick (~a)/ or print'"
                                           magit-perl-executable
                                           (mapconcat magit-rev-abbrev commits "|"))))
                               (magit-run-git-sequencer "rebase" "-i" keep))
                             (when checkout-dst
                               (set-process-sentinel
                                magit-this-process
                                (lambda (process event)
                                  (when (memq (process-status process) '(exit signal))
                                    (if (> (process-exit-status process) 0)
                                        (magit-process-sentinel process event)
                                        (begin
                                          (process-put process 'inhibit-refresh #t)
                                          (magit-process-sentinel process event)
                                          (magit-run-git "checkout" dst)))))))))))))))))))

    (define (magit--cherry-pick commits args . rest)
      (let ((revert (and (pair? rest) (car rest))))
        (let ((command (if revert "revert" "cherry-pick")))
          (when (string? commits)
            (set! commits (if (string-search ".." commits)
                              (split-string commits "\\.\\.")
                              (list commits))))
          (magit-run-git-sequencer
           (if revert "revert" "cherry-pick")
           (let ((merges (seq-filter magit-merge-commit-p commits)))
             (cond
              ((not (pair? merges))
               (seq-remove (lambda (a) (string-prefix-p "--mainline=" a))
                           (or args '())))
              ((pair? (cl-set-difference commits merges ':test equal?))
               (user-error "Cannot ~a merge and non-merge commits at once"
                           command))
              ((seq-find (lambda (a) (string-prefix-p "--mainline=" a)) args)
               args)
              (else
               (cons (format "--mainline=~a"
                             (read-number "Replay merges relative to parent: "))
                     args))))
           commits))))

    ;;----------------------------------------------------------------
    ;; Revert (`magit-sequence.el:371-426')
    ;;----------------------------------------------------------------

    (define (magit-revert-read-args prompt)
      (list (or (magit-region-values 'commit)
                (magit-read-branch-or-commit prompt))
            (transient-args 'magit-revert)))

    (define-command (magit-revert-and-commit commit . rest)
      "Revert COMMIT by creating a new commit.
Prompt for a commit, defaulting to the commit at point.  If
the region selects multiple commits, then revert all of them,
without prompting."
      (interactive (magit-revert-read-args "Revert commit"))
      (magit--cherry-pick commit (and (pair? rest) (car rest)) #t))

    (define-command (magit-revert-no-commit commit . rest)
      "Revert COMMIT by applying it in reverse to the worktree.
Prompt for a commit, defaulting to the commit at point.  If
the region selects multiple commits, then revert all of them,
without prompting."
      (interactive (magit-revert-read-args "Revert changes"))
      (magit--cherry-pick commit (cons "--no-commit"
                                       (and (pair? rest) (car rest) '()))
                         #t))

    ;;----------------------------------------------------------------
    ;; Patch (`magit-sequence.el:428-522')
    ;;----------------------------------------------------------------

    (define (magit-am-arguments)
      (transient-args 'magit-am))

    (define-command (magit-am-apply-patches . rest)
      "Apply the patches FILES."
      (interactive
       (list (or (magit-region-values 'file)
                 (list (let ((default (magit-file-at-point)))
                         (read-file-name
                          (if default
                              (format "Apply patch (~a): " default)
                              "Apply patch: ")
                          #f default))))
             (magit-am-arguments)))
      (let ((files (and (pair? rest) (car rest))))
        (magit-run-git-sequencer "am" (and (pair? rest) (pair? (cdr rest))
                                           (cadr rest))
                                 "--"
                                 (mapcar (lambda (x)
                                           (magit-convert-filename-for-git
                                            (expand-file-name x)))
                                         files))))

    (define-command (magit-am-apply-maildir maildir . rest)
      "Apply the patches from MAILDIR."
      (interactive (list (read-file-name "Apply mbox or Maildir: ")
                         (magit-am-arguments)))
      (magit-run-git-sequencer "am" (and (pair? rest) (car rest))
                               (magit-convert-filename-for-git
                                (expand-file-name maildir))))

    (define-command (magit-am-continue)
      "Resume the current patch applying sequence."
      (interactive '())
      (cond
       ((not (magit-am-in-progress-p))
        (user-error "Not applying any patches"))
       ((magit-anything-unstaged-p #t)
        (user-error "Cannot continue due to unstaged changes"))
       ((magit-run-git-sequencer "am" "--continue"))))

    (define-command (magit-am-skip)
      "Skip the stopped at patch during a patch applying sequence."
      (interactive '())
      (unless (magit-am-in-progress-p)
        (user-error "Not applying any patches"))
      (magit-run-git-sequencer "am" "--skip"))

    (define-command (magit-am-abort)
      "Abort the current patch applying sequence.
This discards all changes made since the sequence started."
      (interactive '())
      (unless (magit-am-in-progress-p)
        (user-error "Not applying any patches"))
      (magit-run-git "am" "--abort"))

    ;;----------------------------------------------------------------
    ;; Rebase (`magit-sequence.el:524-893')
    ;;----------------------------------------------------------------

    (define (magit-rebase-merges-select-mode . _ignore)
      (magit-read-char-case #f #t
        (#\n "[n]o-rebase-cousins" "no-rebase-cousins")
        (#\r "[r]ebase-cousins" "rebase-cousins")))

    (define (magit-rebase-arguments)
      (transient-args 'magit-rebase))

    (define (magit-git-rebase target args)
      (magit-run-git-sequencer "rebase" args target))

    (define-command (magit-rebase-branch target . rest)
      "Rebase the current branch onto a branch read in the minibuffer.
All commits that are reachable from `HEAD' but not from the
selected branch TARGET are being rebased."
      (interactive (list (magit-read-other-branch-or-commit "Rebase onto")
                         (magit-rebase-arguments)))
      (let ((args (and (pair? rest) (car rest))))
        (message "Rebasing...")
        (magit-git-rebase target args)
        (message "Rebasing...done")))

    (define-command (magit-rebase-subset newbase start . rest)
      "Rebase a subset of the current branch's history onto a new base.
Rebase commits from START to `HEAD' onto NEWBASE.
START has to be selected from a list of recent commits."
      (interactive (list (magit-read-other-branch-or-commit
                          "Rebase subset onto" #f
                          (magit-get-upstream-branch))
                         #f
                         (magit-rebase-arguments)))
      (let ((args (and (pair? rest) (car rest))))
        (cond
         (start
          (message "Rebasing...")
          (magit-run-git-sequencer "rebase" "--onto" newbase start args)
          (message "Rebasing...done"))
         (else
          (magit-log-select
           (lambda (commit)
             (magit-rebase-subset newbase (concat commit "^") args))
           (concat "Type %p on a commit to rebase it "
                   "and commits above it onto " newbase ","))))))

    (define (magit-rebase-interactive-1 commit args message
                                       . rest)
      (let ((editor (and (pair? rest) (car rest)))
            (delay-edit-confirm (and (pair? rest) (pair? (cdr rest))
                                     (cadr rest)))
            (noassert (and (pair? rest) (pair? (cddr rest))
                           (car (cddr rest))))
            (confirm (and (pair? rest) (pair? (cddr rest))
                          (pair? (cdr (cddr rest)))
                          (cadr (cddr rest))))
            (exact (and (pair? rest) (pair? (cddr rest))
                        (pair? (cdr (cddr rest)))
                        (pair? (cddr (cddr rest)))
                        (car (cddr (cddr rest))))))
        (cond ((not commit) #f)
              ((not (magit-rev-ancestor-p commit "HEAD"))
               (user-error "~a isn't an ancestor of HEAD" commit))
              ((not (magit-commit-parents commit))
               (set! args (cons "--root" args)))
              ((not exact)
               (set! commit (concat commit "^"))))
        (when (and commit (not noassert))
          (set! commit (magit-rebase-interactive-assert
                        commit delay-edit-confirm
                        (seq-some (lambda (a)
                                    (string-prefix-p "--rebase-merges" a))
                                  args))))
        (if (and commit (not confirm))
            (parameterize ((*process-environment* (append *process-environment* '())))
              (when editor
                (setenv "GIT_SEQUENCE_EDITOR"
                        (if (procedure? editor)
                            (editor commit)
                            editor)))
              (magit-run-git-sequencer "rebase" "-i" args
                                       (and (not (member "--root" args))
                                            commit)))
            (magit-log-select
             (lambda (commit)
               ;; In some cases (currently just
               ;; magit-rebase-remove-commit), "-c commentChar=#" is
               ;; added to the global arguments for git.  Ensure that
               ;; the same happens when we chose the commit via
               ;; magit-log-select, below.
               (parameterize ((magit-git-global-arguments
                               (list-copy-args magit-git-global-arguments)))
                 (magit-rebase-interactive-1 commit args
                                             message editor
                                             delay-edit-confirm noassert)))
             message))))

    (define (list-copy-args l) (append l '()))

    (define magit--rebase-published-symbol #f)
    (define magit--rebase-public-edit-confirmed '())

    (define (magit-rebase-interactive-assert since . rest)
      (let ((delay-edit-confirm (and (pair? rest) (car rest)))
            (rebase-merges (and (pair? rest) (pair? (cdr rest))
                                (cadr rest))))
        (let* ((commit (magit-rebase--target-commit since))
               (branches (magit-list-publishing-branches commit)))
          (set! magit--rebase-public-edit-confirmed
                (delete (magit-toplevel) magit--rebase-public-edit-confirmed))
          (when (and (pair? branches)
                     (or (not delay-edit-confirm)
                         ;; The user might have stopped at a published
                         ;; commit merely to add new commits *after* it.
                         ;; Try not to ask users whether they really
                         ;; want to edit public commits, when they don't
                         ;; actually intend to do so.
                         (not (all (lambda (b) (magit-rev-equal b commit))
                                   branches))))
            (let ((m1 "Some of these commits have already been published to ")
                  (m2 ".\nDo you really want to modify them"))
              (magit-confirm (or magit--rebase-published-symbol
                                 'rebase-published)
                             (concat m1 "%s" m2)
                             (concat m1 "%d public branches" m2)
                             #f branches))
            (set! magit--rebase-public-edit-confirmed
                  (cons (magit-toplevel) magit--rebase-public-edit-confirmed)))
          (if (and (pair? (magit-git-lines "rev-list" "--merges"
                                           (concat since "..HEAD")))
                   (not rebase-merges))
              (magit-read-char-case "Proceed despite merge in rebase range?  " #f
                (#\c "[c]ontinue" since)
                (#\s "[s]elect other" #f)
                (#\a "[a]bort" (user-error "Quit")))
              since))))

    (define (magit-rebase--target-commit since)
      (if (string-suffix-p "^" since)
          ;; If SINCE is "REV^", then the user selected
          ;; "REV", which is the first commit that will
          ;; be replaced.  (from^..to] <=> [from..to]
          (substring since 0 (- (string-length since) 1))
          ;; The "--root" argument is being used.
          since))

    (define magit-rebase-interactive-include-selected #t)

    (define-command (magit-rebase-interactive commit . rest)
      "Start an interactive rebase sequence."
      (interactive (list (magit-commit-at-point)
                         (magit-rebase-arguments)))
      (magit-rebase-interactive-1 commit (and (pair? rest) (car rest))
                                  "Type %p on a commit to rebase it and all commits above it,"
                                  #f #t #f #f
                                  (not magit-rebase-interactive-include-selected)))

    (define-command (magit-rebase-autosquash select . rest)
      "Combine squash and fixup commits with their intended targets.
By default only squash into commits that are not reachable from
the upstream branch.  If no upstream is configured or with a prefix
argument, prompt for the first commit to potentially squash into."
      (interactive (list (current-prefix-arg)
                         (magit-rebase-arguments)))
      (magit-rebase-interactive-1
       (and (not select)
            (let ((upstream (magit-get-upstream-branch)))
              (and upstream (magit-merge-base upstream "HEAD"))))
       (nconc (list "--autosquash" "--keep-empty")
              (and (pair? rest) (car rest)))
       "Type %p on a commit to squash into it and then rebase as necessary,"
       "true" #f #t #f #t))

    (define-command (magit-rebase-edit-commit commit . rest)
      "Edit a single older commit using rebase."
      (interactive (list (magit-commit-at-point)
                         (magit-rebase-arguments)))
      (magit-rebase-interactive-1 commit (and (pair? rest) (car rest))
                                  "Type %p on a commit to edit it,"
                                  (lambda (since)
                                    (magit-rebase--perl-editor 'edit since))
                                  #t))

    (define-command (magit-rebase-reword-commit commit . rest)
      "Reword a single older commit using rebase."
      (interactive (list (magit-commit-at-point)
                         (magit-rebase-arguments)))
      (magit-rebase-interactive-1 commit (and (pair? rest) (car rest))
                                  "Type %p on a commit to reword its message,"
                                  (lambda (since)
                                    (magit-rebase--perl-editor 'reword since))))

    (define-command (magit-rebase-remove-commit commit . rest)
      "Remove a single older commit using rebase."
      (interactive (list (magit-commit-at-point)
                         (magit-rebase-arguments)))
      ;; magit-rebase--perl-editor assumes that the comment character
      ;; is "#".
      (parameterize ((magit-git-global-arguments
                      (nconc (list "-c" "core.commentChar=#")
                             (magit-git-global-arguments))))
        (magit-rebase-interactive-1 commit (and (pair? rest) (car rest))
                                    "Type %p on a commit to remove it,"
                                    (lambda (since)
                                      (magit-rebase--perl-editor 'remove since))
                                    #f #f #t)))

    (define (magit-rebase--perl-editor action since)
      (let ((commit (magit-rev-abbrev (magit-rebase--target-commit since))))
        (format "%s -i -p -e '++$x if not $x and s/^pick %s/%s %s/'"
                magit-perl-executable
                commit
                (case action
                  ((edit)   "edit")
                  ((remove) "noop\n# pick")
                  ((reword) "reword")
                  (else (error "Unknown action: ~a" action)))
                commit)))

    (define-command (magit-rebase-continue . rest)
      "Restart the current rebasing operation.
In some cases this pops up a commit message buffer for you do
edit.  With a prefix argument the old message is reused as-is."
      (interactive "P")
      (let ((noedit (and (pair? rest) (car rest))))
        (cond
         ((not (magit-rebase-in-progress-p))
          (user-error "No rebase in progress"))
         ((magit-anything-unstaged-p #t)
          (user-error "Cannot continue rebase with unstaged changes"))
         (else
          (let ((dir (magit-gitdir)))
            (when (and (magit-anything-staged-p)
                       (file-exists-p (expand-file-name "rebase-merge" dir))
                       (not (member (magit-toplevel)
                                    magit--rebase-public-edit-confirmed)))
              (%magit-commit-amend-assert
               (magit-file-line
                (expand-file-name "rebase-merge/orig-head" dir)))))
          (if noedit
              (parameterize ((*process-environment*
                              (cons "GIT_EDITOR=true" *process-environment*)))
                (magit-run-git-async (magit--rebase-resume-command)
                                     "--continue")
                (set-process-sentinel magit-this-process
                                      magit-sequencer-process-sentinel)
                magit-this-process)
              (magit-run-git-sequencer (magit--rebase-resume-command)
                                       "--continue"))))))

    (define-command (magit-rebase-skip)
      "Skip the current commit and restart the current rebase operation."
      (interactive '())
      (unless (magit-rebase-in-progress-p)
        (user-error "No rebase in progress"))
      (magit-run-git-sequencer (magit--rebase-resume-command) "--skip"))

    (define-command (magit-rebase-edit)
      "Edit the todo list of the current rebase operation."
      (interactive '())
      (unless (magit-rebase-in-progress-p)
        (user-error "No rebase in progress"))
      (magit-run-git-sequencer "rebase" "--edit-todo"))

    (define-command (magit-rebase-abort)
      "Abort the current rebase operation, restoring the original branch."
      (interactive '())
      (unless (magit-rebase-in-progress-p)
        (user-error "No rebase in progress"))
      (magit-confirm 'abort-rebase "Abort this rebase")
      (magit-run-git (magit--rebase-resume-command) "--abort"))

    (define (magit--rebase-resume-command)
      (if (file-exists-p (expand-file-name "rebase-recursive"
                                           (magit-gitdir)))
          "rbr"
          "rebase"))

    (define (magit-rebase--get-state-lines file)
      (and (magit-rebase-in-progress-p)
           (let ((dir (magit-gitdir)))
             (magit-file-line
              (expand-file-name
               (concat (if (file-directory-p
                            (expand-file-name "rebase-merge" dir))
                           "rebase-merge/"
                           "rebase-apply/")
                       file)
               dir)))))

    ;;----------------------------------------------------------------
    ;; Prefixes (`magit-sequence.el:140-170', `:374-395', `:431-460',
    ;; `:526-575')
    ;;----------------------------------------------------------------

    (transient-define-argument magit-cherry-pick:--mainline ()
      :description "Replay merge relative to parent"
      :class 'transient-option
      :shortarg "-m"
      :argument "--mainline="
      :reader transient-read-number-N+)

    (transient-define-prefix magit-cherry-pick ()
      "Apply or transplant commits."
      :man-page "git-cherry-pick"
      :value '("--ff")
      :incompatible '(("--ff" "-x"))
      #("Arguments"
        :if-not magit-sequencer-in-progress-p
        (magit-cherry-pick:--mainline)
        ("=s" magit-merge:--strategy)
        ("-F" "Attempt fast-forward"               "--ff")
        ("-x" "Reference cherry in commit message" "-x")
        ("-e" "Edit commit messages"               ("-e" "--edit"))
        (magit:--gpg-sign)
        (magit:--signoff))
      #(:if-not magit-sequencer-in-progress-p
        #("Apply here"
          ("A" "Pick"    magit-cherry-copy)
          ("a" "Apply"   magit-cherry-apply)
          ("h" "Harvest" magit-cherry-harvest)
          ("m" "Squash"  magit-merge-squash))
        #("Apply elsewhere"
          ("d" "Donate"  magit-cherry-donate)
          ("n" "Spinout" magit-cherry-spinout)
          ("s" "Spinoff" magit-cherry-spinoff)))
      #("Actions"
        :if magit-sequencer-in-progress-p
        ("A" "Continue" magit-sequencer-continue)
        ("s" "Skip"     magit-sequencer-skip)
        ("a" "Abort"    magit-sequencer-abort)))

    (transient-define-prefix magit-revert ()
      "Revert existing commits, with or without creating new commits."
      :man-page "git-revert"
      :value '("--edit")
      #("Arguments"
        :if-not magit-sequencer-in-progress-p
        (magit-cherry-pick:--mainline)
        ("-e" "Edit commit message"       ("-e" "--edit"))
        ("-E" "Don't edit commit message" "--no-edit")
        ("=s" magit-merge:--strategy)
        (magit:--gpg-sign)
        (magit:--signoff))
      #("Actions"
        :if-not magit-sequencer-in-progress-p
        ("V" "Revert commit(s)" magit-revert-and-commit)
        ("v" "Revert changes"   magit-revert-no-commit))
      #("Actions"
        :if magit-sequencer-in-progress-p
        ("V" "Continue" magit-sequencer-continue)
        ("s" "Skip"     magit-sequencer-skip)
        ("a" "Abort"    magit-sequencer-abort)))

    (transient-define-argument magit-apply:-p ()
      :description "Remove leading slashes from paths"
      :class 'transient-option
      :argument "-p"
      :allow-empty #t
      :reader transient-read-number-N+)

    (transient-define-prefix magit-am ()
      "Apply patches received by email."
      :man-page "git-am"
      :value '("--3way")
      #("Arguments"
        :if-not magit-am-in-progress-p
        ("-3" "Fall back on 3way merge"           ("-3" "--3way"))
        ("-R" "Reject only failed hunks"          "--reject")
        (magit-apply:-p)
        ("-c" "Remove text before scissors line"  ("-c" "--scissors"))
        ("-k" "Inhibit removal of email cruft"    ("-k" "--keep"))
        ("-b" "Limit removal of email cruft"      "--keep-non-patch")
        ("-d" "Use author date as committer date" "--committer-date-is-author-date")
        ("-t" "Use current time as author date"   "--ignore-date")
        (magit:--gpg-sign)
        (magit:--signoff))
      #("Apply"
        :if-not magit-am-in-progress-p
        ("m" "maildir"     magit-am-apply-maildir)
        ("w" "patches"     magit-am-apply-patches)
        ("a" "plain patch" magit-patch-apply))
      #("Actions"
        :if magit-am-in-progress-p
        ("w" "Continue" magit-am-continue)
        ("s" "Skip"     magit-am-skip)
        ("a" "Abort"    magit-am-abort)))

    (define (magit-rebase--upstream-description)
      (let ((branch (magit-get-current-branch)))
        (and branch
             (or (magit-get-upstream-branch branch)
                 (let ((remote (magit-get "branch" branch "remote"))
                       (merge (magit-get "branch" branch "merge"))
                       (u (magit--propertize-face "@{upstream}" 'bold)))
                   (cond
                    ((magit--unnamed-upstream-p remote merge)
                     (concat u ", replacing unnamed"))
                    ((magit--valid-upstream-p remote merge)
                     (concat u ", replacing non-existent"))
                    ((or remote merge)
                     (concat u ", replacing invalid"))
                    (else (concat u ", setting that"))))))))

    (transient-define-argument magit-rebase:--exec ()
      :description "Run command after commits"
      :class 'transient-option
      :shortarg "-x"
      :argument "--exec="
      :reader read-shell-command)

    (transient-define-prefix magit-rebase ()
      "Transplant commits and/or modify existing commits."
      :man-page "git-rebase"
      :value '("--autostash")
      #("Arguments"
        :if-not magit-rebase-in-progress-p
        ("-k" "Keep empty commits"       "--keep-empty")
        ("-p" "Preserve merges"          ("-p" "--preserve-merges")
         :if (llama magit-git-version< "2.33.0"))
        ("-r" "Rebase merges"            ("-r" "--rebase-merges=")
         magit-rebase-merges-select-mode)
        ("-u" "Update branches"          "--update-refs"
         :if (llama magit-git-version>= "2.38.0"))
        (7 magit-merge:--strategy)
        (7 magit-merge:--strategy-option)
        (7 "=X" magit-diff:--diff-algorithm :argument "-Xdiff-algorithm=")
        (7 "-f" "Force rebase"           ("-f" "--force-rebase"))
        ("-d" "Use author date as committer date" "--committer-date-is-author-date")
        ("-t" "Use current time as author date"   "--ignore-date")
        ("-a" "Autosquash"               "--autosquash")
        ("-A" "Autostash"                "--autostash")
        ("-i" "Interactive"              ("-i" "--interactive"))
        ("-h" "Disable hooks"            "--no-verify")
        (7 magit-rebase:--exec)
        (magit:--gpg-sign)
        (magit:--signoff))
      #(:if-not magit-rebase-in-progress-p
        :description (llama format
                            (propertize "Rebase %s onto" ':face 'transient-heading)
                            (propertize (or (magit-get-current-branch) "HEAD")
                                        ':face 'magit-branch-local))
        ("p" magit-rebase-onto-pushremote)
        ("u" magit-rebase-onto-upstream)
        ("e" "elsewhere" magit-rebase-branch))
      #("Rebase"
        :if-not magit-rebase-in-progress-p
        #(("i" "interactively"      magit-rebase-interactive)
          ("s" "a subset"           magit-rebase-subset))
        #(("m" "to modify a commit" magit-rebase-edit-commit)
          ("w" "to reword a commit" magit-rebase-reword-commit)
          ("k" "to remove a commit" magit-rebase-remove-commit))
        #(("f" "to autosquash"      magit-rebase-autosquash)
          (6 "t" "to change dates"  magit-reshelve-since)))
      #("Actions"
        :if magit-rebase-in-progress-p
        ("r" "Continue" magit-rebase-continue)
        ("s" "Skip"     magit-rebase-skip)
        ("e" "Edit"     magit-rebase-edit)
        ("a" "Abort"    magit-rebase-abort)))

    (transient-define-suffix magit-rebase-onto-pushremote (args)
      "Rebase the current branch onto its push-remote branch.

With a prefix argument or when the push-remote is either not
configured or unusable, then let the user first configure the
push-remote."
      :if magit-get-current-branch
      :description (magit-pull--pushbranch-description)
      (interactive (list (magit-rebase-arguments)))
      (let ((pair (%magit--select-push-remote "rebase onto that")))
        (magit-git-rebase (concat (cadr pair) "/" (car pair)) args)))

    (transient-define-suffix magit-rebase-onto-upstream (args)
      "Rebase the current branch onto its upstream branch.

With a prefix argument or when the upstream is either not
configured or unusable, then let the user first configure
the upstream."
      :if magit-get-current-branch
      :description (magit-rebase--upstream-description)
      (interactive (list (magit-rebase-arguments)))
      (let* ((branch (or (magit-get-current-branch)
                         (user-error "No branch is checked out")))
             (upstream (magit-get-upstream-branch branch)))
        (when (or (current-prefix-arg) (not upstream))
          (set! upstream
                (magit-read-upstream-branch
                 branch (format "Set upstream of ~a and rebase onto that"
                                branch)))
          (magit-set-upstream-branch branch upstream))
        (magit-git-rebase upstream args)))



    ;;----------------------------------------------------------------
    ;; Sections (`magit-sequence.el:895-1160')
    ;;----------------------------------------------------------------

    (define (magit-insert-sequencer-sequence)
      "Insert section for the on-going cherry-pick or revert sequence.
If no such sequence is in progress, do nothing."
      (let ((picking (magit-cherry-pick-in-progress-p)))
        (when (or picking (magit-revert-in-progress-p))
          (let ((dir (magit-gitdir)))
            (magit-insert-section (sequence)
              (magit-insert-heading (if picking "Cherry Picking" "Reverting"))
              (let ((lines (cdr (magit-file-lines
                                 (expand-file-name "sequencer/todo" dir)))))
                (when (pair? lines)
                  (dolist (line (nreverse lines))
                    (when (string-match
                           "^\\(pick\\|revert\\) \\([^ ]+\\) \\(.*\\)$" line)
                      (magit-bind-match-strings (cmd hash msg) line
                        (magit-insert-section (commit hash)
                          (insert (propertize cmd 'font-lock-face 'magit-sequence-pick)
                                  " " (propertize hash 'font-lock-face 'magit-hash)
                                  " " msg "\n")))))))
              (magit-sequence-insert-sequence
               (magit-file-line
                (expand-file-name (if picking "CHERRY_PICK_HEAD" "REVERT_HEAD")
                                  dir))
               (magit-file-line (expand-file-name "sequencer/head" dir)))
              (insert "\n"))))))

    (define (magit-insert-am-sequence)
      "Insert section for the on-going patch applying sequence.
If no such sequence is in progress, do nothing."
      (when (magit-am-in-progress-p)
        (magit-insert-section (rebase-sequence)
          (magit-insert-heading "Applying patches")
          (let* ((patches (nreverse (magit-rebase-patches)))
                 (dir (expand-file-name "rebase-apply" (magit-gitdir)))
                 (i (string-to-number
                     (magit-file-line (expand-file-name "last" dir))))
                 (cur (string-to-number
                       (magit-file-line (expand-file-name "next" dir)))))
            (let loop ()
              (when (and (pair? patches) (>= i cur))
                (let ((patch (car patches)))
                  (set! patches (cdr patches))
                  (let ((commit (magit-commit-oid
                                 (cadr (split-string (magit-file-line patch)))
                                 #t)))
                    (cond ((and commit (= i cur))
                           (magit-sequence-insert-commit
                            "stop" commit 'magit-sequence-stop))
                          ((= i cur)
                           (magit-sequence-insert-am-patch
                            "stop" patch 'magit-sequence-stop))
                          (commit
                           (magit-sequence-insert-commit
                            "pick" commit 'magit-sequence-pick))
                          (else
                           (magit-sequence-insert-am-patch
                            "pick" patch 'magit-sequence-pick)))))
                (decf i)
                (loop))))
          (magit-sequence-insert-sequence #f "ORIG_HEAD")
          (insert "\n"))))

    (define (magit-sequence-insert-am-patch type patch face)
      (magit-insert-section (file patch)
        (let ((title
               (let ((buf (current-buffer)))
                 (let ((text (with-temp-buffer
                               (insert-file-contents patch #f #f 4096)
                               (unless (re-search-forward "^Subject: " #f #t)
                                 (goto-char (point-min)))
                               (magit--eol-substring))))
                   text))))
          (insert (propertize type 'font-lock-face face)
                  " " (propertize (file-name-nondirectory patch)
                                  'font-lock-face 'magit-hash)
                  " " title
                  "\n"))))

    (define (magit-insert-rebase-sequence)
      "Insert section for the on-going rebase sequence.
If no such sequence is in progress, do nothing."
      (when (magit-rebase-in-progress-p)
        (let* ((gitdir (magit-gitdir))
               (mergep (file-directory-p (expand-file-name "rebase-merge" gitdir)))
               (dir (if mergep "rebase-merge/" "rebase-apply/"))
               (name (magit-file-line (expand-file-name (concat dir "head-name")
                                                        gitdir)))
               (onto (magit-file-line (expand-file-name (concat dir "onto")
                                                        gitdir)))
               (onto (or (magit-rev-name onto name)
                         (magit-rev-name onto "refs/heads/*") onto))
               (name (or (magit-rev-name name "refs/heads/*") name)))
          (magit-insert-section (rebase-sequence)
            (magit-insert-heading (format "Rebasing ~a onto ~a" name onto))
            (if mergep
                (magit-rebase-insert-merge-sequence onto)
                (magit-rebase-insert-apply-sequence onto))
            (insert "\n")))))

    (define (magit-rebase--todo)
      "Return `git-rebase-action' instances for remaining rebase actions.
These are ordered the same way they'll be sorted in the status
buffer (i.e., the reverse of how they will be applied)."
      (let ((comment-start (or (magit-get "core.commentChar") "#"))
            (commits '())
            (actions '()))
        (with-temp-buffer
          (insert-file-contents
           (expand-file-name "rebase-merge/git-rebase-todo" (magit-gitdir)))
          (let loop ()
            (unless (eobp)
              (let ((obj (git-rebase-current-line #t)))
                (when obj
                  (set! actions (cons obj actions))
                  (when (memq (oref obj action-type) '(commit merge))
                    (set! commits (cons obj commits)))))
              (forward-line)
              (loop))))
        (let* ((abbrevs
                (and commits
                     (magit-git-lines
                      "log" "--no-walk=unsorted" "--format=%h"
                      (mapcar (lambda (obj)
                                (if (eq? (oref obj action-type) 'merge)
                                    (let ((options (oref obj action-options)))
                                      (and (string-match "-[cC] \\([^ ]+\\)" options)
                                           (let ((options options)) (%match-str 1))))
                                    (oref obj target)))
                              commits))))
               (cs commits))
          (cl-assert (equal? (length commits) (length abbrevs)))
          (let loop ((cs cs) (abbrevs abbrevs))
            (when (and (pair? cs) (pair? abbrevs))
              (let ((obj (car cs))
                    (val (car abbrevs)))
                (oset obj abbrev val)
                (loop (cdr cs) (cdr abbrevs))))))
        actions))

    (define (magit-rebase-insert-merge-sequence onto)
      (dolist (obj (magit-rebase--todo))
        (let ((action-type (oref obj action-type))
              (action (oref obj action))
              (target (oref obj target))
              (abbrev (oref obj abbrev))
              (trailer (oref obj trailer)))
          (cond
           ((or (eq? action-type 'commit)
                (and (eq? action-type 'merge) abbrev))
            (magit-sequence-insert-commit action target 'magit-sequence-pick
                                          abbrev trailer))
           (action (magit-sequence-insert-step action target)))))
      (let ((dir (magit-gitdir)))
        (magit-sequence-insert-sequence
         (magit-file-line (expand-file-name "rebase-merge/stopped-sha" dir))
         onto
         (let ((lines (magit-file-lines
                       (expand-file-name "rebase-merge/done" dir))))
           (and (pair? lines)
                (cadr (split-string (car (last lines)))))))))

    (define (magit-rebase-insert-apply-sequence onto)
      (let* ((dir (magit-gitdir))
             (rewritten
              (mapcar (lambda (l) (car (split-string l)))
                      (magit-file-lines
                       (expand-file-name "rebase-apply/rewritten" dir))))
             (stop (magit-file-line
                    (expand-file-name "rebase-apply/original-commit" dir))))
        (dolist (patch (nreverse (cdr (magit-rebase-patches))))
          (let ((hash (cadr (split-string (magit-file-line patch)))))
            (unless (or (member hash rewritten)
                        (equal? hash stop))
              (magit-sequence-insert-commit "pick" hash 'magit-sequence-pick))))
        (magit-sequence-insert-sequence
         (magit-file-line (expand-file-name "rebase-apply/original-commit" dir))
         onto)))

    (define (magit-rebase-patches)
      (directory-files (expand-file-name "rebase-apply" (magit-gitdir))
                       #t "\\`[0-9]\\{4\\}\\'"))

    (define (magit-sequence-insert-sequence stop onto . rest)
      (let ((orig (and (pair? rest) (car rest))))
        (let ((head (magit-rev-parse "HEAD"))
              (done #f))
          (set! onto (if onto (magit-rev-parse onto) head))
          (set! done (mapcar (lambda (l) (split-string l "\0"))
                             (magit-git-lines "log" "--format=%H%x00%h%x00%s"
                                              (concat onto "..HEAD"))))
          (when (and stop (not (assoc (magit-rev-parse stop) done)))
            (let ((id (magit-patch-id stop)))
              (let ((matched (car (assoc id
                                         (mapcar (lambda (row)
                                                   (cons (magit-patch-id (car row))
                                                         row))
                                                 done)))))
                (if matched
                    (set! stop (cadr matched))
                    (begin
                      (cond
                       ((assoc-with (lambda (rev) (magit-rev-equal rev stop)) done)
                        ;; The commit's testament has been executed.
                        (magit-sequence-insert-commit "void" stop 'magit-sequence-drop))
                       ;; The faith of the commit is still undecided...
                       ((magit-anything-unmerged-p)
                        ;; ...and time travel isn't for the faint of heart.
                        (magit-sequence-insert-commit "join" stop 'magit-sequence-part))
                       ((magit-anything-modified-p #t)
                        ;; ...and the dust hasn't settled yet...
                        (magit-sequence-insert-commit
                         (let* ((staged (parameterize ((*magit--refresh-cache* #f))
                                           (magit-commit-tree "oO" #f "HEAD")))
                                (unstaged (parameterize ((*magit--refresh-cache* #f))
                                            (magit-commit-worktree "oO" "--reset"))))
                           (cond
                            ;; ...but we could end up at the same tree just
                            ;; by committing.
                            ((or (magit-rev-equal staged stop)
                                 (magit-rev-equal unstaged stop))
                             "goal")
                            ;; ...but the changes are still there, untainted.
                            ((or (equal? (magit-patch-id staged) id)
                                 (equal? (magit-patch-id unstaged) id))
                             "same")
                            ;; ...and some changes are gone and/or others
                            ;; were added.
                            (else "work")))
                         stop 'magit-sequence-part))
                       ;; The commit is definitely gone...
                       ((assoc-with (lambda (rev) (magit-rev-equal rev stop)) done)
                        ;; ...but all of its changes are still in effect.
                        (magit-sequence-insert-commit "poof" stop 'magit-sequence-drop))
                       (else
                        ;; ...and some changes are gone and/or other changes
                        ;; were added.
                        (magit-sequence-insert-commit "gone" stop 'magit-sequence-drop)))
                      (set! stop #f)))))
          (pcase-dolist (`(,rev ,abbrev ,msg) (mapcar (lambda (r)
                                                        (list (car r) (cadr r) (car (cddr r))))
                                                      done))
            (let ((row (cond ((equal? rev stop)
                              ;; ...but its reincarnation lives on.
                              ;; Or it didn't die in the first place.
                              (list (if (and (equal? rev head)
                                             (equal? (magit-patch-id rev)
                                                     (magit-patch-id orig)))
                                        "stop" ; We haven't done anything yet.
                                        "like") ; There are new commits.
                                    rev (if (equal? rev head)
                                            'magit-sequence-head
                                            'magit-sequence-stop)
                                    abbrev msg))
                             ((equal? rev head)
                              (list "done" rev 'magit-sequence-head abbrev msg))
                             (else (list "done" rev 'magit-sequence-done abbrev msg)))))
              (apply magit-sequence-insert-commit row))))
          (magit-sequence-insert-commit "onto" onto
                                        (if (equal? onto head)
                                            'magit-sequence-head
                                            'magit-sequence-onto)))))

    (define (assoc-with pred list)
      (let loop ((l list))
        (cond ((null? l) #f)
              ((pred (car (car l))) (car l))
              (else (loop (cdr l))))))

    (define (magit-sequence-insert-commit type hash face . rest)
      (let ((abbrev (and (pair? rest) (car rest)))
            (msg (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (magit-insert-section (commit hash)
          (magit-insert-heading
           (magit--propertize-face type face) " "
           (if abbrev
               (concat (magit--propertize-face abbrev 'magit-hash) " " msg "\n")
               (concat (magit-format-rev-summary hash) "\n"))))))

    (define (magit-sequence-insert-step type target)
      (magit-insert-section (rebase-step (cons type target))
        (magit-insert-heading
         (propertize type 'font-lock-face 'magit-sequence-pick)
         (and target
              (concat " "
                      (propertize target 'font-lock-face 'git-rebase-label))))))
  ))
