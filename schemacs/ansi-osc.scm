(define-library (schemacs ansi-osc)
  ;; GNU Emacs's `lisp/ansi-osc.el' in file order.
  ;;
  ;; Named departures:
  ;;   * `ansi-osc--marker`, `ansi-osc-handlers`,
  ;;     `ansi-osc-window-title` and `ansi-osc-hyperlink--state` are
  ;;     Emacs `defvar-local`s: each is a starred parameter as the
  ;;     global default plus a buffer-local accessor/setter pair here.
  ;;   * `ansi-osc-for-compilation-buffer` is the starred
  ;;     `define-custom` parameter `*ansi-osc-for-compilation-buffer*`
  ;;     read by calling.
  ;;   * The default `ansi-osc-handlers` holds procedures, not symbols:
  ;;     there is no function obarray to `funcall` a symbol through.
  ;;     Its list is installed after the handler functions are defined.
  ;;   * `url-generic-parse-url`/`url-type`/`url-filename` come from
  ;;     the partial `(schemacs url url-parse)` and `url-unhex-string`
  ;;     from `(schemacs url url-util)`.
  ;;   * `compilation-filter-start` is read through ansi-color's seam
  ;;     `*compilation-filter-start-function*`.

  (import (scheme base)
          (scheme char)
          (only (schemacs custom) define-custom defgroup)
          (only (guile) while)
          (only (schemacs subr) ignore-errors)
          (only (schemacs fns) concat)
          (only (schemacs buffer)
                current-buffer buffer-local-value set-buffer-local-value!
                *inhibit-read-only*)
          (only (schemacs editfns)
                point point-marker save-excursion goto-char
                char-before delete-region buffer-substring
                buffer-substring-no-properties format)
          (only (schemacs cmds) backward-char)
          (only (schemacs marker) copy-marker)
          (only (schemacs search)
                re-search-forward match-beginning match-end match-string
                match-string-no-properties string-match looking-at)
          (only (schemacs textprop) put-text-property get-text-property)
          (only (schemacs minibuffer) assoc-string)
          (only (schemacs keymap) keymap-set make-sparse-keymap
                keymap-read-only-bind)
          (only (schemacs button) define-button-type make-text-button)
          (only (schemacs net browse-url) browse-url-button-open)
          (only (schemacs files) cd-absolute)
          (only (schemacs xdisp) file-remote-p)
          (only (schemacs url url-parse)
                url-generic-parse-url url-type url-filename)
          (only (schemacs url url-util) url-unhex-string)
          (only (schemacs ansi-color) *compilation-filter-start-function*))

  (export ansi-osc-filter-region
          ansi-osc--marker set!ansi-osc--marker
          ansi-osc-handlers set!ansi-osc-handlers
          ansi-osc-apply-on-region
          ansi-osc-window-title set!ansi-osc-window-title
          ansi-osc-window-title-handler
          ansi-osc-directory-tracker
          ansi-osc-hyperlink-map
          ansi-osc-hyperlink--state set!ansi-osc-hyperlink--state
          ansi-osc-hyperlink-handler
          *ansi-osc-for-compilation-buffer*
          ansi-osc-compilation-filter)

  (begin

    (define *ansi-osc--marker* (make-parameter #f))
    (define (ansi-osc--marker)
      (buffer-local-value (current-buffer) 'ansi-osc--marker
                          (*ansi-osc--marker*)))
    (define (set!ansi-osc--marker marker)
      (set-buffer-local-value! (current-buffer) 'ansi-osc--marker marker))

    (define *ansi-osc-handlers* (make-parameter '()))
    (define (ansi-osc-handlers)
      (buffer-local-value (current-buffer) 'ansi-osc-handlers
                          (*ansi-osc-handlers*)))
    (define (set!ansi-osc-handlers v)
      (set-buffer-local-value! (current-buffer) 'ansi-osc-handlers v))

    (define (%esc-char) (integer->char 27))

    (define ansi-osc--osc-end-re
      ;; "\a\\|\e\\\\" in Emacs's source, as actual control characters.
      (string-append "\x07\\|" "\x1b" "\\\\"))

    (define ansi-osc--complete-re
      ;; "\\=[\x08-\x0D]*[\x20-\x7E]*\\(\a\\|\e\\\\\\)"
      (string-append "\\=[\x08-\x0D]*[\x20-\x7E]*\\(\x07\\|\x1b\\\\\\)"))

    (define (ansi-osc-filter-region beg end)
      "Filter out all OSC control sequences from region between BEGIN and END.
When an unfinished escape sequence is found, the start position is saved
to `ansi-osc--marker'.  Later call will override BEGIN with the position
pointed by `ansi-osc--marker'."
      (let ((end-marker (copy-marker end)))
        (save-excursion
          (goto-char (or (ansi-osc--marker) beg))
          (when (and (char-before) (char=? (char-before) (integer->char 27)))
            (backward-char))
          (while (re-search-forward (string-append "\x1b]") end-marker #t)
            (let ((pos0 (match-beginning 0)))
              (if (re-search-forward ansi-osc--complete-re end-marker #t)
                  (delete-region pos0 (point))
                  (set!ansi-osc--marker (copy-marker pos0))))))))

    (define (ansi-osc-apply-on-region beg end)
      "Interpret OSC escape sequences in region between BEGIN and END."
      (let ((end-marker (copy-marker end)))
        (save-excursion
          (goto-char (or (ansi-osc--marker) beg))
          (when (and (char-before) (char=? (char-before) (integer->char 27)))
            (backward-char))
          (while (re-search-forward (string-append "\x1b]") end-marker #t)
            (let ((pos0 (match-beginning 0))
                  (code (and (re-search-forward "\\=\\([0-9A-Za-z]*\\);" end-marker #t)
                             (match-string 1)))
                  (pos1 (point)))
              (if (re-search-forward ansi-osc--osc-end-re end-marker #t)
                  (let ((text (buffer-substring-no-properties
                               pos1 (match-beginning 0))))
                    (set!ansi-osc--marker #f)
                    (delete-region pos0 (point))
                    (let ((cell (assoc-string code (ansi-osc-handlers))))
                      (when cell
                        (let ((fun (cdr cell)))
                          (if (procedure? fun)
                              (fun code text)
                              (error "Void function: ~a" fun))))))
                  (begin
                    (put-text-property pos0 end-marker 'invisible #t)
                    (set!ansi-osc--marker (copy-marker pos0)))))))))

    (define *ansi-osc-window-title* (make-parameter #f))
    (define (ansi-osc-window-title)
      (buffer-local-value (current-buffer) 'ansi-osc-window-title
                          (*ansi-osc-window-title*)))
    (define (set!ansi-osc-window-title v)
      (set-buffer-local-value! (current-buffer) 'ansi-osc-window-title v))

    (define (ansi-osc-window-title-handler _ text)
      "Set value of `ansi-osc-window-title' from an OSC 2 escape sequence."
      (set!ansi-osc-window-title text))

    (define (ansi-osc-directory-tracker _ text)
      "Update `default-directory' from OSC 7 escape sequences."
      (let ((url (url-generic-parse-url text)))
        (when (and url (url-type url) (string=? (url-type url) "file"))
          (ignore-errors
            (cd-absolute
             (concat (file-remote-p (buffer-local-value (current-buffer)
                                                        'default-directory #f))
                     (url-unhex-string (url-filename url))))))))

    (define ansi-osc-hyperlink-map (make-sparse-keymap))
    (keymap-set ansi-osc-hyperlink-map "RET"
                (keymap-read-only-bind browse-url-button-open))
    (keymap-set ansi-osc-hyperlink-map "C-c RET" browse-url-button-open)
    (keymap-set ansi-osc-hyperlink-map "<mouse-2>" browse-url-button-open)
    (keymap-set ansi-osc-hyperlink-map "<follow-link>" 'mouse-face)

    (define-button-type 'ansi-osc-hyperlink
      'keymap ansi-osc-hyperlink-map
      'help-echo (lambda (_win buffer pos)
                   (let ((url (get-text-property pos 'browse-url-data buffer)))
                     (when url
                       (format "mouse-2, C-c RET: Open %s" url)))))

    (define *ansi-osc-hyperlink--state* (make-parameter #f))
    (define (ansi-osc-hyperlink--state)
      (buffer-local-value (current-buffer) 'ansi-osc-hyperlink--state
                          (*ansi-osc-hyperlink--state*)))
    (define (set!ansi-osc-hyperlink--state v)
      (set-buffer-local-value! (current-buffer) 'ansi-osc-hyperlink--state v))

    (define (ansi-osc-hyperlink-handler _ text)
      "Create a hyperlink from an OSC 8 escape sequence.
This function is intended to be included as an element of the
list that is the value of `ansi-osc-handlers'."
      (let ((state (ansi-osc-hyperlink--state)))
        (when state
          (let ((start (car state))
                (url (cdr state)))
            (make-text-button start (point)
                              'type 'ansi-osc-hyperlink
                              'browse-url-data url))))
      (set!ansi-osc-hyperlink--state
       (let ((m (string-match ";\\(.+\\)" text)))
         (and m
              (cons (point-marker) (match-string-no-properties 1 text))))))

    (defgroup ansi-osc ()
      "Interpretation of OSC escape sequences.
Handlers for OSC 2, 7 and 8 (for window title, current directory
and hyperlinks respectively) are provided."
      :version "29.1"
      :group 'processes)

    (define-custom *ansi-osc-for-compilation-buffer* 'filter
      "What to do with OSC escape sequences in compilation output.

If nil, do nothing.

If the symbol `filter', then filter out all OSC control sequences.

If any other non-nil value, then collect OSC control sequences
and call the appropriate handlers as described in `ansi-osc-handlers'."
      :type '(choice (const :tag "Do nothing" nil)
                     (const :tag "Filter out OSC" filter)
                     (other :tag "Translate OSC" t))
      :group 'ansi-osc
      :version "29.1")

    (define (ansi-osc-compilation-filter)
      "Maybe collect OSC control sequences."
      (parameterize ((*inhibit-read-only* #t))
        (let ((start ((*compilation-filter-start-function*)))
              (v (*ansi-osc-for-compilation-buffer*)))
          (cond ((or (not v) (null? v)) #f)
                ((eq? v 'filter)
                 (ansi-osc-filter-region start (point)))
                (else
                 (ansi-osc-apply-on-region start (point)))))))

    ;; The default handler alist, now that the handlers exist.
    (*ansi-osc-handlers*
     (list (cons "0" ansi-osc-window-title-handler)
           (cons "2" ansi-osc-window-title-handler)
           (cons "7" ansi-osc-directory-tracker)
           (cons "8" ansi-osc-hyperlink-handler)))

    ))
