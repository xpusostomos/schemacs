;; Tests for `(schemacs external magit git-commit)'.
;; Every expectation follows Magit 4.7.2's `git-commit.el'; the
;; functions tested are the ones that need no git process.

(import
 (scheme base)
 (scheme write)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs buffer)
       allocate-buffer with-current-buffer current-buffer erase-buffer)
 (only (schemacs editfns)
       insert goto-char point-min point-max buffer-substring-no-properties
       buffer-string)
 (only (schemacs newcomment) set!comment-start)
 (only (schemacs search) string-match match-string-no-properties)
 (only (schemacs external magit git-commit)
       git-commit-filename-regexp git-commit-buffer-message
       git-commit--insert-trailer git-commit-summary-regexp
       git-commit-setup-font-lock git-commit-mode-map git-commit-mode
       git-commit-elisp-text-mode)
 (only (schemacs subr) kbd)
 (only (schemacs keyboard) key-binding)
 (only (schemacs keymap) lookup-key))

(define (with-buffer thunk)
  (let ((b (allocate-buffer)))
    (with-current-buffer b (thunk))))

(define (text)
  (buffer-substring-no-properties (point-min) (point-max)))

(test-begin "schemacs_external_magit_git_commit")

;;------------------------------------------------------------------
;; The file-name regexp (`git-commit.el:452')
;;------------------------------------------------------------------
(test-equal "the commit-message file names match"
  '(#t #t #t #f)
  (list (and (string-match git-commit-filename-regexp
                           "/x/.git/COMMIT_EDITMSG") #t)
        (and (string-match git-commit-filename-regexp
                           "/x/.git/MERGE_MSG") #t)
        (and (string-match git-commit-filename-regexp
                           "/x/.git/BRANCH_DESCRIPTION") #t)
        (and (string-match git-commit-filename-regexp
                           "/x/.git/config") #t)))

;;------------------------------------------------------------------
;; `git-commit-buffer-message'
;;------------------------------------------------------------------
(test-equal "the message drops comments and the cut line"
  "Summary line\n\nBody text\n"
  (with-buffer
   (lambda ()
     (set!comment-start "#")
     (insert "Summary line\n\nBody text\n\n# Please enter the commit message\n# Changes to be committed:\n#\tmodified: foo.c\n")
     (git-commit-buffer-message))))
(test-equal "a comments-only buffer has no message"
  #f
  (with-buffer
   (lambda ()
     (set!comment-start "#")
     (insert "# Only comments\n#\tmodified: foo.c\n")
     (git-commit-buffer-message))))

;;------------------------------------------------------------------
;; Trailer insertion
;;------------------------------------------------------------------
(test-equal "a trailer is added after the body, separated by a blank line"
  "Summary line\n\nBody\n\nAcked-by: A <a@b>\n\n"
  (with-buffer
   (lambda ()
     (set!comment-start "#")
     (insert "Summary line\n\nBody\n")
     (goto-char (point-max))
     (git-commit--insert-trailer "Acked-by" "A <a@b>")
     (text))))

;;------------------------------------------------------------------
;; The summary regexp
;;------------------------------------------------------------------
(test-equal "the summary regexp groups summary, overlong tail and second line"
  '("Summary line" "" "body")
  (with-buffer
   (lambda ()
     (set!comment-start "#")
     (insert "Summary line\nbody\n")
     (let ((re (git-commit-summary-regexp)))
       (goto-char (point-min))
       (if (string-match re (text))
           (list (match-string-no-properties 1 (text))
                 (match-string-no-properties 2 (text))
                 (match-string-no-properties 3 (text)))
           #f)))))

;;------------------------------------------------------------------
;; Keymap
;;------------------------------------------------------------------
(test-equal "M-p is bound to the previous-message command"
  #t
  (with-buffer
   (lambda ()
     (procedure? (lookup-key git-commit-mode-map (kbd "M-p"))))))

(test-end "schemacs_external_magit_git_commit")
