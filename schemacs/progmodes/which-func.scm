(define-library (schemacs progmodes which-func)
  ;; GNU Emacs's `lisp/progmodes/which-func.el' (`which-func.el:1-412'),
  ;; ported whole in the file's order.
  ;;
  ;; **Named gaps**, each because what it needs is not carried here:
  ;;
  ;; * the header-line arm (`which-func--use-header-line',
  ;;   `which-func--header-line-remove`, and the `which-func-display'
  ;;   value `header'/`mode-and-header'): this tree has a tab line but
  ;;   no header line, so the option's mode-line values are the ones
  ;;   that do anything;
  ;; * the ediff integration at the end: the three `ediff-window-A/B/C'
  ;;   slots are read from the buffer's slot store without importing
  ;;   ediff, and `ediff-select-hook' is not touched, because Emacs
  ;;   itself loads no ediff code from which-func and a Scheme library
  ;;   would;
  ;; * `idle-update-delay`'s obsolete-indirection: the default here is
  ;;   the 0.5 second constant it resolves to.
  ;;
  ;; `which-function-mode`'s entry goes into `mode-line-misc-info`, which
  ;; `xdisp.scm`'s default mode line names; `which-func-current` is a
  ;; registered mode-line variable because the C makes it a defconst the
  ;; format's `:propertize` evaluates.

  (import
    (scheme base)
    (scheme char)
    (only (schemacs fns) make-hash-table gethash puthash)
    (only (schemacs eval) funcall)
    (only (schemacs data) /=)
    (only (schemacs core lisp) beginning-of-defun end-of-defun
          narrow-to-defun)
    (only (schemacs core syntax-macros) when-e)
    (only (schemacs subr) string-replace last kbd run-hook-with-args-until-success
          add-hook remove-hook *after-change-major-mode-hook*)
    (only (schemacs buffer) current-buffer with-current-buffer buffer-list
          local-variable-p buffer-local-value set-buffer-local-value!
          buffer-saved-size buffer-chars-modified-tick
          overlayp overlay-start)
    (only (schemacs editfns) point point-min point-max goto-char save-excursion
          line-end-position narrow-to-region widen message)
    (only (schemacs frame) selected-window window-buffer window-live-p)
    (only (schemacs window) with-selected-window)
    (only (schemacs xdisp) *mode-line-misc-info* register-mode-line-variable!
          force-mode-line-update)
    (only (schemacs core derived) derived-mode-p)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs core timer) timerp run-with-idle-timer cancel-timer)
    (only (schemacs imenu) imenu--make-index-alist imenu--index-alist
          set!imenu--index-alist imenu-create-index-function
          imenu-menubar-modified-tick imenu--subalist-p)
    (only (schemacs vc add-log) add-log-current-defun
          *add-log-current-defun-function*)
    (only (schemacs marker) number-or-marker-p)
    (only (schemacs faces) defface)
    (only (schemacs keymap) make-sparse-keymap define-key)
    (only (schemacs command) define-command current-prefix-arg uarg->integer
          quit-condition?)
    (only (schemacs custom) define-custom)
    (only (schemacs help) substitute-command-keys))

  (export which-func-unknown *which-func-modes* *which-func-non-auto-modes*
          *which-func-display* *which-func-maxout* *which-func-update-delay*
          which-func-keymap which-func-format
          which-func-imenu-joiner-function which-func-cleanup-function
          *which-func-functions* which-func-mode which-func--use-header-line
          which-func--use-mode-line which-func-try-to-enable
          which-func--header-line-remove which-func--disable
          which-func-ff-hook which-func-update which-func-update-1
          which-func-update-timer which-function-mode
          which-function-imenu-failed which-function
          which-func-update-ediff-windows which-func-current
          which-func-table)

  (begin

    ;; GNU Emacs's `(defvar which-func-unknown "n/a")`, "String to
    ;; display in the mode line when current function is unknown."
    (define which-func-unknown "n/a")

    (define-custom *which-func-modes* #t
      "List of major modes for which Which Function mode should be used.
For other modes it is disabled.  If this is equal to t,
then Which Function mode is enabled in any major mode that supports it."
      :version "24.3"
      :type '(choice (const :tag "All modes" t)
                     (repeat (symbol :tag "Major mode"))))

    (define-custom *which-func-non-auto-modes* '()
      "List of major modes where Which Function mode is inactive till Imenu is used.
This means that Which Function mode won't really do anything
until you use Imenu, in these modes.  Note that files
larger than `which-func-maxout' behave in this way too;
Which Function mode doesn't do anything until you use Imenu.

If Which Function delays the initial display of buffers too much,
e.g., when it is used with Eglot, and the language server takes a
long time to send the information, you can use this option to delay
activation of Which Function until Imenu is used for the first time."
      :type '(repeat (symbol :tag "Major mode")))

    (define-custom *which-func-display* 'mode
      "Where to display the function name.

If `mode', display in the mode line.  If `header', display in the
header line.  If `mode-and-header', display in both."
      :type '(choice (const :tag "Display in mode line" mode)
                     (const :tag "Display in header line" header)
                     (const :tag "Display in both header and mode line"
                            mode-and-header))
      :version "30.1")

    (define-custom *which-func-maxout* 500000
      "Don't automatically compute the Imenu menu if buffer is this big or bigger.
Zero means compute the Imenu menu regardless of size.

If Which Function delays the initial display of buffers too much,
e.g., when it is used with Eglot, and the language server takes a
long time to send the information, you can use this option to delay
activation of Which Function until Imenu is used for the first time."
      :type 'natnum)

    (define-custom *which-func-update-delay* 0.5
      ;; Emacs's default is the now-obsolete `idle-update-delay`,
      ;; whose value is this constant; the indirection has nothing to
      ;; redirect to here.
      "Idle time delay before `which-function-mode` updates its display.
When point moves, wait this many seconds after Emacs becomes idle before
doing an update."
      :type 'number
      :group 'display
      :version "30.1")

    (define which-func-keymap
      ;; `which-func.el:158`. The middle command is an anonymous lambda
      ;; in Emacs; a keymap here holds procedures, and the dispatcher
      ;; needs a command record, so it takes a name.
      (let ((map (make-sparse-keymap)))
        (define-key map (kbd "<mode-line> <mouse-1>") beginning-of-defun)
        (define-key map (kbd "<mode-line> <mouse-2>")
                    'which-func-toggle-narrowing)
        (define-key map (kbd "<mode-line> <mouse-3>") end-of-defun)
        map))

    (defface 'which-func
      '(;; The default mode-line face on a high-color display is a
        ;; relatively light color ("grey75"), and only the
        ;; light-background variant of `font-lock-function-name-face'
        ;; is visible against it.
        (((class color) (min-colors 88) (background light))
         :inherit font-lock-function-name-face)
        ;; The default mode-line face on other display types is
        ;; inverse-video; it seems that only in the dark-background
        ;; case is `font-lock-function-name-face' visible against it.
        (((class grayscale mono) (background dark))
         :inherit font-lock-function-name-face)
        (((class color) (background light))
         :inherit font-lock-function-name-face)
        ;; If none of the above cases, use an explicit color chosen to
        ;; contrast well with the default mode-line face.
        (((class color) (min-colors 88) (background dark))
         :foreground "Blue1")
        (((background dark))
         :foreground "Blue1")
        (t
         :foreground "LightSkyBlue"))
      "Face used to highlight mode line function names.")

    (define-custom *which-func-format*
      (list "["
            (list ':propertize 'which-func-current
                  'local-map which-func-keymap
                  'face 'which-func
                  'mouse-face 'mode-line-highlight
                  'help-echo (substitute-command-keys
                              (string-append
                               "Current function\n"
                               "\\`mouse-1': go to beginning\n"
                               "\\`mouse-2': toggle rest visibility\n"
                               "\\`mouse-3': go to end")))
            "]")
      "Format for displaying the function in the mode line."
      :version "28.1"
      :type 'sexp)

    (define which-func-imenu-joiner-function
      ;; Emacs's default is `(lambda (x) (car (last x)))'. A plain
      ;; variable holding a procedure, as the C has it.
      (lambda (x) (car (last x))))

    (define which-func-cleanup-function #f)

    (define which-func-table (make-hash-table))

    (define which-func-current
      ;; `which-func.el:201`: `(:eval (string-replace "%" "%%" (or
      ;; (gethash (selected-window) which-func-table)
      ;; which-func-unknown)))'. A defconst whose value is the construct;
      ;; the format's `:propertize` evaluates it through the registry.
      (list ':eval
            (lambda ()
              (string-replace
               "%" "%%"
               (or (gethash (selected-window) which-func-table)
                   which-func-unknown)))))

    ;; `which-func-mode` is a buffer-local `defvar-local` in Emacs; the
    ;; store is this tree's, behind the two accessors below.

    (define (which-func-mode-value . args)
      (let ((buffer (if (pair? args) (car args) (current-buffer))))
        (buffer-local-value buffer 'which-func-mode #f)))
    (define (set!which-func-mode-value value . args)
      (let ((buffer (if (pair? args) (car args) (current-buffer))))
        (set-buffer-local-value! buffer 'which-func-mode value)))

    (define (which-func--use-header-line-value . args)
      (let ((buffer (if (pair? args) (car args) (current-buffer))))
        (buffer-local-value buffer 'which-func--use-header-line #f)))
    (define (set!which-func--use-header-line-value value . args)
      (let ((buffer (if (pair? args) (car args) (current-buffer))))
        (set-buffer-local-value! buffer 'which-func--use-header-line value)))

    (define (which-func--use-mode-line-value . args)
      (let ((buffer (if (pair? args) (car args) (current-buffer))))
        (buffer-local-value buffer 'which-func--use-mode-line #f)))
    (define (set!which-func--use-mode-line-value value . args)
      (let ((buffer (if (pair? args) (car args) (current-buffer))))
        (set-buffer-local-value! buffer 'which-func--use-mode-line value)))

    (define-command (which-func-toggle-narrowing)
      "Toggle narrowing to the current function, or widen if already narrowed."
      (interactive)
      (if (= (point-min) 1)
          (narrow-to-defun)
          (widen)))

    (define (which-func-try-to-enable)
      (when (which-function-mode-variable)
        (unless (local-variable-p 'which-func-mode (current-buffer))
          (set!which-func-mode-value
           (or (eq? (*which-func-modes*) #t)
               (derived-mode-p (*which-func-modes*))))
          (set!which-func--use-mode-line-value
           (and (memq (*which-func-display*) '(mode mode-and-header)) #t))
          (set!which-func--use-header-line-value
           (and (memq (*which-func-display*) '(header mode-and-header)) #t)))
        ;; The header-line arm is a named gap (no header lines here);
        ;; the mode-line arm reaches the display through
        ;; `mode-line-misc-info`, added at load below.
        #f))

    (define (which-func--header-line-remove)
      ;; A named gap: this tree has no header line to remove the
      ;; construct from.
      #f)

    (define (which-func--disable)
      (which-func--header-line-remove)
      (set!which-func-mode-value #f))

    (define (which-func-ff-hook)
      "`after-change-major-mode-hook' for Which Function mode.
It creates the Imenu index for the buffer, if necessary."
      (which-func-try-to-enable)
      (guard (e ((quit-condition? e) (raise e))
                 (#t
                  ;; Emacs catches `imenu-unavailable` and disables
                  ;; silently, and any other error messages then
                  ;; disables; this tree has one error condition, so
                  ;; both arms are the second - the effect on the mode
                  ;; is the same.
                  (message "which-func-ff-hook error: ~s" e)
                  (which-func--disable)))
        (when (and (which-func-mode-value)
                   (not (derived-mode-p (*which-func-non-auto-modes*)))
                   (or (not (*which-func-maxout*))
                       (< (buffer-saved-size (current-buffer))
                          (*which-func-maxout*))
                       (= (*which-func-maxout*) 0)))
          (set!imenu--index-alist
           (save-excursion (funcall (imenu-create-index-function)))))))

    ;; Emacs adds this at `which-func.el:209', before the function it
    ;; names; a Scheme binding is a value, so it goes after the defun.
    (add-hook *after-change-major-mode-hook* which-func-ff-hook #t)

    (define (which-func-update)
      "Update the Which-Function mode display in the current window."
      (which-func-update-1 (selected-window)))

    (define (which-func-update-1 window)
      "Update the Which Function mode display for window WINDOW."
      (with-selected-window window
        (when (which-func-mode-value)
          (guard (e ((quit-condition? e) (raise e))
                     (#t
                      (which-func--disable)
                      (error "Error in which-func-update: ~s" e)))
            (let ((current (which-function)))
              (unless (equal? current (gethash window which-func-table))
                (puthash window current which-func-table)
                (force-mode-line-update)))))))

    (define which-func-update-timer #f)

    ;; `(unless (or (assq 'which-func-mode mode-line-misc-info) ...)`:
    ;; the construct says "only display when the global mode is enabled,
    ;; and the buffer supports it, and the mode line is where it goes".
    (unless (or (assq 'which-func-mode (*mode-line-misc-info*))
                (assq 'which-function-mode (*mode-line-misc-info*)))
      (*mode-line-misc-info*
       (cons '(which-function-mode
               (which-func-mode
                (which-func--use-mode-line
                 ("" which-func-format " "))))
             (*mode-line-misc-info*))))

    (define-minor-mode which-function-mode
      "Toggle mode line display of current function (Which Function mode).

Which Function mode is a global minor mode.  When enabled, the
current function name is continuously displayed in the mode line,
in certain major modes."
      :global t :group 'which-func
      (when (timerp which-func-update-timer)
        (cancel-timer which-func-update-timer))
      (set! which-func-update-timer #f)
      (when (which-function-mode-variable)
        ;; Turn it on.
        (set! which-func-update-timer
              (run-with-idle-timer (*which-func-update-delay*)
                                   #t which-func-update)))
      (for-each
       (lambda (buf)
         (with-current-buffer buf
           (which-func--header-line-remove)
           (which-func-ff-hook)))
       (buffer-list)))

    (define (which-function-imenu-failed-value . args)
      (let ((buffer (if (pair? args) (car args) (current-buffer))))
        (buffer-local-value buffer 'which-function-imenu-failed #f)))
    (define (set!which-function-imenu-failed-value value . args)
      (let ((buffer (if (pair? args) (car args) (current-buffer))))
        (set-buffer-local-value! buffer 'which-function-imenu-failed value)))

    ;; Emacs's `(defvar which-func-functions nil)`, "List of functions
    ;; for `which-function' to call with no arguments." A hook: modes
    ;; `add-hook' it, so it is a parameter.
    (define *which-func-functions* (make-parameter '()))

    (define (which-function)
      "Return current function name based on point.
Uses `which-func-functions', `add-log-current-defun',
or `imenu--index-alist'.
If no function name is found, return nil."
      (let ((name (run-hook-with-args-until-success *which-func-functions*))
            (minoffset #f)
            (alist #f)
            (imstack '())
            (namestack '()))
        ;; Try using add-log support.
        (when (not name)
          (set! name (add-log-current-defun)))
        ;; If Imenu is loaded, try to make an index alist with it.
        ;; If `add-log-current-defun' ran and gave nil, accept that.
        (when (and (not name)
                   (not (*add-log-current-defun-function*)))
          (when (and (not name)
                     (or (not (imenu--index-alist))
                         ;; Update if outdated
                         (/= (buffer-chars-modified-tick)
                             (imenu-menubar-modified-tick)))
                     (not (which-function-imenu-failed-value)))
            (guard (e (#t #f))
              (imenu--make-index-alist #t))
            (unless (imenu--index-alist)
              (set!which-function-imenu-failed-value #t)))
          ;; If we have an index alist, use it.
          (when (and (not name) (imenu--index-alist))
            (set! alist (imenu--index-alist))
            (set! minoffset (point-max))
            ;; Elements of alist are either ("name" . marker), or
            ;; ("submenu" ("name" . marker) ...). The list can be
            ;; arbitrarily nested.
            (let loop ()
              ;; Emacs's `(while (or alist imstack))` is a nil test; the
              ;; empty list is true in Scheme, so both sides need `pair?`.
              (if (or (pair? alist) (pair? imstack))
                  (begin
                    (if (not alist)
                        (begin
                          (set! alist (car imstack))
                          (set! namestack (cdr namestack))
                          (set! imstack (cdr imstack)))
                        (let ((pair (and (pair? alist) (car alist))))
                          (set! alist (if (pair? alist) (cdr alist) '()))
                          (cond
                           ((not (pair? pair)) #f)
                           ((imenu--subalist-p pair)
                            (set! imstack (cons alist imstack))
                            (set! namestack (cons (car pair) namestack))
                            (set! alist (cdr pair)))
                           (else
                            (let ((mark (cdr pair)))
                              (when (overlayp mark)
                                (set! mark (overlay-start mark)))
                              (when (number-or-marker-p mark)
                                (let ((offset (- (point) mark)))
                                  (when (and (>= offset 0)
                                             (or (not minoffset)
                                                 (< offset minoffset)))
                                    (set! minoffset offset)
                                    (set! name
                                          (if (not which-func-imenu-joiner-function)
                                              (car pair)
                                              (funcall
                                               which-func-imenu-joiner-function
                                               (reverse
                                                (cons (car pair) namestack)))))))))))))
                    (loop))
                  #f))))
        ;; Filter the name if requested.
        (when-e name
          (if which-func-cleanup-function
              (funcall which-func-cleanup-function name)
              name))))

    ;; Integration with ediff - a named gap, see the library header.
    (define (which-func-update-ediff-windows)
      "Update Which-Function mode display for Ediff windows."
      (let ((buf (current-buffer)))
        (when (and (derived-mode-p 'ediff-mode)
                   (which-function-mode-variable))
          (for-each
           (lambda (key)
             (let ((w (buffer-local-value buf key #f)))
               (when w (which-func-update-1 w))))
           '(ediff-window-A ediff-window-B ediff-window-C)))))

    ;; `which-func-current` is a defconst here and a registry entry for
    ;; the mode line's `:propertize` (`xdisp.scm`'s
    ;; `mode-line-symbol-value`); `which-func-format` is the option.
    (register-mode-line-variable! 'which-func-current
                                  (lambda () which-func-current))
  ))
