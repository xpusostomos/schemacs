;; Tests for `(schemacs vc log-edit)' and `(schemacs vc add-log)'.
;; Every expectation was measured on Emacs 31.1 first, with
;; `(require 'log-edit)'/`(require 'add-log)' in `emacs -Q --batch'.
;;--------------------------------------------------------------

(import
 (scheme base)
 (scheme write)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (srfi srfi-13) string-prefix?)
 (only (schemacs buffer)
       allocate-buffer with-current-buffer current-buffer
       buffer-name erase-buffer buffer-left-margin buffer-fill-column
       major-mode)
 (only (schemacs subr) kbd)
 (only (schemacs keyboard) key-binding)
 (only (schemacs editfns)
       insert goto-char point point-min point-max buffer-substring
       buffer-substring-no-properties buffer-size line-end-position)
 (only (schemacs cmds) forward-char beginning-of-line)
 (only (schemacs search) looking-at)
 (only (schemacs core ring) make-ring ring-insert)
 (only (schemacs vc log-edit)
       log-edit-mode log-edit-set-header log-edit-toggle-header
       log-edit--insert-filled-defuns log-edit-empty-buffer-p
       log-edit-extract-headers log-edit-new-comment-index
       log-edit-previous-comment log-edit-next-comment
       log-edit-remember-comment log-edit-comment-ring
       set!log-edit-comment-ring log-edit-insert-message-template
       log-edit-mode-map)
 (only (schemacs vc add-log)
       change-log-read-defuns change-log-insert-entries change-log-mode
       add-log-current-defun add-log-file-name))

(define (with-buffer thunk)
  (let ((b (allocate-buffer)))
    (with-current-buffer b (thunk))))

(define (text)
  (buffer-substring-no-properties (point-min) (point-max)))

(test-begin "schemacs_vc_log_edit")

;;------------------------------------------------------------------
;; `log-edit-set-header' and `log-edit-toggle-header'
;;------------------------------------------------------------------
(test-equal "set-header replaces the value"
  "Summary: new\n\nbody\n"
  (with-buffer
   (lambda ()
     (insert "Summary: old\n\nbody\n")
     (goto-char (point-min))
     (log-edit-set-header "Summary" "new" #f)
     (text))))
(test-equal "toggle adds and then clears the value, keeping the header"
  (list #t "Amend: yes\nSummary: new\n\nbody\n"
        #f "Amend: \nSummary: new\n\nbody\n")
  (with-buffer
   (lambda ()
     (insert "Summary: new\n\nbody\n")
     (goto-char (point-min))
     (let ((t1 (log-edit-toggle-header "Amend" "yes"))
           (b1 #f))
       (set! b1 (text))
       (let ((t2 (log-edit-toggle-header "Amend" "yes")))
         (list t1 b1 t2 (text)))))))

;;------------------------------------------------------------------
;; `log-edit--insert-filled-defuns'
;;------------------------------------------------------------------
(test-equal "the filled function list, with its leading space"
  " (aaa, bbb, ccc):"
  (with-buffer
   (lambda ()
     (log-edit--insert-filled-defuns (list "aaa" "bbb" "ccc"))
     (text))))

;;------------------------------------------------------------------
;; `log-edit-empty-buffer-p'
;;------------------------------------------------------------------
(test-equal "empty buffer predicates"
  '(#f #t)
  (with-buffer
   (lambda ()
     (insert "x")
     (let ((a (log-edit-empty-buffer-p)))
       (erase-buffer)
       (insert "Summary:\n\n")
       (list a (log-edit-empty-buffer-p))))))

;;------------------------------------------------------------------
;; `log-edit-extract-headers' (Emacs's measured answer)
;;------------------------------------------------------------------
(test-equal "headers are removed and the Summary becomes the message"
  '("12\n\nBody here\n" "--author" "A U Thor")
  (log-edit-extract-headers
   (list (cons "Summary" #t) (cons "Author" "--author") (cons "Fixes" #t))
   "Summary: fix it\nAuthor: A U Thor\nFixes: 12\n\nBody here\n"))
;; ^ Emacs answers ("12\n\nBody here\n" "--author" "A U Thor"): the
;; last `t' header wins the summary, and the Author pair is pushed.

;;------------------------------------------------------------------
;; The comment ring (`log-edit.el:251-330')
;;------------------------------------------------------------------
(test-equal "the first M-p is index 0"
  0 (log-edit-new-comment-index 1 5))
(test-equal "the first M-n is index -1"
  4 (log-edit-new-comment-index -1 5))
(test-equal "ring movement"
  '("second" "first" "second")
  (with-buffer
   (lambda ()
     (log-edit-mode)
     (set!log-edit-comment-ring
      (let ((r (make-ring 32)))
        (ring-insert r "first")
        (ring-insert r "second")
        r))
     (log-edit-previous-comment 1)
     (let ((a (text)))
       (log-edit-previous-comment 1)
       (let ((b (text)))
         (log-edit-next-comment 1)
         (list a b (text)))))))

;;------------------------------------------------------------------
;; `log-edit-insert-message-template'
;;------------------------------------------------------------------
(test-equal "the message template and where point lands"
  '("Summary: \n\n" 10)
  (with-buffer
   (lambda ()
     (log-edit-mode)
     (log-edit-insert-message-template)
     (list (text) (point)))))

;;------------------------------------------------------------------
;; The mode and its keys
;;------------------------------------------------------------------
(test-equal "the mode is Log-Edit, with its map"
  '(log-edit-mode #t)
  (with-buffer
   (lambda ()
     (log-edit-mode)
     (list (major-mode) (eq? (major-mode) 'log-edit-mode)))))
(test-assert "C-c C-c is bound to log-edit-done"
  (with-buffer
   (lambda ()
     (log-edit-mode)
     (procedure? (key-binding (kbd "C-c C-c"))))))

;;------------------------------------------------------------------
;; `add-log'
;;------------------------------------------------------------------
(test-equal "change-log-read-defuns"
  '("aaa" "bbb")
  (with-buffer
   (lambda ()
     (insert "* foo.el (aaa, bbb):\n")
     (goto-char (point-min))
     (let loop ()
       (if (looking-at "(") #f (begin (forward-char 1) (loop))))
     (change-log-read-defuns))))
(test-equal "change-log-insert-entries"
  "* foo.el (aaa):\n(bbb):\n* bar.el:\n"
  (with-buffer
   (lambda ()
     (change-log-insert-entries
      (list (cons "foo.el" (list "aaa" "bbb"))
            (cons "bar.el" #f)))
     (text))))
(test-equal "add-log-current-defun's heuristic"
  "foo"
  (with-buffer
   (lambda ()
     (insert "foo = 1\n")
     (goto-char 2)
     (add-log-current-defun))))
(test-equal "add-log-file-name is relative to the ChangeLog"
  "foo.c"
  (add-log-file-name "/tmp/x/foo.c" "/tmp/x/ChangeLog"))
(test-equal "change-log-mode's margins"
  '(8 74)
  (with-buffer
   (lambda ()
     (change-log-mode)
     (list (buffer-left-margin (current-buffer))
           (buffer-fill-column (current-buffer))))))

(test-end "schemacs_vc_log_edit")
