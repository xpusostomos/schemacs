(define-library (schemacs textmodes string-edit)
  ;; GNU Emacs's `lisp/textmodes/string-edit.el' - editing long strings in
  ;; a dedicated buffer.
  ;;
  ;; Departures:
  ;;
  ;;   * Keywords in `string-edit' calls are quoted symbols (this tree's
  ;;     Scheme convention): `(string-edit PROMPT STRING CALLBACK
  ;;     ':abort-callback FN ':major-mode-sym MODE ':read FN)'.
  ;;   * `major-mode-sym' is a mode procedure or a command symbol resolved
  ;;     through this tree's command table, where Emacs's `funcall' reads
  ;;     the symbol's function cell.
  ;;   * `read-string-from-buffer''s abort callback uses
  ;;     `exit-recursive-edit' (the continuation mechanism here) where
  ;;     Emacs throws to `exit'; `recursive-edit' signals the string as an
  ;;     error, giving Emacs's "Aborted edit" message.
  ;;   * The header line is stored in the buffer's `header-line-format'
  ;;     slot; this tree's renderer has no header-line row to draw it.
  ;;--------------------------------------------------------------

  (import
    (scheme base)
    (only (schemacs faces) defface)
    (only (schemacs core cl-macs) cl-defun)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs core derived) define-derived-mode)
    (prefix (schemacs keymap) km:)
    (only (schemacs subr) kbd)
    (only (schemacs buffer)
          current-buffer generate-new-buffer with-current-buffer
          set-buffer-modified-p buffer-local-value set-buffer-local-value!
          *inhibit-read-only*)
    (only (schemacs editfns)
          point point-min point-max insert goto-char buffer-substring
          propertize message save-excursion)
    (only (schemacs textprop) add-text-properties)
    (only (schemacs core text-property-search) text-property-search-forward)
    (only (schemacs simple) make-separator-line)
    (only (schemacs help-fns) ensure-empty-lines)
    (only (schemacs help) substitute-command-keys)
    (only (schemacs window) pop-to-buffer quit-window)
    (only (schemacs xdisp) fit-window-to-buffer)
    (only (schemacs keyboard) recursive-edit exit-recursive-edit)
    (only (schemacs undo) text-editor-undo-enable!)
    (only (schemacs command) define-command command-record-named command-api)
    (only (schemacs eval) funcall)
    (only (schemacs textmodes text-mode) text-mode text-mode-map))

  (export string-edit read-string-from-buffer
          string-edit-minor-mode string-edit-minor-mode-map
          string-edit-minor-mode-hook string-edit-minor-mode-variable
          string-edit-mode string-edit-mode-map string-edit-mode-hook
          string-edit-done string-edit-abort)

  (begin

    (defface 'string-edit-prompt
      '((t (:inherit font-lock-comment-face)))
      "Face used on `string-edit' help text."
      ':group 'text ':version "29.1")

    ;; `defvar`s in string-edit.el that `string-edit' makes buffer-local
    ;; with `setq-local'.  These read and write the buffer's own slots.
    (define (string-edit--success-callback)
      (buffer-local-value (current-buffer) 'string-edit--success-callback #f))
    (define (set!string-edit--success-callback value)
      (set-buffer-local-value! (current-buffer) 'string-edit--success-callback
                               value))
    (define (string-edit--abort-callback)
      (buffer-local-value (current-buffer) 'string-edit--abort-callback #f))
    (define (set!string-edit--abort-callback value)
      (set-buffer-local-value! (current-buffer) 'string-edit--abort-callback
                               value))
    (define (string-edit--read)
      (buffer-local-value (current-buffer) 'string-edit--read #f))
    (define (set!string-edit--read value)
      (set-buffer-local-value! (current-buffer) 'string-edit--read value))

    (define (%string-edit-function fn)
      ;; FN as a callable procedure: a procedure is itself, a symbol is
      ;; resolved through the command table.
      ;;--------------------------------------------------------------
      (cond
       ((procedure? fn) fn)
       ((symbol? fn)
        (let ((record (command-record-named (symbol->string fn))))
          (if record
              (command-api record)
              (error "Void function: ~a" fn))))
       (else (error "Invalid function: ~a" fn))))

    (cl-defun string-edit (prompt string success-callback
                                  &key abort-callback major-mode-sym read)
      "Switch to a new buffer to edit STRING.

Call MAJOR-MODE-SYM (defaulting to `string-edit-mode') to set up the new
buffer, and insert PROMPT (defaulting to nothing) at the start of the
buffer.

When the user finishes editing (with \\<string-edit-minor-mode-map>\\[string-edit-done]), call
READ (defaulting to `identity') on the resulting string, omitting PROMPT if any.

If READ returns without an error, quit the buffer and call
SUCCESS-CALLBACK on the result.

If the user aborts (with \\<string-edit-minor-mode-map>\\[string-edit-abort]),
call ABORT-CALLBACK (if any) with no parameters.

Also see `read-string-from-buffer'."
      ;; `string-edit.el:38'.
      ;;--------------------------------------------------------------
      (with-current-buffer (generate-new-buffer "*edit string*")
        (when prompt
          (parameterize ((*inhibit-read-only* #t))
            (insert prompt)
            (ensure-empty-lines 0)
            (add-text-properties (point-min) (point)
                                 (list 'intangible #t
                                       'face 'string-edit-prompt
                                       'read-only #t))
            (insert (propertize (make-separator-line)
                                'read-only #t 'rear-nonsticky #t))
            (add-text-properties (point-min) (point)
                                 (list 'string-edit--prompt #t))))
        (let ((start (point)))
          (insert string)
          (goto-char start))

        ;; Use `fit-window-to-buffer' after the buffer is filled with text.
        (pop-to-buffer (current-buffer)
                       (list 'display-buffer-below-selected
                             (cons 'window-height
                                   (lambda (window)
                                     (fit-window-to-buffer window #f 10)))))

        (set-buffer-modified-p #f)
        (text-editor-undo-enable! (current-buffer))
        (funcall (%string-edit-function
                  (if major-mode-sym major-mode-sym string-edit-mode)))
        (string-edit-minor-mode)
        (set!string-edit--success-callback success-callback)
        (set!string-edit--abort-callback abort-callback)
        (set!string-edit--read read)
        (set-buffer-local-value!
         (current-buffer) 'header-line-format
         (substitute-command-keys
          "Type \\<string-edit-minor-mode-map>\\[string-edit-done] when you've finished editing or \\[string-edit-abort] to abort"))
        (message "%s" (substitute-command-keys
                       "Type \\<string-edit-minor-mode-map>\\[string-edit-done] when you've finished editing"))))

    (define (read-string-from-buffer prompt string)
      "Switch to a new buffer to edit STRING in a recursive edit.
The user finishes editing with \\<string-edit-mode-map>\\[string-edit-done], or aborts with \\<string-edit-mode-map>\\[string-edit-abort].

Insert PROMPT at the start of the buffer.  If nil, no prompt is
inserted.

When the user exits recursive edit, return the contents of the
buffer (without including PROMPT).

Also see `string-edit'."
      ;; `string-edit.el:82'.  `throw 'exit' becomes `exit-recursive-edit'
      ;; here; `recursive-edit' raises the string it receives from the
      ;; continuation as an error, as Emacs's `recursive_edit_1' does.
      ;;--------------------------------------------------------------
      (string-edit
       prompt
       string
       (lambda (edited)
         (set! string edited)
         (exit-recursive-edit))
       ':abort-callback (lambda () (exit-recursive-edit "Aborted edit")))
      (recursive-edit)
      string)

    (define string-edit-minor-mode-hook (make-parameter '()))
    (define string-edit-minor-mode-map
      (km:keymap '*string-edit-minor-mode-map*))

    (define-minor-mode string-edit-minor-mode
      "Minor mode for editing strings."
      :lighter " String"
      :interactive #f)

    (define string-edit-mode-hook (make-parameter '()))
    (define string-edit-mode-map
      (km:keymap '*string-edit-mode-map*))
    (define-derived-mode (string-edit-mode text-mode "Text" string-edit-mode-map
                                           string-edit-mode-hook)
      "Mode for editing strings."
      :interactive #f)

    (define-command (string-edit-done)
      "Finish editing the string and call the callback function.
This will kill the current buffer."
      (interactive '())
      (let* ((string
              (save-excursion
                (goto-char (point-min))
                ;; Skip past the help text.
                (text-property-search-forward 'string-edit--prompt)
                (buffer-substring (point) (point-max))))
             (read-fn (string-edit--read))
             (valid (funcall (if read-fn
                                 (%string-edit-function read-fn)
                                 (lambda (s) s))
                             string))
             (callback (string-edit--success-callback)))
        (quit-window 'kill)
        (funcall callback valid)))

    (define-command (string-edit-abort)
      "Abort editing the current string."
      (interactive '())
      (let ((callback (string-edit--abort-callback)))
        (quit-window 'kill)
        (when callback
          (funcall callback))))

    (km:define-key string-edit-minor-mode-map (kbd "C-c C-c") string-edit-done)
    (km:define-key string-edit-minor-mode-map (kbd "C-c C-k") string-edit-abort)

    ))
