(define-library (schemacs minibuffer)
  ;; This library mirrors GNU Emacs's `minibuffer.el' and the part of
  ;; `minibuffer.c' behind it: reading a line in the echo area with its
  ;; history, the completion table and the commands over it, and the
  ;; yes/no readers built on top.
  ;;
  ;; GNU Emacs's minibuffer is a real buffer with its own keymap, read by a
  ;; recursive edit - the same command loop, called again. Being a buffer is
  ;; what makes it an editor: C-f, C-a, C-k, M-f, C-y and DEL all work in
  ;; the prompt with no code of their own, because they are the ordinary
  ;; commands operating on the current buffer, and the minibuffer IS the
  ;; current buffer while it is active. That is why this library needs
  ;; `(schemacs keyboard)' - for the recursive edit - and why it can
  ;; be a leaf now that the command loop is a library of its own.
  ;;
  ;; **The prompt is text in the buffer**, which is where `read_minibuf`
  ;; puts it (`minibuf.c:858`) - it carries the `field' property that
  ;; `minibuffer-prompt-end` scans for and the `minibuffer-prompt' face
  ;; that colours it, so the echo area's row is drawn from the buffer like
  ;; any other window's. A message shown while the prompt is up is an
  ;; *overlay* at the end of that buffer (`minibuffer-message`), because
  ;; the row is showing the answer being typed.
  ;;
  ;; Two definitions that sit under the Completion banner above are *not*
  ;; here, because they are files.el's and ask about saving:
  ;; `save-answer-char->decision' and `save-some-buffers'. They go to
  ;; `(schemacs files)' with the file-visiting commands, which are
  ;; still in the frontend.
  ;;
  ;; See LAYOUT-PLAN.txt for the rule this library is a step of.

  (import
 (only (schemacs undo) text-editor-undo-disable!)
    ;; `kbd' - see `character.sld''s export note for why it is there
    (only (schemacs character) kbd characterp)
    (scheme base)
    (scheme char)
    ;; `read-from-minibuffer' takes an optional keymap, history and default,
    ;; which is a `case-lambda'.
    (scheme case-lambda)
    (prefix (schemacs keymap) km:)
    ;; `string-prefix?' is Guile's, not R7RS's: completion is written with
    ;; it, and leaving it out reports as an unbound variable the first time
    ;; a completion is tried.
    (only (guile) string-contains string-index make-hash-table hashq-ref hashq-set!
          catch)
    ;; `format' fills in a message's arguments, as GNU Emacs's
    ;; `format-message' does for `minibuffer-message'.
    (only (guile) format)
    ;; The registry and the predicate `read-variable' completes with -
    ;; `custom.scm' imports nothing that could come back here, so this is
    ;; a safe edge. Emacs needs no import: `read-variable' is
    ;; `minibuf.c'`s and reads `Vobarray' directly.
    (only (schemacs custom) custom-variable-names custom-variable-p
          define-custom)
    (only (schemacs command)
          current-prefix-arg define-command run-command uarg->integer
          call-interactively *last-command-event*
          *command-table* command-value-of command-interactive-spec
          command-record-named command-autoload-names
          *read-string-function* *read-number-function*
          *read-command-function* *read-minibuffer-function*
          *eval-minibuffer-function* *read-variable-function*
          *interactive-read-function-name-function*
          *interactive-read-existing-buffer-function*
          *interactive-read-buffer-function*)
    ;; `make-buffer-string` is `editfns.c:1561`'s and is
    ;; `intervals.scm`'s - it must live below `search.scm`, which
    ;; calls it and cannot import `editfns.scm` (2026-10-13).
    (only (schemacs intervals) make-buffer-string)
    
    ;; `logior' is Guile's: the bitset is three bit flags.
    (only (guile) cdddr logior)
    ;; `format-prompt' applies FORMAT-ARGS with Emacs's `format'
    ;; (`minibuffer.el:5518') - the `%s' directives, not Guile's `~a' -
    ;; so editfns' `format' arrives under another name: `format' itself
    ;; is Guile's here (`minibuffer-default-clause' uses it).
    (only (schemacs print) print-object-to-string *standard-output*)
    (rename (only (schemacs editfns) format) (format %emacs-format))
    ;; The `*Completions*' buffer is filled with the `face' text property
    ;; and shown in a window. (`keymap' above is `(schemacs keymap)''s,
    ;; which the completion map is built with - this library's `km:' names
    ;; are the keymap library's, not this one's.)
    (only (schemacs textprop)
          add-text-properties text-properties-at
          get-text-property put-text-property remove-text-properties
          ;; `completion-list-candidate-at-point` walks the
          ;; `completion--string` run, as `simple.el:10557` does.
          next-single-property-change previous-single-property-change)
    (only (schemacs buffer)
          *case-fold-search*
          *current-buffer* *inhibit-read-only*
          buffer-default-directory bury-buffer current-buffer get-buffer
          get-buffer-create record-buffer!
          buffer-fill-column set!buffer-fill-column
          set!buffer-local-keymap set!buffer-default-directory
          ;; `completion-base-position' is a variable local to `*Completions*'
          buffer-local-value erase-buffer set!mode-name bufferp
          buffer-chars-modified-tick
          set-buffer-local-value! use-local-map with-current-buffer
          ;; `read-minibuffer-1` makes the minibuffer buffer current, which
          ;; is `read_minibuf`'s `Fset_buffer (minibuffer)` (`minibuf.c:794`).
          set-buffer
          ;; `read-buffer''s completion is over the buffer registry, which
          ;; is an alist of `(NAME . BUFFER)' - see `internal-complete-buffer'
          *buffer-list* buffer-name bufferp other-buffer set-point allocate-buffer buffer-beg buffer-z buffer-pt set!buffer-read-only
          ;; `choose-completion-string` refuses to insert into a dead
          ;; destination buffer (`simple.el:10588`).
          buffer-live-p
          ;; `shell-command--async`'s buffer-conflict actions and
          ;; `shell-command--same-buffer-confirm`'s rename
          generate-new-buffer rename-buffer)
    ;; `getcwd' is Guile's, for a buffer that has no `default-directory'.
    (only (guile) getcwd)
    ;; The environment `M-:' evaluates in (`%eval-expression-environment') -
    ;; the same one the back door and the init file get. `loadup' is
    ;; `loadup.el`'s file and holds what the editor is made of.
    (only (schemacs loadup) open-user-environment!)
    ;; `(scheme eval)''s `eval' is the evaluator `eval-expression' runs,
    ;; and Guile's stack is where its `*Backtrace*' frames come from.
    (scheme eval)
    (only (guile) current-module)
    ;; `read' is `(scheme read)''s, not `(scheme base)''s - the trap
    ;; `(scheme write)''s `display' is in, one library over.
    (only (scheme read) read)
    (only (scheme write) write)
    (only (schemacs window)
          ;; how `switch-to-buffer` reads its buffer name - see
          ;; `read-buffer-to-switch` below
          *read-buffer-to-switch*
          count-screen-lines display-buffer get-buffer-window
          get-buffer-window-list save-window-excursion
          delete-window pop-to-buffer
          quit-window
          split-main-window-below switch-to-buffer-other-window
          window-live-p window-min-height with-selected-window
          ;; `minibuffer-completion-help` records the window it showed
          ;; the list in, which is what `quit-window` later uses to put
          ;; the selection back on the prompt.
          display-buffer-record-window
          ;; `minibuffer_unwind` puts the minibuffer window's buffer back
          ;; from `w->prev_buffers`, which `set_window_buffer` filled in.
          window-prev-buffers set-window-prev-buffers)
    ;; `line-number-at-pos' is `fns.c''s (`fns.c:6688'), re-exported by
    ;; `editfns' so that its readers here do not move: the default
    ;; `goto-line' offers is the line point is on. It is read straight
    ;; from `fns' - with the `count_lines' it counts with, which is
    ;; `xdisp.c''s and sits beside it there - because `editfns' only
    ;; re-exports the one name. The search primitives are `search.c''s,
    ;; which have their own library now (`zap-to-char' walks with them).
    (only (schemacs core cl-macs) cl-assert)
    (only (schemacs editfns)
          bolp buffer-size buffer-substring buffer-substring-no-properties
          propertize
          char-after char-before delete-region eobp eolp forward-line goto-char
          insert mark-marker
          ;; `choose-completion-string` reads the text from
          ;; `field-beginning` to point, as `simple.el:10708` does.
          field-beginning
          line-end-position
          line-number-at-pos message point point-max point-min
          save-excursion
          ;; `dired-query`'s prompt is `format-message`'d with the
          ;; arguments its caller passes (`dired-aux.el:1920`).
          format-message
          ;; `goto-line`'s restriction handling (`simple.el:1690`)
          save-restriction widen buffer-narrowed-p
          ;; `goto-line-relative` is `narrow-map`'s `g`
          ;; (`bindings.el:1214`).
          narrow-map
          text-editor-cursor-column text-editor-cursor-line)
    (only (schemacs fns) %count-lines concat string-search compare-strings
          delete nth nthcdr plist-get hash-table-p nconc)
    ;; `forward-char' is `cmds.c''s and lives in `(schemacs cmds)'.
    (only (schemacs cmds) backward-char forward-char self-insert-command)
    (only (schemacs search) match-beginning match-end regexp-quote
          search-backward search-forward string-match string-match-p)
    ;; `current-column' is indent.c's, which this library is the first
    ;; user of - `set-fill-column''s bare-C-u case reads it.
    ;; `line-next-start' and `window-line-rows-at' are what
    ;; `completion-fitted-height' measures the buffer's display rows
    ;; with - `window-text-pixel-size''s answer, in rows.
    (only (schemacs indent) *completion-at-point-function*)
    (only (schemacs indentc)
          current-column current-line-display-column
          line-next-start move-to-column window-line-rows-at
          ;; the completions window's start, which the repeated-TAB
          ;; scroll reads and `scroll-to-cursor!` moves
          window-start)
    ;; `self-insert-command' is what SPC does in a file-name minibuffer
    ;; (`minibuffer-local-filename-completion-map' below), and
    ;; `with-current-buffer' and the line motion are the ordinary
    ;; commands the minibuffer's own keys fall back on.
    ;; `special-mode' is the backtrace buffer's mode - see the note on
    ;; `%eval-expression-backtrace'.
    (only (schemacs simple) special-mode special-mode-map
       self-insert-command
       ;; the two the minibuffer's arrow keys run, and the goal column
       ;; they reset - see `next-line-or-history-element`
       next-line previous-line *temporary-goal-column*
       kill-region push-mark region-active-p exchange-point-and-mark
       shell-command-buffer-name shell-command-buffer-name-async
       *this-command* *last-command*
       ;; the two scroll commands the repeated TAB runs, through
       ;; `with-selected-window` as Emacs runs them
       scroll-up-command scroll-down-command
       ;; `M-<down>` past the last candidate wraps to the first unless
       ;; this is nil (`next-column-completion`, simple.el:10169).
       *completion-auto-wrap*
       ;; `goto-line`'s: whether it may widen for good when the line it
       ;; is asked for is outside the visible portion (`simple.el:7691`).
       widen-automatically
       ;; the region-overlay updater's minibuffer arm asks
       ;; `minibuffer-selected-window`, which is this library's; the seam
       ;; is installed at the end of the file.
       *minibuffer-selected-window-function*
       ;; the shell-command section at the end of this file: the
       ;; collector it calls through `*shell-command-function*`, and
       ;; the mark dance its synchronous arm ends with.
       shell-command-to-string *shell-command-function*
       *shell-command-default-error-buffer* *shell-command-prompt-show-cwd*
       mark)
    ;; `call-process-shell-command` (`subr.el`, placed in callproc.scm
    ;; where `call-process` lives); `shell-command`'s synchronous arm
    ;; runs it.
    (only (schemacs callproc) call-process-region call-process-shell-command
          call-shell-region shell-command-switch shell-file-name)
    ;; `shell-command-sentinel` names the process's command, status and
    ;; buffer; the async arm starts one.
    (only (schemacs process)
          get-buffer-process kill-process process-buffer process-command
          process-status set-process-filter set-process-sentinel
          start-process-shell-command *process-environment*)
    ;; `shell-command`'s remote-file check: `fileio.c`'s two name
    ;; helpers.  **`files.el` is not importable here** (it is above this
    ;; library), so its `make-temp-file`, `abbreviate-file-name` and
    ;; `file-relative-name` cannot be reached - the two uses are named
    ;; gaps in the command below. The completion predicates and name
    ;; splitters are the same C file's, and are what
    ;; `completion-file-name-table` below is written with (it needs
    ;; nothing from files.el - Emacs's table does not either).
    (only (schemacs fileio)
          directory-file-name find-file-name-handler
          file-exists-p file-directory-p expand-file-name
          file-name-directory-part file-name-nondirectory-part)
    ;; `file-name-completion` and `file-name-all-completions` are
    ;; `dired.c`'s, and `system-users` is what the `~USER` arm completes
    ;; against. `(schemacs diredc)` imports `(schemacs minibuf)`, not
    ;; this library, so the edge has no cycle.
    (only (schemacs diredc)
          file-name-completion file-name-all-completions system-users)
    ;; `minibuffer-message` is an *overlay* with an `after-string`
    ;; (`minibuffer.el:836`), which is what draws it after the input
    ;; instead of over it - and the two message hooks in
    ;; `(schemacs frame)` are this library's, installed below.
    (only (schemacs buffer)
          make-overlay overlay-put delete-overlay overlays-at
          barf-if-buffer-read-only default-directory call-with-buffer-local)
    (only (schemacs core timer) cancel-timer run-at-time)
    ;; `cursor-in-echo-area` is `dispnew.c`'s; `read-key`'s prompt puts the
    ;; cursor in the echo area, which is what `read-char-from-minibuffer`
    ;; reproduces.
    (only (schemacs dispnew) *cursor-in-echo-area* ding)
    ;; `minibuffer_unwind` reads the start and point `set_window_buffer`
    ;; recorded as markers.
    (only (schemacs marker) marker-position set-marker copy-marker markerp
          marker-buffer)
    (only (schemacs frame)
          *current-frame* *echo-area-buffer* *minibuffer*
          *max-mini-window-height* *resize-mini-windows*
          *set-message-function* *clear-message-function* *minibuf-0*
          echo-area-message-buffer
          frame-height select-window selected-window set!frame-message
          frame-minibuffer-window set-window-buffer! window-type?
          set-message! set-window-point! window-buffer window-height
          window-list window-width
          ;; the completions window's display, as
          ;; `completion--in-region-1` reads and moves it
          frame-visible-p set-window-start! %window-start-set!
          *post-command-hook*
          window-frame window-point
          ;; `completion-setup-function` offers the mouse only where
          ;; there is one (`display-mouse-p`, `simple.el:10789`); this
          ;; tree's terminal has no mouse reporting, so the graphic
          ;; display's answer is the same one.
          display-graphic-p)
    ;; `try-completion' and `all-completions' are `minibuf.c''s and live in
    ;; `(schemacs minibuf)'; this library is `minibuffer.el' and uses
    ;; them rather than defining them.
    (only (schemacs minibuf)
          *history-add-new-input*
          *read-buffer-function*
          *read-buffer-completion-ignore-case* *completion-ignore-case*
          all-completions test-completion try-completion
          ;; `get_minibuffer` (`minibuf.c:1044`): the " *Minibuf-N*"
          ;; buffer a prompt at a given depth is read in.
          get-minibuffer)
    ;; `apply-partially' is `subr.el''s, and `internal-complete-buffer-except'
    ;; is written with it, as Emacs writes it.
    ;; `completion-list-candidate-at-point` tests `(/= pt (point-max))`
    ;; as Emacs's does; `/=` is `(schemacs data)`'s.
    (only (schemacs data) /= listp default-value set-default)
    ;; `eval-expression--debug` calls the `debugger` variable directly
    ;; (`simple.el:2135`); `(schemacs core debug)` installs `debug` in it.
    (only (schemacs eval) *debugger* run-hook-wrapped funcall)
    (only (schemacs subr) apply-partially assq-delete-all
          error-message-string last user-error add-hook remove-hook
          car-safe delq string-prefix-p string-suffix-p
          string-equal-ignore-case
          ;; `choose-completion`'s EVENT is the posn of the click or key;
          ;; these are `subr.el`'s accessors.
          event-start posn-window posn-point
          run-hook-with-args-until-success)
    (only (schemacs symbol-props) get put)
    ;; `completion-list-mode` is `(define-derived-mode completion-list-mode
    ;; special-mode ...)` in `simple.el:10732`, and `special-mode` is in
    ;; `(schemacs simple)`; the macro is `derived.el`'s and lives in the
    ;; core library.
    (only (schemacs core derived) define-derived-mode)
    (only (schemacs core easy-mmode) define-minor-mode)
    ;; `caddr' is `(scheme cxr)'s: a style's entry in
    ;; `completion-styles-alist' is a four-element list.
    (only (scheme cxr) caddr)

    ;; The recursive edit the minibuffer is read by: the same command loop,
    ;; called again.
    (only (schemacs keyboard)
          abort-recursive-edit exit-recursive-edit read-key-event
          *minor-mode-overriding-map-alist* *unread-command-events*
          *minibuffer-depth-function*
          recursive-edit-1 signal-quit
          ;; `yes-or-no-p`'s pause after an answer that is neither yes
          ;; nor no is `sit-for`'s, `sleep-for` being unported.
          sit-for
          ;; `completion--in-region-1` asks whether the repeated key was
          ;; S-TAB; `this-command-keys` is how it knows.
          *this-command-keys*
          ;; `dired-query`'s help-form branch: the key `help-char`
          ;; describes, and the form the caller bound for it.
          help-char *help-form*
          ;; `choose-completion`'s interactive form is
          ;; `(list last-nonmenu-event current-prefix-arg)`
          ;; (`simple.el:10585`); a keyboard event's position is the
          ;; window point, which `event-start` answers.
          *last-nonmenu-event*)
    ;; The event model, for `read-char-from-minibuffer': it asks the
    ;; key *event* what it is, `char-alt' being `lisp.h''s lowest
    ;; modifier bit - the boundary between a plain character and a
    ;; modified key - and `event-convert-list', the C's way to name one
    ;; key's event from its description.
    (only (schemacs character) char-alt event-convert-list)
    ;; `read-char-from-minibuffer' reads the one key that answers it with
    ;; the command loop's read, so a pushed-back event reaches it too;
    ;; what it draws with is the display's `render!'.
    (only (schemacs xdisp) render!
          ;; the repeated TAB's test, and the scrolling `M-<down>` gets
          ;; from the display when point leaves the window
          pos-visible-in-window-p scroll-to-cursor!)
    ;; The global map `minibuffer-local-map' is built from, and the local
    ;; map it becomes while it is read.
    (only (schemacs keymap)
          define-key make-sparse-keymap *current-keymap* *default-keymap*
          key-description)
    ;; `fringe-query-style` prompts through `completing-read`; the
    ;; fringe library is below the minibuffer, so it asks through this
    ;; seam and the installer at the end of the file supplies it.
    (only (schemacs fringe) *fringe-completing-read-function*)
    )

  (export
   *minibuffer-completion-table*
   *completion-styles*
   choose-completion
   choose-completion-string
   choose-completion-guess-base-position
   completion-list-candidate-at-point
   completion-list-mode completion-list-mode-hook
   completion-list-insert-choice-function
   *completion-no-auto-exit* *choose-completion-string-functions*
   choose-completion-deselect-if-after
   completion--do-completion
   completion--complete-and-exit completion-complete-and-exit
   completion-list-mode-map
   display-completion-list
   completion--nth-completion
   completion-all-completions
   completion-basic-all-completions
   completion-basic-try-completion
   completion-boundaries
   completion-styles-alist completion--update-styles-options
   *widget-put-function* *widget-convert-function*
   completion-substring-all-completions
   completion-substring-try-completion
   completion-try-completion
   completing-read completing-read-default self-insert-and-exit
   read-buffer
   read-buffer-to-switch
   confirm-nonexistent-file-or-buffer
   *confirm-nonexistent-file-or-buffer*
   internal-complete-buffer internal-complete-buffer-except
   assoc-string
   complete-with-action completion-table-with-context
   completion-table-with-predicate completion-table-with-metadata
   completion-table-merge
   completion-category-defaults completion-category-get
   define-completion-category
   completion-table-case-fold completion-table-subvert
   completion-table-dynamic
   completion-table-with-quoting completion-metadata
   fill-common-string-prefix
   completion-file-name-table
   *read-file-name-completion-ignore-case*
   minibuffer-visible-completions--maybe-compose-map
   minibuffer-with-setup-hook
   minibuffer--bitset
   minibuffer-complete-and-exit
   minibuffer-complete-word
   minibuffer-local-must-match-map
   *completion-auto-help*
   *completions-format*
   *completions-max-height*
   *completion-setup-hook*
   *completion-show-help*
   *completion-show-inline-help*
   *completions-header-format*
   completion-setup-function
   completions-header-string
   *minibuffer-completion-confirm*
   minibuffer-confirm-exit-commands
   *minibuffer-completing-file-name*
   *insert-default-directory*
   list-ref-or
   *minibuffer-exit-hook*
   *minibuffer-setup-hook*
   *minibuffer-message-timeout*
   *minibuffer-message-clear-timeout* *minibuffer-message-properties*
   *minibuffer--message-timer* *minibuffer--message-overlay*
   minibuffer--message-overlay-pos minibuffer--delete-message-overlay
   set-minibuffer-message clear-minibuffer-message
   completion--map-for
   completion--insert-strings
   completion--message
   completion--selected-candidate
   minibuffer-choose-completion
   minibuffer-completion-exit
   minibuffer-hide-completions
   minibuffer-local-filename-completion-map
   minibuffer-message
   minibuffer-next-completion
   minibuffer-previous-completion
   minibuffer-restore-windows
   *minibuffer-completion-predicate*
   common-prefix
   completion-candidates-message
file-name-history
   buffer-name-history
   minibuffer-default-prompt-format
   format-prompt
   read-number
read-number-history
   goto-line
   goto-line-history
   ;; `eval-expression' and its variables, from `simple.el'
   eval-expression eval-expression-print-format read--expression
   %eval-expression-environment
   eval-expression-get-print-arguments
   read--expression-map read--expression-try-read
   ;; the minibuffer's own bindings, for a caller that must *replace*
   ;; `minibuffer-local-map` with one of its own and keep them -
   ;; `rmc.scm`'s choice map is the second such caller.
   minibuffer-local-bindings minibuffer-map-from-bindings
   *eval-expression-print-maximum-character* *eval-expression-debug-on-error*
   read-expression-history
   set-fill-column
   zap-to-char
   goto-line-read-args goto-line-relative
   make<minibuffer>
   minibuffer-complete
   completion-in-region completion--in-region
   *completion-in-region-functions* *completion-in-region-function*
   *completion-in-region--data* *completion-in-region-mode-predicate*
   *completion-in-region-mode--predicate*
   completion-in-region-mode completion-in-region-mode-map
   completion-in-region--single-word completion--in-region-1
   *completion-at-point-functions* completion-at-point
   completion-help-at-point completion--capf-wrapper
   *completion--capf-misbehave-funs* *completion--capf-safe-funs*
   *completion-extra-properties* *completion-auto-select*
   minibuffer-completion-help
   *minibuffer-depth* minibuffer-depth active-minibuffer-window
   *enable-recursive-minibuffers*
   *read-hide-char* delete-minibuffer-contents
   minibuffer-contents minibuffer-contents-no-properties
   minibuffer-cursor-column
   minibuffer-history minibuffer-history-search-history
   minibuffer-insert!
   minibuffer-local-completion-map
   minibuffer-local-map
   minibuffer-position
   minibuffer-prompt
   minibuffer-prompt-end
   minibuffer-prompt-string
   minibuffer-set-contents!
   minibufferp
   next-history-element goto-history-element
   next-line-or-history-element
   previous-history-element
   previous-line-or-history-element
   ;; the defaults a prompt consumes past the end of the history -
   ;; `simple.el`'s, placed here for `minibuffer-completion-table`'s sake
   minibuffer-default set!minibuffer-default
   minibuffer-default-add-function
   set!minibuffer-default-add-function
   *minibuffer-default-add-function*
   minibuffer-default-add-done set!minibuffer-default-add-done
   minibuffer-default-add-completions
   minibuffer-temporary-goal-position
   set!minibuffer-temporary-goal-position
   minibuffer-history-value
   read-char-from-minibuffer read-char-choice dired-query
   read-from-minibuffer exit-minibuffer
   read-string read-shell-command
   ;; the commands themselves (`simple.el`, placed here because they
   ;; prompt) and the parts of Emacs's shell section that need the
   ;; display/window layer
   shell-command async-shell-command shell-command-on-region
   display-message-or-buffer max-mini-window-lines
   shell-command-sentinel shell-command-set-point-after-cmd
   shell-command--same-buffer-confirm
   *shell-command-dont-erase-buffer* *async-shell-command-buffer*
   *async-shell-command-display-buffer* *async-shell-command-width*
   *comint-term-environment-function*
   *shell-command-process-filter-function*
   read-command read-variable read-minibuffer eval-minibuffer
   custom-variable-history
   ;; the history record itself, for the libraries that hold their own
   ;; histories - `replace.el''s `query-replace-history' - the way
   ;; `read-number-history' would have wanted its accessors exported
   make<history> history? history-entries set!history-entries
   history-var? history-variable register-history-parameter!
   %resolve-history %history-cell-entries %history-cell-add!
   execute-extended-command *extended-command-history*
   yes-or-no-p yes-or-no-prompt yes-or-no-p-history
   ;; `minibuf.c`'s `Vminibuffer_selected_window`
   *minibuffer-selected-window* minibuffer-selected-window
   )

  (begin

    (define *minibuffer-depth* (make-parameter 0))
    ;; ^ GNU Emacs's `minibuf_level` (`minibuf.c`): how many minibuffers
    ;; are being read. Incremented by `read-minibuffer-1` around the
    ;; recursive edit, which is where `read_minibuf` increments it.

    (define *enable-recursive-minibuffers* (make-parameter #f))
    ;; ^ GNU Emacs's `enable-recursive-minibuffers` (`minibuf.c:2605`):
    ;; "Non-nil means commands can use the minibuffer recursively.
    ;; If this is nil, you cannot use the minibuffer while you are using
    ;; it." A parameter because Elisp `let`-binds it - `read-passwd`
    ;; does, and so does `minibuffer-with-setup-hook`'s callers in
    ;; Emacs that read a second prompt - and the guard below is
    ;; `read_minibuf`'s, including which of its two arms is which.

    (define *read-hide-char* (make-parameter #f))
    ;; ^ GNU Emacs's `read-hide-char` (`minibuf.c:2700'): "Whether to
    ;; hide input characters in noninteractive mode. If non-nil, it
    ;; must be a character... This variable also overrides the default
    ;; character that `read-passwd` uses to hide passwords."  A
    ;; parameter because `read-passwd` `let`-binds it.

    (define *minibuffer-selected-window* (make-parameter #f))
    ;; ^ GNU Emacs's `Vminibuffer_selected_window` (`minibuf.c`): the
    ;; window that was selected when the prompt began. `read_minibuf`
    ;; records it because the read *selects the minibuffer window*
    ;; (`minibuf.c:839`), so `(selected-window)` during a prompt is the
    ;; prompt's window and not the one being edited.

    (define (minibuffer-selected-window)
      ;; GNU Emacs's `minibuffer-selected-window`: "Return the window
      ;; selected before the minibuffer was entered. If the minibuffer is
      ;; not active, return nil." The C also tests `WINDOW_LIVE_P`; a
      ;; window here is live until it is deleted, and a deleted one is not
      ;; what a prompt would have recorded.
      ;;--------------------------------------------------------------
      (and (*minibuffer*) (*minibuffer-selected-window*)))

    ;;----------------------------------------------------------------
    ;; The minibuffer
    ;;
    ;; GNU Emacs's minibuffer is a real buffer with its own keymap, read
    ;; by a recursive edit - the same command loop, called again. Being a
    ;; buffer is what makes it an editor: C-f, C-a, C-k, M-f, C-y and DEL
    ;; all work in the prompt with no code of their own, because they are
    ;; the ordinary commands operating on the current buffer, and the
    ;; minibuffer IS the current buffer while it is active. (Emacs keeps
    ;; the selected window showing the original buffer while this is so,
    ;; which is exactly what the renderer does here.)
    ;;
    ;; The prompt is kept beside the buffer rather than in it: Emacs puts
    ;; it in the buffer as the `minibuffer-prompt' text property, and
    ;; this editor has no text properties wired to the display yet.
    ;;------------------------------------------------------------------

    (define-record-type <history>
      ;; A minibuffer history: GNU Emacs's `minibuffer-history' and
      ;; `file-name-history' are variables holding a list of previously
      ;; entered strings, so this is a mutable cell rather than a
      ;; parameter - a prompt has to be able to add to it for the next
      ;; prompt to see.
      (make<history> entries)
      history?
      (entries history-entries set!history-entries))

    (define minibuffer-history (make<history> '()))
    ;; The registry behind Emacs's HISTORY argument: a symbol names the
    ;; history. An ordinary one is a `<history>' record; one kept in a
    ;; parameter (a history that is dynamically bound per read, as
    ;; transient's is) registers a getter/setter instead, so the
    ;; minibuffer writes through the parameter.
    (define-record-type <history-var>
      (make<history-var> get setter variable)
      history-var?
      (get history-var-entries)
      (setter history-var-entries! set!history-var-entries!)
      (variable history-var-variable))

    (define *history-variables* (make-hash-table))

    (define (history-variable symbol)
      "The history named by SYMBOL, created empty the first time."
      (or (hashq-ref *history-variables* symbol)
          (let ((history (make<history> '())))
            (hashq-set! *history-variables* symbol history)
            history)))

    (define (register-history-parameter! symbol parameter)
      "Register SYMBOL's history as kept in PARAMETER (a parameter)."
      (hashq-set! *history-variables* symbol
                  (make<history-var> (lambda () (parameter))
                                     (lambda (value) (parameter value))
                                     symbol))
      symbol)

    (define (%history-cell-entries cell)
      (cond ((history? cell) (history-entries cell))
            ((history-var? cell) ((history-var-entries cell)))
            (else #f)))

    (define (%history-cell-add! cell value)
      (cond ((history? cell)
             (set!history-entries cell (cons value (history-entries cell))))
            ((history-var? cell)
             ((history-var-entries! cell)
              (cons value ((history-var-entries cell)))))))

    (define (%resolve-history hist)
      ;; Emacs's HISTORY argument (`minibuf.c:1371`): a symbol names the
      ;; list, a cons `(SYMBOL . POSITION)' names it and the starting
      ;; position, nil is `minibuffer-history', and t means "do not
      ;; record". A `<history>' record is this tree's older shape and
      ;; still accepted. Answers `(CELL . POSITION)'.
      (let* ((symbol (if (symbol? hist)
                         hist
                         (and (pair? hist) (car hist))))
             (position (if (and (not (symbol? hist)) (pair? hist))
                           (or (cdr hist) 0)
                           0)))
        (cond ((history? hist) (cons hist 0))
              ((history-var? hist) (cons hist 0))
              ((eq? hist #t) (cons #t 0))
              ((not hist) (cons minibuffer-history 0))
              ((symbol? symbol)
               (cons (history-variable symbol) (or position 0)))
              (else (cons #t 0)))))

    (define file-name-history (make<history> '()))
    (define custom-variable-history (make<history> '()))
    (define read-number-history (make<history> '()))
    ;; ^ GNU Emacs's `read-number-history' (`subr.el'), the history the
    ;; number prompts share. It is here beside `file-name-history' -
    ;; which is `files.el''s but lives here for the same reason - because
    ;; the history records are this library's, and `subr.sld' cannot
    ;; import them: minibuffer.sld already imports keyboard.sld, which
    ;; imports subr.sld, so subr -> minibuffer would be a cycle.
    (define minibuffer-history-search-history (make<history> '()))
    ;; ^ GNU Emacs's `minibuffer-history-search-history` (`simple.el:2886',
    ;; a plain `(defvar ... nil)'): the history the *search* regexp
    ;; prompts share - `comint-regexp-arg` and `term.el`'s. It lives here
    ;; with the other histories for the reason `buffer-name-history`
    ;; does below: the `<history>' record is this library's, and
    ;; `simple.scm` is below it. Emacs's variable holds a list this tree
    ;; would have to wrap anyway.
    (define buffer-name-history (make<history> '()))
    ;; ^ GNU Emacs's `buffer-name-history' (`minibuf.c:2515', the C's
    ;; `DEFSYM'/`Fset (..., Qnil)' pair - the same two lines that make
    ;; `minibuffer-history' on the line above, which is why they are in the
    ;; same place). It is the history `read-buffer' reads with, and so the
    ;; one `C-x b' completes its names against.
    ;;
    ;; **What is *not* a departure is how a prompt is handed one.** Emacs's
    ;; `completing-read' takes HIST as a *symbol* and looks the variable's
    ;; value up itself, so passing `buffer-name-history' there costs
    ;; nothing. This tree passes the `<history>' record. `read-buffer' was
    ;; written against the parameter this variable used to be, which put a
    ;; parameter where a record is wanted - and since a parameter is only
    ;; read when the answer is *added* to it, the failure landed at RET:
    ;; `Wrong type argument: #<<parameter> ...>' and a `C-x b' that would
    ;; not leave the minibuffer. A value crossing this seam has to be the
    ;; shape the receiving library wants, not the shape the library that
    ;; declares it happens to use.

    (define-record-type <minibuffer-type>
      (make<minibuffer>
       editor prompt keymap default history position content)
      minibuffer-type?
      (editor   minibuffer-editor   set!minibuffer-editor)
      ;; ^ The <buffer> holding what has been typed.
      (prompt   minibuffer-prompt-string set!minibuffer-prompt-string)
      (keymap   minibuffer-keymap   set!minibuffer-keymap)
      (default  minibuffer-default  set!minibuffer-default)
      (history  minibuffer-history-of set!minibuffer-history-of)
      ;; ^ Where this prompt's answers are remembered.
      (position minibuffer-position set!minibuffer-position)
      ;; ^ GNU Emacs's `minibuffer-history-position' (`simple.el'): how
      ;; far back in the history the input has been taken - 0 is what
      ;; the user typed, a positive number the Nth previous entry, and a
      ;; negative one the Nth default ("future history").
      (content  minibuffer-typed-content set!minibuffer-typed-content)
      ;; ^ GNU Emacs's `minibuffer-text-before-history'
      ;; (`simple.el`): what the user had typed before stepping into the
      ;; history, so that stepping back out of it returns to it.
      )

    ;; GNU Emacs's `current-buffer' - the buffer commands act on, which
    ;; is the minibuffer's while one is active. It lives in
    ;; `(schemacs frame)' now, beside the frame state it is a fact
    ;; about, and `MINIBUFFER-EDITOR' is what the minibuffer binds to put
    ;; itself there.

    (define (minibufferp)
      ;; Whether the minibuffer is active: GNU Emacs's `minibufferp'.
      ;;--------------------------------------------------------------
      (and (*minibuffer*) #t))

    (define (minibuffer-contents . args)
      ;; What has been typed in the minibuffer: GNU Emacs's
      ;; `minibuffer-contents' (`minibuf.c:527'), whose whole body is
      ;; `make_buffer_string (prompt_end, ZV, 1)' - PROPS true, so the
      ;; text properties come with it. The optional argument is this
      ;; tree's (Emacs's takes none and works on the current buffer);
      ;; without one the active minibuffer is read.
      ;;
      ;; **It was `minibuffer-contents-no-properties' wearing this
      ;; name.** Its body was `text-editor-to-string', which passes no
      ;; PROPS, so every caller got plain text where Emacs's returns the
      ;; propertized one; that function is gone (2026-10-13) and this is
      ;; the C's line. The prompt is in neither answer here, as it is in
      ;; neither in Emacs - `prompt_end' to `ZV' is the user's input,
      ;; and this tree draws the prompt in the echo area.
      ;;--------------------------------------------------------------
      (let ((mb (if (pair? args) (car args) (*minibuffer*))))
        (if mb
            (let ((beg (%minibuffer-prompt-end mb)))
              (with-current-buffer (minibuffer-editor mb)
                (buffer-substring beg (point-max))))
            #f)))

    (define (minibuffer-contents-no-properties . args)
      ;; GNU Emacs's `minibuffer-contents-no-properties'
      ;; (`minibuf.c:537'): "Return the user input in a minibuffer as a
      ;; string, without text-properties" - the same read with PROPS
      ;; false, `make_buffer_string (prompt_end, ZV, 0)'.
      ;;
      ;; It had no counterpart here until 2026-10-13, because the one
      ;; function above was doing its job under the other name.
      ;;--------------------------------------------------------------
      (let ((mb (if (pair? args) (car args) (*minibuffer*))))
        (if mb
            (let ((beg (%minibuffer-prompt-end mb)))
              (with-current-buffer (minibuffer-editor mb)
                (buffer-substring-no-properties beg (point-max))))
            #f)))

    (define (minibuffer-set-contents! mb text)
      ;; Replace what has been typed, leaving point at the end, the way
      ;; stepping through the history does.
      ;;
      ;; GNU Emacs's shape is `goto-history-element`'s body
      ;; (`simple.el:3100'): point to the end, `delete-minibuffer-contents`
      ;; (minibuf.c - the prompt sits *beside* this buffer here rather than
      ;; in it, so the whole of it goes), then `insert`. The old body
      ;; parked point at the beginning before deleting, because the
      ;; engine's delete runs *forward* from the cursor - a wart of that
      ;; primitive, not of this function - and with `delete-region`, which
      ;; takes both ends, it is gone.
      ;;--------------------------------------------------------------
      (let ((ed (minibuffer-editor mb))
            (beg (%minibuffer-prompt-end mb)))
        (text-editor-undo-disable! ed)
        (with-current-buffer ed
          ;; from the *prompt's* end: the prompt is in the buffer now, as
          ;; it is in Emacs's, and it is not part of what is replaced
          (delete-region beg (point-max))
          (insert text))))

    (define (minibuffer-insert! text)
      ;; Add TEXT to what has been typed, for the completion commands.
      ;;--------------------------------------------------------------
      (let ((mb (*minibuffer*)))
        (when mb
          (with-current-buffer (minibuffer-editor mb) (insert text)))))

    (define (minibuffer-prompt)
      ;; The prompt of the active minibuffer, as the echo area draws it.
      ;;--------------------------------------------------------------
      (let ((mb (*minibuffer*)))
        (and mb (minibuffer-prompt-string mb))))

    (define (minibuffer-cursor-column)
      ;; The screen column the cursor belongs in while the minibuffer is
      ;; active: the prompt, then what has been typed up to point.
      ;;--------------------------------------------------------------
      (let ((mb (*minibuffer*)))
        (and mb
             ;; **No prompt length added**: the prompt is in the buffer
             ;; now, so the buffer column (and the row's own scan) counts
             ;; it. It used to be `(string-length prompt) + cursor-column`,
             ;; which is the same answer only while the prompt is plain
             ;; text of one cell per character.
             (current-line-display-column
              (minibuffer-editor mb)
              (text-editor-cursor-column (minibuffer-editor mb))))))

    (define (%minibuffer-unwind mini state)
      ;; GNU Emacs's `minibuffer_unwind` (`minibuf.c:1231`): put the
      ;; minibuffer window back the way it was before the prompt took it.
      ;;
      ;; The C pops `w->prev_buffers`, which `set_window_buffer` filled
      ;; in, and restores that buffer with its start and point. **This
      ;; captures the same three things before the read instead**, because
      ;; the unwind here runs *twice*: the command loop's exit
      ;; continuation is a full continuation, so leaving the recursive
      ;; edit leaves the `dynamic-wind` and entering it again re-runs the
      ;; after thunk. Emacs's `record_unwind_protect` runs once, so its
      ;; pop is safe; a pop here puts back the buffer the first run
      ;; recorded - the dead prompt - and the row shows the prompt for
      ;; ever. Setting the same state twice is the same as setting it
      ;; once, which is what this needs to be.
      ;;
      ;; **Without this the window kept the prompt's buffer**, which is
      ;; why the echo area used to be painted by hand instead of
      ;; displayed.
      ;;--------------------------------------------------------------
      (when (and state mini (window-type? mini))
        (set-window-buffer! mini (car state))
        ;; **The raw start write, not `set-window-start!`.** The DEFUN
        ;; also sets `w->force_start` (`window.c:1968`), and
        ;; `scroll-to-cursor!` then lays the window out from that start
        ;; and moves *point* into view - which, on a returned prompt,
        ;; moved the enclosing prompt's point to the beginning of its
        ;; buffer the next time it was redisplayed. `set-window-buffer!`
        ;; writes its start the same way and for the same reason: this
        ;; is state restoration, not an instruction to the redisplay.
        ;; Found by a nested minibuffer read (an `enable-recursive-
        ;; minibuffers` prompt inside another), where the outer prompt's
        ;; answer then came back as "".
        (%window-start-set! mini (cadr state))
        (set-window-point! mini (caddr state))))

    (define %minibuffer-depth 0)
    ;; ^ GNU Emacs's `minibuf_level` (`minibuf.c`): how many prompts are
    ;; being read. It chooses the prompt's buffer - `get_minibuffer
    ;; (minibuf_level + 1)` - and so the " *Minibuf-N*" name. A plain
    ;; variable, as the C's counter is; the wrapper below binds it with
    ;; a `dynamic-wind` so a quit unwinds it too.

    (define (read-minibuffer-1 prompt initial keymap read-flag history default)
      ;; The body of `read-from-minibuffer', with the prompt depth
      ;; bound around it. Emacs increments `minibuf_level` in
      ;; `read_minibuf` (`minibuf.c:667`) and `minibuffer_unwind`
      ;; decrements it; the `dynamic-wind` is the unwind, and putting it
      ;; around the *whole* body means an error while the prompt is
      ;; being built cannot leak the depth.
      ;;
      ;; READ is spelled READ-FLAG: a Scheme parameter called `read`
      ;; would hide the reader this applies after the prompt returns
      ;; (`minibuffer-message`'s TEXT is the same rule).
      ;;--------------------------------------------------------------
      (let ((depth (+ %minibuffer-depth 1)))
        (dynamic-wind
          (lambda () (set! %minibuffer-depth depth))
          (lambda () (%read-minibuffer-1 depth prompt initial keymap
                                         read-flag history default))
          (lambda () (set! %minibuffer-depth (- depth 1))))))

    (define (%read-minibuffer-1 depth prompt initial keymap read-flag
                                history default)
      ;; The body of `read-from-minibuffer'.
      ;;
      ;; INITIAL is the string to put in the minibuffer before reading -
      ;; or the pair `(STRING . POSITION)', which `read_minibuf' also
      ;; takes (minibuf.c:614). POSITION is *one-indexed* and counts from
      ;; the start of STRING, and anything one or less means its
      ;; beginning; a POSITION that is not a number means point at the
      ;; end, which is where a plain string leaves it. `completing-read'
      ;; counts the same position from zero and adds one before it gets
      ;; here (minibuffer.el:5214), because the two functions disagree.
      ;;--------------------------------------------------------------
      ;; GNU Emacs's recursion guard (`minibuf.c:641`): "you cannot use
      ;; the minibuffer while you are using it" unless the variable
      ;; says so. With the minibuffer window selected the C signals
      ;; `user-error`; from another window it throws to `exit`, which
      ;; abandons the active minibuffer - here `exit-recursive-edit`,
      ;; which leaves the enclosing recursive edit with the string
      ;; (that is what the throw's value becomes in the C as well). The
      ;; second arm is reached only after a click or `C-x o` took the
      ;; selection out of the prompt and a command then asked a
      ;; question; the first is the ordinary one.
      (when (and (not (*enable-recursive-minibuffers*))
                 (> (*minibuffer-depth*) 0))
        (let ((str "Command attempted to use minibuffer while in minibuffer"))
          (if (and (*current-frame*)
                   (eq? (selected-window)
                        (frame-minibuffer-window (*current-frame*))))
              (user-error str)
              (exit-recursive-edit str))))
      (let* ((frame (*current-frame*))
             ;; **The selected window when the prompt began.** The read
             ;; selects the minibuffer window (`read_minibuf`,
             ;; `minibuf.c:840`), and puts this one back on the way out -
             ;; the C's `record_unwind_protect` of the selection - so a
             ;; click or a `C-x o` that left the prompt selected elsewhere
             ;; does not leave the command that asked working in a
             ;; one-row window at the bottom of the frame.
             (entry-window (selected-window))
             ;; **`get_minibuffer (minibuf_level + 1)`** (`minibuf.c:667`):
             ;; the " *Minibuf-N*" buffer for this depth, reused across
             ;; prompts and hidden - which is what keeps the buffer the
             ;; minibuffer window records (`select-window`) out of
             ;; `other-buffer`'s reach.
             (ed (get-minibuffer depth))
             (text (if (pair? initial) (car initial) initial))
             ;; **What the minibuffer window was showing, and where**:
             ;; captured before the prompt takes the window, for
             ;; `%minibuffer-unwind`'s reason.
             (mini-state
              (let ((mini (and frame (frame-minibuffer-window frame))))
                (and mini (window-buffer mini)
                     (list (window-buffer mini)
                           (window-start mini)
                           (window-point mini)))))
             (_ (and frame (set!frame-message frame "")))
        ;; ^ GNU Emacs's `clear_message (1, 1)` (`minibuf.c:905`) at the
        ;; top of `read_minibuf`: the echo area's message goes before the
        ;; prompt takes the row. Without it a message the last command
        ;; left - the answer `map-y-or-n-p` echoes after its question -
        ;; is what the renderer shows *instead of this prompt*
        ;; (`display_echo_area` draws `echo_area_buffer[0]` when it is
        ;; non-nil, `xdisp.c:13783`), so a second question appeared only
        ;; when the next keypress's redisplay cleared it.
             ;; point, counting from zero into TEXT, or #f for its end
             (at (if (not (pair? initial))
                     #f
                     (let ((n (cdr initial)))
                       (cond ((not (integer? n)) #f)
                             ((< n 1) 1)
                             (else n))))))
        ;; Emacs disables undo in the minibuffer.
        (text-editor-undo-disable! ed)
        ;; **The prompt goes into the buffer**, which is what
        ;; `read_minibuf` does (`minibuf.c:858`):
        ;;
        ;;   Finsert (1, &minibuf_prompt);
        ;;   Fput_text_property (BEG, PT, Qfront_sticky, Qt, ...);
        ;;   Fput_text_property (BEG, PT, Qrear_nonsticky, Qt, ...);
        ;;   Fput_text_property (BEG, PT, Qfield, Qt, ...);
        ;;   ... every pair of `minibuffer-prompt-properties' ...
        ;;   minibuf_prompt_width = current_column ();
        ;;
        ;; **This was the departure the old note here named**: the prompt
        ;; was painted by the echo-area code instead, so the row the
        ;; minibuffer window drew was not the row Emacs draws. Putting it
        ;; in the buffer is what lets the window draw the whole row
        ;; through the ordinary glyph-matrix path - the prompt's face is
        ;; then the `face' text property `faces.el:2931' appends to
        ;; `minibuffer-prompt-properties', and `minibuffer-prompt-end'
        ;; finds its end by the `field' property, as `minibuf.c:521` does.
        (with-current-buffer ed
          (let ((beg (point-min)))
            (insert prompt)
            (let ((end (point-max)))
              (put-text-property beg end 'front-sticky #t ed)
              (put-text-property beg end 'rear-nonsticky #t ed)
              (put-text-property beg end 'field #t ed)
              ;; `minibuffer-prompt-properties` is `(read-only t)` in the
              ;; C (`minibuf.c:2698`) with `(face minibuffer-prompt)`
              ;; appended by `faces.el:2931`.
              (put-text-property beg end 'read-only #t ed)
              (put-text-property beg end 'face 'minibuffer-prompt ed))
            ;; ... and the initial input after it, with point where the
            ;; caller asked for - the C's `Finsert (initial)` and
            ;; `Fforward_char (pos)`, with `pos` counted from the end of
            ;; the initial text
            (when text (insert text))
            (set-point ed (if at (+ (- (point-max) (string-length text)) (- at 1))
                              (point-max)))))
        (let ((mb (make<minibuffer>
                   ed prompt (or keymap minibuffer-local-map) default
                   ;; HIST nil is the default history. HIST t is "do
                   ;; not record this answer" (`read-from-minibuffer`'s
                   ;; docstring, minibuf.c:1331): Emacs leaves the symbol
                   ;; t in `Vminibuffer_history_variable`, and
                   ;; `add-to-history`'s `(listp history)` is false for
                   ;; it, so nothing is recorded. Here it is stored as
                   ;; #t and the four readers below answer "no entries"
                   ;; for it, the same `listp` test.
                   (car (%resolve-history history))
                   (cdr (%resolve-history history)) #f)))
          ;; The minibuffer inherits the *asking* buffer's
          ;; `default-directory', as Emacs's does: a relative name typed in
          ;; the prompt is relative to the buffer that asked, not to the
          ;; minibuffer.
          ;;
          ;; It has to be copied here and not read later, because while the
          ;; prompt is being read `current-buffer' is the *minibuffer*, and
          ;; asking it then answers the process's directory instead - so
          ;; completing a file name offered the editor's own directory
          ;; rather than the one being typed about.
          (set!buffer-default-directory
           ed (or (buffer-default-directory (current-buffer)) (getcwd)))
          ;; **The minibuffer's keymap is its buffer's**, which is
          ;; where `read_minibuf' puts it: `bset_keymap (current_buffer,
          ;; map)' (`minibuf.c:906'), the buffer-local slot `use-local-map`
          ;; writes. So the map follows the *buffer* the command loop is
          ;; looking at, not this dynamic extent - which is what lets a
          ;; click into another window make that window's buffer current
          ;; and its own keymap live, while the prompt stays on screen and
          ;; on the stack. Held in `*current-keymap*` instead, the map was
          ;; pinned for the whole read and every click went on typing into
          ;; the prompt.
          ;;
          ;; **ED, and not `(current-buffer)`**: the parameterize below
          ;; has not run yet, so the current buffer here is still the
          ;; *asking* one. Emacs has the same order and gets away with it
          ;; because it made the minibuffer buffer current first
          ;; (`Fset_buffer (minibuffer)`, `minibuf.c:794`, long before
          ;; `read_minibuf` is entered).
          (set!buffer-local-keymap ed (minibuffer-keymap mb))
          ;; The current buffer is restored when the read is over, however
          ;; it was left: `read_minibuf' (minibuf.c:675) does
          ;; `record_unwind_current_buffer' for exactly this. Without it,
          ;; any `set-buffer' the prompt's own commands ran - a
          ;; `save-excursion' restoring the buffer it found current, which
          ;; while the prompt is read is the prompt's echo-area editor -
          ;; *pins* that editor in `*current-buffer*', and every command
          ;; after the prompt acts on it: write-file then saved the echo
          ;; editor's text to the file it was given.
          (parameterize ((*minibuffer* mb)
                         (*minibuffer-depth* (+ 1 (*minibuffer-depth*)))
                         (*echo-area-buffer* ed)
                         ;; the window being edited, which the read is
                         ;; about to take the selection from
                         (*minibuffer-selected-window* entry-window)
                         ;; **`(*current-buffer* #f)` is the unwind, and
                         ;; the `set-buffer` inside is the value** - which
                         ;; is `read_minibuf`'s `Fset_buffer (minibuffer)`
                         ;; (`minibuf.c:794`) followed by its
                         ;; `record_unwind_current_buffer` (`:675`). The
                         ;; parameterize puts the asking buffer back when
                         ;; the read ends, however the prompt's commands -
                         ;; or a click in another window - left it.
                         (*current-buffer* #f))
            (set-buffer ed)
            ;; **The minibuffer *window* shows the prompt's buffer, and
            ;; is the selected window.** GNU Emacs's `read_minibuf` does
            ;; both, one line after the other (`minibuf.c:839`, `:840`):
            ;;
            ;;   set_window_buffer (minibuf_window, Fcurrent_buffer (), 0, 0);
            ;;   Fselect_window (minibuf_window, Qnil);
            ;;
            ;; The prompt is therefore not a state the frame knows about
            ;; but a *buffer in a window*, which is why a click on it
            ;; selects it and `C-x o` cycles out of it. **The selection
            ;; is not decoration**: with the asking window still selected
            ;; and the minibuffer buffer current, every command that reads
            ;; `(selected-window)` together with `(current-buffer)` sees
            ;; two different buffers - `<down>` in a prompt ran
            ;; `next-line`, whose `line-move-visual` took the window's
            ;; lines from the body buffer and point's offset from the
            ;; prompt, and died in `vector-ref` - and `C-x o` from the
            ;; prompt stepped *onto* the minibuffer window instead of out
            ;; of it, so leaving took two presses where Emacs takes one.
            ;; It is what `minibuffer-window-active-p` reads, too.
            (let ((mini (and frame (frame-minibuffer-window frame))))
              (when mini
                (set-window-buffer! mini ed)
                (select-window mini)))
            ;; `minibuffer-setup-hook', run where the C runs it: after
            ;; the prompt and the initial input are in place, before the
            ;; recursive edit that reads (minibuf.c:912).
            (for-each (lambda (hook) (hook)) (*minibuffer-setup-hook*))
            ;; **The selected window is put back however the read ends**,
            ;; which is `read_minibuf`'s `record_unwind_protect` of the
            ;; window selection. A `dynamic-wind` and not a statement
            ;; after the read, because a quit unwinds past everything
            ;; between: C-g must leave the body window selected too.
            (dynamic-wind
             (lambda () #t)
             (lambda ()
            (let ((result (recursive-edit-1 frame)))
              ;; `minibuffer-exit-hook', which GNU Emacs runs on the way
              ;; out however the minibuffer was left - RET, C-g, or a
              ;; command that left of its own accord. It is what takes
              ;; the `*Completions*' window away again, and it runs
              ;; *before* a quit's thunk, so that the window is gone
              ;; even though the signal about to be raised unwinds past
              ;; everything else.
              (for-each (lambda (hook) (hook)) (*minibuffer-exit-hook*))
              (if (procedure? result)
                  ;; a quit: run the thunk, which signals, so the signal
                  ;; travels out past the minibuffer and abandons the
                  ;; command that asked (Emacs's
                  ;; `minibuffer-quit-recursive-edit')
                  (result)
                  (let* ((typed (minibuffer-contents mb))
                         ;; **The empty answer is the empty string, not
                         ;; the default.** The C returns what the
                         ;; minibuffer holds (`minibuf.c:949`); DEFAULT
                         ;; is used only for the history string and for
                         ;; READ. Callers that want a default on RET do
                         ;; their own comparison - `completing-read` and
                         ;; `dired-guess-shell-command` do exactly that.
                         ;; Until 2026-11-30 this substituted DEFAULT, so
                         ;; `(read-from-minibuffer "x" nil nil nil nil
                         ;; "abc")` with RET answered "abc" where Emacs
                         ;; answers "".
                         (histstring
                          (cond ((> (string-length typed) 0) typed)
                                ((string? default) default)
                                ;; "If DEFAULT is a list, the first
                                ;; element is used."
                                ((and (pair? default) (string? (car default)))
                                 (car default))
                                (else #f))))
                    (when (and (*history-add-new-input*)
                               histstring
                               (< 0 (string-length histstring)))
                      (let ((h (minibuffer-history-of mb)))
                        ;; "If HIST is t, history is not recorded."
                        (%history-cell-add! h histstring)))
                    ;; "If Lisp form desired instead of string, parse it."
                    ;; The C's `string_to_object` (`minibuf.c:269`): an
                    ;; empty answer reads DEFAULT when that (or its first
                    ;; element) is a string, and anything else is read as
                    ;; one object by this tree's reader - the Scheme
                    ;; reader, the same departure `eval-expression`
                    ;; carries. Trailing non-whitespace is the C's
                    ;; "Trailing garbage following expression".
                    (if read-flag
                        (let ((s (cond ((> (string-length typed) 0) typed)
                                       ((string? default) default)
                                       ((and (pair? default)
                                             (string? (car default)))
                                        (car default))
                                       (else typed))))
                          (let* ((port (open-input-string s))
                                 (object (read port)))
                            (let loop ()
                              (let ((c (peek-char port)))
                                (unless (eof-object? c)
                                  (if (memv c '(#\space #\tab #\newline))
                                      (begin (read-char port) (loop))
                                      (error "Trailing garbage following expression")))))
                            object))
                        typed)))))
             ;; the unwind: the minibuffer window goes back to the buffer
             ;; it was showing, and the window this prompt began in is the
             ;; selected one again, whatever the prompt's own commands -
             ;; or a click - did to the selection
             (lambda ()
               (%minibuffer-unwind (and frame (frame-minibuffer-window frame))
                                   mini-state)
               (when (and entry-window (window-type? entry-window))
                 (select-window entry-window))))))))

    (define read-from-minibuffer
      ;; GNU Emacs's `read-from-minibuffer' (`minibuf.c:1334`):
      ;;
      ;;   (read-from-minibuffer PROMPT &optional INITIAL KEYMAP READ
      ;;                         HIST DEFAULT INHERIT-INPUT-METHOD)
      ;;
      ;; READ makes the answer a Lisp object read from the typed text
      ;; rather than the text itself (`string_to_object`,
      ;; `minibuf.c:988`). INHERIT-INPUT-METHOD is not implemented -
      ;; there is no input method in this tree - so the seventh argument
      ;; is accepted and ignored.
      ;;
      ;; **The argument order was the departure.** This library used to
      ;; take HISTORY fourth and DEFAULT fifth, dropping READ, so an
      ;; Emacs-shaped caller - `dired-mark-read-string` passes
      ;; `(INITIAL nil nil nil DEFAULT)` - was one argument past the end.
      ;; It is Emacs's own order now, and every caller in the tree was
      ;; moved with it.
      ;;--------------------------------------------------------------
      (case-lambda
       ((prompt) (read-minibuffer-1 prompt #f #f #f #f #f))
       ((prompt initial) (read-minibuffer-1 prompt initial #f #f #f #f))
       ((prompt initial keymap)
        (read-minibuffer-1 prompt initial keymap #f #f #f))
       ((prompt initial keymap read)
        (read-minibuffer-1 prompt initial keymap read #f #f))
       ((prompt initial keymap read history)
        (read-minibuffer-1 prompt initial keymap read history #f))
       ((prompt initial keymap read history default)
        (read-minibuffer-1 prompt initial keymap read history default))
       ((prompt initial keymap read history default inherit-input-method)
        (read-minibuffer-1 prompt initial keymap read history default))))

    (define-command (exit-minibuffer)
      ;; Leave the minibuffer, accepting what has been typed: GNU Emacs's
      ;; `exit-minibuffer', which is `(throw 'exit nil)'.
      "Accept what has been typed and leave the minibuffer."
      (interactive)
      (exit-recursive-edit #f))

    (define-command (self-insert-and-exit)
      "Terminate minibuffer input."
      (interactive)
      ;; GNU Emacs's `self-insert-and-exit` (`minibuffer.el:3117`).
      (if (characterp (*last-command-event*))
          (call-interactively self-insert-command)
          (ding))
      (exit-minibuffer))

    ;;----------------------------------------------------------------
    ;; Defaults, and "future history"
    ;;------------------------------------------------------------------
    ;;
    ;; `goto-history-element` is `simple.el:3059`, and it is the one
    ;; place the minibuffer's *defaults* are consumed: a negative NABS
    ;; takes the Nth default, 0 returns to what was typed, and a
    ;; positive one takes the Nth history entry. When `M-n` walks past
    ;; the last default, `minibuffer-default-add-function` is called
    ;; once to ask the command for more - which is how magit appends
    ;; the commits around point to a revision prompt, and how file
    ;; name prompts append the file's name to the list.
    ;;
    ;; **Placement departure**: these three are `simple.el`'s, and they
    ;; live here because `minibuffer-default-add-completions` reads
    ;; `minibuffer-completion-table` and `-predicate`, this library's
    ;; parameters; `simple.scm` is below this library and cannot import
    ;; them. The rest of the history commands are here for the same
    ;; reason (`next-history-element` already was).

    (define (minibuffer-default-add-completions)
      "Return a list of all completions without the default value.
This function is used to add all elements of the completion table to
the end of the list of defaults just after the default value.
If you don't want to add initial completions to the default value,
use either `minibuffer-setup-hook' or `minibuffer-with-setup-hook'
to set the value of `minibuffer-default-add-function' to nil."
      ;; `simple.el:3033'. The C's `(unless (memq minibuffer-completion-table
      ;; `(help--symbol-completion-table ,obarray)) ...)` skips two tables
      ;; "with undefined order"; neither name exists in this tree (there is
      ;; no obarray), so the arm has nothing to skip.
      ;;--------------------------------------------------------------
      (let* ((mb (*minibuffer*))
             (def (and mb (minibuffer-default mb)))
             (all (all-completions "" (*minibuffer-completion-table*)
                                   (*minibuffer-completion-predicate*))))
        (if (listp def)
            ;; `(append nil all)` is ALL: the empty list is Elisp's nil
            ;; in the `listp` arm.
            (append (if def def '()) all)
            (cons def (delete def all)))))

    (define *minibuffer-default-add-function*
      (make-parameter minibuffer-default-add-completions))
    ;; ^ GNU Emacs's `minibuffer-default-add-function' (`simple.el:3017'):
    ;; "Function run by `goto-history-element' before consuming default
    ;; values. ... Before calling this function `goto-history-element'
    ;; sets the variable `minibuffer-default-add-done' to t, so it will
    ;; call this function only once."
    ;;
    ;; A **parameter**: Emacs `let`-binds it (`magit--minibuf-default-
    ;; add-commit' does), which is this tree's test for one. Its
    ;; `setq-local` half is the accessor below, over the buffer-local
    ;; store every accessor pair here uses; a value set that way wins in
    ;; that buffer, as Emacs's buffer-local value does.

    (define (minibuffer-default-add-function)
      ;; The buffer's own value when it has one - what `setq-local'
      ;; writes - else the parameter. Emacs's `symbol-value' over a
      ;; buffer-local `defvar'.
      (buffer-local-value (current-buffer) 'minibuffer-default-add-function
                          (*minibuffer-default-add-function*)))
    (define (set!minibuffer-default-add-function value)
      (set-buffer-local-value! (current-buffer)
                               'minibuffer-default-add-function value))

    (define (minibuffer-default-add-done)
      ;; GNU Emacs's `minibuffer-default-add-done' (`simple.el:3026'): a
      ;; `defvar-local' - "When nil, add more elements to the end of the
      ;; list of default values." Every buffer starts with nil.
      (buffer-local-value (current-buffer) 'minibuffer-default-add-done #f))
    (define (set!minibuffer-default-add-done value)
      (set-buffer-local-value! (current-buffer)
                               'minibuffer-default-add-done value))

    (define (minibuffer-temporary-goal-position)
      ;; GNU Emacs's `minibuffer-temporary-goal-position'
      ;; (`simple.el:3014'): the column point goes back to after a
      ;; history element is inserted.
      (buffer-local-value (current-buffer)
                          'minibuffer-temporary-goal-position #f))
    (define (set!minibuffer-temporary-goal-position value)
      (set-buffer-local-value! (current-buffer)
                               'minibuffer-temporary-goal-position value))

    (define (minibuffer-history-value)
      "Return the value of the minibuffer input history list.
If `minibuffer-history-variable' points to a buffer-local variable and
the minibuffer is active, return the buffer-local value for the buffer
that was current when the minibuffer was activated."
      ;; `simple.el:3062'. Emacs reads `minibuffer-history-variable`'s
      ;; symbol value; this tree keeps the history in the prompt's
      ;; record, so the "value" is its entries. A history that is not a
      ;; list is nil there, false here.
      ;;--------------------------------------------------------------
      (let ((mb (*minibuffer*)))
        (and mb
             (let ((h (minibuffer-history-of mb)))
               (%history-cell-entries h)))))

    (define (%minibuffer-default-count default)
      ;; The C's `(if (listp minibuffer-default) (length minibuffer-default)
      ;; 1)' - with Elisp's `(listp nil)` true and `(length nil)` 0, so a
      ;; nil default counts 0, a string 1 and a list its length.
      ;;--------------------------------------------------------------
      (if (or (not default) (null? default))
          0
          (if (listp default) (length default) 1)))

    (define-command (goto-history-element nabs)
      "Insert into the minibuffer the element of minibuffer history specified by NABS.
Interactively, NABS is the prefix numeric argument, and defaults to 1.
It specifies the absolute history position in descending order,
where 0 means the current element and a positive number N means
the Nth previous element.  NABS that is a negative number -N means
the Nth entry of \"future history.\""
      ;; `simple.el:3059', clause for clause. The two Elisp variables
      ;; that are only this function's own bookkeeping have no
      ;; counterpart: `minibuffer-history-position` is the prompt
      ;; record's `position` slot (the same thing the completion code
      ;; reads), and `minibuffer-text-before-history` is its
      ;; `typed-content` slot. `minibuffer-returned-to-present` exists
      ;; only to feed `minibuffer-history-sexp-flag`, which is not
      ;; ported - every history here holds strings.
      ;;--------------------------------------------------------------
      (interactive "p")
      (let* ((mb (*minibuffer*))
             (add-function (minibuffer-default-add-function)))
        (when (and (not (minibuffer-default-add-done))
                   (procedure? add-function)
                   (< nabs (- (%minibuffer-default-count
                               (minibuffer-default mb)))))
          (set!minibuffer-default-add-done #t)
          (set!minibuffer-default mb (add-function))))
      (let* ((mb (*minibuffer*))
             (default (minibuffer-default mb))
             ;; Elisp's truth of DEFAULT: nil and `()` are false,
             ;; everything else true. `'()` is true in Scheme, so the
             ;; `null?` is the nil test.
             (default? (and default (not (null? default))))
             (minimum (if default?
                         (- (%minibuffer-default-count default))
                         0))
             (entries (minibuffer-history-value))
             (elt #f))
        (when (and (= (minibuffer-position mb) 0)
                   (not (minibuffer-typed-content mb)))
          (set!minibuffer-typed-content mb
                                        (minibuffer-contents-no-properties mb)))
        (if (< nabs minimum)
            (user-error (if default?
                            "End of defaults; no next item"
                            "End of history; no default available")))
        (if (> nabs (if (listp entries) (length entries) 0))
            (user-error "Beginning of history; no preceding item"))
        (unless (memq (*last-command*)
                      (list next-history-element previous-history-element))
          (let ((prompt-end (%minibuffer-prompt-end mb)))
            (set!minibuffer-temporary-goal-position
             (cond ((<= (point) prompt-end) prompt-end)
                   ((eobp) #f)
                   (else (point))))))
        (goto-char (point-max))
        (delete-minibuffer-contents)
        (set!minibuffer-position mb nabs)
        (cond ((< nabs 0)
               (set! elt (if (listp default)
                             (list-ref default (- (abs nabs) 1))
                             default)))
              ((= nabs 0)
               (set! elt (or (minibuffer-typed-content mb) ""))
               ;; The C's `(setq minibuffer-text-before-history nil)': a
               ;; later `M-p` captures what was typed afresh.
               (set!minibuffer-typed-content mb #f))
              (else
               (set! elt (list-ref entries (- nabs 1)))))
        (insert elt)
        (goto-char (or (minibuffer-temporary-goal-position) (point-max)))))

    (define-command (previous-history-element count)
      ;; GNU Emacs's `previous-history-element' (`simple.el:3132'): step
      ;; back N entries in the history and put that answer in the
      ;; minibuffer.
      "Step back N answers in the minibuffer history."
      (interactive "p")
      (or (zero? count)
          (goto-history-element (+ (minibuffer-position (*minibuffer*))
                                   count))))

    (define-command (next-history-element count)
      ;; GNU Emacs's `next-history-element' (`simple.el:3122'): step
      ;; forward N entries, and past the most recent one into the
      ;; defaults and back to what was typed.
      "Step forward N answers in the minibuffer history."
      (interactive "p")
      (or (zero? count)
          (goto-history-element (- (minibuffer-position (*minibuffer*))
                                   count))))

    (define (%minibuffer-prompt-end mb)
      ;; `minibuffer-prompt-end` for MB, with no current buffer changed.
      ;;--------------------------------------------------------------
      (let ((ed (and mb (minibuffer-editor mb))))
        (if (not ed)
            #f
            (with-current-buffer ed
              ;; The C's walk (`minibuf.c:521`): the first position whose
              ;; `field' property is not set - the prompt is the run of
              ;; characters that carries it.
              (let loop ((p (point-min)))
                (if (and (< p (point-max)) (get-text-property p 'field ed))
                    (loop (+ p 1))
                    p))))))

    (define (minibuffer-prompt-end)
      ;; GNU Emacs's `minibuffer-prompt-end' (`minibuf.c:505'): "Return
      ;; the buffer position of the end of the minibuffer prompt. Return
      ;; (point-min) if current buffer is not a minibuffer."
      ;;
      ;; The C reads the prompt's `field' text property, which
      ;; `read_minibuf' puts there with `minibuffer-prompt-properties' -
      ;; and this tree now inserts the prompt the same way, so the walk
      ;; is the same walk. Its answer outside a minibuffer is
      ;; `(point-min)` (`:521`).
      ;;--------------------------------------------------------------
      (or (%minibuffer-prompt-end (*minibuffer*)) (point-min)))

    (define (minibuffer-depth)
      "Return current depth of activations of minibuffer, a nonnegative integer."
      ;; `minibuf.c`: `minibuf_level`.
      ;;--------------------------------------------------------------
      (*minibuffer-depth*))

    (define (active-minibuffer-window)
      "Return the currently active minibuffer window, or nil if none."
      ;; `minibuf.c:215`.  Emacs walks every frame for the window
      ;; displaying the innermost minibuffer buffer; this tree draws the
      ;; prompt on the current frame only (`render!` gates the echo area
      ;; on the selected frame), so that frame's minibuffer window is the
      ;; answer - a named departure for a session with more than one
      ;; frame where another frame is selected mid-prompt.
      ;;--------------------------------------------------------------
      (and (> (*minibuffer-depth*) 0)
           (*current-frame*)
           (frame-minibuffer-window (*current-frame*))))

    (define-command (delete-minibuffer-contents)
      "Delete all user input in a minibuffer.
If the current buffer is not a minibuffer, erase its entire contents."
      ;; `minibuffer.el:1084'.  Emacs's comment: "We used to do
      ;; `delete-field' here, but when file name shadowing is on, the
      ;; field doesn't cover the entire minibuffer contents."
      ;;--------------------------------------------------------------
      (interactive)
      (delete-region (minibuffer-prompt-end) (point-max)))

    (define-command (next-line-or-history-element arg)
      ;; GNU Emacs's `next-line-or-history-element' (`simple.el:3136'):
      ;; move down a screen line inside the minibuffer's text, and once
      ;; point is on the last one, put the next history element in.
      ;;
      ;; `next-line-add-newlines' - "Don't add newlines if they have the
      ;; mode enabled globally" - is not carried: this tree's `next-line'
      ;; has no such option to bind.
      ;;
      ;; `(minibuffer-prompt-end)' is `(point-min)' here, so the column
      ;; the prompt ends at is column 0 and the `(1- prompt-end)' the
      ;; Elisp measures against would be position 0 - out of range.
      ;; `(max (point-min) (1- prompt-end))' is the same position the
      ;; Elisp reaches when a prompt is really in the buffer, and
      ;; position 1, column 0, when it is not.
      "Move cursor vertically down ARG lines, or to the next history element.
When point moves over the bottom line of multi-line minibuffer, puts ARGth
next element of the minibuffer history in the minibuffer."
      (interactive "^p")
      (let* ((arg (or arg 1))
             (old-point (point))
             (prompt-end (minibuffer-prompt-end))
             (old-column (if (and (eolp) (> (point) prompt-end))
                             #f
                             (if (= (line-number-at-pos) 1)
                                 (max (- (current-column)
                                         (save-excursion
                                           (goto-char (max (point-min)
                                                           (- prompt-end 1)))
                                           (current-column)))
                                      0)
                                 (current-column)))))
        (guard (err (else
                     (cond
                      ((not (string=? "End of buffer"
                                      (error-message-string err)))
                       (raise err))
                      (else
                         ;; "Restore old position since `line-move-visual'
                         ;; moves point to the end of the line when it
                         ;; fails to go to the next line."
                         (goto-char old-point)
                         (next-history-element arg)
                         ;; "Reset `temporary-goal-column' because a
                         ;; correct value is not calculated when
                         ;; `next-line' above fails by bumping against the
                         ;; bottom of the minibuffer (bug#22544)."
                         (*temporary-goal-column* 0)
                         ;; "Restore the original goal column on the last
                         ;; line of possibly multi-line input."
                         (goto-char (point-max))
                         (when old-column
                           (if (= (line-number-at-pos) 1)
                               (move-to-column
                                (+ old-column
                                   (save-excursion
                                     (goto-char (max (point-min)
                                                     (- (minibuffer-prompt-end) 1)))
                                     (current-column))))
                               (move-to-column old-column)))))))
          (next-line arg))))

    (define-command (previous-line-or-history-element arg)
      ;; GNU Emacs's `previous-line-or-history-element' (`simple.el:3179'):
      ;; the same rule upwards, and the same fall to the history.
      ;;
      ;; The Elisp's "avoid moving point to the prompt" test -
      ;; `(< (point) (minibuffer-prompt-end))' - cannot be true here for
      ;; the reason `minibuffer-prompt-end' gives above: the prompt is not
      ;; in the buffer, so its end is `(point-min)' and no point is before
      ;; it. `previous-line' signals `beginning-of-buffer' at the top of
      ;; the minibuffer's text, which is the branch below.
      "Move cursor vertically up ARG lines, or to the previous history element.
When point moves over the top line of multi-line minibuffer, puts ARGth
previous element of the minibuffer history in the minibuffer."
      (interactive "^p")
      (let* ((arg (or arg 1))
             (old-point (point))
             (prompt-end (minibuffer-prompt-end))
             (old-column (if (and (eolp) (> (point) prompt-end))
                             #f
                             (if (= (line-number-at-pos) 1)
                                 (max (- (current-column)
                                         (save-excursion
                                           (goto-char (max (point-min)
                                                           (- prompt-end 1)))
                                           (current-column)))
                                      1)
                                 (current-column)))))
        (guard (err (else
                     (cond
                      ((not (string=? "Beginning of buffer"
                                      (error-message-string err)))
                       (raise err))
                      (else
                         (goto-char old-point)
                         (previous-history-element arg)
                         (*temporary-goal-column* 0)
                         (goto-char (point-max))
                         (when old-column
                           (if (= (line-number-at-pos) 1)
                               (move-to-column
                                (+ old-column
                                   (save-excursion
                                     (goto-char (max (point-min)
                                                     (- (minibuffer-prompt-end) 1)))
                                     (current-column))))
                               (move-to-column old-column)))))))
          (previous-line arg))))

    (define (minibuffer-local-bindings)
      ;; The keys GNU Emacs's `minibuffer-local-map' carries, as (KEY .
      ;; COMMAND) pairs. One list, because two maps are built from it:
      ;; the minibuffer's own, and the expression prompt's - see the note
      ;; on `read--expression-map' for why the second cannot inherit the
      ;; first.
      ;;
      ;; `<down>` and `<up>` are `next-line-or-history-element' and
      ;; `previous-line-or-history-element' (`bindings.el:1284`, `:1288`),
      ;; not `next-line`/`previous-line`: those two are global, and on a
      ;; one-line prompt they had no history to fall back on - `<down>`
      ;; signalled `End of buffer' and, before the minibuffer window was
      ;; selected, died in `vector-ref` instead.
      ;;--------------------------------------------------------------
      (list (cons (kbd "RET") exit-minibuffer)
            (cons (kbd "C-j") exit-minibuffer)
            (cons (kbd "C-g") abort-recursive-edit)
            (cons (kbd "M-p") previous-history-element)
            (cons (kbd "M-n") next-history-element)
            (cons (kbd "<next>") next-history-element)
            (cons (kbd "<prior>") previous-history-element)
            (cons (kbd "<down>") next-line-or-history-element)
            (cons (kbd "<up>") previous-line-or-history-element)))

    (define (minibuffer-map-from-bindings name bindings)
      ;; `(make-sparse-keymap NAME)' with each `(KEY . BINDING)' of
      ;; BINDINGS defined in it. GNU Emacs has no such function - a keymap
      ;; is filled with `define-key' - and this is that in a loop, because
      ;; the minibuffer's maps are each written as a table of bindings.
      ;;--------------------------------------------------------------
      (let ((map (km:keymap name)))
        (for-each (lambda (kv) (km:define-key map (car kv) (cdr kv))) bindings)
        map))

    (define (minibuffer-filename-completion-bindings)
      ;; `minibuffer-local-filename-completion-map''s own bindings. Named
      ;; rather than written twice, because `completion--map-for' below
      ;; needs a *fresh* map with the same bindings - it composes this map
      ;; over a different base each time, as Emacs's `make-composed-keymap'
      ;; does - and two copies of a binding table can drift apart.
      ;;--------------------------------------------------------------
      (list (cons (kbd "SPC") self-insert-command)))

    (define minibuffer-local-map
      ;; GNU Emacs's `minibuffer-local-map': the minibuffer's own bindings.
      ;; RET and C-j both leave the minibuffer, C-g abandons the command
      ;; that asked, and M-p/M-n walk the history.
      ;;
      ;; It holds *only* those. GNU Emacs's map is sparse and inherits
      ;; `global-map' because a lookup searches the local map and then the
      ;; global one, so the ordinary editing keys are found without being
      ;; copied in here - and copying them was wrong twice over: it made
      ;; the minibuffer's map a snapshot of whatever the global map held
      ;; when this library loaded, and it is what `LOOKUP-KEYMAP' in
      ;; `(schemacs keyboard)' now does per lookup instead.
      ;;--------------------------------------------------------------
      (minibuffer-map-from-bindings '*minibuffer-local-map*
                                    (minibuffer-local-bindings)))


    ;;----------------------------------------------------------------
    ;; Completion
    ;;
    ;; GNU Emacs's `try-completion' and `all-completions' over a
    ;; completion table, and the commands that use them. The table is a
    ;; procedure of one argument returning the candidates, which is one
    ;; of the forms Emacs's tables may take. Emacs lists candidates in a
    ;; *Completions* window; this editor has one window and no buffer
    ;; list yet, so they are shown in the echo area instead.
    ;;------------------------------------------------------------------

    (define *minibuffer-completion-table*
      ;; The table the minibuffer completes against: GNU Emacs's
      ;; `minibuffer-completion-table'.
      ;;--------------------------------------------------------------
      (make-parameter #f))

    (define *completion-extra-properties* (make-parameter '()))
    ;; ^ GNU Emacs's `completion-extra-properties` (`:2685`), a property
    ;; list the completion front-end binds around a completion job. A
    ;; parameter because `completion-at-point` binds it (`let` in the C).

    (define *completion-auto-select* (make-parameter #f))
    ;; ^ `completion-auto-select` is a defcustom in `simple.el` in
    ;; Emacs 31; this tree does not carry the file's completion half, so
    ;; the value lives here for `completion--in-region-1`'s use, with
    ;; Emacs's default nil.

    (define (completion--flush-all-sorted-completions . args)
      ;; GNU Emacs's `completion--flush-all-sorted-completions`
      ;; (`minibuffer.el:1833`): drop the cached all-sorted list. **The
      ;; cache itself is not carried** - nothing here cycles through
      ;; `completion-all-sorted-completions` - so this is the call site's
      ;; name with nothing to flush. A named gap, not an error.
      #f)

    (define (completion-candidates-message candidates)
      ;; How the candidates are shown when there is nothing to complete:
      ;; one long line in the echo area, where Emacs would open a
      ;; *Completions* window.
      ;;--------------------------------------------------------------
      (let loop ((rest candidates) (acc ""))
        (if (null? rest)
            acc
            (loop (cdr rest)
                  (string-append acc (if (string=? acc "") "" "  ") (car rest))))))

    (define-command (minibuffer-completion-help . args)
      ;; GNU Emacs's `minibuffer-completion-help': show what the text
      ;; could complete to. A command, because `?' is bound to it.
      ;;
      ;; The candidates go in a `*Completions*' window, which is what
      ;; Emacs does and what this used to fake with one long line in the
      ;; echo area - the comment that said "this editor has one window and
      ;; no buffer list yet" stopped being true when `display-buffer'
      ;; arrived.
      ;;
      ;; Showing the window must not take point out of the prompt, which
      ;; is why it is `completion-display-window' and not `pop-to-buffer':
      ;; the minibuffer is being read by a recursive edit, and the
      ;; completion commands act on it again as soon as this returns. The
      ;; window itself is Emacs's for the list: a *fresh* window, fitted
      ;; to the candidates (see `completion-display-window').
      ;;--------------------------------------------------------------
      "Show the possible completions of the text in the minibuffer."
      (interactive)
         (let* ((start (or (and (pair? args) (car args))
                           (minibuffer-prompt-end)))
                (end (or (and (pair? args) (pair? (cdr args)) (cadr args))
                         (point-max)))
                (typed (buffer-substring-no-properties start end))
                (candidates (completion-all-completions
                             typed (*minibuffer-completion-table*)
                             (*minibuffer-completion-predicate*)
                             (- (point) start))))
           (cond
            ((not candidates)
             (completion--message "No match"))
            (else
             ;; The answer is a dotted list whose last cdr is the base
             ;; size, so the candidates are what is before it - and the
             ;; base size is how much of TYPED they leave out, which for a
             ;; file name is its directory. Emacs records where that puts
             ;; the completion in the minibuffer as
             ;; `completion-base-position', a variable local to the
             ;; `*Completions*' buffer, `(list (+ start base-size) end)';
             ;; the minibuffer's text starts at 0 here, the prompt being
             ;; beside it rather than in it.
             (let* ((base-size (let loop ((rest candidates))
                                 (if (pair? rest) (loop (cdr rest)) (or rest 0))))
                    (all (let loop ((rest candidates) (acc '()))
                           (if (not (pair? rest))
                               (reverse acc)
                               (loop (cdr rest) (cons (car rest) acc)))))
                    (buffer (get-buffer-create "*Completions*")))
               ;; Emptying the list is the *caller's* work, which is
               ;; GNU Emacs's `temp-buffer-window-setup` (`window.el:91')
               ;; run by this command through `with-current-buffer-window`.
               ;; `display-completion-list` only appends - it goes to
               ;; `point-max` and inserts - so without this the list before
               ;; would still stand in front of the new one. The recorded
               ;; selection goes with it: the range it names would point
               ;; into the list being thrown away.
               (clear-completions-selection!)
               (with-current-buffer buffer
                 (set!buffer-local-keymap buffer completion-list-mode-map)
                 (set!buffer-read-only buffer #f)
                 (erase-buffer))
               (let* (;; the window comes *first*, so that the fill below
                      ;; reads the window's real width (the layout's column
                      ;; count is a function of it) - Emacs displays the
                      ;; buffer and then fills it, and so does this
                      (window (completion-display-window buffer))
                      (filled (display-completion-list
                               all (substring typed base-size (string-length typed))))
                      (window2 (completion-fit-window filled)))
                 ;; **Buffer positions, as Emacs's are.** The old value
                 ;; was an offset into the typed text (0-based);
                 ;; `choose-completion-string` replaces between them in
                 ;; the minibuffer *buffer*, which has the prompt in
                 ;; front of the text, so the prompt's end is the base.
                 (set-buffer-local-value!
                  filled 'completion-base-position
                  (list (+ start base-size) end))
                 ;; `temp-buffer-window-show` (`window.el:138`): the
                 ;; window shown becomes `minibuffer-scroll-window`, and
                 ;; its start is the beginning of the list - point in the
                 ;; buffer goes to `point-min` there too, which is the
                 ;; heading line, above the first candidate.
                 (set! minibuffer-scroll-window window2)
                 (with-current-buffer filled
                   (goto-char (point-min)))
                 ;; **The start is not written here.** `temp-buffer-window-show`
                 ;; (`window.el:138`) does `(goto-char (point-min))` in the
                 ;; buffer and then `display-buffer`; `set_window_buffer`
                 ;; gives the window that point and leaves its start to the
                 ;; redisplay. This port displays the buffer *before* filling
                 ;; it - the layout needs the window's width - so it puts the
                 ;; point back afterwards as Emacs's `goto-char` does. It used
                 ;; to call `set-window-start!` as well, which Emacs does not:
                 ;; that sets `w->force_start` (`window.c:1968`), and since
                 ;; only the *selected* window's start decision runs in this
                 ;; renderer the flag survived until the completions window's
                 ;; first `M-<down>`. The redisplay then kept the start and
                 ;; moved point into the middle of the list instead of
                 ;; scrolling to the selected candidate - measured: `M-<down>`
                 ;; landed on the help line, and the wrap never happened
                 ;; (`tools/pty-check.py`'s `completion-scroll`).
                 (set-window-point! window2 (point-min))
                 (record-buffer! filled)))))))

    (define minibuffer-scroll-window #f)
    ;; ^ GNU Emacs's `minibuffer-scroll-window` (`window.c:9274'): "Non-nil
    ;; means it is the window that C-M-v in minibuffer should scroll."
    ;; Its other reader is `completion--in-region-1`
    ;; (`minibuffer.el:1764`), which is what a repeated TAB uses, and
    ;; `temp-buffer-window-show` (`window.el:138`) sets it when the
    ;; `*Completions*` window is shown - which is
    ;; `minibuffer-completion-help` below. A plain variable and not a
    ;; parameter, per the tree's rule: Emacs `setq`s it and never
    ;; `let`-binds it.

    (define (completion--scroll-completions)
      ;; The repeated-TAB branch of GNU Emacs's `completion--in-region-1`
      ;; (`minibuffer.el:1761`): scroll the completions window one screen
      ;; down, and once the end of the list is in view go back to the
      ;; top; S-TAB is the mirror. The trailing newline the list may end
      ;; with is disregarded when asking whether the end is visible, as
      ;; the C does (bug#81630): otherwise a vertical list never counts
      ;; as fully shown.
      ;;--------------------------------------------------------------
      (let ((window minibuffer-scroll-window))
        (with-current-buffer (window-buffer window)
          (let* ((pm (point-max))
                 (pt (if (and (> pm (point-min))
                              (char=? (char-before pm) #\newline))
                         (- pm 1)
                         pm)))
            (cond
             ((equal? (*this-command-keys*) (kbd "<backtab>"))
              (if (pos-visible-in-window-p (point-min) window)
                  ;; If the beginning is in view, scroll up to the end.
                  (set-window-point! window pt)
                  ;; Else scroll down one screen.
                  (with-selected-window window (scroll-down-command #f))))
             (else
              (if (pos-visible-in-window-p pt window)
                  ;; If the end is in view, scroll up to the top.
                  (set-window-start! window (point-min))
                  ;; Else scroll down one screen.
                  (with-selected-window window (scroll-up-command #f)))))))))

    (define-command (minibuffer-complete)
      ;; GNU Emacs's `minibuffer-complete': complete as far as the text
      ;; can be, and say what the candidates are when it cannot be
      ;; completed any further.
      ;;
      ;; Emacs's is three lines that hand the work to
      ;; `completion-in-region', which is `completion--do-completion' -
      ;; and this is the same, for the same reason: every message and
      ;; every insertion comes from that one place, so the two cannot
      ;; disagree. They did: this command had a copy of the messages of
      ;; its own, and answered "Complete, but not unique" where the
      ;; shared code says "Sole completion" - so pressing TAB again on a
      ;; name that was already the only completion, which is exactly the
      ;; case `try-completion' answers `t' for, named the wrong thing.
      ;;
      ;; `completion--do-completion' takes the *text*, the table and the
      ;; predicate rather than the buffer boundaries `completion-in-region'
      ;; would give it, which is all this editor has of that function so
      ;; far - the region half of it is step G of COMPLETION-PLAN.txt.
      "Complete the text in the minibuffer as far as it can be (bound to TAB)."
      (interactive)
      (let* ((mb (*minibuffer*))
             (ed (and mb (minibuffer-editor mb)))
             (typed (or (minibuffer-contents) ""))
             (state (and ed (cons (buffer-chars-modified-tick ed)
                                  (buffer-pt ed))))
             (same? (and ed
                         (equal? state
                                 (buffer-local-value
                                  ed 'completion--attempt-state #f)))))
        ;; `completion--in-region-1` (`minibuffer.el:1749`): a completion
        ;; command that follows something else throws the recorded state
        ;; away, so the repeat is a property of the command and not of
        ;; the key - TAB after `?` completes rather than scrolls.
        (unless (eq? (*last-command*) 'completion-at-point)
          (set! minibuffer-scroll-window #f))
        (when ed
          (set-buffer-local-value! ed 'completion--attempt-state state))
        ;; "`this-command` is set to `completion-at-point`" (`:1745`), so
        ;; the next command sees the repeat.
        (*this-command* 'completion-at-point)
        (if (and same?
                 (window-live-p minibuffer-scroll-window)
                 (frame-visible-p (window-frame minibuffer-scroll-window)))
            (begin (completion--scroll-completions) #f)
            ;; Emacs passes the field's boundaries; the prompt is the
            ;; minibuffer buffer's first characters, so the field starts
            ;; at its end.
            (completion--do-completion (minibuffer-prompt-end) (point-max)
                                       #f #f))))

    (define (read-char-from-minibuffer prompt . rest)
      ;; GNU Emacs's `read-char-from-minibuffer': ask a question whose
      ;; answer is a single key, and return it - `y' or `n' alone
      ;; answers, with no RET. Emacs reads the key itself (`read-key');
      ;; here the key comes from the command loop's own read, so an event
      ;; a command pushed back reaches this question too, with the prompt
      ;; drawn in the echo area.
      ;; C-g abandons the whole command, and a key the question has no
      ;; meaning for (an arrow key, a frame resize) asks it again.
      ;;
      ;; **The prompt is a *message***, which is what `read-key' makes of
      ;; it: "A non-nil PROMPT means to show it as a message"
      ;; (`simple.el`), with `cursor-in-echo-area` bound so that the
      ;; cursor goes to the echo area rather than staying in the buffer
      ;; behind it. It used to be a synthetic echo area - a fresh buffer
      ;; plus `*echo-area-prompt*` - drawn by the renderer; the echo area
      ;; is a window now and draws the frame's own echo buffer, so a
      ;; message is what puts text there.
      ;;
      ;; `(read-char-from-minibuffer PROMPT &optional CHARS HISTORY)`:
      ;; with CHARS, a character not in it is ignored and the prompt
      ;; stays up - which is `read-char-choice`'s whole filter.
      ;;--------------------------------------------------------------
      (let ((frame (*current-frame*))
            (chars (and (pair? rest) (car rest))))
        (parameterize ((*cursor-in-echo-area* #t))
          (set!frame-message frame prompt)
          ;; `read-key` propertizes the prompt with the
          ;; `minibuffer-prompt` face; a Scheme string cannot carry
          ;; properties, so they go on the text in the buffer - which
          ;; is the echo buffer `set!frame-message` has just filled.
          (let ((echo (echo-area-message-buffer)))
            (when echo
              (with-current-buffer echo
                (put-text-property (point-min) (point-max)
                                   'face 'minibuffer-prompt echo)))
            (render! frame))
          (let loop ()
            ;; `read-key-event' answers the *key event* already: the
            ;; display's own form was normalised away at the read, so
            ;; nothing here knows which front end is running.
            (let ((key (read-key-event -1)))
              (cond
               ;; C-g abandons the whole command. A terminal sends the
               ;; byte, so the event is `(kbd "C-g")' - the same event a
               ;; window system's `g' keysym with the control modifier
               ;; becomes.
               ((eqv? key (event-convert-list '(control #\g))) (signal-quit))
               ;; a key the question names as one character answers it -
               ;; `y' and `n' and the rest. A character is an event
               ;; below every modifier bit and above the control range;
               ;; an arrow key, a frame resize and the control keys
               ;; (RET included, as it was before) ask again.
               ((and (integer? key) (< key char-alt) (>= key 32))
                (let ((ch (integer->char key)))
                  (if (or (not chars) (memv ch chars))
                      ch
                      (loop))))
               ;; an arrow key, a frame resize: asks again
               (else (loop))))))))

    (define (read-char-choice prompt chars)
      ;; GNU Emacs's `read-char-choice' (`subr.el:3760'): "Read and return
      ;; one of the characters in CHARS, prompting with PROMPT." It lives
      ;; here rather than in `subr.scm` because its reader is this
      ;; library's (`subr.scm` is below the minibuffer here).
      ;;--------------------------------------------------------------
      (unless (pair? chars)
        (error "Called `read-char-choice' without valid char choices"))
      (read-char-from-minibuffer prompt chars))

    (define (dired-query sym prompt . args)
      ;; GNU Emacs's `dired-query' (`dired-aux.el:1902'): "Format PROMPT
      ;; with ARGS, query user, and store the result in SYM. ..."
      ;;
      ;; **A named placement departure**: it is dired-aux.el's, but
      ;; `dired.el' itself calls it (`dired-unmark-all-files',
      ;; dired.el:5030) and dired-aux is *above* dired here - dired-aux
      ;; imports dired - so it lives in this library, below both, with
      ;; the other prompting function `read-char-choice' it stands on.
      ;; SYM is a *parameter* where Emacs holds a symbol and reads it
      ;; with `symbol-value' and writes it with `set': a Scheme binding
      ;; has no `symbol-value', so the caller passes the variable.
      ;;--------------------------------------------------------------
      (let ((char (sym)))
        (cond ((eqv? char #\!)
               #t)                      ; accept, and don't ask again
              ((memv char (list #\q (integer->char 27)))
               #f)                      ; skip, and don't ask again
              (else                     ; no previous answer - ask now
               (let ((prompt
                      (string-append
                       (apply format-message prompt args)
                       (if (*help-form*)
                           ;; `(help-key)` is `help.el`'s, and help.scm is
                           ;; above this library; its body is this one
                           ;; call (`help.el:58').
                           (format #f " [Type yn!q or ~a] "
                                   (key-description (vector help-char)))
                           " [Type y, n, q or !] "))))
                 (let ((char (read-char-choice
                              prompt
                              (list #\y #\space #\n (integer->char 127)
                                    #\! #\q (integer->char 27)))))
                   ;; The C's `(set sym (setq char ...))' stores the
                   ;; answer; a parameter's setter is a call, and its
                   ;; value is the old one, so the store is its own
                   ;; statement.
                   (sym char)
                   (if (memv char (list #\y #\space #\!)) #t #f)))))))

    (define *extended-command-history* (make<history> '()))
    ;; ^ GNU Emacs's `extended-command-history': the names `M-x' has
    ;; read, which `completing-read' offers as its history.

    (define (%command-candidate-names)
      ;; Every command name the table has, plus the autoload entries
      ;; `command.scm''s `%command-autoloads' names - Emacs's obarray
      ;; holds the autoload objects already, so `M-x' completes a
      ;; command before its file is loaded. A name in both lists is
      ;; offered once.
      ;;--------------------------------------------------------------
      (let loop ((rest (command-autoload-names)) (acc (map car (*command-table*))))
        (cond ((null? rest) acc)
              ((assoc (car rest) (*command-table*)) (loop (cdr rest) acc))
              (else (loop (cdr rest) (cons (car rest) acc))))))

    (define (command-completion-table string predicate action)
      ;; The command names STRING could complete to, asked the way the
      ;; table protocol asks: ACTION #f for the completion of STRING,
      ;; `#t' for the candidates, `(boundaries . SUFFIX)' for where in
      ;; STRING the completed text begins, and `lambda' for whether
      ;; STRING is one of them. A command name is a flat name with no
      ;; directory, so the boundary always begins at zero.
      ;;--------------------------------------------------------------
      (cond
       ((and (pair? action) (eq? (car action) 'boundaries))
        (cons 'boundaries (cons 0 #f)))
       ((eq? action 'lambda)
        (and (< 0 (string-length string))
             (if predicate
                 (predicate string)
                 ;; `test-completion' does not load a library whose
                 ;; command is merely autoloadable, so the test reads
                 ;; the entry names and not `command-record-named'.
                 (and (or (assoc string (*command-table*))
                          (member string (command-autoload-names)))
                      #t))))
       (else
        (let ((names (%command-candidate-names)))
          (if (eq? action #f)
              (try-completion string names predicate)
              (all-completions string names predicate))))))

    (define-command (execute-extended-command uarg)
      ;; Run the command whose name is typed, read with completion
      ;; against the command obarray. The command runs as a key would
      ;; have run it - `C-u M-x' carries the prefix argument to it -
      ;; with the command itself as `this-command', so that a run of
      ;; kills from M-x amalgamates like a run of the keys. Emacs
      ;; signals "No match" when the name read is not a command; this
      ;; port allows the reply and reports it after.
      "Run a command by name (bound to M-x)."
      (interactive "P")
      (let* ((name (completing-read "M-x " command-completion-table
                                    #f #f #f *extended-command-history* #f))
             ;; The lookup is `command-record-named', not a raw table
             ;; read: an autoloadable command's library is loaded here,
             ;; as Emacs's `command-execute' loads it for the symbol
             ;; `M-x' was given.
             (record (command-record-named name)))
        (if (not record)
            (error "No match")
            (begin
              (*this-command* (command-value-of record))
              (if (command-interactive-spec record)
                  (run-command record uarg)
                  (run-command record))))))

    (define-key *default-keymap* (kbd "M-x") execute-extended-command)

    (define yes-or-no-prompt "(yes or no) ")
    (set! yes-or-no-prompt yes-or-no-prompt)
    ;; ^ GNU Emacs's `yes-or-no-prompt' (`fns.c:6881'): "String to
    ;; append when `yes-or-no-p' asks a question. For best results this
    ;; should end in a space." A plain variable, as the C's DEFVAR is.

    (define yes-or-no-p-history (make<history> '()))
    ;; ^ The history `yes-or-no-p' records its answers in - the
    ;; `yes-or-no-p-history` symbol of `fns.c:6812`, which is a history
    ;; record here because this tree's histories are records.

    (define (yes-or-no-p prompt)
      ;; GNU Emacs's `yes-or-no-p' (`fns.c:3613'): "Ask user a yes-or-no
      ;; question. Return t if answer is yes, and nil if the answer is
      ;; no." The whole word, then RET: being fussier than `y-or-n-p' is
      ;; the point - the answer to a question about losing work should
      ;; take some effort to give.
      ;;
      ;; The C's rules: the prompt gets a space appended when it does not
      ;; end in a blank, and `yes-or-no-prompt' after that
      ;; (`(yes or no) '); an answer that is neither "yes" nor "no" says
      ;; "Please answer yes or no." and asks again. Not carried:
      ;; `use-short-answers`' `y-or-n-p` arm (`y-or-n-p` is above this
      ;; library) and the dialog-box arm (`x-popup-dialog`); `ding`,
      ;; `discard-input` and `sleep-for` are unported, so the pause is
      ;; `sit-for`'s.
      ;;--------------------------------------------------------------
      (let* ((n (string-length prompt))
             (full-prompt
              (string-append
               prompt
               (if (and (< 0 n) (not (char-whitespace? (string-ref prompt (- n 1)))))
                   " "
                   "")
               yes-or-no-prompt)))
        (let loop ()
          (let ((answer (string-downcase
                         (read-from-minibuffer full-prompt #f #f #f
                                               yes-or-no-p-history #f))))
            (cond
             ((string=? answer "yes") #t)
             ((string=? answer "no") #f)
             (else
              (message "Please answer yes or no.")
              (sit-for 2)
              (loop)))))))

    ;;----------------------------------------------------------------
    ;; The completion styles
    ;;
    ;; GNU Emacs's `completion-styles': a *list* of ways to complete,
    ;; tried in turn, and the first one that finds anything wins. That
    ;; is what makes `basic' (prefix) and `substring' both available
    ;; without either having to know about the other.

    (define-custom *completion-styles*
      ;; GNU Emacs's `completion-styles'. Emacs's default is
      ;; `(basic partial-completion emacs22)'; `partial-completion' is
      ;; the PCM pattern engine and `emacs22' is prefix completion on the
      ;; text before point, which for a minibuffer whose point is at the
      ;; end is what `basic' already is. The two styles this library has
      ;; are the first and the one most people reach for, so the default
      ;; is those.
      ;;--------------------------------------------------------------
       '(basic substring)
      "List of completion styles to use.
An element should be a symbol which is listed in
`completion-styles-alist'.

An element can also be a list of the form
(STYLE ((VARIABLE VALUE) ...))
STYLE must be a symbol listed in `completion-styles-alist', followed by
a `let'-style list of variable/value pairs.  VARIABLE will be bound to
VALUE (without evaluating it) while the style is handling completion.
This allows repeating the same style with different configurations.

Note that `completion-category-overrides' may override these
styles for specific categories, such as files, buffers, etc."
      :type '(repeat :tag "insert a new menu to add more styles" (single-or-list (choice :convert-widget completion--update-styles-options) (repeat :tag "Variable overrides" (group variable sexp)))) :version "31.1")

    ;; **The `completion--styles-type' converter needs two widget
    ;; functions, and `wid-edit' imports this library** - so they arrive
    ;; from above through these seams, which `wid-edit' installs (and
    ;; registers the converter) as it loads. Emacs needs neither: one
    ;; obarray makes `widget-put` and `widget-convert` reachable from
    ;; `minibuffer.el`.
    (define *widget-put-function* (make-parameter #f))
    (define *widget-convert-function* (make-parameter #f))

    (define (completion--update-styles-options widget)
      "Function to keep updated the options in `completion-category-overrides'."
      (let ((lst (map (lambda (x) (list 'const (car x)))
                      (completion-styles-alist))))
        ((*widget-put-function*) widget ':args
                                  (map (*widget-convert-function*) lst))
        widget))

    (define (completion-styles-alist)
      ;; GNU Emacs's `completion-styles-alist': each style as
      ;; `(NAME TRY-COMPLETION ALL-COMPLETIONS DESCRIPTION)'. Emacs
      ;; builds it once as a variable; it is built here each time because
      ;; the two procedures are defined below it.
      ;;--------------------------------------------------------------
      (list (list 'basic
                  completion-basic-try-completion
                  completion-basic-all-completions
                  "Completion of the prefix before point.")
            (list 'substring
                  completion-substring-try-completion
                  completion-substring-all-completions
                  "Completion of the string taken as a substring.")))

    (define (completion--some string table predicate point nth)
      ;; The `seq-some' of GNU Emacs's `completion--nth-completion': try
      ;; each style in turn and answer `(RESULT . STYLE)' for the first
      ;; that finds anything, or #f when none does.
      ;;
      ;; NTH picks which of a style's two functions to call - 1 for
      ;; `completion-try-completion', 2 for `completion-all-completions' -
      ;; which is how one list of styles serves both questions.
      ;;--------------------------------------------------------------
      (let loop ((rest (*completion-styles*)))
        (cond
         ((null? rest) #f)
         (else
          (let ((entry (assq (car rest) (completion-styles-alist))))
            (if (not entry)
                (error "Invalid completion style" (car rest))
                (let ((probe ((if (= nth 1) (cadr entry) (caddr entry))
                              string table predicate point)))
                  (if probe (cons probe (car rest)) (loop (cdr rest))))))))))

    (define (completion--nth-completion nth string table predicate point)
      ;; GNU Emacs's `completion--nth-completion': the answer from the
      ;; first style that finds anything. Emacs also lets a *table* be
      ;; quoted and unquoted around the styles and lets a style adjust
      ;; the completion metadata; neither has any meaning here yet.
      ;;--------------------------------------------------------------
      (let ((result-and-style (completion--some string table predicate point nth)))
        (and result-and-style (car result-and-style))))

    (define (completion-try-completion string table predicate point)
      ;; GNU Emacs's `completion-try-completion': what STRING can be
      ;; completed to. The answer is #f for nothing, #t for "STRING is
      ;; already the only completion", or `(NEWSTRING . NEWPOINT)' - a
      ;; *pair*, because a style may need to put point somewhere other
      ;; than the end of the new text.
      ;;--------------------------------------------------------------
      (completion--nth-completion 1 string table predicate point))

    (define (completion-all-completions string table predicate point)
      ;; GNU Emacs's `completion-all-completions': the candidates, with
      ;; the *base size* in the last cdr - the length of the text the
      ;; completion starts from, which is what tells a caller how much of
      ;; what was typed the completion replaces. `(cdr (last ANSWER))' is
      ;; how Emacs reads it back, so the answer is a dotted list.
      ;;--------------------------------------------------------------
      (completion--nth-completion 2 string table predicate point))

    (define (completion-boundaries string table predicate suffix)
      ;; GNU Emacs's `completion-boundaries': "Return the boundaries of
      ;; text on which COLLECTION will operate", as `(START . END)' -
      ;; START a position in STRING, END one in SUFFIX, the text after
      ;; point. A *function* table is asked with the action
      ;; `(boundaries . SUFFIX)' and may answer `(boundaries START . END)';
      ;; any other table, or any other answer, means the whole of both -
      ;; "for file names the result is the positions delimited by the
      ;; closest directory separators", which is `completion-file-name-table'
      ;; answering.
      ;;--------------------------------------------------------------
      (let ((boundaries (and (procedure? table)
                             (table string predicate (cons 'boundaries suffix)))))
        (let ((boundaries (and (pair? boundaries)
                               (eq? (car boundaries) 'boundaries)
                               (pair? (cdr boundaries))
                               (cdr boundaries))))
          (cons (or (and boundaries (car boundaries)) 0)
                (or (and boundaries (cdr boundaries)) (string-length suffix))))))

    (define (common-prefix strings)
      ;; The longest prefix every one of STRINGS begins with. This is not
      ;; an Emacs function: Emacs gets the same answer as a side effect of
      ;; merging the completed pattern (`completion-pcm--merge-try'), and
      ;; this is what stands in for that until the PCM engine is here.
      ;;--------------------------------------------------------------
      (let loop ((i 0))
        (if (and (< i (string-length (car strings)))
                 (let all ((rest (cdr strings)))
                   (cond
                    ((null? rest) #t)
                    ((and (< i (string-length (car rest)))
                          (char=? (string-ref (car rest) i)
                                  (string-ref (car strings) i)))
                     (all (cdr rest)))
                    (else #f))))
            (loop (+ 1 i))
            (substring (car strings) 0 i))))

    ;;----------------------------------------------------------------
    ;; The styles themselves

    (define (completion-basic-try-completion string table predicate point)
      ;; GNU Emacs's `completion-basic-try-completion': prefix completion.
      ;;
      ;; Emacs also completes the text *after* point here - the second half
      ;; of `basic', which is what makes completing "foo_bar" with point
      ;; after the underscore complete both halves. A minibuffer prompt has
      ;; point at the end and no afterpoint, so what is left is the C's
      ;; `try-completion', with point at the end of what it found.
      ;;--------------------------------------------------------------
      (let* ((beforepoint (substring string 0 point))
             (completion (try-completion beforepoint table predicate)))
        (if (not (string? completion))
            completion
            (cons completion (string-length completion)))))

    (define (completion-basic-all-completions string table predicate point)
      ;; GNU Emacs's `completion-basic-all-completions`: the prefix
      ;; matches, with the *base size* in the last cdr - the START of the
      ;; table's boundaries, which is how much of STRING the candidates
      ;; leave out (a file name's directory). Emacs gets the candidates
      ;; through `completion-pcm--all-completions', which for a pattern
      ;; with no wildcards is `all-completions' on the whole text.
      ;;--------------------------------------------------------------
      (let* ((beforepoint (substring string 0 point))
             (afterpoint (substring string point))
             (bounds (completion-boundaries beforepoint table predicate afterpoint))
             (all (all-completions beforepoint table predicate)))
        (if (null? all)
            #f
            (append all (car bounds)))))

    (define (completion-substring-candidates string pattern table predicate)
      ;; The candidates PATTERN appears in *anywhere*: what the `substring'
      ;; style means by completing. PATTERN is the part of STRING after
      ;; the table's boundary - the file name without its directory - and
      ;; the table is asked about STRING whole, as Emacs's
      ;; `completion-substring--all-completions' asks it. Emacs gets
      ;; there through its PCM pattern engine, which is a general glob
      ;; matcher shared with `partial-completion' and `flex'; the meaning
      ;; is this, and this is what it is built on when that engine arrives.
      ;;--------------------------------------------------------------
      (let loop ((rest (if (procedure? table)
                           (table string predicate #t)
                           table))
                 (acc '()))
        (cond
         ((not (pair? rest)) (reverse acc))
         (else
          (let ((candidate (if (pair? (car rest)) (car (car rest)) (car rest))))
            (cond
             ((not (string? candidate))
              (loop (cdr rest) acc))
             ((not (or (not predicate) (predicate candidate)))
              (loop (cdr rest) acc))
             ((substring? pattern candidate)
              (loop (cdr rest) (cons candidate acc)))
             (else (loop (cdr rest) acc))))))))

    (define (substring? needle haystack)
      ;; Whether NEEDLE occurs anywhere in HAYSTACK - the test the
      ;; `substring' style is named for.
      ;;--------------------------------------------------------------
      (let ((n (string-length needle))
            (h (string-length haystack)))
        (let loop ((i 0))
          (cond ((> (+ i n) h) #f)
                ((string=? needle (substring haystack i (+ i n))) #t)
                (else (loop (+ 1 i)))))))

    (define (completion-substring-all-completions string table predicate point)
      ;; GNU Emacs's `completion-substring-all-completions': the matches
      ;; of the text after the boundary, with the base size in the last
      ;; cdr as `completion-basic-all-completions' has it.
      ;;--------------------------------------------------------------
      (let* ((beforepoint (substring string 0 point))
             (afterpoint (substring string point))
             (bounds (completion-boundaries beforepoint table predicate afterpoint))
             (pattern (substring beforepoint (car bounds) (string-length beforepoint)))
             (all (completion-substring-candidates beforepoint pattern table predicate)))
        (if (null? all)
            #f
            (append all (car bounds)))))

    (define (completion-substring-try-completion string table predicate point)
      ;; GNU Emacs's `completion-substring-try-completion'.
      ;;
      ;; A substring match is not a *prefix* of what was typed, so the
      ;; answer is the match itself rather than a longer version of the
      ;; input: completing "oo" against `("foo")' gives "foo" and point 3,
      ;; where prefix completion would give nothing at all. Emacs merges
      ;; the pattern to get there; with several matches it answers the
      ;; longest prefix they agree on, which is what a caller does with
      ;; it anyway.
      ;;--------------------------------------------------------------
      ;;
      ;; The answer carries the text before the boundary - the directory
      ;; of a file name - in front, which is what
      ;; `completion-pcm--merge-try' does with its PREFIX.
      (let* ((beforepoint (substring string 0 point))
             (afterpoint (substring string point))
             (bounds (completion-boundaries beforepoint table predicate afterpoint))
             (prefix (substring beforepoint 0 (car bounds)))
             (pattern (substring beforepoint (car bounds) (string-length beforepoint)))
             (all (completion-substring-candidates beforepoint pattern table predicate)))
        (cond
         ((null? all) #f)
         ((and (null? (cdr all)) (string=? (car all) pattern)) #t)
         (else
          (let ((merged (string-append prefix
                                       (if (null? (cdr all))
                                           (car all)
                                           (common-prefix all)))))
            (cons merged (string-length merged)))))))
    ;;----------------------------------------------------------------
    ;; Doing a completion, and what RET does about it

    (define *minibuffer-completion-predicate*
      ;; GNU Emacs's `minibuffer-completion-predicate': the filter the
      ;; completion commands pass to the table. `completing-read' binds it
      ;; from its PREDICATE argument.
      ;;--------------------------------------------------------------
      (make-parameter #f))

    (define *minibuffer-completion-confirm*
      ;; GNU Emacs's `minibuffer-completion-confirm' (`minibuf.c:2630'):
      ;; "Whether to demand confirmation of completion before exiting
      ;; minibuffer.
      ;;
      ;; If nil, confirmation is not required.
      ;; If the value is `confirm', the user may exit with an input that is
      ;;  not a valid completion alternative, but Emacs asks for
      ;;  confirmation.
      ;; If the value is `confirm-after-completion', the user may exit with
      ;;  an input that is not a valid completion alternative, but Emacs
      ;;  asks for confirmation if the user submitted the input right after
      ;;  any of the completion commands listed in
      ;;  `minibuffer-confirm-exit-commands'."
      ;;
      ;; Note the shape: nil is *not* the same as any other value, and
      ;; `confirm' is not the same as `confirm-after-completion' - which
      ;; is why it was wrong as `#t'/`#f'. Emacs's `completing-read' binds
      ;; it from REQUIRE-MATCH, and `completion--complete-and-exit' reads
      ;; all four possibilities (including a predicate, which nothing here
      ;; passes yet).
      ;;--------------------------------------------------------------
      (make-parameter #f))

    (define-custom *completion-auto-help*
      ;; GNU Emacs's `completion-auto-help': whether a completion that
      ;; cannot go further shows the candidates on its own, and it is
      ;; true by default, as Emacs's is.
      ;;
      ;; Emacs's may also be the symbols `lazy', `always' and `visible',
      ;; which change *when* the list appears; only the boolean is
      ;; implemented here, so `lazy' - the second TAB rather than the
      ;; first - is not among them.
      ;;--------------------------------------------------------------
       #t
      "Non-nil means automatically provide help for invalid completion input.
If the value is t, the *Completions* buffer is displayed whenever completion
is requested but cannot be done.
If the value is `lazy', the *Completions* buffer is only displayed after
the second failed attempt to complete.
If the value is `always', the *Completions* buffer is always shown
after a completion attempt, and the list of completions is updated if
already visible.
If the value is `visible', the *Completions* buffer is displayed
whenever completion is requested but cannot be done for the first time,
but remains visible thereafter, and the list of completions in it is
updated for subsequent attempts to complete."
      :type '(choice (const :tag "Don't show" nil) (const :tag "Show only when cannot complete" t) (const :tag "Show after second failed completion attempt" lazy) (const :tag "Leave visible after first failed completion" visible) (const :tag "Always visible" always)))

    (define (minibuffer--bitset modified completions exact)
      ;; GNU Emacs's `minibuffer--bitset': what a completion did, as three
      ;; bits - M (the text was *modified*), C (there were completions at
      ;; all) and E (what is there now is an *exact* match).
      ;;
      ;; 001 was already an exact and unique completion
      ;; 011 was already an exact completion
      ;; 110 some completion happened, but is not exact
      ;; 111 completed to an exact completion
      ;; 000 (and 010) nothing to do
      ;;--------------------------------------------------------------
      (logior (if modified 4 0) (if completions 2 0) (if exact 1 0)))

    (define (completion--replace beg end newtext)
      ;; GNU Emacs's `completion--replace' (`minibuffer.el:1464'):
      ;; "Replace the buffer text between BEG and END with NEWTEXT.
      ;; Moves point to the end of the new text." It acts on the current
      ;; buffer, which for a minibuffer completion is the minibuffer's
      ;; own (`simple.el:10708`'s `choose-completion-string` sets it
      ;; there before calling the insert function).
      ;;
      ;; The properties on NEWTEXT include the
      ;; `completions-first-difference` face, which is not wanted upon
      ;; insertion; Emacs copies the string and strips them.
      ;; `minibuffer-allow-text-properties` is not carried, so that is
      ;; always the answer, and the copy is only needed because a Scheme
      ;; string here is immutable anyway. Emacs replaces with
      ;; `replace-region-contents` - which keeps markers pointing into
      ;; the replaced text - and this tree's minibuffer text carries no
      ;; markers of its own, so `delete-region` and `insert` are the
      ;; same change.
      ;;--------------------------------------------------------------
      (delete-region beg end)
      (goto-char beg)
      (insert newtext)
      (goto-char (+ beg (string-length newtext))))

    (define (completion--do-completion beg end . rest)
      ;; GNU Emacs's `(completion--do-completion BEG END &optional
      ;; TRY-COMPLETION-FUNCTION EXPECT-EXACT)' (`minibuffer.el:1593'):
      ;; the field is BEG..END *in the current buffer*, and the text,
      ;; PONT and the table are read here. **A region completion in a
      ;; normal buffer and a minibuffer completion are the same call**;
      ;; this used to take (STRING TABLE PREDICATE POINT), which is why
      ;; `completion-in-region` could not be written.
      (let* ((try-function (and (pair? rest) (car rest)))
             (expect-exact (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (table (*minibuffer-completion-table*))
             (predicate (*minibuffer-completion-predicate*))
             (string (buffer-substring-no-properties beg end))
             (point (- (point) beg)))
      ;; GNU Emacs's `completion--do-completion': complete STRING, put the
      ;; result in the minibuffer, and answer the bitset saying what
      ;; happened.
      ;;
      ;; The two messages it can leave are Emacs's, and they are what the
      ;; user sees when TAB does not simply fill the rest in:
      ;; "Complete, but not unique" when what is there now is a valid
      ;; completion that others also match, and the list of candidates
      ;; when it is not a valid completion at all.
      ;;
      ;; EXPECT-EXACT is Emacs's ("there is no need to tell the user when
      ;; the buffer's text is already an exact match") and is what this
      ;; command's own caller - `completion-complete-and-exit', via RET -
      ;; passes: RET is not TAB, so "Sole completion" and "Complete, but
      ;; not unique" are not news to someone who has just pressed it.
      ;;
      ;; Not ported: the `completion-cycle-threshold' cycling and the
      ;; metadata (`completion--field-metadata').
      ;;--------------------------------------------------------------
      (let ((comp ((or try-function completion-try-completion)
                   string table predicate point)))
        (cond
         ((not comp)
          (completion--message "No match")
          (minibuffer--bitset #f #f #f))
         ((eq? comp #t)
          (unless expect-exact
            (completion--message "Sole completion"))
          (minibuffer--bitset #f #f #t))
         (else
          (let* ((completion (car comp))
                 ;; "completed" excludes a change of *case* alone, which
                 ;; is rewritten in the buffer but is not a completion.
                 (completed (not (string-ci=? completion string)))
                 (unchanged (string=? completion string))
                 (exact (test-completion completion table predicate)))
            (unless unchanged
              (completion--replace beg end completion))
            ;; Which of the three things happened decides what is said,
            ;; and the order of the three is Emacs's - and it is the
            ;; order that matters most, because the first case covers
            ;; most TAB presses:
            ;;
            ;;   * a completion *happened*: take any stale candidates
            ;;     window away and say nothing at all. Nothing here is
            ;;     wrong - the text was completed as far as it goes.
            ;;   * nothing was completed and what is there is not a
            ;;     valid completion: show the candidates (or say so, if
            ;;     `completion-auto-help' is off).
            ;;   * nothing was completed and what is there *is* a
            ;;     valid completion: "Complete, but not unique" - the
            ;;     text will do, but it is not the only candidate.
            ;;
            ;; Saying "Complete, but not unique" in the first case
            ;; instead is what made TAB on a name that completes in full
            ;; look like a failure.
            (cond
             (completed (minibuffer-hide-completions))
             ((not exact)
              (if (*completion-auto-help*)
                  (minibuffer-completion-help beg end)
                  (completion--message "Next char not unique")))
             (else
              ;; If the last exact completion and this one were the
              ;; same, it means we've already given a "Complete, but
              ;; not unique" message and the user's hit TAB again, so
              ;; now the candidates are shown as well - Emacs's
              ;; `(when (and (eq this-command last-command)
              ;;                 completion-auto-help) ...)', the
              ;; second TAB on a directory with nothing typed after it.
              (when (and (eq? (*this-command*) (*last-command*))
                         (*completion-auto-help*))
                (minibuffer-completion-help beg end))
              (unless expect-exact
                (completion--message "Complete, but not unique"))))
            (minibuffer--bitset completed #t exact)))))))

      ;; GNU Emacs's `minibuffer-complete-and-exit' (RET in a
      ;; `require-match' minibuffer): leave if what is typed is a valid
      ;; completion, and otherwise complete it and say why it did not.
      ;;
      ;; **The decision is Emacs 31's, across its three functions**:
      ;; `minibuffer-complete-and-exit' (`:2087'),
      ;; `completion-complete-and-exit' (`:2113') and
      ;; `completion--complete-and-exit' (`:2128'). Emacs's is not a
      ;; dispatch on the bitset of one completion; it is a chain of
      ;; conditions tried *before* anything is completed at all, and the
      ;; difference is visible in what the user gets:
      ;;
      ;;   * an *empty* answer exits at once (`(= beg end)' - "Allow user
      ;;     to specify null string"), and `read_minibuf' answers with the
      ;;     default. Ours used to show the candidates instead;
      ;;   * an answer `test-completion' accepts exits - with the case
      ;;     fixed up when completion ignores it;
      ;;   * an answer it *rejects* still exits when confirmation was
      ;;     asked for, which for `confirm-after-completion' means "unless
      ;;     the command just before this RET was TAB". Ours refused, so a
      ;;     name typed out in full and RET'd once could not create a
      ;;     buffer, and `C-x b fresh RET' answered "[No match]";
      ;;   * and only then is anything completed, and the bitset decides.
      ;;
      ;; That last rule is why `minibuffer-completion-confirm' has to hold
      ;; the SYMBOL and not a boolean, which is what this tree had: with
      ;; only `#t' there is no way to tell `confirm' from
      ;; `confirm-after-completion', and `completing-read' now binds it
      ;; from REQUIRE-MATCH with Emacs's own line.
      ;;--------------------------------------------------------------
    (define (completion--complete-and-exit beg end exit-function
                                           completion-function)
      ;; GNU Emacs's `completion--complete-and-exit' (`:2128'): "Exit from
      ;; `require-match' minibuffer. COMPLETION-FUNCTION is called if the
      ;; current buffer's content does not appear to be a match."
      ;;
      ;; BEG and END address the completion *field*. For the minibuffer
      ;; they are the prompt's end and `point-max`; a region completion
      ;; in a normal buffer passes its own.
      ;;--------------------------------------------------------------
      ;; "a number or a marker": Emacs's arithmetic coerces a marker in
      ;; every test below (`CHECK_FIXNUM_COERCE_MARKER'), and crm's
      ;; `crm-complete-and-exit` hands END as a marker (`(copy-marker end
      ;; t)`). Scheme's `=` refuses it.
      (let ((beg (if (markerp beg) (marker-position beg) beg))
            (end (if (markerp end) (marker-position end) end)))
      (let ((string (buffer-substring-no-properties beg end)))
      (cond
       ;; Allow user to specify null string
       ((= beg end) (exit-function))
       ;; The CONFIRM argument is a predicate.
       ((procedure? (*minibuffer-completion-confirm*))
        (if ((*minibuffer-completion-confirm*) string)
            (exit-function)
            ;; Emacs rings the bell here first (`ding', keyboard.c's,
            ;; which is not ported - there is no bell in this tree).
            (completion--message "No match")))
       ;; See if we have a completion from the table.
       ((test-completion string (*minibuffer-completion-table*)
                         (*minibuffer-completion-predicate*))
        ;; "Fixup case of the field, if necessary."
        (when (*completion-ignore-case*)
          (let ((compl (try-completion string (*minibuffer-completion-table*)
                                       (*minibuffer-completion-predicate*))))
            (when (and (string? compl)
                       (not (string=? string compl))
                       ;; "If it weren't for this piece of paranoia, I'd
                       ;; replace the whole thing with a call to
                       ;; do-completion."
                       (= (string-length string) (string-length compl)))
              (completion--replace beg end
                                   compl))))
        (exit-function))
       ;; The user is permitted to exit with an input that's rejected by
       ;; test-completion, after confirming her choice.
       ((memq (*minibuffer-completion-confirm*) '(confirm confirm-after-completion))
        (if (or (eq? (*last-command*) (*this-command*))
                ;; For `confirm-after-completion' we only ask for
                ;; confirmation if trying to exit immediately after typing
                ;; TAB (this catches most minibuffer typos).
                (and (eq? (*minibuffer-completion-confirm*) 'confirm-after-completion)
                     (not (memq (*last-command*) minibuffer-confirm-exit-commands))))
            (exit-function)
            ;; Emacs's `if' takes a *body* - several forms - for its else
            ;; branch, which Scheme's does not; the two go in a `begin',
            ;; and its answer (#f, Emacs's nil) is what the caller's
            ;; `cond' falls through on.
            (begin (minibuffer-message "Confirm")
                   #f)))
       (else (completion-function))))))

    (define (completion-complete-and-exit beg end exit-function)


      ;; GNU Emacs's `completion-complete-and-exit' (`:2113'): complete
      ;; the field, and let the bitset of that completion decide. The
      ;; `condition-case'-to-1 is Emacs's, and it is not a formality - an
      ;; error out of `completion--do-completion' reads as an exact and
      ;; unique match (bit 1), so a table that raises is exited rather
      ;; than swallowed.
      ;;--------------------------------------------------------------
      (completion--complete-and-exit
       beg end exit-function
       (lambda ()
         (let ((bits (guard (e (else 1))
                       (completion--do-completion beg end #f #t))))
           (cond
            ((or (= bits 1) (= bits 3)) (exit-function))
            ((= bits 7)
             (if (not (*minibuffer-completion-confirm*))
                 (exit-function)
                 (begin (minibuffer-message "Confirm")
                        #f)))
            (else #f))))))

    (define-command (minibuffer-complete-and-exit no-exit)
      ;; A candidate chosen with M-<down> is taken before anything
      ;; else is tried, which is GNU Emacs's
      ;; `(when (completion--selected-candidate)
      ;;    (minibuffer-choose-completion t t))' at the head of its
      ;; `minibuffer-complete-and-exit'. NO-EXIT is its prefix argument
      ;; ("insert the selected completion, but do not leave").
      "Exit the minibuffer, if what is typed is a valid completion."
      (interactive (list (current-prefix-arg)))
      (when (completion--selected-candidate)
        (minibuffer-choose-completion #t #t))
      (unless no-exit
        (completion-complete-and-exit (minibuffer-prompt-end) (point-max)
                                      exit-minibuffer)))

    (define (completion--try-word-completion string table predicate point)
      ;; GNU Emacs's `completion--try-word-completion': complete the text
      ;; and then a space, then a hyphen - so that completing a word in a
      ;; sentence moves on to the next one. It is what SPC does in a
      ;; completing minibuffer.
      ;;--------------------------------------------------------------
      (let loop ((suffixes '(" " "-")))
        (cond
         ((null? suffixes)
          (completion-try-completion string table predicate point))
         (else
          (let ((candidate (completion-try-completion
                            (string-append string (car suffixes))
                            table predicate
                            (+ point (string-length (car suffixes))))))
            (cond
             ((and (pair? candidate) (string=? (car candidate)
                                               (string-append string (car suffixes))))
              candidate)
             (else (loop (cdr suffixes)))))))))

      ;; GNU Emacs's `minibuffer-complete-word' (SPC): complete at most a
      ;; single word.
      ;;--------------------------------------------------------------
    (define-command (minibuffer-complete-word)
      "Complete the minibuffer contents at most a single word.
After one word is completed as much as possible, a space or hyphen
is added, provided that matches some possible completion.
Return nil if there are no valid completions, else t."
      (interactive)
      ;; `minibuffer.el:2277' - the C's whole body.
      ;;--------------------------------------------------------------
      (completion-in-region--single-word (minibuffer-prompt-end)
                                         (point-max)))

    (define (completion-in-region--single-word beg end)
      ;; `minibuffer.el:2286'.
      ;;--------------------------------------------------------------
      (let ((bits (completion--do-completion beg end
                                             completion--try-word-completion
                                             #f)))
        (if (= bits 0) #f #t)))

    ;;----------------------------------------------------------------
    ;; `completion-in-region' - `minibuffer.el:3125'-`:3410'
    ;;
    ;; The half of completion that acts on a *region* of any buffer,
    ;; which is what `completion-at-point-functions', crm's element
    ;; completion and wid-edit's `widget-complete' use. `completion--
    ;; do-completion` above is region-based now (`minibuffer.el:1593`),
    ;; so this is the driver around it rather than a second engine.
    ;;----------------------------------------------------------------

    (define *completion-in-region-functions* (make-parameter '()))
    ;; ^ Emacs's obsolete wrapper hook `completion-in-region-functions`;
    ;; carried so the variable exists, and nothing wraps through it (the
    ;; `with-wrapper-hook' machinery is not ported).

    (define *completion-in-region-function* (make-parameter #f))
    ;; ^ GNU Emacs's `completion-in-region-function` (`:3131`): "Function
    ;; to perform the job of `completion-in-region`. The function is
    ;; called with 4 arguments: START END COLLECTION PREDICATE." A
    ;; parameter because callers `let`-bind it. Its default,
    ;; `completion--in-region`, is installed at the end of this block,
    ;; after its definition.

    (define *completion-in-region--data* (make-parameter #f))
    ;; ^ Emacs's `completion-in-region--data` (`:3137`): (START-MARKER
    ;; END-MARKER COLLECTION PREDICATE) while the mode is on.

    (define *completion-in-region-mode-predicate* (make-parameter #f))
    ;; ^ Emacs's `completion-in-region-mode-predicate`.

    (define *completion-in-region-mode--predicate* (make-parameter #f))
    ;; ^ Emacs's `completion-in-region-mode--predicate`: the copy the
    ;; mode keeps for its post-command hook.

    (define (%completion-position position)
      ;; A completion position may be a *marker*: `completion-at-point`
      ;; passes START as one (`minibuffer.el:3340`), and Emacs's `<=`,
      ;; `substring` and the region functions coerce it
      ;; (`CHECK_FIXNUM_COERCE_MARKER`). Scheme's `<` does not, so the
      ;; two public entries below coerce first.
      ;;--------------------------------------------------------------
      (if (markerp position) (marker-position position) position))

    (define (completion-in-region start end collection . rest)
      "Complete the text between START and END using COLLECTION.
Point needs to be somewhere between START and END.
PREDICATE (a function called with no arguments) says when to exit.
This calls the function that `completion-in-region-function' specifies
\(passing the same four arguments that it received) to do the work,
and returns whatever it does.  The return value should be nil
if there was no valid completion, else t."
      ;; `minibuffer.el:3150'.
      ;;--------------------------------------------------------------
      (let* ((predicate (if (pair? rest) (car rest) #f))
             (start (%completion-position start))
             (end (%completion-position end)))
        (unless (<= start (point) end)
          (error "Assertion failed: (<= start (point) end)"))
        (funcall (*completion-in-region-function*)
                 start end collection predicate)))

    (define (completion--in-region start end collection . rest)
      "Default function to use for `completion-in-region-function'.
Its arguments and return value are as specified for `completion-in-region'."
      ;; `minibuffer.el:3168'. The obsolete wrapper hook has nothing
      ;; wrapped through it here.
      ;;--------------------------------------------------------------
      (let* ((predicate (if (pair? rest) (car rest) #f))
             (start (%completion-position start))
             (end (%completion-position end)))
        (parameterize ((*minibuffer-completion-table* collection)
                       (*minibuffer-completion-predicate* predicate))
          (when (*completion-in-region-mode-predicate*)
            (*completion-in-region--data*
             (list (if (markerp start) start (copy-marker start))
                   (copy-marker end #t) collection predicate))
            (completion-in-region-mode 1))
          (completion--in-region-1 start end))))

    (*completion-in-region-function* completion--in-region)
    ;; ^ `minibuffer.el:3131`'s defvar default, installed after both
    ;; definitions exist (a Scheme library compiles in order).

    (define completion-in-region-mode-map
      ;; `(defvar-keymap completion-in-region-mode-map ...)`
      ;; (`minibuffer.el:3197`). **Departure**: Emacs's RET is a
      ;; `menu-item` whose `:filter` answers the command only when a
      ;; candidate is selected; this tree's lookup has no filter arm, so
      ;; RET is left out and M-RET (`minibuffer-choose-completion`) is
      ;; the way to take the selection. `completion-help-at-point` is
      ;; carried below.
      (let ((map (make-sparse-keymap)))
        (define-key map (kbd "M-?") 'completion-help-at-point)
        (define-key map (kbd "TAB") 'completion-at-point)
        (define-key map (kbd "M-<up>") 'minibuffer-previous-completion)
        (define-key map (kbd "M-<down>") 'minibuffer-next-completion)
        (define-key map (kbd "M-RET") 'minibuffer-choose-completion)
        map))

    (define (completion-in-region--postch)
      ;; `minibuffer.el:3207': leave the completion state when point
      ;; leaves the completed field or the field's predicate says so.
      ;; `unread-command-events` is a parameter here.
      (or (*unread-command-events*)
          (let ((data (*completion-in-region--data*)))
            (and data
                 (eq? (marker-buffer (nth 0 data)) (current-buffer))
                 (>= (point) (nth 0 data))
                 (<= (point)
                     (save-excursion
                       (goto-char (nth 1 data))
                       (line-end-position)))
                 (let ((pred (*completion-in-region-mode--predicate*)))
                   (and pred (pred)))))
          (completion-in-region-mode -1)))

    (define-minor-mode completion-in-region-mode
      "Transient minor mode used during `completion-in-region'."
      :global #t :group 'minibuffer
      :variable
      (lambda () (default-value 'completion-in-region-mode))
      (lambda (v) (set-default 'completion-in-region-mode v))
      (begin
      (remove-hook *post-command-hook* completion-in-region--postch)
      (*minor-mode-overriding-map-alist*
       (let loop ((rest (*minor-mode-overriding-map-alist*)) (acc '()))
         (cond ((null? rest) (reverse acc))
               ((eq? (caar rest) 'completion-in-region-mode)
                (loop (cdr rest) acc))
               (else (loop (cdr rest) (cons (car rest) acc))))))
      (if (not (default-value 'completion-in-region-mode))
          (begin
            (*completion-in-region--data* #f)
            (unless (equal? "*Completions*"
                            (buffer-name (window-buffer (selected-window))))
              (minibuffer-hide-completions)))
          (begin
          (unless (*completion-in-region-mode-predicate*)
            (error "Assertion failed: completion-in-region-mode-predicate"))
          (*completion-in-region-mode--predicate*
           (*completion-in-region-mode-predicate*))
          (set-buffer-local-value! (current-buffer)
                                   'minibuffer-completion-auto-choose
                                   #f)
          (add-hook *post-command-hook* completion-in-region--postch)
          (*minor-mode-overriding-map-alist*
           (cons (cons 'completion-in-region-mode
                       completion-in-region-mode-map)
                 (*minor-mode-overriding-map-alist*)))))))

    (define *completion-at-point-functions* (make-parameter '()))
    ;; ^ GNU Emacs's `completion-at-point-functions` (`:3260`), a
    ;; "special hook". Emacs's default names an autoloaded `tags'
    ;; function; nothing here provides one, and a default that raises
    ;; would break every buffer, so the list starts empty.

    (define *completion--capf-misbehave-funs* (make-parameter '()))
    (define *completion--capf-safe-funs* (make-parameter '()))

    (define (completion--capf-wrapper fun which)
      ;; `minibuffer.el:3290'. The `autoload`/`elisp-completion-at-point`
      ;; distinctions are the C's; this tree has no function obarray, so
      ;; a function *value* is a procedure.
      ;;--------------------------------------------------------------
      (if (cond ((eq? which 'all) #t)
                ((eq? which 'safe) (memq fun (*completion--capf-safe-funs*)))
                (else (not (memq fun (*completion--capf-misbehave-funs*)))))
          (let ((res (fun)))
            (cond
             ((and (pair? res) (not (procedure? res)))
              (unless (memq fun (*completion--capf-safe-funs*))
                (*completion--capf-safe-funs*
                 (cons fun (*completion--capf-safe-funs*))))
              (and (eq? 'no
                        (plist-get (nthcdr 3 res) ':exclusive))
                   (not (try-completion
                         (buffer-substring-no-properties (car res) (point))
                         (nth 2 res)
                         (plist-get (nthcdr 3 res) ':predicate)))
                   (set! res #f)))
             ((not (or (list? res) (procedure? res)))
              (unless (memq fun (*completion--capf-misbehave-funs*))
                (message "Completion function ~s uses a deprecated calling convention" fun)
                (*completion--capf-misbehave-funs*
                 (cons fun (*completion--capf-misbehave-funs*))))))
            (if res (cons fun res)))))

    (define-command (completion-at-point)
      "Perform completion on the text around point.
The completion method is determined by `completion-at-point-functions'."
      ;; `minibuffer.el:3344'.
      ;;--------------------------------------------------------------
      (interactive)
      (let ((res (run-hook-wrapped *completion-at-point-functions*
                                   completion--capf-wrapper 'all)))
        (cond
         ((and (pair? res) (pair? (cdr res)) (procedure? (cdr res)))
          (funcall (cdr res)))
         ((and (pair? res) (pair? (cdr res)) (pair? (cdr res)))
          (let* ((hookfun (car res))
                 (spec (cdr res))
                 (start (nth 0 spec))
                 (end (nth 1 spec))
                 (collection (nth 2 spec))
                 (plist (nthcdr 3 spec)))
            (unless (markerp start) (set! start (copy-marker start)))
            (parameterize ((*completion-extra-properties* plist)
                           (*completion-in-region-mode-predicate*
                            (lambda ()
                              ;; "We're still in the same completion field."
                              (let ((newstart (car-safe (funcall hookfun))))
                                (and newstart (= newstart start))))))
              (completion-in-region start end collection
                                    (plist-get plist ':predicate)))))
         (else
          (when (pair? res)
            (message "Warning: ~s failed to return valid completion data!"
                     (car res)))
          (cdr res)))))

    (define-command (completion-help-at-point . rest)
      "Display the completions on the text around point.
The completion method is determined by `completion-at-point-functions'."
      ;; `minibuffer.el:3369'.
      ;;--------------------------------------------------------------
      (let ((only-if-eager (and (pair? rest) (car rest))))
        (let ((res (run-hook-wrapped *completion-at-point-functions*
                                     completion--capf-wrapper 'optimist)))
          (cond
           ((and (pair? res) (pair? (cdr res)) (procedure? (cdr res)))
            (message "Don't know how to show completions for ~s" (cdr res)))
           ((and (pair? res) (pair? (cdr res)) (pair? (cdr res)))
            (let* ((hookfun (car res))
                   (spec (cdr res))
                   (start (nth 0 spec))
                   (end (nth 1 spec))
                   (collection (nth 2 spec))
                   (plist (nthcdr 3 spec)))
              (unless (markerp start) (set! start (copy-marker start)))
              (parameterize ((*minibuffer-completion-table* collection)
                             (*minibuffer-completion-predicate*
                              (plist-get plist ':predicate))
                             (*completion-extra-properties* plist)
                             (*completion-in-region-mode-predicate*
                              (lambda ()
                                ;; "We're still in the same completion field."
                                (let ((newstart (car-safe (funcall hookfun))))
                                  (and newstart (= newstart start))))))
                (*completion-in-region--data*
                 (list start (copy-marker end #t) collection
                       (plist-get plist ':predicate)))
                (completion-in-region-mode 1)
                (when (not only-if-eager)
                  (minibuffer-completion-help start end)))))
           ((pair? res)
            (message "~s already performed completion!" (car res))
            #f)
           (else (message "Nothing to complete at point"))))))

    (define (completion--in-region-1 beg end)
      ;; `minibuffer.el:1748'. The repeat-scroll branch, then the
      ;; bitset; the cycling branches need `completion-cycling` and the
      ;; all-sorted cache, which this tree does not carry.
      ;;--------------------------------------------------------------
      (*this-command* 'completion-at-point)
      (unless (eq? 'completion-at-point (*last-command*))
        (completion--flush-all-sorted-completions)
        (set! minibuffer-scroll-window #f))
      (if (and
           ;; "If this command is repeated, and the buffer hasn't
           ;; changed since the last time we tried to complete..."
           (let ((state (cons (buffer-chars-modified-tick) (point))))
             (let ((prev (buffer-local-value (current-buffer)
                                             'completion--attempt-state #f)))
               (set-buffer-local-value! (current-buffer)
                                        'completion--attempt-state state)
               (equal? prev state)))
           (window-live-p minibuffer-scroll-window)
           (frame-visible-p (window-frame minibuffer-scroll-window)))
          (begin
            (completion--scroll-completions)
            #f)
          (let ((bits (completion--do-completion beg end #f #f)))
            (if (= bits 0) #f
                (begin
                  (unless (and (window-live-p minibuffer-scroll-window)
                               (*completion-auto-select*))
                    (completion-in-region-mode -1))
                  #t)))))

    (define minibuffer-confirm-exit-commands
      ;; GNU Emacs's `minibuffer-confirm-exit-commands' (`:2075'): "List of
      ;; commands which cause an immediately following
      ;; `minibuffer-complete-and-exit' to ask for extra confirmation" -
      ;; the TABs, in other words, which is what `confirm-after-completion'
      ;; consults `last-command' for.
      ;;
      ;; Emacs lists the *symbols* `completion-at-point',
      ;; `minibuffer-complete' and `minibuffer-complete-word'. A bound
      ;; command is its procedure here, so the two that are bound are
      ;; listed as procedures - but **`completion-at-point` is listed as
      ;; the symbol**, because that is what a completing command sets
      ;; `this-command` to (`completion--in-region-1`,
      ;; `minibuffer.el:1745` - see `minibuffer-complete`), and that
      ;; symbol is therefore what `last-command` holds when the user
      ;; types RET straight after a TAB.
      ;;
      ;; Without it the `confirm-after-completion` rule could never fire
      ;; from a TAB: `(memq last-command ...)` was false for the symbol,
      ;; so RET exited and made a buffer from the typo that `[Confirm]`
      ;; exists to catch. Measured, `C-x b SWI TAB RET`: `[No match]`
      ;; from the TAB and then a buffer named SWI.
      ;;--------------------------------------------------------------
      (list 'completion-at-point minibuffer-complete minibuffer-complete-word))

    ;;----------------------------------------------------------------
    ;; Reading with completion

    (define (list-ref-or list index default)
      ;; The INDEXth of LIST, or DEFAULT when it is not there. Emacs's
      ;; optional arguments are `&optional' and a Scheme function has to
      ;; pick them out of a rest list.
      ;;--------------------------------------------------------------
      (let loop ((rest list) (n index))
        (cond ((null? rest) default)
              ((= n 0) (car rest))
              (else (loop (cdr rest) (- n 1))))))

    ;;----------------------------------------------------------------
    ;; Reading a buffer name
    ;;----------------------------------------------------------------
    ;;
    ;; `read-buffer' is `minibuf.c''s (`:1522') and so is
    ;; `internal-complete-buffer' (`:2156'); `complete-with-action'
    ;; (`minibuffer.el:232') and `completion-table-with-predicate'
    ;; (`:467') are that file's, and the strip-internal rule inside
    ;; `internal-complete-buffer' is the C's own. They live here for the
    ;; reason `completing-read' does: they read the minibuffer, and the
    ;; table has to see the buffer registry, which is above `minibuf.sld'.

    (define (%internal-buffer-name? name)
      ;; Emacs's own test for a buffer that is "internal" - the C's
      ;; `SREF (XCAR (bufs), 0) == ' '' - a name that begins with a space.
      ;; `*scratch*' is not one; `*Messages*', `*Completions*' and the
      ;; startup screen's `*Schemacs*' are.
      ;;--------------------------------------------------------------
      (and (> (string-length name) 0)
           (char=? #\space (string-ref name 0))))

    (define (complete-with-action action collection string predicate)
      ;; GNU Emacs's `complete-with-action' (`minibuffer.el:232'): "Perform
      ;; completion according to ACTION." A *function* collection is called
      ;; directly, whatever the question is; otherwise the three questions
      ;; are the three functions. ACTION is Emacs's own encoding of them -
      ;; #f, #t and `lambda' - and `metadata'/`boundaries' answer nothing,
      ;; as in Emacs (this tree's tables carry no metadata).
      ;;--------------------------------------------------------------
      (cond
       ((procedure? collection) (collection string predicate action))
       ((not action) (try-completion string collection predicate))
       ((eq? action #t) (all-completions string collection predicate))
       (else (test-completion string collection predicate))))

    (define (internal-complete-buffer string predicate action)
      ;; GNU Emacs's `internal-complete-buffer' (`minibuf.c:2156'):
      ;; "Perform completion on buffer names."
      ;;
      ;; The table is the **buffer alist** - Emacs's `Vbuffer_alist', this
      ;; tree's `*buffer-list*', which `other-buffer' and the Buffer Menu
      ;; already read as an alist of `(NAME . BUFFER)'.
      ;;
      ;; The one piece of the C that is not a dispatch is the
      ;; **strip-internal-buffers** rule, which applies only when the
      ;; *empty* string is being completed: the internal buffers at the
      ;; front are skipped, and then an internal one *after* the first
      ;; ordinary one is dropped from the rest - so the ordinary buffers
      ;; come first. When every candidate is internal they are given back
      ;; as they are, but only if they are all the buffers there are
      ;; (`list_length (res) == list_length (Vbuffer_alist)'), so a session
      ;; with nothing but internal buffers still completes.
      ;;--------------------------------------------------------------
      (cond
       ((not action)
        (try-completion string (*buffer-list*) predicate))
       ((eq? action #t)
        (let ((res (all-completions string (*buffer-list*) predicate)))
          (if (> (string-length string) 0)
              res
              (let loop ((rest res))
                (cond
                 ((null? rest)
                  (if (= (length res) (length (*buffer-list*))) res #f))
                 ((%internal-buffer-name? (car rest)) (loop (cdr rest)))
                 (else
                  (let drop ((tail (cdr rest)) (kept (list (car rest))))
                    (cond
                     ((null? tail) (reverse kept))
                     ((%internal-buffer-name? (car tail))
                      (drop (cdr tail) kept))
                     (else (drop (cdr tail) (cons (car tail) kept)))))))))))
       (else
        (test-completion string (*buffer-list*) predicate))))

    (define (assoc-string key list . case-fold-arg)
      ;; GNU Emacs's `assoc-string' (`minibuf.c:2204'): "Like `assoc' but
      ;; specifically for strings (and symbols)."
      ;;
      ;; The C's loop takes the car of a cons element or the element
      ;; itself, converts symbols to their names, skips anything that is
      ;; then not a string, and compares with `compare-strings' - so a
      ;; CASE-FOLD argument is `compare-strings''s IGNORE-CASE.
      ;;--------------------------------------------------------------
      (let ((key (if (symbol? key) (symbol->string key) key))
            (case-fold (and (pair? case-fold-arg) (car case-fold-arg))))
        (let loop ((tail list))
          (cond
           ((not (pair? tail)) #f)
           (else
            (let* ((elt (car tail))
                   (thiscar (if (pair? elt) (car elt) elt))
                   (thiscar (cond ((symbol? thiscar) (symbol->string thiscar))
                                  ((string? thiscar) thiscar)
                                  (else #f))))
              (if (and thiscar
                       (eq? #t (compare-strings thiscar 0 #f key 0 #f case-fold)))
                  elt
                  (loop (cdr tail)))))))))

    (define (completion-table-dynamic fun . rest)
      ;; GNU Emacs's `completion-table-dynamic` (`minibuffer.el:256`):
      ;; "Use function FUN as a dynamic completion table."
      ;;--------------------------------------------------------------
      (let ((switch-buffer (and (pair? rest) (car rest))))
        (lambda (string pred action)
          (if (or (and (pair? action) (eq? (car action) 'boundaries))
                  (eq? action 'metadata))
              #f
              (with-current-buffer
                  (if (not switch-buffer)
                      (current-buffer)
                      (let ((win (minibuffer-selected-window)))
                        (if (window-live-p win) (window-buffer win)
                            (current-buffer))))
                (complete-with-action action (fun string) string pred))))))

    (define (completion-table-case-fold table . rest)
      ;; GNU Emacs's `completion-table-case-fold` (`minibuffer.el:327`):
      ;; "Return new completion TABLE that is case insensitive. If
      ;; DONT-FOLD is non-nil, return a completion table that is case
      ;; sensitive instead."
      ;;
      ;; The C `let`-binds `completion-ignore-case`; here that variable
      ;; is `(schemacs minibuf)`'s parameter, and `parameterize` is the
      ;; binding.
      ;;--------------------------------------------------------------
      (let ((dont-fold (and (pair? rest) (car rest))))
        (lambda (string pred action)
          (parameterize ((*completion-ignore-case* (not dont-fold)))
            (complete-with-action action table string pred)))))


    (define completion-category-defaults
      ;; GNU Emacs's `completion-category-defaults' (`minibuffer.el:1265`).
      '((buffer (styles . (basic substring)))
        (unicode-name (styles . (basic substring)))
        (project-file (styles . (substring)))
        (xref-location (styles . (substring)))
        (info-menu (styles . (basic substring)))
        (symbol-help (styles . (basic shorthand substring)))))

    (define *completion-category-overrides* (make-parameter '()))
    ;; ^ GNU Emacs's `completion-category-overrides' (`minibuffer.el:1299`).

    (define (completion-category-get cat prop)
      ;; GNU Emacs's `completion-category-get' (`minibuffer.el:183`).
      ;; `merge-ordered-lists` and the memo cache are not needed for the
      ;; parent sets `define-completion-category` records here.
      (let loop ((cats (cons cat
                             (or (get cat 'completion-category-parents) '()))))
        (cond ((null? cats) #f)
              (else
               (let* ((c (car cats))
                      (override (assq c (*completion-category-overrides*)))
                      (default (assq c completion-category-defaults))
                      (entry (cond ((and override (assq prop (cdr override)))
                                    (assq prop (cdr override)))
                                   ((and default (assq prop (cdr default)))
                                    (assq prop (cdr default)))
                                   (else #f))))
                 (if entry (cdr entry) (loop (cdr cats))))))))

    (define (define-completion-category name . rest)
      ;; GNU Emacs's `define-completion-category' (`minibuffer.el:209`).
      ;; A procedure rather than the Elisp defun's keyword-taking form:
      ;; the DEFAULTS are a plist passed as data (`:group-function` is
      ;; quoted, as a Scheme keyword is an ordinary symbol).
      (let* ((parents (if (pair? rest) (car rest) #f))
             (doc (if (and (pair? rest) (pair? (cdr rest))) (cadr rest) #f))
             (defaults (if (and (pair? rest) (pair? (cdr rest)))
                           (cddr rest) '()))
             (alist (let loop ((ds defaults) (acc '()))
                      (cond ((null? ds) (reverse acc))
                            (else
                             (let* ((k (car ds))
                                    (name-str (if (symbol? k)
                                                  (symbol->string k)
                                                  ""))
                                    (kname (string->symbol
                                            (if (and (> (string-length name-str) 0)
                                                     (char=? #\: (string-ref name-str 0)))
                                                (substring name-str 1)
                                                name-str))))
                               (loop (cdr ds)
                                     (cons (cons kname (and (pair? (cdr ds))
                                                            (cadr ds)))
                                           acc))))))))
        (set! completion-category-defaults
              (cons (cons name alist)
                    (assq-delete-all name completion-category-defaults)))
        (put name 'completion-category-documentation doc)
        (put name 'completion-category-parents
             (cond ((pair? parents) parents)
                   ((null? parents) '())
                   ((not parents) '())
                   (else (list parents))))
        name))

    (define (completion-metadata string table pred)
      ;; GNU Emacs's `completion-metadata' (`minibuffer.el:117'): "Return
      ;; the metadata of elements to complete at the end of STRING. ...
      ;; The metadata of a completion table should be constant between
      ;; two boundaries."
      ;;--------------------------------------------------------------
      (let ((metadata (if (procedure? table)
                          (table string pred 'metadata))))
        (cons 'metadata
              (if (and (pair? metadata) (eq? (car metadata) 'metadata))
                  (cdr metadata)
                  '()))))

    (define (fill-common-string-prefix s1 s2)
      ;; GNU Emacs's `fill-common-string-prefix' (`fill.el:229'):
      ;; "Return the longest common prefix of strings S1 and S2, or nil
      ;; if none."
      ;;
      ;; **Placement departure**: Emacs has it in fill.el, but
      ;; `completion-table-with-quoting' (minibuffer.el:682) uses it and
      ;; fill is above this library; `textmodes/fill.scm' imports and
      ;; re-exports it.
      ;;--------------------------------------------------------------
      (let ((cmp (compare-strings s1 #f #f s2 #f #f)))
        (if (eq? cmp #t)
            s1
            (let ((cmp (- (abs cmp) 1)))
              (if (zero? cmp)
                  #f
                  (substring s1 0 cmp))))))

    (define (completion-table-subvert table s1 s2)
      ;; GNU Emacs's `completion-table-subvert' (`minibuffer.el:344'):
      ;; "Return a completion table from TABLE with S1 replaced by S2."
      ;;--------------------------------------------------------------
      (lambda (string pred action)
        (let* ((str (if (string-prefix-p s1 string (*completion-ignore-case*))
                        (concat s2 (substring string (string-length s1)))
                        #f))
               (res (if str (complete-with-action action table str pred))))
          (if (or res (and (pair? action) (eq? (car action) 'boundaries)))
              (cond
               ((and (pair? action) (eq? (car action) 'boundaries))
                (let ((beg (or (and (pair? res) (eq? (car res) 'boundaries)
                                    (cadr res))
                               0)))
                  (cons 'boundaries
                        (cons (min (string-length string)
                                   (max (string-length s1)
                                        (+ beg (- (string-length s1)
                                                  (string-length s2)))))
                              (and (pair? res) (eq? (car res) 'boundaries)
                                   (cddr res))))))
               ((string? res)
                (if (string-prefix-p s2 res (*completion-ignore-case*))
                    (concat s1 (substring res (string-length s2)))
                    #f))
               ((eq? action #t)
                (let ((bounds (completion-boundaries str table pred "")))
                  (if (>= (car bounds) (string-length s2))
                      res
                      (let ((re (concat "\\`"
                                        (regexp-quote
                                         (substring s2 (car bounds))))))
                        (delq #f
                              (map (lambda (c)
                                     (if (string-match re c)
                                         (substring c (match-end 0))
                                         #f))
                                   res))))))
               (else res))
              #f))))

    (define (completion--twq-try string ustring completion point
                                 unquote requote)
      ;; GNU Emacs's `completion--twq-try' (`minibuffer.el:682').
      ;;--------------------------------------------------------------
      (let* ((prefix (fill-common-string-prefix ustring completion))
             (suffix (substring completion (max point (string-length prefix))))
             (qpair (requote (string-length prefix) string))
             (qpos (car qpair))
             (qfun (cdr qpair))
             (qstr1 (if (> point (string-length prefix))
                        (qfun (substring completion (string-length prefix)
                                         point))
                        ""))
             (qsuffix (qfun suffix))
             (qstring (concat (substring string 0 qpos) qstr1 qsuffix))
             (qpoint (cond ((zero? point) 0)
                           ((> point (string-length prefix))
                            (+ qpos (string-length qstr1)))
                           (else (car (requote point string))))))
        (if (equal? (unquote qstring) completion)
            (cons qstring qpoint)
            (let ((qstr (qfun completion)))
              (cons qstr (string-length qstr))))))

    (define (%completion-proper-list lst)
      ;; A completion table's `t' answer may be a dotted
      ;; `(COMPLETIONS . BASE-SIZE)'; the list operations below need a
      ;; proper list (the base size is not used by this renderer).
      (if (and (pair? lst) (not (list? lst)))
          (let loop ((rest lst) (acc '()))
            (if (pair? rest)
                (loop (cdr rest) (cons (car rest) acc))
                (reverse acc)))
          lst))

    (define (%completion-last-pair lst)
      ;; Emacs's `(last LIST)' is the last *cons*, and tolerates a dotted
      ;; list; this tree's `last' is list-only.
      (if (pair? lst)
          (let loop ((l lst))
            (if (pair? (cdr l)) (loop (cdr l)) l))
          #f))

    (define (completion--twq-all string ustring completions boundary
                                 _unquote requote)
      ;; GNU Emacs's `completion--twq-all' (`minibuffer.el:709').
      ;;--------------------------------------------------------------
      (if (not (pair? completions))
          #f
          (let* ((completions (%completion-proper-list completions))
                 (prefix
                  ;; Emacs binds `completion-regexp-list` to nil here;
                  ;; this tree does not carry that variable at all.
                  (try-completion "" (cons (substring ustring boundary)
                                           completions)))
                 (qpair (requote (+ boundary (string-length prefix)) string))
                 (qfullpos (car qpair))
                 (qfun (cdr qpair))
                 (qfullprefix (substring string 0 qfullpos))
                 (qboundary (car (requote boundary string))))
            (cl-assert (<= qboundary qfullpos))
            (let* ((qprefix (propertize (substring qfullprefix qboundary)
                                        'face 'completions-common-part))
                   (last (%completion-last-pair completions)))
              (when (pair? last) (set-cdr! last '()))
              (nconc
               (map (lambda (completion)
                      (cl-assert (string-prefix-p prefix completion
                                                  (*completion-ignore-case*)))
                      (let* ((new (substring completion (string-length prefix)))
                             (qnew (qfun new))
                             (qprefix
                              (if (not (*completion-ignore-case*))
                                  qprefix
                                  (let* ((rest (substring completion
                                                          0 (string-length prefix)))
                                         (qrest (qfun rest)))
                                    (if (string-equal-ignore-case qprefix qrest)
                                        (propertize qrest 'face
                                                    'completions-common-part)
                                        qprefix))))
                             (qcompletion (concat qprefix qnew)))
                        (add-text-properties 0 1 (text-properties-at 0 completion)
                                             qcompletion)
                        (put-text-property 0 1 'completion--unquoted
                                           completion qcompletion)
                        qcompletion))
                    completions)
               qboundary)))))

    (define (completion-table-with-quoting table unquote requote)
      ;; GNU Emacs's `completion-table-with-quoting'
      ;; (`minibuffer.el:530'): "Return a new completion table operating
      ;; on quoted text."
      ;;--------------------------------------------------------------
      (lambda (string pred action)
        (cond
         ((eq? action 'metadata)
          (append (completion-metadata string table pred)
                  '((completion--unquote-requote . t))))
         ((eq? action 'lambda)
          (let ((ustring (unquote string)))
            (test-completion ustring table pred)))
         ((and (pair? action) (eq? (car action) 'boundaries))
          (let* ((ustring (unquote string))
                 (qsuffix (cdr action))
                 (ufull (if (zero? (string-length qsuffix))
                            ustring
                            (unquote (concat string qsuffix))))
                 (usuffix (if (string-prefix-p ustring ufull)
                              (substring ufull (string-length ustring))
                              qsuffix))
                 (boundaries (completion-boundaries ustring table pred usuffix))
                 (qlboundary (car (requote (car boundaries) string)))
                 (qrboundary (if (zero? (cdr boundaries))
                                 0
                                 (let* ((urfullboundary
                                         (+ (cdr boundaries)
                                            (string-length ustring))))
                                   (- (car (requote urfullboundary
                                                    (concat string qsuffix)))
                                      (string-length string))))))
            (cons 'boundaries (cons qlboundary qrboundary))))
         ((not action)
          (let* ((ustring (unquote string))
                 (completion (try-completion ustring table pred)))
            (if (not (string? completion))
                completion
                (car (completion--twq-try string ustring completion 0
                                          unquote requote)))))
         ((eq? action #t)
          (let* ((ustring (unquote string))
                 (completions (%completion-proper-list
                               (all-completions ustring table pred)))
                 (boundary (car (completion-boundaries ustring table pred "")))
                 (completions (completion--twq-all
                               string ustring completions boundary
                               unquote requote))
                 (last (%completion-last-pair completions)))
            (when (pair? last) (set-cdr! last '()))
            completions))
         ((eq? action 'completion--unquote)
          ;; PRED is really a POINT in STRING.
          (let* ((qpos pred)
                 (ustring (unquote string))
                 (uprefix (unquote (substring string 0 qpos)))
                 (uqpos (if (string-prefix-p uprefix ustring)
                            (string-length uprefix)
                            (let ((usuffix (unquote (substring string qpos))))
                              (if (string-suffix-p usuffix ustring)
                                  (- (string-length ustring)
                                     (string-length usuffix))
                                  (quotient
                                   (+ (min (string-length uprefix)
                                           (string-length ustring))
                                      (max (- (string-length ustring)
                                              (string-length usuffix))
                                           0))
                                   2))))))
            (list ustring table uqpos
                  (lambda (unquoted-result op)
                    (cond
                     ((= op 1)
                      (if (not (string? (car-safe unquoted-result)))
                          unquoted-result
                          (completion--twq-try
                           string ustring
                           (car unquoted-result) (cdr unquoted-result)
                           unquote requote)))
                     ((= op 2)
                      (let* ((last (%completion-last-pair unquoted-result))
                             (base (or (and (pair? last) (cdr last)) 0)))
                        (when (pair? last)
                          (set-cdr! last '())
                          (completion--twq-all string ustring
                                               unquoted-result base
                                               unquote requote)))))))))
         (else #f))))

    (define (completion-table-with-metadata table metadata)
      ;; GNU Emacs's `completion-table-with-metadata' (`minibuffer.el:335').
      (lambda (string pred action)
        (if (eq? action 'metadata)
            (cons 'metadata metadata)
            (complete-with-action action table string pred))))

    (define (completion-table-merge . tables)
      ;; GNU Emacs's `completion-table-merge' (`minibuffer.el:505`):
      ;; "Create a completion table that collects completions from all
      ;; TABLES."
      (lambda (string pred action)
        (cond
         ((not action)
          (let ((retvals (map (lambda (table)
                                (try-completion string table pred))
                              tables)))
            (if (member string retvals)
                string
                (try-completion
                 string
                 (map (lambda (value)
                        (if (eq? value #t) string value))
                      (delq #f retvals))
                 pred))))
         ((eq? action #t)
          (apply append
                 (map (lambda (table)
                        (all-completions string table pred))
                      tables)))
         (else
          (let loop ((rest tables))
            (cond ((null? rest) #f)
                  (else
                   (or (complete-with-action action (car rest) string pred)
                       (loop (cdr rest))))))))))

    (define (completion-table-with-context prefix table string pred action)
      ;; GNU Emacs's `completion-table-with-context' (`minibuffer.el:379'):
      ;; "Construct a completion table like TABLE but with an extra
      ;; PREFIX for completion. STRING and ACTION are passed through."
      ;;
      ;; **One departure**: Emacs's first arm wraps PRED for an *obarray*
      ;; table. There are no obarrays here (a name is found through a
      ;; registry, not a vector of symbols), so that arm is not carried;
      ;; the hash-table, function and list/alist arms are Emacs's.
      ;;--------------------------------------------------------------
      (let ((pred
             (if (not (procedure? pred))
                 ;; "Notice that `pred' may not be a function in some
                 ;; abusive cases."
                 pred
                 (cond
                  ((hash-table-p table)
                   (lambda (s v) (pred (concat prefix s))))
                  ((procedure? table)
                   (lambda (s) (pred (concat prefix s))))
                  (else                  ; lists and alists
                   (lambda (s)
                     (pred (concat prefix
                                   (if (pair? s) (car s) s)))))))))
        (if (eq? (car-safe action) 'boundaries)
            (let* ((len (string-length prefix))
                   (bound (completion-boundaries string table pred
                                                 (cdr action))))
              (cons 'boundaries
                    (cons (+ (car bound) len) (cdr bound))))
            (let ((comp (complete-with-action action table string pred)))
              (cond
               ;; "In case of try-completion, add the prefix."
               ((string? comp) (concat prefix comp))
               (else comp))))))

    (define-custom *read-file-name-completion-ignore-case* #f
      "Non-nil means when reading a file name completion ignores case."
      :type 'boolean
      :version "22.1")

    (define (completion-file-name-table string predicate action)
      ;; GNU Emacs's `completion-file-name-table` (`minibuffer.el:3690`):
      ;; "Completion table for file names."
      ;;
      ;; **A placement note**: Emacs has this at `:3690`, just after the
      ;; environment-variable tables. Those are not ported, so it sits
      ;; with the other table constructors instead.
      ;;
      ;; The `~USER` arm completes the *name* after the tilde against
      ;; `system-users`, each candidate ending in a slash; a `~user/x'
      ;; resolves through `expand-file-name` either way, so this was the
      ;; only half missing (`files.scm`'s old table named the gap).
      ;;
      ;; The C wraps the whole body in `(condition-case nil ... (file-error
      ;; nil))` because "PCM often calls with invalid directories". Here
      ;; the failure to open a directory is Guile's *system error*, which
      ;; is a `throw` - `guard` does not catch it (see the note in
      ;; `(schemacs fileio)`'s `file-exists-p`) - so the wrapper is a
      ;; `catch 'system-error`. Only those are swallowed, as the C
      ;; swallows only `file-error`; it is reached for an empty typed name
      ;; in a directory the process cannot open, and for TAB in a prompt
      ;; holding a name whose directory has gone.
      ;;--------------------------------------------------------------
      (catch 'system-error
        (lambda ()
          (cond
           ((eq? action 'metadata)
            '(metadata (category . file)))

           ((string-match-p "\\`~[^/\\\\]*\\'" string)
            ;; "\\`~[^/\\]*\\'": a tilde and a bare user name, nothing
            ;; else. The tilde is the context, so the candidates come
            ;; back as `root/`, `chris/`, ... and the prefix completes
            ;; them the way Emacs shows them.
            (completion-table-with-context
             "~"
             (map (lambda (user) (concat user "/")) (system-users))
             (substring string 1)
             predicate action))

           ((and (pair? action) (eq? (car action) 'boundaries))
            ;; "if `string' is \"C:\" in w32, (file-name-directory
            ;; string) returns \"C:/\", so `start' is 3 rather than 2.
            ;; ... clipping it back to 2 will work" - the `min' is
            ;; Emacs's own. END is where the next slash is in the
            ;; suffix, or #f for its end.
            (let ((start (string-length (file-name-directory-part string)))
                  (end (string-index (cdr action) #\/)))
              (cons 'boundaries
                    (cons (min start (string-length string)) end))))

           ((eq? action 'lambda)
            ;; "Not sure why it's here, but it probably doesn't harm":
            ;; the empty string is not a file, whatever `file-exists-p`
            ;; would answer about it.
            (and (< 0 (string-length string))
                 (if predicate
                     (predicate string)
                     (file-exists-p string))))

           (else
            (let* ((name (file-name-nondirectory-part string))
                   (specdir (file-name-directory-part string))
                   ;; Emacs's own line: `(realdir (or specdir
                   ;; default-directory))'.
                   (realdir (or specdir (default-directory))))
              (cond
               ((not action)
                ;; ACTION is nil for `try-completion`; Emacs's nil
                ;; arrives here as #f, and `(null? #f)` is false.
                (let ((comp (file-name-completion name realdir predicate)))
                  (if (string? comp)
                      (concat specdir comp)
                      comp)))

               ((eq? action #t)
                (let ((all (file-name-all-completions name realdir)))
                  (if (memq predicate (list #f file-exists-p))
                      all
                      ;; "Check the predicate, if necessary."
                      (let ((pred
                             (if (and (eq? predicate file-directory-p)
                                      ;; "File-name-handlers don't
                                      ;; necessarily follow that
                                      ;; convention"; none is registered
                                      ;; here, so the fast path is
                                      ;; always the one taken.
                                      (not (find-file-name-handler
                                            realdir 'file-name-all-completions)))
                                 ;; "Brute-force speed up for directory
                                 ;; checking: Discard strings which
                                 ;; don't end in a slash."
                                 (lambda (s)
                                   (let ((len (string-length s)))
                                     (and (> len 0)
                                          (char=? (string-ref s (- len 1))
                                                  #\/))))
                                 predicate))
                            (comp '()))
                        ;; "Must do it the hard (and slow) way": each
                        ;; candidate is tested with the directory as
                        ;; `default-directory`, which is what makes
                        ;; `file-exists-p` resolve the relative name.
                        (call-with-buffer-local
                         'default-directory (expand-file-name realdir)
                         (lambda ()
                           (for-each (lambda (tem)
                                       (if (pred tem)
                                           (set! comp (cons tem comp))))
                                     all)))
                        (reverse comp)))))

               (else #f))))))
        (lambda args #f)))

    (define (minibuffer-visible-completions--maybe-compose-map map)
      ;; `minibuffer.el:3604'. **A named gap**: the
      ;; `minibuffer-visible-completions` option and the two arrow-key
      ;; maps it composes are not carried (they need
      ;; `minibuffer-previous-line-completion` and the column motions),
      ;; so the map a caller passes is the map it gets.
      map)

    (define (completion-table-with-predicate table pred1 strict
                                             string pred2 action)
      ;; GNU Emacs's `completion-table-with-predicate' (`minibuffer.el:467'):
      ;; "Make a completion table equivalent to TABLE but filtered through
      ;; PRED1. ... If STRICT is non-nil, the predicate always applies; if
      ;; nil it only applies if it does not reduce the set of possible
      ;; completions to nothing."
      ;;
      ;; **The nil case is the one this tree needs**, and it is the two
      ;; arms of Emacs's `cond': `test-completion' ignores PRED1 outright
      ;; ("it doesn't really have to apply anyway"), and a *failed*
      ;; completion is retried with PRED2 alone. That is what lets
      ;; `read-buffer-to-switch' leave the current buffer out of the list
      ;; you are offered while still taking its name if you type it.
      ;;--------------------------------------------------------------
      (cond
       ((and (not strict) (eq? action 'lambda))
        (test-completion string table pred2))
       (else
        (or (complete-with-action
             action table string
             (if (not (and pred1 pred2))
                 (or pred1 pred2)
                 (lambda (x) (and (pred1 x) (pred2 x)))))
            (and (not strict)
                 pred1
                 (complete-with-action action table string pred2))))))

    (define (internal-complete-buffer-except . args)
      ;; GNU Emacs's `internal-complete-buffer-except'
      ;; (`minibuffer.el:4211'): "Perform completion on all buffers
      ;; excluding BUFFER. BUFFER nil or omitted means use the current
      ;; buffer."
      ;;
      ;; Emacs writes it as `apply-partially' over
      ;; `completion-table-with-predicate', fixing the table, the "not this
      ;; one" predicate and STRICT nil - so what comes back is a completion
      ;; table, called with the three arguments a table is called with.
      ;;--------------------------------------------------------------
      (let ((except (let ((buffer (if (pair? args) (car args) #f)))
                      (if (string? buffer)
                          buffer
                          (buffer-name (if buffer buffer (current-buffer)))))))
        (apply-partially completion-table-with-predicate
                         internal-complete-buffer
                         (lambda (name)
                           (not (equal? (if (pair? name) (car name) name)
                                        except)))
                         #f)))

    (define (minibuffer-with-setup-hook function thunk)
      ;; GNU Emacs's `minibuffer-with-setup-hook' (`minibuffer.el'): run
      ;; THUNK with FUNCTION added to `minibuffer-setup-hook' for the read
      ;; it makes.
      ;;
      ;; **Why a hook and not an argument.** `read-buffer' passes its own
      ;; table to `completing-read', and `read-buffer-to-switch' needs a
      ;; different one, so the only place to say so is *inside* the read:
      ;; `completing-read' binds `*minibuffer-completion-table*' before it
      ;; and `read-minibuffer-1' runs the setup hook after the prompt is in
      ;; place, so a hook that *sets* that parameter changes the table the
      ;; rest of that read completes against.
      ;;--------------------------------------------------------------
      (parameterize ((*minibuffer-setup-hook*
                      (append (*minibuffer-setup-hook*) (list function))))
        (thunk)))

    (define (%prompt-without-trailer prompt)
      ;; The C's "we must change PROMPT, editing the default value in
      ;; before the colon": drop a trailing ": " or ":" or " " from the
      ;; prompt, and let `format-prompt' put the default back the way
      ;; "Switch to buffer (default foo): " does (`minibuf.c:1557-1577').
      ;;--------------------------------------------------------------
      (let ((len (string-length prompt)))
        (cond
         ((and (>= len 2)
               (char=? #\: (string-ref prompt (- len 2)))
               (char=? #\space (string-ref prompt (- len 1))))
          (substring prompt 0 (- len 2)))
         ((and (>= len 1)
               (or (char=? #\: (string-ref prompt (- len 1)))
                   (char=? #\space (string-ref prompt (- len 1)))))
          (substring prompt 0 (- len 1)))
         (else prompt))))

    (define (read-buffer prompt . args)
      ;; GNU Emacs's `read-buffer' (`minibuf.c:1522'): "Read the name of a
      ;; buffer and return it as a string.
      ;;
      ;;     (read-buffer PROMPT &optional DEF REQUIRE-MATCH PREDICATE)
      ;;
      ;; DEF is what an empty line answers; REQUIRE-MATCH has the same
      ;; meaning as `completing-read''s; PREDICATE limits which buffers may
      ;; be offered.
      ;;
      ;; Three things of the C's, in its order: a DEF that *is a buffer* is
      ;; read as that buffer's name (which is how `switch-to-buffer' passes
      ;; `(other-buffer)' as its default); `completion-ignore-case' is bound
      ;; to `read-buffer-completion-ignore-case' for the length of the read;
      ;; and with a DEF the prompt is re-made through `format-prompt' so
      ;; that the default shows in it.
      ;;
      ;; `read-buffer-function' short-circuits all of it, as in Emacs -
      ;; called "with the arguments passed to `read-buffer'".
      ;;--------------------------------------------------------------
      (let ((def (if (pair? args) (car args) #f))
            (require-match (if (and (pair? args) (pair? (cdr args)))
                               (cadr args)
                               #f))
            (predicate (if (and (pair? args)
                                (pair? (cdr args))
                                (pair? (cddr args)))
                           (caddr args)
                           #f)))
        (if (bufferp def) (set! def (buffer-name def)))
        (parameterize ((*completion-ignore-case*
                        (*read-buffer-completion-ignore-case*)))
          (if (*read-buffer-function*)
              (let ((function (*read-buffer-function*)))
                (if predicate
                    (function prompt def require-match predicate)
                    (function prompt def require-match)))
              (let ((prompt (if def
                                (format-prompt (%prompt-without-trailer prompt)
                                               (if (pair? def) (car def) def))
                                prompt)))
                (completing-read prompt internal-complete-buffer predicate
                                 require-match #f buffer-name-history
                                 def))))))

    (define-custom *confirm-nonexistent-file-or-buffer* 'after-completion
      "Whether confirmation is requested before visiting a new file or buffer.
If nil, confirmation is not requested.
If the value is `after-completion', confirmation is requested
 only if the user called `minibuffer-complete' right before
 `minibuffer-complete-and-exit'.
Any other non-nil value means to request confirmation.

This affects commands like `switch-to-buffer' and `find-file'."
      :type '(choice (const :tag "After completion" after-completion) (const :tag "Never" nil) (other :tag "Always" t)) :group 'find-file :version "23.1")
    ;; ^ GNU Emacs's `confirm-nonexistent-file-or-buffer' (`files.el:1898'):
    ;; "Whether confirmation is requested before visiting a new file or
    ;; buffer. If nil, confirmation is not requested. If the value is
    ;; `after-completion', confirmation is requested only if the user called
    ;; `minibuffer-complete' right before `minibuffer-complete-and-exit'.
    ;; Any other non-nil value means to request confirmation."
    ;;
    ;; **A placement departure: this is `files.el`'s variable and it is in
    ;; this library.** `read-buffer-to-switch' passes it, as Emacs does, and
    ;; that function can only live here (see its note) - so the variable has
    ;; to be reachable from here, and `(schemacs files)' is above this
    ;; library. `*minor-mode-alist*' was moved for the same reason. Its
    ;; default is Emacs's `after-completion'; the tree had `#t' here with a
    ;; comment claiming "any non-nil value means ask", which is not what
    ;; Emacs's default does - with `after-completion' a name that is not
    ;; followed by TAB does not ask.

    (define (confirm-nonexistent-file-or-buffer)
      ;; GNU Emacs's `confirm-nonexistent-file-or-buffer' (`files.el:1914'):
      ;; "Whether to request confirmation before visiting a new file or
      ;; buffer" - the value to pass as `read-file-name''s or
      ;; `read-buffer''s REQUIRE-MATCH, which is why it answers the symbols
      ;; `confirm' and `confirm-after-completion' rather than `t'.
      ;;--------------------------------------------------------------
      (cond ((eq? (*confirm-nonexistent-file-or-buffer*) 'after-completion)
             'confirm-after-completion)
            ((*confirm-nonexistent-file-or-buffer*) 'confirm)
            (else #f)))

    (define (read-buffer-to-switch prompt)
      ;; GNU Emacs's `read-buffer-to-switch' (`window.el:9485'): "Read the
      ;; name of a buffer to switch to, prompting with PROMPT. Return the
      ;; name of the buffer as a string.
      ;;
      ;; This function is intended for the `switch-to-buffer' family of
      ;; commands since these need to omit the name of the current buffer
      ;; from the list of completions and default values."
      ;;
      ;; **`window.el''s` function, in this library**: `window.sld` cannot
      ;; hold it - it is built on the minibuffer - and this needs
      ;; `internal-complete-buffer-except', which is here. `window.sld`
      ;; asks for it through `*read-buffer-to-switch*`, the way a front end
      ;; installs `*frame-creation-function*`, and that library's
      ;; `switch-to-buffer` calls what it finds there. It is the wall
      ;; `goto-line' and `zap-to-char' sit behind, and the same answer.
      ;;
      ;; The table goes in through `minibuffer-with-setup-hook' rather than
      ;; as an argument because `read-buffer' passes its own table to
      ;; `completing-read' - the hook is the one place that can say
      ;; otherwise. Emacs's hook also conses the table onto
      ;; `icomplete-with-completion-tables' when icomplete is loaded; there
      ;; is no icomplete here.
      ;;
      ;; The default is `(other-buffer (current-buffer))' - what `C-x b
      ;; RET' switches to, which is Emacs's own argument.
      ;;
      ;; The last argument is `(confirm-nonexistent-file-or-buffer)' -
      ;; Emacs's own - which is why that variable and its function are in
      ;; *this* library rather than in `files.sld` where `files.el` has
      ;; them; see the note on them below.
      ;;--------------------------------------------------------------
      (minibuffer-with-setup-hook
       (lambda ()
         (*minibuffer-completion-table* (internal-complete-buffer-except)))
       (lambda ()
         (read-buffer prompt (other-buffer (current-buffer))
                      (confirm-nonexistent-file-or-buffer)))))

    ;; `window.sld`'s `switch-to-buffer` reads its buffer name through
    ;; this; see the note on `read-buffer-to-switch` above.
    (*read-buffer-to-switch* read-buffer-to-switch)

    (define (read-string prompt . args)
      ;; GNU Emacs's `read-string` (`subr.el`): "Read a string from the
      ;; minibuffer, prompting with string PROMPT." Its body is
      ;; `read-from-minibuffer` with no keymap - `minibuffer-local-map`
      ;; - and the optional INITIAL-INPUT, HISTORY and DEFAULT-VALUE
      ;; passed through. INHERIT-INPUT-METHOD is not carried: there is
      ;; no input method here.
      ;;--------------------------------------------------------------
      (let ((initial (list-ref-or args 0 #f))
            (history (list-ref-or args 1 #f))
            (default (list-ref-or args 2 #f)))
        (read-from-minibuffer prompt initial #f #f history default)))

    (define (completing-read-default prompt collection . args)
      ;; GNU Emacs's `completing-read': read a string in the minibuffer,
      ;; completing against COLLECTION.
      ;;
      ;;   (completing-read PROMPT COLLECTION &optional PREDICATE
      ;;                    REQUIRE-MATCH INITIAL-INPUT HISTORY DEF)
      ;;
      ;; REQUIRE-MATCH is the argument that changes what RET does: with it
      ;; the minibuffer will not be left holding something that is not a
      ;; valid completion, which is the whole difference between
      ;; `minibuffer-local-completion-map' and
      ;; `minibuffer-local-must-match-map'.
      ;;--------------------------------------------------------------
      (let ((predicate (list-ref-or args 0 #f))
            (require-match (list-ref-or args 1 #f))
            (initial (list-ref-or args 2 #f))
            (history (list-ref-or args 3 minibuffer-history))
            (default (list-ref-or args 4 #f)))
        ;; `(STRING . POSITION)' is the initial input with point at
        ;; POSITION in it. The position counts from *zero* here and from
        ;; one in `read-from-minibuffer', which is what the adjustment
        ;; is for (minibuffer.el:5214).
        (when (pair? initial)
          (set! initial (cons (car initial) (+ 1 (cdr initial)))))
        (parameterize ((*minibuffer-completion-table* collection)
                       (*minibuffer-completion-predicate* predicate)
                       ;; GNU Emacs's own line for this
                       ;; (`minibuffer.el:5243'): the *symbol* REQUIRE-MATCH
                       ;; named unless it is `t' - so `confirm' and
                       ;; `confirm-after-completion' arrive as themselves
                       ;; and a plain `t' arrives as nil. It was `#t' here,
                       ;; which threw away the difference that
                       ;; `completion--complete-and-exit' needs.
                       (*minibuffer-completion-confirm*
                        (if (eq? require-match #t) #f require-match)))
          (let ((result
                 (read-from-minibuffer
                  prompt initial
                  ;; The map to read it with. GNU Emacs layers
                  ;; `minibuffer-local-filename-completion-map' over the base
                  ;; map when `minibuffer-completing-file-name' is set, which
                  ;; `read-file-name' does - and its one job is to take SPC
                  ;; away from `minibuffer-complete-word', so that a file name
                  ;; may have a space in it. A nil binding in the layered map
                  ;; overrides the parent map it is composed with, which is
                  ;; documented in `make-composed-keymap'.
                  (completion--map-for (if require-match
                                           minibuffer-local-must-match-map
                                           minibuffer-local-completion-map))
                  #f history default)))
            ;; GNU Emacs's `completing-read-default` (`minibuffer.el:5252`):
            ;; an empty answer IS the default, because the minibuffer's
            ;; empty-exit path just exits. The substitution is here and
            ;; not in `read-from-minibuffer`, which answers the text as
            ;; typed (measured on Emacs 31.1) - the two were conflated
            ;; before the shell pass separated them.
            (if (and (equal? result "") default)
                (if (pair? default) (car default) default)
                result)))))
	

    (define (completing-read prompt collection . args)
      ;; GNU Emacs's `completing-read` (`minibuf.c`'s DEFUN) calls
      ;; `completing-read-function`, whose default is
      ;; `completing-read-default` (`minibuffer.el:5208`). This tree has
      ;; no function variable to indirect through, so the default is
      ;; the implementation and this is its entry.
      ;;--------------------------------------------------------------
      (apply completing-read-default prompt collection args))

    (define *minibuffer-completing-file-name* (make-parameter #f))
    ;; ^ GNU Emacs's `minibuffer-completing-file-name': whether the
    ;; minibuffer being read is reading a file name, which decides
    ;; whether `minibuffer-local-filename-completion-map' is layered
    ;; over the completion map. `read-file-name' binds it.

    (define-custom *insert-default-directory* #t
      "Non-nil means when reading a filename start with default dir in minibuffer.

When the initial minibuffer contents show a name of a file or a directory,
typing RETURN without editing the initial contents is equivalent to typing
the default file name.

If this variable is non-nil, the minibuffer contents are always
initially non-empty, and typing RETURN without editing will fetch the
default name, if one is provided.  Note however that this default name
is not necessarily the same as initial contents inserted in the minibuffer,
if the initial contents is just the default directory.

If this variable is nil, the minibuffer often starts out empty.  In
that case you may have to explicitly fetch the next history element to
request the default name; typing RETURN without editing will leave
the minibuffer empty.

For some commands, exiting with an empty minibuffer has a special meaning,
such as making the current buffer visit no file in the case of
`set-visited-file-name'."
      :type 'boolean)
    ;; ^ GNU Emacs's `insert-default-directory' (minibuffer.el:3915):
    ;; "Non-nil means when reading a filename start with the default
    ;; directory in the minibuffer." `read-file-name' puts the directory
    ;; in the minibuffer when this is set, and the directory plus the
    ;; INITIAL after it when there is one - with point after the
    ;; directory, so that the name is what is typed over. Emacs's value
    ;; is t.

    (define (completion--map-for base)
      ;; BASE with `minibuffer-local-filename-completion-map' composed
      ;; over it when a file name is being read: GNU Emacs's
      ;; `(make-composed-keymap minibuffer-local-filename-completion-map
      ;; base-keymap)', which makes a map with the first's bindings and
      ;; the base as its *parent*. A parent is what lets the composed
      ;; map's binding for a key override the base's, and it is why a
      ;; fresh map is made rather than the shared one's parent set.
      ;; Emacs tests `(memq minibuffer-completing-file-name '(nil
      ;; lambda))' - a file name is being read unless the variable is
      ;; nil.
      ;;--------------------------------------------------------------
      (if (not (*minibuffer-completing-file-name*))
          base
          (let ((map (minibuffer-map-from-bindings
                      '*minibuffer-filename-completion-map*
                      (minibuffer-filename-completion-bindings))))
            (km:set-keymap-parent map base)
            map)))

    ;;----------------------------------------------------------------
    ;; The *Completions* buffer

    (define *completions-common-substring* (make-parameter ""))
    ;; ^ The COMMON-SUBSTRING the `*Completions*' buffer was last filled
    ;; with, which is what says how much of each candidate matched. GNU
    ;; Emacs keeps the same fact as the `completion-base-position' text
    ;; property on the candidates; the line's faces have to be written
    ;; again when the selection moves, and this is what they are written
    ;; from.

    (define (set-completion-line-faces! buffer start end highlight?)
      ;; Write the `face' property over one candidate line: GNU Emacs's
      ;; `completion-hilit-commonality' puts `completions-common-part'
      ;; on the part of the candidate the pattern matched and
      ;; `completions-first-difference' on the first character past it,
      ;; and the line carries the selection face as well when
      ;; HIGHLIGHT?.
      ;;
      ;; The whole line is written at once, rather than adding to
      ;; whatever is there, so that taking the selection off a line
      ;; leaves the highlighting it had rather than a line with no
      ;; faces at all.
      ;;--------------------------------------------------------------
      ;; **The buffer is read-only and the write is allowed.** The
      ;; *Completions* buffer is `special-mode''s - buffer-read-only -
      ;; and a property write barfs on it: measured, M-<down> moved
      ;; point (which needs no write) while the selection face never
      ;; landed, the command loop catching the `buffer-read-only' signal
      ;; into the echo-area message the pty dump showed beside the
      ;; prompt. Emacs writes into this buffer under
      ;; `inhibit-read-only' (`minibuffer.el:2402', the lazy insert's
      ;; own `let'), which is what binds this.
      (parameterize ((*inhibit-read-only* #t))
        (remove-text-properties start end '(face) buffer)
        (let* ((candidate (make-buffer-string buffer start end))
               (matched (min (string-length (*completions-common-substring*))
                             (string-length candidate))))
          (when highlight?
            (put-text-property start end 'face 'completions-highlight buffer))
          (when (< 0 matched)
            (put-text-property
             start (+ start matched) 'face
             (if highlight?
                 '(completions-common-part completions-highlight)
                 'completions-common-part)
             buffer))
          (when (< (+ start matched) end)
            (put-text-property
             (+ start matched) (+ 1 start matched) 'face
             (if highlight?
                 '(completions-first-difference completions-highlight)
                 'completions-first-difference)
             buffer)))))

    (define-custom *completion-show-help*
      ;; GNU Emacs's `completion-show-help': whether the `*Completions*'
      ;; buffer carries the two lines that say how to use it.
      ;;--------------------------------------------------------------
       #t
      "Non-nil means show help message in *Completions* buffer."
      :type 'boolean :group 'completion :version "22.1")

    (define-custom *completions-header-format*
      ;; GNU Emacs's `completions-header-format': the heading line at the
      ;; top of the list, whose one `%s' is the number of candidates, or
      ;; #f for a list with no heading at all. Emacs puts the `shadow'
      ;; face on it.
      ;;--------------------------------------------------------------
       "%s possible completions:\n"
      "If non-nil, the format string for completions heading line.
The heading line is inserted before the completions, and is intended
to summarize the completions.
The format string may include one %s, which will be replaced with
the total count of possible completions.
If this is nil, no heading line will be shown."
      :type '(choice (const :tag "No heading line" nil) (string :tag "Format string for heading line")) :version "29.1")

    (define (completion-setup-function buffer)
      ;; GNU Emacs's `completion-setup-function' (`simple.el:10775'),
      ;; run on `completion-setup-hook'. It enters
      ;; `completion-list-mode`, records the buffer the completion was
      ;; asked for as `completion-reference-buffer`, and writes the two
      ;; lines that say how to use the list at the top of it.
      ;;
      ;; It is on `completion-setup-hook' in Emacs, and that function is
      ;; simple.el's - but it fills the `*Completions*' buffer, and simple
      ;; is imported *by* this library, so it lives here instead. A `.el'
      ;; file needs no such care: it only has to be loaded once.
      ;;
      ;; **The mode is entered before the help is inserted**, as Emacs
      ;; does. `special-mode`'s body makes the buffer read-only, so the
      ;; insert runs inside `inhibit-read-only` - which is what
      ;; `window--display-buffer` binds around its `body-function`
      ;; (`window.el:5233`) for the same reason.
      ;;
      ;; Emacs renders the lines with `substitute-command-keys', which
      ;; is where `\[minibuffer-choose-completion]' becomes the key it is
      ;; bound to; the keys are written out here because nothing here
      ;; substitutes. The first line is the one `display-mouse-p'
      ;; branches (`simple.el:10789'): a display with a mouse also says
      ;; "Click or type ...", a terminal without one does not. This
      ;; tree's terminal has no mouse reporting at all, so the graphic
      ;; display is the one that offers the click.
      ;;--------------------------------------------------------------
      (let ((mainbuf (current-buffer)))
        (with-current-buffer buffer
          (completion-list-mode)
          ;; `completion-reference-buffer`: the buffer the completion
          ;; was requested from, which `choose-completion` inserts into.
          (set-buffer-local-value! buffer 'completion-reference-buffer mainbuf)
          (when (*completion-show-help*)
            (parameterize ((*inhibit-read-only* #t))
              (goto-char (point-min))
              ;; Emacs's line offers the click only where `display-mouse-p'
              ;; is true (`simple.el:10789`): "Click or type M-RET ...".
              (insert (if (display-graphic-p)
                          "Click or type M-RET on a completion to select it.\n"
                          "Type M-RET on a completion to select it.\n"))
              (insert (string-append
                       "Type M-<down> or M-<up> to move point between "
                       "completions.\n\n")))))))

    (define *completion-setup-hook*
      ;; GNU Emacs's `completion-setup-hook': run at the end of
      ;; `display-completion-list', with the completions buffer current.
      ;;--------------------------------------------------------------
      (make-parameter (list completion-setup-function)))

    (define (run-completion-setup-hook! buffer)
      (for-each (lambda (hook) (hook buffer)) (*completion-setup-hook*)))

    (define (completions-header-string count)
      ;; GNU Emacs's `completions-header-format' with its one `%s' - the
      ;; number of candidates - filled in.
      ;;
      ;; Not through `format': the format string here is Emacs's, and its
      ;; directive is `%s' where Guile's `format' spells one `~A'. Writing
      ;; the substitution out keeps the variable the same variable, which
      ;; is the point of having it - Emacs's docstring is "The format
      ;; string may include one %s".
      ;;--------------------------------------------------------------
      (let* ((format-string (*completions-header-format*))
             (text (number->string count))
             (at (string-contains format-string "%s")))
        (if (not at)
            format-string
            (string-append (substring format-string 0 at)
                           text
                           (substring format-string (+ at 2)
                                      (string-length format-string))))))

    (define (insert-completions-header! buffer count)
      ;; The heading line, `N possible completions:' in the `shadow' face:
      ;; GNU Emacs's `completions-header-format', inserted before the
      ;; candidates.
      ;;--------------------------------------------------------------
      (when (*completions-header-format*)
        ;; The property range is in *positions*, so it starts where the
        ;; text will go - `point-max' before the insert - and ends where
        ;; it went: `point-max' after it.
        (let ((start (buffer-z buffer)))
          (with-current-buffer buffer (insert (completions-header-string count)))
          (put-text-property start (buffer-z buffer)
                             'face 'shadow buffer))))

    (define (insert-completion-cell! buffer candidate)
      ;; The core of GNU Emacs's `completion--insert': put CANDIDATE at
      ;; point with the `completion--string' property that says it *is*
      ;; a candidate. (Emacs's `completion-hilit-commonality' does the
      ;; two faces to the candidate *strings*; a string here cannot
      ;; carry a property, so the faces go straight on the buffer text.)
      ;;--------------------------------------------------------------
      (let ((start (buffer-z buffer)))
        (with-current-buffer buffer (insert candidate))
        (put-text-property start (buffer-z buffer)
                           'completion--string candidate buffer)
        (set-completion-line-faces!
         buffer start (+ start (string-length candidate)) #f)))

    (define (insert-completion-separator! buffer str)
      ;; Insert the text between cells - a row break or the padding to
      ;; the next column - and take the `completion--string' property
      ;; back off it. Inserting text at the end of a propertized run
      ;; lets that run's property extend over the new text here (the
      ;; engine's `adjust-intervals-for-insertion' grows the interval
      ;; across it), and Emacs's separators carry no property: a
      ;; candidate's start is found again by "the character before has
      ;; no property", which only works while the separator between two
      ;; cells stays clean.
      ;;--------------------------------------------------------------
      (let ((start (buffer-z buffer)))
        (with-current-buffer buffer (insert str))
        (remove-text-properties start (buffer-z buffer)
                                '(completion--string) buffer)))

    (define-custom *completions-format*
      ;; GNU Emacs's `completions-format': whether the candidates are
      ;; laid out across the window in columns or down the screen one
      ;; per line. `horizontal' is Emacs's default; `one-column' has no
      ;; arithmetic of its own, and what used to be this library's whole
      ;; layout is its `completion--insert-one-column'. Emacs's
      ;; `vertical' arrangement and the truncation of a list taller
      ;; than the window (`completions-max-height') are not implemented.
      ;;--------------------------------------------------------------
       'horizontal
      "Define the appearance and sorting of completions.
If the value is `vertical', display completions sorted vertically
in columns in the *Completions* buffer.
If the value is `horizontal', display completions sorted in columns
horizontally in alphabetical order, rather than down the screen.
If the value is `one-column', display completions down the screen
in one column."
      :type '(choice (const horizontal) (const vertical) (const one-column)) :version "23.2")

    (define (completion--insert-strings buffer completions)
      ;; GNU Emacs's `completion--insert-strings': how many columns the
      ;; window can take, and the candidates arranged in them. The
      ;; arithmetic is Emacs's, kept with it:
      ;;
      ;;  * LENGTH is the widest candidate;
      ;;  * WWIDTH is the window's width less a column, or 79 when the
      ;;    window is not on the screen (Emacs's fallback);
      ;;  * COLUMNS fits as many `(+ 2 LENGTH)' columns into the width
      ;;    as it can - at least two spaces between columns - and is
      ;;    halved against the number of candidates, so that no column
      ;;    is given fewer than two of them;
      ;;  * COLWIDTH is the width each column is laid out to.
      ;;--------------------------------------------------------------
      (when (pair? completions)
        (let* ((count (length completions))
               ;; ^ Emacs's `(length strings)' is read here, *before*
               ;; LENGTH is bound below, because Scheme has one
               ;; namespace where Emacs Lisp has two: there, `length'
               ;; the function and LENGTH the variable coexist, and the
               ;; count is asked without thinking about which is which.
               (length (apply max (map string-length completions)))
               (window (get-buffer-window buffer))
               (wwidth (if window (- (window-width window) 1) 79))
               (columns (min (max 1 (quotient wwidth (+ 2 length)))
                             (max 1 (quotient count 2))))
               (colwidth (quotient wwidth columns)))
          (case (*completions-format*)
            ((one-column)
             (completion--insert-one-column buffer completions))
            ((horizontal)
             (completion--insert-horizontal buffer completions length
                                            wwidth colwidth columns))
            (else
             (error "Unknown completion format" (*completions-format*)))))))

    (define (completion--insert-horizontal buffer completions length
                                           wwidth colwidth columns)
      ;; GNU Emacs's `completion--insert-horizontal': the candidates in
      ;; rows, each in its own column, each following cell padded out to
      ;; the next `colwidth' boundary. Emacs pads with a tab carrying a
      ;; `display' property that aligns the next character to the column
      ;; on redisplay; this editor has no display properties, so the
      ;; padding is literal spaces, which is what the screen shows
      ;; either way.
      ;;
      ;; A candidate that would run past the window's width starts a new
      ;; row. The column pointer advances by one `colwidth' - Emacs's
      ;; `(* colwidth (ceiling length colwidth))' - a whole number of
      ;; column widths, which is one, a column never being narrower than
      ;; LENGTH + 2.
      ;;--------------------------------------------------------------
      (let loop ((rest completions) (column 0) (first #t) (last #f))
        (if (null? rest)
            #f
            (let ((str (car rest)))
              (if (equal? last str)
                  ;; a (consecutive) duplicate is not shown twice
                  (loop (cdr rest) column first last)
                  (begin
                    (if first
                        #t
                        (if (< wwidth (+ column (max colwidth
                                                     (string-length str))))
                            ;; no room for STR at this column: next row
                            (begin
                              (insert-completion-separator! buffer "\n")
                              (set! column 0))
                            (insert-column-padding! buffer column)))
                    (insert-completion-cell! buffer str)
                    (loop (cdr rest) (+ column colwidth) #f str)))))))

    (define (completion--insert-one-column buffer completions)
      ;; GNU Emacs's `completion--insert-one-column': the candidates
      ;; down the screen, one per line, with no newline after the last -
      ;; Emacs's `(delete-char -1)', which deletes the final one
      ;; *backward*, so the cursor steps back across it first.
      ;;--------------------------------------------------------------
      (let loop ((rest completions))
        (if (null? rest)
            (begin
              ;; The separator after the last candidate comes off, and
              ;; point steps back across it - Emacs's `(delete-char -1)'
              ;; with point at the end.
              (with-current-buffer buffer
                (delete-region (- (buffer-z buffer) 1) (buffer-z buffer))))
            (begin
              (insert-completion-cell! buffer (car rest))
              (insert-completion-separator! buffer "\n")
              (loop (cdr rest))))))

    (define (insert-column-padding! buffer column)
      ;; Pad the current line out to COLUMN with spaces, so the next
      ;; candidate starts where its column says: the `(display
      ;; (space :align-to COLUMN))' Emacs puts on the tab between
      ;; candidates, which its redisplay draws exactly as these spaces.
      ;;--------------------------------------------------------------
      (let ((at (text-editor-cursor-column buffer)))
        (when (< at column)
          (insert-completion-separator!
           buffer (make-string (- column at) #\space)))))

    (define (display-completion-list completions common-substring)
      ;; GNU Emacs's `display-completion-list': fill the `*Completions*'
      ;; buffer with COMPLETIONS and answer with it.
      ;;
      ;; The layout is Emacs's: `completion--insert-strings' works out
      ;; how many columns fit the window and `completion--insert-horizontal'
      ;; writes the candidates into them. The lines that are not
      ;; candidates - the heading and the help - are why a candidate is
      ;; marked with a property rather than being "the line point is on".
      ;;
      ;; The one deliberate departure is where the faces go: `completion-
      ;; hilit-commonality' does them to the candidate *strings* in Emacs,
      ;; and a string here cannot carry a property, so they are put on
      ;; the buffer text here instead - see `insert-completion-cell!'.
      ;;
      ;; **It appends and does not erase**, which is Emacs's contract: the
      ;; C goes to `point-max' and inserts there, and what empties the list
      ;; is the *caller* - `temp-buffer-window-setup` (`window.el:91'), run
      ;; by `minibuffer-completion-help` through `with-current-buffer-window`.
      ;; The erase used to be here, which meant this function could not be
      ;; used the way Emacs's is, to add to a list already on screen.
      ;;--------------------------------------------------------------
      (let ((buffer (if (bufferp (*standard-output*))
                        (*standard-output*)
                        (get-buffer-create "*Completions*"))))
        (with-current-buffer buffer
          (goto-char (point-max))
          (*completions-common-substring* common-substring)
          (insert-completions-header! buffer (length completions))
          (completion--insert-strings buffer completions))
        ;; "At the end, this runs the normal hook
        ;; `completion-setup-hook'." (`minibuffer.el:2678') - run
        ;; *outside* the `with-current-buffer`, as Emacs runs it, so that
        ;; `completion-setup-function` sees the buffer that asked for the
        ;; completion as current. That is where
        ;; `completion-reference-buffer' comes from, and so where
        ;; `choose-completion` learns which minibuffer to insert into.
        ;;
        ;; The help goes in at the *top*, above the heading, which is
        ;; what Emacs's `completion-setup-function' does by going to
        ;; `point-min' and inserting there - and it leaves point just
        ;; after the help, on the heading line, with the candidates
        ;; below it, so the first `M-<down>' reaches the first one.
        ;;
        ;; This insertion in the *middle* of a buffer whose text
        ;; carries properties is the one that used to come apart: see
        ;; the note on `adjust-intervals-for-insertion' in
        ;; `(schemacs intervals)'.
        (run-completion-setup-hook! buffer)
        (set!buffer-read-only buffer #t)
        buffer))

    (define-custom *completions-max-height* #f
      "Maximum height for *Completions* buffer window."
      :type '(choice (const nil) natnum) :version "29.1")
    ;; ^ GNU Emacs's `completions-max-height': the most lines the
    ;; `*Completions*' window may have. Nil - Emacs's default - means
    ;; the window may grow to the frame.

    (define (completion-fitted-height buffer)
      ;; The height `completion-display-window' gives the `*Completions*'
      ;; window, as GNU Emacs's `fit-window-to-buffer' computes it: the
      ;; buffer's text *rows* plus its mode line, at least
      ;; `window-min-height', at most `*completions-max-height*' or -
      ;; that being nil - the frame's text area less a minimum for the
      ;; window above.
      ;;--------------------------------------------------------------
      ;; **The measure is the display's, not the line count.** Emacs
      ;; asks `window-text-pixel-size' (`window.el:10415') - how many
      ;; pixels the text will occupy *as drawn*, wrapped rows included -
      ;; and rounds to lines. This tree's `%count-lines' is the logical
      ;; line breaks, and a candidate line wider than the window wraps
      ;; into more rows than it has breaks: measured on a 60-column
      ;; window, a buffer of 3 logical lines is 5 display rows, and the
      ;; window fitted from the logical count left its last line under
      ;; the mode line - Chris's report. The walk
      ;; `window-line-rows-at' answers what the display will draw, one
      ;; line's rows at a time, which is the same question the C's
      ;; measure answers.
      ;;--------------------------------------------------------------
      (let* ((row-walk
              (let loop ((pos (buffer-beg buffer)) (rows 0))
                (if pos
                    (loop (line-next-start buffer pos)
                          (+ rows (window-line-rows-at
                                   (or (get-buffer-window buffer)
                                       (selected-window))
                                   pos)))
                    rows)))
             (needed (+ 1 row-walk))
             (max-height (or (*completions-max-height*)
                             (max 1
                                  (- (- (frame-height (*current-frame*)) 1)
                                     (window-min-height))))))
        (min (max (window-min-height) needed) max-height)))

    (define (completion-display-window buffer)
      ;; Put the `*Completions*' buffer in a window, and answer with the
      ;; window: GNU Emacs's `minibuffer-completion-help' displays the
      ;; list with `display-buffer-at-bottom' in place of
      ;; `display-buffer-use-some-window'. Two things follow that the
      ;; plain `display-buffer' does not do:
      ;;
      ;;  * the list is shown in the bottom-most window that already
      ;;    shows it, or in a *new* window split off the frame's root -
      ;;    `split-main-window-below', Emacs's `(split-window
      ;;    (window-main-window))' - so the list is always a full-width
      ;;    window at the bottom of the frame, never an unrelated window
      ;;    taken over, and never one half of a split;
      ;;  * the window is made before the buffer is filled, so the
      ;;    layout can read the window's *width* - which is Emacs's
      ;;    order too (its `body-function' fills after the window is
      ;;    displayed). `completion-fit-window', which the caller runs
      ;;    after filling, sizes it to the list.
      ;;--------------------------------------------------------------
      (let* ((windows (window-list))
             (bottom (and (pair? windows)
                          (list-ref windows (- (length windows) 1)))))
        (if (and bottom (eq? (window-buffer bottom) buffer))
            (begin
              ;; `display-buffer-at-bottom` reuses that window with
              ;; `window--display-buffer ... 'reuse` (`window.el:9102`),
              ;; which records the quit-restore parameter.
              (display-buffer-record-window 'reuse bottom buffer)
              (record-buffer! buffer)
              bottom)
            ;; ... and the split arm records 'window, which is what puts
            ;; the *previously selected* window - the minibuffer - in the
            ;; parameter that `quit-window` selects afterwards.
            (let ((window (split-main-window-below buffer (window-min-height))))
              (display-buffer-record-window 'window window buffer)
              window))))

    (define (completion-fit-window buffer)
      ;; Size the `*Completions*' window to its list, and answer with it:
      ;; GNU Emacs's `completions--fit-window-to-buffer', run by the
      ;; display's `window-height' after the buffer is filled. A window
      ;; whose height already fits is kept; one that does not is replaced
      ;; by a fresh split at the fitted height - the replacement is just
      ;; this editor's way of resizing, and nothing is drawn between the
      ;; two.
      ;;--------------------------------------------------------------
      (let* ((needed (completion-fitted-height buffer))
             (window (get-buffer-window buffer)))
        (if (and window (= (window-height window) needed))
            window
            (begin
              (when (and window (< 1 (length (window-list))))
                (delete-window window))
              (let ((window (split-main-window-below buffer needed)))
                ;; A replacement is a *new* window, so its quit-restore
                ;; record is the 'window kind; the deleted one's went
                ;; with it.
                (display-buffer-record-window 'window window buffer)
                window)))))

    ;;----------------------------------------------------------------
    ;; Choosing from the completion list
    ;;
    ;; GNU Emacs's `choose-completion' and `choose-completion-string'
    ;; (`simple.el:10573', `:10653'). The piece that matters to a user:
    ;; choosing a file candidate inserts it into the minibuffer that
    ;; asked, *exits* that minibuffer unless the choice leads to more
    ;; completions (a directory), and takes the completion window away -
    ;; `quit-window`, whose `quit-restore` parameter puts the selection
    ;; back on the minibuffer window. The old port inserted without
    ;; exiting and then deleted the window by hand, so RET left the
    ;; prompt alive with the cursor in a regular buffer.
    ;;------------------------------------------------------------------

    (define *completion-no-auto-exit* (make-parameter #f))
    ;; ^ GNU Emacs's `completion-no-auto-exit' (`simple.el:10129'):
    ;; "Non-nil means `choose-completion-string' should never exit the
    ;; minibuffer." `choose-completion' `let'-binds it for its NO-EXIT
    ;; argument, so it is a parameter.

    (define *choose-completion-string-functions* (make-parameter '()))
    ;; ^ GNU Emacs's `choose-completion-string-functions'
    ;; (`simple.el:10645'): "Functions that may override the normal
    ;; insertion of a completion choice." A hook, so a parameter.

    (define completion-list-insert-choice-function completion--replace)
    ;; ^ GNU Emacs's `completion-list-insert-choice-function'
    ;; (`simple.el:10136'): "Function to use to insert the text chosen
    ;; in *Completions*." Emacs `setq-local`s it in the completions
    ;; buffer; here the buffer-local slot holds a per-buffer override and
    ;; this is the global default the reader falls back on.

    (define choose-completion-deselect-if-after #f)
    ;; ^ GNU Emacs's `choose-completion-deselect-if-after'
    ;; (`simple.el:10552'): whether `choose-completion' uses the
    ;; `completion--string` at the event's position alone instead of the
    ;; whole candidate run. A plain variable, as Emacs `defvar`s it.

    (define (completion-list-candidate-at-point . args)
      ;; GNU Emacs's `completion-list-candidate-at-point'
      ;; (`simple.el:10557'): "Candidate string and bounds at PT in
      ;; completions buffer. The return value has the format (STR BEG
      ;; END)." The optional argument PT defaults to point.
      ;;--------------------------------------------------------------
      (let ((pt (or (and (pair? args) (car args)) (point))))
        (if (cond ((and (/= pt (point-max))
                        (get-text-property pt 'completion--string))
                   (set! pt (+ pt 1))
                   #t)
                  ((and (/= pt (point-min))
                        (get-text-property (- pt 1) 'completion--string))
                   #t)
                  (else #f))
            (begin
              (set! pt (or (previous-single-property-change
                            pt 'completion--string)
                           pt))
              (list (get-text-property pt 'completion--string)
                    pt
                    (or (next-single-property-change pt 'completion--string)
                        (point-max))))
            ;; Emacs's nil: a `when` that does not fire is the
            ;; unspecified value here, which is true.
            #f)))

    (define (choose-completion-guess-base-position string)
      ;; GNU Emacs's `choose-completion-guess-base-position'
      ;; (`simple.el:10615'): "Delete the longest partial match for
      ;; STRING that can be found before POINT." It *answers* the
      ;; position it would delete to; the name is Emacs's own.
      ;;--------------------------------------------------------------
      (save-excursion
        (let ((opoint (point)))
          ;; Try moving back by the length of the string.
          (goto-char (max (- (point) (string-length string))
                          (minibuffer-prompt-end)))
          ;; See how far back we were actually able to move. That is the
          ;; upper bound on how much we can match and delete.
          (let ((len (- opoint (point))))
            (when (*completion-ignore-case*)
              (set! string (string-downcase string)))
            (let loop ()
              (when (and (> len 0)
                         (let ((tail (buffer-substring (point) opoint)))
                           (when (*completion-ignore-case*)
                             (set! tail (string-downcase tail)))
                           (not (string=? tail (substring string 0 len)))))
                (set! len (- len 1))
                (forward-char 1)
                (loop)))
            (point)))))

    (define-command (choose-completion . args)
      "Choose the completion at point.
If EVENT, use EVENT's position to determine the starting position.
With prefix argument NO-EXIT, insert the completion at point to the
minibuffer, but don't exit the minibuffer.  When the prefix argument
is not provided, then whether to exit the minibuffer depends on the value
of `completion-no-auto-exit`.
If NO-QUIT is non-nil, insert the completion at point to the
minibuffer, but don't quit the completions window."
      ;; GNU Emacs's `choose-completion' (`simple.el:10573'). It is the
      ;; command `completion-list-mode-map` binds RET to.
      ;;
      ;; Emacs runs `mouse-leave-buffer-hook` first "In case this is run
      ;; via the mouse, give temporary modes such as isearch a chance to
      ;; turn off"; nothing in this tree turns a temporary mode on from
      ;; the mouse, so there is no hook to run.
      ;;--------------------------------------------------------------
      (interactive (list (*last-nonmenu-event*) (current-prefix-arg)))
      (let* ((event (and (pair? args) (car args)))
             (no-exit (and (pair? args) (pair? (cdr args)) (cadr args)))
             (no-quit (and (pair? args) (pair? (cdr args))
                           (pair? (cddr args)) (caddr args)))
             (posn (event-start event))
             (ed (window-buffer (posn-window posn))))
        (with-current-buffer ed
          (let* ((buffer (buffer-local-value ed 'completion-reference-buffer #f))
                 (base-position (buffer-local-value ed 'completion-base-position #f))
                 (insert-function
                  (or (buffer-local-value ed 'completion-list-insert-choice-function #f)
                      completion-list-insert-choice-function))
                 (*completion-no-auto-exit*
                  (if no-exit #t (*completion-no-auto-exit*)))
                 (choice
                  (let ((candidate
                         (if choose-completion-deselect-if-after
                             (get-text-property (posn-point posn)
                                                'completion--string)
                             (let ((at (completion-list-candidate-at-point
                                        (posn-point posn))))
                               (and at (car at))))))
                    (if candidate candidate (error "No completion here")))))
            (unless (buffer-live-p buffer)
              (error "Destination buffer is dead"))
            (unless no-quit
              (quit-window #f (posn-window posn)))
            (choose-completion-string
             choice buffer
             (or base-position
                 ;; If all else fails, just guess.
                 (list (choose-completion-guess-base-position choice)))
             insert-function)))))

    (define (choose-completion-string choice . args)
      "Switch to BUFFER and insert the completion choice CHOICE.
BASE-POSITION says where to insert the completion.
INSERT-FUNCTION says how to insert the completion and falls
back on `completion-list-insert-choice-function' when nil."
      ;; GNU Emacs's `choose-completion-string' (`simple.el:10653').
      ;; If BUFFER is the minibuffer, exit the minibuffer unless it is
      ;; reading a file name and CHOICE is a directory, or
      ;; `completion-no-auto-exit' is non-nil.
      ;;--------------------------------------------------------------
      (let* ((buffer (or (and (pair? args) (car args))
                         (buffer-local-value (current-buffer)
                                             'completion-reference-buffer #f)))
             (base-position (and (pair? args) (pair? (cdr args)) (cadr args)))
             (insert-function (and (pair? args) (pair? (cdr args))
                                   (pair? (cddr args)) (caddr args)))
             (mini-p (and buffer (*minibuffer*)
                          (eq? buffer (minibuffer-editor (*minibuffer*))))))
        ;; If BUFFER is a minibuffer, barf unless it's the currently
        ;; active minibuffer.
        (if (and mini-p
                 (not (let ((w (active-minibuffer-window)))
                        (and w (eq? buffer (window-buffer w))))))
            (error "Minibuffer is not active for completion")
            (begin
              ;; Set buffer so buffer-local
              ;; `choose-completion-string-functions` works.
              (set-buffer buffer)
              (unless (run-hook-with-args-until-success
                       *choose-completion-string-functions*
                       ;; The fourth arg used to be `mini-p` but was
                       ;; useless (since minibufferp can be used on the
                       ;; `buffer` arg) and indeed unused.
                       choice buffer base-position #f)
                ;; Insert the completion into the buffer where it was
                ;; requested.
                (let ((insert (or insert-function
                                  completion-list-insert-choice-function)))
                  (insert (or (and (pair? base-position)
                                   (car base-position))
                              (point))
                          (or (and (pair? base-position)
                                   (pair? (cdr base-position))
                                   (cadr base-position))
                              (point))
                          choice))
                ;; Update point in the window that BUFFER is showing in.
                (let ((window (get-buffer-window buffer #t)))
                  (when window
                    (set-window-point! window (point))))
                ;; If completing for the minibuffer, exit it with this
                ;; choice.
                (and (not (*completion-no-auto-exit*))
                     mini-p
                     (*minibuffer-completion-table*)
                     ;; If this is reading a file name, and the file name
                     ;; chosen is a directory, don't exit the minibuffer.
                     (let* ((result (buffer-substring (field-beginning) (point)))
                            (bounds (completion-boundaries
                                     result
                                     (*minibuffer-completion-table*)
                                     (*minibuffer-completion-predicate*)
                                     "")))
                       (if (= (car bounds) (string-length result))
                           ;; The completion chosen leads to a new set of
                           ;; completions (e.g. it's a directory): don't
                           ;; exit the minibuffer yet.
                           (begin
                             (let ((mini (active-minibuffer-window)))
                               (when mini (select-window mini)))
                             ;; `minibuffer-auto-raise` is not carried;
                             ;; there is a `raise-frame`, but no option
                             ;; asking for it here.
                             #f)
                           (exit-minibuffer)))))))))

    (define completion-list-mode-map
      ;; GNU Emacs's `completion-list-mode-map' (`simple.el:10110').
      ;; Its parent is `special-mode-map` - which `define-derived-mode`
      ;; installs when `completion-list-mode` runs, and which is where
      ;; `q` (quit-window), SPC and DEL come from.
      ;;
      ;; RET is `"\C-m"` in Emacs; `kbd` makes RET and C-m the same
      ;; event here, so the one binding is stated under its Emacs name.
      ;;
      ;; Not carried, with what each waits for: the mouse bindings
      ;; (`mouse-2`, `follow-link`, `down-mouse-2` - the completion
      ;; commands take events already, but the terminal has no mouse and
      ;; no test drives one), `next-completion`/`previous-completion`
      ;; and the `M-<up>`/`M-<down>` pair (`minibuffer-next-completion`
      ;; exists, these line commands do not), `delete-completion-window`
      ;; (not ported), `kill-current-buffer` (`z`) and
      ;; `switch-to-minibuffer` (`M-g M-c`).
      ;;--------------------------------------------------------------
      (let ((map (km:keymap '*completion-list-mode-map*)))
        (define-key map (kbd "C-m") choose-completion)
        map))

    (define completion-list-mode-hook (make-parameter '()))
    ;; ^ `completion-list-mode-hook`, made by `define-derived-mode` in
    ;; Emacs's `(define-derived-mode completion-list-mode nil "Completion
    ;; List")`; here the macro takes it, and it is a parameter like every
    ;; hook so `add-hook` can reach it.

    (define-derived-mode (completion-list-mode special-mode "Completion List"
                                               completion-list-mode-map
                                               completion-list-mode-hook)
      "Major mode for buffers showing lists of possible completions.
Type \\<completion-list-mode-map>\\[choose-completion] in the completion list\
 to select the completion near point.
Or click to select one with the mouse.

See the `completions-format' user option to control how this
buffer is formatted.

\\{completion-list-mode-map}"
      #f)

    ;;----------------------------------------------------------------
    ;; Messages in the echo area while the minibuffer is being read
    ;;
    ;; GNU Emacs's `minibuffer-message' (`minibuffer.el:812'), the
    ;; overlay it draws with, and the two functions `message` is routed
    ;; through while a prompt is up. The echo area is a window and its
    ;; buffer is drawn by the display layer; what is here is what a
    ;; message put there *says* and how long it stays.
    ;;
    ;; **Why an overlay.** The echo area's row is showing the prompt -
    ;; the very text the user is typing into - so a message written into
    ;; the echo buffer would hide it. `minibuffer.el` puts an
    ;; `after-string` on an empty overlay at the end of the minibuffer
    ;; instead, and the row builder draws it after the text. That is the
    ;; same mechanism Emacs uses, and this tree's renderer already draws
    ;; overlay strings.

    (define *minibuffer-message-timeout*
      ;; GNU Emacs's `minibuffer-message-timeout': how long a message
      ;; shown while the minibuffer is being read stays in the echo
      ;; area, in seconds, or #f for one that stays until the next key.
      ;; Emacs's default is two, set in `keyboard.c'.
      ;;--------------------------------------------------------------
      (make-parameter 2))

    (define *completion-show-inline-help*
      ;; GNU Emacs's `completion-show-inline-help': whether the
      ;; completion commands say what they found in the echo area.
      ;;--------------------------------------------------------------
      (make-parameter #t))

    (define (message-enclosed? message)
      ;; Whether MESSAGE is already written the way this function
      ;; writes one - some spaces, then `[...]' - which is the test GNU
      ;; Emacs makes with the regexp `"\\` *\\[.+\\]\\'"' before
      ;; enclosing it again.
      ;;--------------------------------------------------------------
      (let loop ((i 0))
        (cond
         ((= i (string-length message)) #f)
         ((char=? (string-ref message i) #\space) (loop (+ 1 i)))
         ((char=? (string-ref message i) #\[)
          (and (< 2 (- (string-length message) i))
               (char=? (string-ref message (- (string-length message) 1))
                       #\])))
         (else #f))))

    (define *minibuffer-message-properties* (make-parameter '()))
    ;; ^ GNU Emacs's `minibuffer-message-properties`
    ;; (`minibuffer.el:797`): "Text properties added to the text shown by
    ;; `minibuffer-message'." Nil by default.

    (define-custom *minibuffer-message-clear-timeout* #f
      "How long to display an echo-area message when the minibuffer is active.
If the value is a number, it is the time in seconds after which to
remove the echo-area message from the active minibuffer.
If the value is not a number, such messages are never removed,
and their text is displayed until the next input event arrives.
Unlike `minibuffer-message-timeout' used by `minibuffer-message',
this option affects the pair of functions `set-minibuffer-message'
and `clear-minibuffer-message' called automatically via
`set-message-function' and `clear-message-function'."
      :type '(choice (const :tag "Never time out" nil) (integer :tag "Wait for the number of seconds" 2)) :version "27.1")
    ;; ^ GNU Emacs's `minibuffer-message-clear-timeout`
    ;; (`minibuffer.el:864`): how long a message routed through
    ;; `message` stays while a prompt is up. A number is a timeout; nil,
    ;; the default, leaves it until the next input event.

    (define *minibuffer--message-overlay* (make-parameter #f))
    (define *minibuffer--message-timer* (make-parameter #f))
    ;; ^ `minibuffer--message-overlay` and `minibuffer--message-timer`
    ;; (`minibuffer.el:799`, `:801`): the text on screen and the timer
    ;; that takes it down. Both are parameters because Emacs's are
    ;; ordinary variables that commands `let`-bind - `minibuffer-message`
    ;; sets them, and `clear-message-function` reads them from outside
    ;; any lexical scope.

    (define (minibuffer--message-overlay-pos)
      ;; GNU Emacs's `minibuffer--message-overlay-pos` (`minibuffer.el`):
      ;; "Return position where minibuffer message functions shall put
      ;; message overlay." The first position carrying a non-nil
      ;; `minibuffer-message` text property, or the end of the buffer.
      ;;--------------------------------------------------------------
      (let ((ed (and (*minibuffer*) (minibuffer-editor (*minibuffer*)))))
        (if (not ed)
            (point-max)
            (with-current-buffer ed
              (let loop ((p (point)))
                (cond ((= p (point-max)) p)
                      ((get-text-property p 'minibuffer-message ed) p)
                      (else (loop (+ p 1)))))))))

    (define (minibuffer--delete-message-overlay)
      ;; GNU Emacs's `minibuffer--delete-message-overlay`
      ;; (`minibuffer.el:804`): take the message overlay down and cancel
      ;; the timer that would have taken it down.
      ;;--------------------------------------------------------------
      (let ((overlay (*minibuffer--message-overlay*))
            (timer (*minibuffer--message-timer*)))
        (when overlay (delete-overlay overlay))
        (*minibuffer--message-overlay* #f)
        (when timer (cancel-timer timer))
        (*minibuffer--message-timer* #f)))

    (define (%minibuffer-message-enclose message)
      ;; The `[...]' the two message functions put round a message that
      ;; is not already written that way (`minibuffer.el:839`, `:915`):
      ;; "Enclose MESSAGE in [...] if it is not yet enclosed."
      ;;--------------------------------------------------------------
      (if (message-enclosed? message)
          message
          (string-append " [" message "]")))

    (define (%minibuffer-message-put message timeout)
      ;; The half the two functions share: put MESSAGE after the text as
      ;; an overlay's `after-string`, arm TIMEOUT if there is one, and
      ;; record both so that `minibuffer--delete-message-overlay` can
      ;; take them down.
      ;;
      ;; `priority 1100` is Emacs's (`minibuffer.el:851`): the message
      ;; must be drawn before any other overlay string at the end of the
      ;; text, or a long one could be pushed out of the window.
      ;;--------------------------------------------------------------
      (minibuffer--delete-message-overlay)
      (let ((pos (minibuffer--message-overlay-pos))
            (ed (minibuffer-editor (*minibuffer*))))
        (let ((overlay (with-current-buffer ed (make-overlay pos pos #f #t #t))))
          (with-current-buffer ed
            (overlay-put overlay 'after-string message)
            (overlay-put overlay 'priority 1100))
          (*minibuffer--message-overlay* overlay)
          ;; `(run-at-time (or minibuffer-message-timeout 1000000) nil
          ;; #'minibuffer--delete-message-overlay)` - always armed, and a
          ;; timeout of 0 fires at once. `set-minibuffer-message` arms its
          ;; own only `(when (numberp minibuffer-message-clear-timeout))`,
          ;; which is the caller's business: TIMEOUT is #f for never.
          (when (number? timeout)
            (*minibuffer--message-timer*
             (run-at-time timeout #f minibuffer--delete-message-overlay))))))

    (define (minibuffer-message text . args)
      ;; GNU Emacs's `minibuffer-message' (`minibuffer.el:812'): show
      ;; MESSAGE at the end of what has been typed, without hiding it,
      ;; and take it down again after `minibuffer-message-timeout'
      ;; seconds or at the next key, whichever comes first.
      ;;
      ;; **The argument is TEXT and not MESSAGE**, which is Emacs's name
      ;; for it: Scheme is a Lisp-1, so a parameter called MESSAGE would
      ;; hide the `message` this function *calls* in its first branch -
      ;; the C's `(apply #'message message args)` - and the string would
      ;; be applied. Same class as `newline` being spelled
      ;; `insert-newline` in `simple.scm`.
      ;;
      ;; **Called when no minibuffer is being read it is plain
      ;; `message`** - the echo area is not showing a prompt, so there is
      ;; nothing to show the text *after*. The C's whole first line:
      ;;
      ;;   (if (not (minibufferp (current-buffer) t))
      ;;       (apply #'message message args)
      ;;--------------------------------------------------------------
      (if (not (minibufferp))
          (apply message (if (pair? args) (apply format #f text args) text) '())
          ;; Elisp's `if` takes a body on the else side; Scheme's does not,
          ;; so the C's four statements are one `begin`.
          (begin
            (minibuffer--delete-message-overlay)
            ;; `(message nil)` - "Clear out any old echo-area message to
            ;; make way for our new thing" (`minibuffer.el:836`).
            (set!frame-message (*current-frame*) "")
            (let ((shown (%minibuffer-message-enclose text)))
              (when (pair? args) (set! shown (apply format #f shown args)))
              (%minibuffer-message-put
               shown
               (or (*minibuffer-message-timeout*) 1000000))))))

    (define (set-minibuffer-message frame message)
      ;; GNU Emacs's `set-minibuffer-message' (`minibuffer.el:899'): the
      ;; `set-message-function` that makes `message` work while a prompt
      ;; is up. It answers true - "the message was handled specially by
      ;; this function" - when a minibuffer window is live on FRAME's
      ;; selected frame, so the echo buffer is not touched at all.
      ;;
      ;; The docstring is Emacs's: "Temporarily display MESSAGE at the
      ;; end of the active minibuffer window." The C calls it through
      ;; `Vset_message_function` (`xdisp.c:13585`), which this tree
      ;; reaches from `set!frame-message`.
      ;;--------------------------------------------------------------
      (let ((mini (and (eq? frame (*current-frame*))
                       frame
                       (frame-minibuffer-window frame))))
        (and mini
             (window-buffer mini)
             (*minibuffer*)
             ;; "the active minibuffer" is one whose window is not
             ;; showing the empty ` *Minibuf-0*'
             (not (eq? (window-buffer mini) (*minibuf-0*)))
             (begin
               (let ((text (%minibuffer-message-enclose message)))
                 (%minibuffer-message-put
                  text (*minibuffer-message-clear-timeout*)))
               ;; "Return t telling the caller that the message was
               ;; handled specially by this function."
               #t))))

    (define (clear-minibuffer-message frame)
      ;; GNU Emacs's `clear-minibuffer-message' (`minibuffer.el:1045`):
      ;; "Clear echo-area message when the minibuffer is active." It is
      ;; `clear-message-function`, so `clear_message` reaches it
      ;; (`xdisp.c:13644`) - and this tree reaches it from
      ;; `set!frame-message` with an empty string, which is what the
      ;; command loop does at the start of every command.
      ;;--------------------------------------------------------------
      (minibuffer--delete-message-overlay)
      #f)

    ;; **`message` is routed through these while a prompt is up.**
    ;; `minibuffer.el` ends its own definition of them with
    ;;
    ;;   (setq set-message-function 'set-message-functions)
    ;;   (setq clear-message-function 'clear-minibuffer-message)
    ;;
    ;; - the first being a list of handlers, of which
    ;; `set-minibuffer-message` is the only one here. The seam in
    ;; `(schemacs frame)` hands each the frame as well, because
    ;; that is where this tree's echo area lives.
    (*set-message-function* set-minibuffer-message)
    (*clear-message-function* clear-minibuffer-message)

    (define (completion--message msg)
      ;; GNU Emacs's `completion--message': the "No match", "Sole
      ;; completion" and "Complete, but not unique" messages of the
      ;; completion commands, said only when
      ;; `completion-show-inline-help' allows it.
      ;;--------------------------------------------------------------
      (when (*completion-show-inline-help*) (minibuffer-message msg)))

    ;;----------------------------------------------------------------
    ;; The completions window, on the way out
    ;;
    ;; GNU Emacs removes the `*Completions*' window when the minibuffer
    ;; exits, whatever took it out of the minibuffer - RET, C-g, or a
    ;; command that left on its own. Two functions do it there and it
    ;; does the second one here; see `MINIBUFFER-RESTORE-WINDOWS' below
    ;; for why.

    (define (completions-window)
      ;; The window showing the `*Completions*' buffer, or #f when it
      ;; is not on the screen: the window half of GNU Emacs's
      ;; `minibuffer--completions-visible'.
      ;;--------------------------------------------------------------
      (let ((buffer (get-buffer "*Completions*")))
        (and buffer (get-buffer-window buffer))))

    (define (minibuffer-hide-completions)
      ;; GNU Emacs's `minibuffer-hide-completions': get rid of an
      ;; out-of-date `*Completions*' buffer. Emacs buries the buffer in
      ;; the window; the window itself goes when the window
      ;; configuration is restored on the way out of the minibuffer,
      ;; and this project has no window configurations, so the window
      ;; is taken away here as well. Leaving it would leave the frame
      ;; split after the completion was over.
      ;;
      ;; The buffer stays alive - buried, where `C-x b' can reach it -
      ;; because that is what Emacs does with it.
      ;;--------------------------------------------------------------
      (let ((buffer (get-buffer "*Completions*")))
        (when buffer
          (let ((window (get-buffer-window buffer)))
            ;; A sole window cannot be deleted, and must not be: if the
            ;; completions buffer was put in the frame's only window,
            ;; burying it is all there is to do.
            (when (and window (< 1 (length (window-list))))
              (delete-window window)))
          (bury-buffer buffer))))

    (define (minibuffer-restore-windows)
      ;; GNU Emacs's `minibuffer-restore-windows', which is on
      ;; `minibuffer-exit-hook'. In Emacs it is the *second* of two
      ;; routes: when `read-minibuffer-restore-windows' is nil the hook
      ;; removes at least the `*Completions*' window, and when it is
      ;; non-nil - the default - `read_minibuffer' instead restores the
      ;; window configuration it recorded on the way in, which removes
      ;; it just as surely. This project has no window configurations,
      ;; so it takes the first route for every exit, and that is
      ;; equivalent for the window this is about.
      ;;--------------------------------------------------------------
      (minibuffer-hide-completions))

    (define *minibuffer-setup-hook* (make-parameter '()))
    ;; ^ GNU Emacs's `minibuffer-setup-hook' (`minibuf.c':2564): "Normal
    ;; hook to run when entering the minibuffer." `read_minibuf' runs it
    ;; after the prompt and the initial input are in place and the
    ;; minibuffer's keymap is bound, and before the recursive edit
    ;; (minibuf.c:912) - so it runs with the minibuffer current and can
    ;; still see what is in it. It is what
    ;; `minibuffer-lazy-highlight-setup' adds its hook to.

    (define *minibuffer-exit-hook* (make-parameter (list minibuffer-restore-windows)))
    ;; ^ GNU Emacs's `minibuffer-exit-hook': run when a minibuffer is
    ;; left. It is a `make-parameter' holding the list of procedures
    ;; rather than a global list, so a caller can bind it the way Emacs
    ;; lets a caller add to it.

    ;;----------------------------------------------------------------
    ;; Moving through the completions
    ;;
    ;; GNU Emacs's `minibuffer-next-completion' and its neighbours: the
    ;; cursor moves through the `*Completions*' buffer while point stays
    ;; in the minibuffer, and RET then takes the candidate it is on.
    ;; Emacs lays the candidates out in columns and walks the cells by
    ;; their text property; so does `move-completions' below, which is
    ;; Emacs's `next-column-completion' for a horizontal format.

    (define *completions-highlight-range* #f)
    ;; ^ The range of the completions buffer currently carrying the
    ;; `completions-highlight' face, or #f: what has to have the face
    ;; taken off it when the selection moves. GNU Emacs marks the
    ;; selected candidate with a `cursor-face' text property and lets
    ;; the display decide; this editor's display reads `face', so the
    ;; selection is written as a face here and the old one has to be
    ;; cleared by hand.

    (define (clear-completions-selection!)
      ;; Take the selection face off whatever had it: GNU Emacs's
      ;; `completions--clear-selection' is where point is moved off the
      ;; candidate, and this is the face that says which candidate that
      ;; was.
      ;;--------------------------------------------------------------
      (when *completions-highlight-range*
        (let* ((buffer (get-buffer "*Completions*"))
               (range *completions-highlight-range*))
          (when buffer
            ;; put the line's own highlighting back, not nothing
            (set-completion-line-faces! buffer (car range) (cdr range) #f)))
        (set! *completions-highlight-range* #f)))

    (define (show-completions-selection! buffer)
      ;; Put the selection face on the cell point is on - just that
      ;; cell, not the row, which shared its line with the cells around
      ;; it once the candidates went into columns. GNU Emacs puts a
      ;; `cursor-face' property there and lets the display decide; this
      ;; editor's display reads `face'.
      ;;--------------------------------------------------------------
      (clear-completions-selection!)
      (let* ((start (buffer-pt buffer))
             (end (completion--cell-end buffer start)))
        (when (< start end)
          (set-completion-line-faces! buffer start end #t)
          (set! *completions-highlight-range* (cons start end)))))

    (define (completion-start-at? buffer i)
      ;; Whether I is the first character of a completion cell: it
      ;; carries the `completion--string' property and the character
      ;; before it does not. Cells are what the horizontal layout put
      ;; on the row, and the spaces between them are what keeps this
      ;; test from being true inside one.
      ;;--------------------------------------------------------------
      (and (get-text-property i 'completion--string buffer)
           (or (= i 0)
               (not (get-text-property (- i 1) 'completion--string
                                       buffer)))))

    (define (completion-next-cell-start buffer from)
      ;; The first completion cell start after FROM, or #f: GNU Emacs's
      ;; `next-column-completion' founds its walk on the text property
      ;; each candidate was written with, and so does this - an index
      ;; kept where it is through the help insertion and the layout.
      ;;--------------------------------------------------------------
      (let ((last (buffer-z buffer)))
        (let loop ((i (+ from 1)))
          (cond ((>= i last) #f)
                ((completion-start-at? buffer i) i)
                (else (loop (+ i 1)))))))

    (define (first-completion-start buffer)
      ;; GNU Emacs's `first-completion` (`simple.el:10244`): "Move to the
      ;; first item in the completions buffer." The position that command
      ;; would leave point on, which is where a wrapping `M-<down>` goes.
      ;; The help and heading lines above the first candidate carry no
      ;; `completion--string`, so this is the first index that does.
      ;;--------------------------------------------------------------
      (let loop ((i (buffer-beg buffer)))
        (cond ((>= i (buffer-z buffer)) #f)
              ((completion-start-at? buffer i) i)
              (else (loop (+ i 1))))))

    (define (last-completion-start buffer)
      ;; GNU Emacs's `last-completion` (`simple.el:10260`), for the
      ;; horizontal format: the start of the last candidate in the
      ;; buffer.
      ;;--------------------------------------------------------------
      (let loop ((i (- (buffer-z buffer) 1)))
        (cond ((< i (buffer-beg buffer)) #f)
              ((completion-start-at? buffer i) i)
              (else (loop (- i 1))))))

    (define (completion-previous-cell-start buffer from)
      ;; The last completion cell start before FROM, or #f.
      ;;--------------------------------------------------------------
      (let loop ((i (- from 1)))
        (cond ((< i (buffer-beg buffer)) #f)
              ((completion-start-at? buffer i) i)
              (else (loop (- i 1))))))

    (define (completion--cell-end buffer start)
      ;; One past the last character of the cell START starts: GNU
      ;; Emacs's `completion--move-to-candidate-end', which is where a
      ;; selection face stops on its cell.
      ;;--------------------------------------------------------------
      (let ((last (buffer-z buffer))
            (value (get-text-property start 'completion--string buffer)))
        (let loop ((i (+ start 1)))
          (cond ((>= i last) i)
                ((not (equal? value (get-text-property i 'completion--string
                                                       buffer)))
                 i)
                (else (loop (+ i 1)))))))

    (define (move-completions n)
      ;; Move the `*Completions*' buffer's point N candidates, through
      ;; the cells the layout arranged them in, and mark the one that is
      ;; on. This is GNU Emacs's `next-column-completion` for a
      ;; `horizontal' format: the next cell is the next in the buffer,
      ;; which is the next column of the row and then the first of the
      ;; next.
      ;;
      ;; **The ends wrap.** `completion-auto-wrap` (`simple.el:10169')
      ;; defaults to t, and with it `next-column-completion` goes to
      ;; `first-completion` when there is no next candidate and to
      ;; `last-completion` when there is no previous one - so `M-<down>`
      ;; at the bottom comes back to the top, and the window scrolls up
      ;; to it. This port used to clamp at both ends, on the reading that
      ;; the variable was nil; it is not.
      ;;
      ;; **There is always a window to move in**: GNU Emacs's
      ;; `with-minibuffer-completions-window` (`minibuffer.el:5334`)
      ;; makes one with `minibuffer-completion-help` when none is up.
      ;;
      ;; Point starts on the heading line, above the first candidate, so
      ;; the first move finds the first cell and the moves after it walk
      ;; the cells in display order.
      ;;--------------------------------------------------------------
      (unless (completions-window)
        (minibuffer-completion-help))
      (let ((buffer (get-buffer "*Completions*")))
        (when buffer
          (let loop ((left (abs n)) (step (if (< n 0) -1 1)))
            (if (= left 0)
                #f
                (let ((next (if (< step 0)
                                (completion-previous-cell-start
                                 buffer (buffer-pt buffer))
                                (completion-next-cell-start
                                 buffer (buffer-pt buffer)))))
                  (cond
                   (next
                    (set-point buffer next)
                    (loop (- left 1) step))
                   ((*completion-auto-wrap*)
                    (let ((wrapped (if (< step 0)
                                       (last-completion-start buffer)
                                       (first-completion-start buffer))))
                      (if wrapped
                          (begin (set-point buffer wrapped)
                                 (loop (- left 1) step))
                          (loop 0 step))))
                   (else (loop 0 step))))))
          ;; the window is a view of the buffer, so its point follows
          (let ((window (completions-window)))
            (when window
              (set-window-point! window (buffer-pt buffer))
              ;; **The window follows the selection.** GNU Emacs's
              ;; `with-minibuffer-completions-window` (`minibuffer.el:5334`)
              ;; *selects* the completions window and moves point in it,
              ;; and redisplay then keeps that window's point visible -
              ;; which is why `M-<down>` scrolls once the selection
              ;; reaches the bottom. The window is not selected here, and
              ;; this display scrolls only the selected window
              ;; (`render!`'s `scroll-to-cursor!` call at `xdisp`'s
              ;; selection), so the same decision is made for this one
              ;; directly.
              (scroll-to-cursor! window)))
          (show-completions-selection! buffer))))

    (define (completion--selected-candidate)
      ;; GNU Emacs's `completion--selected-candidate': the candidate the
      ;; completions window's point is on, or #f when there is none - a
      ;; line of the heading or of the help is not one.
      ;;
      ;; Emacs reads the `completion--string' text property the candidate
      ;; was written with, and this reads the same property, which is what
      ;; `display-completion-list' puts on each candidate line.
      ;;--------------------------------------------------------------
      (let ((buffer (and (completions-window) (get-buffer "*Completions*"))))
        (and buffer
             (get-text-property (buffer-pt buffer)
                                'completion--string buffer))))

    (define-command (minibuffer-choose-completion . args)
      "Run `choose-completion' from the minibuffer in its completions window.
With prefix argument NO-EXIT, insert the completion candidate at point to
the minibuffer, but don't exit the minibuffer.  When the prefix argument
is not provided, then whether to exit the minibuffer depends on the value
of `completion-no-auto-exit'.
If NO-QUIT is non-nil, insert the completion candidate at point to the
minibuffer, but don't quit the completions window."
      ;; GNU Emacs's `minibuffer-choose-completion' (`minibuffer.el:5418').
      ;; It is `with-minibuffer-completions-window` around
      ;; `(choose-completion nil no-exit no-quit)` - the completions
      ;; window is selected for the duration, so `event-start` of the
      ;; nil event answers that window's point.
      ;;--------------------------------------------------------------
      (interactive "P")
      (let ((no-exit (and (pair? args) (car args)))
            (no-quit (and (pair? args) (pair? (cdr args)) (cadr args))))
        (let ((window (or (completions-window)
                          (begin
                            (minibuffer-completion-help)
                            (completions-window)))))
          (when window
            (with-selected-window window
              (choose-completion #f no-exit no-quit))))))

      ;; GNU Emacs's `minibuffer-next-completion': move through the
      ;; candidates - the next cell of the layout, which for the
      ;; `horizontal' format is the next column and then the first of
      ;; the next row. Emacs also inserts the candidate here when
      ;; `minibuffer-completion-auto-choose' is set; it is nil by
      ;; default and nil here, so the move is all it does and RET is
      ;; what takes the candidate.
      ;;--------------------------------------------------------------
    (define-command (minibuffer-next-completion count)
      "Move to the next item in the completions window."
      (interactive "p")
      (move-completions count))

	
    ;; GNU Emacs's `minibuffer-previous-completion'.
    ;;--------------------------------------------------------------
    (define-command (minibuffer-previous-completion count)
      "Move to the previous item in the completions window."
      (interactive "p")
      (move-completions (- count)))

    ;; GNU Emacs's `minibuffer-completion-exit' (`minibuffer.el:3417'):
    ;; insert the selected completion if there is one - using
    ;; `minibuffer-choose-completion` with NO-EXIT and NO-QUIT, so that
    ;; the insertion does not leave the minibuffer or take the list
    ;; down - then leave the minibuffer. It is what RET is bound to in a
    ;; completing minibuffer, and it is why moving through the
    ;; candidates with M-<down> and then pressing RET takes the one
    ;; moved to.
    ;;--------------------------------------------------------------
    (define-command (minibuffer-completion-exit . args)
      "Call `exit-minibuffer', inserting the selected completion first if any.

If NO-EXIT is non-nil, don't `exit-minibuffer', just insert the selected
completion."
      (interactive "P")
      (let ((no-exit (and (pair? args) (car args))))
        (when (completion--selected-candidate)
          (minibuffer-choose-completion #t #t))
        (unless no-exit
          (exit-minibuffer))))

    (define minibuffer-local-filename-completion-map
      ;; GNU Emacs's `minibuffer-local-filename-completion-map', which
      ;; `read-file-name' layers over `minibuffer-local-completion-map'
      ;; when `minibuffer-completing-file-name' is set. Its whole
      ;; purpose is one thing: SPC must not complete a word in a file
      ;; name, because a file name may have a space in it. Emacs writes
      ;; `"SPC" nil', which shadows the completion map's binding and
      ;; falls through to the global self-insert binding - a nil
      ;; binding in a composed keymap overriding its parent, which is
      ;; documented in `make-composed-keymap'.
      ;;
      ;; This keymap machinery's layers fall through on a nil action
      ;; rather than shadowing, so the same result is written as what
      ;; it comes to: SPC runs `self-insert-command'. That is a
      ;; departure in what the map *says* and not in what a key does,
      ;; and it is the honest way to say it while a layer cannot hold
      ;; "bound to nothing".
      ;;--------------------------------------------------------------
      (minibuffer-map-from-bindings '*minibuffer-local-filename-completion-map*
                                    (minibuffer-filename-completion-bindings)))

    (define minibuffer-local-completion-map
      ;; GNU Emacs's `minibuffer-local-completion-map', whose parent is
      ;; `minibuffer-local-map'. TAB completes, SPC completes a word, `?'
      ;; lists the candidates, and RET is `minibuffer-completion-exit' -
      ;; which takes the candidate chosen with M-<down> if there is one
      ;; and otherwise leaves the minibuffer with what is typed.
      ;;
      ;; M-<up> and M-<down> move through the candidates, and M-RET takes
      ;; the one moved to without leaving. These are Emacs's own keys for
      ;; these commands, from `minibuffer-local-completion-map' in
      ;; minibuffer.el.
      ;;
      ;; The map is defined down here, after the commands it names, for
      ;; the reason Emacs keeps its completion maps at the end of
      ;; minibuffer.el too: a keymap is built when it is defined, so every
      ;; command it binds has to exist by then.
      ;;--------------------------------------------------------------
      (let ((map (minibuffer-map-from-bindings
                  '*minibuffer-local-completion-map*
                  (list (cons (kbd "TAB") minibuffer-complete)
                        ;; `"<backtab>" #'minibuffer-complete`
                        ;; (`minibuffer.el:3432`); the repeated-TAB
                        ;; branch above uses it for the reverse scroll.
                        (cons (kbd "<backtab>") minibuffer-complete)
                        (cons (kbd "SPC") minibuffer-complete-word)
                        (cons (kbd "?") minibuffer-completion-help)
                        (cons (kbd "RET") minibuffer-completion-exit)
                        (cons (kbd "M-<up>") minibuffer-previous-completion)
                        (cons (kbd "M-<down>") minibuffer-next-completion)
                        (cons (kbd "M-RET") minibuffer-choose-completion)))))
        ;; The map it completes *from* is the parent, as Emacs's
        ;; `(set-keymap-parent map minibuffer-local-map)' has it.
        (km:set-keymap-parent map minibuffer-local-map)
        map))


    (define minibuffer-local-must-match-map
      ;; GNU Emacs's `minibuffer-local-must-match-map', whose parent is
      ;; `minibuffer-local-completion-map': RET completes and exits rather
      ;; than leaving with whatever is typed, and C-j does the same. RET
      ;; still takes a chosen candidate first, since
      ;; `minibuffer-complete-and-exit' does that itself.
      ;;--------------------------------------------------------------
      (let ((map (minibuffer-map-from-bindings
                  '*minibuffer-local-must-match-map*
                  (list (cons (kbd "RET") minibuffer-complete-and-exit)
                        (cons (kbd "C-j") minibuffer-complete-and-exit)))))
        (km:set-keymap-parent map minibuffer-local-completion-map)
        map))

    ;;----------------------------------------------------------------
    ;; Reading a number
    ;;
    ;; GNU Emacs's `read-number' is `subr.el''s, but it is here: the
    ;; reading it does is this library's, and subr.sld cannot import
    ;; this library (see `read-number-history' above).
    ;;----------------------------------------------------------------

    (define-custom minibuffer-default-prompt-format
      ;; GNU Emacs's `minibuffer-default-prompt-format' (minibuffer.el:5485):
      ;; "Format string used to output "default" values" - the
      ;; "(default 50)" in "Number of articles (default 50): ". It is
      ;; read-number's, below, and any other prompt that names its default.
      ;;--------------------------------------------------------------
      " (default %s)"
      "Format string used to output \"default\" values.
When prompting for input, there will often be a default value,
leading to prompts like \"Number of articles (default 50): \".
The \"default\" part of that prompt is controlled by this
variable, and can be set to, for instance, \" [%s]\" if you want
a shorter displayed prompt, or \"\", if you don't want to display
the default at all.

This variable is used by the `format-prompt' function."
      :type 'string :version "28.1")

    (define (minibuffer-default-clause default)
      ;; `minibuffer-default-prompt-format' with DEFAULT written into it:
      ;; the "(default 50)" of "Number of articles (default 50): ".
      ;;
      ;; Not through `format', for the reason `completions-header-string'
      ;; is not: the format string is Emacs's, and its directive is `%s'
      ;; where Guile's `format' spells one `~a' - it writes the `%s' out
      ;; as itself rather than filling it - so the variable would have to
      ;; be given a Guile spelling to work, and Emacs's docstring offers
      ;; `" [%s]"' as the way a user shortens it. Emacs fills the field
      ;; with whatever `format' prints, so a number comes out as digits.
      ;;--------------------------------------------------------------
      (let* ((format-string (minibuffer-default-prompt-format))
             (value (if (pair? default) (car default) default))
             (text (if (string? value) value (format #f "~a" value)))
             (at (string-contains format-string "%s")))
        (if (not at)
            format-string
            (string-append (substring format-string 0 at)
                           text
                           (substring format-string (+ at 2)
                                      (string-length format-string))))))

    (define (format-prompt prompt default . format-args)
      ;; GNU Emacs's `format-prompt' (minibuffer.el:5498): "Format PROMPT
      ;; with DEFAULT according to `minibuffer-default-prompt-format'.
      ;; If FORMAT-ARGS is nil, PROMPT is used as a plain string.  If
      ;; FORMAT-ARGS is non-nil, PROMPT is used as a format control
      ;; string, and FORMAT-ARGS are the arguments to be substituted into
      ;; it."
      ;;
      ;; Two things about the shape are Emacs's and were both missing
      ;; here. The prompt is closed with ": " whether or not it has a
      ;; default - that colon is what a prompt ends with, and leaving it
      ;; off is what left `M-%' prompting `Query replace' with the typed
      ;; text hard against it. And the default clause goes *before* that
      ;; colon, not after it: "Query replace (default a -> b): ".
      ;;
      ;; A DEFAULT that is an empty string names nothing and gets no
      ;; clause; a list names its first element; anything else names
      ;; itself.
      ;;
      ;; **Not carried: `substitute-command-keys` on PROMPT and on
      ;; `minibuffer-default-prompt-format`** (`minibuffer.el:5517`).
      ;; It is `help.scm`'s and that library is above this one - a
      ;; pre-existing departure, so a `\[key]` in a prompt shows as
      ;; itself. FORMAT-ARGS is the C's `(apply #'format ...)`, and
      ;; `dired-do-chxxx`'s "Change %s of %%s to" is its first caller:
      ;; the `%%s` is left for `dired-mark-read-string` to fill.
      ;;--------------------------------------------------------------
      ;; The pieces are `concat'ed, not `string-append'ed, because a
      ;; prompt's text properties are part of it (Magit's "Hard" reset
      ;; prompt is propertized bold, and Emacs's `format-prompt' carries
      ;; the properties through `concat').
      (let ((default (if (null? default) #f default)))
        (concat
         (if (null? format-args)
             prompt
             (apply %emacs-format prompt format-args))
         (if (and default
                  (or (not (string? default))
                      (> (string-length default) 0)))
             (minibuffer-default-clause default)
             "")
         ": ")))

    (define (read-number prompt . rest)
      ;; GNU Emacs's `read-number' (subr.el:3709): "Read from the
      ;; minibuffer and return a numeric value, prompting with PROMPT."
      ;; DEFAULT - a number, or a list of them, the first being the one
      ;; RET takes - is named in the prompt and answered when the user
      ;; types nothing; HIST is the history list, `read-number-history'
      ;; when not given. The interactive code letter "n" is what uses it.
      ;;
      ;; Not ported: the Emacs Lisp `read' of the typed string, which
      ;; parses a Lisp object and takes only what reads as a number -
      ;; `string->number' answers a number for a number's spelling and
      ;; #f otherwise, which is the same rejection for the strings a
      ;; user actually types.
      ;;
      ;; Not ported: `sit-for' after the "Please enter a number." message
      ;; (a second's pause, so the message is readable). There is no
      ;; sit-for here, and the prompt that follows the message covers the
      ;; echo area, so the message is set and the prompt goes straight
      ;; back up - what the user sees of the rejection is the prompt
      ;; again.
      ;;--------------------------------------------------------------
      (let* ((default (if (pair? rest) (car rest) #f))
             (hist (if (and (pair? rest) (pair? (cdr rest)))
                       (cadr rest)
                       read-number-history))
             (default1 (if (pair? default) (car default) default))
             ;; DEFAULT names itself in the prompt: read-number's own
             ;; string-match on "\(():[ \t]*\'" puts the format before
             ;; the final colon, or at the end of a prompt with none.
             (prompt
              (if default1
                  (let* ((with-default
                          (string-append
                           prompt
                           (minibuffer-default-clause default1)))
                         (end (string-length with-default)))
                    (let scan ((i end))
                      (cond
                       ((= i 0)
                        with-default)
                       ((char=? (string-ref with-default (- i 1)) #\space)
                        (scan (- i 1)))
                       ((char=? (string-ref with-default (- i 1)) #\:)
                        (string-append (substring with-default 0 (- i 1))
                                       (minibuffer-default-clause default1)
                                       (substring with-default
                                                  (- i 1) end)))
                       (else
                        with-default))))
                  prompt))
             ;; RET on an empty answer takes the default: the strings the
             ;; minibuffer's default is. Emacs passes every entry of a
             ;; cons DEFAULT and lets M-n cycle them; the reader here
             ;; takes one, so it takes the first.
             ;; Emacs's `(mapcar #'number-to-string (delq nil default))':
             ;; a cons DEFAULT drops its nil entries, so `(list nil N)'
             ;; offers N - `number-at-point' being nil is what puts the
             ;; current line there.
             (minibuffer-default
              (and default
                   (let scan ((rest (if (pair? default)
                                        default
                                        (list default))))
                     (cond ((null? rest) #f)
                           ((car rest) (number->string (car rest)))
                           (else (scan (cdr rest))))))))
        (let loop ()
          (let ((n (string->number
                    (read-from-minibuffer prompt #f #f #f hist minibuffer-default))))
            (if (number? n)
                n
                (begin
                  (set!frame-message (*current-frame*) "Please enter a number.")
                  (loop)))))))

    ;;----------------------------------------------------------------
    ;; Goto line
    ;;
    ;; GNU Emacs's `goto-line' and `goto-line-read-args' are `simple.el''s,
    ;; and they are here and not in simple.sld because they prompt:
    ;; simple.sld is *below* this library in the import graph - this
    ;; library imports simple.sld for `self-insert-command', and the
    ;; command loop imports both - so a command that reads the minibuffer
    ;; cannot live there. That is the same wall `yank-from-kill-ring'
    ;; waits behind (simple.sld says so at its `yank-pop'), and the
    ;; reason `read-number' is here too.
    ;;----------------------------------------------------------------

    (define goto-line-history (make<history> '()))
    ;; ^ GNU Emacs's `goto-line-history' (simple.el), the history the
    ;; line prompt shares, beside `read-number-history' above.

    (define (goto-line-read-args . rest)
      ;; GNU Emacs's `goto-line-read-args' (simple.el:1615): read the
      ;; arguments of `goto-line' and its relatives. A numeric prefix
      ;; argument IS the line, and nothing is read; otherwise the line
      ;; is read from the minibuffer, the number at point offered as
      ;; the default - `number-at-point' is not here, so the default
      ;; is the line point is on, which is the default Emacs offers
      ;; when there is no number under point - and the buffer read for
      ;; a cons prefix (`C-u') is not read: `goto-line''s other-buffer
      ;; switch waits for the buffer-switching its prompt needs.
      ;;--------------------------------------------------------------
      (let ((relative (if (pair? rest) (car rest) #f)))
        (if (and (current-prefix-arg)
                 (not (pair? (current-prefix-arg))))
            (let ((n (uarg->integer 1 (current-prefix-arg))))
              ;; the buffer read for a cons prefix is #f here - see the
              ;; note above - so the answer is the line and no buffer
              (list n #f))
            ;; The prompt is built with `format' and not `format-prompt',
            ;; which is what GNU Emacs does here and says why in
            ;; `read-number''s docstring: "the value of DEFAULT is always
            ;; inserted into PROMPT, so it's recommended to use `format'
            ;; instead of `format-prompt'". Naming the default here as
            ;; well names it twice. Emacs's own spec is "Goto%s line%s: ",
            ;; whose two `%s's are the narrowing note and the buffer being
            ;; switched to - this tree reads neither, so it is a literal.
            (list (read-number "Goto line: "
                               (list #f (line-number-at-pos))
                               goto-line-history)
                  #f))))

    (define-command (goto-line line buffer relative interactive)
      ;; GNU Emacs's `goto-line' (simple.el:1649): "Go to LINE, counting
      ;; from line 1 at beginning of buffer." Interactively the line is
      ;; the numeric prefix argument, or what the minibuffer read; the
      ;; mark is left where point was, unless the region is active -
      ;; Emacs's `(or (region-active-p) (push-mark))' - and point goes
      ;; to the start of that line.
      ;;
      ;; The move is Emacs's `(goto-char (point-min)) (forward-line
      ;; (1- line))' done with the engine's line-addressed cursor: line
      ;; LINE-1, column 0 - and `forward-line''s end-of-buffer case,
      ;; which stops at `point-max' when LINE is past the end, is the
      ;; cursor going to the end of the buffer instead of the start of
      ;; the last line, which is where the engine's clamp stays.
      ;;
      ;; The narrowing half is ported now that narrowing exists - the
      ;; move runs in a widened buffer and `widen-automatically` decides
      ;; whether the widening is kept - see the body. Not ported:
      ;; `selective-display', and the buffer switch the cons prefix asks
      ;; for.
      ;;--------------------------------------------------------------
      "Go to LINE, counting from line 1 at beginning of buffer."
      (interactive (append (goto-line-read-args) (list #f #t)))
      ;; Switch to the desired buffer, one way or another.
      (when interactive
        (when buffer
          (let ((window (get-buffer-window buffer)))
            (if window (select-window window)
                (switch-to-buffer-other-window buffer))))
        ;; Leave mark at previous position
        (or (region-active-p) (push-mark)))
      ;; Move to the specified line number in that buffer - the C's own
      ;; move, which this function's docstring already named:
      ;;
      ;;     (goto-char (point-min))
      ;;     (forward-line (1- line))
      ;;
      ;; **It used to be the engine's line-addressed cursor**
      ;; (`(text-editor-set-cursor ed line 0)`, an invented two-argument
      ;; form with no Emacs counterpart), plus a hand-written guard that
      ;; put point at `point-max' when the line ran off the end and a
      ;; clamp that held the line at or above 1. `forward-line` answers
      ;; both by itself: a count past the end stops at `point-max`, and a
      ;; negative one at `point-min` cannot go back past the beginning.
      ;; So the guard and the clamp both go, and what is left is exactly
      ;; what Emacs runs.
      ;;
      ;; **The restriction**, as the C's two steps: the move is made in
      ;; a *widened* buffer, and the widening is undone on the way out
      ;; unless `widen-automatically' says the caller may keep it - in
      ;; which case a position outside what was visible widens for good.
      ;;
      ;;     (let ((pos (save-restriction
      ;;                  (unless relative (widen))
      ;;                  (goto-char (point-min)) (forward-line (1- line))
      ;;                  (point))))
      ;;       (when (and (not relative) (buffer-narrowed-p)
      ;;                  widen-automatically
      ;;                  (or (> (point-min) pos) (> pos (point-max))))
      ;;         (widen))
      ;;       (goto-char pos))
      ;;--------------------------------------------------------------
      (with-current-buffer (current-buffer)
        (let ((pos (save-restriction
                     (unless relative (widen))
                     (goto-char (point-min))
                     (forward-line (- line 1))
                     (point))))
          (when (and (not relative)
                     (buffer-narrowed-p)
                     widen-automatically
                     (or (> (point-min) pos) (> pos (point-max))))
            (widen))
          (goto-char pos))))

    (define-command (goto-line-relative line buffer interactive)
      ;; GNU Emacs's `goto-line-relative' (`simple.el:1703'): "Go to LINE,
      ;; counting from line at (point-min). The line number is relative to
      ;; the accessible portion of the narrowed buffer."
      ;;
      ;; `(interactive (append (goto-line-read-args t) '(t)))' - the
      ;; reading is *relative* (so the prompt offers the line inside the
      ;; narrowing) and the appended `t` is INTERACTIVE. The move is
      ;; `goto-line`'s with RELATIVE t, which is what skips the widening.
      ;;--------------------------------------------------------------
      "Go to LINE, counting from line at (point-min).
The line number is relative to the accessible portion of the narrowed
buffer.  The arguments BUFFER and INTERACTIVE are the same as in the
function `goto-line'."
      (interactive (append (goto-line-read-args #t) (list #t)))
      (goto-line line buffer #t interactive))

    ;; The keys GNU Emacs binds it to (M-g g, and M-g M-g, which is the
    ;; same command), beside the command as the other libraries state
    ;; theirs.
    (define-key *default-keymap* (kbd "M-g g") goto-line)
    (define-key *default-keymap* (kbd "M-g M-g")
      goto-line)

    ;; `narrow-map`'s `g` (`bindings.el:1214`), flat - see the note on
    ;; `narrow-map` in `editfns.scm` - and in the map itself, which Emacs
    ;; has it in.
    (define-key *default-keymap* (kbd "C-x n g") goto-line-relative)
    (define-key narrow-map (kbd "g") goto-line-relative)

    ;;----------------------------------------------------------------
    ;; Zap to char - simple.el:6739, and here for the same reason as
    ;; `goto-line': the character it reads is a minibuffer read, and
    ;; simple.sld is below this library in the import graph.
    ;;----------------------------------------------------------------

    (define-command (zap-to-char arg char interactive)
      ;; GNU Emacs's `zap-to-char' (simple.el:6739): "Kill up to and
      ;; including ARGth occurrence of CHAR. Case is ignored if
      ;; `case-fold-search' is non-nil in the current buffer. Goes
      ;; backward if ARG is negative; error if CHAR not found." The
      ;; character is read, with `Zap to char: ' as the prompt.
      ;;
      ;; The fold rule is Emacs's own: an interactively-given
      ;; UPPER-case character searches case-sensitively whatever
      ;; `case-fold-search' says. The `translation-table-for-input'
      ;; branch of the original is not ported - there is no
      ;; input-method translation here. Not ported with it:
      ;; `zap-up-to-char', which stops before the character.
      ;;--------------------------------------------------------------
      "Kill up to and including ARGth occurrence of CHAR."
      (interactive (list (uarg->integer 1 (current-prefix-arg))
                         (read-char-from-minibuffer "Zap to char: ")
                         #t))
      (let ((fold (if (and interactive (char-upper-case? char))
                      #f
                      (*case-fold-search*))))
        (if (< arg 0)
            (kill-region (point)
                         (search-backward (string char) #f #f (- arg) fold))
            (kill-region (point)
                         (search-forward (string char) #f #f arg fold)))))

(define-command (set-fill-column arg)
      ;; GNU Emacs's `set-fill-column' (simple.el:9255): "Set
      ;; `fill-column' to specified argument. Use
      ;; \\[universal-argument] followed by a number to specify a
      ;; column. Just \\[universal-argument] as argument means to use
      ;; the current column." A bare C-u is the list `(4)' and a bare
      ;; M-- the symbol `-', so a NUMBER means C-u N; the cons is a
      ;; bare C-u; nothing typed at all asks for the number, which the
      ;; 2018 change to this command made of it - and which is why the
      ;; command is here and not in simple.sld: it prompts, and
      ;; simple.sld is below this library (the same wall `goto-line'
      ;; documents above).
      "Set `fill-column' to specified argument.
Use \\[universal-argument] followed by a number to specify a column.
Just \\[universal-argument] as argument means to use the current column."
      (interactive
       (list (or (current-prefix-arg)
                 (read-number
                  ;; Guile's `format' takes `~a', not Emacs's `%s' - a
                  ;; literal `%s' printed itself in the prompt.
                  (format #f "Change fill-column from ~a to: "
                          (buffer-fill-column (current-buffer)))
                  (current-column)))))
      (let ((n (cond
                ((pair? arg) (current-column))
                ((integer? arg) arg)
                (else #f))))
        (if (not (integer? n))
            ;; Disallow missing argument; it's probably a typo for C-x C-f.
            (error "set-fill-column requires an explicit argument")
            (let ((was (buffer-fill-column (current-buffer))))
              (set!buffer-fill-column (current-buffer) n)
              (set!frame-message
               (*current-frame*)
               (format #f "Fill column set to ~a (was ~a)" n was)))))
      #f)
    (define-key *default-keymap* (kbd "C-x f") set-fill-column)

    (define-key *default-keymap* (kbd "M-z") zap-to-char)

    ;;------------------------------------------------------------------
    ;; eval-expression - `simple.el:2140'
    ;;------------------------------------------------------------------
    ;;
    ;; **The evaluator is Scheme's, and that is the one departure.** GNU
    ;; Emacs's `eval-expression' evaluates Emacs Lisp: `(eval (let
    ;; ((lexical-binding t)) (macroexpand-all exp)) t)' (`simple.el:2172').
    ;; This editor is a Scheme program, so the expression the minibuffer
    ;; reads is a Scheme one and `(scheme eval)''s `eval' is what runs it.
    ;; Everything else is Emacs's: the `Eval: ' prompt, the result in the
    ;; echo area, `eval-expression-print-format''s octal/hex/character
    ;; suffix for an integer, and a `*Backtrace*' buffer when it raises.

    (define-custom *eval-expression-print-maximum-character* 127
      "The largest integer that will be displayed as a character.
This affects printing by `eval-expression' (via
`eval-expression-print-format')."
      :type '(choice (const :tag "ASCII characters" 127) (const :tag "All characters" 4194303) (integer :tag "Max codepoint to display as character")) :group 'lisp :version "26.1")
    ;; ^ GNU Emacs's `eval-expression-print-maximum-character'
    ;; (`simple.el:2034'): "The largest integer that will be displayed as
    ;; a character." 127 by default.

    (define-custom *eval-expression-debug-on-error* #t
      "If non-nil set `debug-on-error' to t in `eval-expression'.
If nil, don't change the value of `debug-on-error'."
      :type 'boolean :group 'lisp :version "21.1")
    ;; ^ `eval-expression-debug-on-error' (`simple.el:2027'): "If non-nil
    ;; set `debug-on-error' to t in `eval-expression'." On by default,
    ;; which is why an error puts up a backtrace.

    (define read-expression-history (make<history> '()))
    ;; ^ GNU Emacs's `read-expression-history' (`simple.el'), the
    ;; minibuffer history `read--expression' reads into - a
    ;; `make<history>' like `goto-line-history' beside it, because that
    ;; is what `read-from-minibuffer''s HISTORY argument is here.
    (define (%prin1-char code)
      ;; GNU Emacs's `prin1-char': CODE as the character syntax `?a' or
      ;; `?\C-a', or #f when it is not one to write that way.
      ;;
      ;; Measured on Emacs 31.1: 97 is `?a', 1 is `?\C-a', 9 is
      ;; `?\C-i' - *not* `?\TAB', so this is not
      ;; `single-key-description''s table - 27 is `?\C-[', 32 is `? '
      ;; with the space, and 127 is `?\C-?'. The letter is the control
      ;; character's caret spelling: `c + 96' for the letters, `c + 64'
      ;; for `@' and the punctuation, and `?' for DEL.
      ;;--------------------------------------------------------------
      (let ((c (integer->char code)))
        (cond
         ((and (> code 31) (< code 127)) (string #\? c))
         ((or (< code 32) (= code 127))
          (string #\? #\\ #\C #\-
                  (integer->char (cond ((and (> code 0) (<= code 26))
                                        (+ code 96))
                                       ((= code 127) 63)
                                       (else (+ code 64))))))
         (else #f))))

    (define (eval-expression-print-format value)
      ;; GNU Emacs's `eval-expression-print-format' (`simple.el:2044'):
      ;; "If VALUE is an integer, return a specially formatted string.
      ;; This string will typically look like \" (#o1, #x1, ?\\C-a)\".
      ;; If VALUE is not an integer, return nil."
      ;;
      ;; The character part is there only when the value is at most
      ;; `eval-expression-print-maximum-character' and has a character
      ;; spelling. Emacs gates it on `char-displayable-p' as well; every
      ;; code point this editor draws is displayable, so that test has
      ;; nothing to say here.
      ;;--------------------------------------------------------------
      (if (not (exact-integer? value))
          #f
          (let ((char-string
                 (and (>= value 0)
                      (<= value (*eval-expression-print-maximum-character*))
                      (%prin1-char value))))
            (if char-string
                (format #f " (#o~a, #x~a, ~a)"
                        (number->string value 8)
                        (number->string value 16)
                        char-string)
                (format #f " (#o~a, #x~a)"
                        (number->string value 8)
                        (number->string value 16))))))

    (define (%eval-expression-environment)
      ;; Where the typed expression is evaluated: **the user environment**
      ;; - `$XDG_CONFIG_HOME/imports.scm' when there is one, the whole
      ;; editor when there is not (`open-user-environment!'), which is the
      ;; same module the init file is loaded into and the back door's
      ;; session is pinned to.
      ;;
      ;; GNU Emacs evaluates a typed expression against its one obarray,
      ;; where every name in Emacs is bound. This is this tree's stand-in
      ;; for that, and it is deliberately *not* `(current-module)', which
      ;; was the first answer here: the module that is current when the
      ;; command runs is the command's *defining* library while the
      ;; command's own minibuffer prompt is being read (`eval' binds it
      ;; for the whole of the interactive spec's evaluation), so the same
      ;; expression was evaluated in a different module depending on
      ;; whether it was typed at a prompt or read by the back door - and
      ;; in a library, which has no `import' to offer.
      ;;
      ;; `(interaction-environment)' is *not* it either: under `--r7rs'
      ;; that is a minimal environment with no `+' in it at all, which is
      ;; how the first version of this answered "Unbound variable: +".
      ;;--------------------------------------------------------------
      (open-user-environment!))

    (define (eval-expression-get-print-arguments prefix-argument)
      ;; GNU Emacs's `eval-expression-get-print-arguments'
      ;; (`simple.el'): "Get arguments for commands that print an
      ;; expression result. Returns a list (INSERT-VALUE NO-TRUNCATE
      ;; CHAR-PRINT-LIMIT) based on PREFIX-ARGUMENT."
      ;;--------------------------------------------------------------
      (let ((num (uarg->integer 1 prefix-argument)))
        (list (not (memv prefix-argument (list '- #f)))
              (= num 0)
              (cond ((not (memv prefix-argument (list 0 -1 '- #f))) #f)
                    ((= num -1) 2305843009213693951)  ; most-positive-fixnum
                    (else (*eval-expression-print-maximum-character*))))))

    (define (%eval-expression-value->string value)
      ;; Emacs's `prin1`, whose printed form is Emacs data - nil is
      ;; `nil`, a symbol is bare - through `print.scm`'s `print_object`.
      (print-object-to-string value))

    (define (%condition-message condition)
      ;; The error's own words, for the `*Backtrace*' header. Guile's
      ;; `error-object-message' is the R7RS accessor, and for most of its
      ;; conditions it answers a *format template* - `"Unbound variable:
      ;; ~S"' - with the thing itself in `error-object-irritants'. So the
      ;; two are put back together, which is what `message' does for the
      ;; same condition when it is printed to the terminal.
      ;;
      ;; Anything that is not an error object is written out instead,
      ;; which is what a raised non-error looks like.
      ;;--------------------------------------------------------------
      (cond
       ((error-object? condition)
        (let ((template (error-object-message condition))
              (irritants (error-object-irritants condition)))
          (if (or (not (string? template))
                  (not (pair? irritants))
                  (not (string-contains template "~")))
              template
              (guard (e (#t template))
                (apply format #f
                       (%guile-format-template template)
                       irritants)))))
       (else (%eval-expression-value->string condition))))

    (define (%guile-format-template template)
      ;; Guile writes its condition messages with the *uppercase* format
      ;; directives - `~S' for `write', `~A' for `display' - and its own
      ;; `format' takes the lower-case ones. A template with any other
      ;; directive is left alone for the caller's `guard'.
      ;;--------------------------------------------------------------
      (list->string
       (let loop ((cs (string->list template)) (out '()))
         (cond
          ((null? cs) (reverse out))
          ((and (char=? (car cs) #\~) (pair? (cdr cs))
                (memv (cadr cs) '(#\S #\A)))
           (loop (cddr cs)
                 (cons (char-downcase (cadr cs)) (cons #\~ out))))
          (else (loop (cdr cs) (cons (car cs) out)))))))

    (define %eval-expression-escape (list 'eval-expression-escape))
    ;; ^ The private marker, like `keyboard.scm`'s `%debugger-escape`: it
    ;; tells a normal return from a condition escaping the handler's
    ;; `call/cc`.

    (define (%eval-expression-run exp)
      ;; Evaluate EXP, and on an error enter the debugger unless
      ;; `eval-expression-debug-on-error` is nil - GNU Emacs's
      ;; `handler-bind ((error #'eval-expression--debug))'
      ;; (`simple.el:2177`). `eval-expression--debug` calls the
      ;; `debugger` variable *directly* (`simple.el:2135`), which is why
      ;; this is not `debug-on-error`'s decision: an error in M-: enters
      ;; the debugger even when `debug-on-error` is nil.
      ;;
      ;; The stack is taken *before* the unwinding, and that is the whole
      ;; trick: `with-exception-handler' calls its handler on the raising
      ;; stack, which is where `debug` takes the frames from; returning
      ;; from the handler is invalid for a non-continuable `raise`, so
      ;; the continuation escapes with the condition and it is raised
      ;; again here, which the command loop's handler reports exactly as
      ;; it did before. `debug`'s own `debugger--last-error` check is
      ;; what keeps that second signal from entering the debugger again
      ;; when `debug-on-error` is also set.
      ;;--------------------------------------------------------------
      (if (not (*eval-expression-debug-on-error*))
          (eval exp (%eval-expression-environment))
          (let ((escaped
                 (call/cc
                  (lambda (escape)
                    (with-exception-handler
                     (lambda (e)
                       (let* ((debugger (*debugger*))
                              (outcome (and debugger (debugger 'error e))))
                         (escape (list %eval-expression-escape outcome e))))
                     (lambda () (eval exp (%eval-expression-environment))))))))
            (if (and (pair? escaped)
                     (eq? (car escaped) %eval-expression-escape))
                (let ((outcome (cadr escaped))
                      (e (caddr escaped)))
                  ;; `debugger-quit` answers `'quit`; the error is then
                  ;; discarded, which is Emacs's top-level. Anything else
                  ;; - including a debugger that was not loaded at all -
                  ;; re-raises it to the command loop, as `c` does.
                  (if (eq? outcome 'quit)
                      #f
                      (raise e)))
                escaped))))

    (define-command (read--expression-try-read)
      ;; GNU Emacs's `read--expression-try-read' (`simple.el:2083'): "Try
      ;; to read an Emacs Lisp expression in the minibuffer. Exit the
      ;; minibuffer if successful, else report the error to the user and
      ;; move point to the location of the error."
      ;;
      ;; **This is why a malformed expression cannot reach the backtrace
      ;; buffer**, and it is the piece whose absence made M-: look like it
      ;; never made one: RET bound to this reads the text *while the
      ;; minibuffer is still open*, so a bad expression is reported at the
      ;; prompt and the minibuffer stays up. Without it RET exits, the
      ;; read happens afterwards, and the read error - which is not
      ;; `eval-expression''s, and so is not the debugger's either - comes
      ;; out as a bare error in the echo area.
      ;;
      ;; Not carried: moving point to the error. Emacs has the reader's
      ;; own point, because it reads in a temp buffer it can ask;
      ;; `(scheme read)' over a string port reports the position in its
      ;; message and nowhere else.
      "Try to read a Scheme expression in the minibuffer.
Exit the minibuffer if successful, else report the error to the user."
      (interactive)
      (let ((contents (minibuffer-contents)))
        (if (guard (e (#t (minibuffer-message (%condition-message e)) #f))
              (read (open-input-string contents))
              #t)
            (exit-minibuffer))))

    (define read--expression-map
      ;; GNU Emacs's `read--expression-map': the minibuffer's own map with
      ;; RET bound to `read--expression-try-read'.
      ;;
      ;; Emacs gets there with `(set-keymap-parent read--expression-map
      ;; minibuffer-local-map)'. The entries are *copied* here instead,
      ;; because this tree's lookup does not follow a keymap's parent: it
      ;; searches a map's own layers and then the next map in
      ;; `lookup-keymaps'' list, and a parent is neither - which is why
      ;; the first version of this had no M-p and answered "; undefined
      ;; key: (meta #\p)". Copying is also what the map means:
      ;; `read-from-minibuffer' *replaces* `minibuffer-local-map', so
      ;; whatever the expression prompt does not carry it loses.
      ;;--------------------------------------------------------------
      (minibuffer-map-from-bindings
       '*read--expression-map*
       (cons (cons (kbd "RET") read--expression-try-read)
             (minibuffer-local-bindings))))

    (define (read-command prompt . args)
      ;; GNU Emacs's `read-command' (`minibuf.c:1457'): "Read the name of
      ;; a command and return it as a symbol. Prompt with PROMPT. By
      ;; default, return DEFAULT-VALUE or its first element if it is a
      ;; list."
      ;;
      ;; The C is `Fcompleting_read (prompt, Vobarray, Qcommandp, Qt,
      ;; ...)' and then `Fintern'. The command obarray here is
      ;; `command-completion-table', whose entries are all commands
      ;; already - so the `commandp' predicate has nothing left to
      ;; reject.
      ;;--------------------------------------------------------------
      (let* ((default (if (pair? args) (car args) #f))
             (default-string (cond ((not default) #f)
                                   ((symbol? default) (symbol->string default))
                                   (else default)))
             (name (completing-read prompt command-completion-table
                                    #f #t #f #f default-string)))
        (and name (not (string=? name "")) (string->symbol name))))

    (define (read-variable prompt . args)
      ;; GNU Emacs's `read-variable' (`minibuf.c:1496'): "Read the name
      ;; of a user option and return it as a symbol."
      ;;
      ;; The C completes over `Vobarray' with `custom-variable-p' as the
      ;; predicate. **There is no obarray here**, so the collection is
      ;; `custom-variable-names` - the list `custom-declare-variable`
      ;; records as it runs - and the predicate filters it the way the C's
      ;; does.
      ;;--------------------------------------------------------------
      (let* ((default (if (pair? args) (car args) #f))
             (default-string (cond ((not default) #f)
                                   ((symbol? default) (symbol->string default))
                                   (else default)))
             (name (completing-read prompt custom-variable-names
                                    custom-variable-p #t #f
                                    custom-variable-history default-string)))
        (and name (not (string=? name "")) (string->symbol name))))

    (define (read-minibuffer prompt . args)
      ;; GNU Emacs's `read-minibuffer' (`simple.el`): "Return a Lisp
      ;; object read using the minibuffer, unevaluated. Prompt with
      ;; PROMPT."
      ;;
      ;; The C is `read-from-minibuffer (prompt, initial-contents,
      ;; minibuffer-local-map, t, minibuffer-history)' where the fourth
      ;; argument says "read it for me". **That READ argument is not
      ;; carried here**, so the string is read afterwards on a string
      ;; port - with Scheme's reader, which is the departure
      ;; `eval-expression' already carries.
      ;;--------------------------------------------------------------
      (let* ((text (read-from-minibuffer
                    prompt (if (pair? args) (car args) #f)
                    minibuffer-local-map #f minibuffer-history))
             (port (open-input-string text)))
        (let ((form (read port)))
          (unless (eof-object? (read port))
            (error "Trailing garbage following expression"))
          form)))

    (define (eval-minibuffer prompt . args)
      ;; GNU Emacs's `eval-minibuffer' (`simple.el:1999'): "Return value
      ;; of Lisp expression read using the minibuffer." The C's body is
      ;; `(eval (read--expression prompt initial-contents))', and the
      ;; environment is `eval-expression`'s - the user environment, which
      ;; is where the names a user types are bound.
      ;;--------------------------------------------------------------
      (eval (read--expression prompt) (%eval-expression-environment)))

    (define (read--expression prompt)
      ;; GNU Emacs's `read--expression' (`simple.el:2063'): "Read an Emacs
      ;; Lisp expression from the minibuffer."
      ;;
      ;; Emacs's `minibuffer-with-setup-hook' puts `emacs-lisp-mode-syntax-
      ;; table' and `elisp-completion-at-point' on the minibuffer; there is
      ;; no elisp mode here, and the expression is a Scheme one. What is
      ;; carried is the read itself: PROMPT and `read-expression-history'.
      ;; `read--expression-map', which binds RET to
      ;; `read--expression-try-read' so a bad expression is caught in the
      ;; minibuffer, is not - the tree's minibuffer map has no RET
      ;; override, so RET exits as usual and the read happens after.
      ;;--------------------------------------------------------------
      (let* ((text (read-from-minibuffer prompt #f read--expression-map
                                         #f read-expression-history))
             (port (open-input-string text)))
        (let ((form (read port)))
          ;; "Since `read' does not signal the "Trailing garbage following
          ;; expression" error, we check for trailing garbage ourselves."
          (let loop ()
            (let ((c (peek-char port)))
              (cond
               ((eof-object? c) form)
               ((char-whitespace? c) (read-char port) (loop))
               (else (error "Trailing garbage following expression"))))))))

    (define-command (eval-expression exp)
      "Evaluate EXP and print value in the echo area.
When called interactively, read a Scheme expression and evaluate it.

The expression is Scheme: this editor has no Lisp evaluator under it,
where GNU Emacs's `eval-expression' evaluates Emacs Lisp. Everything
else is Emacs's - the `Eval: ' prompt, the result echoed, and a
`*Backtrace*' buffer when the expression raises."
      (interactive (list (read--expression "Eval: ")))
      (let ((result (%eval-expression-run exp)))
        (when result
          (let ((suffix (eval-expression-print-format result)))
            (message "%s%s"
                     (%eval-expression-value->string result)
                     (if suffix suffix ""))))))

    ;; GNU Emacs's `(define-key global-map (kbd "M-:") 'eval-expression)'
    ;; (`simple.el:2198' region; `(where-is-internal 'eval-expression)'
    ;; answers `M-:').
    (define-key *default-keymap* (kbd "M-:") eval-expression)

    (*read-string-function* read-string)
    (*read-number-function* read-number)
    (*read-command-function* read-command)
    (*read-minibuffer-function* read-minibuffer)
    (*eval-minibuffer-function* eval-minibuffer)
    (*read-variable-function* read-variable)
    (*interactive-read-function-name-function*
     (lambda (prompt)
       ;; `a' (`callint.c:461'): "Symbol defined as a function". The C
       ;; completes over `Vobarray` with `Qfboundp`; **there is no
       ;; obarray here**, so the name is typed rather than completed, and
       ;; the predicate becomes a *resolution* - the name must exist in
       ;; the user environment and be a procedure. `symbol-function` on an
       ;; unbound name is an error in Emacs, so a guard is the right
       ;; shape, not a nil test.
       ;;
       ;; Two departures, both reachable only from an `a' spec - of which
       ;; Emacs has 5 in all of `lisp/`: no completion, and a name that
       ;; resolves to a non-procedure is an error rather than simply not
       ;; offered.
       (let* ((name (read-string prompt))
              (symbol (and name (not (string=? name ""))
                           (string->symbol name))))
         (unless symbol
           (error "No function name given"))
         (let ((value (eval symbol (%eval-expression-environment))))
           (unless (procedure? value)
             (error "%s is not a function" name))
           symbol))))
    ;; ^ The `C', `x' and `X' interactive codes' readers (`callint.c:495',
    ;; `:699', `:704'). All three are this library's, defined above, and
    ;; all three prompt - which is why they are here rather than in
    ;; `simple.scm`, where `read-minibuffer' and `eval-minibuffer` live in
    ;; Emacs.
    (*interactive-read-existing-buffer-function*
     (lambda (prompt)
       ;; `b' (`callint.c:468'): `Fcurrent_buffer ()', replaced by
       ;; `Fother_buffer' when `BASE_EQ (selected_window,
       ;; minibuf_window)' - and then `Fread_buffer (prompt, DEFAULT,
       ;; Qt, Qnil)', so MUSTMATCH is `t' and a name that is not a
       ;; buffer is refused.
       (let ((default (if (eq? (selected-window)
                               (frame-minibuffer-window (*current-frame*)))
                          (other-buffer (current-buffer))
                          (current-buffer))))
         (read-buffer prompt default #t))))
    (*interactive-read-buffer-function*
     (lambda (prompt)
       ;; `B' (`callint.c:475'): `Fread_buffer (prompt, Fother_buffer
       ;; (Fcurrent_buffer (), Qnil, Qnil), Qnil, Qnil)' - MUSTMATCH
       ;; nil, so a name that names nothing yet is accepted.
       (read-buffer prompt (other-buffer (current-buffer)) #f)))
    ;; ^ The `s'/`S'/`M' and `n'/`N' interactive codes' readers
    ;; (`callint.c:681', `:687', `:630', `:640'). `command.scm` is below
    ;; this library - everything here defines commands - so the two
    ;; arrive as seams, as `*barf-if-buffer-read-only-function*` does
    ;; from `keyboard.scm`. `read-string` is `minibuf.c`'s and
    ;; `read-number` is `subr.el`'s; both are the library's own,
    ;; defined above.

        (*minibuffer-selected-window-function* minibuffer-selected-window)
    ;; ^ `redisplay--update-region-highlight` (`simple.el:7332`) keeps a
    ;; prompt's region visible in the window the prompt was entered from:
    ;; that is `(window-minibuffer-p)` with no argument plus this
    ;; function, and `simple.scm` is below this library. Installed here,
    ;; after the definition, because a seam names a procedure and the
    ;; procedure has to exist when the form runs.


    ;;------------------------------------------------------------------
    ;; "Executing external commands" - the part of `simple.el`'s
    ;; shell-command section that PROMPTS, which is why it lives here
    ;; (the `goto-line` placement rule); the neighbouring helpers that
    ;; need the display/window layer (`display-message-or-buffer`,
    ;; `shell-command-set-point-after-cmd`, the sentinel) live here for
    ;; the same layering reason.  `shell-command-to-string` itself is
    ;; `simple.scm`'s, and reaches the command through
    ;; `*shell-command-function*`, installed at the end of this
    ;; section. Named gaps: ERROR-BUFFER still needs `format-insert-file`
    ;; (format.el, unported), `set-buffer-major-mode` in
    ;; `shell-command-on-region` is files.el's (above this library), and
    ;; Shell mode is not ported, so an async output buffer keeps its
    ;; major mode and the deferred-display advice is replaced by an
    ;; immediate display.
    ;;------------------------------------------------------------------

    (define-custom *shell-command-dont-erase-buffer* #f
      "Whether to erase the output buffer before executing shell command."
      :type '(choice (const :tag "Erase output buffer if not the current one" nil)
                     (const :tag "Always erase output buffer" erase)
                     (const :tag "Set point to beginning of last output" beg-last-out)
                     (const :tag "Set point to end of last output" end-last-out)
                     (const :tag "Save point" save-point))
      :group 'shell
      :version "27.1")

    (define shell-command-saved-pos '())
    ;; "Record of point positions in output buffers after command
    ;; completion.  The value is an alist whose elements are of the form
    ;; (BUFFER . POS)..."

    (define (shell-command-save-pos-or-erase . args)
      ;; GNU Emacs's `shell-command-save-pos-or-erase`
      ;; (`simple.el:4504`): "Store a buffer position or erase the
      ;; buffer.  Optional argument OUTPUT-TO-CURRENT-BUFFER, if non-nil,
      ;; means that the output of the shell command goes to the caller
      ;; current buffer."
      (let ((output-to-current-buffer (and (pair? args) (car args)))
            (sym (*shell-command-dont-erase-buffer*)))
        (set!buffer-read-only (current-buffer) #f)
        ;; "Setting buffer-read-only to nil doesn't suffice if some text
        ;; has a non-nil read-only property, which comint sometimes adds
        ;; for prompts."
        (let ((pos (cond ((eq? sym 'save-point)
                          (if (not output-to-current-buffer) (point)))
                         ((eq? sym 'beg-last-out)
                          (if (not output-to-current-buffer) (point-max)))
                         ((or (eq? sym 'erase)
                              (and (not sym) (not output-to-current-buffer)))
                          (parameterize ((*inhibit-read-only* #t))
                            (erase-buffer)
                            #f)))))
          (when pos
            (goto-char (point-max))
            (set! shell-command-saved-pos
                  (cons (cons (current-buffer) pos) shell-command-saved-pos))))))

    (define (shell-command-set-point-after-cmd . args)
      ;; GNU Emacs's `shell-command-set-point-after-cmd`
      ;; (`simple.el:4532`): "Set point in BUFFER after command
      ;; complete. ... Set point to the `cdr' of the element in
      ;; `shell-command-saved-pos' whose `car' is BUFFER."
      ;;--------------------------------------------------------------
      (let ((buffer (and (pair? args) (car args))))
        (when (*shell-command-dont-erase-buffer*)
          (let* ((sym (*shell-command-dont-erase-buffer*))
                 (buf (or buffer (current-buffer)))
                 (cell (assq buf shell-command-saved-pos))
                 (pos (and cell (cdr cell))))
            (set! shell-command-saved-pos
                  (assq-delete-all buf shell-command-saved-pos))
            (when (buffer-live-p buf)
              (let ((win (car (get-buffer-window-list buf)))
                    (pmax (with-current-buffer buf (point-max))))
                ;; "The first time we run a command in a freshly created
                ;; buffer we have not saved positions yet; advance to
                ;; `point-max', so that successive commands know where to
                ;; start."
                (unless (and pos (memq sym '(save-point beg-last-out
                                                          end-last-out)))
                  (set! pos pmax))
                (if win
                    (set-window-point! win pos)
                    (begin
                      (when pos
                        (with-current-buffer buf (goto-char pos)))
                      (save-window-excursion
                        (let ((win (display-buffer
                                    buf '(#f (inhibit-switch-frame . #t)))))
                          (set-window-point! win pos)))))))))))

    (define (shell-command-sentinel process signal)
      ;; GNU Emacs's `shell-command-sentinel' (`simple.el:4969`): "We
      ;; have a sentinel to prevent insertion of a termination message
      ;; in the buffer itself, and to set the point in the buffer when
      ;; `shell-command-dont-erase-buffer' is non-nil."
      ;;
      ;; The C's `process-get 'remote-command' arm is not carried - there
      ;; are no remote processes here - so the command named is the
      ;; process's own.
      ;;--------------------------------------------------------------
      (when (memq (process-status process) '(exit signal))
        (shell-command-set-point-after-cmd (process-buffer process))
        (message "%s: %s."
                 (car (last (process-command process)))
                 (substring signal 0 (- (string-length signal) 1)))))

    (define-custom *async-shell-command-buffer* 'confirm-new-buffer
      "What to do when the output buffer is used by another shell command.
This option specifies how to resolve the conflict where a new command
wants to direct its output to the buffer whose name is stored
in `shell-command-buffer-name-async', but that buffer is already
taken by another running shell command.

The value `confirm-kill-process' is used to ask for confirmation before
killing the already running process and running a new process
in the same buffer, `confirm-new-buffer' for confirmation before running
the command in a new buffer with a name other than the default buffer name,
`new-buffer' for doing the same without confirmation,
`confirm-rename-buffer' for confirmation before renaming the existing
output buffer and running a new command in the default buffer,
`rename-buffer' for doing the same without confirmation."
      :type '(choice (const :tag "Confirm killing of running command"
                            confirm-kill-process)
                     (const :tag "Confirm creation of a new buffer"
                            confirm-new-buffer)
                     (const :tag "Create a new buffer"
                            new-buffer)
                     (const :tag "Confirm renaming of existing buffer"
                            confirm-rename-buffer)
                     (const :tag "Rename the existing buffer"
                            rename-buffer))
      :group 'shell
      :version "24.3")

    (define-custom *async-shell-command-display-buffer* #t
      "Whether to display the command buffer immediately.
If t, display the buffer immediately; if nil, wait until there
is output."
      :type 'boolean
      :group 'shell
      :version "26.1")

    (define (shell-command--same-buffer-confirm action)
      ;; GNU Emacs's `shell-command--same-buffer-confirm'
      ;; (`simple.el:4852`): the C binds `help-form` and asks; the
      ;; parameter is this tree's spelling of that binding.
      ;;--------------------------------------------------------------
      (let ((help-form-text
             (%emacs-format
              "There's a command already running in the default buffer,
so we can't start a new one in the same one.

Answering \"yes\" will %s.

Answering \"no\" will exit without doing anything, and won't
start the new command.

Also see the `async-shell-command-buffer' variable."
              (string-downcase action))))
        (parameterize ((*help-form* help-form-text))
          (unless (yes-or-no-p
                   (%emacs-format
                    "A command is running in the default buffer.  %s? "
                    action))
            (error "Shell command in progress")))))

    (define (max-mini-window-lines . args)
      ;; GNU Emacs's `max-mini-window-lines' (`simple.el:4895`):
      ;; "Compute maximum number of lines for echo area in FRAME. As
      ;; defined by `max-mini-window-height'. ... Result may be a
      ;; floating-point number, i.e. include a fractional number of
      ;; lines."
      ;;--------------------------------------------------------------
      (let* ((frame (or (and (pair? args) (car args)) (*current-frame*)))
             (height (*max-mini-window-height*)))
        (cond ((and (number? height) (inexact? height))
               (* (frame-height frame) height))
              ((integer? height) height)
              (else 1))))

    (define (display-message-or-buffer text . args)
      ;; GNU Emacs's `display-message-or-buffer' (`simple.el:4903`):
      ;; "Display MESSAGE in the echo area if possible, otherwise in a
      ;; pop-up buffer. ... Returns either the string shown in the echo
      ;; area, or when a pop-up buffer is used, the window used to
      ;; display it."
      ;;
      ;; TEXT is Emacs's MESSAGE: a Scheme parameter called `message`
      ;; would hide the function this calls (`minibuffer-message`'s
      ;; precedence). FORMAT.EL is not ported, so a buffer's contents
      ;; are not format-decoded first - nothing here passes one.
      ;;--------------------------------------------------------------
      (let ((buffer-name-arg (and (pair? args) (car args)))
            (action (and (pair? args) (pair? (cdr args)) (cadr args)))
            (frame-arg (and (pair? args) (pair? (cdr args))
                            (pair? (cddr args)) (caddr args))))
        (cond
         ;; "Trivial case where we can use the echo area."
         ((and (string? text) (not (string-search "\n" text)))
          (message "%s" text))
         ((and (string? text)
               (= (string-search "\n" text) (- (string-length text) 1)))
          (message "%s" (substring text 0 (- (string-length text) 1))))
         (else
          ;; "General case."
          (with-current-buffer
              (if (bufferp text)
                  text
                  (get-buffer-create (or buffer-name-arg "*Message*")))
            (unless (bufferp text)
              (erase-buffer)
              (insert text))
            (let ((lines
                   (if (= (buffer-size) 0)
                       0
                       (count-screen-lines #f #f #f
                                           (frame-minibuffer-window
                                            (*current-frame*))))))
              (cond ((= lines 0))
                    ((and (or (<= lines 1)
                              (<= lines
                                  (if (*resize-mini-windows*)
                                      (max-mini-window-lines)
                                      1)))
                          ;; "Don't use the echo area if the output buffer
                          ;; is already displayed in the selected frame."
                          (not (get-buffer-window (current-buffer))))
                     ;; "Echo area."
                     (goto-char (point-max))
                     (when (bolp)
                       (backward-char 1))
                     (message "%s" (buffer-substring (point-min) (point))))
                    (else
                     ;; "Buffer."
                     (goto-char (point-min))
                     (display-buffer (current-buffer) action frame-arg)))))))))

    (define shell-command-history (make<history> '()))
    ;; `shell-command-history` (`simple.el:4352`): "History list for
    ;; `shell-command`."

    (define minibuffer-local-shell-command-map
      ;; GNU Emacs's `minibuffer-local-shell-command-map`
      ;; (`simple.el:4387`): "Keymap used for completing shell commands
      ;; in minibuffer."
      ;;
      ;; **The TAB binding is not carried**: it is `completion-at-point`
      ;; in the C and this tree has no `completion-at-point` (the whole
      ;; `completion-in-region` half of `minibuffer.el` is unported).
      ;; The completion-list keys are.
      (let ((map (km:make-sparse-keymap)))
        (km:set-keymap-parent map minibuffer-local-map)
        (km:define-key map (kbd "M-<up>") minibuffer-previous-completion)
        (km:define-key map (kbd "M-<down>") minibuffer-next-completion)
        (km:define-key map (kbd "M-RET") minibuffer-choose-completion)
        map))

    (define (read-shell-command prompt . rest)
      ;; GNU Emacs's `read-shell-command` (`simple.el:4398`): "Read a
      ;; shell command from the minibuffer, and return it as a string."
      ;;
      ;; **Not carried**: the C's `(require 'shell)` with
      ;; `shell-completion-vars` and `minibuffer-default-add-function`
      ;; (`minibuffer-default-add-shell-commands`, which needs
      ;; `dired-aux`'s `shell-command-guess`).  Both make the prompt's
      ;; completion shell-aware; the read itself, the map and the
      ;; history are the C's.
      ;;--------------------------------------------------------------
      (let* ((initial (and (pair? rest) (car rest)))
             (hist (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (args (if (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest)))
                       (cddr rest)
                       '()))
             (default (and (pair? args) (car args))))
        (read-from-minibuffer prompt initial
                              minibuffer-local-shell-command-map
                              #f
                              (or hist shell-command-history)
                              default)))

    (define-command (shell-command command . rest)
      "Execute string COMMAND in inferior shell; display output, if any.
With prefix argument, insert the COMMAND's output at point.

Interactively, prompt for COMMAND in the minibuffer.

If COMMAND ends in `&', execute it asynchronously.  Otherwise
COMMAND is executed synchronously.

The asynchronous and separate-output-buffer arms are
`async-shell-command`'s and `shell-command-on-region`'s, as in the C."
      (interactive
       ;; **Two named gaps in this spec**: Emacs abbreviates the
       ;; directory in the prompt (`abbreviate-file-name`) and offers
       ;; the visited file's relative name as the initial contents
       ;; (`file-relative-name` for a file buffer, `dired-get-filename`
       ;; for a dired one).  All three are `files.el`/`dired.el`'s and
       ;; those libraries are above this one; the directory is shown
       ;; unabbreviated and the initial contents are nil.
       (list
        (read-shell-command
         (if (*shell-command-prompt-show-cwd*)
             (format #f "Shell command in `~a': " (default-directory))
             "Shell command: ")
         #f #f)
        (current-prefix-arg)
        (*shell-command-default-error-buffer*)))
      (let ((output-buffer (and (pair? rest) (car rest)))
            (error-buffer (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
      ;; "Look for a handler in case default-directory is a remote file
      ;; name."  No file-name handler is registered in this tree
      ;; (`find-file-name-handler` answers nil for everything), and the
      ;; branch is written as the C writes it.
      (let ((handler (find-file-name-handler (directory-file-name (default-directory))
                                             'shell-command)))
        (if handler
            (handler 'shell-command command output-buffer error-buffer)
            (if (and output-buffer
                     (not (string-match "[ \t]*&[ \t]*\\'" command))
                     (or (eq? output-buffer (current-buffer))
                         (and (string? output-buffer)
                              (eq? (get-buffer output-buffer) (current-buffer)))
                         (not (or (bufferp output-buffer) (string? output-buffer)))))
                ;; Synchronous command with output in current buffer.
                ;;
                ;; **The ERROR-BUFFER arm is a named gap**: Emacs sends
                ;; stderr to a temp file (`make-temp-file`, `files.el`)
                ;; and reads it back with `format-insert-file`
                ;; (`format.el`), and neither library is reachable from
                ;; here.  With ERROR-BUFFER nil - the default, and what
                ;; `shell-command-to-string` passes - the path is
                ;; Emacs's whole.
                (begin
                (when error-buffer
                  (error "shell-command: an error buffer needs format-insert-file (format.el is not ported)"))
                (barf-if-buffer-read-only)
                (push-mark #f #t)
                (shell-command-save-pos-or-erase 'output-to-current-buffer)
                ;; "We do not use -f for csh; we will not support broken
                ;; use of .cshrcs."
                (call-process-shell-command command #f #t)
                ;; "This is like exchange-point-and-mark, but doesn't
                ;; activate the mark."
                (goto-char (let ((pos (mark #t)))
                             (set-marker (mark-marker) (point)
                                         (current-buffer))
                             pos)))
                ;; Output goes in a separate buffer.
                (if (string-match "[ \t]*&[ \t]*\\'" command)
                    (shell-command--async command output-buffer error-buffer)
                    (shell-command-on-region (point) (point) command
                                             output-buffer #f error-buffer)))))))

    (define-custom *async-shell-command-width* #f
      "Number of display columns available for asynchronous shell command output.
If nil, use the shell default number (usually 80 columns).
If a positive integer, tell the shell to use that number of columns for
command output."
      :type '(choice (const :tag "Use system limit" nil)
                     (integer :tag "Fixed width" :value 80))
      :group 'shell
      :version "27.1")

    (define *comint-term-environment-function* (make-parameter #f))
    ;; ^ `comint-term-environment' (`comint.el'), which the C's async arm
    ;; reaches with `(require 'shell)` -> `comint`. comint is above this
    ;; library (it imports it), so it arrives through a seam, as the
    ;; completion display does; comint installs it as it loads. Nil means
    ;; no terminal environment - the answers are then the process's own,
    ;; and TERM is simply not forced for the child.

    (define *shell-command-process-filter-function* (make-parameter #f))
    ;; ^ `comint-output-filter', which the C gives the async process "for
    ;; proper handling of carriage motion". Same seam reason; nil means
    ;; the process keeps its default filter, which inserts the output.

    (define (shell-command--async command output-buffer error-buffer)
      ;; The asynchronous arm of GNU Emacs's `shell-command'
      ;; (`simple.el:4758'): "Command ending with ampersand means
      ;; asynchronous." ERROR-BUFFER is ignored, as the C's docstring
      ;; says it is.
      ;;
      ;; Named gaps: `(require 'shell)` and `(funcall
      ;; async-shell-command-mode)` - Shell mode is not ported, so the
      ;; output buffer keeps its existing major mode; the two
      ;; `kill-local-variable` calls on `shell-file-name`/
      ;; `shell-command-switch`, which are plain variables here, not
      ;; buffer-locals; and the `add-function`-based deferred display,
      ;; which is not ported - the buffer is displayed immediately even
      ;; when `async-shell-command-display-buffer` is nil.
      ;;--------------------------------------------------------------
      (let* ((_ (or (not output-buffer)
                    (bufferp output-buffer)
                    (string? output-buffer)
                    (error "Asynchronous shell commands cannot output to current buffer")))
             ;; "Remove the ampersand and test if the command is not empty
             ;; before creating a new buffer."
             (command (substring command 0 (match-beginning 0)))
             (_ (or (not (string=? command ""))
                    (error "Empty asynchronous command")))
             (buffer (get-buffer-create
                      (or output-buffer shell-command-buffer-name-async)))
             (bname (buffer-name buffer))
             (proc (get-buffer-process buffer))
             (directory (default-directory)))
        ;; "Ask the user what to do with already running process."
        (when proc
          (cond
           ((eq? (*async-shell-command-buffer*) 'confirm-kill-process)
            ;; "If will kill a process, query first."
            (shell-command--same-buffer-confirm "Kill it")
            (kill-process proc))
           ((eq? (*async-shell-command-buffer*) 'confirm-new-buffer)
            ;; "If will create a new buffer, query first."
            (shell-command--same-buffer-confirm "Use a new buffer")
            (set! buffer (generate-new-buffer bname)))
           ((eq? (*async-shell-command-buffer*) 'new-buffer)
            ;; "It will create a new buffer."
            (set! buffer (generate-new-buffer bname)))
           ((eq? (*async-shell-command-buffer*) 'confirm-rename-buffer)
            ;; "If will rename the buffer, query first."
            (shell-command--same-buffer-confirm "Rename it")
            (with-current-buffer buffer
              (rename-buffer (buffer-name (current-buffer)) #t))
            (set! buffer (get-buffer-create bname)))
           ((eq? (*async-shell-command-buffer*) 'rename-buffer)
            ;; "It will rename the buffer."
            (with-current-buffer buffer
              (rename-buffer (buffer-name (current-buffer)) #t))
            (set! buffer (get-buffer-create bname)))))
        (with-current-buffer buffer
          (shell-command-save-pos-or-erase)
          (set!buffer-default-directory (current-buffer) directory)
          (let* ((width (*async-shell-command-width*))
                 (term (or (and (*comint-term-environment-function*)
                                ((*comint-term-environment-function*)))
                           '()))
                 (env (append
                       (if (and (exact-integer? width) (>= width 0))
                           (list (%emacs-format "COLUMNS=%d" width))
                           '())
                       term
                       (*process-environment*))))
            (parameterize ((*process-environment* env))
              (set! proc
                    (start-process-shell-command "Shell" buffer command))))
          (set-buffer-local-value! (current-buffer) 'mode-line-process
                                   '(":%s"))
          (set-buffer-local-value!
           (current-buffer) 'revert-buffer-function
           (lambda rest (shell-command--async command buffer error-buffer)))
          (set-process-sentinel proc shell-command-sentinel)
          (let ((filter (*shell-command-process-filter-function*)))
            (when filter
              (set-process-filter proc filter)))
          (display-buffer buffer '(#f (allow-no-window . #t))))
        proc))

    (define-command (async-shell-command command . rest)
      "Execute string COMMAND asynchronously in background.

Like `shell-command', but adds `&' at the end of COMMAND
to execute it asynchronously.

The output appears in OUTPUT-BUFFER, which could be a buffer or
the name of a buffer, and defaults to `shell-command-buffer-name-async'
if nil or omitted.

You can customize `async-shell-command-buffer' to specify what to do
when the buffer specified by `shell-command-buffer-name-async' is
already taken by another running shell command.

Optional argument ERROR-BUFFER is for backward compatibility; it
is ignored, and error output of the async command is always
mingled with its regular output."
      (interactive
       ;; The C's initial-contents (the visited file's relative name) is
       ;; `files.el`'s, above this library, and is a named gap in
       ;; `shell-command`'s spec too.
       (list
        (read-shell-command
         (if (*shell-command-prompt-show-cwd*)
             (%emacs-format "Async shell command in `%s': "
                            (default-directory))
             "Async shell command: ")
         #f #f)
        #f
        (*shell-command-default-error-buffer*)))
      (let ((output-buffer (and (pair? rest) (car rest)))
            (error-buffer (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (unless (string-match "&[ \t]*\\'" command)
          (set! command (concat command " &")))
        (shell-command command output-buffer error-buffer)))

    (define-command (shell-command-on-region start end command . rest)
      "Execute string COMMAND in inferior shell with region as input.
Normally display output (if any) in temp buffer specified
by `shell-command-buffer-name'; prefix arg means replace the region
with it.  Return the exit code of COMMAND.

To specify a coding system for converting non-ASCII characters
in the input and output to the shell command, use \\[universal-coding-system-argument]
before this command.  By default, the input (from the current buffer)
is encoded using coding-system specified by `process-coding-system-alist',
falling back to `default-process-coding-system' if no match for COMMAND
is found in `process-coding-system-alist'.

If the command generates output, the output may be displayed
in the echo area or in a buffer.
If the output is short enough to display in the echo area
\\(determined by the variable `max-mini-window-height' if
`resize-mini-windows' is non-nil), it is shown there.
Otherwise it is displayed in the buffer named by `shell-command-buffer-name'.
The output is available in that buffer in both cases.

If there is output and an error, a message about the error
appears at the end of the output.

If the optional fourth argument OUTPUT-BUFFER is non-nil,
that says to put the output in some other buffer.
If OUTPUT-BUFFER is a buffer or buffer name, put the output there.
If OUTPUT-BUFFER is not a buffer and not nil,
insert output in the current buffer.
In either case, the output is inserted after point (leaving mark after it).

If REPLACE, the optional fifth argument, is non-nil, replace the
region with the output.
The optional sixth arg ERROR-BUFFER, if non-nil, is a buffer or
buffer name to which to direct the command's standard error output.
The optional seventh arg DISPLAY-ERROR-BUFFER, if non-nil, means to
display the error buffer if there were any errors.
REGION-NONCONTIGUOUS-P is ignored and meant for internal use only."
      (interactive
       (let ((string #f))
         (unless (mark)
           (user-error "The mark is not set now, so there is no region"))
         ;; "Do this before calling region-beginning and region-end, in
         ;; case subprocess output relocates them while we are in the
         ;; minibuffer."
         (set! string (read-shell-command "Shell command on region: "))
         (list (region-beginning) (region-end) string
               (current-prefix-arg) (current-prefix-arg)
               (*shell-command-default-error-buffer*) #t #f)))
      (let ((output-buffer (and (pair? rest) (car rest)))
            (replace (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (error-buffer (and (pair? rest) (pair? (cdr rest))
                               (pair? (cddr rest)) (caddr rest)))
            (display-error-buffer (and (pair? rest) (pair? (cdr rest))
                                       (pair? (cddr rest))
                                       (pair? (cdddr rest))
                                       (car (cdddr rest))))
            (exit-status #f))
        (when error-buffer
          (error "shell-command-on-region: an error buffer needs format-insert-file (format.el is not ported)"))
        ;; The C's `region-noncontiguous-p` arm is not carried:
        ;; rectangular regions and `region-extract-function` are not
        ;; ported, and the interactive spec always passes nil here.
        (if (or replace
                (and output-buffer
                     (not (or (bufferp output-buffer)
                              (string? output-buffer)))))
            ;; "Replace specified region with output from command."
            (let ((swap (and replace (< start end))))
              ;; "Don't muck with mark unless REPLACE says we should."
              (goto-char start)
              (when (and replace (not (eq? replace 'no-mark)))
                (push-mark (point) 'nomsg))
              (set! exit-status
                    (call-shell-region start end command replace #t))
              ;; "Don't muck with mark unless REPLACE says we should."
              (when (and replace swap (not (eq? replace 'no-mark)))
                (exchange-point-and-mark)))
            ;; "No prefix argument: put the output in a temp buffer,
            ;; replacing its entire contents."
            (let ((buffer (get-buffer-create
                           (or output-buffer shell-command-buffer-name))))
              ;; `set-buffer-major-mode` is files.el's, above this
              ;; library; the output buffer keeps its mode (named gap).
              (dynamic-wind
               (lambda () #f)
               (lambda ()
                 (if (and (eq? buffer (current-buffer))
                          (or (not (*shell-command-dont-erase-buffer*))
                              (eq? (*shell-command-dont-erase-buffer*)
                                   'erase))
                          (and (not (eq? buffer
                                          (get-buffer
                                           shell-command-buffer-name)))
                               (not (region-active-p))))
                     ;; "If the input is the same buffer as the output,
                     ;; delete everything but the specified region, then
                     ;; replace that region with the output."
                     (begin
                       (set!buffer-read-only buffer #f)
                       (delete-region (max start end) (point-max))
                       (delete-region (point-min) (min start end))
                       (set! exit-status
                             (call-process-region
                              (point-min) (point-max) shell-file-name
                              #t #t #f shell-command-switch command)))
                     ;; "Clear the output buffer, then run the command
                     ;; with output there."
                     (begin
                       (let ((directory (default-directory)))
                         (with-current-buffer buffer
                           (unless output-buffer
                             (set!buffer-default-directory
                              (current-buffer) directory))
                           (shell-command-save-pos-or-erase)))
                       (set! exit-status
                             (call-shell-region start end command #f
                                                buffer)))))
               (lambda ()
                 ;; "Report the output."
                 (with-current-buffer buffer
                   (set-buffer-local-value!
                    (current-buffer) 'revert-buffer-function
                    (lambda rest (shell-command command)))
                   (set-buffer-local-value!
                    (current-buffer) 'mode-line-process
                    (cond ((not exit-status) " - Error")
                          ((string? exit-status)
                           (%emacs-format " - Signal [%s]" exit-status))
                          ((not (equal? 0 exit-status))
                           (%emacs-format " - Exit [%d]" exit-status))
                          (else #f)))
                   (if (> (point-max) (point-min))
                       ;; "There's some output, display it."
                       (begin
                         (display-message-or-buffer (current-buffer))
                         (shell-command-set-point-after-cmd buffer))
                       ;; "No output; error?"
                       (let ((output "no output"))
                         (cond ((not exit-status)
                                (message "(Shell command failed with error)"))
                               ((equal? 0 exit-status)
                                (message "(Shell command succeeded with %s)"
                                         output))
                               ((string? exit-status)
                                (message "(Shell command killed by signal %s)"
                                         exit-status))
                               (else
                                (message
                                 "(Shell command failed with code %d and %s)"
                                 exit-status output))))))))))
        exit-status))

    ;; `bindings.el:1264`-`:1266`'s three keys. Their commands name this
    ;; library's prompting half, so the bindings live here, after the
    ;; definitions (a binding is a value).
    (define-key *default-keymap* (kbd "M-!") shell-command)
    (define-key *default-keymap* (kbd "M-|") shell-command-on-region)
    (define-key *default-keymap* (kbd "M-&") async-shell-command)

    ;; `shell-command-to-string` (`simple.scm`) calls through here.
    (*shell-command-function* shell-command)

    ;; `fringe-query-style` (`fringe.el:212`) reads its style through
    ;; the minibuffer; the fringe library is below this one, so it has
    ;; a seam rather than an import. Installed after `completing-read`
    ;; exists, as every seam that names a same-library procedure is.
    (*fringe-completing-read-function*
     (lambda (prompt collection require-match)
       (completing-read prompt collection #f require-match)))

    ;; `minibuf_level`'s half of `recursion-depth` (`keyboard.scm`'s
    ;; `Frecursion_depth`): that library is below this one, so the depth
    ;; reaches it through the seam. `minibuffer-depth` is this library's
    ;; `(minibuf_level)`, so it is installed after the definition, as
    ;; every seam naming a same-library procedure is.
    (*minibuffer-depth-function* minibuffer-depth)

    ;; `indent-for-tab-command`'s completion arm (`indent.el:195`) calls
    ;; `completion-at-point`, which is this library's. `(schemacs indent)`
    ;; is below this one, so the call arrives through its seam - and the
    ;; seam had no installer until this line, so TAB with
    ;; `tab-always-indent` = `complete` raised "not ported" even though
    ;; the command exists.
    (*completion-at-point-function* completion-at-point)

    ))
