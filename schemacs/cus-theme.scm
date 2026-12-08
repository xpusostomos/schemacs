(define-library (schemacs cus-theme)
  ;; GNU Emacs's `lisp/cus-theme.el' - "custom theme creation user
  ;; interface": the `*Custom Theme*' editor, the `*Custom Themes*'
  ;; chooser, the theme writer and `describe-theme'.
  ;;
  ;; **The theme file written is this tree's Scheme format.** Emacs
  ;; writes `NAME-theme.el' in Elisp - `deftheme',
  ;; `custom-theme-set-variables', `custom-theme-set-faces',
  ;; `provide-theme'. A theme here is `NAME-theme.scm' (see
  ;; `(schemacs theme)'), and the writer emits the same content in that
  ;; shape: `(import (schemacs theme))', `define-theme' with the
  ;; docstring, the two `custom-theme-set-*' calls with their arguments
  ;; as data, and `provide-theme'. Everything else - the buffer, the
  ;; widgets, the chooser, the messages - is Emacs's, clause for clause.
  ;;
  ;; **The user's theme directory** stands in for Emacs's
  ;; `custom-theme-directory' defcustom, whose default here is `#f'
  ;; ("unset") with `custom-theme--load-path' falling back to
  ;; `$XDG_CONFIG_HOME/schemacs' - the same fallback the writer uses, so
  ;; a written theme is found again by `load-theme'.
  ;;
  ;; **`describe-theme`'s two xref buttons are plain text**: the
  ;; `help-theme-def`/`help-theme-edit` button types are
  ;; `help-mode.el`'s `define-button-type` forms, and that machinery is
  ;; not ported. The file name and the "customize" hint are printed as
  ;; text instead; everything around them is the C's.
  ;;
  ;; **Buffer-local variables are accessor pairs**
  ;; (`custom-theme-name`/`set!custom-theme-name`, ...) as everywhere in
  ;; this tree: Emacs `defvar`s them and the commands
  ;; `make-local-variable`/`setq-local` them; here the slot is the
  ;; buffer's, and the reader answers the global default Emacs's
  ;; `defvar` would have installed.
  ;;
  ;; `custom-theme-allow-multiple-selections` is an Emacs defcustom, so
  ;; its global value is a `define-custom` parameter; the chooser
  ;; buffer's local slot is made by hand where Emacs calls
  ;; `make-local-variable`.
  ;;
  ;; `defvar-keymap`'s `:full t` is not modelled (this tree's keymaps do
  ;; not carry that flag); `:suppress t` is `suppress-keymap` and
  ;; `:parent` is `make-composed-keymap` (`keymap.scm`, placed there from
  ;; `subr.el` because it needs `keymapp`).
  ;;
  ;; The interactive value reader `symbol-value` in
  ;; `custom-theme-add-variable` is the custom variable's own getter - a
  ;; user option is a parameter here, as `(schemacs custom)` describes.

  (export customize-create-theme custom-new-theme-mode
          custom-new-theme-mode-map custom-new-theme-mode-hook
          custom-theme-name set!custom-theme-name
          custom-theme-variables set!custom-theme-variables
          custom-theme-faces set!custom-theme-faces
          custom-theme-description set!custom-theme-description
          custom-theme-insert-variable-marker
          set!custom-theme-insert-variable-marker
          custom-theme-insert-face-marker
          set!custom-theme-insert-face-marker
          custom-theme-revert
          custom-theme-add-variable custom-theme-add-var-1
          custom-theme-add-face custom-theme-add-face-1
          custom-theme-visit-theme custom-theme-merge-theme
          custom-theme-write custom-theme-write-variables
          custom-theme-write-faces
          describe-theme describe-theme-from-file describe-theme-1
          *custom-theme-allow-multiple-selections*
          custom-theme-allow-multiple-selections
          set!custom-theme-allow-multiple-selections
          custom-theme-choose-mode custom-theme-choose-mode-map
          custom-theme-choose-mode-hook
          customize-themes
          custom--listed-themes set!custom--listed-themes
          custom-theme-summary custom-theme-checkbox-toggle
          custom-describe-theme custom-theme-save
          custom-theme-selections-toggle)

  (import
    (scheme base)
    (scheme eval)
    ;; `symbol->string`, `read`, `eof-object?`, `call-with-input-file`,
    ;; `getenv` and `string-append` - the reader and path helpers.
    (only (guile)
      current-module symbol->string string-append read eof-object?
      call-with-input-file getenv)
    (schemacs command)
    (schemacs keymap)
    (schemacs core derived)
    (only (schemacs character) kbd)
    (only (schemacs simple) special-mode special-mode-map)
    (only (schemacs subr)
      with-temp-buffer split-string intern delq ignore suppress-keymap)
    (only (schemacs buffer)
      get-buffer-create get-buffer erase-buffer
      current-buffer with-current-buffer buffer-local-value
      set-buffer-local-value! delete-all-overlays use-local-map
      local-variable-p major-mode set!buffer-file-name
      *inhibit-read-only*)
    (only (schemacs window) switch-to-buffer)
    (only (schemacs editfns)
      insert goto-char point point-min following-char bolp
      line-beginning-position message format propertize user-login-name
      save-excursion point-marker)
    (only (schemacs print)
      *standard-output* prin1 princ prin1-to-string)
    (only (schemacs fns) nth mapcar)
    (only (schemacs marker) set-marker)
    (only (schemacs files)
      expand-file-name file-exists-p
      make-directory locate-file save-buffer insert-file-contents
      revert-buffer default-directory y-or-n-p find-file)
    (only (schemacs fileio)
      file-directory-p file-name-as-directory file-name-nondirectory)
    (only (schemacs faces) facep)
    (only (schemacs intervals) get put)
    (only (schemacs custom) define-custom custom--getter)
    (only (schemacs search) string-match match-string)
    (only (schemacs timefns) format-time-string)
    (only (schemacs theme)
      load-theme disable-theme custom-theme-p custom-theme-enabled-p
      custom-theme-name-valid-p custom-available-themes
      custom-theme--load-path custom-theme--user-directory
      *custom-enabled-themes* *custom-theme-load-path*)
    (only (schemacs cus-edit)
      Custom-buffer-done custom--initialize-widget-variables
      custom-redraw custom-save-all custom-quote custom-unlispify-tag-name
      custom-face-widget-to-spec custom-face-get-current-spec
      customize-save-variable *custom-reset-standard-variables-list*
      *custom-reset-standard-faces-list* custom-mode-link-map)
    (only (schemacs wid-edit)
      widget-keymap widget-create widget-insert widget-setup widget-get
      widget-put widget-value widget-value-set widget-apply
      widget-toggle-action widget-at widget-forward widget-backward)
    (only (schemacs help)
      help-buffer help-setup-xref with-help-window substitute-command-keys
      substitute-quotes)
    ;; The two theme reference types are `help-mode.el`'s
    ;; `define-button-type` forms, defined here because each names a
    ;; command of this library (`find-file` is `files.scm`'s,
    ;; `customize-create-theme` is below); help-mode cannot import them
    ;; back. A named placement departure; the types inherit from
    ;; help-mode's `help-xref` button type.
    (only (schemacs help-mode) help-insert-xref-button)
    (only (schemacs button) define-button-type)
    (only (schemacs help-fns) describe-variable read-face-name face-at-point)
    (only (schemacs minibuffer)
      completing-read read-from-minibuffer read-variable))

  (begin

    (define custom-new-theme-mode-hook (make-parameter '()))
    (define custom-theme-choose-mode-hook (make-parameter '()))

    (define (%theme-local name default)
      ;; One Emacs buffer-local variable's slot in the current buffer.
      ;; Emacs `defvar`s these and `make-local-variable`s them; here the
      ;; buffer's slot is the storage, and the reader answers the global
      ;; default Emacs's `defvar` would have installed.
      ;;--------------------------------------------------------------
      (buffer-local-value (current-buffer) name default))

    (define (%set-theme-local! name value)
      (set-buffer-local-value! (current-buffer) name value))

    ;;----------------------------------------------------------------
    ;; The mode (`cus-theme.el:35'-`:51')
    ;;----------------------------------------------------------------

    (define custom-new-theme-mode-map (make-sparse-keymap))
    (set-keymap-parent custom-new-theme-mode-map
                       (make-composed-keymap
                        (list widget-keymap special-mode-map)))
    (suppress-keymap custom-new-theme-mode-map)
    ;; The four keys are bound at the end of the file, after the commands
    ;; they name: `custom-theme-write` is defined below this map, and a
    ;; `define-key` resolves its value when the form runs (Emacs's
    ;; `defvar-keymap` stores the symbols and the obarray resolves them
    ;; at keypress time).

    (define-derived-mode (custom-new-theme-mode #f "Custom-Theme"
                                                custom-new-theme-mode-map
                                                custom-new-theme-mode-hook)
      "Major mode for editing Custom themes.
Do not call this mode function yourself.  It is meant for internal use."
      (use-local-map custom-new-theme-mode-map)
      (custom--initialize-widget-variables)
      (set-buffer-local-value! (current-buffer) 'revert-buffer-function
                               custom-theme-revert))

    (put 'custom-new-theme-mode 'mode-class 'special)

    ;;----------------------------------------------------------------
    ;; The buffer's state (`cus-theme.el:53'-`:85')
    ;;----------------------------------------------------------------

    (define (custom-theme-name) (%theme-local 'custom-theme-name #f))
    (define (set!custom-theme-name value)
      (%set-theme-local! 'custom-theme-name value))

    ;; Each element has the form (VAR CHECKBOX-WIDGET VAR-WIDGET).
    (define (custom-theme-variables) (%theme-local 'custom-theme-variables '()))
    (define (set!custom-theme-variables value)
      (%set-theme-local! 'custom-theme-variables value))

    ;; Each element has the form (FACE CHECKBOX-WIDGET FACE-WIDGET).
    (define (custom-theme-faces) (%theme-local 'custom-theme-faces '()))
    (define (set!custom-theme-faces value)
      (%set-theme-local! 'custom-theme-faces value))

    (define (custom-theme-description) (%theme-local 'custom-theme-description #f))
    (define (set!custom-theme-description value)
      (%set-theme-local! 'custom-theme-description value))

    (define (custom-theme--migrate-settings)
      (%theme-local 'custom-theme--migrate-settings #f))
    (define (set!custom-theme--migrate-settings value)
      (%set-theme-local! 'custom-theme--migrate-settings value))

    (define (custom-theme-insert-variable-marker)
      (%theme-local 'custom-theme-insert-variable-marker #f))
    (define (set!custom-theme-insert-variable-marker value)
      (%set-theme-local! 'custom-theme-insert-variable-marker value))

    (define (custom-theme-insert-face-marker)
      (%theme-local 'custom-theme-insert-face-marker #f))
    (define (set!custom-theme-insert-face-marker value)
      (%set-theme-local! 'custom-theme-insert-face-marker value))

    (define custom-theme--listed-faces-default
      ;; GNU Emacs's `custom-theme--listed-faces' (`cus-theme.el:63').
      ;;--------------------------------------------------------------
      '(default cursor fixed-pitch
        variable-pitch escape-glyph homoglyph
        minibuffer-prompt highlight region
        shadow secondary-selection trailing-whitespace
        font-lock-bracket-face font-lock-builtin-face
        font-lock-comment-delimiter-face font-lock-comment-face
        font-lock-constant-face font-lock-delimiter-face
        font-lock-doc-face font-lock-doc-markup-face
        font-lock-escape-face font-lock-function-call-face
        font-lock-function-name-face
        font-lock-keyword-face font-lock-negation-char-face
        font-lock-number-face font-lock-misc-punctuation-face
        font-lock-operator-face font-lock-preprocessor-face
        font-lock-property-name-face font-lock-property-use-face
        font-lock-punctuation-face
        font-lock-regexp-grouping-backslash
        font-lock-regexp-grouping-construct
        font-lock-string-face font-lock-type-face
        font-lock-variable-name-face
        font-lock-variable-use-face
        font-lock-warning-face button link link-visited fringe
        header-line tooltip mode-line mode-line-buffer-id
        mode-line-emphasis mode-line-highlight mode-line-inactive
        isearch isearch-fail lazy-highlight match next-error
        query-replace))

    (define (custom-theme--listed-faces)
      (%theme-local 'custom-theme--listed-faces
                    custom-theme--listed-faces-default))
    (define (set!custom-theme--listed-faces value)
      (%set-theme-local! 'custom-theme--listed-faces value))

    (define (custom-theme--save-name) (%theme-local 'custom-theme--save-name #f))
    (define (set!custom-theme--save-name value)
      (%set-theme-local! 'custom-theme--save-name value))

    ;;----------------------------------------------------------------
    ;; Creating the buffer (`cus-theme.el:90'-`:220')
    ;;----------------------------------------------------------------

    (define (%theme-eval form)
      ;; Emacs's `(eval (pop values))' in `customize-create-theme'. A
      ;; theme file's entry is data; Customize stores `(quote VALUE)'.
      ;;--------------------------------------------------------------
      (if (procedure? form)
          (form)
          (guard (e (#t form))
            (eval form (current-module)))))

    (define-command (customize-create-theme . rest)
      "Create or edit a custom theme.
THEME, if non-nil, should be an existing theme to edit.  If THEME
is `user', the resulting *Custom Theme* buffer also contains a
checkbox for removing the theme settings specified in the buffer
from the Custom save file.
BUFFER, if non-nil, should be a buffer to use; the default is
named *Custom Theme*."
      (interactive '())
      (let ((theme (and (pair? rest) (car rest)))
            (buffer (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (switch-to-buffer (get-buffer-create (or buffer "*Custom Theme*")))
        (parameterize ((*inhibit-read-only* #t))
          (erase-buffer)
          (delete-all-overlays (current-buffer)))
        (custom-new-theme-mode)
        (set!custom-theme-name #f)
        (set!custom-theme--save-name theme)
        (set!custom-theme-faces '())
        (set!custom-theme-variables '())
        (set!custom-theme-description "")
        (set!custom-theme--migrate-settings #f)
        (set!custom-theme-insert-face-marker #f)
        (set!custom-theme-insert-variable-marker #f)
        (set!custom-theme--listed-faces custom-theme--listed-faces-default)
        (when (called-interactively? customize-create-theme)
          (unless (y-or-n-p "Include basic face customizations in this theme? ")
            (set!custom-theme--listed-faces '())))

        (let ((vars '()) (values '()) (faces '()) (face-specs '()))

          ;; Load the theme settings. Emacs pushes onto the four lists
          ;; and then `pop`s them, so the widgets come out oldest first;
          ;; `theme-settings` is newest first, so walk it reversed.
          (when theme
            (if (eq? theme 'user)
                (widget-insert "This buffer contains all the Custom settings you have made.
You can convert them into a new custom theme, and optionally
remove them from your saved Custom file.\n\n")
                (load-theme theme #f #t))

            (for-each
             (lambda (setting)
               (if (eq? (car setting) 'theme-value)
                   (begin (set! vars (cons (nth 1 setting) vars))
                          (set! values (cons (nth 3 setting) values)))
                   (begin (set! faces (cons (nth 1 setting) faces))
                          (set! face-specs (cons (nth 3 setting) face-specs)))))
             ;; Elisp's `(reverse nil)` is nil; a theme with no settings
             ;; has never had the property written.
             (reverse (or (get theme 'theme-settings) '()))))

          (widget-create 'push-button
                         ':tag " Visit Theme "
                         ':help-echo "Insert the settings of a pre-defined theme."
                         ':action (lambda (widget . rest)
                                    (call-interactively
                                     custom-theme-visit-theme)))
          (widget-insert "  ")
          (widget-create 'push-button
                         ':tag " Merge Theme "
                         ':help-echo "Merge in the settings of a pre-defined theme."
                         ':action (lambda (widget . rest)
                                    (call-interactively
                                     custom-theme-merge-theme)))
          (widget-insert "  ")
          (widget-create 'push-button
                         ':tag " Revert "
                         ':help-echo "Revert this buffer to its original state."
                         ':action (lambda (widget . rest) (revert-buffer)))

          (widget-insert "\n\nTheme name : ")
          (set!custom-theme-name
               (widget-create 'editable-field
                              ':value (if (and theme (not (eq? theme 'user)))
                                          (symbol->string theme)
                                          "")))
          (widget-insert "Description: ")
          (set!custom-theme-description
           (widget-create 'text ':format "%v"
                          ':value (or (and theme
                                           (get theme 'theme-documentation))
                                      (format-time-string
                                       "Created %Y-%m-%d."))))
          (widget-create 'push-button
                         ':notify custom-theme-write
                         " Save Theme ")
          (when (eq? theme 'user)
            (set!custom-theme--migrate-settings #t)
            (widget-insert "  ")
            (widget-create 'checkbox
                           ':value (custom-theme--migrate-settings)
                           ':action
                           (lambda (widget . rest)
                             (when (widget-value widget)
                               (widget-toggle-action
                                widget (and (pair? rest) (car rest)))
                               (set!custom-theme--migrate-settings
                                (widget-value widget)))))
            (widget-insert
             (propertize " Remove saved theme settings from Custom save file."
                         'face '(variable-pitch (:height 0.9)))))

          ;; If THEME is non-nil, insert all of that theme's faces.
          ;; Otherwise, insert those in `custom-theme--listed-faces'.
          (widget-insert "\n\n  Theme faces:\n ")
          (if theme
              (let loop ((fs faces) (specs face-specs))
                (when (pair? fs)
                  (custom-theme-add-face-1 (car fs)
                                           (and (pair? specs) (car specs)))
                  (loop (cdr fs) (if (pair? specs) (cdr specs) '()))))
              (for-each (lambda (face) (custom-theme-add-face-1 face #f))
                        (custom-theme--listed-faces)))
          (set!custom-theme-insert-face-marker (point-marker))
          (widget-insert " ")
          (widget-create 'push-button
                         ':tag "Insert Additional Face"
                         ':help-echo "Add another face to this theme."
                         ':follow-link 'mouse-face
                         ':button-face 'custom-link
                         ':mouse-face 'highlight
                         ':pressed-face 'highlight
                         ':action (lambda (widget . rest)
                                    (call-interactively
                                     custom-theme-add-face)))

          ;; If THEME is non-nil, insert all of that theme's variables.
          (widget-insert "\n\n  Theme variables:\n ")
          (if theme
              (let loop ((vs vars) (vals values))
                (when (pair? vs)
                  ;; The synthetic settings are skipped (Emacs `pop`s
                  ;; both lists without inserting anything).
                  (unless (eq? (car vs) '*custom-enabled-themes*)
                    (custom-theme-add-var-1 (car vs)
                                            (%theme-eval (car vals))))
                  (loop (cdr vs) (cdr vals))))
              '())
          (set!custom-theme-insert-variable-marker (point-marker))
          (widget-insert " ")
          (widget-create 'push-button
                         ':tag "Insert Variable"
                         ':help-echo "Add another variable to this theme."
                         ':follow-link 'mouse-face
                         ':button-face 'custom-link
                         ':mouse-face 'highlight
                         ':pressed-face 'highlight
                         ':action (lambda (widget . rest)
                                    (call-interactively
                                     custom-theme-add-variable)))
          (widget-insert #\newline)
          (widget-setup)
          (goto-char (point-min))
          (message ""))))

    (define (custom-theme-revert ignore-auto noconfirm)
      "Revert the current *Custom Theme* buffer.
This is the `revert-buffer-function' for `custom-new-theme-mode'."
      (when (or noconfirm (y-or-n-p "Discard current changes? "))
        (customize-create-theme (custom-theme--save-name) (current-buffer))))

    ;;----------------------------------------------------------------
    ;; Theme variables (`cus-theme.el:228'-`:268')
    ;;----------------------------------------------------------------

    (define-command (custom-theme-add-variable var value)
      "Add a widget for VAR (a symbol) to the *New Custom Theme* buffer.
VALUE should be a value to which to set the widget; when called
interactively, this defaults to the current value of VAR."
      (interactive
       (let ((v (read-variable "Variable name: ")))
         (list v ((custom--getter v) v))))
      (let ((entry (assq var (custom-theme-variables))))
        (cond ((not entry)
               ;; If VAR is not yet in the buffer, add it.
               (save-excursion
                 (goto-char (custom-theme-insert-variable-marker))
                 (custom-theme-add-var-1 var value)
                 (set-marker (custom-theme-insert-variable-marker) (point))
                 (widget-setup)))
              (else
               ;; Otherwise, alter that var widget.
               (widget-value-set (nth 1 entry) #t)
               (let ((widget (nth 2 entry)))
                 (widget-put widget ':shown-value (list value))
                 (custom-redraw widget))))))

    (define (custom-theme-add-var-1 symbol val)
      (widget-insert " ")
      (let ((checkbox #f) (var-widget #f))
        (set! checkbox (widget-create 'checkbox
                                      ':value #t
                                      ':help-echo "Enable/disable this variable."))
        (widget-insert " ")
        (set! var-widget
              (widget-create 'custom-variable
                             ':tag (custom-unlispify-tag-name symbol)
                             ':value symbol
                             ':shown-value (list val)
                             ':notify ignore
                             ':custom-level 0
                             ':custom-state 'hidden
                             ':custom-style 'simple))
        (set!custom-theme-variables
         (cons (list symbol checkbox var-widget)
               (custom-theme-variables))))
      (widget-insert " "))

    ;;----------------------------------------------------------------
    ;; Theme faces (`cus-theme.el:270'-`:312')
    ;;----------------------------------------------------------------

    (define-command (custom-theme-add-face face . rest)
      "Add a widget for FACE (a symbol) to the *New Custom Theme* buffer.
SPEC, if non-nil, should be a face spec to which to set the widget."
      (interactive (list (read-face-name "Face name" (face-at-point t))))
      (let ((spec (and (pair? rest) (car rest))))
        (unless (or (facep face) spec)
          (error "`~a' has no face definition" face))
        (let ((entry (assq face (custom-theme-faces))))
          (cond ((not entry)
                 ;; If FACE is not yet in the buffer, add it.
                 (save-excursion
                   (goto-char (custom-theme-insert-face-marker))
                   (custom-theme-add-face-1 face spec)
                   (set-marker (custom-theme-insert-face-marker) (point))
                   (widget-setup)))
                ;; Otherwise, if SPEC is supplied, alter that face widget.
                (spec
                 (widget-value-set (nth 1 entry) #t)
                 (let ((widget (nth 2 entry)))
                   (widget-put widget ':shown-value spec)
                   (custom-redraw widget)))
                ((called-interactively? custom-theme-add-face)
                 (error "`~a' is already present" face))))))

    (define (custom-theme-add-face-1 symbol spec)
      (widget-insert " ")
      (let ((checkbox #f) (face-widget #f))
        (set! checkbox (widget-create 'checkbox
                                      ':value #t
                                      ':help-echo "Enable/disable this face."))
        (widget-insert " ")
        (set! face-widget
              (widget-create 'custom-face
                             ':tag (custom-unlispify-tag-name symbol)
                             ':documentation-shown #t
                             ':value symbol
                             ':custom-state 'hidden
                             ':custom-style 'simple
                             ':shown-value spec
                             ':sample-indent 34))
        (set!custom-theme-faces
         (cons (list symbol checkbox face-widget)
               (custom-theme-faces))))
      (widget-insert " "))

    ;;----------------------------------------------------------------
    ;; Reading a theme (`cus-theme.el:316'-`:355')
    ;;----------------------------------------------------------------

    (define-command (custom-theme-visit-theme theme)
      "Set up a Custom buffer to edit custom theme THEME."
      (interactive
       (list
        (intern (completing-read
                 "Find custom theme: "
                 (map symbol->string (custom-available-themes))))))
      (unless (custom-theme-name-valid-p theme)
        (error "No valid theme named `~a'" theme))
      (cond ((not (eq? (major-mode) 'custom-new-theme-mode))
             (customize-create-theme theme))
            ((y-or-n-p "Discard current changes? ")
             (set!custom-theme--save-name theme)
             (custom-theme-revert #f #t))))

    (define-command (custom-theme-merge-theme theme)
      "Merge the custom theme THEME's settings into the current buffer."
      (interactive
       (list
        (intern (completing-read
                 "Merge custom theme: "
                 (map symbol->string (custom-available-themes))))))
      (unless (eq? theme 'user)
        (unless (custom-theme-name-valid-p theme)
          (error "Invalid theme name `~a'" theme))
        (load-theme theme #f #t))
      (let ((settings (reverse (or (get theme 'theme-settings) '()))))
        (for-each
         (lambda (setting)
           (let ((option (eq? (car setting) 'theme-value))
                 (name (nth 1 setting))
                 (value (nth 3 setting)))
             (unless (and option
                          ;; Emacs's two names, and this tree's starred
                          ;; spellings of them (define-custom names).
                          (memq name '(*custom-enabled-themes*
                                       *custom-safe-themes*)))
               (if option
                   (custom-theme-add-variable name value)
                   (custom-theme-add-face name value)))))
         settings))
      theme)

    ;;----------------------------------------------------------------
    ;; Writing a theme (`cus-theme.el:357'-`:472')
    ;;----------------------------------------------------------------

    (define (%custom-theme-write-directory)
      ;; The directory `custom-theme-write' writes into. Emacs reads its
      ;; `custom-theme-directory' defcustom, whose default is a string;
      ;; this tree's option is `#f' for "unset", and the fallback is the
      ;; same `$XDG_CONFIG_HOME/schemacs` the theme search uses - so a
      ;; written theme is found by `load-theme` afterwards.
      ;;--------------------------------------------------------------
      (file-name-as-directory
       (or (custom-theme--user-directory)
           (default-directory))))

    (define-command (custom-theme-write . ignore)
      "Write the current custom theme to its theme file."
      (interactive '())
      (let* ((name (widget-value (custom-theme-name)))
             (doc (widget-value (custom-theme-description)))
             (vars (custom-theme-variables))
             (faces (custom-theme-faces))
             (directory (%custom-theme-write-directory))
             (filename #f))
        (when (string=? name "")
          (set! name (read-from-minibuffer "Theme name: " (user-login-name)))
          (widget-value-set (custom-theme-name) name))
        (unless (custom-theme-name-valid-p (intern name))
          (error "Custom themes cannot be named `~a'" name))

        (set! filename (expand-file-name (string-append name "-theme.scm")
                                         directory))
        (and (file-exists-p filename)
             (not (y-or-n-p (format "File %s exists.  Overwrite? " filename)))
             (error "Aborted"))

        (with-temp-buffer
          (unless (file-directory-p directory)
            (make-directory directory #t))
          (set!buffer-file-name (current-buffer) filename)
          (erase-buffer)
          (insert ";;; " name "-theme.scm --- created by Customize\n")
          (insert "(import (schemacs theme))\n\n")
          (insert "(define-theme " name)
          (if doc (insert "\n  \"" doc "\""))
          (insert ")\n")
          (custom-theme-write-variables name (reverse vars))
          (custom-theme-write-faces name (reverse faces))
          (insert "\n(provide-theme '" name ")\n")
          (save-buffer))
        (message "Theme written to %s" filename)

        (when (custom-theme--migrate-settings)
          ;; Remove these settings from the Custom file.
          (parameterize ((*custom-reset-standard-variables-list* '(#t))
                         (*custom-reset-standard-faces-list* '(#t)))
            (for-each
             (lambda (var)
               (when (and (not (eq? (car var) '*custom-enabled-themes*))
                          (widget-get (nth 1 var) ':value))
                 (widget-apply (nth 2 var) ':custom-mark-to-reset-standard)))
             vars)
            (for-each
             (lambda (face)
               (when (widget-get (nth 1 face) ':value)
                 (widget-apply (nth 2 face) ':custom-mark-to-reset-standard)))
             faces)
            (custom-save-all))
          (parameterize ((*custom-theme-load-path*
                          (list 'custom-theme-directory)))
            (load-theme (intern name))))))

    (define (%insert-theme-name theme)
      ;; Emacs `princ`s the theme here: a string prints as its contents and
      ;; a symbol as its name, so `custom-theme-write` can hand either -
      ;; it hands the string the name field holds.
      ;;--------------------------------------------------------------
      (insert (if (symbol? theme) (symbol->string theme) theme)))

    (define (custom-theme-write-variables theme vars)
      "Write a `custom-theme-set-variables' command for THEME.
It includes all variables in list VARS."
      (when (pair? vars)
        (insert "\n(custom-theme-set-variables\n")
        (insert " '")
        (%insert-theme-name theme)
        (insert "\n")
        (for-each
         (lambda (spec)
           (when (widget-get (nth 1 spec) ':value)
             (let* ((symbol (nth 0 spec))
                    (widget (nth 2 spec))
                    (children (widget-get widget ':children))
                    (child (and (pair? children) (car children)))
                    (value (if child
                               (widget-value child)
                               ;; Child is null if the widget is closed
                               ;; (hidden).
                               (car (widget-get widget ':shown-value)))))
               (unless (bolp)
                 (insert "\n"))
               (insert " '(")
               (insert (prin1-to-string symbol))
               (insert " ")
               (insert (prin1-to-string (custom-quote value)))
               (insert ")"))))
         vars)
        (when (bolp)
          (insert " "))
        (insert ")")
        (unless (eq? (following-char) #\newline)
          (insert "\n"))))

    (define (custom-theme-write-faces theme faces)
      "Write a `custom-theme-set-faces' command for THEME.
It includes all faces in list FACES."
      (when (pair? faces)
        (insert "\n(custom-theme-set-faces\n")
        (insert " '")
        (%insert-theme-name theme)
        (insert "\n")
        (for-each
         (lambda (spec)
           ;; Insert the face iff the checkbox widget is checked.
           (when (widget-get (nth 1 spec) ':value)
             (let* ((symbol (nth 0 spec))
                    (widget (nth 2 spec))
                    (children (widget-get widget ':children))
                    (value
                     (cond
                      ((and (pair? children) (car children))
                       (custom-face-widget-to-spec widget))
                      ;; Child is null if the widget is closed (hidden).
                      ((widget-get widget ':shown-value)
                       (widget-get widget ':shown-value))
                      (else (custom-face-get-current-spec symbol)))))
               (when value
                 (insert (if (bolp) " '(" "\n '("))
                 (insert (prin1-to-string symbol))
                 (insert " ")
                 (insert (prin1-to-string value))
                 (insert ")")))))
         faces)
        (when (bolp)
          (insert " "))
        (insert ")")
        (unless (eq? (following-char) #\newline)
          (insert "\n"))))

    ;;----------------------------------------------------------------
    ;; Describing Custom themes (`cus-theme.el:474'-`:545')
    ;;----------------------------------------------------------------

    (define-command (describe-theme theme)
      "Display a description of the Custom theme THEME (a symbol)."
      (interactive
       (list
        (intern (completing-read
                 "Describe custom theme: "
                 (map symbol->string (custom-available-themes))))))
      (unless (custom-theme-name-valid-p theme)
        (error "Invalid theme name `~a'" theme))
      (help-setup-xref (list 'describe-theme theme)
                       (called-interactively? describe-theme))
      (with-help-window (help-buffer)
        (with-current-buffer (*standard-output*)
          (describe-theme-1 theme))))

    (define (custom-theme-file theme)
      ;; The theme's file, from `custom-theme--load-path' - Emacs's
      ;; `NAME-theme.el', this tree's `NAME-theme.scm'.
      ;;--------------------------------------------------------------
      (locate-file (string-append (symbol->string theme) "-theme.scm")
                   (custom-theme--load-path) '("")))

    (define (%theme-file-sexp file)
      ;; The `define-theme' form in FILE (Emacs's `(deftheme ...)'), or
      ;; #f when the file is missing or has none.
      ;;--------------------------------------------------------------
      (and file
           (guard (e (#t #f))
             (call-with-input-file
                 file
               (lambda (port)
                 (let loop ()
                   (let ((form (read port)))
                     (cond ((eof-object? form) #f)
                           ((and (pair? form) (eq? (car form) 'define-theme))
                            form)
                           (else (loop))))))))))

    (define (describe-theme-from-file theme . rest)
      "Describe THEME from its FILE without loading it.

If FILE is nil try to look in `custom-theme-load-path' for the
theme's file using the theme's name.
If SHORT is non-nil, show only the first line of thene's documentation."
      (let* ((file (or (and (pair? rest) (car rest))
                       (custom-theme-file theme)))
             (short (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (sexp (%theme-file-sexp file)))
        (when sexp
          (let ((doc (nth 2 sexp)))
            (if short
                (car (split-string doc "\n"))
                doc)))))

    (define (describe-theme-1 theme)
      (prin1 theme)
      (princ " is a custom theme")
      (let ((fn (custom-theme-file theme))
            (doc #f))
        (when fn
          (princ (substitute-command-keys " in `"))
          (help-insert-xref-button (file-name-nondirectory fn)
                                   'help-theme-def fn)
          (princ (substitute-quotes "'")))
        (princ ".\n")
        (if (custom-theme-p theme)
            (begin
              (if (custom-theme-enabled-p theme)
                  (princ "It is loaded and enabled.")
                  (princ "It is loaded but disabled."))
              (set! doc (get theme 'theme-documentation)))
            (begin
              (princ "It is not loaded.")
              ;; Attempt to grab the theme documentation from file.
              (when fn
                (set! doc (describe-theme-from-file theme fn)))))
        (princ "\n\nDocumentation:\n")
        (princ (if (string? doc)
                   (substitute-command-keys doc)
                   "No documentation available.")))
      (princ "\n\nYou can ")
      (help-insert-xref-button "customize" 'help-theme-edit theme)
      (princ " this theme."))

    ;; The two theme reference types - `help-mode.el:374'-`:382', kept
    ;; beside their help functions (see the import note above).
    ;; `help-theme-def`'s function is `find-file`, imported below; the
    ;; C stores the symbol and lets the obarray resolve it, and a
    ;; procedure is what a button type can hold here.
    (define-button-type 'help-theme-def
      ':supertype 'help-xref
      'help-function find-file
      'help-echo "mouse-2, RET: visit theme file")

    (define-button-type 'help-theme-edit
      ':supertype 'help-xref
      'help-function customize-create-theme
      'help-echo "mouse-2, RET: edit this theme file")

    ;;----------------------------------------------------------------
    ;; Theme chooser (`cus-theme.el:547'-`:740')
    ;;----------------------------------------------------------------

    (define (custom--listed-themes) (%theme-local 'custom--listed-themes '()))
    (define (set!custom--listed-themes value)
      (%set-theme-local! 'custom--listed-themes value))

    (define-custom *custom-theme-allow-multiple-selections* #f
      "Whether to allow multi-selections in the *Custom Themes* buffer."
      :version "24.1"
      :type 'boolean
      :group 'custom-buffer)

    (define (custom-theme-allow-multiple-selections)
      (buffer-local-value (current-buffer)
                          'custom-theme-allow-multiple-selections
                          (*custom-theme-allow-multiple-selections*)))
    (define (set!custom-theme-allow-multiple-selections value)
      (set-buffer-local-value! (current-buffer)
                               'custom-theme-allow-multiple-selections value))

    (define custom-theme-choose-mode-map (make-sparse-keymap))
    (set-keymap-parent custom-theme-choose-mode-map
                       (make-composed-keymap
                        (list widget-keymap special-mode-map)))
    (suppress-keymap custom-theme-choose-mode-map)
    ;; Bound at the end of the file; see the note above the other map.

    (define-derived-mode (custom-theme-choose-mode special-mode "Themes"
                                                   custom-theme-choose-mode-map
                                                   custom-theme-choose-mode-hook)
      "Major mode for selecting Custom themes.
Do not call this mode function yourself.  It is meant for internal use."
      (use-local-map custom-theme-choose-mode-map)
      (custom--initialize-widget-variables)
      (set-buffer-local-value!
       (current-buffer) 'revert-buffer-function
       (lambda (ignore-auto noconfirm)
         (when (or noconfirm (y-or-n-p "Discard current choices? "))
           (customize-themes (current-buffer))))))

    (put 'custom-theme-choose-mode 'mode-class 'special)

    (define-command (customize-themes . rest)
      "Display a selectable list of Custom themes.
When called from Lisp, BUFFER should be the buffer to use; if
omitted, a buffer named *Custom Themes* is used."
      (interactive '())
      (let ((buffer (and (pair? rest) (car rest))))
        (switch-to-buffer (get-buffer-create (or buffer "*Custom Themes*")))
        (parameterize ((*inhibit-read-only* #t))
          (erase-buffer)))
      (custom-theme-choose-mode)
      (set!custom--listed-themes '())
      ;; Emacs's `make-local-variable`: the buffer's own slot, made from
      ;; the global value where it has none yet.
      (unless (local-variable-p 'custom-theme-allow-multiple-selections
                                (current-buffer))
        (set!custom-theme-allow-multiple-selections
         (*custom-theme-allow-multiple-selections*)))
      (when (and (not (custom-theme-allow-multiple-selections))
                 (> (length (*custom-enabled-themes*)) 1))
        (set!custom-theme-allow-multiple-selections #t))

      (widget-insert
       (substitute-command-keys
        "Type RET or click to enable/disable listed custom themes.
Type \\[custom-describe-theme] to describe the theme at point.
Theme files are named *-theme.scm in `"))
      (widget-create 'link ':value "custom-theme-load-path"
                     ':button-face 'custom-link
                     ':mouse-face 'highlight
                     ':pressed-face 'highlight
                     ':help-echo "Describe `custom-theme-load-path'."
                     ':keymap custom-mode-link-map
                     ':follow-link 'mouse-face
                     ':action (lambda (widget . rest)
                                (describe-variable '*custom-theme-load-path*)))
      (widget-insert (substitute-command-keys "'.\n\n"))

      ;; If the user has made customizations, display a warning and
      ;; provide buttons to disable or convert them.
      (let ((user-settings (get 'user 'theme-settings)))
        (unless (or (not (pair? user-settings))
                    (and (null? (cdr user-settings))
                         (eq? (car (car user-settings)) 'theme-value)
                         (eq? (nth 1 (car user-settings))
                              '*custom-enabled-themes*)))
          (widget-insert
           (propertize
            " Note: Your custom settings take precedence over theme settings.
       To migrate your settings into a theme, click "
            'face 'font-lock-warning-face))
          (widget-create 'link ':value "here"
                         ':button-face 'custom-link
                         ':mouse-face 'highlight
                         ':pressed-face 'highlight
                         ':help-echo "Migrate."
                         ':keymap custom-mode-link-map
                         ':follow-link 'mouse-face
                         ':action (lambda (widget . rest)
                                    (customize-create-theme 'user)))
          (widget-insert ".\n\n")))

      (widget-create 'push-button
                     ':tag " Save Theme Settings "
                     ':help-echo "Save the selected themes for future sessions."
                     ':action custom-theme-save)
      (widget-insert #\newline)
      (widget-create 'checkbox
                     ':value (custom-theme-allow-multiple-selections)
                     ':action custom-theme-selections-toggle)
      (widget-insert (propertize " Select more than one theme at a time"
                                 'face '(variable-pitch (:height 0.9))))

      (widget-insert "\n\nAvailable Custom Themes:\n")
      (let ((help-echo "mouse-2: Enable this theme for this session"))
        (for-each
         (lambda (theme)
           ;; Don't list obsolete themes.
           (unless (get theme 'byte-obsolete-info)
             (let ((widget
                    (widget-create 'checkbox
                                   ':value (custom-theme-enabled-p theme)
                                   ':theme-name theme
                                   ':help-echo help-echo
                                   ':action custom-theme-checkbox-toggle)))
               (set!custom--listed-themes
                (cons (cons theme widget) (custom--listed-themes)))
               (widget-create 'push-button
                              ':button-face-get ignore
                              ':mouse-face-get ignore
                              ':value (format " %s" theme)
                              ':action
                              (lambda (w . rest)
                                (custom-theme-checkbox-toggle
                                 widget (and (pair? rest) (car rest))))
                              ':help-echo help-echo)))
           (widget-insert " -- "
                          (propertize (custom-theme-summary theme)
                                      'face 'shadow)
                          #\newline))
         (custom-available-themes)))
      (goto-char (point-min))
      (widget-setup))

    (define (custom-theme-summary theme)
      "Return the summary line of THEME."
      (let ((doc #f))
        (if (custom-theme-p theme)
            (set! doc (get theme 'theme-documentation))
            (let ((fn (custom-theme-file theme)))
              (when fn
                (let ((sexp (%theme-file-sexp fn)))
                  (when sexp
                    (set! doc (nth 2 sexp)))))))
        (cond ((not doc) "(no documentation available)")
              ((string-match ".*" doc)
               (match-string 0 doc))
              (else doc))))

    (define (custom-theme-checkbox-toggle widget . rest)
      (let ((event (and (pair? rest) (car rest)))
            (this-theme (widget-get widget ':theme-name)))
        (if (widget-value widget)
            ;; Disable the theme.
            (begin
              (disable-theme this-theme)
              (widget-toggle-action widget event))
            ;; Enable the theme.
            (begin
              (unless (custom-theme-allow-multiple-selections)
                ;; If only one theme is allowed, disable all other themes
                ;; and uncheck their boxes.
                (for-each
                 (lambda (theme)
                   (and (not (eq? theme this-theme))
                        (assq theme (custom--listed-themes))
                        (disable-theme theme)))
                 (*custom-enabled-themes*))
                (for-each
                 (lambda (theme)
                   (unless (eq? (car theme) this-theme)
                     (widget-value-set (cdr theme) #f)
                     (widget-apply (cdr theme) ':notify (cdr theme) event)))
                 (custom--listed-themes)))
              (when (load-theme this-theme)
                (widget-toggle-action widget event))))
        ;; Mark `custom-enabled-themes' as "set for current session".
        (put '*custom-enabled-themes* 'customized-value
             (list (custom-quote (*custom-enabled-themes*))))))

    (define-command (custom-describe-theme)
      "Describe the Custom theme on the current line."
      (interactive '())
      (let ((widget (widget-at (line-beginning-position))))
        (and widget
             (describe-theme (widget-get widget ':theme-name)))))

    (define-command (custom-theme-save . ignore)
      (interactive '())
      (customize-save-variable '*custom-enabled-themes*
                               (*custom-enabled-themes*))
      (message "Custom themes saved for future sessions."))

    (define (custom-theme-selections-toggle widget . rest)
      (let ((event (and (pair? rest) (car rest))))
        (when (widget-value widget)
          ;; Deactivate multiple-selections.
          (if (< 1 (length (delq #f (mapcar (lambda (x)
                                              (widget-value (cdr x)))
                                            (custom--listed-themes)))))
              (error "More than one theme is currently selected")))
        (widget-toggle-action widget event)
        (set!custom-theme-allow-multiple-selections (widget-value widget))))

    ;;----------------------------------------------------------------
    ;; The mode maps' keys, after the commands they name
    ;;----------------------------------------------------------------

    (define-key custom-new-theme-mode-map (kbd "C-x C-s") custom-theme-write)
    (define-key custom-new-theme-mode-map (kbd "q") Custom-buffer-done)
    (define-key custom-new-theme-mode-map (kbd "n") widget-forward)
    (define-key custom-new-theme-mode-map (kbd "p") widget-backward)

    (define-key custom-theme-choose-mode-map (kbd "C-x C-s") custom-theme-save)
    (define-key custom-theme-choose-mode-map (kbd "n") widget-forward)
    (define-key custom-theme-choose-mode-map (kbd "p") widget-backward)
    (define-key custom-theme-choose-mode-map (kbd "?") custom-describe-theme)

    ))
