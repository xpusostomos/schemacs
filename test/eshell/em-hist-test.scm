;; Tests for `(schemacs eshell em-hist)': GNU Emacs's `lisp/eshell/em-hist.el'.
;; Expectations marked Emacs were measured on installed GNU Emacs 31.1
;; (`emacs -Q --batch`).

(import (scheme base) (scheme write) (scheme file)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) catch)
        (only (schemacs subr) with-temp-buffer copy-tree)
        (only (schemacs core syntax-macros) dolist)
        (only (schemacs fns) %length)
        (only (schemacs buffer)
              current-buffer buffer-local-value set-buffer-local-value!
              local-variable-p)
        (only (schemacs editfns) insert point point-min point-max point-marker
              point-min-marker point-max-marker buffer-string goto-char)
        (only (schemacs marker) marker-position)
        (only (schemacs core ring)
              make-ring ring-insert ring-length ring-elements)
        (only (schemacs eshell esh-util) eshell-alias-function-info)
        (only (schemacs eshell esh-cmd)
              eshell-last-command-name set!eshell-last-command-name
              eshell-last-arguments set!eshell-last-arguments)
        (only (schemacs eshell esh-mode)
              set!eshell-last-output-end set!eshell-last-input-start
              set!eshell-last-input-end)
        (only (schemacs eshell em-hist)
              *eshell-history-file-name* eshell-history-file-name
              set!eshell-history-file-name
              *eshell-history-size* eshell-history-size set!eshell-history-size
              *eshell-hist-ignoredups* *eshell-save-history-on-exit*
              *eshell-history-append* *eshell-input-filter*
              *eshell-hist-match-partial* *eshell-hist-move-to-end*
              *eshell-hist-event-designator* *eshell-hist-word-designator*
              *eshell-hist-modifier* *eshell-hist-rebind-keys-alist*
              eshell-hist--update-keymap eshell-hist-mode-map
              eshell-hist-mode eshell-hist-initialize
              eshell-input-filter-default eshell-input-filter-initial-space
              eshell-history-ring set!eshell-history-ring
              eshell-history-index set!eshell-history-index
              eshell-save-history-index set!eshell-save-history-index
              eshell-hist--new-items set!eshell-hist--new-items
              eshell--stored-incomplete-input
              set!eshell--stored-incomplete-input
              eshell/history eshell-put-history eshell-get-history
              eshell-goto-history eshell-add-input-to-history
              eshell-add-to-history eshell-read-history
              eshell-write-history eshell-hist-word-reference
              eshell-hist-parse-arguments eshell-expand-history-references
              eshell-history-substitution eshell-history-reference
              eshell-hist-parse-event-designator
              eshell-hist-parse-word-designator
              eshell-search-arg eshell-search-start
              eshell-get-next-from-history
              eshell-previous-matching-input-string-position
              eshell-previous-matching-input-string
              eshell--isearch-setup eshell-isearch-backward))

(test-begin "schemacs_eshell_em_hist")

