(define-library (schemacs vc ediff-wind)
  ;; GNU Emacs's `lisp/vc/ediff-wind.el' (Emacs 31.1), ported whole.
  ;;
  ;; **Departures a reader must know.**
  ;;
  ;;   * `ediff-multiframe' is a `defvar' in ediff-init and a
  ;;     `defvar-local' in this file (a Lisp-2 name); a Lisp-1 keeps the
  ;;     buffer-local pair in ediff-init, and this file writes
  ;;     `set!ediff-multiframe'. The same for the obsolete
  ;;     `ediff-mouse-pixel-position'.
  ;;   * Frames are never iconified here: `frame-visible-p' answers `t`
  ;;     for every live frame, `iconify-frame` records the visibility
  ;;     parameter and changes nothing, so `ediff-frame-iconified-p` is
  ;;     always #f. Ediff asks only when
  ;;     `ediff-prefer-iconified-control-frame' is set.
  ;;   * A frame's `title'/'icon-name' parameters are stored, not shown
  ;;     (this tree draws no frame title), and `minibuffer' as a window
  ;;     parameter is stored, not honoured (a frame has its own
  ;;     minibuffer window).
  ;;   * `frame-title-format'/`icon-title-format''s
  ;;     `make-local-variable` calls are not carried: they are
  ;;     precautions against other code clobbering them, and nothing
  ;;     here reads either variable.
  ;;   * `ediff-frame-make-utility' (`x-change-window-property`) has no
  ;;     counterpart and does nothing; it is called only when
  ;;     `ediff-floating-control-frame' is set on an X display.
  ;;   * `ediff-setup-control-buffer` is ediff-util's (above this
  ;;     library): `*ediff-setup-control-buffer-function*` is the seam,
  ;;     installed by ediff-util.
  ;;   * `(window-frame)' and `(window-height)' with no argument are
  ;;     written `(window-frame (selected-window))' and `(window-height
  ;;     (selected-window))' here: this tree's accessors take the window.
  (import
    (scheme base)
    (only (guile) parameterize syntax unsyntax quasisyntax syntax-case
          datum->syntax syntax->datum)
    (only (schemacs core syntax-macros) while-e dolist)
    (only (schemacs custom) define-custom)
    (only (schemacs symbol-props) put get)
    (only (schemacs buffer) current-buffer *current-buffer* buffer-name
          set-buffer-local-value! buffer-local-value with-current-buffer)
    (only (schemacs editfns) point point-min point-max goto-char
          save-excursion message format propertize buffer-size)
    (only (schemacs simple) count-lines *this-command*)
    (only (schemacs keyboard) sit-for)
    (only (schemacs frame) selected-frame select-frame frame-live-p
          frame-visible-p make-frame delete-frame raise-frame
          make-frame-visible iconify-frame modify-frame-parameters
          frame-parameter frame-parameters set-frame-position frame-position
          frame-width frame-height frame-char-width frame-char-height
          display-pixel-width display-pixel-height display-graphic-p
          window-frame window-height window-edges window-minibuffer-p
          window-parameter window-dedicated-p set-window-dedicated-p
          window-buffer window-live-p window-list next-window
          minibuffer-window minibuffer-window-active-p frame-selected-window
          set-window-buffer! set-window-start select-window selected-window
          *current-frame* *frame-list*)
    (only (schemacs window) other-window delete-other-windows
          switch-to-buffer pop-to-buffer walk-windows
          split-window-below split-window-right get-buffer-window
          window-main-window walk-window-subtree window-min-height
          *window-combination-resize*)
    (only (schemacs faces) face-attribute set-face-attribute *window-system*)
    (only (schemacs xdisp) force-mode-line-update mode-line-format
          set!mode-line-format *mode-line-format*)
    (only (schemacs startup) system-type)
    (only (schemacs fns) nth concat %length)
    (only (schemacs subr) user-error run-hooks)
    (only (schemacs eval) funcall)
    (only (schemacs search) string-match)
    (only (schemacs data) /=)
    (only (schemacs vc ediff-init)
          ediff-multiframe set!ediff-multiframe
          ediff-buffer-A ediff-buffer-B ediff-buffer-C ediff-ancestor-buffer
          ediff-control-buffer ediff-control-buffer-suffix
          ediff-control-buffer-number ediff-narrow-bounds
          ediff-current-difference ediff-number-of-differences
          ediff-show-ancestor ediff-merge-with-ancestor-job
          ediff-3way-job-value ediff-3way-comparison-job ediff-3way-job
          ediff-merge-job ediff-windows-job ediff-multiframe-setup-p
          ediff-narrow-control-frame-p ediff-get-value-according-to-buffer-type
          ediff-overlay-start ediff-buffer-live-p ediff-with-current-buffer
          ediff-get-state-of-diff ediff-get-state-of-merge
          ediff-get-state-of-ancestor ediff-valid-difference-p
          ediff-strip-mode-line-format ediff-reset-mouse
          ediff-before-setup-windows-hook ediff-after-setup-windows-hook
          ediff-before-setup-control-frame-hook
          ediff-after-setup-control-frame-hook)
    (only (schemacs vc ediff-help)
          ediff-help-message ediff-brief-help-message
          ediff-use-long-help-message ediff-help-message-line-length)
    (only (schemacs vc ediff-diff)
          ediff-diff-status set!ediff-diff-status
          *ediff-skip-unsuitable-frames-function*))
  (export
   ediff-window-setup-function ediff-floating-control-frame
   ediff-multiframe ediff-merge-window-share ediff-control-window
   set!ediff-merge-window-share set!ediff-window-config-saved
   set!ediff-control-window
   ediff-window-A ediff-window-B ediff-window-C ediff-window-Ancestor
   set!ediff-window-A set!ediff-window-B set!ediff-window-C
   set!ediff-window-Ancestor
   ediff-window-config-saved ediff-window-alist ediff-split-window-function
   ediff-merge-split-window-function ediff-control-frame-parameters
   ediff-mouse-pixel-position ediff-mouse-pixel-threshold ediff-grab-mouse
   ediff-control-frame-position-function ediff-control-frame-upward-shift
   ediff-narrow-control-frame-leftward-shift
   ediff-wide-control-frame-rightward-shift ediff-wide-display-p set!ediff-wide-display-p
   ediff-wide-display-orig-parameters set!ediff-wide-display-orig-parameters
   ediff-wide-display-frame
   ediff-make-wide-display-function ediff-control-frame
   ediff-prefer-iconified-control-frame ediff-with-live-window
   ediff-get-window-by-clicking ediff-select-lowest-window
   ediff-setup-windows ediff-setup-windows-default ediff-setup-windows-plain
   ediff-setup-windows-plain-merge ediff-setup-windows-plain-compare
   ediff-setup-windows-multiframe ediff-setup-windows-multiframe-merge
   ediff-setup-windows-multiframe-compare ediff-skip-unsuitable-frames
   ediff-frame-has-dedicated-windows ediff-window-ok-for-display
   ediff-frame-make-utility ediff-setup-control-frame
   ediff-destroy-control-frame ediff-make-frame-position
   ediff-xemacs-select-frame-hook ediff-make-wide-display
   ediff-refresh-mode-lines ediff-refresh-control-frame
   ediff-make-narrow-control-buffer-id ediff-make-base-title
   ediff-make-wide-control-buffer-id ediff-get-visible-buffer-window
   ediff-keep-window-config ediff-compute-toolbar-width
   *ediff-setup-control-buffer-function*)
  (begin

    (define-syntax ediff-defvar-local
      ;; The tree's `defvar-local` (ediff-init's header explains the
      ;; repetition).
      (lambda (stx)
        (syntax-case stx ()
          ((_ name val)
           (let* ((n (syntax->datum #'name))
                  (setter (datum->syntax
                           stx
                           (string->symbol
                            (string-append "set!" (symbol->string n)))))
                  (key (datum->syntax stx (list 'quote n))))
             (quasisyntax
              (begin
                (define (#,(syntax name) . %buffer-arg)
                  (buffer-local-value
                   (if (pair? %buffer-arg) (car %buffer-arg) (current-buffer))
                   #,key #,(syntax val)))
                (define (#,setter value . %buffer-arg)
                  (set-buffer-local-value!
                   (if (pair? %buffer-arg) (car %buffer-arg) (current-buffer))
                   #,key value))
                (put #,key 'permanent-local #t))))))))

    (define *ediff-setup-control-buffer-function*
      ;; ediff-util's; that library imports this one, so the call is a
      ;; seam it installs.
      (make-parameter
       (lambda args
         (error "ediff-setup-control-buffer is not available: (schemacs vc ediff-util) is not loaded"))))

    (define-custom ediff-floating-control-frame #f
      "If non-nil, try making the control frame be floating rather than tiled."
      :type 'boolean :group 'ediff-window)

    (ediff-defvar-local ediff-merge-window-share 0.45)
    (ediff-defvar-local ediff-control-window #f)
    (ediff-defvar-local ediff-window-A #f)
    (ediff-defvar-local ediff-window-B #f)
    (ediff-defvar-local ediff-window-C #f)
    (ediff-defvar-local ediff-window-Ancestor #f)
    (ediff-defvar-local ediff-window-config-saved "")

    (define ediff-window-alist
      '((A . ediff-window-A) (?A . ediff-window-A)
        (B . ediff-window-B) (?B . ediff-window-B)
        (C . ediff-window-C) (?C . ediff-window-C)
        (Ancestor . ediff-window-Ancestor)))

    (define-custom ediff-split-window-function split-window-below
      "The function used to split the main window between buffer-A and buffer-B."
      :type 'function :group 'ediff-window)
    (define-custom ediff-merge-split-window-function split-window-right
      "The function used to split the main window between buffer-A and buffer-B."
      :type 'function :group 'ediff-window)

    (define ediff-control-frame-parameters
      (list '(name . "Ediff")
            '(minibuffer . nil)
            '(user-position . t)
            '(vertical-scroll-bars . nil)
            '(menu-bar-lines . 0)
            '(tool-bar-lines . 0)
            '(left-fringe . 0)
            '(right-fringe . 0)
            '(auto-lower . nil)
            '(auto-raise . t)
            '(visibility . nil)
            '(width . 1) '(height . 1)
            '(fullscreen . nil)
            (cons 'top (if (procedure? display-pixel-height)
                           (+ 1 (display-pixel-height))
                           3000))
            (cons 'left (if (procedure? display-pixel-width)
                            (+ 1 (display-pixel-width))
                            3000))))

    (define ediff-mouse-pixel-threshold 3)

    (define-custom ediff-grab-mouse #t
      "If t, Ediff will always grab the mouse and put it in the control frame."
      :type 'boolean :group 'ediff-window)

    (define-custom ediff-control-frame-upward-shift 42
      "The upward shift of control frame from the top of buffer A's frame."
      :type 'integer :group 'ediff-window)
    (define-custom ediff-narrow-control-frame-leftward-shift 3
      "The leftward shift of control frame from the right edge of buf A's frame."
      :type 'integer :group 'ediff-window)
    (define-custom ediff-wide-control-frame-rightward-shift 7
      "The rightward shift of control frame from the left edge of buf A's frame."
      :type 'integer :group 'ediff-window)

    (ediff-defvar-local ediff-wide-display-p #f)
    (ediff-defvar-local ediff-wide-display-orig-parameters #f)
    (ediff-defvar-local ediff-wide-display-frame #f)
    (ediff-defvar-local ediff-make-wide-display-function ediff-make-wide-display)
    (ediff-defvar-local ediff-control-frame #f)

    (define-custom ediff-prefer-iconified-control-frame #f
      "If t, keep control panel iconified when help message is off."
      :type 'boolean :group 'ediff-window)

    (define (ediff-with-live-window window thunk)
      ;; The C's macro: run THUNK in WINDOW only if it is live.
      (when (window-live-p window)
        (parameterize ((*current-frame* (window-frame window)))
          (select-window window)
          (thunk))))

    (define (ediff-get-window-by-clicking _wind _prev-wind wind-number)
      ;; The C reads mouse events here; `read--potential-mouse-event` is
      ;; not ported. Named gap: the interactive window picker is not
      ;; carried (nothing in the default setups calls it).
      (error "ediff-get-window-by-clicking is not carried (no mouse event reader)"))

    (define (ediff-select-lowest-window)
      ;; Select the lowest window on the frame.
      (let* ((lowest-window (selected-window))
             (bottom-edge (car (cdr (cdr (cdr (window-edges lowest-window))))))
             (last-window (save-excursion
                            (other-window -1)
                            (selected-window)))
             (window-search #t))
        (while-e window-search
          (let* ((this-window (next-window))
                 (next-bottom-edge
                  (car (cdr (cdr (cdr (window-edges this-window)))))))
            (if (< bottom-edge next-bottom-edge)
                (begin (set! bottom-edge next-bottom-edge)
                       (set! lowest-window this-window)))
            (select-window this-window)
            (when (eq? last-window this-window)
              (select-window lowest-window)
              (set! window-search #f))))))

    ;; Common window setup routines

    (define (ediff-setup-windows buffer-A buffer-B buffer-C control-buffer)
      (run-hooks (ediff-before-setup-windows-hook))
      (if (eq? (selected-window) (minibuffer-window))
          (other-window 1))
      (or (display-graphic-p)
          (ediff-window-setup-function ediff-setup-windows-plain))
      (or (ediff-keep-window-config control-buffer)
          (with-current-buffer
              control-buffer
            ((ediff-window-setup-function)
             buffer-A buffer-B buffer-C control-buffer)))
      (run-hooks (ediff-after-setup-windows-hook)))

    (define (ediff-setup-windows-default buffer-A buffer-B buffer-C control-buffer)
      ((if (display-graphic-p)
           ediff-setup-windows-multiframe
           ediff-setup-windows-plain)
       buffer-A buffer-B buffer-C control-buffer))

    ;; Declared here, not with the other options: `define-custom`
    ;; evaluates its standard when it is declared, and these two name
    ;; functions defined further down (Emacs's standard is the quoted
    ;; symbol, resolved later through the obarray; a Scheme value must
    ;; exist). Named ordering departure.
    (define-custom ediff-window-setup-function ediff-setup-windows-default
      "Function called to set up windows."
      :type 'function :group 'ediff-window)


    (define (ediff-setup-windows-plain buffer-A buffer-B buffer-C control-buffer)
      (with-current-buffer control-buffer
        (set!ediff-multiframe #f))
      (if (ediff-merge-job)
          (ediff-setup-windows-plain-merge buffer-A buffer-B buffer-C control-buffer)
          (ediff-setup-windows-plain-compare buffer-A buffer-B buffer-C control-buffer)))

    (define (ediff-setup-windows-plain-merge buf-A buf-B buf-C control-buffer)
      (ediff-destroy-control-frame control-buffer)
      (parameterize ((window-min-height 1))
        (let ((with-Ancestor-p (with-current-buffer control-buffer
                                 (lambda () (ediff-merge-with-ancestor-job))))
              (split-window-function #f)
              (merge-window-share #f)
              (merge-window-lines #f)
              (buf-Ancestor (with-current-buffer control-buffer
                              (lambda () (ediff-ancestor-buffer))))
              (wind-A #f) (wind-B #f) (wind-C #f) (wind-Ancestor #f))
          (with-current-buffer control-buffer
            (set! merge-window-share (ediff-merge-window-share))
            (set! split-window-function (ediff-split-window-function)))
          (delete-other-windows)
          (set-window-dedicated-p (selected-window) #f)
          (split-window-below)
          (ediff-select-lowest-window)
          ((*ediff-setup-control-buffer-function*) control-buffer)
          (other-window 1)
          (set! merge-window-lines
                (max 2 (round (* (window-height (selected-window))
                                 merge-window-share))))
          (switch-to-buffer buf-A)
          (set! wind-A (selected-window))
          (split-window-below (max 2 (- (window-height (selected-window))
                                        merge-window-lines)))
          (if (eq? (selected-window) wind-A)
              (other-window 1))
          (set! wind-C (selected-window))
          (switch-to-buffer buf-C)
          (when (and (ediff-show-ancestor) with-Ancestor-p)
            (select-window wind-C)
            (funcall split-window-function)
            (when (eq? (selected-window) wind-C)
              (other-window 1))
            (switch-to-buffer buf-Ancestor)
            (set! wind-Ancestor (selected-window)))
          (select-window wind-A)
          (funcall split-window-function)
          (if (eq? (selected-window) wind-A)
              (other-window 1))
          (switch-to-buffer buf-B)
          (set! wind-B (selected-window))
          (with-current-buffer control-buffer
            (set!ediff-window-A wind-A)
            (set!ediff-window-B wind-B)
            (set!ediff-window-C wind-C)
            (set!ediff-window-Ancestor wind-Ancestor))
          (ediff-select-lowest-window)
          ((*ediff-setup-control-buffer-function*) control-buffer))))

    (define (ediff-setup-windows-plain-compare buf-A buf-B buf-C control-buffer)
      (ediff-destroy-control-frame control-buffer)
      (parameterize ((window-min-height 1)
                     (*window-combination-resize* #t))
        (let ((split-window-function #f)
              (three-way-comparison #f)
              (wind-A-start #f) (wind-B-start #f)
              (wind-A #f) (wind-B #f) (wind-C #f))
          (with-current-buffer control-buffer
            (set! wind-A-start
                  (ediff-overlay-start
                   (ediff-get-value-according-to-buffer-type
                    'A (ediff-narrow-bounds))))
            (set! wind-B-start
                  (ediff-overlay-start
                   (ediff-get-value-according-to-buffer-type
                    'B (ediff-narrow-bounds))))
            (set! split-window-function (ediff-split-window-function))
            (set! three-way-comparison (ediff-3way-comparison-job)))
          (when (or (window-minibuffer-p)
                    (window-parameter (selected-window) 'window-side))
            (call/cc
             (lambda (k)
               (walk-window-subtree
                (lambda (window)
                  (select-window window)
                  (k #t))
                (window-main-window)))))
          (delete-other-windows)
          (set-window-dedicated-p (selected-window) #f)
          (set! wind-A (selected-window))
          (set-window-buffer! wind-A buf-A)
          (set! wind-B (funcall split-window-function))
          (set-window-buffer! wind-B buf-B)
          (select-window wind-B)
          (when three-way-comparison
            (set! wind-C (funcall split-window-function))
            (set-window-buffer! wind-C buf-C))
          (with-current-buffer control-buffer
            (set!ediff-window-A wind-A)
            (set!ediff-window-B wind-B)
            (set!ediff-window-C wind-C))
          (when (ediff-windows-job)
            (set-window-start wind-A wind-A-start)
            (set-window-start wind-B wind-B-start))
          (pop-to-buffer
           control-buffer
           '(display-buffer-in-direction
             (direction . bottom) (pop-up-frames . #f)))
          ((*ediff-setup-control-buffer-function*) control-buffer))))

    (define (ediff-setup-windows-multiframe buf-A buf-B buf-C control-buf)
      (with-current-buffer control-buf
        (set!ediff-multiframe #t))
      (if (ediff-merge-job)
          (ediff-setup-windows-multiframe-merge buf-A buf-B buf-C control-buf)
          (ediff-setup-windows-multiframe-compare buf-A buf-B buf-C control-buf)))

    (define (ediff-setup-windows-multiframe-merge buf-A buf-B buf-C control-buf)
      (parameterize ((window-min-height 1))
        (let* ((wind-A (ediff-get-visible-buffer-window buf-A))
               (wind-B (ediff-get-visible-buffer-window buf-B))
               (wind-C (ediff-get-visible-buffer-window buf-C))
               (buf-Ancestor (with-current-buffer control-buf
                               (lambda () (ediff-ancestor-buffer))))
               (wind-Ancestor (ediff-get-visible-buffer-window buf-Ancestor))
               (frame-A (if wind-A (window-frame wind-A) #f))
               (frame-B (if wind-B (window-frame wind-B) #f))
               (frame-C (if wind-C (window-frame wind-C) #f))
               (frame-Ancestor (if wind-Ancestor (window-frame wind-Ancestor) #f))
               (force-one-frame (with-current-buffer control-buf
                                  (lambda () (ediff-wide-display-p))))
               (split-window-function (with-current-buffer control-buf
                                        (lambda () (ediff-split-window-function))))
               (orig-wind (selected-window))
               (orig-frame (selected-frame))
               (use-same-frame (or force-one-frame
                                   (eq? frame-A (or frame-C orig-frame))
                                   (eq? frame-B (or frame-C orig-frame))
                                   (not (frame-live-p frame-A))
                                   (not (frame-live-p frame-B))
                                   (not (ediff-window-ok-for-display wind-A))
                                   (not (ediff-window-ok-for-display wind-B))
                                   (and (eq? frame-A frame-B)
                                        (not (frame-live-p frame-C)))))
               (use-same-frame-for-AB (and (not use-same-frame)
                                           (eq? frame-A frame-B)))
               (merge-window-share (with-current-buffer control-buf
                                     (lambda ()
                                       (ediff-merge-window-share))))
               (merge-window-lines #f)
               (designated-minibuffer-frame #f)
               (with-Ancestor-p (with-current-buffer control-buf
                                  (lambda ()
                                    (ediff-merge-with-ancestor-job))))
               (done-Ancestor (not with-Ancestor-p))
               (done-A #f) (done-B #f) (done-C #f))
          ;; buf-A on its own
          (if (and (window-live-p wind-A)
                   (not use-same-frame)
                   (not use-same-frame-for-AB))
              (begin (select-window wind-A)
                     (delete-other-windows)
                     (set! wind-A (selected-window))
                     (set! done-A #t)))
          ;; buf-B on its own
          (if (and (window-live-p wind-B)
                   (not use-same-frame)
                   (not use-same-frame-for-AB))
              (begin (select-window wind-B)
                     (delete-other-windows)
                     (set! wind-B (selected-window))
                     (set! done-B #t)))
          ;; buf-C on its own
          (if (and (window-live-p wind-C)
                   (ediff-window-ok-for-display wind-C)
                   (not use-same-frame))
              (begin (select-window wind-C)
                     (delete-other-windows)
                     (set! wind-C (selected-window))
                     (set! done-C #t)))
          ;; buf-Ancestor on its own
          (if (and (ediff-show-ancestor)
                   with-Ancestor-p
                   (window-live-p wind-Ancestor)
                   (ediff-window-ok-for-display wind-Ancestor)
                   (not use-same-frame))
              (begin (select-window wind-Ancestor)
                     (delete-other-windows)
                     (set! wind-Ancestor (selected-window))
                     (set! done-Ancestor #t)))
          (if (and use-same-frame-for-AB (window-live-p wind-A))
              (begin
                (select-window wind-A)
                (delete-other-windows)
                (set! wind-A (selected-window))
                (funcall split-window-function)
                (if (eq? (selected-window) wind-A) (other-window 1))
                (switch-to-buffer buf-B)
                (set! wind-B (selected-window))
                (set! done-A #t)
                (set! done-B #t)))
          (if use-same-frame
              (parameterize ((window-min-height 1))
                (if (and (eq? frame-A frame-B)
                         (eq? frame-B frame-C)
                         (eq? frame-C frame-Ancestor)
                         (frame-live-p frame-A))
                    (select-frame frame-A)
                    (ediff-skip-unsuitable-frames))
                (delete-other-windows)
                (set! merge-window-lines
                      (max 2 (round (* (window-height (selected-window))
                                       merge-window-share))))
                (switch-to-buffer buf-A)
                (set! wind-A (selected-window))
                (split-window-below
                 (max 2 (- (window-height (selected-window)) merge-window-lines)))
                (if (eq? (selected-window) wind-A) (other-window 1))
                (set! wind-C (selected-window))
                (switch-to-buffer buf-C)
                (when (and (ediff-show-ancestor) with-Ancestor-p)
                  (select-window wind-C)
                  (funcall split-window-function)
                  (if (eq? (selected-window) wind-C) (other-window 1))
                  (switch-to-buffer buf-Ancestor)
                  (set! wind-Ancestor (selected-window)))
                (select-window wind-A)
                (funcall split-window-function)
                (if (eq? (selected-window) wind-A) (other-window 1))
                (switch-to-buffer buf-B)
                (set! wind-B (selected-window))
                (set! done-A #t) (set! done-B #t) (set! done-C #t)
                (set! done-Ancestor #t)))
          (or done-A
              (begin (select-window orig-wind)
                     (delete-other-windows)
                     (switch-to-buffer buf-A)
                     (set! wind-A (selected-window))))
          (or done-B
              (begin (select-window orig-wind)
                     (delete-other-windows)
                     (switch-to-buffer buf-B)
                     (set! wind-B (selected-window))))
          (or done-C
              (begin (select-window orig-wind)
                     (delete-other-windows)
                     (switch-to-buffer buf-C)
                     (set! wind-C (selected-window))))
          (or done-Ancestor (not (ediff-show-ancestor))
              (begin (select-window orig-wind)
                     (delete-other-windows)
                     (switch-to-buffer buf-Ancestor)
                     (set! wind-Ancestor (selected-window))))
          (with-current-buffer control-buf
            (set!ediff-window-A wind-A)
            (set!ediff-window-B wind-B)
            (set!ediff-window-C wind-C)
            (set!ediff-window-Ancestor wind-Ancestor)
            (set! frame-A (window-frame (ediff-window-A)))
            (set! designated-minibuffer-frame
                  (window-frame (minibuffer-window frame-A))))
          (ediff-setup-control-frame control-buf designated-minibuffer-frame))))

    (define (ediff-setup-windows-multiframe-compare buf-A buf-B buf-C control-buf)
      (parameterize ((window-min-height 1)
                     (*window-combination-resize* #t))
        (let* ((wind-A (ediff-get-visible-buffer-window buf-A))
               (wind-B (ediff-get-visible-buffer-window buf-B))
               (wind-C (ediff-get-visible-buffer-window buf-C))
               (frame-A (if wind-A (window-frame wind-A) #f))
               (frame-B (if wind-B (window-frame wind-B) #f))
               (frame-C (if wind-C (window-frame wind-C) #f))
               (ctl-frame-exists-p (with-current-buffer control-buf
                                     (lambda ()
                                       (frame-live-p (ediff-control-frame)))))
               (force-one-frame (with-current-buffer control-buf
                                  (lambda () (ediff-wide-display-p))))
               (split-window-function (with-current-buffer control-buf
                                        (lambda () (ediff-split-window-function))))
               (three-way-comparison (with-current-buffer control-buf
                                       (lambda ()
                                         (ediff-3way-comparison-job))))
               (use-same-frame
                (or force-one-frame
                    (eq? frame-A frame-B)
                    (not (ediff-window-ok-for-display wind-A))
                    (not (ediff-window-ok-for-display wind-B))
                    (if three-way-comparison
                        (or (eq? frame-A frame-C)
                            (eq? frame-B frame-C)
                            (not (ediff-window-ok-for-display wind-C))
                            (not (frame-live-p frame-A))
                            (not (frame-live-p frame-B))
                            (not (frame-live-p frame-C))))
                    (and (not (frame-live-p frame-B))
                         (or ctl-frame-exists-p
                             (eq? frame-A (selected-frame))))
                    (and (not (frame-live-p frame-A))
                         (or ctl-frame-exists-p
                             (eq? frame-B (selected-frame))))))
               (wind-A-start #f) (wind-B-start #f)
               (designated-minibuffer-frame #f))
          (with-current-buffer control-buf
            (set! wind-A-start
                  (ediff-overlay-start
                   (ediff-get-value-according-to-buffer-type
                    'A (ediff-narrow-bounds))))
            (set! wind-B-start
                  (ediff-overlay-start
                   (ediff-get-value-according-to-buffer-type
                    'B (ediff-narrow-bounds)))))
          (if use-same-frame
              (begin
                (if (and (eq? frame-A frame-B) (frame-live-p frame-A))
                    (select-frame frame-A)
                    (ediff-skip-unsuitable-frames))
                (delete-other-windows)
                (switch-to-buffer buf-A)
                (set! wind-A (selected-window))
                (funcall split-window-function)
                (if (eq? (selected-window) wind-A) (other-window 1))
                (switch-to-buffer buf-B)
                (set! wind-B (selected-window))
                (if three-way-comparison
                    (begin
                      (funcall split-window-function)
                      (if (memq (selected-window) (list wind-A wind-B))
                          (other-window 1))
                      (switch-to-buffer buf-C)
                      (set! wind-C (selected-window)))))
              (begin
                (if (window-live-p wind-A)
                    (begin (select-window wind-A)
                           (delete-other-windows)
                           (set! wind-A (selected-window)))
                    (begin (ediff-skip-unsuitable-frames 'ok-unsplittable)
                           (delete-other-windows)
                           (switch-to-buffer buf-A)
                           (set! wind-A (selected-window))))
                (if (window-live-p wind-B)
                    (begin (select-window wind-B)
                           (delete-other-windows)
                           (set! wind-B (selected-window)))
                    (begin (ediff-skip-unsuitable-frames 'ok-unsplittable)
                           (delete-other-windows)
                           (switch-to-buffer buf-B)
                           (set! wind-B (selected-window))))
                (if (window-live-p wind-C)
                    (begin (select-window wind-C)
                           (delete-other-windows)
                           (set! wind-C (selected-window)))
                    (if three-way-comparison
                        (begin (ediff-skip-unsuitable-frames 'ok-unsplittable)
                               (delete-other-windows)
                               (switch-to-buffer buf-C)
                               (set! wind-C (selected-window)))))))
          (with-current-buffer control-buf
            (set!ediff-window-A wind-A)
            (set!ediff-window-B wind-B)
            (set!ediff-window-C wind-C)
            (set! frame-A (window-frame (ediff-window-A)))
            (set! designated-minibuffer-frame
                  (window-frame (minibuffer-window frame-A))))
          (if (ediff-windows-job)
              (begin
                (set-window-start wind-A wind-A-start)
                (set-window-start wind-B wind-B-start)))
          (ediff-setup-control-frame control-buf designated-minibuffer-frame))))

    (define (ediff-skip-unsuitable-frames . rest)
      "Skip unsplittable frames and frames that have dedicated windows."
      (let ((ok-unsplittable (and (pair? rest) (car rest))))
        (if (display-graphic-p)
            (let ((wind-frame (window-frame (selected-window)))
                  (seen-windows '()))
              (while-e (and (not (memq (selected-window) seen-windows))
                            (or (ediff-frame-has-dedicated-windows wind-frame)
                                (ediff-frame-iconified-p wind-frame)
                                (< (frame-height wind-frame)
                                   (* 3 (window-min-height)))
                                (if ok-unsplittable
                                    #f
                                    (frame-parameter wind-frame 'unsplittable))))
                (set! seen-windows (cons (selected-window) seen-windows))
                (other-window 1 #t)
                (set! wind-frame (window-frame (selected-window))))
              (if (memq (selected-window) seen-windows)
                  (set! wind-frame (make-frame '((unsplittable)))))
              (select-frame wind-frame)))))

    (define (ediff-frame-has-dedicated-windows frame)
      (let ((ans #f))
        (walk-windows
         (lambda (wind) (if (window-dedicated-p wind) (set! ans #t)))
         'ignore-minibuffer
         frame)
        ans))

    (define (ediff-window-ok-for-display wind)
      (and
       (window-live-p wind)
       (or
        (eq? wind (next-window wind 'ignore-minibuffer (window-frame wind)))
        (not (ediff-frame-has-dedicated-windows (window-frame wind))))))

    (define (ediff-frame-iconified-p frame)
      ;; See the header: frames are never iconified here.
      (and (display-graphic-p)
           (frame-live-p frame)
           (eq? (frame-visible-p frame) 'icon)))

    (define (ediff-frame-make-utility frame)
      ;; `x-change-window-property` is not ported (see the header).
      #f)

    (define (ediff-setup-control-frame ctl-buffer designated-minibuffer-frame)
      (parameterize ((window-min-height 1))
        (let ((ctl-frame-iconified-p #f)
              (dont-iconify-ctl-frame #f)
              (deiconify-ctl-frame #f)
              (ctl-frame #f)
              (old-ctl-frame #f)
              (lines 0)
              (fheight 0)
              (fwidth 0)
              (adjusted-parameters '()))
          (with-current-buffer ctl-buffer
            (run-hooks (ediff-before-setup-control-frame-hook)))
          (set! old-ctl-frame (with-current-buffer ctl-buffer
                                (lambda () (ediff-control-frame))))
          (with-current-buffer ctl-buffer
            (set! ctl-frame (if (frame-live-p old-ctl-frame)
                                old-ctl-frame
                                (make-frame ediff-control-frame-parameters)))
            (set!ediff-control-frame ctl-frame)
            (guard (e (#t #f))
              (if (face-attribute 'mode-line ':box)
                  (set-face-attribute 'mode-line ctl-frame ':box #f))))
          (set! ctl-frame-iconified-p (ediff-frame-iconified-p ctl-frame))
          (select-frame ctl-frame)
          (if (window-dedicated-p (selected-window))
              #f
              (begin (delete-other-windows)
                     (switch-to-buffer ctl-buffer)))
          ((*ediff-setup-control-buffer-function*) ctl-buffer)
          (set! dont-iconify-ctl-frame
                (not (string=? (ediff-help-message)
                               (ediff-brief-help-message))))
          (set! deiconify-ctl-frame
                (and (eq? (*this-command*) 'ediff-toggle-help)
                     dont-iconify-ctl-frame))
          (set! lines (+ 1 (count-lines (point-min) (point-max))))
          (set! fheight lines)
          (set! fwidth (max (+ (ediff-help-message-line-length) 2) 0))
          (set! adjusted-parameters
                (list (cons 'minibuffer
                            (minibuffer-window designated-minibuffer-frame))
                      (cons 'width fwidth)
                      (cons 'height fheight)
                      (cons 'user-position #t)))
          (set! adjusted-parameters
                (cons (if (ediff-use-long-help-message)
                          '(auto-raise . #f)
                          '(auto-raise . #t))
                      adjusted-parameters))
          (if (eq? system-type 'windows-nt)
              (modify-frame-parameters ctl-frame adjusted-parameters))
          (goto-char (point-min))
          (modify-frame-parameters ctl-frame adjusted-parameters)
          (when (and (ediff-floating-control-frame)
                     (eq? (*window-system*) 'x))
            (ediff-frame-make-utility ctl-frame))
          (make-frame-visible ctl-frame)
          (select-frame ctl-frame)
          (ediff-refresh-control-frame)
          (cond ((and (ediff-prefer-iconified-control-frame)
                      (not ctl-frame-iconified-p)
                      (not dont-iconify-ctl-frame))
                 (iconify-frame ctl-frame))
                ((or deiconify-ctl-frame (not ctl-frame-iconified-p))
                 (raise-frame ctl-frame)))
          (set-window-dedicated-p (selected-window) #t)
          (modify-frame-parameters
           ctl-frame
           ((ediff-control-frame-position-function) ctl-buffer fwidth fheight))
          (if (display-graphic-p)
              (let ((count 7))
                (sit-for 0.1)
                (while-e (and (not (frame-visible-p ctl-frame)) (> count 0))
                  (set! count (- count 1))
                  (sit-for 0.3))))
          (or (ediff-frame-iconified-p ctl-frame)
              (ediff-reset-mouse ctl-frame
                                 (or (eq? (*this-command*) 'ediff-quit)
                                     (not (eq? (ediff-grab-mouse) #t)))))
          (with-current-buffer ctl-buffer
            (run-hooks (ediff-after-setup-control-frame-hook))))))

    (define (ediff-destroy-control-frame ctl-buffer)
      (ediff-with-current-buffer
          ctl-buffer
        (lambda ()
          (if (and (display-graphic-p)
                   (frame-live-p (ediff-control-frame)))
              (let ((ctl-frame (ediff-control-frame)))
                (set!ediff-control-frame #f)
                (delete-frame ctl-frame)))))
      (if (ediff-multiframe)
          (ediff-skip-unsuitable-frames)))

    (define (ediff-make-frame-position ctl-buffer ctl-frame-width ctl-frame-height)
      (with-current-buffer ctl-buffer
        (lambda ()
          (let* ((frame-A (window-frame (ediff-window-A)))
                 (frame-A-pos (frame-position frame-A))
                 (frame-A-left (car frame-A-pos))
                 (frame-A-top (cdr frame-A-pos))
                 (frame-A-width (frame-width frame-A))
                 (ctl-frame (ediff-control-frame))
                 (horizontal-adjustment 0)
                 (upward-adjustment 0)
                 (ctl-frame-top 0)
                 (ctl-frame-left 0))
            (set! horizontal-adjustment (* 2 (ediff-control-buffer-number)))
            (set! upward-adjustment (* -14 (ediff-control-buffer-number)))
            (set! ctl-frame-top
                  (- frame-A-top upward-adjustment
                     (ediff-control-frame-upward-shift)))
            (set! ctl-frame-left
                  (+ frame-A-left
                     (if (ediff-use-long-help-message)
                         (* (frame-char-width ctl-frame)
                            (+ (ediff-wide-control-frame-rightward-shift)
                               horizontal-adjustment))
                         (- (* frame-A-width (frame-char-width frame-A))
                            (* (frame-char-width ctl-frame)
                               (+ ctl-frame-width
                                  (ediff-narrow-control-frame-leftward-shift)
                                  horizontal-adjustment))))))
            (set! ctl-frame-top
                  (min ctl-frame-top
                       (- (display-pixel-height)
                          (* 2 ctl-frame-height
                             (frame-char-height ctl-frame)))))
            (set! ctl-frame-left
                  (min ctl-frame-left
                       (- (display-pixel-width)
                          (* ctl-frame-width (frame-char-width ctl-frame)))))
            (set! ctl-frame-top (max ctl-frame-top 1))
            (set! ctl-frame-left (max ctl-frame-left 1))
            (list (cons 'top ctl-frame-top)
                  (cons 'left ctl-frame-left))))))

    ;; Same ordering note as `ediff-window-setup-function`.
    (define-custom ediff-control-frame-position-function ediff-make-frame-position
      "Function to call to determine the desired location for the control panel."
      :type 'function :group 'ediff-window)

    (define (ediff-xemacs-select-frame-hook)
      (if (and (equal? (selected-frame) (ediff-control-frame))
               (not (ediff-use-long-help-message)))
          (raise-frame (ediff-control-frame))))

    (define (ediff-make-wide-display)
      "Construct an alist of parameters for the wide display."
      (let* ((frame-A (window-frame (ediff-window-A)))
             (frame-A-params (frame-parameters frame-A))
             (cw (frame-char-width frame-A))
             (wd (- (quotient (display-pixel-width) cw) 5)))
        (set!ediff-wide-display-orig-parameters
         (list (cons 'left
                     (max 0 (or (cdr (assq 'left frame-A-params)) 0)))
               (cons 'width (cdr (assq 'width frame-A-params)))))
        (set!ediff-wide-display-frame frame-A)
        (modify-frame-parameters
         frame-A (list (cons 'left cw) (cons 'width wd)
                       (cons 'user-position #t)))))

    (define (ediff-refresh-mode-lines)
      (let ((buf-A-state-diff #f)
            (buf-B-state-diff #f)
            (buf-C-state-diff #f)
            (buf-C-state-merge #f))
        (if (ediff-valid-difference-p)
            (begin
              (set! buf-C-state-diff
                    (ediff-get-state-of-diff (ediff-current-difference) 'C))
              (set! buf-C-state-merge
                    (ediff-get-state-of-merge (ediff-current-difference)))
              (set! buf-A-state-diff
                    (ediff-get-state-of-diff (ediff-current-difference) 'A))
              (set! buf-B-state-diff
                    (ediff-get-state-of-diff (ediff-current-difference) 'B))
              (set! buf-A-state-diff (if buf-A-state-diff
                                         (format "[%s] " buf-A-state-diff)
                                         ""))
              (set! buf-B-state-diff (if buf-B-state-diff
                                         (format "[%s] " buf-B-state-diff)
                                         ""))
              (set! buf-C-state-diff
                    (if (and (ediff-buffer-live-p (ediff-buffer-C))
                             (or buf-C-state-diff buf-C-state-merge))
                        (format "[%s%s%s] "
                                (or buf-C-state-diff "")
                                (if buf-C-state-merge
                                    (concat " " buf-C-state-merge)
                                    "")
                                (if (ediff-get-state-of-ancestor
                                     (ediff-current-difference))
                                    " AncestorEmpty"
                                    ""))
                        "")))
            (begin
              (set! buf-A-state-diff "")
              (set! buf-B-state-diff "")
              (set! buf-C-state-diff "")))
        (set!mode-line-format
         (if (ediff-narrow-control-frame-p)
             (list "   "
                   (buffer-local-value (current-buffer)
                                       'mode-line-buffer-identification #f))
             (list "-- "
                   (buffer-local-value (current-buffer)
                                       'mode-line-buffer-identification #f)
                   (list 'ediff-use-long-help-message "        Quick Help"))))
        ;; Emacs `setq`s `mode-line-buffer-identification`, a variable
        ;; this tree reaches through the buffer's slot.
        (set-buffer-local-value!
         (current-buffer) 'mode-line-buffer-identification
         (if (ediff-narrow-control-frame-p)
             (ediff-make-narrow-control-buffer-id 'skip-name)
             (ediff-make-wide-control-buffer-id)))
        (force-mode-line-update)
        (if (and (display-graphic-p) (frame-live-p (ediff-control-frame)))
            (ediff-refresh-control-frame))
        (ediff-with-current-buffer
            (ediff-buffer-A)
          (lambda ()
            (set!ediff-diff-status buf-A-state-diff)
            (ediff-strip-mode-line-format)
            (set!mode-line-format
             (list " A: " 'ediff-diff-status (mode-line-format)))
            (force-mode-line-update)))
        (ediff-with-current-buffer
            (ediff-buffer-B)
          (lambda ()
            (set!ediff-diff-status buf-B-state-diff)
            (ediff-strip-mode-line-format)
            (set!mode-line-format
             (list " B: " 'ediff-diff-status (mode-line-format)))
            (force-mode-line-update)))
        (if (ediff-3way-job-value)
            (ediff-with-current-buffer
                (ediff-buffer-C)
              (lambda ()
                (set!ediff-diff-status buf-C-state-diff)
                (ediff-strip-mode-line-format)
                (set!mode-line-format
                 (list " C: " 'ediff-diff-status (mode-line-format)))
                (force-mode-line-update))))
        (if (ediff-buffer-live-p (ediff-ancestor-buffer))
            (ediff-with-current-buffer
                (ediff-ancestor-buffer)
              (lambda ()
                (ediff-strip-mode-line-format)
                (set!mode-line-format
                 (list " Ancestor: "
                       (cond ((not (string? buf-C-state-merge)) "")
                             ((string-match "prefer-A" buf-C-state-merge)
                              "[=diff(B)] ")
                             ((string-match "prefer-B" buf-C-state-merge)
                              "[=diff(A)] ")
                             (else ""))
                       (mode-line-format))))))))

    (define (ediff-refresh-control-frame)
      (modify-frame-parameters
       (ediff-control-frame)
       (list (cons 'title (ediff-make-base-title))
             (cons 'icon-name (ediff-make-narrow-control-buffer-id)))))

    (define (ediff-make-narrow-control-buffer-id . rest)
      (let ((skip-name (and (pair? rest) (car rest))))
        (concat
         (if skip-name " " (ediff-make-base-title))
         (cond ((< (ediff-current-difference) 0)
                (format " _/%d" (ediff-number-of-differences)))
               ((>= (ediff-current-difference) (ediff-number-of-differences))
                (format " $/%d" (ediff-number-of-differences)))
               (else
                (format " %d/%d"
                        (+ 1 (ediff-current-difference))
                        (ediff-number-of-differences)))))))

    (define (ediff-make-base-title)
      (concat
       (cdr (assq 'name ediff-control-frame-parameters))
       (ediff-control-buffer-suffix)))

    (define (ediff-make-wide-control-buffer-id)
      (list
       (concat "%b   "
               (propertize
                (cond ((< (ediff-current-difference) 0)
                       (format "At start of %d diffs"
                               (ediff-number-of-differences)))
                      ((>= (ediff-current-difference)
                           (ediff-number-of-differences))
                       (format "At end of %d diffs"
                               (ediff-number-of-differences)))
                      (else
                       (format "diff %d of %d"
                               (+ 1 (ediff-current-difference))
                               (ediff-number-of-differences))))
                'face 'mode-line-buffer-id))))

    (define (ediff-get-visible-buffer-window buff)
      (if (ediff-buffer-live-p buff)
          (get-buffer-window buff 'visible)))

    (define (ediff-keep-window-config control-buf)
  (and (eq? control-buf (current-buffer))
       (/= (buffer-size) 0)
       (ediff-with-current-buffer
           control-buf
         (lambda ()
           (let ((ctl-wind (ediff-control-window))
                 (A-wind (ediff-window-A))
                 (B-wind (ediff-window-B))
                 (C-wind (ediff-window-C))
                 (ancestor-job (ediff-merge-with-ancestor-job))
                 (Ancestor-wind (ediff-window-Ancestor)))
             (and (ediff-window-visible-p A-wind)
                  (ediff-window-visible-p B-wind)
                  (or (not (ediff-3way-job))
                      (ediff-window-visible-p C-wind))
                  (or (not ancestor-job)
                      (not (ediff-show-ancestor))
                      (ediff-window-visible-p Ancestor-wind))
                  (eq? (window-buffer A-wind) (ediff-buffer-A))
                  (eq? (window-buffer B-wind) (ediff-buffer-B))
                  (or (not (ediff-3way-job))
                      (eq? (window-buffer C-wind) (ediff-buffer-C)))
                  (or (not ancestor-job)
                      (not (ediff-show-ancestor))
                      (eq? (window-buffer Ancestor-wind)
                           (ediff-ancestor-buffer)))
                  (string=? (ediff-window-config-saved)
                           (format "%S%S%S%S%S%S%S%S"
                                   ctl-wind A-wind B-wind C-wind
                                   Ancestor-wind
                                   (ediff-split-window-function)
                                   (ediff-multiframe-setup-p)
                                   (ediff-wide-display-p)))))))))

    (define (ediff-window-visible-p wind)
      (and (window-live-p wind)
           (frame-visible-p (window-frame wind))))

    (define (ediff-compute-toolbar-width)
      0)

    ;; ediff-diff declared the frame-skipping seam; this library is where
    ;; the C defines it.
    (*ediff-skip-unsuitable-frames-function* ediff-skip-unsuitable-frames)

  ))
