(define-library (schemacs pulse)
  ;; GNU Emacs's `lisp/pulse.el`: temporary pulsing of faces and overlays.
  ;;
  ;; The options are `define-custom` parameters, named with the tree's
  ;; stars and read by calling, e.g. `(*pulse-flag*)`; users who want
  ;; Emacs's spelling can set them through Customize (`customize-set-
  ;; variable` accepts the starred symbol).  `pulse-available-p` asks
  ;; `color-values' (in `(schemacs xfaces)') about the default face's
  ;; background, exactly as Emacs does; `pulse-momentary-highlight-
  ;; overlay` therefore falls back to an unchanging highlight on a
  ;; display with no colour information (a batch session) and pulses on
  ;; one that has it.
  ;;
  ;; `pulse-faces` uses `face-remap-add-relative' and `face-remap-
  ;; remove-relative' from `(schemacs face-remap)' and the timer and
  ;; `redisplay`/`sleep-for` primitives; the body is Emacs's.
  ;;
  ;; Named departures: `when-let*` is `(schemacs core subr-x)`'s macro
  ;; (Emacs 31 has it in subr.el); hooks take procedures here where
  ;; Emacs stores the symbol; `pulse-momentary-highlight-overlay`'s
  ;; command registration (none in Emacs either) is not involved.

  (import
    (scheme base)
    (only (schemacs custom) define-custom)
    (only (schemacs faces)
          defface face-background set-face-background
          face-extend-p set-face-extend)
    (only (schemacs xfaces) color-values)
    (only (schemacs color)
          color-name-to-rgb color-rgb-to-hex color-gradient)
    (only (schemacs core subr-x) when-let*)
    (only (schemacs core syntax-macros) unwind-protect when-e)
    (only (schemacs core timer) run-with-timer cancel-timer)
    (only (schemacs timefns) time-add time-less-p)
    (only (schemacs dispnew) sleep-for)
    (only (schemacs xdisp) redisplay)
    (only (schemacs face-remap)
          face-remap-add-relative face-remap-remove-relative)
    (only (schemacs subr) apply-partially add-hook remove-hook car-safe)
    (only (schemacs data) numberp)
    (only (schemacs fns) mapcar mapc elt)
    (only (schemacs buffer)
          current-buffer with-current-buffer buffer-live-p
          make-overlay delete-overlay overlay-get overlay-put)
    (only (schemacs editfns) point goto-char save-excursion)
    (only (schemacs indentc) vertical-motion)
    (only (schemacs frame) *pre-command-hook*)
    (only (schemacs symbol-props) put))

  (export
   pulse-available-p
   *pulse-flag*
   *pulse-iterations*
   *pulse-delay*
   pulse-momentary-overlay
   pulse-momentary-timer
   pulse-momentary-iteration
   pulse-reset-face
   pulse-momentary-highlight-overlay
   pulse-tick
   pulse-momentary-unhighlight
   pulse-momentary-highlight-one-line
   pulse-momentary-highlight-region
   pulse-command-advice-flag
   pulse-line-hook-function
   *pulse-face-duration*
   pulse-faces)

  (begin

    (define (pulse-available-p)
      ;; GNU Emacs's `pulse-available-p' (`pulse.el:54'): "Return non-nil
      ;; if pulsing is available on the current frame."
      ;;--------------------------------------------------------------
      (guard (ex (else #f))
        (let ((v (color-values (face-background 'default))))
          (numberp (car-safe v)))))

    (define-custom *pulse-flag* (pulse-available-p)
      "Whether to use pulsing for momentary highlighting.
Pulsing involves a bright highlight that slowly shifts to the
background color.

If the value is nil, highlight with an unchanging color until a
key is pressed.
If the value is `never', do no coloring at all.
Any other value means to do the default pulsing behavior.

If `pulse-flag' is non-nil, but `pulse-available-p' is nil, then
this flag is ignored."
      :group 'pulse
      :type '(choice (const :tag "Highlight with unchanging color" nil)
                     (const :tag "No highlight" never)
                     (other :tag "Pulse" t)))

    (defface 'pulse-highlight-start-face
      '((((class color) (background dark))
         (:background "#AAAA33"))
        (((class color) (background light))
         (:background "#FFFFAA")))
      "Face used at beginning of a highlight."
      ':group 'pulse)

    (defface 'pulse-highlight-face
      '((((class color) (background dark))
         (:background "#AAAA33"))
        (((class color) (background light))
         (:background "#FFFFAA")))
      "Face used during a pulse for display.  *DO NOT CUSTOMIZE*
