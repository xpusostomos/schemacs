(define-library (schemacs wid-edit)
  ;; This library mirrors GNU Emacs's `lisp/wid-edit.el' - the Widget
  ;; library: "a standard graphical user interface for Emacs Lisp
  ;; code", whose widgets are the editable fields and buttons a
  ;; Customize buffer is built from. `(schemacs widget)' mirrors
  ;; `widget.el', the two functions that define a widget type; the two
  ;; files are kept apart exactly as Emacs keeps them.
  ;;
  ;; **A widget is `(TYPE . PLIST)'.** TYPE is a symbol with a
  ;; `widget-type' property, `(CLASS . ARGS)': the type it derives from
  ;; and the defaults it adds. `widget-get' searches the instance's
  ;; plist and then follows the chain of `widget-type' properties, and
  ;; `widget-apply' calls the method stored under a property. That is
  ;; the whole object system, and it is why a widget has no class of
  ;; its own here either.
  ;;
  ;; **Two representations need a stand-in, and both are named at their
  ;; definition:**
  ;;
  ;;   * **A method property holds the *symbol* of a function** -
  ;;     `:create 'widget-default-create' - and Emacs `funcall's the
  ;;     symbol through its obarray. This tree has no function obarray:
  ;;     a Scheme symbol is not applicable, and a function defined in
  ;;     this library is not reachable from another module by name. So
  ;;     the methods are registered in `*widget-functions*' as the
  ;;     library loads - `widget-register-function!' - and
  ;;     `widget-apply' resolves a symbol through that table. A
  ;;     procedure is accepted as it stands, which is what a widget
  ;;     definition written by `cus-edit' will use.
  ;;
  ;;   * **`widget-get-indirect' returns the value of a symbol** -
  ;;     `:button-prefix 'widget-button-prefix' - and a variable here is
  ;;     either a `define-custom' parameter (whose reader is recorded as
  ;;     the symbol property `custom-reader') or a plain variable. The
  ;;     reader is what the symbol resolves through; a symbol naming
  ;;     neither is Emacs's void-variable and signals.
  ;;
  ;; **Four smaller host seams**, each named where it is used:
  ;; `%widget-nil?' (Emacs's `null' over this tree's two nils, `#f'
  ;; and `'()'), `%widget-position' (Emacs's arithmetic accepts
  ;; markers as positions; Scheme's does not), `%widget-sexp-read'
  ;; (Elisp's `read' takes a string as an input source, Guile's takes
  ;; a port), and `%widget-functionp' (Emacs's `functionp' asks its
  ;; one obarray; a procedure, a widget method, a command, or a name
  ;; bound in this library's own module is what can be answered here).
  ;;
  ;; Three pieces of Emacs that this tree has no counterpart for are
  ;; **not carried**, each at the point where Emacs uses it and with
  ;; what it would take:
  ;;
  ;;   * **images in the buffer.** `insert-image' has no renderer here -
  ;;     the redisplay draws characters, and the tree's image support is
  ;;     the toolkit's tool-bar and mode-line surfaces. `widget-image-
  ;;     insert' therefore always inserts its text TAG; `widget-image-
  ;;     find' still answers the image spec, so a caller can tell
  ;;     whether an image would have been used.
  ;;   * **touch screens.** No front end produces a touch event, so
  ;;     `widget-button--check-and-call-button''s `touchscreen-begin'
  ;;     arm is not carried and `widget-button-click' answers the
  ;;     mouse's two kinds only.
  ;;   * **`wid-browse.el'**, a separate package whose `widget-browse'
  ;;     widget `widget-describe' requires. `widget-describe' is carried
  ;;     for its logic; invoking it in a tree without that library
  ;;     signals Emacs's own "Unknown widget type".
  ;;
  ;; **`(eval FORM t)'** - the menu-item properties `widget--simplify-
  ;; menu' evaluates - is `%widget-eval' here: a procedure is called
  ;; with no arguments and anything else is its own value. That is the
  ;; convention the tree's menu machinery already uses for :enable and
  ;; :selected (`menu-item-eval-property'), and it keeps a form from
  ;; being read as Scheme by a library that cannot know the caller's
  ;; module.

  (import
    (scheme base)
    (scheme read)
    (scheme char)
    ;; `define-syntax' and `syntax-rules' are `(scheme base)'s; the
    ;; widget macros below are three of Emacs's.
    (only (schemacs widget) define-widget define-widget-keywords)
    (only (schemacs custom) define-custom defgroup custom-variable-p)
    (only (schemacs faces) defface facep)
    (only (schemacs symbol-props) get put)
    (only (schemacs fns)
      plist-get plist-put copy-sequence proper-list-p nth nthcdr
      nreverse mapcar symbol-name delete nconc concat %substring identity
      %length)
    (only (schemacs intervals) plist-member)
    (only (schemacs data) keywordp /= aset aref natnump)
    (only (schemacs subr)
      ensure-list run-hooks run-hook-with-args add-hook remove-hook delq
      error-message-string car-safe cdr-safe ignore replace-regexp-in-string butlast
      apply-partially
      eventp event-basic-type event-modifiers event-end event-start
      posn-point posn-window mouse-movement-p kbd intern intern-soft)
    (only (schemacs core cl-seq) cl-remove-if cl-every)
    (only (schemacs core seq) seq-subseq)
    (only (schemacs print) princ princ-to-string prin1-to-string)
 ;; The sexp widget's printer is `pp-to-string` (`wid-edit.el:3758`).
 (only (schemacs core pp) pp-to-string)
 ;; The `url-link` widget opens a web page with `browse-url`
 ;; (`wid-edit.el:2161`), from `(schemacs net browse-url)`.
 (only (schemacs net browse-url) browse-url)
    (only (schemacs character) characterp char-to-string kbd)
    (only (schemacs indentc) indent-to)
    (only (schemacs casefiddle) capitalize)
    (only (schemacs search)
      string-match match-beginning match-end match-string
      re-search-forward search-forward)
    (only (schemacs doc) documentation-property documentation)
    (only (schemacs help-fns) describe-function describe-variable
          describe-face)
    (only (schemacs files) find-file read-file-name abbreviate-file-name
          y-or-n-p locate-library)
    (only (schemacs fileio) file-exists-p file-name-directory
          file-name-nondirectory directory-name-p)
    (only (guile) make-hash-table hashq-set! hashq-ref make-list catch
          module-ref current-module)
    (only (schemacs buffer)
      make-overlay delete-overlay move-overlay overlay-put overlay-get
      overlay-start overlay-end overlay-buffer overlay-lists overlayp
      current-buffer get-buffer get-buffer-create erase-buffer
      buffer-modified-p buffer-live-p set-buffer with-current-buffer
      current-local-map
      buffer-local-value set-buffer-local-value! next-overlay-change
      previous-overlay-change *inhibit-read-only*)
    (only (schemacs insdel) *inhibit-modification-hooks*
          *before-change-functions* *after-change-functions*)
    (only (schemacs textprop)
      put-text-property add-text-properties remove-text-properties
      get-text-property get-char-property)
    (only (schemacs editfns)
      format-message char-equal
      point point-min point-max goto-char insert insert-and-inherit
      insert-char delete-region buffer-substring buffer-substring-no-properties
      char-after char-before subst-char-in-region format message
      propertize forward-line string-to-char
      line-beginning-position line-end-position preceding-char following-char
      field-beginning save-excursion save-restriction narrow-to-region
      widen eobp bobp eolp field-string-no-properties
      point-min-marker point-max-marker point-marker)
    (only (schemacs syntax) skip-chars-backward skip-chars-forward)
    (only (schemacs cmds) delete-char backward-char forward-char
          beginning-of-line end-of-line)
    (only (schemacs keymap)
      define-key make-sparse-keymap copy-keymap map-keymap keymapp
      keymap-prompt lookup-key *default-keymap* set-keymap-parent
      key-description)
    (only (schemacs keyboard) *this-command-keys* read-key-event
          *unread-command-events* *last-read-event* read-key read-quoted-char
          *read-quoted-char-radix* function-key-translate)
    (only (schemacs command) define-command call-interactively
          command-record-named command-api *inhibit-quit*)
    (only (schemacs minibuffer)
      completing-read read-char-choice eval-minibuffer make<history>
      read-from-minibuffer format-prompt
      completion--update-styles-options
      completion-in-region *completion-extra-properties*
      completion-file-name-table completion-table-case-fold
      completion-table-with-predicate *read-file-name-completion-ignore-case*
      *widget-put-function* *widget-convert-function*)
    (only (schemacs minibuf) try-completion *completion-ignore-case*)
    (only (schemacs window)
      display-buffer save-window-excursion with-selected-window
      save-selected-window)
    (only (schemacs frame)
      select-window window-buffer selected-window display-graphic-p
      display-popup-menus-p window-type? *post-command-hook*)
    (only (schemacs menu) x-popup-menu)
    (only (schemacs image) find-image display-images-p *image-load-path*
          image-property)
    (only (schemacs marker)
      copy-marker set-marker set-marker-insertion-type marker-position
      marker-buffer marker-insertion-type markerp make-marker)
    (only (schemacs simple) kill-region kill-line buffer-disable-undo
          buffer-enable-undo string-empty-p)
    (only (schemacs help) substitute-command-keys key-valid-p help-buffer
          with-help-window)
    (only (schemacs core warnings) display-warning)
    (only (schemacs coding) coding-system-p coding-system-list)
    (only (schemacs international mule-cmds) read-coding-system
          *coding-system-history*)
    (only (schemacs mouse) mouse-set-point mouse-event-p))

  (export
   ;; Compatibility
   widget-event-point widget-button-release-event-p
   ;; Utility
   widget-princ-to-string widget-clear-undo widget-choose
   ;; Text specifications
   widget-field-add-space widget-field-use-before-change
   widget-specify-field widget-specify-secret widget-specify-button
   widget-mouse-help widget-specify-sample widget-specify-doc
   widget--should-indent-p widget-specify-inactive widget-overlay-inactive
   widget-specify-active widget-specify-unselected widget-specify-selected
   ;; Properties
   widget-type widgetp widget-put widget-get widget-get-indirect
   widget-member widget-apply %widget-nil? widget-value widget-value-set
   widget-default-get widget-inline-p widget-match-inline
   widget-apply-action
   ;; Helpers
   widget-prompt-value widget-get-sibling widget-map-buttons widget-describe
   widget--resolve-parent-action
   ;; Images
   widget-image-directory widget-image-enable widget-image-conversion
   widget-image-find widget-image-insert widget-move-and-invoke
   ;; Buttons
   widget-button-face widget-button-pressed-face widget-button-prefix
   widget-button-suffix widget-documentation-face
   widget-menu-max-size
   widget-button-click-moves-point
   widget-push-button-prefix widget-push-button-suffix
   widget-link-prefix widget-link-suffix widget-mouse-face
   ;; Creation
   widget-create widget-create-child-and-convert widget-create-child
   widget-create-child-value widget-delete widget-copy widget-convert
   widget-insert widget-convert-text widget-convert-button
   widget-leave-text widget-text
   ;; Keymaps and commands (the rest of the file's exports follow below)
   widget-keymap widget-field-keymap widget-text-keymap widget-global-map
   widget-field-activate widget-button-click widget-button-press
   widget-tabable-at widget-move widget-forward widget-backward
   widget-beginning-of-line widget-end-of-line widget-kill-line
   widget-narrow-to-field widget-complete widget-completions-at-point
   ;; Setting up the buffer
   widget-field-new widget-field-list widget-at widget-setup
   widget-field-last widget-field-was widget-field-at widget-field-buffer
   widget-field-start widget-field-end widget-field-text-end
   widget-field-find widget-before-change widget-add-change
   widget-after-change
   ;; Widget functions and the widget types themselves
   widget-register-function! %widget-function %widget-functionp
   widget-type-value-create widget-type-default-get widget-type-match
   widget-types-copy widget-types-convert-widget widget-value-convert-widget
   widget-value-value-get widget-children-value-delete
   widget-children-validate widget-child-value-get
   widget-child-value-inline widget-child-validate
   widget-default-completions widget-default-create
   widget-default-format-handler widget-default-button-face-get
   widget-default-mouse-face-get widget-default-sample-face-get
   widget-default-delete widget-default-value-set widget-default-value-inline
   widget-default-default-get widget-default-menu-tag-get
   widget-default-active widget-default-deactivate widget-default-action
   widget-default-notify widget-default-prompt-value widget-docstring
   widget-item-value-create widget-item-match widget-item-match-inline
   widget-item-action widget-push-button-value-create
   widget-info-link-action widget-url-link-action widget-function-link-action
   widget-variable-link-action widget-face-link-action widget-file-link-action
   widget-emacs-library-link-action widget-emacs-commentary-link-action
   widget-field-prompt-internal widget-field-prompt-value widget-field-action
   widget-field-validate widget-field-value-set widget-field-value-create
   widget-field-value-delete widget-field-value-get widget-field-match
   widget-choice-value-create widget-choice-default-get
   widget-choice-mouse-down-action widget-choice-action
   widget-choice-validate widget-choice-match widget-choice-match-inline
   widget-choice-prompt-value widget-choice-inline-bubbles-p
   widget-toggle-value-create widget-toggle-action widget-checkbox-action
   widget-checklist-value-create widget-checklist-add-item
   widget-checklist-match widget-checklist-match-inline
   widget-checklist-match-find widget-checklist-match-up
   widget-checklist-value-get widget-checklist-validate
   widget-radio-button-notify widget-radio-value-create widget-radio-add-item
   widget-radio-value-get widget-radio-chosen widget-radio-value-inline
   widget-radio-value-set widget-radio-validate widget-radio-action
   widget-insert-button-action widget-delete-button-action
   widget-editable-list-format-handler widget-editable-list-value-create
   widget-editable-list-value-get widget-editable-list-match
   widget-editable-list-match-inline widget-editable-list-insert-before
   widget-editable-list-delete-at widget-editable-list-entry-create
   widget-group-value-create widget-group-default-get widget-group-match
   widget-group-match-inline widget-documentation-link-action
   widget-documentation-string-value-create
   widget-documentation-string-indent-to widget-documentation-string-action
   widget-add-documentation-string-button
   widget-const-prompt-value widget-regexp-match widget-regexp-validate
   widget-file-prompt-value widget-symbol-prompt-internal
   widget-sexp-value-to-internal widget-sexp-validate
   widget-key-sequence-prompt-value-history widget-key-sequence-default-value
   widget-key-sequence-read-event widget-key-sequence-map
   widget-key-sequence-validate widget-key-sequence-value-to-internal
   widget-key-sequence-value-to-external widget-key-prompt-value-history
   widget-key-valid-p widget-key-validate
   widget-sexp-prompt-value widget-restricted-sexp-match
   widget-character--change-character-display widget-character-notify
   widget-list-default-get widget-vector-match widget-cons-match
   widget-single-or-list-to-internal widget-plist-convert-widget
   widget-plist-convert-option widget-alist-convert-widget
   widget-alist-convert-option widget-alist-default-get
   widget-boolean-prompt-value widget-color-value-create
   widget-color--choose-action widget-color-sample-face-get
   widget-color-action widget-color-notify widget-color-match
   widget-color-validate widget-echo-help widget-sublist
   widget-visibility-value-create
   *widget-edit-functions* *widget-move-hook* *widget-forward-hook*
   *widget-backward-hook* *widget-plist-value-type*
   *widget-alist-value-type* *widget--completing-widget*
   widget-field-history widget-symbol-prompt-value-history
   widget-function-prompt-value-history widget-variable-prompt-value-history
   widget-string-prompt-value-history widget-sexp-prompt-value-history
   widget-character--escape-sequences-alist
   )

  (begin

    ;;----------------------------------------------------------------
    ;; Compatibility
    ;;----------------------------------------------------------------

    (define (widget-event-point event)
      ;; GNU Emacs's `widget-event-point': "Character position of the
      ;; end of event if that exists, or nil. EVENT can either be a
      ;; mouse event or a touch screen event."
      ;;--------------------------------------------------------------
      (posn-point (event-end event)))

    (define (widget-button-release-event-p event)
      ;; GNU Emacs's `widget-button-release-event-p': "Non-nil if EVENT
      ;; is a mouse-button-release event object."
      ;;
      ;; `eventp' and `event-basic-type' are the tree's, in
      ;; `(schemacs keyboard)': an event is an integer, a symbol or a
      ;; posn-carrying pair, and `event-basic-type' answers the button a
      ;; symbolic event names.
      ;;--------------------------------------------------------------
      (and (eventp event)
           (memq (event-basic-type event) '(mouse-1 mouse-2 mouse-3))
           (or (memq 'click (event-modifiers event))
               (memq 'drag (event-modifiers event)))))

    ;;----------------------------------------------------------------
    ;; Customization
    ;;----------------------------------------------------------------

    (defgroup widgets ()
      "Customization support for the Widget Library."
      ;; The two links need the widget library itself in Emacs; here
      ;; they are the same data and `custom-add-link' records them.
      :link '(custom-manual "(widget)Top")
      :link '(emacs-library-link :tag "Lisp File" "widget.el")
      :prefix "widget-"
      :group 'extensions)

    (defgroup widget-documentation ()
      "Options controlling the display of documentation strings."
      :group 'widgets)

    (defgroup widget-faces ()
      "Faces used by the widget library."
      :group 'widgets
      :group 'faces)

    (define widget-documentation-face 'widget-documentation)
    ;; The compiler folds a definition the module never assigns; these
    ;; four are `set!` by `Custom-mode` (`cus-edit.scm`), so they must not
    ;; be constants. (The same self-assignment the menu variables carry.)
    (set! widget-documentation-face widget-documentation-face)
    ;; ^ GNU Emacs's `defvar widget-documentation-face': "Face used for
    ;; documentation strings in widgets. This exists as a variable so
    ;; it can be set locally in certain buffers." A plain variable, as
    ;; the C's `defvar' is.

    (defface 'widget-documentation
      '((((class color) (background dark))
         (:foreground "lime green"))
        (((class color) (background light))
         (:foreground "dark green"))
        (#t))
      "Face used for documentation text."
      ':group 'widget-documentation
      ':group 'widget-faces)

    (define widget-button-face 'widget-button)
    (set! widget-button-face widget-button-face)
    ;; ^ GNU Emacs's `defvar widget-button-face'.

    (defface 'widget-button
      '((#t (:weight bold)))
      "Face used for widget buttons."
      ':group 'widget-faces)

    (define-custom widget-mouse-face 'highlight
      "Face used for widget buttons when the mouse is above them."
      :type 'face
      :group 'widget-faces)

    ;; TTY gets special definitions here and in the next defface, because
    ;; the gray colors defined for other displays cause black text on a black
    ;; background, at least on light-background TTYs.
    (defface 'widget-field
      '((((type tty))
         (:background "yellow3" :foreground "black" :extend t))
        (((class grayscale color) (background light))
         (:background "gray85" :box (:line-width (1 . -1) :color "gray80")
          :extend t))
        (((class grayscale color) (background dark))
         (:background "dim gray" :box (:line-width (1 . -1) :color "gray46")
          :extend t))
        (((background light))
         (:background "white" :box (:line-width (1 . -1) :color "black")
          :extend t))
        (((background dark))
         (:background "black" :box (:line-width (1 . -1) :color "white")
          :extend t))
        (#t :slant italic :extend t))
      "Face used for editable fields."
      ':group 'widget-faces
      ':version "30.1")

    (defface 'widget-single-line-field
      '((((type tty))
         (:background "green3" :foreground "black"))
        (((class grayscale color) (background light))
         (:background "gray85"))
        (((class grayscale color) (background dark))
         (:background "dim gray"))
        (((background light))
         (:stipple "gray3" :extend t))
        (#t :slant italic))
      "Face used for editable fields spanning only a single line."
      ':group 'widget-faces)

    ;;----------------------------------------------------------------
    ;; Utility functions
    ;;----------------------------------------------------------------

    (define (widget-princ-to-string object)
      ;; GNU Emacs's `widget-princ-to-string': "Return string
      ;; representation of OBJECT, any Lisp object. No quoting
      ;; characters are used; no delimiters are printed around the
      ;; contents of strings."
      ;;
      ;; Emacs's body is `(with-output-to-string (princ object))`;
      ;; `princ-to-string' is `print.c`'s string form of the same
      ;; printer (`print_object' with print-escape nil).
      ;;--------------------------------------------------------------
      (princ-to-string object))

    (define (widget-clear-undo)
      ;; GNU Emacs's `widget-clear-undo': "Clear all undo information."
      ;;--------------------------------------------------------------
      (buffer-disable-undo (current-buffer))
      (buffer-enable-undo))

    (define-custom widget-menu-max-size 40
      "Largest number of items allowed in a popup menu.
Larger menus are read through the minibuffer."
      :group 'widgets
      :type 'integer)

    (define-custom widget-menu-max-shortcuts 40
      "Largest number of items for which it works to choose one with a character.
For a larger number of items, the minibuffer is used."
      :group 'widgets
      :type 'integer)

    (define-custom widget-menu-minibuffer-flag #f
      "Non-nil means use the minibuffer; to ask for a choice from the keyboard.
If nil, read a single character."
      :group 'widgets
      :type 'boolean)

    (define (%widget-eval form)
      ;; The tree's spelling of Emacs's `(eval FORM t)' in
      ;; `widget--simplify-menu' and `widget-choose': a procedure is
      ;; called with no arguments, and anything else is its own value.
      ;; Emacs evaluates the *form* in the current lexical
      ;; environment; there is no such environment here, so a widget
      ;; menu's :visible/:enable/:selected entries hold a thunk when
      ;; they need computing. Named in this library's header.
      ;;--------------------------------------------------------------
      (if (procedure? form) (form) form))

    (define (widget--simplify-menu extended)
      ;; GNU Emacs's `widget--simplify-menu': "Convert the EXTENDED
      ;; menu into a menu composed of simple menu items." Each answer
      ;; is `(ITEM-STRING . REAL-BINDING)'.
      ;;
      ;; `map-keymap' is the tree's, and its callback takes
      ;; (EVENT DEFINITION) exactly as Emacs's does. The definition is
      ;; the raw `(menu-item NAME BINDING . PLIST)' list a keymap holds.
      ;;--------------------------------------------------------------
      (let ((simplified '()))
        (map-keymap
         (lambda (ev def)
           (when (and (pair? def)
                      (eq? (nth 0 def) 'menu-item)
                      (nth 2 def))      ; only items with a real binding
             (let ((plist (nthcdr 3 def))
                   (enable #t)          ; enabled by default
                   (visible #t)         ; visible by default
                   (selected #f)
                   (continue #t))
               (let loop ((p plist))
                 (when (and continue (pair? p) (pair? (cdr p))
                            (keywordp (car p)))
                   (let ((keyword (car p))
                         (value (cadr p)))
                     (cond ((memq keyword '(:visible :included))
                            (set! visible value))
                           ((memq keyword '(:enable :active))
                            (set! enable value))
                           ((and (eq? keyword '':button)
                                 (eq? (car value) '':radio))
                            (set! selected (cdr value))))
                     (loop (cddr p)))))
               (when (and (%widget-eval visible)
                          (%widget-eval enable)
                          (or (not selected) (not (%widget-eval selected))))
                 (set! simplified (cons (cons (nth 1 def) ev) simplified))))))
         extended)
        (reverse simplified)))

    (define (widget-choose title items . args)
      ;; GNU Emacs's `widget-choose': "Choose an item from a list."
      ;;
      ;; ITEMS is either an alist of simple `(NAME . VALUE)' choices
      ;; (with bare strings for unselectable headings) or a keymap in
      ;; the extended `(menu-item NAME BINDING ...)' form. The answer is
      ;; the chosen VALUE, or for a keymap the symbol in the key vector,
      ;; as `define-key' takes it.
      ;;
      ;; The three arms are Emacs's: a popup menu for a mouse event, the
      ;; minibuffer for a long list or when `widget-menu-minibuffer-flag'
      ;; says so, and a `read-char-choice' letter menu otherwise. The
      ;; extended keymap is simplified first, as the C does.
      ;;--------------------------------------------------------------
      (let* ((event (if (pair? args) (car args) #f))
             ;; Substitute `command-keys' in the title and item names.
             ;; `mapc' returns the list and mutates the items, as the C
             ;; does; a bare string entry is skipped, and a proper list
             ;; entry has each string element substituted.
             (items (map (lambda (x)
                           (if (proper-list-p x)
                               (let ((n (length x)))
                                 (let loop ((i 0))
                                   (when (< i n)
                                     (when (string? (nth i x))
                                       (set-car! (nthcdr i x)
                                                 (substitute-command-keys
                                                  (nth i x))))
                                     (loop (+ i 1)))))
                               (if (and (pair? x) (string? (car x)))
                                   (set-car! x (substitute-command-keys
                                                (car x)))))
                           x)
                         items))
             (title (substitute-command-keys title)))
        (cond
         ((and (< (length items) (widget-menu-max-size))
               event (display-popup-menus-p))
          ;; Mouse click.
          (if (keymapp items)
              (let ((prompt (keymap-prompt items)))
                (dynamic-wind
                  (lambda () #f)
                  (lambda ()
                    (set! items (delete prompt items))
                    (set-car! (cdr items) title)
                    ;; Return just the first element of the list of events.
                    (car (x-popup-menu event items)))
                  (lambda ()
                    (set! items (delete title items))
                    (when prompt
                      (set-car! (cdr items) prompt)))))
              (x-popup-menu event (list title (cons "" items)))))
         ((or (widget-menu-minibuffer-flag)
              (> (length items) (widget-menu-max-shortcuts)))
          (when (keymapp items)
            (set! items (widget--simplify-menu items)))
          ;; Read the choice of name from the minibuffer.
          (set! items (cl-remove-if string? items))
          (let ((val (completing-read (string-append title ": ") items #f #t)))
            (if (string? val)
                (let ((try (try-completion val items)))
                  (when (string? try)
                    (set! val try))
                  (cdr (assoc val items))))))
         (else
          (when (keymapp items)
            (set! items (widget--simplify-menu items)))
          ;; Construct a menu of the choices and then use it for
          ;; prompting for a single character.
          (let ((next-digit (char->integer #\0))
                (alist '())
                (some-choice-enabled #f))
            (with-current-buffer (get-buffer-create " widget-choose")
              (erase-buffer)
              (insert "Available choices:\n\n")
              (for-each
               (lambda (choice)
                 (when (pair? choice)
                   (insert (format #f "~a = ~a\n"
                                   (integer->char next-digit) (car choice)))
                   (set! alist (cons (cons next-digit (cdr choice)) alist))
                   (set! some-choice-enabled #t))
                 ;; Allocate digits to disabled alternatives so that
                 ;; the digit of a given alternative never varies.
                 (set! next-digit (+ next-digit 1)))
               items)
              (insert "\nC-g = Quit")
              (goto-char (point-min))
              (forward-line))
            (or some-choice-enabled
                (error "None of the choices is currently meaningful"))
            (save-window-excursion
              ;; Select window to be able to scroll it from minibuffer.
              (with-selected-window
                  (display-buffer (get-buffer " widget-choose")
                                  (list 'display-buffer-in-direction
                                        (cons 'direction 'bottom)
                                        (cons 'window-height
                                              'fit-window-to-buffer)))
                (let ((value (read-char-choice
                              (format #f "~a: " title)
                              (map car alist))))
                  (cdr (assoc value alist))))))))))

    ;;----------------------------------------------------------------
    ;; Widget text specifications
    ;;----------------------------------------------------------------

    (define widget-field-add-space #f)
    ;; ^ GNU Emacs's `defconst widget-field-add-space': "Non-nil means
    ;; add extra space at the end of editable text fields. If you don't
    ;; add the space, it will become impossible to edit a zero size
    ;; field."

    (define widget-field-use-before-change #t)
    ;; ^ GNU Emacs's `defvar widget-field-use-before-change'.

    (define (widget-specify-field widget from to)
      ;; GNU Emacs's `widget-specify-field': "Specify editable button
      ;; for WIDGET between FROM and TO."
      ;;
      ;; Terminating space is not part of the field, but necessary in
      ;; order for local-map to work. The after-string on a boundary
      ;; overlay keeps a :box face from clashing with the next line's.
      ;;--------------------------------------------------------------
      (let ((to (save-excursion
                  (goto-char to)
                  (cond ((not (widget-get widget ':size))
                         (forward-char 1))
                        (widget-field-add-space
                         (insert-and-inherit " ")))
                  (point))))
        (let ((keymap (widget-get widget ':keymap))
              (face (or (widget-get widget ':value-face) 'widget-field))
              (help-echo (widget-get widget ':help-echo))
              (follow-link (widget-get widget ':follow-link))
              (rear-sticky (or (not widget-field-add-space)
                               (widget-get widget ':size))))
          (if (procedure? help-echo)
              (set! help-echo 'widget-mouse-help))
          (when (and (or (> to (+ from 1)) (not (widget-get widget ':size)))
                     (char=? (char-before to) #\newline))
            ;; When the last character in the field is a newline, give
            ;; it a `field' property of `boundary' through a small
            ;; secondary overlay.
            (let ((overlay (make-overlay (- to 1) to #f #t #f)))
              (widget-put widget ':field-end-overlay overlay)
              (overlay-put overlay 'field 'boundary)
              (overlay-put overlay 'real-field widget)
              (overlay-put overlay 'local-map keymap)
              (overlay-put overlay 'face face)
              (overlay-put overlay 'follow-link follow-link)
              (overlay-put overlay 'help-echo help-echo)
              (overlay-put overlay 'after-string
                           (propertize " " 'invisible #t)))
            (set! to (- to 1))
            (set! rear-sticky #t))
          (let ((overlay (make-overlay from to #f #f rear-sticky)))
            (widget-put widget ':field-overlay overlay)
            (overlay-put overlay 'field widget)
            (overlay-put overlay 'local-map keymap)
            (overlay-put overlay 'face face)
            (overlay-put overlay 'follow-link follow-link)
            (overlay-put overlay 'help-echo help-echo)))
        (widget-specify-secret widget)))

    (define (widget-specify-secret field)
      ;; GNU Emacs's `widget-specify-secret': "Replace text in FIELD
      ;; with value of `:secret', if non-nil."
      ;;--------------------------------------------------------------
      (let ((secret (widget-get field ':secret))
            (size (widget-get field ':size)))
        (when secret
          (let ((begin (%widget-position (widget-field-start field)))
                (end (%widget-position (widget-field-end field))))
            (when size
              (let loop ()
                (when (and (> end begin)
                           (char=? (char-after (- end 1)) #\space))
                  (set! end (- end 1))
                  (loop))))
            (let loop ()
              (when (< begin end)
                (let ((old (char-after begin)))
                  (unless (char=? old secret)
                    (subst-char-in-region begin (+ begin 1) old secret)
                    (put-text-property begin (+ begin 1) 'secret old))
                  (set! begin (+ begin 1)))
                (loop)))))))

    (define (widget-specify-button widget from to)
      ;; GNU Emacs's `widget-specify-button': "Specify button for WIDGET
      ;; between FROM and TO."
      ;;--------------------------------------------------------------
      (let ((overlay (make-overlay from to #f #t #f))
            (follow-link (widget-get widget ':follow-link))
            (help-echo (widget-get widget ':help-echo))
            (face (unless (widget-get widget ':suppress-face)
                    (widget-apply widget ':button-face-get))))
        (widget-put widget ':button-overlay overlay)
        (when (procedure? help-echo)
          (set! help-echo 'widget-mouse-help))
        (overlay-put overlay 'button widget)
        (overlay-put overlay 'keymap (widget-get widget ':keymap))
        (overlay-put overlay 'evaporate #t)
        ;; We want to avoid the face with image buttons.
        (when face
          (overlay-put overlay 'face face)
          (overlay-put overlay 'mouse-face
                       ;; Make new list structure for the mouse-face value
                       ;; so that different widgets will have different
                       ;; `mouse-face' property values and will highlight
                       ;; separately.
                       (let ((mouse-face-value
                              (widget-apply widget ':mouse-face-get)))
                         (if (list? mouse-face-value)
                             (copy-sequence mouse-face-value)
                             (list mouse-face-value)))))
        (overlay-put overlay 'pointer 'hand)
        (overlay-put overlay 'follow-link follow-link)
        (overlay-put overlay 'help-echo help-echo)))

    (define (widget-mouse-help window overlay point)
      ;; GNU Emacs's `widget-mouse-help': "Help-echo callback for
      ;; widgets whose :help-echo is a function."
      ;;--------------------------------------------------------------
      (with-current-buffer (overlay-buffer overlay)
        (let* ((widget (widget-at (overlay-start overlay)))
               (help-echo (if widget (widget-get widget ':help-echo))))
          (if (procedure? help-echo)
              (help-echo widget)
              help-echo))))

    (define (widget-specify-sample widget from to)
      ;; GNU Emacs's `widget-specify-sample': "Specify sample for WIDGET
      ;; between FROM and TO."
      ;;--------------------------------------------------------------
      (let ((overlay (make-overlay from to #f #t #f)))
        (overlay-put overlay 'face (widget-apply widget ':sample-face-get))
        (overlay-put overlay 'evaporate #t)
        (widget-put widget ':sample-overlay overlay)))

    (define (widget-specify-doc widget from to)
      ;; GNU Emacs's `widget-specify-doc': "Specify documentation for
      ;; WIDGET between FROM and TO."
      ;;--------------------------------------------------------------
      (let ((overlay (make-overlay from to #f #t #f)))
        (overlay-put overlay 'widget-doc widget)
        (overlay-put overlay 'face widget-documentation-face)
        (overlay-put overlay 'evaporate #t)
        (widget-put widget ':doc-overlay overlay)))

    (define (widget--should-indent-p . args)
      ;; GNU Emacs's `widget--should-indent-p': "Non-nil if we should
      ;; indent at the current position. With CHECK-AFTER non-nil,
      ;; considers also the content after point, if needed."
      ;;--------------------------------------------------------------
      (let ((check-after (if (pair? args) (car args) #f)))
        (save-restriction
          (widen)
          (let ((before (preceding-char))
                (after (following-char)))
            (and before
                 (char=? before #\newline)
                 (or (not check-after)
                     ;; If there is a space character, then we probably
                     ;; already indented it.
                     (not (and after (char=? after #\space)))))))))

    (define-syntax widget--allow-insertion
      ;; GNU Emacs's `widget--allow-insertion': "Run FORMS such that
      ;; they can insert widgets in the current buffer."
      ;;
      ;; The two `let`-bound variables are parameters here, so this is
      ;; `parameterize'. The C's `inhibit-read-only' is this tree's
      ;; `*inhibit-read-only*'.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ form ...)
         (parameterize ((*inhibit-read-only* #t)
                        (*inhibit-modification-hooks* #t))
           form ...))))

    (define-syntax widget-specify-insert
      ;; GNU Emacs's `widget-specify-insert': "Execute FORMS without
      ;; inheriting any text properties."
      ;;
      ;; `prog1`: the forms' first value is the answer, after point is
      ;; put back at the end of what they inserted.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ form ...)
         (save-restriction
           (widget--allow-insertion
            (narrow-to-region (point) (point))
            (let ((result (begin form ...)))
              (goto-char (point-max))
              result))))))

    (defface 'widget-inactive
      '((#t :inherit shadow))
      "Face used for inactive widgets."
      ':group 'widget-faces)

    (define (widget-specify-inactive widget from to)
      ;; GNU Emacs's `widget-specify-inactive': "Make WIDGET inactive
      ;; for user modifications. ..."
      ;;--------------------------------------------------------------
      (if (widget-get widget ':inactive)
          (move-overlay (widget-get widget ':inactive) from to)
          (let ((overlay (make-overlay from to #f #t #f)))
            (overlay-put overlay 'face 'widget-inactive)
            (overlay-put overlay 'evaporate #t)
            (overlay-put overlay 'priority 100)
            (overlay-put overlay 'modification-hooks
                         '(widget-overlay-inactive))
            (widget-put widget ':inactive overlay))))

    (define (widget-overlay-inactive . junk)
      ;; GNU Emacs's `widget-overlay-inactive': "Ignoring the arguments,
      ;; signal an error."
      ;;--------------------------------------------------------------
      (unless (*inhibit-read-only*)
        (error "The widget here is not active")))

    (define (widget-specify-active widget)
      ;; GNU Emacs's `widget-specify-active': "Make WIDGET active for
      ;; user modifications."
      ;;--------------------------------------------------------------
      (let ((inactive (widget-get widget ':inactive)))
        (when inactive
          (delete-overlay inactive)
          (widget-put widget ':inactive #f))))

    (defface 'widget-unselected
      '((#t :inherit widget-inactive))
      "Face used for unselected widgets."
      ':group 'widget-faces
      ':version "30.1")

    (define (widget-specify-unselected widget from to)
      ;; GNU Emacs's `widget-specify-unselected': "Fontify WIDGET as
      ;; unselected."
      ;;--------------------------------------------------------------
      (let ((overlay (make-overlay from to #f #t #f)))
        (overlay-put overlay 'face 'widget-unselected)
        (overlay-put overlay 'evaporate #t)
        ;; The overlay priority here should be lower than the priority
        ;; in `widget-specify-active' (bug#69942).
        (overlay-put overlay 'priority 90)
        (widget-put widget ':unselected overlay)))

    (define (widget-specify-selected widget)
      ;; GNU Emacs's `widget-specify-selected': "Remove fontification of
      ;; WIDGET as unselected."
      ;;--------------------------------------------------------------
      (let ((unselected (widget-get widget ':unselected)))
        (when unselected
          (delete-overlay unselected)
          (widget-put widget ':unselected #f))))

    ;;----------------------------------------------------------------
    ;; Widget Properties
    ;;----------------------------------------------------------------

    (define (widget-type widget)
      ;; GNU Emacs's `widget-type': "Return the type of WIDGET. The
      ;; type is a symbol."
      ;;--------------------------------------------------------------
      (car widget))

    (define (widgetp widget)
      ;; GNU Emacs's `widgetp': "Return non-nil if WIDGET is a widget."
      ;;--------------------------------------------------------------
      (if (symbol? widget)
          (get widget 'widget-type)
          (and (pair? widget)
               (symbol? (car widget))
               (get (car widget) 'widget-type))))

    (define (widget-put widget property value)
      ;; GNU Emacs's `widget-put': "In WIDGET, set PROPERTY to VALUE.
      ;; The value can later be retrieved with `widget-get'."
      ;;--------------------------------------------------------------
      (set-cdr! widget (plist-put (cdr widget) property value))
      value)

    (define (widget-get widget property)
      ;; GNU Emacs's `widget-get': "In WIDGET, get the value of
      ;; PROPERTY. The value could either be specified when the widget
      ;; was created, or later with `widget-put'."
      ;;
      ;; The walk is the C's: the instance's own plist first, then the
      ;; `widget-type' property of its type, which is `(CLASS . ARGS)'
      ;; and so has a plist of its own.
      ;;--------------------------------------------------------------
      (let loop ((w widget))
        (cond
         ((or (not w) (null? w)) #f)
         ((not (pair? w)) #f)
         (else
          (let ((found (plist-member (cdr w) property)))
            (if found
                (cadr found)
                (loop (get (car w) 'widget-type))))))))

    (define (%widget-position object)
      ;; Emacs's arithmetic accepts a marker where a position is
      ;; wanted; Scheme's does not. A field's endpoints are markers
      ;; until `widget-setup' and overlays afterwards, so every
      ;; comparison and subtraction in the field code reads them
      ;; through this.
      ;;--------------------------------------------------------------
      (if (markerp object) (marker-position object) object))

    (define (%widget-nil? object)
      ;; GNU Emacs's `null', which is true of nil - and this tree has
      ;; two nils: `#f' is the false one and `'()' the empty list. A
      ;; widget attribute read with `widget-get' answers `#f' when it
      ;; was never stored, and Emacs code tests that with `null'.
      ;;--------------------------------------------------------------
      (or (not object) (null? object)))

    (define (%widget-symbol-value symbol)
      ;; Emacs's `symbol-value' for `widget-get-indirect' and the two
      ;; `widget-choose' variables: a `define-custom' option records its
      ;; reader as the symbol property `custom-reader', and that is what
      ;; a symbol naming an option resolves through. A symbol that names
      ;; neither an option nor a registered `:convert-widget' function
      ;; is Emacs's void-variable.
      ;;--------------------------------------------------------------
      (let ((reader (get symbol 'custom-reader)))
        (if reader
            (reader symbol)
            (let ((plain (get symbol 'widget-symbol-value)))
              (if plain
                  (plain)
                  (error "Symbol's value as variable is void: ~a" symbol))))))

    (define (widget-get-indirect widget property)
      ;; GNU Emacs's `widget-get-indirect': "In WIDGET, get the value of
      ;; PROPERTY. If the value is a symbol, return its binding.
      ;; Otherwise, just return the value."
      ;;--------------------------------------------------------------
      (let ((value (widget-get widget property)))
        (if (symbol? value)
            (%widget-symbol-value value)
            value)))

    (define (widget-member widget property)
      ;; GNU Emacs's `widget-member': "Non-nil if there is a definition
      ;; in WIDGET for PROPERTY."
      ;;
      ;; **The walk ends at nil in Emacs and at #f here.** `(get TYPE
      ;; 'widget-type)' is nil for a class with no parent, and Emacs's
      ;; `(plist-member (cdr nil) ...)' is nil; a Scheme `(cdr #f)' is an
      ;; error, so the test is `pair?'.
      ;;--------------------------------------------------------------
      (cond ((not (pair? widget)) #f)
            ((and (pair? (cdr widget))
                  (plist-member (cdr widget) property))
             #t)
            ((car widget)
             (widget-member (get (car widget) 'widget-type) property))
            (else #f)))

    (define *widget-functions* (make-hash-table))
    ;; ^ The tree's stand-in for Emacs's function obarray, used by
    ;; `widget-apply': a widget method property holds a symbol, and a
    ;; Scheme symbol is not applicable. `widget-register-function!'
    ;; fills it at the end of this file; `cus-edit' and any other
    ;; library defining methods does the same for its own names. Named
    ;; in this library's header.

    (define (widget-register-function! symbol function)
      ;; Record FUNCTION under SYMBOL for `widget-apply'. Not an Emacs
      ;; function: the obarray is Emacs's.
      ;;--------------------------------------------------------------
      (hashq-set! *widget-functions* symbol function))

    (define (%widget-function function)
      (cond ((procedure? function) function)
            ((symbol? function)
             (or (hashq-ref *widget-functions* function)
                 ;; A command's symbol, as the action slots of Cus-edit's
                 ;; widgets and menu items hold (`:action Custom-set'):
                 ;; Emacs's funcall finds it in the obarray, which holds
                 ;; commands with the functions. This tree's obarray is
                 ;; the command table, so the same lookup is there.
                 ;;
                 ;; **What Emacs's function cell holds is the command's
                 ;; *body*, which is `command-api' here -
                 ;; `command-procedure' is the interactive entry, a
                 ;; wrapper that reads the command loop's arguments.
                 ;; Applying that wrapper to the widget machinery's
                 ;; `(widget event)' raised "Wrong number of arguments
                 ;; ... (uarg)" when a Customize button whose `:action'
                 ;; is a command symbol ("Apply" is `Custom-set') was
                 ;; pressed. `Custom-set' itself is `(&rest _ignore)',
                 ;; so the body accepts the extra arguments exactly as
                 ;; Emacs's does.
                 (let ((command (command-record-named
                                 (symbol->string function))))
                   (and command (command-api command)))
                 (error "Void function: ~a" function)))
            (else (error "Invalid function: ~a" function))))

    (define (widget-apply widget property . args)
      ;; GNU Emacs's `widget-apply': "Apply the value of WIDGET's
      ;; PROPERTY to the widget itself. Return the result of applying
      ;; the value of PROPERTY to WIDGET. ARGS are passed as extra
      ;; arguments to the function."
      ;;--------------------------------------------------------------
      (apply (%widget-function (widget-get widget property)) widget args))

    (define (widget-value widget)
      ;; GNU Emacs's `widget-value': "Extract the current value of
      ;; WIDGET."
      ;;--------------------------------------------------------------
      (widget-apply widget
                    ':value-to-external (widget-apply widget ':value-get)))

    (define (widget-value-set widget value)
      ;; GNU Emacs's `widget-value-set': "Set the current value of
      ;; WIDGET to VALUE."
      ;;--------------------------------------------------------------
      (widget-apply widget
                    ':value-set (widget-apply widget
                                             ':value-to-internal value)))

    (define (widget-default-get widget)
      ;; GNU Emacs's `widget-default-get': "Extract the default
      ;; external value of WIDGET."
      ;;--------------------------------------------------------------
      (widget-apply widget ':value-to-external
                    (or (widget-get widget ':value)
                        (begin
                          (when (widget-get widget ':args)
                            (set! widget (widget-copy widget))
                            (let ((args '()))
                              (for-each
                               (lambda (arg)
                                 (set! args
                                       (append args
                                               (if (widget-get arg ':inline)
                                                   (widget-get arg ':args)
                                                   (list arg)))))
                               (widget-get widget ':args))
                              (widget-put widget ':args args)))
                          (widget-apply widget ':default-get)))))

    (define (widget-inline-p widget . args)
      ;; GNU Emacs's `widget-inline-p': "Non-nil if the widget WIDGET is
      ;; inline. With BUBBLEP non-nil, check also if WIDGET has a member
      ;; that bubbles its inline property (if any), up to WIDGET, so
      ;; that WIDGET can act as an inline widget."
      ;;--------------------------------------------------------------
      (let ((bubblep (if (pair? args) (car args) #f)))
        (or (widget-get widget ':inline)
            (and bubblep
                 (widget-get widget ':inline-bubbles-p)
                 (widget-apply widget ':inline-bubbles-p)))))

    (define (widget-match-inline widget vals)
      ;; GNU Emacs's `widget-match-inline': "In WIDGET, match the start
      ;; of VALS. ... Return a list whose car contains all members of
      ;; VALS that matched WIDGET."
      ;;--------------------------------------------------------------
      (cond ((widget-inline-p widget #t)
             (widget-apply widget ':match-inline vals))
            ((and (or (pair? vals) (null? vals) (not vals))
                  (widget-apply widget ':match (car-safe vals)))
             (cons (list (car-safe vals)) (cdr-safe vals)))
            (else #f)))

    (define (widget-apply-action widget . args)
      ;; GNU Emacs's `widget-apply-action': "Apply :action in WIDGET in
      ;; response to EVENT."
      ;;--------------------------------------------------------------
      (let ((event (if (pair? args) (car args) #f)))
        (if (widget-apply widget ':active)
            (widget-apply widget ':action event)
            (error "Attempt to perform action on inactive widget"))))

    ;;----------------------------------------------------------------
    ;; Helper functions
    ;;----------------------------------------------------------------

    (define (widget-prompt-value widget prompt . args)
      ;; GNU Emacs's `widget-prompt-value': "Prompt for a value matching
      ;; WIDGET, using PROMPT. The current value is assumed to be VALUE,
      ;; unless UNBOUND is non-nil."
      ;;--------------------------------------------------------------
      (let* ((value (if (pair? args) (car args) #f))
             (unbound (if (and (pair? args) (pair? (cdr args))) (cadr args) #f))
             (widget (ensure-list widget))
             (prompt (format #f "[~a] ~a" (widget-type widget) prompt))
             (widget (widget-convert widget)))
        (let ((answer (widget-apply widget ':prompt-value prompt value unbound)))
          (unless (widget-apply widget ':match answer)
            (error "Value does not match ~s type" (car widget)))
          answer)))

    (define (widget-get-sibling widget)
      ;; GNU Emacs's `widget-get-sibling': "Get the item WIDGET is
      ;; assumed to toggle. This is only meaningful for radio buttons or
      ;; checkboxes in a list."
      ;;--------------------------------------------------------------
      (let* ((children (or (widget-get (widget-get widget ':parent)
                                        ':children)
                           '())))
        (let loop ((rest children))
          (cond ((null? rest) #f)
                ((eq? (widget-get (car rest) ':button) widget) (car rest))
                (else (loop (cdr rest)))))))

    (define (widget-map-buttons function . args)
      ;; GNU Emacs's `widget-map-buttons': "Map FUNCTION over the
      ;; buttons in BUFFER. FUNCTION is called with the arguments WIDGET
      ;; and MAPARG. If FUNCTION returns non-nil, the walk is canceled."
      ;;--------------------------------------------------------------
      (let ((buffer (if (pair? args) (car args) #f))
            (maparg (if (and (pair? args) (pair? (cdr args))) (cadr args) #f)))
        (let ((overlays (if buffer
                            (with-current-buffer buffer (overlay-lists))
                            (overlay-lists))))
          (let ((overlays (append (car overlays) (cdr overlays))))
            (let loop ((rest overlays))
              (unless (null? rest)
                (let ((widget (overlay-get (car rest) 'button)))
                  (if (and widget (function widget maparg))
                      #f
                      (loop (cdr rest))))))))))

    (define-command (widget-describe . args)
      "Describe the widget at point.
Displays a buffer with information about the widget (e.g., its actions)
as well as a link to browse all the properties of the widget.

This command resolves the indirection of widgets running the action of
its parents, so the real action executed can be known.

When called from Lisp, pass WIDGET-OR-POS as the widget to describe,
or a buffer position where a widget is present.  If WIDGET-OR-POS is nil,
the widget at point is the widget to describe."
      (interactive "d")
      ;; The browse link is `wid-browse.el`'s widget, a separate package
      ;; this tree does not carry; the rest is ported and the missing
      ;; type signals Emacs's "Unknown widget type" if reached.
      (let* ((widget-or-pos (if (pair? args) (car args) #f))
             (widget (if (widgetp widget-or-pos)
                         widget-or-pos
                         (widget-at widget-or-pos))))
        (when widget
          (let ((props (list (cons 'action
                                   (widget--resolve-parent-action widget))
                             (cons 'mouse-down-action
                                   (widget-get widget ':mouse-down-action)))))
            (with-help-window (help-buffer)
              (with-current-buffer (help-buffer)
                (widget-insert "This widget's type is ")
                (widget-create 'widget-browse ':format "%[%v%]\n%d"
                               ':doc (get (car widget) 'widget-documentation)
                               ':help-echo "Browse this widget's properties"
                               widget)
                (for-each
                 (lambda (action)
                   (let ((name (symbol-name action))
                         (val (cdr (assq action props))))
                     (when (procedure? val)
                       (widget-insert "\n\n"
                                      (propertize (capitalize name) 'face 'bold)
                                      "'\nThe " name " of this widget is")
                       (if (symbol? val)
                           (begin
                             (widget-insert " ")
                             (widget-create 'function-link ':value val
                                            ':button-prefix ""
                                            ':button-suffix ""
                                            ':help-echo "Describe this function"))
                           (begin
                             (widget-insert "\n")
                             (princ val))))))
                 '(action mouse-down-action))))
            (widget-setup)
            #t))))

    (define (widget--resolve-parent-action widget)
      ;; GNU Emacs's `widget--resolve-parent-action': "Resolve the real
      ;; action of WIDGET up its inheritance chain. Follow the WIDGET's
      ;; parents, until its :action is no longer `widget-parent-action',
      ;; and return its value."
      ;;--------------------------------------------------------------
      (let ((action (widget-get widget ':action))
            (parent (widget-get widget ':parent)))
        (let loop ()
          (if (eq? action 'widget-parent-action)
              (begin
                (set! parent (widget-get parent ':parent))
                (set! action (widget-get parent ':action))
                (loop))
              action))))

    ;;----------------------------------------------------------------
    ;; Images
    ;;----------------------------------------------------------------

    (define-custom widget-image-directory #f
      "Where widget button images are located.
If this variable is nil, widget will try to locate the directory
automatically."
      :group 'widgets
      :type 'directory)
    ;; ^ Emacs's default is the installed `images/custom` directory. This
    ;; tree has no `data-directory` and ships no widget images; nil is
    ;; Emacs's documented "locate it automatically" and leaves
    ;; `*image-load-path*` to answer.

    (define-custom widget-image-enable #t
      "If non-nil, use image buttons in widgets when available."
      :version "21.1"
      :group 'widgets
      :type 'boolean)

    (define-custom widget-image-conversion
      '((svg ".svg") (xpm ".xpm") (gif ".gif") (png ".png")
        (jpeg ".jpg" ".jpeg") (xbm ".xbm"))
      "Conversion alist from image formats to file name suffixes."
      :group 'widgets
      :type '(repeat (cons :format "%v"
                           (symbol :tag "Image Format" unknown)
                           (repeat :tag "Suffixes"
                                   (string :format "%v")))))

    (define (widget-image-find image)
      ;; GNU Emacs's `widget-image-find': "Create a graphical button
      ;; from IMAGE. ..."
      ;;--------------------------------------------------------------
      (cond ((not (and image (widget-image-enable) (display-graphic-p)))
             ;; We don't want or can't use images.
             #f)
            ((and (pair? image)
                  (eq? 'image (car image)))
             ;; Already an image spec. Use it.
             image)
            ((string? image)
             ;; A string. Look it up in relevant directories.
             (let ((specs '()))
               (for-each
                (lambda (elt)
                  (for-each
                   (lambda (ext)
                     (set! specs
                           (cons (list ':type (car elt)
                                       ':file (string-append image ext))
                                 specs)))
                   (cdr elt)))
                (widget-image-conversion))
               (let ((saved (*image-load-path*)))
                 (when (widget-image-directory)
                   (*image-load-path*
                    (cons (widget-image-directory) (*image-load-path*))))
                 (dynamic-wind
                   (lambda () #f)
                   (lambda () (find-image (nreverse specs)))
                   (lambda () (*image-load-path* saved))))))
            (else
             ;; Oh well.
             #f)))

    (define widget-button-pressed-face 'widget-button-pressed)
    (set! widget-button-pressed-face widget-button-pressed-face)
    ;; ^ GNU Emacs's `defvar widget-button-pressed-face'.

    (define (widget-image-insert widget tag image . args)
      ;; GNU Emacs's `widget-image-insert': "In WIDGET, insert the text
      ;; TAG or, if supported, IMAGE."
      ;;
      ;; **Buffer images are not carried**: the renderer draws
      ;; characters, and the tree has no `insert-image'. TAG is what a
      ;; text terminal shows in Emacs too, and the button's face applies
      ;; to it. Named in this library's header.
      ;;--------------------------------------------------------------
      (insert tag))

    (define-command (widget-move-and-invoke event)
      "Move to where you click, and if it is an active field, invoke it."
      (interactive "e")
      (mouse-set-point event)
      (let ((pos (widget-event-point event)))
        (if (and pos (get-char-property pos 'button))
            (widget-button-click event))))

    ;;----------------------------------------------------------------
    ;; Buttons
    ;;----------------------------------------------------------------

    (defgroup widget-button ()
      "The look of various kinds of buttons."
      :group 'widgets)

    (define-custom widget-button-prefix ""
      "String used as prefix for buttons."
      :type 'string
      :group 'widget-button)

    (define-custom widget-button-suffix ""
      "String used as suffix for buttons."
      :type 'string
      :group 'widget-button)

    ;;----------------------------------------------------------------
    ;; Creating Widgets
    ;;----------------------------------------------------------------

    (define (widget-create type . args)
      ;; GNU Emacs's `widget-create': "Create widget of TYPE. The
      ;; optional ARGS are additional keyword arguments."
      ;;--------------------------------------------------------------
      (let ((widget (apply widget-convert type args)))
        (widget-apply widget ':create)
        widget))

    (define (widget-create-child-and-convert parent type . args)
      ;; GNU Emacs's `widget-create-child-and-convert': "As part of the
      ;; widget PARENT, create a child widget TYPE. The child is
      ;; converted, using the keyword arguments ARGS."
      ;;--------------------------------------------------------------
      (let ((widget (apply widget-convert type args)))
        (widget-put widget ':parent parent)
        (unless (widget-get widget ':indent)
          (widget-put widget ':indent (+ (or (widget-get parent ':indent) 0)
                                        (or (widget-get widget ':extra-offset) 0)
                                        (widget-get parent ':offset))))
        (widget-apply widget ':create)
        widget))

    (define (widget-create-child parent type)
      ;; GNU Emacs's `widget-create-child': "Create widget of TYPE."
      ;;--------------------------------------------------------------
      (let ((widget (widget-copy type)))
        (widget-put widget ':parent parent)
        (unless (widget-get widget ':indent)
          (widget-put widget ':indent (+ (or (widget-get parent ':indent) 0)
                                        (or (widget-get widget ':extra-offset) 0)
                                        (widget-get parent ':offset))))
        (widget-apply widget ':create)
        widget))

    (define (widget-create-child-value parent type value)
      ;; GNU Emacs's `widget-create-child-value': "Create widget of TYPE
      ;; with value VALUE."
      ;;--------------------------------------------------------------
      (let ((widget (widget-copy type)))
        (widget-put widget ':value (widget-apply widget ':value-to-internal value))
        (widget-put widget ':parent parent)
        (unless (widget-get widget ':indent)
          (widget-put widget ':indent (+ (or (widget-get parent ':indent) 0)
                                        (or (widget-get widget ':extra-offset) 0)
                                        (widget-get parent ':offset))))
        (widget-apply widget ':create)
        widget))

    (define (widget-delete widget)
      ;; GNU Emacs's `widget-delete': "Delete WIDGET."
      ;;--------------------------------------------------------------
      (widget-apply widget ':delete))

    (define (widget-copy widget)
      ;; GNU Emacs's `widget-copy': "Make a deep copy of WIDGET."
      ;;--------------------------------------------------------------
      (widget-apply (copy-sequence widget) ':copy))

    (define (widget-convert type . args)
      ;; GNU Emacs's `widget-convert': "Convert TYPE to a widget without
      ;; inserting it in the buffer. The optional ARGS are additional
      ;; keyword arguments."
      ;;
      ;; Step for step: find `:args' in the type and in ARGS, run each
      ;; type's `:convert-widget' from the most specific up, apply the
      ;; keyword arguments, and convert `:value' to its internal form.
      ;;--------------------------------------------------------------
      (let* ((widget (if (symbol? type) (list type) (copy-sequence type)))
             (current widget)
             (done #f)
             (keys args))
        ;; First set the :args keyword.
        (let loop ()
          (when (and (pair? current) (pair? (cdr current))) ; look in the type
            (set! current
                  (if (and (keywordp (cadr current))
                           ;; If the last element is a keyword, it is
                           ;; still the :args element, even though it is
                           ;; a keyword.
                           (pair? (cddr current)))
                      (if (eq? (cadr current) ':args)
                          ;; If :args is explicitly specified, obey it.
                          #f
                          ;; Some other irrelevant keyword.
                          (cdr (cdr current)))
                      (begin
                        (set-cdr! current (list ':args (cdr current)))
                        #f)))
            (loop)))
        (let loop ((a args))
          (when (and (pair? a) (not done)) ; look in ARGS
            (cond ((eq? (car a) ':args)
                   ;; Handle explicit specification of :args.
                   (set! args (cadr a))
                   (set! done #t))
                  ((keywordp (car a))
                   ;; **The outer ARGS advances too.** Emacs's `(setq args
                   ;; (cddr args))' is what leaves only the *positional*
                   ;; tail for `:args' below - a documentation string
                   ;; passed after a keyword is the value, not part of a
                   ;; keyword list. (The port kept the original list,
                   ;; which made `:indent' the widget's value.)
                   (set! args (cddr a))
                   (loop (cddr a)))
                  (else (set! done #t)))))
        (when done
          (widget-put widget ':args args))
        ;; Then convert the widget.
        (set! type widget)
        (let loop ()
          (when (pair? type)
            (let ((convert-widget (plist-get (cdr type) ':convert-widget)))
              (if convert-widget
                  (set! widget ((%widget-function convert-widget) widget))))
            (set! type (get (car type) 'widget-type))
            (loop)))
        ;; Finally set the keyword args.
        (let loop ((ks keys))
          (when (pair? ks)
            (let ((next (nth 0 ks)))
              (let ((rest (if (keywordp next)
                              (begin
                                (widget-put widget next (nth 1 ks))
                                (nthcdr 2 ks))
                              #f)))
                (set! ks rest)
                (when rest (loop rest))))))
        ;; Convert the :value to internal format.
        (if (widget-member widget ':value)
            (widget-put widget
                        ':value (widget-apply widget
                                             ':value-to-internal
                                             (widget-get widget ':value))))
        ;; Return the newly created widget.
        widget))

    (define (widget-insert . args)
      ;; GNU Emacs's `widget-insert': "Call `insert' with ARGS even if
      ;; surrounding text is read only."
      ;;--------------------------------------------------------------
      (widget--allow-insertion
       (apply insert args)))

    (define (widget-convert-text type from to . args)
      ;; GNU Emacs's `widget-convert-text': "Return a widget of type
      ;; TYPE with endpoint FROM TO. ..."
      ;;--------------------------------------------------------------
      (let* ((button-from (if (pair? args) (car args) #f))
             (button-to (if (and (pair? args) (pair? (cdr args)))
                            (cadr args) #f))
             (args (if (and (pair? args) (pair? (cdr args)))
                       (cddr args) '()))
             (widget (apply widget-convert type ':delete 'widget-leave-text args))
             (from (copy-marker from))
             (to (copy-marker to)))
        (set-marker-insertion-type from #t)
        (set-marker-insertion-type to #f)
        (widget-put widget ':from from)
        (widget-put widget ':to to)
        (when button-from
          (widget-specify-button widget button-from button-to))
        widget))

    (define (widget-convert-button type from to . args)
      ;; GNU Emacs's `widget-convert-button': "Return a widget of type
      ;; TYPE with endpoint FROM TO. ..."
      ;;--------------------------------------------------------------
      (apply widget-convert-text type from to from to args))

    (define (widget-leave-text widget)
      ;; GNU Emacs's `widget-leave-text': "Remove markers and overlays
      ;; from WIDGET and its children."
      ;;--------------------------------------------------------------
      (let ((button (widget-get widget ':button-overlay))
            (sample (widget-get widget ':sample-overlay))
            (doc (widget-get widget ':doc-overlay))
            (field (widget-get widget ':field-overlay)))
        (set-marker (widget-get widget ':from) #f)
        (set-marker (widget-get widget ':to) #f)
        (when button (delete-overlay button))
        (when sample (delete-overlay sample))
        (when doc (delete-overlay doc))
        (when field (delete-overlay field))
        (for-each widget-leave-text (or (widget-get widget ':children) '()))))

    (define (widget-text widget)
      ;; GNU Emacs's `widget-text': "Get the text representation of the
      ;; widget."
      ;;--------------------------------------------------------------
      (let ((from (widget-get widget ':from))
            (to (widget-get widget ':to)))
        (when (and from to)
          (when (eq? (marker-buffer from) (marker-buffer to))
            (buffer-substring-no-properties from to)))))

    ;;----------------------------------------------------------------
    ;; Keymap and Commands
    ;;----------------------------------------------------------------
    ;;
    ;; **The three keymaps are defined after the commands they bind**,
    ;; where Emacs defines `widget-keymap' first. A Lisp keymap holds
    ;; `(quote widget-forward)' and needs nothing to exist yet; a Scheme
    ;; binding is the procedure itself, and `define-key' resolves it
    ;; when the form is evaluated. This is the tree's standing rule for
    ;; every keymap (`prog-mode.scm`'s M-q binding says the same), and
    ;; the departure is the order of two sections of one file.

    (define-command (widget-field-activate pos . args)
      "Invoke the editable field at point."
      (interactive "@d")
      (let ((field (widget-field-at pos))
            (event (if (pair? args) (car args) #f)))
        (if field
            (widget-apply-action field event)
            (let ((command (lookup-key (widget-global-map)
                                       (*this-command-keys*))))
              (when command (call-interactively command))))))

    (defface 'widget-button-pressed
      '((((min-colors 88) (class color))
         (:foreground "red1"))
        (((class color))
         (:foreground "red"))
        (#t (:weight bold :underline t)))
      "Face used for pressed buttons."
      ':group 'widget-faces)

    (define widget-button-click-moves-point #f)
    (set! widget-button-click-moves-point widget-button-click-moves-point)
    ;; ^ GNU Emacs's `defvar widget-button-click-moves-point': "If
    ;; non-nil, `widget-button-click' moves point to a button after
    ;; invoking it. If nil, point returns to its original position after
    ;; invoking a button."

    (define (%widget-read-event)
      ;; Emacs's `read--potential-mouse-event' (`subr.el:3692'):
      ;; "Read a mouse event."
      ;;
      ;; `read-key-event' answers the *key* and leaves the display's
      ;; event - the value that carries a position - in
      ;; `*last-read-event*', so this reads one and answers the event.
      ;; Emacs's recursion that skips a bare `mouse-movement' event is
      ;; carried: a motion event is not a click, and the button-tracking
      ;; loop below asks about releases.
      ;;--------------------------------------------------------------
      (let ((key (read-key-event -1)))
        (cond ((not key) #f)
              ((eq? key 'mouse-movement) (%widget-read-event))
              (else (*last-read-event*)))))

    (define (widget-button--check-and-call-button event button)
      ;; GNU Emacs's `widget-button--check-and-call-button': "Call BUTTON
      ;; if BUTTON is a widget and EVENT is correct for it. If nothing
      ;; was called, return non-nil."
      ;;
      ;; **The touch-screen arm is not carried** - no front end here
      ;; makes a touch event (this library's header says so). The mouse
      ;; arm is Emacs's.
      ;;
      ;; **Shape departure**: Emacs writes this as one deeply nested
      ;; `catch' around an `unwind-protect'; the helper `track-button!'
      ;; is that body and its `cancelled' argument is the `throw'.
      ;; Every clause and its order is Emacs's, but the nest is split so
      ;; that the Scheme parens can be kept straight - the one place in
      ;; this file where transcribing the nest whole did not work.
      ;;--------------------------------------------------------------
      (let* ((oevent event)
             (mouse-1 (memq (event-basic-type event) '(mouse-1 down-mouse-1)))
             (pos (widget-event-point event))
             (newpoint #f))
        (let ((overlay #f) (pressed-face #f) (face #f) (mouse-face #f))
          (define (track-button! cancelled)
            (save-excursion
              (when face
                (overlay-put overlay 'face pressed-face)
                (overlay-put overlay 'mouse-face pressed-face))
              (unless (widget-apply button ':mouse-down-action event)
                (let loop ()
                  (unless (widget-button-release-event-p event)
                    (set! event (%widget-read-event))
                    (when (and mouse-1 (mouse-movement-p event))
                      (set! *unread-command-events*
                            (cons event (*unread-command-events*)))
                      (set! event oevent)
                      (cancelled #f))
                    (unless (integer? event)
                      (let ((car-event (if (pair? event) (car event) event)))
                        (unless (memq car-event
                                      '(switch-frame select-window
                                        scroll-bar-movement))
                          (set! pos (widget-event-point event))
                          (if (and pos (eq? (get-char-property pos 'button)
                                            button))
                              (when face
                                (overlay-put overlay 'face pressed-face)
                                (overlay-put overlay 'mouse-face pressed-face))
                              (begin
                                (overlay-put overlay 'face face)
                                (overlay-put overlay 'mouse-face
                                             mouse-face))))))
                    (loop)))
              ;; When mouse is released over the button, run its action
              ;; function.
              (when (and pos (eq? (get-char-property pos 'button) button))
                (goto-char pos)
                (widget-apply-action button event)
                (if widget-button-click-moves-point
                    (set! newpoint (point)))))))
          (set! newpoint
                (call/cc
                 (lambda (cancelled)
                   (save-selected-window
                    (select-window (posn-window (event-start event)))
                    (save-excursion
                      (goto-char (posn-point (event-start event)))
                      (let* ((ov (widget-get button ':button-overlay))
                             (pf (or (widget-get button ':pressed-face)
                                     widget-button-pressed-face))
                             (f (overlay-get ov 'face))
                             (mf (overlay-get ov 'mouse-face)))
                        (set! overlay ov)
                        (set! pressed-face pf)
                        (set! face f)
                        (set! mouse-face mf)
                        (dynamic-wind
                         (lambda () #f)
                         (lambda () (track-button! cancelled))
                         (lambda ()
                           (overlay-put overlay 'face face)
                           (overlay-put overlay 'mouse-face mouse-face)))))
                    (when newpoint (goto-char newpoint))
                    #f)))))
        ;; Return to the position of point as it existed during the
        ;; button-tracking loop when the press was cancelled.
        (when newpoint (goto-char newpoint))))

    (define-command (widget-button-click event)
      "Invoke the button that the mouse is pointing at."
      (interactive "e")
      (if (widget-event-point event)
          (let* ((mouse-1 (memq (event-basic-type event) '(mouse-1 down-mouse-1)))
                 (pos (widget-event-point event))
                 (start (event-start event))
                 (button (get-char-property
                          pos 'button (and (window-type? (posn-window start))
                                           (window-buffer (posn-window start))))))
            (when (or (not button)
                      (widget-button--check-and-call-button event button))
              (let ((up #t)
                    (command #f))
                ;; Mouse click not on a widget button. Find the global
                ;; command to run, and check whether it is bound to an
                ;; up event.
                (cond
                 (mouse-1
                  (cond ((set! command
                               (lookup-key (widget-global-map)
                                           (vector 'down-mouse-1)))
                         (set! up #f))
                        ((set! command
                               (lookup-key (widget-global-map)
                                           (vector 'mouse-1))))))
                 (else
                  (cond ((set! command
                               (lookup-key (widget-global-map)
                                           (vector 'down-mouse-2)))
                         (set! up #f))
                        ((set! command
                               (lookup-key (widget-global-map)
                                           (vector 'mouse-2)))))))
                (when up
                  ;; Don't execute up events twice.
                  (let loop ()
                    (unless (widget-button-release-event-p event)
                      (set! event (%widget-read-event))
                      (loop))))
                (when command
                  (call-interactively command)))))
          (message "You clicked somewhere weird.")))

    ;; Make sure `touch-screen-handle-touch' abstains from emulating
    ;; down-mouse-1 events for `widget-button-click'.
    (put 'widget-button-click 'ignored-mouse-command #t)

    (define-command (widget-button-press pos . args)
      "Invoke button at POS."
      (interactive "@d")
      (let ((button (get-char-property pos 'button))
            (event (if (pair? args) (car args) #f)))
        (if button
            (widget-apply-action button event)
            (let ((command (lookup-key (widget-global-map)
                                       (*this-command-keys*))))
              (when command
                (call-interactively command))))))

    (define-custom widget-skip-inactive #f
      "If non-nil, skip inactive widgets when tabbing through buffer."
      :version "30.1"
      :group 'widgets
      :type 'boolean)

    (define (widget-tabable-at . args)
      ;; GNU Emacs's `widget-tabable-at': "Return the tabable widget at
      ;; POS, or nil. POS defaults to the value of (point). If user
      ;; option `widget-skip-inactive' is non-nil, inactive widgets are
      ;; not tabable."
      ;;--------------------------------------------------------------
      (let ((pos (if (pair? args) (car args) #f)))
        (let ((widget (widget-at pos)))
          (if (and widget (if (widget-skip-inactive)
                              (widget-apply widget ':active)
                              #t))
              (let ((order (widget-get widget ':tab-order)))
                (if order
                    (if (>= order 0)
                        widget)
                    widget))))))

    (define widget-use-overlay-change #t)
    ;; ^ GNU Emacs's `defvar widget-use-overlay-change': "If non-nil,
    ;; use overlay change functions to tab around in the buffer. This is
    ;; much faster."

    (define (widget-move arg . args)
      ;; GNU Emacs's `widget-move': "Move point to the ARGth next field
      ;; or button. ARG may be negative to move backward. If the
      ;; optional argument SUPPRESS-ECHO is non-nil, suppress showing in
      ;; the echo area the help-echo, if any, for the final position."
      ;;
      ;; `catch'/'throw' is `call/cc' with the escape procedure, as
      ;; everywhere in this tree.
      ;;--------------------------------------------------------------
      (let* ((suppress-echo (if (pair? args) (car args) #f))
             (wrapped 0)
             (number arg)
             (fwd (> arg 0))
             (bwd (< arg 0))
             (old (widget-tabable-at))
             (tabable (if old 1 0))
             (pos #f))
        (call/cc
         (lambda (one)
           (let loop ()
             (when (> (abs arg) 0)
               (cond ((or (and fwd (eobp)) (and bwd (bobp)))
                      (goto-char (if fwd (point-min) (point-max)))
                      (set! wrapped (+ wrapped 1)))
                     (widget-use-overlay-change
                      (goto-char (if fwd
                                     (next-overlay-change (point))
                                     (previous-overlay-change (point)))))
                     (else
                      (if fwd (forward-char 1) (backward-char 1))))
               (when (and (= wrapped 2) (eqv? arg number))
                 (if (= tabable 1)
                     (begin
                       (goto-char pos)
                       (one (message "Only one tabable widget")))
                     (error "No buttons or fields found")))
               (let ((new (widget-tabable-at)))
                 (when new
                   (if (eq? new old)
                       (set! pos (point))
                       (begin
                         (set! tabable (+ tabable 1))
                         (set! arg (if fwd (- arg 1) (+ arg 1)))
                         (set! old new)))))
               (loop)))))
        (let ((new (widget-tabable-at)))
          (let loop ()
            (when (and (eq? (widget-tabable-at) new) (not (bobp)))
              (backward-char 1)
              (loop))))
        ;; If the widget is at BOB, point is already at the widget's
        ;; starting position; otherwise, advance point to put it at the
        ;; start of the widget (cf. bug#69943 and bug#72995).
        (unless (and (widget-tabable-at) (bobp)) (forward-char 1))
        (unless suppress-echo
          (widget-echo-help (point)))
        (run-hooks *widget-move-hook*)))

    (define-command (widget-forward arg . args)
      "Move point forward across ARG fields or buttons.
Interactively, ARG is the prefix numeric argument and defaults to 1.
If the optional argument SUPPRESS-ECHO is non-nil, suppress showing
in the echo area the help-echo, if any, for the final position."
      (interactive "p")
      (run-hooks *widget-forward-hook*)
      (widget-move arg (if (pair? args) (car args) #f)))

    (define-command (widget-backward arg . args)
      "Move point back across ARG fields or buttons.
Interactively, ARG is the prefix numeric argument and defaults to 1.
If the optional argument SUPPRESS-ECHO is non-nil, suppress showing
in the echo area the help-echo, if any, for the final position."
      (interactive "p")
      (run-hooks *widget-backward-hook*)
      (widget-move (- arg) (if (pair? args) (car args) #f)))

    ;; Since the widget code uses a `field' property to identify fields,
    ;; ordinary beginning-of-line does the right thing.
    (define widget-beginning-of-line beginning-of-line)
    ;; ^ GNU Emacs's `(defalias 'widget-beginning-of-line
    ;; #'beginning-of-line)'.

    (define-command (widget-end-of-line)
      "Go to end of field or end of line, whichever is first.
Trailing spaces at the end of padded fields are not considered part of
the field."
      (interactive)
      ;; Ordinary end-of-line does the right thing, because we're inside
      ;; text with a `field' property.
      (end-of-line)
      (unless (eolp)
        ;; ... except that we want to ignore trailing spaces in fields
        ;; that aren't terminated by a newline, because they are used as
        ;; padding, and ignored when extracting the entered value.
        (skip-chars-backward " " (field-beginning (- (point) 1)))))

    (define-command (widget-kill-line)
      "Kill to end of field or end of line, whichever is first."
      (interactive)
      (let* ((field (widget-field-find (point)))
             (end (and field (widget-field-end field))))
        (if (and field (> (line-beginning-position 2) (%widget-position end)))
            (kill-region (point) end)
            (call-interactively 'kill-line))))

    (define-command (widget-narrow-to-field)
      "Narrow to field."
      (interactive)
      (let ((field (widget-field-find (point))))
        (if field
            (narrow-to-region (line-beginning-position)
                              (line-end-position)))))

    (define-command (widget-complete)
      "Complete content of editable field from point.
When not inside a field, signal an error."
      (interactive)
      ;; GNU Emacs's `widget-complete' (`wid-edit.el:1442'). A
      ;; function-valued answer is called; the list arm - a field's
      ;; `:completions-function` answering `(BEG END COLLECTION ...)` -
      ;; is `completion-in-region` with the plist's `:predicate`.
      (let ((data (widget-completions-at-point)))
        (cond
         ((procedure? data) (data))
         ((pair? data)
          (parameterize ((*completion-extra-properties* (nth 3 data)))
            (completion-in-region (nth 0 data) (nth 1 data) (nth 2 data)
                                  (plist-get (*completion-extra-properties*)
                                             ':predicate))))
         (else
          (error "No completions available for this field")))))

    (define (widget-completions-at-point)
      ;; GNU Emacs's `widget-completions-at-point'.
      ;;--------------------------------------------------------------
      (let ((field (widget-field-find (point))))
        (if field
            (widget-apply field ':completions-function)
            (error "Not in an editable field"))))

    (define *widget-move-hook* (make-parameter '()))
    (define *widget-forward-hook* (make-parameter '()))
    (define *widget-backward-hook* (make-parameter '()))
    ;; ^ GNU Emacs's `widget-move-hook', `widget-forward-hook' and
    ;; `widget-backward-hook' - `defvar`s run by the three movers.

    ;;----------------------------------------------------------------
    ;; The widget keymaps
    ;;----------------------------------------------------------------

    (define widget-keymap
      (let ((map (make-sparse-keymap)))
        (define-key map (kbd "TAB") widget-forward)
        (define-key map (kbd "M-TAB") widget-backward)
        (define-key map (kbd "S-TAB") widget-backward)
        (define-key map (kbd "<backtab>") widget-backward)
        (define-key map (vector 'down-mouse-2) widget-button-click)
        (define-key map (vector 'down-mouse-1) widget-button-click)
        ;; The following definition needs to avoid using escape
        ;; sequences that might get converted to ^M when building
        ;; loaddefs.el; `(control ?m)' is RET, which `kbd' spells.
        (define-key map (kbd "RET") widget-button-press)
        (put 'widget-backward ':advertised-binding (vector (kbd "S-TAB")))
        map))
    ;; ^ GNU Emacs's `widget-keymap': "Keymap containing useful binding
    ;; for buffers containing widgets. Recommended as a parent keymap
    ;; for modes using widgets."

    (define (widget-global-map)
      ;; GNU Emacs's `widget-global-map` (`defvar-local`): "Keymap used
      ;; for events a widget does not handle itself." A buffer-local
      ;; variable, so an accessor pair over the buffer's slot with
      ;; `global-map` - this tree's `*default-keymap*` - as its default.
      ;;--------------------------------------------------------------
      (buffer-local-value (current-buffer) 'widget-global-map
                          *default-keymap*))

    (define (set!widget-global-map value)
      (set-buffer-local-value! (current-buffer) 'widget-global-map value))

    (define widget-field-keymap
      (let ((map (copy-keymap widget-keymap)))
        (define-key map (kbd "C-k") widget-kill-line)
        (define-key map (kbd "M-TAB") widget-complete)
        (define-key map (kbd "RET") widget-field-activate)
        ;; Since the widget code uses a `field' property to identify
        ;; fields, ordinary beginning-of-line does the right thing.
        (define-key map (kbd "C-e") widget-end-of-line)
        map))
    ;; ^ GNU Emacs's `widget-field-keymap': "Keymap used inside an
    ;; editable field."

    (define widget-text-keymap
      (let ((map (copy-keymap widget-keymap)))
        (define-key map (kbd "C-e") widget-end-of-line)
        map))
    ;; ^ GNU Emacs's `widget-text-keymap': "Keymap used inside a text
    ;; field."

    ;;----------------------------------------------------------------
    ;; Setting up the buffer
    ;;----------------------------------------------------------------

    (define (widget-field-new)
      ;; GNU Emacs's `widget-field-new` (`defvar-local`): "List of all
      ;; newly created editable fields in the buffer."
      ;;--------------------------------------------------------------
      (buffer-local-value (current-buffer) 'widget-field-new '()))

    (define (set!widget-field-new value)
      (set-buffer-local-value! (current-buffer) 'widget-field-new value))

    (define (widget-field-list)
      ;; GNU Emacs's `widget-field-list` (`defvar-local`): "List of all
      ;; editable fields in the buffer."
      ;;--------------------------------------------------------------
      (buffer-local-value (current-buffer) 'widget-field-list '()))

    (define (set!widget-field-list value)
      (set-buffer-local-value! (current-buffer) 'widget-field-list value))

    (define (widget-at . args)
      ;; GNU Emacs's `widget-at': "The button or field at POS (default,
      ;; point)."
      ;;--------------------------------------------------------------
      (let ((pos (if (pair? args) (car args) #f)))
        (let ((widget (or (get-char-property (or pos (point)) 'button)
                          (widget-field-at pos))))
          (and (widgetp widget) widget))))

    (define (widget-setup)
      ;; GNU Emacs's `widget-setup': "Setup current buffer so editing
      ;; string widgets works."
      ;;--------------------------------------------------------------
      (widget--allow-insertion
       (let loop ()
         (unless (null? (widget-field-new))
           (let ((field (car (widget-field-new))))
             (set!widget-field-new (cdr (widget-field-new)))
             (set!widget-field-list (cons field (widget-field-list)))
             (let ((from (car (widget-get field ':field-overlay)))
                   (to (cdr (widget-get field ':field-overlay))))
               (widget-specify-field field
                                     (marker-position from)
                                     (marker-position to))
               (set-marker from #f)
               (set-marker to #f)))
           (loop))))
      (widget-clear-undo)
      (widget-add-change))

    (define (widget-field-last)
      ;; GNU Emacs's `widget-field-last` (`defvar-local`): "Last field
      ;; containing point."
      ;;--------------------------------------------------------------
      (buffer-local-value (current-buffer) 'widget-field-last #f))

    (define (set!widget-field-last value)
      (set-buffer-local-value! (current-buffer) 'widget-field-last value))

    (define (widget-field-was)
      ;; GNU Emacs's `widget-field-was` (`defvar-local`): "The widget
      ;; data before the change."
      ;;--------------------------------------------------------------
      (buffer-local-value (current-buffer) 'widget-field-was #f))

    (define (set!widget-field-was value)
      (set-buffer-local-value! (current-buffer) 'widget-field-was value))

    (define (widget-field-at pos)
      ;; GNU Emacs's `widget-field-at': "Return the widget field at POS,
      ;; or nil if none."
      ;;--------------------------------------------------------------
      (let ((field (get-char-property (or pos (point)) 'field)))
        (if (eq? field 'boundary)
            (get-char-property (or pos (point)) 'real-field)
            field)))

    (define (widget-field-buffer widget)
      ;; GNU Emacs's `widget-field-buffer': "Return the buffer of
      ;; WIDGET's editing field."
      ;;--------------------------------------------------------------
      (let ((overlay (widget-get widget ':field-overlay)))
        (cond ((overlayp overlay) (overlay-buffer overlay))
              ((pair? overlay) (marker-buffer (car overlay))))))

    (define (widget-field-start widget)
      ;; GNU Emacs's `widget-field-start': "Return the start of WIDGET's
      ;; editing field."
      ;;--------------------------------------------------------------
      (let ((overlay (widget-get widget ':field-overlay)))
        ;; Emacs's `(car nil)' is nil; a Scheme `(car #f)' is an error,
        ;; and a fresh editable field has no overlay yet.
        (cond ((overlayp overlay) (overlay-start overlay))
              ((pair? overlay) (car overlay))
              (else #f))))

    (define (widget-field-end widget)
      ;; GNU Emacs's `widget-field-end': "Return the end of WIDGET's
      ;; editing field."
      ;;--------------------------------------------------------------
      (let ((overlay (widget-get widget ':field-overlay)))
        ;; Don't subtract one if local-map works at the end of the
        ;; overlay, or if a special `boundary' field has been added after
        ;; the widget field.
        (if (overlayp overlay)
            ;; Don't proceed if overlay has been removed from buffer.
            (when (overlay-buffer overlay)
              (if (and (not (eq? (with-current-buffer
                                     (widget-field-buffer widget)
                                   (save-restriction
                                     ;; `widget-narrow-to-field' can be
                                     ;; active when this function is called
                                     ;; from a change-functions hook. So
                                     ;; temporarily remove field narrowing
                                     ;; before calling `get-char-property'.
                                     (widen)
                                     (get-char-property (overlay-end overlay)
                                                        'field)))
                                 'boundary))
                       (or widget-field-add-space
                           (not (widget-get widget ':size))))
                  (- (overlay-end overlay) 1)
                  (overlay-end overlay)))
            (and (pair? overlay) (cdr overlay)))))

    (define (widget-field-text-end widget)
      ;; GNU Emacs's `widget-field-text-end'.
      ;;--------------------------------------------------------------
      (let ((to (%widget-position (widget-field-end widget)))
            (size (widget-get widget ':size)))
        (if (or (not size) (= size 0))
            to
            (let ((from (%widget-position (widget-field-start widget))))
              (if (and from to)
                  (with-current-buffer (widget-field-buffer widget)
                    (let loop ()
                      (when (and (> to from)
                                 (char=? (char-after (- to 1)) #\space))
                        (set! to (- to 1))
                        (loop)))
                    to))))))

    (define (widget-field-find pos)
      ;; GNU Emacs's `widget-field-find': "Return the field at POS.
      ;; Unlike (get-char-property POS 'field), this works with empty
      ;; fields too."
      ;;--------------------------------------------------------------
      (let ((found #f))
        (for-each
         (lambda (field)
           (when (and (<= (%widget-position (widget-field-start field)) pos)
                      (<= pos (%widget-position (widget-field-end field))))
             (when found
               (error "Overlapping fields"))
             (set! found field)))
         (widget-field-list))
        found))

    (define (widget-before-change from to)
      ;; GNU Emacs's `widget-before-change': "This is how, for example,
      ;; a variable changes its state to `modified' when it is being
      ;; edited."
      ;;
      ;; Emacs signals `text-read-only' with a data string; this tree
      ;; has one error type, so `error' with the same message is the
      ;; nearest spelling. Named in this library's header's class.
      ;;--------------------------------------------------------------
      (unless (*inhibit-read-only*)
        (let ((from-field (widget-field-find from))
              (to-field (widget-field-find to)))
          (cond ((not (eq? from-field to-field))
                 (add-hook *post-command-hook* widget-add-change #f #t)
                 (error "Change should be restricted to a single field"))
                ((not from-field)
                 (add-hook *post-command-hook* widget-add-change #f #t)
                 (error "Attempt to change text outside editable field"))
                (widget-field-use-before-change
                 (widget-apply from-field ':notify
                               from-field (list 'before-change from to)))))))

    (define (widget-add-change)
      ;; GNU Emacs's `widget-add-change'.
      ;;--------------------------------------------------------------
      (remove-hook *post-command-hook* widget-add-change #t)
      (add-hook *before-change-functions* widget-before-change #f #t)
      (add-hook *after-change-functions* widget-after-change #f #t))

    (define (widget-after-change from to old)
      ;; GNU Emacs's `widget-after-change': "Adjust field size and text
      ;; properties."
      ;;--------------------------------------------------------------
      (let ((field (widget-field-find from))
            (other (widget-field-find to)))
        (when field
          (unless (eq? field other)
            (error "Change in different fields"))
          (let ((size (widget-get field ':size)))
            (when size
              (let ((begin (widget-field-start field))
                    (end (widget-field-end field)))
                (cond ((< (- end begin) size)
                       ;; Field too small.
                       (save-excursion
                         (goto-char end)
                         (insert-char #\space (- (+ begin size) end))))
                      ((> (- end begin) size)
                       ;; Field too large and ...
                       (set! begin (if (or (< (point) (+ begin size))
                                           (> (point) end))
                                       ;; Point is outside extra space.
                                       (+ begin size)
                                       ;; Point is within the extra space.
                                       (point)))
                       (save-excursion
                         (goto-char end)
                         (let loop ()
                           (let ((c (preceding-char)))
                             (when (and c
                                        (char=? c #\space)
                                        (> (point) begin))
                               (delete-char -1)
                               (loop)))))))))
            (widget-specify-secret field))
          (widget-apply field ':notify field (list 'after-change from to)))))

    ;;----------------------------------------------------------------
    ;; Widget Functions
    ;;----------------------------------------------------------------
    ;;
    ;; These functions are used in the definition of multiple widgets.

    (define (widget-parent-action widget . args)
      ;; GNU Emacs's `widget-parent-action`: "Tell :parent of WIDGET to
      ;; handle the :action. Optional EVENT is the event that triggered
      ;; the action."
      ;;--------------------------------------------------------------
      (widget-apply (widget-get widget ':parent) ':action
                    (if (pair? args) (car args) #f)))

    (define (widget-children-value-delete widget)
      ;; GNU Emacs's `widget-children-value-delete': "Delete all
      ;; :children and :buttons in WIDGET."
      ;;--------------------------------------------------------------
      (for-each widget-delete (or (widget-get widget ':children) '()))
      (widget-put widget ':children #f)
      (for-each widget-delete (or (widget-get widget ':buttons) '()))
      (widget-put widget ':buttons #f))

    (define (widget-children-validate widget)
      ;; GNU Emacs's `widget-children-validate': "All the :children must
      ;; be valid."
      ;;--------------------------------------------------------------
      (let ((children (widget-get widget ':children))
            (found #f))
        (let loop ((rest children))
          (when (and (pair? rest) (not found))
            (let ((child (car rest)))
              (set! found (widget-apply child ':validate)))
            (unless found (loop (cdr rest)))))
        found))

    (define (widget-child-value-get widget)
      ;; GNU Emacs's `widget-child-value-get': "Get the value of the
      ;; first member of :children in WIDGET."
      ;;--------------------------------------------------------------
      (widget-value (car-safe (widget-get widget ':children))))

    (define (widget-child-value-inline widget)
      ;; GNU Emacs's `widget-child-value-inline': "Get the inline value
      ;; of the first member of :children in WIDGET."
      ;;--------------------------------------------------------------
      (widget-apply (car-safe (widget-get widget ':children)) ':value-inline))

    (define (widget-child-validate widget)
      ;; GNU Emacs's `widget-child-validate': "The result of validating
      ;; the first member of :children in WIDGET."
      ;;--------------------------------------------------------------
      (widget-apply (car-safe (widget-get widget ':children)) ':validate))

    (define (widget-type-value-create widget)
      ;; GNU Emacs's `widget-type-value-create': "Convert and
      ;; instantiate the value of the :type attribute of WIDGET. Store
      ;; the newly created widget in the :children attribute. ..."
      ;;--------------------------------------------------------------
      (let ((value (widget-get widget ':value))
            (type (widget-get widget ':type)))
        (widget-put widget ':children
                    (list (widget-create-child-value widget
                                                     (widget-convert type)
                                                     value)))))

    (define (widget-type-default-get widget)
      ;; GNU Emacs's `widget-type-default-get': "Get default value from
      ;; the :type attribute of WIDGET. ..."
      ;;--------------------------------------------------------------
      (widget-default-get (widget-convert (widget-get widget ':type))))

    (define (widget-type-match widget value)
      ;; GNU Emacs's `widget-type-match': "Non-nil if the :type value of
      ;; WIDGET matches VALUE. ..."
      ;;--------------------------------------------------------------
      (widget-apply (widget-convert (widget-get widget ':type))
                    ':match value))

    (define (widget-types-copy widget)
      ;; GNU Emacs's `widget-types-copy': "Copy :args as widget types in
      ;; WIDGET."
      ;;--------------------------------------------------------------
      (widget-put widget ':args (mapcar widget-copy (widget-get widget ':args)))
      widget)

    (define (widget-types-convert-widget widget)
      ;; GNU Emacs's `widget-types-convert-widget': "Convert :args as
      ;; widget types in WIDGET."
      ;;--------------------------------------------------------------
      (widget-put widget ':args (mapcar widget-convert
                                        (widget-get widget ':args)))
      widget)

    (define (widget-value-convert-widget widget)
      ;; GNU Emacs's `widget-value-convert-widget': "Initialize :value
      ;; from :args in WIDGET."
      ;;--------------------------------------------------------------
      (let ((args (widget-get widget ':args)))
        (when (pair? args)
          (widget-put widget ':value (car args))
          ;; Don't convert :value here, as this is done in
          ;; `widget-convert'.
          (widget-put widget ':args #f)))
      widget)

    (define (widget-value-value-get widget)
      ;; GNU Emacs's `widget-value-value-get': "Return the :value
      ;; property of WIDGET."
      ;;--------------------------------------------------------------
      (widget-get widget ':value))

    ;;----------------------------------------------------------------
    ;; The `default' Widget
    ;;----------------------------------------------------------------

    (define-widget 'default #f
      "Basic widget other widgets are derived from."
      ':value-to-internal (lambda (widget value) value)
      ':value-to-external (lambda (widget value) value)
      ':button-prefix 'widget-button-prefix
      ':button-suffix 'widget-button-suffix
      ':completions-function 'widget-default-completions
      ':create 'widget-default-create
      ':indent #f
      ':offset 0
      ':format-handler 'widget-default-format-handler
      ':button-face-get 'widget-default-button-face-get
      ':mouse-face-get 'widget-default-mouse-face-get
      ':sample-face-get 'widget-default-sample-face-get
      ':delete 'widget-default-delete
      ':copy 'identity
      ':value-set 'widget-default-value-set
      ':value-inline 'widget-default-value-inline
      ':value-delete 'ignore
      ':default-get 'widget-default-default-get
      ':menu-tag-get 'widget-default-menu-tag-get
      ':validate 'ignore
      ':active 'widget-default-active
      ':activate 'widget-specify-active
      ':deactivate 'widget-default-deactivate
      ':mouse-down-action 'ignore
      ':action 'widget-default-action
      ':notify 'widget-default-notify
      ':prompt-value 'widget-default-prompt-value)

    (define *widget--completing-widget* (make-parameter #f))
    ;; ^ GNU Emacs's `(defvar widget--completing-widget)', which
    ;; `widget-default-completions`' third arm `let`-binds.

    (define (widget-default-completions widget)
      ;; GNU Emacs's `widget-default-completions': "Return completion
      ;; data, like `completion-at-point-functions' would."
      ;;--------------------------------------------------------------
      (let ((completions (widget-get widget ':completions)))
        (cond
         (completions
          (list (widget-field-start widget)
                (max (point) (widget-field-text-end widget))
                completions))
         ((widget-get widget ':complete)
          (lambda () (widget-apply widget ':complete)))
         ((widget-get widget ':complete-function)
          (lambda ()
            (parameterize ((*widget--completing-widget* widget))
              (call-interactively
               (widget-get widget ':complete-function))))))))

    (define (widget--prepare-markers-for-inside-insertion widget)
      ;; GNU Emacs's `widget--prepare-markers-for-inside-insertion':
      ;; "Prepare the WIDGET's parent for insertions inside it, if
      ;; necessary. ... Returns a list of the markers that had its type
      ;; changed, for later resetting."
      ;;--------------------------------------------------------------
      (let* ((parent (widget-get widget ':parent))
             (parent-from-marker (and parent (widget-get parent ':from)))
             (parent-to-marker (and parent (widget-get parent ':to)))
             (lst '())
             (pos (point)))
        (when (and parent-from-marker
                   (eqv? pos (marker-position parent-from-marker))
                   (marker-insertion-type parent-from-marker))
          (set-marker-insertion-type parent-from-marker #f)
          (set! lst (cons (cons parent-from-marker #t) lst)))
        (when (and parent-to-marker
                   (eqv? pos (marker-position parent-to-marker))
                   (not (marker-insertion-type parent-to-marker)))
          (set-marker-insertion-type parent-to-marker #t)
          (set! lst (cons (cons parent-to-marker #f) lst)))
        (if (pair? lst)
            (nconc lst (widget--prepare-markers-for-inside-insertion parent))
            lst)))

    (define (widget--revert-markers-for-outside-insertion markers)
      ;; GNU Emacs's `widget--revert-markers-for-outside-insertion':
      ;; "Revert MARKERS for insertions that do not belong to a widget."
      ;;--------------------------------------------------------------
      (for-each (lambda (marker)
                  (set-marker-insertion-type (car marker) (cdr marker)))
                markers))

    (define (widget-default-create widget)
      ;; GNU Emacs's `widget-default-create': "Create WIDGET at point in
      ;; the current buffer."
      ;;
      ;; The format walk is Emacs's `while' as a named `let`; each state
      ;; it carries is one of the C's `setq`ed variables.
      ;;--------------------------------------------------------------
      (widget-specify-insert
       (let* ((str (widget-get widget ':format))
              (markers (widget--prepare-markers-for-inside-insertion widget)))
         (let loop ((onext 0) (next 0)
                    (button-begin #f) (button-end #f)
                    (sample-begin #f) (sample-end #f)
                    (doc-begin #f) (doc-end #f)
                    (value-pos #f))
           (let ((m (string-match "%\\(.\\)" str next)))
             (if (not m)
                 (begin
                   ;; Insert remaining literal text, if any.
                   (when (> (%length str) next)
                     (insert (%substring str next)))
                   ;; Specify button, sample, and doc, and insert value.
                   (when (and button-begin button-end)
                     (widget-specify-button widget button-begin button-end))
                   (when (and sample-begin sample-end)
                     (widget-specify-sample widget sample-begin sample-end))
                   (when (and doc-begin doc-end)
                     (widget-specify-doc widget doc-begin doc-end))
                   (when value-pos
                     (goto-char value-pos)
                     (widget-apply widget ':value-create))
                   (widget--revert-markers-for-outside-insertion markers))
                 (let* ((next (match-end 1))
                        (escape (string-ref (match-string 1 str) 0)))
                   ;; If we skipped some literal text, insert it.
                   (when (/= (- next onext) 2)
                     (insert (%substring str onext (- next 2))))
                   (cond
                    ((char=? escape #\%)
                     (insert "%"))
                    ((char=? escape #\[)
                     (set! button-begin (point))
                     (insert (widget-get-indirect widget ':button-prefix)))
                    ((char=? escape #\])
                     (insert (widget-get-indirect widget ':button-suffix))
                     (set! button-end (point)))
                    ((char=? escape #\{)
                     (set! sample-begin (point)))
                    ((char=? escape #\})
                     (set! sample-end (point)))
                    ((char=? escape #\n)
                     (when (widget-get widget ':indent)
                       (insert "\n")
                       (insert-char #\space (widget-get widget ':indent))))
                    ((char=? escape #\t)
                     (let ((image (widget-get widget ':tag-glyph))
                           (tag (substitute-command-keys
                                 (widget-get widget ':tag))))
                       (cond (image
                              (widget-image-insert widget (or tag "image")
                                                   image))
                             (tag
                              (insert tag))
                             (else
                              (princ (widget-get widget ':value)
                                     (current-buffer))))))
                    ((char=? escape #\d)
                     (let ((doc (widget-get widget ':doc)))
                       (when doc
                         (set! doc-begin (point))
                         (insert (substitute-command-keys doc))
                         (let loop ()
                           (let ((c (preceding-char)))
                             (when (and c (char=? c #\newline))
                               (delete-char -1)
                               (loop))))
                         (insert "\n")
                         (set! doc-end (point)))))
                    ((char=? escape #\h)
                     (widget-add-documentation-string-button widget))
                    ((char=? escape #\v)
                     (if (and button-begin (not button-end))
                         (widget-apply widget ':value-create)
                         (set! value-pos (point))))
                    (else
                     (widget-apply widget ':format-handler escape)))
                   (loop next next button-begin button-end
                         sample-begin sample-end doc-begin doc-end
                         value-pos)))))
         (let ((from (point-min-marker))
               (to (point-max-marker)))
           (set-marker-insertion-type from #t)
           (set-marker-insertion-type to #f)
           (widget-put widget ':from from)
           (widget-put widget ':to to))))
      (widget-clear-undo))

    (define (widget-default-format-handler widget escape)
      ;; GNU Emacs's `widget-default-format-handler'.
      ;;--------------------------------------------------------------
      (error "Unknown escape `~a'" escape))

    (define (widget-default-button-face-get widget)
      ;; GNU Emacs's `widget-default-button-face-get': "Use :button-face
      ;; or widget-button-face."
      ;;--------------------------------------------------------------
      (or (widget-get widget ':button-face)
          (let ((parent (widget-get widget ':parent)))
            (if parent
                (widget-apply parent ':button-face-get)
                widget-button-face))))

    (define (widget-default-mouse-face-get widget)
      ;; GNU Emacs's `widget-default-mouse-face-get': "Use :mouse-face
      ;; or widget-mouse-face."
      ;;--------------------------------------------------------------
      (or (widget-get widget ':mouse-face)
          (let ((parent (widget-get widget ':parent)))
            (if parent
                (widget-apply parent ':mouse-face-get)
                (widget-mouse-face)))))

    (define (widget-default-sample-face-get widget)
      ;; GNU Emacs's `widget-default-sample-face-get': "Use
      ;; :sample-face."
      ;;--------------------------------------------------------------
      (widget-get widget ':sample-face))

    (define (widget-default-delete widget)
      ;; GNU Emacs's `widget-default-delete': "Remove widget from the
      ;; buffer."
      ;;--------------------------------------------------------------
      (let ((from (widget-get widget ':from))
            (to (widget-get widget ':to))
            (inactive-overlay (widget-get widget ':inactive))
            (button-overlay (widget-get widget ':button-overlay))
            (sample-overlay (widget-get widget ':sample-overlay))
            (doc-overlay (widget-get widget ':doc-overlay)))
        (widget--allow-insertion
         (widget-apply widget ':value-delete)
         (widget-children-value-delete widget)
         (when inactive-overlay
           (delete-overlay inactive-overlay))
         (when button-overlay
           (delete-overlay button-overlay))
         (when sample-overlay
           (delete-overlay sample-overlay))
         (when doc-overlay
           (delete-overlay doc-overlay))
         (when (< (marker-position from) (marker-position to))
           ;; Kludge: this doesn't need to be true for empty formats.
           (delete-region from to))
         (set-marker from #f)
         (set-marker to #f)))
      (widget-clear-undo))

    (define (widget-default-value-set widget value)
      ;; GNU Emacs's `widget-default-value-set': "Recreate widget with
      ;; new value."
      ;;--------------------------------------------------------------
      (let* ((old-pos (point))
             (from (copy-marker (widget-get widget ':from)))
             (to (copy-marker (widget-get widget ':to)))
             (offset (if (and (<= (marker-position from) old-pos)
                              (<= old-pos (marker-position to)))
                         (if (>= old-pos (- (marker-position to) 1))
                             (- old-pos (marker-position to) 1)
                             (- old-pos (marker-position from)))
                         ;; Emacs's `if' without an else is nil; Scheme's
                         ;; is the unspecified value, which is true.
                         #f)))
        ;; ??? Bug: this ought to insert the new value before deleting
        ;; the old one, so that markers on either side of the value
        ;; automatically stay on the same side. -- rms.
        (save-excursion
          (goto-char (widget-get widget ':from))
          (widget-apply widget ':delete)
          (widget-put widget ':value value)
          (widget-apply widget ':create))
        (if offset
            (goto-char (if (< offset 0)
                           (+ (marker-position (widget-get widget ':to))
                              offset 1)
                           (min (+ (marker-position from) offset)
                                (- (marker-position (widget-get widget ':to))
                                   1)))))))

    (define (widget-default-value-inline widget)
      ;; GNU Emacs's `widget-default-value-inline': "Wrap value in a
      ;; list unless it is inline."
      ;;--------------------------------------------------------------
      (if (widget-get widget ':inline)
          (widget-value widget)
          (list (widget-value widget))))

    (define (widget-default-default-get widget)
      ;; GNU Emacs's `widget-default-default-get': "Get `:value'."
      ;;--------------------------------------------------------------
      (widget-get widget ':value))

    (define (widget-default-menu-tag-get widget)
      ;; GNU Emacs's `widget-default-menu-tag-get': "Use tag or value
      ;; for menus."
      ;;--------------------------------------------------------------
      (or (widget-get widget ':menu-tag)
          (widget-get widget ':tag)
          (widget-princ-to-string (widget-get widget ':value))))

    (define (widget-default-active widget)
      ;; GNU Emacs's `widget-default-active': "Return t if this widget
      ;; is active (user modifiable)."
      ;;--------------------------------------------------------------
      (or (widget-get widget ':always-active)
          (and (not (widget-get widget ':inactive))
               (let ((parent (widget-get widget ':parent)))
                 (or (not parent)
                     (widget-apply parent ':active))))
          #t))

    (define (widget-default-deactivate widget)
      ;; GNU Emacs's `widget-default-deactivate': "Make WIDGET inactive
      ;; for user modifications."
      ;;--------------------------------------------------------------
      (widget-specify-inactive widget
                               (widget-get widget ':from)
                               (widget-get widget ':to)))

    (define (widget-default-action widget . args)
      ;; GNU Emacs's `widget-default-action': "Notify the parent when a
      ;; widget changes."
      ;;--------------------------------------------------------------
      (let ((parent (widget-get widget ':parent))
            (event (if (pair? args) (car args) #f)))
        (when parent
          (widget-apply parent ':notify widget event))))

    (define (widget-default-notify widget child . args)
      ;; GNU Emacs's `widget-default-notify': "Pass notification to
      ;; parent."
      ;;--------------------------------------------------------------
      (widget-default-action widget (if (pair? args) (car args) #f)))

    (define (widget-default-prompt-value widget prompt value unbound)
      ;; GNU Emacs's `widget-default-prompt-value': "Read an arbitrary
      ;; value."
      ;;--------------------------------------------------------------
      (eval-minibuffer prompt))

    (define (widget-docstring widget)
      ;; GNU Emacs's `widget-docstring': "Return the documentation
      ;; string specified by WIDGET, or nil if none. ..."
      ;;--------------------------------------------------------------
      (let ((doc (or (widget-get widget ':doc)
                     (let ((doc-prop (widget-get widget
                                                ':documentation-property))
                           (value (widget-get widget ':value)))
                       (cond ((%widget-functionp doc-prop)
                              ((%widget-function doc-prop) value))
                             ((symbol? doc-prop)
                              (documentation-property value doc-prop #t)))))))
        ;; **Emacs's `when' answers nil when its test fails**; Scheme's
        ;; answers the unspecified value, which is true - and
        ;; `widget-add-documentation-string-button`'s `(when doc ...)`
        ;; then made a `documentation-string' out of it, whose
        ;; `string-match` raised "Wrong type argument: #<unspecified>".
        ;; Every `customize-changed`/`customize-rogue` buffer hit this at
        ;; its first function-valued option.
        (if (and (string? doc) (> (%length doc) 0))
            (begin
              ;; Remove any redundant `*' in the beginning.
              (when (char=? (string-ref doc 0) #\*)
                (set! doc (%substring doc 1)))
              ;; Remove trailing newlines.
              (let ((m (string-match "\n+\\'" doc)))
                (when m
                  (set! doc (%substring doc 0 (match-beginning 0)))))
              doc)
            #f)))

    ;;----------------------------------------------------------------
    ;; The `item' Widget
    ;;----------------------------------------------------------------

    (define-widget 'item 'default
      "Constant items for inclusion in other widgets."
      ':convert-widget 'widget-value-convert-widget
      ':value-create 'widget-item-value-create
      ':value-delete 'ignore
      ':value-get 'widget-value-value-get
      ':match 'widget-item-match
      ':match-inline 'widget-item-match-inline
      ':action 'widget-item-action
      ':format "%t\n")

    (define (widget-item-value-create widget)
      ;; GNU Emacs's `widget-item-value-create': "Insert the printed
      ;; representation of the value."
      ;;--------------------------------------------------------------
      (princ (widget-get widget ':value) (current-buffer)))

    (define (widget-item-match widget value)
      ;; GNU Emacs's `widget-item-match`: "Match if the value is the
      ;; same."
      ;;--------------------------------------------------------------
      (equal? (widget-get widget ':value) value))

    (define (widget-item-match-inline widget vals)
      ;; GNU Emacs's `widget-item-match-inline`: "Match if the value is
      ;; the same."
      ;;--------------------------------------------------------------
      (let ((value (widget-get widget ':value)))
        (and (or (pair? value) (null? value))
             (<= (length value) (length vals))
             (let ((head (seq-subseq vals 0 (length value))))
               (and (equal? head value)
                    (cons head (seq-subseq vals (length value))))))))

    (define (widget-item-action widget . args)
      ;; GNU Emacs's `widget-item-action`: "Just notify itself."
      ;;--------------------------------------------------------------
      (widget-apply widget ':notify widget
                    (if (pair? args) (car args) #f)))

    ;;----------------------------------------------------------------
    ;; The `push-button' Widget
    ;;----------------------------------------------------------------

    (define-custom widget-push-button-prefix "["
      "String used as prefix for buttons."
      :type 'string
      :group 'widget-button)

    (define-custom widget-push-button-suffix "]"
      "String used as suffix for buttons."
      :type 'string
      :group 'widget-button)

    (define-widget 'push-button 'item
      "A pushable button."
      ':button-prefix ""
      ':button-suffix ""
      ':value-create 'widget-push-button-value-create
      ':format "%[%v%]")

    (define (widget-push-button-value-create widget)
      ;; GNU Emacs's `widget-push-button-value-create': "Insert text
      ;; representing the `on' and `off' states."
      ;;--------------------------------------------------------------
      (let* ((tag (or (substitute-command-keys (widget-get widget ':tag))
                      (widget-get widget ':value)))
             (tag-glyph (widget-get widget ':tag-glyph))
             (text (concat (widget-push-button-prefix)
                           tag (widget-push-button-suffix))))
        (if tag-glyph
            (widget-image-insert widget text tag-glyph)
            (insert text))))

    ;;----------------------------------------------------------------
    ;; The `link' Widget
    ;;----------------------------------------------------------------

    (define-custom widget-link-prefix "["
      "String used as prefix for links."
      :type 'string
      :group 'widget-button)

    (define-custom widget-link-suffix "]"
      "String used as suffix for links."
      :type 'string
      :group 'widget-button)

    (define widget-link-keymap
      (let ((map (copy-keymap widget-keymap)))
        ;; Only bind mouse-2, since mouse-1 will be translated
        ;; accordingly to the customization of `mouse-1-click-follows-link`.
        (define-key map (vector 'down-mouse-1)
                    (lookup-key (widget-global-map) (vector 'down-mouse-1)))
        (define-key map (vector 'down-mouse-2) widget-button-click)
        (define-key map (vector 'mouse-2) widget-button-click)
        map))
    ;; ^ GNU Emacs's `widget-link-keymap`: "Keymap used inside a link
    ;; widget."

    (define-widget 'link 'item
      "An embedded link."
      ':button-prefix 'widget-link-prefix
      ':button-suffix 'widget-link-suffix
      ':follow-link 'mouse-face
      ':keymap widget-link-keymap
      ':help-echo "Follow the link."
      ':format "%[%t%]")

    (define-widget 'info-link 'link
      "A link to an info file."
      ':action 'widget-info-link-action)

    (define (widget-info-link-action widget . args)
      ;; GNU Emacs's `widget-info-link-action`: "Open the info node
      ;; specified by WIDGET."
      ;;
      ;; `info.el` is not ported; the link still renders, and following
      ;; it says why it cannot. Named in this library's header's
      ;; not-carried list.
      ;;--------------------------------------------------------------
      (error "Info is not ported"))

    (define-widget 'url-link 'link
      "A link to a web page."
      ':action 'widget-url-link-action)

    (define (widget-url-link-action widget . args)
      ;; GNU Emacs's `widget-url-link-action`: "Open the URL specified by
      ;; WIDGET."
      ;;--------------------------------------------------------------
      (browse-url (widget-value widget)))

    (define-widget 'function-link 'link
      "A link to an Emacs function."
      ':action 'widget-function-link-action)

    (define (widget-function-link-action widget . args)
      ;; GNU Emacs's `widget-function-link-action`: "Show the function
      ;; specified by WIDGET."
      ;;--------------------------------------------------------------
      (describe-function (widget-value widget)))

    (define-widget 'variable-link 'link
      "A link to an Emacs variable."
      ':action 'widget-variable-link-action)

    (define (widget-variable-link-action widget . args)
      ;; GNU Emacs's `widget-variable-link-action`: "Show the variable
      ;; specified by WIDGET."
      ;;--------------------------------------------------------------
      (describe-variable (widget-value widget)))

    (define-widget 'face-link 'link
      "A link to an Emacs face."
      ':action 'widget-face-link-action)

    (define (widget-face-link-action widget . args)
      ;; GNU Emacs's `widget-face-link-action`: "Show the variable
      ;; specified by WIDGET."
      ;;--------------------------------------------------------------
      (describe-face (widget-value widget)))

    (define-widget 'file-link 'link
      "A link to a file."
      ':action 'widget-file-link-action)

    (define (widget-file-link-action widget . args)
      ;; GNU Emacs's `widget-file-link-action`: "Find the file specified
      ;; by WIDGET."
      ;;--------------------------------------------------------------
      (find-file (widget-value widget)))

    (define-widget 'emacs-library-link 'link
      "A link to an Emacs Lisp library file."
      ':action 'widget-emacs-library-link-action)

    (define (widget-emacs-library-link-action widget . args)
      ;; GNU Emacs's `widget-emacs-library-link-action`: "Find the Emacs
      ;; library file specified by WIDGET."
      ;;--------------------------------------------------------------
      (find-file (locate-library (widget-value widget))))

    (define-widget 'emacs-commentary-link 'link
      "A link to Commentary in an Emacs Lisp library file."
      ':action 'widget-emacs-commentary-link-action)

    (define (widget-emacs-commentary-link-action widget . args)
      ;; GNU Emacs's `widget-emacs-commentary-link-action`: "Find the
      ;; Commentary section of the Emacs file specified by WIDGET."
      ;; `finder.el` is not ported.
      ;;--------------------------------------------------------------
      (error "finder-commentary is not ported"))

    ;;----------------------------------------------------------------
    ;; The `editable-field' Widget
    ;;----------------------------------------------------------------

    (define-widget 'editable-field 'default
      "An editable text field.
Note: In an `editable-field' widget, the `%v' escape must be preceded
by some other text in the `:format' string (if specified)."
      ':convert-widget 'widget-value-convert-widget
      ':keymap widget-field-keymap
      ':format "%v"
      ':help-echo "M-TAB: complete field; RET: enter value"
      ':value ""
      ':prompt-internal 'widget-field-prompt-internal
      ':prompt-history 'widget-field-history
      ':prompt-value 'widget-field-prompt-value
      ':action 'widget-field-action
      ':validate 'widget-field-validate
      ':valid-regexp ""
      ':error "Field's value doesn't match allowed forms"
      ':value-create 'widget-field-value-create
      ':value-set 'widget-field-value-set
      ':value-delete 'widget-field-value-delete
      ':value-get 'widget-field-value-get
      ':match 'widget-field-match)

    (define widget-field-history (make<history> '()))
    ;; ^ GNU Emacs's `(defvar widget-field-history nil)`: "History of
    ;; field minibuffer edits." A `<history>` record here, because a
    ;; prompt adds to it (`minibuffer.scm`'s record is what a
    ;; `read-from-minibuffer' takes); the widget's `:prompt-history' is
    ;; the symbol `widget-field-history`, resolved by
    ;; `widget-get-indirect`'s reader registry.
    (put 'widget-field-history 'widget-symbol-value
         (lambda () widget-field-history))

    (define (widget-field-prompt-internal widget prompt initial history)
      ;; GNU Emacs's `widget-field-prompt-internal': "Read string for
      ;; WIDGET prompting with PROMPT. INITIAL is the initial input and
      ;; HISTORY is a symbol containing the earlier input."
      ;;
      ;; Emacs's `read-string` does not exist under that name here -
      ;; `(scheme base)` exports Guile's `read-string` and wins the
      ;; import - so this is the C body it is: `read-from-minibuffer`
      ;; with PROMPT, INITIAL and HISTORY. A symbol HISTORY is resolved
      ;; through the widget reader registry.
      ;;--------------------------------------------------------------
      (let ((history (if (symbol? history) (%widget-symbol-value history) history)))
        (read-from-minibuffer prompt initial #f #f history)))

    (define (widget-field-prompt-value widget prompt value unbound)
      ;; GNU Emacs's `widget-field-prompt-value': "Prompt for a string."
      ;;--------------------------------------------------------------
      (widget-apply widget ':value-to-external
                    (widget-apply widget ':prompt-internal prompt
                                  (unless unbound
                                    (cons (widget-apply widget
                                                        ':value-to-internal value)
                                          0))
                                  (widget-get widget ':prompt-history))))

    (define *widget-edit-functions* (make-parameter '()))
    ;; ^ GNU Emacs's `(defvar widget-edit-functions nil)`, run with the
    ;; widget after an edit.

    (define (widget-field-action widget . args)
      ;; GNU Emacs's `widget-field-action`: "Move to next field."
      ;;--------------------------------------------------------------
      (widget-forward 1)
      (run-hook-with-args *widget-edit-functions* widget))

    (define (widget-field-validate widget)
      ;; GNU Emacs's `widget-field-validate`: "Valid if the content
      ;; matches `:valid-regexp'."
      ;;--------------------------------------------------------------
      ;; Emacs's `unless` answers nil when the value is valid; Scheme's
      ;; answers the unspecified value, which is true.
      (if (string-match (widget-get widget ':valid-regexp)
                        (widget-apply widget ':value-get))
          #f
          widget))

    (define (widget-field-value-set widget value)
      ;; GNU Emacs's `widget-field-value-set`: "Set an editable text
      ;; field WIDGET to VALUE."
      ;;--------------------------------------------------------------
      (let ((from (%widget-position (widget-field-start widget)))
            (to (%widget-position (widget-field-text-end widget)))
            (buffer (widget-field-buffer widget)))
        (when (and from to (buffer-live-p buffer))
          (with-current-buffer buffer
            (goto-char from)
            (delete-char (- to from))
            (insert value)))))

    (define (widget-field-value-create widget)
      ;; GNU Emacs's `widget-field-value-create`: "Create an editable
      ;; text field."
      ;;--------------------------------------------------------------
      (let ((size (widget-get widget ':size))
            (value (widget-get widget ':value))
            (from (point))
            ;; This is changed to a real overlay in `widget-setup'. We
            ;; need the end points to behave differently until
            ;; `widget-setup' is called.
            (overlay (cons (make-marker) (make-marker))))
        (widget-put widget ':field-overlay overlay)
        (when value
          (insert value))
        (and size
             (< (%length value) size)
             (insert-char #\space (- size (%length value))))
        (unless (memq widget (widget-field-list))
          (set!widget-field-new (cons widget (widget-field-new))))
        (set-marker (cdr overlay) (point))
        (set-marker-insertion-type (cdr overlay) #f)
        (when (not size)
          (insert "\n"))
        (set-marker (car overlay) from)
        (set-marker-insertion-type (car overlay) #t)))

    (define (widget-field-value-delete widget)
      ;; GNU Emacs's `widget-field-value-delete`: "Remove the field
      ;; WIDGET from the list of active editing fields. Delete its
      ;; overlays as well."
      ;;--------------------------------------------------------------
      (set!widget-field-list (delq widget (widget-field-list)))
      (set!widget-field-new (delq widget (widget-field-new)))
      ;; These are nil if the :format string doesn't contain `%v'.
      (let ((overlay (widget-get widget ':field-overlay)))
        (when (overlayp overlay)
          (delete-overlay overlay)))
      (let ((overlay (widget-get widget ':field-end-overlay)))
        (when (overlayp overlay)
          (delete-overlay overlay))))

    (define (widget-field-value-get widget . args)
      ;; GNU Emacs's `widget-field-value-get`: "Return current text in
      ;; editing field. Normally, trailing spaces within the editing
      ;; field are truncated. But if NO-TRUNCATE is non-nil, include
      ;; them."
      ;;--------------------------------------------------------------
      (let* ((no-truncate (if (pair? args) (car args) #f))
             (from (%widget-position (widget-field-start widget)))
             (to (%widget-position (if no-truncate
                                       (widget-field-end widget)
                                       (widget-field-text-end widget))))
             (buffer (widget-field-buffer widget))
             (secret (widget-get widget ':secret))
             (old (current-buffer)))
        (if (and from to)
            (begin
              (set-buffer buffer)
              (let ((result (buffer-substring-no-properties from to)))
                (when secret
                  (let loop ((index 0))
                    (when (< (+ from index) to)
                      (aset result index
                            (get-char-property (+ from index) 'secret))
                      (loop (+ index 1)))))
                (set-buffer old)
                result))
            (widget-get widget ':value))))

    (define (widget-field-match widget value)
      ;; GNU Emacs's `widget-field-match`: "Match any string."
      ;;--------------------------------------------------------------
      (string? value))

    ;;----------------------------------------------------------------
    ;; The `text' Widget
    ;;----------------------------------------------------------------

    (define-widget 'text 'editable-field
      "A multiline text area."
      ':format "%{%t%}: %v"
      ':keymap widget-text-keymap)

    ;;----------------------------------------------------------------
    ;; The `menu-choice' Widget
    ;;----------------------------------------------------------------

    (define-widget 'menu-choice 'default
      "A menu of options."
      ':convert-widget 'widget-types-convert-widget
      ':copy 'widget-types-copy
      ':format "%[%t%]: %v"
      ':case-fold #t
      ':tag "choice"
      ':void '(item :format "invalid (%t)\n")
      ':value-create 'widget-choice-value-create
      ':value-get 'widget-child-value-get
      ':value-inline 'widget-child-value-inline
      ':default-get 'widget-choice-default-get
      ':mouse-down-action 'widget-choice-mouse-down-action
      ':action 'widget-choice-action
      ':error "Make a choice"
      ':validate 'widget-choice-validate
      ':match 'widget-choice-match
      ':match-inline 'widget-choice-match-inline)

    (define (widget-choice-value-create widget)
      ;; GNU Emacs's `widget-choice-value-create`: "Insert the first
      ;; choice that matches the value."
      ;;--------------------------------------------------------------
      (let ((value (widget-get widget ':value))
            (explicit (widget-get widget ':explicit-choice)))
        (if explicit
            (begin
              ;; If the user specified the choice for this value,
              ;; respect that choice.
              (widget-put widget ':children
                          (list (widget-create-child-value widget explicit value)))
              (widget-put widget ':choice explicit)
              (widget-put widget ':explicit-choice #f))
            (let ((inline-p (widget-inline-p widget #t)))
              (let loop ((rest (widget-get widget ':args))
                         (current #f))
                (if (not (pair? rest))
                    (when current
                      (let ((void (widget-get widget ':void)))
                        (widget-put widget ':children
                                    (list (widget-create-child-and-convert
                                           widget void ':value value)))
                        (widget-put widget ':choice void)))
                    (let* ((this (car rest))
                           (inline (widget-get this ':inline))
                           (val (if (and inline-p (not inline))
                                    (if (pair? value) (car value) value)
                                    value))
                           (fun (if (and inline-p inline)
                                    ':match-inline
                                    ':match)))
                      (if (widget-apply this fun val)
                          (begin
                            (widget-put widget ':children
                                        (list (widget-create-child-value
                                               widget this val)))
                            (widget-put widget ':choice this))
                          (loop (cdr rest) this)))))))))

    (define (widget-choice-default-get widget)
      ;; GNU Emacs's `widget-choice-default-get`: "Get default for the
      ;; first choice."
      ;;--------------------------------------------------------------
      (widget-default-get (car (widget-get widget ':args))))

    (define-custom widget-choice-toggle #f
      "If non-nil, a binary choice will just toggle between the values.
Otherwise, the user will explicitly have to choose between the values
when he invoked the menu."
      :type 'boolean
      :group 'widgets)

    (define (widget-choice-mouse-down-action widget . args)
      ;; GNU Emacs's `widget-choice-mouse-down-action`: "Return non-nil
      ;; if we need a menu."
      ;;--------------------------------------------------------------
      (let ((args (widget-get widget ':args))
            (old (widget-get widget ':choice)))
        (cond ((not (display-popup-menus-p))
               ;; No place to pop up a menu.
               #f)
              ((< (length args) 2)
               ;; Empty or singleton list, just return the value.
               #f)
              ((> (length args) (widget-menu-max-size))
               ;; Too long, prompt.
               #f)
              ((> (length args) 2)
               ;; Reasonable sized list, use menu.
               #t)
              ((and (widget-choice-toggle) (memq old args))
               ;; We toggle.
               #f)
              (else
               ;; Ask which of the two.
               #t))))

    (define (widget-choice-action widget . args)
      ;; GNU Emacs's `widget-choice-action`: "Make a choice."
      ;;--------------------------------------------------------------
      (let* ((event (if (pair? args) (car args) #f))
             (args (widget-get widget ':args))
             (old (widget-get widget ':choice))
             (tag (widget-apply widget ':menu-tag-get))
             (this-explicit #f)
             (current #f))
        ;; Remember old value.
        (if (and old (not (widget-apply widget ':validate)))
            (let* ((external (widget-value widget))
                   (internal (widget-apply old ':value-to-internal external)))
              (widget-put old ':value internal)))
        ;; Find new choice.
        (set! current
              (cond ((= (length args) 0) #f)
                    ((= (length args) 1) (nth 0 args))
                    ((and (widget-choice-toggle)
                          (= (length args) 2)
                          (memq old args))
                     (nth (if (eq? old (nth 0 args)) 1 0) args))
                    (else
                     (let ((choices '()))
                       (for-each
                        (lambda (c)
                          (set! choices
                                (cons (cons (widget-apply c ':menu-tag-get) c)
                                      choices)))
                        args)
                       (set! this-explicit #t)
                       (widget-choose tag (reverse choices) event)))))
        (when current
          ;; If this was an explicit user choice, record the choice, so
          ;; that widget-choice-value-create will respect it.
          (when this-explicit
            (widget-put widget ':explicit-choice current))
          (widget-value-set widget (widget-default-get current))
          (widget-setup)
          (widget-apply widget ':notify widget event)))
      (run-hook-with-args *widget-edit-functions* widget))

    (define (widget-choice-validate widget)
      ;; GNU Emacs's `widget-choice-validate`: "Valid if we have made a
      ;; valid choice."
      ;;--------------------------------------------------------------
      (if (eq? (widget-get widget ':void) (widget-get widget ':choice))
          widget
          (widget-apply (car-safe (widget-get widget ':children)) ':validate)))

    (define (widget-choice-match widget value)
      ;; GNU Emacs's `widget-choice-match`: "Matches if one of the
      ;; choices matches."
      ;;--------------------------------------------------------------
      (let ((args (widget-get widget ':args))
            (found #f))
        (let loop ((rest args))
          (when (and (pair? rest) (not found))
            (set! found (widget-apply (car rest) ':match value))
            (unless found (loop (cdr rest)))))
        found))

    (define (widget-choice-match-inline widget vals)
      ;; GNU Emacs's `widget-choice-match-inline`: "Matches if one of the
      ;; choices matches."
      ;;--------------------------------------------------------------
      (let ((args (widget-get widget ':args))
            (found #f))
        (let loop ((rest args))
          (when (and (pair? rest) (not found))
            (set! found (widget-match-inline (car rest) vals))
            (unless found (loop (cdr rest)))))
        found))

    ;;----------------------------------------------------------------
    ;; The `toggle' Widget
    ;;----------------------------------------------------------------

    (define-widget 'toggle 'item
      "Toggle between two states."
      ':format "%[%v%]\n"
      ':value-create 'widget-toggle-value-create
      ':action 'widget-toggle-action
      ':match (lambda (widget value) #t)
      ':on "on"
      ':off "off")

    (define (widget-toggle-value-create widget)
      ;; GNU Emacs's `widget-toggle-value-create`: "Insert text
      ;; representing the `on' and `off' states."
      ;;--------------------------------------------------------------
      (let* ((val (widget-value widget))
             (text (substitute-command-keys
                    (widget-get widget (if val ':on ':off))))
             (img (widget-image-find
                   (widget-get widget (if val ':on-glyph ':off-glyph)))))
        (and img (null? (image-property img ':ascent))
             ;; Unlike (setf (image-property img :ascent) 'center), a
             ;; simple `append' will not modify img as a side effect, and
             ;; is safe to use here because the :ascent property is
             ;; guaranteed to be absent.
             (set! img (append img (list ':ascent 'center))))
        (widget-image-insert widget (or text "") img)))

    (define (widget-toggle-action widget . args)
      ;; GNU Emacs's `widget-toggle-action`: "Toggle value."
      ;;--------------------------------------------------------------
      (let ((event (if (pair? args) (car args) #f)))
        (widget-value-set widget (not (widget-value widget)))
        (widget-apply widget ':notify widget event)
        (run-hook-with-args *widget-edit-functions* widget)))

    ;;----------------------------------------------------------------
    ;; The `checkbox' Widget
    ;;----------------------------------------------------------------

    (define-widget 'checkbox 'toggle
      "A checkbox toggle."
      ':button-suffix ""
      ':button-prefix ""
      ':format "%[%v%]"
      ':on "[X]"
      ':on-glyph "checked"
      ':off "[ ]"
      ':off-glyph "unchecked"
      ':help-echo "Toggle this item."
      ':action 'widget-checkbox-action)

    (define (widget-checkbox-action widget . args)
      ;; GNU Emacs's `widget-checkbox-action`: "Toggle checkbox, notify
      ;; parent, and set active state of sibling."
      ;;--------------------------------------------------------------
      (let ((event (if (pair? args) (car args) #f)))
        (widget-toggle-action widget event)
        (let* ((sibling (widget-get-sibling widget))
               (from (widget-get sibling ':from))
               (to (widget-get sibling ':to)))
          (when sibling
            (if (widget-value widget)
                (begin
                  (widget-apply sibling ':activate)
                  (widget-specify-selected sibling))
                (begin
                  (widget-specify-unselected sibling from to)))
            (widget-clear-undo)))))

    ;;----------------------------------------------------------------
    ;; The `checklist' Widget
    ;;----------------------------------------------------------------

    (define-widget 'checklist 'default
      "A multiple choice widget."
      ':convert-widget 'widget-types-convert-widget
      ':copy 'widget-types-copy
      ':format "%v"
      ':offset 4
      ':entry-format "%b %v"
      ':greedy #f
      ':value-create 'widget-checklist-value-create
      ':value-get 'widget-checklist-value-get
      ':validate 'widget-checklist-validate
      ':match 'widget-checklist-match
      ':match-inline 'widget-checklist-match-inline)

    (define (widget-checklist-value-create widget)
      ;; GNU Emacs's `widget-checklist-value-create`: "Insert all
      ;; values."
      ;;--------------------------------------------------------------
      (let ((alist (widget-checklist-match-find widget))
            (args (widget-get widget ':args)))
        (for-each
         (lambda (item)
           (widget-checklist-add-item widget item (assq item alist)))
         args)
        (widget-put widget ':children (nreverse (or (widget-get widget ':children) '())))))

    (define (widget-checklist-add-item widget type chosen)
      ;; GNU Emacs's `widget-checklist-add-item`: "Create checklist item
      ;; in WIDGET of type TYPE. If the item is checked, CHOSEN is a cons
      ;; whose cdr is the value."
      ;;--------------------------------------------------------------
      (and (widget--should-indent-p)
           (widget-get widget ':indent)
           (insert-char #\space (widget-get widget ':indent)))
      (widget-specify-insert
       (let* ((children (widget-get widget ':children))
              (buttons (or (widget-get widget ':buttons) '()))
              (button-args (or (widget-get type ':sibling-args)
                               (widget-get widget ':button-args)))
              (str (widget-get widget ':entry-format))
              (child #f)
              (button #f))
         (let loop ((onext 0) (next 0) (child child) (button button))
           (let ((m (string-match "%\\([bv%]\\)" str next)))
             (if (not m)
                 (begin
                   (when (> (%length str) next)
                     (insert (%substring str next)))
                   ;; Update properties.
                   (when (and button child)
                     (widget-put child ':button button))
                   (when button
                     (widget-put widget ':buttons (cons button (or buttons '()))))
                   (when child
                     (widget-put widget ':children (cons child (or children '())))))
                 (let* ((next (match-end 1))
                        (escape (string-ref (match-string 1 str) 0)))
                   (when (/= (- next onext) 2)
                     (insert (%substring str onext (- next 2))))
                   (cond
                    ((char=? escape #\%)
                     (insert "%"))
                    ((char=? escape #\b)
                     (set! button
                           (apply widget-create-child-and-convert
                                  widget 'checkbox
                                  ':value (not (%widget-nil? chosen))
                                  (or button-args '()))))
                    ((char=? escape #\v)
                     (set! child
                           (cond ((not chosen)
                                  (let* ((child (widget-create-child widget type))
                                         (from (widget-get child ':from))
                                         (to (widget-get child ':to)))
                                    (widget-specify-unselected child from to)
                                    child))
                                 ((widget-inline-p type #t)
                                  (widget-create-child-value
                                   widget type (cdr chosen)))
                                 (else
                                  (widget-specify-selected child)
                                  (widget-create-child-value
                                   widget type (car (cdr chosen)))))))
                    (else
                     (error "Unknown escape `~a'" escape)))
                   (loop next next child button))))))))

    (define (widget-checklist-match widget vals)
      ;; GNU Emacs's `widget-checklist-match`: "All values must match a
      ;; type in the checklist."
      ;;--------------------------------------------------------------
      (and (or (pair? vals) (null? vals))
           (null? (cdr (widget-checklist-match-inline widget vals)))))

    (define (widget-checklist-match-inline widget vals)
      ;; GNU Emacs's `widget-checklist-match-inline`: "Find the values
      ;; which match a type in the checklist."
      ;;--------------------------------------------------------------
      (let ((greedy (widget-get widget ':greedy))
            (args (copy-sequence (widget-get widget ':args)))
            (found '())
            (rest '()))
        (let loop ((vals vals) (args args))
          (when (pair? vals)
            (let ((answer (widget-checklist-match-up args vals)))
              (cond (answer
                     (let ((vals2 (widget-match-inline answer vals)))
                       (set! found (append found (car vals2)))
                       (loop (cdr vals2) (delq answer args))))
                    (greedy
                     (set! rest (append rest (list (car vals))))
                     (loop (cdr vals) args))
                    (else
                     (set! rest (append rest vals)))))))
        (cons found rest)))

    (define (widget-checklist-match-find widget . args)
      ;; GNU Emacs's `widget-checklist-match-find`: "Find the vals which
      ;; match a type in the checklist. Return an alist of (TYPE
      ;; MATCH)."
      ;;--------------------------------------------------------------
      (let ((vals (if (pair? args) (car args) #f)))
        (unless vals (set! vals (widget-get widget ':value)))
        (let ((greedy (widget-get widget ':greedy))
              (items (copy-sequence (widget-get widget ':args)))
              (found '()))
          (let loop ((vals vals) (items items))
            (when (pair? vals)
              (let ((answer (widget-checklist-match-up items vals)))
                (cond (answer
                       (let ((match (widget-match-inline answer vals)))
                         (set! found (cons (cons answer (car match)) found))
                         (loop (cdr match) (delq answer items))))
                      (greedy
                       (loop (cdr vals) items))
                      (else
                       #f)))))
          found)))

    (define (widget-checklist-match-up args vals)
      ;; GNU Emacs's `widget-checklist-match-up`: "Return the first type
      ;; from ARGS that matches VALS."
      ;;--------------------------------------------------------------
      (let ((found #f)
            (current #f))
        (let loop ((rest args))
          (when (and (pair? rest) (not found))
            (set! current (car rest))
            (set! found (widget-match-inline current vals))
            (unless found (loop (cdr rest)))))
        (if found current #f)))

    (define (widget-checklist-value-get widget)
      ;; GNU Emacs's `widget-checklist-value-get`: "The values of all
      ;; selected items."
      ;;--------------------------------------------------------------
      (let ((result '()))
        (for-each
         (lambda (child)
           (if (widget-value (widget-get child ':button))
               (set! result (append result
                                    (widget-apply child ':value-inline)))))
         (or (widget-get widget ':children) '()))
        result))

    (define (widget-checklist-validate widget)
      ;; GNU Emacs's `widget-checklist-validate`: "Ticked children must
      ;; be valid."
      ;;--------------------------------------------------------------
      (let ((found #f))
        (let loop ((children (widget-get widget ':children)))
          (when (and (pair? children) (not found))
            (let ((child (car children)))
              (set! found (and (widget-value (widget-get child ':button))
                               (widget-apply child ':validate))))
            (unless found (loop (cdr children)))))
        found))

    ;;----------------------------------------------------------------
    ;; The `option' Widget
    ;;----------------------------------------------------------------

    (define-widget 'option 'checklist
      "An widget with an optional item."
      ':inline #t)

    ;;----------------------------------------------------------------
    ;; The `choice-item' Widget
    ;;----------------------------------------------------------------

    (define-widget 'choice-item 'item
      "Button items that delegate action events to their parents."
      ':action 'widget-parent-action
      ':format "%[%t%] \n")

    ;;----------------------------------------------------------------
    ;; The `radio-button' Widget
    ;;----------------------------------------------------------------

    (define-widget 'radio-button 'toggle
      "A radio button for use in the `radio' widget."
      ':notify 'widget-radio-button-notify
      ':format "%[%v%]"
      ':button-suffix ""
      ':button-prefix ""
      ':on "(*)"
      ':on-glyph "radio-checked"
      ':off "( )"
      ':off-glyph "radio")

    (define (widget-radio-button-notify widget child . args)
      ;; GNU Emacs's `widget-radio-button-notify`: "Tell daddy."
      ;;--------------------------------------------------------------
      (widget-apply (widget-get widget ':parent) ':action widget
                    (if (pair? args) (car args) #f)))

    ;;----------------------------------------------------------------
    ;; The `radio-button-choice' Widget
    ;;----------------------------------------------------------------

    (define-widget 'radio-button-choice 'default
      "Select one of multiple options."
      ':convert-widget 'widget-types-convert-widget
      ':copy 'widget-types-copy
      ':offset 4
      ':format "%v"
      ':entry-format "%b %v"
      ':value-create 'widget-radio-value-create
      ':value-get 'widget-radio-value-get
      ':value-inline 'widget-radio-value-inline
      ':value-set 'widget-radio-value-set
      ':error "You must push one of the buttons"
      ':validate 'widget-radio-validate
      ':match 'widget-choice-match
      ':match-inline 'widget-choice-match-inline
      ':action 'widget-radio-action)

    (define (widget-radio-value-create widget)
      ;; GNU Emacs's `widget-radio-value-create`: "Insert all values."
      ;;--------------------------------------------------------------
      (for-each
       (lambda (arg) (widget-radio-add-item widget arg))
       (widget-get widget ':args)))

    (define (widget-radio-add-item widget type)
      ;; GNU Emacs's `widget-radio-add-item`: "Add to radio widget
      ;; WIDGET a new radio button item of type TYPE."
      ;;--------------------------------------------------------------
      (and (widget--should-indent-p)
           (widget-get widget ':indent)
           (insert-char #\space (widget-get widget ':indent)))
      (widget-specify-insert
       (let* ((value (widget-get widget ':value))
              (children (widget-get widget ':children))
              (buttons (or (widget-get widget ':buttons) '()))
              (button-args (or (widget-get type ':sibling-args)
                               (widget-get widget ':button-args)))
              (str (widget-get widget ':entry-format))
              (chosen (and (%widget-nil? (widget-get widget ':choice))
                           (widget-apply type ':match value)))
              (child #f)
              (button #f))
         (let loop ((onext 0) (next 0) (child child) (button button))
           (let ((m (string-match "%\\([bv%]\\)" str next)))
             (if (not m)
                 (begin
                   (when (> (%length str) next)
                     (insert (%substring str next)))
                   ;; Update properties.
                   (when chosen
                     (widget-put widget ':choice type))
                   (when button
                     (widget-put child ':button button)
                     (widget-put widget ':buttons
                                 (nconc (or buttons '()) (list button))))
                   (when child
                     (widget-put widget ':children
                                 (nconc (or children '()) (list child))))
                   child)
                 (let* ((next (match-end 1))
                        (escape (string-ref (match-string 1 str) 0)))
                   (when (/= (- next onext) 2)
                     (insert (%substring str onext (- next 2))))
                   (cond
                    ((char=? escape #\%)
                     (insert "%"))
                    ((char=? escape #\b)
                     (set! button
                           (apply widget-create-child-and-convert
                                  widget 'radio-button
                                  ':value (not (%widget-nil? chosen))
                                  (or button-args '()))))
                    ((char=? escape #\v)
                     (set! child (if chosen
                                     (widget-create-child-value widget type value)
                                     (widget-create-child widget type)))
                     (if chosen
                         (widget-specify-selected child)
                         (let ((from (widget-get child ':from))
                               (to (widget-get child ':to)))
                           (widget-specify-unselected child from to))))
                    (else
                     (error "Unknown escape `~a'" escape)))
                   (loop next next child button))))))))

    (define (widget-radio-value-get widget)
      ;; GNU Emacs's `widget-radio-value-get`: "Get value of the child
      ;; widget."
      ;;--------------------------------------------------------------
      (let ((chosen (widget-radio-chosen widget)))
        (and chosen (widget-value chosen))))

    (define (widget-radio-chosen widget)
      ;; GNU Emacs's `widget-radio-chosen`: "Return the widget
      ;; representing the chosen radio button."
      ;;--------------------------------------------------------------
      (let ((found #f))
        (let loop ((children (widget-get widget ':children)))
          (when (pair? children)
            (let ((current (car children)))
              (when (widget-apply (widget-get current ':button) ':value-get)
                (set! found current))
              (unless found (loop (cdr children))))))
        found))

    (define (widget-radio-value-inline widget)
      ;; GNU Emacs's `widget-radio-value-inline`: "Get value of the child
      ;; widget."
      ;;--------------------------------------------------------------
      (let ((found #f))
        (let loop ((children (widget-get widget ':children)))
          (when (pair? children)
            (let ((current (car children)))
              (when (widget-apply (widget-get current ':button) ':value-get)
                (set! found (widget-apply current ':value-inline)))
              (unless found (loop (cdr children))))))
        found))

    (define (widget-radio-value-set widget value)
      ;; GNU Emacs's `widget-radio-value-set`: "We can't just delete and
      ;; recreate a radio widget, since children can be added after the
      ;; original creation and won't be recreated by `:create'."
      ;;--------------------------------------------------------------
      (let ((found #f))
        (for-each
         (lambda (current)
           (let* ((button (widget-get current ':button))
                  (match (and (not found)
                              (widget-apply current ':match value)))
                  (from (widget-get current ':from))
                  (to (widget-get current ':to)))
             (widget-value-set button match)
             (if match
                 (begin
                   (widget-value-set current value)
                   (widget-apply current ':activate)
                   (widget-specify-selected current))
                 (widget-specify-unselected current from to))
             (set! found (or found match))))
         (or (widget-get widget ':children) '()))))

    (define (widget-radio-validate widget)
      ;; GNU Emacs's `widget-radio-validate`: "Valid if we have made a
      ;; valid choice."
      ;;--------------------------------------------------------------
      (let ((current #f)
            (found #f))
        (let loop ((children (widget-get widget ':children)))
          (when (and (pair? children) (not found))
            (set! current (car children))
            (set! found (widget-apply (widget-get current ':button)
                                      ':value-get))
            (unless found (loop (cdr children)))))
        (if found
            (widget-apply current ':validate)
            widget)))

    (define (widget-radio-action widget child event)
      ;; GNU Emacs's `widget-radio-action`: "Check if a radio button was
      ;; pressed."
      ;;--------------------------------------------------------------
      (let ((buttons (or (widget-get widget ':buttons) '())))
        (when (memq child buttons)
          (for-each
           (lambda (current)
             (let* ((button (widget-get current ':button))
                    (from (widget-get current ':from))
                    (to (widget-get current ':to)))
               (cond ((eq? child button)
                      (widget-value-set button #t)
                      (widget-apply current ':activate)
                      (widget-specify-selected current))
                     ((widget-value button)
                      (widget-value-set button #f)
                      (widget-specify-unselected current from to)))))
           (or (widget-get widget ':children) '()))))
      ;; Pass notification to parent.
      (widget-apply widget ':notify child event))

    ;;----------------------------------------------------------------
    ;; The `insert-button' Widget
    ;;----------------------------------------------------------------

    (define-widget 'insert-button 'push-button
      "An insert button for the `editable-list' widget."
      ':tag "INS"
      ':help-echo (lambda (widget)
                    (if (widget-get (widget-get widget ':parent)
                                    ':last-deleted)
                        "Insert back the last deleted item from this list, at this position."
                        "Insert a new item into the list at this position."))
      ':action 'widget-insert-button-action)

    (define (widget-insert-button-action widget . args)
      ;; GNU Emacs's `widget-insert-button-action`: "Ask the parent to
      ;; insert a new item."
      ;;--------------------------------------------------------------
      (widget-apply (widget-get widget ':parent)
                    ':insert-before (widget-get widget ':widget)))

    ;;----------------------------------------------------------------
    ;; The `delete-button' Widget
    ;;----------------------------------------------------------------

    (define-widget 'delete-button 'push-button
      "A delete button for the `editable-list' widget."
      ':tag "DEL"
      ':help-echo "Delete this item from the list, saving it for later reinsertion."
      ':action 'widget-delete-button-action)

    (define (widget-delete-button-action widget . args)
      ;; GNU Emacs's `widget-delete-button-action`: "Ask the parent to
      ;; insert a new item."
      ;;--------------------------------------------------------------
      (widget-apply (widget-get widget ':parent)
                    ':delete-at (widget-get widget ':widget)))

    ;;----------------------------------------------------------------
    ;; The `editable-list' Widget
    ;;----------------------------------------------------------------

    (define-widget 'editable-list 'default
      "A variable list of widgets of the same type."
      ':convert-widget 'widget-types-convert-widget
      ':copy 'widget-types-copy
      ':offset 12
      ':format "%v%i\n"
      ':format-handler 'widget-editable-list-format-handler
      ':entry-format "%i %d %v"
      ':value-create 'widget-editable-list-value-create
      ':value-get 'widget-editable-list-value-get
      ':validate 'widget-children-validate
      ':match 'widget-editable-list-match
      ':match-inline 'widget-editable-list-match-inline
      ':insert-before 'widget-editable-list-insert-before
      ':delete-at 'widget-editable-list-delete-at)

    (define (widget-editable-list-format-handler widget escape)
      ;; GNU Emacs's `widget-editable-list-format-handler`: "We
      ;; recognize the insert button."
      ;;--------------------------------------------------------------
      (cond ((char=? escape #\i)
             (and (widget--should-indent-p)
                  (widget-get widget ':indent)
                  (insert-char #\space (widget-get widget ':indent)))
             (apply widget-create-child-and-convert
                    widget 'insert-button
                    (or (widget-get widget ':append-button-args) '())))
            (else
             (widget-default-format-handler widget escape))))

    (define (widget-editable-list-value-create widget)
      ;; GNU Emacs's `widget-editable-list-value-create`: "Insert all
      ;; values."
      ;;--------------------------------------------------------------
      (let* ((value (widget-get widget ':value))
             (type (nth 0 (widget-get widget ':args)))
             (children '()))
        (widget-put widget ':value-pos (point-marker))
        (set-marker-insertion-type (widget-get widget ':value-pos) #t)
        ;; **`(while value ...)` in the C, and `'()` is true here**: a
        ;; finished list looped once more and made an empty entry - the
        ;; blank group at the end of `customize-dirlocals`'s value, which
        ;; Emacs's `(widget-value custom-dirlocals-widget)` does not
        ;; have. Measured on Emacs 31.1 with a one-entry dir-locals file:
        ;; `((fundamental-mode (fill-column . 40)))`, no empty tail.
        (let loop ((value value))
          (when (and value (not (null? value)))
            (let ((answer (widget-match-inline type value)))
              (if answer
                  (begin
                    (set! children
                          (cons (widget-editable-list-entry-create
                                 widget
                                 (car (if (widget-inline-p type #t)
                                          answer
                                          (car answer)))
                                 #t)
                                children))
                    (loop (cdr answer)))
                  (set! value #f)))))
        (widget-put widget ':children (nreverse children))))

    (define (widget-editable-list-value-get widget)
      ;; GNU Emacs's `widget-editable-list-value-get`: "Get value of the
      ;; child widget."
      ;;--------------------------------------------------------------
      (apply append (mapcar (lambda (child)
                              (widget-apply child ':value-inline))
                            (or (widget-get widget ':children) '()))))

    (define (widget-editable-list-match widget value)
      ;; GNU Emacs's `widget-editable-list-match`: "Value must be a list
      ;; and all the members must match the type."
      ;;
      ;; **Emacs's `(listp value)' and `(null ...)' accept nil; this tree
      ;; has two nils** and `value' can be either - `single-or-list'
      ;; fills its unused slots with `#f' - so both tests are
      ;; `%widget-nil?'. Without this a `repeat' value never matched and
      ;; `customize-option 'completion-styles` fell back to a Lisp
      ;; expression showing EDITED.
      ;;--------------------------------------------------------------
      (and (or (pair? value) (%widget-nil? value))
           (%widget-nil? (cdr (widget-editable-list-match-inline
                               widget value)))))

    (define (widget-editable-list-match-inline widget value)
      ;; GNU Emacs's `widget-editable-list-match-inline`.
      ;;--------------------------------------------------------------
      (let ((type (nth 0 (widget-get widget ':args)))
            (ok #t)
            (found '()))
        (let loop ((value value) (ok ok) (found found))
          ;; Emacs's `(while (and value ok))' - nil, in either of this
          ;; tree's spellings, ends the walk.
          (if (and (not (%widget-nil? value)) ok)
              (let ((answer (widget-match-inline type value)))
                (if answer
                    (loop (cdr answer) ok (append found (car answer)))
                    (loop #f #f found)))
              (cons found value)))))

    (define (widget-editable-list-insert-before widget before)
      ;; GNU Emacs's `widget-editable-list-insert-before`: "Insert a new
      ;; widget as a child of WIDGET. ..."
      ;;--------------------------------------------------------------
      (save-excursion
        (let ((children (or (widget-get widget ':children) '()))
              (last-deleted #f))
          (let ((lst (widget-get widget ':last-deleted)))
            (when lst
              (set! last-deleted (car lst))
              (widget-put widget ':last-deleted (cdr lst))))
          (widget--allow-insertion
           (cond (before
                  (goto-char (widget-get before ':entry-from)))
                 (else
                  (goto-char (widget-get widget ':value-pos))))
           (let ((child (widget-editable-list-entry-create
                         widget (and last-deleted
                                     (widget-apply last-deleted
                                                   ':value-to-external
                                                   (widget-get last-deleted
                                                               ':value)))
                         last-deleted)))
             (when (< (%widget-position (widget-get child ':entry-from))
                      (%widget-position (widget-get widget ':from)))
               (set-marker (widget-get widget ':from)
                           (widget-get child ':entry-from)))
             (if (eq? (car-safe children) before)
                 (widget-put widget ':children (cons child children))
                 (let loop ((children children))
                   (unless (eq? (car-safe (cdr-safe children)) before)
                     (loop (cdr-safe children)))
                   (set-cdr! children (cons child (cdr children)))))))))
      (widget-setup)
      (widget-apply widget ':notify widget))

    (define (widget-editable-list-delete-at widget child)
      ;; GNU Emacs's `widget-editable-list-delete-at`: "Delete the widget
      ;; CHILD from the known children of widget WIDGET. Save CHILD into
      ;; the :last-deleted list, so it can be inserted later."
      ;;--------------------------------------------------------------
      ;; Save the current value of CHILD, to use if the user later
      ;; inserts the widget.
      (widget-put child ':value (widget-apply child ':value-get))
      (let ((lst (widget-get widget ':last-deleted)))
        (set! lst (cons child (or lst '())))
        (widget-put widget ':last-deleted lst))
      ;; Delete child from list of children.
      (save-excursion
        (widget--allow-insertion
         (for-each
          (lambda (button)
            (when (eq? (widget-get button ':widget) child)
              (widget-put widget
                          ':buttons (delq button (or (widget-get widget ':buttons) '())))
              (widget-delete button)))
          (copy-sequence (or (widget-get widget ':buttons) '()))))
        (let ((entry-from (widget-get child ':entry-from))
              (entry-to (widget-get child ':entry-to)))
          (widget--allow-insertion
           (widget-delete child)
           (delete-region entry-from entry-to)
           (set-marker entry-from #f)
           (set-marker entry-to #f)))
        (widget-put widget ':children (delq child (or (widget-get widget ':children) '()))))
      (widget-setup)
      (widget-apply widget ':notify widget))

    (define (widget-editable-list-entry-create widget value conv)
      ;; GNU Emacs's `widget-editable-list-entry-create`: "Create a new
      ;; entry to the list."
      ;;--------------------------------------------------------------
      (let ((type (nth 0 (widget-get widget ':args)))
            (str (widget-get widget ':entry-format)))
        (let ((child #f) (delete #f) (insert-button #f))
          (widget-specify-insert
           (and (widget--should-indent-p)
                (widget-get widget ':indent)
                (insert-char #\space (widget-get widget ':indent)))
           ;; Parse % escapes in format.
           (let loop ((onext 0) (next 0) (child child) (delete delete)
                      (insert-button insert-button))
             (let ((m (string-match "%\\(.\\)" str next)))
               (if (not m)
                   (begin
                     (when (> (%length str) next)
                       (insert (%substring str next)))
                     (let ((buttons (or (widget-get widget ':buttons) '())))
                       (if insert-button (set! buttons (cons insert-button buttons)))
                       (if delete (set! buttons (cons delete buttons)))
                       (widget-put widget ':buttons buttons))
                     ;; After creating the entry, we must check if we
                     ;; should indent the following entry. This is
                     ;; necessary, for example, to keep the correct
                     ;; indentation of editable lists inside group
                     ;; widgets.
                     (and (widget--should-indent-p #t)
                          (widget-get widget ':indent)
                          (insert-char #\space (widget-get widget ':indent)))
                     (let ((entry-from (point-min-marker))
                           (entry-to (point-max-marker)))
                       (set-marker-insertion-type entry-from #t)
                       (set-marker-insertion-type entry-to #f)
                       (widget-put child ':entry-from entry-from)
                       (widget-put child ':entry-to entry-to))
                     (if insert-button (widget-put insert-button ':widget child))
                     (if delete (widget-put delete ':widget child))
                     child)
                   (let* ((next (match-end 1))
                          (escape (string-ref (match-string 1 str) 0)))
                     (when (/= (- next onext) 2)
                       (insert (%substring str onext (- next 2))))
                     (cond
                      ((char=? escape #\%)
                       (insert "%"))
                      ((char=? escape #\i)
                       (set! insert-button
                             (apply widget-create-child-and-convert
                                    widget 'insert-button
                                    (or (widget-get widget ':insert-button-args) '()))))
                      ((char=? escape #\d)
                       (set! delete
                             (apply widget-create-child-and-convert
                                    widget 'delete-button
                                    (or (widget-get widget ':delete-button-args) '()))))
                      ((char=? escape #\v)
                       (set! child
                             (widget-create-child-value
                              widget type
                              (if conv value (widget-default-get type)))))
                      (else
                       (error "Unknown escape `~a'" escape)))
                     (loop next next child delete insert-button)))))))))

    ;;----------------------------------------------------------------
    ;; The `group' Widget
    ;;----------------------------------------------------------------

    (define-widget 'group 'default
      "A widget which groups other widgets inside."
      ':convert-widget 'widget-types-convert-widget
      ':copy 'widget-types-copy
      ':format (concat (propertize ":" 'display "")
                       "\n%v")
      ':value-create 'widget-group-value-create
      ':value-get 'widget-editable-list-value-get
      ':default-get 'widget-group-default-get
      ':validate 'widget-children-validate
      ':match 'widget-group-match
      ':match-inline 'widget-group-match-inline)

    (define (widget-group-value-create widget)
      ;; GNU Emacs's `widget-group-value-create`: "Create each
      ;; component."
      ;;--------------------------------------------------------------
      (let ((value (widget-get widget ':value))
            (children '()))
        (for-each
         (lambda (arg)
           (let ((answer (widget-match-inline arg value)))
             (set! value (and answer (cdr answer)))
             (and (widget--should-indent-p)
                  (widget-get widget ':indent)
                  (insert-char #\space (widget-get widget ':indent)))
             (set! children
                   (cons (cond ((not answer)
                                (widget-create-child widget arg))
                               ((widget-inline-p arg #t)
                                (widget-create-child-value widget arg
                                                          (car answer)))
                               (else
                                (widget-create-child-value widget arg
                                                          (car (car answer)))))
                         children))))
         (widget-get widget ':args))
        (widget-put widget ':children (nreverse children))))

    (define (widget-group-default-get widget)
      ;; GNU Emacs's `widget-group-default-get`: "Get the default of the
      ;; components."
      ;;--------------------------------------------------------------
      (mapcar widget-default-get (widget-get widget ':args)))

    (define (widget-group-match widget vals)
      ;; GNU Emacs's `widget-group-match`: "Match if the components
      ;; match."
      ;;--------------------------------------------------------------
      (and (or (pair? vals) (%widget-nil? vals))
           (let ((match (widget-group-match-inline widget vals)))
             (and match (%widget-nil? (cdr match))))))

    (define (widget-group-match-inline widget vals)
      ;; GNU Emacs's `widget-group-match-inline`: "Match if the
      ;; components match."
      ;;--------------------------------------------------------------
      (let ((args (widget-get widget ':args))
            (answer #f)
            (found '()))
        (let loop ((rest args))
          (when (pair? rest)
            (set! answer (widget-match-inline (car rest) vals))
            (if answer
                (begin
                  (set! found (append found (car answer)))
                  (set! vals (cdr answer))
                  (loop (cdr rest)))
                (begin
                  (set! vals #f)
                  (set! rest '())))))
        (if answer
            (cons found vals)
            #f)))

    ;;----------------------------------------------------------------
    ;; The `visibility' Widget
    ;;----------------------------------------------------------------

    (define-widget 'visibility 'item
      "An indicator and manipulator for hidden items.

The following properties have special meanings for this widget:
:on-glyph  Image filename or spec to display when the item is visible.
:on        Text shown if the \"on\" image is nil or cannot be displayed.
:off-glyph Image filename or spec to display when the item is hidden.
:off       Text shown if the \"off\" image is nil cannot be displayed."
      ':format "%[%v%]"
      ':button-prefix ""
      ':button-suffix ""
      ':on-glyph "down"
      ':on "Hide"
      ':off-glyph "right"
      ':off "Show"
      ':value-create 'widget-toggle-value-create
      ':action 'widget-toggle-action
      ':match (lambda (widget value) #t))

    ;;----------------------------------------------------------------
    ;; The `documentation-link' Widget
    ;;----------------------------------------------------------------
    ;;
    ;; This is a helper widget for `documentation-string'.

    (define-widget 'documentation-link 'link
      "Link type used in documentation strings."
      ':tab-order -1
      ':help-echo "Describe this symbol"
      ':action 'widget-documentation-link-action)

    (define (widget-documentation-link-action widget . args)
      ;; GNU Emacs's `widget-documentation-link-action`: "Display
      ;; documentation for WIDGET's value. Ignore optional argument
      ;; EVENT."
      ;;
      ;; Emacs asks the obarray four questions - `fboundp', `boundp',
      ;; `facep' and `featurep' - and its first arm (`apropos', for a
      ;; name that is both a function and a variable) is not carried
      ;; because `apropos.el` is not. A command is found through this
      ;; tree's command table (`command-record-named'), a variable
      ;; through `custom-variable-p' and a face through `facep'; a name
      ;; that is none of those says so, as Emacs does.
      ;;--------------------------------------------------------------
      (let* ((string (widget-get widget ':value))
             (symbol (intern string)))
        (cond
         ((and (command-record-named string) (custom-variable-p symbol))
          ;; Two doc strings in Emacs: it offers `apropos'. Describe
          ;; the function, which is the first answer Emacs would give.
          (describe-function symbol))
         ((command-record-named string)
          (describe-function symbol))
         ((facep symbol)
          (describe-face symbol))
         ((custom-variable-p symbol)
          (describe-variable symbol))
         (else
          (message "No documentation available for ~a" symbol)))))

    (define-custom widget-documentation-links #t
      "Add hyperlinks to documentation strings when non-nil."
      :type 'boolean
      :group 'widget-documentation)

    (define-custom widget-documentation-link-regexp "['`‘]\\([^\n `'‘’]+\\)['’]"
      "Regexp for matching potential links in documentation strings.
The first group should be the link itself."
      :type 'regexp
      :group 'widget-documentation)

    (define-custom widget-documentation-link-p intern-soft
      "Predicate used to test if a string is useful as a link.
The value should be a function.  The function will be called with one
argument, a string, and should return non-nil if there should be a
link for that string."
      :type 'function
      :options '(widget-documentation-link-p)
      :group 'widget-documentation)

    (define-custom widget-documentation-link-type 'documentation-link
      "Widget type used for links in documentation strings."
      :type 'symbol
      :group 'widget-documentation)

    (define (widget-documentation-link-add widget from to)
      ;; GNU Emacs's `widget-documentation-link-add`.
      ;;--------------------------------------------------------------
      (widget-specify-doc widget from to)
      (when (widget-documentation-links)
        (let ((regexp (widget-documentation-link-regexp))
              (buttons (or (widget-get widget ':buttons) '()))
              ;; Emacs `let`-binds the three face variables; a local
              ;; named `widget-mouse-face` here would shadow the option
              ;; accessor and applying it is the Lisp-1 trap, so the
              ;; three are the values.
              (mouse-face-value (widget-mouse-face))
              (button-face-value widget-documentation-face)
              (button-pressed-value widget-documentation-face))
          (save-excursion
            (goto-char from)
            (let loop ()
              (when (re-search-forward regexp to #t)
                (let ((name (match-string 1))
                      (begin (match-beginning 1))
                      (end (match-end 1)))
                  (when ((widget-documentation-link-p) name)
                    (set! buttons
                          (cons (widget-convert-button
                                 (widget-documentation-link-type)
                                 begin end ':value name)
                                buttons))))
                (loop))))
          (widget-put widget ':buttons buttons))))

    ;;----------------------------------------------------------------
    ;; The `documentation-string' Widget
    ;;----------------------------------------------------------------

    (define-widget 'documentation-string 'item
      "A documentation string."
      ':format "%v"
      ':action 'widget-documentation-string-action
      ':value-create 'widget-documentation-string-value-create
      ':visibility-widget 'visibility)

    (define (widget-documentation-string-value-create widget)
      ;; GNU Emacs's `widget-documentation-string-value-create`:
      ;; "Insert documentation string."
      ;;--------------------------------------------------------------
      (let ((doc (substitute-command-keys (widget-value widget)))
            (indent (widget-get widget ':indent))
            (shown (widget-get (widget-get widget ':parent)
                               ':documentation-shown))
            (start (point)))
        (if (string-match "\n" doc)
            (let ((before (%substring doc 0 (match-beginning 0)))
                  (after (%substring doc (match-end 0)))
                  (button #f)
                  (end #f))
              (widget-documentation-string-indent-to indent)
              (insert before " ")
              (widget-documentation-link-add widget start (point))
              (set! button
                    (widget-create-child-and-convert
                     widget (widget-get widget ':visibility-widget)
                     ':help-echo "Show or hide rest of the documentation."
                     ':on "Hide"
                     ':off "More"
                     ':always-active #t
                     ':action 'widget-parent-action
                     shown))
              (when shown
                (insert "\n")
                (set! start (point))
                (when (and indent (not (= indent 0)))
                  (insert-char #\space indent))
                (insert after)
                (set! end (point))
                (widget-documentation-link-add widget start end)
                ;; Indent the subsequent lines.
                (when (and indent (> indent 0))
                  (save-excursion
                    (save-restriction
                      (narrow-to-region start end)
                      (goto-char (point-min))
                      (let loop ()
                        (when (search-forward "\n" #f #t)
                          (widget-documentation-string-indent-to indent)
                          (loop)))))))
              (widget-put widget ':buttons (list button)))
            (begin
              (widget-documentation-string-indent-to indent)
              (insert doc)
              (widget-documentation-link-add widget start (point))))
        (insert "\n")))

    (define (widget-documentation-string-indent-to col)
      ;; GNU Emacs's `widget-documentation-string-indent-to`.
      ;;--------------------------------------------------------------
      (when (and (number? col) (> col 0))
        (let ((opoint (point)))
          (indent-to col)
          (put-text-property opoint (point)
                             'display (list 'space ':align-to col)))))

    (define (widget-documentation-string-action widget . args)
      ;; GNU Emacs's `widget-documentation-string-action`: "Toggle
      ;; documentation."
      ;;--------------------------------------------------------------
      (let ((parent (widget-get widget ':parent)))
        (widget-put parent ':documentation-shown
                    (not (widget-get parent ':documentation-shown))))
      ;; Redraw.
      (widget-value-set widget (widget-value widget)))

    (define (widget-add-documentation-string-button widget . args)
      ;; GNU Emacs's `widget-add-documentation-string-button`: "Insert a
      ;; new `documentation-string' widget based on WIDGET. ..."
      ;;--------------------------------------------------------------
      (let ((doc (widget-docstring widget))
            (indent (widget-get widget ':indent))
            (doc-indent (widget-get widget ':documentation-indent)))
        (when doc
          (let ((c (preceding-char)))
            (and c
                 (char=? c #\newline)
                 indent
                 (insert-char #\space indent)))
          (unless (or (number? doc-indent) (not doc-indent))
            (set! doc-indent 0))
          (widget-put widget ':buttons
                      (cons (apply widget-create-child-and-convert
                                   widget 'documentation-string
                                   ':indent doc-indent
                                   (nconc (or args '()) (list doc)))
                            (or (widget-get widget ':buttons) '()))))))

    ;;----------------------------------------------------------------
    ;; The Sexp Widgets
    ;;----------------------------------------------------------------

    (define-widget 'const 'item
      "An immutable sexp."
      ':prompt-value 'widget-const-prompt-value
      ':format "%t\n%d")

    (define (widget-const-prompt-value widget prompt value unbound)
      ;; GNU Emacs's `widget-const-prompt-value`: "Return the value of
      ;; the const."
      ;;--------------------------------------------------------------
      (widget-value widget))

    (define-widget 'function-item 'const
      "An immutable function name."
      ':format "%v\n%h"
      ':documentation-property
      (lambda (symbol)
        (guard (e (else #f)) (documentation symbol #t))))

    (define-widget 'variable-item 'const
      "An immutable variable name."
      ':format "%v\n%h"
      ':documentation-property 'variable-documentation)

    (define-widget 'other 'sexp
      "Matches any value, but doesn't let the user edit the value.
This is useful as last item in a `choice' widget.
You should use this widget type with a default value,
as in (other DEFAULT) or (other :tag \"NAME\" DEFAULT).
If the user selects this alternative, that specifies DEFAULT
as the value."
      ':tag "Other"
      ':format "%t\n"
      ':value 'other)

    (define widget-string-prompt-value-history (make<history> '()))
    ;; ^ GNU Emacs's `(defvar widget-string-prompt-value-history nil)`.
    (put 'widget-string-prompt-value-history 'widget-symbol-value
         (lambda () widget-string-prompt-value-history))

    (define-widget 'string 'editable-field
      "A string."
      ':tag "String"
      ':format "%{%t%}: %v"
      ':complete (lambda (widget)
                   ;; Emacs' `ispell' completion is not carried; the
                   ;; field's own completion path is what remains.
                   (widget-complete))
      ':prompt-history 'widget-string-prompt-value-history)

    (define-widget 'regexp 'string
      "A regular expression."
      ':match 'widget-regexp-match
      ':validate 'widget-regexp-validate
      ':tag "Regexp")

    (define (widget-regexp-match widget value)
      ;; GNU Emacs's `widget-regexp-match`: "Match valid regexps."
      ;;--------------------------------------------------------------
      (and (string? value)
           (guard (e (else #f))
             (begin (string-match value "") #t))))

    (define (widget-regexp-validate widget)
      ;; GNU Emacs's `widget-regexp-validate`: "Check that the value of
      ;; WIDGET is a valid regexp."
      ;;--------------------------------------------------------------
      (guard (data (else
                    (widget-put widget ':error (error-message-string data))
                    widget))
        (begin (string-match (widget-value widget) "") #f)))

    (define-widget 'file 'string
      "A file widget.
It reads a file name from an editable text field."
      ;; `(completion-table-case-fold #'completion-file-name-table (not
      ;; read-file-name-completion-ignore-case))' - the completion
      ;; table `minibuffer.el' defines, with this tree's spelling of
      ;; the option (a `define-custom` parameter, read by calling it).
      ':completions
      (completion-table-case-fold
       completion-file-name-table
       (not (*read-file-name-completion-ignore-case*)))
      ':match (lambda (widget value)
                (and (string? value)
                     (or (not (widget-get widget ':must-match))
                         (file-exists-p value))))
      ':validate (lambda (widget)
                   (let ((value (widget-value widget)))
                     (unless (widget-apply widget ':match value)
                       (widget-put widget
                                   ':error (format #f "File ~a does not exist"
                                                   value))
                       widget)))
      ':prompt-value 'widget-file-prompt-value
      ':format "%{%t%}: %v"
      ':tag "File")

    (define (widget-file-prompt-value widget prompt value unbound)
      ;; GNU Emacs's `widget-file-prompt-value`: "Read file from
      ;; minibuffer."
      ;;--------------------------------------------------------------
      (abbreviate-file-name
       (if unbound
           (read-file-name prompt)
           (let ((dir (file-name-directory value))
                 (file (file-name-nondirectory value))
                 (must-match (widget-get widget ':must-match)))
             (read-file-name (format-prompt prompt value) dir #f must-match
                             file)))))

    ;; Fixme: use file-name-as-directory.
    (define-widget 'directory 'file
      "A directory widget.
It reads a directory name from an editable text field."
      ;; Emacs's `(apply-partially #'completion-table-with-predicate
      ;; (completion-table-case-fold ...) #'directory-name-p 'strict)'.
      ':completions
      (apply-partially
       completion-table-with-predicate
       (completion-table-case-fold
        completion-file-name-table
        (not (*read-file-name-completion-ignore-case*)))
       directory-name-p 'strict)
      ':tag "Directory")

    (define widget-symbol-prompt-value-history (make<history> '()))
    (put 'widget-symbol-prompt-value-history 'widget-symbol-value
         (lambda () widget-symbol-prompt-value-history))

    (define-widget 'symbol 'editable-field
      "A Lisp symbol."
      ':value #f
      ':tag "Symbol"
      ':format "%{%t%}: %v"
      ':match (lambda (widget value) (symbol? value))
      ;; Emacs completes over the obarray. There is no obarray here;
      ;; the prompt below reads a name and interns it, and the inline
      ;; field has no completion table. Named in this file's header's
      ;; class.
      ':completions #f
      ':prompt-internal 'widget-symbol-prompt-internal
      ':prompt-match 'symbolp
      ':prompt-history 'widget-symbol-prompt-value-history
      ':value-to-internal (lambda (widget value)
                            (if (symbol? value)
                                (symbol-name value)
                                value))
      ':value-to-external (lambda (widget value)
                            (if (string? value)
                                (intern value)
                                value)))

    (define (widget-symbol-prompt-internal widget prompt initial history)
      ;; GNU Emacs's `widget-symbol-prompt-internal`: "Read file from
      ;; minibuffer." The obarray is Emacs's; here the name is read and
      ;; the caller interns it (the `symbol` widget's
      ;; `:value-to-external`). No completion is offered.
      ;;--------------------------------------------------------------
      (let ((answer (read-from-minibuffer prompt initial #f #f history)))
        (if (and (string? answer) (not (= (string-length answer) 0)))
            answer
            (error "No value"))))

    (define widget-function-prompt-value-history (make<history> '()))
    (put 'widget-function-prompt-value-history 'widget-symbol-value
         (lambda () widget-function-prompt-value-history))

    (define %widget-module (current-module))
    ;; ^ This library's module, for `%widget-functionp' only: it is where
    ;; the names this library imported (`car', `ignore', ...) are
    ;; bound, and Emacs's `functionp' answers the same question through
    ;; its one obarray.

    (define (%widget-functionp value)
      ;; Emacs's `functionp': a procedure here, or a symbol this tree
      ;; can resolve to one - a command, a registered widget method, or
      ;; a name bound in this library's module. A user function that
      ;; only the caller's module knows is not found (there is no
      ;; obarray); that is the function-obarray departure the header
      ;; names for methods, reaching the function widget's `:match'.
      ;;--------------------------------------------------------------
      (or (procedure? value)
          (and (symbol? value)
               (or (hashq-ref *widget-functions* value)
                   (command-record-named (symbol->string value))
                   (catch #t
                     (lambda ()
                       (procedure? (module-ref %widget-module value #f)))
                     (lambda args #f))))))

    (define-widget 'function 'restricted-sexp
      "A Lisp function."
      ':completions #f
      ':prompt-value 'widget-field-prompt-value
      ':prompt-internal 'widget-symbol-prompt-internal
      ':prompt-match 'fboundp
      ':prompt-history 'widget-function-prompt-value-history
      ':action 'widget-field-action
      ':match-alternatives (list %widget-functionp)
      ':validate (lambda (widget)
                   (unless (%widget-functionp (widget-value widget))
                     (widget-put widget ':error
                                 (format #f "Invalid function: ~s"
                                         (widget-value widget)))
                     widget))
      ':value 'ignore
      ':tag "Function")

    (define widget-variable-prompt-value-history (make<history> '()))
    (put 'widget-variable-prompt-value-history 'widget-symbol-value
         (lambda () widget-variable-prompt-value-history))

    (define-widget 'variable 'symbol
      "A Lisp variable."
      ':prompt-match 'boundp
      ':prompt-history 'widget-variable-prompt-value-history
      ':completions #f
      ':tag "Variable")

    (define widget-coding-system-value-history (make<history> '()))
    (put 'coding-system-value-history 'widget-symbol-value
         (lambda () widget-coding-system-value-history))

    (define-widget 'coding-system 'symbol
      "A MULE coding-system."
      ':format "%{%t%}: %v"
      ':tag "Coding system"
      ':base-only #f
      ':prompt-history 'coding-system-value-history
      ':prompt-value 'widget-coding-system-prompt-value
      ':action 'widget-coding-system-action
      ':completions #f
      ':validate (lambda (widget)
                   (unless (coding-system-p (widget-value widget))
                     (widget-put widget ':error
                                 (format #f "Invalid coding system: ~s"
                                         (widget-value widget)))
                     widget))
      ':value 'undecided
      ':prompt-match 'coding-system-p)

    (define (widget-coding-system-prompt-value widget prompt value unbound)
      ;; GNU Emacs's `widget-coding-system-prompt-value`: "Read
      ;; coding-system from minibuffer."
      ;;--------------------------------------------------------------
      (if (widget-get widget ':base-only)
          (intern
           (completing-read (format-prompt prompt value)
                            (map list (coding-system-list #t))
                            #f #f #f (*coding-system-history*)))
          (read-coding-system (format-prompt prompt value) value)))

    (define (widget-coding-system-action widget . args)
      ;; GNU Emacs's `widget-coding-system-action`.
      ;;--------------------------------------------------------------
      (let ((answer
             (widget-coding-system-prompt-value
              widget
              (widget-apply widget ':menu-tag-get)
              (widget-value widget)
              #t)))
        (widget-value-set widget answer)
        (widget-apply widget ':notify widget
                      (if (pair? args) (car args) #f))
        (widget-setup)))

    ;;----------------------------------------------------------------
    ;; The `sexp' Widget
    ;;----------------------------------------------------------------

    ;;----------------------------------------------------------------
    ;; The `key-sequence' and `key' Widgets
    ;;----------------------------------------------------------------

    (define widget-key-sequence-prompt-value-history (make<history> '()))
    (put 'widget-key-sequence-prompt-value-history 'widget-symbol-value
         (lambda () widget-key-sequence-prompt-value-history))

    (define widget-key-sequence-default-value (vector 'ignore))
    ;; ^ GNU Emacs's `(defvar widget-key-sequence-default-value [ignore])',
    ;; "Default value for an empty key sequence."

    (define-command (widget-key-sequence-read-event ev)
      "Insert a description of the key event EV."
      (interactive
       (list (parameterize ((*inhibit-quit* #t))
               (read-key "Insert KEY, EVENT, or CODE: "))))
      ;; GNU Emacs's `widget-key-sequence-read-event`.
      ;;--------------------------------------------------------------
      (let* ((ev2 (and ev
                       (memq 'down (or (event-modifiers ev) '()))
                       (read-key #f)))
             (translated (and ev (function-key-translate ev)))
             (tr (and translated (not (eqv? translated ev)) translated)))
        (when (and (integer? ev)
                   (let ((radix (*read-quoted-char-radix*)))
                     (or (and (<= (char->integer #\0) ev)
                              (< ev (+ (char->integer #\0)
                                       (min 10 radix))))
                         (and (<= (char->integer #\a)
                                  (char-downcase (integer->char ev)))
                              (< (char-downcase (integer->char ev))
                                 (+ (char->integer #\a) -10
                                    (min 36 radix)))))))
          (*unread-command-events*
           (cons ev (*unread-command-events*)))
          (set! ev (read-quoted-char
                    (format #f "Enter code (radix ~a)"
                            (*read-quoted-char-radix*))))
          (set! tr #f)
          ;; Emacs's "(throw invalid char error)".
          (if (and (integer? ev) (not (characterp ev)))
              (insert (char-to-string ev))))
        (set! ev (key-description (list ev)))
        (when (or (vector? tr) (string? tr))
          (set! tr (key-description (list (aref tr 0))))
          (when (y-or-n-p (format #f "Key ~a is translated to ~a -- use ~a? "
                                  ev tr tr))
            (set! ev tr)
            (set! ev2 #f)))
        (insert (if (and (char-before)
                         (char-equal (char-before) #\space))
                    "" " ")
                ev " ")
        (if ev2
            (insert (key-description (list ev2)) " "))))

    (define widget-key-sequence-map
      (let ((map (make-sparse-keymap)))
        (set-keymap-parent map widget-field-keymap)
        (define-key map (kbd "C-q") widget-key-sequence-read-event)
        map))

    (define-widget 'key-sequence 'restricted-sexp
      "A key sequence.  This is obsolete; use the `key' type instead."
      ':prompt-value 'widget-field-prompt-value
      ':prompt-internal 'widget-symbol-prompt-internal
      ':prompt-history 'widget-key-sequence-prompt-value-history
      ':action 'widget-field-action
      ':match-alternatives (list string? vector?)
      ':format "%{%t%}: %v"
      ':validate 'widget-key-sequence-validate
      ':value-to-internal 'widget-key-sequence-value-to-internal
      ':value-to-external 'widget-key-sequence-value-to-external
      ':value widget-key-sequence-default-value
      ':keymap widget-key-sequence-map
      ':help-echo "C-q: insert KEY, EVENT, or CODE; RET: enter value"
      ':tag "Key sequence")

    (define (widget-key-sequence-validate widget)
      ;; GNU Emacs's `widget-key-sequence-validate`.
      ;;--------------------------------------------------------------
      (let ((value (widget-value widget)))
        (unless (or (string? value) (vector? value))
          (widget-put widget ':error
                      (format #f "Invalid key sequence: ~s" value))
          widget)))

    (define (widget-key-sequence-value-to-internal widget value)
      ;; GNU Emacs's `widget-key-sequence-value-to-internal`.
      ;;--------------------------------------------------------------
      (if (widget-apply widget ':match value)
          (if (equal? value widget-key-sequence-default-value)
              ""
              (key-description value))
          value))

    (define (widget-key-sequence-value-to-external widget value)
      ;; GNU Emacs's `widget-key-sequence-value-to-external`.
      ;;--------------------------------------------------------------
      (if (string? value)
          (if (string-match "\\`[[:space:]]*\\'" value)
              widget-key-sequence-default-value
              (kbd value))
          value))

    (define widget-key-prompt-value-history (make<history> '()))
    (put 'widget-key-prompt-value-history 'widget-symbol-value
         (lambda () widget-key-prompt-value-history))

    (define-widget 'key 'editable-field
      "A key sequence."
      ':prompt-value 'widget-field-prompt-value
      ':match 'widget-key-valid-p
      ':format "%{%t%}: %v"
      ':validate 'widget-key-validate
      ':keymap widget-key-sequence-map
      ':help-echo "C-q: insert KEY, EVENT, or CODE; RET: enter value"
      ':tag "Key")

    (define (widget-key-valid-p widget value)
      ;; GNU Emacs's `widget-key-valid-p`: "Non-nil if VALUE is a valid
      ;; value for the key widget WIDGET."
      ;;--------------------------------------------------------------
      (key-valid-p value))

    (define (widget-key-validate widget)
      ;; GNU Emacs's `widget-key-validate`.
      ;;--------------------------------------------------------------
      (let ((value (widget-value widget)))
        (unless (and (string? value) (key-valid-p value))
          (widget-put widget ':error
                      (format #f "Invalid key: ~s" value))
          widget)))

    (define (%widget-sexp-read string)
      ;; Elisp's `read' takes a string as an input source as well as a
      ;; buffer or a marker; Guile's takes a port, so a string is
      ;; wrapped in one. This is the same departure `widget-sexp-validate'
      ;; already carries.
      ;;--------------------------------------------------------------
      (if (string? string)
          (read (open-input-string string))
          (read string)))

    (define-widget 'sexp 'editable-field
      "An arbitrary Lisp expression."
      ':tag "Lisp expression"
      ':format "%{%t%}: %v"
      ':value #f
      ':validate 'widget-sexp-validate
      ':match (lambda (widget value) #t)
      ':value-to-internal 'widget-sexp-value-to-internal
      ':value-to-external (lambda (widget value) (%widget-sexp-read value))
      ':prompt-history 'widget-sexp-prompt-value-history
      ':prompt-value 'widget-sexp-prompt-value)

    (define (widget-sexp-value-to-internal widget value)
      ;; GNU Emacs's `widget-sexp-value-to-internal`: "Use pp for
      ;; printer representation."
      ;;--------------------------------------------------------------
      (let ((pp (if (symbol? value)
                    (prin1-to-string value)
                    (pp-to-string value))))
        (let loop ()
          (let ((m (string-match "\n\\'" pp)))
            (when m
              (set! pp (%substring pp 0 (match-beginning 0)))
              (loop))))
        (if (or (string-match "\n\\'" pp)
                (> (%length pp) 40))
            (concat "\n" pp)
            pp)))

    (define (%widget-read-from-string string)
      ;; The reading half of `widget-sexp-validate' and
      ;; `widget-sexp-prompt-value': read one datum and answer
      ;; `(OBJECT . JUNK)', or the symbol `empty' when there is no
      ;; datum. JUNK is the text the reader did not consume. This is
      ;; Scheme's reader, the same departure `eval-expression` records.
      ;;--------------------------------------------------------------
      (let ((port (open-input-string string)))
        ;; Skip leading whitespace so an empty field reads as empty.
        (let loop ((c (peek-char port)))
          (when (and (char? c) (char-whitespace? c))
            (read-char port)
            (loop (peek-char port))))
        (let ((obj (guard (e (else 'empty)) (read port))))
          (if (eq? obj 'empty)
              'empty
              (let ((junk (let loop ((acc '()))
                            (let ((c (read-char port)))
                              (if (eof-object? c)
                                  (list->string (reverse acc))
                                  (loop (cons c acc)))))))
                (cons obj junk))))))

    (define (%widget-blank-string? s)
      (let loop ((i 0))
        (cond ((>= i (string-length s)) #t)
              ((char-whitespace? (string-ref s i)) (loop (+ i 1)))
              (else #f))))

    (define (widget-sexp-validate widget)
      ;; GNU Emacs's `widget-sexp-validate`: "Valid if we can read the
      ;; string and there is no junk left after it."
      ;;
      ;; `with-temp-buffer` and `(read (current-buffer))` are the
      ;; Scheme reader over the string; the three error messages and
      ;; their order are Emacs's.
      ;;--------------------------------------------------------------
      (let* ((result (%widget-read-from-string
                      (widget-apply widget ':value-get)))
             (err #f))
        (cond ((eq? result 'empty)
               (set! err "Empty sexp -- use nil?"))
              ((not (%widget-blank-string? (cdr result)))
               (set! err (format #f "Junk at end of expression: ~a"
                                 (cdr result))))
              ((not (widget-apply widget ':match (car result)))
               (set! err (widget-get widget ':type-error))))
        (if (not err)
            #f
            (begin
              (widget-put widget ':error err)
              widget))))

    (define widget-sexp-prompt-value-history (make<history> '()))
    (put 'widget-sexp-prompt-value-history 'widget-symbol-value
         (lambda () widget-sexp-prompt-value-history))

    (define (widget-sexp-prompt-value widget prompt value unbound)
      ;; GNU Emacs's `widget-sexp-prompt-value`: "Read an arbitrary
      ;; sexp."
      ;;--------------------------------------------------------------
      (let ((found (read-from-minibuffer
                    prompt
                    (if unbound #f (cons (prin1-to-string value) 0))
                    #f #f (widget-get widget ':prompt-history))))
        (let ((answer (%widget-read-from-string found)))
          (when (eq? answer 'empty)
            (error "Empty sexp -- use nil?"))
          (unless (%widget-blank-string? (cdr answer))
            (error "Junk at end of expression: ~a" (cdr answer)))
          (car answer))))

    (define-widget 'restricted-sexp 'sexp
      "A Lisp expression restricted to values that match.
To use this type, you must define :match or :match-alternatives."
      ':type-error "The specified value is not valid"
      ':match 'widget-restricted-sexp-match
      ':value-to-internal (lambda (widget value)
                            (if (widget-apply widget ':match value)
                                (widget-sexp-value-to-internal widget value)
                                value))
      ':value-to-external (lambda (widget value)
                            ;; We expect VALUE to be a string, so we
                            ;; can convert it into the external format
                            ;; just by reading it. ...
                            (unless (string? value)
                              (display-warning
                               'widget-bad-default-value
                               (format-message
                                "\nA widget of type ~s has a bad default value.
value: ~s
match function: ~s
match-alternatives: ~s"
                                (widget-type widget)
                                value
                                (widget-get widget ':match)
                                (widget-get widget ':match-alternatives))
                               ':warning)
                              ;; Make sure we will read a string.
                              (set! value (prin1-to-string value)))
                            (if (string-empty-p value)
                                value
                                (let ((r (%widget-read-from-string value)))
                                  (if (eq? r 'empty) value (car r))))))

    (define (widget-restricted-sexp-match widget value)
      ;; GNU Emacs's `widget-restricted-sexp-match`.
      ;;--------------------------------------------------------------
      (let ((alternatives (widget-get widget ':match-alternatives))
            (matched #f))
        (let loop ((rest alternatives))
          (when (and (pair? rest) (not matched))
            (let ((alt (car rest)))
              (when (cond ((procedure? alt) (alt value))
                          ((and (pair? alt) (eq? (car alt) 'quote))
                           (equal? value (cadr alt))))
                (set! matched #t)))
            (unless matched (loop (cdr rest)))))
        matched))

    (define-widget 'integer 'restricted-sexp
      "An integer."
      ':tag "Integer"
      ':value 0
      ':type-error "This field should contain an integer"
      ':match-alternatives (list integer?))

    (define-widget 'natnum 'restricted-sexp
      "A nonnegative integer."
      ':tag "Integer (positive or zero)"
      ':value 0
      ':type-error "This field should contain a nonnegative integer"
      ':match-alternatives (list natnump))

    (define-widget 'number 'restricted-sexp
      "A number (floating point or integer)."
      ':tag "Number"
      ':value 0.0
      ':type-error "This field should contain a number (floating point or integer)"
      ':match-alternatives (list number?))

    (define-widget 'float 'restricted-sexp
      "A floating point number."
      ':tag "Floating point number"
      ':value 0.0
      ':type-error "This field should contain a floating point number"
      ':match-alternatives (list (lambda (value)
                                   (and (number? value) (inexact? value)))))

    (define-widget 'character 'editable-field
      "A character."
      ':tag "Character"
      ':value 0
      ':size 1
      ':format "%{%t%}: %v\n"
      ':valid-regexp "\\`\\(.\\|\n\\)\\'"
      ':error "This field should contain a single character"
      ':value-get (lambda (w) (widget-field-value-get w #t))
      ':value-to-internal (lambda (widget value)
                            (if (string? value)
                                value
                                (let ((disp
                                       (widget-character--change-character-display
                                        value)))
                                  (if disp
                                      (propertize (char-to-string value)
                                                  'display disp)
                                      (char-to-string value)))))
      ':value-to-external (lambda (widget value)
                            (if (string? value)
                                (aref value 0)
                                value))
      ':match (lambda (widget value)
                (characterp value))
      ':notify 'widget-character-notify)

    ;; Only some escape sequences, not all of them. (Bug#15925)
    (define widget-character--escape-sequences-alist
      '((9 . 116) (10 . 110) (32 . 115)))
    ;; ^ GNU Emacs's `widget-character--escape-sequences-alist`:
    ;; `((?\t . ?t) (?\n . ?n) (?\s . ?s))'. Character literals are
    ;; compared as integers here, so both halves are code points.

    (define (widget-character--change-character-display c)
      ;; GNU Emacs's `widget-character--change-character-display`:
      ;; "Return a string to represent the character C, or nil. ..."
      ;;--------------------------------------------------------------
      (let ((char (cdr-safe (assq (if (char? c) (char->integer c) c)
                                  widget-character--escape-sequences-alist))))
        (and char (propertize (format #f "\\~a" (integer->char char))
                              'face 'escape-glyph))))

    (define (widget-character-notify widget child . args)
      ;; GNU Emacs's `widget-character-notify`: "Notify function for the
      ;; character widget. ..."
      ;;--------------------------------------------------------------
      (let ((event (if (pair? args) (car args) #f)))
        (when (eq? (car-safe event) 'after-change)
          (let* ((start (nth 1 event))
                 (end (nth 2 event)))
            (if (eqv? start end)
                (when (char-equal (widget-value widget) #\space)
                  ;; The character widget is not really empty: its value
                  ;; is a single space character. We need to propertize
                  ;; it again, if it became empty for a while.
                  (let ((ov (widget-get widget ':field-overlay)))
                    (put-text-property
                     (overlay-start ov) (overlay-end ov)
                     'display (widget-character--change-character-display
                               #\space))))
                (let* ((str (buffer-substring-no-properties start end))
                       (disp (and (> (string-length str) 0)
                                  (widget-character--change-character-display
                                   (aref str 0)))))
                  (when disp
                    (put-text-property start end 'display disp))))))
        (widget-default-notify widget child event)))

    (define-widget 'list 'group
      "A Lisp list."
      ':tag "List"
      ':default-get 'widget-list-default-get
      ':format "%{%t%}:\n%v")

    (define (widget-list-default-get widget)
      ;; GNU Emacs's `widget-list-default-get`: "Return the default
      ;; external value for a list WIDGET. ..."
      ;;--------------------------------------------------------------
      (widget-apply widget ':value-to-external
                    (if (widget-member widget ':value)
                        (widget-get widget ':value)
                        (widget-group-default-get widget))))

    (define-widget 'vector 'group
      "A Lisp vector."
      ':tag "Vector"
      ':format "%{%t%}:\n%v"
      ':match 'widget-vector-match
      ':value-to-internal (lambda (widget value)
                            ;; Elisp's `append' takes any sequence;
                            ;; Scheme's takes lists, so a vector or a
                            ;; string is converted first.
                            (cond ((vector? value) (vector->list value))
                                  ((string? value) (string->list value))
                                  (else (append value '()))))
      ':value-to-external (lambda (widget value) (apply vector value)))

    (define (widget-vector-match widget value)
      ;; GNU Emacs's `widget-vector-match`.
      ;;--------------------------------------------------------------
      (and (vector? value)
           (widget-group-match widget
                               (widget-apply widget ':value-to-internal value))))

    (define-widget 'cons 'group
      "A cons-cell."
      ':tag "Cons-cell"
      ':format "%{%t%}:\n%v"
      ':match 'widget-cons-match
      ':value-to-internal (lambda (widget value)
                            (list (car value) (cdr value)))
      ':value-to-external (lambda (widget value)
                            (apply cons value)))

    (define (widget-cons-match widget value)
      ;; GNU Emacs's `widget-cons-match`.
      ;;--------------------------------------------------------------
      (and (pair? value)
           (widget-group-match widget
                               (widget-apply widget ':value-to-internal value))))

    (define (widget-single-or-list-to-internal widget val)
      ;; GNU Emacs's `widget-single-or-list-to-internal`.
      ;;--------------------------------------------------------------
      (if (or (pair? val) (null? val))
          val
          (cons val (make-list (- (length (widget-get widget ':args)) 1)
                               #f))))

    (define-widget 'single-or-list 'group
      "Either a single value (`nlistp') or a list of values (`listp').

If the initial value is `nlistp', the first child widget gets
that value and the other children get nil.

If the first child's value is `nlistp' and the other children are
nil, then `widget-value' just returns the first child's value."
      ;; The internal value is always a list; only :value-to-internal
      ;; and :match ever get called with the external value, which might
      ;; be `nlistp'.
      ':value-to-external (lambda (widget val)
                            (if (and (not (or (pair? (car val))
                                              (null? (car val))))
                                     (cl-every null? (cdr val)))
                                (car val)
                                val))
      ':value-to-internal 'widget-single-or-list-to-internal
      ':match (lambda (widget val)
                (widget-group-match
                 widget (widget-single-or-list-to-internal widget val))))

    ;;----------------------------------------------------------------
    ;; The `lazy' Widget
    ;;----------------------------------------------------------------
    ;;
    ;; Recursive datatypes.

    (define-widget 'lazy 'default
      "Base widget for recursive data structures.

The `lazy' widget will, when instantiated, contain a single inferior
widget, of the widget type specified by the :type parameter.  The
value of the `lazy' widget is the same as the value of the inferior
widget.  When deriving a new widget from the `lazy' widget, the :type
parameter is allowed to refer to the widget currently being defined,
thus allowing recursive data structures to be described.

The :type parameter takes the same arguments as the defcustom
parameter with the same name.

Most composite widgets, i.e. widgets containing other widgets, do
not allow recursion.  That is, when you define a new widget type, none
of the inferior widgets may be of the same type you are currently
defining.

In Lisp, however, it is custom to define data structures in terms of
themselves.  A list, for example, is defined as either nil, or a cons
cell whose cdr itself is a list.  The obvious way to translate this
into a widget type would be

  (define-widget 'my-list 'choice
    \"A list of sexps.\"
    :tag \"Sexp list\"
    :args '((const nil) (cons :value (nil) sexp my-list)))

Here we attempt to define my-list as a choice of either the constant
nil, or a cons-cell containing a sexp and my-lisp.  This will not work
because the `choice' widget does not allow recursion.

Using the `lazy' widget you can overcome this problem, as in this
example:

  (define-widget 'sexp-list 'lazy
    \"A list of sexps.\"
    :tag \"Sexp list\"
    :type '(choice (const nil) (cons :value (nil) sexp sexp-list)))"
      ':format "%{%t%}: %v"
      ;; We don't convert :type because we want to allow recursive data
      ;; structures. This is slow, so we should not create speed
      ;; critical widgets by deriving from this.
      ':convert-widget 'widget-value-convert-widget
      ':value-create 'widget-type-value-create
      ':value-get 'widget-child-value-get
      ':value-inline 'widget-child-value-inline
      ':default-get 'widget-type-default-get
      ':match 'widget-type-match
      ':validate 'widget-child-validate)

    ;;----------------------------------------------------------------
    ;; The `plist' Widget
    ;;----------------------------------------------------------------
    ;;
    ;; Property lists.

    (define-widget 'plist 'list
      "A property list."
      ':key-type '(symbol :tag "Key")
      ':value-type '(sexp :tag "Value")
      ':convert-widget 'widget-plist-convert-widget
      ':tag "Plist")

    (define *widget-plist-value-type* (make-parameter #f))
    ;; ^ GNU Emacs's `(defvar widget-plist-value-type)`, a dynamic
    ;; variable its converter `let`-binds.

    (define (widget-plist-convert-widget widget)
      ;; GNU Emacs's `widget-plist-convert-widget`: "Handle `:options'."
      ;;--------------------------------------------------------------
      (let* ((options (widget-get widget ':options))
             (value-type (widget-get widget ':value-type))
             (other (list 'editable-list ':inline #t
                          (list 'group ':inline #t
                                (widget-get widget ':key-type)
                                value-type)))
             (args (if options
                       (list (append (list 'checklist ':inline #t ':greedy #t)
                                     (map widget-plist-convert-option options))
                             other)
                       (list other))))
        (parameterize ((*widget-plist-value-type* value-type))
          (widget-put widget ':args args))
        widget))

    (define (widget-plist-convert-option option)
      ;; GNU Emacs's `widget-plist-convert-option`: "Convert a single
      ;; plist option."
      ;;--------------------------------------------------------------
      (let ((key-type #f) (value-type #f))
        (if (or (pair? option) (null? option))
            (let ((key (nth 0 option)))
              (set! value-type (nth 1 option))
              (set! key-type (if (or (pair? key) (null? key))
                                 key
                                 (list 'const key))))
            (begin
              (set! key-type (list 'const option))
              (set! value-type (*widget-plist-value-type*))))
        (list 'group ':format "Key: %v" ':inline #t key-type value-type)))

    ;;----------------------------------------------------------------
    ;; The `alist' Widget
    ;;----------------------------------------------------------------
    ;;
    ;; Association lists.

    (define-widget 'alist 'list
      "An association list."
      ':key-type '(sexp :tag "Key")
      ':value-type '(sexp :tag "Value")
      ':convert-widget 'widget-alist-convert-widget
      ':default-get 'widget-alist-default-get
      ':tag "Alist")

    (define *widget-alist-value-type* (make-parameter #f))
    ;; ^ GNU Emacs's `(defvar widget-alist-value-type)`.

    (define (widget-alist-convert-widget widget)
      ;; GNU Emacs's `widget-alist-convert-widget`: "Handle `:options'."
      ;;--------------------------------------------------------------
      (let* ((options (widget-get widget ':options))
             (value-type (widget-get widget ':value-type))
             (other (list 'editable-list ':inline #t
                          (list 'cons ':format "%v"
                                (widget-get widget ':key-type)
                                value-type)))
             (args (if options
                       (list (append (list 'checklist ':inline #t ':greedy #t)
                                     (map widget-alist-convert-option options))
                             other)
                       (list other))))
        (parameterize ((*widget-alist-value-type* value-type))
          (widget-put widget ':args args))
        widget))

    (define (widget-alist-convert-option option)
      ;; GNU Emacs's `widget-alist-convert-option`: "Convert a single
      ;; alist option."
      ;;--------------------------------------------------------------
      (let ((key-type #f) (value-type #f))
        (if (or (pair? option) (null? option))
            (let ((key (nth 0 option)))
              (set! value-type (nth 1 option))
              (set! key-type (if (or (pair? key) (null? key))
                                 key
                                 (list 'const key))))
            (begin
              (set! key-type (list 'const option))
              (set! value-type (*widget-alist-value-type*))))
        (list 'cons ':format "Key: %v" key-type value-type)))

    (define (widget-alist-default-get widget)
      ;; GNU Emacs's `widget-alist-default-get`: "Return the default
      ;; value for WIDGET, an alist widget. ..."
      ;;--------------------------------------------------------------
      (widget-apply widget ':value-to-external
                    (cond ((widget-member widget ':value)
                           (widget-get widget ':value))
                          ((widget-get widget ':options)
                           (mapcar widget-default-get
                                   ;; Last one is the editable-list part,
                                   ;; and we don't want those showing up
                                   ;; as part of the default value.
                                   ;; (Bug#63290)
                                   (butlast (widget-get widget ':args))))
                          (else #f))))

    ;;----------------------------------------------------------------
    ;; The `choice' and `radio' Widgets
    ;;----------------------------------------------------------------

    (define-widget 'choice 'menu-choice
      "A union of several sexp types.

If one of the choices of a choice widget has an :inline t property,
then the choice widget can act as an inline widget on its own if the
current choice is inline."
      ':tag "Choice"
      ':format "%{%t%}: %[Value Menu%] %v"
      ':button-prefix 'widget-push-button-prefix
      ':button-suffix 'widget-push-button-suffix
      ':prompt-value 'widget-choice-prompt-value
      ':inline-bubbles-p 'widget-choice-inline-bubbles-p)

    (define (widget-choice-prompt-value widget prompt value unbound)
      ;; GNU Emacs's `widget-choice-prompt-value`: "Make a choice."
      ;;--------------------------------------------------------------
      (let* ((args (widget-get widget ':args))
             (old #f)
             (current #f))
        (parameterize ((*completion-ignore-case* (widget-get widget
                                                             ':case-fold)))
          ;; Find the first arg that matches VALUE.
          (let loop ((look args))
            (when (pair? look)
              (if (widget-apply (car look) ':match value)
                  (set! old (car look))
                  (loop (cdr look)))))
          ;; Find new choice.
          (set! current
                (cond ((= (length args) 0) #f)
                      ((= (length args) 1) (nth 0 args))
                      ((and (widget-choice-toggle)
                            (= (length args) 2)
                            (memq old args))
                       (nth (if (eq? old (nth 0 args)) 1 0) args))
                      (else
                       (let ((choices '()))
                         (for-each
                          (lambda (c)
                            (set! choices
                                  (cons (cons (widget-apply c ':menu-tag-get)
                                              c)
                                        choices)))
                          args)
                         (let ((val (completing-read prompt choices #f #t)))
                           (if (string? val)
                               (let ((try (try-completion val choices)))
                                 (when (string? try)
                                   (set! val try))
                                 (cdr (assoc val choices)))
                               #f))))))
          (if current
              (widget-prompt-value current prompt #f #t)
              value))))

    (define (widget-choice-inline-bubbles-p widget)
      ;; GNU Emacs's `widget-choice-inline-bubbles-p`: "Non-nil if the
      ;; choice WIDGET has at least one choice that is inline. ..."
      ;;--------------------------------------------------------------
      (let ((found #f))
        (let loop ((args (widget-get widget ':args)))
          (when (and (pair? args) (not found))
            (set! found (widget-get (car args) ':inline))
            (unless found (loop (cdr args)))))
        found))

    (define-widget 'radio 'radio-button-choice
      "A union of several sexp types."
      ':tag "Choice"
      ':format "%{%t%}:\n%v"
      ':prompt-value 'widget-choice-prompt-value)

    (define-widget 'repeat 'editable-list
      "A variable length homogeneous list."
      ':tag "Repeat"
      ':format "%{%t%}:\n%v%i\n")

    (define-widget 'set 'checklist
      "A list of members from a fixed set."
      ':tag "Set"
      ':format "%{%t%}:\n%v")

    (define-widget 'boolean 'toggle
      "To be nil or non-nil, that is the question."
      ':tag "Boolean"
      ':prompt-value 'widget-boolean-prompt-value
      ':button-prefix 'widget-push-button-prefix
      ':button-suffix 'widget-push-button-suffix
      ':format "%{%t%}: %[Toggle%]  %v\n"
      ':match (lambda (widget value) #t)
      ':on "on (non-nil)"
      ':off "off (nil)")

    (define (widget-boolean-prompt-value widget prompt value unbound)
      ;; GNU Emacs's `widget-boolean-prompt-value`: "Toggle a boolean.
      ;; Say what \"y\" means. ..."
      ;;--------------------------------------------------------------
      (y-or-n-p (concat (replace-regexp-in-string ": ?\\'" "" prompt)
                        " true: ")))

    ;;----------------------------------------------------------------
    ;; The `color' Widget
    ;;----------------------------------------------------------------

    (define-widget 'color 'editable-field
      "Choose a color name (with sample)."
      ':format "%{%t%}: %v (%{sample%})\n"
      ':value-create 'widget-color-value-create
      ;; Emacs computes the size from `defined-colors'; there is no
      ;; color-name registry here, so it is the same 20 columns its
      ;; longest standard name gives.
      ':size 20
      ':tag "Color"
      ':value "black"
      ':completions #f
      ':sample-face-get 'widget-color-sample-face-get
      ':notify 'widget-color-notify
      ':match 'widget-color-match
      ':validate 'widget-color-validate
      ':action 'widget-color-action)

    (define (widget-color-value-create widget)
      ;; GNU Emacs's `widget-color-value-create`.
      ;;--------------------------------------------------------------
      (widget-field-value-create widget)
      (widget-insert " ")
      (widget-create-child-and-convert
       widget 'push-button
       ':tag " Choose " ':action 'widget-color--choose-action)
      (widget-insert " "))

    (define (widget-color--choose-action widget . args)
      ;; GNU Emacs's `widget-color--choose-action`: "Require facemenu.
      ;; ..." `facemenu.el` and `list-colors-display` are not ported.
      ;;--------------------------------------------------------------
      (error "list-colors-display is not ported"))

    (define (widget-color-sample-face-get widget)
      ;; GNU Emacs's `widget-color-sample-face-get`.
      ;;--------------------------------------------------------------
      (let* ((value (guard (e (else (widget-get widget ':value)))
                      (widget-value widget))))
        (if (%widget-color-defined-p value)
            (list (cons 'foreground-color value))
            'default)))

    (define (widget-color-action widget . args)
      ;; GNU Emacs's `widget-color-action`: "Prompt for a color."
      ;;
      ;; `facemenu-read-color` is not ported. The colour is read with
      ;; the ordinary prompt, which is the same user-visible step: a
      ;; name typed at the minibuffer.
      ;;--------------------------------------------------------------
      (let* ((event (if (pair? args) (car args) #f))
             (tag (widget-apply widget ':menu-tag-get))
             (prompt (concat tag ": "))
             (answer (read-from-minibuffer prompt (widget-value widget))))
        (unless (= (string-length answer) 0)
          (widget-value-set widget answer)
          (widget-setup)
          (widget-apply widget ':notify widget event))))

    (define (widget-color-notify widget child . args)
      ;; GNU Emacs's `widget-color-notify`: "Update the sample, and
      ;; notify the parent."
      ;;--------------------------------------------------------------
      (overlay-put (widget-get widget ':sample-overlay)
                   'face (widget-apply widget ':sample-face-get))
      (widget-default-notify widget child (if (pair? args) (car args) #f)))

    (define (%widget-color-defined-p value)
      ;; Emacs's `color-defined-p`; the tree has no colour-name
      ;; registry, so a non-empty name is accepted. A named departure:
      ;; an unknown name is taken and the display decides.
      ;;--------------------------------------------------------------
      (and (string? value) (> (string-length value) 0)))

    (define (widget-color-match widget value)
      ;; GNU Emacs's `widget-color-match`: "Non-nil if VALUE is a
      ;; defined color or a RGB hex string."
      ;;--------------------------------------------------------------
      (and (string? value)
           (or (%widget-color-defined-p value)
               (and (string-match "^#\\(?:[[:xdigit:]]\\{3\\}\\)\\{1,4\\}$"
                                  value)
                    #t)
               ;; TTYs also allow unspecified-fg / unspecified-bg as
               ;; color values even though they are technically not
               ;; colors.
               (and (string-match "^unspecified-\\(?:fg\\|bg\\)$" value)
                    #t))))

    (define (widget-color-validate widget)
      ;; GNU Emacs's `widget-color-validate`: "Check that WIDGET's value
      ;; is a valid color."
      ;;--------------------------------------------------------------
      (let ((value (widget-value widget)))
        (unless (widget-color-match widget value)
          (widget-put widget ':error (format #f "Invalid color: ~s" value))
          widget)))

    ;;----------------------------------------------------------------
    ;; The Help Echo
    ;;----------------------------------------------------------------

    (define (widget-echo-help pos)
      ;; GNU Emacs's `widget-echo-help`: "Display help-echo text for
      ;; widget at POS."
      ;;
      ;; A function-valued help-echo is called with the widget; its
      ;; answer is then Emacs's `(eval help-echo t)', which here is a
      ;; thunk called when it is a procedure (`%widget-eval`).
      ;;--------------------------------------------------------------
      (let* ((widget (widget-at pos))
             (help-echo (and widget (widget-get widget ':help-echo))))
        (if (procedure? help-echo)
            (set! help-echo (help-echo widget)))
        (if help-echo
            (message "~a" (%widget-eval help-echo)))))

    (define widget-sublist seq-subseq)
    ;; ^ GNU Emacs's
    ;; `(define-obsolete-function-alias 'widget-sublist #'seq-subseq
    ;; "28.1")'.

    (define widget-visibility-value-create widget-toggle-value-create)
    ;; ^ GNU Emacs's
    ;; `(define-obsolete-function-alias 'widget-visibility-value-create
    ;; #'widget-toggle-value-create "29.1")'.

    ;;----------------------------------------------------------------
    ;; Buffer predicates
    ;;----------------------------------------------------------------

    (define-widget 'buffer-predicate 'lazy
      "A buffer predicate for the condition argument of `buffer-match-p'."
      ':tag "Buffer predicate"
      ':type '(choice (const :tag "All buffers" #t)
                      (const :tag "No buffers" #f)
                      (regexp :tag "Buffer name regexp")
                      (function :tag "Predicate function")
                      (cons :tag "Derived mode"
                            (const derived-mode)
                            (choice
                             (symbol :tag "Single mode" derived-mode)
                             (repeat :tag "List of modes"
                                     (symbol derived-mode))))
                      (cons :tag "Major mode"
                            (const major-mode)
                            (symbol major-mode))
                      (cons :tag "Category"
                            (const category)
                            (symbol category))
                      (cons :tag "This command"
                            (const this-command)
                            (symbol this-command))
                      (cons :tag "Not"
                            (const not)
                            (list (buffer-predicate :tag "not-condition")))
                      (cons :tag "Or"
                            (const or)
                            (repeat :tag "List of or-conditions"
                                    buffer-predicate))
                      (cons :tag "And"
                            (const and)
                            (repeat :tag "List of and-conditions"
                                    buffer-predicate))))

    ;;----------------------------------------------------------------
    ;; The method registry
    ;;----------------------------------------------------------------
    ;;
    ;; Every method symbol the widget types above name is recorded
    ;; here, which is what `widget-apply` resolves through. Emacs needs
    ;; no table because a symbol is `funcall`able there; this library's
    ;; header says why this tree does.

    (for-each
     (lambda (entry)
       (widget-register-function! (car entry) (cdr entry)))
     (list
      (cons 'identity identity)
      (cons 'ignore ignore)
      (cons 'widget-default-completions widget-default-completions)
      (cons 'widget-default-create widget-default-create)
      (cons 'widget-default-format-handler widget-default-format-handler)
      (cons 'widget-default-button-face-get widget-default-button-face-get)
      (cons 'widget-default-mouse-face-get widget-default-mouse-face-get)
      (cons 'widget-default-sample-face-get widget-default-sample-face-get)
      (cons 'widget-default-delete widget-default-delete)
      (cons 'widget-default-value-set widget-default-value-set)
      (cons 'widget-default-value-inline widget-default-value-inline)
      (cons 'widget-default-default-get widget-default-default-get)
      (cons 'widget-default-menu-tag-get widget-default-menu-tag-get)
      (cons 'widget-default-active widget-default-active)
      (cons 'widget-default-deactivate widget-default-deactivate)
      (cons 'widget-default-action widget-default-action)
      (cons 'widget-default-notify widget-default-notify)
      (cons 'widget-default-prompt-value widget-default-prompt-value)
      (cons 'widget-specify-active widget-specify-active)
      (cons 'widget-value-convert-widget widget-value-convert-widget)
      (cons 'widget-types-convert-widget widget-types-convert-widget)
      (cons 'widget-types-copy widget-types-copy)
      (cons 'widget-value-value-get widget-value-value-get)
      (cons 'widget-item-value-create widget-item-value-create)
      (cons 'widget-item-match widget-item-match)
      (cons 'widget-item-match-inline widget-item-match-inline)
      (cons 'widget-item-action widget-item-action)
      (cons 'widget-push-button-value-create widget-push-button-value-create)
      (cons 'widget-parent-action widget-parent-action)
      (cons 'widget-push-button-prefix widget-push-button-prefix)
      (cons 'widget-push-button-suffix widget-push-button-suffix)
      (cons 'widget-link-prefix widget-link-prefix)
      (cons 'widget-link-suffix widget-link-suffix)
      (cons 'widget-info-link-action widget-info-link-action)
      (cons 'widget-url-link-action widget-url-link-action)
      (cons 'widget-function-link-action widget-function-link-action)
      (cons 'widget-variable-link-action widget-variable-link-action)
      (cons 'widget-face-link-action widget-face-link-action)
      (cons 'widget-file-link-action widget-file-link-action)
      (cons 'widget-emacs-library-link-action
            widget-emacs-library-link-action)
      (cons 'widget-emacs-commentary-link-action
            widget-emacs-commentary-link-action)
      (cons 'widget-children-value-delete widget-children-value-delete)
      (cons 'widget-children-validate widget-children-validate)
      (cons 'widget-child-value-get widget-child-value-get)
      (cons 'widget-child-value-inline widget-child-value-inline)
      (cons 'widget-child-validate widget-child-validate)
      (cons 'widget-type-value-create widget-type-value-create)
      (cons 'widget-type-default-get widget-type-default-get)
      (cons 'widget-type-match widget-type-match)
      (cons 'widget-field-prompt-internal widget-field-prompt-internal)
      (cons 'widget-field-prompt-value widget-field-prompt-value)
      (cons 'widget-field-action widget-field-action)
      (cons 'widget-field-validate widget-field-validate)
      (cons 'widget-field-value-create widget-field-value-create)
      (cons 'widget-field-value-set widget-field-value-set)
      (cons 'widget-field-value-delete widget-field-value-delete)
      (cons 'widget-field-value-get widget-field-value-get)
      (cons 'widget-field-match widget-field-match)
      (cons 'widget-choice-value-create widget-choice-value-create)
      (cons 'widget-choice-default-get widget-choice-default-get)
      (cons 'widget-choice-mouse-down-action widget-choice-mouse-down-action)
      (cons 'widget-choice-action widget-choice-action)
      (cons 'widget-choice-validate widget-choice-validate)
      (cons 'widget-choice-match widget-choice-match)
      (cons 'widget-choice-match-inline widget-choice-match-inline)
      (cons 'widget-toggle-value-create widget-toggle-value-create)
      (cons 'widget-toggle-action widget-toggle-action)
      (cons 'widget-checkbox-action widget-checkbox-action)
      (cons 'widget-checklist-value-create widget-checklist-value-create)
      (cons 'widget-checklist-value-get widget-checklist-value-get)
      (cons 'widget-checklist-validate widget-checklist-validate)
      (cons 'widget-checklist-match widget-checklist-match)
      (cons 'widget-checklist-match-inline widget-checklist-match-inline)
      (cons 'widget-radio-button-notify widget-radio-button-notify)
      (cons 'widget-radio-value-create widget-radio-value-create)
      (cons 'widget-radio-value-get widget-radio-value-get)
      (cons 'widget-radio-value-inline widget-radio-value-inline)
      (cons 'widget-radio-value-set widget-radio-value-set)
      (cons 'widget-radio-validate widget-radio-validate)
      (cons 'widget-radio-action widget-radio-action)
      (cons 'widget-insert-button-action widget-insert-button-action)
      (cons 'widget-delete-button-action widget-delete-button-action)
      (cons 'widget-editable-list-format-handler
            widget-editable-list-format-handler)
      (cons 'widget-editable-list-value-create
            widget-editable-list-value-create)
      (cons 'widget-editable-list-value-get widget-editable-list-value-get)
      (cons 'widget-editable-list-match widget-editable-list-match)
      (cons 'widget-editable-list-match-inline
            widget-editable-list-match-inline)
      (cons 'widget-editable-list-insert-before
            widget-editable-list-insert-before)
      (cons 'widget-editable-list-delete-at widget-editable-list-delete-at)
      (cons 'widget-editable-list-entry-create
            widget-editable-list-entry-create)
      (cons 'widget-group-value-create widget-group-value-create)
      (cons 'widget-group-default-get widget-group-default-get)
      (cons 'widget-group-match widget-group-match)
      (cons 'widget-group-match-inline widget-group-match-inline)
      (cons 'widget-documentation-link-action widget-documentation-link-action)
      (cons 'widget-documentation-string-value-create
            widget-documentation-string-value-create)
      (cons 'widget-documentation-string-action
            widget-documentation-string-action)
      (cons 'widget-const-prompt-value widget-const-prompt-value)
      (cons 'widget-regexp-match widget-regexp-match)
      (cons 'widget-regexp-validate widget-regexp-validate)
      (cons 'widget-file-prompt-value widget-file-prompt-value)
      (cons 'widget-symbol-prompt-internal widget-symbol-prompt-internal)
      (cons 'widget-key-sequence-validate widget-key-sequence-validate)
      (cons 'widget-key-sequence-value-to-internal
            widget-key-sequence-value-to-internal)
      (cons 'widget-key-sequence-value-to-external
            widget-key-sequence-value-to-external)
      (cons 'widget-key-valid-p widget-key-valid-p)
      (cons 'widget-key-validate widget-key-validate)
      (cons 'widget-sexp-value-to-internal widget-sexp-value-to-internal)
      (cons 'widget-sexp-validate widget-sexp-validate)
      (cons 'widget-sexp-prompt-value widget-sexp-prompt-value)
      (cons 'widget-restricted-sexp-match widget-restricted-sexp-match)
      (cons 'widget-character-notify widget-character-notify)
      (cons 'widget-list-default-get widget-list-default-get)
      (cons 'widget-vector-match widget-vector-match)
      (cons 'widget-cons-match widget-cons-match)
      (cons 'widget-single-or-list-to-internal
            widget-single-or-list-to-internal)
      (cons 'widget-plist-convert-widget widget-plist-convert-widget)
      (cons 'widget-alist-convert-widget widget-alist-convert-widget)
      (cons 'widget-alist-default-get widget-alist-default-get)
      (cons 'widget-choice-prompt-value widget-choice-prompt-value)
      (cons 'widget-choice-inline-bubbles-p widget-choice-inline-bubbles-p)
      (cons 'widget-boolean-prompt-value widget-boolean-prompt-value)
      (cons 'widget-color-value-create widget-color-value-create)
      (cons 'widget-color-sample-face-get widget-color-sample-face-get)
      (cons 'widget-color-notify widget-color-notify)
      (cons 'widget-color-match widget-color-match)
      (cons 'widget-color-validate widget-color-validate)
      (cons 'widget-color-action widget-color-action)
      (cons 'widget-color--choose-action widget-color--choose-action)))

    ;; **The `completion--styles-type' converter** (`minibuffer.el:1217')
    ;; is `(schemacs minibuffer)`'s and reaches the widget machinery
    ;; through the two seams that library declares - see its comment.
    (widget-register-function! 'completion--update-styles-options
                               completion--update-styles-options)
    (*widget-put-function* widget-put)
    (*widget-convert-function* widget-convert)

    ))
