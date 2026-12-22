(import
 (scheme base)
 (scheme char)
 (only (guile) chmod delete-file mkdir rmdir setvbuf stat stat:ino
       stat:mtime symlink)
 (only (rnrs io ports) get-string-all)
 (only (oop goops) make)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (srfi srfi-13) string-prefix?)
 (only (schemacs search) string-match match-beginning match-end search-forward)
 (only (schemacs dispnew) current-display)
 (only (schemacs test-display) <test-display> set!test-display-script)
 (only (schemacs frame) new-frame *current-frame* *current-buffer*)
 (only (schemacs subr) error-message-string)
 (only (schemacs command) call-interactively)
 (only (schemacs buffer) get-buffer-create set-buffer with-current-buffer
       %kill-buffer buffer-file-name current-buffer)
 (only (schemacs editfns)
       buffer-string buffer-substring eobp forward-line goto-char
       line-end-position point point-min save-excursion char-after
       *message-function*)
 (only (schemacs simple) beginning-of-line end-of-line)
 (only (schemacs fileio) file-modes set-file-times file-exists-p
       file-directory-p file-symlink-p file-name-nondirectory)
 (only (schemacs files) delete-directory find-file-noselect expand-file-name
       get-file-buffer)
 (only (schemacs diredc) file-attributes file-attribute-modification-time
       directory-files)
 (only (schemacs indentc) current-column)
 (only (schemacs minibuffer) format-prompt)
 (only (schemacs timefns) time-less-p)
 (only (schemacs dired)
       dired-noselect dired-get-filename dired-buffers-for-dir
       dired-move-to-filename set!dired-switches-alist!
       dired-switches-alist dired-guess-shell-alist-user
       dired-recursive-copies dired-keep-marker-copy
       *dired-no-confirm*)
 (only (schemacs dired-aux)
       dired--star-or-qmark-p dired-isolated-string-re
       dired-bunch-files dired-shell-stuff-it
       dired-mark-prefix dired-mark-postfix dired-mark-separator
       *dired-create-files-failures*
       dired-do-redisplay dired-do-chmod dired-do-touch
       dired-add-file dired-remove-file dired-relist-entry
       dired-goto-subdir dired-reset-subdir-switches
       dired-guess-default shell-command-guess
       dired-guess-shell-command dired-do-shell-command
       dired-do-print
       dired-do-open *shell-command-guess-open*
       dired-compress-file dired-do-compress dired-do-compress-to
       dired-show-file-type
       dired-clean-directory
       dired-copy-file dired-copy-file-recursive dired-rename-file
       dired-create-directory dired-create-empty-file
       dired-make-relative-symlink dired-do-copy dired-do-rename
       dired-do-symlink dired-do-hardlink dired-do-relsymlink
       dired-upcase dired-downcase dired-do-rename-regexp
       dired-do-copy-regexp
       dired-do-search dired-do-query-replace-regexp
       dired-do-find-regexp dired-do-find-regexp-and-replace
       *vc-responsible-backend-function*))

;; `dired-aux.el`'s machinery, before its commands: the `*`/`?`
;; substitution predicates, `dired-bunch-files`, and
;; `dired-shell-stuff-it`. Every expectation is what Emacs 31.1 answers
;; for the same call.

