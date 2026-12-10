(define-library (schemacs winner)
  ;; GNU Emacs's `lisp/winner.el' - "Restore old window configurations":
  ;; a global minor mode that records the window configuration after
  ;; every command and can put an earlier one back (`winner-undo',
  ;; `winner-redo').
  ;;
  ;; The functions are Emacs's, in the file's order, with its
  ;; docstrings. The options are `define-custom` parameters and are
  ;; read by calling them; `winner-mode-hook' and
  ;; `winner-mode-off-hook' keep their bare names because they are the
  ;; user interface. The internal `defvar's are plain variables set
  ;; with `set!'.
  ;;
  ;; The generalized-variable places winner.el writes with `setf',
  ;; generalized `push' and `cl-letf' are `(schemacs core gv)`'s:
  ;; `(alist-get FRAME winner-currents)`, `(window-point WIN)`,
  ;; `(cddr ENTRY)`, `(window-buffer MINIWIN)`, `(window-point
  ;; MINIWIN)` and `winner-active-region`'s own setter, which Emacs
  ;; declares with `(declare (gv-setter ...))` inside the function and
  ;; which is registered here with `gv-define-simple-setter` right
  ;; after it (a Scheme lambda is the same registration).
  ;;
  ;; **Emacs writes five loops with `cl-loop'**, which this tree does
  ;; not port; each is the same walk as a named `let`, and the comment
  ;; beside it says which loop of the C it is.
  ;;
  ;; **`last-command` is compared with the *procedure* here**, where
  ;; Emacs compares the symbol: this tree's command loop stores the
  ;; command itself in `this-command`/`last-command` (a symbol when a
  ;; command renames itself, as Magit's and windmove's do).

  (import
   (scheme base)
   (only (schemacs subr) user-error add-hook remove-hook)
   (only (schemacs fns) sort mapc)
   (only (schemacs custom) defgroup define-custom custom-set-default)
   (only (schemacs cus-edit) setopt)
   (only (schemacs core gv) incf setf gv-define-simple-setter)
   (only (schemacs core cl-macs) cl-letf)
   (only (schemacs core ring)
         make-ring ring-insert ring-remove ring-ref ring-length
         ring-empty-p)
   (only (schemacs core syntax-macros) dolist push)
   (only (schemacs core easy-mmode) define-minor-mode)
   ;; `define-minor-mode`'s generated interactive form reads these
   ;; (it is `eval`ed in this library's module when a key reaches the
   ;; mode); without them `M-x winner-mode` raises "Unbound variable:
   ;; current-prefix-arg" and the command loop swallows it.
   (only (schemacs command) define-command
         current-prefix-arg uarg->integer)
   (only (schemacs keymap)
         defvar-keymap keymap-set keymap-unset keymap-by-name)
   (only (schemacs frame)
         *current-frame* *post-command-hook*
         selected-frame selected-window frame-list frame-live-p
         minibuffer-window window-edges window-list window-point window-buffer
         window-live-p window-height window-total-height
         window-minibuffer-p minibuffer-window-active-p with-selected-frame
         select-window)
   (only (schemacs window)
         with-selected-window
         enlarge-window other-window delete-window one-window-p
         current-window-configuration set-window-configuration
         *window-configuration-change-hook*)
   (only (schemacs simple)
         *this-command* *last-command* mark set-mark region-active-p
         activate-mark deactivate-mark)
   (only (schemacs buffer) buffer-name buffer-live-p set-buffer
         save-current-buffer current-buffer with-current-buffer)
   (only (schemacs editfns) point message)
   (only (schemacs minibuffer) minibuffer-depth *minibuffer-setup-hook*)
   (only (schemacs select) *select-enable-primary*)
   (only (schemacs search) string-match))

  (export
   *winner-dont-bind-my-keys* *winner-ring-size* *winner-boring-buffers*
   *winner-boring-buffers-regexp* winner-mode-hook winner-mode-off-hook
   winner-mode winner-mode-variable winner-undo winner-redo
   winner-active-region winner--set-dont-bind-my-keys
   winner-mode-map winner-repeat-map
   winner-sorted-window-list winner-win-data winner-conf winner-remember
   winner-configuration winner-ring winner-insert-if-new
   winner-change-fun winner-save-old-configurations
   winner-save-unconditionally winner-save-conditionally
   winner-set-conf winner-make-point-alist winner-get-point winner-set
   winner-undo-this
   winner-currents winner-ring-alist winner-last-command
   winner-last-frames winner-modified-list winner-point-alist
   winner-undo-frame winner-pending-undo-ring winner-undo-counter
   winner-undone-data)

  (begin

    (defgroup winner ()
      "Restoring window configurations."
      :group '(windows))

    ;;----------------------------------------------------------------
    ;; The active region, and its setter - `winner.el:37'
    ;;----------------------------------------------------------------

    (define (winner-active-region)
      "Return t if the mark is active and it is not at the same place
as the beginning of the buffer."
      (region-active-p))

    ;; Emacs: `(declare (gv-setter (lambda (store) (if ,store
    ;; (activate-mark) (deactivate-mark)))))'. The declaration form has
    ;; no Scheme counterpart; the registration is the same one.
    (gv-define-simple-setter
     winner-active-region
     (lambda (store)
       (if store (activate-mark) (deactivate-mark))))

    ;;----------------------------------------------------------------
    ;; `winner-dont-bind-my-keys' and the other options - `winner.el:47'
    ;;----------------------------------------------------------------

    (define (winner--set-dont-bind-my-keys symbol value)
      ;; "Non-nil means do not bind default keys in Winner mode." The
      ;; C's `(boundp 'winner-mode-map)` asks whether the map exists
      ;; yet; a Scheme binding cannot be asked with `boundp`, and this
      ;; tree's keymaps are registered by label when `defvar-keymap`
      ;; runs, so `keymap-by-name` is the same question.
      ;;--------------------------------------------------------------
      (let ((map (keymap-by-name 'winner-mode-map)))
        (when map
          (if value
              (begin (keymap-unset map "C-c <left>")
                     (keymap-unset map "C-c <right>"))
              ;; Default bindings.
              (begin
                (keymap-set map "C-c <left>" winner-undo)
                (keymap-set map "C-c <right>" winner-redo)))))
      symbol)

    (define-custom *winner-dont-bind-my-keys* #f
      "Non-nil means do not bind default keys in Winner mode."
      :type 'boolean
      :set (lambda (symbol value)
             (winner--set-dont-bind-my-keys symbol value)
             (custom-set-default symbol value)))

    (define-custom *winner-ring-size* 200
      "Maximum number of stored window configurations per frame."
      :type 'natnum)

    (define-custom *winner-boring-buffers* '("*Completions*")
      "List of buffer names whose windows `winner-undo' will not restore.
You may want to include buffer names such as *Help*, *Apropos*,
*Buffer List*, *info* and *Compile-Log*."
      :type '(repeat string))

    (define-custom *winner-boring-buffers-regexp* #f
      "`winner-undo' will not restore windows with buffers matching this regexp."
      :type '(choice (regexp :tag "Regexp")
                     (const :tag "Not Set" nil))
      :version "27.1")

    ;;----------------------------------------------------------------
    ;; Saving old configurations - `winner.el:88'
    ;;----------------------------------------------------------------

    (define (winner-sorted-window-list)
      ;; "List the windows according to their edges."
      ;; Emacs: `(cl-loop for a in (window-edges x) for b in
      ;; (window-edges y) while (= a b) finally return (< a b))'.
      ;;--------------------------------------------------------------
      (sort (window-list #f 0)
            (lambda (x y)
              (let loop ((a (window-edges x)) (b (window-edges y)))
                (cond ((null? a) #f)
                      ((null? b) #f)
                      ((= (car a) (car b)) (loop (cdr a) (cdr b)))
                      (else (< (car a) (car b))))))))

    (define (winner-win-data)
      ;; "Essential properties of the windows in the selected frame."
      ;; Emacs: `(cl-loop for win in ... collect (cons (window-edges
      ;; win) (window-buffer win)))'.
      ;;--------------------------------------------------------------
      (map (lambda (win) (cons (window-edges win) (window-buffer win)))
           (winner-sorted-window-list)))

    ;; "This variable is updated with the current window configuration
    ;; every time it changes."
    (define winner-currents '())

    (define (winner-conf)
      ;; "The current configuration (+ the buffers involved)."
      ;;--------------------------------------------------------------
      (cons (current-window-configuration) (winner-win-data)))

    (define (winner-remember)
      ;; "Save current configuration. (Called below by
      ;; `winner-save-old-configurations')."
      ;;--------------------------------------------------------------
      (setf (alist-get (selected-frame) winner-currents) (winner-conf)))

    (define (winner-configuration . args)
      ;; "Consult `winner-currents'."
      ;;--------------------------------------------------------------
      (let ((frame (and (pair? args) (car args))))
        (or (let ((cell (assq (or frame (selected-frame)) winner-currents)))
              (and cell (cdr cell)))
            (with-selected-frame (or frame (selected-frame))
              (winner-conf)))))

    ;; "This variable contains the window configuration rings. The key
    ;; in this alist is the frame."
    (define winner-ring-alist '())

    (define (winner-ring frame)
      ;; "Find the right ring. If it does not exist, create one."
      ;;--------------------------------------------------------------
      (or (let ((cell (assq frame winner-ring-alist)))
            (and cell (cdr cell)))
          (let ((ring (make-ring (*winner-ring-size*))))
            (ring-insert ring (winner-configuration frame))
            (push (cons frame ring) winner-ring-alist)
            ring)))

    ;; "If the same command is called several times in a row, we only
    ;; save one window configuration."
    (define winner-last-command #f)

    ;; "Frames affected by the previous command."
    (define winner-last-frames '())

    (define (winner-equal a b)
      "Return t if two Winner configurations (as produced by `winner-conf') are equal."
      (equal? (cdr a) (cdr b)))

    (define (winner-insert-if-new frame)
      ;; "Save the current window configuration, if it has changed. If
      ;; so return frame, otherwise return nil."
      ;;--------------------------------------------------------------
      (unless (or (memq frame winner-last-frames)
                  (eq? (*this-command*) winner-redo))
        (let ((conf (winner-configuration frame))
              (ring (winner-ring frame)))
          (when (and (not (ring-empty-p ring))
                     (winner-equal conf (ring-ref ring 0)))
            ;; "When the previous configuration was very similar, keep
            ;; only the latest."
            (ring-remove ring 0))
          (ring-insert ring conf)
          (push frame winner-last-frames)
          frame)))

    ;;----------------------------------------------------------------
    ;; Hooks - `winner.el:171'
    ;;----------------------------------------------------------------

    ;; "Frames affected by the current command."
    (define winner-modified-list '())

    (define (winner-change-fun)
      ;; "Called whenever the window configuration changes (a
      ;; `window-configuration-change-hook')."
      ;;
      ;; "Cull dead frames." Emacs: `(cl-loop for frame in
      ;; winner-modified-list if (frame-live-p frame) collect frame)'.
      ;;--------------------------------------------------------------
      (set! winner-modified-list
            (let loop ((rest winner-modified-list) (acc '()))
              (cond ((null? rest) (reverse acc))
                    ((frame-live-p (car rest))
                     (loop (cdr rest) (cons (car rest) acc)))
                    (else (loop (cdr rest) acc)))))
      (unless (or (memq (selected-frame) winner-modified-list)
                  (not (= 0 (minibuffer-depth))))
        (push (selected-frame) winner-modified-list)))

    (define (winner-save-old-configurations)
      ;; "Used as `post-command-hook'."
      ;;--------------------------------------------------------------
      (when (zero? (minibuffer-depth))
        (unless (eq? (*this-command*) winner-last-command)
          (set! winner-last-frames '())
          (set! winner-last-command (*this-command*)))
        (dolist (frame winner-modified-list)
          (if (frame-live-p frame)
              (winner-insert-if-new frame)))
        (set! winner-modified-list '())
        (winner-remember)))

    (define (winner-save-unconditionally)
      ;; "A `minibuffer-setup-hook'."
      ;;--------------------------------------------------------------
      (unless (eq? (*this-command*) winner-last-command)
        (set! winner-last-frames '())
        (set! winner-last-command (*this-command*)))
      (winner-insert-if-new (selected-frame))
      (winner-remember))

    (define (winner-save-conditionally)
      ;; "Called by `winner-undo' before 'undoing'."
      ;;--------------------------------------------------------------
      (when (zero? (minibuffer-depth))
        (winner-save-unconditionally)))

    ;;----------------------------------------------------------------
    ;; Restoring configurations - `winner.el:238'
    ;;----------------------------------------------------------------

    (define (winner-set-conf winconf)
      ;; "Works almost as `set-window-configuration', but does not
      ;; change the contents or the size of the minibuffer, and tries
      ;; to preserve the selected window."
      ;;--------------------------------------------------------------
      (let* ((miniwin (minibuffer-window))
             (chosen (selected-window))
             (minisize (window-total-height miniwin)))
        (cl-letf (((window-buffer miniwin)) ((window-point miniwin)))
          (set-window-configuration winconf))
        (cond ((window-live-p chosen) (select-window chosen))
              ((window-minibuffer-p) (other-window 1)))
        (when (not (= minisize (window-total-height miniwin)))
          (with-selected-window miniwin
            (enlarge-window (- minisize (window-total-height)))))))

    (define winner-point-alist '())
    ;; "`set-window-configuration' restores old points and marks. This
    ;; is not what we want, so we make a list of the 'real' (i.e. new)
    ;; points and marks before undoing window configurations.
    ;; Format of entries: (buffer (mark . mark-active) (window . point) ..)"

    (define (winner-make-point-alist)
      ;; Emacs's loop: `with alist, for win in (window-list nil 0), for
      ;; entry = (or (assq (window-buffer win) alist) (car (push LIST
      ;; alist))), do (push (cons win (window-point win)) (cddr entry)),
      ;; finally return alist'.
      ;;--------------------------------------------------------------
      (save-current-buffer
       (lambda ()
         (let loop ((wins (window-list #f 0)) (alist '()))
           (if (null? wins)
               alist
               (let* ((win (car wins))
                      (buf (window-buffer win))
                      (cell (assq buf alist))
                      (entry (or (and cell (cdr cell))
                                 (let ((new (list (set-buffer buf)
                                                  (cons (mark #t)
                                                        (winner-active-region)))))
                                   (set! alist (cons new alist))
                                   new))))
                 (push (cons win (window-point win)) (cddr entry))
                 (loop (cdr wins) alist)))))))

    (define (winner-get-point buf win)
      ;; "Consult (and possibly extend) `winner-point-alist'. Returns
      ;; nil if buf no longer exists."
      ;;--------------------------------------------------------------
      (when (buffer-name buf)
        (let ((entry (assq buf winner-point-alist)))
          (cond
           (entry
            (or (let ((cell (assq win (cddr entry))))
                  (and cell (cdr cell)))
                (let ((cell (assq #f (cddr entry))))
                  (and cell (cdr cell)))
                (with-current-buffer buf
                  (push (cons #f (point)) (cddr entry))
                  (point))))
           (else
            (with-current-buffer buf
              (push (list buf
                          (cons (mark #t) (winner-active-region))
                          (cons #f (point)))
                    winner-point-alist)
              (point)))))))

    (define (winner-set conf)
      ;; "Make sure point does not end up in the minibuffer and delete
      ;; windows displaying dead or boring buffers, cf.
      ;; `winner-boring-buffers' and `winner-boring-buffers-regexp'.
      ;; Return nil if all the windows should be deleted. Preserve
      ;; correct points and marks."
      ;;--------------------------------------------------------------
      (let* ((buffers '())
             (alive
              ;; "Possibly update `winner-point-alist'." Emacs:
              ;; `(cl-loop for buf in (mapcar #'cdr (cdr conf)) for pos
              ;; = (winner-get-point buf nil) if (and pos (not (memq
              ;; buf buffers))) do (push buf buffers) collect pos)'.
              (let loop ((rest (map cdr (cdr conf))) (acc '()))
                (if (null? rest)
                    (reverse acc)
                    (let* ((buf (car rest))
                           (pos (winner-get-point buf #f)))
                      ;; The `do' is conditional and the `collect' is
                      ;; not: a position is collected for every window
                      ;; of the configuration, while the buffer list
                      ;; holds each buffer once.
                      (when (and pos (not (memq buf buffers)))
                        (push buf buffers))
                      (loop (cdr rest) (cons pos acc)))))))
        (winner-set-conf (car conf))
        (let ((xwins '()))             ; to be deleted
          ;; "Restore points."
          (dolist (win (winner-sorted-window-list))
            (unless (and (pair? alive)
                         (begin (set! alive (cdr alive)) #t)
                         (begin
                           (setf (window-point win)
                                 (winner-get-point (window-buffer win) win))
                           #t)
                         (not (or (member (buffer-name (window-buffer win))
                                          (*winner-boring-buffers*))
                                  (and (*winner-boring-buffers-regexp*)
                                       (string-match
                                        (*winner-boring-buffers-regexp*)
                                        (buffer-name (window-buffer win)))))))
              (push win xwins)))       ; "delete this window"
          ;; "Restore marks. `winner-undo' shouldn't update the
          ;; selection (Bug#28631) when `select-enable-primary' is
          ;; non-nil."
          (unless (*select-enable-primary*)
            (save-current-buffer
             (lambda ()
               (for-each
                (lambda (buf)
                  (let ((entry (cadr (assq buf winner-point-alist))))
                    (set-buffer buf)
                    (set-mark (car entry))
                    (setf (winner-active-region) (cdr entry))))
                buffers))))
          ;; "Delete windows, whose buffers are dead or boring. Return
          ;; t if this is still a possible configuration."
          (if (null? xwins)
              #f
              (begin
                (mapc delete-window (cdr xwins)) ; "delete all but one"
                (if (one-window-p #t)
                    #f
                    (begin
                      (delete-window (car xwins))
                      #t)))))))

    ;;----------------------------------------------------------------
    ;; Winner mode - `winner.el:310'
    ;;----------------------------------------------------------------

    (defvar-keymap winner-mode-map
      :doc "Keymap for Winner mode.")

    (define-minor-mode winner-mode
      "Toggle Winner mode on or off.

Winner mode is a global minor mode that records the changes in
the window configuration (i.e. how the frames are partitioned
into windows) so that the changes can be \"undone\" using the
command `winner-undo'.  By default this one is bound to the key
sequence \\`C-c <left>'.  If you change your mind (while undoing),
you can press \\`C-c <right>' (calling `winner-redo').

If you use `tab-bar-mode', consider using `tab-bar-history-mode', as
`winner-mode' is unaware of tab switching, and might turn the window
configuration of the current tab to another's (old) window
configuration.  `tab-bar-history-mode' provides tab-specific window
configuration history avoiding this problem."
      :global #t
      (if (winner-mode-variable)
          (begin
            (add-hook *window-configuration-change-hook* winner-change-fun)
            (add-hook *post-command-hook* winner-save-old-configurations)
            (add-hook *minibuffer-setup-hook* winner-save-unconditionally)
            (set! winner-modified-list (frame-list))
            (winner-save-old-configurations))
          (begin
            (remove-hook *window-configuration-change-hook* winner-change-fun)
            (remove-hook *post-command-hook* winner-save-old-configurations)
            (remove-hook *minibuffer-setup-hook* winner-save-unconditionally))))

    ;; `define-minor-mode` defines `winner-mode-hook` itself, as Emacs's
    ;; macro `defvar`s it; the option is declared *after* the mode so the
    ;; custom machinery's writer is the binding the mode's `run-hooks`
    ;; reads. (In Emacs `defcustom` and `defvar` compose, so its line
    ;; stands before the mode.)
    (define-custom winner-mode-hook '()
      "Functions to run whenever Winner mode is turned on or off."
      :type 'hook)

    (define-custom winner-mode-off-hook '()
      "Functions to run whenever Winner mode is turned off."
      :type 'hook)

    ;; "Inspired by undo (simple.el)"

    (define winner-undo-frame #f)

    (define winner-pending-undo-ring #f)
    ;; "The ring currently used by `winner-undo'."
    (define winner-undo-counter #f)
    (define winner-undone-data '())     ; "There confs have been passed."

    (define-command (winner-undo)
      "Switch back to an earlier window configuration saved by Winner mode.
In other words, \"undo\" changes in window configuration."
      (interactive)
      (if (not (winner-mode-variable))
          (error "Winner mode is turned off")
          (begin
            (unless (and (eq? (*last-command*) winner-undo)
                         (eq? winner-undo-frame (selected-frame)))
              (winner-save-conditionally) ; "current configuration->stack"
              (set! winner-undo-frame (selected-frame))
              (set! winner-point-alist (winner-make-point-alist))
              (set! winner-pending-undo-ring (winner-ring (selected-frame)))
              (set! winner-undo-counter 0)
              (set! winner-undone-data (list (winner-win-data))))
            (incf winner-undo-counter)  ; "starting at 1"
            (when (and (winner-undo-this)
                       (not (window-minibuffer-p)))
              (message "Winner undo (%d / %d)"
                       winner-undo-counter
                       (- (ring-length winner-pending-undo-ring) 1))))))

    (define (winner-undo-this)
      ;; "The heart of winner undo."
      ;; Emacs: `cl-loop' with `cl-return' in each arm.
      ;;--------------------------------------------------------------
      (let loop ()
        (cond
         ((>= winner-undo-counter (ring-length winner-pending-undo-ring))
          (message "No further window configuration undo information")
          #f)
         ((and                          ; "If possible configuration"
           (winner-set (ring-ref winner-pending-undo-ring
                                 winner-undo-counter))
           ;; ".. and new configuration"
           (let ((data (winner-win-data)))
             (and (not (member data winner-undone-data))
                  (begin
                    (push data winner-undone-data)
                    #t))))
          #t)                           ; ".. then everything is fine."
         (else ;; "Otherwise, discharge it (and try the next one)."
          (ring-remove winner-pending-undo-ring winner-undo-counter)
          (loop)))))

    (define-command (winner-redo)
      "Cancel the current sequence of `winner-undo' commands.
This restores the window configuration before that sequence.  If any
other command has intervened, `winner-redo' is no longer applicable;
but the configuration can then be restored with `winner-undo'."
      (interactive)
      (if (eq? (*last-command*) winner-undo)
          (begin
            (winner-set
             (if (zero? (minibuffer-depth))
                 (ring-remove winner-pending-undo-ring 0)
                 (ring-ref winner-pending-undo-ring 0)))
            (unless (eq? (selected-window) (minibuffer-window))
              (message "Winner undid undo")))
          (user-error "Previous command was not a `winner-undo'")))

    ;; `winner-repeat-map` (`winner.el:338') names the two commands, so
    ;; it is made after them for the same reason as the `setopt' below:
    ;; a Scheme keymap holds the procedure, not the symbol.
    (defvar-keymap winner-repeat-map
      :doc "Keymap to repeat winner key sequences.  Used in `repeat-mode'."
      :repeat #t
      "<left>" winner-undo
      "<right>" winner-redo)

    ;; `(setopt winner-dont-bind-my-keys winner-dont-bind-my-keys)'
    ;; (`winner.el:334') runs the option's `:set', which installs the
    ;; default keys. It sits at the end here because this tree's
    ;; `keymap-set` stores the command *procedure*; Emacs stores the
    ;; symbol and resolves it at keypress, so its line runs before the
    ;; commands are defined and this one cannot.
    (setopt *winner-dont-bind-my-keys* (*winner-dont-bind-my-keys*))

    ))
