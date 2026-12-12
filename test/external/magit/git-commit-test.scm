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
       git-commit-elisp-text-mode git-commit-extend-region-summary-line)
 (only (schemacs font-lock) *font-lock-beg* *font-lock-end*)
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

;; `git-commit-extend-region-summary-line' (`git-commit.el:1108'): the
;; extension moves the end to the summary line's end once, and answers
;; nil afterwards. **Nil and not the unspecified value** - it is a
;; `font-lock-extend-region-functions` member, and a truthy non-change
;; made that walk restart for ever (the editor spun on the commit
;; buffer's first redisplay). Emacs's answers for the same text.
(test-equal '(#t 13 #f)
  (with-buffer
   (lambda ()
     (set!comment-start "#")
     (insert "Summary line\n\nBody\n")
     (parameterize ((*font-lock-beg* 1) (*font-lock-end* 5))
       (let ((first (git-commit-extend-region-summary-line)))
         (list (if first #t #f)
               (*font-lock-end*)
               (if (git-commit-extend-region-summary-line) #t #f)))))))

;; A comment-only buffer still extends once - the leading-comment run is
;; part of the match, so `font-lock-end' moves to the empty summary at
;; the end - and answers *nil* the second time. That second nil is what
;; ends the walk; Emacs's answers for the same text.
(test-equal '(#t #t #f)
  (with-buffer
   (lambda ()
     (set!comment-start "#")
     (insert "# Please enter the commit message\n# On branch main\n")
     (parameterize ((*font-lock-beg* 1) (*font-lock-end* 5))
       (let ((first (git-commit-extend-region-summary-line)))
         (list (and first #t)
               (> (*font-lock-end*) 5)
               (and (git-commit-extend-region-summary-line) #t)))))))

(test-end "schemacs_external_magit_git_commit")
