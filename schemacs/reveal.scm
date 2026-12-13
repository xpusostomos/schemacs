(define-library (schemacs reveal)
  ;; GNU Emacs's `lisp/reveal.el', ported whole: reveal mode makes sure
  ;; the text around point is visible, temporarily opening the overlays
  ;; that hide it (`reveal-toggle-invisible`) and closing them again when
  ;; point leaves.
  ;;
  ;; Departures, all named in the code:
  ;;   * `search-invisible` is a parameter here (isearch.scm's
  ;;     define-custom), not a buffer-local variable, so reveal mode
  ;;     sets the global the same way `global-reveal-mode`'s body does;
  ;;   * the buffer-local `reveal-open-spots`/`reveal-last-tick` are the
  ;;     tree's accessor pairs, as every `defvar-local` is;
  ;;   * `buffer-invisibility-spec` is read through `buffer-local-value`
  ;;     (textprop.scm reads it the same way) because there is no
  ;;     exported accessor;
  ;;   * a function-valued overlay property is a procedure here; a
  ;;     symbol is resolved through the command table, the tree's
  ;;     stand-in for `funcall` on a symbol.

  (import
    (scheme base)
    (only (schemacs command)
          with-local-quit command-record-named command-api define-command)
    (only (schemacs custom)
          define-custom)
    (only (schemacs core syntax-macros)
          while-e push)
    (only (schemacs editfns)
          with-demoted-errors message point goto-char
          line-beginning-position save-excursion)
    (only (schemacs buffer)
          overlays-at overlay-get overlay-put overlay-start overlay-end
          overlay-buffer current-buffer buffer-modified-tick
          buffer-local-value set-buffer-local-value! mark-active)
    (only (schemacs textprop)
          invisible-p)
    (only (schemacs fns)
          rassoc nconc)
    (only (schemacs core syntax-macros)
          push)
    (only (schemacs symbol-props)
          get)
    (only (schemacs frame)
          selected-window window-live-p window-buffer *post-command-hook*)
    (only (schemacs xdisp)
          track-mouse)
    (only (schemacs isearch)
          search-invisible)
    (only (schemacs keymap)
          defvar-keymap)
    (only (schemacs core easy-mmode)
          define-minor-mode)
    (only (schemacs cmds)
          beginning-of-line end-of-line)
    (only (schemacs data)
          default-value set-default)
    (only (schemacs subr)
          add-hook remove-hook run-hooks delq)
    (only (schemacs buffer)
          kill-local-variable)
    (only (schemacs simple)
          mark))

  (export
   *reveal-around-mark* *reveal-auto-hide*
   reveal-open-spots set!reveal-open-spots
   reveal-last-tick set!reveal-last-tick
   reveal-post-command reveal-open-new-overlays reveal-close-old-overlays
   reveal-hide-revealed reveal-mode reveal-mode-map global-reveal-mode)

  (begin

    (define-custom *reveal-around-mark* #t
      "Reveal text around the mark, if active."
      :type 'boolean
      :group 'reveal)

    (define-custom *reveal-auto-hide* #t
      "Automatically hide revealed text when leaving it.
If nil, the `reveal-hide-revealed' command can be useful to hide
revealed text manually."
      :type 'boolean
      :version "28.1"
      :group 'reveal)

    ;; The two `defvar-local` variables. They are buffer-local slots
    ;; keyed by their Emacs names, as every defvar-local is here - not
    ;; parameters: a parameter is global to the thread, and these are
    ;; each buffer's.
    (define (reveal-open-spots)
      ;; List of spots in the buffer which are open. Each element has the
      ;; form (WINDOW . OVERLAY).
      (buffer-local-value (current-buffer) 'reveal-open-spots '()))
    (define (set!reveal-open-spots value)
      (set-buffer-local-value! (current-buffer) 'reveal-open-spots value))
    (define (reveal-last-tick)
      (buffer-local-value (current-buffer) 'reveal-last-tick #f))
    (define (set!reveal-last-tick value)
      (set-buffer-local-value! (current-buffer) 'reveal-last-tick value))

    ;; The tree's stand-in for `funcall` on a symbol: an overlay property
    ;; holds a procedure here; a symbol is looked up in the command
    ;; table, which is what Emacs's obarray does.
    (define (%call-function f . args)
      (if (procedure? f)
          (apply f args)
          (let ((record (command-record-named f)))
            (if record
                (apply (command-api record) args)
                (error "Invalid function: ~a" f)))))

    (define (%buffer-invisibility-spec)
      (buffer-local-value (current-buffer) 'buffer-invisibility-spec #t))

    (define (reveal-post-command)
      ;; Refresh the spots that might have changed.  `Refreshing' here
      ;; means to try and re-hide the corresponding text.
      ;;--------------------------------------------------------------
      (with-local-quit
        (with-demoted-errors "Reveal: %s"
          (let ((old-ols
                 (delq #f
                       (map (lambda (x)
                              ;; We refresh any spot in the current window
                              ;; as well as any spots associated with a dead
                              ;; window or a window which does not show this
                              ;; buffer any more.
                              (cond
                               ((eq? (car x) (selected-window)) (cdr x))
                               ((not (and (window-live-p (car x))
                                          (eq? (window-buffer (car x))
                                               (current-buffer))))
                                ;; Adopt this since it's owned by a window
                                ;; that's either not live or at least not
                                ;; showing this buffer any more.
                                (set-car! x (selected-window))
                                (cdr x))
                               (else #f)))
                            (reveal-open-spots)))))
            (set! old-ols (reveal-open-new-overlays old-ols))
            (when (*reveal-auto-hide*)
              (reveal-close-old-overlays old-ols))))))

    (define (reveal-open-new-overlays old-ols)
      (let ((repeat #t))
        (while-e repeat
          (set! repeat #f)
          (for-each
           (lambda (ol)
             (set! old-ols (delq ol old-ols))
             (when (overlay-start ol)     ; Check it's still live.
               ;; We either have an invisible overlay, or a display
               ;; overlay. Always reveal invisible text, but only reveal
               ;; display properties if `reveal-toggle-invisible' is
               ;; present.
               (let* ((inv (overlay-get ol 'invisible))
                      (disp (and (overlay-get ol 'display)
                                 (overlay-get ol 'reveal-toggle-invisible)))
                      (hidden (invisible-p inv))
                      (ellipsis (and hidden (not (eq? #t hidden))))
                      (open #f))
                 (when (and (or ellipsis disp)
                            (or (set! open
                                      (or (overlay-get ol 'reveal-toggle-invisible)
                                          (and (symbol? inv)
                                               (get inv 'reveal-toggle-invisible))
                                          (overlay-get
                                           ol 'isearch-open-invisible-temporary)))
                                (overlay-get ol 'isearch-open-invisible)
                                (and (pair? (%buffer-invisibility-spec))
                                     (assq inv (%buffer-invisibility-spec)))))
                   (when inv
                     (overlay-put ol 'reveal-invisible inv))
                   (set!reveal-open-spots
                    (cons (cons (selected-window) ol) (reveal-open-spots)))
                   (if (not open)
                       (overlay-put ol 'invisible #f)
                       ;; Use the provided opening function and repeat
                       ;; (since the opening function might have hidden a
                       ;; subpart around point or moved/killed some of the
                       ;; overlays).
                       (begin
                         (set! repeat #t)
                         (guard (err (else
                                    (message "!!Reveal-show (funcall ~a ~a nil): ~a !!"
                                             open ol err)
                                    ;; Let's default to a meaningful
                                    ;; behavior to avoid getting stuck in
                                    ;; an infinite loop.
                                    (set! repeat #f)
                                    (overlay-put ol 'invisible #f)))
                           (%call-function open ol #f))))))))
           (nconc (if (and (*reveal-around-mark*) (mark-active))
                      (overlays-at (mark))
                      '())
                  (overlays-at (point))))))
        old-ols)

    (define (reveal-close-old-overlays old-ols)
      (if (or track-mouse              ; Don't close in the middle of a click.
              (not (eq? (reveal-last-tick)
                        (begin (set!reveal-last-tick (buffer-modified-tick))
                               (reveal-last-tick)))))
          ;; The buffer was modified since last command: let's refrain
          ;; from closing any overlay because it tends to behave poorly
          ;; when inserting text at the end of an overlay.
          #f
          ;; The last command was only a point motion or some such
          ;; non-buffer-modifying command. Let's close whatever can be
          ;; closed.
          (for-each
           (lambda (ol)
             (if (and (overlay-start ol) ; Check it's still live.
                      (>= (point) (save-excursion
                                    (goto-char (overlay-start ol))
                                    (line-beginning-position 1)))
                      (<= (point) (save-excursion
                                    (goto-char (overlay-end ol))
                                    (line-beginning-position 2)))
                      ;; If the application has moved the overlay to
                      ;; some other buffer, we'd better reset the buffer
                      ;; to its original state.
                      (eq? (current-buffer) (overlay-buffer ol)))
                 ;; Still near the overlay: keep it open.
                 #f
                 ;; Really close it.
                 (let* ((inv (overlay-get ol 'reveal-invisible))
                        (open (or (overlay-get ol 'reveal-toggle-invisible)
                                  (get inv 'reveal-toggle-invisible)
                                  (overlay-get ol 'isearch-open-invisible-temporary))))
                   (if (and (overlay-start ol) ; Check it's still live.
                            open)
                       (guard (err (else
                                    (message "!!Reveal-hide (funcall ~a ~a t): ~a !!"
                                             open ol err)))
                         (%call-function open ol #t))
                       (overlay-put ol 'invisible inv))
                   ;; Remove the overlay from the list of open spots.
                   (overlay-put ol 'reveal-invisible #f)
                   (set!reveal-open-spots
                    (delq (rassoc ol (reveal-open-spots))
                          (reveal-open-spots))))))
           old-ols)))

    (define-command (reveal-hide-revealed)
      "Hide all revealed text.
If there is revealed text under point, this command does not hide
that text."
      (interactive)
      (parameterize ((*reveal-auto-hide* #t))
        (reveal-post-command)))

    (defvar-keymap reveal-mode-map
      ;; Override the default move-beginning-of-line and
      ;; move-end-of-line which skips valuable invisible text.
      "<remap> <move-beginning-of-line>" 'beginning-of-line
      "<remap> <move-end-of-line>"       'end-of-line)

    (define-minor-mode reveal-mode
      "Toggle uncloaking of invisible text near point (Reveal mode).

Reveal mode is a buffer-local minor mode.  When enabled, it
reveals invisible text around point.

Also see the `reveal-auto-hide' variable."
      :group 'reveal
      :lighter (:eval (lambda ()
                        (if (default-value 'global-reveal-mode) " Reveal" "")))
      :keymap reveal-mode-map
      (if (reveal-mode-variable)
          (begin
            (search-invisible #t)
            (add-hook *post-command-hook* reveal-post-command #f #t))
          (begin
            (kill-local-variable 'search-invisible)
            (remove-hook *post-command-hook* reveal-post-command #t))))

    (define-minor-mode global-reveal-mode
      "Toggle Reveal mode in all buffers (Global Reveal mode).
Reveal mode renders invisible text around point visible again."
      :global #t :group 'reveal
      (set-default 'reveal-mode (default-value 'global-reveal-mode))
      (if (default-value 'global-reveal-mode)
          (begin
            (search-invisible #t)
            (add-hook *post-command-hook* reveal-post-command))
          (begin
            (search-invisible 'open)  ; FIXME
            (remove-hook *post-command-hook* reveal-post-command))))
    ))
