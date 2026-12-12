;; Tests for `(schemacs external magit magit-base)' - the port of
;; Magit's `lisp/magit-base.el'. Every expectation was measured on GNU
;; Emacs 31.1 with `(require 'magit-base)' on the same call (the
;; harnesses are recorded in DEPARTURES.md's 2026-12-05 section); the
;; C's nil is this tree's `#f' or `()'.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (guile) setvbuf)
 (only (oop goops) make)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (scheme file) call-with-output-file)
 (only (schemacs subr) string-prefix-p string-trim-right)
 (only (schemacs dispnew) current-display)
 (only (schemacs test-display) <test-display>
       test-display-script set!test-display-script test-display-glyphs)
 (only (schemacs frame) new-frame *current-frame* *current-buffer*)
 (only (schemacs buffer)
       get-buffer-create current-buffer with-current-buffer erase-buffer)
 (only (schemacs editfns)
       insert point goto-char buffer-string)
 (only (schemacs search) string-match)
 (only (schemacs core eieio) oref oset slot-boundp)
 (only (schemacs custom) define-custom)
 (only (schemacs command) define-command)
 (only (schemacs simple) *this-command*)
 (only (schemacs external magit magit-section) magit--section-type-alist)
 (only (schemacs imenu) imenu--index-alist set!imenu--index-alist)
 (only (schemacs progmodes which-func) *which-func-functions*)
 (schemacs external magit magit-base))

