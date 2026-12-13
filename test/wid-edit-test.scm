;; Tests for `(schemacs wid-edit)' - GNU Emacs's `lisp/wid-edit.el'.
;;
;; Every expectation is what `emacs -Q --batch' (Emacs 31.1, with
;; `(require 'wid-edit)') answers for the same widget. The two
;; ordinary host differences are the ones the port records: a keyword
;; passed to `widget-create' must be quoted here (an unquoted `:value'
;; would be an unbound variable), and the editor's own `t' is `#t'.
;;
;; The tiny control characters in the checklist and radio fixtures are
;; Emacs's own: an *unselected* checklist/radio child is created from
;; the raw type, whose `:value' has not been through
;; `:value-to-internal', so `(insert value)' inserts it as a character
;; code. Emacs does exactly the same; the fixtures pin it so a future
;; "fix" is a visible change.

(import
 (scheme base)
 (only (guile) setvbuf mkdir)
 (only (schemacs fileio) file-exists-p)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (schemacs wid-edit)
 (only (schemacs buffer) get-buffer-create set-buffer erase-buffer
       current-buffer)
 (only (schemacs character) kbd)
 (only (schemacs keymap) lookup-key)
 (only (schemacs command) define-command command-record-named
       command-procedure command-api)
 (schemacs editfns)
 (rename (only (oop goops) make) (make goops-make))
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display)
 (only (schemacs frame) new-frame *current-frame* *echo-area-buffer*
       *default-frame-alist*))

