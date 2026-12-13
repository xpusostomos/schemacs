(define-library (schemacs core shorthands)
  ;; GNU Emacs's `lisp/emacs-lisp/shorthands.el': the `read-symbol-shorthands'
  ;; name translation, and the font-lock matcher that shows a shorthand.
  ;;
  ;; **`read-symbol-shorthands` itself is `lread.c`'s DEFVAR, and it is
  ;; here.** The reader is Scheme's (see `lread.scm`), and Guile's
  ;; reader knows nothing of shorthands, so the variable is only ever
  ;; read by this library's translators - `thingatpt.el`'s
  ;; `symbol-at-point` is the one ported caller that asks. A local
  ;; binding is a buffer slot that `hack-local-variables` writes (the
  ;; tree's `setq-local`), and the parameter underneath is the global
  ;; value Emacs's `defvar` would hold.
  ;;
  ;; What is not carried:
  ;;
  ;;   * `hack-read-symbol-shorthands` and its
  ;;     `hack-read-symbol-shorthands-function` - the function is called
  ;;     by `lread.c` while loading a file, and there is no `lread.c`
  ;;     loader here; `files.scm`'s `hack-local-variables` already
  ;;     records the variable into the buffer slot.
  ;;   * `shorthands-unintern` - it needs `unintern` and an obarray,
  ;;     neither of which this tree has; it signals, naming the gap.
  ;;   * the keyword registration at the end of the file is carried,
  ;;     now that `font-lock-keywords-alist` is ported.
  ;;------------------------------------------------------------

  (import
    (scheme base)
    (only (schemacs buffer)
          buffer-local-value set-buffer-local-value! current-buffer)
    (only (schemacs subr) string-prefix-p intern intern-soft)
    (only (schemacs fns) %assoc symbol-name string-equal nreverse)
    (only (schemacs faces) defface)
    (only (schemacs search) re-search-forward match-beginning match-end
          match-string)
    (only (schemacs textprop) get-text-property add-face-text-property)
    ;; `(rx lisp-mode-symbol)' is this constant in `lisp-mode.scm`
    ;; (`lisp-mode.el:114'-`:119'); the `rx` macro's user-defined
    ;; patterns are not in this tree.
    (only (schemacs core lisp-mode) lisp-mode-symbol-regexp)
    (only (schemacs font-lock) font-lock-add-keywords))

  (export *read-symbol-shorthands* read-symbol-shorthands
          set!read-symbol-shorthands
          shorthands-of-symbol shorthands-to-longhand
          shorthands-intern shorthands-intern-soft shorthands-unintern
          elisp-shorthand-font-lock-face shorthands-font-lock-shorthands)

  (begin

    (define *read-symbol-shorthands* (make-parameter '()))
    ;; ^ GNU Emacs's `read-symbol-shorthands` (`lread.c:5891'): "List
    ;; of known shorthands for Emacs Lisp symbols." Each element is
    ;; `(SHORTHAND . LONGHAND)`. The C's value is the global; the
    ;; accessor pair below adds the buffer-local binding that
    ;; `hack-local-variables` gives it.

    (define (read-symbol-shorthands)
      ;; The value in the current buffer: its slot when
      ;; `hack-local-variables` set one, else the global parameter.
      ;;--------------------------------------------------------------
      (let ((buffer (current-buffer)))
        (if buffer
            (buffer-local-value buffer 'read-symbol-shorthands
                                (*read-symbol-shorthands*))
            (*read-symbol-shorthands*))))

    (define (set!read-symbol-shorthands value)
      ;; The tree's `setq-local` for this variable; the global is
      ;; `(*read-symbol-shorthands* VALUE)`.
      ;;--------------------------------------------------------------
      (set-buffer-local-value! (current-buffer) 'read-symbol-shorthands value))

    (define (%shorthands-symbol-name s)
      ;; Emacs's `(if (symbolp s) (symbol-name s) s)': `symbolp` is
      ;; true of nil in Elisp, whose name is "nil", and this tree's nil
      ;; is `#f` *and* `'()`. `symbol-name` is `fns.scm`'s.
      ;;--------------------------------------------------------------
      (cond ((symbol? s) (symbol-name s))
            ((or (not s) (null? s)) "nil")
            ((string? s) s)
            (else s)))

    (define (shorthands-of-symbol s)
      "Return a list of shorthand alternative spellings of S.
S can be either a string or a symbol.  The returned shorthands are strings,
in the order they are found in `read-symbol-shorthands'."
      (let ((retval '())
            (full-name (%shorthands-symbol-name s)))
        (for-each
         (lambda (mapping)
           (let ((shorthand (car mapping))
                 (longhand (cdr mapping)))
             (when (string-prefix-p longhand full-name)
               (set! retval
                     (cons (string-append shorthand
                                          (substring full-name
                                                     (string-length longhand)))
                           retval)))))
         (read-symbol-shorthands))
        (nreverse retval)))

    (define (shorthands-to-longhand string)
      "Return the longhand form of STRING according to `read-symbol-shorthands'.
Returns a string.  If no shorthand applies, returns STRING."
      ;; The C's `while` over the alist, then the first mapping whose
      ;; short form prefixes STRING.
      ;;--------------------------------------------------------------
      (let loop ((mappings (read-symbol-shorthands)))
        (cond ((or (not mappings) (null? mappings)) string)
              ((string-prefix-p (car (car mappings)) string)
               (string-append (cdr (car mappings))
                              (substring string
                                         (string-length (car (car mappings))))))
              (else (loop (cdr mappings))))))

    (define (shorthands-intern string . ob-arg)
      "`intern' STRING into the obarray OB, obeying `read-symbol-shorthands'."
      ;; OB is not carried (`intern`'s second argument has one namespace
      ;; here, as `subr.scm` says); the name translation is the point.
      ;;--------------------------------------------------------------
      (intern (shorthands-to-longhand string)))

    (define (shorthands-intern-soft string . ob-arg)
      "Return the interned symbol of name STRING in the obarray OB, if any.
If not found, return nil.
Contrary to `intern-soft', this obeys `read-symbol-shorthands'."
      (intern-soft (shorthands-to-longhand string)))

    (define (shorthands-unintern string ob)
      "`unintern's the symbol of shorthand name STRING in obarray OB.
Obeys `read-symbol-shorthands'."
      ;; Emacs's first step is `(unless (obarrayp ob) (signal
      ;; 'wrong-type-argument ...))`; there is no obarray nor
      ;; `unintern` here, so the whole function names what it waits for
      ;; - the tree's way of not pretending (`string-glyph-split`'s
      ;; `string-limit` arm does the same). No caller yet.
      ;;--------------------------------------------------------------
      (error "shorthands-unintern: `unintern` and obarrays are not ported")
      #f)

    (defface 'elisp-shorthand-font-lock-face
      '((#t :inherit font-lock-keyword-face :foreground "cyan"))
      "Face for highlighting shorthands in Emacs Lisp."
      ;; The keywords are *quoted* here: `defface' is a function in this
      ;; tree (a spec is data), so an unquoted `:version' would be read
      ;; as a variable reference.
      ':version "28.1"
      ':group 'font-lock-faces)

    (define (shorthands-font-lock-shorthands limit)
      "Font lock until LIMIT considering `read-symbol-shorthands'."
      ;; Emacs's `while` is a named loop; its answer (nil) is unused.
      ;; The `(concat "\\_<\\(" (rx lisp-mode-symbol) "\\)\\_>")` is
      ;; built from the tree's regexp constant.
      ;;--------------------------------------------------------------
      (let loop ((continue (and (read-symbol-shorthands) #t)))
        (if (and continue
                 (re-search-forward
                  (string-append "\\_<\\(" lisp-mode-symbol-regexp "\\)\\_>")
                  limit #t))
            (let* ((existing (get-text-property (match-beginning 1) 'face))
                   (print-name (match-string 1))
                   (probe (and (not (memq existing '(font-lock-comment-face
                                                     font-lock-string-face)))
                               (shorthands-intern-soft print-name)))
                   (name (and probe (symbol-name probe)))
                   (prefix (and name
                                (not (string-equal print-name name))
                                (car (%assoc print-name
                                             (read-symbol-shorthands)
                                             string-prefix-p)))))
              (when prefix
                (add-face-text-property
                 (match-beginning 1)
                 (+ (match-beginning 1) (string-length prefix))
                 'elisp-shorthand-font-lock-face))
              (loop #t))
            #f)))

    ;; `(font-lock-add-keywords 'emacs-lisp-mode
    ;; '((shorthands-font-lock-shorthands)) t)' (`shorthands.el:227'):
    ;; the matcher is registered for the mode, appended after its own
    ;; keywords.
    (font-lock-add-keywords 'emacs-lisp-mode
                            (list (list shorthands-font-lock-shorthands))
                            #t)
    ))
