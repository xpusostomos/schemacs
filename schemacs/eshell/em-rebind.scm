(define-library (schemacs eshell em-rebind)
  ;; GNU Emacs's `lisp/eshell/em-rebind.el' in file order.
  ;;
  ;; Named departures:
  ;;   * Options are starred `define-custom` parameters; hooks keep
  ;;     Emacs's unstarred names.  `eshell-rebind-keys-alist` is a
  ;;     parameter plus a buffer-local accessor pair, because
  ;;     `eshell-hist` adds its keys buffer-locally; those definitions
  ;;     moved here from `em-hist.scm' when this library was ported.
  ;;   * The internal variables `eshell-input-keymap',
  ;;     `eshell-previous-point' and `eshell-lock-keymap' are
  ;;     buffer-local accessor pairs (Emacs `defvar' +
  ;;     `make-local-variable'), and `overriding-local-map' is not
  ;;     made local: this tree's `overriding-local-map` is a parameter
  ;;     in `keyboard.scm`, and em-rebind never sets it.
  ;;   * The keymap keys are written with `(kbd ...)`, this tree's
  ;;     event-vector representation.
  ;;   * `this-command` is a procedure value here, so command
  ;;     comparisons go through the command name helper.
  ;;   * Markers are coerced through `%pos` where Emacs allows marker
  ;;     arithmetic.
  ;;   * `delete-char`'s optional KILLFLAG is not carried in
  ;;     `cmds.scm` (a named departure there), so `eshell-delete-
  ;;     backward-char` passes only the count.

  (import
    (scheme base)
    (only (guile) procedure-name while)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs character) kbd)
    (only (schemacs data) /=)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs keymap)
          defvar-keymap define-key make-sparse-keymap set-keymap-parent)
    (only (schemacs buffer)
          current-buffer buffer-local-value set-buffer-local-value!
          use-local-map)
    (only (schemacs editfns)
          point point-max goto-char eobp bolp message
          line-end-position save-excursion)
    (only (schemacs marker) markerp marker-position)
    (only (schemacs cmds) beginning-of-line delete-char)
    (only (schemacs simple) *this-command* kill-region backward-kill-word)
    (only (schemacs command)
          define-command prefix-numeric-value command-record-of
          command-name)
    (only (schemacs dispnew) beep)
    (only (schemacs subr) add-hook ignore-errors)
    (only (schemacs process) process-send-eof)
    (only (schemacs frame) *pre-command-hook* *post-command-hook*)
    (only (schemacs eshell esh-mode)
          *eshell-non-interactive-p* eshell-mode-map eshell-mode-hook
          eshell-last-output-end eshell-kill-input
          eshell-life-is-too-much)
    (only (schemacs eshell esh-cmd) eshell-head-process))

  (export
   eshell-rebind-load-hook *eshell-rebind-keys-alist*
   eshell-rebind-keys-alist set!eshell-rebind-keys-alist
   *eshell-confine-point-to-input* *eshell-error-if-move-away*
   *eshell-remap-previous-input* *eshell-cannot-leave-input-list*
   eshell-rebind-mode-map eshell-rebind-mode
   eshell-input-keymap set!eshell-input-keymap
   eshell-previous-point set!eshell-previous-point
   eshell-lock-keymap set!eshell-lock-keymap
   eshell-rebind-initialize eshell-lock-local-map
   eshell-save-previous-point eshell-point-within-input-p
   eshell-rebind-input-map eshell-setup-input-keymap
   eshell-delete-backward-char eshell-delchar-or-maybe-eof)

  (begin

    (define (%non-nil? x)
      (and x (not (null? x)) #t))

    (define (%pos p)
      (if (markerp p) (marker-position p) p))

    (define (eshell-input-keymap . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-input-keymap #f)))
    (define (set!eshell-input-keymap value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-input-keymap value)))

    (define (eshell-previous-point . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-previous-point #f)))
    (define (set!eshell-previous-point value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-previous-point value)))

    (define (eshell-lock-keymap . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-lock-keymap #f)))
    (define (set!eshell-lock-keymap value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-lock-keymap value)))

    (defgroup eshell-rebind ()
      "This module allows for special keybindings that only take effect
while the point is in a region of input text.  The default
keybindings mimic the bindings used in other shells when the user
is editing new input text.

For example, it binds C-u to kill the current input text and C-w
to `backward-kill-word'.  If the history module is enabled, it
also binds C-p and C-n to move through the input history, etc.

If `eshell-confine-point-to-input' is non-nil, this module prevents
certain commands from causing the point to leave the input area, such
as `backward-word', `previous-line', etc."
      :tag "Rebind keys at input"
      :group 'eshell-module)

    (define-custom eshell-rebind-load-hook '()
      "A list of functions to call when loading `eshell-rebind'."
      :version "24.1"
      :type 'hook
      :group 'eshell-rebind)

    (define-custom *eshell-rebind-keys-alist*
      (list
       (cons (kbd "C-d") 'eshell-delchar-or-maybe-eof)
       (cons (kbd "<backspace>") 'eshell-delete-backward-char)
       (cons (kbd "<delete>") 'eshell-delete-backward-char)
       (cons (kbd "C-w") 'backward-kill-word)
       (cons (kbd "C-u") 'eshell-kill-input))
      "Bind some keys differently if point is in input text."
      :type '(repeat (cons (vector :tag "Keys to bind"
                                   (repeat :inline t sexp))
                           (function :tag "Command")))
      :group 'eshell-rebind)

    (define (eshell-rebind-keys-alist . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-rebind-keys-alist
                            (*eshell-rebind-keys-alist*))))
    (define (set!eshell-rebind-keys-alist value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-rebind-keys-alist value)))

    (define-custom *eshell-confine-point-to-input* #t
      "If non-nil, do not allow the point to leave the current input.
This is more difficult to do nicely in Emacs than one might think.
Basically, the `point-left' attribute is added to the input text, and
a function is placed on that hook to take the point back to
`eshell-last-output-end' every time the user tries to move away.  But
since there are many cases in which the point _ought_ to move away
\\(for programmatic reasons), the variable
`eshell-cannot-leave-input-list' defines commands which are affected
from this rule.  However, this list is by no means as complete as it
probably should be, so basically all one can hope for is that other
people will left the point alone in the Eshell buffer.  Sigh."
      :type 'boolean
      :group 'eshell-rebind)

    (define-custom *eshell-error-if-move-away* #t
      "If non-nil, consider it an error to try to move outside current input.
This is default behavior of shells like bash."
      :type 'boolean
      :group 'eshell-rebind)

    (define-custom *eshell-remap-previous-input* #t
      "If non-nil, remap input keybindings on previous prompts as well."
      :type 'boolean
      :group 'eshell-rebind)

    (define-custom *eshell-cannot-leave-input-list*
      '(beginning-of-line-text
        beginning-of-line
        move-to-column
        move-to-left-margin
        move-to-tab-stop
        forward-char
        backward-char
        delete-char
        delete-backward-char
        backward-delete-char
        backward-delete-char-untabify
        kill-paragraph
        backward-kill-paragraph
        kill-sentence
        backward-kill-sentence
        kill-sexp
        backward-kill-sexp
        kill-word
        backward-kill-word
        kill-region
        forward-list
        backward-list
        forward-page
        backward-page
        forward-paragraph
        backward-paragraph
        backward-prefix-chars
        forward-sentence
        backward-sentence
        forward-sexp
        backward-sexp
        forward-to-indentation
        backward-to-indentation
        backward-up-list
        forward-word
        backward-word
        forward-line
        previous-line
        next-line
        forward-visible-line
        forward-comment
        forward-thing)
      "A list of commands that cannot leave the input area."
      :type '(repeat function)
      :group 'eshell-rebind)

    (defvar-keymap eshell-rebind-mode-map
      "C-c M-l" 'eshell-lock-local-map)

    (define (%command-name command)
      (cond
       ((procedure? command)
        (let ((record (command-record-of command)))
          (cond (record (command-name record))
                ((procedure-name command)
                 => symbol->string)
                (else ""))))
       ((symbol? command) (symbol->string command))
       (else "")))

    (define (%command-is? command name)
      (cond ((eq? command name) #t)
            ((and (symbol? name)
                  (string=? (%command-name command)
                            (symbol->string name)))
             #t)
            (else #f)))

    (define (%command-member? command commands)
      (let loop ((rest commands))
        (and (pair? rest)
             (or (%command-is? command (car rest))
                 (loop (cdr rest))))))

    (define-minor-mode eshell-rebind-mode
      "Minor mode for the eshell-rebind module.

\\{eshell-rebind-mode-map}"
      :keymap eshell-rebind-mode-map)

    (define (eshell-rebind-initialize)  ;Called from `eshell-mode' via intern-soft!
      "Initialize the inputting code."
      (unless (*eshell-non-interactive-p*)
        (add-hook eshell-mode-hook eshell-setup-input-keymap #f #t)
        (set!eshell-previous-point #f)
        (add-hook *pre-command-hook* eshell-save-previous-point #f #t)
        (add-hook *post-command-hook* eshell-rebind-input-map #f #t)
        (set!eshell-lock-keymap #f)
        (eshell-rebind-mode)))

    (define-command (eshell-lock-local-map . rest)
      "Lock or unlock the current local keymap.
With prefix ARG, set the local keymap to its normal value, and
lock it at that."
      (interactive "P")
      (let ((arg (if (pair? rest) (car rest) #f)))
        (if (or arg (not (eshell-lock-keymap)))
            (begin
              (use-local-map eshell-mode-map)
              (set!eshell-lock-keymap #t)
              (message "Local keymap locked in normal mode"))
            (begin
              (use-local-map (eshell-input-keymap))
              (set!eshell-lock-keymap #f)
              (message "Local keymap unlocked: obey context")))))

    (define (eshell-save-previous-point)
      "Save the location of point before the next command is run."
      (set!eshell-previous-point (point)))

    (define (eshell-point-within-input-p pos)
      "Test whether POS is within an input range."
      (let ((output-end (%pos (eshell-last-output-end))))
        (or (and (>= pos output-end) output-end)
            (and (*eshell-remap-previous-input*)
                 (let ((begin
                        (save-excursion
                          (beginning-of-line)
                          (and (not (bolp)) (point)))))
                   (and begin
                        (>= pos begin)
                        (<= pos (line-end-position))
                        begin))))))

    (define (eshell-rebind-input-map)
      "Rebind the input keymap based on the location of the cursor."
      (ignore-errors
        (unless (eshell-lock-keymap)
          (if (eshell-point-within-input-p (point))
              (use-local-map (eshell-input-keymap))
              (let ((begin (and (*eshell-confine-point-to-input*)
                                (eshell-point-within-input-p
                                 (eshell-previous-point)))))
                (if (and begin
                         (%command-member?
                          (*this-command*)
                          (*eshell-cannot-leave-input-list*)))
                    (begin
                      (use-local-map (eshell-input-keymap))
                      (goto-char begin)
                      (if (and (*eshell-error-if-move-away*)
                               (not (%command-is? (*this-command*)
                                                  'kill-region)))
                          (beep)))
                    (use-local-map eshell-mode-map)))))))

    (define (eshell-setup-input-keymap)
      "Setup the input keymap to be used during input editing."
      (set!eshell-input-keymap (make-sparse-keymap))
      (set-keymap-parent (eshell-input-keymap) eshell-mode-map)
      (let ((bindings (eshell-rebind-keys-alist)))
        (while (pair? bindings)
          (define-key (eshell-input-keymap) (caar bindings) (cdar bindings))
          (set! bindings (cdr bindings)))))

    (define-command (eshell-delete-backward-char n)
      "Delete the last character, unless it's part of the output."
      (interactive "P")
      (let ((count (prefix-numeric-value n)))
        (if (eshell-point-within-input-p (- (point) count))
            (delete-char (- count))
            (beep))))

    (define-command (eshell-delchar-or-maybe-eof arg)
      "Delete ARG characters forward or send an EOF to subprocess.
Sends an EOF only if point is at the end of the buffer and there is no
input."
      (interactive "p")
      (let ((proc (eshell-head-process)))
        (if (eobp)
            (cond
             ((/= (point) (%pos (eshell-last-output-end)))
              (beep))
             (proc
              (process-send-eof))
             (else
              (eshell-life-is-too-much)))
            (eshell-delete-backward-char (- arg)))))))
