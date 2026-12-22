;; Tests for `(schemacs progmodes xref)': the location types, the
;; history, the regexp/match collection helpers and the *xref* buffer.
;;
;; Every expectation that Emacs can be asked for was measured in Emacs
;; 31.1 first (`(require 'xref)`); the buffer presentation is driven
;; through a `<test-display>` the way the editor drives it.
;;--------------------------------------------------------------

(import
 (scheme base)
 (scheme write)
 (scheme file)
 (only (guile) setvbuf)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>
       test-display-script set!test-display-script)
 (only (schemacs dispnew) current-display)
 (only (schemacs frame)
       new-frame *current-frame* *echo-area-buffer* *default-frame-alist*
       frame-selected-window set-window-buffer! *frame-list* *current-buffer*)
 (only (schemacs buffer)
       allocate-buffer *current-buffer* current-buffer with-current-buffer
       get-buffer get-buffer-create buffer-name buffer-file-name
       buffer-read-only? buffer-local-value major-mode erase-buffer
       set-buffer-local-value!
       set!buffer-default-directory default-directory)
 (only (schemacs editfns)
       buffer-string buffer-substring point point-min goto-char
       line-number-at-pos line-beginning-position insert delete-region
       save-excursion propertize)
 (only (schemacs marker) marker-buffer marker-position)
 (only (schemacs indentc) current-column)
 (only (schemacs cmds) forward-char)
 (only (schemacs files) make-temp-file delete-file kill-buffer revert-buffer
       find-file-noselect get-file-buffer)
 (only (schemacs imenu)
       imenu-prev-index-position-function imenu-extract-index-name-function)
 (only (schemacs vc add-log) add-log-current-defun-function)
 (only (schemacs textprop) get-text-property text-properties-at)
 (only (schemacs subr) user-error error-message-string assoc-default)
 (only (schemacs core eieio) cl-defmethod)
 (only (schemacs command) call-interactively)
 (only (schemacs eval) funcall)
 (only (schemacs fns) concat)
 (only (schemacs window) save-window-excursion)
 (only (schemacs simple) *this-command* *real-this-command*)
 (only (schemacs core rmc) read-multiple-choice)
 (only (schemacs keyboard) key-binding)
 (only (schemacs character) kbd)
 (only (schemacs progmodes grep) *grep-highlight-matches*)
 (only (schemacs progmodes xref)
       xref-make-file-location xref-file-location-file xref-file-location-line
       xref-file-location-column xref-make-buffer-location
       xref-make-bogus-location xref-bogus-location-message
       xref-make xref-make-match xref-item-summary xref-item-location
       xref-match-item-summary xref-match-item-location xref-match-item-length
       xref-location-marker xref-location-group xref-location-line
       xref-match-length
       xref--alistify xref--find-ignores-arguments
       xref--regexp-to-extended xref--regexp-syntax-dependent-p
       xref-matches-in-files xref-matches-in-directory
       xref-references-in-directory xref-references-in-directory-grep
       *xref-references-in-directory-function*
       *xref--project-current-function* *xref--project-ignores-function*
       *xref-backend-functions*
       xref-backend-definitions xref-backend-references xref-backend-apropos
       xref-backend-identifier-at-point
       xref-backend-identifier-completion-table
       xref-backend-identifier-completion-predicate
       xref-backend-identifier-completion-ignore-case
       xref-backend-xref-kinds xref-backend-xrefs-by-kind
       xref--prompt-p xref-read-identifier
       xref--find-xrefs xref--find-definitions xref--create-fetcher
       xref--not-found-error xref-find-definitions
       xref-find-definitions-other-window xref-find-definitions-other-frame
       xref--read-kind xref-find-by-kind xref-find-references
       xref-find-definitions-at-mouse xref-find-references-at-mouse
       xref-mouse-mode-map xref-mouse-mode xref-mouse-mode-variable
       xref-find-apropos xref-apropos-regexp
       xref-query-replace-in-results xref--buf-pairs-iterator
       xref--outdated-p xref--query-replace-1
       xref-find-references-and-replace xref-revert-buffer
       xref--add-log-current-defun xref--imenu-prev-index-position
       xref--imenu-extract-index-name xref--completing-read-group
       xref-show-definitions-buffer-at-bottom
       xref-show-definitions-completing-read
       *xref-prompt-for-identifier* *xref-file-name-display*
       xref--xref-buffer-mode xref--transient-buffer-mode
       xref--xref-buffer-mode-map xref--transient-buffer-mode-map
       xref-buffer-name xref--show-xref-buffer xref--xref-buffer-mode-hook
       xref-next-line xref-prev-line xref-goto-xref
       xref-show-location-at-point xref--item-at-point
       *xref-after-jump-hook* *xref-after-return-hook* xref-pulse-momentarily
       *xref-show-xrefs-function*
       *xref-show-definitions-function* xref-show-xrefs
       xref-push-marker-stack xref-clear-marker-stack
       xref-marker-stack-empty-p xref-forward-history-empty-p
       xref-global-history xref-go-back xref-go-forward
       xref-edit--prepare-buffer-done xref-edit-mode-map xref-edit-mode-hook
       xref-edit-mode xref-change-to-xref-edit-mode xref-edit-save-changes
       xref-edit--before-change-function))

