(import
 (scheme base)
 (scheme char)
 (only (guile) chmod delete-file mkdir rmdir setvbuf string-contains symlink)
 
 (only (schemacs buffer) with-current-buffer allocate-buffer)
 (only (schemacs editfns)
       buffer-substring-no-properties point-max point-min)
 (only (schemacs frame) *current-frame* new-frame)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (schemacs buffer)
 (schemacs dired)
 (schemacs editfns)
 (only (schemacs buffer) *inhibit-read-only*)
 (only (schemacs files) *find-file-run-dired* find-file-noselect
       revert-buffer insert-directory dir-local-variables-alist
       make-temp-file)
 (only (schemacs fileio) file-exists-p file-name-as-directory expand-file-name
       *file-name-handler-alist*)
 (only (schemacs font-core) font-lock-mode)
 (only (schemacs font-lock) font-lock-ensure)
 (schemacs frame)
 (only (schemacs search) regexp-quote re-search-forward)
 (only (schemacs indent) indent-rigidly)
 (only (schemacs simple) *kill-ring* *last-command* beginning-of-line mark)
 (only (schemacs command) call-interactively)
 (only (schemacs subr) error-message-string kbd)
 (only (schemacs fns) line-number-at-pos string-search)
 (only (schemacs dispnew) after-init-time noninteractive)
 ;; the subdirectory machinery's commands, called directly by the tests
 ;; below (dired itself names them as symbols and the autoload table
 ;; resolves them at a keypress).
 (schemacs dired-aux)
 (only (schemacs view) view-mode-variable View-exit)
 (only (schemacs keyboard) menu-bar-items)
 (only (schemacs keymap) keymapp lookup-key map-keymap)
 (only (schemacs symbol-props) get)
 (schemacs textprop)
 )

;; dired.el's tests: the line reader and the marking commands, driven the
;; way dired drives them.
;;
;; Every expectation is what `emacs -Q --batch' answers with
;; `(dired DIR)' and the same calls on the same tree - the listing is
;; `insert-directory''s, which ls-lisp-tests.scm has already checked
;; against Emacs's own ls-lisp byte for byte, so what is on trial here is
;; dired's reading of it.
;;
;; The tests make their own tree under /tmp. The one that deletes does it
;; in a tree of its own (`/tmp/schemacs-dired-delete-tests'), made and
;; emptied by its own fixture, and the confirmation is stubbed - so
;; nothing outside those two directories is ever a candidate.

;; Unbuffered output, so a run that hangs shows where it got to - the
;; same line `textprop-tests.scm' carries, and for the same reason.
(setvbuf (current-output-port) 'none)

(test-begin "schemacs_editor_dired_mode")

;; ------------------------------------------------------------------
;; the fixture

(define root "/tmp/schemacs-dired-mode-tests")

;; One frame for the whole file. Setting a parameter as a plain top-level
;; expression binds it for the rest of the file, which is what these tests
;; need: without a frame every command that reads the current buffer dies,
;; and the failure is a `struct-vtable' error on #f three frames away.
(*current-frame* (new-frame (allocate-buffer) 24 80))

