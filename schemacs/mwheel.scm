;;; mwheel.scm -- mouse wheel support, a port of lisp/mwheel.el.
;;;
;;; GNU Emacs's file, in its order and under its names. The wheel is a
;;; display event: a Gtk scroll-event becomes `(wheel-up POSN)' or
;;; `(wheel-down POSN N)' (`keyboard.c''s WHEEL_EVENT), and the bindings
;;; this file installs are what turn it into `mwheel-scroll'.
;;;
;;; Two departures, both named where they are made:
;;;
;;;   * `mwheel-scroll' does not carry the `condition-case' loops that
;;;     scroll to the buffer's end when `scroll-up' signals at the
;;;     boundary. This tree's `scroll-up'/`scroll-down' (`scroll-bar.scm')
;;;     do not signal `end-of-buffer'/`beginning-of-buffer' - they return
;;;     a status the two commands report - so a loop would never end.
;;;     Scrolling therefore stops at the boundary and says so, as it does
;;;     for `C-v', instead of scrolling line by line to the very end.
;;;   * `mouse-wheel--get-scroll-window''s `mouse-wheel-frame' arm is not
;;;     carried: nothing in this tree sets that frame parameter, and the
;;;     arm needs `window-edges'' four-argument pixel form.
;;-------------------------------------------------------------
(define-library (schemacs mwheel)
  (import
   (scheme base)
   (scheme char)
   (only (guile) 1+ inexact->exact)
   (only (schemacs custom) define-custom)
   (only (schemacs core easy-mmode) define-minor-mode)
   (only (schemacs core byte-run)
         define-obsolete-function-alias make-obsolete-variable
         define-obsolete-variable-alias)
   (only (schemacs subr)
         event-start event-end posn-window event-click-count event-line-count
         add-hook remove-hook)
   (only (schemacs character) event-modifiers event-basic-type event-convert-list)
   (only (schemacs frame)
         selected-window window-live-p window-frame frame-parameter
         frame-live-p window-point select-window window-body-height
         set-window-start *pre-command-hook*)
   (only (schemacs editfns) goto-char point-min message)
   (only (schemacs buffer) *current-buffer* transient-mark-mode-value)
   (only (schemacs simple) deactivate-mark *this-command*
         scroll-up-command scroll-down-command)
   (only (schemacs keyboard)
         *last-read-event*)
   (only (schemacs keymap) current-global-map define-key lookup-key)
   (only (schemacs scroll-bar) scroll-up scroll-down)
   (only (schemacs window) scroll-left scroll-right)
   (only (schemacs face-remap)
         text-scale-increase text-scale-decrease global-text-scale-adjust)
   (only (schemacs core timer) run-with-timer cancel-timer)
   (only (schemacs fns) nth %assoc)
   (only (schemacs symbol-props) put)
   (only (schemacs core syntax-macros) when-e unless-e)
   (only (schemacs command) current-prefix-arg define-command))
  (export mouse-wheel-mode mouse-wheel-mode-variable
          mwheel-scroll mouse-wheel-text-scale mouse-wheel-global-text-scale
          mwheel-install
          mouse-wheel-down-event mouse-wheel-up-event
          mouse-wheel-left-event mouse-wheel-right-event
          mouse-wheel-click-event mouse-wheel-inhibit-click-time
          mouse-wheel-scroll-amount mouse-wheel-scroll-amount-horizontal
          mouse-wheel-progressive-speed mouse-wheel-follow-mouse
          mouse-wheel-tilt-scroll mouse-wheel-flip-direction
          mwheel-scroll-up-function mwheel-scroll-down-function
          mwheel-scroll-left-function mwheel-scroll-right-function
          mwheel-event-window mwheel--mods-equal
          mouse-wheel--installed-bindings-alist
          mwheel-inhibit-click-event-timer
          mouse-wheel--get-scroll-window
          mouse-wheel--setup-bindings mouse-wheel--remove-bindings
          mouse-wheel--create-scroll-keys mouse-wheel--add-binding)

  (begin

    (define *mwheel-ready* #f)
    ;; ^ The option setters refresh the bindings once the mode exists;
    ;; before that (during the declarations themselves) there is nothing
    ;; to refresh. Emacs asks `(bound-and-true-p mouse-wheel-mode)',
    ;; which is nil until the mode is defined.

    (define mouse-wheel--installed-bindings-alist '())
    ;; ^ `defvar mouse-wheel--installed-bindings-alist nil'.

    (define (mouse-wheel--set-option symbol value)
      ;; The `:set' every wheel option shares. Emacs's
      ;; `mouse-wheel-change-button' does `(set-default var button)` and
      ;; toggles the mode; here the variable is a parameter, which is set
      ;; by calling it, so the setter for each name is written out.
      ;;--------------------------------------------------------------
      (case symbol
        ((mouse-wheel-down-event) (mouse-wheel-down-event value))
        ((mouse-wheel-up-event) (mouse-wheel-up-event value))
        ((mouse-wheel-left-event) (mouse-wheel-left-event value))
        ((mouse-wheel-right-event) (mouse-wheel-right-event value))
        ((mouse-wheel-click-event) (mouse-wheel-click-event value))
        ((mouse-wheel-scroll-amount) (mouse-wheel-scroll-amount value))
        (else #f))
      (when (and *mwheel-ready* (mouse-wheel-mode-variable))
        (mouse-wheel-mode 1)))

    ;; Emacs's four `make-obsolete-variable' forms name the old
    ;; per-direction options that `mouse-wheel-buttons' replaced. This
    ;; tree never had those names, so there is nothing to alias.

    (define-custom mouse-wheel-down-event 'mouse-4
      "Event used for scrolling down, beside `wheel-up', if any."
      :group 'mouse
      :type 'symbol
      :set mouse-wheel--set-option)

    (define-custom mouse-wheel-up-event 'mouse-5
      "Event used for scrolling up, beside `wheel-down', if any."
      :group 'mouse
      :type 'symbol
      :set mouse-wheel--set-option)

    (define-custom mouse-wheel-click-event 'mouse-2
      "Event that should be temporarily inhibited after mouse scrolling.
The mouse wheel is typically on the mouse-2 button, so it may easily
happen that text is accidentally yanked into the buffer when
scrolling with the mouse wheel.  To prevent that, this variable can be
set to the event sent when clicking on the mouse wheel button."
      :group 'mouse
      :type 'symbol
      :set mouse-wheel--set-option)

    (define-custom mouse-wheel-inhibit-click-time 0.35
      "Time in seconds to inhibit clicking on mouse wheel button after scroll."
      :group 'mouse
      :type 'number)

    (define-custom mouse-wheel-scroll-amount
      '(1 ((shift) . hscroll)
          ((meta) . #f)
          ((control meta) . global-text-scale)
          ((control) . text-scale))
      "Amount to scroll windows by when spinning the mouse wheel.
This is an alist mapping the modifier key to the amount to scroll when
the wheel is moved with the modifier key depressed.
Elements of the list have the form (MODIFIER . AMOUNT) or just AMOUNT if
MODIFIER is nil.

AMOUNT should be the number of lines to scroll, or nil for near full
screen.  It can also be a floating point number, specifying the fraction of
a full screen to scroll.  A near full screen is `next-screen-context-lines'
less than a full screen.

If AMOUNT is the symbol `hscroll', this means that with MODIFIER,
the mouse wheel will scroll horizontally instead of vertically.

If AMOUNT is the symbol `text-scale' or `global-text-scale', this
means that with MODIFIER, the mouse wheel will change the font size
instead of scrolling (by adjusting the font height of the default
face, either locally in the buffer or globally).  For more
information, see `text-scale-adjust' and `global-text-scale-adjust'."
      :group 'mouse
      :type '(cons
              (choice :tag "Normal"
                      (const :tag "Full screen" :value nil)
                      (integer :tag "Specific # of lines")
                      (float :tag "Fraction of window")
                      (cons
                       (repeat (choice :tag "modifier"
                                       (const alt) (const control) (const hyper)
                                       (const meta) (const shift) (const super)))
                       (choice :tag "action"
                               (const :tag "Scroll full screen" :value nil)
                               (integer :tag "Scroll specific # of lines")
                               (float :tag "Scroll fraction of window"))))
              (repeat
               (cons
                (repeat (choice :tag "modifier"
                                (const alt) (const control) (const hyper)
                                (const meta) (const shift) (const super)))
                (choice :tag "action"
                        (const :tag "Scroll full screen" :value nil)
                        (integer :tag "Scroll specific # of lines")
                        (float :tag "Scroll fraction of window")
                        (const :tag "Scroll horizontally" :value hscroll)
                        (const :tag "Change buffer face size" :value text-scale)
                        (const :tag "Change global face size" :value global-text-scale)))))
      :set mouse-wheel--set-option
      :version "28.1")

    (define-custom mouse-wheel-progressive-speed #t
      "If nil, scrolling speed is proportional to the wheel speed.
If non-nil, moving the wheel faster will make scrolling
progressively faster.

Note that this has no effect when `mouse-wheel-scroll-amount' specifies
a \"near full screen\" scroll or when the mouse wheel sends key instead
of button events."
      :group 'mouse
      :type 'boolean)

    (define-custom mouse-wheel-follow-mouse #t
      "Whether the mouse wheel should scroll the window that the mouse is over.
This affects both the commands for scrolling and changing the
face height."
      :group 'mouse
      :type 'boolean)

    (define-custom mouse-wheel-scroll-amount-horizontal 1
      "Amount to scroll windows horizontally.
Its value can be changed dynamically by using a numeric prefix argument
before starting horizontal scrolling.
It has effect when `mouse-wheel-scroll-amount' binds the value `hscroll'
to one of modifiers (`Shift' by default)."
      :group 'mouse
      :type 'number
      :version "28.1")

    (define-custom mouse-wheel-tilt-scroll #f
      "Enable horizontal scrolling by tilting mouse wheel or via touchpad.
Also see `mouse-wheel-flip-direction'."
      :group 'mouse
      :type 'boolean
      :version "26.1")

    (define-custom mouse-wheel-flip-direction #f
      "Swap direction of `wheel-right' and `wheel-left'.
By default, `wheel-right' scrolls the text to the right,
and `wheel-left' scrolls in the other direction.
If this variable is non-nil, it inverts the direction of
horizontal scrolling by tilting the mouse wheel.
Also see `mouse-wheel-tilt-scroll'."
      :group 'mouse
      :type 'boolean
      :version "26.1")

    (define-obsolete-function-alias mwheel-event-button event-basic-type "30.1")

    (define (mwheel-event-window event)
      (posn-window (event-start event)))

    (define mwheel-inhibit-click-event-timer #f)
    ;; ^ `defvar mwheel-inhibit-click-event-timer nil'.

    (define (mwheel-inhibit-click-timeout)
      ;; Handler for `mwheel-inhibit-click-event-timer`.
      (set! mwheel-inhibit-click-event-timer #f)
      (remove-hook *pre-command-hook* mwheel-filter-click-events))

    (define (mwheel-filter-click-events)
      ;; Discard `mouse-wheel-click-event' while scrolling the mouse.
      (when (eq? (event-basic-type (*last-read-event*)) (mouse-wheel-click-event))
        (*this-command* 'ignore)))

    (define mwheel-scroll-up-function scroll-up)
    (define mwheel-scroll-down-function scroll-down)
    (define mwheel-scroll-left-function scroll-left)
    (define mwheel-scroll-right-function scroll-right)
    ;; ^ `defvar mwheel-scroll-up-function #'scroll-up' and the three
    ;; beside it. Plain variables holding procedures; a call applies the
    ;; held procedure.

    (define-custom mouse-wheel-left-event 'mouse-6
      "Event used for scrolling left, beside `wheel-left', if any."
      :group 'mouse
      :type 'symbol
      :set mouse-wheel--set-option)

    (define-custom mouse-wheel-right-event 'mouse-7
      "Event used for scrolling right, beside `wheel-right', if any."
      :group 'mouse
      :type 'symbol
      :set mouse-wheel--set-option)

    (define (mouse-wheel--get-scroll-window event)
      "Return window for mouse wheel event EVENT.
If `mouse-wheel-follow-mouse' is non-nil, return the window that
the mouse pointer is over.  Otherwise, return the currently
active window."
      (if (mouse-wheel-follow-mouse)
          (mwheel-event-window event)
          (selected-window)))

    (define (mwheel--is-dir-p dir button)
      ;; `mwheel--is-dir-p` (`mwheel.el:256`), whose macro spells the
      ;; direction's two names. The wheel symbol is the *opposite* of the
      ;; scroll direction: `wheel-down' moves the view up.
      ;;--------------------------------------------------------------
      (let ((custom-var (case dir
                          ((up) (mouse-wheel-up-event))
                          ((down) (mouse-wheel-down-event))
                          ((left) (mouse-wheel-left-event))
                          ((right) (mouse-wheel-right-event))
                          (else #f)))
            (event (case dir
                     ((up) 'wheel-down)
                     ((down) 'wheel-up)
                     (else (string->symbol
                            (string-append "wheel-" (symbol->string dir)))))))
        (or (eq? button event) (eq? button custom-var))))

    (define (mwheel--mods-equal mods1 mods2)
      "Return non-nil if the two sets of modifiers are equal.
Ordering is significant, but click and multiplicity modifiers are ignored."
      (let loop ()
        (cond
         ((and (pair? mods1) (memq (car mods1) '(click double triple)))
          (set! mods1 (cdr mods1)) (loop))
         ((and (pair? mods2) (memq (car mods2) '(click double triple)))
          (set! mods2 (cdr mods2)) (loop))
         ((and (pair? mods1) (pair? mods2) (eq? (car mods1) (car mods2)))
          (set! mods1 (cdr mods1)) (set! mods2 (cdr mods2)) (loop))
         (else #f)))
      (equal? mods1 mods2))

    (define-command (mwheel-scroll . rest)
      "Scroll up or down according to the EVENT.
This should be bound only to mouse buttons 4, 5, 6, and 7 on
non-Windows systems.

Optional argument ARG (interactively, prefix numeric argument) controls
the step of horizontal scrolling.

The variable `mouse-wheel-scroll-amount-horizontal' records the last
value of ARG, and the command uses it in subsequent scrolls."
      (interactive (list (*last-read-event*) (current-prefix-arg)))
      (let* ((event (if (pair? rest) (car rest) (*last-read-event*)))
             (arg (if (and (pair? rest) (pair? (cdr rest)))
                      (cadr rest)
                      #f))
             (selected-window (selected-window))
             (scroll-window (mouse-wheel--get-scroll-window event))
             (tm (transient-mark-mode-value))
             (old-point (and (eq? scroll-window selected-window)
                             (pair? tm) (eq? (car tm) 'only)
                             (window-point scroll-window)))
             (amt (%assoc (event-modifiers event)
                          (mouse-wheel-scroll-amount)
                          mwheel--mods-equal)))
        (unless (eq? scroll-window selected-window)
          ;; Mark window to be scrolled for redisplay.
          (select-window scroll-window 'mark-for-redisplay))
        ;; Extract the actual amount or find the element that has no modifiers.
        (if amt
            (let ((value (cdr amt)))
              ;; Emacs's nil cdr is this tree's #f: `((meta) . nil)' means
              ;; "a near full screen", which the scroll commands spell nil.
              (set! amt (if (null? value) #f value)))
            (let loop ((list-elt (mouse-wheel-scroll-amount)))
              (when (pair? list-elt)
                (set! amt (car list-elt))
                (if (pair? amt) (loop (cdr list-elt)) #f))))
        (when (and amt (number? amt) (inexact? amt))
          (set! amt (1+ (inexact->exact
                         (truncate (* amt (window-body-height selected-window)))))))
        (when (and (mouse-wheel-progressive-speed) (number? amt))
          (set! amt (* amt (event-click-count event))))
        (when (number? amt) (set! amt (* amt (event-line-count event))))
        (dynamic-wind
         (lambda () #f)
         (lambda ()
           (let ((button (event-basic-type event)))
             (cond
              ((and (eq? amt 'hscroll) (mwheel--is-dir-p 'down button))
               (when (and (integer? arg) (>= arg 0) (> arg 0))
                 (mouse-wheel-scroll-amount-horizontal arg))
               ((if (mouse-wheel-flip-direction)
                  mwheel-scroll-left-function
                  mwheel-scroll-right-function)
             (mouse-wheel-scroll-amount-horizontal)))
              ((mwheel--is-dir-p 'down button)
               ;; Emacs loops until `scroll-down' signals
               ;; `beginning-of-buffer' here; this tree's scroll commands
               ;; report the boundary and return (see the header).
               (mwheel-scroll-down-function amt))
              ((and (eq? amt 'hscroll) (mwheel--is-dir-p 'up button))
               (when (and (integer? arg) (>= arg 0) (> arg 0))
                 (mouse-wheel-scroll-amount-horizontal arg))
               ((if (mouse-wheel-flip-direction)
                  mwheel-scroll-right-function
                  mwheel-scroll-left-function)
             (mouse-wheel-scroll-amount-horizontal)))
              ((mwheel--is-dir-p 'up button)
               (mwheel-scroll-up-function amt))
              ((mwheel--is-dir-p 'left button) ; for tilt scroll
               (when (mouse-wheel-tilt-scroll)
                 ((if (mouse-wheel-flip-direction)
                    mwheel-scroll-right-function
                    mwheel-scroll-left-function)
               amt)))
              ((mwheel--is-dir-p 'right button) ; for tilt scroll
               (when (mouse-wheel-tilt-scroll)
                 ((if (mouse-wheel-flip-direction)
                    mwheel-scroll-left-function
                    mwheel-scroll-right-function)
               amt)))
              (else (error "Bad binding in mwheel-scroll")))))
         (lambda ()
           (if (eq? scroll-window selected-window)
               ;; If there is a temporarily active region, deactivate it if
               ;; scrolling moved point.
               (when (and old-point (not (= old-point (window-point (selected-window)))))
                 ;; Call `deactivate-mark' at the original position, so that
                 ;; the original region is saved to the X selection.
                 (let ((new-point (window-point (selected-window))))
                   (goto-char old-point)
                   (deactivate-mark)
                   (goto-char new-point)))
               (select-window selected-window #t))))
        (when (and (mouse-wheel-click-event)
                   (mouse-wheel-inhibit-click-time))
          (if mwheel-inhibit-click-event-timer
              (cancel-timer mwheel-inhibit-click-event-timer)
              (add-hook *pre-command-hook* mwheel-filter-click-events))
          (set! mwheel-inhibit-click-event-timer
                (run-with-timer (mouse-wheel-inhibit-click-time) #f
                                mwheel-inhibit-click-timeout)))
        ))

    (put 'mwheel-scroll 'scroll-command #t)
    ;; ^ `(put 'mwheel-scroll 'scroll-command t)'.

    (define-command (mouse-wheel-text-scale event)
      "Adjust font size of the default face according to EVENT.
See also `text-scale-adjust'."
      (interactive (list (*last-read-event*)))
      (let ((selected-window (selected-window))
            (scroll-window (mouse-wheel--get-scroll-window event))
            (button (event-basic-type event)))
        (select-window scroll-window 'mark-for-redisplay)
        (dynamic-wind
         (lambda () #f)
         (lambda ()
           (cond ((mwheel--is-dir-p 'down button)
                  (text-scale-increase 1))
                 ((mwheel--is-dir-p 'up button)
                  (text-scale-decrease 1))))
         (lambda () (select-window selected-window)))))

    (define-command (mouse-wheel-global-text-scale event)
      "Increase or decrease the global font size according to the EVENT.
This invokes `global-text-scale-adjust', which see."
      (interactive (list (*last-read-event*)))
      (let ((button (event-basic-type event)))
        (cond ((mwheel--is-dir-p 'down button)
               (global-text-scale-adjust 1))
              ((mwheel--is-dir-p 'up button)
               (global-text-scale-adjust -1)))))

    (define (mouse-wheel--add-binding key fun)
      "Bind mouse wheel button KEY to function FUN.
Save it for later removal by `mouse-wheel--remove-bindings'."
      (define-key (current-global-map) key fun)
      (set! mouse-wheel--installed-bindings-alist
            (cons (cons key fun) mouse-wheel--installed-bindings-alist)))

    (define (mouse-wheel--remove-bindings)
      "Remove all mouse wheel key bindings.
This is a helper function for `mouse-wheel-mode'."
      (for-each
       (lambda (binding)
         (let ((key (car binding))
               (fun (cdr binding)))
           (when (eq? (lookup-key (current-global-map) key) fun)
             (define-key (current-global-map) key #f))))
       mouse-wheel--installed-bindings-alist)
      (set! mouse-wheel--installed-bindings-alist '()))

    (define (mouse-wheel--create-scroll-keys binding event)
      "Return list of key vectors for BINDING and EVENT.
BINDING is an element in `mouse-wheel-scroll-amount'.  EVENT is
an event used for scrolling, such as `mouse-wheel-down-event'."
      (let ((prefixes (list 'left-margin 'right-margin
                            'left-fringe 'right-fringe
                            'vertical-scroll-bar 'horizontal-scroll-bar
                            'mode-line 'header-line)))
        (if (pair? binding)
            ;; With modifiers, bind only the buffer area (no prefix).
            (list (vector (event-convert-list (append (car binding) (list event)))))
            ;; No modifier: bind also some non-buffer areas of the screen.
            (cons (vector event)
                  (map (lambda (prefix) (vector prefix event)) prefixes)))))

    (define-minor-mode mouse-wheel-mode
      "Toggle mouse wheel support (Mouse Wheel mode)."
      :init-value #t
      :global #t
      :group 'mouse
      ;; Remove previous bindings, if any.
      (mouse-wheel--remove-bindings)
      ;; Setup bindings as needed.
      (when (mouse-wheel-mode-variable)
        (mouse-wheel--setup-bindings)))

    (define (mouse-wheel--setup-bindings)
      (for-each
       (lambda (binding)
         (cond
          ;; Bindings for changing font size.
          ((and (pair? binding) (eq? (cdr binding) 'text-scale))
           (for-each
            (lambda (event)
              (when event
                (mouse-wheel--add-binding
                 (vector (event-convert-list (append (car binding) (list event))))
                 mouse-wheel-text-scale)))
            (list (mouse-wheel-down-event) (mouse-wheel-up-event)
                  'wheel-down 'wheel-up)))
          ((and (pair? binding) (eq? (cdr binding) 'global-text-scale))
           (for-each
            (lambda (event)
              (when event
                (mouse-wheel--add-binding
                 (vector (event-convert-list (append (car binding) (list event))))
                 mouse-wheel-global-text-scale)))
            (list (mouse-wheel-down-event) (mouse-wheel-up-event)
                  'wheel-down 'wheel-up)))
          ;; Bindings for scrolling.
          (else
           (for-each
            (lambda (event)
              (when event
                (for-each
                 (lambda (key)
                   (mouse-wheel--add-binding key mwheel-scroll))
                 (mouse-wheel--create-scroll-keys binding event))))
            (list (mouse-wheel-down-event) (mouse-wheel-up-event)
                  (mouse-wheel-left-event) (mouse-wheel-right-event)
                  'wheel-down 'wheel-up 'wheel-left 'wheel-right)))))
       (mouse-wheel-scroll-amount)))

    (set! *mwheel-ready* #t)
    (when (mouse-wheel-mode-variable)
      (mouse-wheel--setup-bindings))

    (define-command (mwheel-install . rest)
      "Enable mouse wheel support."
      (interactive "P")
      (mouse-wheel-mode (if (and (pair? rest) (car rest)) -1 1)))

    ) )
