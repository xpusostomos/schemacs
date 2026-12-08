;; Tests for `(schemacs external magit magit-sequence)' - the pure
;; helpers, the in-progress predicates and the four prefixes' layouts.
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first,
;; against the same fixture repository.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) parameterize)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs external magit magit-sequence)
       magit-rebase--target-commit magit-rebase--perl-editor
       magit-sequencer-in-progress-p magit-cherry-pick-in-progress-p
       magit-revert-in-progress-p magit-am-in-progress-p
       magit-rebase-in-progress-p magit-sequencer-continue
       magit-sequencer-skip magit-sequencer-abort magit-cherry-pick
       magit-revert magit-am magit-rebase)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments magit-rev-abbrev)
 (only (schemacs callproc) call-process)
 (only (schemacs buffer) get-buffer-create *current-buffer* current-buffer
       with-current-buffer set!buffer-default-directory)
 (only (schemacs files) make-temp-file)
 (only (schemacs command) command-record-named)
 (only (schemacs transient) transient--get-children)
 (only (schemacs fns) concat)
 (only (schemacs symbol-props) get))

(define %repo (string-append (make-temp-file "magit-sequence-test" #t) "/"))
(call-process "git" #f #f #f "-C" %repo "init" "-q")
(call-process "git" #f #f #f "-C" %repo "config" "user.email" "t@example.com")
(call-process "git" #f #f #f "-C" %repo "config" "user.name" "Test")
(call-process "git" #f #f #f "-C" %repo "commit" "-q" "--allow-empty" "-m" "one")

(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define %buf (get-buffer-create "*magit-sequence-test*"))

(test-begin "schemacs_external_magit_magit_sequence")

(test-equal "the ^ suffix is stripped from a target"
  '("abc" "abc")
  (list (magit-rebase--target-commit "abc^")
        (magit-rebase--target-commit "abc")))

(parameterize ((*current-buffer* %buf)
               (*magit-process-git-function* test-process-git))
  (with-current-buffer %buf
    (set!buffer-default-directory (current-buffer) %repo)
    (let ((h (concat (magit-rev-abbrev "HEAD") "^")))
      (test-equal "the perl editor's command line is Emacs's, edit arm"
        (concat "perl -i -p -e '++$x if not $x and s/^pick "
                (magit-rev-abbrev "HEAD")
                "/edit " (magit-rev-abbrev "HEAD") "/'")
        (magit-rebase--perl-editor 'edit h))
      (test-equal "the perl editor's command line is Emacs's, remove arm"
        (concat "perl -i -p -e '++$x if not $x and s/^pick "
                (magit-rev-abbrev "HEAD")
                "/noop\n# pick " (magit-rev-abbrev "HEAD") "/'")
        (magit-rebase--perl-editor 'remove h)))
    (test-equal "no sequence is in progress in a clean repository"
      '(#f #f #f #f #f)
      (list (magit-sequencer-in-progress-p)
            (magit-cherry-pick-in-progress-p)
            (magit-revert-in-progress-p)
            (magit-am-in-progress-p)
            (magit-rebase-in-progress-p)))))

(test-equal "the four prefixes have their Emacs groups"
  '(3 3 3 4)
  (list (length (transient--get-children 'magit-cherry-pick))
        (length (transient--get-children 'magit-revert))
        (length (transient--get-children 'magit-am))
        (length (transient--get-children 'magit-rebase))))

(test-equal "the sequencer commands are registered"
  '(#t #t #t)
  (map (lambda (name) (and (command-record-named name) #t))
       '("magit-sequencer-continue" "magit-sequencer-skip"
         "magit-sequencer-abort")))

(test-end)
