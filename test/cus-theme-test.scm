;; `(schemacs cus-theme)` - the Custom theme editor, chooser and writer,
;; exercised headlessly with `(schemacs test-display)`. Every text
;; expectation is what Emacs 31.1 produces for the same operations, and
;; the written file is this tree's Scheme theme format (`define-theme`,
;; `custom-theme-set-variables`, `custom-theme-set-faces`,
;; `provide-theme`) - the one departure the library's header names.
;;
;; The theme directory is a fixed `/tmp` path of this suite's own (the
;; suite runner's rule), parameterized as `custom-theme-directory' so
;; nothing is written into the user's config.

(import
 (scheme base)
 (only (scheme file) call-with-input-file delete-file)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display)
 (only (schemacs frame) new-frame *current-frame* *echo-area-buffer*
       *default-frame-alist* frame-selected-window set-window-buffer!
       *frame-list*)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       with-current-buffer get-buffer major-mode mode-name)
 (only (schemacs editfns) buffer-string point-min point-max goto-char)
 (only (schemacs character) kbd)
 (only (schemacs keyboard) key-binding)
 (only (schemacs fileio) file-exists-p file-directory-p)
 (only (schemacs files) expand-file-name delete-directory)
 (only (schemacs fns) nth string-search)
 (only (schemacs intervals) get put)
 (only (schemacs search) search-forward)
 ;; The xref buttons `describe-theme-1` makes, and the stacks they
 ;; navigate.
 (only (schemacs button) button-at button-type button-get push-button)
 (only (schemacs help) help-xref-stack help-xref-forward-stack help-xref-stack-item)
 (only (schemacs cus-edit) Custom-buffer-done copy-theme-options
       customize-set-variable custom-file custom-unlispify-tag-names)
 (only (schemacs wid-edit) widget-forward widget-backward widget-get
       widget-value widget-value-set)
 (only (schemacs theme) load-theme custom-theme-enabled-p
       theme-list-variants theme-choose-variant toggle-theme
       custom-reset-variables
       *custom-enabled-themes* *custom-safe-themes*
       *custom-theme-directory* *custom-theme-load-path*
       custom-theme--user-directory custom-theme-p)
 (only (schemacs cus-theme) customize-create-theme custom-new-theme-mode
       custom-new-theme-mode-map custom-theme-name custom-theme-description
       custom-theme-variables custom-theme-faces custom-theme-add-variable
       custom-theme-add-face custom-theme-write custom-theme-write-variables
       custom-theme-write-faces custom-theme-merge-theme
       custom-theme-revert custom-theme-visit-theme
       custom-theme-checkbox-toggle custom-theme-summary
       custom-theme-choose-mode custom-theme-choose-mode-map
       custom--listed-themes customize-themes describe-theme
       describe-theme-from-file describe-theme-1))

(define theme-dir "/tmp/schemacs-cus-theme-test/")
(define theme-file (expand-file-name "suite-theme-theme.scm" theme-dir))
(define custom-file-path (expand-file-name "suite-custom.scm" theme-dir))

(define (clean-theme-dir!)
  (for-each (lambda (f)
              (when (file-exists-p f) (delete-file f)))
            (list theme-file custom-file-path))
  (when (file-directory-p theme-dir)
    (delete-directory theme-dir)))

