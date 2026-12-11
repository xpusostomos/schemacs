(define-library (schemacs hl-line)
  ;; GNU Emacs's `lisp/hl-line.el' - the local and global minor modes
  ;; that highlight the line point is on.
  ;;
  ;; The highlight is an overlay, so nothing here draws; the renderer
  ;; sees the overlay through `attrs-at-buffer-position', as it sees the
  ;; region's. The local mode is sticky (the buffer's point, whatever
  ;; window shows it); the global mode follows the selected window.
  ;;
  ;; **Departures**, both small and named at their sites:
  ;;
  ;;   * `minibufferp' takes no argument here (it answers whether the
  ;;     minibuffer is *active*), so `global-hl-line-buffers`' default
  ;;     closes over it with a lambda where Emacs passes the symbol.
  ;;   * `featurep` does not exist; the `hl-line-sticky-flag` setter's
  ;;     `(when (featurep 'hl-line) ...)` is therefore the loop alone -
  ;;     the library is loaded by the time the setter exists.
  ;;
  ;; `cursor-face-highlight-mode` (referenced by the buffers predicate)
  ;; is not ported; the predicate reads its buffer-local value, which is
  ;; nil for every buffer here, as it is in an Emacs without the mode.
  ;;--------------------------------------------------------------

  (import
    (scheme base)
    (only (schemacs custom) defgroup define-custom)
    (only (schemacs faces) defface)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs core derived) buffer-match-p)
    (only (schemacs core seq) seq-remove)
    (only (schemacs core syntax-macros) push dolist)
    (only (schemacs subr) add-hook remove-hook)
    (only (schemacs fns) mapc)
    (only (schemacs buffer)
          current-buffer buffer-list buffer-live-p buffer-local-value
          buffer-name get-buffer bufferp with-current-buffer set-buffer
          set-buffer-local-value! save-current-buffer
          *change-major-mode-hook*
          make-overlay overlayp overlay-put overlay-buffer overlay-get
          delete-overlay move-overlay)
    (only (schemacs editfns) point goto-char save-excursion
          line-beginning-position)
    (only (schemacs search) string-match-p)
    (only (schemacs simple)
          redisplay--highlight-overlay-function
          redisplay--unhighlight-overlay-function *pre-redisplay-functions*)
    (only (schemacs frame)
          selected-window window-buffer window-parameter
          set-window-parameter window-minibuffer-p window-point
          *post-command-hook*)
    (only (schemacs window) walk-windows)
    (only (schemacs minibuffer) minibufferp))

  (export hl-line-mode hl-line-mode-variable set!hl-line-mode-variable!
          global-hl-line-mode global-hl-line-mode-variable
          set!global-hl-line-mode-variable!
          hl-line-highlight hl-line-unhighlight hl-line-maybe-unhighlight
          hl-line-make-overlay hl-line-move
          global-hl-line-highlight global-hl-line-highlight-all
          global-hl-line-unhighlight global-hl-line-unhighlight-all
          global-hl-line-maybe-unhighlight global-hl-line-window-redisplay
          hl-line-unload-function
          hl-line-overlay hl-line-overlay-buffer
          set!hl-line-overlay-buffer global-hl-line-overlay
          global-hl-line-overlays hl-line-range-function
          *hl-line-face* *hl-line-sticky-flag* *global-hl-line-sticky-flag*
          *global-hl-line-buffers* *hl-line-overlay-priority*)

  (begin
    ;;----------------------------------------------------------------
    ;; State (`hl-line.el:77-97')
    ;;----------------------------------------------------------------

    ;; `defvar-local`: a getter and a setter over the current buffer's
    ;; slot, like every buffer-local here that is not a user option.
    (define (hl-line-overlay)
      (buffer-local-value (current-buffer) 'hl-line-overlay #f))
    (define (set!hl-line-overlay value)
      (set-buffer-local-value! (current-buffer) 'hl-line-overlay value))

    (define (global-hl-line-overlay)
      (buffer-local-value (current-buffer) 'global-hl-line-overlay #f))
    (define (set!global-hl-line-overlay value)
      (set-buffer-local-value! (current-buffer) 'global-hl-line-overlay value))

    (define global-hl-line-overlays '())
    ;; ^ `global-hl-line-overlays` (`:88`): the overlays the global mode
    ;; keeps in various buffers. A plain variable; nothing `let`-binds
    ;; it.

    (defgroup hl-line ()
      "Highlight the current line."
      :version "21.1"
      :group 'convenience)

    (defface 'hl-line
      '((t (:inherit highlight :extend #t)))
      "Default face for highlighting the current line in Hl-Line mode."
      ':version "22.1" ':group 'hl-line)

    (defface 'hl-line-nonselected
      '((t (:inherit hl-line :extend #t)))
      "Face for highlighting the line with non-selected window's point.
Used only when the value of `global-hl-line-sticky-flag' is `window'."
      ':version "31.1" ':group 'hl-line)

    (define-custom *hl-line-face* 'hl-line
      "Face with which to highlight the current line in Hl-Line mode."
      :type 'face
      :group 'hl-line
      :set (lambda (symbol value)
             (*hl-line-face* value)
             (dolist (buffer (buffer-list))
               (with-current-buffer buffer
                 (when (overlayp (hl-line-overlay))
                   (overlay-put (hl-line-overlay) 'face (*hl-line-face*)))
                 (when (overlayp (global-hl-line-overlay))
                   (overlay-put (global-hl-line-overlay) 'face
                                (*hl-line-face*)))))))

    (define-custom *hl-line-sticky-flag* #t
      "Non-nil means the HL-Line mode highlight appears in all windows.
Otherwise Hl-Line mode will highlight only in the selected
window.  Setting this variable takes effect the next time you use
the command `hl-line-mode' to turn Hl-Line mode on.

This variable has no effect in Global Highlight Line mode.
For that, use `global-hl-line-sticky-flag'."
      :type 'boolean
      :version "22.1"
      :group 'hl-line
      :set (lambda (symbol value)
             (*hl-line-sticky-flag* value)
             (unless value
               (let ((selected (window-buffer (selected-window))))
                 (dolist (buffer (buffer-list))
                   (unless (eq? buffer selected)
                     (with-current-buffer buffer
                       (hl-line-unhighlight))))))))

    (define-custom *global-hl-line-sticky-flag* #f
      "Non-nil means the Global HL-Line mode highlight appears in all windows.
Otherwise Global Hl-Line mode will highlight only in the selected
window.

The value t affects only the case when the current buffer is displayed
in several windows - then the current line of the selected window
is indicated in non-selected windows.

If the value is `all', the Global HL-Line mode affects all windows.
This means that even when point moves in a non-selected window
that displays another buffer, the new position will be updated
to highlight the current line of other buffers.

If the value is `window', then instead of highlighting the line
with buffer's point, the Global HL-Line mode highlights the line
with window's point that might differ from the buffer's point
when the buffer is displayed in multiple windows.

Setting this variable takes effect the next time you use
the command `global-hl-line-mode' to turn Global Hl-Line mode on."
      :type '(choice (const :tag "Disable" nil)
                     (const :tag "Enable for buffer in multiple windows" t)
                     (const :tag "Enable and update in all windows" all)
                     (const :tag "Highlight window-point lines" window))
      :version "24.1"
      :group 'hl-line)

    (define-custom *global-hl-line-buffers*
      (list 'not
            (list 'or
                  (lambda (b)
                    (buffer-local-value b 'cursor-face-highlight-mode #f))
                  (lambda (b)
                    (let ((name (buffer-name b)))
                      (and name (string-match-p "\\` " name))))
                  ;; `minibufferp` takes no argument here; the predicate
                  ;; is handed the buffer, which is ignored.
                  (lambda (b) (minibufferp))))
      "Whether the Global HL-Line mode should be enabled in a buffer.
The predicate is passed as argument to `buffer-match-p', which see.
By default, this mode is disabled in the minibuffer and in buffers
like the completions buffer that enable `cursor-face-highlight-mode'."
      :type '(buffer-predicate :tag "Predicate for `buffer-match-p'")
      :version "31.1")

    (define (hl-line-range-function)
      (buffer-local-value (current-buffer) 'hl-line-range-function #f))
    (define (set!hl-line-range-function value)
      (set-buffer-local-value! (current-buffer) 'hl-line-range-function value))
    ;; ^ `hl-line-range-function` (`:204`): a plain `defvar` that modes
    ;; make buffer-local, so an accessor pair rather than a parameter.

    (define (hl-line-overlay-buffer)
      (buffer-local-value (current-buffer) 'hl-line-overlay-buffer #f))
    (define (set!hl-line-overlay-buffer value)
      (set-buffer-local-value! (current-buffer) 'hl-line-overlay-buffer value))
    ;; ^ `hl-line-overlay-buffer` (`:213`): "Most recently visited buffer
    ;; in which Hl-Line mode is enabled." A `defvar` the mode `setq`s.

    (define-custom *hl-line-overlay-priority* -50
      "Priority used on the overlay used by hl-line."
      :type 'integer
      :version "28.1"
      :group 'hl-line)

    ;;----------------------------------------------------------------
    ;; Hl-Line mode (`hl-line.el:220-284')
    ;;----------------------------------------------------------------

    (define-minor-mode hl-line-mode
      "Toggle highlighting of the current line (Hl-Line mode).

Hl-Line mode is a buffer-local minor mode.  If
`hl-line-sticky-flag' is non-nil, Hl-Line mode highlights the
line about the buffer's point in all windows.  Caveat: the
buffer's point might be different from the point of a
non-selected window.  Hl-Line mode uses the function
`hl-line-highlight' on `post-command-hook' in this case.

When `hl-line-sticky-flag' is nil, Hl-Line mode highlights the
line about point in the selected window only."
      :group 'hl-line
      ;; If the global mode is switched on, then `M-x hl-line-mode'
      ;; should switch the mode off in this buffer.
      (when (and (global-hl-line-mode-variable) (eq? arg 'toggle))
        (set!hl-line-mode-variable! #f)
        (set!global-hl-line-mode-variable! #f)
        (global-hl-line-unhighlight))
      (if (hl-line-mode-variable)
          (begin
            ;; In case `kill-all-local-variables' is called.
            (add-hook *change-major-mode-hook* hl-line-unhighlight #f #t)
            (hl-line-highlight)
            (set!hl-line-overlay-buffer (current-buffer))
            (add-hook *post-command-hook* hl-line-highlight #f #t))
          (begin
            (remove-hook *post-command-hook* hl-line-highlight #t)
            (hl-line-unhighlight)
            (remove-hook *change-major-mode-hook* hl-line-unhighlight #t))))

    (define (hl-line-make-overlay)
      (let ((ol (make-overlay (point) (point))))
        (overlay-put ol 'priority (*hl-line-overlay-priority*)) ;(bug#16192)
        (overlay-put ol 'face (*hl-line-face*))
        ol))

    (define (hl-line-highlight)
      "Activate the Hl-Line overlay on the current line."
      (if (hl-line-mode-variable)	; Might be changed outside the mode function.
          (begin
            (unless (overlayp (hl-line-overlay))
              (set!hl-line-overlay (hl-line-make-overlay))) ; To be moved.
            (overlay-put (hl-line-overlay)
                         'window
                         (if (*hl-line-sticky-flag*) #f (selected-window)))
            (hl-line-move (hl-line-overlay))
            (hl-line-maybe-unhighlight))
          (hl-line-unhighlight)))

    (define (hl-line-unhighlight)
      "Deactivate the Hl-Line overlay on the current line."
      (when (overlayp (hl-line-overlay))
        (delete-overlay (hl-line-overlay))
        (set!hl-line-overlay #f)))

    (define (hl-line-maybe-unhighlight)
      "Maybe deactivate the Hl-Line overlay on the current line.
Specifically, when `hl-line-sticky-flag' is nil deactivate all
such overlays in all buffers except the current one."
      (let ((hlob (hl-line-overlay-buffer))
            (curbuf (current-buffer)))
        (when (and (buffer-live-p hlob)
                   (not (*hl-line-sticky-flag*))
                   (not (eq? curbuf hlob))
                   (not (minibufferp)))
          (with-current-buffer hlob
            (hl-line-unhighlight)))
        (when (and (overlayp (hl-line-overlay))
                   (eq? (overlay-buffer (hl-line-overlay)) curbuf))
          (set!hl-line-overlay-buffer curbuf))))

    ;;----------------------------------------------------------------
    ;; Global Hl-Line mode (`hl-line.el:290-405')
    ;;----------------------------------------------------------------

    (define-minor-mode global-hl-line-mode
      "Toggle line highlighting in all buffers (Global Hl-Line mode).

If `global-hl-line-sticky-flag' is non-nil, Global Hl-Line mode
highlights the line about the current buffer's point in all live
windows.

If `global-hl-line-sticky-flag' is customized to `window',
then instead of highlighting the line with buffer's point,
this mode highlights the line with window's point that might differ from
the buffer's point when the buffer is displayed in multiple windows.
In this case this mode uses the function
`global-hl-line-window-redisplay' on `pre-redisplay-functions'.

Global-Hl-Line mode uses the function `global-hl-line-highlight'
on `post-command-hook'."
      :global #t
      :group 'hl-line
      (if (global-hl-line-mode-variable)
          (cond
           ((eq? (*global-hl-line-sticky-flag*) 'window)
            (add-hook *pre-redisplay-functions*
                      global-hl-line-window-redisplay))
           (else
            ;; In case `kill-all-local-variables' is called.
            (add-hook *change-major-mode-hook* global-hl-line-unhighlight)
            (global-hl-line-highlight-all)
            (add-hook *post-command-hook*
                      (if (eq? (*global-hl-line-sticky-flag*) 'all)
                          global-hl-line-highlight-all
                          global-hl-line-highlight))))
          (cond
           ((eq? (*global-hl-line-sticky-flag*) 'window)
            (remove-hook *pre-redisplay-functions*
                         global-hl-line-window-redisplay)
            (walk-windows
             (lambda (window)
               (redisplay--unhighlight-overlay-function
                (window-parameter window 'hl-line-overlay))
               (set-window-parameter window 'hl-line-overlay #f))
             #t #t))
           (else
            (global-hl-line-unhighlight-all)
            (remove-hook *post-command-hook* global-hl-line-highlight)
            (remove-hook *post-command-hook* global-hl-line-highlight-all)
            (remove-hook *change-major-mode-hook*
                         global-hl-line-unhighlight)))))

    (define (global-hl-line-highlight)
      "Highlight the current line in the current window."
      (when (and (global-hl-line-mode-variable) ; Might be changed outside the mode function.
                 (buffer-match-p (*global-hl-line-buffers*)
                                 (current-buffer)))
        (unless (window-minibuffer-p)
          (unless (overlayp (global-hl-line-overlay))
            (set!global-hl-line-overlay (hl-line-make-overlay))) ; To be moved.
          (unless (memq (global-hl-line-overlay) global-hl-line-overlays)
            (push (global-hl-line-overlay) global-hl-line-overlays))
          (overlay-put (global-hl-line-overlay) 'window
                       (if (*global-hl-line-sticky-flag*)
                           #f
                           (selected-window)))
          (hl-line-move (global-hl-line-overlay))
          (global-hl-line-maybe-unhighlight))))

    (define (global-hl-line-highlight-all)
      "Highlight the current line in all live windows."
      (walk-windows (lambda (w)
                      (with-current-buffer (window-buffer w)
                        (global-hl-line-highlight)))
                    #f #t))

    (define (global-hl-line-unhighlight)
      "Deactivate the Global-Hl-Line overlay on the current line."
      (when (overlayp (global-hl-line-overlay))
        (delete-overlay (global-hl-line-overlay))
        (set!global-hl-line-overlay #f)))

    (define (global-hl-line-maybe-unhighlight)
      "Maybe deactivate the Global-Hl-Line overlay on the current line.
Specifically, when `global-hl-line-sticky-flag' is nil deactivate
all such overlays in all buffers except the current one."
      (set! global-hl-line-overlays
            (seq-remove (lambda (ov) (not (overlay-buffer ov)))
                        global-hl-line-overlays))
      (mapc (lambda (ov)
              (let ((ovb (overlay-buffer ov)))
                (when (and (not (*global-hl-line-sticky-flag*))
                           (not (eq? ovb (current-buffer)))
                           (not (minibufferp)))
                  (with-current-buffer ovb
                    (global-hl-line-unhighlight)))))
            global-hl-line-overlays))

    (define (global-hl-line-unhighlight-all)
      "Deactivate all Global-Hl-Line overlays."
      (mapc (lambda (ov)
              (let ((ovb (overlay-buffer ov)))
                (when (bufferp ovb)
                  (with-current-buffer ovb
                    (global-hl-line-unhighlight)))))
            global-hl-line-overlays)
      (set! global-hl-line-overlays '()))

    (define (global-hl-line-window-redisplay window)
      "Highlight the overlay that indicates the line with window's point."
      (let ((rol (window-parameter window 'hl-line-overlay)))
        (with-current-buffer (window-buffer window)
          (if (buffer-match-p (*global-hl-line-buffers*) (current-buffer))
              (let* ((bounds
                      (save-excursion
                        (goto-char (window-point window))
                        (if (hl-line-range-function)
                            ((hl-line-range-function))
                            (cons (line-beginning-position)
                                  (line-beginning-position 2)))))
                     (new (redisplay--highlight-overlay-function
                           (car bounds) (cdr bounds) window rol
                           (if (eq? window (selected-window))
                               'hl-line 'hl-line-nonselected))))
                (unless (equal? new rol)
                  (set-window-parameter window 'hl-line-overlay new)))
              (redisplay--unhighlight-overlay-function rol)))))

    ;;----------------------------------------------------------------
    ;; Movement and unloading (`hl-line.el:366-390')
    ;;----------------------------------------------------------------

    (define (hl-line-move overlay)
      "Move the Hl-Line overlay.
If `hl-line-range-function' is non-nil, move the OVERLAY to the position
where the function returns.  If `hl-line-range-function' is nil, fill
the line including the point by OVERLAY."
      (let ((tmp #f) (b #f) (e #f))
        (if (hl-line-range-function)
            (begin
              (set! tmp ((hl-line-range-function)))
              (set! b (car tmp))
              (set! e (cdr tmp)))
            (begin
              (set! tmp #t)
              (set! b (line-beginning-position))
              (set! e (line-beginning-position 2))))
        (if tmp
            (move-overlay overlay b e)
            (move-overlay overlay 1 1))))

    (define (hl-line-unload-function)
      "Unload the Hl-Line library."
      (global-hl-line-mode -1)
      (save-current-buffer
       (lambda ()
         (dolist (buffer (buffer-list))
           (set-buffer buffer)
           (when (hl-line-mode-variable) (hl-line-mode -1)))))
      ;; continue standard unloading
      #f)))
