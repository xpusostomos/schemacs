;; The Customize UI, exercised headlessly: `customize-option` creates a
;; Custom buffer, its widget shows the option's state, and the state's
;; Set operation really sets the variable. The display is
;; `(schemacs test-display)`'s, so no front end is needed.
;;
;; Every expectation about the buffer text is what a real Emacs 31.1
;; shows for the same option, minus the `-q` warning this tree prints
;; when no init file can save (the test runs with none).

(import
 (scheme base)
 (only (scheme file) call-with-input-file call-with-output-file delete-file)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display *user-init-file*)
 (only (schemacs frame) new-frame *current-frame* *echo-area-buffer*
       *default-frame-alist* frame-selected-window set-window-buffer!
       *frame-list*)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       with-current-buffer get-buffer buffer-file-name buffer-modified-p
       overlays-in overlay-get set-buffer-local-value!)
 (only (schemacs editfns) buffer-string point-min point-max)
 (only (schemacs search) string-match)
 (only (schemacs fileio) file-exists-p)
 (only (schemacs files) find-file-noselect make-directory)
 (only (schemacs buffer) buffer-name major-mode)
 (only (schemacs fns) string-search)
 (only (schemacs intervals) get)
 (only (schemacs custom) define-custom)
 (only (schemacs cus-edit) customize-option custom-options
       custom-command-buttons
       custom-buffer-verbose-help Custom-set Custom-save
       customize-save-variable custom-file custom-file-name
       customize-group custom-group-members custom-group-link-action
       customize-face custom-face-set custom-face-reset-standard
       custom-face-state customize-saved customize-unsaved
       customize-customized customize-rogue customize-changed
       customize-apropos customize-set-variable customize-mode
       customize-dirlocals Custom-dirlocals-save Custom-dirlocals-revert-buffer
       custom-dirlocals-widget custom-dirlocals-file-widget
       custom-dirlocals-get-options
       customize-icon custom-icon-names custom-icon-state custom-set-icons
       custom-save-icons custom-unlispify-tag-name)
 (only (schemacs faces) face-attribute)
 (only (schemacs subr) error-message-string)
 (only (schemacs command) command-record-of command-procedure)
 (only (schemacs wid-edit) widget-get widget-value widget-apply
       widget-apply-action widget-value-set widget-type)
 (only (schemacs core icons) define-icon icon-complete-spec icon-string))

(define-icon cus-edit-test-icon nil '((symbol "X"))
  "Test icon for the Customize suite." :version "30.1" :group editing)

(define (file-text path)
  (call-with-input-file path
    (lambda (port)
      (let loop ((acc '()))
        (let ((c (read-char port)))
          (if (eof-object? c)
              (list->string (reverse acc))
              (loop (cons c acc))))))))

(define (write-fixture path text)
  (call-with-output-file path
    (lambda (port) (display text port))))

(define (count-substring needle hay)
  (let ((n (string-length needle)))
    (let loop ((start 0) (count 0))
      (let ((at (string-search needle hay start)))
        (if at (loop (+ at n) (+ count 1)) count)))))

(define *test-display* (make <test-display>))
(current-display *test-display*)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))
(define ed (allocate-buffer))
(define frame (new-frame ed 24 80))

(define (custom-text)
  (with-current-buffer "*Customize Option: Custom Buffer Verbose Help*"
    (buffer-string)))

(test-begin "schemacs_cus_edit_ui")

(parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
               (*frame-list* (list frame)))
  (set-window-buffer! (frame-selected-window frame) ed)
  (*current-buffer* ed)

  (customize-option 'custom-buffer-verbose-help)

  (test-assert "the Custom buffer exists"
               (with-current-buffer (get-buffer "*Customize Option: Custom Buffer Verbose Help*")
                 #t))
  (test-assert "the variable's widget is the buffer's option"
               (eq? (widget-value (car (custom-options)))
                    'custom-buffer-verbose-help))
  (test-equal "and starts at the standard state" 'standard
              (widget-get (car (custom-options)) ':custom-state))
  (test-assert "the tag and the boolean are on the line"
               (string-match "Boolean: \\[Toggle\\]  on (non-nil)"
                             (custom-text)))
  (test-assert "the state line says STANDARD"
               (string-match "\\[ State \\]: STANDARD\\." (custom-text)))
  (test-assert "the documentation line is there"
               (string-match "If non-nil, include explanatory text"
                             (custom-text)))
  (test-assert "and the parent group is linked"
               (string-match "Groups: \\[Custom Buffer\\]" (custom-text)))
  (test-assert "an option with no See also links prints no See also heading"
               (not (string-match "See also" (custom-text))))

  ;; Toggle the boolean the way a click does, then run the buffer's Set.
  (let* ((w (car (custom-options)))
         (child (car (widget-get w ':children))))
    (widget-apply child ':action)
    (test-equal "toggling marks the option modified" 'modified
                (widget-get w ':custom-state))
    (test-equal "and flips the widget's value" #f (widget-value child))
    (Custom-set)
    (test-equal "Set applies the value to the variable" #f
                (custom-buffer-verbose-help))
    (test-equal "and the state becomes set" 'set
                (widget-get w ':custom-state)))

  ;; The "[ Apply ]" button's `:action' is the command symbol
  ;; `Custom-set', as in Emacs. The widget machinery applies it with
  ;; the widget and the event - which the command's *body* tolerates
  ;; (`(&rest _ignore)') - so the interactive entry must not be what
  ;; the symbol resolves to. This is the regression for the
  ;; "Wrong number of arguments ... (uarg)" a press of the button
  ;; raised.
  (test-equal "the Apply button's action is the command symbol"
              'Custom-set
              (widget-get (car (custom-command-buttons)) ':action))
  (test-assert "applying the Apply button calls the body, not the entry"
               (eq? (widget-apply-action
                     (car (custom-command-buttons)) #f)
                    #t)))
(test-end "schemacs_cus_edit_ui")

;; The custom-file writer: `customize-save-variable` writes the forms
;; Emacs writes, and a second save replaces the form instead of
;; appending a second one. The file is this suite's own path (the suite
;; runner gives every suite its own process, so nothing else uses it).
(test-begin "schemacs_cus_edit_writer")

;; A probe option whose printed value is longer than the writer's
;; 60-character line: Emacs starts such a value on a new line and
;; re-indents it with `indent-pp-sexp` (`cus-edit.el:5263'-`:5271').
(define-custom *cus-edit-test-long-option* #f
  "A probe option with a long value."
  :type '(repeat string)
  :group 'editing)
(define custom-file-path "/tmp/cus-edit-ui-custom.el")
(parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
               (*frame-list* (list frame))
               (*user-init-file* "/tmp/cus-edit-ui-init.scm"))
  (set-window-buffer! (frame-selected-window frame) ed)
  (*current-buffer* ed)
  (when (file-exists-p custom-file-path)
    (delete-file custom-file-path))
  (custom-file custom-file-path)
  (customize-save-variable 'custom-buffer-verbose-help #f)
  (test-assert "the first save creates the custom file"
               (file-exists-p custom-file-path))
  (let ((text (file-text custom-file-path)))
    (test-assert "it starts with the lexical cookie"
                 (eqv? 0 (string-search ";;; -*- lexical-binding: t -*-" text)))
    (test-equal "there is one custom-set-variables form" 1
                (count-substring "(custom-set-variables" text))
    (test-assert "the option's saved value is in it"
                 (string-search "'(custom-buffer-verbose-help #f)" text))
    (test-equal "and one custom-set-faces form" 1
                (count-substring "(custom-set-faces" text)))
  (customize-save-variable 'custom-buffer-verbose-help #t)
  (let ((text (file-text custom-file-path)))
    (test-equal "a second save replaces rather than appends" 1
                (count-substring "(custom-set-variables" text))
    (test-assert "and carries the new value"
                 (string-search "'(custom-buffer-verbose-help #t)" text))
    (test-equal "the lexical cookie is not deleted with the form" 1
                (count-substring "lexical-binding: t" text)))
  ;; A save into a buffer already visiting the custom file leaves that
  ;; buffer's file name and modified flag as they were (Emacs's
  ;; `set-visited-file-name`/`set-buffer-modified-p` arms).
  (let ((b (find-file-noselect custom-file-path)))
    (customize-save-variable 'custom-buffer-verbose-help #f)
    (test-equal "the visited buffer keeps its file name" custom-file-path
                (buffer-file-name b))
    (test-equal "and is left unmodified" #f (buffer-modified-p b))
    (test-assert "and holds the value just saved"
                 (with-current-buffer b
                   (string-search "(custom-buffer-verbose-help #f)"
                                  (buffer-string)))))
  ;; A file with its own header and a Local Variables block: the header
  ;; survives, the old form is replaced, and the block stays last - what
  ;; Emacs's `custom-save-delete` arranges by moving point in front of it.
  (let ((lv-path "/tmp/cus-edit-ui-custom-lv.el"))
    (when (file-exists-p lv-path) (delete-file lv-path))
    (write-fixture lv-path
                   (string-append
                    ";;; my custom file\n"
                    "(custom-set-variables\n '(custom-buffer-verbose-help #f))\n\n"
                    ";;; Local Variables:\n;;; mode: emacs-lisp\n;;; End:\n"))
    (custom-file lv-path)
    (customize-save-variable 'custom-buffer-verbose-help #t)
    (let ((text (file-text lv-path)))
      (test-assert "a file's own header comment survives a save"
                   (string-search ";;; my custom file" text))
      (test-equal "the old form is replaced, not duplicated" 1
                  (count-substring "(custom-set-variables" text))
      (test-assert "the Local Variables block is still there"
                   (string-search "Local Variables:" text))
      (test-assert "and comes after the forms"
                   (> (string-search "Local Variables:" text)
                      (string-search "(custom-set-variables" text))))
    (custom-file custom-file-path))
  ;; ...and a value of 60 characters or more goes on its own line,
  ;; indented, instead of running past the end of the line - Emacs's
  ;; `newline-and-indent' plus `indent-pp-sexp' (`cus-edit.el:5263').
  (customize-save-variable
   '*cus-edit-test-long-option*
   '("aaaaaaaaaa" "bbbbbbbbbb" "cccccccccc" "dddddddddd" "eeeeeeeeee"))
  (let ((text (file-text custom-file-path)))
    (test-assert "a long value starts on its own line"
                 (string-search "'(*cus-edit-test-long-option*\n   (quote"
                                text))
    (test-assert "and the value is indented under it instead of the symbol"
                 (string-search "\n    (\"aaaaaaaaaa\"" text)))
  ;; Emacs refuses to save when there is no init file (a -q session):
  ;; quietly when asked with NO-ERROR, with a user-error otherwise.
  (parameterize ((*user-init-file* #f))
    (test-equal "with no init file the save is refused when asked" #f
                (custom-file-name #t))
    (test-equal "and raises when not asked quietly" 'user-error
                (guard (e (#t 'user-error))
                  (custom-file-name)))))
(custom-file #f)
(custom-buffer-verbose-help #t)
(test-end "schemacs_cus_edit_writer")

;; The `custom-group' widget, the parent-group link, and
;; `customize-group`: the group's own buffer, its documentation, its
;; variable members and its subgroups.
(test-begin "schemacs_cus_edit_group")
(parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
               (*frame-list* (list frame)))
  (set-window-buffer! (frame-selected-window frame) ed)
  (*current-buffer* ed)
  ;; The option buffer's "[Custom Buffer]" parent link is a
  ;; `custom-group-link` widget; activating it creates the group buffer.
  (customize-option 'custom-buffer-verbose-help)
  (let ((link
         (with-current-buffer (get-buffer
                               "*Customize Option: Custom Buffer Verbose Help*")
           (let loop ((ovs (overlays-in (point-min) (point-max))))
             (cond ((null? ovs) #f)
                   ((let ((b (overlay-get (car ovs) 'button)))
                      (and b (eq? (car b) 'custom-group-link)))
                    (overlay-get (car ovs) 'button))
                   (else (loop (cdr ovs))))))))
    (test-assert "the option buffer links to its parent group" link)
    (custom-group-link-action link)
    (test-assert "activating the link creates the group buffer"
                 (get-buffer "*Customize Group: Custom Buffer*")))
  (let ((b (get-buffer "*Customize Group: Custom Buffer*")))
    (test-assert "the group buffer exists" b)
    (test-assert "the group widget is the buffer's option"
                 (eq? (widget-value (car (custom-options))) 'custom-buffer))
    ;; The writer group above saved `custom-buffer-verbose-help`, which is
    ;; one of this group's members, so the group's state is the aggregate
    ;; Emacs computes: `saved`.
    (test-equal "the group state aggregates its members" 'saved
                (widget-get (car (custom-options)) ':custom-state))
    (let ((text (with-current-buffer b (buffer-string))))
      (test-assert "the group's documentation is shown"
                   (string-match "Custom Buffer group: Control customize buffers\\."
                                 text))
      (test-assert "its variable members are drawn"
                   (string-match "Custom Buffer Indent" text))
      (test-assert "and its subgroups are named"
                   (string-match "Subgroups:" text)))
    (test-assert "the member list is not empty"
                 (pair? (custom-group-members 'custom-buffer #f)))))
(test-end "schemacs_cus_edit_group")

;; The face UI: `customize-face', the `custom-face-edit' editor, and the
;; Set and Reset-to-Standard operations. The state answers, the buffer's
;; shape and the after-reset widget state were measured on Emacs 31.1
;; first (`emacs -Q --batch', the same calls); the attribute list is this
;; test display's, so the edit changes only `:background' and the reset's
;; assertion is against the value read before the edit.
;;
;; **The `-- Empty face --' count is the regression for a real
;; departure**: the port inserted that placeholder once per *unused*
;; attribute; Emacs's `custom-face-edit-value-create' has no else arm
;; there and prints it once only when the face has nothing to show.
(test-begin "schemacs_cus_edit_face")
(parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
               (*frame-list* (list frame)))
  (set-window-buffer! (frame-selected-window frame) ed)
  (*current-buffer* ed)
  (customize-face 'region)
  (let* ((face-buffer (get-buffer "*Customize Face: Region*"))
         (face-text (lambda ()
                      (with-current-buffer face-buffer (buffer-string)))))
    (test-assert "the face's Custom buffer exists" face-buffer)
    (let* ((w (car (custom-options)))
           (original-bg (face-attribute 'region ':background)))
      (test-equal "the widget is the face" 'region (widget-value w))
      (test-equal "and starts at the standard state" 'standard
                  (widget-get w ':custom-state))
      (test-assert "the state line says STANDARD"
                   (string-match "\\[ State \\]: STANDARD\\." (face-text)))
      (test-assert "the documentation is shown"
                   (string-match "Basic face for highlighting the region."
                                 (face-text)))
      (test-assert "the attributes the face sets are drawn"
                   (string-match "Background:" (face-text)))
      (test-equal "an untouched face has no empty-face placeholder" 0
                  (count-substring "-- Empty face --" (face-text)))
      (test-assert "Show All Attributes is offered"
                   (string-match "Show All Attributes" (face-text)))
      (let* ((child (car (widget-get w ':children)))
             (old (widget-value child)))
        (test-equal "the editor is a custom-face-edit"
                    'custom-face-edit (widget-type child))
        (test-assert "its value is the attribute plist"
                     (and (list? old) (memq ':background old)))
        ;; Change `:background' the way the editor's value does, keeping
        ;; every other attribute - what a real edit produces.
        (let ((new (let loop ((r old))
                     (cond ((null? r) '())
                           ((eq? (car r) ':background)
                            (cons ':background (cons "red" (loop (cddr r)))))
                           (else (cons (car r)
                                       (cons (cadr r) (loop (cddr r)))))))))
          (widget-value-set child new))
        (custom-face-set w)
        (test-equal "Set applies the face attribute" "red"
                    (face-attribute 'region ':background))
        (test-equal "the face is set" 'set (custom-face-state 'region))
        (test-equal "and so is the widget" 'set (widget-get w ':custom-state)))
      (custom-face-reset-standard w)
      (test-equal "Reset to Standard restores the face's attributes"
                  original-bg (face-attribute 'region ':background))
      (test-equal "the face is standard again" 'standard
                  (custom-face-state 'region))
      ;; Emacs 31.1's own answer: the reset redraws the magic line but not
      ;; the editor, whose value is now an empty spec, so the widget's
      ;; comparison says `modified' while the face itself is standard.
      (test-equal "and the widget's state is Emacs's after a reset" 'modified
                  (widget-get w ':custom-state)))))
(test-end "schemacs_cus_edit_face")

;; The commands that scan the customization registries:
;; `customize-unsaved', `customize-saved', `customize-rogue',
;; `customize-changed' and `customize-apropos' - the last is also what
;; the Search field in every Custom buffer calls. Emacs's `mapatoms'
;; are this tree's registries (`custom-variable-names', `face-list',
;; `custom-group-names'), which is why these walk lists.
;;
;; The writer group above has already *saved* `custom-buffer-verbose-help'
;; to its custom file, so `customize-saved' has something to find by the
;; time this group runs; the other states are created here.
(test-begin "schemacs_cus_edit_commands")
(parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
               (*frame-list* (list frame)))
  (set-window-buffer! (frame-selected-window frame) ed)
  (*current-buffer* ed)

  (test-equal "a saved option is found" 'ok
              (begin (customize-saved)
                     (if (get-buffer "*Customize Saved*") 'ok 'missing)))
  (test-assert "and it is the option the writer group saved"
               (with-current-buffer (get-buffer "*Customize Saved*")
                 (string-match "Custom Buffer Verbose Help" (buffer-string))))

  ;; An edit not yet saved.
  (customize-set-variable 'custom-buffer-verbose-help #f)
  (test-equal "an edited option is found as unsaved" 'ok
              (begin (customize-unsaved)
                     (if (get-buffer "*Customize Unsaved*") 'ok 'missing)))
  (test-assert "and the buffer names it"
               (with-current-buffer (get-buffer "*Customize Unsaved*")
                 (string-match "Custom Buffer Verbose Help" (buffer-string))))
  (test-assert "customize-customized is customize-unsaved's alias"
               (eq? (command-procedure (command-record-of customize-customized))
                    (command-procedure (command-record-of customize-unsaved))))

  ;; A value changed *outside* Customize: rogue compares the declared
  ;; value with the current one. Calling the parameter is such a change.
  (custom-buffer-verbose-help #t)
  (customize-rogue)
  (test-assert "an option set outside Customize is rogue"
               (with-current-buffer (get-buffer "*Customize Rogue*")
                 (string-match "Custom Buffer Verbose Help" (buffer-string))))
  ;; Put it back so the rest of the suite sees the standard value.
  (customize-set-variable 'custom-buffer-verbose-help #t)

  ;; Versioned settings. "32.1" is past every option in this tree that
  ;; declares a version (`setopt-local-type-mismatch` is the newest, at
  ;; 32.1, from GITE's Emacs 32 source), so the no-news error is its
  ;; answer.
  (test-equal "nothing changed since 32.1"
              "No user option defaults have been changed since Emacs 32.1"
              (guard (e (#t (error-message-string e)))
                (customize-changed "32.1")
                'no-error))
  (customize-changed "31")
  (test-assert "since 31, a 31.1 option is shown"
               (with-current-buffer (get-buffer "*Customize Changed Options*")
                 (string-match "Completion Styles" (buffer-string))))
  (test-equal "a non-numeric version is a type error" 'error
              (guard (e (#t 'error))
                (customize-changed "wat")
                'no-error))

  ;; Apropos, and the Search field's call shape (a word list).
  (customize-apropos "verbose" 'options)
  (test-assert "apropos finds an option by regexp"
               (with-current-buffer (get-buffer "*Customize Apropos*")
                 (string-match "Custom Buffer Verbose Help" (buffer-string))))
  (customize-apropos (list "verbose") 'options)
  (test-assert "and a word list finds it too - the Search field's shape"
               (with-current-buffer (get-buffer "*Customize Apropos*")
                 (string-match "Custom Buffer Verbose Help" (buffer-string))))
  (test-equal "no match is Emacs's error"
              "No customizable options matching zzzzz"
              (guard (e (#t (error-message-string e)))
                (customize-apropos "zzzzz" 'options)
                'no-error))
  (test-equal "an unknown type is Emacs's error" "Invalid setting type bogus"
              (guard (e (#t (error-message-string e)))
                (customize-apropos "x" 'bogus)
                'no-error))
  (test-equal "a search with no type names all three kinds"
              "No customizable group, face, or option matching zzzzz"
              (guard (e (#t (error-message-string e)))
                (customize-apropos "zzzzz")
                'no-error))

  ;; A repeat whose element type carries a `:convert-widget' converter -
  ;; the crash the converter seam fixed, and the two-nils bug in the
  ;; editable-list match that kept the value in its Lisp-expression form.
  (customize-option '*completion-styles*)
  (let* ((w (car (custom-options)))
         (child (car (widget-get w ':children))))
    (test-equal "a converted repeat type starts STANDARD" 'standard
                (widget-get w ':custom-state))
    (test-equal "its editor is the repeat widget" 'repeat
                (widget-type child))
    (test-equal "and it holds the current styles" '(basic substring)
                (widget-value child)))

  ;; `customize-mode': the mode's group from `custom-group-of-mode'.
  (customize-mode 'dired-mode)
  (test-assert "customize-mode opens the mode's group"
               (get-buffer "*Customize Group: Dired*")))
(test-end "schemacs_cus_edit_commands")

;;----------------------------------------------------------------
;; The directory-local editor (`customize-dirlocals').
;;
;; The fixture is this tree's Scheme `.dir-locals.scm' (Emacs's
;; `.dir-locals.el' is not read). The mode and widget answers match what
;; Emacs 31.1 gives for its own file:
;;   ("*Customize Dirlocals*" Custom-dirlocals-mode
;;    "/tmp/.../.dir-locals.scm" ((fundamental-mode (fill-column . 40))) 1)
;; and `Custom-dirlocals-save' rewrites the same file with the same text.
;;----------------------------------------------------------------

(define dirlocals-dir "/tmp/schemacs-cus-edit-dirlocals/")
(define dirlocals-file (string-append dirlocals-dir ".dir-locals.scm"))
(define dirlocals-text
  (string-append
   ";;; Directory Local Variables\n"
   ";;; This file is Scheme data; the all-modes entry is keyed by #f.\n\n"
   "((fundamental-mode . ((fill-column . 40))))\n"))

(when (file-exists-p dirlocals-file) (delete-file dirlocals-file))
(unless (file-exists-p dirlocals-dir) (make-directory dirlocals-dir #t))
(write-fixture dirlocals-file dirlocals-text)

(test-begin "schemacs_cus_edit_dirlocals")

(parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
               (*frame-list* (list frame)))
  (set-window-buffer! (frame-selected-window frame) ed)
  (*current-buffer* ed)

  ;; With no argument the file is the current directory's
  ;; `.dir-locals.scm' - the tree's file, not Emacs's `.dir-locals.el'.
  (with-current-buffer ed
    (set-buffer-local-value! ed 'default-directory dirlocals-dir)
    (customize-dirlocals)
    (test-equal "no argument names the directory's .dir-locals.scm"
                dirlocals-file
                (widget-value (custom-dirlocals-file-widget))))

  (customize-dirlocals dirlocals-file)

  (test-equal "the buffer" "*Customize Dirlocals*" (buffer-name))
  (test-equal "the mode" 'Custom-dirlocals-mode (major-mode))
  (test-equal "the file field" dirlocals-file
              (widget-value (custom-dirlocals-file-widget)))
  (test-equal "the specification editor's value is the file's data"
              '((fundamental-mode (fill-column . 40)))
              (widget-value (custom-dirlocals-widget)))
  (test-equal "one setting to validate" 1
              (length (custom-dirlocals-get-options)))
  (test-assert "the buffer text names the file"
               (string-search "This buffer is for customizing the Directory Local Variables"
                              (buffer-string)))

  (Custom-dirlocals-save)
  (test-equal "saving rewrites the same file"
              dirlocals-text (file-text dirlocals-file))
  (test-assert "the Custom dirlocals buffer stays"
               (get-buffer "*Customize Dirlocals*")))

(test-end "schemacs_cus_edit_dirlocals")

;;----------------------------------------------------------------
;; Icons (`cus-edit.el:5589'-`:6016'')
;;
;; Emacs 31.1, same icon definition, answers:
;;   (custom-icon-state sym (icon-complete-spec sym t t)) -> standard
;;   after (custom-set-icons (list sym '((symbol "Y")))) -> complete
;;   (icon-complete-spec sym) is ((symbol "Y")), the theme record is
;;   ((user ((symbol "Y")))), and the state of that value is `set'.
;;   The buffer "*Customize Icon: Cus Edit Test Icon*" is in Custom-mode.
;;----------------------------------------------------------------

(test-begin "schemacs_cus_edit_icons")
(parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
               (*frame-list* (list frame))
               (*user-init-file* "/tmp/cus-edit-ui-init-icon.scm"))
  (set-window-buffer! (frame-selected-window frame) ed)
  (*current-buffer* ed)

  (test-assert "the icon is in the icon registry"
               (and (memq 'cus-edit-test-icon (custom-icon-names)) #t))
  (test-equal "a fresh icon is standard"
              'standard
              (custom-icon-state
               'cus-edit-test-icon
               (icon-complete-spec 'cus-edit-test-icon #t #t)))

  (customize-icon 'cus-edit-test-icon)
  (test-equal "customize-icon opens the icon's buffer"
              (string-append "*Customize Icon: "
                             (custom-unlispify-tag-name 'cus-edit-test-icon)
                             "*")
              (buffer-name))
  (test-equal "in Custom mode" 'Custom-mode (major-mode))
  (test-equal "the widget's value is the icon" 'cus-edit-test-icon
              (widget-value (car (custom-options))))
  (test-assert "the buffer names the icon's documentation"
               (string-search "Test icon for the Customize suite."
                              (buffer-string)))

  (custom-set-icons (list 'cus-edit-test-icon '((symbol "Y"))))
  (test-equal "a user icon setting reaches the completed spec"
              '((symbol "Y")) (icon-complete-spec 'cus-edit-test-icon))
  (test-equal "and the string used for display" "Y"
              (icon-string 'cus-edit-test-icon))
  (test-equal "the theme record is the user's"
              '((user ((symbol "Y"))))
              (get 'cus-edit-test-icon 'theme-icon))
  (test-equal "the state of the themed value is set"
              'set
              (custom-icon-state
               'cus-edit-test-icon
               (icon-complete-spec 'cus-edit-test-icon #f #t)))
  (test-equal "a spec that matches no theme value is changed"
              'changed
              (custom-icon-state 'cus-edit-test-icon '((symbol "Z"))))

  ;; The custom-file writer emits the icon form, and a second save
  ;; replaces it rather than appending another.
  (let ((path "/tmp/cus-edit-ui-custom-icons.el"))
    (when (file-exists-p path) (delete-file path))
    (custom-file path)
    (customize-save-variable 'custom-buffer-verbose-help #f)
    (let ((text (file-text path)))
      (test-equal "there is one custom-set-icons form" 1
                  (count-substring "(custom-set-icons" text))
      (test-assert "and the icon's saved spec is in it"
                   (string-search
                    "'(cus-edit-test-icon ((symbol \"Y\")))" text)))
    (customize-save-variable 'custom-buffer-verbose-help #t)
    (test-equal "a second save replaces the icon form too" 1
                (count-substring "(custom-set-icons"
                                 (file-text path)))
    (custom-file #f)))
(custom-buffer-verbose-help #t)
(test-end "schemacs_cus_edit_icons")
