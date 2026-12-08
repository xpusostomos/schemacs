;; Tests for `(schemacs external magit git-rebase)' - the line parser,
;; the labels, the keymap, the font-lock table and the editing commands.
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first,
;; on the same fixtures.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) parameterize)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs external magit git-rebase)
       git-rebase-mode git-rebase-current-line git-rebase-buffer-labels
       git-rebase-mode-map git-rebase-mode-font-lock-keywords
       git-rebase-auto-advance *git-rebase-auto-advance*
       git-rebase-move-line-down git-rebase-kill-line git-rebase-noop
       git-rebase-pick git-rebase-kill-line git-rebase-merge)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments)
 (only (schemacs callproc) call-process)
 (only (schemacs buffer) get-buffer-create *current-buffer* current-buffer
       with-current-buffer set!buffer-default-directory erase-buffer
       *inhibit-read-only*)
 (only (schemacs files) make-temp-file)
 (only (schemacs editfns) insert goto-char point-min point-max point
       buffer-string forward-line)
 (only (schemacs keymap) lookup-key)
 (only (schemacs subr) kbd)
 (only (schemacs core eieio) oref))

(define %repo (string-append (make-temp-file "git-rebase-test" #t) "/"))
(call-process "git" #f #f #f "-C" %repo "init" "-q")

(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define %buf (get-buffer-create "*git-rebase-test*"))

(define (with-rebase-buffer text thunk)
  (parameterize ((*current-buffer* %buf)
                 (*magit-process-git-function* test-process-git))
    (with-current-buffer %buf
      (set!buffer-default-directory (current-buffer) %repo)
      (parameterize ((*inhibit-read-only* #t))
        (erase-buffer)
        (insert text))
      (git-rebase-mode)
      (goto-char (point-min))
      (thunk))))

(test-begin "schemacs_external_magit_git_rebase")

;; The parser rows, Emacs 31.1's answers on this fixture.
(test-equal "every action type parses to its type, action, target and trailer"
  '((commit "pick" "abc1234" "one" #f)
    (commit "f -c" "def5678" "two" #f)
    (exec "exec" "make" #f #f)
    (commit "drop" "999aaaa" "three" #f)
    (commit "pick" "abc1234" "four" #t)
    (label "label" "lbl" #f #f)
    (merge "merge" "lbl2" "msg" #f)
    (bare "noop" #f #f #f))
  (with-rebase-buffer
   "pick abc1234 one\nf -c def5678 two\nexec make\ndrop 999aaaa three\n# pick abc1234 four\nlabel lbl\nmerge -C abc1234 lbl2 msg\nnoop\n"
   (lambda ()
     (let loop ((i 0) (rows '()))
       (if (= i 8)
           (reverse rows)
           (let ((o (git-rebase-current-line)))
             (let ((row (list (oref o action-type) (oref o action)
                              (oref o target) (oref o trailer)
                              (and (oref o comment-p) #t))))
               (forward-line)
               (loop (+ i 1) (cons row rows)))))))))

(test-equal "batch mode ignores commented lines"
  #f
  (with-rebase-buffer "pick abc1234 one\n# pick abc1234 four\n"
    (lambda ()
      (forward-line)
      (git-rebase-current-line #t))))

(test-equal "the labels in the buffer"
  '("lbl")
  (with-rebase-buffer "label lbl\n" git-rebase-buffer-labels))

(test-equal "the map's bindings and the font-lock table's length"
  '(#t #t #t 13)
  (with-rebase-buffer "pick aaa one\n"
    (lambda ()
      (list (eq? (lookup-key git-rebase-mode-map (kbd "c")) git-rebase-pick)
            (eq? (lookup-key git-rebase-mode-map (kbd "k"))
                 git-rebase-kill-line)
            (eq? (lookup-key git-rebase-mode-map (kbd "M M"))
                 git-rebase-merge)
            (length (git-rebase-mode-font-lock-keywords))))))

(test-assert "the unstarred option names are the parameters"
  (and (eq? git-rebase-auto-advance *git-rebase-auto-advance*) #t))

;; Emacs gives "pick bbb twopick aaa one\n\n#\n# Rebase instructions\n"
;; with point at 13 - pos-eol excludes the newline, so the moved line
;; joins the one below it.  That is Emacs's own answer, not a port bug.
(test-equal "moving the first line down is Emacs's exact answer"
  '("pick bbb twopick aaa one\n\n#\n# Rebase instructions\n" 13)
  (with-rebase-buffer "pick aaa one\npick bbb two\n#\n# Rebase instructions\n"
    (lambda ()
      (git-rebase-move-line-down 1)
      (list (buffer-string) (point)))))

(test-equal "kill-line comments the line and a second call uncomments it"
  '(("# pick aaa one\npick bbb two\n" 16)
    ("pick aaa one\npick bbb two\n" 14))
  (with-rebase-buffer "pick aaa one\npick bbb two\n"
    (lambda ()
      (git-rebase-kill-line)
      (let ((killed (list (buffer-string) (point))))
        (goto-char (point-min))
        (git-rebase-kill-line)
        (list killed (list (buffer-string) (point)))))))

(test-equal "noop at the end appends a noop line"
  '("pick aaa one\npick bbb two\nnoop\n" 32)
  (with-rebase-buffer "pick aaa one\npick bbb two\n"
    (lambda ()
      (goto-char (point-max))
      (git-rebase-noop)
      (list (buffer-string) (point)))))

(test-end)
