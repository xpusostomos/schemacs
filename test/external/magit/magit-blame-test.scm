;; Tests for `(schemacs external magit magit-blame)': the prefix's
;; layout, the porcelain chunk parser (addition and removal), the
;; description formatter and the option standards.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) parameterize)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs buffer) allocate-buffer *current-buffer*)
 (only (schemacs editfns) goto-char point-min insert format)
 (only (schemacs fns) plist-get)
 (only (schemacs core eieio) oref)
 (only (schemacs subr) with-temp-buffer)
 (only (schemacs transient) transient--get-children)
 (only (schemacs external magit magit-blame)
       magit-blame *magit-blame-styles* *magit-blame-echo-style*
       *magit-blame-time-format* *magit-blame-read-only*
       magit-blame--parse-chunk magit-blame--format-string-1
       magit-blame--style-get magit-current-blame-chunk))

(define (child c)
  (cond ((vector? c) 'group)
        ((pair? c) (plist-get (cdr c) ':key))
        (else '?)))

(define (description top)
  (let ((v (plist-get (vector-ref top 1) ':description)))
    (cond ((string? v) v)
          ((procedure? v) 'fn)
          ((not v) #f)
          (else v))))

(define (top-group top)
  (list (description top) (map child (vector-ref top 2))))

(define %chunk-text
  (string-append
   "1111111111111111111111111111111111111111 3 4 2\n"
   "author Alice\nauthor-mail <a@x>\nauthor-time 100\nauthor-tz +0000\n"
   "committer Bob\ncommitter-mail <b@x>\ncommitter-time 100\ncommitter-tz +0000\n"
   "summary hello world\nfilename f.txt\n\tline four\n\tline five\n"))

(define (%parse text type)
  (with-temp-buffer
    (insert text)
    (goto-char (point-min))
    (magit-blame--parse-chunk type)))

(define %rev "abcdef1234567890abcdef1234567890abcdef12")

(define %revinfo
  '(("summary" . "hello world") ("author" . "Alice")
    ("author-time" . "100") ("author-tz" . "+0000")
    ("committer" . "Bob") ("committer-time" . "100")
    ("committer-tz" . "+0000")))

(test-begin "schemacs_external_magit_magit_blame")

  (test-equal "the blame prefix's three groups"
    '(("Arguments" ("-w" "-r" "-P" #f #f))
      ("Actions" ("b" "r" "f" "m" "q"))
      ("Refresh" ("c")))
    (map top-group (transient--get-children 'magit-blame)))

  (test-equal "the default style is Emacs's"
    '((headings (heading-format . "%-20a %C %s\n"))
      (highlight (highlight-face . magit-blame-highlight))
      (lines (show-lines . #t) (show-message . #t)))
    (*magit-blame-styles*))

  (test-equal "the echo style and time format are Emacs's"
    '(lines "%F %H:%M" #t)
    (list (*magit-blame-echo-style*) (*magit-blame-time-format*)
          (*magit-blame-read-only*)))

  (test-equal "an addition chunk parses into its slots"
    (list "1111111111111111111111111111111111111111" 3 4 2 "f.txt" #f #f)
    (let* ((parsed (%parse %chunk-text 'addition))
           (chunk (car parsed)))
      (list (oref chunk orig-rev) (oref chunk orig-line)
            (oref chunk final-line) (oref chunk num-lines)
            (oref chunk orig-file) (oref chunk prev-rev)
            (oref chunk prev-file))))

  (test-equal "the header lines before filename become revinfo"
    '(("summary" . "hello world") ("committer-tz" . "+0000")
      ("committer-time" . "100") ("committer-mail" . "<b@x>")
      ("committer" . "Bob") ("author-tz" . "+0000")
      ("author-time" . "100") ("author-mail" . "<a@x>")
      ("author" . "Alice"))
    (cadr (%parse %chunk-text 'addition)))

  (test-equal "a removal chunk swaps its revision and file with previous"
    (list "2222222222222222222222222222222222222222" "old.txt"
          "1111111111111111111111111111111111111111" "f.txt" #f)
    (let* ((text
            (string-append
             "1111111111111111111111111111111111111111 3 4 2\n"
             "previous 2222222222222222222222222222222222222222 old.txt\n"
             "author Alice\nsummary hello\nfilename f.txt\n"))
           (parsed (%parse text 'removal))
           (chunk (car parsed)))
      (list (oref chunk orig-rev) (oref chunk orig-file)
            (oref chunk prev-rev) (oref chunk prev-file)
            (cadr parsed))))

  (test-equal "the formatter expands %a, %h and %s"
    "Alice   |abcdef1|hello world\n"
    (magit-blame--format-string-1 %rev %revinfo "%-8a|%h|%s\n" #f))

  (test-equal "the formatter keeps other constructs"
    (format "X%s Y" %rev)
    (magit-blame--format-string-1 %rev %revinfo "X%H Y" #f))

  (test-equal "the formatter names a not-yet-committed chunk"
    "Not Yet Committed"
    (magit-blame--format-string-1
     "0000000000000000000000000000000000000000" %revinfo "%-4a" #f))

  (test-equal "a %f suffix is dropped when no margin width is configured"
    "xy"
    (magit-blame--format-string-1 %rev %revinfo "x%fy" #f))

(test-end "schemacs_external_magit_magit_blame")
