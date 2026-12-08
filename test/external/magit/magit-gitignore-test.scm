;; Tests for `(schemacs external magit magit-gitignore)' - the pattern
;; list the prompt offers, the rule writer, the staging arm, the
;; skip-worktree / assume-unchanged commands and the file-choice reader.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 on the
;; same repository first.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (ice-9 textual-ports) get-string-all)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs external magit magit-gitignore)
       magit--gitignore magit--gitignore-patterns magit-skip-worktree
       magit-no-skip-worktree magit-assume-unchanged
       magit-no-assume-unchanged magit-read-file-choice)
 (only (schemacs external magit magit-git)
       magit-skip-worktree-files magit-assume-unchanged-files
       magit-git-lines)
 (only (schemacs external magit magit-mode) *magit-save-repository-buffers*)
 (only (schemacs external magit magit-process) magit-process-git)
 (only (schemacs callproc) call-process)
 (only (schemacs files) make-temp-file)
 (only (schemacs fileio) file-exists-p)
 (only (schemacs buffer)
       allocate-buffer *current-buffer* set!buffer-default-directory
       default-directory)
 (only (schemacs command) command-record-named)
 (only (schemacs subr) error-message-string))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(define %repo (string-append (make-temp-file "magit-gitignore-test" #t) "/"))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "-c" "init.defaultBranch=main" "init" "-q")
  (call-process "mkdir" #f #f #f (string-append %repo "dir"))
  (call-with-output-file (string-append %repo "a.txt")
    (lambda (out) (display "a\n" out)))
  (call-with-output-file (string-append %repo "dir/d.txt")
    (lambda (out) (display "x\n" out)))
  (sh "add" "a.txt" "dir/d.txt")
  (sh "-c" "user.email=t@e" "-c" "user.name=T" "commit" "-qm" "one")
  ;; Two untracked files, one of them a .log.
  (call-with-output-file (string-append %repo "b.log")
    (lambda (out) (display "b\n" out)))
  (call-with-output-file (string-append %repo "c.txt")
    (lambda (out) (display "c\n" out))))

(define (in-repo thunk)
  (parameterize ((*current-buffer* (allocate-buffer))
                 (*magit-save-repository-buffers* #f))
    (set!buffer-default-directory (*current-buffer*) %repo)
    (thunk)))

(define (read-file path)
  (call-with-input-file path get-string-all))

(test-begin "schemacs_external_magit_gitignore")

;;----------------------------------------------------------------------
;; The pattern list - Emacs: ("*.log" "*.txt" "/b.log" "/c.txt") and,
;; limited to the toplevel, ("/log" "/txt")
;;----------------------------------------------------------------------
(in-repo
 (lambda ()
   (test-equal "the offered patterns are Emacs's"
     '("*.log" "*.txt" "/b.log" "/c.txt")
     (magit--gitignore-patterns))
   (test-equal "limited to the toplevel the list is Emacs's"
     '("/log" "/txt")
     (magit--gitignore-patterns (default-directory)))))

;;----------------------------------------------------------------------
;; The rule writer
;;----------------------------------------------------------------------
(in-repo
 (lambda ()
   (magit--gitignore "foo*bar" (string-append %repo ".gitignore") #f)
   (magit--gitignore "baz.qux" (string-append %repo ".gitignore") #f)
   (test-equal "rules are appended one per line"
     "foo*bar\nbaz.qux\n" (read-file (string-append %repo ".gitignore")))))

;; A rule whose directory does not exist makes it.
(in-repo
 (lambda ()
   (magit--gitignore "*.tmp"
                     (string-append %repo "sub/.gitignore") #f)
   (test-equal "the missing directory is made"
     "*.tmp\n" (read-file (string-append %repo "sub/.gitignore")))))

;; The staged arm runs `git add'.
(in-repo
 (lambda ()
   (magit--gitignore "*.o" (string-append %repo ".gitignore") #t)
   (test-assert "the top-level .gitignore is staged"
                (member ".gitignore"
                        (magit-git-lines "diff" "--cached" "--name-only")))))

;;----------------------------------------------------------------------
;; Skip-worktree and assume-unchanged
;;----------------------------------------------------------------------
(in-repo
 (lambda ()
   (magit-skip-worktree "a.txt")
   (test-equal "a file is marked skip-worktree"
     '("a.txt") (magit-skip-worktree-files))
   (magit-no-skip-worktree "a.txt")
   (test-equal "and unmarked again" '() (magit-skip-worktree-files))
   (magit-assume-unchanged "a.txt")
   (test-equal "a file is marked assume-unchanged"
     '("a.txt") (magit-assume-unchanged-files))
   (magit-no-assume-unchanged "a.txt")
   (test-equal "and unmarked again" '() (magit-assume-unchanged-files))))

;;----------------------------------------------------------------------
;; The file-choice reader
;;----------------------------------------------------------------------
(test-assert "no file choices is an error"
             (guard (e (#t (string=? (error-message-string e)
                                     "No file choices")))
               (magit-read-file-choice "Pick" '())))
(test-equal "one file choice is returned without prompting"
  "only.txt" (magit-read-file-choice "Pick" '("only.txt")))

;;----------------------------------------------------------------------
;; Registration
;;----------------------------------------------------------------------
(test-assert "the prefix is a registered command"
             (command-record-named "magit-gitignore"))

(test-end "schemacs_external_magit_gitignore")