;; A timed-out earlier run leaves the theme file behind, and
;; `custom-theme-write' asks before overwriting it - with no input to
;; answer, so the suite would hang.  Start from a clean directory.
(clean-theme-dir!)

(define (file-text path)
  (call-with-input-file path
    (lambda (port)
      (let loop ((acc '()))
        (let ((c (read-char port)))
          (if (eof-object? c)
              (list->string (reverse acc))
              (loop (cons c acc))))))))

(define (string-contains? hay needle)
  (and (string-search needle hay) #t))

(define (test-display)
  (make <test-display>))

(define *display* (test-display))
(current-display *display*)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))
(define ed (allocate-buffer))
(define frame (new-frame ed 40 100))

(define (theme-text)
  (with-current-buffer "*Custom Theme*" (buffer-string)))

(test-begin "schemacs_cus_theme")

(parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
               (*frame-list* (list frame))
               (*custom-theme-directory* theme-dir)
               (*custom-theme-load-path* '(custom-theme-directory))
               (custom-file custom-file-path)
               (*custom-safe-themes* #t))
  (set-window-buffer! (frame-selected-window frame) ed)
  (*current-buffer* ed)

  ;; The mode and its map.
  (customize-create-theme)
  (test-assert "the Custom Theme buffer exists"
               (with-current-buffer (get-buffer "*Custom Theme*") #t))
  (test-equal "it is in custom-new-theme-mode" 'custom-new-theme-mode
              (with-current-buffer "*Custom Theme*" (major-mode)))
  (test-equal "whose mode line name is Custom-Theme" "Custom-Theme"
              (with-current-buffer "*Custom Theme*" (mode-name)))
  (test-equal "the mode is a special mode" 'special
              (get 'custom-new-theme-mode 'mode-class))
  (test-assert "C-x C-s is the theme writer"
               (with-current-buffer "*Custom Theme*"
                 (eq? (key-binding (kbd "C-x C-s")) custom-theme-write)))
  (test-assert "q is Custom-buffer-done"
               (with-current-buffer "*Custom Theme*"
                 (eq? (key-binding (kbd "q")) Custom-buffer-done)))
  (test-assert "n and p move between widgets"
               (with-current-buffer "*Custom Theme*"
                 (and (eq? (key-binding (kbd "n")) widget-forward)
                      (eq? (key-binding (kbd "p")) widget-backward))))

  ;; The fresh buffer lists the standard faces and no variables.
  (test-equal "the default face list is in the buffer" 56
              (with-current-buffer "*Custom Theme*"
                (length (custom-theme-faces))))
  (test-equal "and no theme variables yet" 0
              (with-current-buffer "*Custom Theme*"
                (length (custom-theme-variables))))
  (test-assert "the name, description and both sections are on screen"
               (let ((text (theme-text)))
                 (and (string-contains? text "Theme name : ")
                      (string-contains? text "Description: ")
                      (string-contains? text "Theme faces:")
                      (string-contains? text "Theme variables:")
                      (string-contains? text "Insert Additional Face")
                      (string-contains? text "Insert Variable"))))

  ;; Adding a variable and a face.
  (with-current-buffer "*Custom Theme*"
    (custom-theme-add-variable 'custom-unlispify-tag-names #f))
  (test-equal "adding a variable makes one entry" 1
              (with-current-buffer "*Custom Theme*"
                (length (custom-theme-variables))))
  (test-equal "and its checkbox is checked"
              #t
              (with-current-buffer "*Custom Theme*"
                (widget-value (nth 1 (car (custom-theme-variables))))))
  (with-current-buffer "*Custom Theme*"
    (custom-theme-add-face 'region '((t (:foreground "red")))))
  (test-equal "adding a listed face replaces its entry" 56
              (with-current-buffer "*Custom Theme*"
                (length (custom-theme-faces))))
  (test-equal "with the given spec as its shown value"
              '((t (:foreground "red")))
              (with-current-buffer "*Custom Theme*"
                (widget-get (nth 2 (assq 'region (custom-theme-faces)))
                            ':shown-value)))

  ;; Writing the theme.
  (with-current-buffer "*Custom Theme*"
    (widget-value-set (custom-theme-name) "suite-theme")
    (widget-value-set (custom-theme-description) "Suite theme.")
    (custom-theme-write))
  (test-assert "the theme file was written"
               (file-exists-p theme-file))
  (let ((text (file-text theme-file)))
    (test-assert "with the header comment"
                 (string-contains? text
                                  ";;; suite-theme-theme.scm --- created by Customize"))
    (test-assert "the theme's own import"
                 (string-contains? text "(import (schemacs theme))"))
    (test-assert "a define-theme with the description"
                 (string-contains? text
                                  "(define-theme suite-theme\n  \"Suite theme.\")"))
    (test-assert "the variable in custom-theme-set-variables"
                 (string-contains? text
                                  "(custom-theme-set-variables\n 'suite-theme\n '(custom-unlispify-tag-names #f))"))
    (test-assert "the face in custom-theme-set-faces"
                 (string-contains? text "(custom-theme-set-faces\n 'suite-theme"))
    (test-assert "with the region's spec"
                 (string-contains? text
                                  "'(region ((t (:foreground \"red\"))))"))
    (test-assert "and a provide-theme"
                 (string-contains? text "(provide-theme 'suite-theme)")))

  ;; Loading it back.
  (test-assert "the written theme loads"
               (begin
                 (load-theme 'suite-theme #t)
                 #t))
  (test-assert "and is enabled"
               (custom-theme-enabled-p 'suite-theme))
  (test-assert "and its face setting is recorded"
               (let loop ((s (or (get 'suite-theme 'theme-settings) '())))
                 (cond ((null? s) #f)
                       ((and (eq? (car (car s)) 'theme-face)
                             (eq? (nth 1 (car s)) 'region))
                        (equal? (nth 3 (car s))
                                '((t (:foreground "red")))))
                       (else (loop (cdr s))))))

  ;; Describing it.
  (describe-theme 'suite-theme)
  (let ((help (with-current-buffer (get-buffer "*Help*") (buffer-string))))
    ;; The quote around the file name is `substitute-command-keys`',
    ;; so it is curved on a display and grave in a batch Emacs - the
    ;; assertion is on the words and the name, not the quote.
    (test-assert "describe-theme names the theme and its file"
                 (and (string-contains? help "suite-theme is a custom theme")
                      (string-contains? help "suite-theme-theme.scm")))
    (test-assert "says it is loaded and enabled"
                 (string-contains? help "It is loaded and enabled."))
    (test-assert "and prints its documentation"
                 (string-contains? help "Documentation:\nSuite theme.")))
  (test-equal "describe-theme-from-file reads the docstring"
              "Suite theme."
              (describe-theme-from-file 'suite-theme theme-file))
  (test-equal "and its short form is the first line"
              "Suite theme."
              (describe-theme-from-file 'suite-theme theme-file #t))

  ;; The theme's references are buttons - `help-theme-def` on the file
  ;; name and `help-theme-edit` on "customize" - and describing the same
  ;; theme again stacks the first description, which puts a [back]
  ;; button at the end of the buffer.
  (test-begin "schemacs_cus_theme_xref")
  (describe-theme 'suite-theme)
  (with-current-buffer "*Help*"
    (goto-char (point-min))
    (let* ((end (search-forward "suite-theme-theme.scm"))
           (button (button-at (- end 3))))
      (test-assert "the file name is a help-theme-def button"
                   (and button (eq? (button-type button) 'help-theme-def)))
      (test-equal "whose help-args are the theme's file"
                  (list theme-file)
                  (and button (button-get button 'help-args))))
    (goto-char (point-min))
    (let* ((end (search-forward "customize"))
           (button (button-at (- end 5))))
      (test-assert "`customize' is a help-theme-edit button"
                   (and button (eq? (button-type button) 'help-theme-edit)))
      (test-equal "whose help-args are the theme"
                  (list 'suite-theme)
                  (and button (button-get button 'help-args))))
    ;; The earlier description is on the stack now, and this buffer
    ;; ends with the [back] reference to it.
    (test-assert "a second description stacks the first"
                 (pair? (help-xref-stack)))
    (test-equal "with the theme as its item"
                'suite-theme
                (car (cddr (car (help-xref-stack)))))
    (goto-char (point-min))
    (let* ((end (search-forward "[back]"))
           (button (button-at (- end 2))))
      (test-assert "and a [back] button is added"
                   (and button (eq? (button-type button) 'help-back)))
      ;; Follow it: the stack empties and the forward stack fills.
      (push-button (- end 2))
      (test-equal "following [back] pops the stack" '()
                  (help-xref-stack))
      (test-equal "and pushes the forward stack"
                  'suite-theme
                  (car (cddr (car (help-xref-forward-stack)))))))
  ;; Following "customize" opens the theme for editing.
  (describe-theme 'suite-theme)
  (with-current-buffer "*Help*"
    (goto-char (point-min))
    (let ((end (search-forward "customize")))
      (push-button (- end 5))))
  (test-assert "following `customize' makes the Custom Theme buffer"
               (with-current-buffer (get-buffer "*Custom Theme*") #t))
  (test-equal "editing the theme that was described"
              "suite-theme"
              (with-current-buffer "*Custom Theme*"
                ;; `custom-theme-name` holds the name *widget*, as in
                ;; Emacs; its value is the theme's name.
                (widget-value (custom-theme-name))))
  (test-end "schemacs_cus_theme_xref")

  ;; The chooser.
  (customize-themes)
  (test-equal "the theme chooser is in custom-theme-choose-mode"
              'custom-theme-choose-mode
              (with-current-buffer "*Custom Themes*" (major-mode)))
  (test-assert "the chooser lists the theme with its summary"
               (let ((text (with-current-buffer "*Custom Themes*"
                             (buffer-string))))
                 (and (string-contains? text "suite-theme")
                      (string-contains? text " -- Suite theme."))))
  (test-assert "the chooser's entry for the theme is checked"
               ;; Emacs's `custom-theme-enabled-p` answers the tail list
               ;; `(theme)` (a `memq`), and the toggle widget keeps that
               ;; non-nil value - measured on Emacs; the checkbox is
               ;; "on" for any non-nil value.
               (with-current-buffer "*Custom Themes*"
                 (and (widget-value (cdr (assq 'suite-theme
                                                (custom--listed-themes))))
                      #t)))
  (test-equal "custom-theme-summary answers the docstring's first line"
              "Suite theme."
              (custom-theme-summary 'suite-theme))

  ;; Toggling the theme off and on again, through the checkbox handler.
  (with-current-buffer "*Custom Themes*"
    (custom-theme-checkbox-toggle
     (cdr (assq 'suite-theme (custom--listed-themes)))))
  (test-assert "clicking the checkbox disables the theme"
               (not (custom-theme-enabled-p 'suite-theme)))
  (with-current-buffer "*Custom Themes*"
    (custom-theme-checkbox-toggle
     (cdr (assq 'suite-theme (custom--listed-themes)))))
  (test-assert "and clicking it again enables it"
               (custom-theme-enabled-p 'suite-theme))

  ;; Visiting an existing theme to edit it.
  (customize-create-theme 'suite-theme)
  (test-equal "visiting a theme puts its name in the name field"
              "suite-theme"
              (with-current-buffer "*Custom Theme*"
                (widget-value (custom-theme-name))))
  (test-equal "and its variable in the variables section" 1
              (with-current-buffer "*Custom Theme*"
                (length (custom-theme-variables))))
  (test-equal "and its face spec in the faces section"
              '((t (:foreground "red")))
              (with-current-buffer "*Custom Theme*"
                (widget-get (nth 2 (assq 'region (custom-theme-faces)))
                            ':shown-value)))
  (with-current-buffer "*Custom Theme*"
    (custom-theme-revert #f #t))
  (test-equal "reverting rebuilds the same theme's buffer" "suite-theme"
              (with-current-buffer "*Custom Theme*"
                (widget-value (custom-theme-name))))

  ;; Merging into a fresh theme buffer.
  (customize-create-theme)
  (test-equal "a fresh buffer has no variables" 0
              (with-current-buffer "*Custom Theme*"
                (length (custom-theme-variables))))
  (custom-theme-merge-theme 'suite-theme)
  (test-equal "merging brings in the theme's variable" 1
              (with-current-buffer "*Custom Theme*"
                (length (custom-theme-variables))))
  (test-equal "and its face spec"
              '((t (:foreground "red")))
              (with-current-buffer "*Custom Theme*"
                (widget-get (nth 2 (assq 'region (custom-theme-faces)))
                            ':shown-value)))

  ;; The `user' theme branch: the migration text and checkbox.
  (let ((old (get 'user 'theme-settings)))
    (put 'user 'theme-settings
         (list (list 'theme-value 'custom-unlispify-tag-names 'user
                     '(quote #t))))
    (customize-create-theme 'user)
    (test-assert "the user theme buffer explains the migration"
                 (let ((text (theme-text)))
                   (and (string-contains?
                         text
                         "This buffer contains all the Custom settings you have made.")
                        (string-contains?
                         text
                         "Remove saved theme settings from Custom save file."))))
    (test-equal "and carries the user theme's variable" 1
                (with-current-buffer "*Custom Theme*"
                  (length (custom-theme-variables))))
    (put 'user 'theme-settings old)))

;;----------------------------------------------------------------
;; The theme commands (`custom.el:1435'-`:1850'): variants, reset and
;; copying a theme's options. The no-active-theme answer and the alias
;; are Emacs's; the copying is checked on the suite's own theme file.
;;----------------------------------------------------------------

(test-begin "schemacs_cus_theme_commands")
(parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
               (*frame-list* (list frame))
               (*custom-theme-directory* theme-dir)
               (*custom-theme-load-path* '(custom-theme-directory))
               (custom-file custom-file-path)
               (*custom-safe-themes* #t))
  (test-assert "toggle-theme is theme-choose-variant"
               (eq? toggle-theme theme-choose-variant))

  (put 'var-a 'theme-properties '(:family fam))
  (put 'var-b 'theme-properties '(:family fam))
  (put 'var-c 'theme-properties '(:family other))
  (test-equal "theme-list-variants answers the same family, minus THEME"
              '(var-b)
              (theme-list-variants 'var-a (list 'var-a 'var-b 'var-c)))

  (parameterize ((*custom-enabled-themes* '()))
    (test-equal "theme-choose-variant with no active theme is a user-error"
                'user-error
                (guard (e (#t 'user-error))
                  (theme-choose-variant))))

  (put 'var-x 'theme-value '((user (quote 1))))
  (custom-reset-variables (list 'var-x))
  (test-equal "custom-reset-variables removes the user setting"
              #f (get 'var-x 'theme-value))

  ;; Copying a theme's options: the suite's theme sets
  ;; `custom-unlispify-tag-names' to nil, whose standard value is t, so
  ;; the copy applies without asking.
  (load-theme 'suite-theme #t #t)
  (test-equal "the option starts at its standard value" #t
              (custom-unlispify-tag-names))
  (copy-theme-options 'suite-theme)
  (test-equal "copy-theme-options applies the theme's value" #f
              (custom-unlispify-tag-names))
  ;; Put the option back for the rest of the suite.
  (customize-set-variable 'custom-unlispify-tag-names #t))
(test-end "schemacs_cus_theme_commands")

;; Clean up the suite's theme directory.
(clean-theme-dir!)

(test-end "schemacs_cus_theme")
