;; Tests for the ChangeLog merging half of `(schemacs vc add-log)':
;; `change-log-sortable-date-at', `change-log-merge',
;; `change-log-resolve-conflict' and the `smerge-resolve-function' the
;; mode installs. Every expectation was measured on Emacs 31.1 with
;; `(require 'add-log)' and `(require 'smerge-mode)' in
;; `emacs -Q --batch' on the same fixtures.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs vc add-log)
       change-log-mode change-log-merge change-log-sortable-date-at)
 (only (schemacs vc smerge-mode) smerge-mode smerge-resolve)
 (only (schemacs buffer) generate-new-buffer with-current-buffer
       current-buffer buffer-local-value)
 (only (schemacs files) kill-buffer)
 (only (schemacs editfns) insert goto-char point-min buffer-string))

(test-begin "schemacs_vc_add_log")

(define %a
  (string-append
   "2021-01-01  Carol  <c@x>\n\n\t* c.c (h): z\n\n"
   "2020-01-01  Alice  <a@x>\n\n\t* b.c (g): y\n"))
(define %b "2019-01-02  Bob  <b@x>\n\n\t* a.c (f): x\n")

(define (change-log-buffer text)
  (let ((b (generate-new-buffer "*changelog*")))
    (with-current-buffer b
      (insert text)
      (change-log-mode))
    b))

(test-equal "change-log-sortable-date-at answers YYYYMMDD"
  "20210101"
  (let ((b (change-log-buffer %a)))
    (with-current-buffer b
      (goto-char (point-min))
      (let ((d (change-log-sortable-date-at)))
        (kill-buffer b)
        d))))

(test-equal "change-log-mode installs change-log-resolve-conflict"
  #t
  (let ((b (change-log-buffer %a)))
    (with-current-buffer b
      (let ((f (buffer-local-value (current-buffer)
                                   'smerge-resolve-function #f)))
        (kill-buffer b)
        (procedure? f)))))

(test-equal "change-log-merge inserts the older entries in order"
  "2021-01-01  Carol  <c@x>\n\n\t* c.c (h): z\n\n2020-01-01  Alice  <a@x>\n\n\t* b.c (g): y\n\n2019-01-02  Bob  <b@x>\n\n\t* a.c (f): x\n"
  (let ((b (change-log-buffer %a))
        (other (change-log-buffer %b)))
    (with-current-buffer b
      (change-log-merge other)
      (let ((text (buffer-string)))
        (kill-buffer other)
        (kill-buffer b)
        text))))

(test-equal "smerge-resolve merges the two ChangeLog entries"
  "2020-01-01  Alice  <a@x>\n\n\t* b.c (g): y\n2019-01-02  Bob  <b@x>\n\n\t* a.c (f): x\n"
  (let ((b (change-log-buffer
            (string-append
             "<<<<<<< HEAD\n"
             "2020-01-01  Alice  <a@x>\n\n\t* b.c (g): y\n"
             "=======\n"
             "2019-01-02  Bob  <b@x>\n\n\t* a.c (f): x\n"
             ">>>>>>> other\n"))))
    (with-current-buffer b
      (smerge-mode 1)
      (goto-char (point-min))
      (smerge-resolve)
      (let ((text (buffer-string)))
        (kill-buffer b)
        text))))

(test-end "schemacs_vc_add_log")
