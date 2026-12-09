;; Tests for `(schemacs external magit magit-branch)': the prefix layout,
;; the option defaults, the read-name predicate, and the sync commands
;; that stand on them - shelve/unshelve with their reflog files, rename
;; with its push-remote bookkeeping, unset-pushRemote, checkout and
;; maybe-adjust-upstream - against a real repository with a bare origin.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 on the
;; same fixture. The git-calling paths use the `call-process' stand-in
;; for `magit-process-git' that `magit-git-test.scm' uses.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) parameterize)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       set!buffer-default-directory)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* frame-selected-window set-window-buffer!)
 (only (schemacs files) make-temp-file)
 (only (schemacs fileio) file-exists-p)
 (only (schemacs callproc) call-process)
 (only (schemacs fns) plist-get)
 (only (schemacs transient) transient--get-children)
 (only (schemacs editfns) format)
 (only (schemacs external magit magit-base) magit-completing-read-function)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments magit-git-string magit-git-lines
       magit-get magit-set magit-rev-format)
 (only (schemacs external magit magit-branch)
       *magit-branch-read-upstream-first* *magit-branch-name-suggestions*
       *magit-branch-adjust-remote-upstream-alist*
       *magit-branch-rename-push-target* *magit-branch-direct-configure*
       magit-branch-delete-never-verify
       magit--checkout magit-branch--read-name
       magit-branch-shelve magit-branch-unshelve
       magit-branch-rename magit-branch-unset-pushRemote
       magit-branch-maybe-adjust-upstream))

;;------------------------------------------------------------------
;; The fixture: a bare origin, a clone-in-place, main tracking it, a
;; local branch `feat', and a remote branch `origin/feature/x'.
;;------------------------------------------------------------------

