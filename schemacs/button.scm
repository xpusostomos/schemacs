(define-library (schemacs button)
  ;; GNU Emacs's `lisp/button.el'. The text-property buttons built by
  ;; `buttonize-region' and the button *types* are here, the type system
  ;; included: `define-button-type`, its `category` symbols, and the
  ;; overlay and text-property constructors (`make-button`,
  ;; `insert-button`, `make-text-button`, `insert-text-button`) - which
  ;; is what `help-mode`'s xref buttons are made with.
  ;;
  ;; Not carried, each with what it waits for:
  ;;
  ;;   * `button--describe` / `button-describe` - they print a button
  ;;     into `*Help*`, and `help-buffer`/`with-help-window` are
  ;;     `help.scm`'s, which is above this library. (`forward-button`'s
  ;;     DISPLAY-MESSAGE still works: `button--help-echo` substitutes
  ;;     through the seam `help.scm` installs.)
  ;;   * the touchscreen arms of `push-button` and `button-buffer-map` -
  ;;     no touch event exists in either front end.
  ;;
  ;; The buttons are text-property buttons: the property plist is the
  ;; C's, including `category` (which is what `button-at' tests for and
  ;; what makes a property lookup inherit the type's properties), and
  ;; the `button` property is a fresh one-object list per button so that
  ;; a property-change walk can find its boundaries.

  (import
    (scheme base)
    ;; `make-symbol` is the uninterned category symbol and
    ;; `current-module` is the module `button--help-echo` evaluates a
    ;; help form in.
    (only (guile) make-symbol current-module)
    ;; `eval` is a button's help-echo *form* when it is not a function
    ;; (`button--help-echo`); the module it evaluates in is the current
    ;; one, as `show-help-echo` does with the same value.
    (scheme eval)
    (only (schemacs faces) defface)
    (only (schemacs keymap) make-sparse-keymap define-key set-keymap-parent)
    (only (schemacs command)
          define-command *last-command-event*
          current-prefix-arg uarg->integer)
    ;; `button-mode` is a minor mode; the macro is here for its keymap
    ;; and its command, as Emacs has it.
    (only (schemacs core easy-mmode) define-minor-mode)
    ;; The type system's symbol properties, the property-list readers a
    ;; type's defaults are inherited through, and the string helpers the
    ;; text-button constructors use. `plist-member` is intervals.c's
    ;; here; `plist-get` and `copy-sequence` are fns.c's.
    (only (schemacs symbol-props) get put symbol-plist)
    (only (schemacs intervals) plist-member)
    (only (schemacs fns) plist-get copy-sequence substring-no-properties)
    ;; `button--help-echo` substitutes command keys through the same
    ;; helper `show-help-echo` uses.
    (only (schemacs keyboard) help-echo-substitute-command-keys)
    (only (schemacs buffer)
          current-buffer with-current-buffer bufferp
          make-overlay overlayp overlay-start overlay-end overlay-get
          overlay-put delete-overlay overlays-in)
    (only (schemacs editfns)
          point point-min point-max goto-char save-excursion propertize
          save-restriction widen insert buffer-substring-no-properties
          message)
    (only (schemacs textprop)
          get-text-property get-char-property next-single-property-change
          previous-single-property-change
          next-single-char-property-change previous-single-char-property-change
          add-text-properties
          remove-text-properties put-text-property add-face-text-property)
    (only (schemacs marker) markerp marker-position copy-marker marker-buffer)
    (only (schemacs subr) event-start posn-window posn-string posn-point kbd
          ignore user-error)
    (only (schemacs window) display-buffer save-selected-window)
    (only (schemacs frame) select-window selected-window window-buffer
          recenter))

  (export button-map button-buffer-map button-mode
          define-button-type button-category-symbol
          button-type-put button-type-get button-type-subtype-p
          button-start button-end button-get button-put button-at
          button-label button-type button-has-type-p
          button-activate push-button
          make-button insert-button make-text-button insert-text-button
          next-button previous-button forward-button backward-button
          buttonize buttonize-region unbuttonize-region
          button--properties button--area-button-p button--help-echo)

  (begin

    (defface 'button '((t (:inherit link)))
      "Default face used for buttons.")

    (define button-buffer-map (make-sparse-keymap "Button buffer"))
    (define button-map (make-sparse-keymap "Button"))
    (set-keymap-parent button-map button-buffer-map)

    ;;----------------------------------------------------------------
    ;; Button types (`button.el:96'-`:181')
    ;;----------------------------------------------------------------

    ;; Default properties for buttons (`button.el:96'-`:112').
    (put 'default-button 'face 'button)
    (put 'default-button 'mouse-face 'highlight)
    (put 'default-button 'keymap button-map)
    (put 'default-button 'type 'button)
    ;; "`action' may be either a function to call, or a marker to go to."
    (put 'default-button 'action ignore)
    (put 'default-button 'help-echo "mouse-2, RET: Push this button")
    ;; "Make overlay buttons go away if their underlying text is deleted."
    (put 'default-button 'evaporate #t)
    ;; "Prevent insertions adjacent to text-property buttons from
    ;; inheriting their properties."
    (put 'default-button 'rear-nonsticky #t)

    ;; A `category-symbol' property for the default button type.
    (put 'button 'button-category-symbol 'default-button)

    (define (button-category-symbol type)
      ;; GNU Emacs's `button-category-symbol': "Return the symbol used by
      ;; `button-type' TYPE to store properties. Buttons inherit them by
      ;; setting their `category' property to that symbol."
      ;;--------------------------------------------------------------
      (or (get type 'button-category-symbol)
          (error "Unknown button type `~a'" type)))

    (define (define-button-type name . properties)
      ;; GNU Emacs's `define-button-type': "Define a `button type' called
      ;; NAME (a symbol). ... In addition, the keyword argument
      ;; :supertype may be used to specify a `button-type' from which
      ;; NAME inherits its default property values (however, the
      ;; inheritance happens only when NAME is defined; subsequent
      ;; changes to a supertype are not reflected in its subtypes)."
      ;;
      ;; The properties live on an *uninterned* symbol made from NAME -
      ;; Emacs's `(make-symbol (concat (symbol-name name) "-button"))' -
      ;; so that a type's name and its storage cannot collide with a
      ;; user's symbol. The copy is one level: `symbol-plist` answers a
      ;; fresh list, so a later change to the supertype is not seen.
      ;;--------------------------------------------------------------
      (let* ((catsym (make-symbol
                      (string-append (symbol->string name) "-button")))
             (super (or (plist-get properties 'supertype)
                        (plist-get properties ':supertype)
                        'button))
             (super-catsym (button-category-symbol super)))
        ;; "Provide a link so that it's easy to find the real symbol."
        (put name 'button-category-symbol catsym)
        ;; "Initialize NAME's properties using the global defaults."
        (let loop ((ps (symbol-plist super-catsym)))
          (when (and (pair? ps) (pair? (cdr ps)))
            (put catsym (car ps) (cadr ps))
            (loop (cddr ps))))
        ;; "Add NAME as the `type' property, which will then be returned
        ;; as the type property of individual buttons."
        (put catsym 'type name)
        ;; Add the properties in PROPERTIES to the real symbol.
        (let loop ((ps properties))
          (when (and (pair? ps) (pair? (cdr ps)))
            (let ((prop (car ps)))
              (put catsym
                   (if (eq? prop ':supertype) 'supertype prop)
                   (cadr ps)))
            (loop (cddr ps))))
        ;; "Make sure there's a `supertype' property."
        (unless (get catsym 'supertype)
          (put catsym 'supertype 'button))
        name))

    (define (button-type-put type prop val)
      ;; GNU Emacs's `button-type-put': "Set the `button-type' TYPE's
      ;; PROP property to VAL."
      ;;--------------------------------------------------------------
      (put (button-category-symbol type) prop val))

    (define (button-type-get type prop)
      ;; GNU Emacs's `button-type-get': "Get the property of
      ;; `button-type' TYPE named PROP."
      ;;--------------------------------------------------------------
      (get (button-category-symbol type) prop))

    (define (button-type-subtype-p type supertype)
      ;; GNU Emacs's `button-type-subtype-p': "Return non-nil if
      ;; `button-type' TYPE is a subtype of SUPERTYPE."
      ;;--------------------------------------------------------------
      (or (eq? type supertype)
          (and type
               (button-type-subtype-p (button-type-get type 'supertype)
                                      supertype))))

    (define (button--area-button-p b)
      "Return non-nil if BUTTON is an area button.
Such area buttons are used for buttons in the mode-line and header-line."
      ;; `button.el:290'.
      (and (pair? b) (string? (car b)) #t))

    (define (button--area-button-string b)
      "Return area button BUTTON's button-string."
      ;; `button.el:295': `(defalias 'button--area-button-string #'car)'.
      (car b))

    (define (button--properties callback data help-echo)
      ;; `button.el:654'.
      ;;--------------------------------------------------------------
      (append
       (list 'font-lock-face 'button
             'mouse-face 'highlight
             'button #t
             'follow-link #t
             'category #t
             'button-data data
             'keymap button-map
             'action callback)
       (if help-echo
           (list 'help-echo help-echo
                 ;; Record that button.el is responsible for this property.
                 'help-echo-button #t)
           '())))

    (define (button-start button)
      "Return the position at which BUTTON starts.

This function only works when BUTTON is in the current buffer."
      ;; `button.el:185'.
      ;;--------------------------------------------------------------
      (if (overlayp button)
          (overlay-start button)
          ;; Must be a text-property button. **A text button is a
          ;; *marker*** (`button-at` answers one), and markers do no
          ;; arithmetic here - Elisp's `(1+ button)` is `marker-position`
          ;; first.
          (or (previous-single-property-change
               (+ (if (markerp button) (marker-position button) button) 1)
               'button)
              (point-min))))

    (define (button-end button)
      "Return the position at which BUTTON ends.

This function only works when BUTTON is in the current buffer."
      ;; `button.el:195'.
      ;;--------------------------------------------------------------
      (if (overlayp button)
          (overlay-end button)
          ;; Must be a text-property button.
          (or (next-single-property-change button 'button)
              (point-max))))

    (define (button-get button prop)
      "Get the property of button BUTTON named PROP.

This function only works when BUTTON is in the current buffer."
      ;; `button.el:205'.
      ;;--------------------------------------------------------------
      (cond ((overlayp button) (overlay-get button prop))
            ((button--area-button-p button)
             (get-text-property (cdr button) prop
                                (button--area-button-string button)))
            ((markerp button)
             (get-text-property button prop (marker-buffer button)))
            (else                       ; must be a text-property button
             (get-text-property button prop))))

    (define (button-put button prop val)
      "Set BUTTON's PROP property to VAL.

This function only works when BUTTON is in the current buffer."
      ;; `button.el:219'.  A `type' is stored as the `category' property,
      ;; which is what overlay and text-property buttons inherit through.
      ;;--------------------------------------------------------------
      (cond ((memq prop '(type :type))
             (set! prop 'category)
             (set! val (button-category-symbol val)))
            ((eq? prop 'category)
             ;; Disallow updating the `category' property directly.
             (error "Button `category' property may not be set directly")))
      (cond ((overlayp button) (overlay-put button prop val))
            ((button--area-button-p button)
             (let ((string (button--area-button-string button)))
               (put-text-property 0 (string-length string) prop val string)))
            (else                       ; must be a text-property button
             (put-text-property
              (or (previous-single-property-change
                   (+ (if (markerp button) (marker-position button) button) 1)
                   'button)
                  (point-min))
              (or (next-single-property-change button 'button)
                  (point-max))
              prop val))))

    (define (button-at pos)
      "Return the button at position POS in the current buffer, or nil.
If the button at POS is a text property button, the return value
is a marker pointing to POS."
      ;; `button.el:414'.
      ;;--------------------------------------------------------------
      (let ((button (get-char-property pos 'button)))
        (and button (get-char-property pos 'category)
             (if (overlayp button)
                 button
                 ;; Must be a text-property button; return a marker
                 ;; pointing to it.
                 (copy-marker pos #t)))))

    (define (button-activate button . rest)
      "Call BUTTON's `action' property.
If USE-MOUSE-ACTION is non-nil, invoke the button's `mouse-action'
property instead of `action'; if the button has no `mouse-action',
the value of `action' is used instead."
      ;; `button.el:247'.
      ;;--------------------------------------------------------------
      (let* ((use-mouse-action (and (pair? rest) (car rest)))
             (action (or (and use-mouse-action
                              (button-get button 'mouse-action))
                         (button-get button 'action)))
             (data (button-get button 'button-data)))
        (if (markerp action)
            (save-selected-window
              (select-window (display-buffer (marker-buffer action)))
              (goto-char action)
              (recenter 0))
            (action (or data button)))))

    (define (button-label button)
      ;; GNU Emacs's `button-label': "Return BUTTON's text label. This
      ;; function only works when BUTTON is in the current buffer."
      ;;--------------------------------------------------------------
      (if (button--area-button-p button)
          (substring-no-properties (button--area-button-string button))
          (buffer-substring-no-properties (button-start button)
                                          (button-end button))))

    (define (button-type button)
      ;; GNU Emacs's `button-type' (a `defsubst'): "Return BUTTON's
      ;; `button-type'."
      ;;--------------------------------------------------------------
      (button-get button 'type))

    (define (button-has-type-p button type)
      ;; GNU Emacs's `button-has-type-p': "Return non-nil if BUTTON has
      ;; `button-type' TYPE, or one of its subtypes."
      ;;--------------------------------------------------------------
      (button-type-subtype-p (button-get button 'type) type))

    ;;----------------------------------------------------------------
    ;; Creating overlay buttons (`button.el:300'-`:337')
    ;;----------------------------------------------------------------

    (define (make-button beg end . properties)
      ;; GNU Emacs's `make-button': "Make a button from BEG to END in the
      ;; current buffer. ... Also see `make-text-button', `insert-button'."
      ;;--------------------------------------------------------------
      (let ((overlay (make-overlay beg end #f #t)))
        (let loop ((ps properties))
          (when (and (pair? ps) (pair? (cdr ps)))
            (button-put overlay (car ps) (cadr ps))
            (loop (cddr ps))))
        ;; "Put a pointer to the button in the overlay, so it's easy to
        ;; get when we don't actually have a reference to the overlay."
        (overlay-put overlay 'button overlay)
        ;; "If the user didn't specify a type, use the default."
        (unless (overlay-get overlay 'category)
          (overlay-put overlay 'category 'default-button))
        ;; "OVERLAY is the button, so return it."
        overlay))

    (define (insert-button label . properties)
      ;; GNU Emacs's `insert-button': "Insert a button with the label
      ;; LABEL. ... Also see `insert-text-button', `make-button'."
      ;;--------------------------------------------------------------
      (let ((from (point)))
        (insert label)
        (apply make-button from (point) properties)))

    ;;----------------------------------------------------------------
    ;; Creating text-property buttons (`button.el:338'-`:411')
    ;;----------------------------------------------------------------

    (define (make-text-button beg end . properties)
      ;; GNU Emacs's `make-text-button': "Make a button from BEG to END in
      ;; the current buffer. ... If the property `button-data' is present,
      ;; it will later be used as the argument for the `action' callback
      ;; function instead of the default argument, which is the button
      ;; itself. BEG can also be a string, in which case a copy of it is
      ;; made into a button and returned. Also see `insert-text-button'."
      ;;--------------------------------------------------------------
      (let ((object #f)
            (type-entry
             (or (plist-member properties 'type)
                 (plist-member properties ':type))))
        ;; "Disallow setting the `category' property directly."
        (when (plist-get properties 'category)
          (error "Button `category' property may not be set directly"))
        (if (not type-entry)
            ;; "The user didn't specify a `type' property, use the
            ;; default."
            (set! properties (cons 'category (cons 'default-button properties)))
            ;; "The user did specify a `type' property. Translate it into
            ;; a `category' property, which is what's actually used by
            ;; text-properties for inheritance."
            (begin
              (set-car! type-entry 'category)
              (set-car! (cdr type-entry)
                        (button-category-symbol (cadr type-entry)))))
        (when (string? beg)
          (set! object (copy-sequence beg))
          (set! beg 0)
          (set! end (string-length object)))
        ;; "Now add all the text properties at once. Each button should
        ;; have a non-eq `button' property so that
        ;; next-single-property-change can detect boundaries reliably."
        (add-text-properties beg end
                             (cons 'button (cons (list #t) properties))
                             object)
        ;; "Return something that can be used to get at the button."
        (or object beg)))

    (define (insert-text-button label . properties)
      ;; GNU Emacs's `insert-text-button': "Insert a button with the label
      ;; LABEL. ... Also see `insert-text-button'." (The C's docstring
      ;; points at itself; it means `make-text-button'.)
      ;;--------------------------------------------------------------
      (let ((from (point)))
        (insert label)
        (apply make-text-button from (point) properties)))

    ;;----------------------------------------------------------------
    ;; Finding buttons in a buffer (`button.el:426'-`:465')
    ;;----------------------------------------------------------------

    (define (next-button pos . rest)
      ;; GNU Emacs's `next-button': "Return the next button after position
      ;; POS in the current buffer. If COUNT-CURRENT is non-nil, count any
      ;; button at POS in the search, instead of starting at the next
      ;; button."
      ;;--------------------------------------------------------------
      (let ((count-current (and (pair? rest) (car rest))))
        (unless count-current
          ;; "Search for the next button boundary."
          (set! pos (next-single-char-property-change pos 'button)))
        (and (< pos (point-max))
             (or (button-at pos)
                 ;; "We must have originally been on a button, and are
                 ;; now in the inter-button space. Recurse to find a
                 ;; button."
                 (next-button pos)))))

    (define (previous-button pos . rest)
      ;; GNU Emacs's `previous-button': "Return the previous button before
      ;; position POS in the current buffer. If COUNT-CURRENT is non-nil,
      ;; count any button at POS in the search, instead of starting at
      ;; the next button."
      ;;--------------------------------------------------------------
      (let ((count-current (and (pair? rest) (car rest)))
            (button (button-at pos)))
        (if button
            (if count-current
                button
                ;; "We started out on a button, so move to its start and
                ;; look for the previous button boundary."
                (begin
                  (set! pos (previous-single-char-property-change
                             (button-start button) 'button))
                  (let ((new-button (button-at pos)))
                    (if new-button
                        ;; "We are in a button again; this can happen if
                        ;; there are adjacent buttons (or at bob)."
                        (unless (= pos (button-start button)) new-button)
                        ;; "We are now in the space between buttons."
                        (previous-button pos)))))
            ;; "We started out in the space between buttons."
            (begin
              (set! pos (previous-single-char-property-change pos 'button))
              (or (button-at pos)
                  (and (> pos (point-min))
                       (previous-button (- pos 1) #t)))))))

    (define-command (push-button . rest)
      "Perform the action specified by a button at location POS.
POS may be either a buffer position or a mouse-event.
POS defaults to point, except when `push-button' is invoked
interactively as the result of a mouse-event, in which case, the
position in the event is used.

If there's no button at POS, do nothing and return nil, otherwise
return t."
      (interactive
       (list (if (integer? (*last-command-event*))
                 (point)
                 (*last-command-event*))))
      ;; `button.el:467'. POS and USE-MOUSE-ACTION are Emacs's
      ;; `&optional', which is this tree's rest parameter: the
      ;; interactive spec supplies only POS, and `button-buffer-map`'s
      ;; RET calls it with none at all.
      ;;--------------------------------------------------------------
      (let ((pos (and (pair? rest) (car rest)))
            (use-mouse-action (and (pair? rest) (pair? (cdr rest))
                                   (cadr rest))))
        (if (and (not (integer? pos))
                 (pair? pos))
            ;; POS is a mouse event; switch to the proper window/buffer.
            (let ((posn (event-start pos)))
              (with-current-buffer (window-buffer (posn-window posn))
                (let* ((str (posn-string posn))
                       (str-button (and str
                                        (get-text-property (cdr str) 'button
                                                           (car str)))))
                  (if str-button
                      ;; mode-line, header-line, or display string event.
                      (button-activate str #t)
                      (push-button (posn-point posn) #t)))))
            ;; POS is just normal position.
            (let ((button (button-at (or pos (point)))))
              (if button
                  (begin
                    (button-activate button use-mouse-action)
                    #t)
                  #f)))))

    (define (button--help-echo button)
      ;; GNU Emacs's `button--help-echo': "Evaluate BUTTON's `help-echo'
      ;; property and return its value. If the result is non-nil, pass it
      ;; through `substitute-command-keys' before returning it, as is
      ;; done for `show-help-function'."
      ;;--------------------------------------------------------------
      (let* ((help (button-get button 'help-echo))
             (help (if (procedure? help)
                       (help (selected-window)
                             (if (overlayp button) button (current-buffer))
                             (button-start button))
                       (eval help (current-module)))))
        (and help (help-echo-substitute-command-keys help))))

    (define-command (forward-button n . rest)
      "Move to the Nth next button, or Nth previous button if N is negative.
If N is 0, move to the start of any button at point.
If WRAP is non-nil, moving past either end of the buffer continues from the
other end.
If DISPLAY-MESSAGE is non-nil, the button's `help-echo' property
is displayed.  Any button with a non-nil `skip' property is
skipped over.

If NO-ERROR, return nil if no further buttons could be found
instead of erroring out.

Returns the button found."
      ;; GNU Emacs's `forward-button' (`button.el:527'). The C's
      ;; `(interactive "p\nd\nd")' hands WRAP and DISPLAY-MESSAGE a
      ;; point marker each - both truthy - which is why an interactive
      ;; TAB wraps and echoes.
      ;;--------------------------------------------------------------
      (interactive "p\nd\nd")
      ;; WRAP, DISPLAY-MESSAGE and NO-ERROR are Emacs's `&optional',
      ;; which is this tree's rest parameter.
      (let* ((wrap (and (pair? rest) (car rest)))
             (display-message (and (pair? rest) (pair? (cdr rest))
                                   (cadr rest)))
             (no-error (and (pair? rest) (pair? (cdr rest))
                            (pair? (cddr rest)) (car (cddr rest))))
             (button #f))
        (if (= n 0)
            ;; "Move to start of current button."
            (if (begin (set! button (button-at (point))) button)
                (goto-char (button-start button)))
            ;; "Move to Nth next button."
            (let ((iterator (if (> n 0) next-button previous-button))
                  (wrap-start (if (> n 0) (point-min) (point-max)))
                  (opoint #f)
                  (fail #f))
              (set! n (abs n))
              ;; "just to start the loop"
              (set! button #t)
              (let loop ()
                (when (and (not fail) (> n 0) button)
                  (set! button (iterator (point)))
                  (when (and (not button) wrap)
                    (set! button (iterator wrap-start #t)))
                  (when button
                    (goto-char (button-start button))
                    ;; "Avoid looping forever (e.g., if all the buttons
                    ;; have the `skip' property)."
                    (cond ((not opoint)
                           (set! opoint (point)))
                          ((= opoint (point))
                           (set! fail #t)))
                    (unless (button-get button 'skip)
                      (set! n (- n 1))))
                  (loop)))))
        (if (not button)
            (if no-error
                #f
                (user-error (if wrap "No buttons!" "No more buttons")))
            (let ((msg (and display-message (button--help-echo button))))
              (when msg
                (message "%s" msg))
              button))))

    (define-command (backward-button n . rest)
      "Move to the Nth previous button, or Nth next button if N is negative.
If N is 0, move to the start of any button at point.
If WRAP is non-nil, moving past either end of the buffer continues from the
other end.
If DISPLAY-MESSAGE is non-nil, the button's `help-echo' property
is displayed.  Any button with a non-nil `skip' property is
skipped over.

If NO-ERROR, return nil if no further buttons could be found
instead of erroring out.

Returns the button found."
      ;; GNU Emacs's `backward-button' (`button.el:574').
      ;;--------------------------------------------------------------
      (interactive "p\nd\nd")
      (apply forward-button (- n) rest))

    (define (buttonize string callback . rest)
      "Make STRING into a button and return it.
When clicked, CALLBACK will be called with the DATA as the
function argument.  If DATA isn't present (or is nil), the button
itself will be used instead as the function argument."
      ;; `button.el:638'.
      ;;--------------------------------------------------------------
      ;;
      ;; The C's `(let ((string (apply #'propertize string ...))) ...)`:
      ;; `propertize` answers a *new* string, and that one is what comes
      ;; back - the first version discarded it and returned the
      ;; unpropertized argument.
      ;;--------------------------------------------------------------
      (let* ((data (and (pair? rest) (car rest)))
             (help-echo (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (string (apply propertize string
                            (button--properties callback data help-echo))))
        ;; "Add the face to the end so that it can be overridden."
        (add-face-text-property 0 (string-length string) 'button #t string)
        string))

    (define (buttonize-region start end callback . rest)
      "Make the region between START and END into a button.
When clicked, CALLBACK will be called with the DATA as the
function argument.  If DATA isn't present (or is nil), the button
itself will be used instead as the function argument."
      ;; `button.el:669'.
      ;;--------------------------------------------------------------
      (let ((data (and (pair? rest) (car rest)))
            (help-echo (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        ;; This tree's `add-text-properties` takes the plist as one
        ;; list, where Emacs takes it as &rest arguments.
        (add-text-properties start end
                             (button--properties callback data help-echo))
        (add-face-text-property start end 'button #t)))

    (define (unbuttonize-region start end)
      "Remove all the buttons between START and END.
This removes both text-property and overlay based buttons."
      ;; `button.el:681'.
      ;;--------------------------------------------------------------
      (for-each (lambda (o)
                  (when (overlay-get o 'button)
                    (delete-overlay o)))
                (overlays-in start end))
      (remove-text-properties
       start end
       (append
        (button--properties #f #f #f)
        ;; Only remove help-echo if it was added by button.el.
        (if (get-text-property start 'help-echo-button)
            (list 'help-echo #f 'help-echo-button #f)
            '())))
      (add-face-text-property start end 'button #f))

    ;; The keys come after the commands, a binding being a value.
    (define-key button-map (kbd "RET") push-button)
    (define-key button-map (vector 'mouse-2) push-button)
    (define-key button-map (vector 'follow-link) 'mouse-face)
    ;; "You'd think that for keymaps coming from text-properties on the
    ;; mode-line or header-line, the `mode-line' or `header-line' prefix
    ;; shouldn't be necessary!" (`button.el:74'-`:78'). The touchscreen
    ;; bindings below them are not carried - no front end makes the
    ;; event (the file header names it).
    (define-key button-map (kbd "<mode-line> <mouse-2>") push-button)
    (define-key button-map (kbd "<header-line> <mouse-2>") push-button)
    ;; `button-buffer-map`'s keys (`button.el:58'-`:62'): TAB moves
    ;; between buttons. Emacs binds `ESC TAB` as well as `backtab`, and
    ;; `backtab` is the same move.
    (define-key button-buffer-map (kbd "TAB") forward-button)
    (define-key button-buffer-map (kbd "ESC TAB") backward-button)
    (define-key button-buffer-map (kbd "<backtab>") backward-button)

    ;; `button-mode` (`button.el:82'-`:94'). Its body reads the mode's
    ;; own state through the getter `define-minor-mode` generated for
    ;; it; disabling the mode removes every button in the buffer.
    (define-minor-mode button-mode
      "A minor mode for navigating to buttons with the TAB key.

Disabling the mode will remove all buttons in the current buffer."
      :keymap button-buffer-map
      (when (not (button-mode-variable))
        (save-excursion
          (save-restriction
            (widen)
            (unbuttonize-region (point-min) (point-max))))))
    ))