(setvbuf (current-output-port) 'none)

(test-begin "schemacs_editor_dired_aux")

;; ------------------------------------------------------------------
;; `dired--star-or-qmark-p` (`dired-aux.el:62`)

(test-equal "star-or-qmark finds an isolated mark by its group"
  '(4 2 1 0)
  (list (dired--star-or-qmark-p "echo *" "*" 'keep)
        (dired--star-or-qmark-p "x `?` y" #f 'keep)
        (dired--star-or-qmark-p "a`?`b" #f 'keep)
        (dired--star-or-qmark-p "? x" "?" 'keep)))

(test-equal "and refuses one inside a word"
  (list #f #f)
  (list (dired--star-or-qmark-p "echo a*b" "*" 'keep)
        (dired--star-or-qmark-p "a?b" "?" 'keep)))

(test-equal "the isolated regexp has the C's three groups"
  '(4 5 6)
  (let ((re (dired-isolated-string-re "\\*")))
    ;; `(string-match RE "echo *")` answers the position of the whole
    ;; match; group 2 is the star itself and group 3 the following
    ;; blank-or-end, which is empty at the end of the string.
    (string-match re "echo *")
    (list (match-beginning 0) (match-beginning 2) (match-end 2))))

;; ------------------------------------------------------------------
;; `dired-bunch-files` (`dired-aux.el:587`)
;;
;; Each file costs `(string-length file) + 3` against MAX; a batch is
;; flushed when the next file would not fit. Emacs 31.1 answers the four
;; one-file batches below for MAX 10 - 6, 6, 6 and 7 characters.

(test-equal "dired-bunch-files splits by the C's length arithmetic"
  '(("pre" "aaa") ("pre" "bbb") ("pre" "ccc") ("pre" "dddd"))
  (let ((out '()))
    (dired-bunch-files 10
                       (lambda args
                         (set! out (cons args out))
                         '())
                       (list "pre")
                       (list "aaa" "bbb" "ccc" "dddd"))
    (reverse out)))

(test-equal "and puts the original list back as it was"
  '("aaa" "bbb" "ccc" "dddd")
  (let ((files (list "aaa" "bbb" "ccc" "dddd")))
    (dired-bunch-files 100 (lambda args '()) '() files)
    files))

;; ------------------------------------------------------------------
;; `dired-shell-stuff-it` (`dired-aux.el:931`)
;;
;; Emacs 31.1's answers for the same six calls (measured with
;; `(require 'dired-aux)` in `emacs -Q --batch`).

(test-equal "the shell command's six shapes are Emacs's"
  '("echo a.txt b.txt"
    "echo a.txt; echo b.txt"
    "echo a b & wait& "
    "echo a; echo b"
    "echo ./-x b"
    "echo a\\ b")
  (list (dired-shell-stuff-it "echo *" (list "a.txt" "b.txt") #f)
        (dired-shell-stuff-it "echo ?" (list "a.txt" "b.txt") #t)
        (dired-shell-stuff-it "echo * &" (list "a" "b") #f)
        (dired-shell-stuff-it "echo ? ;" (list "a" "b") #t)
        (dired-shell-stuff-it "echo" (list "-x" "b") #f)
        (dired-shell-stuff-it "echo `?`" (list "a b") #t)))

(test-equal "the mark prefix, postfix and separator are the C's three"
  (list "" "" " ")
  (list dired-mark-prefix dired-mark-postfix dired-mark-separator))

(test-equal "dired-create-files-failures starts empty"
  '()
  (*dired-create-files-failures*))

;; ------------------------------------------------------------------
;; the commands: relisting, adding, the chmod family and `dired-goto-subdir'
;; (2026-11-30)
;;
;; The reads are driven the way the editor does it: a `<test-display>'
;; scripts the keys and the prompt's `recursive-edit' takes them. Every
;; expectation is what Emacs 31.1 answers for the same fixture - for the
;; listing lines, Emacs with `ls-lisp' (this tree lists with ls-lisp
;; everywhere), whose relisted line is the one `dired-align-file' pads
;; to the surrounding columns.

(define aux-root "/tmp/schemacs-dired-aux-tests")

(define (aux-path name) (string-append aux-root "/" name))

(define (aux-fixture!)
  ;; Remove everything the suite may have made - the backup versions of
  ;; the clean-directory test included, and any directory the
  ;; copy/rename tests left behind - so a second run starts clean.
  (guard (e (#t #f))
    (for-each (lambda (name)
                (unless (member name '("." ".."))
                  (let ((path (aux-path name)))
                    (guard (e (#t #f))
                      (if (file-directory-p path)
                          (delete-directory path #t)
                          (delete-file path))))))
              (directory-files aux-root)))
  (guard (e (#t #f)) (rmdir aux-root))
  (mkdir aux-root)
  (call-with-output-file (aux-path "a.txt")
    (lambda (p) (display "a" p)))
  (call-with-output-file (aux-path "b.txt")
    (lambda (p) (display "bb" p)))
  (chmod (aux-path "a.txt") #o644))

(define (aux-listing)
  (for-each %kill-buffer (dired-buffers-for-dir aux-root))
  (let ((b (dired-noselect (string-append aux-root "/"))))
    (set-buffer b)
    b))

(define (aux-find-line name)
  ;; Point at the beginning of NAME's line; #f when there is none.
  (goto-char (point-min))
  (let loop ()
    (cond ((eobp) #f)
          ((equal? (dired-get-filename 'no-dir #t) name) (beginning-of-line))
          (else (forward-line 1) (loop)))))

(define (aux-line-text)
  (buffer-substring (point) (line-end-position)))

(define (aux-filename-column name)
  (aux-find-line name)
  (dired-move-to-filename)
  (current-column))

(define aux-display (make <test-display>))
(current-display aux-display)
(*current-frame* (new-frame (get-buffer-create "dired-aux-tests") 24 80))
(*current-buffer* #f)

(test-equal "format-prompt fills FORMAT-ARGS with Emacs's `format`"
  '("Change Timestamp of %s to (default now): "
    "Change Group of %s to: "
    "plain: ")
  (list (format-prompt "Change %s of %%s to" "now" "Timestamp")
        (format-prompt "Change %s of %%s to" #f "Group")
        (format-prompt "plain" #f)))

(test-equal "dired-do-redisplay relists the line that changed on disk"
  '(#t #t)
  (begin
    (aux-fixture!)
    (with-current-buffer (aux-listing)
      (aux-find-line "a.txt")
      (chmod (aux-path "a.txt") #o600)
      (dired-do-redisplay)
      (aux-find-line "a.txt")
      (list (string-prefix? "  -rw-------" (aux-line-text))
            ;; `dired-align-file` pads the single-line fields out to the
            ;; neighbouring line's columns.
            (= (aux-filename-column "a.txt")
               (aux-filename-column "b.txt"))))))

(test-equal "dired-do-chmod reads a mode and applies it to the file"
  '(#o600 #t)
  (begin
    (aux-fixture!)
    (with-current-buffer (aux-listing)
      (aux-find-line "a.txt")
      (set!test-display-script aux-display (list 54 48 48 13)) ; "600" RET
      (dired-do-chmod)
      (list (logand #o777 (file-modes (aux-path "a.txt")))
            (begin (aux-find-line "a.txt")
                   (string-prefix? "  -rw-------" (aux-line-text)))))))

(test-assert "dired-do-touch with RET accepts the default time (a plain touch)"
  (begin
    (aux-fixture!)
    (set-file-times (aux-path "a.txt") (cons 1000000 1)) ; 1970
    (with-current-buffer (aux-listing)
      (aux-find-line "a.txt")
      (set!test-display-script aux-display (list 13))    ; RET
      (dired-do-touch)
      (time-less-p (cons 1000000 1)
                   (file-attribute-modification-time
                    (file-attributes (aux-path "a.txt")))))))

(test-equal "dired-add-file adds the line; dired-remove-file takes it away"
  '(#t #t #t)
  (begin
    (aux-fixture!)
    (with-current-buffer (aux-listing)
      ;; The file is made *after* the listing, so the only line for it is
      ;; the one `dired-add-file` inserts - a file made before it would
      ;; already be in the listing and the entry would be a duplicate.
      (call-with-output-file (aux-path "c.txt")
        (lambda (p) (display "ccc" p)))
      (let ((added (dired-add-file (aux-path "c.txt"))))
        (list (and (pair? added)
                   (string-prefix? "  -rw"
                                   (begin (aux-find-line "c.txt")
                                          (aux-line-text))))
              (begin (dired-remove-file (aux-path "c.txt"))
                     (not (aux-find-line "c.txt")))
              (dired-relist-entry (aux-path "a.txt")))))))

(test-equal "dired-goto-subdir answers the header's line end, and nil otherwise"
  '(#t #f)
  (begin
    (aux-fixture!)
    (with-current-buffer (aux-listing)
      (let ((expected (save-excursion
                        (goto-char (point-min))
                        (end-of-line)
                        (point))))
        (list (= (or (dired-goto-subdir (string-append aux-root "/")) -1)
                 expected)
              (dired-goto-subdir (string-append aux-root "/notinserted/")))))))

(test-equal "dired-reset-subdir-switches clears the alist and reverts"
  '(#t #f #t)
  (begin
    (aux-fixture!)
    (with-current-buffer (aux-listing)
      (set!dired-switches-alist! '(("x" . "-l")))
      (call-with-output-file (aux-path "c.txt")
        (lambda (p) (display "ccc" p)))
      (let ((value (dired-reset-subdir-switches)))
        (list (null? (dired-switches-alist))
              value
              (and (aux-find-line "c.txt") #t))))))

;; ------------------------------------------------------------------
;; the guess tables and the shell/open commands (2026-11-30)
;;
;; Every expectation is Emacs 31.1's answer for the same name (the
;; `tar'/'man'/`.patch' rows measured with `(require 'dired-aux)`), and
;; the vc and man seams stand in for the unported packages: the patch
;; row pins both arms of the C's `ignore-errors` and the man row the
;; measured `man-db` answer.

(define (aux-keys text)
  (append (map char->integer (string->list text)) (list 13)))

(test-equal "dired-guess-default guesses as Emacs 31.1 does"
  (list '("tar xvf" "mkdir /tmp/foo; tar -C /tmp/foo -xvf" "tar tvf")
        '("tar zxvf" "mkdir /tmp/foo.tar; tar -C /tmp/foo.tar -zxvf"
          "gunzip -q" "tar ztvf")
        "man -l"
        '()
        "cat * | patch"
        "cat * | git apply")
  (list (dired-guess-default '("/tmp/foo.tar"))
        (dired-guess-default '("/tmp/foo.tar.gz"))
        (dired-guess-default '("/tmp/foo.1"))
        (dired-guess-default '("/tmp/a.txt"))
        (parameterize ((*vc-responsible-backend-function* #f))
          (dired-guess-default '("/tmp/foo.patch")))
        (parameterize ((*vc-responsible-backend-function*
                        (lambda (dir) 'Git)))
          (dired-guess-default '("/tmp/foo.patch")))))

(test-equal "shell-command-guess puts the user's guesses first"
  (list '("tar xvf" "mkdir /tmp/foo; tar -C /tmp/foo -xvf" "tar tvf")
        '()
        '("mine" "tar xvf" "mkdir /tmp/foo; tar -C /tmp/foo -xvf"
          "tar tvf")
        '("cat" "less"))
  (list (shell-command-guess '("/tmp/foo.tar"))
        (shell-command-guess '("/tmp/a.txt"))
        (parameterize ((dired-guess-shell-alist-user
                        '(("\\.tar\\'" "mine"))))
          (shell-command-guess '("/tmp/foo.tar")))
        (parameterize ((dired-guess-shell-alist-user
                        '(("\\.txt\\'" "cat" "less"))))
          (shell-command-guess '("/tmp/a.txt")))))

(test-equal "dired-guess-shell-command returns the typed command, else the guess"
  (list "touch ./x" "tar xvf")
  (begin
    (aux-fixture!)
    (with-current-buffer (aux-listing)
      (set!test-display-script aux-display (aux-keys "touch ./x"))
      (let ((typed (dired-guess-shell-command
                    "! on a.txt: " (list (aux-path "a.txt")))))
        ;; A .tar has three guesses: the prompt carries "[tar xvf]" and
        ;; an empty answer returns it, as Emacs's `(equal val "")' rule.
        (set!test-display-script aux-display (list 13))
        (let ((guessed (dired-guess-shell-command
                        "! on foo.tar: " (list "/tmp/foo.tar"))))
          (list typed guessed))))))

;; ------------------------------------------------------------------
;; `dired-do-print` (`dired-aux.el:628')

;; The prompt's INITIAL is `lpr-command' plus the switches, so `C-a
;; C-k' in the script clears it and "touch" becomes the command that
;; `dired-shell-stuff-it' runs on the marked file. (`touch' rather than
;; the default `lpr', which would really spool.)
(test-assert "dired-do-print runs the entered command on the marked file"
  (begin
    (aux-fixture!)
    (set-file-times (aux-path "a.txt") (cons 1000000 1)) ; 1970
    (with-current-buffer (aux-listing)
      (aux-find-line "a.txt")
      (call-interactively 'dired-mark)
      ;; `aux-type-target` is defined further down the file and this
      ;; top-level test runs before it; the script is the same one -
      ;; C-a (1), C-k (11), the text, RET (13).
      (set!test-display-script aux-display
                               (append (list 1 11)
                                       (map char->integer (string->list "touch"))
                                       (list 13)))
      (dired-do-print)
      (time-less-p (cons 1000000 1)
                   (file-attribute-modification-time
                    (file-attributes (aux-path "a.txt")))))))

(test-assert "dired-do-shell-command runs the command on the file"
  (begin
    (aux-fixture!)
    (set-file-times (aux-path "a.txt") (cons 1000000 1)) ; 1970
    (with-current-buffer (aux-listing)
      (dired-do-shell-command "touch" #f (list (aux-path "a.txt")))
      (time-less-p (cons 1000000 1)
                   (file-attribute-modification-time
                    (file-attributes (aux-path "a.txt")))))))

(test-assert "dired-do-open runs the `open' command on the file"
  (begin
    (aux-fixture!)
    (set-file-times (aux-path "a.txt") (cons 1000000 1)) ; 1970
    (with-current-buffer (aux-listing)
      (aux-find-line "a.txt")
      (parameterize ((*shell-command-guess-open* "touch"))
        (dired-do-open #f))
      (time-less-p (cons 1000000 1)
                   (file-attribute-modification-time
                    (file-attributes (aux-path "a.txt")))))))

(test-equal "dired-clean-directory flags the middle backup versions"
  '(#f #f #t #t #f #f)
  (begin
    (aux-fixture!)
    (for-each (lambda (i)
                (call-with-output-file
                    (aux-path (string-append "a.txt.~"
                                             (number->string i) "~"))
                  (lambda (p) (display "v" p))))
              '(1 2 3 4 5 6))
    (with-current-buffer (aux-listing)
      (dired-clean-directory #f)
      ;; Emacs 31.1 with the same seven files and the defaults (keep two
      ;; old, two new) flags `~3~' and `~4~' - the middle two.
      (map (lambda (i)
             (begin
               (aux-find-line (string-append "a.txt.~"
                                             (number->string i) "~"))
               (eqv? (char-after (point)) #\D)))
           '(1 2 3 4 5 6)))))

;; ------------------------------------------------------------------
;; the copy/rename/symlink cluster (2026-11-30)
;;
;; `dired-create-files` and the commands over it (`dired-aux.el:2239`-
;; `:3380'). The reads are scripted on the same `<test-display>` the
;; other command tests use: C-a C-k clears `read-file-name`'s prefill,
;; then the absolute name and RET. `dired-query`'s answer is a single
;; scripted `y'.

(define (aux-keys string)
  (map char->integer (string->list string)))

(define (aux-type-target path)
  ;; C-a (1), C-k (11), PATH, RET (13).
  (set!test-display-script aux-display
                           (append (list 1 11) (aux-keys path) (list 13))))

(test-equal "dired-copy-file copies the file's contents"
  "a"
  (begin
    (aux-fixture!)
    (with-current-buffer (aux-listing)
      (dired-copy-file (aux-path "a.txt") (aux-path "c.txt") #t))
    (call-with-input-file (aux-path "c.txt") get-string-all)))

(test-assert "dired-copy-file keeps the modification time (dired-copy-preserve-time)"
  (begin
    (aux-fixture!)
    (set-file-times (aux-path "a.txt") (cons 1000000 1))
    (dired-copy-file (aux-path "a.txt") (aux-path "t.txt") #t)
    (= 1000000 (stat:mtime (stat (aux-path "t.txt"))))))

(test-equal "dired-copy-file-recursive copies a directory when told to"
  #t
  (begin
    (aux-fixture!)
    (mkdir (aux-path "sub"))
    (call-with-output-file (aux-path "sub/x.txt")
      (lambda (p) (display "x" p)))
    (parameterize ((dired-recursive-copies 'always))
      (dired-copy-file (aux-path "sub") (aux-path "sub2") #t))
    (file-exists-p (aux-path "sub2/x.txt"))))

(test-equal "dired-rename-file renames the visiting buffer's file"
  (list #t #f (expand-file-name "renamed.txt" aux-root))
  (begin
    (aux-fixture!)
    (let ((b (find-file-noselect (aux-path "a.txt"))))
      (dired-rename-file (aux-path "a.txt") (aux-path "renamed.txt") #t)
      (let ((v (list (file-exists-p (aux-path "renamed.txt"))
                     (file-exists-p (aux-path "a.txt"))
                     (buffer-file-name b))))
        (%kill-buffer b)
        v))))

(test-equal "dired-create-directory makes parents and lists the topmost one"
  (list #t #t)
  (begin
    (aux-fixture!)
    (with-current-buffer (aux-listing)
      (dired-create-directory (aux-path "sub/deep"))
      (list (file-exists-p (aux-path "sub/deep"))
            (and (aux-find-line "sub") #t)))))

(test-equal "dired-create-empty-file creates the file and its listing entry"
  (list #t #t 0)
  (begin
    (aux-fixture!)
    (with-current-buffer (aux-listing)
      (dired-create-empty-file (aux-path "empty.txt"))
      (list (file-exists-p (aux-path "empty.txt"))
            (and (aux-find-line "empty.txt") #t)
            (stat:size (stat (aux-path "empty.txt")))))))

(test-equal "dired-make-relative-symlink makes the target Emacs makes"
  "../../tex/bin/foo"
  (begin
    (aux-fixture!)
    (for-each (lambda (d) (mkdir (aux-path d)))
              '("vol" "vol/tex" "vol/tex/bin" "vol/local" "vol/local/bin"))
    (call-with-output-file (aux-path "vol/tex/bin/foo")
      (lambda (p) (display "x" p)))
    (dired-make-relative-symlink (aux-path "vol/tex/bin/foo")
                                 (aux-path "vol/local/bin/foo") #t)
    (file-symlink-p (aux-path "vol/local/bin/foo"))))

(test-equal "dired-do-copy copies the marked file and marks the copy C"
  (list "a" #\C)
  (begin
    (aux-fixture!)
    (with-current-buffer (aux-listing)
      (aux-find-line "a.txt")
      (call-interactively 'dired-mark)
      (aux-type-target (aux-path "copied.txt"))
      (dired-do-copy)
      (list (call-with-input-file (aux-path "copied.txt") get-string-all)
            (begin (aux-find-line "copied.txt") (char-after (point)))))))

(test-equal "dired-do-rename moves the marked file and keeps its mark"
  (list #t #f #\*)
  (begin
    (aux-fixture!)
    (with-current-buffer (aux-listing)
      (aux-find-line "a.txt")
      (call-interactively 'dired-mark)
      (aux-type-target (aux-path "gone.txt"))
      (dired-do-rename)
      (list (file-exists-p (aux-path "gone.txt"))
            (file-exists-p (aux-path "a.txt"))
            (begin (aux-find-line "gone.txt") (char-after (point)))))))

(test-equal "dired-do-symlink links to the marked file and marks it Y"
  (list (aux-path "a.txt") #\Y)
  (begin
    (aux-fixture!)
    (with-current-buffer (aux-listing)
      (aux-find-line "a.txt")
      (call-interactively 'dired-mark)
      (aux-type-target (aux-path "link.txt"))
      (dired-do-symlink)
      (list (file-symlink-p (aux-path "link.txt"))
            (begin (aux-find-line "link.txt") (char-after (point)))))))

(test-equal "dired-do-hardlink makes a second name for the file and marks it H"
  #t
  (begin
    (aux-fixture!)
    (with-current-buffer (aux-listing)
      (aux-find-line "a.txt")
      (call-interactively 'dired-mark)
      (aux-type-target (aux-path "hard.txt"))
      (dired-do-hardlink)
      (and (= (stat:ino (stat (aux-path "a.txt")))
              (stat:ino (stat (aux-path "hard.txt"))))
           (begin (aux-find-line "hard.txt") (eqv? (char-after (point)) #\H))))))

(test-equal "dired-upcase renames the marked file to upper case"
  (list #t #f)
  (begin
    (aux-fixture!)
    (with-current-buffer (aux-listing)
      (aux-find-line "a.txt")
      (call-interactively 'dired-mark)
      (set!test-display-script aux-display (list 121)) ; y
      (dired-upcase)
      (list (file-exists-p (aux-path "A.TXT"))
            (file-exists-p (aux-path "a.txt"))))))

(test-equal "dired-do-rename-regexp renames a matching file"
  (list #t #f)
  (begin
    (aux-fixture!)
    (with-current-buffer (aux-listing)
      (aux-find-line "a.txt")
      (call-interactively 'dired-mark)
      (set!test-display-script aux-display (list 121)) ; y
      (dired-do-rename-regexp "a\\.txt" "z.txt" #f #f)
      (list (file-exists-p (aux-path "z.txt"))
            (file-exists-p (aux-path "a.txt"))))))

(test-equal "dired-do-copy-regexp copies a matching file"
  (list #t #t)
  (begin
    (aux-fixture!)
    (with-current-buffer (aux-listing)
      (aux-find-line "a.txt")
      (call-interactively 'dired-mark)
      (set!test-display-script aux-display (list 121)) ; y
      (dired-do-copy-regexp "a\\.txt" "zc.txt" #f #f)
      (list (file-exists-p (aux-path "zc.txt"))
            (file-exists-p (aux-path "a.txt"))))))

;; ------------------------------------------------------------------
;; compression and the `file(1)' view (`dired-aux.el:1548'-`:1985',
;; `:4049'-`:4061')
;;
;; Emacs 31.1 answers the same calls on the same fixture
;; (`(require 'dired-aux)`; gzip, tar and file are the system's). A
;; directory keeps the directory it compresses, as Emacs's does - its
;; rule is `tar -cf - %i | gzip -c9 > %o`.

(test-equal "dired-compress-file gzips a file, and gzip -d restores it"
  (list (aux-path "z.txt.gz") #f #t (aux-path "z.txt") #t)
  (begin
    (aux-fixture!)
    (call-with-output-file (aux-path "z.txt")
      (lambda (p) (display "zzz" p)))
    (let* ((gz (dired-compress-file (aux-path "z.txt")))
           (gone (file-exists-p (aux-path "z.txt")))
           (there (file-exists-p (aux-path "z.txt.gz")))
           (back (dired-compress-file gz))
           (restored (file-exists-p (aux-path "z.txt"))))
      (list gz gone there back restored))))

(test-assert "dired-compress-file tars a directory and keeps it"
  (begin
    (aux-fixture!)
    (mkdir (aux-path "sub"))
    (call-with-output-file (aux-path "sub/s.txt")
      (lambda (p) (display "s" p)))
    (let ((out (dired-compress-file (aux-path "sub"))))
      (and (equal? out (aux-path "sub.tar.gz"))
           (file-exists-p (aux-path "sub.tar.gz"))
           (file-directory-p (aux-path "sub"))))))

(test-equal "dired-do-compress replaces the line with the compressed one"
  (list #t #f #t)
  (begin
    (aux-fixture!)
    (with-current-buffer (aux-listing)
      (aux-find-line "a.txt")
      (parameterize ((*dired-no-confirm* #t))
        (dired-do-compress))
      (list (file-exists-p (aux-path "a.txt.gz"))
            (file-exists-p (aux-path "a.txt"))
            (if (aux-find-line "a.txt.gz") #t #f)))))

(test-equal "and the same command uncompresses it back"
  (list #t #f #t)
  (begin
    (aux-fixture!)
    (with-current-buffer (aux-listing)
      (aux-find-line "a.txt")
      (parameterize ((*dired-no-confirm* #t))
        (dired-do-compress))
      (aux-find-line "a.txt.gz")
      (parameterize ((*dired-no-confirm* #t))
        (dired-do-compress))
      (list (file-exists-p (aux-path "a.txt"))
            (file-exists-p (aux-path "a.txt.gz"))
            (if (aux-find-line "a.txt") #t #f)))))

(test-equal "dired-do-compress-to makes the archive it is asked for"
  (list #t "Compressed 1 file to all.tar.gz")
  (begin
    (aux-fixture!)
    (let ((msg #f))
      (parameterize ((*message-function* (lambda (text) (set! msg text))))
        (with-current-buffer (aux-listing)
          (aux-find-line "b.txt")
          (aux-type-target (aux-path "all.tar.gz"))
          (dired-do-compress-to)))
      (list (file-exists-p (aux-path "all.tar.gz")) msg))))

(test-equal "dired-show-file-type prints file(1)'s answer"
  (string-append (aux-path "show.txt") ": ASCII text")
  (begin
    (aux-fixture!)
    (call-with-output-file (aux-path "show.txt")
      (lambda (p) (display "hello\n" p)))
    (let ((msg #f))
      (parameterize ((*message-function* (lambda (text) (set! msg text))))
        (dired-show-file-type (aux-path "show.txt")))
      msg)))

(test-equal "and follows a symbolic link with a prefix argument"
  (string-append (aux-path "link.txt") ": ASCII text")
  (begin
    (aux-fixture!)
    (call-with-output-file (aux-path "target.txt")
      (lambda (p) (display "hello\n" p)))
    (symlink "target.txt" (aux-path "link.txt"))
    (let ((msg #f))
      (parameterize ((*message-function* (lambda (text) (set! msg text))))
        (dired-show-file-type (aux-path "link.txt") #t))
      msg)))

(test-end "schemacs_editor_dired_aux")

;; ------------------------------------------------------------------
;; Searching among marked files (`dired-aux.el:3881'-`:4044')
;; ------------------------------------------------------------------
(test-begin "schemacs_editor_dired_aux_search")
(define search-root "/tmp/schemacs-dired-aux-search-tests")

(define (aux-path-search name) (string-append search-root "/" name))

(define (search-fixture!)
  (for-each (lambda (name)
              (let ((b (get-file-buffer (aux-path-search name))))
                (when b (%kill-buffer b))))
            '("a.txt" "b.txt"))
  (guard (e (#t #f)) (delete-directory search-root #t))
  (mkdir search-root)
  (call-with-output-file (string-append search-root "/a.txt")
    (lambda (p) (display "alpha foo beta\n" p)))
  (call-with-output-file (string-append search-root "/b.txt")
    (lambda (p) (display "foo gamma\n" p))))

(define (search-listing)
  (for-each %kill-buffer (dired-buffers-for-dir search-root))
  (let ((b (dired-noselect (string-append search-root "/"))))
    (set-buffer b)
    b))

(test-equal "dired-do-search finds the first match in the file under point"
  '("a.txt" 10)
  (begin
    (search-fixture!)
    (with-current-buffer (search-listing)
      (goto-char (point-min))
      (let loop ()
        (unless (equal? (dired-get-filename 'no-dir #t) "a.txt")
          (forward-line 1) (loop)))
      (dired-do-search "foo")
      (list (file-name-nondirectory (buffer-file-name (current-buffer)))
            (point)))))

(test-equal "dired-do-find-regexp shows the matches in an *xref* buffer"
  #t
  (begin
    (search-fixture!)
    (with-current-buffer (search-listing)
      (goto-char (point-min))
      (let loop ()
        (unless (equal? (dired-get-filename 'no-dir #t) "a.txt")
          (forward-line 1) (loop)))
      (let ((xb (dired-do-find-regexp "foo")))
        (with-current-buffer xb
          (let ((text (buffer-string)))
            (and (search-forward "alpha foo beta" #f #t) #t)))))))

(test-equal "dired-do-query-replace-regexp replaces across marked files"
  '(("alpha baz beta\n" "baz gamma\n") "All files processed")
  (begin
    (search-fixture!)
    (with-current-buffer (search-listing)
      (goto-char (point-min))
      (let loop ()
        (unless (equal? (dired-get-filename 'no-dir #t) "a.txt")
          (forward-line 1) (loop)))
      (call-interactively 'dired-mark)
      (goto-char (point-min))
      (let loop ()
        (unless (equal? (dired-get-filename 'no-dir #t) "b.txt")
          (forward-line 1) (loop)))
      (call-interactively 'dired-mark)
      (set!test-display-script aux-display (list 89)) ; Y (automatic-all)
      (let ((msg #f))
        (guard (e (else (set! msg (error-message-string e))))
          (dired-do-query-replace-regexp "foo" "baz" #f))
        (list (list (with-current-buffer (get-file-buffer (aux-path-search "a.txt"))
                      (buffer-string))
                    (with-current-buffer (get-file-buffer (aux-path-search "b.txt"))
                      (buffer-string)))
              msg))))
  )

(test-equal "dired-do-find-regexp-and-replace uses xref query-replace"
  #t
  (begin
    (search-fixture!)
    (with-current-buffer (search-listing)
      (goto-char (point-min))
      (let loop ()
        (unless (equal? (dired-get-filename 'no-dir #t) "a.txt")
          (forward-line 1) (loop)))
      (set!test-display-script aux-display (map char->integer (string->list "yy")))
      (dired-do-find-regexp-and-replace "foo" "qux")
      (and (equal? (with-current-buffer (get-file-buffer (aux-path-search "a.txt"))
                     (buffer-string))
                   "alpha qux beta\n")
           #t))))

(guard (e (#t #f)) (delete-directory search-root #t))
(test-end "schemacs_editor_dired_aux_search")