(setvbuf (current-output-port) 'none)

(define %buffer-counter 0)

(define (fresh-buffer!)
  ;; A buffer of this test's own: a widget's change hooks outlive a
  ;; `widget-setup', and sharing one buffer lets a previous test's
  ;; hooks see the next test's edits.
  ;;--------------------------------------------------------------
  (set! %buffer-counter (+ %buffer-counter 1))
  (let ((buffer (get-buffer-create
                 (string-append "*wid-edit-test-" (number->string %buffer-counter) "*"))))
    (set-buffer buffer)
    (erase-buffer)
    buffer))

(define (make thunk)
  (fresh-buffer!)
  (thunk))

(test-begin "schemacs_wid_edit")

;; ------------------------------------------------------------------
;; The widget object: (TYPE . PLIST) and the class chain

(let ((button (widget-convert 'push-button)))
  (test-equal "widget-get follows the class chain"
    "" (widget-get button ':button-prefix))
  (test-assert "widget-member finds an inherited property"
    (widget-member button ':button-prefix))
  (widget-put button ':sample-property "kept")
  (test-equal "widget-put stores on the instance"
    "kept" (widget-get button ':sample-property))
  (test-assert "widgetp accepts a converted widget"
    (widgetp button))
  (test-assert "widgetp accepts a type symbol"
    (widgetp 'push-button)))

(test-equal "widget-convert converts :value to its internal string"
  #t
  (string? (widget-get (widget-convert '(integer :value 2)) ':value)))

(test-equal "widget-get-indirect reads a define-custom option"
  "[" (widget-get-indirect (widget-convert 'choice) ':button-prefix))

;; ------------------------------------------------------------------
;; Creating the standard widget types - the measured Emacs fixtures

(test-equal "editable-field text"
  "Name: bob\n"
  (make (lambda ()
          (buffer-string)
          (widget-create 'editable-field ':format "Name: %v" ':value "bob")
          (buffer-string))))

(test-equal "editable-field value"
  "bob"
  (make (lambda ()
          (widget-value
           (widget-create 'editable-field ':format "Name: %v" ':value "bob")))))

(test-equal "checkbox"
  '("[X]" #t)
  (make (lambda ()
          (let ((w (widget-create 'checkbox ':value #t)))
            (list (buffer-string) (widget-value w))))))

(test-equal "toggle"
  '("on\n" #t)
  (make (lambda ()
          (let ((w (widget-create 'toggle ':value #t ':on "on" ':off "off")))
            (list (buffer-string) (widget-value w))))))

(test-equal "checklist"
  '("[X] One: 2\n[ ] Two: \x02\n" (2))
  (make (lambda ()
          (let ((w (widget-create 'checklist ':value '(2)
                                  ':args '((integer :value 1 :tag "One")
                                           (integer :value 2 :tag "Two")))))
            (list (buffer-string) (widget-value w))))))

(test-equal "radio-button-choice"
  '("(*) Two: 2\n( ) Three: \x03\n" 2)
  (make (lambda ()
          (let ((w (widget-create 'radio-button-choice ':value 2
                                  ':args '((integer :tag "Two" :value 2)
                                           (integer :tag "Three" :value 3)))))
            (list (buffer-string) (widget-value w))))))

(test-equal "menu-choice"
  '("choice: Two: 2\n" 2)
  (make (lambda ()
          (let ((w (widget-create 'menu-choice ':value 2
                                  ':args '((integer :tag "Two" :value 2)
                                           (integer :tag "Three" :value 3)))))
            (list (buffer-string) (widget-value w))))))

(test-equal "editable-list"
  '("[INS] [DEL] 1\n\n[INS] [DEL] 2\n\n" (1 2))
  (make (lambda ()
          (let ((w (widget-create 'editable-list ':format "%v"
                                  ':entry-format "%i %d %v\n"
                                  ':value '(1 2)
                                  ':args '((integer :format "%v")))))
            (list (buffer-string) (widget-value w))))))

(test-equal "repeat"
  '("Repeat:\n[INS] [DEL] 1\n[INS] [DEL] 2\n[INS]\n" (1 2))
  (make (lambda ()
          (let ((w (widget-create 'repeat ':value '(1 2)
                                  ':args '((integer :format "%v")))))
            (list (buffer-string) (widget-value w))))))

(test-equal "alist"
  '("Alist:\n[INS] [DEL] Key: a\n            Value: 1\n[INS]\n"
    ((a . 1)))
  (make (lambda ()
          (let ((w (widget-create 'alist ':value '((a . 1)))))
            (list (buffer-string) (widget-value w))))))

(test-equal "vector"
  '("Vector:\nInteger: 1\nInteger: 2\n" #(1 2))
  (make (lambda ()
          (let ((w (widget-create 'vector ':value (vector 1 2)
                                  ':args '((integer) (integer)))))
            (list (buffer-string) (widget-value w))))))

(test-equal "character"
  '("Character: a\n" 97)
  (make (lambda ()
          (let ((w (widget-create 'character ':value #\a)))
            (list (buffer-string) (widget-value w))))))

(test-equal "visibility"
  '("Hide" #t)
  (make (lambda ()
          (let ((w (widget-create 'visibility ':value #t)))
            (list (buffer-string) (widget-value w))))))

(test-equal "set"
  '("Set:\n[X] A: a\n[X] B: b\n[ ] C: c\n" ("a" "b"))
  (make (lambda ()
          (let ((w (widget-create 'set ':value '("a" "b")
                                  ':args '((string :tag "A" :value "a")
                                           (string :tag "B" :value "b")
                                           (string :tag "C" :value "c")))))
            (list (buffer-string) (widget-value w))))))

(test-equal "push-button"
  '("[Go]" #f)
  (make (lambda ()
          (let ((w (widget-create 'push-button ':tag "Go"
                                  ':action (lambda (widget) #t))))
            (list (buffer-string) (widget-value w))))))

;; ------------------------------------------------------------------
;; Fields, after `widget-setup': editing goes through the field overlays

(test-equal "widget-setup leaves the field readable"
  '("Name: bob\n" "bob")
  (make (lambda ()
          (let ((w (widget-create 'editable-field ':format "Name: %v" ':value "bob")))
            (widget-setup)
            (list (buffer-string) (widget-value w))))))

(test-equal "widget-value-set rewrites the field"
  '("Name: alice\n" "alice")
  (make (lambda ()
          (let ((w (widget-create 'editable-field ':format "Name: %v" ':value "bob")))
            (widget-setup)
            (widget-value-set w "alice")
            (list (buffer-string) (widget-value w))))))

(test-equal "a checkbox's action toggles it"
  '("[X]" #t)
  (make (lambda ()
          (let ((w (widget-create 'checkbox ':value #f)))
            (widget-setup)
            (widget-apply w ':action #f)
            (list (buffer-string) (widget-value w))))))

(test-equal "a menu-choice's value-set"
  '("choice: Two: 3\n" 3)
  (make (lambda ()
          (let ((w (widget-create 'menu-choice ':value 2
                                  ':args '((integer :tag "Two" :value 2)
                                           (integer :tag "Three" :value 3)))))
            (widget-setup)
            (widget-value-set w 3)
            (list (buffer-string) (widget-value w))))))

;; ------------------------------------------------------------------
;; The key-sequence and key widgets

(test-equal "key-sequence from a key vector"
  '("Key sequence: C-x C-f\n" #(24 6))
  (make (lambda ()
          (let ((w (widget-create 'key-sequence ':value (kbd "C-x C-f"))))
            (list (buffer-string) (widget-value w))))))

(test-equal "key-sequence from a string is a sequence of characters"
  '("Key sequence: C - x SPC C - f\n" #(67 45 120 32 67 45 102))
  (make (lambda ()
          (let ((w (widget-create 'key-sequence ':value "C-x C-f")))
            (list (buffer-string) (widget-value w))))))

(test-equal "key-sequence's empty default"
  '("Key sequence: \n" #(ignore))
  (make (lambda ()
          (let ((w (widget-create 'key-sequence ':value (vector 'ignore))))
            (list (buffer-string) (widget-value w))))))

(test-equal "key"
  '("Key: C-x C-f\n" "C-x C-f")
  (make (lambda ()
          (let ((w (widget-create 'key ':value "C-x C-f")))
            (list (buffer-string) (widget-value w))))))

(test-equal "key's match is key-valid-p"
  '(#t #f)
  (list (widget-apply (widget-convert 'key) ':match "C-x C-f")
        (widget-apply (widget-convert 'key) ':match "nonsense(")))

(test-assert "C-q in the key-sequence map reads an event"
  (procedure? (lookup-key widget-key-sequence-map (kbd "C-q"))))

;; ------------------------------------------------------------------
;; A command symbol in an `:action' slot. Emacs's `funcall' on the
;; symbol reaches the command's *function* - which is why Cus-edit can
;; write `:action Custom-set' (`Custom-set' itself is `(&rest
;; _ignore)') - while the interactive entry is a different thing here
;; and must not be what the widget machinery applies.

(define-command (wid-edit-test-action . rest)
  "A command whose body accepts the widget machinery's arguments."
  (interactive (list 'ignored))
  (list 'body rest))

(test-begin "schemacs_wid_edit_command_action")

(test-assert "a command symbol in :action resolves to the command's body"
             (eq? (%widget-function 'wid-edit-test-action)
                  wid-edit-test-action))
(test-assert "and that is command-api, not the interactive entry"
             (and (eq? (%widget-function 'wid-edit-test-action)
                       (command-api
                        (command-record-named "wid-edit-test-action")))
                  (not (eq? (%widget-function 'wid-edit-test-action)
                            (command-procedure
                             (command-record-named
                              "wid-edit-test-action"))))))
(test-equal "widget-apply-action calls the body with the widget and event"
            'body
            (make (lambda ()
                    (car (widget-apply-action
                          (widget-create 'push-button ':tag "X"
                                         ':action 'wid-edit-test-action)
                          #f)))))
(test-end "schemacs_wid_edit_command_action")

;; `widget-complete' on an editable field whose `:completions' answer
;; the list arm: `completion-in-region' over the field's text, which
;; completes "app" to "apple" - Emacs 31.1's answer for the same widget
;; (with `widget-setup` first; a widget that is not set up has no field
;; to find).
(test-equal "apple"
  (begin
    (fresh-buffer!)
    (current-display (goops-make <test-display>))
    (*default-frame-alist* '())
    (parameterize ((*current-frame* (new-frame (current-buffer) 24 80))
                   (*echo-area-buffer* #f))
    (let ((w (widget-create 'editable-field
                            ':completions (list "apple" "apricot")
                            ':format "F: %v"
                            ':value "app")))
      (widget-setup)
      (goto-char (widget-field-end w))
      (widget-complete)
      (widget-value w)))))

;; ------------------------------------------------------------------
;; The file widget's :completions - `wid-edit.el:3486' hands the field
;; `(completion-table-case-fold #'completion-file-name-table (not
;; read-file-name-completion-ignore-case))', and the directory widget
;; wraps that in `completion-table-with-predicate ... #'directory-name-p
;; 'strict' (`:3532'). The table is what `widget-complete' calls through
;; `completion-in-region'.

(test-begin "schemacs_wid_edit_file_completions")

(define (make-completion-dir)
  (let ((dir "/tmp/wid-edit-completions/"))
    (if (not (file-exists? dir)) (mkdir dir))
    (let ((aa (string-append dir "aa.txt"))
          (ab (string-append dir "ab")))
      (if (not (file-exists? aa))
          (call-with-output-file aa (lambda (port) (display "a" port))))
      (if (not (file-exists? ab)) (mkdir ab))
      dir)))

(test-assert "the file widget has a completion table"
  (procedure? (widget-get (widget-convert 'file) ':completions)))

(test-equal '(#t #t)
  (let* ((dir (make-completion-dir))
         (table (widget-get (widget-convert 'file) ':completions))
         (names (table (string-append dir "a") #f #t)))
    (list (and (member "aa.txt" names) #t)
          (and (member "ab/" names) #t))))

;; The table's case folding is `read-file-name-completion-ignore-case`'s,
;; which is nil on a POSIX system; a case-changed prefix matches nothing.
(test-equal '()
  (let ((table (widget-get (widget-convert 'file) ':completions)))
    (table (string-append (make-completion-dir) "A") #f #t)))

;; ...and the directory widget keeps only the names ending in a slash,
;; by its `directory-name-p` predicate.
(test-equal '("ab/")
  (let ((table (widget-get (widget-convert 'directory) ':completions)))
    (table (string-append (make-completion-dir) "a") #f #t)))

(test-end "schemacs_wid_edit_file_completions")

(test-end "schemacs_wid_edit")