(define %origin (string-append (make-temp-file "magit-branch-origin" #t) "/"))
(define %repo (string-append (make-temp-file "magit-branch-test" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "init" "-q" "--bare" "-b" "main" %origin)
  (sh "init" "-q" "-b" "main")
  (sh "config" "user.email" "test@example.com")
  (sh "config" "user.name" "Test")
  (sh "config" "tag.sort" "refname")
  (call-with-output-file (string-append %repo "f.txt")
    (lambda (port) (display "one\n" port)))
  (sh "add" "f.txt")
  (sh "commit" "-qm" "commit one")
  (sh "remote" "add" "origin" %origin)
  (sh "push" "-q" "-u" "origin" "main")
  (sh "push" "-q" "origin" "main:refs/heads/feature/x")
  (sh "fetch" "-q" "origin")
  (sh "branch" "feat"))

;; The stand-in for `magit-process-git', as in `magit-git-test.scm'.
(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define %buffer (allocate-buffer))
(define %frame (new-frame %buffer 24 80))

(define (branches)
  (magit-git-lines "branch" "--format=%(refname:short)"))

(define (shelved-refs)
  (magit-git-lines "for-each-ref" "--format=%(refname)" "refs/shelved"))

(define (run-read-name choice)
  ;; Drive `magit-branch--read-name' with a stubbed completion that also
  ;; asks the predicate what a UI would ask it.
  (let ((answer #f))
    (parameterize ((magit-completing-read-function
                    (lambda (prompt collection . rest)
                      (let ((pred (let loop ((r rest))
                                    (cond ((null? r) #f)
                                          ((procedure? (car r)) (car r))
                                          (else (loop (cdr r)))))))
                        (set! answer (and pred (pred choice)))
                        prompt))))
      (magit-branch--read-name "Name for new branch"))
    answer))

(define (child c)
  (cond ((vector? c) (list 'group (plist-get (vector-ref c 1) ':description)))
        ((pair? c) (list (plist-get (cdr c) ':key)
                         (plist-get (cdr c) ':description)))
        (else (list '? c))))

(define (layout-group g)
  (list (plist-get (vector-ref g 1) ':description)
        (map child (vector-ref g 2))))

(test-begin "schemacs_external_magit_magit_branch")

(parameterize ((current-display (make <test-display>)))
  (parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
                 (*current-buffer* %buffer) (*echo-area-buffer* #f)
                 (*magit-process-git-function* test-process-git))
    (set-window-buffer! (frame-selected-window %frame) %buffer)
    (set!buffer-default-directory %buffer %repo)

    ;;--------------------------------------------------------------
    ;; The options
    ;;--------------------------------------------------------------
    (test-equal "the option defaults are Emacs's"
      (list #t '() #t #t #f)
      (list (*magit-branch-read-upstream-first*)
            (*magit-branch-name-suggestions*)
            (*magit-branch-rename-push-target*)
            (*magit-branch-direct-configure*)
            magit-branch-delete-never-verify))

    ;;--------------------------------------------------------------
    ;; The prefix layout
    ;;--------------------------------------------------------------
    (test-equal "the top-level groups after the per-branch one"
      (list "Configure repository defaults" "Arguments" #f)
      (list-tail
       (map (lambda (top) (plist-get (vector-ref top 1) ':description))
            (transient--get-children 'magit-branch))
       1))

    (test-equal "the first group is the four per-branch variables"
      '((("d" #f) ("u" #f) ("r" #f) ("p" #f)))
      (list (map child (vector-ref (car (transient--get-children 'magit-branch)) 2))))

    (test-equal "the columns vector has Emacs's five groups"
      (list '("Checkout" (("b" "branch/revision") ("l" "local branch")
                          ("o" "new orphan") ("r" "remote ref")))
            '("" (("c" "new branch") ("s" "new spin-off") ("w" "new worktree")))
            '("Create" (("n" "new branch") ("S" "new spin-out")
                        ("W" "new worktree")))
            '("Do" (("C" "configure...") ("m" "rename") ("x" "reset")
                    ("k" "delete")))
            '("" (("h" "shelve") ("H" "unshelve"))))
      (map layout-group
           (vector-ref (car (reverse (transient--get-children 'magit-branch))) 2)))

    ;;--------------------------------------------------------------
    ;; The read-name predicate, as `magit-completing-read' would call it
    ;;--------------------------------------------------------------
    (test-equal "a fresh name is acceptable"
      #t (run-read-name "fresh"))
    (test-equal "an existing branch conflicts"
      #f (run-read-name "main"))
    (test-equal "an invalid ref name is rejected"
      #f (run-read-name "bad..name"))

    ;;--------------------------------------------------------------
    ;; Shelve and unshelve, with the reflog file
    ;;--------------------------------------------------------------
    (let ((date (magit-rev-format "%cs" "feat")))
      (test-equal "shelving moves the ref and its reflog"
        (list (list (format "refs/shelved/%s-feat" date))
              (list "main")
              #t)
        (begin
          (magit-branch-shelve "feat")
          (list (shelved-refs)
                (branches)
                (file-exists-p
                 (string-append %repo ".git/logs/refs/shelved/"
                                date "-feat")))))

      (test-equal "unshelving drops the date prefix and restores the branch"
        (list '("feat" "main") '())
        (begin
          (magit-branch-unshelve (format "%s-feat" date))
          (list (branches) (shelved-refs)))))

    ;;--------------------------------------------------------------
    ;; Rename and the push-remote bookkeeping
    ;;--------------------------------------------------------------
    (test-equal "renaming moves branch.NEW.pushRemote and unsets the old one"
      (list '("feat2" "main") "origin" #f)
      (begin
        (magit-set "origin" "branch" "feat" "pushRemote")
        (magit-branch-rename "feat" "feat2")
        (list (branches)
              (magit-get "branch" "feat2" "pushRemote")
              (magit-get "branch" "feat" "pushRemote"))))

    (test-equal "unset-pushRemote clears the variable"
      #f
      (begin
        (magit-branch-unset-pushRemote "feat2")
        (magit-get "branch" "feat2" "pushRemote")))

    ;;--------------------------------------------------------------
    ;; maybe-adjust-upstream
    ;;--------------------------------------------------------------
    (test-equal "a matching rule sets the upstream"
      (list "origin" "refs/heads/main")
      (begin
        (sh "branch" "adj" "main")
        (parameterize ((*magit-branch-adjust-remote-upstream-alist*
                        '(("origin/main" . "feature/"))))
          (magit-branch-maybe-adjust-upstream "adj" "origin/feature/x"))
        (list (magit-get "branch" "adj" "remote")
              (magit-get "branch" "adj" "merge"))))

    (test-equal "a rule that does not match leaves the branch alone"
      (list #f #f)
      (begin
        (sh "branch" "adj2" "main")
        (parameterize ((*magit-branch-adjust-remote-upstream-alist*
                        '(("origin/main" . "hotfix/"))))
          (magit-branch-maybe-adjust-upstream "adj2" "origin/feature/x"))
        (list (magit-get "branch" "adj2" "remote")
              (magit-get "branch" "adj2" "merge"))))

    ;;--------------------------------------------------------------
    ;; The sync checkout, including the `heads/' strip
    ;;--------------------------------------------------------------
    (test-equal "checkout switches branches, strip included"
      "feat2"
      (begin
        (magit--checkout "heads/feat2")
        (magit-git-string "rev-parse" "--abbrev-ref" "HEAD")))))

(test-end "schemacs_external_magit_magit_branch")
