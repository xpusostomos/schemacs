;;; magit-margin.scm --- Margin support  -*- scheme -*-
;;
;; A port of GNU Magit's `lisp/magit-margin.el'
;; (<https://github.com/magit/magit>), in the file's order: the
;; settings, the transient commands, the core window-margin functions,
;; the age formatter and the custom support.
;;
;; Representation notes:
;;
;;   * `defvar-local' -> an accessor pair over the buffer slot.
;;   * `symbol-value' of an option -> Custom's recorded reader,
;;     `((custom--getter SYMBOL) SYMBOL)'; the `magit-*-margin' options
;;     are `define-custom' parameters in the libraries that own them.
;;   * `setf' of a list element -> `set-car!'/`list-set!' on the
;;     buffer's own copy (the config is `copy-sequence'd when made).
;;   * `when' in value position is not Emacs's nil.
;;--------------------------------------------------------------

(define-library (schemacs external magit magit-margin)
  (import
    (scheme base)
    (only (guile) set-car!)
    (only (schemacs custom)
          defgroup define-custom custom--getter custom--setter)
    (only (schemacs symbol-props) get)
    (only (schemacs core eieio) oref)
    (only (schemacs core pcase) pcase pcase-let*)
    (only (schemacs transient)
          transient-define-prefix transient-define-suffix)
    (only (schemacs external magit magit-git)
          *magit-maybe-make-margin-overlay-function*)
    (only (schemacs external magit magit-section)
          magit-section-match magit-section-visibility-indicator
          magit-insert-section--current)
    (only (schemacs external magit magit-mode)
          magit-refresh magit-refresh-buffer
          *magit-set-buffer-margins-function*)
    (only (schemacs buffer)
          current-buffer buffer-list with-current-buffer major-mode
          buffer-local-value set-buffer-local-value! local-variable-p
          make-overlay overlay-put)
    (only (schemacs editfns)
          point bolp pos-eol forward-line message save-excursion propertize)
    (only (schemacs window)
          get-buffer-window get-buffer-window-list with-selected-window
          *window-configuration-change-hook*)
    (only (schemacs frame) set-window-margins window-margins)
    (only (schemacs subr) add-hook remove-hook user-error car-safe)
    (only (guile) caddr)
    (only (schemacs fns) copy-sequence nth mapcar)
    (only (schemacs character) characterp)
    (only (schemacs symbol-props) put)
    (only (schemacs data) string-to-number)
    (only (schemacs timefns) float-time format-time-string))

  (export
    magit-margin-settings magit-toggle-margin magit-cycle-margin-style
    magit-toggle-margin-details magit-set-buffer-margins
    magit-set-window-margins magit-make-margin-overlay
    magit-maybe-make-margin-overlay magit-margin-set-variable
    magit-margin-default-time-format magit-log-margin--custom-type
    magit--age magit--age-spec magit--right-margin-option
    register-magit-margin-width-function!
    *magit-margin-width-functions*
    magit--right-margin-active magit--right-margin-delayed
    set!magit--right-margin-delayed
    magit--right-margin-config set!magit--right-margin-config
    *magit--right-margin-delayed* *magit--right-margin-config*)

  (begin

    ;;----------------------------------------------------------------
    ;; Options - `:35'
    ;;----------------------------------------------------------------

    (defgroup magit-margin ()
      "Information Magit displays in the margin.")

    ;;----------------------------------------------------------------
    ;; Settings - `:51'
    ;;----------------------------------------------------------------

    (define *magit--right-margin-delayed* (make-parameter #f))
    (define *magit--right-margin-config* (make-parameter #f))
    ;; ^ A ported `defvar-local' is an accessor pair in most Magit
    ;; libraries; these two are read from outside the defining library
    ;; (magit-log), so they are parameter + buffer slot, the
    ;; tree's spelling for a variable that is both dynamically bound
    ;; and buffer-local.
    (define (magit--right-margin-delayed)
      (buffer-local-value (current-buffer) 'magit--right-margin-delayed))
    (define (set!magit--right-margin-delayed v)
      (set-buffer-local-value! (current-buffer) 'magit--right-margin-delayed v))
    (define (magit--right-margin-config)
      (buffer-local-value (current-buffer) 'magit--right-margin-config))
    (define (set!magit--right-margin-config v)
      (set-buffer-local-value! (current-buffer) 'magit--right-margin-config v))
    (put 'magit--right-margin-config 'permanent-local #t)

    (define (magit--right-margin-active)
      (car-safe (magit--right-margin-config)))

    (define (magit--right-margin-option)
      (pcase (major-mode)
        ('magit-cherry-mode 'magit-cherry-margin)
        ('magit-log-mode 'magit-log-margin)
        ('magit-log-select-mode 'magit-log-select-margin)
        ('magit-reflog-mode 'magit-reflog-margin)
        ('magit-refs-mode 'magit-refs-margin)
        ('magit-stashes-mode 'magit-stashes-margin)
        ('magit-status-mode 'magit-status-margin)
        ('forge-notifications-mode 'magit-status-margin)
        ('forge-topics-mode 'magit-status-margin)
        (_ #f)))
    ;; `forge-*' modes are not ported; the arms stay as Emacs has them
    ;; so the table is complete.

    (define (%margin-custom-name symbol)
      ;; The margin options are `defcustom`s whose Emacs names are
      ;; unstarred; this tree's options carry stars (the parameter
      ;; convention), so the Emacs symbol the mode table names resolves
      ;; to its starred declaration - the same try-both rule
      ;; `mode-line-symbol-value` uses.
      (cond ((get symbol 'custom-reader) symbol)
            ((get (string->symbol
                   (string-append "*" (symbol->string symbol) "*"))
                  'custom-reader)
             (string->symbol (string-append "*" (symbol->string symbol) "*")))
            (else (error "Not a customizable variable: ~a" symbol))))

    (define (%margin-option-value symbol)
      ;; Emacs's `(symbol-value OPTION)': Custom's recorded reader.
      (let ((name (%margin-custom-name symbol)))
        ((custom--getter name) name)))

    (define *magit-margin-width-functions* (make-parameter '()))
    ;; ^ The margin options name their width calculator by *symbol*
    ;; (`magit-log-margin-width') and Emacs resolves it with
    ;; `functionp'/`funcall'. There is no function obarray here, so a
    ;; library registers the procedure under the symbol when it loads.
    ;; **Named departure**: a symbol that nothing registered is treated
    ;; as a non-function, which is what Emacs's `functionp' answers for
    ;; an unbound symbol.
    (define (register-magit-margin-width-function! symbol procedure)
      (let ((cell (assq symbol (*magit-margin-width-functions*))))
        (if (pair? cell)
            (set-cdr! cell procedure)
            (*magit-margin-width-functions*
             (cons (cons symbol procedure)
                   (*magit-margin-width-functions*))))))

    (define (%margin-width-function value)
      (cond ((procedure? value) value)
            ((symbol? value)
             (let ((cell (assq value (*magit-margin-width-functions*))))
               (and (pair? cell) (cdr cell))))
            (else #f)))

    ;; `magit-log-margin-width' and `magit-log-margin-show-shortstat'
    ;; have moved home to magit-log.scm (their Emacs file). The margin
    ;; options' `:type' still names the symbol, which the registry there
    ;; resolves.

    ;;----------------------------------------------------------------
    ;; Commands - `:74'
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-margin-settings ()
      "Change what information is displayed in the right margin."
      :info-manual "(magit) Log Margin"
      #("Margin"
        (magit-toggle-margin)
        (magit-cycle-margin-style)
        (magit-toggle-margin-details)
        (magit-refs-set-show-commit-count)))

    (transient-define-suffix magit-toggle-margin ()
      "Show or hide the right margin."
      :description "Toggle visibility"
      :key "L"
      :transient #t
      (interactive)
      (unless (magit--right-margin-option)
        (user-error "Magit margin isn't supported in this buffer"))
      (set-car! (magit--right-margin-config)
                (not (magit--right-margin-active)))
      (magit-set-buffer-margins))

    (define-custom magit-margin-default-time-format #f
      "See https://github.com/magit/magit/pull/4605.")

    (transient-define-suffix magit-cycle-margin-style ()
      "Cycle style used for the right margin."
      :description "Cycle style"
      :key "l"
      :transient #t
      (interactive)
      (unless (magit--right-margin-option)
        (user-error "Magit margin isn't supported in this buffer"))
      ;; This is only suitable for commit margins (there are not
      ;; others).
      (set-car! (cdr (magit--right-margin-config))
                (let ((style (cadr (magit--right-margin-config))))
                  (pcase style
                    ('age 'age-abbreviated)
                    ('age-abbreviated
                     (let ((default
                            (or (magit-margin-default-time-format)
                                (cadr (%margin-option-value
                                       (magit--right-margin-option))))))
                       (if (string? default)
                           default
                           "%Y-%m-%d %H:%M ")))
                    (_ 'age))))
      (magit-set-buffer-margins #f #t))

    (transient-define-suffix magit-toggle-margin-details ()
      "Show or hide details in the right margin."
      :description "Toggle details"
      :key "d"
      :transient #t
      (interactive)
      (unless (magit--right-margin-option)
        (user-error "Magit margin isn't supported in this buffer"))
      (let* ((config (magit--right-margin-config))
             (details (list-ref config 3)))
        (list-set! config 3 (not details)))
      (magit-set-buffer-margins #f #t))

    ;;----------------------------------------------------------------
    ;; Core - `:122'
    ;;----------------------------------------------------------------

    (define (magit-set-buffer-margins . rest)
      ;; Emacs: (&optional RESET-RIGHT REFRESH-RIGHT).
      (let ((reset-right (and (pair? rest) (car rest)))
            (refresh-right (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (lmargin #f)
            (rmargin #f)
            (roption (magit--right-margin-option)))
        (when (or lmargin roption)
          (when roption
            (let* ((default (%margin-option-value roption))
                   (default-width (nth 2 default)))
              (when (or reset-right (not (magit--right-margin-config)))
                (set!magit--right-margin-config
                 (copy-sequence default)))
              (let* ((config (magit--right-margin-config))
                     (enable (nth 0 config))
                     (style (nth 1 config))
                     (details (nth 3 config))
                     (details-width (nth 4 config)))
                (set! rmargin enable)
                (let ((width-function (%margin-width-function default-width)))
                  (when width-function
                    (list-set! (magit--right-margin-config) 2
                               (width-function style details details-width)))))))
          (for-each
           (lambda (window)
             (with-selected-window window
               (magit-set-window-margins window)
               (if (or lmargin rmargin)
                   (add-hook *window-configuration-change-hook*
                             magit-set-window-margins #f #t)
                   (remove-hook *window-configuration-change-hook*
                                magit-set-window-margins #t))))
           (get-buffer-window-list #f #f 0))
          (when (and rmargin
                     (or refresh-right (magit--right-margin-delayed)))
            (magit-refresh-buffer)))))

    (define (magit-set-window-margins . rest)
      (let ((window (or (and (pair? rest) (car rest))
                        (get-buffer-window))))
        (when window
          (with-selected-window window
            (set-window-margins
             #f
             (if (characterp (car (magit-section-visibility-indicator)))
                 1
                 (car (window-margins)))
             (and (magit--right-margin-active)
                  (nth 2 (magit--right-margin-config))))))))

    (define (magit-make-margin-overlay . rest)
      ;; Emacs: (&optional STRING (PREVIOUS-LINE nil SLINE)).
      (let* ((string (and (pair? rest) (car rest)))
             (previous-line (and (pair? rest) (pair? (cdr rest))
                                 (cadr rest)))
             (sline (and (pair? rest) (pair? (cdr rest))
                         (pair? (cddr rest)) (caddr rest))))
        (save-excursion
          (forward-line (if (if sline previous-line (bolp)) -1 0))
          ;; Don't put the overlay on the complete line to work around
          ;; #1880.
          (let ((o (make-overlay (+ 1 (point)) (pos-eol) #f #t)))
            (overlay-put o 'evaporate #t)
            (overlay-put o 'before-string
                         (propertize "o" 'display
                                     (list (list 'margin 'right-margin)
                                           (or string " "))))))))

    (define magit-margin-overlay-conditions
      '(unpulled unpushed recent stashes local cherries
        [remote branchbuf]
        [shelved branchbuf]
        [tags branchbuf]
        topics discussions issues pullreqs))

    (define (magit-maybe-make-margin-overlay)
      (when (magit-section-match magit-margin-overlay-conditions
                                 (magit-insert-section--current))
        (magit-make-margin-overlay)))

    ;;----------------------------------------------------------------
    ;; Custom Support - `:208'
    ;;----------------------------------------------------------------

    (define (magit-margin-set-variable mode symbol value)
      (let ((name (%margin-custom-name symbol)))
        ((custom--setter name) name value))
      (message "Updating margins in ~a buffers..." mode)
      (for-each
       (lambda (buffer)
         (with-current-buffer buffer
           (when (eq? (major-mode) mode)
             (magit-set-buffer-margins #t)
             (magit-refresh))))
       (buffer-list))
      (message "Updating margins in ~a buffers...done" mode))

    (define magit-log-margin--custom-type
      '(list (boolean :tag "Show margin initially")
             (choice :tag "Show committer"
                     (string :tag "date using time-format" "%Y-%m-%d %H:%M ")
                     (const :tag "date's age" age)
                     (const :tag "date's age (abbreviated)" age-abbreviated))
             (const :tag "Calculate width using magit-log-margin-width"
                    magit-log-margin-width)
             (boolean :tag "Show author name by default")
             (integer :tag "Show author name using width")))

    ;;----------------------------------------------------------------
    ;; Time Utilities - `:231'
    ;;----------------------------------------------------------------

    (define magit--age-spec
      ;; The C's backquote with integer characters (`?Y' is 89) and
      ;; rounded second counts, computed once at load.
      (list (list 89 "year" "years" (exact (round (* 60 60 24 365.2425))))
            (list 77 "month" "months" (exact (round (* 60 60 24 30.436875))))
            (list 119 "week" "weeks" (* 60 60 24 7))
            (list 100 "day" "days" (* 60 60 24))
            (list 104 "hour" "hours" (* 60 60))
            (list 109 "minute" "minutes" 60)
            (list 115 "second" "seconds" 1)))

    (define (magit--age date . rest)
      (let ((abbreviate (and (pair? rest) (car rest))))
        (let loop ((age (abs (- (float-time)
                                (if (string? date)
                                    (string-to-number date)
                                    date))))
                   (spec magit--age-spec))
          (let* ((entry (car spec))
                 (char (nth 0 entry))
                 (unit (nth 1 entry))
                 (units (nth 2 entry))
                 (weight (nth 3 entry))
                 (cnt (exact (round (/ age weight 1.0)))))
            (if (or (null? (cdr spec))
                    (>= (/ age weight) 1))
                (list cnt (cond (abbreviate char)
                                ((= cnt 1) unit)
                                (else units)))
                (loop age (cdr spec)))))))


    ;; `magit-git.scm' calls this through a seam (it is below this
    ;; library); the real one is installed as this library loads.
    (*magit-maybe-make-margin-overlay-function* magit-maybe-make-margin-overlay)

    
    ;; The `magit-setup-buffer-hook` entry magit-mode.scm installs calls
    ;; this library's function through the seam.
    (*magit-set-buffer-margins-function* magit-set-buffer-margins)
    ))
