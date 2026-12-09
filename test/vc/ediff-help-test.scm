;; Tests for `(schemacs vc ediff-help)': the help-message constants, the
;; composer `ediff-set-help-message', the quick-help overlays and the
;; two line-measuring helpers.
;;
;; Every expectation was measured on Emacs 31.1 with `(require 'ediff)'
;; in `emacs -Q --batch' first (the string *lengths* pin the constants;
;; the contents are compared where the C composes them).
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs vc ediff-help)
       ediff-long-help-message-head ediff-long-help-message-tail
       ediff-long-help-message-compare3 ediff-long-help-message-compare2
       ediff-long-help-message-narrow2 ediff-long-help-message-word-mode
       ediff-long-help-message-merge ediff-brief-message-string
       ediff-use-long-help-message ediff-long-help-message
       set!ediff-long-help-message ediff-help-message
       ediff-long-help-message-function set!ediff-long-help-message-function
       ediff-brief-help-message-function
       ediff-set-help-message ediff-set-help-overlays
       ediff-help-message-line-length)
 (only (schemacs vc ediff-init)
       ediff-job-name set!ediff-job-name)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       with-current-buffer current-buffer overlays-in overlay-get erase-buffer)
 (only (schemacs editfns) insert goto-char point-min point-max)
 (only (schemacs fns) string-search))

(test-begin "schemacs_vc_ediff_help")

;;----------------------------------------------------------------
;; The constants (lengths measured in Emacs 31.1)
;;----------------------------------------------------------------
(test-equal "the help-message constants are Emacs's, character for character"
  '(148 493 553 553 576 523 732 16)
  (map string-length
       (list ediff-long-help-message-head ediff-long-help-message-tail
             ediff-long-help-message-compare3
             ediff-long-help-message-compare2
             ediff-long-help-message-narrow2
             ediff-long-help-message-word-mode
             ediff-long-help-message-merge
             ediff-brief-message-string)))

;;----------------------------------------------------------------
;; `ediff-set-help-message'
;;----------------------------------------------------------------
(define %ctl (allocate-buffer))

(define (compose long? setup)
  ;; The job predicates read `ediff-job-name'; `compose' starts from
  ;; `ediff-files' (a plain two-way comparison) each time.
  (parameterize ((*current-buffer* %ctl)
                 (ediff-use-long-help-message long?))
    (set!ediff-job-name 'ediff-files)
    (set!ediff-long-help-message-function #f)
    (setup)
    (ediff-set-help-message)
    (ediff-help-message)))

(test-equal "the brief message is the C's, by default"
  16
  (string-length (compose #f (lambda () #f))))

(test-equal "the long message is head+compare2+tail by default"
  1194
  (string-length (compose #t (lambda () #f))))

(test-assert "a merge job composes the merge body"
  (and (string-search "combine diff regions"
                      (compose #t (lambda () (set!ediff-job-name (quote ediff-merge-files)))))
       #t))

(test-equal "a custom long-message function wins"
  "custom message"
  (compose #t (lambda ()
                (set!ediff-long-help-message-function
                 (lambda () "custom message")))))

(test-assert "a job with no body of its own uses compare2"
  (string=? (string-append ediff-long-help-message-head
                           ediff-long-help-message-compare2
                           ediff-long-help-message-tail)
            (compose #t (lambda () #f))))

;;----------------------------------------------------------------
;; The quick-help overlays and the line length
;;----------------------------------------------------------------
(test-equal "the quick-help overlay carries the command text"
  '("j" "wd")
  (parameterize ((*current-buffer* %ctl))
    (erase-buffer)
    (insert "    j -jump to diff  | wd -save diff output\n")
    (ediff-set-help-overlays)
    (map (lambda (o) (overlay-get o 'ediff-help-info))
         (overlays-in 1 (point-max)))))

(test-equal "the first line's length is its column"
  3
  (parameterize ((*current-buffer* %ctl)
                 (ediff-use-long-help-message #f))
    (erase-buffer)
    (insert "abc\nsecond\n")
    (goto-char 1)
    (ediff-help-message-line-length)))

(test-end "schemacs_vc_ediff_help")
