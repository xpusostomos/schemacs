;; Tests for `(schemacs external magit magit-merge)' - the utilities,
;; the eight merge commands, the conflict-side checkout and the prefix.
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first,
;; against the same fixture repository built here.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) call-with-output-file string-append delete-file)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display> set!test-display-script
       test-display-glyphs)
 (only (schemacs dispnew) current-display)
 (only (schemacs frame) new-frame *current-frame*)
 (only (schemacs external magit magit-merge)
       magit-merge-in-progress-p magit--merge-range magit-merge-assert
       magit-merge-arguments magit-checkout-read-stage magit-merge
       *magit-git-push-function*
       *magit-branch-maybe-delete-pr-remote-function*
       *magit-branch-unset-pushRemote-function*
       magit-merge-plain magit-merge-editmsg magit-merge-nocommit
       magit-merge-dissolve magit-merge-absorb magit-merge-squash
       magit-merge-preview magit-merge-abort magit-checkout-stage)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments magit-rev-parse)
 (only (schemacs callproc) call-process)
 (only (schemacs buffer)
       allocate-buffer *current-buffer* current-buffer
       set!buffer-default-directory get-buffer-create with-current-buffer)
 (only (schemacs files) make-temp-file)
 (only (schemacs command) command-record-named)
 (only (schemacs symbol-props) get)
 (only (schemacs fns) plist-get))

(define %repo (string-append (make-temp-file "magit-merge-test" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "init" "-q" "-b" "main")
  (call-with-output-file (string-append %repo "f")
    (lambda (out) (display "a\n" out)))
  (sh "add" "f")
  (sh "-c" "user.email=test@example.com" "-c" "user.name=Test"
      "commit" "-qm" "one"))

(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define %buf (get-buffer-create "*magit-merge-test*"))
(define %merge-head (string-append %repo ".git/MERGE_HEAD"))

(test-begin "schemacs_external_magit_magit_merge")

(parameterize ((*current-buffer* %buf)
               (*magit-process-git-function* test-process-git))
  (with-current-buffer %buf
    (set!buffer-default-directory (current-buffer) %repo)
    (test-equal "no merge is in progress without MERGE_HEAD"
      #f
      (magit-merge-in-progress-p))
    (call-with-output-file %merge-head
      (lambda (out) (display (magit-rev-parse "HEAD") out)))
    (test-equal "MERGE_HEAD makes a merge in progress"
      #t
      (magit-merge-in-progress-p))
    (test-equal "the merge range is the base .. the merged name"
      (string-append (magit-rev-parse "HEAD") "..main")
      (magit--merge-range))
    (test-equal "a clean worktree passes the merge assertion"
      #t
      (magit-merge-assert))
    ;; `magit-merge-arguments` reads the prefix's arguments, which needs
    ;; the layout to initialise; the layout names `magit-commit-create`,
    ;; whose library (magit-commit) is the next tranche - so the row
    ;; waits with it. The raw layout is checked instead, which does not
    ;; resolve the children.
    (test-equal "the layout's first group is guarded by the in-progress test"
      'magit-merge-in-progress-p
      (plist-get
       (vector-ref (car (vector-ref (get 'magit-merge 'transient--layout) 2))
                   1)
       ':if-not))
    (delete-file %merge-head)))

(test-equal "the three seams start unset"
  '(#f #f #f)
  (list (*magit-git-push-function*)
        (*magit-branch-maybe-delete-pr-remote-function*)
        (*magit-branch-unset-pushRemote-function*)))

(test-equal "the commands are registered"
  '(#t #t #t #t #t #t #t #t #t #t)
  (map (lambda (name) (and (command-record-named name) #t))
       '("magit-merge" "magit-merge-plain" "magit-merge-editmsg"
         "magit-merge-nocommit" "magit-merge-dissolve"
         "magit-merge-absorb" "magit-merge-squash" "magit-merge-preview"
         "magit-merge-abort" "magit-checkout-stage")))

;; `magit-checkout-read-stage' through the editor's own reader, as
;; magit-base-test drives `magit-read-char-case'.
(define %display (make <test-display>))
(current-display %display)
(define %frame (new-frame (get-buffer-create "magit-merge-test") 24 80))

(define (read-stage-with key)
  (set!test-display-script %display (list (char->integer key)))
  (parameterize ((*current-frame* %frame) (*current-buffer* #f))
    (magit-checkout-read-stage "f")))

(test-equal "our stage, their stage and the conflict answers"
  '("--ours" "--theirs" "--merge")
  (list (read-stage-with #\o) (read-stage-with #\t) (read-stage-with #\c)))

(test-end)
