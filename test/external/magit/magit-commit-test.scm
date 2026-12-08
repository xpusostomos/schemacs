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
       magit-post-commit-hook magit-post-commit-hook-commands)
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

(test-end)