Face used for temporary highlighting of tags for effect."
      ':group 'pulse)

    ;;; Code:

    (define-custom *pulse-iterations* 10
      "Number of iterations in a pulse operation."
      :group 'pulse
      :type 'number)

    (define-custom *pulse-delay* .03
      "Delay between face lightening iterations."
      :group 'pulse
      :type 'number)

    ;;; Convenience Functions
    ;;
    (define pulse-momentary-overlay #f)
    ;; ^ GNU Emacs's `pulse-momentary-overlay': "The current pulsing
    ;; overlay."

    (define pulse-momentary-timer #f)
    ;; ^ GNU Emacs's `pulse-momentary-timer': "The current pulsing timer."

    (define pulse-momentary-iteration 0)
    ;; ^ GNU Emacs's `pulse-momentary-iteration'.

    (define (pulse-reset-face . args)
      ;; GNU Emacs's `pulse-reset-face' (`pulse.el:118'): "Reset the pulse
      ;; highlighting FACE."
      ;;--------------------------------------------------------------
      (let ((face (if (pair? args) (car args) #f)))
        (set-face-background
         'pulse-highlight-face
         (if face
             (face-background face #f #t)
             (face-background 'pulse-highlight-start-face)))
        (set-face-extend
         'pulse-highlight-face
         (face-extend-p (if face face 'pulse-highlight-start-face) #f #t))
        (put 'pulse-highlight-face ':startface
             (if face face 'pulse-highlight-start-face))
        (set! pulse-momentary-iteration 0)))

    (define (pulse-momentary-highlight-overlay o . args)
      ;; GNU Emacs's `pulse-momentary-highlight-overlay' (`pulse.el:132'):
      ;; "Pulse the overlay O, unhighlighting before next command.
      ;; Optional argument FACE specifies the face to do the
      ;; highlighting."
      ;;--------------------------------------------------------------
      (let ((face (if (pair? args) (car args) #f)))
        ;; We don't support simultaneous highlightings.
        (pulse-momentary-unhighlight)
        (overlay-put o 'original-face (overlay-get o 'face))
        ;; Make this overlay take priority over the `transient-mark-mode'
        ;; overlay.
        (overlay-put o 'original-priority (overlay-get o 'priority))
        (overlay-put o 'priority 1)
        (set! pulse-momentary-overlay o)
        (if (eq? (*pulse-flag*) 'never)
            #f
            (if (or (not (*pulse-flag*)) (not (pulse-available-p)))
                ;; Provide a face... clear on next command
                (begin
                  (overlay-put o 'face
                               (if face face 'pulse-highlight-start-face))
                  (add-hook *pre-command-hook*
                            pulse-momentary-unhighlight))
                ;; Pulse it.
                (begin
                  (overlay-put o 'face 'pulse-highlight-face)
                  ;; The pulse function puts FACE onto 'pulse-highlight-face.
                  ;; Thus above we put our face on the overlay, but pulse
                  ;; with a reference face needed for the color.
                  (pulse-reset-face face)
                  (let* ((start (color-name-to-rgb
                                 (face-background 'pulse-highlight-face
                                                  #f 'default)))
                         (stop (color-name-to-rgb
                                (face-background 'default)))
                         (colors (mapcar
                                  (apply-partially apply color-rgb-to-hex)
                                  (cons start
                                        (color-gradient
                                         start stop
                                         (- (*pulse-iterations*) 1))))))
                    (set! pulse-momentary-timer
                          (run-with-timer
                           0 (*pulse-delay*) pulse-tick
                           colors
                           (time-add #f (* (*pulse-delay*)
                                           (*pulse-iterations*)))))))))))

    (define (pulse-tick colors stop-time)
      ;; GNU Emacs's `pulse-tick' (`pulse.el:168').
      ;;--------------------------------------------------------------
      (if (time-less-p #f stop-time)
          (when-let* ((color (elt colors pulse-momentary-iteration)))
            (set-face-background 'pulse-highlight-face color)
            (set! pulse-momentary-iteration (+ pulse-momentary-iteration 1)))
          (pulse-momentary-unhighlight)))

    (define (pulse-momentary-unhighlight)
      ;; GNU Emacs's `pulse-momentary-unhighlight' (`pulse.el:175'):
      ;; "Unhighlight a line recently highlighted."
      ;;--------------------------------------------------------------
      (when pulse-momentary-overlay
        ;; clear the starting face
        (let ((ol pulse-momentary-overlay))
          (overlay-put ol 'face (overlay-get ol 'original-face))
          (overlay-put ol 'original-face #f)
          (overlay-put ol 'priority (overlay-get ol 'original-priority))
          ;; Clear the overlay if it needs deleting.
          (when (overlay-get ol 'pulse-delete)
            (delete-overlay ol)))

        ;; Clear the variable.
        (set! pulse-momentary-overlay #f)

        ;; Reset the pulsing face.
        (pulse-reset-face))

      ;; Cancel the timer.
      (when pulse-momentary-timer
        (cancel-timer pulse-momentary-timer))

      ;; Remove this hook.
      (remove-hook *pre-command-hook* pulse-momentary-unhighlight)
      #f)

    (define (pulse-momentary-highlight-one-line . args)
      ;; GNU Emacs's `pulse-momentary-highlight-one-line' (`pulse.el:200').
      ;; (The local NAME is `pt` and not `point`, which in a Lisp-1
      ;; would shadow the `point` procedure called below.)
      ;;--------------------------------------------------------------
      (let ((pt (if (pair? args) (car args) #f))
            (face (if (and (pair? args) (pair? (cdr args)))
                      (cadr args)
                      #f)))
        (save-excursion
          (goto-char (or pt (point)))
          (let ((start (begin (vertical-motion 0) (point)))
                (end (begin (vertical-motion 1) (point))))
            (pulse-momentary-highlight-region start end face)))))

    (define (pulse-momentary-highlight-region start end . args)
      ;; GNU Emacs's `pulse-momentary-highlight-region' (`pulse.el:212').
      ;;--------------------------------------------------------------
      (let* ((face (if (pair? args) (car args) #f))
             (o (make-overlay start end)))
        ;; Mark it for deletion
        (overlay-put o 'pulse-delete #t)
        (pulse-momentary-highlight-overlay o face)))

    ;;; Random integration with other tools

    (define pulse-command-advice-flag #f)

    (define (pulse-line-hook-function)
      ;; GNU Emacs's `pulse-line-hook-function' (`pulse.el:224'): "Only
      ;; pulses the line if `pulse-command-advice-flag' is non-nil."
      ;;--------------------------------------------------------------
      (when-e pulse-command-advice-flag
        (pulse-momentary-highlight-one-line (point))))

    ;;; Pulse faces
    ;; Functions for pulsing any defined face(s).
    (define-custom *pulse-face-duration* (*pulse-delay*)
      "Time (in seconds) used for `pulse-faces' duration."
      :type 'number
      :group 'pulse
      :version "31.1")

    ;; FIXME: the pulse's smooth effect cannot be achieved here because
    ;;        the face-remapping will not work well for that.
    (define (pulse-faces faces . args)
      ;; GNU Emacs's `pulse-faces' (`pulse.el:242'): "Briefly pulse FACES
      ;; by using attributes of face WITH-FACE (if defined)."
      ;;--------------------------------------------------------------
      (let ((with-face (if (pair? args) (car args) #f)))
        (when-let* (((numberp (*pulse-face-duration*)))
                    (with-face (or with-face 'pulse-highlight-face))
                    (in-buffer (current-buffer))
                    (cookies (mapcar
                              (lambda (f)
                                (if (pair? with-face)
                                    (apply face-remap-add-relative
                                           f with-face)
                                    (face-remap-add-relative f with-face)))
                              faces)))
          ;; Use run-with-timer if the duration is very long, so as to
          ;; avoid blocking emacs; otherwise fall back to 'sleep-for'.
          (if (> (*pulse-face-duration*) 0.1)
              (run-with-timer
               (*pulse-face-duration*) 0
               (lambda ()
                 ;; Remove the face remapping in the buffer where
                 ;; `pulse-faces' was called.
                 (if (buffer-live-p in-buffer)
                     (with-current-buffer in-buffer
                       (mapc face-remap-remove-relative cookies)))))
              (unwind-protect
                  (begin
                    ;; Redisplay to apply the face remapping.
                    (redisplay)
                    (sleep-for (*pulse-face-duration*)))
                (mapc face-remap-remove-relative cookies))))))

    ))