(define %dir (string-append (make-temp-file "schemacs-xref-test" #t) "/"))

(define (write-file-text path text)
  (call-with-output-file path
    (lambda (port) (display text port))))

(define %ten (string-append %dir "ten.txt"))
(define %ab (string-append %dir "ab.txt"))
(define %a (string-append %dir "a.txt"))
(define %b (string-append %dir "sub-b.txt"))
(write-file-text %ten (string-append
                       "x\nx\nx\nx\nx\nx\nx\nx\nx\nline ten x\n"))
(write-file-text %ab "abab\n")
(write-file-text %a "one\nbbb\nccc\n")
(write-file-text %b "bbb\n")

(define *display* (make <test-display>))
(current-display *display*)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))
(define ed (allocate-buffer))
(define frame (new-frame ed 24 80))

(define (in-frame thunk)
  (parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
                 (*frame-list* (list frame)) (*current-buffer* ed))
    (set-window-buffer! (frame-selected-window frame) ed)
    (with-current-buffer ed
      (thunk))))

(define (script . keys)
  (set!test-display-script
   *display*
   (map (lambda (k) (if (char? k) (char->integer k) k))
        (apply append
               (map (lambda (k)
                      (if (string? k) (string->list k) (list k)))
                    keys)))))

(define (getf plist key)
  (let loop ((ps plist))
    (cond ((or (not (pair? ps)) (not (pair? (cdr ps)))) #f)
          ((eq? (car ps) key) (cadr ps))
          (else (loop (cddr ps))))))

(define (guard-error-message thunk)
  (guard (e (#t (error-message-string e)))
    (thunk)
    #f))

(setvbuf (current-output-port) 'none)


;;------------------------------------------------------------------
;; A test backend: methods specialized on an `eql` symbol
;;------------------------------------------------------------------

(cl-defmethod xref-backend-identifier-at-point ((_b (eql 'xref-test-backend)))
  "alpha")

(cl-defmethod xref-backend-identifier-completion-table
    ((_b (eql 'xref-test-backend)))
  (list "alpha" "beta"))

(cl-defmethod xref-backend-identifier-completion-predicate
    ((_b (eql 'xref-test-backend)) &optional _kind)
  #f)

(cl-defmethod xref-backend-identifier-completion-ignore-case
    ((_b (eql 'xref-test-backend)))
  #t)

(cl-defmethod xref-backend-definitions
    ((_b (eql 'xref-test-backend)) identifier)
  (list (xref-make (string-append identifier "-def")
                   (xref-make-file-location %a 2 0))))

(cl-defmethod xref-backend-references
    ((_b (eql 'xref-test-backend)) identifier)
  (list (xref-make (string-append identifier "-ref")
                   (xref-make-file-location %b 1 0))
        (xref-make (string-append identifier "-ref2")
                   (xref-make-file-location %a 1 0))))

(cl-defmethod xref-backend-apropos
    ((_b (eql 'xref-test-backend)) pattern)
  (list (xref-make (string-append "apropos:" pattern)
                   (xref-make-file-location %a 1 0))))

(cl-defmethod xref-backend-xref-kinds ((_b (eql 'xref-test-backend)))
  (list (list ':kind 'definitions ':name "definitions" ':key #\d
              ':prompt-format "Find %s")
        (list ':kind 'references ':name "references" ':key #\r
              ':prompt-format "Find %s")))

(cl-defmethod xref-backend-xrefs-by-kind
    ((_b (eql 'xref-test-backend)) identifier kind)
  (list (xref-make (string-append identifier "-" (symbol->string kind))
                   (xref-make-file-location %a 1 0))))

(cl-defmethod xref-backend-definitions
    ((_b (eql 'xref-test-empty)) _identifier)
  #f)

;; The query-replace backend and its two fixture buffers.
(define %qr-buf1 #f)
(define %qr-buf2 #f)

(cl-defmethod xref-backend-identifier-at-point ((_b (eql 'xref-test-qr)))
  "bbb")

(cl-defmethod xref-backend-references
    ((_b (eql 'xref-test-qr)) identifier)
  (list (xref-make-match identifier
                          (xref-make-buffer-location %qr-buf1 1) 3)
        (xref-make-match identifier
                          (xref-make-buffer-location %qr-buf1 5) 3)
        (xref-make-match identifier
                          (xref-make-buffer-location %qr-buf2 1) 3)))

(define (reset-qr-buffers!)
  (set! %qr-buf1 (get-buffer-create " *xref-qr-1*"))
  (set! %qr-buf2 (get-buffer-create " *xref-qr-2*"))
  (with-current-buffer %qr-buf1
    (erase-buffer) (insert "bbb\nbbb\n") (goto-char (point-min)))
  (with-current-buffer %qr-buf2
    (erase-buffer) (insert "bbb\n") (goto-char (point-min))))

(define (with-test-backend thunk)
  (parameterize ((*xref-backend-functions*
                  (list (lambda () 'xref-test-backend))))
    (thunk)))

;;------------------------------------------------------------------
;; The location and item types
;;------------------------------------------------------------------
(test-begin "schemacs_progmodes_xref_types")

(let ((l (xref-make-file-location %a 2 1)))
  (test-equal "file-location accessors"
    (list %a 2 1)
    (list (xref-file-location-file l) (xref-file-location-line l)
          (xref-file-location-column l)))
  (test-equal "location group and line generics on a file location"
    (list %a 2)
    (list (xref-location-group l) (xref-location-line l)))
  (test-equal "file-location marker lands on the line and column"
    (list 2 1)
    (with-current-buffer (marker-buffer (xref-location-marker l))
      (let ((m (xref-location-marker l)))
        (list (line-number-at-pos (marker-position m))
              (save-excursion
                (goto-char (marker-position m))
                (current-column)))))))

(in-frame
 (lambda ()
   (let* ((buf (get-buffer-create " *xref-test-buffer*"))
          (loc (xref-make-buffer-location buf 1)))
     (with-current-buffer buf (erase-buffer) (insert "hello\nworld\n"))
     (test-equal "buffer-location marker and generic answers"
       (list buf 1 "hello" 1)
       (let ((m (xref-location-marker loc)))
         (list (marker-buffer m) (marker-position m)
               (with-current-buffer buf
                 (buffer-substring 1 6))
               (xref-location-line loc))))
     (test-equal "buffer-location group prefers the file name else names the buffer"
       (list "(buffer  *xref-test-buffer*)")
       (list (xref-location-group loc)))
     (kill-buffer buf))))

(let ((bogus (xref-make-bogus-location "no such function")))
  (test-equal "bogus location carries its message and group"
    (list "no such function" "(No location)")
    (list (xref-bogus-location-message bogus)
          (xref-location-group bogus)))
  (test-equal "bogus location signals its message as a user-error"
    "no such function"
    (guard-error-message (lambda () (xref-location-marker bogus)))))

(let* ((loc (xref-make-file-location %a 2 0))
       (item (xref-make "bbb" loc))
       (match (xref-make-match "bbb" loc 3)))
  (test-equal "plain item accessors"
    (list "bbb" loc #f)
    (list (xref-item-summary item) (xref-item-location item)
          (xref-match-length item)))
  (test-equal "match item keeps summary, location and length"
    (list "bbb" loc 3)
    (list (xref-match-item-summary match) (xref-match-item-location match)
          (xref-match-item-length match)))
  (test-assert "match item is an item" (eq? (xref-item-location match) loc)))

(test-end "schemacs_progmodes_xref_types")

;;------------------------------------------------------------------
;; Helpers
;;------------------------------------------------------------------
(test-begin "schemacs_progmodes_xref_helpers")

(test-equal "xref--regexp-to-extended matches Emacs"
  '("a+b" "a(b)" "a|b" "a{2}" "a\\\\b" "a[bc]d" "a\\sb" "a\\_<b" "abc")
  (map xref--regexp-to-extended
       '("a+b" "a\\(b\\)" "a\\|b" "a\\{2\\}" "a\\\\b" "a[bc]d"
         "a\\sb" "a\\_<b" "abc")))

(test-equal "xref--regexp-syntax-dependent-p matches Emacs"
  '(#f #f #f #f #f #f 0 0 #f)
  (map xref--regexp-syntax-dependent-p
       '("a+b" "a\\(b\\)" "a\\|b" "a\\{2\\}" "a\\\\b" "a[bc]d"
         "a\\sb" "a\\_<b" "abc")))

(test-equal "xref--find-ignores-arguments is the find prune expression"
  '(("" "")
    ("\\( -path \\*.o \\) -prune -o "
     "\\( -path \\*.o \\) -prune -o ")
    ("\\( -path \\*/build/\\* -o -path /tmp/proj/x -o -path \\*.log \\) -prune -o "
     "\\( -path \\*/build/\\* -o -path /tmp/proj/x -o -path \\*.log \\) -prune -o "))
  (list (list (xref--find-ignores-arguments '() "/tmp/proj/")
              (xref--find-ignores-arguments #f "/tmp/proj/"))
        (list (xref--find-ignores-arguments '("*.o") "/tmp/proj/")
              (xref--find-ignores-arguments '("*.o") "/tmp/proj/"))
        (list (xref--find-ignores-arguments '("build/" "./x" "*.log")
                                            "/tmp/proj/")
              (xref--find-ignores-arguments '("build/" "./x" "*.log")
                                            "/tmp/proj/"))))

(test-equal "xref--find-ignores-arguments refuses a tilde directory"
  #t
  (begin
    (guard (e (#t #t))
      (xref--find-ignores-arguments '("*.o") "~/x/")
      #f)))

(test-equal "xref--alistify groups equal string keys in first-seen order"
  (list (list "a" (cons "a" "one") (cons "a" "two"))
        (list "b" (cons "b" "three")))
  (xref--alistify
   (list (cons "a" "one") (cons "b" "three") (cons "a" "two"))
   (lambda (x) (car x))))

(test-end "schemacs_progmodes_xref_helpers")

;;------------------------------------------------------------------
;; Match collection
;;------------------------------------------------------------------
(test-begin "schemacs_progmodes_xref_matches")

(parameterize ((*grep-highlight-matches* #f))
  (let ((xs (xref-matches-in-files "x" (list %ten))))
    (test-equal "xref-matches-in-files finds every match on every line"
      (list 10
            '(("x" 1 0 1) ("x" 2 0 1) ("x" 3 0 1) ("x" 4 0 1) ("x" 5 0 1)
              ("x" 6 0 1) ("x" 7 0 1) ("x" 8 0 1) ("x" 9 0 1)
              ("line ten x" 10 9 1)))
      (list (length xs)
            (map (lambda (x)
                   (list (xref-item-summary x)
                         (xref-location-line (xref-item-location x))
                         (xref-file-location-column (xref-item-location x))
                         (xref-match-length x)))
                 xs)))
    (test-equal "a match's summary carries the xref-match face on the match"
      '(xref-match xref-match)
      (let ((s (xref-item-summary (car (xref-matches-in-files "ab" (list %ab))))))
        (list (get-text-property 0 'face s)
              (get-text-property 1 'face s)))))
  (let ((xs (xref-matches-in-files "ab" (list %ab))))
    (test-equal "two matches on one line are separate items with columns"
      '(("ab" 1 0 2) ("ab" 1 2 2))
      (map (lambda (x)
             (list (xref-item-summary x)
                   (xref-location-line (xref-item-location x))
                   (xref-file-location-column (xref-item-location x))
                   (xref-match-length x)))
           xs)))
  (test-equal "xref-matches-in-files requires a non-empty file list"
    "`files' must be a non-empty list"
    (guard-error-message (lambda () (xref-matches-in-files "x" '())))))

(test-end "schemacs_progmodes_xref_matches")

;;------------------------------------------------------------------
;; The *xref* buffer
;;------------------------------------------------------------------
(test-begin "schemacs_progmodes_xref_buffer")

(in-frame
 (lambda ()
   (parameterize ((*xref--project-current-function* (lambda args #f)))
     (let* ((items (list (xref-make "one" (xref-make-file-location %a 2 0))
                         (xref-make-match "bbb"
                                          (xref-make-file-location %a 2 0) 3)
                         (xref-make "two" (xref-make-file-location %b 1 0))))
            (buf (xref--show-xref-buffer (lambda () items) '())))
       (with-current-buffer buf
         (test-equal "the xref buffer is in xref--xref-buffer-mode and read-only"
           (list 'xref--xref-buffer-mode #t)
           (list (major-mode) (buffer-read-only? (current-buffer))))
         (test-equal "the buffer joins same-line items and numbers them"
           (string-append %a "\n2:onebbb\n" %b "\n1:two\n")
           (buffer-string))
         (test-equal "the group header carries xref-group and xref-file-header"
           (list #t 'xref-file-header)
           (let ((ps (text-properties-at 1)))
             (list (getf ps 'xref-group) (getf ps 'face))))
         (test-equal "line numbers carry xref-line-number and the colon shadow"
           '(xref-line-number shadow)
           (let ((l1 (string-length (string-append %a "\n"))))
             (list (get-text-property (1+ l1) 'face)
                   (get-text-property (+ 2 l1) 'face))))
         (test-equal "the mode line's match count is the item count"
           3
           (buffer-local-value (current-buffer) 'xref-num-matches-found))
         (test-equal "the item property is on the line and its prefix"
           "one"
           (xref-item-summary
            (get-text-property (1+ (string-length (string-append %a "\n")))
                               'xref-item)))
         (goto-char (point-min))
         (xref-next-line)
         (test-equal "xref-next-line moves to the first item's line"
           (1+ (string-length (string-append %a "\n")))
           (point))
         (test-equal "xref-prev-line finds the item it is already on"
           (1+ (string-length (string-append %a "\n")))
           (begin (xref-prev-line) (point)))
         (goto-char (point-min))
         (xref-next-line)
         (xref-goto-xref)
         (test-equal "xref-goto-xref visits the location's file and line"
           (list %a 2)
           (list (buffer-file-name (current-buffer)) (line-number-at-pos))))))))

(in-frame
 (lambda ()
   (let ((buf (get-buffer xref-buffer-name)))
     (when buf (kill-buffer buf)))
   (test-equal "the default show function is installed and the mode is off autoload"
     (list #t #t #t)
     (list (procedure? (*xref-show-xrefs-function*))
           (procedure? (*xref-show-definitions-function*))
           (and (pair? (*xref-after-jump-hook*))
                (procedure? (car (*xref-after-jump-hook*))))))
   (test-equal "the default hooks include xref-pulse-momentarily"
     (list #t #t)
     (list (eq? (cadr (*xref-after-jump-hook*)) xref-pulse-momentarily)
           (eq? (car (*xref-after-return-hook*)) xref-pulse-momentarily)))))

(in-frame
 (lambda ()
   (if (get-buffer xref-buffer-name) (kill-buffer (get-buffer xref-buffer-name)))
   (parameterize ((*xref--project-current-function* (lambda args #f)))
     (let ((shown (xref-show-xrefs
                   (lambda ()
                     (list (xref-make "item"
                                      (xref-make-file-location %a 1 0))))
                   #f)))
       (test-equal "xref-show-xrefs returns the xref buffer and pushes history"
         (list xref-buffer-name #f)
         (list (buffer-name shown) (xref-marker-stack-empty-p)))
       (with-current-buffer shown
         (test-equal "xref mode installs its imenu and add-log hooks"
           (list xref--imenu-prev-index-position
                 xref--imenu-extract-index-name
                 xref--add-log-current-defun)
           (list (imenu-prev-index-position-function)
                 (imenu-extract-index-name-function)
                 (add-log-current-defun-function))))))))

(test-equal "xref-revert-buffer aliases revert-buffer"
  revert-buffer xref-revert-buffer)

(test-equal "xref--completing-read-group reads and strips the xref--group property"
  (list "grp" "1:sum")
  (let ((cand (concat (propertize "grp" 'xref--group "grp") ":1:sum")))
    (list (xref--completing-read-group cand #f)
          (xref--completing-read-group cand #t))))

(test-end "schemacs_progmodes_xref_buffer")

;;------------------------------------------------------------------
;; Xref Edit mode (`xref.el:1550')
;;------------------------------------------------------------------
(test-begin "schemacs_progmodes_xref_edit")

(in-frame
 (lambda ()
   (parameterize ((*xref--project-current-function* (lambda args #f)))
     (let* ((items (list (xref-make "one" (xref-make-file-location %a 2 0))
                         (xref-make "two" (xref-make-file-location %b 1 0))))
            (buf (xref--show-xref-buffer (lambda () items) '())))
       (with-current-buffer buf
         (test-equal "e is bound to xref-change-to-xref-edit-mode"
           xref-change-to-xref-edit-mode
           (key-binding (kbd "e")))
         (xref-change-to-xref-edit-mode)
         (test-equal "xref-edit-mode is active and the buffer is writable"
           (list 'xref-edit-mode #f)
           (list (major-mode) (buffer-read-only? (current-buffer))))
         (test-equal "prepare-buffer is marked done" #t
           (xref-edit--prepare-buffer-done))
         (test-equal "the group header is read-only and front-sticky"
           '(t t)
           (let ((ps (text-properties-at 1)))
             (list (getf ps 'read-only) (getf ps 'front-sticky))))
         (let* ((l1 (1+ (string-length (string-append %a "\n")))))
           (test-equal "the line-number prefix is read-only and occur-prefix"
             '(t t)
             (let ((ps (text-properties-at l1)))
               (list (getf ps 'occur-prefix) (getf ps 'read-only))))
           (test-equal "the summary text is editable"
             #f (getf (text-properties-at (+ l1 2)) 'read-only)))
         ;; Edit the second item's summary: "two" -> "TWO".
         (goto-char (point-min))
         (goto-char
          (+ 1 (let ((s (buffer-string)))
                 (let loop ((i 0))
                   (cond ((>= i (- (string-length s) 3)) #f)
                         ((string=? (substring s i (+ i 3)) "two") i)
                         (else (loop (+ i 1))))))))
         (let ((pos (point)))
           (delete-region pos (+ pos 3))
           (goto-char pos)
           (insert "TWO"))
         (test-equal "editing the summary changes the xref buffer"
           (string-append %a "\n2:one\n" %b "\n1:TWO\n")
           (buffer-string))
         (let ((source (get-file-buffer %b)))
           (test-equal "the change was applied to the source buffer's line"
             "TWO\n"
             (with-current-buffer source (buffer-string))))
         (let ((line-beg (save-excursion
                           (goto-char (point-min))
                           (save-excursion
                             (goto-char (+ 1 (string-length
                                             (string-append %a "\n2:one\n"
                                                            %b "\n"))))
                             (line-beginning-position)))))
           (test-equal "the edited occurrence line carries occur-target"
             #t
             (let ((targets (get-text-property line-beg 'occur-target)))
               (and (pair? targets)
                    (marker-buffer (car (car targets)))
                    #t))))
         (xref-edit-save-changes)
         (test-equal "xref-edit-save-changes returns to xref mode"
           (list 'xref--xref-buffer-mode #t)
           (list (major-mode) (buffer-read-only? (current-buffer))))
         ;; Reverting resets the prepare flag (xref--revert-buffer).
         (set-buffer-local-value! (current-buffer)
                                  'xref-edit--prepare-buffer-done #f)
         (set-buffer-local-value! (current-buffer)
                                  'xref-edit--prepare-buffer-done #t)
         (let ((saved-point (save-excursion
                              (goto-char (point-min))
                              (goto-char
                               (+ 1 (string-length
                                     (string-append %a "\n2:one\n" %b "\n"))))
                              (point))))
           (goto-char saved-point)
           (test-assert "revert-buffer runs the xref restore-point restorer"
             (revert-buffer #f #t))
           (test-equal "revert-buffer puts point back on the same item"
             saved-point
             (point))))))))

(test-end "schemacs_progmodes_xref_edit")

;;------------------------------------------------------------------
;; Commands and the test backend
;;------------------------------------------------------------------
(test-begin "schemacs_progmodes_xref_commands")

(in-frame
 (lambda ()
   (with-test-backend
    (lambda ()
      (let ((prompt-log #f))
        (parameterize ((*this-command* xref-find-definitions))
          (test-equal "xref--prompt-p honors the default not-list"
            (list #f #t #f)
            (list (xref--prompt-p xref-find-definitions)
                  (xref--prompt-p xref-find-references)
                  (parameterize ((*xref-prompt-for-identifier* #f))
                    (xref--prompt-p xref-find-references))))
          (test-equal "xref-read-identifier returns the default without prompting"
            "alpha"
            (xref-read-identifier "Find definitions of: ")))
      ;; an empty script would be consumed if it prompted
      (script "beta" #\return)
      (parameterize ((*this-command* xref-find-references)
                     (*xref-prompt-for-identifier* #t))
        (test-equal "xref-read-identifier reads the completion answer when prompting"
          "beta"
          (xref-read-identifier "Find references of: ")))
      (script #\return)
      (parameterize ((*this-command* xref-find-references)
                     (*xref-prompt-for-identifier* #t))
        (test-equal "xref-read-identifier's empty answer uses the default"
          "alpha"
          (xref-read-identifier "Find references of: ")))

      ;; xref-find-definitions (and its window/frame variants)
      (let ((seen #f))
        (parameterize
            ((*this-command* xref-find-definitions)
             (*xref-show-definitions-function*
              (lambda (fetcher alist)
                (set! seen (list (fetcher) alist))
                'shown)))
          (call-interactively xref-find-definitions)
          (test-equal "xref-find-definitions finds through the backend"
            '(shown (("alpha-def" 2 0)) #f)
            (list 'shown
                  (map (lambda (x)
                         (list (xref-item-summary x)
                               (xref-location-line (xref-item-location x))
                               (xref-file-location-column
                                (xref-item-location x))))
                       (reverse (car seen)))
                  (assoc-default 'display-action (cadr seen))))))
      (let ((seen #f))
        (parameterize
            ((*this-command* xref-find-definitions-other-window)
             (*xref-show-definitions-function*
              (lambda (fetcher alist)
                (set! seen (list (fetcher) alist))
                'shown)))
          (call-interactively xref-find-definitions-other-window)
          (test-equal "xref-find-definitions-other-window asks for window display"
            '(shown "alpha-def" window)
            (list 'shown
                  (xref-item-summary (car (car seen)))
                  (assoc-default 'display-action (cadr seen))))))
      (let ((seen #f))
        (parameterize
            ((*this-command* xref-find-definitions-other-frame)
             (*xref-show-definitions-function*
              (lambda (fetcher alist)
                (set! seen (list (fetcher) alist))
                'shown)))
          (call-interactively xref-find-definitions-other-frame)
          (test-equal "xref-find-definitions-other-frame asks for frame display"
            '(shown "alpha-def" frame)
            (list 'shown
                  (xref-item-summary (car (car seen)))
                  (assoc-default 'display-action (cadr seen))))))
      (let ((seen #f))
        (parameterize
            ((*this-command* xref-find-references)
             (*xref-prompt-for-identifier* #t)
             (*xref-show-xrefs-function*
              (lambda (fetcher alist)
                (set! seen (list (fetcher) alist))
                'shown)))
          (script "beta" #\return)
          (call-interactively xref-find-references)
          (test-equal "xref-find-references lists the backend references"
            '(shown ("beta-ref" "beta-ref2"))
            (list 'shown (map xref-item-summary (car seen))))))
      (let ((seen #f))
        (parameterize
            ((*xref-show-definitions-function*
              (lambda (fetcher alist)
                (set! seen (list (fetcher) alist))
                'shown)))
          (xref-find-by-kind "alpha" 'definitions)
          (test-equal "xref-find-by-kind asks for a kind's xrefs programmatically"
            '(shown "alpha-definitions")
            (list 'shown
                  (xref-item-summary (car (car seen)))))))
      ;; interactive xref-find-by-kind reads a kind with read-multiple-choice
      (let ((seen #f))
        (parameterize
            ((*this-command* xref-find-by-kind)
             (*xref-show-definitions-function*
              (lambda (fetcher alist)
                (set! seen (list (fetcher) alist))
                'shown)))
          (script "d")
          (call-interactively xref-find-by-kind)
          (test-equal "interactive xref-find-by-kind reads the kind then finds"
            '(shown "alpha-definitions")
            (list 'shown
                  (xref-item-summary (car (car seen)))))))
      (let ((seen #f))
        (parameterize
            ((*xref-show-xrefs-function*
              (lambda (fetcher alist)
                (set! seen (list (fetcher) alist))
                'shown)))
          (xref-find-apropos "alp")
          (test-equal "xref-find-apropos passes the pattern to the backend"
            '(shown "apropos:alp")
            (list 'shown
                  (xref-item-summary (car (car seen)))))))
      (let ((seen #f))
        (parameterize
            ((*this-command* xref-find-apropos)
             (*xref-show-xrefs-function*
              (lambda (fetcher alist)
                (set! seen (list (fetcher) alist))
                'shown)))
          (script "best" #\return)
          (call-interactively xref-find-apropos)
          (test-equal "interactive xref-find-apropos reads a pattern"
            '(shown "apropos:best")
            (list 'shown
                  (xref-item-summary (car (car seen)))))))
      (test-equal "xref-apropos-regexp uses apropos-parse-pattern"
        (list "a.*b"
              "\\(?:file\\).*?\\(?:find\\)\\|\\(?:find\\).*?\\(?:file\\)"
              "No word list given")
        (list (xref-apropos-regexp "a.*b")
              (xref-apropos-regexp "find file")
              (guard-error-message
               (lambda () (xref-apropos-regexp "   ")))))
      ;; no result for definitions: xref--create-fetcher's not-found error
      (parameterize ((*xref-backend-functions*
                      (list (lambda () 'xref-test-empty))))
        (test-equal "no xrefs from the backend signals the not-found user-error"
          "No definitions found for: zed"
          (guard-error-message
           (lambda ()
             ((xref--create-fetcher "zed" 'definitions "definitions" "zed")))))))

      ;; xref--outdated-p
      (reset-qr-buffers!)
      (with-current-buffer %qr-buf1
        (let ((item (xref-make-match
                     "bbb" (xref-make-buffer-location %qr-buf1 1) 3)))
          (goto-char (point-min))
          (test-equal "xref--outdated-p accepts a matching summary"
            #f (xref--outdated-p item))
          (erase-buffer) (insert "xxx\nbbb\n") (goto-char (point-min))
          (test-equal "xref--outdated-p rejects a stale summary"
            #t (xref--outdated-p item))))

      ;; xref--buf-pairs-iterator groups by buffer and cleans up markers
      (reset-qr-buffers!)
      (let* ((items
              (list (xref-make-match
                     "bbb" (xref-make-buffer-location %qr-buf1 1) 3)
                    (xref-make-match
                     "bbb" (xref-make-buffer-location %qr-buf1 5) 3)
                    (xref-make-match
                     "bbb" (xref-make-buffer-location %qr-buf2 1) 3)))
             (iter (xref--buf-pairs-iterator items))
             (chunk1 (funcall iter ':next))
             (chunk2 (funcall iter ':next))
             (chunk3 (funcall iter ':next)))
        (test-equal "xref--buf-pairs-iterator groups pairs by file buffer"
          (list %qr-buf1 2 %qr-buf2 1 #f)
          (list (car chunk1) (length (cdr chunk1))
                (car chunk2) (length (cdr chunk2)) chunk3))
        (test-equal "xref--buf-pairs-iterator's pairs are ordered and cover the match"
          (list 1 4 5 8)
          (list (marker-position (car (car (cdr chunk1))))
                (marker-position (cdr (car (cdr chunk1))))
                (marker-position (car (cadr (cdr chunk1))))
                (marker-position (cdr (cadr (cdr chunk1))))))
        (funcall iter ':cleanup)
        (test-equal "xref--buf-pairs-iterator's cleanup releases the markers"
          (list #f #f)
          (list (marker-buffer (car (car (cdr chunk1))))
                (marker-buffer (car (car (cdr chunk2)))))))

      ;; xref-query-replace-in-results replaces each matched item
      (reset-qr-buffers!)
      (let* ((items
              (list (xref-make-match
                     "bbb" (xref-make-buffer-location %qr-buf1 1) 3)
                    (xref-make-match
                     "bbb" (xref-make-buffer-location %qr-buf1 5) 3)
                    (xref-make-match
                     "bbb" (xref-make-buffer-location %qr-buf2 1) 3)))
             (xb #f))
        (parameterize ((*xref--project-current-function* (lambda args #f))
                       (*xref-file-name-display* 'abs))
          (set! xb (xref-show-xrefs (lambda () items) #f)))
        (with-current-buffer xb
          (goto-char (point-min))
          (script "yyy")
          (xref-query-replace-in-results ".*" "ZZZ"))
        (test-equal "xref-query-replace-in-results replaces every displayed match"
          (list "ZZZ\nZZZ\n" "ZZZ\n")
          (list (with-current-buffer %qr-buf1 (buffer-string))
                (with-current-buffer %qr-buf2 (buffer-string)))))

      ;; xref-find-references-and-replace prompts and replaces through the backend
      (reset-qr-buffers!)
      (parameterize ((*xref-backend-functions*
                      (list (lambda () 'xref-test-qr)))
                     (*xref--project-current-function* (lambda args #f))
                     (*xref-file-name-display* 'abs)
                     (*this-command* xref-find-references-and-replace))
        (script #\return "QQQ" #\return "yyy")
        (call-interactively xref-find-references-and-replace))
      (test-equal "xref-find-references-and-replace replaces using the identifier default"
        (list "QQQ\nQQQ\n" "QQQ\n")
        (list (with-current-buffer %qr-buf1 (buffer-string))
              (with-current-buffer %qr-buf2 (buffer-string))))

      ;; mouse commands and the minor mode
      (let ((seen #f) (win (frame-selected-window frame)))
        (parameterize
            ((*xref-show-definitions-function*
              (lambda (fetcher alist)
                (set! seen (list (fetcher) alist))
                'shown)))
          (xref-find-definitions-at-mouse
           (list 'mouse-1 (list win 1 (cons 0 0) 0)))
          (test-equal "xref-find-definitions-at-mouse finds the identifier at the click"
            '(shown "alpha-def")
            (list 'shown (xref-item-summary (car (car seen)))))))
      (let ((seen #f) (win (frame-selected-window frame)))
        (parameterize
            ((*this-command* xref-find-references-at-mouse)
             (*xref-show-xrefs-function*
              (lambda (fetcher alist)
                (set! seen (list (fetcher) alist))
                'shown)))
          (xref-find-references-at-mouse
           (list 'mouse-1 (list win 1 (cons 0 0) 0)))
          (test-equal "xref-find-references-at-mouse finds the identifier at the click"
            '(shown ("alpha-ref" "alpha-ref2"))
            (list 'shown (map xref-item-summary (car seen))))))
      (script #\d)
      (parameterize ((*this-command* 'saved-this-command)
                     (*real-this-command* 'saved-real-this-command))
        (read-multiple-choice "Pick one"
                              '((#\d "definitions") (#\r "references")))
        (test-equal "read-multiple-choice preserves this-command across its read"
          '(saved-this-command saved-real-this-command)
          (list (*this-command*) (*real-this-command*))))
      (test-equal "xref mouse keybindings and the minor mode"
        (list xref-find-definitions xref-go-back xref-go-forward
              xref-find-references xref-find-apropos xref-find-by-kind
              xref-find-definitions-other-window
              xref-find-definitions-other-frame)
        (list (key-binding (kbd "M-."))
              (key-binding (kbd "M-,"))
              (key-binding (kbd "C-M-,"))
              (key-binding (kbd "M-?"))
              (key-binding (kbd "C-M-."))
              (key-binding (kbd "M-g ."))
              (key-binding (kbd "C-x 4 ."))
              (key-binding (kbd "C-x 5 ."))))
      (xref-mouse-mode 1)
      (test-equal "xref-mouse-mode installs its control key binding"
        (list #t xref-find-definitions-at-mouse)
        (list (xref-mouse-mode-variable)
              (key-binding (vector 'C-mouse-1))))
      (xref-mouse-mode -1)
      (test-equal "xref-mouse-mode can be disabled again"
        #f
        (xref-mouse-mode-variable))

      ;; the completing-read and at-bottom display functions
      (reset-qr-buffers!)
      (let* ((items
              (list (xref-make-match
                     "bbb" (xref-make-buffer-location %qr-buf1 1) 3)
                    (xref-make-match
                     "bbb" (xref-make-buffer-location %qr-buf2 1) 3)))
             (got #f))
        (save-excursion
          (script #\return)
          (parameterize ((*xref-file-name-display* 'abs))
            (xref-show-definitions-completing-read (lambda () items) '()))
          (set! got (buffer-name (current-buffer))))
        (test-equal "xref-show-definitions-completing-read picks the default candidate"
          " *xref-qr-1*" got))
      (reset-qr-buffers!)
      (let* ((items
              (list (xref-make-match
                     "bbb" (xref-make-buffer-location %qr-buf1 1) 3)
                    (xref-make-match
                     "bbb" (xref-make-buffer-location %qr-buf2 1) 3)))
             (got #f))
        (save-window-excursion
          (parameterize ((*xref-file-name-display* 'abs))
            (set! got
                  (xref-show-definitions-buffer-at-bottom
                   (lambda () items) '()))))
        (test-equal "xref-show-definitions-buffer-at-bottom uses the transient xref mode"
          (list xref-buffer-name 'xref--transient-buffer-mode)
          (list (buffer-name got)
                (with-current-buffer got (major-mode)))))))))

(test-end "schemacs_progmodes_xref_commands")


;;------------------------------------------------------------------
;; Directory matches and references (`xref.el:2069'-`:2180')
;;------------------------------------------------------------------
(test-begin "schemacs_progmodes_xref_directory")

(test-equal "xref-matches-in-directory finds matches in every file"
  (list 2 '(("bbb" 2) ("bbb" 1)))
  (let ((xs (xref-matches-in-directory "bbb" "*" %dir '())))
    (list (length xs)
          (map (lambda (x)
                 (list (xref-item-summary x)
                       (xref-location-line (xref-item-location x))))
               xs))))

(test-equal "xref-matches-in-directory honours ignores"
  (list 1 '("bbb"))
  (let ((xs (xref-matches-in-directory "bbb" "*" %dir '("sub-b.txt"))))
    (list (length xs)
          (map xref-item-summary xs))))

(test-equal "xref-matches-in-directory with a symbol delimiter"
  (list 2 '(("bbb" 2) ("bbb" 1)))
  (let ((xs (xref-matches-in-directory "bbb" "*" %dir '() 'symbol)))
    (list (length xs)
          (map (lambda (x)
                 (list (xref-item-summary x)
                       (xref-location-line (xref-item-location x))))
               xs))))

(test-equal "xref-references-in-directory uses the default grep implementation"
  (list xref-references-in-directory-grep #t)
  (list (*xref-references-in-directory-function*)
        (procedure? (*xref-references-in-directory-function*))))

(test-equal "xref-references-in-directory-grep searches the directory"
  (list 2 '(2 1))
  (parameterize ((*xref--project-current-function* (lambda args #f))
                 (*xref--project-ignores-function* (lambda (p d) '())))
    (let ((xs (xref-references-in-directory "bbb" %dir)))
      (list (length xs)
            (map (lambda (x) (xref-location-line (xref-item-location x)))
                 xs)))))

(test-end "schemacs_progmodes_xref_directory")