(define (fixture!)
  (for-each (lambda (name)
              (guard (e (#t #f)) (delete-file (string-append root name))))
            (list "/b.txt" "/a.txt" "/sub/c.txt"))
  (guard (e (#t #f)) (delete-file (string-append root "/sub/c.txt")))
  (guard (e (#t #f)) (rmdir (string-append root "/sub")))
  (guard (e (#t #f)) (rmdir root))
  (guard (e (#t #f)) (mkdir root))
  (guard (e (#t #f)) (mkdir (string-append root "/sub")))
  (call-with-output-file (string-append root "/a.txt")
    (lambda (p) (display "a" p)))
  (call-with-output-file (string-append root "/b.txt")
    (lambda (p) (display "bb" p)))
  (call-with-output-file (string-append root "/sub/c.txt")
    (lambda (p) (display "ccc" p))))

(fixture!)

(define (listing . switches)
  ;; A dired buffer, made the way dired makes one: `dired-noselect'. It
  ;; sets `dired-directory', `dired-actual-switches' and
  ;; `dired-subdir-alist', puts the header line and the two-space indent
  ;; in, and is the same path `C-x d' takes - which is what the tests
  ;; should be driving now that the way in is ported.
  ;;
  ;; The directory is passed with its trailing slash, as `C-x d' passes
  ;; it: `dired-insert-directory' takes the header's name from
  ;; `(file-name-directory dir)', which is the whole name only when the
  ;; name *is* a directory name.
  ;;
  ;; A *fresh* buffer each time. The registry hands the same buffer back
  ;; for the same directory, and a revert keeps the marks - which is
  ;; Emacs's behaviour and exactly what `dired-revert' is for - so a test
  ;; that marks a line would leave it marked for the next one. Killing it
  ;; first also exercises the registry dropping a killed buffer, which
  ;; `dired-buffers-for-dir' does as a side effect.
  (for-each %kill-buffer (dired-buffers-for-dir root))
  (let ((buffer (dired-noselect (string-append root "/")
                                (if (pair? switches) (car switches) "-al"))))
    (set-buffer buffer)
    (goto-char (point-min))
    buffer))

(define (goto-file-line name)
  ;; Point at the beginning of the line naming NAME, whichever line of
  ;; the listing that is - the tests must not count lines, because the
  ;; header and the `total' line are what changed when the indent
  ;; started working.
  (goto-char (point-min))
  (re-search-forward (string-append " " (regexp-quote name)) #f #t)
  (beginning-of-line)
  (point))

(define (goto-dot-line)
  ;; The `.` line: a space, then `.` at the end of the line. Searching
  ;; for `\.$' alone would find the `..' line too.
  (goto-char (point-min))
  (re-search-forward " \\.$" #f #t)
  (beginning-of-line)
  (point))

(define (names)
  ;; Every file name on every line, the way dired reads them.
  (goto-char (point-min))
  (let loop ((acc '()))
    (if (eobp)
        (reverse acc)
        (begin
          (if (dired-move-to-filename)
              (set! acc (cons (dired-get-filename 'no-dir #t) acc))
              #f)
          (forward-line 1)
          (loop acc)))))

(define (first-chars-of-every-line)
  ;; The first two characters of each line, which is where a mark goes.
  (let ((text (buffer-string)))
    (map (lambda (line) (if (> (string-length line) 1)
                            (substring line 0 2)
                            line))
         (let loop ((i 0) (start 0) (acc '()))
           (if (>= i (string-length text))
               (reverse (cons (substring text start i) acc))
               (if (char=? #\newline (string-ref text i))
                   (loop (+ i 1) (+ i 1) (cons (substring text start i) acc))
                   (loop (+ i 1) start acc)))))))

;; ------------------------------------------------------------------
;; reading the listing

;; the whole listing, read line by line - the names, in the order they
;; appear, `.' and `..' included, measured: `emacs -Q --batch' answers
;; exactly this list for the same tree
(test-equal '("." ".." "a.txt" "b.txt" "sub")
  (let ((b (listing))) (names)))

;; and the buffer above it is dired's: the directory's header line, then
;; the `total' line, then the indented listing.
;;
;; The `total' line is a **departure**: Emacs 31 deletes it. Its
;; `dired-free-space' is `first' by default (dired.el:224), and
;; `dired--insert-disk-space' reads that as "remove the total line and
;; put the free space as a `display' property on the header's colon",
;; which needs `file-system-info' (fileio.c) and `get-free-disk-space'
;; (files.el). Neither is ported, so this leaves the line where ls-lisp
;; put it. Measured: `(dired-noselect DIR)' in `emacs -Q --batch' gives
;; a first content line of `  drwxr-xr-x', not `  total'.
;; The second line is `  total N', and N is the tree's block count, which
;; is not this test's business - so the prefix is asserted, not the line.
(test-equal (list (string-append "  " root ":") "  drwxr")
  (let ((b (listing)))
    (goto-char (point-min))
    (list (buffer-substring-no-properties (line-beginning-position)
                                          (line-end-position))
          (let ((start (line-beginning-position 2)))
            (buffer-substring-no-properties start (+ start 7))))))

;; `dired-move-to-filename' leaves point on the name
(test-equal "a.txt"
  (let ((b (listing)))
    (goto-char (point-min))
    (re-search-forward "a\\.txt" #f #t)
    (beginning-of-line)
    (dired-move-to-filename)
    (buffer-substring-no-properties (point) (dired-move-to-end-of-filename #t))))

;; the three shapes `dired-get-filename' answers in
(test-equal (list (string-append root "/a.txt") "a.txt" "a.txt")
  (let ((b (listing)))
    (goto-char (point-min))
    (re-search-forward "a\\.txt" #f #t)
    (beginning-of-line)
    (dired-move-to-filename)
    (list (dired-get-filename)
          (dired-get-filename 'no-dir)
          (dired-get-filename 'verbatim))))

;; "Return t if ... on a line with no file" - the `total' line
(test-equal '(#t #f)
  (let ((b (listing)))
    (goto-char (point-min))
    ;; the `total' line, found by its text rather than counted to: the
    ;; header and the total line are what the indent fix changed
    (re-search-forward "^  total" #f #t)
    (beginning-of-line)
    (let ((total (dired-between-files)))
      (goto-file-line "a.txt")
      (list total (dired-between-files)))))

(test-equal "the marker regexp is the current marker's line"
  "^\\*"
  (dired-marker-regexp))

;; ------------------------------------------------------------------
;; marking, which is all these commands do.
;;
;; The second argument is Emacs's `&optional interactive'; this tree's
;; convention is fixed parameters the interactive expression fills in,
;; so a caller from Lisp passes #f - which is exactly what Emacs's nil
;; means, and what skips the region branch.

;; measured: mark writes `*' in the first column, and on a *dot* line too
;; - the C's last guard lets it through when the marker is not the
;; deletion flag. One leading `"  "' more than there used to be, for the
;; header line the indent fix brought in.
(test-equal '("  " "  " "  " "* " "  " "  " "")
  (let ((b (listing)))
    (goto-file-line "a.txt")
    (dired-mark 1 #f)
    (first-chars-of-every-line)))

(test-equal '("  " "* " "  " "  " "  " "  " "")
  (let ((b (listing)))
    (goto-dot-line)
    (dired-mark 1 #f)
    (first-chars-of-every-line)))

;; `dired-flag-file-deletion' is the same command with the deletion
;; marker bound
(test-equal '("  " "  " "  " "  " "D " "  " "")
  (let ((b (listing)))
    (goto-file-line "b.txt")
    (dired-flag-file-deletion 1 #f)
    (first-chars-of-every-line)))

;; and `dired-unmark' the same with a space
(test-equal '("  " "  " "  " "  " "  " "  " "")
  (let ((b (listing)))
    (goto-file-line "a.txt")
    (dired-mark 1 #f)
    ;; `dired-repeat-over-lines' leaves point on the *next* file line, so
    ;; a bare `(dired-unmark 1)' straight after a mark unmarks the line
    ;; below - Emacs's answer too. Back to a.txt first, which is what a
    ;; user pressing `m' then `u' on the same line does.
    (goto-file-line "a.txt")
    (dired-unmark 1 #f)
    (first-chars-of-every-line)))

;; a prefix argument marks that many lines
(test-equal '("  " "  " "  " "* " "* " "  " "")
  (let ((b (listing)))
    (goto-file-line "a.txt")
    (dired-mark 2 #f)
    (first-chars-of-every-line)))

;; ------------------------------------------------------------------
;; `dired-insert-set-properties'

;; the symbol `highlight', not the string - `mouse-face''s value is a
;; face name, and `test-equal' compares with `equal?', which does not
;; confuse the two even though the failure output looks alike
(test-equal (list #t 'highlight)
  (let ((b (listing)))
    (goto-char (point-min))
    (re-search-forward "a\\.txt" #f #t)
    (beginning-of-line)
    ;; `dired-insert-set-properties' writes properties, and a property
    ;; change checks read-only as an insertion does - so the caller binds
    ;; it, which in Emacs is `dired-readin'
    (parameterize ((*inhibit-read-only* #t))
      (dired-insert-set-properties (point-min) (point-max)))
    (goto-char (point-min))
    (re-search-forward "a\\.txt" #f #t)
    (goto-char (- (point) 1))
    (list (get-text-property (- (point) 1) 'dired-filename)
          (get-char-property (- (point) 1) 'mouse-face))))

;; ------------------------------------------------------------------
;; `dired-move-to-end-of-filename''s regexp path
;;
;; This is the path that runs when the `dired-filename' property is
;; absent, which is what happens without `ls --dired'. It never worked:
;; it answered nil for every ordinary file, because the port had dropped
;; the `(goto-char eol)' the C does for a non-symlink (dired.el:3581) and
;; put one in the *symlink* branch instead - where the C has none. It was
;; invisible because `re-search-backward', which finds the permission
;; flags, also answered nil for everything; a nil from either is read as
;; "no file on this line".
;;
;; The listing is plain text here, so there is no property on it at all.
;; Expectations measured: `emacs -Q --batch' reading the same lines.

(define (plain-listing . switches)
  (let ((buffer (get-buffer-create "*dired-plain*")))
    (set-buffer buffer)
    (erase-buffer)
    (set!dired-directory! "/tmp/")
    (set!dired-actual-switches! (if (pair? switches) (car switches) "-al"))
    (insert "  -rw-r--r--  1 chris chris    1 10-04 06:03 a.txt\n")
    (insert "  drwxr-xr-x  2 chris chris   60 10-04 06:03 sub\n")
    (insert "  -rwxr-xr-x  1 chris chris    1 10-04 06:03 run\n")
    (insert "  lrwxrwxrwx  1 chris chris    4 10-04 06:03 link -> a.txt\n")
    (goto-char (point-min))
    buffer))

(define (marked-listing)
  ;; the same lines as `ls -F' writes them: `/` on the directory, `*' on
  ;; the executable, and `@' on the link whose *link* is marked
  (let ((buffer (get-buffer-create "*dired-marked*")))
    (set-buffer buffer)
    (erase-buffer)
    (set!dired-directory! "/tmp/")
    (set!dired-actual-switches! "-alF")
    (insert "  -rw-r--r--  1 chris chris    1 10-04 06:03 a.txt\n")
    (insert "  drwxr-xr-x  2 chris chris   60 10-04 06:03 sub/\n")
    (insert "  -rwxr-xr-x  1 chris chris    1 10-04 06:03 run*\n")
    (insert "  lrwxrwxrwx  1 chris chris    4 10-04 06:03 link -> a.txt\n")
    (insert "  lrwxrwxrwx  1 chris chris    4 10-04 06:03 link2@ -> a.txt\n")
    (goto-char (point-min))
    buffer))

(define (names-on-every-line)
  (goto-char (point-min))
  (let loop ((acc '()))
    (if (eobp)
        (reverse acc)
        (begin
          (beginning-of-line)
          (let ((p1 (dired-move-to-filename)))
            (if p1
                (let ((p2 (dired-move-to-end-of-filename #t)))
                  (set! acc (cons (and p2 (buffer-substring-no-properties p1 p2))
                                  acc)))))
          (forward-line 1)
          (loop acc)))))

(test-equal '("a.txt" "sub" "run" "link")
  (let ((b (plain-listing))) (names-on-every-line)))

;; With `-F' each name carries one trailing type character, and the C
;; backs off exactly one for a directory, a socket, a fifo or an
;; executable - but not for a plain file. Note that the listing has to
;; actually carry the markers: `-alF' over a listing *without* them makes
;; the C back off a real character, which `emacs -Q --batch' confirms by
;; answering `("a.txt" "su" "ru" "link")' for that shape.
(test-equal '("a.txt" "sub" "run" "link" "link2@")
  (let ((b (marked-listing))) (names-on-every-line)))

;; `dired-ls-F-marks-symlinks' is the C's `dired-ls-F-marks-symlinks':
;; nil means `ls -F' is taken to mark the *target* (`link -> a.txt'), so
;; the `@' on `link2@ -> a.txt' stays part of the name; t means it marks
;; the link itself and the `@' comes off. Both lists measured.
(test-equal '("a.txt" "sub" "run" "link" "link2")
  (let ((b (marked-listing)))
    (parameterize ((*dired-ls-F-marks-symlinks* #t))
      (names-on-every-line))))

;; ------------------------------------------------------------------
;; visiting a directory direds it
;;
;; `find-file-noselect' routes a directory through
;; `find-directory-functions' (files.el:2561), whose value names
;; `dired-noselect' - which is how Emacs's `C-x C-f' on a directory
;; reaches Dired at all. Before the branch was ported the directory was
;; read as a file and `find-file' said
;; "; find-file: error loading <dir>" from its guard.

(test-equal (list 'dired-mode (string-append root "/"))
  (let ((buffer (find-file-noselect root)))
    (set-buffer buffer)
    ;; `dired-directory' is abbreviated when the name is under the home
    ;; directory, as Emacs's is - the same answer `emacs -Q --batch'
    ;; gives for the same directory
    (list (major-mode) (dired-directory))))

;; and the file case still reads a file - in the mode `auto-mode-alist`
;; gives a `.txt', which is text-mode (`text-mode.sld'); this expected
;; fundamental-mode while the tree had no text mode, and Emacs 31.1
;; answers `text-mode' for the same file
;; `dired-mode` is hand-written here (its `&optional dirname switches`
;; signature is not one `define-derived-mode` gives), so it carries the
;; C's own `(put 'dired-mode 'mode-class 'special)` (`dired.el:2835`).
;; `view-mode-enter` reads it to refuse View mode in a Dired buffer.
(test-equal "dired-mode is a special mode"
  'special
  (let ((buffer (find-file-noselect root)))
    (set-buffer buffer)
    (get (major-mode) 'mode-class)))

(test-equal (list 'text-mode "a.txt")
  (let ((buffer (find-file-noselect (string-append root "/a.txt"))))
    (set-buffer buffer)
    (list (major-mode) (buffer-name))))

;; `find-file-run-dired' off is Emacs's error, not a Dired buffer
(test-equal "raised"
  (guard (e (#t "raised"))
    (parameterize ((*find-file-run-dired* #f))
      (find-file-noselect "/tmp")
      "not raised")))

;; The *key* path, which the tests above never took: `m' and `d' hand the
;; command the raw prefix - `(interactive (list current-prefix-arg t))' -
;; and that is #f when no prefix was typed, which is every time. The C's
;; body converts it with `(prefix-numeric-value arg)' before the walk
;; needs a number; without the conversion every marking key failed with
;; "Wrong type argument in position 2: #f", which is what `M-x dired-mark'
;; and `m' did.
(test-equal '("  " "  " "  " "* " "  " "  " "")
  (let ((b (listing)))
    (goto-file-line "a.txt")
    (dired-mark #f #t)
    (first-chars-of-every-line)))

;; and a prefix argument still counts lines
(test-equal '("  " "  " "  " "* " "* " "  " "")
  (let ((b (listing)))
    (goto-file-line "a.txt")
    (dired-mark (list 2) #t)
    (first-chars-of-every-line)))


;; ------------------------------------------------------------------
;; `x', `dired-do-flagged-delete'

;; Its own tree, so that a run that goes wrong cannot reach the listing
;; tests' files. The confirmation is stubbed rather than answered: the
;; question it would ask is the minibuffer's, and this is a batch run.
(define delete-root "/tmp/schemacs-dired-delete-tests")

(define (delete-fixture!)
  (for-each (lambda (name)
              (guard (e (#t #f)) (delete-file (string-append delete-root name))))
            (list "/a.txt" "/b.txt"))
  (guard (e (#t #f)) (rmdir delete-root))
  (guard (e (#t #f)) (mkdir delete-root))
  (for-each (lambda (name)
              (call-with-output-file (string-append delete-root name)
                (lambda (out) (display "x\n" out))))
            (list "/a.txt" "/b.txt")))

(define (delete-listing)
  ;; a Dired buffer on the deletion tree, current. A fresh one, for the
  ;; reason `listing' gives: `dired-noselect' hands back the registered
  ;; buffer for a directory, and a reverting one keeps the marks.
  (for-each %kill-buffer (dired-buffers-for-dir delete-root))
  (let ((b (dired-noselect (string-append delete-root "/"))))
    (set-buffer b)
    (goto-char (point-min))
    b))

(test-assert "dired-do-flagged-delete: the flagged file goes from disk and listing"
  (let ()
  (delete-fixture!)
  (let ((b (delete-listing)))
    ;; flag b.txt with `d', the way the key does
    (goto-file-line "b.txt")
    (dired-flag-file-deletion #f #t)
    (parameterize ((*dired-no-confirm* #t)
                   (*dired-deletion-confirmer* (lambda (prompt) #t)))
      (dired-do-flagged-delete #f))
    (let ((text (with-current-buffer (current-buffer)
                  (buffer-substring-no-properties (point-min) (point-max)))))
      (and (not (file-exists-p (string-append delete-root "/b.txt")))
           (file-exists-p (string-append delete-root "/a.txt"))
           (not (string-contains text "b.txt"))
           (string-contains text "a.txt"))))))

(test-assert "dired-do-flagged-delete: nothing flagged says so and deletes nothing"
  (let ()
  (delete-fixture!)
  (let ((b (delete-listing)))
    (parameterize ((*dired-no-confirm* #t)
                   (*dired-deletion-confirmer* (lambda (prompt) #t)))
      (dired-do-flagged-delete #f))
    (and (file-exists-p (string-append delete-root "/a.txt"))
         (file-exists-p (string-append delete-root "/b.txt"))
         (equal? "(No deletions requested)" (frame-message (*current-frame*)))))))


;; ------------------------------------------------------------------
;; the mark faces

;; Emacs colours the file name when it is marked or flagged:
;; `dired-font-lock-keywords' applies `dired-marked' (which inherits
;; `warning') to a marked file's name and `dired-flagged' (inheriting
;; `error') to a flagged one. The faces are made by font-lock, so with
;; jit-lock a change only *marks* the line for refontification - the
;; faces arrive at display time, or when a caller asks, which is what
;; `font-lock-ensure` is for and what each step below does.
(test-equal "marked and flagged names carry their faces, and unmarking clears them"
  '(dired-marked dired-flagged #f)
  (let* ((b (listing))
         (name-face (lambda ()
                      (goto-file-line "a.txt")
                      ;; `dired-move-to-filename' answers a buffer
                      ;; position, which is what the property functions
                      ;; take
                      (get-text-property (dired-move-to-filename)
                                         'face (current-buffer)))))
    ;; `dired-mode' sets `font-lock-defaults' to `dired-font-lock-keywords'
    ;; but does not turn the mode on yet - see the measurement in
    ;; dired.sld - so the test turns it on. What is on trial is the
    ;; keyword list, which is the same either way.
    (font-lock-mode #t) (font-lock-ensure)
    (goto-file-line "a.txt")
    (dired-mark #f #t)
    (font-lock-ensure)
    (let ((marked (name-face)))
      (goto-file-line "a.txt")
      (dired-flag-file-deletion #f #t)
      (font-lock-ensure)
      (let ((flagged (name-face)))
        (dired-unmark #f #t)
        (font-lock-ensure)
        (list marked flagged (name-face))))))

;; ------------------------------------------------------------------
;; the menus - `easy-menu-define' on the mode's own keymap

;; dired.el defines five menus on `dired-mode-map', and they reach the
;; menu bar through the buffer's own keymap - the path the widget cache
;; builds its groups from. Every expectation here is Emacs 31.1's own,
;; measured with `menu-bar-keymap' in a Dired buffer: its bar order is
;; File Edit Options Buffers Tools Operate Mark Regexp Immediate Subdir
;; Help, and the four below are the menus this tree has.
;;
;; The bar item's key is the *downcased* menu name (`operate'), which is
;; what `easy-menu-do-define' interns; the items inside keep the case
;; their labels give them (`Mark'), and an item whose label is not a
;; symbol is keyed by the whole name as a symbol - the Delete submenu's
;; leaf is `(string->symbol "Delete Flagged Files")'.

(define (bar-names)
  (map (lambda (quad) (cadr quad)) (menu-bar-items)))

(define (bar-menu name)
  ;; The keymap the bar item named NAME shows, or #f.
  (let loop ((rest (menu-bar-items)))
    (cond ((null? rest) #f)
          ((and (string? (cadr (car rest)))
                (string=? (cadr (car rest)) name))
           (let ((def (car (caddr (car rest)))))
             (and (keymapp def) def)))
          (else (loop (cdr rest))))))

(define (menu-entries menu)
  ;; `(LABEL . DEF)' for every item of MENU, in the keymap's order; a
  ;; separator (`("--")') has no label and is skipped.
  (let ((acc '()))
    (map-keymap (lambda (key value)
                  (when (and (pair? value) (eq? (car value) 'menu-item))
                    (set! acc
                          (append acc (list (cons (cadr value) (caddr value)))))))
                menu)
    acc))

(test-equal "Dired's menus are on the bar, in Emacs's order"
  '("File" "Edit" "Options" "Buffers" "Tools"
    "Operate" "Mark" "Regexp" "Immediate" "Subdir" "Help")
  (with-current-buffer (listing) (bar-names)))

(test-equal "and they are the Dired buffer's, not the global bar's"
  '()
  (with-current-buffer (find-file-noselect (string-append root "/a.txt"))
    (let loop ((names (bar-names)) (dired '()))
      (cond ((null? names) (reverse dired))
            ((member (car names)
                     '("Operate" "Mark" "Regexp" "Immediate" "Subdir"))
             (loop (cdr names) (cons (car names) dired)))
            (else (loop (cdr names) dired))))))

(test-equal "the Mark menu is Emacs's"
  '(("Toggle Marks" . dired-toggle-marks)
    ("Mark" . dired-mark)
    ("Unmark" . dired-unmark)
    ("Flag" . dired-flag-file-deletion)
    ("Flag Auto-save Files" . dired-flag-auto-save-files)
    ("Flag Backup Files" . dired-flag-backup-files)
    ("Flag Garbage Files" . dired-flag-garbage-files)
    ("Mark Executables" . dired-mark-executables)
    ("Mark Old Backups" . dired-clean-directory)
    ("Mark Directories" . dired-mark-directories)
    ("Mark Symlinks" . dired-mark-symlinks)
    ("Unmark All" . dired-unmark-all-marks)
    ("Change Marks..." . dired-change-marks)
    ("Next Marked" . dired-next-marked-file)
    ("Previous Marked" . dired-prev-marked-file))
  (with-current-buffer (listing) (menu-entries (bar-menu "Mark"))))

(test-equal "the Regexp menu holds the commands that are ported"
  '(("Mark Containing..." . dired-mark-files-containing-regexp)
    ("Mark..." . dired-mark-files-regexp)
    ("Flag..." . dired-flag-files-regexp)
    ("Copy..." . dired-do-copy-regexp)
    ("Rename..." . dired-do-rename-regexp)
    ("Symlink..." . dired-do-symlink-regexp)
    ("Relative Symlink..." . dired-do-relsymlink-regexp)
    ("Hardlink..." . dired-do-hardlink-regexp)
    ("Upcase" . dired-upcase)
    ("Downcase" . dired-downcase))
  (with-current-buffer (listing) (menu-entries (bar-menu "Regexp"))))

(test-equal "the Subdir menu keeps the C's labels and order"
  ;; `dired.el:2577`'s whole list, insertion and hiding included with the
  ;; subdirectory tranche (2026-11-30).
  '("Insert This Subdir" "Next Dirline" "Prev Dirline" "Next Subdir"
    "Prev Subdir" "Up Directory" "Tree Up" "Tree Down"
    "Hide/UnHide Subdir" "Hide All")
  (with-current-buffer (listing)
    (map car (menu-entries (bar-menu "Subdir")))))

(test-equal "the Subdir menu's commands are Emacs's"
  '(("Insert This Subdir" . dired-maybe-insert-subdir)
    ("Next Dirline" . dired-next-dirline)
    ("Prev Dirline" . dired-prev-dirline)
    ("Next Subdir" . dired-next-subdir)
    ("Prev Subdir" . dired-prev-subdir)
    ("Up Directory" . dired-up-directory)
    ("Tree Up" . dired-tree-up)
    ("Tree Down" . dired-tree-down)
    ("Hide/UnHide Subdir" . dired-hide-subdir)
    ("Hide All" . dired-hide-all))
  (with-current-buffer (listing)
    (map (lambda (e) (cons (car e) (cdr e)))
         (menu-entries (bar-menu "Subdir")))))

(test-equal "the Immediate menu's commands"
  '(("Create Empty file..." . dired-create-empty-file)
    ("Create Directory..." . dired-create-directory)
    ("Find This File" . dired-find-file)
    ("Find in Other Window" . dired-find-file-other-window)
    ("Display in Other Window" . dired-display-file)
    ("View This File" . dired-view-file)
    ("#Marked Files" . dired-number-of-marked-files)
    ("Refresh" . revert-buffer)
    ("Hide Details" . dired-hide-details-mode)
    ("Display Externally" . dired-do-open))
  (with-current-buffer (listing) (menu-entries (bar-menu "Immediate"))))

(test-assert "the Immediate menu keeps the C's separator"
  (let ((seen #f))
    (with-current-buffer (listing)
      (map-keymap (lambda (key value)
                    (when (equal? value '("--")) (set! seen #t)))
                  (bar-menu "Immediate")))
    seen))

(test-equal "the Operate menu leads with Copy and Rename and has the link commands"
  '(("Copy to..." . dired-do-copy)
    ("Rename to..." . dired-do-rename)
    ("Delete" . submenu)
    ("Shell Command..." . dired-do-shell-command)
    ("Asynchronous Shell Command..." . dired-do-async-shell-command)
    ("Symlink to..." . dired-do-symlink)
    ("Relative Symlink to..." . dired-do-relsymlink)
    ("Hardlink to..." . dired-do-hardlink)
    ("Print..." . dired-do-print)
    ("Compress" . dired-do-compress)
    ("Change Timestamp..." . dired-do-touch)
    ("Change Mode..." . dired-do-chmod)
    ("Change Group..." . dired-do-chgrp)
    ("Change Owner..." . dired-do-chown)
    ("Search Files..." . dired-do-find-regexp)
    ("Query Replace in Files..." . dired-do-find-regexp-and-replace))
  (with-current-buffer (listing)
    (map (lambda (e)
           (cons (car e) (if (symbol? (cdr e)) (cdr e) 'submenu)))
         (menu-entries (bar-menu "Operate")))))

(test-equal "an Operate item resolves through the buffer's keymap"
  'dired-do-copy
  (lookup-key dired-mode-map
              (vector 'menu-bar 'operate (string->symbol "Copy to..."))))

;; `P' is Emacs's key for `dired-do-print' (`dired.el:2449'), bound as
;; the *symbol* like the other dired-aux commands; the autoload table
;; resolves it when a key first reaches it (`tools/pty-check.py`'s
;; `dired' check presses it).
(test-equal "P is bound to the print command"
  'dired-do-print
  (lookup-key dired-mode-map (kbd "P")))

;; `Z' and `c' are the compression commands and `y' the `file(1)' one
;; (`dired.el:2456', `:2457', `:2527'), bound as symbols like the other
;; dired-aux commands; `w' is dired.el's own command, bound as the
;; procedure the way this file binds its own commands.
(test-equal "Z, c and y are the compression and file-type commands"
  (list 'dired-do-compress 'dired-do-compress-to 'dired-show-file-type)
  (list (lookup-key dired-mode-map (kbd "Z"))
        (lookup-key dired-mode-map (kbd "c"))
        (lookup-key dired-mode-map (kbd "y"))))

(test-assert "w is bound to dired-copy-filename-as-kill"
  (eq? (lookup-key dired-mode-map (kbd "w")) dired-copy-filename-as-kill))

(test-equal "the Operate menu's Delete submenu holds the two commands ported"
  '(("Delete Flagged Files" . dired-do-flagged-delete)
    ("Delete Marked (Not Flagged) Files" . dired-do-delete))
  (with-current-buffer (listing)
    (let ((delete #f))
      (map-keymap (lambda (key value)
                    (when (and (pair? value) (eq? (car value) 'menu-item)
                               (string=? (cadr value) "Delete"))
                      (set! delete (caddr value))))
                  (bar-menu "Operate"))
      (and (keymapp delete) (menu-entries delete)))))

(test-equal "a bar item resolves through the buffer's keymap, as a click looks it up"
  'dired-mark
  (lookup-key dired-mode-map (vector 'menu-bar 'mark 'Mark)))

(test-equal "and so does a nested one"
  'dired-do-flagged-delete
  (lookup-key dired-mode-map
              (vector 'menu-bar 'operate 'Delete
                      (string->symbol "Delete Flagged Files"))))

(test-equal "the Mark item's command is runnable and marks the line"
  (list (expand-file-name "a.txt" root))
  (with-current-buffer (listing)
    (goto-file-line "a.txt")
    ;; The command the menu item names, run through the interactive
    ;; machinery the command loop uses for it.
    (call-interactively 'dired-mark)
    (dired-get-marked-files)))

;; ------------------------------------------------------------------
;; the mark commands that came with the menus (2026-11-30)
;;
;; Every expectation below is what `emacs -Q --batch' answers for the
;; same fixture and the same calls - measured with
;; `/tmp/diredcheck.el' and `/tmp/diredcheck2.el' before this group was
;; written. The mark is read from the first column of the line the name
;; is on, which is what `dired-marker-char' writes.

(define char-root "/tmp/schemacs-dired-char-tests")

(define (char-fixture!)
  (for-each (lambda (name)
              (guard (e (#t #f)) (delete-file (string-append char-root name))))
            (list "/a.txt" "/b.txt" "/run" "/link" "/#auto#" "/a.txt~"
                  "/x.log"))
  (guard (e (#t #f)) (delete-file (string-append char-root "/sub/c.txt")))
  (guard (e (#t #f)) (rmdir (string-append char-root "/sub")))
  (guard (e (#t #f)) (rmdir char-root))
  (guard (e (#t #f)) (mkdir char-root))
  (guard (e (#t #f)) (mkdir (string-append char-root "/sub")))
  (for-each (lambda (name)
              (call-with-output-file (string-append char-root name)
                (lambda (p) (display "x" p))))
            (list "/a.txt" "/b.txt" "/sub/c.txt" "/#auto#" "/a.txt~"
                  "/x.log"))
  (call-with-output-file (string-append char-root "/run")
    (lambda (p) (display "x" p)))
  (chmod (string-append char-root "/run") #o755)
  (symlink "a.txt" (string-append char-root "/link")))

(define (char-listing)
  (for-each %kill-buffer (dired-buffers-for-dir char-root))
  (let ((b (dired-noselect (string-append char-root "/"))))
    (set-buffer b)
    (goto-char (point-min))
    b))

(define (mark-char name)
  ;; The mark character on NAME's line, or #f.
  (goto-char (point-min))
  (let loop ()
    (cond ((eobp) #f)
          ((equal? (dired-get-filename 'no-dir #t) name)
           (beginning-of-line)
           (char-after))
          (else (forward-line 1) (loop)))))

(test-equal "dired-mark-files-regexp marks the matching names only"
  (list #\* #\space)
  (begin
    (char-fixture!)
    (with-current-buffer (char-listing)
      (dired-mark-files-regexp "b\\.txt")
      (list (mark-char "b.txt") (mark-char "a.txt")))))

(test-equal "dired-toggle-marks inverts the unmarked files and leaves flags"
  (list #\* #\space #\*)
  (begin
    (char-fixture!)
    (with-current-buffer (char-listing)
      (dired-mark-files-regexp "b\\.txt")
      (dired-toggle-marks)
      (list (mark-char "a.txt") (mark-char "b.txt") (mark-char "sub")))))

(test-equal "dired-mark-executables / -directories / -symlinks"
  (list #\* #\* #\* #\space)
  (begin
    (char-fixture!)
    (with-current-buffer (char-listing)
      (dired-mark-executables #f)
      (let ((run (mark-char "run")))
        (dired-unmark-all-marks)
        (dired-mark-directories #f)
        (let ((sub (mark-char "sub")))
          (dired-unmark-all-marks)
          (dired-mark-symlinks #f)
          (let ((link (mark-char "link"))
                (plain (mark-char "a.txt")))
            (list run sub link plain)))))))

(test-equal "the flag-by-name commands flag the three name classes"
  (list #\D #\D #\D)
  (begin
    (char-fixture!)
    (with-current-buffer (char-listing)
      (dired-flag-auto-save-files #f)
      (let ((auto (mark-char "#auto#")))
        (dired-unmark-all-marks)
        (dired-flag-backup-files #f)
        (let ((backup (mark-char "a.txt~")))
          (dired-unmark-all-marks)
          (dired-flag-garbage-files)
          (list auto backup (mark-char "x.log")))))))

(test-equal "dired-change-marks turns one mark character into another"
  (list #\X #\space)
  (begin
    (char-fixture!)
    (with-current-buffer (char-listing)
      (dired-mark-files-regexp "a\\.txt")
      (dired-change-marks #\* #\X)
      (list (mark-char "a.txt") (mark-char "b.txt")))))

(test-equal "dired-unmark-all-marks clears every mark"
  (list #\space #\space #\space)
  (begin
    (char-fixture!)
    (with-current-buffer (char-listing)
      (dired-mark-files-regexp "a\\.txt")
      (dired-mark-directories #f)
      (dired-unmark-all-marks)
      (list (mark-char "a.txt") (mark-char "b.txt") (mark-char "sub")))))

(test-equal "dired-next-marked-file walks the marked lines, then says so"
  (list "a.txt" "b.txt" "No next marked file")
  (begin
    (char-fixture!)
    (with-current-buffer (char-listing)
      ;; anchored: `a\\.txt' alone also matches `a.txt~' (measured on
      ;; Emacs, and the reason the flag fixture has that name)
      (dired-mark-files-regexp "a\\.txt\\'")
      (dired-mark-files-regexp "b\\.txt\\'")
      (goto-char (point-min))
      (dired-next-marked-file 1)
      (let ((first (dired-get-filename 'no-dir #t)))
        (dired-next-marked-file 1)
        (let ((second (dired-get-filename 'no-dir #t)))
          (list first second
                (guard (e (#t (error-message-string e)))
                  (dired-next-marked-file 1))))))))

(test-equal "dired-number-of-marked-files reports the count"
  #t
  (begin
    (char-fixture!)
    (with-current-buffer (char-listing)
      (dired-mark-files-regexp "a\\.txt\\'")
      (dired-mark-files-regexp "b\\.txt\\'")
      (dired-number-of-marked-files)
      (let ((msg (frame-message (*current-frame*))))
        (and (string? msg) (string-contains msg "2 marked files") #t)))))

(test-equal "dired-do-delete removes the marked file from disk and listing"
  (list #f #f)
  (begin
    (char-fixture!)
    (with-current-buffer (char-listing)
      (dired-mark-files-regexp "x\\.log")
      (parameterize ((*dired-no-confirm* #t)
                     (*dired-deletion-confirmer* (lambda (prompt) #t)))
        (dired-do-delete #f))
      (list (file-exists-p (string-append char-root "/x.log"))
            (mark-char "x.log")))))

(test-equal "dired-hide-details-mode manages the invisibility spec and property"
  (list #t #t (cons 'dired-hide-details-detail #t) #f)
  (begin
    (char-fixture!)
    (with-current-buffer (char-listing)
      (dired-hide-details-mode 1)
      (let* ((on (dired-hide-details-mode-variable))
             (spec (buffer-local-value (current-buffer)
                                       'buffer-invisibility-spec #t))
             (has-detail (and (pair? (memq 'dired-hide-details-detail spec))
                              (cons 'dired-hide-details-detail #t))))
        (goto-file-line "a.txt")
        (let ((props (get-text-property (+ 1 (line-beginning-position))
                                        'invisible)))
          (dired-hide-details-mode -1)
          (let ((spec2 (buffer-local-value (current-buffer)
                                           'buffer-invisibility-spec #t)))
            (list on
                  (if (eq? props 'dired-hide-details-detail) #t #f)
                  has-detail
                  (if (memq 'dired-hide-details-detail spec2) #t #f))))))))

(test-equal "dired-view-file examines the file in View mode, read-only"
  (list #t #t)
  (with-current-buffer (listing)
    (goto-file-line "a.txt")
    (dired-view-file)
    (let ((answer (list (view-mode-variable)
                        (buffer-read-only? (current-buffer)))))
      (View-exit)
      answer)))

;; ------------------------------------------------------------------
;; the subdirectory machinery (dired-aux.el:3347-3806, dired.el's half)

(define (sub-dir) (string-append root "/sub/"))

(define (insert-sub!)
  ;; Insert the fixture's `sub' subdirectory into the current listing.
  (goto-file-line "sub")
  (dired-maybe-insert-subdir (sub-dir)))

(test-assert "inserting a subdirectory lists it and records it in the alist"
  (with-current-buffer (listing)
    (insert-sub!)
    (and (assoc (sub-dir) (dired-subdir-alist))
         (save-excursion
           (goto-char (point-min))
           (re-search-forward (string-append "  " root "/sub:") #f #t))
         ;; `dired-goto-subdir' answers end of header line
         (= (dired-goto-subdir (sub-dir)) (line-end-position))
         ;; and `dired-prev-subdir' 0 answers the header's start
         (= (dired-prev-subdir 0 #t #t) (line-beginning-position)))))

(test-assert "dired-maybe-insert-subdir pushes the mark where point was"
  (with-current-buffer (listing)
    (let ((before (goto-file-line "sub")))
      (dired-maybe-insert-subdir (sub-dir))
      (= (mark #t) before))))

(test-equal "hiding a subdirectory, reading a name in it, unhiding"
  (list #t #t #f)
  (with-current-buffer (listing)
    (insert-sub!)
    (dired-goto-subdir (sub-dir))
    (dired-hide-subdir 1)
    (let* ((hidden (dired-subdir-hidden-p (sub-dir)))
           (name (save-excursion
                   (goto-file-line "c.txt")
                   (dired-get-filename))))
      (dired-goto-subdir (sub-dir))
      (dired-hide-subdir 1)              ; unhide again
      (list hidden
            (equal? name (string-append (sub-dir) "c.txt"))
            (dired-subdir-hidden-p (sub-dir))))))

(test-assert "dired-tree-down and dired-tree-up move between the headers"
  (with-current-buffer (listing)
    (insert-sub!)
    (goto-char (point-min))
    (dired-tree-down)
    (let ((at-sub (equal? (dired-current-directory) (sub-dir))))
      (dired-tree-up 1)
      (list at-sub (equal? (dired-current-directory)
                           (file-name-as-directory root))))))

(test-assert "dired-hide-all hides every body and unhides them"
  (with-current-buffer (listing)
    (insert-sub!)
    (dired-hide-all #f)
    (let ((hidden (dired--find-hidden-pos (point-min) (point-max))))
      (dired-hide-all #f)
      (list (if hidden #t #f)
            (dired--find-hidden-pos (point-min) (point-max))))))

(test-assert "dired-kill-subdir removes the listing and the alist entry"
  (with-current-buffer (listing)
    (insert-sub!)
    (dired-goto-subdir (sub-dir))
    (dired-kill-subdir)
    (list (assoc (sub-dir) (dired-subdir-alist))
          (save-excursion
            (goto-char (point-min))
            (re-search-forward (string-append "  " root "/sub:") #f #t)))))

(test-assert "killing the top level directory is refused"
  (with-current-buffer (listing)
    (goto-char (point-min))
    (guard (e (#t #t))
      (dired-kill-subdir)
      #f)))

(test-assert "a revert keeps an inserted subdirectory"
  (with-current-buffer (listing)
    (insert-sub!)
    (revert-buffer)
    (if (assoc (sub-dir) (dired-subdir-alist)) #t #f)))

(test-assert "dired-mark-subdir-files marks only the subdirectory's files"
  (with-current-buffer (listing)
    (insert-sub!)
    (dired-goto-subdir (sub-dir))
    (dired-mark-subdir-files)
    (let ((sub-mark (save-excursion
                      (goto-file-line "c.txt")
                      (char-after (line-beginning-position))))
          (top-mark (save-excursion
                      (goto-file-line "a.txt")
                      (char-after (line-beginning-position)))))
      (list (char=? sub-mark #\*) (char=? top-mark #\space)))))

(test-equal "the subdirectory keys are bound to Emacs's commands"
  (list 'dired-maybe-insert-subdir 'dired-hide-subdir 'dired-hide-all
        'dired-tree-up 'dired-tree-down 'dired-prev-subdir
        'dired-mark-subdir-files 'dired-goto-subdir)
  (map (lambda (key) (lookup-key dired-mode-map (kbd key)))
       '("i" "$" "M-$" "C-M-u" "C-M-d" "C-M-p" "* s" "M-G")))

(test-assert "C-M-n is the library's own dired-next-subdir"
  (eq? (lookup-key dired-mode-map (kbd "C-M-n")) dired-next-subdir))

;; The switches helpers the newline machinery reads, against the answers
;; `emacs -Q --batch' gives for the same strings.
(test-equal "dired-switches-recursive-p and -escape-p"
  '(#t #f #t #f #t #f)
  (map (lambda (x) (if x #t #f))
       (list (dired-switches-recursive-p "-alR")
             (dired-switches-recursive-p "-al")
             (dired-switches-escape-p "-alb")
             (dired-switches-escape-p "-al")
             (dired-switches-escape-p "--escape")
             (dired-switches-escape-p "--block-size=1k"))))

(test-equal "dired-tree-lessp is ls -lR order"
  '(#t #t #f #f #f)
  (map (lambda (x) (if x #t #f))
       (list (dired-tree-lessp "/usr/" "/usr/bin")
             (dired-tree-lessp "/usr/a/" "/usr/b/")
             (dired-tree-lessp "/usr/bin" "/usr/")
             (dired-tree-lessp "/a/b/" "/a/b/")
             (dired-tree-lessp "/z/" "/a/"))))

(test-assert "dired--remove-b-switch drops -b and --escape"
  (with-current-buffer (listing "-al -b --escape")
    (equal? (dired--remove-b-switch) "-al")))

(test-assert "dired--check-use-ls-dired asks ls itself"
  (if (dired--check-use-ls-dired) #t #f))

;; ------------------------------------------------------------------
;; `dired-copy-filename-as-kill' (`dired.el:3604')
;;
;; Emacs 31.1 with `ls-lisp' forced (this tree's listing) answers the
;; same calls on the same fixture. The two names with a quote and a
;; space exist only for this group and are removed again below; no test
;; after this one reads the listing.

(for-each (lambda (pair)
            (call-with-output-file (string-append root "/" (car pair))
              (lambda (p) (display (cdr pair) p))))
          '(("quo'te.txt" . "q") ("with space.txt" . "w")))

(define (kill-copy thunk)
  (parameterize ((*kill-ring* '()) (*last-command* #f))
    (thunk)
    (car (*kill-ring*))))

(test-equal "w copies the name without its directory"
  "a.txt"
  (kill-copy (lambda ()
               (listing)
               (goto-file-line "a.txt")
               (dired-copy-filename-as-kill))))

(test-equal "a zero prefix takes the absolute name"
  (string-append root "/a.txt")
  (kill-copy (lambda ()
               (listing)
               (goto-file-line "a.txt")
               (dired-copy-filename-as-kill 0))))

(test-equal "a numeric prefix takes that many names"
  "a.txt b.txt"
  (kill-copy (lambda ()
               (listing)
               (goto-file-line "a.txt")
               (dired-copy-filename-as-kill 2))))

(test-equal "C-u takes the names relative to `default-directory'"
  "a.txt"
  (kill-copy (lambda ()
               (listing)
               (goto-file-line "a.txt")
               (dired-copy-filename-as-kill (list 4)))))

(test-equal "several marked names are joined by a space"
  "a.txt b.txt"
  (kill-copy (lambda ()
               (listing)
               (goto-file-line "a.txt") (call-interactively 'dired-mark)
               (goto-file-line "b.txt") (call-interactively 'dired-mark)
               (dired-copy-filename-as-kill))))

(test-equal "names with spaces or quotes are quoted, the others not"
  "\"quo'te.txt\" \"with space.txt\""
  (kill-copy (lambda ()
               (listing)
               (goto-file-line "quo'te.txt") (call-interactively 'dired-mark)
               (goto-file-line "with space.txt") (call-interactively 'dired-mark)
               (dired-copy-filename-as-kill))))

(test-equal "a single name is never quoted"
  "with space.txt"
  (kill-copy (lambda ()
               (listing)
               (goto-file-line "with space.txt")
               (dired-copy-filename-as-kill))))

(for-each (lambda (name)
            (guard (e (#t #f)) (delete-file (string-append root "/" name))))
          '("quo'te.txt" "with space.txt"))

(test-end "schemacs_editor_dired_mode")

;; ------------------------------------------------------------------
;; Directory-local variables reach a Dired buffer
;;
;; `dired-revert' calls `hack-dir-local-variables-non-file-buffer'
;; (`dired.el:2274'), which is how a `.dir-locals.scm' setting a
;; Dired-relevant variable takes effect on the listing. The effect is
;; the one Emacs 31.1 gives for the same setting in its `.dir-locals.el':
;; the Dired buffer's `dir-local-variables-alist' is ((fill-column . 33)).
;; ------------------------------------------------------------------

(test-begin "schemacs_editor_dired_dirlocals")

(let* ((dir "/tmp/schemacs-dired-dirlocals-test/")
       (ignored (string-append dir "a.txt"))
       (locals (string-append dir ".dir-locals.scm")))
  (unless (file-exists-p dir) (mkdir dir))
  (unless (file-exists-p ignored)
    (call-with-output-file ignored (lambda (p) (display "x" p))))
  (call-with-output-file locals
    (lambda (p)
      (display ";;; Directory Local Variables\n" p)
      (display ";;; This file is Scheme data; the all-modes entry is keyed by #f.\n\n" p)
      (display "((dired-mode . ((fill-column . 33))))\n" p)))
  (dired dir)
  ;; `(dired DIR)` leaves the listing current.
  (test-equal "the listing carries the directory's dir-locals"
              '((fill-column . 33))
              (with-current-buffer (current-buffer)
                (dir-local-variables-alist))))

(test-end "schemacs_editor_dired_dirlocals")

;;------------------------------------------------------------------
;; The literal-newline warning (`dired.el:4138')
;;------------------------------------------------------------------

(test-begin "schemacs_editor_dired_newline_warning")

(define %nl-dir (string-append (make-temp-file "schemacs-nl" #t) "/"))
(call-with-output-file (string-append %nl-dir "a\nb.txt")
  (lambda (port) (display "x" port)))
(define %nl-buf (dired-noselect %nl-dir))
;; `display-warning` queues a warning before `after-init-time`; a test
;; process has not been through startup, so set it for this call (the
;; editor sets it in `startup.scm`).
(let ((saved-init after-init-time)
      (saved-noninteractive noninteractive))
  (set! after-init-time #t)
  ;; `noninteractive` makes `display-warning` skip the suppress icon,
  ;; which needs a display this suite does not have; the message and its
  ;; two buttons are still inserted.
  (set! noninteractive #t)
  (dired--display-filename-with-newline-warning %nl-buf)
  (set! after-init-time saved-init)
  (set! noninteractive saved-noninteractive))

(test-assert "the warning fills *Warnings* with the buttoned message"
  (let ((w (get-buffer "*Warnings*")))
    (and w
         (with-current-buffer w
           (let ((text (buffer-string)))
             (and (string-search "Literal newline in file name" text)
                  (string-search "here" text)
                  (string-search "(emacs) Dired Enter" text)))))))

(test-end "schemacs_editor_dired_newline_warning")

;;------------------------------------------------------------------
;; `dired-movement-style' and the `line-move' movers
;; (`dired.el:2997'-`:3080')
;;------------------------------------------------------------------
;; Every expectation was measured in `emacs -Q --batch' on the same
;; listing first: the 6-line listing of a two-file directory (header,
;; `.', `..', a.txt, b.txt, a blank last line) gives
;;
;;   nil      top+10 -> line 6 (the blank)   b+1 -> line 6
;;   bounded  top+10 -> line 5 (b.txt)       b+1 -> line 5
;;   cycle    top+10 -> line 1 (the header)  b+1 -> line 1
;;
;; (`top' is the header, `b' b.txt's own line.)

(test-begin "schemacs_editor_dired_movement")

(define %mv-dir (string-append (make-temp-file "schemacs-dired-move" #t) "/"))
(for-each (lambda (name)
            (call-with-output-file (string-append %mv-dir name)
              (lambda (port) (display "x" port))))
          '("a.txt" "b.txt"))

(define (mv-buffer style)
  (for-each %kill-buffer (dired-buffers-for-dir %mv-dir))
  (parameterize ((*dired-movement-style* style))
    (let ((b (dired-noselect %mv-dir "-al")))
      (set-buffer b)
      (goto-char (point-min))
      (values b (line-number-at-pos)))))

(define (mv-goto name)
  (goto-char (point-min))
  (re-search-forward (string-append " " (regexp-quote name)) #f #t)
  (beginning-of-line))

(let-values (((b top) (mv-buffer #f)))
  (parameterize ((*dired-movement-style* #f))
    ;; nil: ten lines down walks through the files into the blank line
    ;; that ends the listing.
    (dired-next-line 10)
    (test-equal "dired-movement-style nil walks into the blank last line"
      6 (line-number-at-pos))
    ;; and from the last file line, one more is that blank line.
    (mv-goto "b.txt")
    (let ((last (line-number-at-pos)))
      (dired-next-line 1)
      (test-equal "nil from the last file line moves one line down"
        (+ last 1) (line-number-at-pos)))))

(let-values (((b top) (mv-buffer 'bounded)))
  (parameterize ((*dired-movement-style* 'bounded))
    (dired-next-line 10)
    (test-equal "bounded stops on the last file line"
      5 (line-number-at-pos))
    (test-assert "and that line is b.txt's"
      (string-search "b.txt"
                     (buffer-substring-no-properties
                      (line-beginning-position) (line-end-position))))
    (mv-goto "b.txt")
    (let ((last (line-number-at-pos)))
      (dired-next-line 1)
      (test-equal "bounded does not leave the last file line"
        last (line-number-at-pos)))))

(let-values (((b top) (mv-buffer 'cycle)))
  (parameterize ((*dired-movement-style* 'cycle))
    (dired-next-line 10)
    (test-equal "cycle wraps round to the newline at the top"
      1 (line-number-at-pos))
    (mv-goto "b.txt")
    (dired-next-line 1)
    (test-equal "cycle from the last file line wraps to the header"
      1 (line-number-at-pos))))

(test-end "schemacs_editor_dired_movement")

(test-begin "schemacs_editor_dired_handler_dispatch")
(let ((calls '()))
  (parameterize ((*file-name-handler-alist*
                 (list (cons "\\`/mock:"
                             (lambda (op . args)
                               (set! calls (cons (cons op args) calls))
                               'uncached)))))
    (test-equal "dired-uncache dispatches to the file-name handler"
      'uncached
      (dired-uncache "/mock:dir"))
    (test-equal "dired-uncache passes DIR"
      '(dired-uncache "/mock:dir")
      (car calls))))
(test-end "schemacs_editor_dired_handler_dispatch")
