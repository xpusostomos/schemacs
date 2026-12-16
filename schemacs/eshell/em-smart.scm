(define-library (schemacs eshell em-smart)
  ;; GNU Emacs's `lisp/eshell/em-smart.el' in file order.
  ;;
  ;; Named departures:
  ;;   * Options are starred `define-custom` parameters; hooks keep
  ;;     Emacs's unstarred names.  The three scroll options
  ;;     `eshell-smart-initialize' sets locally use the buffer-local
  ;;     accessor pairs `esh-mode.scm' defines (`eshell-scroll-to-
  ;;     bottom-on-input' and friends).
  ;;   * `eshell-smart-command-done' is a buffer-local accessor pair
  ;;     over a slot (Emacs's `defvar' + `make-local-variable').
  ;;   * `this-command' is a procedure value in this tree, so the
  ;;     symbol comparisons go through the command's name and the
  ;;     assignments set the command procedure (or the symbol Emacs
  ;;     uses where the tree's command table resolves it); command
  ;;     names are compared rather than raw symbols.
  ;;   * Markers from `eshell-last-input-start' and friends are
  ;;     coerced through `%pos' where Emacs allows marker arithmetic.
  ;;   * `scroll-down' is called with an explicit nil ARG; this tree's
  ;;     command has a required parameter, where Emacs's is optional.

  (import
    (scheme base)
    (only (guile) while procedure-name)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core byte-run) make-obsolete-variable)
    (only (schemacs buffer)
          current-buffer with-current-buffer buffer-local-value
          set-buffer-local-value! hook-value)
    (only (schemacs editfns)
          point point-max goto-char pos-bol save-excursion)
    (only (schemacs marker) markerp marker-position)
    (only (schemacs textprop) next-single-property-change)
    (only (schemacs cmds) forward-char self-insert-command)
    (only (schemacs simple)
          count-lines backward-delete-char *this-command*)
    (only (schemacs frame)
          selected-window window-buffer set-window-start recenter
          *pre-command-hook*)
    (only (schemacs window)
          walk-windows with-selected-window
          *window-configuration-change-hook*)
    (only (schemacs xdisp) pos-visible-in-window-p)
    (only (schemacs scroll-bar) scroll-up scroll-down)
    (only (schemacs insdel) *after-change-functions*)
    (only (schemacs subr) add-hook remove-hook ignore)
    (only (schemacs command)
          *last-command-event* current-prefix-arg define-command
          command-record-of command-name)
    (only (schemacs eshell esh-mode)
          *eshell-non-interactive-p* eshell-mode-variable
          eshell-last-input-start eshell-last-input-end
          eshell-last-output-end eshell-show-output
          eshell-output-filter-functions eshell-input-filter-functions
          *eshell-scroll-to-bottom-on-input*
          set!eshell-scroll-to-bottom-on-input
          *eshell-scroll-to-bottom-on-output*
          set!eshell-scroll-to-bottom-on-output
          *eshell-scroll-show-maximum-output*
          set!eshell-scroll-show-maximum-output)
    (only (schemacs eshell esh-cmd)
          eshell-post-command-hook eshell-last-command-status
          eshell-foreground-command))

  (export
   eshell-smart-load-hook eshell-smart-unload-hook
   *eshell-review-quick-commands* *eshell-smart-display-navigate-list*
   *eshell-smart-space-goes-to-end* *eshell-where-to-jump*
   eshell-smart-command-done set!eshell-smart-command-done
   eshell-smart-initialize eshell-smart-scroll-windows
   eshell-smart-display-setup eshell-disable-after-change
   eshell-smart-maybe-jump-to-end eshell-smart-scroll
   eshell-smart-goto-end eshell-smart-display-move
   em-smart-unload-hook)

  (begin

    (define (%non-nil? x)
      (and x (not (null? x)) #t))

    (define (%pos p)
      (if (markerp p) (marker-position p) p))

    (define (eshell-smart-command-done)
      (buffer-local-value (current-buffer) 'eshell-smart-command-done #f))
    (define (set!eshell-smart-command-done value)
      (set-buffer-local-value! (current-buffer) 'eshell-smart-command-done value))

    (defgroup eshell-smart ()
      "This module combines the facility of normal, modern shells with
some of the edit/review concepts inherent in the design of Plan 9's
9term.  See the docs for more details.

Most likely you will have to turn this option on and play around with
it to get a real sense of how it works."
      :tag "Smart display of output"
      :group 'eshell-module)

    (define-custom eshell-smart-load-hook '()
      "A list of functions to call when loading `eshell-smart'."
      :version "24.1"
      :type 'hook
      :group 'eshell-smart)

    (define-custom eshell-smart-unload-hook
      (list
       (lambda ()
         (remove-hook *window-configuration-change-hook*
                      eshell-smart-scroll)))
      "A hook that gets run when `eshell-smart' is unloaded."
      :type 'hook
      :group 'eshell-smart)
    (make-obsolete-variable 'eshell-smart-unload-hook #f "30.1")

    (define-custom *eshell-review-quick-commands* #f
      "If t, always review commands.
Reviewing means keeping point on the text of the command that was just
invoked, to allow corrections to be made easily.

If set to nil, quick commands won't be reviewed.  A quick command is a
command that produces no output, and exits successfully.

If set to `not-even-short-output', then the definition of \"quick
command\" is extended to include commands that produce output, if and
only if that output can be presented in its entirely in the Eshell window."
      :type '(choice (const :tag "No" nil)
                     (const :tag "Yes" t)
                     (const :tag "Not even short output"
                            not-even-short-output))
      :group 'eshell-smart)

    (define-custom *eshell-smart-display-navigate-list*
      '(insert-parentheses
        mouse-yank-at-click
        mouse-yank-primary
        mouse-yank-secondary
        yank-pop
        yank-rectangle
        yank)
      "A list of commands which cause Eshell to jump to the end of buffer."
      :type '(repeat function)
      :group 'eshell-smart)

    (define-custom *eshell-smart-space-goes-to-end* #t
      "If non-nil, space will go to end of buffer when `point-max' is visible.
That is, if a command is running and the user presses SPACE at a time
when the end of the buffer is visible, point will go to the end of the
buffer and smart-display will be turned off (that is, subsequently
pressing backspace will not cause the buffer to scroll down).

This feature is provided to make it very easy to watch the output of a
long-running command, such as make, where it's more desirable to see
the output go by than to review it afterward.

Setting this variable to nil means that space and backspace will
always have a consistent behavior, which is to move back and forth
through displayed output.  But it also means that enabling output
tracking requires the user to manually move point to the end of the
buffer using \\[end-of-buffer]."
      :type 'boolean
      :group 'eshell-smart)

    (define-custom *eshell-where-to-jump* 'begin
      "The location where point should jump to after a command.
The options are `begin', `after' or `end'."
      :type '(radio (const :tag "Beginning of command" begin)
                    (const :tag "After command word" after)
                    (const :tag "End of command" end))
      :group 'eshell-smart)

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

    (define (%command-is? name)
      (let ((command (*this-command*)))
        (cond ((eq? command name) #t)
              ((and (symbol? name)
                    (string=? (%command-name command)
                              (symbol->string name)))
               #t)
              (else #f))))

    (define (%navigate-command-p command list)
      (let ((name (%command-name command)))
        (let loop ((rest list))
          (and (pair? rest)
               (or (and (symbol? (car rest))
                        (string=? (%command-name (car rest))
                                  (symbol->string (car rest)))
                        (string=? (%command-name command)
                                  (symbol->string (car rest))))
                   (and (procedure? (car rest))
                        (string=? (%command-name (car rest)) name))
                   (loop (cdr rest)))))))

    (define (eshell-smart-initialize)    ;Called from `eshell-mode' via intern-soft!
      "Setup Eshell smart display."
      (unless (*eshell-non-interactive-p*)
        ;; override a few variables, since they would interfere with the
        ;; smart display functionality.
        (set!eshell-scroll-to-bottom-on-output #f)
        (set!eshell-scroll-to-bottom-on-input #f)
        (set!eshell-scroll-show-maximum-output #t)

        (add-hook *window-configuration-change-hook* eshell-smart-scroll #f #t)

        (add-hook eshell-output-filter-functions
                  eshell-smart-scroll-windows 90 #t)

        (add-hook *after-change-functions*
                  eshell-disable-after-change #f #t)

        (add-hook eshell-input-filter-functions
                  eshell-smart-display-setup #f #t)

        (set!eshell-smart-command-done #f)
        (add-hook eshell-post-command-hook
                  (lambda ()
                    (set!eshell-smart-command-done #t))
                  90 #t)

        (unless (eq? (*eshell-review-quick-commands*) #t)
          (add-hook eshell-post-command-hook
                    eshell-smart-maybe-jump-to-end #f #t))))

    (define (eshell-smart-scroll-windows)
      "Scroll all eshell windows to display as much output as possible, smartly."
      (walk-windows
       (lambda (wind)
         (with-current-buffer (window-buffer wind)
           (if (eshell-mode-variable)
               (with-selected-window wind
                 (eshell-smart-scroll)))))
       0 #t))

    (define (eshell-smart-display-setup)
      "Set the point to somewhere in the beginning of the last command."
      (cond
       ((eq? (*eshell-where-to-jump*) 'begin)
        (goto-char (%pos (eshell-last-input-start))))
       ((eq? (*eshell-where-to-jump*) 'after)
        (goto-char (%pos (next-single-property-change
                          (eshell-last-input-start) 'arg-end)))
        (if (= (point) (- (%pos (eshell-last-input-end)) 2))
            (forward-char)))
       ((eq? (*eshell-where-to-jump*) 'end)
        (goto-char (- (%pos (eshell-last-input-end)) 1)))
       (else
        (error "Invalid value for `eshell-where-to-jump'")))
      (set!eshell-smart-command-done #f)
      (add-hook *pre-command-hook* eshell-smart-display-move #f #t))

    ;; Called from after-change-functions with 3 arguments.
    (define (eshell-disable-after-change _b _e _l)
      "Disable smart display mode if the buffer changes in any way."
      (when (eshell-smart-command-done)
        (remove-hook *pre-command-hook* eshell-smart-display-move #t)
        (set!eshell-smart-command-done #f)))

    (define (eshell-smart-maybe-jump-to-end)
      "Jump to the end of the input buffer.
This is done whenever a command exits successfully and both the command
and the end of the buffer are still visible."
      (when (and (= (eshell-last-command-status) 0)
                 (if (eq? (*eshell-review-quick-commands*)
                          'not-even-short-output)
                     (and (pos-visible-in-window-p (point-max))
                          (pos-visible-in-window-p
                           (%pos (eshell-last-input-start))))
                     (= (count-lines (%pos (eshell-last-input-end))
                                     (%pos (eshell-last-output-end)))
                        0)))
        (goto-char (point-max))
        (remove-hook *pre-command-hook* eshell-smart-display-move #t)))

    (define (eshell-smart-scroll)
      "Scroll WINDOW to display as much output as possible, smartly."
      (let ((top-point (point)))
        (and (memq eshell-smart-display-move
                   (hook-value *pre-command-hook*))
             (>= (point) (%pos (eshell-last-input-start)))
             (< (point) (%pos (eshell-last-input-end)))
             (set-window-start (selected-window)
                               (pos-bol) #t))
        (when (pos-visible-in-window-p (point-max) (selected-window))
          (save-excursion
            (goto-char (point-max))
            (recenter -1)
            (unless (pos-visible-in-window-p top-point (selected-window))
              (goto-char top-point)
              (set-window-start (selected-window)
                                (pos-bol) #t))))))

    (define-command (eshell-smart-goto-end)
      "Like `end-of-buffer', but do not push a mark."
      (interactive)
      (goto-char (point-max)))

    (define (eshell-smart-display-move)
      "Handle self-inserting or movement commands intelligently."
      (let ((clear #f))
        (if (or (current-prefix-arg)
                (and (> (point) (%pos (eshell-last-input-start)))
                     (< (point) (%pos (eshell-last-input-end))))
                (>= (point) (%pos (eshell-last-output-end))))
            (set! clear #t)
            (cond
             ((%command-is? 'self-insert-command)
              (if (and (integer? (*last-command-event*))
                       (= (*last-command-event*) 32))
                  (if (and (*eshell-smart-space-goes-to-end*)
                           (%non-nil? (eshell-foreground-command)))
                      (if (not (pos-visible-in-window-p (point-max)))
                          (*this-command* scroll-up)
                          (*this-command* eshell-smart-goto-end))
                      (*this-command* scroll-up))
                  (begin
                    (set! clear #t)
                    (goto-char (point-max)))))
             ((%command-is? 'delete-backward-char)
              (*this-command* ignore)
              (if (< (point) (%pos (eshell-last-input-start)))
                  (eshell-show-output)
                  (if (pos-visible-in-window-p
                       (%pos (eshell-last-input-start)))
                      (begin
                        (guard (e (else #f)) (scroll-down #f))
                        (eshell-show-output))
                      (begin
                        (scroll-down #f)
                        (if (pos-visible-in-window-p
                             (%pos (eshell-last-input-end)))
                            (eshell-show-output))))))
             ((or (%navigate-command-p
                   (*this-command*) (*eshell-smart-display-navigate-list*))
                  (and (%command-is? 'eshell-send-input)
                       (not (and (>= (point)
                                     (%pos (eshell-last-input-start)))
                                 (< (point)
                                    (%pos (eshell-last-input-end)))))))
              (set! clear #t)
              (goto-char (point-max)))))
        (if clear
            (remove-hook *pre-command-hook* eshell-smart-display-move #t))))

    (define (em-smart-unload-hook)
      (remove-hook *window-configuration-change-hook* eshell-smart-scroll))))
