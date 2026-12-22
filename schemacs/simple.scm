(define-library (schemacs simple)
  ;; This library mirrors GNU Emacs's `simple.el' - the basic editing
  ;; commands and the machinery they need: point motion, insertion and
  ;; deletion, the kill ring and word motion, undo, and the prefix
  ;; argument. In Emacs they are one file, and they call each other
  ;; (`kill-line' into the kill ring, `kill-region' into `kill-new'), so
  ;; they are one library here too.
  ;;
  ;; What is *not* here yet, though it is simple.el's: the kill ring's
  ;; commands (`kill-region', M-w, M-y) and the rest of the region
  ;; commands, the quit signal that `keyboard-quit' raises - which belongs
  ;; to the command loop's error reporting - and the two file-visiting
  ;; commands, which are files.el's in the end.
  ;;
  ;; See LAYOUT-PLAN.txt for the rule this library is a step of.

  (import
 (only (schemacs undo) undo-insertion-entry? undo-deletion-entry? undo-modified-entry? text-editor-undo-boundary! *undo-limit*)
    (scheme base)
    (scheme char)
    (scheme case-lambda)
    ;; `format' fills in `what-cursor-position''s message - Guile's,
    ;; which `(scheme base)' does not have.
    (only (guile) cadddr format hashq-ref hashq-set! logand
          make-weak-key-hash-table)
    ;; `eval-region' reads the region with the runtime's reader and runs
    ;; it with the runtime's evaluator, as `eval-expression' does.
    (only (scheme read) read)
    (scheme eval)
    (only (scheme write) write)
    (only (guile) current-module)
    ;; `caddr' is `(scheme cxr)'s, and `push-mark' takes Emacs's three
    ;; optional arguments.
    (only (scheme cxr) caddr cdddr cddddr)
    ;; The prefix echo is a timer rather than a time now - Emacs waits
    ;; `echo-keystrokes' out in `read_char' and this tree arms a one-shot
    ;; timer for it, which is the same facility a message's timeout uses.
    (only (schemacs core timer) cancel-timer run-at-time)
    (prefix (schemacs keymap) km:)
    ;; `define-derived-mode' is `derived.el''s, and `special-mode' below
    ;; is defined with it.
    (only (schemacs core derived) define-derived-mode)
    ;; the markers, from marker.c's own library
    (only (schemacs marker) copy-marker marker-position markerp set-marker)
    ;; `make-buffer-string` is `editfns.c:1561`'s and is
    ;; `intervals.scm`'s - it must live below `search.scm`, which
    ;; calls it and cannot import `editfns.scm` (2026-10-13).
    (only (schemacs intervals) make-buffer-string get put)
    
    ;; `visited-file-modtime' is `fileio.c`'s, and the `(t . TIME)' undo
    ;; branch below is what reads it - the same questions asked of the
    ;; same buffer, and `simple.el' is above both.
    (only (schemacs fileio) visited-file-modtime)
    (only (schemacs filelock) unlock-buffer)
    (only (schemacs timefns) time-equal-p)
    (only (schemacs frame)
         *current-frame* *echo-area-buffer* display-selections-p
         window-live-p
         ;; `make-separator-line` asks `(display-graphic-p)`, and its
         ;; terminal branch pads to `(window-width)` - which here is
         ;; `window-body-width`, the frame's *function*; the record's
         ;; `window-width` slot accessor is not it.
         display-graphic-p window-body-width frame-char-height
         set-message!
         frame-keymap-state
         selected-window set!frame-keymap-state
         set!frame-message window-body-height
         ;; a screen line is the display's - see `*window-scroll-function*`
         *window-scroll-function*
         window-buffer window-list window-width window-point
         window-parameter set-window-parameter window-minibuffer-p
         recenter
         %window-hscroll %window-start set-window-start!)
    ;; The kill ring's window-system half: the cut and paste functions
    ;; are simple.el's `interprogram-*-function' variables' defaults,
    ;; and `deactivate-mark' sets PRIMARY through the low-level
    ;; `gui-set-selection' and asks the ownership questions.
    (only (schemacs select)
         gui-select-text gui-selection-value gui-set-selection
         gui-backend-selection-owner-p gui-backend-selection-exists-p
         *saved-region-selection*)
    ;; `make-separator-line`'s `(display-supports-face-attributes-p
    ;; '(:underline t))` - the terminal branch decision, `simple.el`'s
    ;; own call.
    (only (schemacs faces)
          display-supports-face-attributes-p defface)
    ;; `toggle-truncate-lines' resets the `hscroll' of every window
    ;; showing the buffer, which is `set-window-hscroll''s
    ;; `quit-window' is what `special-mode-map''s `q' is.
    (only (schemacs window) quit-window set-window-hscroll!
         get-buffer-window save-selected-window quit-restore-window
         *display-buffer-overriding-action*)
    (only (schemacs subr) suppress-keymap ignore)
    (only (schemacs command)
         current-prefix-arg uarg->integer prefix-numeric-value
         define-command *last-command-event*
         ;; `keyboard-quit` signals `quit` and clears the flag the SIGINT
         ;; handler set - both of them live down there for this reason.
         signal-quit *quit-flag* *inhibit-quit*)
    ;; The buffer-local store, for `mark-ring' - which is the buffer's
    ;; own - and the variables that come from the libraries Emacs
    ;; declares them in: `mark-active' and `transient-mark-mode-value' are
    ;; `buffer.c''s, `mark-even-if-inactive' is `callint.c''s,
    ;; `region-beginning' and `region-end' are `editfns.c''s, and
    ;; `add-to-history' is `subr.el''s.
    (only (schemacs buffer) buffer-overwrite-mode set!buffer-overwrite-mode
          ;; `read-only-mode`'s `:variable buffer-read-only`, and the
          ;; mode-class test its view-read-only branch makes.
          buffer-read-only? set!buffer-read-only major-mode
          barf-if-buffer-read-only
          get-buffer get-buffer-create buffer-list buffer-name set-buffer
          with-current-buffer set-buffer-modified-p
          *show-trailing-whitespace*
          buffer-local-value buffer-truncate-lines current-buffer hook-value
          call-with-buffer-local
          mark-active
          next-overlay-change previous-overlay-change overlay-recenter
          local-variable-p
          set!buffer-truncate-lines set!mark-active
          set-buffer-local-value! transient-mark-mode-value kill-local-variable
          kill-all-local-variables
          ;; the *global* value, which is what `kill-local-variable'
          ;; falls back to
          *transient-mark-mode*
          ;; `FETCH_CHAR` (`buffer.h`) - the raw read of a named
          ;; buffer. It has no Lisp name, and it was the engine's
          ;; until 2026-10-13.
          fetch-char set-point buffer-pt buffer-beg buffer-z buffer-read-only? set!buffer-read-only set!text-editor-undo-list text-editor-undo-list
          ;; `next-error-message-highlight`'s overlay over the current
          ;; error line.
          make-overlay delete-overlay overlay-put
          ;; the region-highlight overlay's own reads and moves
          move-overlay overlayp overlay-get overlay-start overlay-end
          overlay-buffer)
    (only (schemacs command)
          *mark-even-if-inactive*
          ;; The seams the interactive argument codes read; installed at
          ;; the end of the region section below, where the functions
          ;; they carry are defined.
          *check-mark-function* *region-beginning-function*
          *region-end-function* *use-region-p-function*)
    (only (schemacs callproc)
          ;; `call-process-shell-command` is `subr.el`'s, placed in
          ;; `callproc.scm` because that is where `call-process` is;
          ;; its two settings are simple.el's and are re-exported below.
          call-process-shell-command shell-file-name shell-command-switch)
    (only (schemacs print) *standard-output* prin1 print print-object-to-string)
    (only (schemacs editfns)
          with-output-to-string *standard-output*
          bobp bolp buffer-size buffer-substring delete-and-extract-region delete-region eobp
          ;; `make-separator-line` builds its string with `propertize`
          ;; and pads with `insert-char`.
          propertize insert-char
          eolp following-char forward-line insert insert-and-inherit
          line-beginning-position
          line-end-position goto-char mark-marker message point point-max
          point-marker
          preceding-char region-beginning region-end save-excursion
          ;; `backward-delete-char-untabify`'s hungry/all branch bounds
          ;; its skip with it (`editfns.c`'s `constrain-to-field`).
          constrain-to-field
          text-editor-cursor-column text-editor-get-end-of-line
          text-editor-get-start-of-line
          ;; `count-lines` narrows to its range and counts inside it -
          ;; the narrowing is `editfns.c`'s, and `save-restriction` is
          ;; what puts the old bounds back.
          narrow-to-region point-min save-restriction widen
          *inhibit-field-text-motion*)
    ;; The line movement's screen geometry: `vertical-motion` is
    ;; `indent.c`'s and lives in `indent.c`'s library since 2026-11-07,
    ;; with the row walk under it. `current-column` and `move-to-column`
    ;; are the same file's, and `line-move-finish` needs them.
    (only (schemacs indentc)
          current-column move-to-column vertical-motion
          window-line-slices-at %row-of-position line-texts-column
          buffer-line-texts-at)
    ;; The line options are `defcustom's in Emacs, so a user can set them
    ;; through Customize as well as by name.
    (only (schemacs custom) define-custom)
    ;; `backward-delete-char-untabify`'s loop: Elisp's `while` answers nil.
    (only (schemacs core syntax-macros) while-e)
    ;; The `setf` places for the `decode-time` structure: Emacs's
    ;; `cl-defstruct` declares them, and the registration is this
    ;; tree's (`gv.scm`'s header explains why it is a run-time table).
    (only (schemacs core gv) gv-define-simple-setter)
    ;; `count-lines` is a walk of `re-search-forward` matches, wrapped in
    ;; `save-match-data` as its C counterpart's walk is wrapped by the
    ;; Lisp.
    (only (schemacs search) looking-at re-search-forward save-match-data
          match-beginning)
    ;; `line-number-at-pos` is `fns.c`'s (`fns.scm`), which is below this
    ;; library - `count-lines` asks it at `point-max`; `%assq` is the
    ;; same file's, under the `%` because Guile's core `assq` cannot be
    ;; shadowed and the two differ on a non-cons element (see `fns.scm`).
    (only (schemacs fns) line-number-at-pos %assq delete)
    (only (schemacs insdel)
          *before-change-functions* *after-change-functions*
          *inhibit-modification-hooks*)
    (only (schemacs syntax) syntax-ppss-flush-cache
          skip-chars-forward skip-chars-backward
          skip-syntax-forward backward-prefix-chars
          forward-word word-char? forward-word-position backward-word-position
          word-run-end word-run-start)
    ;; `newline-and-indent` calls `indent-according-to-mode`, `indent.el`'s;
    ;; `simple.scm` is above `indent.scm`, and the one call the other way -
    ;; `tab-to-tab-stop`'s `delete-horizontal-space` - goes through a seam,
    ;; which this library fills at load (the end of the file).
    (only (schemacs indent)
          ;; `back-to-indentation` is `simple.el`'s and moved *down* into
          ;; `indent.scm`, where `current-left-margin` can reach it; this
          ;; library re-exports it so every caller and `M-x` still find it
          ;; here.
          back-to-indentation
          indent-according-to-mode indent-for-tab-command
          *delete-horizontal-space-function*
          ;; `indent-for-tab-command` asks `simple.el`'s `use-region-p` and
          ;; the command loop's `this-command`/`last-command`, which live
          ;; in this library because `indent.scm` is below it.
          *this-command-function* *last-command-function*
          ;; `newline`'s post-processing indents the new line to the
          ;; margin (`indent.el:70`) and measures the margin it deletes
          ;; from a blank line.
          move-to-left-margin current-left-margin)
    ;; `transpose-chars' reads the `read-only' property of the character
    ;; before point, which is `textprop.c`'s - Emacs's own test, added
    ;; with the `text-editor-move-cursor' removal 2026-10-13.
    ;; `set-hard-newline-properties` writes the `hard` property, added
    ;; with `newline`'s hard-newline half. `get-char-property` is what
    ;; `count-lines`' ignore-invisible-lines branch asks about the
    ;; newline it just matched (`textprop.c:681`).
    (only (schemacs textprop)
          get-char-property get-text-property text-prop-means-invisible
          invisible-p next-single-property-change
          previous-single-property-change
          next-char-property-change previous-char-property-change
          put-text-property)
    ;; `casify-region` is `casefiddle.c`'s, and `upcase-region` and
    ;; `downcase-region` - which read the region and so cannot live in
    ;; `casefiddle.scm` - are defined in this file and call it.
    (only (schemacs casefiddle) casify-region)
    ;; `cmds.c`'s: `internal-self-insert', which is where overwrite mode
    ;; lives, and the command cluster that used to be written out here -
    ;; `self-insert-command' and its neighbours are that file's, and the
    ;; `forward-char', `backward-char', `beginning-of-line', `end-of-line'
    ;; and `delete-char' below are re-exported so every importer of this
    ;; library keeps finding them.
    (only (schemacs cmds)
          backward-char beginning-of-line delete-char end-of-line
          forward-char self-insert-command
          self-insert-tab
          ;; `newline` puts its post-processing on this hook, first.
          *post-self-insert-hook*)
    ;; `define-minor-mode' is `easy-mmode.el`'s, and it is what builds
    ;; `overwrite-mode' and `binary-overwrite-mode' below.
    (only (schemacs core easy-mmode) define-minor-mode)
    ;; what the code it generates calls, and `undo-more`'s and
    ;; `cancel-change-group`'s `last`
    (only (schemacs subr) add-minor-mode run-hooks run-mode-hooks
          user-error last delete-dups delq)
    ;; `kbd' is how the bindings below name their keys, as
    ;; `(define-key global-map (kbd "C-/") ...)' would in Emacs.
    (only (schemacs subr)
          add-to-history event-convert-list kbd nth nthcdr)
    ;; `history-delete-duplicates` is `minibuf.c`'s variable, and
    ;; `push-mark` binds it - Emacs's own line, for the mark ring only.
    (only (schemacs minibuf) *history-delete-duplicates*)
    ;; `define-key' and the global map, which this library fills with the
    ;; bindings for the commands it defines - as simple.el does with
    ;; `(define-key global-map ...)'.
    (only (schemacs keymap)
         define-key
         single-key-description
         *default-keymap*)
    )

  (export
   messages-buffer messages-buffer-mode
   decoded-time-second decoded-time-minute decoded-time-hour
   decoded-time-day decoded-time-month decoded-time-year
   decoded-time-weekday decoded-time-dst decoded-time-zone
   string-empty-p
   *process-file-side-effects* *process-file-return-signal-string*
   fundamental-mode
   special-mode special-mode-hook special-mode-map
   ;; `casefiddle.c`'s two region commands, defined here because they
   ;; read the region - see the note at their definitions.
   upcase-region downcase-region capitalize-region upcase-initials-region
   %blank-line? *amalgamating-count% *amalgamating-undo-limit*
   undo--last-change-was-undo-p undo-equiv-table *last-command* *this-command*
   *real-this-command* *real-last-command* *this-original-command*
   *temporary-goal-column* *non-essential* *prefix-command-preserve-state-hook*
   prefix-command-update prefix-command-preserve-state
   *kill-do-not-save-duplicates* *kill-read-only-ok*
   *kill-ring* *kill-ring-max* *kill-ring-yank-pointer*
   *interprogram-cut-function* *interprogram-paste-function*
   *select-active-regions* *yank-pop-change-selection*
   *pending-undo-list* undo-more buffer-disable-undo buffer-enable-undo
   prepare-change-group activate-change-group accept-change-group
   cancel-change-group atomic-change-group
   *prefix-cu* *prefix-digits* *prefix-negative*
   amalgamating-command? backward-char backward-delete-char
   *backward-delete-char-untabify-method* backward-delete-char-untabify
   backward-kill-word backward-word backward-word-position
   beginning-of-buffer beginning-of-line clear-prefix! delete-char
   end-of-buffer end-of-line exchange-point-and-mark forward-char
   *buffer-quit-function* forward-word forward-word-position
   keyboard-quit kill-line
   kill-whole-line forward-visible-line end-of-visible-line
   copy-region-as-kill current-kill kill-append
   kill-new kill-range kill-region kill-ring-save kill-word next-line
   pending-uarg yank-pop
   ;; Emacs's `newline' clashes with `(scheme base)'s output procedure,
   ;; so the command is named `insert-newline' here; see below.
   insert-newline
   newline-and-indent
   *self-insert-uses-region-functions*
   ;; The three options `newline' reads. `*paragraphs.el*`'s two are
   ;; here because this file's `newline' is their lowest reader;
   ;; `paragraphs.scm` and `fill.scm` import and re-export them.
   *inhibit-auto-fill* *page-delimiter* page-delimiter set!page-delimiter
   *use-hard-newlines*
   *next-line-add-newlines*
   hard-newline set-hard-newline-properties
   rfc822-goto-eoh
   back-to-indentation forward-to-indentation
   place-undo-boundary! previous-line read-only-mode read-only-mode-hook
   ;; `bindings.el`'s arrow-key commands (there is no `bindings.sld`
   ;; here; the arrows are bound in this file).
   right-char left-char
   ;; GNU Emacs's `line-move' and the three variables it reads
   ;; (`simple.el:7811-7866'). `next-line' and `previous-line' are
   ;; `line-move' with a sign, as they are in Emacs.
   line-move line-move-1 line-move-visual move-beginning-of-line
   *line-move-visual* *line-move-ignore-invisible* *goal-column* *track-eol*
   widen-automatically
   ;; completion.el's - `simple.el`'s `completion-auto-wrap`
   *completion-auto-wrap*
   ;; Visual Line mode (`simple.el:8580-8785') and the commands its map
   ;; remaps to.
   visual-line-mode visual-line-mode-map *visual-line-fringe-indicators*
   toggle-truncate-lines
   *blink-matching-paren*
   default-font-height
   turn-on-visual-line-mode
   beginning-of-visual-line end-of-visual-line kill-visual-line
   next-logical-line previous-logical-line
   set-goal-column
   scroll-down-command scroll-up-command *next-screen-context-lines*
   self-insert-command
   self-insert-layer self-insert-tab
   ;; The shell-command section: the string collector and the settings
   ;; `shell-command` (in the minibuffer library, which is what can
   ;; prompt) reads; `shell-command-switch` is re-exported from
   ;; `callproc.scm`, where its only reader lives.
   shell-command-to-string shell-command-buffer-name
   shell-command-buffer-name-async async-shell-command-mode
   *shell-command-default-error-buffer*
   *shell-command-prompt-show-cwd* shell-command-switch
   *shell-command-function*
   overwrite-mode binary-overwrite-mode
   ;; the hooks `define-minor-mode' made for them, under the names it
   ;; derives from the mode names - Emacs's `MODE-hook' variables
   overwrite-mode-hook binary-overwrite-mode-hook
   ;; The three mode-line visibility modes and their generated readers -
   ;; `mode-line-position`'s `:button` forms name the readers, because
   ;; here the command and the variable cannot share a name.
   line-number-mode column-number-mode size-indication-mode
   line-number-mode-variable column-number-mode-variable
   size-indication-mode-variable
   *overwrite-mode-textual* *overwrite-mode-binary*
   *activate-mark-hook* *deactivate-mark-hook*
   transient-mark-mode
   *exchange-point-and-mark-highlight-region*
   *mark-ring-max* *use-empty-active-region*
   activate-mark deactivate-mark universal-argument digit-argument
   mark mark-ring mark-whole-buffer negative-argument
   pop-mark pop-to-mark-command push-mark push-mark-command
   region-active-p set-mark set-mark-command *window-end-function*
   highlight-nonselected-windows
   redisplay--unhighlight-overlay-function redisplay-unhighlight-region-function
   redisplay--highlight-overlay-function redisplay-highlight-region-function
   redisplay--update-region-highlight *pre-redisplay-functions*
   redisplay--highlight-region-function-value
   redisplay--unhighlight-region-function-value
   filter-buffer-substring *filter-buffer-substring-function*
   filter-buffer-substring-function
   *minibuffer-selected-window-function*
   set!mark-ring use-region-p use-region-beginning use-region-end
   region-bounds
   ;; `next-error' - its options and the one function occur calls.
   *next-error-highlight* *next-error-highlight-no-select*
   *next-error-recenter* *next-error-message-highlight*
   *next-error-hook* *next-error-found-function*
   *next-error-find-buffer-function* *next-error-verbose*
   next-error-found next-error-message-highlight
   next-error-function set!next-error-function
   next-error-move-function set!next-error-move-function
   next-error-buffer-p next-error-buffer-on-selected-frame
   next-error-buffer-unnavigated-current next-error-find-buffer
   next-error next-error-internal next-error-no-select
   next-error-this-buffer-no-select previous-error first-error
   previous-error-no-select previous-error-this-buffer-no-select
   next-error-select-buffer next-error-quit-window
   recenter-current-error recenter-top-bottom *recenter-positions*
   add-to-invisibility-spec remove-from-invisibility-spec
   next-error-select-buffer-read-function
   next-error-highlight-timer next-error-overlay-arrow-position
   next-error-last-buffer
prefix-argument-description
   count-lines what-line
   ;; `view-read-only` (files.el's, beside its reader) and the seams
   ;; `read-only-mode` asks View mode through.
   view-read-only view-read-only-p
   *view-mode-active-function* *view-mode-enter-function*
   *view-exit-and-edit-function*
   what-cursor-position
   ;; `eval-region' is `lread.c''s, M-x only as it is in Emacs -
   ;; `(where-is-internal 'eval-region)' is nil. `eval-buffer' is its
   ;; neighbour there (`Feval_buffer', `:2358') and a command with no
   ;; arguments (the DEFUN's empty interactive string).
   eval-region eval-buffer
   make-separator-line
   open-line open-line-command delete-indentation-command
just-one-space delete-horizontal-space delete-blank-lines
   *kill-whole-line*
   delete-all-space delete-leading-space delete-trailing-space
   transpose-chars transpose-words %transpose-subr fixup-whitespace
   prefix-echo-pending? request-prefix-echo! show-prefix-echo!
   primitive-undo strip-undo-boundaries undo undo-redo update-prefix!
   combine-change-calls combine-change-calls-1
   undo-adjust-pos undo-adjust-beg-end undo-adjust-elt
   undo--wrap-and-run-primitive-undo *undo--combining-change-calls*
   word-char? word-run-end word-run-start yank
   )

  (begin

    ;;----------------------------------------------------------------
    ;; `fundamental-mode'
    ;;------------------------------------------------------------------

    (define-command (fundamental-mode)
      "Major mode not specialized for anything in particular.
Other major modes are defined by comparison with this one."
      (interactive)
      (kill-all-local-variables)
      (run-mode-hooks))

    ;;----------------------------------------------------------------
    ;; `special-mode'
    ;;------------------------------------------------------------------

    (define special-mode-map
      ;; GNU Emacs's `special-mode-map', which `define-derived-mode'
      ;; makes for the mode below: the keys every special mode shares.
      ;;
      ;; What it carries is bound at the *end* of this file, not here,
      ;; because a binding is a value and the commands it names
      ;; (`scroll-up-command' and `end-of-buffer' below) are not defined
      ;; yet at this point.
      ;;--------------------------------------------------------------
      (km:keymap '*special-mode-map*))

    (suppress-keymap special-mode-map)
    ;; ^ "`:suppress t'", which `defvar-keymap` runs when the map is
    ;; made: one `[remap self-insert-command]` binding, plus the digits
    ;; and `-` for prefix arguments (`subr.el:1316`). This is what makes
    ;; a letter typed in `*Tabs*`, in dired, in the Buffer Menu or in
    ;; `*Backtrace*` say "x is undefined" - and why the backtrace pty
    ;; check must not expect the read-only error, since the letter never
    ;; reaches the buffer.

    (define special-mode-hook (make-parameter '()))
    ;; ^ GNU Emacs's `special-mode-hook', made by `define-derived-mode'.
    ;; Emacs's macro invents both names from the mode's; this one is
    ;; handed them, for the reason `(schemacs core derived)' gives.
    ;;
    ;; **A parameter, not a plain list**: every hook here is one, because
    ;; `add-hook` takes the hook object and `run-hooks` dereferences it
    ;; (merging the buffer-local half). Emacs makes this hook a `defvar`
    ;; and not a defcustom (`custom-variable-p` is nil for it there too),
    ;; so it is not a `define-custom`.

    (put 'special-mode 'mode-class 'special)
    ;; ^ "Identify special modes" (`simple.el:592`), and what
    ;; `define-derived-mode` copies onto every mode that derives from
    ;; this one. `view-mode-enter` refuses a special buffer (its own
    ;; commands are the View-like ones), which is why the property is
    ;; needed before View mode can behave as the C does.
    (define-derived-mode (special-mode #f "Special" special-mode-map
                                       special-mode-hook)
      "Parent major mode from which special major modes should inherit.

A special major mode is intended to view specially formatted data
rather than files.  These modes usually use read-only buffers."
      (set!buffer-read-only (current-buffer) #t))

    ;;----------------------------------------------------------------
    ;; `messages-buffer-mode' and the `*Messages*' buffer
    ;;------------------------------------------------------------------

    (define messages-buffer-mode-map
      ;; GNU Emacs's `messages-buffer-mode-map', which `define-derived-mode'
      ;; invents for the mode below; its parent is `special-mode-map',
      ;; which is what gives the buffer `q', SPC, DEL, `<', `>' and `g'.
      ;;--------------------------------------------------------------
      (km:keymap '*messages-buffer-mode-map*))

    (define messages-buffer-mode-hook (make-parameter '()))
    ;; ^ `messages-buffer-mode-hook', invented by `define-derived-mode'
    ;; there and handed in here, as `special-mode-hook' is - and a
    ;; parameter for the same reason (Emacs `defvar`s it, not a
    ;; defcustom).

    (define-derived-mode (messages-buffer-mode special-mode "Messages"
                                               messages-buffer-mode-map
                                               messages-buffer-mode-hook)
      "Major mode used in the \"*Messages*\" buffer."
      ;; Make it easy to do like "tail -f".
      (set-buffer-local-value! (current-buffer) 'window-point-insertion-type #t))

    (define (messages-buffer)
      ;; GNU Emacs's `messages-buffer' (`simple.el:11318'): "Return the
      ;; \"*Messages*\" buffer. If it does not exist, create it and switch
      ;; it to `messages-buffer-mode'."
      ;;
      ;; **The name is spelled out**, as Emacs spells it here: the
      ;; variable `messages-buffer-name' is `xdisp.c`'s and it is
      ;; `message-dolog' that consults it, which is why this function and
      ;; the C's own `message_dolog' agree on this one either way.
      ;;--------------------------------------------------------------
      (or (get-buffer "*Messages*")
          (with-current-buffer (get-buffer-create "*Messages*")
            (messages-buffer-mode)
            (current-buffer))))

    ;;----------------------------------------------------------------
    ;; Commands
    ;;
    ;; Commands are named after their Emacs equivalents, so the
    ;; command layer remains Elisp-compatible. The API procedure (the
    ;; second lambda) takes real arguments and can be applied from
    ;; Elisp later, in the same way GNU Emacs distinguishes interactive
    ;; from programmatic calls.
    ;;
    ;; A command that works with a count declares the `uarg' interactive
    ;; spec, which is how it tells the dispatcher to hand it the prefix
    ;; argument; `NEW-COUNT-COMMAND' builds both lambdas for that case.
    ;; It and `NEW-COMMAND' are the command substrate, so they live in
    ;; `(schemacs command)' - GNU Emacs's `interactive' forms are
    ;; the interpreter's business (callint.c), not any one .el file's,
    ;; and the minibuffer needs it too.

    ;;----------------------------------------------------------------
    ;; Overwrite mode
    ;;------------------------------------------------------------------
    ;;
    ;; GNU Emacs's `overwrite-mode' (`simple.el:9389'), a `define-
    ;; minor-mode' over the *buffer-local* variable of the same name.
    ;; The value is the mode - nil, `overwrite-mode-textual' or
    ;; `overwrite-mode-binary' - so switching it on is setting the
    ;; variable to a symbol, not setting a flag. `internal-self-insert'
    ;; in `(schemacs cmds)' is the only reader that matters, and
    ;; it is where the behaviour lives; this is the switch.
    ;;
    ;; There is no `define-minor-mode' in this tree yet - font-lock,
    ;; blink-cursor and the others each say so where they are defined -
    ;; so the two commands are written out, with what the macro would
    ;; generate: a toggle when there is no prefix argument, on for a
    ;; positive one, off for a negative one, and a message.

    (define *overwrite-mode-textual* " Ovwrt")
    ;; ^ GNU Emacs's `overwrite-mode-textual' (`simple.el:9384'): "The
    ;; string displayed in the mode line when in overwrite mode." It is a
    ;; *variable* rather than a constant because `minor-mode-alist'
    ;; names it - the entry is `(overwrite-mode overwrite-mode)' and the
    ;; mode line evaluates the value, which is this symbol, and then its
    ;; value again, which is this string.

    (define *overwrite-mode-binary* " Bin Ovwrt")
    ;; ^ ...and `overwrite-mode-binary' (`simple.el:9386').

    ;; The two commands are the macro's, not written out: a minor mode is
    ;; a command, a variable, a hook and a mode-line entry, and
    ;; `define-minor-mode' is what builds all four from the name. Written
    ;; out by hand here until 2026-10-06, they had drifted in exactly the
    ;; ways a copy does - toggling on a bare call was missing, and the
    ;; messages said "Overwrite enabled" where Emacs says "Overwrite mode
    ;; enabled" - and neither showed, because the shape looked right.
    ;;
    ;; `:variable' is Emacs's own form for this mode: GET is the
    ;; buffer-local variable and SET is the procedure that maps "on" to
    ;; the *symbol* `overwrite-mode-textual'. There is no `:lighter',
    ;; also as in Emacs: the entry `(overwrite-mode overwrite-mode)' that
    ;; `bindings.el:979' puts in `minor-mode-alist' is already there, and
    ;; `add-minor-mode' with a nil name leaves it alone.
    (define-minor-mode overwrite-mode
      "Toggle Overwrite mode.

When Overwrite mode is enabled, printing characters typed in
replace existing text on a one-for-one basis, rather than pushing
it to the right.  At the end of a line, such characters extend
the line.  Before a tab, such characters insert until the tab is
filled in.  \\[quoted-insert] still inserts characters in
overwrite mode; this is supposed to make it easier to insert
characters when necessary."
      :variable
      (lambda () (buffer-overwrite-mode (current-buffer)))
      (lambda (v)
        (set!buffer-overwrite-mode (current-buffer)
                                   (if v 'overwrite-mode-textual #f))))

    (define-minor-mode binary-overwrite-mode
      "Toggle Binary Overwrite mode.

When Binary Overwrite mode is enabled, printing characters typed
in replace existing text.  Newlines are not treated specially, so
typing at the end of a line joins the line to the next, with the
typed character between them.  Typing before a tab character
simply replaces the tab with the character typed.
\\[quoted-insert] replaces the text at the cursor, just as
ordinary typing characters do.

Note that Binary Overwrite mode is not its own minor mode; it is
a specialization of overwrite mode, entered by setting the
`overwrite-mode' variable to `overwrite-mode-binary'."
      :variable
      (lambda () (buffer-overwrite-mode (current-buffer)))
      (lambda (v)
        (set!buffer-overwrite-mode (current-buffer)
                                   (if v 'overwrite-mode-binary #f))))

    ;;----------------------------------------------------------------
    ;; The three mode-line visibility modes - `simple.el:9420-9437'
    ;;----------------------------------------------------------------
    ;;
    ;; `line-number-mode' is on by default and `column-number-mode' and
    ;; `size-indication-mode' are off, which is what decides what
    ;; Emacs's `mode-line-position' construct draws. They are global
    ;; minor modes with no body: the redisplay reads their values when it
    ;; formats the line.

    (define-minor-mode line-number-mode
      "Toggle line number display in the mode line (Line Number mode).

Line numbers do not appear for very large buffers and buffers
with very long lines; see variables `line-number-display-limit'
and `line-number-display-limit-width'.

See `mode-line-position-line-format' for how this number is
presented."
      :init-value #t
      :global #t
      :group 'mode-line)

    (define-minor-mode column-number-mode
      "Toggle column number display in the mode line (Column Number mode).

See `mode-line-position-column-format' for how this number is
presented."
      :global #t
      :group 'mode-line)

    (define-minor-mode size-indication-mode
      "Toggle buffer size display in the mode line (Size Indication mode)."
      :global #t
      :group 'mode-line)

    ;; GNU Emacs's two bindings for the Insert key: `[insert]'
    ;; (`bindings.el:1438') and `[insertchar]' (`bindings.el:1441').
    ;; Both are here for the reason bindings.el gives for having both -
    ;; "`insertchar' is what term.c produces" - and this editor's
    ;; terminal layer is the counterpart of term.c, so it produces
    ;; `insertchar' too (`term.sld').
    (define-key *default-keymap* (kbd "<insert>") overwrite-mode)
    (define-key *default-keymap* (kbd "<insertchar>") overwrite-mode)

    (define *temporary-goal-column* (make-parameter 0))
    ;; ^ GNU Emacs's `temporary-goal-column' (`simple.el:7827'): "Current
    ;; goal column for vertical motion. It is the column where point was at
    ;; the start of the current run of vertical motion commands."

    (define widen-automatically #t)
    ;; ^ GNU Emacs's `widen-automatically` (`simple.el:7691'): "Non-nil
    ;; means it is ok for commands to call `widen' when they want to. ...
    ;; If `widen-automatically' is nil, these commands will do something
    ;; else as a fallback, and won't change the buffer bounds."
    ;;
    ;; **A plain variable, not a parameter**: Emacs makes it a `defvar`,
    ;; nothing `let`-binds it, and the one thing that ever binds it per
    ;; buffer (`info.el`'s `setq-local`) writes the buffer-local slot this
    ;; tree reads separately.

    (define-custom *line-move-ignore-invisible* #t
      "Non-nil means commands that move by lines ignore invisible newlines.
When this option is non-nil, \\[next-line], \\[previous-line], \\[move-end-of-line], and \\[move-beginning-of-line] behave
as if newlines that are invisible didn't exist, and count
only visible newlines.  Thus, moving across 2 newlines
one of which is invisible will be counted as a one-line move.
Also, a non-nil value causes invisible text to be ignored when
counting columns for the purposes of keeping point in the same
column by \\[next-line] and \\[previous-line].

Outline mode sets this."
      :type 'boolean
      :group 'editing-basics)

    (define-custom *line-move-visual* #t
      "When non-nil, `line-move' moves point by visual lines.
This movement is based on where the cursor is displayed on the
screen, instead of relying on buffer contents alone.  It takes
into account variable-width characters and line continuation.
If nil, `line-move' moves point by logical lines.
A non-nil setting of `goal-column' overrides the value of this variable
and forces movement by logical lines.
A window that is horizontally scrolled also forces movement by logical
lines."
      :type 'boolean
      :group 'editing-basics
      :version "23.1")
    ;; ^ GNU Emacs's `line-move-visual' (`simple.el:7854'): "When non-nil,
    ;; `line-move' moves point by visual lines. ... If nil, `line-move'
    ;; moves point by logical lines. A non-nil setting of `goal-column'
    ;; overrides the value of this variable and forces movement by logical
    ;; lines. A window that is horizontally scrolled also forces movement
    ;; by logical lines." The global value is the defcustom's; a buffer
    ;; that `visual-line-mode' turned on has its own, which is why
    ;; `line-move' reads it through the buffer-local store.

    (define-custom *completion-auto-wrap* #t
      "Non-nil means to wrap around when selecting completion candidates.
This affects the commands `next-completion', `previous-completion',
`next-line-completion' and `previous-line-completion'.
When `completion-auto-select' is t, it wraps through the minibuffer
for the commands bound to the TAB key."
      :type 'boolean
      :version "29.1"
      :group 'completion)
    ;; ^ GNU Emacs's `completion-auto-wrap' (`simple.el:10169'), whose
    ;; default is **t** - so `M-<down>` past the last candidate goes back
    ;; to the first, and the completions window scrolls back to the top
    ;; with it. This tree's `move-completions` clamped at both ends and
    ;; said that was this variable being nil; it was Emacs's default
    ;; being missed.

    (define-custom *goal-column* #f
      "Semipermanent goal column for vertical motion, as set by
\\[set-goal-column], or nil.
A non-nil setting overrides the variable `line-move-visual', which see."
      :type 'integer
      :group 'editing-basics)
    ;; ^ GNU Emacs's `goal-column' (`simple.el:7819'): "Semipermanent goal
    ;; column for vertical motion, as set by \\[set-goal-column], or nil. A
    ;; non-nil setting overrides the variable `line-move-visual', which
    ;; see." Emacs makes it buffer-local; the read below honours that.

    (define-custom *track-eol* #f
      "Non-nil means vertical motion starting at end of line keeps to ends of lines.
This means moving to the end of each line moved onto.
The beginning of a blank line does not count as the end of a line.
This has no effect when the variable `line-move-visual' is non-nil."
      :type 'boolean
      :group 'editing-basics)
    ;; ^ GNU Emacs's `track-eol' (`simple.el:7811'): "Non-nil means
    ;; vertical motion starting at end of line keeps to ends of lines. ...
    ;; This has no effect when the variable `line-move-visual' is non-nil."

    (define (line-move-visual arg noerror)
      ;; GNU Emacs's `line-move-visual' (`simple.el:8126'): move ARG screen
      ;; lines, keeping the cursor's column across a wrapped line.
      ;;
      ;; Emacs reads the goal from `posn-at-point' - the x of point on the
      ;; screen. The same column here is the display column of point less
      ;; the display column of the row's first character, both measured by
      ;; `line-texts-column' from the line's beginning: their difference is
      ;; the column within the row, which is what `vertical-motion' takes.
      ;;--------------------------------------------------------------
      (let* ((window (selected-window))
             (ed (current-buffer))
             (pt (point))
             (line-start (text-editor-get-start-of-line ed pt))
             ;; **The buffer is the *current* one, the geometry the
             ;; window's** - the same split `vertical-motion` documents:
             ;; a command may run in a buffer no window shows
             ;; (`with-current-buffer`), and these three reads must not
             ;; take the window's buffer's text. Without ED they did, and
             ;; `next-line` in such a buffer raised "vector-ref out of
             ;; range" before moving point.
             (slices (window-line-slices-at window line-start ed))
             (row (%row-of-position window line-start (- pt line-start) ed))
             (row-start (if (< row (length slices))
                            (car (list-ref slices row))
                            0))
             (texts (buffer-line-texts-at window line-start ed))
             ;; **The goal survives a run of vertical commands**, which is
             ;; `temporary-goal-column`'s whole purpose (`simple.el:8135`):
             ;; a short line clamps the cursor, and the next move must come
             ;; back to the original column rather than to the clamped one.
             ;; Emacs keeps it as a `(COL . HSCROLL)` cons here; the hscroll
             ;; is 0 because `line-move` only comes this way when the window
             ;; is not scrolled.
             ;;
             ;; **`this-command` is in the list too** (`simple.el:8141`,
             ;; `` `(next-line previous-line ,this-command)``): a command
             ;; that calls `next-line' - Magit's `<remap> next-line' to
             ;; `magit-next-line', for one - makes `last-command' itself,
             ;; so without it the goal was recomputed from the just-clamped
             ;; column on every press and the motion walked down the edge
             ;; of a short line instead of keeping the column.
             (goal (if (and (pair? (*temporary-goal-column*))
                            (memq (*last-command*)
                                  (list next-line previous-line
                                        (*this-command*))))
                       (car (*temporary-goal-column*))
                       (let ((g (- (line-texts-column texts (- pt line-start))
                                   (line-texts-column texts row-start))))
                         (*temporary-goal-column* (cons g 0))
                         g)))
             (moved (vertical-motion (cons (max 0 goal) arg) window)))
        (unless (or noerror
                    (if (>= arg 0) (>= moved arg) (<= moved arg)))
          (error (if (< arg 0) "Beginning of buffer" "End of buffer")))
        moved))

    (define (line-move-1 arg noerror)
      ;; GNU Emacs's `line-move-1' (`simple.el:8203'): move ARG *logical*
      ;; lines and then to the goal column on the line it reaches - the
      ;; second half is `line-move-finish' (`:8333') in Emacs.
      ;;
      ;; Invisible whole lines are skipped when `line-move-ignore-invisible'
      ;; is non-nil: the C's forward and backward loops each count only
      ;; visible newlines. `selective-display', fields and intangibility
      ;; are not carried (named departures).
      ;;--------------------------------------------------------------
      (let* ((ed (current-buffer))
             (forward? (> arg 0))
             (ignore (buffer-local-value (current-buffer)
                                         'line-move-ignore-invisible
                                         (*line-move-ignore-invisible*)))
             (goal (if (memq (*last-command*) (list next-line previous-line))
                       (*temporary-goal-column*)
                       (let ((g (if (and (buffer-local-value
                                          (current-buffer) 'track-eol
                                          (*track-eol*))
                                         (eolp)
                                         (not (bolp)))
                                    (expt 2 62)   ; Emacs's most-positive-fixnum
                                    (current-column))))
                         (*temporary-goal-column* g)
                         g))))
        (let loop ((left (abs arg)) (moved 0))
          (cond
           ((= left 0)
            ;; `line-move-finish': the column, on the line reached.
            (move-to-column goal)
            moved)
           (forward?
            (let* ((start (text-editor-get-start-of-line ed))
                   (end (text-editor-get-end-of-line ed start))
                   (next (and (< end (buffer-z ed)) (+ end 1))))
              (if next
                  (begin
                    (set-point ed next)
                    ;; Skip invisible whole lines.
                    (when ignore
                      (let skip ()
                        (when (and (< (point) (buffer-z ed))
                                   (invisible-p (point)))
                          (let ((nl (text-editor-get-end-of-line ed (point))))
                            (if (< nl (buffer-z ed))
                                (begin (set-point ed (+ nl 1)) (skip))
                                (set-point ed (buffer-z ed)))))))
                    (loop (- left 1) (+ moved 1)))
                  (begin
                    ;; Emacs goes to the end of the buffer there, which is
                    ;; the end of this line - no line break follows it -
                    ;; and reports `end-of-buffer'.
                    (set-point ed (buffer-z ed))
                    (unless noerror (error "End of buffer"))
                    moved))))
           (else
            (let ((start (text-editor-get-start-of-line ed)))
              (if (> start (buffer-beg ed))
                  (begin
                    (set-point ed (text-editor-get-start-of-line ed (- start 1)))
                    ;; Skip invisible whole lines backwards.
                    (when ignore
                      (let skip ()
                        (when (and (> (point) (buffer-beg ed))
                                   (invisible-p (point)))
                          (let ((prev-start
                                 (text-editor-get-start-of-line ed (- (point) 1))))
                            (if (> prev-start (buffer-beg ed))
                                (begin (set-point ed prev-start) (skip))
                                (set-point ed (buffer-beg ed)))))))
                    (loop (- left 1) (+ moved 1)))
                  (begin
                    (set-point ed (buffer-beg ed))
                    (unless noerror (error "Beginning of buffer"))
                    moved))))))))

    (define (line-move arg . rest)
      ;; GNU Emacs's `line-move' (`simple.el:8059'): "Move forward ARG
      ;; lines" - by *screen* lines when `line-move-visual' is on and
      ;; nothing forces the other answer, by logical lines otherwise.
      ;;
      ;; The C's conditions are kept: a non-nil `goal-column' forces
      ;; logical motion ("Display-based columns are incompatible with
      ;; goal-column"), and so does a horizontally scrolled window ("each
      ;; logical line occupies exactly one screen line"). It is the
      ;; window's own `hscroll', as `(window-hscroll)' is the C's.
      ;;--------------------------------------------------------------
      (let* ((noerror (and (pair? rest) (car rest)))
             (window (selected-window))
             (visual (buffer-local-value (current-buffer) 'line-move-visual
                                         (*line-move-visual*)))
             (goal (buffer-local-value (current-buffer) 'goal-column
                                       (*goal-column*))))
        (if (and visual
                 (not goal)
                 (= 0 (%window-hscroll window)))
            (line-move-visual arg noerror)
            (line-move-1 arg noerror))))

    (define-command (move-beginning-of-line arg)
      "Move point to visible beginning of current logical line.
This disregards any invisible newline characters.

When moving from position that has no `field' property, this
command doesn't enter text which has non-nil `field' property.
In particular, when invoked in the minibuffer, the command will
stop short of entering the text of the minibuffer prompt.
See `inhibit-field-text-motion' for how to inhibit this.

With argument ARG not nil or 1, move forward ARG - 1 lines first.
If point reaches the beginning or end of buffer, it stops there.
\(But if the buffer doesn't end in a newline, it stops at the
beginning of the last line.)

To ignore intangibility, bind `inhibit-point-motion-hooks' to t.
For motion by visual lines, see `beginning-of-visual-line'."
      (interactive "^p")
      (if (not arg) (set! arg 1))
      (let ((orig (point)) (first-vis #f) (first-vis-field-value #f))
        ;; Move by lines, if ARG is not 1 (the default).
        (if (not (= arg 1))
            (call-with-buffer-local
             'line-move-visual #f
             (lambda () (line-move (- arg 1) #t))))
        ;; Move to beginning-of-line, ignoring fields and invisible text.
        (parameterize ((*inhibit-field-text-motion* #t))
          (goto-char (line-beginning-position))
          (let loop ()
            (when (and (not (bobp)) (invisible-p (- (point) 1)))
              (goto-char (previous-char-property-change (point) #f))
              (goto-char (line-beginning-position))
              (loop))))
        ;; Now find first visible char in the line.
        (let loop ()
          (when (and (< (point) orig) (invisible-p (point)))
            (goto-char (next-char-property-change (point) orig))
            (loop)))
        (set! first-vis (point))
        ;; See if fields would stop us from reaching FIRST-VIS.
        (set! first-vis-field-value
              (constrain-to-field first-vis orig (not (= arg 1)) #t #f))
        (goto-char (if (not (= first-vis-field-value first-vis))
                       ;; If yes, obey them.
                       first-vis-field-value
                       ;; Otherwise, move to START with attention to fields.
                       ;; (It is possible that fields never matter in this case.)
                       (constrain-to-field (point) orig (not (= arg 1))
                                           #t #f)))))

    (define-custom *next-line-add-newlines* #f
      "If non-nil, `next-line' inserts newline to avoid `end of buffer' error."
      :type 'boolean
      :version "21.1"
      :group 'editing-basics)

    (define (next-line-add-newlines-value)
      ;; `(buffer-local-value (current-buffer) 'next-line-add-newlines
      ;; (*next-line-add-newlines*))' - the buffer-local half of the
      ;; defvar, which `comint-mode' sets with `setq-local'
      ;; (`comint.el:797') through the symbol-keyed slot.
      ;;--------------------------------------------------------------
      (buffer-local-value (current-buffer) 'next-line-add-newlines
                          (*next-line-add-newlines*)))

    (define-command (next-line . rest)
      "Move cursor vertically down ARG lines.
Interactively, vscroll tall lines if `auto-window-vscroll' is enabled.
Non-interactively, use TRY-VSCROLL to control whether to vscroll tall
lines: if either `auto-window-vscroll' or TRY-VSCROLL is nil, this
function will not vscroll.

ARG defaults to 1.

If there is no character in the target line exactly under the current column,
the cursor is positioned after the character in that line that spans this
column, or at the end of the line if it is not long enough.
If there is no line in the buffer after this one, behavior depends on the
value of `next-line-add-newlines'.  If non-nil, it inserts a newline character
to create a line, and moves the cursor to that line.  Otherwise it moves the
cursor to the end of the buffer.

If the variable `line-move-visual' is non-nil, this command moves
by display lines.  Otherwise, it moves by buffer lines, without
taking variable-width characters or continued lines into account.
See \\[next-logical-line] for a command that always moves by buffer lines.

The command \\[set-goal-column] can be used to create
a semipermanent goal column for this command."
      ;; "`(interactive "^p\np")'": the second `p' is TRY-VSCROLL
      ;; (GNU Emacs's `auto-window-vscroll' machinery, not carried here;
      ;; the argument is accepted and ignored, as `line-move' is the
      ;; only consumer and it does not vscroll).
      (interactive "^p\np")
      (let ((arg (or (and (pair? rest) (car rest)) 1))
            (try-vscroll (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (if (and (next-line-add-newlines-value)
                 (= arg 1)
                 (save-excursion (end-of-line) (eobp)))
            ;; "When adding a newline, don't expand an abbrev." The
            ;; abbrev machinery is not ported; the `abbrev-mode` binding
            ;; has nothing to suppress yet.
            (begin
              (end-of-line)
              (insert (if (*use-hard-newlines*) hard-newline "\n")))
            (line-move arg #f #f try-vscroll))
        #f))

    (define-command (previous-line . rest)
      "Move cursor vertically up ARG lines.
Interactively, vscroll tall lines if `auto-window-vscroll' is enabled.
Non-interactively, use TRY-VSCROLL to control whether to vscroll tall
lines: if either `auto-window-vscroll' or TRY-VSCROLL is nil, this
function will not vscroll.

ARG defaults to 1.

If there is no character in the target line exactly over the current column,
the cursor is positioned after the character in that line that spans this
column, or at the end of the line if it is not long enough.

If the variable `line-move-visual' is non-nil, this command moves
by display lines.  Otherwise, it moves by buffer lines, without
taking variable-width characters or continued lines into account."
      (interactive "p\np")
      (let ((arg (or (and (pair? rest) (car rest)) 1))
            (try-vscroll (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (line-move (- arg) #f #f try-vscroll)
        #f))

    (define-command (backward-delete-char count)
      ;; GNU Emacs's `delete-backward-char` (`simple.el:1478`), which
      ;; `backward-delete-char` is an alias of (`subr.el:2269`). Its body
      ;; is three branches, and this is the last of them, the one every
      ;; ordinary DEL takes:
      ;;
      ;;     (t (delete-char (- n) killflag))
      ;;
      ;; **Not carried**, the two branches above it: the active-region
      ;; branch (`use-region-p` + `delete-active-region`, which deletes or
      ;; kills the region when N is 1) and the overwrite-mode untabify
      ;; branch (which backs over *columns*, replacing a tab with spaces).
      ;; Both need primitives this command does not reach yet. What the
      ;; previous body did instead was call the engine facade's clamp,
      ;; which quietly did nothing at the beginning of the buffer where
      ;; this now signals `beginning-of-buffer`, as Emacs does.
      "Delete N characters before point."
      (interactive "p")
      (delete-char (- count)))

    ;; `simple.el:6675' - the option `backward-delete-char-untabify'
    ;; reads, declared beside it as Emacs declares it (Emacs 31.1's
    ;; `defcustom' is at `:6675', the function at `:6685').
    (define-custom *backward-delete-char-untabify-method* 'untabify
      "The method for untabifying when deleting backward.
Can be `untabify' -- turn a tab to many spaces, then delete one space;
       `hungry' -- delete all whitespace, both tabs and spaces;
       `all' -- delete all whitespace, including tabs, spaces and newlines;
       nil -- just delete one character."
      :type '(choice (const untabify) (const hungry) (const all) (const nil))
      :version "20.3"
      :group 'killing)

    (define-command (backward-delete-char-untabify arg . rest)
      ;; GNU Emacs's `backward-delete-char-untabify' (`simple.el:6685').
      ;;
      ;; **Departures, all of them things this tree does not have**:
      ;;
      ;;  * KILLP is accepted and ignored, because `backward-delete-char'
      ;;    here takes only N (its own port records the missing killflag);
      ;;    Emacs's callers here pass KILLP from a prefix argument, and
      ;;    `c-electric-backspace' passes none at all. It is a rest
      ;;    parameter because that one-argument call is the live one -
      ;;    Emacs's `&optional killp'.
      ;;  * the `use-region-p' + `delete-active-region' branch is not
      ;;    carried: `delete-active-region' is not ported, and the
      ;;    `region-extract-function' it would call is not either (the
      ;;    same gap `backward-delete-char''s port names).
      "Delete characters backward, changing tabs into spaces.
The exact behavior depends on `backward-delete-char-untabify-method'.

Delete ARG chars, and kill (save in kill ring) if KILLP is non-nil."
      (interactive "*p\nP")
      (if (eq? (*backward-delete-char-untabify-method*) 'untabify)
          (let ((count arg))
            (save-excursion
              (while-e (and (> count 0) (not (bobp)))
                (if (char=? (preceding-char) #\tab)
                    (let ((col (current-column)))
                      (forward-char -1)
                      (set! col (- col (current-column)))
                      (insert-char #\space col)
                      (delete-char 1)))
                (forward-char -1)
                (set! count (- count 1))))))
      (let* ((skip (cond ((eq? (*backward-delete-char-untabify-method*) 'hungry)
                          " \t")
                         ((eq? (*backward-delete-char-untabify-method*) 'all)
                          " \t\n\r")
                         (else #f)))
             (n (if skip
                    (let* ((oldpt (point))
                           (wh (- oldpt (save-excursion
                                          (skip-chars-backward skip)
                                          (constrain-to-field #f oldpt)))))
                      (+ arg (if (zero? wh) 0 (- wh 1))))
                    arg)))
        (backward-delete-char n)))

    (define-command (kill-line uarg)
      "Kill N lines at point. With no argument, kill to the end of the
      line, taking the line break when only blanks remain before it."
      (interactive "P")
      (kill-region (point)
                   (begin
                     (if uarg
                         (let ((fail (forward-line (uarg->integer 1 uarg))))
                           ;; `forward-visible-line 0' is
                           ;; `beginning-of-line', which `forward-line 0'
                           ;; is too - the engine's zero stays where it
                           ;; is, so it is done here
                           (when (= 0 (uarg->integer 1 uarg))
                             (beginning-of-line))
                           (unless (= 0 fail)
                             (error "End of buffer")))
                         (begin
                           (when (eobp)
                             (error "End of buffer"))
                           (let ((end (line-end-position)))
                             (if (or (save-excursion
                                       ;; **Read buffer-locally**: Emacs's
                                       ;; `show-trailing-whitespace` is a
                                       ;; per-buffer variable (a mode
                                       ;; `setq`s it, `magit-section-mode`
                                       ;; does), so a buffer's own value
                                       ;; wins over the global default.
                                       (unless (buffer-local-value
                                                (current-buffer)
                                                'show-trailing-whitespace
                                                (*show-trailing-whitespace*))
                                         (skip-chars-forward " \t" end))
                                       (eolp))
                                     (and (*kill-whole-line*) (bolp)))
                                 (let ((fail (forward-line 1)))
                                   (unless (= 0 fail)
                                     (error "End of buffer")))
                                 (goto-char end)))))
                     (point))))

    (define (forward-visible-line arg)
      "Move forward by ARG lines, ignoring currently invisible newlines only.
If ARG is negative, move backward -ARG lines.
If ARG is zero, move to the beginning of the current line."
      ;; `simple.el:6887', clause for clause.  **The bounds conditions
      ;; are caught by message**: Emacs's handler names the error
      ;; symbols `beginning-of-buffer`/`end-of-buffer`, this tree has
      ;; one error type, and its bounds errors are the ones
      ;; `cmds.scm`'s `%move-point` makes with the messages Emacs's
      ;; symbols carry ("Beginning of buffer"/"End of buffer") - a
      ;; named departure.
      ;;--------------------------------------------------------------
      (define (bounds-error? e)
        (and (error-object? e)
             (let ((m (error-object-message e)))
               (or (string=? m "End of buffer")
                   (string=? m "Beginning of buffer")))))
      (guard (e ((bounds-error? e) #f))
        (if (> arg 0)
            (begin
              (let loop ((left arg))
                (when (> left 0)
                  (if (not (zero? (forward-line 1)))
                      (error "End of buffer"))
                  ;; If the newline we just skipped is invisible,
                  ;; don't count it.
                  (if (invisible-p (- (point) 1))
                      (set! left (+ left 1)))
                  (loop (- left 1))))
              ;; If invisible text follows, and it is a number of
              ;; complete lines, skip it.
              (let ((opoint (point)))
                (let loop ()
                  (when (and (not (eobp)) (invisible-p (point)))
                    (goto-char
                     (if (get-text-property (point) 'invisible)
                         (or (next-single-property-change (point) 'invisible)
                             (point-max))
                         (next-overlay-change (point))))
                    (loop)))
                (unless (bolp) (goto-char opoint))))
            (begin
              (let loop ((first #t))
                (when (or first (<= arg 0))
                  (if first
                      (beginning-of-line)
                      (if (not (zero? (forward-line -1)))
                          (error "Beginning of buffer")))
                  ;; If the newline we just moved to is invisible,
                  ;; don't count it.
                  (unless (bobp)
                    (unless (invisible-p (- (point) 1))
                      (set! arg (+ arg 1))))
                  (loop #f)))
              (let ((opoint (point)))
                (let loop ()
                  (when (and (not (bobp)) (invisible-p (- (point) 1)))
                    (goto-char
                     (if (get-text-property (- (point) 1) 'invisible)
                         (or (previous-single-property-change
                              (point) 'invisible)
                             (point-min))
                         (previous-overlay-change (point))))
                    (loop)))
                (unless (bolp) (goto-char opoint)))))))

    (define (end-of-visible-line)
      "Move to end of current visible line."
      ;; `simple.el:6941', clause for clause.
      ;;--------------------------------------------------------------
      (end-of-line)
      ;; If the following character is currently invisible,
      ;; skip all characters with that same `invisible' property value,
      ;; then find the next newline.
      (let loop ()
        (when (and (not (eobp))
                   (save-excursion
                     (skip-chars-forward "^\n")
                     (invisible-p (point))))
          (skip-chars-forward "^\n")
          (if (get-text-property (point) 'invisible)
              (goto-char (or (next-single-property-change (point) 'invisible)
                             (point-max)))
              (goto-char (next-overlay-change (point))))
          (end-of-line)
          (loop))))

    (define-command (kill-whole-line . args)
      "Kill current line.
With prefix ARG, kill that many lines starting from the current line.
If ARG is negative, kill backward.  Also kill the preceding newline.
\\(This is meant to make \\[repeat] work well with negative arguments.)
If ARG is zero, kill current line but exclude the trailing newline."
      ;; `simple.el:6824', step for step - including the two kill-region
      ;; calls that make one ring entry out of the pieces before and
      ;; after point, and the `parameterize` of `kill-read-only-ok`
      ;; where Emacs `let`-binds it.
      ;;--------------------------------------------------------------
      (interactive "p")
      (let ((arg (if (pair? args) (car args) #f)))
        (if (not arg) (set! arg 1))
        (if (and (> arg 0) (eobp)
                 (save-excursion (forward-visible-line 0) (eobp)))
            (error "End of buffer"))
        (if (and (< arg 0) (bobp)
                 (save-excursion (end-of-visible-line) (bobp)))
            (error "Beginning of buffer"))
        (unless (eq? (*last-command*) kill-region)
          (kill-new "")
          (*last-command* kill-region))
        ;; - We need to kill in two steps, because the previous command
        ;;   could have been a kill command, in which case the text
        ;;   before point needs to be prepended to the current kill
        ;;   ring entry and the text after point appended.
        (let ((regions-begin (point-marker))
              (region1-end
               (cond ((= arg 0)
                      (let ((m (save-excursion
                                 (forward-visible-line 0)
                                 (point-marker))))
                        (end-of-visible-line)
                        m))
                     ((< arg 0)
                      (let ((m (save-excursion
                                 (end-of-visible-line)
                                 (point-marker))))
                        (forward-visible-line (+ arg 1))
                        (unless (bobp) (backward-char))
                        m))
                     (else
                      (let ((m (save-excursion
                                 (forward-visible-line 0)
                                 (point-marker))))
                        (forward-visible-line arg)
                        m)))))
          (parameterize ((*kill-read-only-ok*
                          (or (*kill-read-only-ok*)
                              (not (= (marker-position regions-begin)
                                      (point))))))
            (kill-region (marker-position regions-begin)
                         (marker-position region1-end)))
          (kill-region (marker-position regions-begin)
                       (point))
          (set-marker regions-begin #f)
          (set-marker region1-end #f))))

    ;; ---------------------------------------------------------------
    ;; The options `newline' reads, and why they live in this file.
    ;; ---------------------------------------------------------------
    (define *inhibit-auto-fill* (make-parameter #f))
    ;; ^ GNU Emacs's `inhibit-auto-fill' (`simple.el:9247'): "Non-nil
    ;; means to do as if `auto-fill-mode' was disabled." Emacs declares
    ;; it in `simple.el`'s auto-fill section, **which is `fill.scm`'s
    ;; here** - this library is below `paragraphs.scm`, which that one
    ;; imports. But its only binder is `newline`, and `newline` is in
    ;; *this* file, so the variable lives where the lowest reader is and
    ;; `fill.scm` imports it: the move `*minor-mode-alist*` made into
    ;; `subr.scm`.

    (define-custom *page-delimiter* "^\f"
      "Regexp describing line-beginnings that separate pages."
      :type 'regexp
      :group 'paragraphs)
    ;; ^ GNU Emacs's `page-delimiter' (`paragraphs.el:213'). Emacs
    ;; spells it `"^\014"' and `\f' is Guile's form feed.
    ;;
    ;; **`paragraphs.el`'s, and it lives here** because `newline` is the
    ;; lowest reader of it (its "did we add the newline at the beginning
    ;; of a line that starts a page" test); `paragraphs.scm` imports and
    ;; re-exports it, so every page and paragraph command is unchanged.
    ;;
    ;; It was spelled `"^\014"' once, with a comment claiming that is the
    ;; same string in octal. **It is not**: *neither* reader has an octal
    ;; escape, so `\014' is a NUL followed by the two characters `1' and
    ;; `4'. Measured both ways.
    ;;
    ;; **It is a defcustom whose value modes set buffer-locally**
    ;; (`compilation-mode` does, to `compilation-page-delimiter`), so it
    ;; is a parameter plus the tree's buffer-local accessor pair - the
    ;; `paragraph-start` shape, not `use-hard-newlines`'.
    (define (page-delimiter)
      (buffer-local-value (current-buffer) 'page-delimiter
                          (*page-delimiter*)))
    (define (set!page-delimiter value)
      (set-buffer-local-value! (current-buffer) 'page-delimiter value))

    (define-custom *use-hard-newlines* #f
      "Non-nil means to distinguish hard and soft newlines.
When enabled, the functions `newline' and `open-line' add the
text-property `hard' to newlines that they insert, and a line is
only considered as a candidate to match `paragraph-start' or
`paragraph-separate' if it follows a hard newline.

Newlines not marked hard are called \"soft\", and are always internal
to paragraphs.  The fill functions insert and delete only soft newlines."
      :type 'boolean
      :group 'paragraphs)
    ;; ^ `paragraphs.el`'s, here for the same reason `*page-delimiter*`
    ;; is: `newline` reads it (`set-hard-newline-properties` below) and
    ;; this is the lowest reader. The use-hard-newlines minor mode itself
    ;; is `paragraphs.scm`'s, where Emacs has it.

    (define hard-newline
      ;; GNU Emacs's `hard-newline` (`simple.el:618'): "The newline
      ;; character, so propertized that the newline is marked `hard'".
      ;; The C's value is `(propertize "\n" 'hard t 'rear-nonsticky
      ;; '(hard))`.
      ;;--------------------------------------------------------------
      (propertize "\n" 'hard #t 'rear-nonsticky '(hard)))

    (define-command (insert-newline . rest)
      ;; GNU Emacs's `newline' (`simple.el:621'): "Insert a newline, and
      ;; move to left margin of the new line."
      ;;
      ;; **It is not a loop over `insert'**: it sets
      ;; `last-command-event' to the line break and calls
      ;; `self-insert-command', so a newline goes through
      ;; `internal_self_insert` like any other typed character - which is
      ;; what gives it property inheritance, auto-fill
      ;; (`internal-auto-fill` fills the line the break ended) and
      ;; `post-self-insert-hook`.
      ;;
      ;; **The post-processing is on that hook, and first on it.** Emacs
      ;; conses a closure onto `post-self-insert-hook` so that the hard
      ;; newline, the blank line's lost margin and the new line's
      ;; `move-to-left-margin` all happen *before* any other hook
      ;; function. This tree's hook is a parameter, so binding it around
      ;; the call is the same extent `add-hook`/`remove-hook` gives Emacs
      ;; (bug#46326's let-binding worry does not arise: nothing reads a
      ;; symbol-default of a parameter).
      ;;
      ;; **Not carried**: `electric-indent-mode`, which does not exist
      ;; here (so there is nothing to bind around the call), and the
      ;; abbrev expansion `internal_self_insert` would do - `abbrev-mode`
      ;; is not ported.
      ;;
      ;; It is `insert-newline` and not `newline` because `(scheme base)`
      ;; exports `newline`; see the export note on the command.
      ;;--------------------------------------------------------------
      "Insert a newline, and move to left margin of the new line.
With prefix argument ARG, insert that many newlines.

If `auto-fill-mode' is enabled, this may cause automatic line
breaking of the preceding line.  A non-nil ARG inhibits this.

If `use-hard-newlines' is enabled, the newline is marked with the
text-property `hard'.

A non-nil INTERACTIVE argument means to run the `post-self-insert-hook'."
      (interactive "*P\np")
      (let ((arg (and (pair? rest) (car rest)))
            (interactive (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (barf-if-buffer-read-only)
        (when (and arg (< (uarg->integer 1 arg) 0))
          (error "Repetition argument has to be non-negative"))
        ;; Call self-insert so that auto-fill, abbrev expansion etc.
        ;; happen. Set `last-command-event' to tell self-insert what to
        ;; insert.
        ;; **The three dynamic variables are bound with `parameterize`,
        ;; not in the `letrec`**: a `let` over a parameter's name binds
        ;; the *name* to a value, leaves the parameter alone, and the
        ;; body's `(*inhibit-auto-fill*)` then applies that value -
        ;; "Wrong type to apply". `letrec` is for `postproc`, which
        ;; removes *itself* from the hook and so names the binding being
        ;; created.
        (letrec ((was-page-start (and (bolp) (looking-at (page-delimiter))))
               (beforepos (point))
               (n (uarg->integer 1 arg))
               (postproc
                (lambda ()
                  ;; Do the rest in `post-self-insert-hook', because we
                  ;; want to do it *before* other functions on that hook.
                  ;; (Emacs removes a gensym; here the parameterize is
                  ;; the extent, and the removal keeps a nested insert
                  ;; from running this one twice.)
                  (*post-self-insert-hook*
                   (let loop ((lst (*post-self-insert-hook*)) (acc '()))
                     (cond ((null? lst) (reverse acc))
                           ((eq? (car lst) postproc) (loop (cdr lst) acc))
                           (else (loop (cdr lst) (cons (car lst) acc))))))
                  ;; Mark the newline(s) `hard'.
                  (if (*use-hard-newlines*)
                      (set-hard-newline-properties (- (point) n) (point)))
                  ;; If the newline leaves the previous line blank, and
                  ;; we have a left margin, delete that from the blank
                  ;; line.
                  (save-excursion
                    (goto-char beforepos)
                    (beginning-of-line)
                    (when (and (looking-at "[ \t]+$")
                               (> (current-left-margin) 0))
                      (delete-region (point) (line-end-position))))
                  ;; Indent the line after the newline, except in one
                  ;; case: when we added the newline at the beginning of
                  ;; a line that starts a page.
                  (or was-page-start
                      (move-to-left-margin #f #t)))))
          (parameterize ((*last-command-event* (char->integer #\newline))
                         ;; "Don't auto-fill if we have a prefix argument."
                         (*inhibit-auto-fill* (or (*inhibit-auto-fill*) arg))
                         (*post-self-insert-hook*
                          (if (not interactive)
                              ;; "For non-interactive uses ... avoid the
                              ;; risk of filling or running abbrevs
                              ;; unexpectedly": only `newline`'s own
                              ;; entry runs.
                              (list postproc)
                              (cons postproc (*post-self-insert-hook*)))))
            (self-insert-command n (char->integer #\newline)))
          #f)))

    (define (set-hard-newline-properties from to)
      ;; GNU Emacs's `set-hard-newline-properties' (`simple.el:692').
      ;; Emacs's `'t' is `#t' here, and its nil - which `listp' accepts -
      ;; is `'()' for the `rear-nonsticky' test.
      (let ((sticky (let ((s (get-text-property from 'rear-nonsticky)))
                      (if s s '()))))
        (put-text-property from to 'hard #t)
        ;; If rear-nonsticky is not "t", add 'hard to rear-nonsticky list
        (if (and (list? sticky) (not (memq 'hard sticky)))
            (put-text-property from (point) 'rear-nonsticky
                               (cons 'hard sticky)))))

    ;; `keyboard-quit', `read-only-mode' and
    ;; `exchange-point-and-mark' are simple.el's; they were
    ;; misfiled under the Windows and isearch banners.
    (define *self-insert-uses-region-functions* (make-parameter '()))
    ;; ^ GNU Emacs's `self-insert-uses-region-functions'
    ;; (`simple.el:602'): "Special hook to tell if `self-insert-command'
    ;; will use the region. ... If any function on this hook returns a
    ;; non-nil value, `delete-selection-mode' will act on that value".
    ;; A hook is a parameter here; `delete-selection-mode' is not
    ;; ported, so the hook has no reader yet and is carried for
    ;; `electric-pair-mode' to register with, as Emacs's is.

    (define-command (newline-and-indent . rest)
      "Insert a newline, then indent according to major mode.
Indentation is done using the value of `indent-line-function'.
In programming language modes, this is the same as TAB.
In some text modes, where TAB inserts a tab, this command indents to the
column specified by the function `current-left-margin'.

With ARG, perform this action that many times.

Also see `open-line' (bound to \\[open-line]) for a command that
just inserts a newline without doing any indentation."
      (interactive (list (current-prefix-arg)))
      (delete-horizontal-space #t)
      (let ((arg (if (pair? rest) (car rest) #f)))
        (let ((arg (if arg (uarg->integer 1 arg) 1)))
          ;; The C binds `electric-indent-mode' to nil around the loop;
          ;; this tree's `newline` does not consult it, so there is
          ;; nothing to bind.
          (let loop ((n arg))
            (when (> n 0)
              (insert-newline 1)
              (indent-according-to-mode)
              (loop (- n 1)))))))

    ;; GNU Emacs's `buffer-quit-function' (`simple.el:9809'):
    ;; "Function to call to \"quit\" the current buffer, or nil if none.
    ;; \\[keyboard-escape-quit] calls this function when its more local
    ;; actions ... do not apply." A parameter because Emacs code
    ;; `let`-binds it (cperl-mode's own is the only one in Emacs), and
    ;; the command that reads it is in `(schemacs files)' - see the note
    ;; there.
    (define *buffer-quit-function* (make-parameter #f))

    (define-command (keyboard-quit)
      ;; GNU Emacs's `keyboard-quit` (`simple.el:9785`): "Signal a `quit'
      ;; condition. During execution of Lisp code, this character causes a
      ;; quit directly. At top-level, as an editor command, this simply
      ;; beeps."
      ;;
      ;; Ours clears the echo area and any half-entered chord as well,
      ;; which is what the tree did before it signalled anything - and is
      ;; what `C-g` after `C-x` looks like it should do.
      ;;
      ;; **`saved-region-selection` and `defining-kbd-macro` are not
      ;; carried**: the command loop clears the former itself after every
      ;; command (`keyboard.c:1647`), and there are no keyboard macros yet.
      "Signal a `quit' condition: cancel the current action."
      (interactive)
      (set!frame-message (*current-frame*) "")
      (set!frame-keymap-state (*current-frame*) #f)
      ;; "Avoid adding the region to the window selection" -
      ;; `(let (select-active-regions) (deactivate-mark))`.
      (parameterize ((*select-active-regions* #f))
        (deactivate-mark))
      (signal-quit))

    ;; GNU Emacs's `view-read-only' (`files.el:815`). **A named
    ;; placement departure**: it is files.el's variable, but its reader
    ;; is this library's `read-only-mode` and `simple.scm` is below
    ;; `files.scm` - the same move `page-delimiter` took into
    ;; `paragraphs.scm`.
    (define-custom view-read-only #f
      "Non-nil means buffers visiting files read-only do so in view mode.
In fact, this means that all read-only buffers normally have
View mode enabled, including buffers that are read-only because
you visit a file you cannot alter, and buffers you make read-only
using \\[read-only-mode]."
      :type 'boolean :group 'view)

    (define (view-read-only-p)
      ;; VIEW-READ-ONLY's value for the current buffer: the buffer-local
      ;; one when set - `view--disable` kills it and `read-only-mode`
      ;; below sets it - else the global option. Emacs reads the symbol
      ;; and gets this for free; a parameter plus a buffer-local half
      ;; needs the read spelled out.
      ;;--------------------------------------------------------------
      (buffer-local-value (current-buffer) 'view-read-only (view-read-only)))

    (define *view-mode-active-function* (make-parameter #f))
    (define *view-mode-enter-function* (make-parameter #f))
    (define *view-exit-and-edit-function* (make-parameter #f))
    ;; ^ Seams onto `(schemacs view)`, which is above this library:
    ;; `read-only-mode`'s two view-read-only branches call View mode's
    ;; commands, as the C's call their autoloaded definitions. view.scm
    ;; installs the three at load; a session without it gets an error
    ;; naming the missing command, as with every seam.

    ;; GNU Emacs's `read-only-mode` (`simple.el:11267`), which used to be
    ;; called `toggle-read-only`. The buffer's text cannot be changed
    ;; while it is on, and undo will not touch it either. `:variable
    ;; buffer-read-only` is the C's: the mode's state *is* the buffer's
    ;; read-only flag.
    (define-minor-mode read-only-mode
      "Change whether the current buffer is read-only.

If buffer is read-only and `view-read-only' is non-nil, enter
view mode.

Do not call this from a Lisp program unless you really intend to
do the same thing as the \\[read-only-mode] command, including
possibly enabling or disabling View mode.  Also, note that this
command works by setting the variable `buffer-read-only`, which
does not affect read-only regions caused by text properties.  To
ignore read-only status in a Lisp program (whether due to text
properties or buffer state), bind `inhibit-read-only' temporarily
to a non-nil value.

Reverting a buffer will keep the read-only status set by using
this command."
      :variable
      (lambda () (buffer-read-only? (current-buffer)))
      (lambda (v) (set!buffer-read-only (current-buffer) v))
      ;; "We're saving this value here so that we can restore the
      ;; readedness state after reverting the buffer to the value that's
      ;; been explicitly set by the user."
      (set-buffer-local-value! (current-buffer) 'read-only-mode--state
                               (buffer-read-only? (current-buffer)))
      (let ((view-active (*view-mode-active-function*)))
        (cond
         ((and (not (buffer-read-only? (current-buffer)))
               view-active (view-active))
          ;; `(read-only-mode 'toggle)' is what `bindings.el`'s
          ;; `mode-line-toggle-read-only` calls; the generated command
          ;; reads the symbol as "flip it".
          (let ((f (*view-exit-and-edit-function*)))
            (if f (f) (error "View-exit-and-edit is not available")))
          ;; "Must leave view mode."
          (set-buffer-local-value! (current-buffer) 'view-read-only #t))
         ((and (buffer-read-only? (current-buffer))
               (view-read-only-p)
               ;; "If view-mode is already active, `view-mode-enter' is
               ;; a nop."
               (not (and view-active (view-active)))
               (not (eq? (get (major-mode) 'mode-class) 'special)))
          (let ((f (*view-mode-enter-function*)))
            (if f (f) (error "view-mode-enter is not available")))))))

    (define-custom *exchange-point-and-mark-highlight-region*
      ;; GNU Emacs's `exchange-point-and-mark-highlight-region':
      ;; whether exchanging the point and the mark also activates the
      ;; region. Setting it to #f swaps the meanings of C-x C-x with and
      ;; without a prefix argument.
      ;;--------------------------------------------------------------
       #t
      "Activate region when exchanging point and mark.

When set to nil, this modifies `exchange-point-and-mark' so that it
doesn't activate the mark if it is not already active, except when there
is a prefix argument.  Setting this variable to nil effectively swaps
the meanings of the presence and absence of a prefix argument to
`exchange-point-and-mark'.

This variable has no effect when Transient Mark mode is off."
      :type 'boolean :group 'editing-basics :version "31.1")

    (define-command (exchange-point-and-mark . rest)
      ;; GNU Emacs's `exchange-point-and-mark' (C-x C-x): put the mark
      ;; where point is now, and point where the mark was - which is how
      ;; you return to where a search started. It works even when the
      ;; mark is not active, and it *reactivates* it, so that the region
      ;; it just went back to is the one you see.
      ;;
      ;; A prefix argument does the opposite: it leaves the mark
      ;; inactive. Unless `exchange-point-and-mark-highlight-region' is
      ;; off, in which case a prefix argument is what activates it -
      ;; Emacs's `(xor arg ...)' below, which is the whole of that
      ;; variable's meaning.
      ;;
      ;; **ARG is optional**, as `(exchange-point-and-mark &optional arg)'
      ;; makes it (`simple.el:7577'): `cmacexp.el:182' calls it with no
      ;; argument, and a required parameter made that a wrong-number
      ;; error.
      "Put the mark where point is now, and point where the mark is now."
      (interactive "P")
      (let ((arg (if (pair? rest) (car rest) #f))
            (omark (mark #t))
            (region-was-active (region-active-p)))
        (if (not omark)
            (error "No mark set in this buffer")
            (begin
              (set-mark (buffer-pt (current-buffer)))
              (set-point (current-buffer) omark)
              (if (eq? (and arg #t)
                       (not (if (*exchange-point-and-mark-highlight-region*)
                                (region-active-p)
                                region-was-active)))
                  (deactivate-mark)
                  (activate-mark))))))

        (define-custom *next-screen-context-lines* 2
          "Number of lines of continuity when scrolling by screenfuls."
          :type 'integer
          :group 'windows)
    ;; ^ GNU Emacs's `next-screen-context-lines', which `window.c:9300'
    ;; declares as a DEFVAR_INT defaulting to 2: "Number of lines of
    ;; continuity when scrolling by screenfuls". It is what a
    ;; near-full-screen scroll leaves visible at the far edge.

    ;; The two are named as GNU Emacs's `window.el:10953' and `:11007' name
    ;; them: `scroll-up-command' "Scroll text of selected window upward" -
    ;; the text moves up, which is toward the *end* of the buffer - and
    ;; `scroll-down-command' scrolls downward, toward the beginning. Emacs
    ;; binds C-v to the first and M-v to the second
    ;; (`bindings.el:1404-1405' binds `[prior]' and `[next]' to the same
    ;; two), and this tree's names were the other way round: the command
    ;; bound to C-v was named `scroll-down-command', so M-x showed the
    ;; name Emacs gives the *other* key.
    ;;
    ;; The *number of lines* is `scroll_command''s (`window.c:6975'), and
    ;; it is not the same for the two ways the command is called:
    ;;
    ;;   * with no prefix, the near-full-screen amount - and
    ;;     `window_scroll_line_based' multiplies it out from the window's
    ;;     height: "If scrolling screen-fulls, compute the number of lines
    ;;     to scroll from the window's height" - `n *= max (1, ht -
    ;;     nscls)', where `ht' is the window's internal height (its height
    ;;     less the mode line, which is `window-body-height' here) and
    ;;     `nscls' is `next-screen-context-lines', 2 by default
    ;;     (`window.c:9302'). So the amount *is* the window's height less
    ;;     two, and grows with the window.
    ;;   * with a *numeric* prefix, `whole' is false and the
    ;;     multiplication is not done: the command scrolls exactly that
    ;;     many lines (`window.c:7002-7005' - "NILP (n)" gives the whole
    ;;     screen, anything else passes `n * direction' straight through).
    ;;
    ;; This tree multiplied in both cases, so `C-u 3 M-v' scrolled three
    ;; screenfuls where Emacs scrolls three *lines*.

    (define (scroll-amount uarg window)
      ;; The number of lines to scroll: the near-full-screen amount when
      ;; no prefix was typed, its negative for the atom `-', and exactly
      ;; the prefix's numeric value otherwise - `scroll_command''s three
      ;; cases (`window.c:7002-7005'), in its order.
      ;;--------------------------------------------------------------
      (let* ((vheight (window-body-height window))
             (full (max 1 (- vheight (*next-screen-context-lines*)))))
        (cond ((not uarg) full)
              ((eq? uarg '-) (- full))
              (else (uarg->integer 1 uarg)))))

    (define (window-move-lines ed pos n)
      ;; POS moved N lines - forward when N is positive, backward when it
      ;; is negative - stopping at the ends of the buffer. The walk
      ;; steps one line break at a time, as the renderer's row walk does,
      ;; so crossing N lines costs those lines.
      ;;
      ;; GNU Emacs reaches this through `vmotion' (`indent.c'), which
      ;; measures *screen* lines and so differs when a line wraps; the
      ;; arithmetic here is line arithmetic, as the two commands below
      ;; have always been - the wrapped case is what `scroll-to-cursor!'
      ;; handles after the fact.
      ;;--------------------------------------------------------------
      (if (<= n 0)
          (let loop ((n (- n)) (pos pos))
            (if (or (<= n 0) (= pos (buffer-beg ed)))
                pos
                (loop (- n 1)
                      (text-editor-get-start-of-line ed (- pos 1)))))
          (let loop ((n n) (pos pos))
            (if (<= n 0)
                pos
                (let ((end (text-editor-get-end-of-line ed pos)))
                  (if (< end (buffer-z ed))
                      (loop (- n 1) (+ end 1))
                      pos))))))

    ;;----------------------------------------------------------------
    ;; `decode-time''s accessors (`simple.el:11509'): Emacs's
    ;; `(cl-defstruct ... :type list)' answers nine `nth' wrappers, and
    ;; so do these - a nil struct answers nil rather than raising, which
    ;; is what `(nth N nil)' is in Elisp.
    ;;----------------------------------------------------------------
    (define (%decoded-time-ref time n)
      (nth n (or time '())))
    (define (decoded-time-second time) (%decoded-time-ref time 0))
    (define (decoded-time-minute time) (%decoded-time-ref time 1))
    (define (decoded-time-hour time) (%decoded-time-ref time 2))
    (define (decoded-time-day time) (%decoded-time-ref time 3))
    (define (decoded-time-month time) (%decoded-time-ref time 4))
    (define (decoded-time-year time) (%decoded-time-ref time 5))
    (define (decoded-time-weekday time) (%decoded-time-ref time 6))
    (define (decoded-time-dst time) (%decoded-time-ref time 7))
    (define (decoded-time-zone time) (%decoded-time-ref time 8))

    ;; The setters `setf` needs for the nine fields: Emacs's
    ;; `cl-defstruct` gives the structure `setf` places, and the
    ;; `time-date.el` ports below `setf` them. The registration is what
    ;; turns the name into a setter procedure for `(setf
    ;; (decoded-time-...) ...)`; the names are private because the
    ;; public spelling is the `setf` place.
    (define (%decoded-time-set! time n value)
      (let loop ((tail time) (i n))
        (if (or (not (pair? tail)) (< i 0))
            (error "Wrong type argument: listp, ~a" time)
            (if (= i 0)
                (begin (set-car! tail value) value)
                (loop (cdr tail) (- i 1))))))
    (define (%set-decoded-time-second! time value)
      (%decoded-time-set! time 0 value))
    (define (%set-decoded-time-minute! time value)
      (%decoded-time-set! time 1 value))
    (define (%set-decoded-time-hour! time value)
      (%decoded-time-set! time 2 value))
    (define (%set-decoded-time-day! time value)
      (%decoded-time-set! time 3 value))
    (define (%set-decoded-time-month! time value)
      (%decoded-time-set! time 4 value))
    (define (%set-decoded-time-year! time value)
      (%decoded-time-set! time 5 value))
    (define (%set-decoded-time-weekday! time value)
      (%decoded-time-set! time 6 value))
    (define (%set-decoded-time-dst! time value)
      (%decoded-time-set! time 7 value))
    (define (%set-decoded-time-zone! time value)
      (%decoded-time-set! time 8 value))
    (gv-define-simple-setter decoded-time-second %set-decoded-time-second!)
    (gv-define-simple-setter decoded-time-minute %set-decoded-time-minute!)
    (gv-define-simple-setter decoded-time-hour %set-decoded-time-hour!)
    (gv-define-simple-setter decoded-time-day %set-decoded-time-day!)
    (gv-define-simple-setter decoded-time-month %set-decoded-time-month!)
    (gv-define-simple-setter decoded-time-year %set-decoded-time-year!)
    (gv-define-simple-setter decoded-time-weekday %set-decoded-time-weekday!)
    (gv-define-simple-setter decoded-time-dst %set-decoded-time-dst!)
    (gv-define-simple-setter decoded-time-zone %set-decoded-time-zone!)

    (define *process-file-side-effects* (make-parameter #t))
    ;; ^ GNU Emacs's `process-file-side-effects` (`simple.el:5268`):
    ;; `defvar` whose docstring says "You should only ever change this
    ;; variable with a let-binding", so it is a parameter here.  TRAMP's
    ;; `process-file` skeleton tests it before flushing file caches.

    (define-custom *process-file-return-signal-string* #f
      "Whether to return a string describing the signal interrupting a process.
When a process returns an exit code greater than 128, it is
interpreted as a signal.  `process-file' requires returning a
string describing this signal.
Since there are processes violating this rule, returning exit
codes greater than 128 which are not bound to a signal,
`process-file' returns the exit code as natural number also in
this case.  Setting this user option to non-nil forces
`process-file' to interpret such exit codes as signals, and to
return a corresponding string."
      :version "28.1" :type 'boolean)

    (define (string-empty-p string)
      ;; GNU Emacs's `string-empty-p` (`simple.el:11590'): "Check whether
      ;; STRING is empty." The defsubst's whole body is `(string= string
      ;; "")`, so that is the whole of this.
      ;;--------------------------------------------------------------
      (string=? string ""))

    (define-command (scroll-up-command uarg)
      ;; Scroll the view toward the end of the buffer, a page at a time.
      ;; Reports "End of buffer" when the view cannot scroll further.
      ;;
      ;; **A page is a page of *screen* lines**, which is
      ;; `window_scroll_pixel_based` (`window.c`) through
      ;; `window_scroll`: the seam `xdisp.scm` installs is that
      ;; function, because a screen line is a display fact and this
      ;; library is below the display. What follows after the seam is
      ;; the line arithmetic this command used to do on its own, kept
      ;; for a window with no display to ask (`window-move-lines`
      ;; measures *lines*, so it overshoots on a wrapped buffer).
      "Scroll text of selected window upward."
      (interactive "P")
      (let* ((frame (*current-frame*))
             (window (selected-window))
             (n (scroll-amount uarg window))
             (scroll (*window-scroll-function*)))
        (if scroll
            (when (eq? (scroll window n) 'end)
              (set!frame-message frame "; End of buffer"))
            (let* ((ed (window-buffer window))
                   (vheight (window-body-height window))
                   (old (marker-position (%window-start window)))
                   (new (window-move-lines ed old n)))
              (if (<= new old)
                  (set!frame-message frame "; End of buffer")
                  (begin
                    (set-window-start! window new)
                    (let ((point (buffer-pt ed))
                          (bottom (window-move-lines ed new vheight)))
                      (when (or (< point new) (>= point bottom))
                        (set-point ed new)))))))))

    (define-command (scroll-down-command uarg)
      ;; Scroll the view toward the beginning of the buffer, the mirror of
      ;; `scroll-up-command` - and a page of *screen* lines for the same
      ;; reason; see the seam's note there.
      "Scroll text of selected window downward."
      (interactive "P")
      (let* ((frame (*current-frame*))
             (window (selected-window))
             (n (scroll-amount uarg window))
             (scroll (*window-scroll-function*)))
        (if scroll
            (when (eq? (scroll window (- n)) 'beginning)
              (set!frame-message frame "; Beginning of buffer"))
            (let* ((ed (window-buffer window))
                   (vheight (window-body-height window))
                   (old (marker-position (%window-start window)))
                   (new (window-move-lines ed old (- n))))
              (if (= new old)
                  (set!frame-message frame "; Beginning of buffer")
                  (begin
                    (set-window-start! window new)
                    (let ((point (buffer-pt ed))
                          (bottom (window-move-lines ed new vheight)))
                      (when (or (< point new) (>= point bottom))
                        (set-point
                         ed (window-move-lines ed new (- vheight 1)))))))))))
	
	(define-command (toggle-truncate-lines arg)
      "Toggle truncating of long lines for the current buffer.
When truncating is off, long lines are folded.
With prefix argument ARG, truncate long lines if ARG is positive,
otherwise fold them.  Note that in side-by-side windows, this
command has no effect if `truncate-partial-width-windows' is
non-nil."
      ;; `simple.el:9341'. It is an M-x command there, bound to nothing -
      ;; so it is here, where the buffer's `truncate-lines' lives. The
      ;; `visual-line-mode' state it refuses to fight is the mode defined
      ;; below.
      (interactive (list (current-prefix-arg)))
      (let ((truncate
             (if (not arg)
                 (not (buffer-truncate-lines (current-buffer)))
                 (> (uarg->integer 1 arg) 0))))
        (set!buffer-truncate-lines (current-buffer) truncate)
        (unless truncate
          ;; turning folding back on clears the `hscroll' of every window
          ;; showing the buffer, as `walk-windows' does (`simple.el:9359')
          (let ((buffer (current-buffer)))
            (for-each
             (lambda (window)
               (when (eq? buffer (window-buffer window))
                 (set-window-hscroll! window 0)))
             (window-list (*current-frame*)))))
        (set!frame-message
         (*current-frame*)
         (string-append "Truncate long lines "
                        (if truncate "enabled" "disabled")))))

    ;; `window-end` is `xdisp.c`'s and this library is below it; the
    ;; seam lets `end-of-buffer` ask Emacs's question ("is the end of
    ;; the buffer already on screen?") without importing upward.
    (define *window-end-function* (make-parameter #f))

    ;; GNU Emacs's `beginning-of-buffer` (`simple.el:1388`). **It does
    ;; not set the window's start.** It pushes the mark and moves point;
    ;; the redisplay's own recentring is what brings the beginning into
    ;; view. The version this replaces called `set-window-start!`, which
    ;; sets `w->update_mode_line` - so every `M-<` rebuilt the frame's
    ;; menu bar, and with a Magit buffer's menus that took seconds.
    (define-command (beginning-of-buffer . args)
      "Move point to the beginning of the buffer.
With numeric arg N, put point N/10 of the way from the beginning.
If the buffer is narrowed, this command uses the beginning of the
accessible part of the buffer.

Push mark at previous position, unless either a \\[universal-argument] prefix
is supplied, or Transient Mark mode is enabled and the mark is active."
      (interactive (list (current-prefix-arg)))
      (let ((arg (if (pair? args) (car args) #f)))
        (or (pair? arg)
            (region-active-p)
            (push-mark))
        (let ((size (- (point-max) (point-min))))
          (goto-char (if (and arg (not (pair? arg)))
                         (+ (point-min) 1
                            (quotient (* size (prefix-numeric-value arg)) 10))
                         (point-min))))
        (if (and arg (not (pair? arg))) (forward-line 1))))

    ;; GNU Emacs's `end-of-buffer` (`simple.el:1408`): `scroll-minibuffer-
    ;; conservatively` is not carried (its default nil makes the -3 arm
    ;; the one taken), and `window-end` arrives through the seam above.
    (define-command (end-of-buffer . args)
      "Move point to the end of the buffer.
With numeric arg N, put point N/10 of the way from the end.
If the buffer is narrowed, this command uses the end of the
accessible part of the buffer.

Push mark at previous position, unless either a \\[universal-argument] prefix
is supplied, or Transient Mark mode is enabled and the mark is active."
      (interactive (list (current-prefix-arg)))
      (let ((arg (if (pair? args) (car args) #f)))
        (or (pair? arg) (region-active-p) (push-mark))
        (let ((size (- (point-max) (point-min))))
          (goto-char (if (and arg (not (pair? arg)))
                         (- (point-max)
                            (quotient (* size (prefix-numeric-value arg)) 10))
                         (point-max))))
        (cond ((and arg (not (pair? arg))) (forward-line 1))
              ((and (eq? (current-buffer) (window-buffer (selected-window)))
                    (> (point)
                       (let ((end-fn (*window-end-function*)))
                         (if end-fn
                             (end-fn (selected-window))
                             (point-max)))))
               (overlay-recenter (point))
               (recenter -3)))))

    ;;----------------------------------------------------------------
    ;; Kill ring and word motion
    ;;
    ;; The kill ring follows mg's `yank.c` model: a single kill buffer
    ;; where consecutive kills accumulate (the CFKILL protocol from
    ;; mg's yank.c: the kill buffer is cleared only when the previous
    ;; command was not a kill), forward kills append at the end and
    ;; backward kills prepend at the front. A multi-entry ring with
    ;; M-y cycling can be added later.
    ;;
    ;; The CFKILL protocol needs two flags, not one, because a kill has
    ;; to be able to ask about the command *before* it: mg's command
    ;; loop keeps `thisflag' (set by the command that just ran) and
    ;; `lastflag' (what the running command sees) and rotates them at
    ;; the top of every command (mg's main.c:328, "lastflag = thisflag;
    ;; thisflag = 0"). The frontend rotates them in `dispatch-action',
    ;; which is the one place a command is invoked from the keyboard.
    ;;------------------------------------------------------------------

    (define *this-command*
      ;; The command being run: GNU Emacs's `this-command', which the
      ;; command loop sets before a command and - this is the part that
      ;; matters - *the command itself may set again*, and which the loop
      ;; then makes `last-command'.
      ;;
      ;; That is how a kill run is joined: `kill-region' sets it to
      ;; itself, so a command that kills is seen as `kill-region' by the
      ;; next one whatever key ran it. It is also how `yank-pop' can be
      ;; repeated - it sets it to `yank', so the next M-y still looks like
      ;; one - and why the ring may be gone round and round.
      ;;
      ;; It replaces mg's `*this-command-kill*'/`*last-command-kill*'
      ;; pair, which was the same idea for the one thing mg needed it
      ;; for.
      ;;--------------------------------------------------------------
      (make-parameter #f))

    (define *real-this-command*
      ;; GNU Emacs's `real-this-command' (`keyboard.c:14378'): "The
      ;; command for which the command loop is currently running", set
      ;; beside `this-command' (`:1507') and *not* changed when the
      ;; command itself changes `this-command'. That difference is what
      ;; `electric-indent-save-hook' reads it for: a yank or a save is
      ;; still that command even if it renames itself.
      ;;--------------------------------------------------------------
      (make-parameter #f))

    (define *real-last-command* (make-parameter #f))
    ;; ^ GNU Emacs's `real-last-command' (`keyboard.c'): the command
    ;; before the current one, as `*real-this-command*`'s predecessor.
    ;; `prefix-command-preserve-state` copies it into `real-this-command`.

    (define *non-essential* (make-parameter #f))
    ;; ^ GNU Emacs's `non-essential' (`simple.el:7699`): non-nil while
    ;; doing work whose failure is not the user's business (Tramp and
    ;; `project-vc` read it); dynamically bound.

    (define *this-original-command*
      ;; GNU Emacs's `this-original-command' (`keyboard.c:14397'): "The
      ;; command before remapping, if the command that was run was the
      ;; result of remapping." The command loop records it just before
      ;; setting `this-command' (`keyboard.c:1493'), and unlike
      ;; `real-this-command' it is the *binding* the key had, not the
      ;; command after `command-remapping'.
      ;;--------------------------------------------------------------
      (make-parameter #f))

    (define (kill-range ed start end forward?)
      ;; Kill (cut) the text between the character indices START and END
      ;; and return it. This is the shared middle of the commands that
      ;; kill: the word kills, and `kill-line'.
      ;;
      ;; It was mg's, over a single kill *buffer*, and is now a thin layer
      ;; over Emacs's kill *ring* - `kill-append' on a run of kills and
      ;; `kill-new' to start one. The callers did not change.
      ;;
      ;; Emacs's rule is `(kill-append string (< end beg))' with BEG the
      ;; mark and END point, so BEFORE-P is true when the text being
      ;; killed lies *before* what was killed last - a backward kill.
      ;; FORWARD? says the same thing here, the other way up.
      ;;--------------------------------------------------------------
      (let* ((text (make-buffer-string ed start end)))
        (if (eq? (*last-command*) kill-region)
            (kill-append text (not forward?))
            (kill-new text))
        ;; "Any command that calls this function is a kill command": it
        ;; says so by becoming `kill-region' for the next one.
        (*this-command* kill-region)
        (delete-region start end)
        text))

    (define-command (backward-word . rest)
      ;; GNU Emacs's `backward-word' (`simple.el:8947'): "Move backward
      ;; until encountering the beginning of a word." One line of
      ;; `forward-word', which is `syntax.c''s DEFUN and this tree's
      ;; `syntax.scm''s, with the count negated.
      "Move backward until encountering the beginning of a word.
With argument ARG, do this that many times.
If ARG is omitted or nil, move point backward one word.

The word boundaries are normally determined by the buffer's
syntax table and character script (according to
`char-script-table'), but `find-word-boundary-function-table',
such as set up by `subword-mode', can change that.  If a Lisp
program needs to move by words determined strictly by the syntax
table, it should use `backward-word-strictly' instead.  See Info
node `(elisp) Word Motion' for details."
      (interactive "^p")
      (forward-word (- (let ((arg (if (pair? rest) (car rest) #f)))
                         (if arg arg 1)))))

    (define-command (kill-word count)
      ;; Like mg's `delfword` (word.c:397): kill from point to the end
      ;; of the next word. The N words are one kill, so they accumulate
      ;; into the kill buffer as a single entry.
      "Kill N words forward from point."
      (interactive "p")
      (let* ((ed (current-buffer))
             (start (buffer-pt ed))
             (end (word-run-end ed count)))
        (when (< start end)
          (kill-range ed start end #t))))

    (define-command (backward-kill-word count)
      ;; Like mg's `delbword` (word.c:453): kill from the start of the
      ;; previous word to point.
      "Kill N words backward from point."
      (interactive "p")
      (let* ((ed (current-buffer))
             (end (buffer-pt ed))
             (start (word-run-start ed count)))
        (when (< start end)
          (kill-range ed start end #f))))

    ;;----------------------------------------------------------------
    ;; The kill ring
    ;;
    ;; GNU Emacs's `simple.el', the same banner: `kill-ring' is a *list*
    ;; of the last `kill-ring-max' kills, most recent first, with
    ;; `kill-ring-yank-pointer' pointing into it at the entry the next
    ;; `yank' would use. It replaces mg's single `*kill-buffer*', whose
    ;; CFKILL accumulation was the same idea with nowhere to rotate to -
    ;; so there was no M-y.
    ;;
    ;; The rule that makes consecutive kills join is worth stating,
    ;; because it is not where it looks. `kill-region' tests
    ;; `(eq last-command 'kill-region)' and then **sets `this-command' to
    ;; `kill-region'** - so a command that kills *renames itself*, and the
    ;; next command sees a kill as the last one whatever key ran it. That
    ;; is what `*last-command-kill*' is here: mg's flag, rotated by the
    ;; command loop, set by everything that kills.
    ;;--------------------------------------------------------------

    (define *kill-ring*
      ;; GNU Emacs's `kill-ring': the killed texts, most recent first.
      ;;--------------------------------------------------------------
      (make-parameter '()))

    (define *kill-ring-yank-pointer*
      ;; GNU Emacs's `kill-ring-yank-pointer`: a *tail* of `kill-ring',
      ;; the entry the next `yank' takes and the place `yank-pop'
      ;; rotates from. A tail rather than an index, as in Emacs, because
      ;; that is what `kill-new' can set in one move.
      ;;--------------------------------------------------------------
      (make-parameter '()))

    (define-custom *kill-ring-max*
      ;; GNU Emacs's `kill-ring-max': how many kills are kept. 120 on
      ;; Emacs 31, which is where this number comes from.
      ;;--------------------------------------------------------------
       120
      "Maximum length of kill ring before oldest elements are thrown away."
      :type 'natnum :group 'killing :version "29.1")

    (define-custom *kill-do-not-save-duplicates*
      ;; GNU Emacs's `kill-do-not-save-duplicates', off by default: when
      ;; it is on, killing text that is already the front of the ring
      ;; does not add it again.
      ;;--------------------------------------------------------------
       #f
      "If non-nil, don't add a string to `kill-ring' if it duplicates the last one.
The comparison is done using `equal-including-properties'."
      :type 'boolean :group 'killing :version "23.2")

    (define-custom *kill-whole-line*
      ;; GNU Emacs's `kill-whole-line' (simple.el:6762, a defcustom):
      ;; "If non-nil, `kill-line' with no arg at start of line kills
      ;; the whole line. This variable also affects `kill-visual-line'
      ;; in the same way as it does `kill-line'." Off, as Emacs's
      ;; default is; `defcustom' is spelled a parameter here, the
      ;; customize machinery behind it not being ported.
      ;;--------------------------------------------------------------
       #f
      "If non-nil, `kill-line' with no arg at start of line kills the whole line.
This variable also affects `kill-visual-line' in the same way as
it does `kill-line'."
      :type 'boolean :group 'killing)

    (define-custom *kill-read-only-ok*
      ;; GNU Emacs's `kill-read-only-ok', off by default: when it is on,
      ;; a kill from a read-only buffer puts the text in the ring and
      ;; says so instead of signalling.
      ;;--------------------------------------------------------------
       #f
      "Non-nil means don't signal an error for killing read-only text."
      :type 'boolean :group 'killing)

    ;; The window-system cut and paste hooks, simple.el:5666 and :5677 -
    ;; "Function to call to make a killed region available to other
    ;; programs" and its paste-side counterpart, which answers "text
    ;; cut from other programs" or nil when none has been provided.
    ;; Their defaults are `select.el''s `gui-select-text' and
    ;; `gui-selection-value', which this library imports; a text
    ;; terminal's backend answers #f under them, so they are no-ops
    ;; there, which is what `emacs -nw' does.
    (define *interprogram-cut-function* (make-parameter gui-select-text))
    (define *interprogram-paste-function* (make-parameter gui-selection-value))

    (define *select-active-regions*
      ;; GNU Emacs's `select-active-regions', on by default: whether an
      ;; active region is put in the window system's PRIMARY selection -
      ;; on deactivation (`deactivate-mark') and, on the C side, after
      ;; each command. keyboard.c declares it (a DEFVAR_LISP defaulting
      ;; to t, `keyboard.c:14361'), and the command-loop half that reads
      ;; it after every command is not ported; `deactivate-mark' below
      ;; is the only reader here.
      ;;--------------------------------------------------------------
      (make-parameter #t))

    (define-custom *yank-pop-change-selection*
      ;; GNU Emacs's `yank-pop-change-selection', off by default:
      ;; whether rotating the kill ring - usually with `yank-pop' - also
      ;; copies the new kill to the window system selection.
      ;;--------------------------------------------------------------
       #f
      "Whether rotating the kill ring changes the window system selection.
If non-nil, whenever the kill ring is rotated (usually via the
`yank-pop' command), Emacs also calls `interprogram-cut-function'
to copy the new kill to the window system selection."
      :type 'boolean :group 'killing :version "23.1")

    (define (kill-new string . args)
      ;; GNU Emacs's `kill-new': make STRING the latest kill, and point
      ;; the yank pointer at it. REPLACE - false unless passed - replaces
      ;; the front of the ring rather than adding a new entry, which is
      ;; how a run of kills becomes one entry.
      ;;
      ;; Emacs also offers the string to the window system here
      ;; (`interprogram-cut-function'), which is what makes M-w visible
      ;; to other programs: its default, `gui-select-text', puts the
      ;; text on the clipboard.
      ;;
      ;; Not ported: `kill-transform-function' (its default is to pass
      ;; the string through) and `menu-bar-update-yank-menu' (there is
      ;; no menu bar), and `save-interprogram-paste-before-kill', off by
      ;; default - the block that saves what other programs have on the
      ;; clipboard before a kill replaces the ring.
      ;;--------------------------------------------------------------
      (let ((replace (if (pair? args) (car args) #f)))
        ;; `equal-including-properties''s empty-ring case: in Elisp
        ;; `(car nil)' is nil, and nil is not equal to STRING, so an
        ;; empty ring always takes the new entry.
        (unless (and (*kill-do-not-save-duplicates*)
                     (pair? (*kill-ring*))
                     (equal? string (car (*kill-ring*))))
          (if (and replace (pair? (*kill-ring*)))
              (set-car! (*kill-ring*) string)
              (*kill-ring* (add-to-history (*kill-ring*) string
                                           (*kill-ring-max*) #t))))
        (*kill-ring-yank-pointer* (*kill-ring*))
        (if (*interprogram-cut-function*)
            ((*interprogram-cut-function*) string))
        string))

    (define (kill-append string before-p)
      ;; GNU Emacs's `kill-append': add STRING to the latest kill, or -
      ;; BEFORE-P - in front of it. This is the consecutive-kill case, and
      ;; the reason two C-k's paste as two lines rather than one.
      ;;
      ;; Emacs decides whether to replace the front of the ring by whether
      ;; the text being appended to came from a `yank-handler'; there is
      ;; no `yank-handler' here, so it always replaces, which is what its
      ;; expression comes to without one.
      ;;
      ;; An empty ring: Elisp's `cur' is nil then, and `(concat nil s)'
      ;; is s - so the first kill-append onto an empty ring appends
      ;; nothing.
      ;;--------------------------------------------------------------
      (let ((cur (if (pair? (*kill-ring*)) (car (*kill-ring*)) "")))
        (kill-new (if before-p
                      (string-append string cur)
                      (string-append cur string))
                  #t)))

    (define (current-kill n . args)
      ;; GNU Emacs's `current-kill': the Nth kill counting back from the
      ;; yank pointer, which is moved to it unless DO-NOT-MOVE says not
      ;; to. `(current-kill 0)' is "the latest kill".
      ;;
      ;; The ring maths is Emacs's: the pointer is a tail, and
      ;; `(mod (- n (length pointer)) (length ring))' turns "N back from
      ;; the pointer" into a distance from the front of the list. The
      ;; arithmetic wraps, which is what makes M-y keep going round.
      ;;
      ;; A kill with N zero asks the window system first: if another
      ;; program has provided text since Emacs last looked
      ;; (`interprogram-paste-function'), that text becomes the latest
      ;; kill and is what is yanked.
      ;;--------------------------------------------------------------
      (let ((do-not-move (if (pair? args) (car args) #f)))
        (let ((interprogram-paste (and (= n 0)
                                       (*interprogram-paste-function*)
                                       ((*interprogram-paste-function*)))))
          (if interprogram-paste
              (begin
                ;; Disable the interprogram cut function when we add the
                ;; new text to the kill ring, so Emacs doesn't try to own
                ;; the selection, with identical text. Also disable the
                ;; interprogram paste function, so that `kill-new'
                ;; doesn't call it repeatedly.
                (parameterize ((*interprogram-cut-function* #f)
                               (*interprogram-paste-function* #f))
                  ;; Emacs's `(listp interprogram-paste)': the function
                  ;; may answer a list of strings, the first of which is
                  ;; the paste and the rest of which join the ring.
                  (if (pair? interprogram-paste)
                      ;; Use `reverse' to avoid modifying external data.
                      (for-each kill-new (reverse interprogram-paste))
                      (kill-new interprogram-paste)))
                (car (*kill-ring*)))
              (begin
                ;; Emacs's `(or kill-ring (error ...))': `'()' is true in Scheme, so
                ;; the test has to be `pair?' - the empty ring signals
                ;; "Kill ring is empty" and nothing else reaches the
                ;; `modulo' below.
                (or (pair? (*kill-ring*)) (error "Kill ring is empty"))
                (let ((element
                       (nthcdr (modulo (- n (length (*kill-ring-yank-pointer*)))
                                       (length (*kill-ring*)))
                               (*kill-ring*))))
                  (unless do-not-move
                    (*kill-ring-yank-pointer* element)
                    (when (and (*yank-pop-change-selection*)
                               (> n 0)
                               (*interprogram-cut-function*))
                      ((*interprogram-cut-function*) (car element))))
                  (car element)))))))

    (define (kill-region-arguments)
      ;; The BEG and END the region commands work on, in Emacs's order:
      ;; the mark first, then point - "Pass mark first, then point,
      ;; because the order matters when calling `kill-append'". It is
      ;; Emacs's interactive form, which asks for the region and answers
      ;; #f when there is no mark to make one from.
      ;;
      ;; An *empty* region is not a mistake: GNU Emacs's `C-w' with point
      ;; on the mark puts the empty string in the kill ring and does
      ;; nothing else, which is worth knowing before "why did my kill ring
      ;; stop pasting?".
      ;;--------------------------------------------------------------
      (let ((mark (mark #f)))   ; signals when the mark is not active
        (and mark
             (list mark (buffer-pt (current-buffer))))))

    (define (buffer-substring--filter beg end delete)
      ;; GNU Emacs's `buffer-substring--filter` (`simple.el:5647`): "Default
      ;; function to use for `filter-buffer-substring-function'. Also
      ;; respects the obsolete wrapper hook `filter-buffer-substring-functions'."
      ;;
      ;; **The `save-excursion` and the `goto-char beg` are the whole
      ;; point of it.** With DELETE the region goes through
      ;; `delete-and-extract-region` *from BEG*, so the deletion records a
      ;; **positive** position and undoing it leaves point at the start of
      ;; what was killed - however far the command had moved point first.
      ;; `kill-line` moves point to the far end of what it kills and says
      ;; why (`simple.el:6800`: "It is better to move point to the other
      ;; end of the kill before killing"), and this is what makes that
      ;; harmless. Deleting with a plain `delete-region` instead records
      ;; the sign of wherever point happened to be, and undo then lands in
      ;; the wrong place.
      ;;--------------------------------------------------------------
      (if delete
          (save-excursion
            (goto-char beg)
            (delete-and-extract-region beg end))
          (buffer-substring beg end)))

    (define *filter-buffer-substring-function* (make-parameter
                                                 buffer-substring--filter))
    ;; ^ GNU Emacs's `filter-buffer-substring-function` (`simple.el:5622'):
    ;; "Function to perform the filtering in `filter-buffer-substring'."
    ;; A `defvar' whose callers are the kill commands; a major mode
    ;; `setq-local`s it to strip its own properties (magit-section does),
    ;; which the reader below honours through a buffer slot.

    (define (filter-buffer-substring-function)
      ;; The variable above, read buffer-locally: a mode's own value wins
      ;; over the global one - `setq-local`'s semantics, the defvar-local
      ;; storage rule (AGENTS.md).
      ;;--------------------------------------------------------------
      (let ((buffer (current-buffer)))
        (if (and buffer
                 (local-variable-p 'filter-buffer-substring-function buffer))
            (buffer-local-value buffer 'filter-buffer-substring-function)
            (*filter-buffer-substring-function*))))

    (define (filter-buffer-substring beg end . delete-arg)
      ;; GNU Emacs's `filter-buffer-substring` (`simple.el:5627`): "Copy
      ;; text of the buffer between START and END, then delete it if
      ;; DELETE is non-nil." **Not carried**: the obsolete
      ;; `filter-buffer-substring-functions` wrapper hook
      ;; (`subr--with-wrapper-hook-no-warnings`); the default function
      ;; all that runs here.
      ;;--------------------------------------------------------------
      (let ((delete (and (pair? delete-arg) (car delete-arg))))
        ((filter-buffer-substring-function) beg end delete)))

    (define-command (kill-region beg end)
      ;; GNU Emacs's `kill-region' (simple.el:5999): "Kill the text
      ;; between BEG and END and put it in the kill ring" - which is
      ;; Emacs's own signature, `(defun kill-region (beg end &optional
      ;; region) ...)' with the interactive spec `(r)'; the earlier
      ;; zero-argument port read the region itself. A kill that runs
      ;; into a read-only buffer does not lose the text: Emacs copies
      ;; it to the ring and then signals, so that the killing commands
      ;; can be used to *copy* out of a read-only buffer - and
      ;; `kill-read-only-ok' turns the signal into a message.
      "Kill (cut) the text between point and mark."
      (interactive "r")
      ;; BEG and END are Emacs positions and the engine's are too, so
      ;; there is nothing to convert: this used to subtract one from
      ;; each, which is what the engine's old zero-based positions
      ;; needed, and it silently killed one character too far to the
      ;; left once the engine went to Emacs's own coordinates.
      (let* ((string (make-buffer-string (current-buffer) beg end))
             (read-only? (buffer-read-only? (current-buffer))))
        ;; The ring takes the text first, as in Emacs, so that a
        ;; read-only buffer still gives up its text.
        (if (and (not read-only?)
                 (eq? (*last-command*) kill-region))
            (kill-append string (< end beg))
            (kill-new string))
        (*this-command* kill-region)
        (set-buffer-local-value! (current-buffer) 'deactivate-mark #t)
        (if read-only?
            (unless (*kill-read-only-ok*)
              (error "Buffer is read-only"))
            ;; the C's `(filter-buffer-substring beg end 'delete)'
            (filter-buffer-substring beg end #t))
        ;; **The answer is nil**, as every arm of Emacs's
        ;; `condition-case' answers nil (`simple.el:5993' ends `nil',
        ;; the read-only arm `(progn (message ...) nil)') - measured:
        ;; `(kill-region 1 4)' is nil in Emacs 31.1. The deleted
        ;; substring was this port's answer before.
        #f))

    (define (copy-region-as-kill beg end)
      ;; GNU Emacs's `copy-region-as-kill': put the text in the kill ring
      ;; without deleting it. The appending rule is the kill one, so M-w
      ;; after a kill extends that kill rather than starting a new entry.
      ;;--------------------------------------------------------------
      (let ((beg (if (markerp beg) (marker-position beg) beg))
            (end (if (markerp end) (marker-position end) end)))
        (let ((string (make-buffer-string (current-buffer) beg end)))
          (if (eq? (*last-command*) kill-region)
              (kill-append string (< end beg))
              (kill-new string))
          ;; M-w does *not* rename itself: Emacs's `copy-region-as-kill' has
          ;; no `(setq this-command ...)', so copying twice makes two
          ;; entries where killing twice makes one.
          (set-buffer-local-value! (current-buffer) 'deactivate-mark #t)
          #f)))

    (define-command (kill-ring-save . args)
      ;; GNU Emacs's `kill-ring-save' (M-w), which is `copy-region-as-kill'
      ;; with a moment of visual feedback - Emacs's
      ;; `indicate-copied-region', which blinks the other end of the
      ;; region. There is no blink here, so it is the copy alone.
      "Save the region as if killed, but don't kill it."
      (interactive)
      (if (pair? args)
          ;; From Lisp: BEG END [REGION]. REGION uses the active region
          ;; instead of BEG and END.
          (let ((region (and (pair? (cdr args)) (pair? (cddr args))
                             (caddr args))))
            (if region
                (let ((r (kill-region-arguments)))
                  (if (not r)
                      (error "The mark is not set now, so there is no region")
                      (copy-region-as-kill (car r) (cadr r))))
                (copy-region-as-kill (car args)
                                     (and (pair? (cdr args)) (cadr args)))))
          ;; Interactively, the current region.
          (let ((r (kill-region-arguments)))
            (if (not r)
                (error "The mark is not set now, so there is no region")
                (copy-region-as-kill (car r) (cadr r))))))

    (define-command (yank . rest)
      ;; GNU Emacs's `yank' (C-y): insert the most recent kill at point,
      ;; put point after it, and set the mark at the beginning of it
      ;; **without activating it** - which is what `yank-pop' then uses to
      ;; find the text it is to replace.
      ;;
      ;; With no argument it is `(current-kill 0)'; with a prefix argument
      ;; it is the Nth kill back, and with `C-u' - the raw argument that
      ;; is not an integer - it is also 0, but point and mark end up the
      ;; *other* way round, so that the command repeated with C-u walks
      ;; back through the ring.
      ;;
      ;; Emacs inserts through `insert-for-yank', which honours the
      ;; `yank-handler' text property and `yank-excluded-properties';
      ;; there are no text properties on a yank here yet.
      "Reinsert (paste) the last stretch of killed text."
      (interactive "P")
      ;; `(cond ((listp arg) 0) ((eq arg '-) -2) (t (1- arg)))' in
      ;; Emacs: a bare `C-u' is the latest kill, `M-- C-y' is the one
      ;; *before* the latest - which is -2 because `current-kill'
      ;; counts back from the yank pointer, and the pointer has already
      ;; moved to the latest - and a number is that many kills back.
      (let* ((arg (if (pair? rest) (car rest) #f))
             (n (cond ((not arg) 0)
                      ((pair? arg) 0)
                      ((eq? '- arg) -2)
                      (else (- arg 1))))
             (ed (current-buffer)))
        (push-mark)
        (insert (current-kill n))
        ;; `C-u C-y' leaves point *before* what it inserted and the
        ;; mark after it, which is like `exchange-point-and-mark' but
        ;; does not activate the mark. Emacs asks `(consp arg)' - a
        ;; bare `C-u' - and that is what the list is for.
        (when (pair? arg)
          (let ((was (mark #t)))
            (set-marker (mark-marker) (buffer-pt ed) (current-buffer))
            (set-point ed was))))
      ;; "If we do get all the way thru, make this-command indicate
      ;; that" - which is what `yank-pop' asks about, and what makes a
      ;; run of M-y possible.
      (*this-command* yank))

    (define-command (yank-pop count)
      ;; GNU Emacs's `yank-pop' (M-y): replace what the last yank inserted
      ;; with an older kill. It deletes the text between point and the
      ;; mark - which `yank' left at the beginning of what it inserted -
      ;; and inserts the next kill back in the ring.
      ;;
      ;; Emacs 31's `yank-pop' does something else when the command before
      ;; it was not a yank: it reads a kill out of the ring in the
      ;; minibuffer (`yank-from-kill-ring'). That needs the minibuffer,
      ;; which imports *this* library, so it is not here - and the older
      ;; Emacs behaviour is, which is to say so.
      "Replace the just-yanked text with an older kill."
      (interactive "p")
      (if (not (eq? (*last-command*) yank))
          (error "Previous command was not a yank")
          (let* ((ed (current-buffer))
                 (before (< (buffer-pt ed) (mark #t)))
                 (beg (if before (buffer-pt ed) (mark #t)))
                 (end (if before (mark #t) (buffer-pt ed))))
            (delete-region beg end)
            (set-marker (mark-marker) (buffer-pt ed) (current-buffer))
            (insert (current-kill count))
            ;; ... and it says `yank' as well, so the *next* M-y still
            ;; looks like one and the ring may be gone round and round.
            (*this-command* yank))))

    ;; Undo
    ;;
    ;; The undo list itself is a property of the buffer and lives in the
    ;; engine, which is where GNU Emacs keeps `buffer-undo-list' and
    ;; where the insert and delete primitives record into it. What the
    ;; command loop owes it is the grouping: a boundary in the list
    ;; before each command, so that one undo undoes one command.
    ;;
    ;; The other half is `pending-undo-list', which Emacs keeps as a
    ;; buffer-local variable but maintains from the command loop: it is
    ;; the tail of the undo list that a run of undo commands is walking,
    ;; saved so that the records the undo itself creates (which go to
    ;; the front of the undo list, and are the redo records) do not
    ;; interfere with continuing the run.
    ;;------------------------------------------------------------------

    (define *last-command* (make-parameter #f))
    (define *amalgamating-count* (make-parameter 0))
    (define *pending-undo-list* (make-parameter #f))

    (define undo-equiv-table (make-weak-key-hash-table 31))
    ;; ^ GNU Emacs's `undo-equiv-table` (`simple.el:3422'): "Table
    ;; mapping redo records to the corresponding undo one. A redo record
    ;; for ordinary undo maps to the following (earlier) undo. A redo
    ;; record that undoes to the beginning of the undo list maps to t."
    ;;
    ;; It is what makes `undo-redo' possible and what the Edit menu's
    ;; Redo item tests, and it is a *weak* table because a key is the
    ;; front of a buffer's undo list, which stops being reachable the
    ;; moment the next edit conses over it. Guile's weak-key table uses
    ;; `eq?' hashing, as Emacs's does.
    ;;
    ;; Plain, not a parameter: Emacs `defconst's it, and nothing
    ;; `let'-binds it.

    (define (undo--last-change-was-undo-p undo-list)
      ;; GNU Emacs's `undo--last-change-was-undo-p' (`simple.el:3466'):
      ;; whether the front of UNDO-LIST is a redo record - the records an
      ;; `undo' command left behind. The leading undo boundaries are
      ;; stepped over first, because the command loop places one before
      ;; every command.
      ;;--------------------------------------------------------------
      (let loop ((list undo-list))
        (if (and (pair? list) (null? (car list)))
            (loop (cdr list))
            (hashq-ref undo-equiv-table list))))

    (define *amalgamating-undo-limit* (make-parameter 20))

    (define (amalgamating-command? action)
      ;; Commands whose runs are amalgamated into a single undo step, so
      ;; that undoing after typing a word removes the whole word rather
      ;; than its last character. These are the commands that call GNU
      ;; Emacs's `undo-auto-amalgamate'.
      ;;--------------------------------------------------------------
      (or (eq? action self-insert-command)
          (eq? action delete-char)))

    (define (place-undo-boundary! action)
      ;; Emacs's command loop calls `undo-boundary' before each key
      ;; sequence, so that each command is one undo step. A command that
      ;; amalgamates keeps adding to the current step instead, until
      ;; `amalgamating-undo-limit' of them have run in a row (Emacs
      ;; removes the previous boundary rather than never placing one;
      ;; the effect is the same).
      ;;--------------------------------------------------------------
      (if (and (amalgamating-command? action)
               (eq? action (*last-command*))
               (< (*amalgamating-count*) (*amalgamating-undo-limit*)))
          (*amalgamating-count* (+ 1 (*amalgamating-count*)))
          (begin
            (text-editor-undo-boundary! (current-buffer))
            (*amalgamating-count* (if (amalgamating-command? action) 1 0)))))

    (define (strip-undo-boundaries list)
      ;; LIST without its leading boundaries. Emacs strips these before
      ;; walking a run of undos, since the command loop's boundary for
      ;; the undo command itself sits at the front and the first thing
      ;; an undo does is step over it ("get rid of initial undo
      ;; boundary").
      ;;--------------------------------------------------------------
      (let loop ((list list))
        (if (and (pair? list) (null? (car list))) (loop (cdr list)) list)))

    (define (undo-drop-recorded-positions! ed)
      ;; GNU Emacs's last loop in `undo` (`simple.el:3559`), which has no
      ;; name there:
      ;;
      ;;   ;; Don't specify a position in the undo record for the undo
      ;;   ;; command.  Instead, undoing this should move point to where
      ;;   ;; the change is.
      ;;
      ;; An *integer* entry is where point was when the command began -
      ;; `record_point`'s second half - and it is what makes undoing a
      ;; kill land where the command started rather than wherever the
      ;; deletion's sign put point. The undo command has just made
      ;; entries of its own, and an integer among them would do that job
      ;; a second time: the next undo would be *told* where to put point
      ;; instead of working it out from the change it is undoing, and a
      ;; redo - which is exactly that, an undo of the undo - would land a
      ;; character or two out. So it comes back out here.
      ;;
      ;; The walk is Emacs's, shape and all: the outer loop removes the
      ;; first integer it meets, the inner one steps over what follows
      ;; removing entries that name the same position, and the outer loop
      ;; is then finished - so one run of them goes, not every integer in
      ;; the list. An integer *elsewhere* belongs to an older command and
      ;; is still wanted. Copied rather than tidied.
      ;;
      ;; It edits the list in place with `set-cdr!`, as the Lisp does
      ;; with `setcdr`, which is safe here because the buffer's undo list
      ;; is the object `(text-editor-undo-list ed)` answers.
      ;;--------------------------------------------------------------
      (let loop ((tail (text-editor-undo-list ed)) (prev #f))
        (when (and (pair? tail) (not (null? (car tail))))
          (if (integer? (car tail))
              (let ((pos (car tail)))
                (if prev
                    (set-cdr! prev (cdr tail))
                    (set!text-editor-undo-list ed (cdr tail)))
                ;; the inner walk: `prev` advances only over the entries
                ;; that stay
                (let inner ((rest (cdr tail)) (p prev))
                  (when (and (pair? rest) (not (null? (car rest))))
                    (if (eqv? pos (car rest))
                        (begin
                          (if p
                              (set-cdr! p (cdr rest))
                              (set!text-editor-undo-list ed (cdr rest)))
                          (inner (cdr rest) p))
                        (inner (cdr rest) rest)))))
              (loop (cdr tail) tail)))))

    (define (primitive-undo n list)
      ;; GNU Emacs's `primitive-undo' (`simple.el:3650'): "Undo N
      ;; records from the front of the list LIST. Return what remains of
      ;; the list."
      ;;
      ;; **It is `simple.el`'s, not `undo.c`'s.** The C file *records*
      ;; the undo entries - `record_insert', `record_delete',
      ;; `record_first_change' (`undo.c:210') - and this is what applies
      ;; them, which in Emacs 31 is Lisp, in the same file as `undo'
      ;; itself. It was in the engine, which broke the rule twice over:
      ;; wrong file, and a shape that took the buffer as an argument
      ;; where Emacs's works on the current buffer.
      ;;
      ;; The returned tail is what the caller keeps as
      ;; `pending-undo-list', so that a run of undo commands walks
      ;; further and further back.
      ;;
      ;; A group ends at a boundary, which is consumed but does not
      ;; itself undo anything - so a list whose front is a boundary
      ;; gives back the same list with that boundary removed, which is
      ;; what Emacs means by "get rid of initial undo boundary".
      ;;
      ;; Because the inverse operations run the ordinary insert and
      ;; delete primitives, they record their own inverses on the front
      ;; of the buffer's undo list, and that is how redo works.
      ;;
      ;; A read-only buffer cannot be undone: undoing is an edit like
      ;; any other, and GNU Emacs's `undo' has the `*' in its
      ;; interactive spec that refuses before it does anything. Refusing
      ;; here rather than part way through matters, since a half-undone
      ;; change would be worse than none.
      ;;--------------------------------------------------------------
      (let ((ed (current-buffer)))
        (when (buffer-read-only? ed)
          (error "Buffer is read-only"))
        (let loop ((list list) (n n) (opening? #t))
          (if (or (<= n 0) (not (pair? list)))
              list
              (let ((entry (car list))
                    (rest (cdr list)))
                (cond
                 ;; a boundary ends the group
                 ((null? entry) (loop rest (- n 1) #t))
                 ;; An *integer* entry is where point was when the
                 ;; command began - `record_point`'s second half
                 ;; (`undo.c:50`), pushed below the change's own entry so
                 ;; that it is applied after it. The C's `pcase` case is
                 ;; one line: `((pred integerp) (goto-char next))`.
                 ;;
                 ;; **It was missing here**, and nothing noticed while
                 ;; nothing pushed one: an integer fell through to the
                 ;; `else` below, which treated it as a change, opened an
                 ;; undo group and left `n` alone, so the walk ran on
                 ;; past the boundary and undid the next group too.
                 ((integer? entry)
                  (set-point ed entry)
                  (loop rest n #f))
                 ;; Undoing back past the mark of the last save makes the
                 ;; buffer unmodified again, which is what tells the user
                 ;; there is nothing left to save. The mark only counts
                 ;; while it still describes the current save: a buffer
                 ;; saved since then is not the buffer this mark was made
                 ;; for. It does not end the group (GNU Emacs).
                 ((undo-modified-entry? entry)
                  ;; **Where this belongs is `simple.el`, not `undo.c`**:
                  ;; the walk over the entries is that file's `undo' loop
                  ;; (`simple.el:3663'), whose `(t . ,time)' branch ends
                  ;; `(set-buffer-modified-p nil)' - one argument, the
                  ;; current buffer. This loop takes its buffer as an
                  ;; argument, so the current buffer is made one first.
                  ;;
                  ;; TIME is the visited file's modification time *as it
                  ;; was when the mark was made* - `record_first_change'
                  ;; wrote it - and `visited-file-modtime' is what the
                  ;; buffer records now. The two are equal for exactly as
                  ;; long as the file has not been written since, and
                  ;; that is when undoing back here really does put the
                  ;; buffer back in step with its file. Emacs's own
                  ;; comment says it: "If this records an obsolete save
                  ;; (not matching the actual disk file) then don't mark
                  ;; unmodified" (`simple.el:3678').
                  ;;
                  ;; The indirect buffer fallback is not carried - a
                  ;; buffer that has no file of its own asks its base -
                  ;; because no direct code creates indirect buffers in
                  ;; this file; `unlock-buffer' (`filelock.c') is called
                  ;; as the C does.
                  (with-current-buffer ed
                    (when (time-equal-p (cdr entry) (visited-file-modtime))
                      (unlock-buffer)
                      (set-buffer-modified-p #f)))
                  (loop rest n #f))
                 ;; Element `(apply DELTA BEG END FUN BEG END BODY-LIST)'
                 ;; means "call FUN to undo" - `simple.el:3706`'s `(apply
                 ;; . ,fun-args)' arm, generated by
                 ;; `combine-change-calls' below. Emacs stores FUN as a
                 ;; symbol and `apply`s it through the obarray; a Scheme
                 ;; entry holds the procedure and is applied directly,
                 ;; which is the same call with the tree's function
                 ;; representation.
                 ((and (pair? entry) (eq? (car entry) 'apply))
                  (let* ((flat (cdr entry))
                         (delta (car flat))
                         (start (cadr flat))
                         (end (caddr flat))
                         (fun (cadddr flat))
                         (args (cddddr flat))
                         (currbuff (current-buffer))
                         (start-mark (copy-marker start))
                         (end-mark (copy-marker end #t)))
                    (when (and delta
                               (or (< start (point-min))
                                   (< (point-max) end)))
                      (error "Changes to be undone are outside visible portion of buffer"))
                    (unless (procedure? fun)
                      (error "Undo entry names no procedure: ~a" fun))
                    ;; The entry's post-FUN arguments are BEG END
                    ;; BODY-LIST; the function is
                    ;; `undo--wrap-and-run-primitive-undo', whose five
                    ;; arguments are (BEG END ORIG-BEG ORIG-END LIST).
                    ;; Emacs's launcher arm passes the pair's START and
                    ;; END ahead of them; this is that same tuple.
                    ;; **`list' is this function's parameter** - the
                    ;; C's LIST - so the tuple is built with `cons'.
                    (apply fun (cons start (cons end args)))
                    (when (and delta
                               (or (not (= start (marker-position start-mark)))
                                   (not (= (+ delta end)
                                           (marker-position end-mark)))))
                      (error "Changes undone by function are different from the announced ones"))
                    (set-marker start-mark #f)
                    (set-marker end-mark #f)
                    (unless (eq? currbuff (current-buffer))
                      (error "Undo function switched buffer"))
                    (loop rest n #f)))
                 (else
                  ;; The entries the undo is about to create, by running
                  ;; the ordinary insert and delete primitives, must form
                  ;; a change group of their own - otherwise undoing them
                  ;; again would swallow the very entries being undone
                  ;; here. One boundary before the group's first entry
                  ;; separates them from everything older, and the
                  ;; boundary below already separates them from the
                  ;; group being undone. mg's undo brackets its inverse
                  ;; operations the same way.
                  (when opening? (text-editor-undo-boundary! ed))
                  (cond
                   ((undo-insertion-entry? entry)
                    (let ((beg (car entry))
                          (end (cdr entry)))
                      ;; Move point first, so that undoing this undo does
                      ;; not send point back to where it is now (Emacs's
                      ;; comment in `primitive-undo').
                      (set-point ed beg)
                      (with-current-buffer ed (delete-region beg end))))
                   ((undo-deletion-entry? entry)
                    (let* ((text (car entry))
                           (pos (cdr entry))
                           (at (abs pos)))
                      (set-point ed at)
                      (with-current-buffer ed (insert text))
                      ;; POS was positive when point was at the beginning
                      ;; of the deleted text and negative when it was at
                      ;; the end; undo puts point back on the side it was
                      ;; on (Emacs's rule for the sign of POS).
                      (set-point
                       ed (if (< pos 0) (+ at (string-length text)) at)))))
                  (loop rest n #f)))))))
      )

    (define (undo-more n)
      ;; GNU Emacs's `undo-more' (`simple.el:3635'): "Undo back N
      ;; undo-boundaries beyond what was already undone recently.
      ;; Call `undo-start' to get ready to undo recent changes,
      ;; then call `undo-more' one or more times to undo them."
      ;;
      ;; It is placed after `primitive-undo' rather than before it as
      ;; in Emacs, because a Scheme library resolves the callee when
      ;; the definition form is evaluated.
      ;;
      ;; `undo-in-progress' is not carried: `primitive-undo' here does
      ;; not read it.
      ;;--------------------------------------------------------------
      (unless (list? (*pending-undo-list*))
        (user-error "No further undo information"))
      (let ((rest (primitive-undo n (*pending-undo-list*))))
        (*pending-undo-list* (if (null? rest) #t rest))))

    ;;----------------------------------------------------------------
    ;; Atomic change groups - `subr.el:4336'-`:4429', placed in this
    ;; library because `undo-more' and `primitive-undo' are here and
    ;; `subr.scm' sits below them (a named placement departure).
    ;;----------------------------------------------------------------

    (define (prepare-change-group . rest)
      ;; GNU Emacs's `prepare-change-group' (`subr.el:4336'): "Return a
      ;; handle for the current buffer's state, for a change group."
      ;; The handle records the buffer and its undo list; BUFFER
      ;; overrides the current buffer.
      ;;--------------------------------------------------------------
      (let ((buffer (and (pair? rest) (car rest))))
        (if buffer
            (list (cons buffer (text-editor-undo-list buffer)))
            (list (cons (current-buffer)
                        (text-editor-undo-list (current-buffer)))))))

    (define (activate-change-group handle)
      ;; GNU Emacs's `activate-change-group' (`subr.el:4374'):
      ;; "Activate a change group made with `prepare-change-group'."
      ;;
      ;; An insertion at the front of the undo list would otherwise be
      ;; merged with the change the group is about to make, so an
      ;; "empty insertion" - harmless, but a merge boundary - is pushed
      ;; with the same position.
      ;;--------------------------------------------------------------
      (for-each
       (lambda (elt)
         (let ((buffer (car elt)))
           (if (eq? (text-editor-undo-list buffer) #t)
               (set!text-editor-undo-list buffer '())
               (let ((list (text-editor-undo-list buffer)))
                 (when (and (pair? list) (pair? (car list))
                            (number? (car (car list))))
                   (set!text-editor-undo-list
                    buffer
                    (cons (cons (car (car list)) (car (car list)))
                          list)))))))
       handle))

    (define (accept-change-group handle)
      ;; GNU Emacs's `accept-change-group' (`subr.el:4395'): "Finish a
      ;; change group ... by accepting its changes as final." A buffer
      ;; whose undo was disabled when the handle was made gets it
      ;; disabled again.
      ;;--------------------------------------------------------------
      (for-each
       (lambda (elt)
         (when (eq? (cdr elt) #t)
           (set!text-editor-undo-list (car elt) #t)))
       handle))

    (define (cancel-change-group handle)
      ;; GNU Emacs's `cancel-change-group' (`subr.el:4403'): "Finish a
      ;; change group ... by reverting all of its changes."
      ;;
      ;; The undo log is truncated *in place* at the saved cons cell, so
      ;; that an undo running from elsewhere in the list sees the same
      ;; object; the cell's original contents are put back on the way
      ;; out. `pending-undo-list' is bound for the duration, as the
      ;; Emacs `let' binds it, and restored afterwards.
      ;;--------------------------------------------------------------
      (for-each
       (lambda (elt0)
         (let ((buffer (car elt0))
               (saved (cdr elt0)))
           (with-current-buffer buffer
             (save-restriction
               (widen)
               (let ((old-car (and (pair? saved) (car saved)))
                     (old-cdr (and (pair? saved) (cdr saved)))
                     (pending (text-editor-undo-list buffer)))
                 (dynamic-wind
                  (lambda () (*pending-undo-list* pending))
                  (lambda ()
                    ;; Temporarily truncate the undo log at SAVED.
                    (when (pair? saved)
                      (set-car! saved '())
                      (set-cdr! saved '()))
                    ;; Make sure there's no confusion.
                    (when (and (pair? saved)
                               (not (eq? saved (last pending))))
                      (error "Undoing to some unrelated state"))
                    ;; Undo it all.
                    (save-excursion
                      (let loop ()
                        (when (list? (*pending-undo-list*))
                          (undo-more 1)
                          (loop))))
                    ;; Revert the undo info to what it was when we
                    ;; grabbed the state.
                    (set!text-editor-undo-list buffer saved))
                  (lambda ()
                    ;; Reset the modified cons cell to its original
                    ;; content, and `pending-undo-list' to its old value.
                    (when (pair? saved)
                      (set-car! saved old-car)
                      (set-cdr! saved old-cdr))
                    (*pending-undo-list* #f))))))))
       handle))

    (define-syntax atomic-change-group
      ;; GNU Emacs's `atomic-change-group' (`subr.el:4278'): "Like
      ;; `progn' but perform BODY as an atomic change group. This means
      ;; that if BODY exits abnormally, all of its changes to the
      ;; current buffer are undone. This works regardless of whether
      ;; undo is enabled in the buffer."
      ;;
      ;; Emacs also binds `undo-outer-limit' and `undo-strong-limit' so
      ;; that its tiered truncation cannot cut the group; this tree has
      ;; only `undo-limit', and binding it high is the same guarantee.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ body ...)
         (let ((handle (prepare-change-group))
               (success #f))
           (parameterize ((*undo-limit* (- (expt 2 62) 1)))
             (dynamic-wind
              (lambda () (activate-change-group handle))
              (lambda ()
                (let ((value (begin body ...)))
                  (set! success #t)
                  value))
              (lambda ()
                (if success
                    (accept-change-group handle)
                    (cancel-change-group handle)))))))))

    ;;----------------------------------------------------------------
    ;; `combine-change-calls' and the undo helpers it rides -
    ;; `subr.el:5629'-`:5760', placed here because `primitive-undo' and
    ;; `undo-more` are this library's and `subr.scm` sits below the
    ;; buffer (a named placement departure).
    ;;----------------------------------------------------------------

    (define *undo--combining-change-calls* (make-parameter #f))
    ;; ^ `subr.el:5629`'s `undo--combining-change-calls`, a `defvar`
    ;; that `combine-change-calls-1` `let`-binds: a parameter here.

    (define (undo-adjust-pos pos deltas . rest)
      ;; GNU Emacs's `undo-adjust-pos' (`simple.el:4048`): "Return
      ;; adjustment of POS by the undo DELTAS list, comparing with < or
      ;; <= based on USE-<."
      ;;--------------------------------------------------------------
      (let ((use-< (and (pair? rest) (car rest))))
        (for-each (lambda (d)
                    (when (if use-<
                              (< (car d) pos)
                              (<= (car d) pos))
                      ;; "Don't allow pos to become less than the
                      ;; undo-delta position."
                      (set! pos (max (car d) (- pos (cdr d))))))
                  deltas)
        pos))

    (define (undo-adjust-beg-end beg end deltas)
      ;; GNU Emacs's `undo-adjust-beg-end' (`simple.el:4041`).
      ;;--------------------------------------------------------------
      (let ((adj-beg (undo-adjust-pos beg deltas)))
        (cons adj-beg
              (max adj-beg (undo-adjust-pos end deltas #t)))))

    (define %undo-set-nth!
      (lambda (lst n value)
        (let loop ((l lst) (i 0))
          (if (= i n)
              (set-car! l value)
              (loop (cdr l) (+ i 1))))))
    ;; `(setf (nth N LIST) V)' is not a place this tree has; this is the
    ;; one-line helper the `(nil PROP VAL BEG . END)' arm needs.

    (define (undo-adjust-elt elt deltas)
      ;; GNU Emacs's `undo-adjust-elt' (`simple.el:3991`): "Return
      ;; adjustment of undo element ELT by the undo DELTAS list."
      ;;
      ;; The `(nil PROP VAL BEG . END)' arm is carried for the C's
      ;; shape; this tree's recorders do not produce property-change
      ;; entries (there is no `record_property_change' here), so it is
      ;; dead but faithful.
      ;;--------------------------------------------------------------
      (cond
       ((integer? elt) (undo-adjust-pos elt deltas))
       ((and (pair? elt) (integer? (car elt)) (integer? (cdr elt)))
        (undo-adjust-beg-end (car elt) (cdr elt) deltas))
       ((and (pair? elt) (string? (car elt)) (integer? (cdr elt)))
        (cons (car elt) (* (if (< (cdr elt) 0) -1 1)
                           (undo-adjust-pos (abs (cdr elt)) deltas))))
       ((and (pair? elt) (eq? (car elt) #f) (pair? (cdr elt)))
        (let* ((prop (cadr elt)) (val (caddr elt))
               (beg (cadddr elt))
               (end (cdr (cddddr elt)))
               (adjusted (undo-adjust-beg-end beg end deltas)))
          (list #f prop val (car adjusted) (cdr adjusted))))
       ((and (pair? elt) (eq? (car elt) 'apply)
             (integer? (cadr elt)) (integer? (caddr elt))
             (integer? (cadddr elt)))
        (let* ((delta (cadr elt)) (beg (caddr elt)) (end (cadddr elt))
               (fun (car (cddddr elt)))
               (args (cdr (cddddr elt))))
          (cons 'apply
                (cons delta
                      (cons (undo-adjust-beg-end beg end deltas)
                            (cons fun (append (list beg end) args)))))))
       (else elt)))

    (define (undo--wrap-and-run-primitive-undo beg end orig-beg orig-end list)
      ;; GNU Emacs's `undo--wrap-and-run-primitive-undo'
      ;; (`subr.el:5758`): "Call `primitive-undo' on the undo elements
      ;; in LIST." It is the function an `(apply ...)' entry names, so
      ;; undoing a `combine-change-calls' group runs the change hooks
      ;; once for the whole region and wraps its own redo entries.
      ;;--------------------------------------------------------------
      (let* ((beg-delta (- orig-beg beg))
             (end-delta (- orig-end end))
             (list (cond ((not (= beg-delta end-delta))
                          (error "Unexpected change of region length"))
                         ((= beg-delta 0) list)
                         (else
                          (let ((deltas (list (cons orig-beg beg-delta))))
                            (map (lambda (elt)
                                   (undo-adjust-elt elt deltas))
                                 list))))))
        (combine-change-calls-1
         beg end
         (lambda ()
           (let loop ((rest list))
             (if (pair? rest)
                 (loop (primitive-undo 1 rest))
                 #f))))))

    (define (combine-change-calls-1 beg end body)
      ;; GNU Emacs's `combine-change-calls-1' (`subr.el:5631'):
      ;; "Evaluate BODY, running the change hooks just once, for region
      ;; (BEG END)." BEG/END may be markers.
      ;;
      ;; The C composes an `(apply DELTA BEG END FUN BEG END
      ;; BODY-UNDO-LIST)' entry by pushing onto `buffer-undo-list' and
      ;; then `setcdr'ing past the body's own entries; here the same list
      ;; is `(cons apply-entry old-bul)', because a Scheme list's body
      ;; entries are collected explicitly and the C's in-place trick
      ;; exists only to avoid walking.
      ;;--------------------------------------------------------------
      (let* ((beg (if (markerp beg) (marker-position beg) beg))
             (end (if (markerp end) (marker-position end) end))
             (ed (current-buffer))
             (old-bul (text-editor-undo-list ed))
             (beg-marker (copy-marker beg))
             (unchanged-after (- (point-max) end))
             (end-marker (copy-marker end #t))
             (result #f))
        (if (*undo--combining-change-calls*)
            (begin
              (set! result (body))
              (unless (and (= beg (marker-position beg-marker))
                           (= unchanged-after (- (point-max) (marker-position end-marker))))
                (error "Modifications outside the announced region"))
              (set-marker beg-marker #f))
            (parameterize ((*undo--combining-change-calls* #t))
              (if (not (*inhibit-modification-hooks*))
                  (for-each (lambda (f) (f beg end))
                            (hook-value *before-change-functions*)))
              (let* ((buffer (current-buffer))
                     (had-b (local-variable-p *before-change-functions* buffer))
                     (saved-b (and had-b
                                   (buffer-local-value buffer
                                                       *before-change-functions*)))
                     (had-a (local-variable-p *after-change-functions* buffer))
                     (saved-a (and had-a
                                   (buffer-local-value buffer
                                                       *after-change-functions*)))
                     (bcf (hook-value *before-change-functions*)))
                (dynamic-wind
                 (lambda ()
                   ;; "Ugly Hack: if the body uses syntax-ppss/syntax-
                   ;; propertize ... make sure that this gets properly
                   ;; refreshed after subsequent changes."
                   (set-buffer-local-value!
                    buffer *before-change-functions*
                    (if (memq syntax-ppss-flush-cache bcf)
                        (list syntax-ppss-flush-cache)
                        '()))
                   (set-buffer-local-value! buffer *after-change-functions* '()))
                 (lambda ()
                   (set! result (body))
                   (unless (and (= beg (marker-position beg-marker))
                                (= unchanged-after
                                   (- (point-max) (marker-position end-marker))))
                     (error "Modifications outside the announced region"))
                   (set-marker beg-marker #f))
                 (lambda ()
                   (if had-b
                       (set-buffer-local-value! buffer
                                                *before-change-functions*
                                                saved-b)
                       (kill-local-variable *before-change-functions*))
                   (if had-a
                       (set-buffer-local-value! buffer
                                                *after-change-functions*
                                                saved-a)
                       (kill-local-variable *after-change-functions*)))))
              ;; If the buffer's undo list is neither t nor still OLD-BUL,
              ;; the body added entries: collect them (newest first until
              ;; OLD-BUL) and push one apply entry that names them.
              (let ((bul (text-editor-undo-list ed)))
                (unless (or (eq? bul #t) (eq? bul old-bul))
                  (let loop ((ptr bul) (acc '()))
                    (if (or (not (pair? ptr)) (eq? ptr old-bul))
                        (let ((body-list (reverse acc)))
                          (when (and (pair? old-bul) (not (pair? ptr)))
                            (message
                             "combine-change-calls: buffer-undo-list has been truncated"))
                          (set!text-editor-undo-list
                           ed
                           (cons (list 'apply
                                       (- end (marker-position end-marker))
                                       beg (marker-position end-marker)
                                       undo--wrap-and-run-primitive-undo
                                       beg (marker-position end-marker)
                                       body-list)
                                 old-bul)))
                        (loop (cdr ptr) (cons (car ptr) acc))))))
              (if (not (*inhibit-modification-hooks*))
                  (for-each (lambda (f)
                              (f beg (marker-position end-marker) (- end beg)))
                            (hook-value *after-change-functions*)))))
        (set-marker end-marker #f)
        result))

    (define-syntax combine-change-calls
      ;; GNU Emacs's `combine-change-calls' (`subr.el:5751'): "Evaluate
      ;; BODY, running the change hooks just once."
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ beg end body ...)
         (combine-change-calls-1 beg end (lambda () body ...)))))

    (define-command (undo count)
      ;; GNU Emacs's `undo'. Repeating it undoes further back, and when
      ;; it reaches the end of the undo list the next one reports that
      ;; there is nothing left.
      "Undo some previous changes."
      (interactive "p")
      (let* ((frame (*current-frame*))
             (ed (current-buffer))
             ;; Emacs's "Here we decide whether to break the undo
             ;; chain": a previous `undo' continues the run - unless the
             ;; run has ended (`pending-undo-list' is `t') or something
             ;; else changed the buffer since (its undo list's front is
             ;; no longer a redo record).
             (continuing
              (and (eq? (*last-command*) undo)
                   (or (eq? (*pending-undo-list*) #t)
                       (undo--last-change-was-undo-p (text-editor-undo-list ed)))))
             (pending
              (if continuing
                  ;; continue the run
                  (*pending-undo-list*)
                  ;; start a new run, from the front of the list
                  (strip-undo-boundaries (text-editor-undo-list ed)))))
        (if (not (list? pending))
            (set!frame-message frame "No further undo information")
            (let ((rest (primitive-undo count pending)))
              ;; `undo-more`'s tail: "If (null pending-undo-list) (setq
              ;; pending-undo-list t)" - `t' ends the run, and it is
              ;; what `listp' in the menu's Undo test reads, and what
              ;; the next redo's `pending' becomes.
              (*pending-undo-list* (if (null? rest) #t rest))
              ;; "Record the fact that the just-generated undo records
              ;; come from an undo operation--that is, they are redo
              ;; records." The key is the front of the buffer's undo
              ;; list with the command loop's leading boundaries shed,
              ;; as the C does before the `puthash'.
              (let ((front (strip-undo-boundaries (text-editor-undo-list ed))))
                (hashq-set! undo-equiv-table front
                            (if (eq? front (*pending-undo-list*))
                                ;; "Prevent identity mapping... map to
                                ;; _something_ so that the next `undo'
                                ;; recognizes a consecutive undo."
                                (or (hashq-ref undo-equiv-table front) 'empty)
                                (*pending-undo-list*))))
              ;; ... and the records the undo just made do not carry a
              ;; position of their own. See the function.
              (undo-drop-recorded-positions! ed)
              (set!frame-message frame "Undo")))))

    (define-command (buffer-disable-undo . rest)
      ;; GNU Emacs's `buffer-disable-undo' (`simple.el:3596'): "Make
      ;; BUFFER stop keeping undo information. No argument or nil as
      ;; argument means do this for the current buffer." Its whole body
      ;; is `(setq buffer-undo-list t)'.
      ;;
      ;; `buffer-undo-list' is the editor's (`undo.scm`'s
      ;; `text-editor-undo-list'), whose `t' is "recording off".
      "Make BUFFER stop keeping undo information.
No argument or nil as argument means do this for the current buffer."
      (interactive)
      (let ((buffer (if (pair? rest) (car rest) #f)))
        (with-current-buffer (if buffer (get-buffer buffer) (current-buffer))
          (set!text-editor-undo-list (current-buffer) #t))))

    (define-command (buffer-enable-undo . rest)
      ;; GNU Emacs's `buffer-enable-undo' (`buffer.c:1843'): "Start
      ;; keeping undo information for buffer BUFFER. No argument or nil
      ;; as argument means do this for the current buffer."
      ;;
      ;; **A placement departure**: the function is `buffer.c`'s, but
      ;; this tree's commands need `define-command`, and `buffer.scm` is
      ;; below `command.scm`. It lives beside `buffer-disable-undo`, the
      ;; same move `%kill-buffer`'s command half made.
      "Start keeping undo information for buffer BUFFER.
No argument or nil as argument means do this for the current buffer."
      (interactive "bEnable undo in buffer: ")
      (let ((buffer (if (pair? rest) (car rest) #f)))
        (let ((real (if buffer (get-buffer buffer) (current-buffer))))
          (unless real
            (error "No buffer named ~a" buffer))
          (with-current-buffer real
            (when (eq? (text-editor-undo-list (current-buffer)) #t)
              (set!text-editor-undo-list (current-buffer) '()))))))

    (define-command (undo-redo count)
      ;; GNU Emacs's `undo-redo': undo the undos. The records an undo
      ;; created are ordinary undo entries sitting at the front of the
      ;; list, so redoing one is undoing it - that is the whole of the
      ;; redo mechanism, and why there is no redo list.
      "Redo the last undone change, or the last COUNT undone changes."
      (interactive "p")
      (let ((frame (*current-frame*)))
        (if (not (undo--last-change-was-undo-p
                  (text-editor-undo-list (current-buffer))))
            (set!frame-message frame "No undone changes to redo")
            (let* ((ed (current-buffer))
                   (list (strip-undo-boundaries
                          (text-editor-undo-list ed)))
                   (new-ul (primitive-undo count list))
                   (new-pul (undo--last-change-was-undo-p new-ul)))
              ;; The C's three assignments: `this-command' becomes
              ;; `undo' so a following `undo' continues the chain,
              ;; `pending-undo-list' becomes the undo list the table
              ;; maps this redo to, and `buffer-undo-list' becomes what
              ;; `primitive-undo' returned - which drops the records the
              ;; redo itself pushed, undoing them being what a redo of a
              ;; redo is.
              (*this-command* undo)
              (*pending-undo-list* new-pul)
              (set!text-editor-undo-list ed new-ul)
              (set!frame-message frame "Redo")))))

    ;;----------------------------------------------------------------
    ;; Prefix arguments
    ;;
    ;; The raw argument conventions of GNU Emacs and mg: C-u pressed
    ;; N times means the count 4^N (C-u = 4, C-u C-u = 16); digits
    ;; typed after C-u build a number which replaces the C-u count
    ;; (C-u 7 = 7, C-u 7 2 = 72). A command without digits after C-u
    ;; receives 4^N.
    ;;
    ;; The prefix is *pending* state, not a value captured per key
    ;; event: it survives the intermediate keys of a key chord, so that
    ;; C-u C-x C-s hands the argument to whichever command the chord
    ;; finally names, and it is consumed only when a command actually
    ;; runs (`dispatch-action'). This is what GNU Emacs's command loop
    ;; does, where `prefix-arg' is bound before the whole key sequence
    ;; for the command is read.
    ;;------------------------------------------------------------------

    (define *prefix-cu* (make-parameter #f))
    (define *prefix-digits* (make-parameter #f))
    ;; Whether the argument is negative. GNU Emacs carries this in the
    ;; *value* - `prefix-arg' may be the symbol `-' - which a string of
    ;; digits cannot spell, so it is a field of its own here. `M--' with
    ;; nothing after it leaves `pending-uarg' answering `-', the symbol
    ;; Emacs answers, and `M-- 5' answers -5.
    (define *prefix-negative* (make-parameter #f))

    (define (clear-prefix!)
      (*prefix-cu* #f)
      (*prefix-digits* #f)
      (*prefix-negative* #f)
      ;; ... and the description is not owed any more: the argument it
      ;; described has been used or thrown away. This is the "or until
      ;; the next input event" half of `minibuffer-message''s rule,
      ;; which Emacs reaches through `pre-command-hook'.
      (cancel-prefix-echo!))

    (define (pending-uarg)
      ;; The universal argument the next command will receive: #f when
      ;; no prefix was typed, the symbol `-' for a bare `M--', 4^N after
      ;; N presses of C-u, or the number typed after C-u. Commands that
      ;; declare the `uarg' interactive spec receive this raw value and
      ;; convert it with `uarg->integer', the way GNU Emacs's
      ;; `(interactive "p")' does.
      ;;--------------------------------------------------------------
      (cond
       ((and (not (*prefix-cu*)) (not (*prefix-digits*)))
        (and (*prefix-negative*) '-))
       ;; A bare `C-u' - one with no digits after it - is a *list* of one
       ;; number, which is GNU Emacs's raw value for it: `universal-argument'
       ;; sets `prefix-arg' to `(list 4)'. That is not a detail: it is how a
       ;; command tells `C-u' from `C-u 4', and commands do ask - `yank' takes
       ;; the latest kill for the list and the Nth for the number, and
       ;; `set-mark-command' only pops the mark ring for `C-u C-u', which is
       ;; the list `(16)'. `uarg->integer' reads the number out of it, so
       ;; everything that only wants a count is unaffected.
       ((not (*prefix-digits*))
        (list (* (if (*prefix-negative*) -1 1) (expt 4 (*prefix-cu*)))))
       (else
        (* (if (*prefix-negative*) -1 1)
           (string->number (*prefix-digits*))))))

    (define (update-prefix! key)
      ;; Handle C-u and digit key events while a prefix is pending.
      ;; Returns #t when the event was consumed as part of the prefix.
      ;;
      ;; The argument is a *key event*, which is what GNU Emacs reads:
      ;; `C-u' is the event `(aref (kbd "C-u") 0)', which
      ;; `event-convert-list' answers here, and the digits are the events
      ;; `universal-argument-map' binds as `(vector ?0)' through
      ;; `(vector ?9)' - a bare character event, no modifier on it.
      ;;--------------------------------------------------------------
      (cond
       ((eqv? key (event-convert-list '(control #\u)))
        (*prefix-cu* (+ 1 (or (*prefix-cu*) 0)))
        (request-prefix-echo!)
        #t)
       ((and (*prefix-cu*)
             ;; Only while the prefix itself is being read. GNU Emacs
             ;; reads its digits through `universal-argument-map', which
             ;; is a transient keymap: a key that starts a chord - the
             ;; C of C-x - leaves it, and the keys of the chord are the
             ;; chord's, digits included. Without this the 2 of
             ;; `C-u 8 C-x 2' was taken as another digit of the prefix,
             ;; so the chord never completed and the argument became 82.
             (not (frame-keymap-state (*current-frame*)))
             (integer? key)
             (<= (char->integer #\0) key (char->integer #\9)))
        (*prefix-digits*
         (string-append (or (*prefix-digits*) "")
                        (string (integer->char key))))
        (request-prefix-echo!)
        #t)
       (else #f)))

    (define *echo-keystrokes*
      ;; GNU Emacs's `echo-keystrokes': how long the keyboard must be
      ;; idle, in the middle of a command, before what has been typed so
      ;; far is echoed - the prefix argument with it.
      ;;
      ;; Emacs's default is one second, and the waiting is `read_char''s
      ;; `sit_for': type on and nothing is echoed at all. That is why
      ;; `M-6' shows nothing in Emacs: the digit argument *is* echoed,
      ;; but only to someone who stops typing after it.
      ;;--------------------------------------------------------------
      (make-parameter 1))

    (define *prefix-echo-timer* (make-parameter #f))
    ;; ^ The timer that will describe the prefix argument in the echo
    ;; area, or #f when there is nothing to describe or it has been
    ;; described. GNU Emacs has no such variable: it asks `read_char' to
    ;; wait out `echo-keystrokes' and then echo, and the pending wait is
    ;; the C stack rather than a value - see `REQUEST-PREFIX-ECHO!'.

    (define (request-prefix-echo!)
      ;; The prefix was just changed, so its description is owed to the
      ;; echo area once the keyboard has been idle for `echo-keystrokes'.
      ;;
      ;; GNU Emacs expresses that idleness as a *wait*: `read_char'
      ;; calls `sit_for (Vecho_keystrokes, 1, 1)' before reading the key
      ;; (`keyboard.c:2887') and echoes only if that wait elapsed with
      ;; nothing typed. A front end that owns its own loop has no such
      ;; wait to time - there is no `read_char' to sit in - so the same
      ;; condition is expressed as the same one-shot timer a message's
      ;; timeout is: armed here, cancelled when the next key arrives
      ;; (`clear-prefix!'), and run by `timer-check!'. A key inside the
      ;; second cancels it and nothing is echoed, which is what Emacs's
      ;; `save_getcjmp' dance achieves the other way round.
      ;;--------------------------------------------------------------
      (cancel-prefix-echo!)
      (*prefix-echo-timer*
       (and (*echo-keystrokes*)
            (run-at-time (*echo-keystrokes*) #f show-prefix-echo!))))

    (define (cancel-prefix-echo!)
      ;; Stop owing the echo area a description, whether because it has
      ;; been given one or because the argument it described is gone.
      ;;--------------------------------------------------------------
      (let ((timer (*prefix-echo-timer*)))
        (when timer (cancel-timer timer))
        (*prefix-echo-timer* #f)))

    (define (prefix-echo-pending?)
      ;; Whether a prefix description is waiting for the keyboard to go
      ;; quiet.
      ;;--------------------------------------------------------------
      (*prefix-echo-timer*))

    (define (prefix-argument-description)
      ;; GNU Emacs's `universal-argument--description': what the echo
      ;; area says about the argument being typed, or #f when there is
      ;; none. It always begins `C-u', whatever key began the argument -
      ;; `M-6' included, which is why an argument typed with a digit is
      ;; echoed as `C-u 6'.
      ;;--------------------------------------------------------------
      (let ((uarg (pending-uarg)))
        (cond
         ((not uarg) #f)
         ((eq? '- uarg) "C-u -")
         ;; Emacs's `pcase' has a clause for the *list* - `(4)' for `C-u',
         ;; `(16)' for `C-u C-u' - and it describes it as the number it
         ;; holds describes itself.
         ((pair? uarg) (prefix-argument-description-of (car uarg)))
         ((integer? uarg) (prefix-argument-description-of uarg))
         (else (string-append "C-u " (number->string uarg))))))

    (define (prefix-argument-description-of n)
      ;; What an argument of N is described as: `C-u' repeated as many
      ;; times as N divides by 4, and N itself when it does not divide
      ;; cleanly. Emacs writes this loop twice, once for the number and
      ;; once inside its list clause; here it is one procedure.
      ;;--------------------------------------------------------------
      (let loop ((n n) (str ""))
        (cond
         ((and (> n 4) (= 0 (modulo n 4)))
          (loop (quotient n 4) (string-append str " C-u")))
         ((= n 4) (string-append "C-u" str))
         (else (string-append "C-u " (number->string n))))))

    (define (show-prefix-echo!)
      ;; Describe the prefix argument: the echo area's half of
      ;; `prefix-command-echo-keystrokes-functions', which GNU Emacs's
      ;; `read_char' calls once `sit_for' has waited out
      ;; `echo-keystrokes'. It is a timer's function here, and the timer
      ;; *is* that wait - see `REQUEST-PREFIX-ECHO!'.
      ;;
      ;; Only in the ordinary way of things, though: Emacs's `read_char'
      ;; starts that echo "if in middle of key sequence and minibuffer
      ;; not active" - `minibuf_level == 0' in the C - and the prefix
      ;; description is part of the same echo. So nothing at all is said
      ;; about the argument while a minibuffer is being read, which is
      ;; what makes `M-6' silent at a `C-x C-f' prompt and is the reason
      ;; it is silent there: the echo area *is* the minibuffer, and what
      ;; it is showing is the answer being typed.
      ;;--------------------------------------------------------------
      (cancel-prefix-echo!)
      (when (not (*echo-area-buffer*))
        (let ((description (prefix-argument-description)))
          (when description
            (set!frame-message (*current-frame*) description)))))

    (define prefix-command--needs-update #f)
    (define *prefix-command-preserve-state-hook* (make-parameter '()))
    (define *prefix-command-echo-keystrokes-functions* (make-parameter '()))

    (define (prefix-command-update)
      "Update state of prefix commands.
Call it whenever you change the \"prefix command state\"."
      (set! prefix-command--needs-update #t))

    (define (prefix-command-preserve-state)
      "Pass the current prefix command state to the next command.
Should be called by all prefix commands.
Runs `prefix-command-preserve-state-hook'."
      ;; GNU Emacs's `prefix-command-preserve-state' (`simple.el:5478`).
      ;; The two `setq's are parameter writes here; their old-value
      ;; return is not read.
      (run-hooks *prefix-command-preserve-state-hook*)
      (*this-command* (*last-command*))
      (*real-this-command* (*real-last-command*))
      (prefix-command-update))

    (define-command (universal-argument)
      "Begin a numeric argument for the following command.
Digits or minus sign following \\[universal-argument] make up the numeric argument.
\\[universal-argument] following the digits or minus sign ends the argument.
\\[universal-argument] without digits or minus sign provides 4 as argument.
Repeating \\[universal-argument] without digits or minus sign
 multiplies the argument by 4 each time.
For some commands, just \\[universal-argument] by itself serves as a flag
that is different in effect from any particular numeric argument.
These commands include \\[set-mark-command] and \\[start-kbd-macro]."
      ;; GNU Emacs's `universal-argument` (`simple.el:5559`). Its body is
      ;; `(setq prefix-arg (list 4))` plus `universal-argument--mode`,
      ;; which installs `universal-argument-map` as a transient map so
      ;; that further C-u's and digits build the argument. This tree's
      ;; operator is a *counter* (`*prefix-cu*`), read by `pending-uarg`
      ;; to make the same `(list 4^N)` value; the digits after it are
      ;; consumed by `update-prefix!`, which is the rest of the mode.
      ;;
      ;; **The key path does not reach this command's body**: when C-u's
      ;; binding in the active maps *is* this command, `keyboard.scm`
      ;; consumes the event through `update-prefix!` exactly as Emacs
      ;; consumes it through this command. The distinguishing rule is
      ;; Emacs's own - *the binding decides* - which is what lets a
      ;; buffer or a minor mode bind C-u to something else (the
      ;; password prompt's `read-passwd-map` does: bug#12570).
      ;;------------------------------------------------------------
      (interactive)
      (*prefix-cu* (+ 1 (or (*prefix-cu*) 0)))
      (request-prefix-echo!))

    (define-command (digit-argument uarg)
      ;; GNU Emacs's `digit-argument' (`simple.el:5596'): a digit typed
      ;; with Meta adds itself to the numeric argument for the next
      ;; command. `M-3 M-5 C-n' moves down thirty-five lines.
      ;;
      ;; It is a command and not part of `UPDATE-PREFIX!', because in
      ;; Emacs it is one: `esc-map' binds M-0 to M-9 to it, which is why
      ;; M-6 is not an undefined key there. What it receives is the raw
      ;; prefix argument, since `M-3 M-5' has to build on `M-3' rather
      ;; than start again.
      ;;
      ;; **The digit comes from `last-command-event'**, as Emacs's does -
      ;; `(logand char ?\177)' is what takes it out of an event that also
      ;; carries the meta bit (M-3 arrives as 3 | `char-meta'). The tree
      ;; used to re-derive it from the frame's keymap lookup state, which
      ;; is what `self-insert-command' did too; one variable fixes both.
      ;;
      ;; Not carried: Emacs's `(get last-command-event 'ascii-character)'
      ;; fallback for an event that is a symbol rather than an integer -
      ;; the M-digit keys are plain integers, and nothing here puts that
      ;; property on an event symbol.
      "Part of the numeric argument for the next command.
\\[universal-argument] following digits or minus sign ends the argument."
      (interactive "P")
         (let* ((event (*last-command-event*))
                ;; `(logand char ?\177)' - `?0' is 48.
                (digit (- (logand (if (integer? event) event 0) #o177) 48)))
           ;; digits replace a C-u count rather than multiplying it, as
           ;; Emacs's `universal-argument' does with `M-6' after `C-u'
           (*prefix-cu* #f)
           (cond
            ((integer? uarg)
             (let ((value (+ (* uarg 10)
                             (if (< uarg 0) (- digit) digit))))
               (*prefix-negative* (< value 0))
               (*prefix-digits* (number->string (abs value)))))
            ((eq? '- uarg)
             ;; Treat -0 as just -, so that -01 will work.
             (*prefix-negative* #t)
             (unless (zero? digit)
               (*prefix-digits* (number->string digit))))
            (else
             (*prefix-negative* #f)
             (*prefix-digits* (number->string digit))))
          (request-prefix-echo!)))

    (define-command (negative-argument uarg)
      ;; GNU Emacs's `negative-argument': M-- begins a negative numeric
      ;; argument, and a second M-- cancels it.
      "Begin a negative numeric argument for the next command."
      (interactive "P")
      (cond ((integer? uarg) (*prefix-negative* (not (< uarg 0))))
            ((eq? '- uarg) (*prefix-negative* #f))
            (else (*prefix-negative* #t)))
      (request-prefix-echo!))

    ;;----------------------------------------------------------------
    ;; The mark and the region
    ;;
    ;; GNU Emacs's banner of the same name in simple.el. The mark is a
    ;; *marker* the engine keeps on the buffer (buffer.c's `BVAR (b,
    ;; mark)'), and the region is what it makes with point - "the closest
    ;; equivalent in Emacs to what some editors call the selection".
    ;;
    ;; What is *not* here is the state these work on, because Emacs
    ;; declares it elsewhere and so does this: `transient-mark-mode' and
    ;; `mark-active' are `buffer.c''s variables and live in
    ;; `(schemacs buffer)', `mark-even-if-inactive' is
    ;; `callint.c''s and lives in `(schemacs command)',
    ;; `region-beginning' and `region-end' are `editfns.c''s and live in
    ;; `(schemacs editfns)', and `add-to-history' is `subr.el''s
    ;; and lives in `(schemacs subr)'.

    (define-custom *use-empty-active-region*
      ;; GNU Emacs's `use-empty-active-region': whether an *empty*
      ;; active region is worth acting on. Off, as in Emacs, so a
      ;; command that would act on the region does not when point and
      ;; mark are in the same place.
      ;;--------------------------------------------------------------
       #f
      "Whether \"region-aware\" commands should act on empty regions.
If nil, region-aware commands treat the empty region as inactive.
If non-nil, region-aware commands treat the region as active as
long as the mark is active, even if the region is empty.

Region-aware commands are those that act on the region if it is
active and Transient Mark mode is enabled, and on the text near
point otherwise."
      :type 'boolean :group 'editing-basics :version "23.1")

    (define (mark . args)
      ;; GNU Emacs's `(mark)': where this buffer's mark is, or #f when it
      ;; has never been set. In Transient Mark mode it *signals* when the
      ;; mark is not active, unless `mark-even-if-inactive' says
      ;; otherwise or FORCE is passed - which is why `(mark t)' is the
      ;; spelling most callers use.
      ;;--------------------------------------------------------------
      (let ((force (if (pair? args) (car args) #f)))
        (if (or force (not (transient-mark-mode-value))
                (mark-active) (*mark-even-if-inactive*))
            (marker-position (mark-marker))
            (error "The mark is not active now"))))

    (define (set-mark position)
      ;; GNU Emacs's `set-mark': put the mark at POSITION and activate
      ;; it, or - given #f - clear it and deactivate. Emacs's docstring
      ;; warns callers off it: "Normally, when a new mark is set, the old
      ;; one should go on the stack. This is why most applications should
      ;; use `push-mark', not `set-mark'."
      ;;--------------------------------------------------------------
      (if position
          (begin
            (set-marker (mark-marker) position (current-buffer))
            (activate-mark 'no-tmm))
          (begin
            ;; "Normally we never clear mark-active except in Transient
            ;; Mark mode. But when we actually clear out the mark value
            ;; too, we must clear mark-active in any mode."
            (deactivate-mark #t)
            (set!mark-active #f)
            (set-marker (mark-marker) #f))))

    (define (region-active-p)
      ;; GNU Emacs's `region-active-p': Transient Mark mode is on and the
      ;; mark is active. Emacs asserts that the mark is set as well -
      ;; "somehow we sometimes end up with mark-active non-nil but
      ;; without the mark being set (bug#17324)" - and so does this.
      ;;--------------------------------------------------------------
      (and (transient-mark-mode-value) (mark-active) (mark #t) #t))

    (define (use-region-p)
      ;; GNU Emacs's `use-region-p': the region is active *and* worth
      ;; acting on, which is what the commands that act on it ask. An
      ;; empty region is not, unless `use-empty-active-region' says so.
      ;; (Emacs's mouse-1 caveat is about a mouse there is not one of.)
      ;;--------------------------------------------------------------
      (and (region-active-p)
           (or (< (region-beginning) (region-end))
               (*use-empty-active-region*))))

    (define (use-region-beginning)
      ;; GNU Emacs's `use-region-beginning` (`simple.el:7220`): "Return
      ;; the start of the region if `use-region-p' returns non-nil."
      ;;--------------------------------------------------------------
      (and (use-region-p) (region-beginning)))

    (define (use-region-end)
      ;; GNU Emacs's `use-region-end` (`simple.el:7227`): "Return the
      ;; end of the region if `use-region-p' returns non-nil."
      ;;--------------------------------------------------------------
      (and (use-region-p) (region-end)))

    (define (region-bounds)
      ;; GNU Emacs's `region-bounds' (`simple.el:7279'): "Return the
      ;; boundaries of the region. Value is a list of one or more cons
      ;; cells of the form (START . END)."
      ;;
      ;; Emacs asks `region-extract-function' for its `bounds' method,
      ;; which is how a rectangular region answers several cells. There
      ;; are no rectangular regions here, so this is the default
      ;; function's answer - the one pair.
      ;;--------------------------------------------------------------
      (list (cons (region-beginning) (region-end))))

    (define (check-mark for-region)
      ;; `callint.c:156`'s `check_mark`: the static its `r' and `m' codes
      ;; call before reading the mark. Signals when the mark is not set -
      ;; "The mark is not set now, so there is no region" for a region,
      ;; "The mark is not set now" otherwise - and when Transient Mark
      ;; mode is on, the mark is not active and `mark-even-if-inactive`
      ;; is nil. Answers the mark's position.
      ;;
      ;; **It is `callint.c`'s and it is here** because the state it
      ;; reads is: `mark-marker` is `editfns.c`'s, `transient-mark-mode`
      ;; and `mark-active` are `buffer.c`'s, and `command.scm` is a leaf
      ;; below all of them. It reaches this through the seam installed
      ;; just below, as it reaches `barf-if-buffer-read-only`.
      ;;
      ;; **The order is `check_mark`'s and not `region_limit`'s.** The
      ;; mark being *set* is asked first here and second in
      ;; `region-limit` (`editfns.c:232`), so `M-x kill-region` with
      ;; Transient Mark mode on and no mark set says "The mark is not set
      ;; now, so there is no region", not "The mark is not active now".
      ;;--------------------------------------------------------------
      (let ((mark (marker-position (mark-marker))))
        (unless mark
          (error (if for-region
                     "The mark is not set now, so there is no region"
                     "The mark is not set now")))
        (when (and (transient-mark-mode-value)
                   (not (*mark-even-if-inactive*))
                   (not (mark-active)))
          ;; `xsignal0 (Qmark_inactive)` - there are no condition symbols
          ;; here, so it is the message alone.
          (error "The mark is not active now"))
        mark))

    ;; The interactive codes' seams - `command.scm` declares them, this
    ;; library has all four, and the editor loads this one always.
    (*check-mark-function* check-mark)
    (*region-beginning-function* region-beginning)
    (*region-end-function* region-end)
    (*use-region-p-function* use-region-p)

    (define *activate-mark-hook* (make-parameter '()))
    (define *deactivate-mark-hook* (make-parameter '()))
    ;; ^ GNU Emacs's `activate-mark-hook' and `deactivate-mark-hook'.

    (define (activate-mark . args)
      ;; GNU Emacs's `activate-mark': set `mark-active', and - unless the
      ;; caller says not to touch it - turn Transient Mark mode on for
      ;; this one command if it is off.
      ;;
      ;; "No-TMM" is Emacs's name for the second argument; here it is the
      ;; first, since the only caller that passes it is `set-mark'.
      ;;--------------------------------------------------------------
      (let ((no-tmm (if (pair? args) (car args) #f)))
        (when (mark #t)
          (unless (region-active-p)
            (set!mark-active #t)
            (unless (or (transient-mark-mode-value) no-tmm)
              (set-buffer-local-value! (current-buffer)
                                       'transient-mark-mode 'lambda))
            (for-each (lambda (hook) (hook)) (*activate-mark-hook*))))))

    (define (deactivate-mark . args)
      ;; GNU Emacs's `deactivate-mark': make the mark inactive and run
      ;; the hook. FORCE does it even when the region was not active,
      ;; which is what `set-mark' with no position needs.
      ;;
      ;; Deactivation also updates the primary selection according to
      ;; `select-active-regions' - `simple.el:7084'. The var
      ;; `saved-region-selection', if non-nil, is the text in the region
      ;; prior to the last command modifying the buffer (`gui-select-text'
      ;; saves it, as insdel.c does before a modification): set the
      ;; selection to that, or to the current region. If another program
      ;; has acquired the selection, region deactivation should not
      ;; clobber it (Bug#11772), which is what the ownership questions in
      ;; the second branch ask.
      ;;
      ;; Not ported: the check of the `deactivate-mark' *variable*'s
      ;; `dont-save' value - the variable is the C command loop's flag,
      ;; which this tree's loop applies itself. The call to
      ;; `redisplay--update-region-highlight` at the end is made, as the
      ;; C makes it. `select-active-regions''s obsolete `only' value is
      ;; not ported either; the temporary Transient Mark mode this tree
      ;; knows is `lambda'.
      ;;--------------------------------------------------------------
      (let ((force (if (pair? args) (car args) #f)))
        (when (or (region-active-p) force)
          (when (and (*select-active-regions*)
                     (region-active-p)
                     (display-selections-p))
            (cond ((*saved-region-selection*)
                   (if (gui-backend-selection-owner-p 'PRIMARY)
                       (gui-set-selection 'PRIMARY (*saved-region-selection*)))
                   (*saved-region-selection* #f))
                  ((and (not (= (region-beginning) (region-end)))
                        (or (gui-backend-selection-owner-p 'PRIMARY)
                            (not (gui-backend-selection-exists-p 'PRIMARY))))
                   ;; `region-extract-function''s default for a nil
                   ;; METHOD is `filter-buffer-substring'
                   ;; (`simple.el:1447'), so a mode's own filter runs for
                   ;; the selection too - `magit-section`'s strips its
                   ;; text properties. The region's answers are positions,
                   ;; and so are the engine's, so nothing is converted.
                   (gui-set-selection 'PRIMARY
                                      (filter-buffer-substring
                                       (region-beginning)
                                       (region-end))))))
          ;; **A temporarily-enabled Transient Mark mode goes back to
          ;; what it was** - GNU Emacs's `cond' (`simple.el:7120'), whose
          ;; two branches this is:
          ;;
          ;;   ((eq (car-safe transient-mark-mode) 'only)
          ;;    (setq transient-mark-mode (cdr transient-mark-mode))
          ;;    (if (eq transient-mark-mode (default-value 'transient-mark-mode))
          ;;        (kill-local-variable 'transient-mark-mode)))
          ;;   ((eq transient-mark-mode 'lambda)
          ;;    (kill-local-variable 'transient-mark-mode)))
          ;;
          ;; The `only' branch was missing, and it is what makes a mouse
          ;; drag's region survive: `mouse-set-region-1' sets the
          ;; buffer-local to `(only . OLD)', and this is what puts OLD
          ;; back when the region is finally deactivated.
          ;;
          ;; `kill-local-variable' has no counterpart here - the local
          ;; value is a slot, and there is no way to remove one - so
          ;; "back to the default" is written as the default's value.
          ;; Every reader is `(transient-mark-mode-value)', which answers the
          ;; same thing either way.
          (let ((tmm (buffer-local-value (current-buffer)
                                         'transient-mark-mode #f)))
            (cond
             ((eq? (and (pair? tmm) (car tmm)) 'only)
              (set-buffer-local-value! (current-buffer)
                                       'transient-mark-mode (cdr tmm)))
             ((eq? tmm 'lambda)
              (set-buffer-local-value! (current-buffer) 'transient-mark-mode
                                       (*transient-mark-mode*)))))
          (set!mark-active #f)
          (for-each (lambda (hook) (hook)) (*deactivate-mark-hook*))
          ;; "and make sure the region is not highlighted any more":
          ;; `(redisplay--update-region-highlight (selected-window))`
          ;; (`simple.el:7125`).
          ;;
          ;; **Guarded on a frame being current.** The C's
          ;; `(selected-window)` always exists; this tree's headless
          ;; tests and batch scripts have no frame at all, and
          ;; `selected-window` signals there. With no frame there is no
          ;; window whose overlay could be painted, so there is nothing
          ;; to unhighlight.
          (when (*current-frame*)
            (redisplay--update-region-highlight (selected-window))))))

    (define-minor-mode transient-mark-mode
      "Toggle Transient Mark mode.

Transient Mark mode is a global minor mode.  When enabled, the
region is highlighted with the `region' face whenever the mark
is active.  The mark is \"deactivated\" after certain non-motion
commands, including those that change the text in the buffer, and
during shift or mouse selection by any unshifted cursor motion
command (see Info node `Shift Selection' for more details).

You can also deactivate the mark by typing \\[keyboard-quit] or
\\[keyboard-escape-quit].

Many commands change their behavior when Transient Mark mode is
in effect and the mark is active, by acting on the region instead
of their usual default part of the buffer's text.  Examples of
such commands include \\[comment-dwim], \\[flush-lines], \\[keep-lines],
\\[query-replace], \\[query-replace-regexp], \\[ispell], and \\[undo].
To see the documentation of commands that are sensitive to the
Transient Mark mode, invoke \\[apropos-documentation] and type \"transient\"
or \"mark.*active\" at the prompt."
      ;; `simple.el:7662`. **A placement departure**: the function
      ;; belongs with the mark chapter of `simple.el`, and this tree's
      ;; mark chapter is here, above the region-overlay machinery.
      ;;
      ;; **`:variable` is this tree's parameter pair.** GNU Emacs's mode
      ;; state is the global C variable `transient-mark-mode`; here the
      ;; global is `*transient-mark-mode*` (`buffer.scm`) and the
      ;; per-buffer reader is `(transient-mark-mode-value)`. The mode toggles
      ;; the global, as Emacs's `setq-default`-style global mode does;
      ;; the buffer-local pins - `activate-mark`'s `lambda` and
      ;; `mouse-set-region-1`'s `(only . OLD)` - are left alone.
      :global #t
      :group 'editing-basics
      :variable (lambda () (*transient-mark-mode*))
                (lambda (value) (*transient-mark-mode* value)))

    ;;----------------------------------------------------------------
    ;; The region is an overlay per window (`simple.el`)
    ;;----------------------------------------------------------------
    ;;
    ;; **Emacs 29+ does not paint the region from the mark at draw
    ;; time.** `redisplay--update-region-highlight` (`simple.el:7332`)
    ;; keeps one overlay per *window* - `window-parameter
    ;; 'internal-region-overlay` - whose face is `region`, moved on every
    ;; redisplay to `[window-point, mark]`. Because the overlay carries
    ;; the `window` property, `face_at_buffer_position` ignores it in
    ;; every other window (`overlay_matches_window`, `buffer.c:3367`),
    ;; and `highlight-nonselected-windows` decides whether windows other
    ;; than the selected one have one at all. That is why two windows on
    ;; one buffer can show different regions, and why a window that is
    ;; not selected shows none unless the user says otherwise.

    (define highlight-nonselected-windows #f)
    (set! highlight-nonselected-windows highlight-nonselected-windows)
    ;; ^ GNU Emacs's `highlight-nonselected-windows` (`xdisp.c:38830`):
    ;; "Non-nil means highlight active region even in nonselected
    ;; windows. When nil (the default), the active region is only
    ;; highlighted when the window is selected."

    (define (redisplay--unhighlight-overlay-function rol)
      ;; GNU Emacs's `redisplay--unhighlight-overlay-function`
      ;; (`simple.el:7285`): "If ROL is an overlay, call
      ;; `delete-overlay`."
      ;;--------------------------------------------------------------
      (when (overlayp rol) (delete-overlay rol)))

    (define redisplay-unhighlight-region-function
      (lambda (rol) (redisplay--unhighlight-overlay-function rol)))
    (set! redisplay-unhighlight-region-function
          redisplay-unhighlight-region-function)
    ;; ^ GNU Emacs's `redisplay-unhighlight-region-function`: the hook a
    ;; caller may replace; a plain variable, as the C declares it.

    (define (redisplay--highlight-overlay-function start end window rol . rest)
      ;; GNU Emacs's `redisplay--highlight-overlay-function`
      ;; (`simple.el:7294`): "Update the overlay ROL in WINDOW with FACE
      ;; in range START-END."
      ;;
      ;; The priority is `(nil . 100)`: normal priority so that a large
      ;; region does not hide the overlays within it, but high secondary
      ;; priority so that a small overlay ending or starting inside the
      ;; region does not hide the region's boundaries.
      ;;--------------------------------------------------------------
      (let ((face (if (pair? rest) (car rest) 'region)))
        (if (not (overlayp rol))
            (let ((nrol (make-overlay start end)))
              ((redisplay--unhighlight-region-function-value) rol)
              (overlay-put nrol 'window window)
              (overlay-put nrol 'face face)
              (overlay-put nrol 'priority (cons #f 100))
              nrol)
            ;; Elisp's `if` takes several ELSE forms; Scheme's does not.
            (begin
              (unless (eq? (overlay-get rol 'face) face)
                (overlay-put rol 'face face))
              (unless (and (eq? (overlay-buffer rol) (current-buffer))
                           (eqv? (overlay-start rol) start)
                           (eqv? (overlay-end rol) end))
                (move-overlay rol start end (current-buffer)))
              rol))))

    (define (redisplay-highlight-region-function start end window rol . rest)
      (apply redisplay--highlight-overlay-function start end window rol rest))
    (set! redisplay-highlight-region-function
          redisplay-highlight-region-function)
    ;; ^ GNU Emacs's `redisplay-highlight-region-function`
    ;; (`simple.el:7324`): "Function to move the region-highlight
    ;; overlay." Caller-replaceable, hence a variable.

    (define (redisplay--highlight-region-function-value)
      ;; The variable above with a buffer's own value winning over the
      ;; global one - `setq-local`'s semantics. **The variable is a plain
      ;; `defvar` in Emacs, but a mode may still `setq-local` it** -
      ;; `magit-section-mode` does - and then the redisplay must use that
      ;; buffer's function, which is why the reads go through here. The
      ;; slot is keyed by the Emacs symbol.
      ;;--------------------------------------------------------------
      (let ((buffer (current-buffer)))
        (if (and buffer
                 (local-variable-p 'redisplay-highlight-region-function buffer))
            (buffer-local-value buffer 'redisplay-highlight-region-function)
            redisplay-highlight-region-function)))

    (define (redisplay--unhighlight-region-function-value)
      ;; `redisplay-unhighlight-region-function`, buffer-locally - see
      ;; the previous function.
      ;;--------------------------------------------------------------
      (let ((buffer (current-buffer)))
        (if (and buffer
                 (local-variable-p 'redisplay-unhighlight-region-function
                                   buffer))
            (buffer-local-value buffer
                                'redisplay-unhighlight-region-function)
            redisplay-unhighlight-region-function)))

    (define *minibuffer-selected-window-function* (make-parameter #f))
    ;; ^ A seam: `redisplay--update-region-highlight`'s minibuffer arm
    ;; needs `minibuffer-selected-window`, which is `minibuffer.scm`'s
    ;; and that library is above this one. `minibuffer.scm` installs it
    ;; as it loads.

    (define (redisplay--update-region-highlight window)
      ;; GNU Emacs's `redisplay--update-region-highlight`
      ;; (`simple.el:7332`): keep WINDOW's region overlay in step with
      ;; its point and the buffer's mark, or delete it when the region
      ;; is not active or not to be shown in this window.
      ;;
      ;; **The second arm is `(window-minibuffer-p)` with no argument** -
      ;; "is the *selected* window a minibuffer window" - and `window` is
      ;; then the window the prompt was entered from. While a prompt is
      ;; up, that window keeps its region; other windows do not.
      ;;--------------------------------------------------------------
      (let ((rol (window-parameter window 'internal-region-overlay)))
        (if (not (and (region-active-p)
                      (or highlight-nonselected-windows
                          (eq? window (selected-window))
                          (and (window-minibuffer-p (selected-window))
                               (let ((fn (*minibuffer-selected-window-function*)))
                                 (and fn (eq? window (fn))))))))
            ((redisplay--unhighlight-region-function-value) rol)
            (let* ((pt (window-point window))
                   (mk (mark))
                   (start (min pt mk))
                   (end (max pt mk))
                   (new ((redisplay--highlight-region-function-value)
                         start end window rol)))
              (unless (equal? new rol)
                (set-window-parameter window 'internal-region-overlay new))))))

    (define *pre-redisplay-functions*
      (make-parameter (list redisplay--update-region-highlight)))
    ;; ^ GNU Emacs's `pre-redisplay-functions` (`simple.el:7376`): "Hook
    ;; run just before redisplay. It is called in each window that is to
    ;; be redisplayed. It takes one argument, which is the window that
    ;; will be redisplayed. When run, the `current-buffer' is set to the
    ;; buffer displayed in that window." The default value is the region
    ;; updater, as Emacs's is.

    (define-custom *mark-ring-max* 16
      "Maximum size of mark ring.  Start discarding off end if gets this big."
      :type 'natnum :group 'editing-basics)
    ;; ^ GNU Emacs's `mark-ring-max': "Maximum size of mark ring."

    (define (mark-ring)
      ;; The buffer's own mark ring, most recent first: GNU Emacs's
      ;; `mark-ring', which is buffer-local.
      ;;--------------------------------------------------------------
      (buffer-local-value (current-buffer) 'mark-ring '()))

    (define (set!mark-ring entries)
      (set-buffer-local-value! (current-buffer) 'mark-ring entries))

    (define (push-mark . args)
      ;; GNU Emacs's `push-mark': put the mark where LOCATION says (point
      ;; by default), pushing the old mark onto the buffer's mark ring,
      ;; and say "Mark set" unless NOMSG.
      ;;
      ;; The third argument ACTIVATE is Emacs's: the mark is activated
      ;; when it is passed, and - when Transient Mark mode is *off* -
      ;; always, since with no transient mark there is nothing for
      ;; activation to do but the region is still worth having.
      ;;--------------------------------------------------------------
      (let ((location (if (pair? args) (car args) #f))
            (nomsg (if (and (pair? args) (pair? (cdr args))) (cadr args) #f))
            (activate (if (and (pair? args) (pair? (cdr args))
                               (pair? (cddr args)))
                          (caddr args)
                          #f)))
        (when (mark #t)
          ;; **Emacs's `let` and its binding, both of which were
          ;; missing.** `push-mark` wraps this whole step in
          ;;
          ;;   (let ((old (nth mark-ring-max mark-ring))
          ;;         (history-delete-duplicates nil))
          ;;     (add-to-history 'mark-ring (copy-marker (mark-marker))
          ;;                     mark-ring-max t)
          ;;     (when old (set-marker old nil)))
          ;;
          ;; The binding is not decoration: `add-to-history` removes
          ;; duplicates when the *variable* says so, so Emacs overrides a
          ;; user's `(setq history-delete-duplicates t)` for the mark
          ;; ring only. Without it, a repeated mark would be dropped from
          ;; the ring where Emacs keeps it.
          ;;
          ;; The teardown is the other half: the entry the truncation
          ;; pushes off is otherwise left pointing into the buffer, and a
          ;; marker that points somewhere keeps its buffer's marker list
          ;; alive. Emacs unsets it here and nothing else does.
          (let ((old (nth (*mark-ring-max*) (mark-ring))))
            (parameterize ((*history-delete-duplicates* #f))
              (set!mark-ring
               (add-to-history (mark-ring)
                               (copy-marker (mark-marker))
                               (*mark-ring-max*) #t)))
            (when old (set-marker old #f (current-buffer)))))
        (set-marker (mark-marker) (or location (buffer-pt
                                                 (current-buffer)))
                    (current-buffer))
        (unless (or nomsg (*echo-area-buffer*))
          ;; `(message "Mark set")', the C's own call - which logs, so a
          ;; `C-SPC` leaves its line in `*Messages*` (measured, Emacs
          ;; 31.1; `set!frame-message` is the display half and does not).
          (message "Mark set"))
        (when (or activate (not (transient-mark-mode-value)))
          (set-mark (mark #t)))
        #f))

    (define (pop-mark)
      ;; GNU Emacs's `pop-mark': take the last mark off the ring and make
      ;; it the mark, "does not set point", and deactivate.
      ;;--------------------------------------------------------------
      (let ((ring (mark-ring)))
        (when (pair? ring)
          (set!mark-ring
           (append (cdr ring)
                   (list (copy-marker (mark-marker)))))
          (set-marker (mark-marker) (marker-position (car ring))
                      (current-buffer))
          (set-marker (car ring) #f (current-buffer))))
      (deactivate-mark))

    (define (push-mark-command arg nomsg)
      ;; GNU Emacs's `push-mark-command': set the mark at point, or - if
      ;; it is already there and no prefix argument was given - just
      ;; activate it.
      ;;--------------------------------------------------------------
      (let ((here (mark #t))
            (point (buffer-pt (current-buffer))))
        (if (or arg (not here) (not (= here point)))
            (push-mark #f nomsg #t)
            (begin
              (activate-mark 'no-tmm)
              (unless nomsg
                (set!frame-message (*current-frame*)
                                           "Mark activated"))))))

    (define (pop-to-mark-command)
      ;; GNU Emacs's `pop-to-mark-command': jump to the mark, and put a
      ;; new one - off the ring - where it was.
      ;;--------------------------------------------------------------
      (if (not (mark #t))
          (error "No mark set in this buffer")
          (begin
            (when (= (buffer-pt (current-buffer)) (mark #t))
              (set!frame-message (*current-frame*) "Mark popped"))
            (set-point (current-buffer) (mark #t))
            (pop-mark))))

    (define-command (set-mark-command arg)
      ;; GNU Emacs's `set-mark-command' (C-SPC, and C-@, which is the
      ;; same key): set the mark where point is and activate it, or - with
      ;; a prefix argument - jump to the mark and pop a new one off the
      ;; ring.
      ;;
      ;; The rest of Emacs's version is about `set-mark-command-repeat-pop'
      ;; and the global mark ring, neither of which is here yet; what is
      ;; here is the part C-SPC needs. Repeating C-SPC on an active region
      ;; deactivates it, which is how the same key turns the region off.
      "Set the mark where point is, and activate it; or jump to the mark."
      (interactive "P")
         ;; Emacs's `cond', clause for clause, less the two that are
         ;; about `set-mark-command-repeat-pop' and the global mark ring.
         ;; (`C-u C-u' is the raw argument 16 here rather than a cons,
         ;; because a repeated C-u counts up instead of making one.)
         (cond
          ;; `(and (consp arg) (> (prefix-numeric-value arg) 4))' in
          ;; Emacs: only `C-u C-u' sets the mark here unconditionally.
          ((and (pair? arg) (> (car arg) 4)) (push-mark-command #f #f))
          ((not (eq? (*last-command*) set-mark-command))
           (if arg (pop-to-mark-command) (push-mark-command #t #f)))
          (arg (pop-to-mark-command))
          ((region-active-p)
           (deactivate-mark)
           (set!frame-message (*current-frame*) "Mark deactivated"))
          (else
           (activate-mark)
           (set!frame-message (*current-frame*) "Mark activated"))))

    (define-command (mark-whole-buffer)
      ;; GNU Emacs's `mark-whole-buffer' (C-x h): point at the beginning
      ;; and the mark at the end, with the old mark pushed first.
      ;;
      ;; Emacs goes to `minibuffer-prompt-end' rather than to the start of
      ;; the buffer; the prompt is not in the buffer here, so the two are
      ;; the same.
      "Put point at beginning and mark at end of buffer."
      (interactive)
      (push-mark)
      (push-mark (buffer-z (current-buffer)) #f #t)
      (set-point (current-buffer) 1))

    ;;----------------------------------------------------------------
    ;; The keys GNU Emacs binds these commands to
    ;;
    ;; simple.el states them beside the commands, with
    ;; `(define-key global-map ...)', and this is the same: the binding for
    ;; `forward-char' is written where `forward-char' is defined rather than
    ;; in one list of every binding in the editor. It is a load-time side
    ;; effect, which is what makes it right - the binding exists once the
    ;; command does, and a library is loaded once however many times it is
    ;; imported.
    ;;------------------------------------------------------------------

    (define-key *default-keymap* (kbd "C-f") forward-char)
    (define-key *default-keymap* (kbd "C-b") backward-char)
    (define-key *default-keymap* (kbd "C-n") next-line)
    (define-key *default-keymap* (kbd "C-p") previous-line)
    (define-key *default-keymap* (kbd "C-a") beginning-of-line)
    (define-key *default-keymap* (kbd "C-e") end-of-line)
    (define-key *default-keymap* (kbd "C-d") delete-char)
    ;; DEL, the C's `""' (`bindings.el:1318'). It is *not* `C-h':
    ;; that is `help-command' there (`help.el:124'), which this tree has
    ;; not ported, so `C-h' is left unbound rather than made to delete -
    ;; which is what it did while the terminal decoder folded the two
    ;; bytes together.
    (define-key *default-keymap* (kbd "DEL") backward-delete-char)
    (define-key *default-keymap* (kbd "C-k") kill-line)
    ;; `bindings.el:1409`: the event is the symbol
    ;; `C-S-backspace` - `(kbd "C-S-backspace")` is an error in
    ;; Emacs too ("C-S- must prefix a single character").
    (define-key *default-keymap* (vector 'C-S-backspace)
      kill-whole-line)
    (define-key *default-keymap* (kbd "C-m") insert-newline)
    (define-key *default-keymap* (kbd "C-j") insert-newline)
    (define-key *default-keymap* (kbd "C-g") keyboard-quit)
    ;; The mark. GNU Emacs binds this to TWO keys, and outside a terminal
    ;; they are not the same key at all - `bindings.el' has both lines:
    ;;
    ;;     (define-key global-map "\C-@" 'set-mark-command)
    ;;     (define-key global-map [?\C- ] 'set-mark-command)
    ;;
    ;; The first is the NUL byte. A terminal sends NUL for either key, so
    ;; there one binding serves; a *window system* sends a `space' keysym
    ;; with the control modifier for C-SPC and a `at' keysym for C-@, so
    ;; on GTK they are two separate events - and an editor with only the
    ;; first has a `set-mark-command' that silently does nothing when
    ;; C-SPC is pressed. That is what the GTK backend showed: the region
    ;; tests passed because they were driven with C-@.
    ;;
    ;; The event translation folds NUL to `C-@' (`term.sld'), which is
    ;; Emacs's own `(define-key function-key-map [?\C-@] [?\C-\s])' the
    ;; other way round - Emacs folds the terminal's byte *to* the window
    ;; system's spelling, and calls C-SPC the advertised binding.
    (define-key *default-keymap* (kbd "C-@") set-mark-command)
    (define-key *default-keymap* (kbd "C-SPC") set-mark-command)
    (define-key *default-keymap* (kbd "C-x h") mark-whole-buffer)
    ;; GNU Emacs's `right-char` and `left-char` (`bindings.el:1128`,
    ;; `:1152`): what the left and right arrow keys run. With no bidi
    ;; text - `current-bidi-paragraph-direction` is always
    ;; `left-to-right` here - the bodies degenerate to `forward-char`
    ;; and `backward-char`, which is all this tree can distinguish; the
    ;; `visual-order-cursor-movement` branch is a display-order question
    ;; this redisplay does not have.
    ;;
    ;; **They exist so that the terminal's menus can follow the arrows.**
    ;; `tty-menu-navigation-map` substitutes `right-char` and
    ;; `left-char` for `tty-menu-next-menu`/`tty-menu-prev-menu`, so the
    ;; arrow keys move between menu-bar menus exactly when the global
    ;; map binds them to these commands - which is what GNU Emacs's
    ;; `bindings.el:1412-1415` does and what this tree had not.
    (define-command (right-char . rest)
      "Move point N characters to the right (to the left if N is negative).
On reaching beginning or end of buffer, stop and signal error.
Interactively, N is the numeric prefix argument.
If N is omitted or nil, move point 1 character to the right."
      (interactive "^p")
      (forward-char (if (pair? rest) (car rest) #f)))

    (define-command (left-char . rest)
      "Move point N characters to the left (to the right if N is negative).
On reaching beginning or end of buffer, stop and signal error.
Interactively, N is the numeric prefix argument.
If N is omitted or nil, move point 1 character to the left."
      (interactive "^p")
      (backward-char (if (pair? rest) (car rest) #f)))

    ;; The named keys a terminal sends for its arrow, home and end keys:
    ;; GNU Emacs binds these in `global-map` too, and to the same
    ;; commands as the control keys beside them. Keeping them separate
    ;; from those control keys is what leaves `M-<up>` free to be
    ;; `minibuffer-previous-completion` in a minibuffer.
    (define-key *default-keymap* (kbd "<up>") previous-line)
    (define-key *default-keymap* (kbd "<down>") next-line)
    ;; **`bindings.el:1412-1415`'s own bindings**: `[left]` is
    ;; `left-char` and `[right]` is `right-char`, not `backward-char`
    ;; and `forward-char`. They differ only in a bidi paragraph, which
    ;; this tree has none of - and they differ for the menu, which is
    ;; what makes the arrows move between menus.
    (define-key *default-keymap* (kbd "<left>") left-char)
    (define-key *default-keymap* (kbd "<right>") right-char)
    (define-key *default-keymap* (kbd "<home>") beginning-of-line)
    (define-key *default-keymap* (kbd "<end>") end-of-line)
    (define-key *default-keymap* (kbd "<delete>") delete-char)
    ;; PgUp and PgDn: `bindings.el:1418-1419' binds `[prior]' to
    ;; `scroll-down-command' and `[next]' to `scroll-up-command' - the
    ;; same two commands C-v and M-v run. Without them the keys were
    ;; unbound, and an unbound key was taken for a self-inserting
    ;; character, so in a read-only Dired buffer PgDn said only "Buffer is
    ;; read-only" and otherwise did nothing.
    (define-key *default-keymap* (kbd "<prior>") scroll-down-command)
    (define-key *default-keymap* (kbd "<next>") scroll-up-command)
    ;; Undo, on the keys GNU Emacs binds it to - and there are *four* of
    ;; them, not one, because the two front ends do not spell them alike.
    ;; `bindings.el:1237-1238' has
    ;;
    ;;     (define-key global-map [?\C-/] 'undo)
    ;;     (define-key global-map "\C-_" 'undo)
    ;;
    ;; - a *keysym* vector for C-/ and a *byte* string for C-_. In a
    ;; terminal they are the same byte (31) and one binding serves both;
    ;; in a window system they are two different events, so a binding
    ;; written as the byte leaves C-/ and C-_ dead. The undo-redo keys
    ;; are the same thing, `bindings.el:1247-1248': `[(control ??)]' is
    ;; C-? and `[?\C-\M-_]' is C-M-_.
    ;;
    ;; On a terminal C-? *is* DEL, which arrives as backspace, so it
    ;; cannot be bound there - the comment above this in the byte spelling
    ;; was a terminal's answer, not a general one.
    (define-key *default-keymap* (kbd "C-x u") undo)
    (define-key *default-keymap* (kbd "C-/") undo)
    (define-key *default-keymap* (kbd "C-_") undo)
    (define-key *default-keymap* (kbd "C-?") undo-redo)
    (define-key *default-keymap* (kbd "C-M-_") undo-redo)
    ;; and the byte spelling is what a terminal delivers for *both* C-/
    ;; and C-_, where a window system sends two different keysyms - which
    ;; is why Emacs's `bindings.el' has `\C-_' (the byte) as well as
    ;; `[?\C-/]' (the keysym), and why they are two bindings here and
    ;; not one: `kbd "C-_"' names the keysym, and the terminal's byte 31
    ;; is a different key that only the byte spelling reaches.
    (define-key *default-keymap*
      (kbd "C-_") undo)
    (define-key *default-keymap*
      (kbd "M-C-_") undo-redo)
    (define-key *default-keymap* (kbd "C-x u") undo)
    ;; `read-only-mode' is C-x C-q, which is where files.el:9330 binds
    ;; it; `C-x q' is kbd-macro-query's key in Emacs, which is not
    ;; ported.
    (define-key *default-keymap* (kbd "C-x C-q")
      read-only-mode)
    (define-key *default-keymap* (kbd "C-x C-x")
      exchange-point-and-mark)
    ;; `bindings.el` binds TAB to `indent-for-tab-command`; the command
    ;; indents the line, or inserts a tab where `indent-relative` would
    ;; not move, which is why `self-insert-tab` is no longer what the key
    ;; reaches.
    (*this-command-function* (lambda () (*this-command*)))
    (*last-command-function* (lambda () (*last-command*)))
    (define-key *default-keymap* (kbd "C-i") indent-for-tab-command)
    (define-key *default-keymap* (kbd "C-v") scroll-up-command)
    (define-key *default-keymap* (kbd "M-v") scroll-down-command)
    (define-key *default-keymap* (kbd "M-<") beginning-of-buffer)
    (define-key *default-keymap* (kbd "M->") end-of-buffer)
    (define-key *default-keymap*
      (kbd "M-C-\\") beginning-of-buffer)
    (define-key *default-keymap*
      (kbd "M-C-^") end-of-buffer)
    ;; The numeric argument, on every key GNU Emacs binds it to:
    ;; `bindings.el' puts `digit-argument' on M-0 to M-9, on C-0 to C-9
    ;; and on C-M-0 to C-M-9, and `negative-argument' on M--, C-- and
    ;; C-M--. C-u is `universal-argument` (`simple.el:5568`), which
    ;; `UPDATE-PREFIX!` consumes when the binding says so, as Emacs's
    ;; `universal-argument-map` does after the command has run.
    (define-key *default-keymap* (kbd "C-u") universal-argument)
    ;; **The digit is *interpolated*** - `(kbd "M-digit")' is the literal
    ;; word `digit', so the loop bound the *one* key `M-digit' ten times
    ;; over and no digit ever reached `digit-argument'. The loop was
    ;; written with a `digit' binding that its body never used, which is
    ;; why reading it did not show the mistake; it came out the day `kbd'
    ;; started *refusing* a modifier prefix on a word longer than one
    ;; character, as Emacs's `key-parse' does ("M- must prefix a single
    ;; character, not digit").
    (let loop ((i 0))
      (when (<= i 9)
        (let ((digit (number->string i)))
          (define-key *default-keymap*
            (kbd (string-append "M-" digit)) digit-argument)
          (define-key *default-keymap*
            (kbd (string-append "C-" digit)) digit-argument)
          (define-key *default-keymap*
            (kbd (string-append "M-C-" digit)) digit-argument))
        (loop (+ 1 i))))
    (define-key *default-keymap* (kbd "M--") negative-argument)
    (define-key *default-keymap* (kbd "C--") negative-argument)
    (define-key *default-keymap*
      (kbd "M-C--") negative-argument)
    (define-key *default-keymap* (kbd "M-f") forward-word)
    (define-key *default-keymap* (kbd "M-b") backward-word)
    (define-key *default-keymap* (kbd "M-d") kill-word)
    (define-key *default-keymap*
      (kbd "M-C-h") backward-kill-word)
        (define-key *default-keymap* (kbd "C-y") yank)
    (define-key *default-keymap* (kbd "M-y") yank-pop)
    (define-key *default-keymap* (kbd "C-w") kill-region)
    (define-key *default-keymap* (kbd "M-w") kill-ring-save)

    (define (make-separator-line . rest)
      ;; GNU Emacs's `make-separator-line' (`simple.el:760'): "Make a
      ;; string appropriate for usage as a visual separator line. This
      ;; uses the `separator-line' face. If LENGTH is nil, use the
      ;; window width."
      ;;
      ;; The first test is Emacs's: a graphic display or one that can
      ;; draw a strike-through or an underline gets a blank line in the
      ;; `separator-line' face; one that can do neither gets literal
      ;; dashes.
      ;;--------------------------------------------------------------
      (let ((length (and (pair? rest) (car rest))))
        (if (or (display-graphic-p)
                (display-supports-face-attributes-p '(:strike-through #t))
                (display-supports-face-attributes-p '(:underline #t)))
            (if length
                (string-append (propertize (make-string length #\space)
                                           'face 'separator-line)
                               "\n")
                (propertize "\n" 'face '(:inherit separator-line :extend #t)))
            ;; "In terminals that don't support underline or
            ;; strike-through, use a line of dashes."
            (string-append
             (propertize (make-string (or length (- (window-body-width
                                                     (selected-window))
                                                    1))
                                      #\-)
                         'face 'separator-line)
             "\n"))))

    ;;----------------------------------------------------------------
    ;; Line surgery and whitespace - simple.el
    ;;
    ;; `open-line' (C-o), `delete-indentation'/`join-line' (M-^),
    ;; `fixup-whitespace' (which `delete-indentation' uses),
    ;; `delete-blank-lines' (C-x C-o), `delete-horizontal-space' (M-\),
    ;; `just-one-space' (M-SPC), and the two directions mg's
    ;; `delleadwhite' and `deltrailwhite' do - which this tree spells
    ;; `delete-leading-space' and `delete-trailing-space', there being
    ;; no Emacs command of either name: both are
    ;; `delete-space--internal' with its one knob turned.
    ;;
    ;; Not ported of `open-line': the fill prefix and `left-margin'
    ;; insertion, there being no fill prefix or margin here.
    ;; Not ported of `fixup-whitespace': the `\s)' and `\s(' clauses -
    ;; the close- and open-parenthesis *syntax classes*, which need a
    ;; syntax table, so a space is left between words and none only at
    ;; the line's ends.
    ;;----------------------------------------------------------------

    (define (%blank-line? ed)
      ;; Whether the line point is on is blank: nothing on it but
      ;; spaces and tabs. `looking-at "[ \t]*$"' from the line's
      ;; beginning, which is how `delete-blank-lines' asks.
      ;;--------------------------------------------------------------
      (let ((start (text-editor-get-start-of-line ed))
            (end (text-editor-get-end-of-line ed)))
        (if (= start end)
            #t
            (let loop ((i start))
              (cond ((= i end) #t)
                    ((memv (fetch-char ed i) '(#\space #\tab))
                     (loop (+ i 1)))
                    (else #f))))))

    (define (open-line n)
      ;; GNU Emacs's `open-line' (simple.el:700): "Insert a newline and
      ;; leave point before it. With arg N, insert N newlines." The
      ;; body is `(newline n)' then `(goto-char loc)' - the newlines go
      ;; in at point and point goes back in front of them. What is kept
      ;; of the rest is the `(end-of-line)' - a no-op with no fill
      ;; prefix or margin to have been inserted, which is why the
      ;; whole loop drops out.
      ;;--------------------------------------------------------------
      (let* ((ed (current-buffer))
             (loc (buffer-pt ed)))
        (text-editor-undo-boundary! ed)
        ;; The `(newline n)' the note above names: `newline`'s own command
        ;; here is `insert-newline`, which sends the break through
        ;; `self-insert-command` as `newline` does. The hand-rolled loop
        ;; this replaces inserted raw `#\newline`s through the engine
        ;; facade - no `self-insert`, and so no property inheritance.
        (insert-newline n)
        (set-point ed loc)))

    (define-command (open-line-command n)
      ;; `open-line' as a command - the name keeps `open-line''s, the
      ;; way `kill-line' and `kill-line-command' split.
      "Insert a newline and leave point before it."
      (interactive (list (uarg->integer 1 (current-prefix-arg))))
      (open-line n))

    (define-command (delete-indentation-command arg beg end)
      ;; GNU Emacs's `delete-indentation' (simple.el:778): "Join this
      ;; line to previous and fix up whitespace at join." With a prefix
      ;; ARG, join the current line to the following line. When BEG and
      ;; END are non-nil, join all lines in the region they define -
      ;; going to END first, but only if the region spans multiple
      ;; lines. The region is ignored when a prefix arg is given.
      ;; `join-line' is the alias Emacs defines of this; there is no
      ;; aliasing here, so the binding below is on this name.
      ;; What is not ported is the fill prefix deletion, there being no
      ;; fill prefix - and `barf-if-buffer-read-only' in the
      ;; interactive form, the deletion's own read-only error taking
      ;; its place.
      "Join this line to previous and fix up whitespace at join."
      (interactive
       (list (current-prefix-arg)
             (and (use-region-p) (region-beginning))
             (and (use-region-p) (region-end))))
      ;; Consistently deactivate mark even when no text is changed.
      (set-buffer-local-value! (current-buffer) 'deactivate-mark #t)
      (if (and beg (not arg))
          ;; Region is active. Go to END, but only if region spans
          ;; multiple lines.
          (and (goto-char beg)
               (> end (line-end-position))
               (goto-char end))
          ;; Region is inactive. Set a loop sentinel (subtracting 1 in
          ;; order to compare less than BOB).
          (begin
            (set! beg (- (line-beginning-position (and arg 2)) 1))
            (when arg (forward-line))))
      (let ((prefix (and #f "")))   ; no fill prefix
        ;; Elisp's `(while (and (> (line-beginning-position) beg)
        ;; (forward-line 0) (= (preceding-char) ?\n)) ...)': the
        ;; `forward-line 0' has two roles - it moves point to the
        ;; beginning of the line and its answer is always true (0 is
        ;; true in Elisp, false here) - so here the move is
        ;; `beginning-of-line' and the condition goes on.
        (let loop ()
          (when (and (> (line-beginning-position) beg)
                     ;; Elisp's `(forward-line 0)' answers 0, which is
                     ;; true there; `beginning-of-line' here answers
                     ;; nothing, so the condition supplies the value
                     (begin (beginning-of-line) #t)
                     ;; Elisp's `(preceding-char)' answers 0 at BOB, so
                     ;; `(= 0 ?\n)' is false there; this one answers #f,
                     ;; which is the same false answer
                     (and (preceding-char)
                          (char=? (preceding-char) #\newline)))
            (delete-char -1)
            (fixup-whitespace)
            (loop)))))

(define (fixup-whitespace)
      ;; GNU Emacs's `fixup-whitespace' (simple.el:1123): "Fixup white
      ;; space between objects around point. Leave one space or none,
      ;; according to the context."
      ;;
      ;; The parenthesis classes are Emacs's `\s)' and `\s'', which the
      ;; regexp engine translates from the buffer's syntax table. Until
      ;; 2026-11-15 this was bolp/eolp alone, because a syntax class was
      ;; not expressible in a regexp here - and the difference shows the
      ;; moment a line is joined to a closing paren: `(a b )' where Emacs
      ;; gives `(a b)'.
      ;;--------------------------------------------------------------
      (save-excursion
        (delete-horizontal-space #f)
        (if (or (looking-at "^\\|$\\|\\s)")
                (save-excursion (forward-char -1)
                                (looking-at "$\\|\\s(\\|\\s'")))
            #f
            (insert " "))))

    (define-command (delete-horizontal-space . rest)
      ;; GNU Emacs's `delete-horizontal-space' (simple.el:1135): "Delete
      ;; all spaces and tabs around point." BACKWARD-ONLY is the prefix
      ;; argument, which Emacs passes to `delete-space--internal' the
      ;; same way.
      ;;
      ;; The DEFUN is `(delete-horizontal-space &optional backward-only)'
      ;; - a nil argument means absent - so this takes a rest parameter:
      ;; `(delete-horizontal-space)' is ordinary Elisp, and the ported
      ;; `c-indent-new-comment-line' and `cc-cmds`' line-break helpers
      ;; call it that way.
      "Delete all spaces and tabs around point."
      (interactive (list (current-prefix-arg)))
      (delete-space--internal " \t" (and (pair? rest) (car rest))))

    (define-command (delete-all-space backward-only)
      ;; GNU Emacs's `delete-all-space' (simple.el:1140): "Delete all
      ;; spaces, tabs, and newlines around point."
      "Delete all spaces, tabs, and newlines around point."
      (interactive (list (current-prefix-arg)))
      (delete-space--internal " \t\r\n" backward-only))

    (define (delete-space--internal chars backward-only)
      ;; GNU Emacs's `delete-space--internal' (simple.el:1147): "Delete
      ;; CHARS around point" - the skips move point the way the
      ;; original's do, and the deletion runs between where they leave
      ;; it. What is not ported is the `constrain-to-field' pair,
      ;; there being no fields.
      ;;--------------------------------------------------------------
      (if backward-only
          (delete-region (buffer-pt (current-buffer))
                         (begin
                           (skip-chars-backward chars)
                           (buffer-pt (current-buffer))))
          (begin
            (skip-chars-forward chars)
            (delete-region (buffer-pt (current-buffer))
                           (begin
                             (skip-chars-backward chars)
                             (buffer-pt (current-buffer)))))))

    (define-command (delete-leading-space)
      ;; mg's `delleadwhite' - the whitespace *before* point - which is
      ;; `delete-space--internal' with its one knob turned; there is no
      ;; Emacs command of this name.
      "Delete all spaces and tabs before point."
      (interactive)
      (delete-space--internal " \t" #t))

    (define-command (delete-trailing-space)
      ;; mg's `deltrailwhite' - the whitespace *after* point - the other
      ;; turn of `delete-space--internal''s knob.
      "Delete all spaces and tabs after point."
      (interactive)
      (delete-space--internal " \t" #f))

    (define-command (forward-to-indentation arg)
      "Move forward ARG lines and position at first nonblank character."
      (interactive "^p")
      ;; `simple.el:...': one line of the C's `forward-line` followed by
      ;; the horizontal skip.
      ;;--------------------------------------------------------------
      (forward-line (if arg arg 1))
      (skip-chars-forward " \t"))

    (define-command (just-one-space . n-arg)
      ;; GNU Emacs's `just-one-space' (simple.el:1162): "Delete all
      ;; spaces and tabs around point, leaving one space (or N
      ;; spaces)." A negative N deletes newlines as well and leaves
      ;; -N spaces. The subtlety of the original: the spaces a
      ;; bounded skip forward consumes come OFF N - which is why the
      ;; spaces that stay are the ones the skip stepped over, and a
      ;; point already inside a run leaves exactly one.
      "Delete all spaces and tabs around point, leaving one space (or N spaces)."
      (interactive (list (uarg->integer 1 (current-prefix-arg))))
      (let ((n (if (pair? n-arg) (car n-arg) 1)))
       (let* ((ed (current-buffer))
             (skip-characters (if (and n (< n 0)) " \t\n\r" " \t"))
             (num (abs (or n 1))))
        ;; the skips move point the way the original's do
        (skip-chars-backward skip-characters)
        ;; the bounded skip: spaces only, at most NUM of them, and
        ;; what it skipped comes off NUM - the spaces it stepped over
        ;; are the ones that stay
        (let* ((num (- num (skip-chars-forward " " (+ num (point)))))
               (mid (buffer-pt ed))
               (end (begin
                      (skip-chars-forward skip-characters)
                      (buffer-pt ed))))
          (delete-region mid end)
          (insert (make-string num #\space))))))

    (define (%blank-line-up ed pos)
      ;; The position `re-search-backward "[^ \t\n]"' and `(forward-
      ;; line 1)' find walking up from POS: the start of the line after
      ;; the first non-blank one. #f - which the caller reads as
      ;; `point-min' - when nothing but blanks is before POS.
      ;;--------------------------------------------------------------
      (save-excursion
        (let walk ((p pos))
          (if (<= p (buffer-beg ed))
              #f
              (begin
                ;; the newline that ends the line above POS, which is
                ;; where the previous line starts
                (set-point ed (- p 1))
                (let ((start (text-editor-get-start-of-line ed)))
                  (set-point ed start)
                  (if (%blank-line? ed)
                      (walk start)
                      ;; the first non-blank line: past it, which is
                      ;; `(forward-line 1)'
                      (let ((eol (text-editor-get-end-of-line ed)))
                        (if (< eol (buffer-z ed))
                            (+ eol 1)
                            eol)))))))))

    (define (%blank-line-down ed pos)
      ;; The start of the first non-blank line at or after POS, walking
      ;; down: what `re-search-forward "[^ \t\n]"' finds, and the
      ;; `(beginning-of-line)' after it. #f - which the caller reads as
      ;; `point-max' - when only blanks follow.
      ;;--------------------------------------------------------------
      (save-excursion
        (let walk ((p pos))
          (if (>= p (buffer-z ed))
              #f
              (begin
                (set-point ed p)
                (set-point ed (text-editor-get-start-of-line ed))
                (if (%blank-line? ed)
                    (let ((eol (text-editor-get-end-of-line ed)))
                      (if (< eol (buffer-z ed))
                          (walk (+ eol 1))
                          #f))
                    (buffer-pt ed)))))))

    (define-command (delete-blank-lines)
      ;; GNU Emacs's `delete-blank-lines' (simple.el:818): "On blank
      ;; line, delete all surrounding blank lines, leaving just one. On
      ;; isolated blank line, delete that one. On nonblank line, delete
      ;; any immediately following blank lines."
      "On blank line, delete all surrounding blank lines, leaving just one."
      (interactive)
      (let* ((ed (current-buffer))
             (here (buffer-pt ed))
             (thisblank
              (save-excursion
                (beginning-of-line)
                (%blank-line? ed)))
             ;; Set singleblank if there is just one blank line here.
             (singleblank
              (save-excursion
                (and thisblank
                     ;; there is no second blank line after this one -
                     ;; the not of `looking-at "[ \t]*\n[ \t]*$"'
                     (let ((eol (text-editor-get-end-of-line ed)))
                       (or (>= eol (buffer-z ed))
                           (begin
                             (set-point ed (+ eol 1))
                             (not (%blank-line? ed)))))
                     ;; and the line before it is not blank - or there
                     ;; is none
                     (or (<= (text-editor-get-start-of-line ed)
                             (buffer-beg ed))
                         (begin
                           (set-point
                            ed (- (text-editor-get-start-of-line ed) 1))
                           (set-point
                            ed (text-editor-get-start-of-line ed))
                           (not (%blank-line? ed))))))))
        ;; Delete preceding blank lines, and this one too if it's the
        ;; only one: from past the first non-blank line above, to
        ;; here - or past this line's newline when it is the only one.
        (when thisblank
          (beginning-of-line)
          (delete-region
           (or (%blank-line-up ed (buffer-pt ed))
               (buffer-beg ed))
           (if singleblank
               (let ((eol (text-editor-get-end-of-line ed)))
                 (if (< eol (buffer-z ed))
                     (+ eol 1)
                     eol))
               (buffer-pt ed))))
        ;; Delete following blank lines, unless the current line is
        ;; blank and there are no following blank lines.
        (if (not (and thisblank singleblank))
            (let ((eol (text-editor-get-end-of-line ed)))
              (when (< eol (buffer-z ed))
                ;; forward-line 1, then the walk down
                (delete-region
                 (+ eol 1)
                 (or (%blank-line-down ed (+ eol 1))
                     (buffer-z ed))))))
        ;; Handle the special case where point is followed by newline
        ;; and eob. Delete the line, leaving point at eob - Emacs's
        ;; `(looking-at "^[ \t]*\n\\'")'.
        (when (and thisblank
                   (= (buffer-pt ed)
                      (text-editor-get-start-of-line ed))
                   (= (text-editor-get-end-of-line ed)
                      (- (buffer-z ed) 1)))
          (delete-region (buffer-pt ed)
                         (buffer-z ed)))))
    ;; Transposition - simple.el
    ;;
    ;; `transpose-chars' (C-t) and `transpose-words' (M-t) over
    ;; `transpose-subr', the subroutine both of them and the other
    ;; transposes share. `transpose-subr-1' is its, and does the buffer
    ;; edit: the two objects swap by the three edits the C's
    ;; `atomic-change-group' makes one change of.
    ;;----------------------------------------------------------------

    (define (%transpose-subr-1 pos1 pos2)
      ;; GNU Emacs's `transpose-subr-1' (simple.el:8921): normalize the
      ;; two position pairs, order them, and swap what they hold with
      ;; the three edits that keep the markers between them.
      ;;--------------------------------------------------------------
      (let ((ed (current-buffer)))
        (when (> (car pos1) (cdr pos1))
          (set! pos1 (cons (cdr pos1) (car pos1))))
        (when (> (car pos2) (cdr pos2))
          (set! pos2 (cons (cdr pos2) (car pos2))))
        (when (> (car pos1) (car pos2))
          (let ((swap pos1)) (set! pos1 pos2) (set! pos2 swap)))
        (if (> (cdr pos1) (car pos2))
            (error "Don't have two things to transpose")
            (let* ((word (make-buffer-string ed (car pos2) (cdr pos2)))
                   (len1 (- (cdr pos1) (car pos1)))
                   (len2 (string-length word)))
              (text-editor-undo-boundary! ed)
              ;; Emacs's sequence (`transpose-subr-1', the C's
              ;; `atomic-change-group' body): the second object's text
              ;; goes in at the END of the first (`insert-before-
              ;; markers', which pushes the boundary marker along);
              ;; the first object is extracted and deleted; it goes
              ;; in where the boundary now is; and the second
              ;; object's original copy is deleted from after it.
              ;; Without a marker the boundary is tracked by where
              ;; the edits move it: +LEN2 for the first insert
              ;; (BEG2 is at or after it), -LEN1 for the delete.
              (set-point ed (cdr pos1))
              (insert word)
              ;; `delete-and-extract-region` takes the two ends outright,
              ;; as the C's `del_range_1` does - **the `(+ 1 ...)` that
              ;; stood here was a bug** (found 2026-10-13): it deleted the
              ;; character *after* the first object, so the three edits
              ;; cancelled and `C-t' left the text unchanged. `(car pos1)'
              ;; is where Emacs cuts.
              (let ((first (delete-and-extract-region
                            (car pos1)
                            (+ (car pos1) len1))))
                (set-point
                 ed (+ (car pos2) (- len2 len1)))
                (insert first)
                (set-point
                 ed (+ (car pos2) (- len2 len1) len1))
                (delete-region
                 (+ (car pos2) (- len2 len1) len1)
                 (+ (car pos2) (- len2 len1) len1 len2)))))))

    (define (%transpose-subr mover arg . rest)
      ;; GNU Emacs's `transpose-subr' (simple.el:8885): "Subroutine to
      ;; do the work of transposing objects."
      ;;
      ;; MOVER moves by one unit, and the ordinary (non-SPECIAL) callers
      ;; make of going over and coming back the cons of positions. With
      ;; SPECIAL, "MOVER is ... a function calculating a cons of buffer
      ;; positions" - it answers the cons itself and point is not
      ;; touched.
      ;;--------------------------------------------------------------
      (let* ((special (if (pair? rest) (car rest) #f))
             (plain
              (lambda (x)
                (cons (begin (mover x) (point))
                      (begin (mover (- x)) (point)))))
             (aux (if special mover plain)))
        (cond
         ((= arg 0)
          ;; Emacs's arg-zero case: the transposition inside
          ;; `save-excursion' - point back where it started when it is
          ;; done - and then `exchange-point-and-mark', which puts point
          ;; where the mark was.
          (save-excursion
            (let ((pos1 (aux 1)))
              (goto-char (or (mark #t) (error "No mark set in this buffer")))
              (let ((pos2 (aux 1)))
                (%transpose-subr-1 pos1 pos2))))
          (exchange-point-and-mark #f))
         ((> arg 0)
          (let* ((pos1 (aux -1))
                 (pos2 (aux arg)))
            (%transpose-subr-1 pos1 pos2)
            (goto-char (car pos2))))
         (else
          (let* ((pos1 (aux -1))
                 (pos2 #f))
            (goto-char (car pos1))
            (set! pos2 (aux arg))
            (%transpose-subr-1 pos1 pos2)
            (goto-char (+ (car pos2) (- (cdr pos1) (car pos1)))))))))

    (define-command (transpose-chars arg)
      ;; GNU Emacs's `transpose-chars' (simple.el:8787): "Interchange
      ;; characters around point, moving forward one character." At end
      ;; of line the previous two characters are exchanged, which is
      ;; the backward step the eolp case makes first.
      "Interchange characters around point, moving forward one character."
      (interactive (list (uarg->integer 1 (current-prefix-arg))))
      ;; Emacs's own three tests before the backward step - eolp, not
      ;; bobp, and the character before point is not `read-only'.
      (when (and (eolp) (not (bobp))
                 (not (get-text-property (- (point) 1) 'read-only)))
        (forward-char -1))
      ;; MOVER is `#'forward-char' in Emacs, and it is the function
      ;; rather than a wrapper here too: `transpose-subr' calls it with
      ;; a signed count, and `forward-char' is what moves point that
      ;; way - the tree's `text-editor-move-cursor', which this used to
      ;; call, clamped where `forward-char' signals, and the endgame
      ;; removed it.
      (%transpose-subr forward-char arg))

    (define-command (transpose-words arg)
      ;; GNU Emacs's `transpose-words' (`simple.el:8798'), over
      ;; `transpose-subr' with `forward-word' as its mover - `syntax.c''s
      ;; DEFUN takes a signed count, so the one function is the mover in
      ;; both directions.
      "Interchange words around point, leaving point at end of them."
      (interactive (list (uarg->integer 1 (current-prefix-arg))))
      (%transpose-subr forward-word arg))

    (define-key *default-keymap* (kbd "C-o") open-line-command)
    (define-key *default-keymap*
      (kbd "M-C-^") delete-indentation-command)
    (define-key *default-keymap*
      (kbd "M-C-^") delete-indentation-command)
    (define-key *default-keymap* (kbd "M-SPC") just-one-space)
    (define-key *default-keymap*
      (kbd "C-x C-o") delete-blank-lines)
    (define-key *default-keymap* (kbd "M-\\") delete-horizontal-space)
    (define-key *default-keymap* (kbd "C-t") transpose-chars)
    (define-key *default-keymap* (kbd "M-t") transpose-words)

    (define-command (what-line)
      "Print the current buffer line number and narrowed line number of point."
      (interactive '())
      ;; GNU Emacs's `what-line` (`simple.el:1787`).
      ;;--------------------------------------------------------------
      (let ((start (point-min))
            (n (line-number-at-pos)))
        (if (= start 1)
            (message "Line %d" n)
            (save-excursion
              (save-restriction
                (widen)
                (message "line %d (narrowed line %d)"
                         (+ n (line-number-at-pos start) -1) n))))))

    (define (count-lines start end . rest)
      ;; GNU Emacs's `count-lines' (`simple.el:1800'): "Return number of
      ;; lines between START and END. This is usually the number of
      ;; newlines between them, but can be one more if START is not equal
      ;; to END and the greater of them is not at the start of a line."
      ;;
      ;; The body is Emacs's, in its order: narrow to the range, then the
      ;; two branches this tree can be in - `ignore-invisible-lines`, and
      ;; the default, which asks `line-number-at-pos' at `point-max' and
      ;; takes one off when that position is at the start of a line.
      ;; `narrow-to-region` sorts its arguments itself, which is how the
      ;; "greater of them" comes out right for a reversed range.
      ;;
      ;; **Emacs's first branch, `(eq selective-display t)`, is not
      ;; carried.** It counts with a `\r' ending a line as well as a
      ;; newline, which is the redisplay's selective-display rule - and
      ;; this tree's redisplay has none. The variable's default is nil,
      ;; so Emacs takes the third branch too unless a user sets it, and
      ;; the answers here are Emacs's for every state the tree can be in.
      ;; `%count-lines` (`fns.scm`) carries the same omission for its own
      ;; C walk, with the same reason.
      ;;
      ;; **The invisible-lines branch is carried whole.** The property
      ;; dired writes is real here and the renderer hides it
      ;; (`line-display-texts`), so the count and the screen agree.
      ;; `buffer-invisibility-spec` is read from the buffer table with
      ;; Emacs's default, `t' - "any non-nil `invisible' property hides
      ;; the text".
      ;;--------------------------------------------------------------
      (let ((ignore-invisible-lines (and (pair? rest) (car rest))))
        (save-excursion
          (save-restriction
            (narrow-to-region start end)
            (cond
             (ignore-invisible-lines
              (goto-char (point-min))
              (save-match-data
                (- (buffer-size)
                   (forward-line (buffer-size))
                   (let ((invisible-count 0))
                     (goto-char (point-min))
                     ;; "(while (re-search-forward ... nil t) (setq prop
                     ;; (get-char-property (1- (point)) 'invisible)) ...)"
                     ;; - the property is the one on the matched newline,
                     ;; which is why the position is `point - 1`.
                     (let loop ()
                       (when (re-search-forward "\n\\|\r[^\n]" #f #t)
                         (let* ((prop (get-char-property (- (point) 1)
                                                         'invisible))
                                ;; The C's `TEXT_PROP_MEANS_INVISIBLE`: t
                                ;; when the spec is t, else the element
                                ;; and cons rules. The renderer now hides
                                ;; these runs too (`line-display-texts`),
                                ;; so this counts what the screen shows.
                                (hidden (text-prop-means-invisible
                                         prop (current-buffer))))
                           (when (not (= hidden 0))
                             (set! invisible-count
                                   (+ invisible-count 1))))
                         (loop)))
                     invisible-count))))
             (else
              (goto-char (point-max))
              (if (bolp)
                  (- (line-number-at-pos) 1)
                  (line-number-at-pos))))))))

    ;;----------------------------------------------------------------
    ;; `what-cursor-position' - simple.el:1856, C-x =
    ;;----------------------------------------------------------------

    (define-command (what-cursor-position detail)
      ;; GNU Emacs's `what-cursor-position' (simple.el:1856): "Print
      ;; info on cursor position (on screen and within buffer). Also
      ;; describe the character after point, and give its character
      ;; code in octal, decimal and hex." With a prefix argument it
      ;; would go on to `describe-char' in a `*Help*' buffer - which is
      ;; not here, so the argument is taken and does nothing.
      ;;
      ;; Not ported: `what-cursor-show-names' (the character's name),
      ;; the bidi fixers for embedding-starting characters (there is no
      ;; bidi here, and the fixer Emacs's condition answers for every
      ;; other character is the empty string anyway), the `display'
      ;; text-property and coding-system branches of the encoding
      ;; message - every character here is what the buffer holds - and
      ;; the `<BEG-END>' narrowed part of the message, nothing being
      ;; narrowed. The bidi fixer being the empty string is why it
      ;; drops out of the format below.
      ;;--------------------------------------------------------------
      "Print info on cursor position (on screen and within buffer)."
      (interactive (list (current-prefix-arg)))
      (let* ((frame (*current-frame*))
             ;; Emacs's own let*: the one-based point, the buffer's
             ;; size, and the percent of the characters BEFORE point
             (pos (point))
             (total (buffer-size))
             (percent (round (/ (* 100 (- pos 1)) (max 1 total))))
             (hscroll (if (= (%window-hscroll (selected-window)) 0)
                          ""
                          (format #f " Hscroll=~a"
                                  (%window-hscroll (selected-window)))))
             (col (text-editor-cursor-column (current-buffer)))
             (char (following-char))
             (shown (and char
                         (if (< (char->integer char) 128)
                             (single-key-description char)
                             (string char))))
             (code (and char (char->integer char))))
        ;; **`message', not `set-message!'**: the C's both arms are
        ;; `(message "point=%d of %d ...")` (`simple.el:2757`), which logs
        ;; to `*Messages*' - `set-message!' is `message1`'s display half
        ;; and does not.
        (if (= pos (point-max))
            ;; Emacs's `(= pos end)' - the end being `point-max'
            (message "%s"
                     (format #f "point=~a of ~a (EOB) column=~a~a"
                             pos total col hscroll))
            (message "%s"
                     ;; **`~o' and `~x' are not Guile's**, which is
                     ;; why the two numbers are rendered before the
                     ;; format call: the message Emacs builds with
                     ;; `#o%o' and `#x%x' (`simple.el') is the same
                     ;; text, and Guile's own `format' - which the
                     ;; whole tree uses - has no directive for
                     ;; either. (The compiler said so: "unsupported
                     ;; format option ~o, use (ice-9 format)
                     ;; instead" - and `(ice-9 format)' is not this
                     ;; tree's format.)
                     (format #f
                             "Char: ~a (~a, #o~a, #x~a) point=~a of ~a (~a%) column=~a~a"
                             shown code
                             (number->string code 8)
                             (number->string code 16)
                             pos total percent col hscroll)))))

    (define-key *default-keymap* (kbd "C-x =")
      what-cursor-position)

    (define self-insert-layer
      ;; Make every printing character self-insert: the global map's
      ;; fallback, reached when nothing else in the map matched. It is here
      ;; because the command it names is here - which is the reason the
      ;; bindings live with their commands at all.
      ;;
      ;; **Emacs says this in two places, and both are *data in the map***: the
      ;; loop over 32..126 in `subr.el:1763' (which also binds it to C-i,
      ;; shadowed later by `indent-for-tab-command'), and
      ;; `international/mule-conf.el:1671''s
      ;;
      ;;   (set-char-table-range (nth 1 global-map)
      ;;                         (cons 128 (max-char))
      ;;                         'self-insert-command)
      ;;
      ;; - every character from 128 up. Measured in Emacs 31.1: 32..126
      ;; and everything from 128 are `self-insert-command', 127 is
      ;; `delete-backward-char', 9 is `indent-for-tab-command', and a
      ;; *modified* event like `M-x' is unbound, because a char-table
      ;; cannot even be indexed by one. A range entry is the one thing this
      ;; tree's keymap cannot hold: there are no char tables here, so the
      ;; slot Emacs keeps one in holds a *procedure* whose answer is the
      ;; binding and whose test is the range.
      ;; `(schemacs keymap)''s `self-insert-char-table' is that
      ;; procedure, and it goes in the global map's char-table slot - which
      ;; is `(nth 1 global-map)', the same slot the elisp above writes.
      ;;--------------------------------------------------------------
      (km:self-insert-char-table self-insert-command))

    (km:set-keymap-char-table! *default-keymap* self-insert-layer)

    ;;----------------------------------------------------------------
    ;; eval-region - `lread.c:2420'
    ;;------------------------------------------------------------------
    ;;
    ;; **Its Emacs home is `lread.c', and this is `simple.sld'.** There is
    ;; no `lread.sld' here, and the command needs nothing the minibuffer
    ;; has - it reads the *region*, not a prompt - so it sits beside the
    ;; other commands that work on one (`kill-region' above). The reader
    ;; and the evaluator are the runtime's, which is the same departure
    ;; `eval-expression' carries.

    (define (%eval-region-value->string value)
      ;; Emacs data, not a Scheme datum - see `print.scm`'s
      ;; `print-object-to-string`.
      (print-object-to-string value))

    (define-command (eval-region start end . rest)
      "Execute the region as Scheme code.
When called from programs, expects two arguments,
giving starting and ending indices in the current buffer
of the text to be executed.
Programs can pass third argument PRINTFLAG which controls output:
 a value of nil means discard it; anything else is stream for printing it.

This function does not move point."
      ;; `(interactive "r")' in Emacs - two arguments where the function
      ;; takes four, so every interactive call passes a nil PRINTFLAG.
      ;; Here that is a rest parameter whose absence is nil.
      (interactive "r")
      (let ((printflag (if (pair? rest) (car rest) #f)))
      ;; "This function does not move point" - and none is moved here,
      ;; because the region's text is read from a *string*; Emacs narrows
      ;; the buffer and reads from point, which is why it has to say so.
      ;;
      ;; **An error does not put up a backtrace, and that is Emacs's own
      ;; division rather than an omission.** `eval-expression-debug-on-error'
      ;; says "If non-nil set `debug-on-error' to t in `eval-expression'"
      ;; - `eval-expression' and nothing else - and `Feval_region' has no
      ;; handler at all, so an error is the command loop's and comes out
      ;; as the echo-area message the command loop makes of any error.
      (let ((text (buffer-substring start end)))
        ;; `Feval_region' binds `standard-output' to a stream that
        ;; discards - Emacs's is the symbol `symbolp', which is called
        ;; with each character and throws it away - so anything the code
        ;; prints goes nowhere. A string port is the sink here, Guile
        ;; having no void port; what accumulates in it is dropped.
        (parameterize ((current-output-port (open-output-string)))
          (let ((port (open-input-string text)))
            (let loop ()
              (let ((form (read port)))
                (unless (eof-object? form)
                  (let ((value (eval form (current-module))))
                    ;; "if (printflag) { Vvalues = Fcons (val, Vvalues);
                    ;; ... }" - with PRINTFLAG nil, which is every
                    ;; interactive call, nothing is printed at all.
                    (when printflag
                      (if (eq? printflag #t)
                          (message "%s" (%eval-region-value->string value))
                          (write value printflag))))
                  (loop)))))))))


    (define-command (eval-buffer . args)
      "Execute the accessible portion of current buffer as Scheme code.
You can use \\[narrow-to-region] to limit the part of buffer to evaluate.
This function preserves the position of point."
      (interactive '())
      (let* ((buffer (and (pair? args) (car args)))
             (printflag (and (pair? args) (pair? (cdr args)) (cadr args)))
             (do-allow-print
              (and (pair? args) (pair? (cdr args))
                   (pair? (cddr args)) (pair? (cdddr args))
                   (pair? (cddddr args))
                   (cadr (cddddr args))))
             (buf (if buffer (get-buffer buffer) (current-buffer))))
        (unless buf (error "No such buffer"))
        (with-current-buffer buf
          (save-excursion
            (let ((text (buffer-substring (point-min) (point-max)))
                  (print? (or printflag do-allow-print)))
              (if print?
                  (parameterize ((*standard-output* (or printflag #t)))
                    (let ((port (open-input-string text)))
                      (let loop ()
                        (let ((form (read port)))
                          (unless (eof-object? form)
                            (let ((value (eval form (current-module))))
                              (if (eq? (*standard-output*) #t)
                                  (prin1 value)
                                  (print value)))
                            (loop))))))
                  (parameterize ((current-output-port (open-output-string)))
                    (let ((port (open-input-string text)))
                      (let loop ()
                        (let ((form (read port)))
                          (unless (eof-object? form)
                            (eval form (current-module))
                            (loop))))))))))
        #f))


    ;;------------------------------------------------------------------
    ;; The two region-casing commands
    ;;------------------------------------------------------------------
    ;; **A named placement departure.** `upcase-region` and
    ;; `downcase-region` are `casefiddle.c`'s DEFUNs (`:603`, `:621`) and
    ;; live in `casefiddle.scm` in Emacs - but their interactive specs
    ;; read the region, which is `editfns.c`'s, and `casefiddle.scm` had
    ;; to give up its `editfns` import for `search.scm` to sit below
    ;; `editfns.scm` (see the note at `casefiddle.scm`'s imports).
    ;; `simple.el` is where Emacs binds both keys, so the *bindings*
    ;; below are more faithful here than they were there.
    ;;
    ;; Their bodies are unchanged from `casefiddle.c`: `casify_region`
    ;; and then nil.

    (define-command (upcase-region beg end)
      ;; GNU Emacs's `upcase-region' (`casefiddle.c:603'): "Convert the
      ;; region to upper case. In programs, wants two arguments..."
      ;;
      ;; **It answers nil, not the region's end.** `casify_region` answers
      ;; where the change ended, and that is what `casify_word` sets point
      ;; from - but the DEFUN goes through `casify_pnc_region`, which
      ;; throws that answer away and returns `Qnil`. Measured:
      ;; `(upcase-region 1 4)` answers nil in Emacs 31.1.
      ;;--------------------------------------------------------------
      "Convert the region to upper case.
In programs, wants two arguments.  These arguments
specify the starting and ending character numbers of the region to
operate on.  When used as a command, the text between point and the
mark is operated on.
See also `capitalize-region'."
      (interactive "r")
      (casify-region 'upcase beg end)
      #f)

    (define-command (downcase-region beg end)
      ;; GNU Emacs's `downcase-region' (`casefiddle.c:621'): the same,
      ;; downcasing, and nil the same way.
      "Convert the region to lower case.
In programs, wants two arguments.  These arguments
specify the starting and ending character numbers of the region to
operate on.  When used as a command, the text between point and the
mark is operated on."
      (interactive "r")
      (casify-region 'downcase beg end)
      #f)

    (define-command (capitalize-region beg end)
      ;; GNU Emacs's `capitalize-region' (`casefiddle.c:632'): "Convert
      ;; the region to capitalized form. This means that each word's
      ;; first character is converted to either title case or upper
      ;; case, and the rest to lower case. ..." Like its two siblings
      ;; above it answers nil, not `casify_region`'s end.
      "Convert the region to capitalized form.
This means that each word's first character is converted to either
title case or upper case, and the rest to lower case.
In programs, give two arguments, the starting and ending
character positions to operate on."
      (interactive "r")
      (casify-region 'capitalize beg end)
      #f)

    (define-command (upcase-initials-region beg end)
      ;; GNU Emacs's `upcase-initials-region' (`casefiddle.c:646'):
      ;; "Upcase the initial of each word in the region. This means that
      ;; each word's first character is converted to either title case
      ;; or upper case, and the rest are left unchanged. ..."
      "Upcase the initial of each word in the region.
This means that each word's first character is converted to either
title case or upper case, and the rest are left unchanged.
In programs, give two arguments, the starting and ending
character positions to operate on."
      (interactive "r")
      (casify-region 'capitalize-up beg end)
      #f)

    ;; The keys, which `simple.el` binds to these two.
    (define-key *default-keymap* (kbd "C-x C-u") upcase-region)
    (define-key *default-keymap* (kbd "C-x C-l") downcase-region)

    ;;------------------------------------------------------------------
    ;; special-mode-map
    ;;------------------------------------------------------------------
    ;;
    ;; GNU Emacs's `special-mode-map' (`simple.el:580'):
    ;;
    ;;     (defvar-keymap special-mode-map
    ;;       :suppress t
    ;;       "q" #'quit-window  "SPC" #'scroll-up-command
    ;;       "S-SPC" #'scroll-down-command  "DEL" #'scroll-down-command
    ;;       "?" #'describe-mode  "h" #'describe-mode
    ;;       ">" #'end-of-buffer  "<" #'beginning-of-buffer
    ;;       "g" #'revert-buffer)
    ;;
    ;; The map was empty here - "Emacs's carries the `special-mode'
    ;; bindings" - so `q', SPC, DEL, `<', `>' and `g' were missing from
    ;; every special mode: dired, the Buffer Menu, and the backtrace
    ;; buffer the eval work added. They reach it through the parent chain
    ;; now that the lookup follows it; before that, filling this map
    ;; would have helped only a mode that *is* `special-mode' and not the
    ;; modes that derive from it - see the note on
    ;; `%keymap-and-parents' in `(schemacs keyboard)'.
    ;;
    ;; **Not carried**, each needing something this library cannot
    ;; reach: `?' and `h' are `describe-mode', which does not exist here;
    ;; `g' is `revert-buffer', which is `files.sld''s and that library is
    ;; above this one. And `:suppress t' - `(suppress-keymap map)' -
    ;; which makes a special buffer's printing characters *undefined*:
    ;; that needs a layer a buffer's own map can put over the
    ;; self-insert fallback, which is a layer of the global map.
    (define-key special-mode-map (kbd "q") quit-window)
    (define-key special-mode-map (kbd "SPC") scroll-up-command)
    (define-key special-mode-map (kbd "S-SPC") scroll-down-command)
    (define-key special-mode-map (kbd "DEL") scroll-down-command)
    (define-key special-mode-map (kbd ">") end-of-buffer)
    (define-key special-mode-map (kbd "<") beginning-of-buffer)

    ;;----------------------------------------------------------------
    ;; Visual Line mode - `simple.el:8580-8785'
    ;;------------------------------------------------------------------

    (define (line-move-with-visual arg noerror visual)
      ;; `line-move' with the visual decision *given* rather than read,
      ;; for the visual commands. Emacs binds `line-move-visual' to t
      ;; around its own call (`simple.el:8602`); a parameter binding here
      ;; would not override a buffer-local value - which the mode sets -
      ;; so the answer is passed instead.
      ;;--------------------------------------------------------------
      (let ((window (selected-window)))
        (if (and visual
                 (not (buffer-local-value (current-buffer) 'goal-column
                                          (*goal-column*)))
                 (= 0 (%window-hscroll window)))
            (line-move-visual arg noerror)
            (line-move-1 arg noerror))))

    (define-command (end-of-visual-line n)
      "Move point to end of current visual line.
With argument N not nil or 1, move forward N - 1 visual lines first.
If point reaches the beginning or end of buffer, it stops there."
      (interactive "^p")
      (or n (set! n 1))
      (unless (= n 1)
        (line-move-with-visual (- n 1) #t #t))
      ;; "Unlike `move-beginning-of-line', `move-end-of-line' doesn't
      ;; constrain to field boundaries, so we don't either" - and this is
      ;; the whole of it: to the window's width on the row reached.
      (vertical-motion (cons (window-width (selected-window)) 0)))

    (define-command (beginning-of-visual-line n)
      "Move point to beginning of current visual line.
With argument N not nil or 1, move forward N - 1 visual lines first.
If point reaches the beginning or end of buffer, it stops there."
      (interactive "^p")
      (or n (set! n 1))
      (unless (= n 1)
        (line-move-with-visual (- n 1) #t #t))
      (vertical-motion 0))

    (define-command (kill-visual-line arg)
      "Kill the rest of the visual line.
With prefix argument ARG, kill that many visual lines from point."
      (interactive "P")
      (let ((opoint (point))
            (kill-whole (and (*kill-whole-line*) (bolp))))
        (if arg
            (vertical-motion (uarg->integer 1 arg))
            (begin
              (end-of-visual-line 1)
              (if (= (point) opoint)
                  ;; no text left on this row: the row break goes too
                  (vertical-motion 1)
                  ;; "Make sure we delete the character where the line
                  ;; wraps ... be it whitespace or a character whose
                  ;; category set permits wrapping at it" - Emacs's
                  ;; `(looking-at-p "[ \t]")'. The `word-wrap-by-category'
                  ;; half of that test is not carried: this tree wraps at
                  ;; spaces and tabs only.
                  (when (memv (following-char) '(#\space #\tab))
                    (forward-char 1)))))
        (kill-region opoint
                     (if (and kill-whole
                              (eqv? (following-char) #\newline))
                         (+ 1 (point))
                         (point)))))

    (define-command (next-logical-line arg)
      "Move cursor vertically down ARG lines, by logical lines."
      (interactive "^p")
      (line-move-with-visual (or arg 1) #t #f))

    (define-command (previous-logical-line arg)
      "Move cursor vertically up ARG lines, by logical lines."
      (interactive "^p")
      (line-move-with-visual (- (or arg 1)) #t #f))

    ;; `simple.el:9520''s `blink-matching-paren' - the option
    ;; `electric-pair--insert' binds to nil while it inserts a pair's
    ;; closer. It stays here because `simple.el' declares it and because
    ;; elec-pair sits below `paren.scm'; **the block that reads it is
    ;; `paren.scm'** (`blink-matching-open' and its
    ;; `post-self-insert-hook' entry), where the Show Paren section of
    ;; that library's header says why it is not beside this definition.
    (define-custom *blink-matching-paren* #t
      "Non-nil means show matching open-paren when close-paren is inserted.
If this is non-nil, then when you type a closing delimiter, such as a
closing parenthesis or brace, Emacs briefly indicates the location
of the matching opening delimiter.

The valid values are:

  t                 Highlight the matching open-paren if it is visible
                    in the window, otherwise show the text with matching
                    open-paren in the echo area.  This is the default.
  `jump'            If the matching open-paren is visible in the window,
                    briefly move cursor to its position; otherwise show
                    the text with matching open-paren in the echo area.
  `jump-offscreen'  Briefly move cursor to the matching open-paren
                    even if it is not visible in the window.
  nil               Don't show the matching open-paren.

Any other non-nil value is handled the same as t."
      :type '(choice
              (const :tag "Disable" nil)
              (const :tag "Highlight open-paren if visible" t)
              (const :tag "Move cursor to open-paren if visible" jump)
              (const :tag "Move cursor even if it's off screen" jump-offscreen))
      :group 'paren-blinking)

    (defface 'blink-matching-paren-offscreen
          '((#t :inherit show-paren-match))
          "Face for showing in the echo area matched open paren that is off-screen.
This face is used only when `blink-matching-paren-highlight-offscreen'
is non-nil.")

    (define (default-font-height)
      ;; GNU Emacs's `default-font-height' (`simple.el:7871'): "Return
      ;; the height in pixels of the current buffer's default face font."
      ;;
      ;; Emacs asks `font-info` when the frame's font was changed with
      ;; `set-frame-font`; this tree's displays have one font metric,
      ;; `(frame-char-height)` (`frame.c:4345`), and no `face-font`/
      ;; `font-info` pair to ask. The remapped-font branch is named in
      ;; DEPARTURES.md.
      ;;--------------------------------------------------------------
      (frame-char-height))

    (define-custom *visual-line-fringe-indicators* '(nil nil)
      "How fringe indicators are shown for wrapped lines in `visual-line-mode'.
The value should be a list of the form (LEFT RIGHT), where LEFT
and RIGHT are symbols representing the bitmaps to display, to
indicate wrapped lines, in the left and right fringes respectively."
      :type 'list
      :group 'visual-line)
    ;; ^ GNU Emacs's `visual-line-fringe-indicators' (`simple.el:8710'):
    ;; "How fringe indicators are shown for wrapped lines in
    ;; `visual-line-mode'." The renderer draws the standard continuation
    ;; arrows in the gutters (`fringe.scm`, `xdisp.scm`); this variable's
    ;; custom bitmaps are for `update_window_fringes`' boundary pass,
    ;; which is not carried, so the mode sets it and nothing reads it.

    (define visual-line-mode-map (km:keymap 'visual-line-mode-map))
    ;; ^ GNU Emacs's `visual-line-mode-map' (`simple.el:8699'). The three
    ;; bindings are *command remappings*, which `define-key' stores as the
    ;; ordinary vector `[remap COMMAND]'; `command-remapping' is what
    ;; reads one, and the command loop applies it before running.
    ;; The value is the command's *procedure*, as every other `define-key'
    ;; in this tree writes one: Emacs stores the symbol and resolves it
    ;; through the obarray at call time, and a Scheme binding has no
    ;; obarray to resolve through.
    (define-key visual-line-mode-map (vector 'remap 'kill-line)
                kill-visual-line)
    (define-key visual-line-mode-map (vector 'remap 'beginning-of-line)
                beginning-of-visual-line)
    (define-key visual-line-mode-map (vector 'remap 'end-of-line)
                end-of-visual-line)

    (define-minor-mode visual-line-mode
      "Toggle visual line based editing (Visual Line mode) in the current buffer.

When Visual Line mode is enabled, `word-wrap' is turned on in this
buffer, and simple editing commands are redefined to act on visual
lines, not logical lines.
Turning on this mode disables line truncation set up by variables
`truncate-lines' and `truncate-partial-width-windows'."
      :lighter " Wrap"
      :keymap visual-line-mode-map
      (if (buffer-local-value (current-buffer) 'visual-line-mode #f)
          (let ((buffer (current-buffer)))
            (unless (buffer-local-value buffer 'visual-line--saved-state #f)
              (set-buffer-local-value! buffer 'visual-line--saved-state '(#f))
              ;; "Save the local values of some variables, to be restored
              ;; if visual-line-mode is turned off."
              (for-each
               (lambda (var)
                 (let ((value (buffer-local-value buffer var 'unset)))
                   (unless (eq? value 'unset)
                     (set-buffer-local-value!
                      buffer 'visual-line--saved-state
                      (cons (cons var value)
                            (buffer-local-value buffer 'visual-line--saved-state
                                                '(#f)))))))
               '(line-move-visual truncate-lines
                 truncate-partial-width-windows word-wrap)))
            (set-buffer-local-value! buffer 'line-move-visual #t)
            (set-buffer-local-value! buffer 'truncate-partial-width-windows #f)
            (set-buffer-local-value! buffer 'truncate-lines #f)
            (set-buffer-local-value! buffer 'word-wrap #t))
          (let ((saved (buffer-local-value (current-buffer)
                                           'visual-line--saved-state #f)))
            (kill-local-variable 'line-move-visual)
            (kill-local-variable 'word-wrap)
            (kill-local-variable 'truncate-lines)
            (kill-local-variable 'truncate-partial-width-windows)
            (for-each
             (lambda (entry)
               ;; Emacs's `(when (car saved) ...)' - the list starts with
               ;; nil, and `(car nil)' is nil there where `(car #f)'
               ;; raises here.
               (when (pair? entry)
                 (set-buffer-local-value! (current-buffer)
                                          (car entry) (cdr entry))))
             (or saved '()))
            (kill-local-variable 'visual-line--saved-state))))

    (define (turn-on-visual-line-mode)
      ;; GNU Emacs's `turn-on-visual-line-mode' (`simple.el:8780').
      (visual-line-mode 1))

    (define-command (set-goal-column arg)
      "Set the current horizontal position as a goal column.
This goal column will affect the \\[next-line] and \\[previous-line] commands,
as well as the \\[scroll-up-command] and \\[scroll-down-command] commands.
With a non-nil argument ARG, clears out the goal column so that these
commands resume normal motion.
The goal column is stored in the variable `goal-column'.  This is
a buffer-local setting."
      (interactive "P")
      (if arg
          (begin
            (set-buffer-local-value! (current-buffer) 'goal-column #f)
            (message "No goal column"))
          (let ((column (current-column)))
            (set-buffer-local-value! (current-buffer) 'goal-column column)
            (message "Goal column ~a (use \\[set-goal-column] with an arg to unset it)"
                     column)))
      #f)


    ;;----------------------------------------------------------------
    ;; `next-error' - its variables, its face, and `next-error-found'
    ;;
    ;; `simple.el:96-200' and `:418'. The command `next-error' itself,
    ;; `next-error-internal', `next-error-no-select' and the search for
    ;; a `next-error' capable buffer are NOT ported - that is the
    ;; compilation/grep subsystem. What is here is what `occur' calls:
    ;; the two highlighting options, the timer and arrow variables,
    ;; `next-error-found', and the face the locus is highlighted with.
    ;; `occur-mode-map`'s `n` and `p`, which are
    ;; `next-error-no-select`/`previous-error-no-select`, wait on the
    ;; rest.
    ;;----------------------------------------------------------------

    (defface 'next-error
      '((t (:inherit region)))
      "Face used to highlight next error locus.")

    (define-custom *next-error-highlight* 0.5
      "Highlighting of locations in the selected buffer.
If a number, highlight the locus in `next-error' face for the given time
in seconds, or until the next command is executed.
If t, highlight the locus until the next command is executed, or until
some other locus replaces it.
If nil, don't highlight the locus in the source buffer.
If `fringe-arrow', indicate the locus by the fringe arrow
indefinitely until some other locus replaces it."
      :type 'number
      :group 'next-error)

    (define-custom *next-error-highlight-no-select* 0.5
      "Highlighting of locations in non-selected source buffers.
Usually non-selected buffers are displayed by `next-error-no-select'.
If number, highlight the locus in `next-error' face for given time in seconds.
If t, highlight the locus indefinitely until some other locus replaces it.
If nil, don't highlight the locus in the source buffer.
If `fringe-arrow', indicate the locus by the fringe arrow
indefinitely until some other locus replaces it."
      :type 'number
      :group 'next-error)

    (define-custom *next-error-recenter* #f
      "Display the line in the visited source file recentered as specified.
If non-nil, the value is passed directly to `recenter'."
      :type 'number
      :group 'next-error)

    (define-custom *next-error-message-highlight* #f
      "If non-nil, highlight the current error message in the `next-error' buffer.
If the value is `keep', highlighting is permanent, so all visited error
messages are highlighted."
      :type 'boolean
      :group 'next-error)

    (defface 'next-error-message
      '((t (:inherit highlight :extend t)))
      "Face used to highlight the current error message in the `next-error' buffer.")

    (define-custom *next-error-hook* '()
      "List of hook functions run by `next-error' after visiting source file."
      :type 'hook
      :group 'next-error)

    (define-custom *next-error-found-function* ignore
      "Function called when a next locus is found and displayed.
Function is called with two arguments: a FROM-BUFFER buffer
from which `next-error' navigated, and a target buffer TO-BUFFER."
      :type 'function
      :group 'next-error)

    (define next-error-highlight-timer #f)
    ;; ^ GNU Emacs's `next-error-highlight-timer' (`simple.el:174').

    (define next-error-overlay-arrow-position #f)
    ;; ^ GNU Emacs's (`simple.el:176'). Its `overlay-arrow-string' is
    ;; "=>" and it is put on `overlay-arrow-variable-list'; the
    ;; renderer here draws no overlay arrows, which is named where the
    ;; variable lives (`xdisp.scm`).

    (define next-error-last-buffer #f)
    ;; ^ GNU Emacs's `next-error-last-buffer' (`simple.el:180'): "The
    ;; most recent `next-error' buffer."

    (define (next-error-message-highlight error-buffer)
      ;; GNU Emacs's `next-error-message-highlight' (`simple.el:535'):
      ;; "Highlight the current error message in the `next-error'
      ;; buffer."
      ;;--------------------------------------------------------------
      (when (*next-error-message-highlight*)
        (with-current-buffer error-buffer
          (let ((old (buffer-local-value
                      (current-buffer)
                      'next-error--message-highlight-overlay #f)))
            (when (and old (not (eq? (*next-error-message-highlight*) 'keep)))
              (delete-overlay old)))
          (let ((ol (make-overlay (line-beginning-position)
                                  (+ 1 (line-end-position)))))
            ;; do not override region highlighting
            (overlay-put ol 'priority -50)
            (overlay-put ol 'face 'next-error-message)
            (overlay-put ol 'window (get-buffer-window (current-buffer)))
            (set-buffer-local-value!
             (current-buffer) 'next-error--message-highlight-overlay ol)))))

    (define (next-error-found . args)
      ;; GNU Emacs's `next-error-found' (`simple.el:418'): "Function to
      ;; call when the next locus is found and displayed. FROM-BUFFER is
      ;; a buffer from which `next-error' navigated, and TO-BUFFER is a
      ;; target buffer."
      ;;
      ;; The local `next-error-buffer` is buffer-local in Emacs; here it
      ;; is the buffer-local slot of that name, set the same way.
      ;;--------------------------------------------------------------
      (let ((from-buffer (and (pair? args) (car args)))
            (to-buffer (and (pair? args) (pair? (cdr args)) (cadr args))))
        (set! next-error-last-buffer (or from-buffer (current-buffer)))
        (when to-buffer
          (with-current-buffer to-buffer
            (set-buffer-local-value! (current-buffer)
                                     'next-error-buffer from-buffer)))
        (when (*next-error-recenter*)
          (recenter (*next-error-recenter*)))
        ((*next-error-found-function*) from-buffer to-buffer)
        (next-error-message-highlight from-buffer)
        (run-hooks (*next-error-hook*))))


    ;;------------------------------------------------------------------
    ;; The `next-error' command cluster (`simple.el:193'-`:508').  The
    ;; variables and `next-error-found' are above; this is the search
    ;; for the error buffer and the commands that use it.
    ;;------------------------------------------------------------------

    ;; `next-error-function' is a `defvar-local' (`simple.el:193'): the
    ;; function a buffer in compilation-like mode offers to `next-error'.
    (define (next-error-function)
      (let ((b (current-buffer)))
        (and b (buffer-local-value b 'next-error-function #f))))
    (define (set!next-error-function v)
      (set-buffer-local-value! (current-buffer) 'next-error-function v))

    ;; `next-error-move-function' is a `defvar-local' (`simple.el:203'):
    ;; "Function to use to move to an error locus."
    (define (next-error-move-function)
      (let ((b (current-buffer)))
        (and b (buffer-local-value b 'next-error-move-function #f))))
    (define (set!next-error-move-function v)
      (set-buffer-local-value! (current-buffer)
                               'next-error-move-function v))

    (define-custom *next-error-verbose* #t
      "When non-nil, `next-error' messages the location it visited."
      :type 'boolean
      :group 'next-error)

    (define-custom *next-error-find-buffer-function* ignore
      "Function called to find a `next-error' capable buffer.
This function takes the same three arguments as the function
`next-error-find-buffer', and should return the buffer to be
used by the subsequent invocation of the command `next-error'
and `previous-error'."
      :type '(choice (const :tag "No default" ignore)
                     (const :tag "Single next-error capable buffer on selected frame"
                            next-error-buffer-on-selected-frame)
                     (const :tag "Current buffer if next-error capable and outside navigation"
                            next-error-buffer-unnavigated-current)
                     (function :tag "Other function"))
      :group 'next-error
      :version "28.1")

    ;; A seam, because `read-buffer' is `minibuf.c`'s and that library is
    ;; above this one: the command's interactive spec needs a reader the
    ;; minibuffer library installs.
    (define *next-error-select-buffer-read-function* (make-parameter #f))

    (define (next-error-buffer-p buffer . rest)
      "Return non-nil if BUFFER is a `next-error' capable buffer."
      ;; `simple.el:210'.
      ;;--------------------------------------------------------------
      (let ((avoid-current (and (pair? rest) (car rest)))
            (extra-test-inclusive (and (pair? rest) (pair? (cdr rest))
                                       (cadr rest)))
            (extra-test-exclusive (and (pair? rest) (pair? (cdr rest))
                                       (pair? (cddr rest)) (caddr rest))))
        (and (buffer-name buffer)
             (not (and avoid-current (eq? buffer (current-buffer))))
             (with-current-buffer buffer
               (if (next-error-function)
                   (if extra-test-exclusive
                       (extra-test-exclusive)
                       #t)
                   (and extra-test-inclusive
                        (extra-test-inclusive)))))))

    (define (next-error-buffer-on-selected-frame . rest)
      "Return a single visible `next-error' buffer on the selected frame."
      ;; `simple.el:256'.
      ;;--------------------------------------------------------------
      (let ((avoid-current (and (pair? rest) (car rest)))
            (extra-test-inclusive (and (pair? rest) (pair? (cdr rest))
                                       (cadr rest)))
            (extra-test-exclusive (and (pair? rest) (pair? (cdr rest))
                                       (pair? (cddr rest)) (caddr rest))))
        (let ((window-buffers
               (delete-dups
                (delq #f (map (lambda (w)
                                (if (next-error-buffer-p
                                     (window-buffer w) #t
                                     extra-test-inclusive extra-test-exclusive)
                                    (window-buffer w)
                                    #f))
                              (window-list))))))
          (if (eq? (length window-buffers) 1)
              (car window-buffers)
              #f))))

    (define (next-error-buffer-unnavigated-current . rest)
      "Try the current buffer when outside navigation."
      ;; `simple.el:272'.
      ;;--------------------------------------------------------------
      (let ((avoid-current (and (pair? rest) (car rest)))
            (extra-test-inclusive (and (pair? rest) (pair? (cdr rest))
                                       (cadr rest)))
            (extra-test-exclusive (and (pair? rest) (pair? (cdr rest))
                                       (pair? (cddr rest)) (caddr rest))))
        (if (and (not (local-variable-p 'next-error-buffer
                                        (current-buffer)))
                 (next-error-buffer-p (current-buffer) avoid-current
                                      extra-test-inclusive
                                      extra-test-exclusive))
            (current-buffer)
            #f)))

    (define (next-error-find-buffer . rest)
      "Return a `next-error' capable buffer."
      ;; `simple.el:287'.
      ;;--------------------------------------------------------------
      (let ((avoid-current (and (pair? rest) (car rest)))
            (extra-test-inclusive (and (pair? rest) (pair? (cdr rest))
                                       (cadr rest)))
            (extra-test-exclusive (and (pair? rest) (pair? (cdr rest))
                                       (pair? (cddr rest)) (caddr rest))))
        (or
         ;; 1. If a customizable function returns a buffer, use it.
         ((*next-error-find-buffer-function*) avoid-current
                                              extra-test-inclusive
                                              extra-test-exclusive)
         ;; 2. If next-error-last-buffer is an acceptable buffer, use it.
         (if (and next-error-last-buffer
                  (next-error-buffer-p next-error-last-buffer avoid-current
                                       extra-test-inclusive
                                       extra-test-exclusive))
             next-error-last-buffer
             #f)
         ;; 3. If the current buffer is acceptable, choose it.
         (if (next-error-buffer-p (current-buffer) avoid-current
                                  extra-test-inclusive extra-test-exclusive)
             (current-buffer)
             #f)
         ;; 4. Look for any acceptable buffer.
         (let loop ((buffers (buffer-list)))
           (cond ((null? buffers) #f)
                 ((next-error-buffer-p (car buffers) avoid-current
                                       extra-test-inclusive
                                       extra-test-exclusive)
                  (car buffers))
                 (else (loop (cdr buffers)))))
         ;; 5. Use the current buffer as a last resort if it qualifies,
         ;; even despite AVOID-CURRENT.
         (and avoid-current
              (next-error-buffer-p (current-buffer) #f
                                   extra-test-inclusive extra-test-exclusive)
              (begin
                (message "This is the only buffer with error message locations")
                (current-buffer)))
         ;; 6. Give up.
         (error "No buffers contain error message locations"))))

    (define-command (next-error . rest)
      "Visit next `next-error' message and corresponding source code."
      (interactive (list (current-prefix-arg)))
      ;; `simple.el:335'.  ARG and RESET are `&optional'; a rest
      ;; parameter is how this tree spells that where callers pass one.
      ;;--------------------------------------------------------------
      (let ((arg (and (pair? rest) (car rest)))
            (reset (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (when (pair? arg) (set! reset #t) (set! arg #f))
        (let ((buffer (next-error-find-buffer)))
        (when buffer
          (with-current-buffer buffer
            ((next-error-function) (prefix-numeric-value arg) reset)
            (let ((prev next-error-last-buffer))
              (next-error-found buffer (current-buffer))
              (when (or (*next-error-verbose*)
                        (not (eq? prev next-error-last-buffer)))
                (message "%s locus from %s"
                         (cond (reset "First")
                               ((eqv? (prefix-numeric-value arg) 0) "Current")
                               ((< (prefix-numeric-value arg) 0) "Previous")
                               (else "Next"))
                         next-error-last-buffer))))))))

    (define (next-error-internal)
      "Visit the source code corresponding to the `next-error' message at point."
      ;; `simple.el:387'.
      ;;--------------------------------------------------------------
      (let ((buffer (current-buffer)))
        ((next-error-function) 0 #f)
        (let ((prev next-error-last-buffer))
          (next-error-found buffer (current-buffer))
          (when (or (*next-error-verbose*)
                    (not (eq? prev next-error-last-buffer)))
            (message "Current locus from %s" next-error-last-buffer)))))

    (define-command (next-error-quit-window from-buffer to-buffer)
      "Quit window of FROM-BUFFER when the prefix arg is 0."
      (interactive (list (current-buffer) (current-buffer)))
      ;; `simple.el:398'.
      ;;--------------------------------------------------------------
      (when (and (eqv? (current-prefix-arg) 0) from-buffer
                 (not (eq? from-buffer to-buffer)))
        (let ((window (get-buffer-window from-buffer)))
          (when (window-live-p window)
            (quit-restore-window window 'kill)))))

    (define-command (previous-error n)
      "Visit previous `next-error' message and corresponding source code."
      (interactive (list (current-prefix-arg)))
      ;; `simple.el:447'.
      ;;--------------------------------------------------------------
      (next-error (- (if n (uarg->integer 1 n) 1))))

    (define-command (first-error n)
      "Restart at the first error.  Visit corresponding source code."
      (interactive (list (current-prefix-arg)))
      ;; `simple.el:459'.
      ;;--------------------------------------------------------------
      (next-error n #t))

    (define-command (next-error-no-select n)
      "Move point to the next error in the `next-error' buffer and highlight match."
      (interactive (list (current-prefix-arg)))
      ;; `simple.el:467'.
      ;;--------------------------------------------------------------
      (save-selected-window
        (parameterize ((*next-error-highlight* (*next-error-highlight-no-select*))
                       (*display-buffer-overriding-action*
                        '(#f (inhibit-same-window . #t))))
          (next-error n))))

    (define-command (next-error-this-buffer-no-select n)
      "Move point to the next error in the current buffer and highlight match."
      (interactive (list (current-prefix-arg)))
      ;; `simple.el:480'.
      ;;--------------------------------------------------------------
      (next-error-select-buffer (current-buffer))
      (next-error-no-select n))

    (define-command (previous-error-no-select n)
      "Move point to the previous error in the `next-error' buffer and highlight match."
      (interactive (list (current-prefix-arg)))
      ;; `simple.el:490'.
      ;;--------------------------------------------------------------
      (next-error-no-select (- (if n (uarg->integer 1 n) 1))))

    (define-command (previous-error-this-buffer-no-select n)
      "Move point to the previous error in the current buffer and highlight match."
      (interactive (list (current-prefix-arg)))
      ;; `simple.el:499'.
      ;;--------------------------------------------------------------
      (next-error-select-buffer (current-buffer))
      (previous-error-no-select n))

    (define-command (next-error-select-buffer buffer)
      "Select a `next-error' capable BUFFER and set it as the last used."
      (interactive
       (list (if (*next-error-select-buffer-read-function*)
                 ((*next-error-select-buffer-read-function*))
                 (error "next-error-select-buffer: no buffer reader installed"))))
      ;; `simple.el:432'.
      ;;--------------------------------------------------------------
      (set! next-error-last-buffer buffer))

    ;; `recenter-top-bottom' is `window.el`'s, and it reads `this-command'
    ;; and `last-command', which live here - a named placement departure.
    (define-custom *recenter-positions* '(middle top bottom)
      "Positions that consecutive `recenter-top-bottom' calls use."
      :type '(repeat (choice (const :tag "middle" middle)
                             (const :tag "top" top)
                             (const :tag "bottom" bottom)
                             integer))
      :group 'windows)

    (define recenter-last-op #f)
    ;; ^ GNU Emacs's `recenter-last-op' (`window.el:10862').

    (define (add-to-invisibility-spec element)
      ;; GNU Emacs's `add-to-invisibility-spec' (`subr.el:6509'): "Add
      ;; ELEMENT to `buffer-invisibility-spec'. ... If
      ;; `buffer-invisibility-spec' isn't a list before calling this
      ;; function, `buffer-invisibility-spec' will afterwards be a list
      ;; with the value `(t ELEMENT)'."
      ;;
      ;; `subr.el`'s, placed here because it writes a buffer-local slot
      ;; and `buffer.scm` is below this library - the same placement
      ;; `buffer-narrowed-p` takes.
      ;;--------------------------------------------------------------
      (let ((spec (buffer-local-value (current-buffer)
                                      'buffer-invisibility-spec #t)))
        (when (eq? spec #t)
          (set! spec (list #t)))
        (set-buffer-local-value! (current-buffer) 'buffer-invisibility-spec
                                 (cons element spec))))

    (define (remove-from-invisibility-spec element)
      ;; GNU Emacs's `remove-from-invisibility-spec' (`subr.el:6524'):
      ;; "Remove ELEMENT from `buffer-invisibility-spec'.  If
      ;; `buffer-invisibility-spec' isn't a list before calling this
      ;; function, it will be made into a list containing just t as the
      ;; only list member."
      ;;--------------------------------------------------------------
      (let ((spec (buffer-local-value (current-buffer)
                                      'buffer-invisibility-spec #t)))
        (set-buffer-local-value!
         (current-buffer) 'buffer-invisibility-spec
         (if (pair? spec)
             (delete element spec)
             (list #t)))))

    (define-command (recenter-top-bottom arg)
      "Scroll the window so that current line is in the middle of the window.
Successive invocations scroll the window in a cyclical order to put
the current line at certain places within the window, as determined by
`recenter-positions'."
      (interactive (list (current-prefix-arg)))
      ;; `window.el:10868'.  Emacs passes REDISPLAY=t to `recenter'; this
      ;; tree's `recenter' takes one argument (it redraws every command
      ;; anyway), so that argument is not passed. `scroll-margin' has no
      ;; counterpart here, so the margin is 0 (as `recenter''s own note
      ;; says).
      ;;--------------------------------------------------------------
      (if arg
          (recenter arg)
          (begin
            (set! recenter-last-op
                  (if (eq? (*this-command*) (*last-command*))
                      (car (or (cdr (member recenter-last-op
                                            (*recenter-positions*)))
                               (*recenter-positions*)))
                      (car (*recenter-positions*))))
            (let ((this-scroll-margin
                   (min (max 0 0)
                        (truncate (/ (window-body-height (selected-window)) 4.0)))))
              (cond ((eq? recenter-last-op 'middle)
                     (recenter #f))
                    ((eq? recenter-last-op 'top)
                     (recenter this-scroll-margin))
                    ((eq? recenter-last-op 'bottom)
                     (recenter (- -1 this-scroll-margin)))
                    ((integer? recenter-last-op)
                     (recenter recenter-last-op)))))))

    (define-command (recenter-current-error arg)
      "Recenter the current displayed error in the `next-error' buffer."
      (interactive (list (current-prefix-arg)))
      ;; `simple.el:549'.
      ;;--------------------------------------------------------------
      (save-selected-window
        (parameterize ((*next-error-highlight* (*next-error-highlight-no-select*))
                       (*display-buffer-overriding-action*
                        '(#f (inhibit-same-window . #t))))
          (next-error 0)
          (set-buffer (window-buffer (selected-window)))
          (recenter-top-bottom arg))))

    ;;------------------------------------------------------------------
    ;; The keys `bindings.el' and `window.el' give these commands.
    ;; They are here, after the definitions, because a binding is a
    ;; value.  `C-l' is window.el:10902's, overriding the `recenter'
    ;; binding `frame.scm' makes for window.c's own command (Emacs
    ;; binds that one to no key); the `next-error' keys are
    ;; bindings.el:1351 and the `goto-map' half of bindings.el:1365
    ;; (`M-g' is flat here - the lookup does not descend into a
    ;; submap).
    ;;------------------------------------------------------------------
    (define-key *default-keymap* (kbd "C-l") recenter-top-bottom)
    (define-key *default-keymap* (kbd "C-x `") next-error)
    (define-key *default-keymap* (kbd "M-g n") next-error)
    (define-key *default-keymap* (kbd "M-g M-n") next-error)
    (define-key *default-keymap* (kbd "M-g p") previous-error)
    (define-key *default-keymap* (kbd "M-g M-p") previous-error)

    ;; The seam `indent.scm` reaches `delete-horizontal-space` through -
    ;; see the note at the top of this file's imports.
    (*delete-horizontal-space-function* delete-horizontal-space)

    ;;------------------------------------------------------------------
    ;; "Executing external commands" (`simple.el`'s shell-command
    ;; section).  **The synchronous output-to-current-buffer path is
    ;; ported whole** - it is what `shell-command-to-string` runs - and
    ;; the two other arms are named gaps with a clear error: the
    ;; separate-buffer path is `shell-command-on-region`, and the
    ;; asynchronous one is built on `start-process` (process.c), which
    ;; this tree does not have yet.
    ;;------------------------------------------------------------------

    (define (rfc822-goto-eoh)
      ;; GNU Emacs's `rfc822-goto-eoh` (`simple.el:9913`): "If the
      ;; buffer starts with a mail header, move point to the header's
      ;; end. Otherwise, moves to `point-min'."
      ;;
      ;; It is `log-edit.el`'s header/body boundary as well - the
      ;; function is simple.el's in Emacs, so it is here.
      ;;--------------------------------------------------------------
      (goto-char (point-min))
      (when (re-search-forward
             "^\\([:\n]\\|[^: \t\n]+[ \t\n]\\)" #f 'move)
        (goto-char (match-beginning 0))))

    (define shell-command-buffer-name "*Shell Command Output*"
      ;; "Name of the output buffer for `shell-command` (`simple.el:4331`)."
      )

    (define shell-command-buffer-name-async "*Async Shell Command*"
      ;; "Name of the output buffer for async shell commands."
      )

    (define async-shell-command-mode 'shell-command-mode)
    (set! async-shell-command-mode async-shell-command-mode)
    ;; ^ GNU Emacs's `async-shell-command-mode` (`simple.el:4624`):
    ;;   "Major mode to use for the output of asynchronous `shell-command'."
    ;;   A plain `defvar` holding the mode symbol; the self-assignment
    ;;   keeps a compiled build from folding the value.

    (define-custom *shell-command-default-error-buffer* #f
      "Buffer name for `shell-command` and `shell-command-on-region` error output."
      :type '(choice (const :tag "Same as stdout" nil) string)
      :group 'shell)

    (define-custom *shell-command-prompt-show-cwd* #f
      "If non-nil, show the current directory in the `shell-command` prompt."
      :type 'boolean
      :group 'shell)

    (define *shell-command-function* (make-parameter #f))
    ;; `shell-command` is simple.el's, but its interactive spec prompts,
    ;; and a command that prompts lives in `minibuffer.sld` here (the
    ;; `goto-line` rule) - which is *above* this library.  The seam is
    ;; how the call gets there, as `*read-buffer-to-switch*` does; the
    ;; minibuffer library installs it as it loads.

    (define (shell-command-to-string command)
      ;; GNU Emacs's `shell-command-to-string` (`simple.el:5214`):
      ;; "Execute shell command COMMAND and return its output as a
      ;; string."
      ;;
      ;; The body is Emacs's exactly: `with-output-to-string` makes the
      ;; hidden buffer, and `shell-command` with OUTPUT-BUFFER `t`
      ;; inserts into the current buffer - which `with-current-buffer`
      ;; has made the hidden one; `call-process` writes there without
      ;; consulting `*standard-output*`.
      ;;--------------------------------------------------------------
      (with-output-to-string
        (with-current-buffer (*standard-output*)
          (if (*shell-command-function*)
              ((*shell-command-function*) command #t)
              (error "shell-command is not available (schemacs minibuffer is not loaded)")))))



    ))