(setvbuf (current-output-port) 'none)

;;----------------------------------------------------------------
;; Options
;;----------------------------------------------------------------

(test-begin "schemacs_editor_magit_base_options")

(test-equal "the option defaults"
  (list '(set-and-push) '(drop-stashes) '() #f 0.2 'info)
  (list (magit-no-confirm) (magit-slow-confirm) (magit-no-message)
        (magit-verbose-messages) (magit-update-other-window-delay)
        (magit-view-git-manual-method)))
(test-equal "the version constants" '("28.1" "2.25.0")
  (list magit--minimal-emacs magit--minimal-git))
(test-equal "a fancy ellipsis falls back to its universal form"
  "..."
  (parameterize ((magit-ellipsis '((#t (#f . "...")))))
    (magit--ellipsis)))
(test-equal "and the option may be a string"
  "..."
  (parameterize ((magit-ellipsis "..."))
    (magit--ellipsis)))

(test-end "schemacs_editor_magit_base_options")

;;----------------------------------------------------------------
;; Section classes
;;----------------------------------------------------------------

(test-begin "schemacs_editor_magit_base_classes")

(test-equal "the registered section types, in the C's order"
  '(unmerged unpushed unpulled hunk module file commit)
  (map car magit--section-type-alist))
(let ((hunk (magit-hunk-section ':type 'hunk)))
  (test-equal "a hunk's painted slot defaults to nil" #f (oref hunk painted))
  (test-equal "from-ranges has an initform" #t (slot-boundp hunk 'from-ranges))
  (test-equal "the base class's hidden has none" #f (slot-boundp hunk 'hidden))
  (test-equal "the keymap slot names its map" 'magit-hunk-section-map
    (oref hunk keymap)))
(test-equal "the commit section's keymap" 'magit-commit-section-map
  (oref (magit-commit-section ':type 'commit) keymap))
(let ((h1 (magit-hunk-section ':type 'hunk))
      (h2 (magit-hunk-section ':type 'hunk)))
  (oset h1 value '(1))
  (oset h2 value '(1 2))
  (test-equal "a hunk whose value has no cdr is a meta hunk"
    '(#t #f)
    (list (magit--meta-hunk-p h1) (magit--meta-hunk-p h2))))
(let ((file (magit-file-section ':type 'file ':source "s" ':header "h"
                                ':binary #t)))
  (test-equal "the file section's initargs"
    '("s" "h" #t)
    (list (oref file source) (oref file header) (oref file binary))))
(test-equal "the module section's range" 'r
  (oref (magit-module-section ':type 'module ':range 'r) range))

(test-end "schemacs_editor_magit_base_classes")

;;----------------------------------------------------------------
;; User input
;;----------------------------------------------------------------

(test-begin "schemacs_editor_magit_base_user_input")

(test-equal "format-prompt appends the default" "Pick (default d): "
  (magit--format-prompt "Pick" "d"))
(test-equal "a prompt ending in a colon is not doubled"
  "Pick (default d): "
  (magit--format-prompt "Pick: " "d"))

(define-command (magit-base-test-command) (interactive '()) #f)

(test-equal "a dwim entry uses its default silently" "a"
  (parameterize ((magit-completing-read-function
                  (lambda args (error "the reader was called")))
                 (magit-dwim-selection '((magit-base-test-command #f #t)))
                 (*this-command* magit-base-test-command))
    (magit-completing-read "Pick" '(a b) #f #f #f #f "a")))
(test-equal "no dwim entry calls the reader" "choice"
  (parameterize ((magit-completing-read-function (lambda args "choice"))
                 (magit-dwim-selection '())
                 (*this-command* magit-base-test-command))
    (magit-completing-read "Pick" '(a b) #f #f #f #f "a")))
(test-equal "a confirmation action may be suppressed" '(a b)
  (parameterize ((magit-no-confirm #t))
    (magit-confirm 'die #f #f #f '(a b))))
(test-equal "the prompt from an action symbol" "Delete unmerged branch"
  (magit-confirm-make-prompt 'delete-unmerged-branch))

;; `magit-read-char-case' is driven the way the editor drives it: a
;; <test-display> scripts the key, `read-char-choice` reads it through
;; the minibuffer, and the prompt is read back from the drawn echo row.
(define %read-char-display (make <test-display>))
(current-display %read-char-display)
(define %read-char-frame
  (new-frame (get-buffer-create "magit-base-test") 24 80))

(define (read-char-case-with key)
  (set!test-display-script %read-char-display (list (char->integer key)))
  (parameterize ((*current-frame* %read-char-frame) (*current-buffer* #f))
    (magit-read-char-case "Pick: " #t
      (#\y "yes" 'chose-yes)
      (#\n "no" 'chose-no))))

(define (drawn-row-starting-with prefix)
  (let loop ((rows (test-display-glyphs %read-char-display)))
    (cond ((null? rows) #f)
          ((and (pair? (car rows)) (string? (car (car rows)))
                (string-prefix-p prefix (car (car rows))))
           (car (car rows)))
          (else (loop (cdr rows))))))

(test-equal "y chooses the first clause" 'chose-yes
  (read-char-case-with #\y))
(test-equal "the prompt lists the options" "Pick: yes, no, or [C-g] to abort"
  (let ((row (drawn-row-starting-with "Pick: ")))
    (and row (string-trim-right row))))
(test-equal "n chooses the second" 'chose-no
  (read-char-case-with #\n))

(test-end "schemacs_editor_magit_base_user_input")

;;----------------------------------------------------------------
;; Text utilities
;;----------------------------------------------------------------

(test-begin "schemacs_editor_magit_base_text")

(with-current-buffer (get-buffer-create "magit-base-text")
  (erase-buffer)
  (insert "abc=42")
  (goto-char 1)
  (string-match "^\\([a-z]+\\)=\\([0-9]+\\)" "abc=42")
  (test-equal "bind-match-strings binds the submatches" '("abc" "42")
    (magit-bind-match-strings (key val) "abc=42" (list key val)))
  (string-match "=" "abc=42")
  (magit-delete-match)
  (test-equal "delete-match removes the match" "ab=42" (buffer-string))
  (erase-buffer)
  (insert "abc\ndef")
  (goto-char 4)
  (magit-delete-line)
  (test-equal "delete-line removes to the line's end" "abcdef" (buffer-string)))

(call-with-output-file "/tmp/magit-base-fixture.txt"
  (lambda (port) (display "first line\n\nthird line\n" port)))
(test-equal "file-line is the first line" "first line"
  (magit-file-line "/tmp/magit-base-fixture.txt"))
(test-equal "file-lines drops the empty lines"
  '("first line" "third line")
  (magit-file-lines "/tmp/magit-base-fixture.txt"))
(test-equal "and keeps them when asked"
  '("first line" "" "third line" "")
  (magit-file-lines "/tmp/magit-base-fixture.txt" #t))

(test-equal "format-spec with width and precision" "Hello world,   7!"
  (magit--format-spec "Hello %s, %3d!"
                      '((#\s . "world") (#\d . 7))))
(test-equal "extended-regexp-quote signals, as in Emacs" 'raised
  (guard (e (#t 'raised)) (magit--ext-regexp-quote "a.b")))

(test-end "schemacs_editor_magit_base_text")

;;----------------------------------------------------------------
;; Missing from Emacs and miscellaneous
;;----------------------------------------------------------------

(test-begin "schemacs_editor_magit_base_misc")

(test-equal "separate splits by a predicate" '((1 3) (2 4))
  (magit--separate odd? '(1 2 3 4)))
(test-equal "version comparisons"
  (list #t #t #f #t #t #f)
  (list (magit--version> "1.2" "1.1")
        (magit--version>= "1.2" "1.2")
        (magit--version> "1.0" "1.1")
        (magit--version> "1.0pre2" "1.0pre1")
        (magit--version> "1.0" "1.0beta3")
        (magit--version> "1.0" "1.0.0")))

(parameterize ((magit-no-message '("Suppressed")))
  (test-equal "a suppressed message answers nil" #f
    (magit-message "Suppressed %s" 1)))
(test-equal "an ordinary message is shown" "Shown 1"
  (magit-message "Shown %s" 1))

;; The custom kludges. `magit-hook-custom-get` is Emacs's `:get` for a
;; hook; a direct call on a declared hook combines the standard and the
;; current values in `:options` order, exactly as Emacs's own direct
;; call does. **Emacs's *declaration* leaves the value alone** because
;; its initializer is not called while the variable is unbound; a
;; parameter here is bound from the moment it is made, so the
;; declaration-time value is the combined one - the standing custom
;; departure (custom.scm's header).
(define-custom magit-base-test-hook '(a b) "A test hook."
  :type 'hook :options '(b c) :get magit-hook-custom-get)
(define-custom magit-base-test-init-hook '(a b) "A test hook."
  :type 'hook :options '(b c) :initialize magit-custom-initialize-reset)
(test-equal "hook-custom-get combines in options order" '(b a)
  (magit-hook-custom-get 'magit-base-test-hook))
(test-equal "the declaration's value follows that" '(b a)
  (magit-base-test-hook))
(test-equal "custom-initialize-reset keeps the current value" '(a b)
  (magit-base-test-init-hook))

(test-end "schemacs_editor_magit_base_misc")

;;----------------------------------------------------------------
;; `magit-which-function' - `magit-base.el:1026'
;;----------------------------------------------------------------

(test-begin "schemacs_editor_magit_base_which_function")

(define %wf-buffer (get-buffer-create " *magit-base-test-which-function*"))

;; `which-function`'s first source is `which-func-functions`; binding it
;; makes the delegation observable without a major mode, and lets the
;; Imenu reset be checked separately - a name from the hook means the
;; Imenu walk is never taken, so the alist stays as magit-which-function
;; left it (nil).
(parameterize ((*which-func-functions* (list (lambda () "foo"))))
  (with-current-buffer %wf-buffer
    (set!imenu--index-alist (list (cons "stale" 1)))
    (test-equal "magit-which-function delegates to which-function"
      "foo" (magit-which-function))
    (test-equal "and clears Imenu's cache first"
      #f (imenu--index-alist))))

(test-end "schemacs_editor_magit_base_which_function")
