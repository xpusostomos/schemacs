;; Tests for `(schemacs external magit magit-commit)' - the options,
;; the assert that guards every commit, the prefix's layout and the
;; command registrations.  Every expectation was measured on Emacs 31.1
;; with Magit 4.7.2 first, against the same fixture repository.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) parameterize)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs external magit magit-commit)
       magit-commit magit-commit-arguments magit-commit-assert
       magit-commit-amend-assert *magit-commit-show-diff*
       *magit-commit-ask-to-stage* *magit-commit-extend-override-date*
       *magit-commit-reword-override-date* *magit-commit-squash-confirm*
       *magit-commit-diff-inhibit-same-window*
       magit-commit-ask-to-stage magit-commit-show-diff
       magit-commit-add-log-insert-function
       magit-commit-message-buffer
       magit-common-git-post-commit-functions
       set!magit-common-git-post-commit-functions
       magit-post-commit-hook magit-post-commit-hook-commands)
 (only (schemacs hook-table) hook-name-bound? hook-name-value)
 (only (schemacs external magit git-commit)
       git-commit-mode git-commit-mode-variable)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments)
 (only (schemacs callproc) call-process)
 (only (schemacs buffer) get-buffer-create *current-buffer* current-buffer
       with-current-buffer set!buffer-default-directory)
 (only (schemacs files) make-temp-file)
 (only (schemacs command) command-record-named)
 (only (schemacs transient) transient--get-children))

(define %repo (string-append (make-temp-file "magit-commit-test" #t) "/"))
(call-process "git" #f #f #f "-C" %repo "init" "-q")
(call-process "git" #f #f #f "-C" %repo "config" "user.email" "t@example.com")
(call-process "git" #f #f #f "-C" %repo "config" "user.name" "Test")
(call-process "git" #f #f #f "-C" %repo "commit" "-q" "--allow-empty" "-m" "one")
(call-with-output-file (string-append %repo "s.txt")
  (lambda (out) (display "x\n" out)))
(call-process "git" #f #f #f "-C" %repo "add" "s.txt")

(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define %buf (get-buffer-create "*magit-commit-test*"))

(test-begin "schemacs_external_magit_magit_commit")

(test-equal "the options' defaults"
  '(#t verbose #t #t #t #f)
  (list (*magit-commit-show-diff*) (*magit-commit-ask-to-stage*)
        (*magit-commit-extend-override-date*)
        (*magit-commit-reword-override-date*)
        (*magit-commit-squash-confirm*)
        (*magit-commit-diff-inhibit-same-window*)))

(test-assert "the unstarred option names are the parameters"
  (and (eq? magit-commit-ask-to-stage *magit-commit-ask-to-stage*)
       (eq? magit-commit-show-diff *magit-commit-show-diff*)
       #t))

(parameterize ((*current-buffer* %buf)
               (*magit-process-git-function* test-process-git))
  (with-current-buffer %buf
    (set!buffer-default-directory (current-buffer) %repo)
    (test-equal "with something staged the assert answers the default args"
      '("--")
      (magit-commit-assert #f))
    (test-equal "the prefix's arguments are the prefix's :value"
      '("--verbose")
      (magit-commit-arguments))
    (test-equal "the prefix has its two groups"
      2
      (length (transient--get-children 'magit-commit)))))

(test-assert "the post-commit hook plumbing is in place"
  (and (list? magit-post-commit-hook-commands)
       (procedure? magit-commit-add-log-insert-function)
       #t))

(test-equal "the commit commands are all registered"
  '(#t #t #t #t #t #t #t #t #t #t #t #t #t)
  (map (lambda (n) (and (command-record-named n) #t))
       '("magit-commit-create" "magit-commit-extend" "magit-commit-amend"
         "magit-commit-reword" "magit-commit-fixup" "magit-commit-squash"
         "magit-commit-alter" "magit-commit-augment" "magit-commit-revise"
         "magit-commit-instant-fixup" "magit-commit-instant-squash"
         "magit-commit-reshelve" "magit-commit-add-log")))

;; `magit-commit-message-buffer' reads `git-commit-mode', which in Emacs
;; is a *variable*.  This tree's `define-minor-mode' keeps the variable in
;; a buffer-local slot behind `git-commit-mode-variable', and the command
;; of the same name toggles the mode - a bare `(git-commit-mode)' call is
;; the command, always truthy.  The first version of this port read the
;; command, every buffer matched the repository, and `M-x magit-commit'
;; answered the status buffer itself: no transient, and "c in Magit does
;; nothing" (measured: `(magit-commit-message-buffer)' returned the status
;; buffer instead of nil).
(parameterize ((*current-buffer* %buf)
               (*magit-process-git-function* test-process-git))
  (with-current-buffer %buf
    (set!buffer-default-directory (current-buffer) %repo)
    (git-commit-mode -1)
    (test-assert "without git-commit-mode there is no message buffer"
      (and (not (git-commit-mode-variable))
           (not (magit-commit-message-buffer))))
    (git-commit-mode 1)
    (test-assert "with git-commit-mode the buffer itself is the message buffer"
      (and (git-commit-mode-variable)
           (eq? (magit-commit-message-buffer) (current-buffer))))
    (git-commit-mode -1)))