(define (with-history contents thunk)
  (with-temp-buffer
    (set!eshell-history-ring (make-ring 10))
    (set!eshell-history-size 10)
    (set!eshell-hist--new-items 0)
    (set!eshell-history-index #f)
    (set!eshell-save-history-index #f)
    (set!eshell-history-ring (make-ring 10))
    (dolist (c (reverse contents))
      (ring-insert (eshell-history-ring) c))
    (thunk)))

(define (with-temp-file-content path content thunk)
  (dynamic-wind
    (lambda ()
      (call-with-output-file path
        (lambda (p) (display content p))))
    thunk
    (lambda () (when (file-exists? path) (delete-file path)))))

(test-equal "input filter defaults and initial-space predicate"
  '(#f #f #t #t #f #t)
  (list (eshell-input-filter-default "")
        (eshell-input-filter-default " \t\n")
        (eshell-input-filter-default " a")
        (eshell-input-filter-initial-space "")
        (eshell-input-filter-initial-space " a")
        (eshell-input-filter-initial-space "a ")))

(test-equal "eshell-hist-word-reference"
  (list 0 12 1 #f)
  (list (eshell-hist-word-reference "0")
        (eshell-hist-word-reference "12")
        (eshell-hist-word-reference "^")
        (eshell-hist-word-reference "$")))

(test-equal "ring accessors and history entries"
  '(("one" "two" "three") "one" "two")
  (with-history '("one" "two" "three")
    (lambda ()
      (list (ring-elements (eshell-history-ring))
            (eshell-get-history 0)
            (eshell-get-history 1)))))

(test-equal "eshell-add-input-to-history with ignoredups nil"
  '(("a" "a" "b" "a") 1 #f #f)
  (parameterize ((*eshell-hist-ignoredups* #f))
    (with-history '("a" "b" "a")
      (lambda ()
        (eshell-add-input-to-history "a")
        (list (ring-elements (eshell-history-ring))
              (eshell-hist--new-items)
              (eshell-history-index)
              (eshell-save-history-index))))))

(test-equal "eshell-add-input-to-history with ignoredups t skips consecutive duplicate"
  '(("a" "b" "a") 0)
  (parameterize ((*eshell-hist-ignoredups* #t))
    (with-history '("a" "b" "a")
      (lambda ()
        (eshell-add-input-to-history "a")
        (list (ring-elements (eshell-history-ring))
              (eshell-hist--new-items))))))

(test-equal "eshell-add-input-to-history with ignoredups erase removes old copies"
  '(("a" "b") 1)
  (parameterize ((*eshell-hist-ignoredups* 'erase))
    (with-history '("a" "b" "a")
      (lambda ()
        (eshell-add-input-to-history "a")
        (list (ring-elements (eshell-history-ring))
              (eshell-hist--new-items))))))

(test-equal "eshell-previous-matching-input-string-position"
  (list 0 2 1 1 #f)
  (with-history '("ls -l" "echo hi" "ls /tmp")
    (lambda ()
      (list (eshell-previous-matching-input-string-position "^l" 1)
            (eshell-previous-matching-input-string-position "^l" 2)
            (eshell-previous-matching-input-string-position "o" 1)
            (eshell-previous-matching-input-string-position "o" -1)
            (eshell-previous-matching-input-string-position "zzz" 1)))))

(test-equal "eshell-history-reference expands event and word designators"
  '("ls -l /tmp" "ls -l /tmp" "ls -l /tmp" "ls -l /tmp" "ls" "-l" "-l"
    "-l /tmp" "echo !!")
  (with-history '("ls -l /tmp" "echo hi there")
    (lambda ()
      (list (eshell-history-reference "!!")
            (eshell-history-reference "!0")
            (eshell-history-reference "!-1")
            (eshell-history-reference "!ls")
            (eshell-history-reference "!!:0")
            (eshell-history-reference "!!:^")
            (eshell-history-reference "!!:1")
            (eshell-history-reference "!!:1-2")
            (eshell-history-reference "echo !!")))))

(test-assert "eshell-history-reference signals on a malformed event designator"
  (with-history '("ls -l /tmp")
    (lambda ()
      (guard (e (else #t))
        (eshell-history-reference "!?")
        #f))))

(test-equal "eshell-hist-parse-arguments splits textargs and positions"
  '(("echo " "foo" "bar") (1 7 11) (6 10 14))
  (with-temp-buffer
    (insert "echo  foo bar")
    (eshell-hist-parse-arguments (point-min) (point-max))))

(test-equal "eshell-read-history reads entries newest-first, skipping comments and blanks"
  '("gamma" "beta  " "alpha")
  (with-temp-file-content "/tmp/eshell-em-hist-read-test"
    "# comment\nalpha\n  beta  \ngamma\n"
    (lambda ()
      (with-temp-buffer
        (set!eshell-history-file-name "/tmp/eshell-em-hist-read-test")
        (eshell-history-size 10)
        (set!eshell-history-size 10)
        (eshell-read-history)
        (ring-elements (eshell-history-ring))))))

(test-equal "eshell-write-history writes lines oldest-first with newline escaping"
  (list "c\na\x7fb\n" 0)
  (dynamic-wind
    (lambda () (when (file-exists? "/tmp/eshell-em-hist-write-test")
                 (delete-file "/tmp/eshell-em-hist-write-test")))
    (lambda ()
      (with-temp-buffer
        (set!eshell-history-file-name "/tmp/eshell-em-hist-write-test")
        (set!eshell-history-size 10)
        (set!eshell-history-ring (make-ring 10))
        (ring-insert (eshell-history-ring) "c")
        (ring-insert (eshell-history-ring) "a\nb")
        (set!eshell-hist--new-items 2)
        (eshell-write-history)
        (list (call-with-input-file "/tmp/eshell-em-hist-write-test"
                (lambda (p)
                  (let loop ((cs '()))
                    (let ((c (read-char p)))
                      (if (eof-object? c)
                          (list->string (reverse cs))
                          (loop (cons c cs)))))))
              (eshell-hist--new-items))))
    (lambda () (when (file-exists? "/tmp/eshell-em-hist-write-test")
                 (delete-file "/tmp/eshell-em-hist-write-test")))))

(test-equal "eshell-add-to-history takes the last input between START and END"
  '("echo hello")
  (with-temp-buffer
    (set!eshell-history-size 10)
    (set!eshell-history-ring (make-ring 10))
    (set!eshell-hist--new-items 0)
    (insert "echo hello\n")
    (set!eshell-last-input-start (point-min-marker))
    (set!eshell-last-input-end (point-max-marker))
    (eshell-add-to-history)
    (ring-elements (eshell-history-ring))))

(test-equal "eshell-goto-history replaces the input line and remembers it"
  '("one" "two" "abc")
  (with-history '("one" "two")
    (lambda ()
      (insert "abc")
      (set!eshell-last-output-end (point-min-marker))
      (eshell-goto-history 0)
      (let ((a (buffer-string)))
        (eshell-goto-history #f)
        (list a "two" (buffer-string))))))

(test-equal "eshell-get-next-from-history with no previous command messages"
  "No previous history command"
  (with-temp-buffer
    (set!eshell-save-history-index #f)
    (eshell-get-next-from-history)))

(test-equal "history option defaults"
  (list #t #f #f 128 46 #t #t #t)
  (list (*eshell-hist-match-partial*)
        (*eshell-hist-ignoredups*)
        (*eshell-history-append*)
        (*eshell-history-size*)
        (%length (*eshell-hist-modifier*))
        (procedure? eshell-hist--update-keymap)
        (*eshell-save-history-on-exit*)
        (procedure? eshell-input-filter-default)))

(test-equal "eshell-hist-initialize creates a local ring and hooks"
  (list 0 #t #t 10)
  (parameterize ((*eshell-history-file-name* #f)
                 (*eshell-history-size* 10)
                 (*eshell-hist-ignoredups* #f))
    (with-temp-buffer
      (eshell-hist-initialize)
      (list (ring-length (eshell-history-ring))
            (local-variable-p 'eshell-history-ring)
            (local-variable-p 'eshell-history-file-name)
            (eshell-history-size)))))

(test-assert "eshell/history is registered as an eshell command"
  (let ((info (eshell-alias-function-info "history")))
    (and info (procedure? (car info)) (eq? (cdr info) 'eshell-hist))))

(test-assert "isearch history APIs name the unported primitive"
  (guard (e (else #t))
    (eshell--isearch-setup)
    #f))

(test-end)
