(define-library (schemacs eshell em-prompt)
  ;; GNU Emacs's `lisp/eshell/em-prompt.el' in file order.
  ;;
  ;; Named departures:
  ;;   * Options are starred `define-custom' parameters; hooks keep
  ;;     Emacs's unstarred names.  `*eshell-prompt-function*' holds the
  ;;     procedure (not a symbol).
  ;;   * `eshell--append-text-property' tests Emacs's `listp' as
  ;;     `#f`/empty-list/pair.
  ;;   * `eshell-emit-prompt` clears `ansi-color-context-region` through
  ;;     its buffer-local setter when the accessor is present (Emacs
  ;;     uses `boundp` and `setq`).
  ;;   * `eshell-forward-paragraph` binds `paragraph-start` with
  ;;     `call-with-buffer-local` and `inhibit-field-text-motion` with
  ;;     `parameterize`, as both are parameters/accessor pairs here.
  ;;   * `eshell-forward-matching-input` uses `catch`/`throw` with an
  ;;     explicit `#f` result from the thunk; `when` in value position is
  ;;     an explicit `if`.
  ;;   * The obsolete `eshell-prompt-regexp` is a starred parameter.

  (import
    (scheme base)
    (only (guile) catch throw while)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core byte-run) make-obsolete-variable)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs data) natnump)
    (only (schemacs fns) %length concat)
    (only (schemacs subr) run-hooks add-hook regexp-unmatchable)
    (only (schemacs faces) defface)
    (only (schemacs marker) set-marker)
    (only (schemacs editfns)
          point point-min point-max goto-char save-excursion
          line-end-position field-string field-end field-beginning message format
          *inhibit-field-text-motion*)
    (only (schemacs search) looking-at match-end string-match)
    (only (schemacs textprop)
          get-text-property put-text-property add-text-properties
          next-single-property-change)
    (only (schemacs core text-property-search)
          text-property-search-forward text-property-search-backward
          prop-match-beginning prop-match-end)
    (only (schemacs buffer) current-buffer call-with-buffer-local)
    (only (schemacs fileio) file-user-uid)
    (only (schemacs files) abbreviate-file-name)
    (only (schemacs dispnew) ding)
    (only (schemacs ansi-color)
          ansi-color-context-region set!ansi-color-context-region)
    (only (schemacs keymap) defvar-keymap)
    (only (schemacs command) define-command)
    (only (schemacs simple) move-beginning-of-line)
    (only (schemacs textmodes paragraphs)
          forward-paragraph backward-paragraph)
    (only (schemacs eshell esh-util) eshell-regexp-arg)
    (only (schemacs eshell esh-cmd)
          eshell-exit-success-p eshell-last-command-status
          eshell-post-command-hook)
    (only (schemacs eshell esh-mode)
          eshell-last-output-end eshell-interactive-filter
          *eshell-non-interactive-p*)
    (only (schemacs eshell em-dirs) eshell/pwd))

  (export
   eshell-prompt-load-hook *eshell-prompt-function* *eshell-prompt-regexp*
   *eshell-highlight-prompt* eshell-prompt
   eshell-before-prompt-hook eshell-after-prompt-hook
   eshell-prompt-mode-map eshell-prompt-repeat-map eshell-prompt-mode
   eshell-prompt-initialize eshell--append-text-property
   eshell-emit-prompt eshell-forward-matching-input
   eshell-backward-matching-input eshell-forward-paragraph
   eshell-backward-paragraph eshell-next-prompt eshell-previous-prompt
   eshell-skip-prompt eshell-bol-ignoring-prompt)

  (begin

    (define (%nil? x)
      (or (not x) (null? x)))

    (define (%non-nil? x)
      (and x (not (null? x)) #t))

    (defgroup eshell-prompt ()
      "This module provides command prompts, and navigation between them,
as is common with most shells."
      :tag "Command prompts"
      :group 'eshell-module)

    (define-custom eshell-prompt-load-hook '()
      "A list of functions to call when loading `eshell-prompt'."
      :version "24.1"
      :type 'hook
      :group 'eshell-prompt)

    (define-custom *eshell-prompt-function*
      (lambda ()
        (concat (abbreviate-file-name (eshell/pwd))
                (if (not (eshell-exit-success-p))
                    (format " [%d]" (eshell-last-command-status))
                    "")
                (if (= (file-user-uid) 0) " # " " $ ")))
      "A function that returns the Eshell prompt string."
      :type 'function
      :group 'eshell-prompt)

    (define-custom *eshell-prompt-regexp* "^[^#$\n]* [#$] "
      "A regexp which fully matches your Eshell prompt."
      :type 'regexp
      :group 'eshell-prompt)

    (make-obsolete-variable '*eshell-prompt-regexp* #f "30.1")

    (define-custom *eshell-highlight-prompt* #t
      "If non-nil, Eshell should highlight the prompt."
      :type 'boolean
      :group 'eshell-prompt)

    (defface 'eshell-prompt
      '((#t :weight bold)
        (((class color) (background light)) :foreground "Red")
        (((class color) (background dark)) :foreground "Pink"))
      "The face used to highlight prompt strings.
For highlighting other kinds of strings -- similar to shell mode's
behavior -- simply use an output filer which changes text properties."
      ':group 'eshell-prompt)

    (define-custom eshell-before-prompt-hook '()
      "A list of functions to call before outputting the prompt."
      :type 'hook
      :options '(eshell-begin-on-new-line)
      :group 'eshell-prompt)

    (define-custom eshell-after-prompt-hook '()
      "A list of functions to call after outputting the prompt.
Note that if `eshell-scroll-show-maximum-output' is non-nil, then
setting `eshell-show-maximum-output' here won't do much.  It depends
on whether the user wants the resizing to happen while output is
arriving, or after."
      :type 'hook
      :options '(eshell-show-maximum-output)
      :group 'eshell-prompt)

    (defvar-keymap eshell-prompt-mode-map
      "C-c C-n"                      'eshell-next-prompt
      "C-c C-p"                      'eshell-previous-prompt
      "<remap> <forward-paragraph>"  'eshell-forward-paragraph
      "<remap> <backward-paragraph>" 'eshell-backward-paragraph)

    (defvar-keymap eshell-prompt-repeat-map
      :doc "Keymap to repeat eshell-prompt key sequences.  Used in `repeat-mode'."
      :repeat #t
      "C-n" 'eshell-next-prompt
      "C-p" 'eshell-previous-prompt)

    ;;----------------------------------------------------------------
    ;; Functions
    ;;----------------------------------------------------------------

    (define-minor-mode eshell-prompt-mode
      "Minor mode for eshell-prompt module.

\\{eshell-prompt-mode-map}"
      :keymap eshell-prompt-mode-map)

    (define (eshell-prompt-initialize)  ;Called from `eshell-mode' via intern-soft!
      "Initialize the prompting code."
      (unless (*eshell-non-interactive-p*)
        (add-hook eshell-post-command-hook eshell-emit-prompt #f #t)
        (eshell-prompt-mode)))

    (define (eshell--append-text-property start end prop value . rest)
      "Append to a text property from START to END.
PROP is the text property to append to, and VALUE is the list of
property values to append.  OBJECT is the object to propertize, as with
`put-text-property' (which see).

If PROP's value is not a list at any position between START and END,
this function leaves its value at those positions unchanged."
      (let ((object (if (pair? rest) (car rest) #f)))
        (let loop ((start start))
          (if (< start end)
              (let* ((next (next-single-property-change
                            start prop object end))
                     (old-value (get-text-property start prop object)))
                (if (or (%nil? old-value) (pair? old-value))
                    (put-text-property start next prop
                                       (append (if (pair? old-value)
                                                   old-value
                                                   '())
                                               value)
                                       object))
                (loop next))
              #f))))

    (define (eshell-emit-prompt)
      "Emit a prompt if eshell is being used interactively."
      (when (procedure? ansi-color-context-region)
        (set!ansi-color-context-region #f))
      (run-hooks eshell-before-prompt-hook)
      (if (not (*eshell-prompt-function*))
          (set-marker (eshell-last-output-end) (point))
          (let* ((prompt ((*eshell-prompt-function*)))
                 (len (%length prompt))
                 (sticky-props '(field)))
            (put-text-property 0 len 'field 'prompt prompt)
            (when (*eshell-highlight-prompt*)
              (add-text-properties
               0 len
               (list 'read-only #t 'font-lock-face 'eshell-prompt)
               prompt)
              (set! sticky-props
                    (append '(read-only font-lock-face) sticky-props)))
            (eshell--append-text-property 0 len 'front-sticky sticky-props prompt)
            (eshell--append-text-property 0 len 'rear-nonsticky sticky-props prompt)
            (eshell-interactive-filter #f prompt)))
      (run-hooks eshell-after-prompt-hook))

    (define-command (eshell-forward-matching-input regexp arg)
      "Search forward through buffer for command input that matches REGEXP.
With prefix argument N, search for Nth next match.  If N is
negative, find the Nth previous match."
      (interactive (eshell-regexp-arg "Forward input matching (regexp): "))
      (let ((direction (if (> arg 0) 1 -1))
            (count (abs arg)))
        (unless (catch 'found
                  (lambda ()
                    (while (> count 0)
                      (eshell-next-prompt direction)
                      (when (and (string-match regexp (field-string))
                                 (begin
                                   (set! count (- count 1))
                                   (= count 0)))
                        (throw 'found #t)))
                    #f)
                  (lambda (key val) val))
          (message "Not found")
          (ding))))

    (define-command (eshell-backward-matching-input regexp arg)
      "Search backward through buffer for command input that matches REGEXP.
With prefix argument N, search for Nth previous match.  If N is
negative, find the Nth next match."
      (interactive (eshell-regexp-arg "Backward input matching (regexp): "))
      (eshell-forward-matching-input regexp (- arg)))

    (define-command (eshell-forward-paragraph . rest)
      "Move to the beginning of the Nth next prompt in the buffer.
Like `forward-paragraph', but also stops at the beginning of each prompt."
      (interactive "p")
      (let ((n (if (and (pair? rest) (car rest)) (car rest) 1)))
        ;; We'll handle the "paragraph" starts ourselves.
        (parameterize ((*inhibit-field-text-motion* #t))
          (call-with-buffer-local
           'paragraph-start regexp-unmatchable
           (lambda ()
             (cond
              ((> n 0)
               (while (and (> n 0) (< (point) (point-max)))
                 (let ((next-paragraph
                        (save-excursion (forward-paragraph) (point)))
                       (next-prompt
                        (save-excursion
                          (let ((match (text-property-search-forward
                                        'field 'prompt #t #t)))
                            (if match
                                (prop-match-beginning match)
                                (point-max))))))
                   (goto-char (min next-paragraph next-prompt)))
                 (set! n (- n 1))))
              ((< n 0)
               (while (and (< n 0) (> (point) (point-min)))
                 (let ((prev-paragraph
                        (save-excursion (backward-paragraph) (point)))
                       (prev-prompt
                        (save-excursion
                          (if (text-property-search-backward
                               'field 'prompt #t)
                              (point)
                              (point-min)))))
                   (goto-char (max prev-paragraph prev-prompt)))
                 (set! n (+ n 1))))))))))

    (define-command (eshell-backward-paragraph . rest)
      "Move to the beginning of the Nth previous prompt in the buffer.
Like `backward-paragraph', but navigates using fields."
      (interactive "p")
      (eshell-forward-paragraph (- (if (and (pair? rest) (car rest))
                                       (car rest)
                                       1))))

    (define-command (eshell-next-prompt . rest)
      "Move to end of Nth next prompt in the buffer."
      (interactive "p")
      (let ((n (if (and (pair? rest) (car rest)) (car rest) 1)))
        ;; First, move point to our starting position: the end of the
        ;; current prompt (aka the beginning of the input), if any.
        (let ((field (get-text-property (point) 'field)))
          (cond
           ((eq? field 'command-output) #f)
           ((eq? field 'prompt) (goto-char (field-end)))
           (else
            (let ((match (text-property-search-backward
                          'field 'prompt #t)))
              (when match
                (goto-char (prop-match-end match)))))))
        ;; Now, move forward/backward to our destination prompt.
        (if (natnump n)
            (while (and (> n 0)
                        (text-property-search-forward 'field 'prompt #t))
              (set! n (- n 1)))
            (let ((match #f)
                  (this-match #f))
              ;; Go to the beginning of the current prompt.
              (goto-char (field-beginning (point) #t))
              (while (and (< n 0)
                          (begin
                            (set! this-match
                                  (text-property-search-backward
                                   'field 'prompt #t))
                            this-match))
                (set! match this-match)
                (set! n (+ n 1)))
              (when match
                (goto-char (prop-match-end match)))))))

    (define-command (eshell-previous-prompt . rest)
      "Move to end of Nth previous prompt in the buffer."
      (interactive "p")
      (eshell-next-prompt (- (if (and (pair? rest) (car rest))
                                 (car rest)
                                 1))))

    (define (eshell-skip-prompt)
      "Skip past the text matching regexp `eshell-prompt-regexp'.
If this takes us past the end of the current line, don't skip at all."
      (let ((eol (line-end-position)))
        (if (and (looking-at (*eshell-prompt-regexp*))
                 (<= (match-end 0) eol))
            (goto-char (match-end 0))
            #f)))

    (define-command (eshell-bol-ignoring-prompt arg)
      "Move point to the beginning of the current line, past the prompt (if any).
With argument ARG not nil or 1, move forward ARG - 1 lines
first (see `move-beginning-of-line' for more information)."
      (interactive "^p")
      (parameterize ((*inhibit-field-text-motion* #t))
        (move-beginning-of-line arg)))))