(test-end)

;;----------------------------------------------------------------------
;; `magit-commit-assert` with no ARGS.  Emacs's nil list is `#f` here, and
;; the `(member "--all" args)` that guards "Everything of nothing is still
;; nothing" received it raw: "Wrong type argument in position 1 (expecting
;; pair): #f" as soon as `c c` was pressed with nothing staged - before the
;; "Commit all uncommitted changes?" question, and long before
;; COMMIT_EDITMSG would have opened.  `*magit-commit-ask-to-stage*` is
;; bound to `stage` so the answer is computed without a prompt or a diff
;; window.
(test-begin "schemacs_external_magit_commit_ask_to_stage")
(define %repo2 (string-append (make-temp-file "magit-commit-ask" #t) "/"))
(call-process "git" #f #f #f "-C" %repo2 "init" "-q" "-b" "main")
(call-process "git" #f #f #f "-C" %repo2 "config" "user.email" "t@e")
(call-process "git" #f #f #f "-C" %repo2 "config" "user.name" "T")
(call-with-output-file (string-append %repo2 "u.txt")
  (lambda (out) (display "one\n" out)))
(call-process "git" #f #f #f "-C" %repo2 "add" "u.txt")
(call-process "git" #f #f #f "-C" %repo2 "commit" "-qm" "one")
(call-with-output-file (string-append %repo2 "u.txt")
  (lambda (out) (display "two\n" out)))

(parameterize ((*current-buffer* %buf)
               (*magit-process-git-function* test-process-git))
  (with-current-buffer %buf
    (set!buffer-default-directory (current-buffer) %repo2)
    (parameterize ((*magit-commit-ask-to-stage* 'stage))
      (test-equal "a nil ARGS list is Emacs's nil, and the assert answers"
        '("--all" "--")
        (magit-commit-assert #f)))
    ;; And the fourth arm's guard: with the option off, Emacs falls to
    ;; `(t (user-error "Nothing staged"))` instead of asking.
    (parameterize ((*magit-commit-ask-to-stage* #f))
      (test-assert "with the option off, committing nothing staged signals"
        (guard (e (else #t))
          (magit-commit-assert #f)
          #f)))))

;; The Git hook script names this hook by string (`githooks/config'), so
;; it must be in the hook-name index for `magit-run-git-hook` to find it.
(test-assert "the common githook hook is registered by name"
  (hook-name-bound? 'magit-common-git-post-commit-functions))
(define %post-commit-fn (lambda () 'ran))
(set!magit-common-git-post-commit-functions (list %post-commit-fn))
(test-assert "and the index reads the variable's current value"
  (equal? (list %post-commit-fn)
          (hook-name-value 'magit-common-git-post-commit-functions)))

(test-end)
