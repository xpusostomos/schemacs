;; Tests for `(schemacs vc diff)': `diff-check-labels', the
;; buffer-to-temp-copy helper, a synchronous `diff-no-select' run and
;; the sentinel's two texts.
;;
;; Expectations measured on Emacs 31.1 with `(require 'diff)' first,
;; except the default switches: Emacs 31.1's `diff-switches' is `("-u")'
;; while GITE's 32.0.50 source (the reference for this port, per the
;; cc-mode rule) has `("-u" "-r")' - the port follows the source, and
;; the first line it builds says so.
;;--------------------------------------------------------------
(import
 (scheme base)
 (scheme file)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs vc diff)
       diff-check-labels diff-file-local-copy diff-no-select diff-sentinel
       *diff-mode-function* *diff-setup-whitespace-function*)
 (only (schemacs buffer) get-buffer-create current-buffer *current-buffer*
       with-current-buffer buffer-read-only? erase-buffer)
 (only (schemacs editfns) insert point-min point-max goto-char buffer-string)
 (only (schemacs search) string-match-p)
 (only (schemacs files) make-directory with-temp-file delete-file))

(test-begin "schemacs_vc_diff")

(define %dir "/tmp/schemacs-diff/")
(make-directory %dir #t)
(with-temp-file (string-append %dir "a") (insert "one\ntwo\n"))
(with-temp-file (string-append %dir "b") (insert "one\nTWO\n"))

;; The seam diff-mode will fill: here a no-op, so the buffer the diff
;; runs in is not put into diff-mode.
(*diff-mode-function* (lambda () #f))
(*diff-setup-whitespace-function* (lambda () #f))

;; GNU `diff' understands --label.
(test-equal "diff-check-labels probes --help"
  #t
  (diff-check-labels #t))

;; A buffer's text is written to a temp file, and the file's name is the
;; answer.
(test-equal "diff-file-local-copy copies a buffer to a temp file"
  "hello\n"
  (let ((b (get-buffer-create "*diff-copy*")))
    (with-current-buffer b (insert "hello\n"))
    (let ((f (diff-file-local-copy b)))
      (let ((text (call-with-input-file f
                    (lambda (port)
                      (let loop ((acc '()))
                        (let ((line (read-line port)))
                          (if (eof-object? line)
                              (apply string-append (reverse acc))
                              (loop (cons (string-append line "\n") acc)))))))))
        (delete-file f)
        text))))

;; The synchronous run: the command line first, the diff, then the
;; sentinel's text; and the buffer is read-only.
(define %run
  (let ((buf (diff-no-select (string-append %dir "a")
                             (string-append %dir "b") #f #t)))
    (with-current-buffer buf
      (list (buffer-read-only? (current-buffer))
            (buffer-string)))))

(test-equal "the diff buffer is read-only"
  #t
  (car %run))

(test-assert "the diff buffer holds the command, the changes and the sentinel line"
  (and (string-match-p "^diff -u -r " (cadr %run))
       (string-match-p "TWO" (cadr %run))
       (string-match-p "Diff finished" (cadr %run))))

;; `diff-sentinel`'s two suffixed answers.
(define (%sentinel-text code)
  (let ((buf (get-buffer-create "*diff-sent*")))
    (with-current-buffer buf
      (erase-buffer)
      (parameterize ((*current-buffer* buf))
        (diff-sentinel code))
      (buffer-string))))

(test-assert "a zero exit is 'no differences', a two is a 'diff error'"
  (and (string-match-p "(no differences)" (%sentinel-text 0))
       (string-match-p "(diff error)" (%sentinel-text 2))))

(test-end "schemacs_vc_diff")
