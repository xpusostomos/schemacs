(define-library (schemacs windmove)
  ;; GNU Emacs's `lisp/windmove.el': "directional window-selection
  ;; routines" - `windmove-{left,up,right,down}` select the window in
  ;; that direction geometrically, with prefix arguments choosing the
  ;; edge the movement is relative to, `windmove-wrap-around` for the
  ;; frame's edges, and the display, delete and swap-state families.
  ;;
  ;; The port keeps the file's order and shapes. The obsolete
  ;; compatibility helpers at the top (the pre-2013 coordinate
  ;; arithmetic) are carried because Emacs still carries them; each is
  ;; marked obsolete with `make-obsolete`, as the C's `declare` does.
  ;;
  ;; **Options are parameters**: `windmove-wrap-around` is
  ;; `*windmove-wrap-around*` here, and read by calling it - the
  ;; convention every defcustom in this tree follows. Four options share
  ;; their Emacs name with a command of the same name
  ;; (`windmove-default-keybindings` and its three siblings); in Emacs
  ;; the variable and the function coexist (a Lisp-2), here the option
  ;; takes the stars and the command keeps the plain name.
  ;;
  ;; `display-buffer-override-next-command`, `window-swap-states`,
  ;; `window-text-width`/`-height`, `window-inside-edges`,
  ;; `window-font-width`/`-height`, `posn-col-row` and
  ;; `make-frame-on-current-monitor` did not exist here and were ported
  ;; with it, at their Emacs homes.
  ;;--------------------------------------------------------------
  (export
   *windmove-wrap-around* *windmove-create-window*
   *windmove-window-distance-delta* *windmove-allow-all-windows*
   *windmove-allow-repeated-command-override* *windmove-display-no-select*
   windmove-coord-add windmove-constrain-to-range
   windmove-constrain-around-range windmove-frame-edges
   windmove-constrain-loc-for-movement windmove-wrap-loc-for-movement
   windmove-reference-loc windmove-other-window-loc
   windmove-find-other-window windmove-do-window-select
   windmove-left windmove-up windmove-right windmove-down
   windmove-mode-map windmove-mode
   windmove-install-defaults windmove-default-keybindings
   windmove-display-in-direction
   windmove-display-left windmove-display-up
   windmove-display-right windmove-display-down
   windmove-display-same-window windmove-display-new-frame
   windmove-display-new-tab windmove-display-default-keybindings
   windmove-delete-in-direction
   windmove-delete-left windmove-delete-up
   windmove-delete-right windmove-delete-down
   windmove-delete-default-keybindings
   windmove-swap-states-in-direction
   windmove-swap-states-left windmove-swap-states-up
   windmove-swap-states-down windmove-swap-states-right
   windmove-swap-states-default-keybindings
   *windmove-default-keybindings* *windmove-display-default-keybindings*
   *windmove-delete-default-keybindings*
   *windmove-swap-states-default-keybindings*)

  (import
   (scheme base)
   (only (schemacs custom)
         defgroup define-custom custom-set-default)
   (only (schemacs subr)
         user-error xor ensure-list cdr-safe intern)
   (only (schemacs fns) vconcat nth)
   (only (schemacs core warnings) warn)
   (only (schemacs core byte-run) make-obsolete)
   (only (schemacs core easy-mmode) define-minor-mode)
   (only (schemacs character) event-convert-list)
   (only (schemacs cmds) self-insert-command)
   (only (schemacs buffer) current-buffer)
   (only (schemacs frame)
         *current-frame* *minibuffer* frame-root-window frame-selected-window
         frame? minibuffer-window minibuffer-window-active-p
         select-window selected-frame selected-window window-edges window-frame
         window-buffer window-height window-point window-width window-live-p
         window-minibuffer-p window-type?
         make-frame-on-current-monitor posn-col-row
         window-inside-edges window-text-width window-text-height
         window-font-width window-font-height)
   (only (schemacs xdisp) posn-at-point)
   (only (schemacs window)
         window-in-direction split-window delete-window
         window-normalize-window window-swap-states
         display-buffer-override-next-command
         pop-up-frame-alist window--maybe-raise-frame)
   (only (schemacs tab-bar) tab-bar-new-tab *tab-bar-new-tab-choice*)
   (only (schemacs files) kill-buffer)
   (only (schemacs keymap) define-key lookup-key defvar-keymap)
   (only (schemacs keyboard) key-binding where-is-internal)
   (only (schemacs simple) *this-command* *last-command*)
   (only (schemacs command) define-command called-interactively?
         current-prefix-arg prefix-numeric-value command-record-of
         command-name command-record-named)
   )

  (begin

    (defgroup windmove ()
      "Directional selection of windows in a frame."
      :prefix "windmove-"
      :version "21.1"
      :group '(windows convenience))

    ;;----------------------------------------------------------------
    ;; User configurable variables
    ;;----------------------------------------------------------------

    (define-custom *windmove-wrap-around* #f
      "Whether movement off the edge of the frame wraps around.
If this variable is set to t, moving left from the leftmost window in
a frame will find the rightmost one, and similarly for the other
directions.  The minibuffer is skipped over in up/down movements if it
is inactive."
      :type 'boolean
      :group 'windmove)

    (define-custom *windmove-create-window* #f
      "Whether movement off the edge of the frame creates a new window.
If this variable is set to t, moving left from the leftmost window in
a frame will create a new window on the left, and similarly for the other
directions.
This variable may also be a function to be called in this circumstance
by `windmove-do-window-select'.  The function should accept then as
argument the DIRECTION targeted, an interactive ARG and a WINDOW
corresponding to the currently selected window.  It should also return
a valid window that `windmove-do-window-select' will select,
or the symbol `no-select' to ignore that final selection."
      :type '(choice
              (const :tag "Don't create new windows" nil)
              (const :tag "Create new windows" t)
              (function :tag "Provide a function"))
      :version "28.1"
      :group 'windmove)

    (define-custom *windmove-window-distance-delta* 1
      "How far away from the current window to look for an adjacent window.
Measured in characters either horizontally or vertically; setting this
to a value larger than 1 may be useful in getting around window-
placement bugs in old versions of Emacs."
      :type 'number
      :group 'windmove)

    (define-custom *windmove-allow-all-windows* #f
      "Whether the windmove commands are allowed to target all type of windows.
If this variable is set to non-nil, all windmove commands will
ignore the `no-other-window' parameter applied by `display-buffer-alist'
or `set-window-parameter'.

Another way to move into windows with the no-other-window property is
by invoking the same movement command twice in succession when
`windmove-allow-repeated-command-override' is true."
      :type 'boolean
      :version "28.1"
      :group 'windmove)

    (define-custom *windmove-allow-repeated-command-override* #t
      "If non-nil, using windmove commands twice overrides `no-other-window'.
Normally, the `no-other-window' window property prevents windmove
commands from moving to that window.  When this variable is non-nil,
invoking the command twice means the second invocation ignores the
property."
      :type 'boolean
      :version "31.1"
      :group 'windmove)

    ;;----------------------------------------------------------------
    ;; The obsolete coordinate arithmetic (`windmove.el:190-368')
    ;;
    ;; Emacs keeps these "only for compatibility and will remove them in
    ;; the future"; they are carried with the same notice, marked
    ;; obsolete the way the C's `declare (obsolete ...)` does.
    ;;----------------------------------------------------------------

    (define (windmove-coord-add coord1 coord2)
      "Add the two coordinates.
Both COORD1 and COORD2 are coordinate cons pairs, (HPOS . VPOS).  The
result is another coordinate cons pair."
      (cons (+ (car coord1) (car coord2))
            (+ (cdr coord1) (cdr coord2))))
    (make-obsolete 'windmove-coord-add "no longer used." "27.1")

    (define (windmove-constrain-to-range n min-n max-n)
      "Ensure that N is between MIN-N and MAX-N inclusive by constraining.
If N is less than MIN-N, return MIN-N; if greater than MAX-N, return
MAX-N."
      (max min-n (min n max-n)))
    (make-obsolete 'windmove-constrain-to-range "no longer used." "27.1")

    (define (windmove-constrain-around-range n min-n max-n)
      "Ensure that N is between MIN-N and MAX-N inclusive by wrapping.
If N is less than MIN-N, return MAX-N; if greater than MAX-N, return
MIN-N."
      (cond
       ((< n min-n) max-n)
       ((> n max-n) min-n)
       (else n)))
    (make-obsolete 'windmove-constrain-around-range "no longer used." "27.1")

    (define (windmove-frame-edges window)
      "Return (X-MIN Y-MIN X-MAX Y-MAX) for the frame containing WINDOW.
If WINDOW is nil, return the edges for the selected frame.
\\(X-MIN, Y-MIN) is the zero-based coordinate of the top-left corner
of the frame; (X-MAX, Y-MAX) is the zero-based coordinate of the
bottom-right corner of the frame.
For example, if a frame has 76 rows and 181 columns, the return value
from `windmove-frame-edges' will be the list (0 0 180 75)."
      (window-edges (frame-root-window window)))
    (make-obsolete 'windmove-frame-edges "no longer used." "27.1")

    (define (windmove-constrain-loc-for-movement coord window dir)
      "Constrain COORD so that it is reasonable for the given movement.
This involves two things: first, make sure that the \"off\" coordinate
-- the one not being moved on, e.g., y for horizontal movement -- is
within frame boundaries; second, if the movement is down and we're not
moving from the minibuffer, make sure that the y coordinate does not
exceed the frame max-y, so that we don't overshoot the minibuffer
accidentally.  WINDOW is the window that movement is relative to; DIR
is the direction of the movement, one of `left', `up', `right',
or `down'.
Returns the constrained coordinate."
      (let ((frame-edges (windmove-frame-edges window))
            (in-minibuffer (window-minibuffer-p window)))
        (let ((min-x (nth 0 frame-edges))
              (min-y (nth 1 frame-edges))
              (max-x (nth 2 frame-edges))
              (max-y (nth 3 frame-edges)))
          (let ((new-x
                 (if (memq dir '(up down))    ; vertical movement
                     (windmove-constrain-to-range (car coord) min-x max-x)
                     (car coord)))
                (new-y
                 (if (or (memq dir '(left right)) ; horizontal movement
                         (and (eq? dir 'down)
                              (not in-minibuffer))) ; don't miss minibuffer
                     ;; (technically, we shouldn't constrain on min-y in the
                     ;; second case, but this shouldn't do any harm on a
                     ;; down movement.)
                     (windmove-constrain-to-range (cdr coord) min-y max-y)
                     (cdr coord))))
            (cons new-x new-y)))))
    (make-obsolete 'windmove-constrain-loc-for-movement
                   "no longer used." "27.1")

    (define (windmove-wrap-loc-for-movement coord window)
      "Takes the constrained COORD and wraps it around for the movement.
This makes an out-of-range x or y coordinate and wraps it around the
frame, giving a coordinate (hopefully) in the window on the other edge
of the frame.  WINDOW is the window that movement is relative to (nil
means the currently selected window).  Returns the wrapped coordinate."
      (let* ((frame-edges (windmove-frame-edges window))
             (frame-minibuffer
              (minibuffer-window (if window
                                     (window-frame window)
                                     (selected-frame))))
             (minibuffer-active (minibuffer-window-active-p frame-minibuffer)))
        (let ((min-x (nth 0 frame-edges))
              (min-y (nth 1 frame-edges))
              (max-x (nth 2 frame-edges))
              (max-y (if (not minibuffer-active)
                         (- (nth 3 frame-edges)
                            (window-height frame-minibuffer))
                         (nth 3 frame-edges))))
          (cons
           (windmove-constrain-around-range (car coord) min-x max-x)
           (windmove-constrain-around-range (cdr coord) min-y max-y)))))
    (make-obsolete 'windmove-wrap-loc-for-movement "no longer used." "27.1")

    (define (windmove-reference-loc arg window)
      "Return the reference location for directional window selection.
Return a coordinate (HPOS . VPOS) that is frame-based.  If ARG is nil
or not supplied, the reference point is the buffer's point in the
currently-selected window, or WINDOW if supplied; otherwise, it is the
top-left or bottom-right corner of the selected window, or WINDOW if
supplied, if ARG is greater or smaller than zero, respectively."
      (let ((effective-arg (if (or (not arg) (null? arg))
                               0
                               (prefix-numeric-value arg)))
            (edges (window-inside-edges window)))
        (let ((top-left (cons (nth 0 edges)
                              (nth 1 edges)))
              ;; Subtracting 1 converts the edge to the last column or line
              ;; within the window.
              (bottom-right (cons (- (nth 2 edges) 1)
                                  (- (nth 3 edges) 1))))
          (cond
           ((> effective-arg 0)
            top-left)
           ((< effective-arg 0)
            bottom-right)
           ((= effective-arg 0)
            (windmove-coord-add
             top-left
             ;; Don't care whether window is horizontally scrolled -
             ;; `posn-at-point' handles that already.
             (posn-col-row
              (posn-at-point (window-point window) window))))))))
    (make-obsolete 'windmove-reference-loc "no longer used." "27.1")

    (define (windmove-other-window-loc dir arg window)
      "Return a location in the window to be moved to.
Return value is a frame-based (HPOS . VPOS) value that should be moved
to.  DIR is one of `left', `up', `right', or `down'; an optional ARG
is handled as by `windmove-reference-loc'; WINDOW is the window that
movement is relative to."
      (let ((edges (window-edges window))  ; edges: (x0, y0, x1, y1)
            (refpoint (windmove-reference-loc arg window))) ; (x . y)
        (cond
         ((eq? dir 'left)
          (cons (- (nth 0 edges)
                   (*windmove-window-distance-delta*))
                (cdr refpoint)))            ; (x0-d, y)
         ((eq? dir 'up)
          (cons (car refpoint)
                (- (nth 1 edges)
                   (*windmove-window-distance-delta*)))) ; (x, y0-d)
         ((eq? dir 'right)
          (cons (+ (- (nth 2 edges) 1)    ; -1 to get actual max x
                   (*windmove-window-distance-delta*))
                (cdr refpoint)))            ; (x1+d-1, y)
         ((eq? dir 'down)               ; -1 to get actual max y
          (cons (car refpoint)
                (+ (- (nth 3 edges) 1)
                   (*windmove-window-distance-delta*)))) ; (x, y1+d-1)
         (else (error "Invalid direction of movement: ~a" dir)))))
    (make-obsolete 'windmove-other-window-loc "no longer used." "27.1")

    ;;----------------------------------------------------------------
    ;; Rewritten on 2013-12-13 using `window-in-direction`; the obsolete
    ;; helpers above are no longer its implementation.
    ;;----------------------------------------------------------------

    (define (windmove-find-other-window dir . args)
      "Return the window object in direction DIR as seen from WINDOW.
DIR is one of `left', `up', `right', or `down'.
WINDOW must be a live window and defaults to the selected one.
Optional ARG, if negative, means to use the right or bottom edge of
WINDOW as reference position, instead of `window-point'; if positive,
use the left or top edge of WINDOW as reference point."
      ;; `windmove.el:362`: `(window-in-direction dir window
      ;; windmove-allow-all-windows arg windmove-wrap-around t)`, where
      ;; this tree's fifth argument is `minibuf` = t (include the
      ;; minibuffer window in the search).
      ;;
      ;; **The parameters are `(dir &optional ARG WINDOW)`** - ARG
      ;; *second*, window third. Read the other way round (window
      ;; second) a prefix argument was taken for a window and a nil
      ;; WINDOW for the ARG, which passed every nil-ARG test and broke
      ;; on the first numeric one.
      ;;--------------------------------------------------------------
      (let ((arg (and (pair? args) (car args)))
            (window (and (pair? args) (pair? (cdr args)) (cadr args))))
        (window-in-direction dir window (*windmove-allow-all-windows*)
                             arg (*windmove-wrap-around*) #t)))

    ;; `this-command-name` (`keyboard.c`) is `keyboard.scm`'s, private;
    ;; this is the same answer for a command's *calling* command - a
    ;; symbol when the command renamed itself, else the name its record
    ;; carries.
    (define (windmove--this-command-name)
      (let ((c (*this-command*)))
        (cond ((symbol? c) c)
              ((procedure? c)
               (let ((record (command-record-of c)))
                 (and record (command-name record))))
              (else #f))))

    (define (windmove-do-window-select dir arg window calling-command)
      "Move to the window at direction DIR as seen from WINDOW.
DIR, ARG, and WINDOW are handled as by `windmove-find-other-window'.
If no window is at direction DIR, an error is signaled.
If `windmove-create-window' is a function, call that function with
DIR, ARG and WINDOW.  If it is non-nil, try to create a new window
in direction DIR instead.

When the same windmove command is invoked twice in succession,
the second invocation will override the `no-other-window' property.
CALLING-COMMAND is the command that called this function, used to detect
repeated commands."
      ;; CALLING-COMMAND is the command's *name* here - a string or a
      ;; symbol - because `this-command` is a procedure in this tree and
      ;; the symbol compared against `last-command` below is made from
      ;; the name. The `no-other-window` override is the command loop's
      ;; `this-command`, set through this tree's parameter.
      ;;--------------------------------------------------------------
      (let* ((repeated-command
              (and calling-command
                   (*windmove-allow-repeated-command-override*)
                   (eq? (*last-command*)
                        (intern (string-append
                                 (if (symbol? calling-command)
                                     (symbol->string calling-command)
                                     calling-command)
                                 "-override")))))
             (other-window (windmove-find-other-window dir arg window)))
        (when (and (not other-window) repeated-command)
          (set! other-window
                (window-in-direction dir window #t arg
                                    (*windmove-wrap-around*) #t)))
        ;; Create window if needed
        (when (and (*windmove-create-window*)
                   (or (not other-window)
                       (and (window-minibuffer-p other-window)
                            (not (minibuffer-window-active-p other-window)))))
          (set! other-window
                (if (procedure? (*windmove-create-window*))
                    ((*windmove-create-window*) dir arg window)
                    (split-window window #f dir))))
        ;; If we still don't have a window but could with
        ;; allow-all-windows, fail with a helpful message.
        (when (and (not other-window)
                   calling-command
                   (not (*windmove-allow-all-windows*))
                   (not repeated-command)
                   (*windmove-allow-repeated-command-override*))
          (let ((test-window (window-in-direction dir window #t arg
                                                  (*windmove-wrap-around*) #t)))
            (when test-window
              ;; Remember that we stopped at a boundary so we don't
              ;; override a no-other-window before telling the user about
              ;; it during a multi-command movement sequence.
              (*this-command*
               (intern (string-append
                        (if (symbol? calling-command)
                            (symbol->string calling-command)
                            calling-command)
                        "-override")))
              (user-error "No window ~a (repeat to override)" dir))))
        (cond ((not other-window)
               (user-error "No window ~a from selected window" dir))
              ((eq? other-window 'no-select) #f)
              ((and (window-minibuffer-p other-window)
                    (not (minibuffer-window-active-p other-window)))
               (user-error "Minibuffer is inactive"))
              (else
               (select-window other-window)))))

    ;;----------------------------------------------------------------
    ;; End-user functions
    ;;----------------------------------------------------------------

    (define-command (windmove-left . args)
      "Select the window to the left of the current one.
With no prefix argument, or with prefix argument equal to zero,
\"left\" is relative to the position of point in the window; otherwise
it is relative to the top edge (for positive ARG) or the bottom edge
\\(for negative ARG) of the current window.
If no window is at the desired location, an error is signaled
unless `windmove-create-window' is non-nil and a new window is created.

If `windmove-allow-repeated-command-override' is true and this command
stopped because it wouldn't move into a window marked with
`no-other-window', repeating the command will move into that window."
      (interactive (list (current-prefix-arg)
                         (called-interactively? windmove-left)))
      (let ((arg (and (pair? args) (car args)))
            (is-interactive (and (pair? args) (pair? (cdr args))
                                 (cadr args))))
        (windmove-do-window-select
         'left (and arg (prefix-numeric-value arg)) #f
         (and is-interactive (windmove--this-command-name)))))

    (define-command (windmove-up . args)
      "Select the window above the current one.
With no prefix argument, or with prefix argument equal to zero, \"up\"
is relative to the position of point in the window; otherwise it is
relative to the left edge (for positive ARG) or the right edge (for
negative ARG) of the current window.
If no window is at the desired location, an error is signaled
unless `windmove-create-window' is non-nil and a new window is created.

If `windmove-allow-repeated-command-override' is true and this command
stopped because it wouldn't move into a window marked with
`no-other-window', repeating the command will move into that window."
      (interactive (list (current-prefix-arg)
                         (called-interactively? windmove-up)))
      (let ((arg (and (pair? args) (car args)))
            (is-interactive (and (pair? args) (pair? (cdr args))
                                 (cadr args))))
        (windmove-do-window-select
         'up (and arg (prefix-numeric-value arg)) #f
         (and is-interactive (windmove--this-command-name)))))

    (define-command (windmove-right . args)
      "Select the window to the right of the current one.
With no prefix argument, or with prefix argument equal to zero,
\"right\" is relative to the position of point in the window;
otherwise it is relative to the top edge (for positive ARG) or the
bottom edge (for negative ARG) of the current window.
If no window is at the desired location, an error is signaled
unless `windmove-create-window' is non-nil and a new window is created.

If `windmove-allow-repeated-command-override' is true and this command
stopped because it wouldn't move into a window marked with
`no-other-window', repeating the command will move into that window."
      (interactive (list (current-prefix-arg)
                         (called-interactively? windmove-right)))
      (let ((arg (and (pair? args) (car args)))
            (is-interactive (and (pair? args) (pair? (cdr args))
                                 (cadr args))))
        (windmove-do-window-select
         'right (and arg (prefix-numeric-value arg)) #f
         (and is-interactive (windmove--this-command-name)))))

    (define-command (windmove-down . args)
      "Select the window below the current one.
With no prefix argument, or with prefix argument equal to zero,
\"down\" is relative to the position of point in the window; otherwise
it is relative to the left edge (for positive ARG) or the right edge
\\(for negative ARG) of the current window.
If no window is at the desired location, an error is signaled
unless `windmove-create-window' is non-nil and a new window is created.

If `windmove-allow-repeated-command-override' is true and this command
stopped because it wouldn't move into a window marked with
`no-other-window', repeating the command will move into that window."
      (interactive (list (current-prefix-arg)
                         (called-interactively? windmove-down)))
      (let ((arg (and (pair? args) (car args)))
            (is-interactive (and (pair? args) (pair? (cdr args))
                                 (cadr args))))
        (windmove-do-window-select
         'down (and arg (prefix-numeric-value arg)) #f
         (and is-interactive (windmove--this-command-name)))))

    ;;----------------------------------------------------------------
    ;; Set up keybindings
    ;;----------------------------------------------------------------

    (defvar-keymap windmove-mode-map)

    (define-minor-mode windmove-mode
      "Global minor mode for default windmove commands."
      :keymap windmove-mode-map
      :init-value #t
      :global #t)

    (define (windmove-install-defaults prefix modifiers alist . args)
      "Install keys as specified by ALIST.
Every element of ALIST has the form (FN KEY), where KEY is
appended to MODIFIERS, adding PREFIX to the beginning, before
installing the key.  Previous bindings of FN are unbound.
If UNINSTALL is non-nil, just remove the keys from ALIST."
      ;; The key is built as `vconcat prefix (list (append modifiers
      ;; (cdr bind)))` in Emacs - the inner list is a modifier
      ;; description, which the C's `event-convert-list` makes the event
      ;; the lookup will produce; that conversion is done here because
      ;; this tree's `define-key` stores the event itself.
      ;;--------------------------------------------------------------
      (let ((uninstall (and (pair? args) (car args))))
        (for-each
         (lambda (bind)
           (for-each
            (lambda (old)
              (define-key windmove-mode-map old #f))
            (where-is-internal (car bind) windmove-mode-map))
           (unless uninstall
             (let* ((key (vconcat
                          (if (or (eq? prefix 'ignore)
                                  (eq? prefix 'none))
                              #f
                              prefix)
                          (vector (event-convert-list
                                   (append modifiers (list (cadr bind)))))))
                    (existing (key-binding key)))
               (when (eq? existing self-insert-command)
                 (warn "Command %S is shadowing self-insert-key"
                       (car bind)))
               (let ((old-fn (lookup-key windmove-mode-map key)))
                 ;; Emacs's `(when (functionp old-fn) ...)'. A number
                 ;; here is `lookup-key`'s "too long" count, not a
                 ;; binding; a symbol is resolved through this tree's
                 ;; command table.
                 (when (or (procedure? old-fn)
                           (and (symbol? old-fn)
                                (command-record-named
                                 (symbol->string old-fn))))
                   (warn "Overriding %S with %S" old-fn (car bind))))
               (define-key windmove-mode-map key (car bind)))))
         alist)))

    (define-command (windmove-default-keybindings . args)
      "Set up keybindings for `windmove'.
Keybindings are of the form MODIFIERS-{left,right,up,down},
where MODIFIERS is either a list of modifiers or a single modifier.
If MODIFIERS is `none', the keybindings will be directly bound to
the arrow keys.
Default value of MODIFIERS is `shift'."
      (interactive)
      (let ((modifiers (and (pair? args) (car args))))
        (unless modifiers (set! modifiers '(shift)))
        (when (eq? modifiers 'none) (set! modifiers #f))
        (set! modifiers (ensure-list modifiers))
        (windmove-install-defaults
         #f modifiers
         (list (list windmove-left 'left)
               (list windmove-right 'right)
               (list windmove-up 'up)
               (list windmove-down 'down)))))

    ;;----------------------------------------------------------------
    ;; Directional window display and selection
    ;;----------------------------------------------------------------

    (define-custom *windmove-display-no-select* #f
      "Whether the window should be selected after displaying the buffer in it.
If nil, then the new window where the buffer is displayed will be selected.
If `ignore', then don't select a window: neither the new nor the old window,
thus allowing the next command to decide what window it selects.
Other non-nil values will reselect the old window that was selected before.

The value of this variable can be overridden by the prefix arg of the
windmove-display-* commands that use `windmove-display-in-direction'.

When `switch-to-buffer-obey-display-actions' is non-nil,
`switch-to-buffer' commands are also supported."
      :type '(choice (const :tag "Select new window" nil)
                     (const :tag "Select old window" t)
                     (const :tag "Don't select a window" ignore))
      :version "27.1"
      :group 'windmove)

    (define (windmove-display-in-direction dir arg)
      "Display the next buffer in the window at direction DIR.
The next buffer is the buffer displayed by the next command invoked
immediately after this command (ignoring reading from the minibuffer).
In case of multiple consecutive mouse events such as <down-mouse-1>,
a mouse release event <mouse-1>, <double-mouse-1>, <triple-mouse-1>
all bound commands are handled until one of them displays a buffer.
Create a new window if there is no window in that direction.

By default, select the new window with a displayed buffer.
If `windmove-display-no-select' is `ignore', then allow the next command
to decide what window it selects.  With other non-nil values of
`windmove-display-no-select', this function reselects
a previously selected old window.

If prefix ARG is \\[universal-argument], reselect a previously selected old window.
If `windmove-display-no-select' is non-nil, the meaning of
the prefix argument is reversed and it selects the new window.

When `switch-to-buffer-obey-display-actions' is non-nil,
`switch-to-buffer' commands are also supported."
      (let ((no-select (xor (pair? arg) (*windmove-display-no-select*))))
        (display-buffer-override-next-command
         (lambda (_buffer alist)
           (let* ((type 'reuse)
                  (window
                   (cond
                    ((eq? dir 'new-tab)
                     (parameterize ((*tab-bar-new-tab-choice* #t))
                       (tab-bar-new-tab #f #f))
                     (set! type 'tab)
                     (selected-window))
                    ((eq? dir 'new-frame)
                     (let* ((params (cdr-safe
                                     (assq 'pop-up-frame-parameters alist)))
                            (frame (make-frame-on-current-monitor
                                    (append (or params '())
                                            (pop-up-frame-alist)))))
                       (unless (cdr-safe
                                (assq 'inhibit-switch-frame alist))
                         (window--maybe-raise-frame frame))
                       (set! type 'frame)
                       (frame-selected-window frame)))
                    ((eq? dir 'same-window)
                     (selected-window))
                    (else
                     (window-in-direction
                      dir #f (*windmove-allow-all-windows*)
                      (and arg (prefix-numeric-value arg))
                      (*windmove-wrap-around*) 'nomini)))))
             (unless window
               (set! window (split-window #f #f dir))
               (set! type 'window))
             (cons window type)))
         (lambda (old-window new-window)
           (when (and (not (eq? (*windmove-display-no-select*) 'ignore))
                      (window-live-p (if no-select old-window new-window)))
             (select-window (if no-select old-window new-window))))
         (string-append "[display-" (symbol->string dir) "]"))))

    (define-command (windmove-display-left arg)
      "Display the next buffer in window to the left of the current one.
See the logic of the prefix ARG and `windmove-display-no-select'
in `windmove-display-in-direction'."
      (interactive (list (current-prefix-arg)))
      (windmove-display-in-direction 'left arg))

    (define-command (windmove-display-up arg)
      "Display the next buffer in window above the current one.
See the logic of the prefix ARG and `windmove-display-no-select'
in `windmove-display-in-direction'."
      (interactive (list (current-prefix-arg)))
      (windmove-display-in-direction 'up arg))

    (define-command (windmove-display-right arg)
      "Display the next buffer in window to the right of the current one.
See the logic of the prefix ARG and `windmove-display-no-select'
in `windmove-display-in-direction'."
      (interactive (list (current-prefix-arg)))
      (windmove-display-in-direction 'right arg))

    (define-command (windmove-display-down arg)
      "Display the next buffer in window below the current one.
See the logic of the prefix ARG and `windmove-display-no-select'
in `windmove-display-in-direction'."
      (interactive (list (current-prefix-arg)))
      (windmove-display-in-direction 'down arg))

    (define-command (windmove-display-same-window arg)
      "Display the next buffer in the same window."
      (interactive (list (current-prefix-arg)))
      (windmove-display-in-direction 'same-window arg))

    (define-command (windmove-display-new-frame arg)
      "Display the next buffer in a new frame."
      (interactive (list (current-prefix-arg)))
      (windmove-display-in-direction 'new-frame arg))

    (define-command (windmove-display-new-tab arg)
      "Display the next buffer in a new tab."
      (interactive (list (current-prefix-arg)))
      (windmove-display-in-direction 'new-tab arg))

    (define-command (windmove-display-default-keybindings . args)
      "Set up keybindings for directional buffer display.
Keys are bound to commands that display the next buffer in the specified
direction.  Keybindings are of the form MODIFIERS-{left,right,up,down},
where MODIFIERS is either a list of modifiers or a single modifier.
If MODIFIERS is `none', the keybindings will be directly bound to
the arrow keys.
Default value of MODIFIERS is `shift-meta'."
      (interactive)
      (let ((modifiers (and (pair? args) (car args))))
        (unless modifiers (set! modifiers '(shift meta)))
        (when (eq? modifiers 'none) (set! modifiers #f))
        (set! modifiers (ensure-list modifiers))
        (windmove-install-defaults
         #f modifiers
         (list (list windmove-display-left 'left)
               (list windmove-display-right 'right)
               (list windmove-display-up 'up)
               (list windmove-display-down 'down)
               (list windmove-display-same-window 48) ; ?0
               (list windmove-display-new-frame 102)  ; ?f
               (list windmove-display-new-tab 116))))) ; ?t

    ;;----------------------------------------------------------------
    ;; Directional window deletion
    ;;----------------------------------------------------------------

    (define (windmove-delete-in-direction dir arg)
      "Delete the window at direction DIR.
If prefix ARG is \\[universal-argument], also kill the buffer in that window.
With \\`M-0' prefix, delete the selected window and
select the window at direction DIR.
When `windmove-wrap-around' is non-nil, takes the window
from the opposite side of the frame."
      (let ((other-window (window-in-direction dir #f
                                               (*windmove-allow-all-windows*)
                                               arg (*windmove-wrap-around*)
                                               'nomini)))
        (cond ((not other-window)
               (user-error "No window ~a from selected window" dir))
              (else
               (when (equal? arg (list 4))
                 (kill-buffer (window-buffer other-window)))
               (if (not (equal? arg 0))
                   (delete-window other-window)
                   (begin
                     (delete-window (selected-window))
                     (select-window other-window)))))))

    (define-command (windmove-delete-left arg)
      "Delete the window to the left of the current one.
If prefix ARG is \\[universal-argument], delete the selected window and
select the window that was to the left of the current one."
      (interactive (list (current-prefix-arg)))
      (windmove-delete-in-direction 'left arg))

    (define-command (windmove-delete-up arg)
      "Delete the window above the current one.
If prefix ARG is \\[universal-argument], delete the selected window and
select the window that was above the current one."
      (interactive (list (current-prefix-arg)))
      (windmove-delete-in-direction 'up arg))

    (define-command (windmove-delete-right arg)
      "Delete the window to the right of the current one.
If prefix ARG is \\[universal-argument], delete the selected window and
select the window that was to the right of the current one."
      (interactive (list (current-prefix-arg)))
      (windmove-delete-in-direction 'right arg))

    (define-command (windmove-delete-down arg)
      "Delete the window below the current one.
If prefix ARG is \\[universal-argument], delete the selected window and
select the window that was below the current one."
      (interactive (list (current-prefix-arg)))
      (windmove-delete-in-direction 'down arg))

    (define-command (windmove-delete-default-keybindings . args)
      "Set up keybindings for directional window deletion.
Keys are bound to commands that delete windows in the specified
direction.  Keybindings are of the form PREFIX MODIFIERS-{left,right,up,down},
where PREFIX is a prefix key and MODIFIERS is either a list of modifiers or
a single modifier.
If PREFIX is `none', no prefix is used.  If MODIFIERS is `none',
the keybindings are directly bound to the arrow keys.
Default value of PREFIX is \\`C-x' and MODIFIERS is `shift'."
      (interactive)
      (let ((prefix (and (pair? args) (car args)))
            (modifiers (and (pair? args) (pair? (cdr args)) (cadr args))))
        (unless prefix (set! prefix (list 24))) ; C-x - Emacs's '(?\C-x)
        (when (eq? prefix 'none) (set! prefix #f))
        (set! prefix (ensure-list prefix))
        (unless modifiers (set! modifiers '(shift)))
        (when (eq? modifiers 'none) (set! modifiers #f))
        (set! modifiers (ensure-list modifiers))
        (windmove-install-defaults
         prefix modifiers
         (list (list windmove-delete-left 'left)
               (list windmove-delete-right 'right)
               (list windmove-delete-up 'up)
               (list windmove-delete-down 'down)))))

    ;;----------------------------------------------------------------
    ;; Directional window swap states
    ;;----------------------------------------------------------------

    (define (windmove-swap-states-in-direction dir)
      "Swap the states of the selected window and the window at direction DIR.
When `windmove-wrap-around' is non-nil, takes the window
from the opposite side of the frame."
      (let ((other-window (window-in-direction dir #f
                                               (*windmove-allow-all-windows*)
                                               #f (*windmove-wrap-around*)
                                               'nomini)))
        (cond ((or (not other-window)
                   (window-minibuffer-p other-window))
               (user-error "No window ~a from selected window" dir))
              ((window-minibuffer-p (selected-window))
               (user-error "Can't swap window with the minibuffer"))
              (else
               (window-swap-states #f other-window)))))

    (define-command (windmove-swap-states-left)
      "Swap the states with the window on the left from the current one."
      (interactive)
      (windmove-swap-states-in-direction 'left))

    (define-command (windmove-swap-states-up)
      "Swap the states with the window above from the current one."
      (interactive)
      (windmove-swap-states-in-direction 'up))

    (define-command (windmove-swap-states-down)
      "Swap the states with the window below from the current one."
      (interactive)
      (windmove-swap-states-in-direction 'down))

    (define-command (windmove-swap-states-right)
      "Swap the states with the window on the right from the current one."
      (interactive)
      (windmove-swap-states-in-direction 'right))

    (define-command (windmove-swap-states-default-keybindings . args)
      "Set up keybindings for directional window swap states.
Keys are bound to commands that swap the states of the selected window
with the window in the specified direction.  Keybindings are of the form
MODIFIERS-{left,right,up,down}, where MODIFIERS is either a list of modifiers
or a single modifier.
If MODIFIERS is `none', the keybindings will be directly bound to
the arrow keys.
Default value of MODIFIERS is `shift-super'."
      (interactive)
      (let ((modifiers (and (pair? args) (car args))))
        (unless modifiers (set! modifiers '(shift super)))
        (when (eq? modifiers 'none) (set! modifiers #f))
        (set! modifiers (ensure-list modifiers))
        (windmove-install-defaults
         #f modifiers
         (list (list windmove-swap-states-left 'left)
               (list windmove-swap-states-right 'right)
               (list windmove-swap-states-up 'up)
               (list windmove-swap-states-down 'down)))))

    ;;----------------------------------------------------------------
    ;; The four defcustoms that install the keybindings (`windmove.el:867`)
    ;;----------------------------------------------------------------

    (define *windmove--default-keybindings-type*
      '(choice (const :tag "Don't bind" nil)
               (cons :tag "Bind using"
                     (choice (key-sequence :tag "Prefix")
                             (const :tag "No Prefix" nil))
                     (set :tag "Modifier"
                          :greedy t
                          (const :tag "Meta" meta)
                          (const :tag "Control" control)
                          (const :tag "Shift" shift)
                          (const :tag "Hyper" hyper)
                          (const :tag "Super" super)
                          (const :tag "Alt" alt)))))
    ;; ^ `windmove--default-keybindings-type` (`windmove.el:865`): the
    ;; `:type` of the four options below, kept as its data.

    (define-custom *windmove-default-keybindings* #f
      "Default keybindings for regular windmove commands.
See `windmove-default-keybindings' for more detail."
      :set (lambda (sym val)
             (windmove-install-defaults
              (if (pair? val) (car val) #f)
              (if (pair? val) (cdr val) #f)
              (list (list windmove-left 'left)
                    (list windmove-right 'right)
                    (list windmove-up 'up)
                    (list windmove-down 'down))
              (not (pair? val)))
             (custom-set-default sym val))
      :type *windmove--default-keybindings-type*
      :version "28.1"
      :group 'windmove)

    (define-custom *windmove-display-default-keybindings* #f
      "Default keybindings for windmove directional buffer display commands.
See `windmove-display-default-keybindings' for more detail."
      :set (lambda (sym val)
             (windmove-install-defaults
              (if (pair? val) (car val) #f)
              (if (pair? val) (cdr val) #f)
              (list (list windmove-display-left 'left)
                    (list windmove-display-right 'right)
                    (list windmove-display-up 'up)
                    (list windmove-display-down 'down)
                    (list windmove-display-same-window 48)
                    (list windmove-display-new-frame 102)
                    (list windmove-display-new-tab 116))
              (not (pair? val)))
             (custom-set-default sym val))
      :type *windmove--default-keybindings-type*
      :version "28.1"
      :group 'windmove)

    (define-custom *windmove-delete-default-keybindings* #f
      "Default keybindings for windmove directional window deletion commands.
See `windmove-delete-default-keybindings' for more detail."
      :set (lambda (sym val)
             (windmove-install-defaults
              (if (pair? val) (car val) #f)
              (if (pair? val) (cdr val) #f)
              (list (list windmove-delete-left 'left)
                    (list windmove-delete-right 'right)
                    (list windmove-delete-up 'up)
                    (list windmove-delete-down 'down))
              (not (pair? val)))
             (custom-set-default sym val))
      :type *windmove--default-keybindings-type*
      :version "28.1"
      :group 'windmove)

    (define-custom *windmove-swap-states-default-keybindings* #f
      "Default keybindings for windmove's directional window swap-state commands.
See `windmove-swap-states-default-keybindings' for more detail."
      :set (lambda (sym val)
             (windmove-install-defaults
              (if (pair? val) (car val) #f)
              (if (pair? val) (cdr val) #f)
              (list (list windmove-swap-states-left 'left)
                    (list windmove-swap-states-right 'right)
                    (list windmove-swap-states-up 'up)
                    (list windmove-swap-states-down 'down))
              (not (pair? val)))
             (custom-set-default sym val))
      :type *windmove--default-keybindings-type*
      :version "28.1"
      :group 'windmove)

    ))
