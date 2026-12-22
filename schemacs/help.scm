(define-library (schemacs help)
  ;; This library mirrors GNU Emacs's `lisp/help.el' - the help system.
  ;; What is here is the string-substitution half, which the
  ;; disabled-command prompt and every `:help' string stand on:
  ;; `substitute-command-keys', `substitute-quotes', `key-valid-p' (with
  ;; a placement note - it is `keymap.el`'s) and the fontified key
  ;; description.
  ;;
  ;; **Not carried, and what each waits for**:
  ;;
  ;;   * `\{MAPVAR}' and `\<MAPVAR>' - the keymap summary and the
  ;;     "use this map" form. The summary is `help--describe-map-tree',
  ;;     the describe-bindings machinery (it is also what `C-h b' would
  ;;     need), which this tree has not. The forms are left standing in
  ;;     the text, as an unrecognised `\`...`` form is: the walk moves
  ;;     past them and the next character is processed normally.
  ;;   * `help-link-key-to-documentation' / `help-mode--add-function-link'
  ;;     - both are gated on `help-buffer-under-preparation`, which
  ;;     nothing here sets, so the fallback (the plain fontified key) is
  ;;     what Emacs takes too.
  ;;   * The *Help* buffer itself, `describe-*', `help-fns'.
  ;;
  ;; The walk runs over a temporary buffer as Emacs's does, because
  ;; every branch edits in place - a `\=` deletes two characters, a
  ;; failed `\`KEY'' substitution leaves the backtick for the quote
  ;; rule on the next pass - and a string accumulator would have to
  ;; re-implement that bookkeeping.

  (import
    (scheme base)
    (scheme char)
    ;; `key-valid-p` and the walk are string matchers.
    (only (schemacs search)
          string-match string-match-p match-end match-beginning save-match-data)
    ;; `split-string`, `kbd`-free - the strokes come as text.
    ;; `sort` for `describe-map`'s sorted sparse entries; `format` is
    ;; Guile's (`~a`, destination first); `procedure-name` is how a
    ;; definition that is not a command is still named.
    (only (guile) sort procedure-name hashv-ref caddr string-join)
    (only (schemacs subr) split-string keymap-canonicalize
          *minor-mode-map-alist*
          run-hooks *temp-buffer-setup-hook* *temp-buffer-show-hook*
          *temp-buffer-show-function* *substitute-command-keys-function*)
    ;; the temporary buffer the walk edits in place
    ;; `with-current-buffer` is `save-current-buffer` with a
    ;; `set-buffer`, and the rest is what a help buffer is made of.
    (only (schemacs buffer)
          allocate-buffer *current-buffer* current-buffer buffer-name
          get-buffer-create erase-buffer delete-all-overlays
          with-current-buffer buffer-local-value set-buffer-local-value!
          buffer-local-keymap
          buffer-pt *inhibit-read-only* set!buffer-read-only
          set-buffer-modified-p kill-all-local-variables
          set!buffer-file-name
          set!buffer-default-directory default-directory)
    (only (schemacs editfns)
          buffer-string buffer-substring-no-properties insert goto-char point
          buffer-size
          point-min point-max char-after propertize save-excursion
          text-quoting-style)
    ;; the movement and deletion the walk spells the Elisp way
    (only (schemacs cmds) forward-char self-insert-command)
    ;; An unbound help option rings the bell (`help-macro.el:236`).
    (only (schemacs dispnew) ding)
    (only (schemacs editfns) delete-region get-local-map eolp
          insert-char)
    ;; `search-forward` is the tree's, from `search.c`.
    (only (schemacs search) search-forward)
    ;; `where-is-internal` is `keymap.c`'s, and `key-description` with it.
    (only (schemacs keyboard)
          where-is-internal command-remapping key-binding read-key-sequence
          read-key-sequence-vector lookup-keymaps undefined
          *unread-command-events* *this-command-keys* this-command-keys
          help-char help-event-list
          *overriding-terminal-local-map* *overriding-local-map*
          ;; "Substitute key descriptions and quotes in HELP" - the C
          ;; calls `substitute-command-keys` and this is the seam it
          ;; arrives through, installed at the bottom of this file.
          *help-echo-substitute-function*)
    (only (schemacs keymap)
          key-description keymapp lookup-key keymap-order keymap-bindings
          keymap-index get-keyelt make-sparse-keymap define-key
          set-keymap-parent keymap-by-name *default-keymap*)
    ;; a command's name for `help-fns-function-name`, and the
    ;; "was this called from a key?" test `describe-bindings` records.
    (only (schemacs command)
          define-command command-type? command-name command-record-of
          called-interactively? current-prefix-arg call-interactively)
    (only (schemacs custom) define-custom)
    ;; `with-output-to-temp-buffer` binds the sink `princ` writes into.
    (only (schemacs print) *standard-output*)
    (only (schemacs core syntax-macros) prog1)
    ;; `prepare_to_modify_buffer`'s gate, which the temp buffer sets.
    (only (schemacs insdel) *inhibit-modification-hooks*)
    (only (schemacs core derived) derived-mode-p)
    (only (schemacs fns) string-version-lessp nthcdr %substring)
    ;; the window a description is laid out in, and the separator line
    (only (schemacs frame) selected-window window-body-width
          %window-start-set! set-window-point!
          selected-frame select-window window-live-p window-frame
          window-list)
    (only (schemacs window)
          display-buffer set-window-hscroll! pop-to-buffer
          with-selected-window
          current-window-configuration set-window-configuration
          *cursor-in-echo-area*)
    (only (schemacs simple)
          make-separator-line scroll-up-command scroll-down-command
          buffer-disable-undo)
    ;; `pos-visible-in-window-p` is the renderer's, and
    ;; `help--help-screen` asks it to pick the prompt's wording.
    (only (schemacs xdisp) pos-visible-in-window-p)
    ;; `make-help-screen` and its option - `help-macro.el`'s, which
    ;; reaches the screen above through `*help--help-screen-function*`.
    (only (schemacs help-macro)
          *three-step-help* *help--help-screen-function* make-help-screen
          *help-for-help-use-variable-pitch*)
    ;; The option's branch: the screen is shown in a variable-pitch face.
    (only (schemacs face-remap) variable-pitch-mode)
    (only (schemacs character) kbd *tab-width* event-modifiers
          *max-char* *max-5-byte-char*)
    (only (schemacs chartab)
          char-table? char-table-ref-and-range char-table-default)
    (only (schemacs indentc) current-column indent-to)
    ;; `describe-key`'s mouse coordinates and the key it runs.
    (only (schemacs subr) event-start event-end)
    (only (schemacs mouse) posn-set-point)
    ;; `where-is`'s interactive expression is evaluated in *this*
    ;; library's module, so the reader it names must be imported here.
    (only (schemacs minibuffer) read-command)
    ;; `format` is `editfns.scm`'s Emacs `format`, not Guile's.
    (only (schemacs editfns) message format)
    ;; the face and the property store
    (only (schemacs textprop) add-text-properties get-text-property)
    ;; `get` is the `suppress-keymap` property test, `accessible-keymaps`
    ;; is where a description starts, and `*tab-width*` is the unit
    ;; `describe-map--fill-columns` pads in.
    (only (schemacs intervals) get put)
    (only (schemacs keymap) accessible-keymaps))

  (export substitute-quotes substitute-command-keys key-valid-p
          help--key-description-fontified
          help-window-select help-window-setup
          help-buffer help-key help-setup-xref help--window-setup with-help-window
          help-xref-stack set!help-xref-stack
          help-xref-forward-stack set!help-xref-forward-stack
          help-xref-stack-item set!help-xref-stack-item
          *help-xref-stack* *help-xref-forward-stack*
          *help-make-xrefs-function*
          with-output-to-temp-buffer internal-temp-output-buffer-show
          help-fns-function-name help--describe-command
          help--describe-map-compare help--shadow-lookup
          describe-map describe-map--align-section
          describe-map--fill-columns help--describe-map-tree
          describe-buffer-bindings describe-bindings describe-prefix-bindings
          help-map *help-mode-function* *help-xref-following*
          *help-xref-stack-item* *describe-bindings-show-prefix-commands*
          %help-arg
          *describe-function-1-function*
          describe-vector
          describe-key describe-key-briefly where-is
          help-for-help help-quit help--help-screen
          help-for-help-buffer-name
          help--for-help-make-commands help--for-help-make-sections
          help--analyze-key help--filter-info-list
          help--binding-undefined-p help-key-description)

  (begin

    ;;----------------------------------------------------------------
    ;; `substitute-quotes' (help.el:1578)
    ;;----------------------------------------------------------------

    (define (substitute-quotes string)
      ;; GNU Emacs's `substitute-quotes' (`help.el:1578'):
      ;; "Substitute quote characters in STRING for display. Each grave
      ;; accent \\=` is replaced by left quote, and each apostrophe
      ;; \\=' is replaced by right quote. Which left and right quote
      ;; characters to use is determined by the variable
      ;; `text-quoting-style'."
      ;;--------------------------------------------------------------
      (case (text-quoting-style)
        ((curve)
         (list->string
          (map (lambda (c)
                 (case c ((#\`) #\‘) ((#\') #\’) (else c)))
               (string->list string))))
        ((straight)
         (list->string
          (map (lambda (c) (case c ((#\`) #\') (else c)))
               (string->list string))))
        (else string)))

    ;;----------------------------------------------------------------
    ;; `key-valid-p' (keymap.el:328)
    ;;
    ;; **A placement departure**: it is `keymap.el`'s, but it is a
    ;; string matcher (`string-match-p`, `split-string`), and both live
    ;; above `keymap.scm` - `search.scm` and `subr.scm` respectively.
    ;; This library is the first thing that wants it.
    ;;----------------------------------------------------------------

    (define (key-valid-p keys)
      ;; GNU Emacs's `key-valid-p' (`keymap.el:328'): "Return non-nil if
      ;; KEYS, a string, is a valid key sequence. ... Each key stroke is
      ;; either a single character, or the name of an event, surrounded
      ;; by angle brackets <like-this>. ... Modifiers have to be
      ;; specified in this order: A-C-H-M-S-s."
      ;;--------------------------------------------------------------
      (define prefixes
        ;; "\\(A-\\)?\\(C-\\)?\\(H-\\)?\\(M-\\)?\\(S-\\)?\\(s-\\)?"
        "\\(A-\\)?\\(C-\\)?\\(H-\\)?\\(M-\\)?\\(S-\\)?\\(s-\\)?")
      (and (string? keys)
           (string-match-p "\\`[^ ]+\\( [^ ]+\\)*\\'" keys)
           (save-match-data
            (let loop ((strokes (split-string keys " ")))
              (cond
               ((null? strokes) #t)
               (else
                (let* ((stroke (car strokes))
                       (key (if (string-match (string-append "\\`" prefixes)
                                              stroke)
                                (substring stroke (match-end 0))
                                stroke)))
                  (if (or
                       ;; a single character that is not a control
                       ;; character, and not a raw byte in [127,255] -
                       ;; every string here is multibyte, so the C's
                       ;; `multibyte-string-p` test is always true.
                       (and (= (string-length key) 1)
                            (not (< (char->integer (string-ref key 0)) 32)))
                       ;; a named event: <name> with the modifiers in
                       ;; front, and the name itself not starting a
                       ;; second modifier run ("Don't allow <M-C-down>").
                       (and (string-match-p "\\`<[-_A-Za-z0-9]+>\\'" key)
                            (= (if (string-match (string-append "\\`<" prefixes)
                                                 key)
                                   (match-end 0)
                                   0)
                               1))
                       ;; the seven shorthand names.
                       (string-match-p
                        "\\`\\(NUL\\|RET\\|TAB\\|LFD\\|ESC\\|SPC\\|DEL\\)\\'"
                        key))
                      (loop (cdr strokes))
                      #f))))))))

    ;;----------------------------------------------------------------
    ;; `help--key-description-fontified' (help.el:808)
    ;;----------------------------------------------------------------

    (define (help--key-description-fontified keys . rest)
      ;; GNU Emacs's `help--key-description-fontified' (`help.el:808'):
      ;; "Like `key-description' but add face for \"*Help*\" buffers. ...
      ;; Return nil if KEYS is nil." Both properties, as the C's comment
      ;; says - "the only way to get this to work reliably in any
      ;; buffer".
      ;;--------------------------------------------------------------
      (and keys
           (propertize (key-description keys (and (pair? rest) (car rest)))
                       'font-lock-face 'help-key-binding
                       'face 'help-key-binding)))

    ;;----------------------------------------------------------------
    ;; `substitute-command-keys' (help.el:1435)
    ;;----------------------------------------------------------------

    (define (substitute-command-keys string . rest)
      ;; GNU Emacs's `substitute-command-keys' (`help.el:1435'):
      ;; "Substitute key descriptions for command names in STRING. Each
      ;; substring of the form \\[COMMAND] is replaced by either a
      ;; keystroke sequence that invokes COMMAND, or \"M-x COMMAND\" if
      ;; COMMAND is not on any keys. ... Each grave accent \\=` is
      ;; replaced by left quote, and each apostrophe \\=' is replaced by
      ;; right quote. ... \\== quotes the following character and is
      ;; discarded."
      ;;
      ;; The C's cases, in its order: 1A `\=` at end, 1B `\=` quoting
      ;; the next character, 1C `\`KEY'', 1D `\[COMMAND]', 1E `\{MAP}'
      ;; and `\<MAP>' (not carried - see the header), then the two
      ;; quote rules and the ordinary step. The buffer the C edits is
      ;; made here, with the user's buffer remembered for
      ;; `where-is-internal`'s benefit.
      ;;--------------------------------------------------------------
      (let ((no-face (and (pair? rest) (car rest)))
            (include-menus (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            ;; Emacs's `(let ((keymap overriding-local-map)) ...)`.
            (keymap (*overriding-local-map*)))
        (if (not string)
            string
            (let ((orig-buf (current-buffer)))
              (parameterize ((*current-buffer* (allocate-buffer)))
                (insert string)
                (goto-char (point-min))
                (let loop ()
                  (when (< (point) (point-max))
                    (let ((orig-point (point))
                          (end-point #f))
                      (cond
                       ;; 1. A backslash: 1A-1E.
                       ((char=? (char-after (point)) #\\)
                        (forward-char 1)
                        (let ((c (char-after (point))))
                          (cond
                           ;; 1A. `\=` at end of string.
                           ((and c (char=? c #\=)
                                 (= (+ (point) 1) (point-max)))
                            (forward-char 1))
                           ;; 1B. `\=` quotes the next character.
                           ((and c (char=? c #\=))
                            (goto-char orig-point)
                            (delete-region (point) (+ (point) 2))
                            (forward-char 1))
                           ;; 1C. `\`KEY'' is replaced by the fontified
                           ;; KEY, when KEY names a key; otherwise the
                           ;; backtick is left for the quote rule.
                           ((and c (char=? c #\`)
                                 (save-match-data
                                   (let ((at (save-excursion
                                               (search-forward "'" #f #t))))
                                     (when at
                                       (set! end-point (- at 1))
                                       #t))))
                            (let ((k (buffer-substring-no-properties
                                      (+ orig-point 2) end-point)))
                              (when (or (key-valid-p k)
                                        (string-match-p "\\`mouse-[1-9]" k)
                                        (string-match-p "\\`M-x " k))
                                (goto-char orig-point)
                                (delete-region (point) (+ (point) 2))
                                (goto-char (- end-point 2))
                                (delete-region (point) (+ (point) 1))
                                (unless no-face
                                  (add-text-properties
                                   orig-point (point)
                                   (list 'face 'help-key-binding
                                         'font-lock-face 'help-key-binding))))))
                           ;; 1D. `\[COMMAND]' is replaced by its key
                           ;; description, or "M-x COMMAND".
                           ((and c (char=? c #\[)
                                 (save-match-data
                                   (let ((at (save-excursion
                                               (search-forward "]" #f #t))))
                                     (when at
                                       (set! end-point (- at 2))
                                       #t))))
                            (goto-char orig-point)
                            (delete-region (point) (+ (point) 2))
                            (let* ((fun (string->symbol
                                         (buffer-substring-no-properties
                                          (point) (- end-point 1))))
                                   (key (parameterize ((*current-buffer* orig-buf))
                                          (where-is-internal
                                           fun (and keymap (list keymap))
                                           #t #f #f))))
                              ;; "If we're looking in a particular keymap
                              ;; which has no binding, then we need to
                              ;; redo the lookup, with the global map as
                              ;; well this time."
                              (when (and (not key) keymap)
                                (set! key (parameterize ((*current-buffer* orig-buf))
                                            (where-is-internal fun keymap #t #f #f))))
                              (if (not key)
                                  ;; "Function is not on any key."
                                  (let ((op (point)))
                                    (insert "M-x ")
                                    (goto-char (+ end-point 3))
                                    (unless no-face
                                      (add-text-properties
                                       op (point)
                                       (list 'face 'help-key-binding
                                             'font-lock-face 'help-key-binding)))
                                    (delete-region (point) (+ (point) 1)))
                                  (begin
                                    (delete-region (point) end-point)
                                    (insert
                                     (if no-face
                                         (key-description key)
                                         (help--key-description-fontified key)))))))
                           ;; 1E. `\{NAME}' is replaced with a
                           ;; summary of the keymap NAME, and `\<NAME>'
                           ;; sets the keymap `\[COMMAND]' is looked up
                           ;; in.
                           ;;
                           ;; **The name is resolved from the keymap's
                           ;; label**, because a Scheme binding cannot be
                           ;; reached from a symbol; `keymap-by-name`'s
                           ;; note says what that means and which
                           ;; spellings work.
                           ((and c (or (char=? c #\{) (char=? c #\<))
                                 (save-match-data
                                   (let ((at (save-excursion
                                               (search-forward
                                                (if (char=? c #\{) "}" ">")
                                                #f #t))))
                                     (when at
                                       (set! end-point (- at 2))
                                       #t))))
                            (goto-char orig-point)
                            (delete-region (point) (+ (point) 2))
                            (let* ((name (string->symbol
                                          (buffer-substring-no-properties
                                           (point) (- end-point 1))))
                                   (this-keymap (keymap-by-name name)))
                              (delete-region (point) end-point)
                              (cond
                               ((not this-keymap)
                                (insert "\nUses keymap ")
                                (insert (substitute-quotes "`"))
                                (insert (symbol->string name))
                                (insert (substitute-quotes "'"))
                                (insert ", which is not currently defined.\n")
                                (when (char=? c #\<)
                                  (set! keymap #f)))
                               ((char=? c #\<)
                                (set! keymap this-keymap))
                               (else
                                ;; "Get the list of active keymaps that
                                ;; precede this one. If this one's not
                                ;; active, get nil."
                                (let ((r (memq this-keymap
                                               (reverse (lookup-keymaps)))))
                                  (help--describe-map-tree
                                   this-keymap #t
                                   (and r (reverse (cdr r)))
                                   #f #f (not include-menus) #f #f #t))))))
                           (else #f))))
                       ;; 2. Quotes, under `curve' and `straight'.
                       ((and (eq? (text-quoting-style) 'curve)
                             (or (and (char=? (char-after (point)) #\`)
                                      (begin (insert "‘") #t))
                                 (and (char=? (char-after (point)) #\')
                                      (begin (insert "’") #t))))
                        ;; `insert` leaves point after the quote; the
                        ;; backtick/apostrophe is now the character at
                        ;; point, and that is the `(delete-char 1)`.
                        (delete-region (point) (+ (point) 1)))
                       ((and (eq? (text-quoting-style) 'straight)
                             (char=? (char-after (point)) #\`))
                        (insert "'")
                        (delete-region (point) (+ (point) 1)))
                       ;; 3. Nothing to do - next character.
                       (else (forward-char 1))))
                    (loop)))
                (buffer-string))))))
    ;;----------------------------------------------------------------
    ;; The help buffer - `help-buffer', `help-setup-xref',
    ;; `help--window-setup' (help-mode.el and help.el)
    ;;----------------------------------------------------------------

    (define *help-mode-function* (make-parameter #f))
    ;; ^ `help-mode' is `help-mode.el`'s, and help-mode.el requires
    ;; help.el - so the mode is *above* this library and arrives through
    ;; a seam, exactly as Emacs reaches it through an autoload.
    ;; `help-mode.scm' installs it as it loads.

    (define *help-make-xrefs-function* (make-parameter #f))
    ;; ^ `help-make-xrefs` (`help-mode.el:590') - `help-mode.scm`'s,
    ;; which installs it as it loads. `help--window-setup` calls it where
    ;; the C does (`help.el:2261`), and so does `help-mode-finish`.

    ;; The xref stacks (`help-mode.el:113'-`:137') are `defvar-local`s
    ;; in Emacs, so each is a parameter for the global default plus an
    ;; accessor pair over the buffer's own slot - the tree's
    ;; buffer-local convention. They live here, beside `help-setup-xref',
    ;; rather than in `help-mode.scm`: that function is the one that
    ;; pushes to them and it is this library's (a placement departure -
    ;; `help-mode.el` is above `help.el` in Emacs, and below this file
    ;; here, because the help commands call into it).
    (define *help-xref-stack* (make-parameter '()))
    ;; ^ `help-xref-stack': "A stack of ways by which to return to help
    ;; buffers after following xrefs. ... An element looks like
    ;; (POSITION FUNCTION ARGS...)."
    (define (help-xref-stack)
      (buffer-local-value (current-buffer) *help-xref-stack*
                          (*help-xref-stack*)))
    (define (set!help-xref-stack value)
      (set-buffer-local-value! (current-buffer) *help-xref-stack* value))

    (define *help-xref-forward-stack* (make-parameter '()))
    ;; ^ `help-xref-forward-stack'.
    (define (help-xref-forward-stack)
      (buffer-local-value (current-buffer) *help-xref-forward-stack*
                          (*help-xref-forward-stack*)))
    (define (set!help-xref-forward-stack value)
      (set-buffer-local-value! (current-buffer) *help-xref-forward-stack* value))

    (define *help-xref-stack-item* (make-parameter #f))
    ;; ^ `help-xref-stack-item': "An item for `help-follow-symbol' to
    ;; push onto `help-xref-stack'." A `let` of it (as
    ;; `help-mode-revert-buffer` does) is a dynamic binding, which is the
    ;; convention's test for a parameter.
    (define (help-xref-stack-item)
      (buffer-local-value (current-buffer) *help-xref-stack-item*
                          (*help-xref-stack-item*)))
    (define (set!help-xref-stack-item value)
      (set-buffer-local-value! (current-buffer) *help-xref-stack-item* value))

    ;; `help-mode.el:118'-`:135': "An element looks like (POSITION FUNCTION
    ;; ARGS...)" and the three are `permanent-local`, because
    ;; `help-setup-xref` re-runs the major mode - which kills the buffer's
    ;; locals - before it pushes. Without the property the first call's
    ;; item is wiped by the second call's mode restart.
    (put *help-xref-stack* 'permanent-local #t)
    (put *help-xref-forward-stack* 'permanent-local #t)
    (put *help-xref-stack-item* 'permanent-local #t)

    (define *help-xref-following* (make-parameter #f))
    ;; ^ `help-xref-following': whether the *Help* buffer is being
    ;; reused by a following command. `help-do-xref' `let`-binds it, so
    ;; it is a parameter.

    (define (%help-arg args n)
      ;; The Nth optional argument of an Emacs DEFUN spelled as a rest
      ;; list, or #f. Every reader below takes its optional arguments
      ;; explicitly, which is this tree's convention.
      ;;--------------------------------------------------------------
      (let loop ((rest args) (i 0))
        (cond ((null? rest) #f)
              ((= i n) (car rest))
              (else (loop (cdr rest) (+ i 1))))))

    (define (help-buffer)
      ;; GNU Emacs's `help-buffer' (`help-mode.el:527`): "Return the
      ;; name of a buffer for inserting help. If `help-xref-following'
      ;; is non-nil and the current buffer is derived from `help-mode',
      ;; this is the name of the current buffer. Otherwise, return
      ;; \"*Help*\", creating a buffer with that name if it does not
      ;; already exist."
      ;;--------------------------------------------------------------
      (buffer-name
       (if (and (*help-xref-following*) (derived-mode-p 'help-mode))
           (current-buffer)
           (get-buffer-create "*Help*"))))

    (define (help-key)
      ;; GNU Emacs's `help-key' (`help.el:58'): "Return `help-char' in a
      ;; format suitable for the `keymap-set' KEY argument." It is how
      ;; the question-askers write it into a prompt, and why the prompt
      ;; says `C-h' (or whatever `help-char' has been set to).
      ;;--------------------------------------------------------------
      (key-description (vector help-char)))

    (define (help-setup-xref item interactive-p)
      ;; GNU Emacs's `help-setup-xref' (`help-mode.el:496`): "Invoked
      ;; from commands using the \"*Help*\" buffer to install some xref
      ;; info. ... This function also re-enables the major mode of the
      ;; buffer, thus resetting local variables to the values set by the
      ;; mode and running the mode hooks."
      ;;
      ;;--------------------------------------------------------------
      (with-current-buffer (help-buffer)
        ;; Re-enable major mode, killing all unrelated local vars.
        (when (*help-mode-function*)
          ((*help-mode-function*)))
        (when (help-xref-stack-item)
          (set!help-xref-stack
           (cons (cons (point) (help-xref-stack-item))
                 (help-xref-stack)))
          (set!help-xref-forward-stack '()))
        (when interactive-p
          ;; Truncate the stack.
          (let ((tail (nthcdr 10 (help-xref-stack))))
            (when (pair? tail) (set-cdr! tail '()))))
        (set!help-xref-stack-item item))
      #f)

    (define-custom help-window-select #f
      "Non-nil means select help window for viewing.
Choices are:

 never (nil) Select help window only if there is no other window
             on its frame.

 other       Select help window if and only if it appears on the
             previously selected frame, that frame contains at
             least two other windows and the help window is
             either new or showed a different buffer before.

 always (t)  Always select the help window.

If this option is non-nil and the help window appears on another
frame, then give that frame input focus too.  Note also that if
the help window appears on another frame, it may get selected and
its frame get input focus even if this option is nil.

This option has effect if and only if the help window was created
by `with-help-window'.

Also see `help-window-keep-selected'."
      :type '(choice (const :tag "never (nil)" nil)
                     (const :tag "other" other)
                     (const :tag "always (t)" t))
      :group 'help
      :version "23.1")

    (define (help-window-setup window . rest)
      ;; GNU Emacs's `help-window-setup' (`help.el:2153'): "Set up help
      ;; window WINDOW for `with-help-window'. ... Return VALUE."
      ;;
      ;; **What is carried**: the selected-frame arm - the help window is
      ;; selected when `help-window-select' is `t', or `'other' and the
      ;; frame has more than two non-minibuffer windows. **Not carried**:
      ;; the cross-frame arm (`help-window-old-frame' and
      ;; `select-frame-set-input-focus' - this tree selects frames
      ;; explicitly), `help-window-display-message` (the "Type ... to
      ;; delete help window" echo), and the `quit-restore` window
      ;; parameter the `'other` test also reads (`help-setup 'same`), so
      ;; a window that showed the same buffer before is selectable here
      ;; where Emacs would not select it.
      ;;--------------------------------------------------------------
      (let ((value (if (pair? rest) (car rest) #f))
            (select (help-window-select)))
        (when (and (window-live-p window)
                   (not (eq? window (selected-window)))
                   (eq? (window-frame window) (selected-frame))
                   (or (eq? select #t)
                       (and (eq? select 'other)
                            (> (length (window-list #f 'no-mini)) 2))))
          (select-window window))
        value))

    (define (help--window-setup buffer-or-name callback)
      ;; GNU Emacs's `help--window-setup' (`help.el:2254`), which
      ;; `with-help-window` expands to: make the help buffer, put it in
      ;; help mode, empty it, run the body with it current, and show it
      ;; in a window.
      ;;
      ;; **What is carried** from the C beyond the buffer and the body:
      ;; `(help-make-xrefs (current-buffer))` after the callback
      ;; (`help.el:2261`), through `*help-make-xrefs-function*` - that
      ;; is what trims the tail and adds the [back]/[forward] buttons.
      ;; **Not carried**: `help-window-point-marker`,
      ;; `temp-buffer-window-setup-hook`, `buffer-disable-undo` (undo is
      ;; not on in a fresh buffer here) and `help-window-setup`'s
      ;; reselection rules. The display is `display-buffer`, which is
      ;; where `temp-buffer-window-show` ends, and it does not select the
      ;; window.
      ;;--------------------------------------------------------------
      (let ((buffer (get-buffer-create buffer-or-name))
            (value #f))
        (with-current-buffer buffer
          (unless (derived-mode-p 'help-mode)
            (when (*help-mode-function*)
              ((*help-mode-function*))))
          (set!buffer-read-only buffer #t)
          ;; "`(let ((inhibit-read-only t)) (erase-buffer) ...)`: the
          ;; binding wraps the *body* too - Emacs's own nesting - so a
          ;; help command inserts into a read-only help buffer.
          (parameterize ((*inhibit-read-only* #t))
            (erase-buffer)
            (delete-all-overlays buffer)
            ;; `(let ((standard-output (current-buffer))) (funcall
            ;; callback))` (`help.el:2257'): output a help command makes
            ;; with `princ' and `terpri` goes to *Help*, not to the echo
            ;; area - which is what `help-fns--face-attributes` and its
            ;; siblings depend on.
            (parameterize ((*standard-output* (current-buffer)))
              (set! value (callback)))
            ;; `(help-make-xrefs (current-buffer))` (`help.el:2261'):
            ;; "This must be done after the buffer has been completely
            ;; generated" - the docstring cross-references and the
            ;; [back]/[forward] buttons. The scanning half of
            ;; `help-make-xrefs` is not carried; the function still
            ;; trims the tail and adds the navigation buttons.
            (when (*help-make-xrefs-function*)
              ((*help-make-xrefs-function*) (current-buffer)))))
        ;; `temp-buffer-window-show`'s tail (`window.el:113`), which is
        ;; what `help-window-setup` ends at: the buffer unmodified and
        ;; read-only, point at the top *before* the display (so the new
        ;; window's own point is the top), then the display and the
        ;; window's hscroll reset.
        (with-current-buffer buffer
          (set-buffer-modified-p #f)
          (goto-char (point-min)))
        (let ((window (display-buffer buffer)))
          (when window
            (set-window-hscroll! window 0))
          ;; `help-window-setup (temp-buffer-window-show ...)` - the
          ;; selection rule `help-window-select` asks for; with the
          ;; option at its default nil it selects nothing new.
          (help-window-setup window value))
        ;; "The return value from BODY will be returned" - Emacs's
        ;; `(prog1 (funcall callback) ...)'; `describe-variable` and its
        ;; siblings answer their buffer's text.
        value))

    (define (internal-temp-output-buffer-show buffer)
      ;; GNU Emacs's `internal-temp-output-buffer-show' (`subr.el:5322'):
      ;; "Internal function for `with-output-to-temp-buffer'." The C's
      ;; `window-combination-limit` rebinding, `minibuffer-scroll-window`
      ;; and `make-frame-visible` are not carried - there is no
      ;; `temp-buffer-resize-mode` here and one frame is the usual case.
      ;;--------------------------------------------------------------
      (with-current-buffer buffer
        (set-buffer-modified-p #f)
        (goto-char (point-min)))
      (if (*temp-buffer-show-function*)
          ((*temp-buffer-show-function*) buffer)
          (with-current-buffer buffer
            (let ((window (display-buffer buffer)))
              (when window
                (set-window-hscroll! window 0)
                ;; NOFORCE non-nil: the C's `%window-start-set!` pair,
                ;; without `w->force_start` (`window.c:1968`).
                (%window-start-set! window (point-min))
                (set-window-point! window (point-min))
                ;; "Run `temp-buffer-show-hook', with the chosen window
                ;; selected."
                (with-selected-window window
                  (run-hooks (*temp-buffer-show-hook*)))))))
      #f)

    (define-syntax with-output-to-temp-buffer
      ;; GNU Emacs's `with-output-to-temp-buffer' (`subr.el:5362'):
      ;; "Bind `standard-output' to buffer BUFNAME, eval BODY, then show
      ;; that buffer. ... It empties the BUFNAME buffer before evaluating
      ;; BODY and disables undo in that buffer."
      ;;
      ;; **Placement departure**: `subr.el`'s, but it needs
      ;; `display-buffer` and `run-hooks`, and `subr.scm` is below both.
      ;; The binding of `standard-output` is a `parameterize` of
      ;; `print.scm`'s parameter, so the body's `princ`/`prin1` - in any
      ;; module - reach the buffer.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ bufname body ...)
         (let* ((old-dir (default-directory))
                (buf (with-current-buffer (get-buffer-create bufname)
                       (prog1 (current-buffer)
                         (kill-all-local-variables)
                         (delete-all-overlays (current-buffer))
                         (set!buffer-default-directory (current-buffer) old-dir)
                         (set!buffer-read-only (current-buffer) #f)
                         (set!buffer-file-name (current-buffer) #f)
                         (buffer-disable-undo)
                         (parameterize ((*inhibit-read-only* #t)
                                        (*inhibit-modification-hooks* #t))
                           (erase-buffer)
                           (run-hooks (*temp-buffer-setup-hook*)))))))
           (parameterize ((*standard-output* buf))
             (prog1 (begin body ...)
               (internal-temp-output-buffer-show buf)))))))

    (define-syntax with-help-window
      ;; GNU Emacs's `with-help-window' (`help.el:2230`).
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ buffer-or-name body ...)
         (help--window-setup buffer-or-name
                             (lambda () body ...)))))

    ;;----------------------------------------------------------------
    ;; Describing keymaps - `describe-map' and the tree above it
    ;;----------------------------------------------------------------

    (define *help--keymaps-seen* '())
    ;; ^ `help--keymaps-seen' (`help.el:1632`): the maps the tree walk
    ;; has already listed, so a map reached twice is described once.

    (define-custom *describe-bindings-show-prefix-commands* #f
      "Non-nil means show prefix commands in the output of `describe-bindings'."
      :type 'boolean
      :group 'help)

    (define (help-fns-function-name function)
      ;; GNU Emacs's `help-fns-function-name' (`help-fns.el:2553`):
      ;; "Return a short buttonized string representing FUNCTION."
      ;;
      ;; **The button is not carried** - there is no xref machinery - so
      ;; the answer is the plain name. The arms are this tree's shapes: a
      ;; keymap's binding is a procedure or a command record, never a
      ;; subr, so the name comes from the command's record and otherwise
      ;; from Guile's `procedure-name'.
      ;;--------------------------------------------------------------
      (cond
       ((symbol? function) (symbol->string function))
       ((command-type? function) (command-name function))
       ((procedure? function)
        (let ((record (command-record-of function)))
          (if record
              (command-name record)
              (let ((name (procedure-name function)))
                (if name
                    (string-append "#<procedure " (symbol->string name) ">")
                    "#<procedure>")))))
       (else (format "%s" function))))

    (define (help--describe-command definition transl)
      ;; GNU Emacs's `help--describe-command' (`help.el:1742`).
      ;;
      ;; `char-to-name` - `mule-cmds.el`'s, which needs the Unicode name
      ;; table - is not carried, so the translation branch prints the
      ;; key description alone where Emacs adds a tab and the name.
      ;;--------------------------------------------------------------
      (cond ((or (string? definition) (vector? definition))
             (if transl
                 (begin
                   (insert (key-description definition '()))
                   (insert "\n"))
                 ;; "These should be rare nowadays, replaced by
                 ;; `kmacro's."
                 (insert "Keyboard Macro\n")))
            ((keymapp definition)
             (insert "Prefix Command\n"))
            (else
             (insert (help-fns-function-name definition))
             (insert "\n"))))

    (define (help--describe-map-compare a b)
      ;; GNU Emacs's `help--describe-map-compare' (`help.el:1758`):
      ;; "Sort the keystroke names in the \"natural\" way, with (for
      ;; instance) \"<f2>\" coming between \"<f1>\" and \"<f11>\"."
      ;;--------------------------------------------------------------
      (let ((a (car a))
            (b (car b)))
        (cond ((and (integer? a) (integer? b)) (< a b))
              ((and (integer? a) (not (integer? b))) #t)
              ((and (symbol? a) (symbol? b))
               (string-version-lessp (symbol->string a) (symbol->string b)))
              (else #f))))

    (define (help--shadow-lookup keymap key accept-default remap)
      ;; GNU Emacs's `help--shadow-lookup' (`help.el:1725`): "Like
      ;; `lookup-key', but with command remapping."
      ;;
      ;; The remap arm is Emacs's for a *symbol* definition; this
      ;; tree's definitions are procedures and command records, so the
      ;; arm is as dead here as it is for a lambda in Emacs. It is
      ;; carried because `where-is' and `describe-key' are the callers
      ;; that set REMAP.
      ;;--------------------------------------------------------------
      (let ((value (lookup-key keymap key accept-default)))
        (cond ((and (integer? value) (>= value 0)) value)
              ((and value remap (symbol? value))
               (or (command-remapping value) value))
              (else value))))

    (define (describe-map map . rest)
      ;; GNU Emacs's `describe-map' (`help.el:1770`): "Describe the
      ;; contents of keymap MAP. Assume that this keymap itself is
      ;; reached by the sequence of prefix keys PREFIX (a string or
      ;; vector). TRANSL, PARTIAL, SHADOW, NOMENU, MENTION-SHADOW and
      ;; BUFFER are as in `help--describe-map-tree'."
      ;;
      ;; **The C's vector half has no counterpart here**: Emacs keeps
      ;; ordinary characters in a map's char-table or vector and walks
      ;; them with `help--describe-vector' (`keymap.c:3074'); every
      ;; binding, characters included, is a sparse entry in this tree's
      ;; keymap record, so the sparse walk below covers all of them. The
      ;; vector half's shadow and `entire-map` tests are the same two
      ;; rules this walk applies.
      ;;--------------------------------------------------------------
      (let* ((prefix (%help-arg rest 0))
             (transl (%help-arg rest 1))
             (partial (%help-arg rest 2))
             (shadow (%help-arg rest 3))
             (nomenu (%help-arg rest 4))
             (mention-shadow (%help-arg rest 5))
             (buffer (%help-arg rest 6))
             (map (keymap-canonicalize map))
             (vect '())
             (columns '()))
        ;; "Ignore bindings whose \"prefix\" are not really valid events.
        ;; (We get these in the frames and buffers menu.)"
        (let walk ((events (keymap-order map)))
          (unless (null? events)
            (let* ((event (car events))
                   (definition (get-keyelt
                                (hashv-ref (keymap-bindings map) event #f) #f))
                   (this-shadowed #f))
              (when (or (symbol? event) (integer? event))
                (unless (and nomenu (eq? event 'menu-bar))
                  (when (or (not (symbol? definition))
                            (not (get definition 'suppress-keymap)))
                    (when (or (not shadow) (null? shadow)
                              (let ((tem (help--shadow-lookup
                                          shadow (vector event) #t #f)))
                                (cond ((not tem) #t)
                                      ((and (keymapp definition) (keymapp tem)) #t)
                                      ((and mention-shadow
                                            (not (eq? tem definition)))
                                       (set! this-shadowed #t)
                                       #t)
                                      (else #f))))
                      (when (eq? definition
                                 (lookup-key map (vector event) #t))
                        (set! vect (cons (list event definition this-shadowed)
                                         vect))))))))
            (walk (cdr events))))
        ;; "If we found some sparse map events, sort them."
        (let ((vect (sort vect help--describe-map-compare))
              (line-start #f)
              (key-end #f)
              (column #f))
          (let loop ((vect vect) (first #t))
            (unless (null? vect)
              (let* ((elem (car vect))
                     (start (list-ref elem 0))
                     (definition (list-ref elem 1))
                     (shadowed (list-ref elem 2))
                     (end start)
                     (remapped #f))
                ;; "Find consecutive chars that are identically defined."
                (when (integer? start)
                  (let merge ()
                    (when (and (pair? (cdr vect))
                               (let ((this (car vect))
                                     (next (cadr vect)))
                                 (and (eqv? (car next) (+ (car this) 1))
                                      (equal? (cadr next) (cadr this))
                                      (eq? (caddr next) (caddr this)))))
                      (set! vect (cdr vect))
                      (set! end (car (car vect)))
                      (merge))))
                (when (or (not (eqv? start end))
                          (*describe-bindings-show-prefix-commands*)
                          ;; "Don't output keymap prefixes."
                          (not (keymapp definition)))
                  (when first
                    (insert "\n")
                    (set! first #f))
                  (set! line-start (point))
                  ;; "If we're in a <remap> section of the output, then
                  ;; also display the bindings of the keys that we've
                  ;; remapped from."
                  (set! remapped
                        (and (equal? prefix (vector 'remap))
                             (not (eq? definition self-insert-command))
                             (let ((keys (where-is-internal definition #f #f #f #f)))
                               (and (pair? keys) (car keys)))))
                  (if remapped
                      (insert (help--key-description-fontified
                               (vector (list-ref remapped
                                                 (- (length remapped) 1)))
                               (list->vector
                                (reverse (cdr (reverse
                                               (if (vector? remapped)
                                                   (vector->list remapped)
                                                   remapped)))))))
                      (insert (help--key-description-fontified
                               (vector start) prefix)))
                  (when (not (eqv? start end))
                    (insert " .. ")
                    (insert (help--key-description-fontified (vector end)
                                                             prefix)))
                  (set! key-end (point))
                  (set! column (current-column))
                  ;; "Print a description of the definition of this
                  ;; character."
                  (help--describe-command definition transl)
                  (set! columns
                        (cons (list column line-start key-end (- (point) 1))
                              columns))
                  (when (or shadowed remapped)
                    (goto-char (max (- (point) 1) (point-min)))
                    (when shadowed
                      (insert "\n  (this binding is currently shadowed)"))
                    (when remapped
                      (insert "\n  (Remapped via ")
                      (insert (help--key-description-fontified
                               (vector start) prefix))
                      (insert ")"))
                    (goto-char (min (+ (point) 1) (point-max)))))
                (loop (cdr vect) first))))
          (when (pair? columns)
            (describe-map--align-section columns)))))

    (define (describe-map--fill-columns columns width)
      ;; GNU Emacs's `describe-map--fill-columns' (`help.el:1948`): pad
      ;; each key column out to WIDTH with tabs and spaces, in tab-width
      ;; units.
      ;;--------------------------------------------------------------
      (for-each
       (lambda (elem)
         (goto-char (list-ref elem 2))
         (let ((tabs (- (/ width (*tab-width*))
                        (/ (car elem) (*tab-width*)))))
           (insert-char #\tab tabs)
           (insert-char #\space
                        (if (zero? tabs)
                            (- width (car elem))
                            (modulo width (*tab-width*))))))
       columns))

    (define (describe-map--align-section columns)
      ;; GNU Emacs's `describe-map--align-section' (`help.el:1919`):
      ;; pick the column block width for this section, or fall back to
      ;; continuation lines when a definition is too wide for the window.
      ;;
      ;; `(window-width)` in the Lisp is the *body* width in columns;
      ;; this tree's `window-width` is the window record's slot
      ;; accessor, so the call is `window-body-width` here.
      ;;--------------------------------------------------------------
      (save-excursion
        (let ((max-key (apply max (map car columns))))
          (cond
           ((< max-key 16) (describe-map--fill-columns columns 16))
           ((< max-key 24) (describe-map--fill-columns columns 24))
           ((< max-key 32) (describe-map--fill-columns columns 32))
           (else
            ;; "We have some really wide ones in this block."
            (let ((window-width (window-body-width (selected-window)))
                  (max-def (apply max
                                  (map (lambda (elem)
                                         (- (list-ref elem 3)
                                            (list-ref elem 2)))
                                       columns))))
              (if (< (+ max-def (max 16 max-key)) window-width)
                  ;; "Can we do the block without continuation lines?
                  ;; Then do that."
                  (describe-map--fill-columns columns (+ 1 (max 16 max-key)))
                  ;; "No, do continuation lines for some definitions."
                  (for-each
                   (lambda (elem)
                     (goto-char (list-ref elem 2))
                     (if (< (+ (car elem)
                               (- (list-ref elem 3) (list-ref elem 2)))
                            window-width)
                         (insert-char #\space (- (+ 1 max-key) (car elem)))
                         ;; "Continuation."
                         (begin
                           (insert "\n")
                           (insert-char #\tab 2))))
                   columns))))))))

    (define (describe-vector vector . rest)
      ;; GNU Emacs's `describe-vector' (`keymap.c:3042'): "Insert a
      ;; description of contents of VECTOR. This is text showing the
      ;; elements of vector matched against indices. DESCRIBER is the
      ;; output function used; nil means use `princ'."
      ;;
      ;; **A placement departure**: the C keeps this in keymap.c, but
      ;; its body inserts into the current buffer and walks a char-table
      ;; with `chartab.scm`'s range reader, so it lives here with the
      ;; other describers.
      ;;
      ;; This is the static `describe_vector`'s char-table path
      ;; (`keymap.c:3147`): the walk is in two passes over the character
      ;; space - `MAX_5_BYTE_CHAR' and below, then the eight-bit range -
      ;; and each pass runs `char_table_ref_and_range`, which answers a
      ;; whole run of equal values at once. The vector path (`!CHAR_TABLE`)
      ;; has no counterpart here: this tree has no Lisp-visible plain
      ;; vectors as keymaps, only char-tables and keymap records.
      ;;--------------------------------------------------------------
      (let* ((describer (or (%help-arg rest 0) #f))
             (fun (or describer
                      (lambda (elt)
                        (insert (if (string? elt) elt (format "%S" elt))))))
             (stop (+ *max-5-byte-char* 1))
             (to (+ *max-char* 1)))
        (let loop ((i 0) (limit stop) (first #t))
          (cond
           ((>= i to) #f)
           (else
            (let* ((starting i)
                   (from-box (cons i #f))
                   (to-box (cons (- limit 1) #f))
                   (val (char-table-ref-and-range vector i from-box to-box))
                   (range-beg (car from-box))
                   (range-end (car to-box))
                   (definition (get-keyelt val #f)))
              (unless (or (not definition) (null? definition))
                (when first (insert "\n"))
                (insert (help--key-description-fontified (list starting)))
                (when (not (eqv? range-end starting))
                  (insert " .. ")
                  (insert (help--key-description-fontified (list range-end))))
                ;; `describe_vector_princ`: "Findent_to (16, 1)" then the
                ;; describer, then a newline.
                (indent-to 16)
                (fun definition)
                (insert "\n")
                (set! first #f))
              (let ((next (+ range-end 1)))
                (loop next
                      (if (= next limit) to limit)
                      first))))))
        ;; "If CHAR_TABLE_P && ! NILP (XCHAR_TABLE (vector)->defalt)".
        (let ((default (char-table-default vector)))
          (unless (or (not default) (null? default))
            (insert "default")
            (indent-to 16)
            (fun default)
            (insert "\n")))
        #f))

    (define (%help--menu-bar-prefix? prefix)
      ;; `help--describe-map-tree`'s "element that is for the menu bar":
      ;; a prefix whose first event is `menu-bar`.
      ;;--------------------------------------------------------------
      (and (vector? prefix)
           (>= (vector-length prefix) 1)
           (eq? (vector-ref prefix 0) 'menu-bar)))

    (define (help--describe-map-tree startmap . rest)
      ;; GNU Emacs's `help--describe-map-tree' (`help.el:1638`):
      ;; "Insert a description of the key bindings in STARTMAP. ...
      ;; PARTIAL omits certain uninteresting commands ... SHADOW is a
      ;; list of maps ... PREFIX ... TITLE ... NO-MENU ... TRANSL ...
      ;; ALWAYS-TITLE ... MENTION-SHADOW ... BUFFER."
      ;;--------------------------------------------------------------
      (let* ((partial (%help-arg rest 0))
             (shadow (%help-arg rest 1))
             (prefix (%help-arg rest 2))
             (title (%help-arg rest 3))
             (no-menu (%help-arg rest 4))
             (transl (%help-arg rest 5))
             (always-title (%help-arg rest 6))
             (mention-shadow (%help-arg rest 7))
             (buffer (%help-arg rest 8))
             (amaps (accessible-keymaps startmap prefix))
             (orig-maps
              (if no-menu
                  ;; "Delete from MAPS each element that is for the menu
                  ;; bar."
                  (let collect ((tail amaps) (result '()))
                    (cond ((null? tail) (reverse result))
                          ((%help--menu-bar-prefix? (car (car tail)))
                           (collect (cdr tail) result))
                          (else (collect (cdr tail) (cons (car tail) result)))))
                  amaps))
             (maps orig-maps)
             (print-title (or (pair? maps) always-title))
             (start-point (point)))
        ;; "Describe key bindings."
        (set! *help--keymaps-seen* '())
        (let loop ((maps maps))
          (unless (null? maps)
            (let* ((elt (car maps))
                   (elt-prefix (car elt))
                   (sub-shadows (lookup-key shadow elt-prefix #t)))
              (when (if (and (integer? sub-shadows) (>= sub-shadows 0))
                        (begin (set! sub-shadows #f) #t)
                        ;; "Describe this map iff ELT_PREFIX is bound to
                        ;; a keymap, since otherwise it completely
                        ;; shadows this map."
                        (or (keymapp sub-shadows)
                            (null? sub-shadows)
                            (not sub-shadows)
                            (and (pair? sub-shadows)
                                 (keymapp (car sub-shadows)))))
                ;; "Maps we have already listed in this loop shadow this
                ;; map."
                (let scan ((tail orig-maps))
                  (unless (eq? tail maps)
                    (when (equal? (car (car tail)) elt-prefix)
                      (set! sub-shadows
                            (cons (cdr (car tail)) sub-shadows)))
                    (scan (cdr tail))))
                (describe-map (cdr elt) elt-prefix transl partial
                              sub-shadows no-menu mention-shadow
                              buffer)))
            (loop (cdr maps))))
        ;; "Print title... unless the keymap was empty."
        (when (and print-title (not (= (point) start-point)))
          (save-excursion
            (goto-char start-point)
            (when (eolp)
              (delete-region (point) (+ (point) 1)))
            (insert
             (string-append
              (if title
                  (string-append title
                                 (if prefix
                                     (string-append
                                      " Starting With "
                                      (help--key-description-fontified prefix))
                                     "")
                                 ":\n")
                  "")
              "\nKey             Binding\n"
              (make-separator-line)))))
        #f))

    (define (describe-buffer-bindings buffer . rest)
      ;; GNU Emacs's `describe-buffer-bindings' (`keymap.c:2834'):
      ;; "Insert the list of all defined keys and their definitions. The
      ;; list is inserted in the current buffer, while the bindings are
      ;; looked up in BUFFER."
      ;;
      ;; **A placement departure**: the C has this in keymap.c, but its
      ;; whole body is calls to `help--describe-map-tree` plus the buffer
      ;; state each section shows, so it lives here beside that
      ;; function.
      ;;
      ;; **Not carried**: the keyboard-translate-table report (there is
      ;; no such table here) and the `key-translation-map` /
      ;; `input-decode-map` sections - the first is not ported, and the
      ;; second belongs to the *terminal* library, which no editor
      ;; library may import. `local-function-key-map` is an alist of
      ;; translations here (`*function-key-map*`), not a keymap, so it
      ;; has nothing `help--describe-map-tree` can walk.
      ;;--------------------------------------------------------------
      (let* ((prefix (%help-arg rest 0))
             (menus (%help-arg rest 1))
             (nomenu (not menus))
             (shadow '()))
        (define (section! title map partial transl always-title)
          (help--describe-map-tree map partial shadow prefix title nomenu
                                   transl always-title #f buffer)
          (set! shadow (cons map shadow)))
        ;; `*overriding-terminal-local-map*` is a plain variable here -
        ;; its comment says why (a kboard slot with no dynamic binding of
        ;; its own) - and `*overriding-local-map*` is a parameter.
        (let ((overriding *overriding-terminal-local-map*))
          (cond
           (overriding
            (section! "\f\nOverriding Bindings" overriding #t #f #f))
           ((*overriding-local-map*)
            (section! "\f\nOverriding Bindings" (*overriding-local-map*)
                      #t #f #f))
           (else
            ;; "Print the `keymap' property bindings."
            (let ((prop (get-local-map (buffer-pt buffer) buffer 'keymap)))
              (when prop
                (section! "\f\n`keymap' Property Bindings" prop #t #f #f)))
            ;; "Print the minor mode maps."
            (for-each
             (lambda (entry)
               (let ((mode (car entry))
                     (map (cdr entry)))
                 (when (and map (buffer-local-value buffer mode #f))
                   (section! (string-append "\f\n`"
                                            (symbol->string mode)
                                            "' Minor Mode Bindings")
                             map #t #f #f))))
             (*minor-mode-map-alist*))
            ;; "Print the (major mode) local map."
            (let ((map (get-local-map (buffer-pt buffer) buffer 'local-map)))
              (when map
                (if (eq? map (buffer-local-keymap buffer))
                    (section! (string-append
                               "\f\n`"
                               (symbol->string
                                (buffer-local-value buffer 'major-mode
                                                    'fundamental-mode))
                               "' Major Mode Bindings")
                              map #t #f #f)
                    (section! "\f\n`local-map' Property Bindings"
                              map #t #f #f)))))))
        (section! "\f\nGlobal Bindings" *default-keymap* #t #f #t)
        #f))

    (define-command (describe-bindings . rest)
      ;; GNU Emacs's `describe-bindings' (`help.el:849`): "Display a
      ;; buffer showing a list of all defined keys, and their
      ;; definitions. The keys are displayed in order of precedence."
      ;;--------------------------------------------------------------
      "Display a buffer showing a list of all defined keys, and their definitions.
The keys are displayed in order of precedence.

The optional argument PREFIX, if non-nil, should be a key sequence;
then we display only bindings that start with that prefix.
The optional argument BUFFER specifies which buffer's bindings
to display (default, the current buffer).  BUFFER can be a buffer
or a buffer name."
      (interactive)
      (let ((prefix (%help-arg rest 0))
            (buffer (%help-arg rest 1)))
        (unless buffer (set! buffer (current-buffer)))
        (help-setup-xref (list describe-bindings prefix buffer)
                         (called-interactively? describe-bindings))
        (with-help-window (help-buffer)
          (with-current-buffer (help-buffer)
            (describe-buffer-bindings buffer prefix)
            ;; `describe-bindings-outline` and its outline-mode setup
            ;; are not carried - this tree has no outline-mode - and
            ;; with them the hiding of the ^L section separators.
            #f))
        #f))

    (define-command (describe-prefix-bindings)
      "Describe the bindings of the prefix used to reach this command.
The prefix described consists of all but the last event
of the key sequence that ran this command."
      (interactive)
      (let* ((key (this-command-keys))
             (prefix
              (if (string? key)
                  (%substring key 0 (- (string-length key) 1))
                  (vector-copy key 0 (- (vector-length key) 1)))))
        (describe-bindings prefix)
        (with-current-buffer (help-buffer)
          (when (< (buffer-size) 10)
            (parameterize ((*inhibit-read-only* #t))
              (insert (format "No commands with a binding that start with %s."
                              (help--key-description-fontified prefix))))))))

    ;; `help-map` (`help.el:62`) and the keys this tree can back. Emacs
    ;; hangs it off `C-h` as a prefix map; this tree's lookup takes the
    ;; flat spellings, which is the standing departure `narrow-map` and
    ;; `mule-keymap` record. The rest of `help-map`'s entries name
    ;; commands this tree does not have yet; each belongs here when it
    ;; lands.
    (define help-map (make-sparse-keymap "Help"))
    (define-key help-map (kbd "b") describe-bindings)
    (define-key *default-keymap* (kbd "C-h b") describe-bindings)

    ;;----------------------------------------------------------------
    ;; `describe-key' and the analysis under it (`help.el:952-1188')
    ;;----------------------------------------------------------------

    (define *describe-function-1-function* (make-parameter #f))
    ;; ^ `describe-function-1' is `help-fns.el`'s and that library is
    ;; *above* this one, so `describe-key` reaches it through a seam -
    ;; Emacs reaches it the same way, through help-fns's autoload.
    ;; `help-fns.scm` installs it as it loads.

    (define (help--binding-undefined-p defn)
      ;; GNU Emacs's `help--binding-undefined-p' (`help.el:963`):
      ;; "A key's definition is undefined when it is nil, a number (the
      ;; `lookup-key' 'too long' answer) or `undefined' itself."
      ;;--------------------------------------------------------------
      (or (not defn) (integer? defn) (eq? defn undefined)))

    (define (help-key-description key untranslated)
      ;; GNU Emacs's `help-key-description' (`help.el:952`): the key's
      ;; description, and "(translated from ...)" when the untranslated
      ;; sequence differs.
      ;;
      ;; `char-to-name` - the branch that names a single translated
      ;; character - is not carried: it needs the Unicode name table
      ;; (`mule-cmds.el`).
      ;;--------------------------------------------------------------
      (let ((string (help--key-description-fontified key)))
        (if (or (not untranslated)
                (let ((u (keymap-index untranslated))
                      (k (keymap-index key)))
                  (and u k
                       (eqv? (car u) #\escape)
                       (not (eqv? (car k) #\escape)))))
            string
            (let ((otherstring (help--key-description-fontified untranslated)))
              (if (equal? string otherstring)
                  string
                  (format "%s (translated from %s)" string otherstring))))))

    (define (help--analyze-key key untranslated buffer)
      ;; GNU Emacs's `help--analyze-key' (`help.el:966`): "Get
      ;; information about KEY its corresponding UNTRANSLATED events.
      ;; Returns a list of the form (BRIEF-DESC DEFN EVENT MOUSE-MSG)."
      ;;
      ;; The C's surgery on the last event - a string event replaced by
      ;; "(any string)" so the user is not shown a pasted menu entry's
      ;; text - is not carried: this tree's menus have no such entries.
      ;;--------------------------------------------------------------
      (let* ((events (keymap-index key))
             (event (and (pair? events)
                         (if (and (symbol? (car events))
                                  (pair? (cdr events))
                                  (pair? (cadr events)))
                             ;; "Look at the second event when the first
                             ;; is a pseudo-event like `mode-line' or
                             ;; `left-fringe'."
                             (cadr events)
                             (car events))))
             (modifiers (if event (event-modifiers event) '()))
             (mouse-msg (if (or (memq 'click modifiers) (memq 'down modifiers)
                                (memq 'drag modifiers))
                            " at that spot"
                            ""))
             (click-pos (and event (event-end event)))
             (defn (if (or buffer (not (pair? click-pos)))
                       (key-binding key #t)
                       (save-excursion
                         (posn-set-point click-pos)
                         (key-binding key #t))))
             (key-desc (help-key-description key untranslated)))
        (list
         (if (help--binding-undefined-p defn)
             (format "%s%s is undefined" key-desc mouse-msg)
             (format "%s%s runs the command %s" key-desc mouse-msg
                     (help-fns-function-name defn)))
         defn event mouse-msg)))

    (define (help--filter-info-list info-list i)
      ;; GNU Emacs's `help--filter-info-list' (`help.el:1015`): "Drop
      ;; the undefined keys." Answers the last one when that leaves
      ;; nothing, so the caller still has something to report.
      ;;--------------------------------------------------------------
      (let ((kept (let loop ((rest info-list) (acc '()))
                    (cond ((null? rest) (reverse acc))
                          ((help--binding-undefined-p (list-ref (car rest) i))
                           (loop (cdr rest) acc))
                          (else (loop (cdr rest) (cons (car rest) acc)))))))
        (if (pair? kept) kept (list (car (reverse info-list))))))

    (define-command (describe-key key-list . rest)
      ;; GNU Emacs's `describe-key' (`help.el:1197`): "Display
      ;; documentation of the function invoked by KEY-LIST."
      ;;
      ;; KEY-LIST is a list of `(SEQ . RAW-SEQ)'. The interactive spec
      ;; reads one sequence with `read-key-sequence` - Emacs's
      ;; `help--read-key-sequence` also reads menus and mouse events
      ;; with the disabled ones enabled; that half is not carried.
      ;;--------------------------------------------------------------
      "Display documentation of the function invoked by KEY-LIST.
KEY-LIST can be any kind of a key sequence; it can include keyboard events,
mouse events, and/or menu events.  When calling from a program,
pass KEY-LIST as a list of elements (SEQ . RAW-SEQ) where SEQ is
a key-sequence and RAW-SEQ is its untranslated form.

BUFFER is the buffer in which to lookup those keys; it defaults to
the current buffer."
      (interactive (list (list (cons (read-key-sequence
                                     "Describe the following key, mouse click, or menu item: ")
                                     #f))))
      (let* ((buffer (or (%help-arg rest 0) (current-buffer)))
             (info-list
              (help--filter-info-list
               (map (lambda (x)
                      (let* ((seq (if (pair? x) (car x) x))
                             (raw (if (pair? x) (cdr x) #f))
                             (analysis (help--analyze-key seq raw buffer)))
                        (list seq (list-ref analysis 0) (list-ref analysis 1) #f)))
                    key-list)
               2)))
        (help-setup-xref (list describe-key key-list buffer)
                         (called-interactively? describe-key))
        (if (and (<= (length info-list) 1)
                 (help--binding-undefined-p (list-ref (car info-list) 2)))
            (message "%s" (list-ref (car info-list) 1))
            (with-help-window (help-buffer)
              (when (> (length info-list) 1)
                (insert "There were several key-sequences:\n\n")
                (let loop ((rest info-list))
                  (unless (null? rest)
                    (insert "  ")
                    (insert (list-ref (car rest) 1))
                    (insert "\n")
                    (loop (cdr rest))))
                (insert "\n\nThey're all described below.\n"))
              (for-each
               (lambda (info)
                 (let ((brief-desc (list-ref info 1))
                       (defn (list-ref info 2)))
                   (when defn
                     (when (> (length info-list) 1)
                       (with-current-buffer (help-buffer)
                         (insert (make-separator-line))))
                     (insert brief-desc)
                     (insert ", which is ")
                     ((*describe-function-1-function*) defn))))
               info-list)
              #f))
        #f))

    (define-key help-map (kbd "k") describe-key)
    (define-key *default-keymap* (kbd "C-h k") describe-key)

    (define-command (describe-key-briefly key-list insert-flag . rest)
      ;; GNU Emacs's `describe-key-briefly' (`help.el:1029'): "Print the
      ;; name of the functions KEY-LIST invokes."
      ;;
      ;; The prompt is `help--read-key-sequence`'s own sentence, which
      ;; `describe-key` uses too; the C's mouse-movement filtering is
      ;; not carried (there are no mouse-movement events without
      ;; `track-mouse`, and the read never returns one).
      ;;--------------------------------------------------------------
      "Print the name of the functions KEY-LIST invokes.
KEY-LIST is a list of pairs (SEQ . RAW-SEQ) of key sequences, where
RAW-SEQ is the untranslated form of the key sequence SEQ.
If INSERT (the prefix arg) is non-nil, insert the message in the buffer."
      (interactive (list (list (cons (read-key-sequence
                                      "Describe the following key, mouse click, or menu item: ")
                                     #f))
                         (current-prefix-arg)))
      ;; **The C's INSERT is `insert-flag` here**: a parameter named
      ;; `insert` would shadow `editfns.scm`'s `insert` in this Lisp-1,
      ;; which is the same renaming `minibuffer-message`'s TEXT took.
      (let ((buffer (%help-arg rest 0)))
        (with-current-buffer (if buffer buffer (current-buffer))
          (let* ((info-list (map (lambda (kr)
                                   (help--analyze-key (car kr) (cdr kr) buffer))
                                 key-list))
                 (msg (string-join
                       (map car (help--filter-info-list info-list 1))
                       "\n")))
            (if insert-flag (insert msg) (message "%s" msg))
            #f))))

    (define-command (where-is definition insert-flag)
      ;; GNU Emacs's `where-is' (`help.el:897'): "Print message listing
      ;; key sequences that invoke the command DEFINITION."
      ;;
      ;; **The alias scan is not carried**: Emacs walks the obarray for
      ;; symbols whose function is DEFINITION's; there is no obarray
      ;; here, and the command table's second names share the same
      ;; record - the day an alias list is exposed this loop comes back.
      ;; The remapping sentence is carried, through
      ;; `command-remapping`.
      ;;--------------------------------------------------------------
      "Print message listing key sequences that invoke the command DEFINITION.
Argument is a command definition, usually a symbol with a function definition.
If INSERT (the prefix arg) is non-nil, insert the message in the buffer."
      (interactive (list (read-command "Where is command: ") (current-prefix-arg)))
      (unless definition (error "No command"))
      (let* ((remapped (and (symbol? definition)
                            (command-remapping definition)))
             (keys (where-is-internal (or remapped definition)
                                      (*overriding-local-map*) #f #f #f))
             (keys-string (string-join
                           (map help--key-description-fontified (or keys '()))
                           ", "))
             (string
              (cond
               ((> (length (or keys '())) 0)
                (if remapped
                    (format "%s is remapped to %s, which is on %s"
                            definition remapped keys-string)
                    (format "%s (%s)" definition keys-string)))
               (else
                (format "M-x %s RET" definition)))))
        (if insert-flag (insert string) (message "%s" string))
        #f))

    (define-key help-map (kbd "c") describe-key-briefly)
    (define-key *default-keymap* (kbd "C-h c") describe-key-briefly)
    (define-key help-map (kbd "w") where-is)
    (define-key *default-keymap* (kbd "C-h w") where-is)


    ;;----------------------------------------------------------------
    ;; Help for help - `help-macro.el`'s `help--help-screen`, and
    ;; `help.el`'s `help-for-help` (`:400') with its option table
    ;;----------------------------------------------------------------
    ;;
    ;; **A placement departure**: `make-help-screen` and its two options
    ;; are `help-macro.scm`'s as in Emacs, but the screen
    ;; (`help--help-screen`) is here, because it calls this library's
    ;; `substitute-command-keys` and `help--key-description-fontified`,
    ;; and a static import graph cannot have `help-macro.scm` below
    ;; `help.scm` while `help.scm` imports its macro from it. The macro
    ;; reaches this function through `*help--help-screen-function*`,
    ;; which this library installs at load - Emacs gets the same
    ;; indirection from its one obarray at run time.
    ;;
    ;; **The help-map entries are split across two libraries** - another
    ;; consequence of having no obarray: `b`, `c`, `?` and `q` are bound
    ;; here, where their commands live, and `f`, `v`, `m`, `o`, `s` in
    ;; `help-fns.scm`, where those commands live. Emacs binds them all in
    ;; `help.el`'s `help-map` because every name is in one obarray.

    (define help-for-help-buffer-name " *Metahelp*")
    ;; ^ `help.el:361`.

    (define %help-metahelp-scroll-up-events
      ;; `(?\C-v ?\s next end)' in `help--help-screen`'s `cond`.
      (list (vector-ref (kbd "C-v") 0) (vector-ref (kbd "SPC") 0)
            'next 'end))
    (define %help-metahelp-scroll-down-events
      ;; `(?\177 ?\M-v ?\S-\s deletechar backspace prior home)'.
      (list (vector-ref (kbd "DEL") 0) (vector-ref (kbd "M-v") 0)
            (vector-ref (kbd "S-SPC") 0)
            'deletechar 'backspace 'prior 'home))

    (define (help--help-screen help-line help-text helped-map buffer-name)
      ;; GNU Emacs's `help--help-screen` (`help-macro.el:105').
      ;;
      ;; **The departures, each named**:
      ;; `iconify-frame`, `handle-switch-frame` and
      ;; `frame-toggle-on-screen-keyboard` are not ported (neither front
      ;; end has frames that iconify or an on-screen keyboard);
      ;; `vertical-scroll-bar` is carried in the key list and never
      ;; arises (no scroll bars); the C's `[t] -> undefined` binding is
      ;; not needed, because an unbound key is already undefined here -
      ;; `lookup-key` answers #f and the else branch reports it; the
      ;; scroll keys call `scroll-up-command`/`scroll-down-command` where
      ;; the C calls the `scroll-up`/`scroll-down` primitives
      ;; (`scroll_command`, `window.c:6975`, is not ported). An unbound
      ;; option messages and then rings, as `help-macro.el:234` does.
      ;;--------------------------------------------------------------
      (let ((line-prompt (substitute-command-keys help-line)))
        (when (*three-step-help*)
          (message "%s" line-prompt))
        (let* ((help-screen help-text)
               (local-map (make-sparse-keymap))
               (config #f)
               (key #f)
               (char #f))
          ;; "If HELP-TEXT contains the sequence `%THIS-KEY%', that is
          ;; replaced with the key sequence that invoked FNAME."
          (when (string-match "%THIS-KEY%" help-screen)
            (let* ((keys (*this-command-keys*))
                   (prefix (if (and (vector? keys)
                                    (> (vector-length keys) 1))
                               (vector-copy keys 0 (- (vector-length keys) 1))
                               keys))
                   (at (match-beginning 0)))
              (set! help-screen
                    (string-append (substring help-screen 0 at)
                                   (help--key-description-fontified prefix)
                                   (substring help-screen (match-end 0))))))
          ;; The C's `unwind-protect` is `dynamic-wind` here - the same
          ;; shape `save-excursion` and `save-restriction` use. (The
          ;; `unwind-protect` spelling compiles with only a warning and
          ;; then is *unbound at run time* in a library: measured.)
          (dynamic-wind
              (lambda () #f)
              (lambda ()
                (begin
                ;; "`(setcdr local-map helped-map)'": the option
                ;; characters resolve through `helped-map` - which this
                ;; tree's lookup reaches as a keymap *parent*.
                (set-keymap-parent local-map helped-map)
                (if (*three-step-help*)
                    ;; The middle step: read one key through the map.
                    (begin
                      (set! key
                            (parameterize ((*overriding-local-map* local-map))
                              (read-key-sequence-vector #f)))
                      (set! char (vector-ref key 0)))
                    (set! char (char->integer #\?)))
                (when (or (eqv? char (char->integer #\?))
                          (eqv? char help-char)
                          (and (memv char help-event-list) #t))
                  (set! config (current-window-configuration))
                  ;; `(pop-to-buffer (or buffer-name " *Metahelp*") nil
                  ;; t)'.
                  (pop-to-buffer (or buffer-name help-for-help-buffer-name)
                                 #f #t)
                  (parameterize ((*inhibit-read-only* #t))
                    (erase-buffer)
                    (insert (substitute-command-keys help-screen)))
                  (when (*help-mode-function*) ((*help-mode-function*)))
                  (when (*help-for-help-use-variable-pitch*)
                    (variable-pitch-mode))
                  (goto-char (point-min))
                  (let ((scroll-keys
                         (append
                          help-event-list
                          (cons help-char
                                (append
                                 (list (char->integer #\?))
                                 %help-metahelp-scroll-up-events
                                 %help-metahelp-scroll-down-events
                                 '(deletechar backspace vertical-scroll-bar
                                              home end next prior up down))))))
                    (let loop ()
                      (when (and (memv char scroll-keys) #t)
                        ;; "If this is a scroll bar command, just run
                        ;; it." - and the rest of the C's `cond': a page
                        ;; for the page keys, one line for the arrows.
                        (cond ((memv char %help-metahelp-scroll-up-events)
                               (scroll-up-command #f))
                              ((memv char %help-metahelp-scroll-down-events)
                               (scroll-down-command #f))
                              ((memv char '(down)) (scroll-up-command 1))
                              ((memv char '(up)) (scroll-down-command 1)))
                        ;; `(let ((cursor-in-echo-area t)
                        ;; (overriding-local-map local-map)) ...)'
                        (parameterize ((*cursor-in-echo-area* #t)
                                       (*overriding-local-map* local-map))
                          (set! key
                                (read-key-sequence-vector
                                 (format "Type one of listed options%s: "
                                         (if (pos-visible-in-window-p
                                              (point-max))
                                             ""
                                             (string-append
                                              ", or "
                                              (help--key-description-fontified
                                               (kbd "<PageDown>"))
                                              "/"
                                              (help--key-description-fontified
                                               (kbd "<PageUp>"))
                                              "/"
                                              (help--key-description-fontified
                                               (kbd "SPC"))
                                              "/"
                                              (help--key-description-fontified
                                               (kbd "DEL"))
                                              " to scroll")))))
                        (set! char (vector-ref key 0))
                        (loop))))))
                ;; "We don't need the prompt any more."
                (message "")
                ;; "Mouse clicks are not part of the help feature, so
                ;; reexecute them in the standard environment."
                (if (not (or (integer? char) (symbol? char)))
                    (begin
                      (*unread-command-events*
                       (cons char (*unread-command-events*)))
                      (set! config #f))
                    (let ((defn (lookup-key local-map key)))
                      (if defn
                          (begin
                            (when config
                              (set-window-configuration config)
                              (set! config #f))
                            (call-interactively defn))
                          (unless (equal? (key-description key) "C-g")
                            (message
                             (substitute-command-keys
                              (format "No help command is bound to `%s'"
                                      (key-description key))))
                            (ding)))))))
              (lambda () (when config (set-window-configuration config)))))))

    (*help--help-screen-function* help--help-screen)

    (define-command (help-quit)
      "Just exit from the Help command's command loop."
      (interactive)
      #f)
    ;; ^ `help.el:286'.

    (define (help--for-help-make-commands commands)
      ;; GNU Emacs's `help--for-help-make-commands' (`help.el:365'):
      ;; "Create commands for `help-for-help' screen from COMMANDS."
      ;;
      ;; Each entry is `(NAME DESCRIPTION)' or the empty string for a
      ;; blank line. NAME is a command - written `\[NAME]', which
      ;; `substitute-command-keys` turns into its key - or a key itself,
      ;; which is propertized as one; the table this tree carries has
      ;; the first kind only.
      ;;--------------------------------------------------------------
      (let loop ((rest commands) (acc '()))
        (cond
         ((null? rest) (string-join (reverse acc) "\n"))
         ((pair? (car rest))
          (let* ((name (car (car rest)))
                 (desc (cadr (car rest)))
                 (shown (if (string-match "\\`C-\\w+\\'" name)
                            (propertize name 'face 'help-key-binding)
                            (string-append "\\[" name "]"))))
            (loop (cdr rest)
                  (cons (string-append
                         "   " shown " "
                         (propertize "\t" 'display '(space :align-to 8))
                         desc)
                        acc))))
         (else (loop (cdr rest) (cons "" acc))))))

    (define (help--for-help-make-sections sections)
      ;; GNU Emacs's `help--for-help-make-sections' (`help.el:384').
      ;;--------------------------------------------------------------
      (let loop ((rest sections) (acc '()))
        (if (null? rest)
            (string-join (reverse acc) "\n")
            (let ((section (car rest)))
              (loop (cdr rest)
                    (cons (string-append
                           "\n\n"
                           (propertize (car section) 'face 'help-for-help-header)
                           "\n\n"
                           (help--for-help-make-commands (cdr section)))
                          acc))))))

    (define %help-for-help-sections
      ;; `help-for-help`'s table (`help.el:405-472'), **less every entry
      ;; whose command this tree does not have**, and with the help line
      ;; trimmed to match. Not carried, with what each waits for:
      ;; `apropos-command`/`apropos-documentation` (apropos.el),
      ;; `describe-command`, `help-find-source` (Commands, Keys and
      ;; Functions); the whole Manuals section - `info`, the
      ;; `Info-goto-emacs-*` pair, `info-lookup-symbol` (info.el, which
      ;; is a project of its own); `view-external-packages`,
      ;; `finder-by-keyword`, `describe-package`, `help-with-tutorial`,
      ;; `help-quick-toggle`, `view-echo-area-messages`, `view-lossage`,
      ;; `display-local-help` (Other Help Commands); the whole
      ;; Miscellaneous section (`about-emacs`, the `view-emacs-*`
      ;; family); and `describe-input-method`,
      ;; `describe-language-environment`, `view-hello-file`
      ;; (Internationalization).
      '(("Commands, Keys and Functions"
         ("describe-mode"
          "Show help for current major and minor modes and their commands")
         ("describe-bindings" "Show all key bindings")
         ("describe-key" "Show help for key")
         ("describe-key-briefly" "Show help for key briefly")
         ("where-is" "Show which key runs a specific command")
         ""
         ("describe-function" "Show help for function")
         ("describe-variable" "Show help for variable")
         ("describe-symbol" "Show help for function or variable"))
        ("Internationalization and Coding Systems"
         ("describe-syntax" "Show current syntax table"))))

    (make-help-screen help-for-help
      "Type a help option: [bcfkmoqsvw] or ?"
      (string-append
       "(Type "
       (help--key-description-fontified (kbd "<PageDown>"))
       " or "
       (help--key-description-fontified (kbd "<PageUp>"))
       " to scroll, "
       (help--key-description-fontified (kbd "C-s"))
       " to search, or \\[help-quit] to exit.)"
       (help--for-help-make-sections %help-for-help-sections)
       "\n")
      help-map
      help-for-help-buffer-name)

    ;; "Keymap for characters following the Help key." `help.el:62`.
    ;; The other option characters are already bound in this map, where
    ;; their commands were defined (`b`, `c`, `k` and `w` in this file
    ;; and `f`, `v`, `m`, `o` and `s` in `help-fns.scm`); these two are
    ;; help-for-help's own.
    (define-key help-map (kbd "q") help-quit)
    (define-key help-map (kbd "?") help-for-help)

    ;; `help-map`'s own entries for C-h C-h, `<help>` and `<f1>`
    ;; (`help.el:62-66') are the flat keys here - the standing departure
    ;; `narrow-map` and `mule-keymap` record.
    (define-key *default-keymap* (kbd "C-h ?") help-for-help)
    (define-key *default-keymap* (kbd "C-h C-h") help-for-help)

    ;; `help_echo_substitute_command_keys` (`keyboard.c:2219') runs
    ;; `substitute-command-keys` over a `help-echo` or menu `:help`
    ;; string - "unless its first character has a non-nil
    ;; `help-echo-inhibit-substitution' property". That test needs a
    ;; string text property, which only `textprop.scm` has, and
    ;; `keyboard.scm` is below it, so the whole function is the seam's
    ;; value and is installed here.
    (*help-echo-substitute-function*
     (lambda (help)
       (if (and (string? help)
                (> (string-length help) 0)
                (get-text-property 0 'help-echo-inhibit-substitution help))
           help
           (substitute-command-keys help))))


    ;; `print_error_message` (`print.c:1085') runs `substitute-command-keys`
    ;; safely over a non-error condition's `error-message` property.  The
    ;; seam is here because `(schemacs errors)` is below this library.
    (*substitute-command-keys-function* substitute-command-keys)

))
