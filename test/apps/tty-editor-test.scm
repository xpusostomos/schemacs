(import
 (only (schemacs fns) %count-lines *use-dialog-box* use-file-dialog
       string-equal)
 (scheme base)
 (scheme char)
 (scheme file)
 (only (rnrs io ports) get-bytevector-all put-bytevector)
 (only (guile) chmod eval mkdir sort)
 ;; `make' is GOOPS's: the test display object is made with it.
 (only (oop goops) make define-class define-method)
 (only (ice-9 exceptions) exception-message)
 (prefix (schemacs keymap) km:)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (srfi srfi-13) string-contains)
 
 ;; The literal search is `search.c`'s and lives in `search.scm`.
 (only (schemacs search) string-search-forward)
 (only (schemacs frame)
       *current-frame* *echo-area-buffer* *minibuffer*
       frame-height frame-editor frame-message frame-keymap-state
       frame-message-timer set!frame-message
       frame-selected-window new-frame set!frame-selected-window
       *frame-list* *frame-creation-function* frame? frame-list frame-live-p
       frame-output *before-make-frame-hook* *after-make-frame-functions*
       *frame-focus*
       frame-parameter frame-parameters set-frame-parameter
       modify-frame-parameters *default-frame-alist*
       frame-name selected-frame select-frame next-frame previous-frame
       select-window window-frame
       delete-frame delete-other-frames other-frame make-frame
       set-window-buffer! set!window-width
       ;; the recenter-at-the-end group: the start writer, the force
       ;; flag it raises, and the command that writes the start directly
       set-window-start! window-force-start? recenter
       set!%window-width set-window-pixel-width! window-pixel-width
       frame-root-window
       window-internal?
       window-list
       set!window-height set!window-width
       set-window-point! window-body-height window-body-width
       ;; the recentring group's mid-line start reads these
       window-body-top window-start-at-line-beg
       window-buffer window-edges frame-minibuffer-window
       window-height window-point window-right-border? window-top
       ;; the region's overlay lives in a window parameter
       window-parameter
       *post-command-hook* *pre-command-hook*
       window-width set-window-margins window-margins)
 (only (schemacs subr) add-hook remove-hook)
 (only (schemacs mwheel) mouse-wheel-mode-variable mwheel-scroll)
 (only (schemacs abbrev)
       make-abbrev-table define-abbrev set!local-abbrev-table
       set!abbrev-mode-variable! abbrev-mode-variable)
 (only (schemacs keyboard)
       key-binding *minor-mode-overriding-map-alist*
       command-remapping dispatch-key-event dispatch-input-event timer-check!
       *unread-command-events*
       recursive-edit exit-recursive-edit recursion-depth
       ;; What kind of event the last one was, and the record the read
       ;; makes of it - the dialog group's subject.
       *last-nonmenu-event* record-nonmenu-event!
       ;; `read-key-sequence`'s answer rule and its ESC prefix - see the
       ;; group at the end of this file.
       read-key-sequence read-key-sequence-vector
       ;; the recorded chord and its three readers
       *this-command-keys* this-command-keys this-single-command-keys
       this-command-keys-vector
       ;; the error-output hook the command loop reports through
       command-error-function
       ;; The outermost loop, and the quit it has to survive - see
       ;; "an error in the read does not end the loop" below.
       event-loop signal-quit
       ;; `read_char`'s rule for a pending quit, which the group below
       ;; "the quit is a key here" pins: the event, the flag, and the
       ;; inhibited read's binding.
       read-key-event read-char-exclusive *quit-flag* *inhibit-quit* quit-char
       ;; ...and the reader that must be able to quote the C-g.
       quoted-insert
       ;; The signal handler and the wake a `select`-based front end
       ;; gives it - see "the quit is a key here" below.
       handle-interrupt *signal-wake-function*
       ;; `signal_or_quit`'s debugger offer, which the group at the end
       ;; of this file drives end to end.
       with-debugger)
 ;; The cursor's type, which `xdisp.sld' resolves from the buffer's
 ;; `cursor-type' - the tests below are its rule, not the drawing of it.
 ;; The debugger's own option (`eval.c`'s), and its library, which is
 ;; what installs `*debugger*` - see the group at the end of this file.
 (only (schemacs eval) debug-on-error)
 (only (schemacs core debug) debugger-mode-map)
 (only (schemacs xdisp)
       *truncate-partial-width-windows* get-window-cursor-type face->attribute
       line-display-rows render! redisplay-frames! window-line-height
       window-truncates-lines? scroll-to-cursor!
       window-start window-end pos-visible-in-window-p posn-at-x-y
       ;; the recentring group below: the cursor's screen position and the
       ;; row-accurate mover a scroll uses
       cursor-screen-position window-move-screen-lines)
 ;; The dispatch asks the display what a raw event means, and this is the
 ;; display it asks: a terminal object with no curses behind it, which is
 ;; all the character events these tests feed ever need (only an extended
 ;; keycode would ask the terminal's terminfo, and none is used here).
 (only (schemacs dispnew) current-display key-event->key
       update-mode-lines? set-update-mode-lines!
       windows-or-buffers-changed?
       lookup-face realize-face face-metrics
       ;; The generic the test below extends, so that its method attaches to
       ;; the display's own and not to a fresh generic of that name.
       read-input-event
       ;; The file chooser hole and the "is this a window system" test -
       ;; the dialog group's stub display defines both.
       x-file-dialog window-system-display?)
 (only (schemacs test-display) <test-display> test-display-script
       set!test-display-script test-display-glyphs
       set!test-display-glyphs
       test-display-frames-deleted test-display-cursor
       test-display-terminal-cursor)
 (only (schemacs keymap) *current-keymap* *default-keymap*)
 ;; `kbd' - the tree's spelling of a key, and the event a test presses.
 (only (schemacs character) kbd)
 (only (schemacs dired)
       dired dired-directory dired-noselect dired-revert
       ;; The prompt that asks for a folder chooser when a dialog is
       ;; used - the dialog group below.
       dired-read-dir-and-switches)
 (only (schemacs marker) marker-position set-marker)
 (only (schemacs buffer) buffer-name major-mode get-buffer mode-name
       local-variable-p buffer-local-value
       with-current-buffer
       ;; `message-overlay-text` reads the overlay `minibuffer-message`
       ;; puts at the end of the prompt's buffer.
       overlays-in overlay-get
       ;; the region-overlay group below reads what
       ;; `redisplay--update-region-highlight` put in the window
       overlayp overlay-buffer overlay-start overlay-end
       make-overlay overlay-put
       ;; `BVAR (b, mark)` - the slot itself, which is what the mark is
       ;; now that `text-editor-mark`/`set!text-editor-mark` are gone.
       %mark-marker set-point allocate-buffer set!text-editor-buffer-name buffer-pt set-buffer-modified-p set!buffer-read-only text-editor-undo-list buffer-beg buffer-z buffer-read-only? set!text-editor-file-name
       buffer-clip-changed)
 (only (schemacs buff-menu)
       *Buffer-menu-del-char* Buffer-menu-buffer Buffer-menu-beginning
       Buffer-menu-execute Buffer-menu-redraw! list-buffers-noselect)
 ;; the test's own mark helper walks the lines, so it needs the two line
 ;; primitives
 (only (schemacs editfns) eobp forward-line buffer-string propertize)
 ;; the marks are text now, so the tests read and write them the way a
 ;; command does
 (only (schemacs core tabulated-list)
       tabulated-list-get-id tabulated-list-set-col)
 (only (guile) string-contains string-prefix? string-split string-index)
 (only (schemacs command) run-command apply-command
       define-command command? command-record-of)
 (only (schemacs command)
       command-doc-string command-interactive-spec command-name)
 ;; `custom-set-variables' records into the `user' theme, so it is
 ;; `(schemacs theme)`'s - `custom.el`'s theme half.
 (only (schemacs theme) custom-set-variables)
 ;; `face-remap.el`'s buffer-local scaling, whose *lighter* is what a
 ;; terminal can show of it - see the test below.
 (only (schemacs face-remap)
       text-scale-increase text-scale-mode-amount text-scale-mode-lighter
       face-remapping-alist)
 (only (schemacs intervals) get)
 (only (schemacs buffer)
       buffer-local-value set-buffer-local-value!
       *buffer-list* *current-buffer* *kill-buffer-query-functions*
       buffer-cursor-in-non-selected-windows buffer-cursor-type
       buffer-list buffer-name bufferp buffer-live-p get-buffer
       get-buffer-create
       %kill-buffer
       set-buffer-local-value!
       current-buffer set-buffer
       buffer-local-keymap set!buffer-local-keymap set!buffer-default-directory
       set!buffer-cursor-in-non-selected-windows set!buffer-cursor-type
       set!buffer-truncate-lines set!buffer-word-wrap erase-buffer)
 
 (only (schemacs intervals) set!buffer-intervals)
 (prefix (schemacs intervals) iv:)
 ;; The file primitives moved to the library that mirrors the C they
 ;; are from, `fileio.c'; the rest of this list is still `files.el''s.
 (only (schemacs fileio)
       expand-file-name file-name-directory-part file-name-nondirectory-part)
 (only (schemacs files)
       *require-final-newline* ensure-final-newline-on-visit
       files--buffers-needing-to-be-saved
       find-file-noselect note-file-read-only!
       save-buffer buffer-file-coding-system
       kill-buffer
       handle-delete-frame
       ;; `read-file-name`'s dialog branch and the predicate that chooses
       ;; it - the dialog group below.
       read-file-name read-directory-name next-read-file-uses-dialog-p
       keyboard-escape-quit)
 ;; `try-completion' and `all-completions' are `minibuf.c''s.
 (only (schemacs coding) coding-system-name)
 (only (schemacs minibuf) all-completions test-completion try-completion)
 (only (schemacs minibuffer)
       completion-all-completions completion-boundaries
       completion-file-name-table
       *completion-show-inline-help* *completions-header-format*
       *completions-format*
       completion-setup-function completions-header-string
       display-completion-list
       *minibuffer-completing-file-name*
       *minibuffer-message-timeout*
       ;; The overlay a message during a prompt is drawn from, and the
       ;; timer that takes it down (`minibuffer.el:848`).
       *minibuffer--message-timer* minibuffer--message-overlay-pos
       completion--do-completion completion--map-for completion--message
       make<minibuffer>
       minibuffer--bitset minibuffer-complete minibuffer-complete-and-exit
       minibuffer-complete-word minibuffer-completion-help
       completion--complete-and-exit
       completion-in-region completion-in-region-mode
       *completion-in-region--data* *completion-in-region-function*
       *completion-in-region-mode-predicate*
       *minibuffer-completion-table* *minibuffer-completion-predicate*
       *minibuffer-completion-confirm* minibuffer-confirm-exit-commands
       internal-complete-buffer internal-complete-buffer-except
       buffer-name-history history? history-entries set!history-entries
       file-name-history
       minibuffer-local-filename-completion-map
       minibuffer-local-must-match-map
       minibuffer-contents minibuffer-contents-no-properties
       minibuffer-cursor-column minibuffer-history
       minibuffer-local-completion-map minibuffer-local-map minibuffer-message
       minibuffer-set-contents! minibufferp
       read-from-minibuffer *minibuffer-setup-hook*)
 (only (schemacs buffer) mark-active)
 (only (schemacs data) default-value)
 (only (schemacs command) *mark-even-if-inactive*)
 (only (schemacs command)
       *read-string-function* *read-number-function*
       *interactive-read-file-name-function*
       *interactive-read-directory-name-function*
       *interactive-read-existing-buffer-function*
       *interactive-read-buffer-function*
       *read-command-function* *read-variable-function*
       *read-minibuffer-function* *eval-minibuffer-function*
       *read-char-event-function* *message-clear-function*
       *read-key-sequence-function* *read-key-sequence-vector-function*
       *interactive-read-function-name-function*)
 (only (schemacs editfns)
       buffer-substring-no-properties delete-region goto-char point point-max point-min
       char-after
       narrow-to-region widen save-restriction
       message
       region-beginning region-end
       text-editor-cursor-column insert buffer-string
)
 ;; `paragraphs.el': imported for the *bindings* its load installs (M-h,
 ;; M-k, M-C-k), which is why the M-h test below presses a key at all.
 (only (schemacs glyph)
       %glyph-char glyph-face-id glyph-row-start glyph-row-end
       display-pos-pos glyph-row-used glyph-row-glyphs
       glyph-row-for-charpos-p)
 (only (schemacs matrix)
       window-current-matrix glyph-matrix-row-ref glyph-matrix-rows)
 (only (schemacs textprop)
       get-text-property put-text-property add-text-properties
       remove-list-of-text-properties)
 (only (schemacs textmodes paragraphs) mark-paragraph)
 (only (schemacs simple)
       special-mode-map
       column-number-mode
       *kill-do-not-save-duplicates* *kill-ring* *kill-ring-max*
       *kill-ring-yank-pointer*
       *last-command* *pending-undo-list* undo--last-change-was-undo-p
       read-only-mode
       current-kill kill-append kill-new kill-region kill-ring-save
       *use-empty-active-region* activate-mark mark mark-ring push-mark
       region-active-p set-mark use-region-p
       ;; the region-overlay group: a plain variable, as Emacs has it
       highlight-nonselected-windows
       *this-command* *this-original-command*
       *prefix-cu* *prefix-digits* *prefix-negative*
       clear-prefix! pending-uarg prefix-argument-description
       prefix-echo-pending? request-prefix-echo! self-insert-command
       ;; The vertical motion of `simple.el` and Visual Line mode's
       ;; commands.
       next-line previous-line line-move line-move-1
       *line-move-visual* *goal-column* *track-eol*
       visual-line-mode beginning-of-visual-line end-of-visual-line
       kill-visual-line next-logical-line previous-logical-line
       set-goal-column
       beginning-of-buffer end-of-buffer
       *next-error-highlight*)
 (only (schemacs isearch)
       *search-case-fold?* *search-pattern*
       ;; The search step, as Emacs's `isearch-search` performs it: point
       ;; is moved to the match and the answer is whether there was one.
       isearch-search-from-point! isearch-search-regexp
       word-search-regexp isearch-symbol-regexp
       isearch--describe-regexp-mode
       isearch-message
       isearch-forward isearch-forward-regexp
       isearch-string isearch-success isearch-other-end
       isearch-case-fold-search isearch-regexp isearch-regexp-function)
 ;; `menu-bar-mode` sets a frame parameter on every frame; loading the
 ;; library also puts the standard menus in the global map, which nothing
 ;; in this suite reads.
 (only (schemacs menu-bar) menu-bar-mode *menu-bar-mode*)
 (only (schemacs window)
   window-prev-buffers switch-to-prev-buffer switch-to-next-buffer
       delete-window delete-other-windows display-buffer get-buffer-window
       pop-to-buffer-same-window
       set-window-hscroll!
       split-window
       switch-to-buffer)
 (only (schemacs indentc) window-full-width? window-line-rows-at)
 ;; `indent-for-tab-command`'s completion arm (`test below`).
 (only (schemacs xdisp)
       *mode-line-format* cursor-screen-position format-mode-line
       line-display-width
       line-face-runs mode-line-string status-string)
 (only (schemacs command)
       command-name command-type?)
 )

;; Regression tests for the ncurses frontend's key dispatch: the
;; universal argument (C-u) and the kill ring.
;;
;; The tests drive the frontend the way the event loop does - as a
;; stream of ncurses key events the display is asked to name, through
;; `key-event->key' - rather than as raw bytes, because the
;; translation from a keystroke to a path is itself part of what can
;; break (TAB arrives as `#\tab' but is bound as C-i, and the arrow keys
;; arrive as integers). Only `dispatch-key-event' is called, so no
;; terminal is opened and the whole file runs headless.

;;--------------------------------------------------------------------
;; Harness

(define *test-display*
  ;; The display the dispatch asks what an event means. It is
  ;; `(schemacs test-display)''s: an object that answers the
  ;; interface and draws nowhere, so this suite needs no front end - which
  ;; is the point of it (it used to borrow a `<tty-display>' and drag the
  ;; terminal's library in with it).
  ;;--------------------------------------------------------------
  (make <test-display>))

(current-display *test-display*)

;; **The test frames have no menu bar.** A terminal frame shows one by
;; default - `menu-bar-mode` is on - and a bar takes a row the tests
;; below measure text from. Emacs's own tests turn it off the same way,
;; with `(menu-bar-mode -1)`; the bar has its own tests in
;; `menu-bar-tests.scm` and the terminal's drawing of it is exercised at
;; a pty.
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))

(define (test-frame ed)
  ;; A frame over a 24x80 screen with one window filling it, showing ED,
  ;; which is what `(new-frame ed)' makes when a terminal is open. These
  ;; tests open none, so the size is given rather than asked for.
  ;;--------------------------------------------------------------
  (new-frame ed 24 80))


(define (run-keys-named name)
  ;; Run one named key *event* over the text "abc" and answer what the
  ;; buffer holds afterwards. This is `run-keys*' with `dispatch-key-event'
  ;; called directly, since a named key has no byte for a display to
  ;; decode into an event - `f13' and `insert' are symbols, and a
  ;; character's event is its own code.
  (parameterize ((*buffer-list* '())
                 (*current-buffer* #f)
                 (*this-command* #f)
                 (*last-command* #f)
                 (*kill-buffer-query-functions* #f))
    (let* ((ed (allocate-buffer))
           (frame (test-frame ed)))
      (parameterize ((*current-frame* frame) (*echo-area-buffer* #f))
        (set-window-buffer! (frame-selected-window frame) ed)
        (*current-buffer* ed)
        (with-current-buffer ed (insert "abc"))
        (dispatch-key-event frame name)
        (with-current-buffer ed (buffer-substring-no-properties (point-min) (point-max)))))))

(define (run-keys* text evs)
  ;; Load TEXT into a fresh buffer, run EVS over it, and return
  ;; (buffer-contents cursor-index latest-kill echo-message). The kill
  ;; ring, the flags it works with and the undo state are module state,
  ;; so bind them fresh for every run: otherwise one test's kills leak
  ;; into the next. The third element is the front of the ring - what
  ;; `*kill-buffer*' used to be, before the ring replaced it.
  ;;--------------------------------------------------------------
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame)
                   (*search-pattern* #f)
                   (*search-case-fold?* #t)
                   (*kill-ring* '())
                   (*kill-ring-yank-pointer* '())
                   (*this-command* #f)
                   (*last-command* #f)
                   (*pending-undo-list* #f)
                   (*buffer-list* '())
                   (*current-buffer* #f)
                   (*kill-buffer-query-functions* '()))
      (with-current-buffer ed (insert text))
      (set-point ed (buffer-beg ed))
      (for-each (lambda (ev) (dispatch-input-event frame ev)) evs)
      (list (with-current-buffer ed (buffer-substring-no-properties (point-min) (point-max)))
            (buffer-pt ed)
            ;; the latest kill, which is the front of the ring - and
            ;; #f when nothing has been killed yet, Elisp's `(car nil)'
            (if (pair? (*kill-ring*)) (car (*kill-ring*)) #f)
            (frame-message frame)))))

(define (run-keys text evs)
  ;; The buffer contents and cursor of RUN-KEYS*, which is what most
  ;; tests are about.
  ;;--------------------------------------------------------------
  (let ((result (run-keys* text evs)))
    (cons (car result) (cadr result))))

(define (letters n)
  ;; N lowercase letters, for exercising runs of self-inserting
  ;; characters.
  ;;--------------------------------------------------------------
  (let loop ((i (- n 1)) (acc '()))
    (if (< i 0) acc (loop (- i 1) (cons (integer->char (+ 97 (modulo i 26))) acc)))))

;; The key events used below.
(define C-u (integer->char 21))
(define C-v (integer->char 22))
(define C-p (integer->char 16))
(define C-k (integer->char 11))
(define C-y (integer->char 25))
(define C-d (integer->char 4))
(define C-n (integer->char 14))
(define C-p (integer->char 16))
(define C-f (integer->char 6))
(define C-a (integer->char 1))
(define C-b (integer->char 2))
(define C-e (integer->char 5))
(define C-g (integer->char 7))
(define C-q (integer->char 17))
(define C-underscore (integer->char 31))   ; C-_ and C-/ are the same byte
(define C-x (integer->char 24))
(define C-w (integer->char 23))
(define ESC #\esc)
;; M-w and M-y are *two* key events each - ESC then the letter - so they
;; are spliced into a key list rather than passed as one.
(define M-w (list ESC #\w))
(define M-y (list ESC #\y))

;;--------------------------------------------------------------------
;; The universal argument

(test-begin "schemacs_ncurses_editor_command")
;; `define-command' defines a command whose name is bound to the procedure
;; itself - so it can be called from code with ordinary arguments, as
;; `(kill-region 1 5)' would be - and files its `<command-type>' record
;; in the command obarray, where `M-x' and the keymap's dispatch read
;; the interactive specification. The record's API *is* the procedure,
;; so a programmatic call through the record and a direct call run the
;; same code, and the docstring is Guile's own copy.
(define-command (test-doubling-command x)
  "Double X, for testing `define-command'."
  (interactive "p")
  (* x 2))

(define-command (test-zero-arg-command)
  "A zero-argument command."
  (interactive)
  "zero")

(test-equal '(14 "zero")
  (list (test-doubling-command 7) (test-zero-arg-command)))

(test-equal '("test-doubling-command" uarg #t 28)
  (let ((record (command-record-of test-doubling-command)))
    (list (command-name record)
          (command-interactive-spec record)
          (command? test-doubling-command)
          (apply-command record 14))))

(test-equal "Double X, for testing `define-command'."
  (command-doc-string (command-record-of test-doubling-command)))

(test-equal #f
  (command-record-of (lambda (x) x)))

;; ------------------------------------------------------------------
;; `C-x d' is *not* tested here.
;;
;; The binding and the way in are both in place, but `C-x d' prompts, and
;; a prompting command cannot be driven with `dispatch-input-event' in
;; this harness: `read-minibuffer-1' reads its keys from the display
;; rather than through the command loop, so the keys fed to it go
;; nowhere. Every prompting command in the tree is therefore tested in
;; `tools/pty-check.py', which types at a real terminal - see its
;; `dired' check.


;; ------------------------------------------------------------------
;; An unbound key is *undefined*, and is not a self-inserting character
;;
;; The old helper handed the catch-all self-insert layer a
;; character for *any* unmodified key, so an unbound *named* key
;; (`<f13>', `<select>') reached `self-insert-command' and it inserted
;; the key's *name* as text. In a read-only buffer the same keys said
;; only "Buffer is read-only" and otherwise did nothing, which is how
;; PgUp and PgDn appeared to be dead in Dired. Emacs reaches
;; `self-insert-command' only for a character event.
;;
;; `<insert>' is bound now - to `overwrite-mode', as Emacs binds it - so
;; it is no longer an example here, and it has a test of its own below.

(test-equal '("abc" "abc" "abcz")
  ;; a named key that no map binds, then a character, then nothing
  (list (run-keys-named 'f13)
        (run-keys-named 'select)
        (run-keys-named (char->integer #\z))))


(test-end "schemacs_ncurses_editor_command")

(test-begin "schemacs_ncurses_editor_prefix_argument")

;; A bare C-u is 4, C-u C-u is 16, and digits typed after C-u replace
;; the count.
(test-equal '("aaaaX" . 5) (run-keys "X" (list C-u #\a)))
(test-equal '("aaaX" . 4) (run-keys "X" (list C-u #\3 #\a)))
(test-equal (cons (string-append (make-string 16 #\a) "X") 17)
  (run-keys "X" (list C-u C-u #\a)))

;; The prefix reaches every count-taking command, not just self-insert.
;; TAB is `indent-for-tab-command` now, which takes the prefix for its
;; rigid-sexp arm and not as a repeat count: Emacs 31.1 answers
;; "\tX" with point 2 for `C-u TAB` on "X".
(test-equal '("\tX" . 2) (run-keys "X" (list C-u #\tab)))
(test-equal '("\n\n\n\nX" . 5) (run-keys "X" (list C-u #\return)))
(test-equal '("o" . 1) (run-keys "hello" (list C-u C-d)))
(test-equal '("a\nb\nc\nd\ne" . 9) (run-keys "a\nb\nc\nd\ne" (list C-u C-n)))
(test-equal '("one two three four" . 19)
  (run-keys "one two three four" (list C-u ESC #\f)))

;; The prefix is pending state: it survives the keys of a chord and is
;; consumed when a command finally runs.
;; The *raw* prefix of a bare `C-u' is the list `(4)', which is GNU
;; Emacs's own value for it - `universal-argument' sets `prefix-arg' to
;; `(list 4)'. That is what lets a command tell `C-u' from `C-u 4'.
(test-equal '(4)
  (let* ((ed (allocate-buffer))
        (frame (test-frame ed)))
    (parameterize ((*current-frame* frame))
      (dispatch-key-event frame (key-event->key (current-display) C-u))
      (dispatch-key-event frame (key-event->key (current-display) (integer->char 24)))
      (pending-uarg))))

(test-equal #f
  (let* ((ed (allocate-buffer))
        (frame (test-frame ed)))
    (parameterize ((*current-frame* frame))
      (dispatch-key-event frame (key-event->key (current-display) C-u))
      (dispatch-key-event frame (key-event->key (current-display) #\a))
      (pending-uarg))))

;; `C-x C-u` is `upcase-region` (`simple.scm`'s binding of it): a C-u
;; that is the *second* event of a chord belongs to the chord's prefix
;; map, not to the numeric-argument reader. It used to be taken for a
;; second C-u of a prefix, so the chord never completed.
(test-equal '("ABC" . 4)
  (run-keys "abc" (list #\nul (integer->char 5) (integer->char 24) C-u)))

;; An undefined key ends the chord and discards the prefix with it.
(test-equal #f
  (let* ((ed (allocate-buffer))
        (frame (test-frame ed)))
    (parameterize ((*current-frame* frame))
      (dispatch-key-event frame (key-event->key (current-display) C-u))
      (dispatch-key-event frame (key-event->key (current-display) (integer->char 24)))
      (dispatch-key-event frame (key-event->key (current-display) #\a))
      (pending-uarg))))

(test-end "schemacs_ncurses_editor_prefix_argument")

;;--------------------------------------------------------------------
;; The kill ring

(test-begin "schemacs_ncurses_editor_kill_ring")

;; C-k kills into the kill buffer, so C-y brings the text back. This
;; covers single-line buffers too, whose first character used to be
;; dropped by `make-buffer-string'.
(test-equal '("hello\nworld" . 6) (run-keys "hello\nworld" (list C-k C-y)))
(test-equal '("one two" . 8) (run-keys "one two" (list C-k C-y)))
(test-equal '("X" . 2) (run-keys "X" (list C-k C-y)))

;; Consecutive kills accumulate into one kill-buffer entry (the CFKILL
;; protocol), and any command that is not a kill starts a new entry.
(test-equal "hello\n" (caddr (run-keys* "hello\nworld" (list C-k C-k))))
(test-equal "one two" (caddr (run-keys* "one two three" (list ESC #\d ESC #\d))))
(test-equal "two" (caddr (run-keys* "one two three" (list ESC #\d C-f ESC #\d))))

;; ... and the accumulated entry is what C-y brings back.
(test-equal '("hello\nworld" . 7) (run-keys "hello\nworld" (list C-k C-k C-y)))

;; `C-u C-y' is not "yank four times", which is what mg did: in Emacs a
;; bare `C-u' means the *latest* kill - it is the list `(4)', not the
;; number 4, so `(current-kill 0)' - and it leaves point *before* what it
;; inserted and the mark after it.
(test-equal '("XX" . 2) (run-keys "X" (list C-k C-y C-u C-y)))

;; Kill-line follows mg's `killline': no argument kills to the end of
;; the line, taking the line break when only blanks remain before it.
(test-equal '("foobar" . 4) (run-keys "foo   \nbar" (list C-f C-f C-f C-k)))
(test-equal '("foo\nbaz" . 4) (run-keys "foo bar\nbaz" (list C-f C-f C-f C-k)))

;; ... with a numeric argument it kills that many lines, the last one's
;; break included, and with an argument of 0 it kills backward to the
;; start of the line.
(test-equal '("c\nd" . 1) (run-keys "a\nb\nc\nd" (list C-u #\2 C-k)))
(test-equal '("b" . 1) (run-keys "a\nb" (list C-u #\1 C-k)))
(test-equal '("c" . 1) (run-keys "abc" (list C-f C-f C-u #\0 C-k)))

;; Killing words with a prefix argument kills them as a single entry.
(test-equal "one two three" (caddr (run-keys* "one two three" (list C-u ESC #\d))))
(test-equal '("one two three" . 14)
  (run-keys "one two three" (list C-u ESC #\d C-y)))

(test-end "schemacs_ncurses_editor_kill_ring")

;;--------------------------------------------------------------------
;; Undo

(test-begin "schemacs_ncurses_editor_undo")

;; Typing is amalgamated: a run of self-inserting characters is one undo
;; step, so undoing after typing a word removes the whole word. Point
;; ends where the undone text began, as in GNU Emacs.
(test-equal '("X" . 1) (run-keys "X" (list #\a #\b #\c C-underscore)))

;; A command that edits the buffer is a step of its own.
(test-equal '("abc" . 1) (run-keys "abc" (list #\K C-underscore)))

;; Repeating the undo walks further back: the first restores what the
;; kill removed (leaving point where the killed text began), the second
;; takes back the typing before it.
(test-equal '("abK" . 3)
  (run-keys "K" (list #\a #\b C-k C-underscore)))
(test-equal '("K" . 1)
  (run-keys "K" (list #\a #\b C-k C-underscore C-underscore)))

;; A command that changes nothing is not a step of its own; undo goes to
;; the last thing that actually changed. C-d here deleted the third
;; character, and undo puts it back with point at its beginning.
(test-equal '("abc" . 3)
  (run-keys "abc" (list C-f C-f C-d C-underscore)))

;; C-x u is the same command as C-_ (both are bound to `undo').
(test-equal '("X" . 1) (run-keys "X" (list #\a C-x #\u)))

;; A prefix argument undoes that many change groups. The C-k in the
;; middle kills nothing (point is at the end of the buffer, which has no
;; line break to take), so it contributes no group and the three groups
;; undone are the two inserts and the kill between them.
(test-equal '("K" . 1)
  (run-keys "K" (list #\a C-k #\b C-k C-u #\3 C-underscore)))

;; When the undo list is exhausted there is nothing further to undo.
(test-equal "No further undo information"
  (cadddr (run-keys* "abc" (list C-underscore C-underscore))))

;; Redo re-applies what was undone: the records an undo creates are
;; ordinary undo entries, so redoing one is undoing it.
(test-equal '("abX" . 1) (run-keys "X" (list #\a #\b C-underscore ESC C-underscore)))
(test-equal "Redo"
  (cadddr (run-keys* "X" (list #\a C-underscore ESC C-underscore))))

;; ... and redo without a preceding undo is refused.
(test-equal "No undone changes to redo"
  (cadddr (run-keys* "X" (list ESC C-underscore))))

;; Undoing a kill does not disturb the kill ring: the killed text is
;; still there to be yanked again (Emacs's undo deletes without touching
;; the kill ring).
(test-equal '("XX" . 2)
  (run-keys "X" (list C-k C-underscore C-y)))

;; Visiting a file leaves nothing to undo: the buffer's contents are not
;; an edit the user made.
(test-equal '(() "loaded\ntext\n")
  (begin
    (call-with-output-file "/tmp/schemacs-fe-undo.txt"
      (lambda (port) (display "loaded\ntext\n" port)))
    (let ((ed (find-file-noselect "/tmp/schemacs-fe-undo.txt")))
      (list (text-editor-undo-list ed) (with-current-buffer ed (buffer-substring-no-properties (point-min) (point-max)))))))

;; Amalgamation is bounded: a boundary goes in every
;; `amalgamating-undo-limit' (20) commands, so a run of 21 self-inserts
;; undoes as the last character, then as the twenty before it.
(test-equal '("abcdefghijklmnopqrst" . 21)
  (run-keys "" (append (letters 21) (list C-underscore))))
(test-equal '("" . 1)
  (run-keys "" (append (letters 21) (list C-underscore C-underscore))))
(test-equal '("" . 1)
  (run-keys "" (append (letters 20) (list C-underscore))))

(test-end "schemacs_ncurses_editor_undo")

;;--------------------------------------------------------------------
;; The modified flag and the status line

(test-begin "schemacs_ncurses_editor_modified")

(define (with-file-buffer path contents thunk . opts)
  ;; Visit CONTENTS in a buffer whose file is PATH, run THUNK on the
  ;; frame, and return (status-line . file-contents-now). When OPTS
  ;; holds the symbol `read-only', the file is made unwritable first,
  ;; the way visiting someone else's file goes.
  ;;--------------------------------------------------------------
  ;; in case an earlier test left the file here read-only
  (when (file-exists? path) (chmod path #o644))
  (call-with-output-file path (lambda (port) (display contents port)))
  (when (memq 'read-only opts) (chmod path #o444))
  ;; the buffer list is bound fresh for every test: `find-file' answers
  ;; with the buffer already visiting the file when there is one, so a
  ;; buffer left over from an earlier test would be the one this test got
  (parameterize ((*buffer-list* '())
                 (*current-buffer* #f)
                 (*kill-buffer-query-functions* '()))
   (let ((ed (find-file-noselect path)))
    (let ((frame (test-frame ed)))
      (parameterize ((*current-frame* frame)
                     (*search-pattern* #f)
                     (*search-case-fold?* #t)
                     (*kill-ring* '())
                   (*kill-ring-yank-pointer* '())
                     (*this-command* #f)
                     (*last-command* #f)
                     (*pending-undo-list* #f))
        ;; as `find-file-command' does: the file's buffer is shown in the
        ;; selected window - inside the frame binding, because
        ;; `switch-to-buffer' acts on the selected window, as in Emacs. The
        ;; line-break convention is the buffer's own - `find-file' recorded
        ;; it there - so there is nothing to adopt.
        (switch-to-buffer ed)
        ;; what `find-file-command' does after installing the new buffer
        (note-file-read-only! frame)
        (thunk frame)
        (cons (status-string frame)
              (call-with-input-file path
                (lambda (port)
                  (let loop ((acc '()))
                    (let ((c (read-char port)))
                      (if (eof-object? c)
                          (list->string (reverse acc))
                          (loop (cons c acc)))))))))))))

(define (type frame . evs)
  (for-each (lambda (ev) (dispatch-input-event frame ev)) evs))

(define save-key (integer->char 19))   ; C-x C-s

(define (mode-line-modification-indicator mode-line)
  ;; The `--' / `**' / `%%' field, which is `mode-line-modified' -
  ;; `("%1*" "%1+")' - and what precedes it is `mode-line-front-space'
  ;; and then `mode-line-mule-info': a dash on a terminal, the coding
  ;; system mnemonics (`%z' - `UUU' for a UTF-8 buffer in a UTF-8
  ;; terminal) and the end-of-line mnemonic, which is `:' or `(DOS)' or
  ;; `(Mac)'. So the field starts just after the end-of-line part, and
  ;; this skips to it rather than counting cells - the run before it is
  ;; as long as the frame's coding systems make it.
  ;;--------------------------------------------------------------
  (let loop ((i 0))
    (cond ((>= i (string-length mode-line)) "")
          ;; Exactly `mode-line-modified' - two cells - and not the
          ;; `mode-line-remote' character that follows it on the line.
          ;; The name of this helper is the modification state and that is
          ;; all it takes; the tests that want the whole line spell it out.
          ((char=? (string-ref mode-line i) #\:)    ; unix, and undecided
           (substring mode-line (+ i 1) (+ i 3)))
          ((char=? (string-ref mode-line i) #\))    ; `(DOS)' or `(Mac)'
           (substring mode-line (+ i 1) (+ i 3)))
          (else (loop (+ i 1))))))

;; A buffer just visited is unmodified: the mode-line modification field is
;; `--', after the EOL mnemonic as in GNU Emacs.
(test-equal "--"
  (mode-line-modification-indicator
   (car (with-file-buffer "/tmp/fe-mod.txt" "orig\n"
          (lambda (frame) #f)))))

;; Typing marks it modified (`**'), and saving marks it unmodified again
;; while actually writing the file.
(test-equal '("**" "orig\n" "--" "Xorig\n")
  (append
   (let ((result (with-file-buffer "/tmp/fe-mod.txt" "orig\n"
                   (lambda (frame) (type frame #\X)))))
     (list (mode-line-modification-indicator (car result)) (cdr result)))
   (let ((result (with-file-buffer "/tmp/fe-mod.txt" "orig\n"
                   (lambda (frame)
                     (type frame #\X)
                     (type frame (integer->char 24) save-key)))))
     (list (mode-line-modification-indicator (car result)) (cdr result)))))

;; Undoing back to the saved state makes the buffer unmodified again,
;; and redoing makes it modified again - the status line follows.
(test-equal '("**" "--" "**")
  (let ((states '()))
    (with-file-buffer "/tmp/fe-mod.txt" "orig\n"
      (lambda (frame)
        (type frame #\X (integer->char 24) save-key)   ; save "Xorig"
        (type frame #\Y)                               ; "YXorig"
        (set! states (cons (mode-line-modification-indicator
                            (status-string frame)) states))
        (type frame C-underscore)                      ; undo the Y
        (set! states (cons (mode-line-modification-indicator
                            (status-string frame)) states))
        (type frame ESC C-underscore)                  ; redo it
        (set! states (cons (mode-line-modification-indicator
                            (status-string frame)) states))))
    (reverse states)))

;; The line-break convention is the buffer's own, not the frame's: the
;; buffer visiting the CRLF file saves it with CRLF however many other
;; files have been visited in between. It used to be a slot on the frame,
;; so visiting an LF file after a CRLF one rewrote the CRLF file with LF -
;; and visiting a CRLF file after an LF one the other way round. It is
;; `buffer-file-coding-system' on the buffer now, as in Emacs.
(test-equal "Xa\r\nb\r\n"
  (cdr (with-file-buffer "/tmp/fe-crlf.txt" "a\r\nb\r\n"
         (lambda (frame)
           ;; visit an LF file - this is what used to overwrite the
           ;; frame's idea of the convention
           (call-with-output-file "/tmp/fe-lf.txt"
             (lambda (port) (display "c\nd\n" port)))
           (find-file-noselect "/tmp/fe-lf.txt")
           ;; back to the CRLF buffer, change it, and save it
           (switch-to-buffer (get-buffer "fe-crlf.txt"))
           (type frame #\X)
           (type frame (integer->char 24) save-key)))))

;; **A file survives the round trip whatever its bytes are**, which is the
;; property that matters and the one the coding work exists for. Two files,
;; because they take the two different routes:
;;
;;   * `café naïve' in Latin-1, which the detector reads correctly, so what
;;     brings the bytes back is the codec;
;;   * a file holding a C1 control byte (`0x85'), which no coding system
;;     this tree carries can decode - Emacs answers `japanese-shift-jis'
;;     for it, measured - so the bytes come back through the *eight-bit*
;;     representation (`CHAR_BYTE8_P', above `MAX_5_BYTE_CHAR' where no real
;;     character lives).
;;
;; Before the coding work both were read with U+FFFD in place of the bytes
;; that did not decode and written back that way, so merely opening either
;; one destroyed it.
(test-equal (list #vu8(99 97 102 233 32 110 97 239 118 101 10)
                  #vu8(97 133 98 10))
  (map (lambda (spec)
         (let ((path (car spec)) (bytes (cadr spec)))
           (when (file-exists? path) (chmod path #o644))
           ;; written raw: `(display ...)' on a text port would encode it
           ;; and there would be nothing left to test
           (call-with-port (open-output-file path #:encoding #f)
             (lambda (port) (put-bytevector port bytes)))
           (parameterize ((*buffer-list* '()) (*current-buffer* #f))
             (let* ((ed (find-file-noselect path))
                    (frame (test-frame ed)))
               (parameterize ((*current-frame* frame))
                 (with-current-buffer ed (set-buffer-modified-p #t))
                 (save-buffer)))
             (call-with-port (open-input-file path #:encoding #f)
               get-bytevector-all))))
       (list (list "/tmp/fe-latin1.txt" #vu8(99 97 102 233 32 110 97 239 118 101 10))
             (list "/tmp/fe-c1.txt" #vu8(97 133 98 10)))))

;; **A file whose *first* character decodes to a byte character must still
;; open.** `set-auto-mode` walks the first line with `skip-chars-forward`,
;; which reads through `fetch-char`, and that read called `integer->char`
;; on the byte character and raised "Value out of range -1 to <1114111>:
;; 4194178". Found by the coding corpus's `shift-jis` case once its
;; schemacs probe was repaired (the tool had been unable to run at all).
;; Emacs 31.1 reads these bytes as `utf-8-unix` - its streaming detector
;; treats a run of continuation bytes cut off by end of file as
;; inconclusive - and the buffer holds byte characters, which
;; `fetch-char` answers as U+FFFD (`code-point->char`).
(test-equal '(utf-8-unix #\xfffd)
  (parameterize ((*buffer-list* '()) (*current-buffer* #f))
    (call-with-port (open-output-file "/tmp/fe-byte-first.txt" #:encoding #f)
      (lambda (port) (put-bytevector port #vu8(130 160 130 162))))
    (let ((ed (find-file-noselect "/tmp/fe-byte-first.txt")))
      (list (coding-system-name (buffer-file-coding-system ed))
            (with-current-buffer ed (char-after 1))))))

;; ... and a file that arrives with a **byte order mark** leaves with the
;; same one, in the same byte order. This is the third route: the mark is
;; a *declaration* like a `coding:' tag, so `find-auto-coding' names the
;; coding system from it (`auto-coding-regexp-alist'), the name it gives is
;; a `-with-signature' one, and the save writes that coding system's own
;; mark back at the front.
;;
;; All three names and all three byte-for-byte results are Emacs 31.1's own
;; for these files, and each fails without a piece of the machinery: the
;; UTF-8 one loses its mark to a plain `utf-8' coding system, and the
;; UTF-16 ones come back in the *host's* byte order if the mark is left to
;; iconv's "UTF-16" instead of to the coding system's own.
(test-equal '(utf-8-with-signature-unix
              utf-16le-with-signature-unix
              utf-16be-with-signature-unix
              #vu8(239 187 191 104 105 10)
              #vu8(255 254 104 0 105 0 10 0)
              #vu8(254 255 0 104 0 105 0 10))
  (parameterize ((*buffer-list* '()) (*current-buffer* #f))
    (append
     (map (lambda (spec)
            (let ((path (car spec)) (bytes (cadr spec)))
              (when (file-exists? path) (chmod path #o644))
              (call-with-port (open-output-file path #:encoding #f)
                (lambda (port) (put-bytevector port bytes)))
              (let ((ed (find-file-noselect path)))
                (coding-system-name (buffer-file-coding-system ed)))))
          (list (list "/tmp/fe-bom8.txt" #vu8(239 187 191 104 105 10))
                (list "/tmp/fe-bomle.txt" #vu8(255 254 104 0 105 0 10 0))
                (list "/tmp/fe-bombe.txt" #vu8(254 255 0 104 0 105 0 10))))
     (map (lambda (path)
            (let* ((ed (find-file-noselect path))
                   (frame (test-frame ed)))
              (parameterize ((*current-frame* frame))
                (with-current-buffer ed (set-buffer-modified-p #t))
                (save-buffer)))
            (call-with-port (open-input-file path #:encoding #f)
              get-bytevector-all))
          (list "/tmp/fe-bom8.txt" "/tmp/fe-bomle.txt" "/tmp/fe-bombe.txt")))))

;; ... and the coding system it was read with is *recorded*, so the save
;; cannot choose differently from the read. Both of these are Emacs 31.1's
;; own answers for the same two files: the *statistical* detector reads
;; `caf\xe9' as Latin-1 rather than as the UTF-8 it is not, and the line
;; ends are settled on top of that. Neither file declares anything, so both
;; names come from `detect-coding-system' and not from `set-auto-coding' -
;; and the second is `undecided-dos' because an all-ASCII file is
;; `undecided', which is what Emacs answers for it too.
(test-equal '(iso-latin-1-unix undecided-dos)
  (parameterize ((*buffer-list* '()) (*current-buffer* #f))
    (call-with-output-file "/tmp/fe-crlf-coding.txt"
      (lambda (port) (display "a\r\nb\r\n" port)))
    (list (coding-system-name
           (buffer-file-coding-system (find-file-noselect "/tmp/fe-latin1.txt")))
          (coding-system-name
           (buffer-file-coding-system
            (find-file-noselect "/tmp/fe-crlf-coding.txt"))))))

;; `files--buffers-needing-to-be-saved' is what keeps a completing
;; `C-x C-f' from making `C-x C-c' ask about the help window: a modified
;; buffer counts only when it visits a file (or has `buffer-offer-save'
;; set). The minibuffer's own buffer and `*Completions*' are modified a
;; good deal of the time and visit nothing, so neither is ever on the
;; list - and neither is an unmodified buffer that visits a file. The
;; answer is in `buffer-list' order, as Emacs's is.
(test-equal '("fe-modified.txt")
  (parameterize ((*buffer-list*
                  (list (cons "fe-modified.txt"
                              (let ((ed (allocate-buffer)))
                                (set!text-editor-buffer-name ed
                                        "fe-modified.txt")
                                (set!text-editor-file-name ed
                                        "/tmp/fe-modified.txt")
                                (with-current-buffer ed (set-buffer-modified-p #t))
                                ed))
                        (cons "*Completions*"
                              (let ((ed (allocate-buffer)))
                                (set!text-editor-buffer-name ed "*Completions*")
                                (with-current-buffer ed (set-buffer-modified-p #t))
                                ed))
                        (cons "prompt"
                              (let ((ed (allocate-buffer)))
                                (set!text-editor-buffer-name ed "prompt")
                                (with-current-buffer ed (insert "sc"))
                                ed))
                        (cons "fe-clean.txt"
                              (let ((ed (allocate-buffer)))
                                (set!text-editor-buffer-name ed "fe-clean.txt")
                                (set!text-editor-file-name ed
                                        "/tmp/fe-clean.txt")
                                ed)))))
    (map buffer-name (files--buffers-needing-to-be-saved #t))))

(test-end "schemacs_ncurses_editor_modified")

;;--------------------------------------------------------------------
;; Read-only buffers

(test-begin "schemacs_ncurses_editor_read_only")

(define (visit* path contents keys . opts)
  ;; Visit CONTENTS at PATH, run KEYS, and return (status-indicator
  ;; echo-message file-contents buffer-contents). The buffer and the
  ;; file are both reported because the interesting cases are the ones
  ;; where they differ - an edit that was refused, or one that was made
  ;; but not saved.
  ;;--------------------------------------------------------------
  (let ((message #f)
        (buffer #f))
    (let ((result (apply with-file-buffer path contents
                         (lambda (frame)
                           (for-each (lambda (ev) (dispatch-input-event frame ev))
                                     keys)
                           (set! message (frame-message frame))
                           (set! buffer (with-current-buffer (frame-editor frame)
                                          (buffer-substring-no-properties
                                           (point-min) (point-max)))))
                         opts)))
      (list (mode-line-modification-indicator (car result))
            message (cdr result) buffer))))

;; Visiting a file that cannot be written makes the buffer read-only,
;; and the status line says so with GNU Emacs's `%%' - along with the
;; warning Emacs gives at that point rather than at the first refused
;; edit.
(test-equal '("%%" "Note: file is write protected" "content\n" "content\n")
  (visit* "/tmp/fe-ro.txt" "content\n" '() 'read-only))

;; A writable file is neither.
(test-equal '("--" "" "content\n" "content\n")
  (visit* "/tmp/fe-rw.txt" "content\n" '()))

;; Editing a read-only buffer changes nothing, and reports the error in
;; the echo area instead of bringing the editor down.
(test-equal '("%%" "Buffer is read-only" "content\n" "content\n")
  (visit* "/tmp/fe-ro.txt" "content\n" (list #\X) 'read-only))

;; C-x C-q toggles it, and says which way, in GNU Emacs's words.
(test-equal '("%%" "Read-Only mode enabled in current buffer" "content\n" "content\n")
  (visit* "/tmp/fe-rw.txt" "content\n" (list C-x C-q)))
(test-equal '("--" "Read-Only mode disabled in current buffer" "content\n" "content\n")
  (visit* "/tmp/fe-rw.txt" "content\n" (list C-x C-q C-x C-q)))

;; ... so after toggling it back the buffer can be edited again (the
;; file is untouched until it is saved).
(test-equal '("**" "" "content\n" "Xcontent\n")
  (visit* "/tmp/fe-rw.txt" "content\n" (list C-x C-q C-x C-q #\X)))

;; A buffer that is both modified and read-only shows `%*', not `%%'.
;; The indicator is two constructs, `mode-line-modified' being
;; `("%1*" "%1+")' - `%*' gives `%' for a read-only buffer whatever its
;; modification state, and `%+' gives `*' for a modified one, so the pair
;; is `%*'. Measured from a terminal Emacs for the three states:
;; read-only and modified `%*', read-only and clean `%%', modified alone
;; `**'. The hand-rolled indicator this replaced got the first of those
;; wrong.
(test-equal '("%*" "Xcontent\n")
  (let ((result (visit* "/tmp/fe-rw.txt" "content\n" (list #\X C-x C-q))))
    (list (car result) (cadddr result))))

;; Undo refuses a read-only buffer too, as GNU Emacs's `undo' does, and
;; leaves the buffer alone.
(test-equal '("%*" "Buffer is read-only" "content\n" "Xcontent\n")
  (visit* "/tmp/fe-rw.txt" "content\n" (list #\X C-x C-q C-underscore)))

;; The visit-time warning is the **file**'s rule, not the buffer's: GNU
;; Emacs says "Note: file is write protected" of a file that cannot be
;; written (`after-find-file', `files.el:2940') and turns the buffer
;; read-only *because* of it. The test here used to be the buffer's flag,
;; which is a consequence in Emacs - and it meant that any read-only buffer
;; that visits nothing was warned about as though it were a file, which is
;; what the startup screen is (`*Schemacs*' in `startup.sld').
(define (message-after-note path read-only?)
  (when (file-exists? path) (chmod path #o644))
  (call-with-output-file path (lambda (port) (display "content\n" port)))
  (when read-only? (chmod path #o444))
  (parameterize ((*buffer-list* '()) (*current-buffer* #f))
    (let* ((ed (find-file-noselect path))
           (frame (test-frame ed)))
      (parameterize ((*current-frame* frame))
        (switch-to-buffer ed)
        (note-file-read-only! frame)
        (frame-message frame)))))

(test-equal '("Note: file is write protected" "")
  (list (message-after-note "/tmp/fe-note.txt" #t)
        (message-after-note "/tmp/fe-note.txt" #f)))

;; ...and a buffer with no file says nothing at all, whatever its flag.
(test-equal ""
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame))
      (set!buffer-read-only ed #t)
      (note-file-read-only! frame)
      (frame-message frame))))

(test-end "schemacs_ncurses_editor_read_only")

;;--------------------------------------------------------------------
;; Incremental search
;;
;; The search loop itself reads the terminal, so it is exercised end to
;; end in a pty; what is tested here is the two pieces with all the logic
;; in them: the message Emacs shows while searching, and the search step
;; that decides where point goes.

(test-begin "schemacs_ncurses_editor_isearch")

;; The prompt, in GNU Emacs's words and its order: the status words, then
;; "I-search" (or "I-search backward"), then the search string. Emacs
;; builds it in lower case and capitalises the first letter.
(test-equal "I-search: "
  (isearch-message "" 'forward #t #f #t 0 0))
(test-equal "I-search: beta"
  (isearch-message "beta" 'forward #t #f #t 10 0))
(test-equal "Failing I-search: zzz"
  (isearch-message "zzz" 'forward #f #f #t 0 0))
(test-equal "Failing case-sensitive I-search: Zzz"
  (isearch-message "Zzz" 'forward #f #f #f 0 0))
(test-equal "I-search backward: beta"
  (isearch-message "beta" 'backward #t #f #t 6 16))
(test-equal "Failing I-search backward: zzz"
  (isearch-message "zzz" 'backward #f #f #t 0 0))

;; Wrapping is reported, and is "overwrapped" once point has passed where
;; the search began (Emacs's rule).
(test-equal '("Wrapped I-search: a" "Overwrapped I-search: a")
  (list (isearch-message "a" 'forward #t #t #t 2 5)
        (isearch-message "a" 'forward #t #t #t 5 0)))

;; The search step, against "alpha beta gamma\nbeta delta\n" (the two
;; "beta"s are at 7..10 and 18..21): forward searches leave point past the
;; match, backward ones at the match's start. The step is Emacs's
;; `isearch-search`, so a repeated search simply searches again from
;; point - the next match is the one after the match's end.
(define (isearch-buffer)
  (let ((ed (allocate-buffer)))
    (with-current-buffer ed (insert "alpha beta gamma\nbeta delta\n"))
    ed))

;; The two search-mode globals are plain variables (Emacs `defvar`s them),
;; so a test binds them the way the search's own toggles do - set, run,
;; put back.
(define (with-search-mode regexp regexp-function thunk)
  (let ((old-regexp isearch-regexp)
        (old-function isearch-regexp-function))
    (dynamic-wind
     (lambda ()
       (set! isearch-regexp regexp)
       (set! isearch-regexp-function regexp-function))
     thunk
     (lambda ()
       (set! isearch-regexp old-regexp)
       (set! isearch-regexp-function old-function)))))

(test-equal '(11 22 7)
  (let ((ed (isearch-buffer)))
    (set-point ed 1)
    (isearch-search-from-point! ed "beta" 'forward #f)
    (let ((first (buffer-pt ed)))
      (isearch-search-from-point! ed "beta" 'forward #f)
      (let ((second (buffer-pt ed)))
        (set-point ed 17)
        (isearch-search-from-point! ed "beta" 'backward #f)
        (list first second (buffer-pt ed))))))

;; A failing search reports nothing and leaves the caller's point alone.
(test-equal '(#f 1)
  (let ((ed (isearch-buffer)))
    (set-point ed 1)
    (list (isearch-search-from-point! ed "zzz" 'forward #f)
          (buffer-pt ed))))

;; An empty pattern matches the empty string at point, as
;; `(re-search-forward (regexp-quote ""))' does. The incremental search
;; never runs it - `isearch-repeat` answers success without searching when
;; the string is empty.
(test-equal '(#t 1)
  (let ((ed (isearch-buffer)))
    (set-point ed 1)
    (list (isearch-search-from-point! ed "" 'forward #f)
          (buffer-pt ed))))

;; Whether the search folds case is the caller's to decide - the argument
;; is Emacs's `case-fold-search', the right way round - and Emacs's
;; `isearch-search` then applies `search-upper-case`: an upper-case
;; character in the string turns folding off, *unless* the folding was
;; set by a toggle, which stores the symbol `yes` rather than `t`
;; (`isearch.el:3737`). All three rows are Emacs 31.1's.
(test-equal '(11 #f 11)
  (let ((ed (isearch-buffer)))
    (set-point ed 1)
    (let ((folded (begin (isearch-search-from-point! ed "beta" 'forward #t)
                         (buffer-pt ed))))
      (set-point ed 1)
      (let ((forced (isearch-search-from-point! ed "BETA" 'forward #t)))
        (set-point ed 1)
        (let ((toggled (begin (isearch-search-from-point!
                               ed "BETA" 'forward 'yes)
                              (buffer-pt ed))))
          (list folded forced toggled))))))

;; The regexp mode is a *pattern*, not a different search: the same
;; machinery, handed a regexp. These two rows are Emacs 31.1's answers on
;; the same buffer.
(test-equal '(11 22 #f)
  (let ((ed (isearch-buffer)))
    (set-point ed 1)
    (with-search-mode #t #f
      (lambda ()
        (isearch-search-from-point! ed "b.ta" 'forward #f)
        (let ((first (buffer-pt ed)))
          (isearch-search-from-point! ed "b.ta" 'forward #f)
          (list first (buffer-pt ed)
                (isearch-search-from-point! ed "B.TA" 'forward #f)))))))

;; `word-search-regexp` ignores punctuation between the words, and
;; `isearch-search-regexp` is what turns the search string into it.
(test-equal '(#t 17)
  (let ((ed (isearch-buffer)))
    (set-point ed 1)
    (with-search-mode #f word-search-regexp
      (lambda ()
        (let ((found (isearch-search-from-point!
                      ed "beta gamma" 'forward #f)))
          (list found (buffer-pt ed)))))))

(test-equal "Regexp I-search: b.ta"
  (with-search-mode #t #f
    (lambda ()
      (isearch-message "b.ta" 'forward #t #f #t 10 0))))
(test-equal "Word I-search: beta"
  (with-search-mode #f word-search-regexp
    (lambda ()
      (isearch-message "beta" 'forward #t #f #t 10 0))))

;; The mode toggles, driven by the keys the search's own loop reads. M-r
;; is `isearch-toggle-regexp` and M-s w `isearch-toggle-word`; the search
;; then continues with the new mode, and the globals Emacs leaves behind
;; say which mode is in force. The expected points and flags are Emacs
;; 31.1's for the same keys.
(test-equal '(15 #t)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame) (*current-buffer* ed)
                   (*echo-area-buffer* #f)
                   (*unread-command-events* '())
                   (*search-pattern* #f) (*search-case-fold?* #t))
      (with-current-buffer ed (insert "alpha 888 beta\n"))
      (set-point ed 1)
      (set! (test-display-script *test-display*)
            (list (vector-ref (kbd "M-r") 0)
                  #\b #\. #\t #\a 'return))
      (isearch-forward)
      (list (buffer-pt ed) isearch-regexp))))

;; M-s w: the word mode. The pattern was already found literally, and
;; the toggle does not search again - Emacs only sets the mode and the
;; "pending" state - so point is where the literal match left it.
(test-equal '(#f #t 15)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame) (*current-buffer* ed)
                   (*echo-area-buffer* #f)
                   (*unread-command-events* '())
                   (*search-pattern* #f) (*search-case-fold?* #t))
      (with-current-buffer ed (insert "alpha 888 beta\n"))
      (set-point ed 1)
      (set! (test-display-script *test-display*)
            (list #\b #\e #\t #\a
                  (vector-ref (kbd "M-s") 0) #\w 'return))
      (isearch-forward)
      (list isearch-regexp (eq? isearch-regexp-function word-search-regexp)
            (buffer-pt ed)))))

;; M-c is `isearch-toggle-case-fold`: from `t' one press makes it nil,
;; and a second makes it the symbol `yes' - the C's own value, which
;; keeps `search-upper-case' from recomputing it (`isearch.el:3737`).
(test-equal '(#f yes)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame) (*current-buffer* ed)
                   (*echo-area-buffer* #f)
                   (*unread-command-events* '())
                   (*search-pattern* #f) (*search-case-fold?* #t))
      (with-current-buffer ed (insert "alpha 888 beta\n"))
      (set-point ed 1)
      (set! (test-display-script *test-display*)
            (list #\b (vector-ref (kbd "M-c") 0) 'return))
      (isearch-forward)
      (let ((once isearch-case-fold-search))
        (set-point ed 1)
        (set! (test-display-script *test-display*)
              (list #\b (vector-ref (kbd "M-c") 0)
                    (vector-ref (kbd "M-c") 0) 'return))
        (isearch-forward)
        (list once isearch-case-fold-search)))))

;; The regexp command is a real command on C-M-s, and it starts the
;; search in regexp mode.
(test-equal '(#t 15)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame) (*current-buffer* ed)
                   (*echo-area-buffer* #f)
                   (*unread-command-events* '())
                   (*search-pattern* #f) (*search-case-fold?* #t))
      (with-current-buffer ed (insert "alpha 888 beta\n"))
      (set-point ed 1)
      (set! (test-display-script *test-display*)
            (list #\b #\. #\t #\a 'return))
      (isearch-forward-regexp)
      (list isearch-regexp (buffer-pt ed)))))

;; **A window system's Return is the *symbol* `return`.** `dispatch-key`
;; translates it through `function-key-map` (Return is 13, TAB is 9), but
;; the search reads its own keys *below* that, and it had no translation
;; of its own: on Gtk the RET branch below never matched, the search
;; exited through the other-key branch - which puts the key back on
;; `unread-command-events` - and every later search read that key first,
;; exited and put it back again. `C-s` was broken for ever after the
;; first search, while every other command went on working; C-g did not
;; help, because the stale key is read before any key you type. A test
;; display can feed the symbol directly, so this is the regression test
;; for it - `(unread-command-events)' empty and the RET branch's message
;; are the two halves.
(test-equal '("Mark saved where search started" ())
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame) (*current-buffer* ed)
                   (*echo-area-buffer* #f)
                   (*unread-command-events* '())
                   (*search-pattern* #f) (*search-case-fold?* #t))
      (with-current-buffer ed (insert "alpha 888 beta\n"))
      (set-point ed 1)
      (set! (test-display-script *test-display*)
            (list #\x13 #\8 #\8 #\8 'return))
      (isearch-forward)
      (list (frame-message frame) (*unread-command-events*)))))

;; **The tool bar a search puts up** (`isearch.el:807`). A bar click
;; queues two events - `tool-bar` and the item's key - which the command
;; loop's modal lookup walks and the search's own read has no lookup
;; for; `isearch` pairs them itself. Each item's key then answers what
;; the key it stands for does: "Finish" is RET, "Abort" is C-g,
;; "Repeat forward"/"Repeat backward" are C-s/C-r, "Undo" is DEL.
(test-equal '("Mark saved where search started" ())
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame) (*current-buffer* ed)
                   (*echo-area-buffer* #f)
                   (*unread-command-events* '())
                   (*search-pattern* #f) (*search-case-fold?* #t))
      (with-current-buffer ed (insert "alpha 888 beta\n"))
      (set-point ed 1)
      (set! (test-display-script *test-display*)
            (list #\8 'tool-bar 'isearch-exit))
      (isearch-forward)
      (list (frame-message frame) (*unread-command-events*)))))

(test-equal '("Quit" () 1)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame) (*current-buffer* ed)
                   (*echo-area-buffer* #f)
                   (*unread-command-events* '())
                   (*search-pattern* #f) (*search-case-fold?* #t))
      (with-current-buffer ed (insert "alpha 888 beta\n"))
      (set-point ed 1)
      (set! (test-display-script *test-display*)
            (list #\8 'tool-bar 'isearch-cancel))
      (isearch-forward)
      (list (frame-message frame)
            (*unread-command-events*)
            (buffer-pt ed)))))

;; The bar is the *buffer's* `tool-bar-map` while the search runs and
;; gone again after it: `isearch-mode` saves the local value (if any) and
;; sets `isearch-tool-bar-map`; `isearch-done` puts it back or removes
;; the local binding. Observed from outside the search, the buffer has
;; no local binding before or after.
(test-equal '(#f #f)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame) (*current-buffer* ed)
                   (*echo-area-buffer* #f)
                   (*unread-command-events* '())
                   (*search-pattern* #f) (*search-case-fold?* #t))
      (with-current-buffer ed (insert "alpha 888 beta\n"))
      (set-point ed 1)
      (let ((before (local-variable-p 'tool-bar-map ed)))
        (set! (test-display-script *test-display*)
              (list #\8 'tool-bar 'isearch-exit))
        (isearch-forward)
        (list before (local-variable-p 'tool-bar-map ed))))))

;; The search publishes its state as Emacs's globals do (`isearch.el:860`):
;; `isearch-string`, `isearch-success` and `isearch-other-end` are what
;; `isearch-query-replace` reads and what the Finish button's `:visible`
;; form tests. Emacs leaves them at the last search's values after the
;; search ends, and so does this; `isearch-other-end` in particular must
;; survive `isearch-done`, because the Replace button's command runs after
;; the exit and puts point there.
(test-equal '("888" #t 7)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame) (*current-buffer* ed)
                   (*echo-area-buffer* #f)
                   (*unread-command-events* '())
                   (*search-pattern* #f) (*search-case-fold?* #t))
      (with-current-buffer ed (insert "alpha 888 beta\n"))
      (set-point ed 1)
      (set! (test-display-script *test-display*)
            (list #\8 #\8 #\8 'return))
      (isearch-forward)
      (list isearch-string isearch-success isearch-other-end))))

;; The Finish button's `:visible` form is Emacs's own
;; (`isearch.el:829`): evaluated when the bar is built, in the environment
;; the item lives in. In the editor that is `(guile-user)` with the
;; editor's names imported into it - a module whose parent is `(guile)`,
;; so `not` and `string-equal` (the form's two names beside the variable)
;; are both bound. A test module that imports `(scheme base)` and
;; `string-equal` has the same shape; `isearch-string` is the library's
;; own binding, which is what the item reads.
(test-equal '(#f #t)
  (let ((m (current-module)))
    (set! isearch-string "")
    (let ((empty? (eval '(not (string-equal isearch-string "")) m)))
      (set! isearch-string "abc")
      (list empty? (eval '(not (string-equal isearch-string "")) m)))))

;; The Replace button: `isearch-query-replace` (`isearch.el:2399`), a
;; replace.el command in this tree (`replace.scm`). The click ends the
;; search, reads the TO string, and runs `perform-replace`'s loop; `y`
;; replaces the one occurrence and RET ends the loop. Point is put at the
;; match's *beginning* first (the `isearch-other-end` step), so the loop
;; starts at the match rather than past it.
(test-equal '("alpha XX beta\n" "Replaced 1 occurrence")
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame) (*current-buffer* ed)
                   (*echo-area-buffer* #f)
                   (*unread-command-events* '())
                   (*search-pattern* #f) (*search-case-fold?* #t))
      (with-current-buffer ed (insert "alpha 888 beta\n"))
      (set-point ed 1)
      (set! (test-display-script *test-display*)
            (list #\8 #\8 #\8 'tool-bar 'isearch-query-replace
                  #\X #\X 'return     ; the TO prompt
                  #\y 'return))       ; the query loop
      (isearch-forward)
      (list (with-current-buffer ed
              (buffer-substring-no-properties (point-min) (point-max)))
            (frame-message frame)))))

;; The Show hits button: `isearch-occur` (`isearch.el:2475`), a
;; replace.el command here for the same reason the Replace one is.
;; **It does not exit the search first**: Emacs 31.1's command tests the
;; `isearch-exit` symbol property, which nothing puts on it (measured:
;; `(get 'isearch-occur 'isearch-exit)` is nil), so `occur` displays its
;; buffer while the search runs on and the RET after the click is what
;; ends it.
(test-equal '("1 match for \"888\" in buffer: occurs-src\n      1:alpha 888 beta\n"
              "alpha 888 beta\n")
  (let* ((ed (get-buffer-create "occurs-src")))
    (with-current-buffer ed
      (erase-buffer)
      (insert "alpha 888 beta\n"))
    (let ((frame (test-frame ed)))
      (parameterize ((*current-frame* frame) (*current-buffer* ed)
                     (*echo-area-buffer* #f)
                     (*unread-command-events* '())
                     (*search-pattern* #f) (*search-case-fold?* #t)
                     (*next-error-highlight* #f))
        (set-point ed 1)
        (let ((old (get-buffer "*Occur*")))
          (when old (%kill-buffer old)))
        (set! (test-display-script *test-display*)
              (list #\8 #\8 #\8 'tool-bar 'isearch-occur 'return))
        (isearch-forward)
        (list (with-current-buffer (get-buffer "*Occur*") (buffer-string))
              (with-current-buffer ed (buffer-string)))))))

(test-end "schemacs_ncurses_editor_isearch")

;;--------------------------------------------------------------------
;; The minibuffer

(test-begin "schemacs_ncurses_editor_minibuffer")

;; `try-completion' is GNU Emacs's: the candidates the text matches, the
;; longest prefix they share, #t when the text is already a candidate, and
;; #f when nothing matches.
;; A completion table is a *list* of candidates in the simplest form Emacs
;; allows. (The other forms are a hash table and a *function* - which is
;; what `completion-file-name-table' is, since which names are candidates
;; depends on what has been typed - see `(schemacs minibuf)'.)
(define (table-of names) names)
(define fruit (table-of '("apple" "apricot" "banana")))

(test-equal '(("apple" "apricot") ())
  (list (all-completions "ap" fruit) (all-completions "zz" fruit)))
(test-equal "ap" (try-completion "ap" fruit))
(test-equal "apple" (try-completion "app" fruit))
(test-equal #t (try-completion "apple" fruit))
(test-equal #f (try-completion "banana split" fruit))
(test-equal "banana" (try-completion "ban" fruit))

;; A single candidate completes all the way to it.
(test-equal "banana" (try-completion "ban" (table-of '("banana"))))

;; File names split the way Emacs's `file-name-directory' and
;; `file-name-nondirectory' do.
(test-equal '("" "foo.txt" "./" "foo.txt" "/tmp/x/" "y")
  (list (file-name-directory-part "foo.txt")
        (file-name-nondirectory-part "foo.txt")
        (file-name-directory-part "./foo.txt")
        (file-name-nondirectory-part "./foo.txt")
        (file-name-directory-part "/tmp/x/y")
        (file-name-nondirectory-part "/tmp/x/y")))

;; `expand-file-name' joins a bare name to the directory, and resolves
;; the `.` and `..` in whatever it is given. The expected values are GNU
;; Emacs's own, from `(expand-file-name NAME "/home/chris/GITE/schemacs/")'
;; - including the empty name, which expands to the directory with no
;; trailing slash.
(test-equal
    '("/home/chris/GITE/schemacs/foo"
      "/home/chris/GITE/schemacs/foo"
      "/home/chris/GITE/foo"
      "/home/chris/GITE/schemacs/b"
      "/home/chris/GITE/schemacs/a/b"
      "/abs/x"
      "/y"
      "/home/chris/GITE/schemacs/sub/"
      "/home/chris/GITE/schemacs"
      "/home/chris/GITE/schemacs/c")
  (let ((directory "/home/chris/GITE/schemacs/"))
    (map (lambda (name) (expand-file-name name directory))
         '("foo" "./foo" "../foo" "a/../b" "a//b" "/abs/x" "/abs/../y"
           "sub/" "" "a/b/../../c"))))

;; ...and with no directory given it is the *current buffer's*, which is
;; what makes a bare name typed at `C-x C-f' mean anything: Emacs puts
;; the directory in the minibuffer, so its answer is absolute already,
;; while this editor's prompt carries the directory beside the buffer.
(test-equal "/tmp/somewhere/notes.txt"
  (let ((buffer (allocate-buffer)))
    (set!text-editor-buffer-name buffer "notes.txt")
    (set!buffer-default-directory buffer "/tmp/somewhere/")
    (parameterize ((*current-buffer* buffer))
      (expand-file-name "notes.txt"))))

;; Completing a file name offers the entries of the directory, with a
;; slash on the ones that are directories (so completing one descends
;; into it), and only the ones the typed text is a prefix of. The table is
;; a *function* table, so it is called with `(STRING PREDICATE ACTION)' -
;; ACTION #t asking for the candidates. They come back as *names*, not
;; paths: GNU Emacs's `completion-file-name-table' answers with
;; `file-name-all-completions', and `*Completions*' lists `alpha.txt'.
(test-equal '("alpha.txt" "another/")
  (begin
    (if (not (file-exists? "/tmp/mbtest")) (mkdir "/tmp/mbtest"))
    (if (not (file-exists? "/tmp/mbtest/another")) (mkdir "/tmp/mbtest/another"))
    (call-with-output-file "/tmp/mbtest/alpha.txt" (lambda (p) (display "a" p)))
    (call-with-output-file "/tmp/mbtest/beta.txt" (lambda (p) (display "b" p)))
    (sort (completion-file-name-table "/tmp/mbtest/a" #f #t)
          (lambda (a b) (string<? a b)))))

;; The directory is not lost: `try-completion' (ACTION #f) puts it back in
;; front of what it completed, and the table's boundaries say where the
;; name begins - which the styles pass on as the base size in the last
;; cdr of `completion-all-completions', so a chosen name is put back
;; after the directory.
(test-equal '("/tmp/mbtest/alpha.txt" (12 . 0) 12)
  (let ((all (completion-all-completions "/tmp/mbtest/al"
                                         completion-file-name-table #f 14)))
    (list (completion-file-name-table "/tmp/mbtest/al" #f #f)
          (completion-boundaries "/tmp/mbtest/al" completion-file-name-table #f "")
          (let loop ((rest all)) (if (pair? rest) (loop (cdr rest)) rest)))))

;; With no minibuffer active there are no contents, and `minibufferp' is
;; false - so the renderer draws the echo area as usual.
(test-equal '(#f #f)
  (parameterize ((*minibuffer* #f))
    (list (minibufferp) (minibuffer-contents))))

;; **`minibuffer-contents` carries the text properties and
;; `minibuffer-contents-no-properties` does not** - Emacs's two functions,
;; `minibuf.c:527` passing PROPS 1 and `:537` passing 0. The tree had only
;; one, named `minibuffer-contents`, whose body passed no PROPS, so it was
;; the `-no-properties` one under the other's name until 2026-10-13. This
;; is the assertion that keeps the two apart.
(test-equal '(bold #f)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed))
         (mb-ed (allocate-buffer))
         (mb (make<minibuffer> mb-ed "Fruit: " minibuffer-local-completion-map
                              #f minibuffer-history 0 #f)))
    (with-current-buffer mb-ed (insert "apple"))
    (with-current-buffer mb-ed
      (put-text-property 1 3 'face 'bold))
    (parameterize ((*current-frame* frame)
                   (*minibuffer* mb)
                   (*echo-area-buffer* mb-ed))
      (list (get-text-property 0 'face (minibuffer-contents))
            (get-text-property
             0 'face (minibuffer-contents-no-properties))))))

;; The minibuffer keymaps are sparse maps that inherit the global one, so
;; RET leaves the minibuffer, C-g abandons the command that asked, M-p and
;; M-n walk the history, and the ordinary editing keys still apply.
(define (bound-in keymap keys)
  (km:%keymap-lookup keymap (km:keymap-index keys)))
(define (command-named? action name)
  ;; Since the `define-command' conversion the maps hold the commands'
  ;; *procedures*, whose record - with the name - sits in the obarray;
  ;; `command-record-of' finds it, and returns #f for a non-command.
  (let ((record (command-record-of action)))
    (and record (string=? (command-name record) name))))

(test-equal '(#t #t #t #t #t)
  (list (command-named? (bound-in minibuffer-local-map (kbd "C-m"))
                        "exit-minibuffer")
        (command-named? (bound-in minibuffer-local-map (kbd "C-g"))
                        "abort-recursive-edit")
        (command-named? (bound-in minibuffer-local-map (kbd "M-p"))
                        "previous-history-element")
        (command-named? (bound-in minibuffer-local-map (kbd "M-n"))
                        "next-history-element")
        (command-named? (bound-in minibuffer-local-completion-map
                                  (kbd "TAB"))
                        "minibuffer-complete")))

;; ... and the global bindings are *not* copied into it. The map holds
;; only the minibuffer's own keys, and an ordinary editing key is found
;; because the lookup searches the local map and then the global one, as
;; GNU Emacs's `read_key_sequence' does. So C-f is not bound in the map
;; itself, and dispatching it while the minibuffer is being read still
;; moves point forward - in the *minibuffer's* buffer, because that is the
;; current buffer while it is read.
(test-equal '(#f 2 1)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed))
         (mb-ed (allocate-buffer))
         (mb (make<minibuffer> mb-ed "" minibuffer-local-map
                              #f minibuffer-history 0 #f)))
    (with-current-buffer mb-ed (insert "abc"))
    (set-point mb-ed (buffer-beg mb-ed))
    (parameterize ((*current-frame* frame)
                   (*minibuffer* mb)
                   ;; what `read_minibuf' does with the current buffer:
                   ;; `record_unwind_current_buffer' and then the
                   ;; minibuffer's - so that typing goes into the prompt
                   ;; whatever buffer was current before
                   (*current-buffer* #f)
                   (*echo-area-buffer* mb-ed))
      ;; **The buffer and its own map**, which is the pair
      ;; `read-minibuffer-1' sets up: `Fset_buffer (minibuffer)` and
      ;; `bset_keymap (current_buffer, map)` (`minibuf.c:794`, `:906`).
      ;; The map is the buffer's and not a parameter, so `C-f` here is
      ;; found through the buffer the loop is looking at.
      (set-buffer mb-ed)
      (set!buffer-local-keymap mb-ed minibuffer-local-map)
      ;; `dispatch-key-event' takes one *event*, which is what
      ;; `read-key-event' answers with; `(vector 6)' is a key sequence.
      (dispatch-key-event frame 6)
      (list (bound-in minibuffer-local-map (vector 6))
            (buffer-pt mb-ed)
            (buffer-pt ed)))))

;; The completion keymaps: TAB completes, SPC completes one word, `?'
;; lists the candidates, and RET in the `require-match' map completes and
;; *exits* rather than leaving with whatever is typed - which is the whole
;; difference between the two maps, and the reason `completing-read' takes
;; a REQUIRE-MATCH argument.
(test-equal '(#t #t #t #t)
  (list (command-named? (bound-in minibuffer-local-completion-map
                                  (kbd "TAB"))
                        "minibuffer-complete")
        (command-named? (bound-in minibuffer-local-completion-map
                                  (list #\space))
                        "minibuffer-complete-word")
        (command-named? (bound-in minibuffer-local-must-match-map
                                  (kbd "C-m"))
                        "minibuffer-complete-and-exit")
        (command-named? (bound-in minibuffer-local-completion-map (list #\?))
                        "minibuffer-completion-help")))

;; `minibuffer--bitset': M (modified), C (there were completions) and E
;; (what is there now is exact), which is what `minibuffer-complete-and-exit'
;; reads to decide whether RET may leave.
(test-equal '(0 1 3 7)
  (list (minibuffer--bitset #f #f #f)
        (minibuffer--bitset #f #f #t)
        (minibuffer--bitset #f #t #t)
        (minibuffer--bitset #t #t #t)))

;; Driving a completion: what was typed stays, nothing more can be added,
;; and the bitset says there were completions but is not exact - so RET
;; would refuse to leave.
(test-equal '("ap" 2)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed))
         (mb-ed (allocate-buffer))
         (mb (make<minibuffer> mb-ed "Fruit: " minibuffer-local-completion-map
                              #f minibuffer-history 0 #f)))
    (with-current-buffer mb-ed (insert "ap"))
    (parameterize ((*current-frame* frame)
                   (*minibuffer* mb)
                   (*minibuffer-completion-table*
                    (table-of '("apple" "apricot")))
                   (*minibuffer-completion-predicate* #f)
                   (*current-buffer* mb-ed)
                   (*echo-area-buffer* mb-ed)
                   (*current-keymap* minibuffer-local-completion-map))
      (let ((bits (completion--do-completion 1 (point-max) #f #f)))
        (list (minibuffer-contents) bits)))))

;; ...and when what is typed is already the only candidate, `try-completion'
;; answers #t, the bitset is 1, and RET leaves - the "sole completion" case.
(test-equal '("apple" 1)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed))
         (mb-ed (allocate-buffer))
         (mb (make<minibuffer> mb-ed "Fruit: " minibuffer-local-completion-map
                              #f minibuffer-history 0 #f)))
    (with-current-buffer mb-ed (insert "apple"))
    (parameterize ((*current-frame* frame)
                   (*minibuffer* mb)
                   (*minibuffer-completion-table* (table-of '("apple")))
                   (*minibuffer-completion-predicate* #f)
                   (*current-buffer* mb-ed)
                   (*echo-area-buffer* mb-ed)
                   (*current-keymap* minibuffer-local-completion-map))
      (let ((bits (completion--do-completion 1 (point-max) #f #f)))
        (list (minibuffer-contents) bits)))))

;; `completion-in-region' is the region half of TAB: the same
;; `completion--do-completion`, driven over BEG..END. `completion--
;; in-region` turns on the transient `completion-in-region-mode` only
;; when `completion-in-region-mode-predicate` is bound (Emacs's
;; `(when completion-in-region-mode-predicate ...)`), which is what
;; `completion-at-point` does and a direct call does not. Emacs 31.1's
;; answers: t and the text completed, and the mode back off by the time
;; the call returns - `completion--in-region-1`'s tail turns it off when
;; no completions window is displayed (`minibuffer.el:1815`), which is
;; the state a direct call is in.
(test-equal '(#t "apple" #f #f)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (with-current-buffer ed (insert "app"))
    (parameterize ((*current-frame* frame)
                   (*current-buffer* ed)
                   (*echo-area-buffer* #f)
                   (*minor-mode-overriding-map-alist* '()))
      (let ((result (completion-in-region 1 (point-max)
                                          (table-of '("apple" "apricot"))
                                          (lambda (x) #t))))
        (let ((text (buffer-string))
              (mode-on (default-value 'completion-in-region-mode))
              (overriding (and (pair? (*minor-mode-overriding-map-alist*))
                               (eq? (caar (*minor-mode-overriding-map-alist*))
                                    'completion-in-region-mode))))
          (list result text mode-on overriding))))))

;;--------------------------------------------------------------------
;; Reading a buffer name
;;
;; `internal-complete-buffer' is `minibuf.c''s (`:2156') and completes
;; over the buffer registry; `internal-complete-buffer-except'
;; (`minibuffer.el:4211') is `C-x b''s table, which leaves the current
;; buffer out of the *candidates* but still accepts its name - the
;; `strict' nil of `completion-table-with-predicate'.
;;
;; Both rules are the C's, and each is checked against it: the
;; strip-internal one applies only to the *empty* string and only while
;; something ordinary is left (`if (NILP (bufs)) return ... res : bufs'),
;; and the exceptional one is a *retry* rather than a filter.

;; The internal buffers go, and the ordinary ones keep their order.
;; `get-buffer-create' puts the newest first, so the registry reads
;; (" *Messages*" "two" "one") here.
(test-equal '(("two" "one") (" *Messages*"))
  (parameterize ((*buffer-list* '()))
    (get-buffer-create "one")
    (get-buffer-create "two")
    (get-buffer-create " *Messages*")
    (list (internal-complete-buffer "" #f #t)
          ;; ...and a *non-empty* string is never stripped: the rule is
          ;; the empty-string case, and only that one.
          (internal-complete-buffer " " #f #t))))

;; When they are all internal they are all given back - Emacs's
;; "If all bufs are internal don't strip them out", which is what keeps
;; a session that has nothing but `*Messages*' completing at all.
(test-equal '(" *Messages*")
  (parameterize ((*buffer-list* '()))
    (get-buffer-create " *Messages*")
    (internal-complete-buffer "" #f #t)))

;; `try-completion' and `test-completion' go straight to the registry.
(test-equal '("two" "two")
  (parameterize ((*buffer-list* '()))
    (get-buffer-create "one")
    (get-buffer-create "two")
    (list (try-completion "tw" (*buffer-list*))
          (if (test-completion "two" (*buffer-list*)) "two" "no"))))

;; The current buffer is not *offered*, but its name is accepted: that
;; is `completion-table-with-predicate''s STRICT nil, and it is what
;; lets `C-x b` take the name of the buffer you are already in.
(test-equal '(("one") #t #f)
  (parameterize ((*buffer-list* '()) (*current-buffer* #f))
    (get-buffer-create "one")
    (let ((two (get-buffer-create "two")))
      (parameterize ((*current-buffer* two))
        (let ((table (internal-complete-buffer-except)))
          (list (table "" #f #t)
                (table "two" #f 'lambda)
                (table "three" #f 'lambda)))))))

;;--------------------------------------------------------------------
;; Leaving a `require-match' minibuffer
;;
;; `completion--complete-and-exit' (`minibuffer.el:2128') is a chain of
;; conditions, and RET leaves at the first that holds. Every case below
;; is Emacs's own, checked against `emacs -nw' at a pty:
;;
;;   * an empty answer exits - it will answer the default;
;;   * a valid completion exits;
;;   * an answer that is *not* a valid completion exits too when
;;     confirmation was asked for, unless the command just before the
;;     RET was a TAB (`confirm-after-completion') - which is the rule
;;     that makes `C-x b fresh RET' create a buffer while `cxb- TAB RET'
;;     asks first;
;;   * a second RET in a row exits, because then `last-command' is this
;;     command.
;;
;; The `exit' the tests record stands for `exit-minibuffer'.

(define (exit-trace string confirm last-command this-command)
  ;; Answer what `completion--complete-and-exit' did - it either called
  ;; the exit function, called the completion function, or neither (the
  ;; "Confirm" case). A frame is needed because the "Confirm" is said in
  ;; the echo area.
  ;;--------------------------------------------------------------
  (let ((frame (test-frame (allocate-buffer)))
        (ed (allocate-buffer)))
    (with-current-buffer ed (insert string))
    (parameterize ((*current-frame* frame)
                   (*current-buffer* ed)
                   (*minibuffer-completion-table* (table-of '("apple")))
                   (*minibuffer-completion-predicate* #f)
                   (*minibuffer-completion-confirm* confirm)
                   (*last-command* last-command)
                   (*this-command* this-command)
                   (*echo-area-buffer* #f))
      (let ((calls '()))
        (completion--complete-and-exit
         1 (point-max)
         (lambda () (set! calls (cons 'exit calls)))
         (lambda () (set! calls (cons 'complete calls))))
        (if (null? calls) 'nothing (car calls))))))

(test-equal '(exit exit complete exit)
  (list (exit-trace "" #f #f #f)
        (exit-trace "apple" #f #f #f)
        ;; nothing is valid here and no confirmation was asked for, so
        ;; the completion function runs and answers for itself
        (exit-trace "app" #f #f #f)
        ;; ...and with `confirm-after-completion' it exits anyway: the
        ;; command before this RET was not a TAB, so there is nothing to
        ;; confirm (this is `C-x b fresh RET' making a buffer)
        (exit-trace "app" 'confirm-after-completion
                    'some-other-command minibuffer-complete-and-exit)))

;; TAB first, then RET: "Confirm", and the minibuffer stays.
(test-equal '(nothing exit)
  (list (exit-trace "app" 'confirm-after-completion
                    minibuffer-complete minibuffer-complete-and-exit)
        ;; ...and RET again, when `last-command' has become this command.
        (exit-trace "app" 'confirm-after-completion
                    minibuffer-complete-and-exit minibuffer-complete-and-exit)))

;; `confirm' asks whatever the last command was.
(test-equal '(nothing nothing)
  (list (exit-trace "app" 'confirm #f minibuffer-complete-and-exit)
        (exit-trace "app" 'confirm minibuffer-complete minibuffer-complete-and-exit)))

;; The list the `confirm-after-completion' rule consults is Emacs's:
;; the TAB commands. `completion-at-point' is not ported, so it is the
;; two here.
(test-equal '(#t #t)
  (list (and (memq minibuffer-complete minibuffer-confirm-exit-commands) #t)
        (and (memq minibuffer-complete-word minibuffer-confirm-exit-commands) #t)))

;; `buffer-name-history' is a history *record*, which is what the
;; minibuffer adds to on the way out. It was a parameter, and a
;; parameter is only *read* at that moment - so `C-x b` raised
;; "Wrong type argument: #<<parameter> ..." at RET and would not leave,
;; with the prompt looking perfectly healthy until then. This one line
;; is the regression test for it.
(test-equal '(#t #t)
  (list (history? buffer-name-history)
        (history? minibuffer-history)))

(test-end "schemacs_ncurses_editor_minibuffer")

;;--------------------------------------------------------------------
;; Where point is drawn
;;
;; Both of these were the engine reporting the end of a buffer whose
;; last line has no trailing line break as an empty line past it, and
;; the frontend compensating for it: `cursor-screen-position' could not
;; find that line to draw point on and left the cursor unpainted (so it
;; appeared stuck at the beginning), and `minibuffer-cursor-column' had
;; a correction of its own. With the engine fixed, both are plain.

(test-begin "schemacs_ncurses_editor_cursor_position")

(define (window-of frame) (frame-selected-window frame))

;; The frame's one window fills the frame's text area: the rows above
;; the echo area, all of the columns.
(test-equal '(23 80)
  (let* ((frame (test-frame (allocate-buffer)))
         (window (window-of frame)))
    (list (window-height window) (window-width window))))

;; Point at the end of a buffer with no trailing line break is drawn
;; after the last character of the line, on the line's own row.
;;
;; The frame is *selected* for these, because the cursor's position is
;; `window-point''s and only the selected window's point is the buffer's
;; - the same binding `render!' is called under.
(test-equal '(0 . 3)
  (let* ((frame (test-frame (allocate-buffer)))
         (ed (frame-editor frame)))
    (with-current-buffer ed (insert "abc"))
    (set-point ed (buffer-beg ed))
    (set-point ed (buffer-z ed))
    (parameterize ((*current-frame* frame))
      (cursor-screen-position (window-of frame)))))

;; **The terminal's cursor is placed at the cursor's frame row and
;; column**, which is a different call from drawing it: `render!` reads
;; the frame's saved cursor record (`*phys-cursors*`) when it places the
;; terminal cursor.
;; A change to that record's shape - the window it gained so the cursor
;; could be clipped - shifted the numbers once: a window reached
;; `set-terminal-cursor!` as the row, and the terminal's `cmgoto` raised
;; "Wrong type argument in position 1". The test display's
;; `terminal-cursor` slot is that call's record.
(test-equal "the terminal cursor is placed at the cursor's frame row and column"
  #t
  (let* ((frame (test-frame (allocate-buffer)))
         (ed (frame-editor frame))
         (window (window-of frame)))
    (with-current-buffer ed (insert "abc"))
    (set-point ed (buffer-beg ed))
    (set-point ed (buffer-z ed))
    (parameterize ((*current-frame* frame))
      (render! frame)
      (let* ((at (cursor-screen-position window))
             (saved (test-display-terminal-cursor *test-display*)))
        (equal? saved (list (car at) (cdr at)))))))

;; ... and it is a column on the last line, so moving point backward and
;; forward again returns to it.
(test-equal '((0 . 3) (0 . 2) (0 . 3))
  (let* ((frame (test-frame (allocate-buffer)))
         (ed (frame-editor frame))
         (window (window-of frame)))
    (with-current-buffer ed (insert "abc"))
    (set-point ed (buffer-beg ed))
    (set-point ed (buffer-z ed))
    (parameterize ((*current-frame* frame))
      (let ((at-end (cursor-screen-position window)))
        (set-point ed (- (buffer-pt ed) 1))
        (let ((back (cursor-screen-position window)))
          (set-point ed (+ (buffer-pt ed) 1))
          (list at-end back (cursor-screen-position window)))))))

;; A line break at the end of the buffer does start a line, and point at
;; the very end is drawn on that empty line, one row down.
(test-equal '(1 . 0)
  (let* ((frame (test-frame (allocate-buffer)))
         (ed (frame-editor frame)))
    (with-current-buffer ed (insert "abc\n"))
    (set-point ed (buffer-beg ed))
    (set-point ed (buffer-z ed))
    (parameterize ((*current-frame* frame))
      (cursor-screen-position (window-of frame)))))

;; Point above the window's start is off screen, so there is no cursor row:
;; its column would be negative. Dragging the scroll-bar thumb leaves point
;; where it was (`scroll-bar-drag-1` saves the excursion) while the window
;; moves past it; indexing the line's offsets there raised "Argument 2 out
;; of range" from the redisplay.
(test-equal #f
  (let* ((frame (test-frame (allocate-buffer)))
         (ed (frame-editor frame)))
    (with-current-buffer ed (insert "aaa\nbbb\nccc\n"))
    (set-point ed (buffer-beg ed))
    (parameterize ((*current-frame* frame) (*current-buffer* ed))
      (let ((w (window-of frame)))
        (set-window-start! w 5)
        (cursor-screen-position w)))))

;; A vertical run keeps its original goal after a short line clamps point;
;; an intervening command starts a new run from its resulting column.
(test-equal '(4 0)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed))
         (run (lambda (keys)
                (parameterize ((*current-frame* frame)
                               (*last-command* #f)
                               (*this-command* #f))
                  (for-each (lambda (key) (dispatch-input-event frame key))
                            keys)))))
    (with-current-buffer ed (insert "abcdef\nxy\nabcdef"))
    (set-point ed (+ (buffer-beg ed) 4))
    (run (list C-n C-n))
    (let ((returned (text-editor-cursor-column ed)))
      (set-point ed (+ (buffer-beg ed) 4))
      (run (list C-n C-a C-n))
      (list returned (text-editor-cursor-column ed)))))

;; The cursor's column is the buffer's, prompt included: **the prompt is
;; text in the buffer** (`read_minibuf`, `minibuf.c:858'), so the answer
;; is `current-column` and not "the prompt's width, plus the input's".
;; Point after the prompt is column 11 - `Find file: ` is eleven cells -
;; and the start of the line is column 0.
(test-equal '(11 14 13 0)
  (let* ((ed (allocate-buffer))
         (mb (make<minibuffer> ed "Find file: " minibuffer-local-map
                              #f minibuffer-history 0 #f)))
    (with-current-buffer ed
      (insert "Find file: ")
      (let ((beg (buffer-beg ed)) (end (buffer-z ed)))
        (put-text-property beg end 'field #t ed))
      (insert "abc"))
    (set-point ed 12)                   ; after the prompt
    (parameterize ((*minibuffer* mb))
      (let ((at-start (minibuffer-cursor-column)))
        (set-point ed (buffer-z ed))
        (let ((at-end (minibuffer-cursor-column)))
          (set-point ed (- (buffer-pt ed) 1))
          (let ((back (minibuffer-cursor-column)))
            (set-point ed (buffer-beg ed))
            (list at-start at-end back (minibuffer-cursor-column))))))))

;; The cursor's y is a *pixel offset*, one cell per row: the redisplay
;; hands `draw-window-cursor!' the pixel y its own row walk produced -
;; `w->cursor.y' in the C - and the GTK back end used to multiply it by
;; the cell height a second time (`cell-y'), putting the cursor of row 3
;; at row 60 of a 20-pixel cell: a dozen lines below point, drawing the
;; glyph it found there. The terminal was unaffected (its cell is 1x1,
;; so the second multiply is the identity), which is why the pty battery
;; never saw it. This display's 20-pixel cell is what can.
;;--------------------------------------------------------------
(test-equal "the cursor lands one cell per row, not one cell squared"
  '(0 20 40 60 80)
  (let* ((d (make <test-display> #:rows 12 #:columns 40
                  #:line-height 20 #:column-width 9))
         (ed (allocate-buffer))
         ;; `new-frame' takes the frame's size, and the display the
         ;; frame is on is made current around it.
         (f (parameterize ((current-display d))
              (new-frame ed 12 40))))
    (with-current-buffer ed
      (let loop ((i 0)) (when (< i 20) (insert "L\n") (loop (+ i 1)))))
    (parameterize ((*current-frame* f) (*current-buffer* ed))
      ;; the lines are two characters each - "L" and its break - so the
      ;; first character of line N+1 is at (+ 1 (* 2 N)), and its row is
      ;; N of a window that has not been scrolled. The buffer is current
      ;; as well: the hazard the file's header names - a parameterize
      ;; that fabricates a frame must bind `*current-buffer*' too, or a
      ;; prior test's pin answers instead.
      (let walk ((n 0) (out '()))
        (if (= n 5)
            (reverse out)
            (begin
              (set-point ed (+ 1 (* 2 n)))
              (render! f)
              ;; the recorded triple is `(Y X TYPE)' - `draw-window-
              ;; cursor!' answers the display cursor, and the y is its
              ;; first element.
              (walk (+ n 1)
                    (cons (car (test-display-cursor d)) out))))))))

(test-end "schemacs_ncurses_editor_cursor_position")

;;--------------------------------------------------------------------
;; Windows: C-x 2, C-x o, C-x 0, C-x 1
;;
;; GNU Emacs's windows are views of buffers on a rectangle of the
;; screen. A frame's windows tile its text area exactly - between them
;; they cover every row and no row twice - and each has its own point
;; and its own mode line. These tests drive the keys and check the
;; geometry and the points, which is the part that a screenful of
;; scrambled rows would hide.

(test-begin "schemacs_ncurses_editor_windows")

(define (selected-window-of frame)
  (frame-selected-window frame))

(define (frame-rows frame)
  ;; The rows of the frame's text area: all of them but the echo area's.
  (- (frame-height frame) 1))

(define (window-rects frame)
  ;; Each window as (TOP HEIGHT), top to bottom.
  (map (lambda (w) (list (window-top w) (window-height w)))
       (window-list frame)))

(define (tiles? frame)
  ;; Whether the windows tile the frame's text area: starting at row 0,
  ;; each window begins where the one before it ended, and the last ends
  ;; at the last row of the text area.
  (let loop ((rest (window-list frame)) (row 0))
    (cond
     ((null? rest) (= row (frame-rows frame)))
     ((not (= (window-top (car rest)) row)) #f)
     (else (loop (cdr rest) (+ row (window-height (car rest))))))))

(define (frame-with text)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (with-current-buffer ed (insert text))
    (set-point ed (buffer-beg ed))
    frame))

(define (run-window-keys frame . evs)
  ;; `*current-buffer*' is bound to #f for the same reason `run-keys*'
  ;; binds it: a command that switches buffers makes that buffer current -
  ;; Emacs's `select-window' does it (`Fselect_window', window.c:3803) - so
  ;; without this binding the test inherits whatever buffer the last one
  ;; left current, and its typing goes there.
  (parameterize ((*current-frame* frame)
                 (*current-buffer* #f)
                 (*search-pattern* #f)
                 (*search-case-fold?* #t)
                 (*kill-ring* '())
                   (*kill-ring-yank-pointer* '())
                 (*this-command* #f)
                 (*last-command* #f)
                 (*pending-undo-list* #f))
    (for-each (lambda (ev) (dispatch-input-event frame ev)) evs)
    frame))

(define (points frame)
  ;; Each window's point, and the buffer's own.
  (append (map window-point (window-list frame))
          (list (buffer-pt (frame-editor frame)))))

;; A frame starts with exactly one window, filling the text area, and it
;; is the selected one.
(test-equal '(#t 1 (0 23))
  (let* ((frame (frame-with "alpha\nbeta\n"))
         (windows (window-list frame)))
    (list (eq? (car windows) (selected-window-of frame))
          (length windows)
          (list (window-top (car windows)) (window-height (car windows))))))

;; C-x 2 splits it into two, one above the other, sharing the rows as
;; evenly as they divide - and both showing the same buffer at the same
;; point, because `split-window-keep-point' is t in GNU Emacs.
(test-equal '(#t 2 ((0 12) (12 11)) #t (1 1 1))
  (let ((frame (run-window-keys (frame-with "alpha\nbeta\n") C-x #\2)))
    (let ((windows (window-list frame)))
      (list (tiles? frame)
            (length windows)
            (window-rects frame)
            (eq? (window-buffer (car windows))
                 (window-buffer (cadr windows)))
            (points frame)))))

;; The upper (selected) window is still the selected one: a split does
;; not move the selection.
(test-equal #t
  (let ((frame (run-window-keys (frame-with "alpha\nbeta\n") C-x #\2)))
    (eq? (car (window-list frame))
         (selected-window-of frame))))

;; A second C-x 2 splits the selected window again, and the three still
;; tile the frame.
(test-equal '(#t 3 ((0 6) (6 6) (12 11)))
  (let ((frame (run-window-keys (frame-with "alpha\nbeta\n") C-x #\2 C-x #\2)))
    (list (tiles? frame)
          (length (window-list frame))
          (window-rects frame))))

;; A prefix argument is the SIZE, as it is in GNU Emacs: `C-u 8 C-x 2'
;; gives the upper window eight rows.
(test-equal '((0 8) (8 15))
  (let ((frame (run-window-keys (frame-with "alpha\nbeta\n")
                                C-u #\8 C-x #\2)))
    (window-rects frame)))

;; A negative size gives the new window -SIZE rows.
(test-equal '((0 17) (17 6))
  (let ((frame (frame-with "alpha\nbeta\n")))
    (parameterize ((*current-frame* frame))
      (split-window (selected-window-of frame) -6 #f))
    (window-rects frame)))

;; Killing a buffer gives every window that shows it another buffer,
;; not only the selected window: `replace_buffer_in_windows' walks all
;; windows (`window.c:3722'). The transient menu's window is not
;; selected; the selected-window-only walk left it showing the killed
;; buffer, so the menu stayed on screen after it had exited.
(test-equal '(#f #t #t)
  (let* ((frame (frame-with "top\n"))
         (upper (selected-window-of frame))
         (doomed (get-buffer-create "killed-in-other-window"))
         (keeper (get-buffer-create "keeper-window")))
    (parameterize ((*current-frame* frame) (*frame-list* (list frame))
                   (*buffer-list* '()) (*current-buffer* #f)
                   (*kill-buffer-query-functions* #f))
      (set-window-buffer! upper doomed)
      (let ((lower (split-window upper -6 #f)))
        (set-window-buffer! lower keeper)
        (select-window lower)
        (%kill-buffer doomed)
        (list (buffer-live-p doomed)
              (not (eq? (window-buffer upper) doomed))
              (eq? (window-buffer lower) keeper))))))

;; Splitting a window with no room for two signals GNU Emacs's error
;; rather than making a window nothing can be read in.
(test-equal "Size of new window too small"
  (let* ((frame (frame-with "alpha\nbeta\n"))
         (window (selected-window-of frame)))
    (set!window-height window 6)
    (parameterize ((*current-frame* frame))
      (guard (ex (else (exception-message ex)))
        (split-window window #f #f)
        #f))))

;; C-x o selects the next window, and each window keeps its own point:
;; the buffer's point is the selected window's, and the window left
;; behind holds the point it had.
(test-equal '(#t 1 1 4)
  (let* ((frame (run-window-keys (frame-with "alpha\nbeta\n") C-x #\2))
         (ed (frame-editor frame)))
    ;; move point forward in the upper window, then change windows: the
    ;; upper keeps the point it had, the lower gets it as its own
    (set-point ed (+ (buffer-pt ed) 3))
    (run-window-keys frame C-x #\o)
    (let* ((windows (window-list frame))
           (selected (selected-window-of frame))
           (lower (cadr windows)))
      (list (eq? selected lower)
            (buffer-pt ed)
            (window-point lower)
            (window-point (car windows))))))

;; C-x o cycles back round to the first window, and takes the point that
;; window was holding.
(test-equal '(#t 4)
  (let* ((frame (run-window-keys (frame-with "alpha\nbeta\n") C-x #\2))
         (ed (frame-editor frame)))
    (set-point ed (+ (buffer-pt ed) 3))
    (run-window-keys frame C-x #\o C-x #\o)
    (list (eq? (car (window-list frame)) (selected-window-of frame))
          (buffer-pt ed))))

;; C-x 1 makes the selected window the only one, filling the frame.
(test-equal '(#t 1 0 23)
  (let ((frame (run-window-keys (frame-with "alpha\nbeta\n")
                                C-x #\2 C-x #\1)))
    (let ((window (selected-window-of frame)))
      (list (tiles? frame) (length (window-list frame))
            (window-top window) (window-height window)))))

;; C-x 0 removes the selected window; the window above it grows into the
;; rows, so the windows still tile the frame. The selected window was the
;; lower one, so the upper window becomes selected.
(test-equal '(#t 1 ((0 23)) #t)
  (let ((frame (run-window-keys (frame-with "alpha\nbeta\n")
                                C-x #\2 C-x #\o C-x #\0)))
    (list (tiles? frame)
          (length (window-list frame))
          (window-rects frame)
          (eq? (car (window-list frame)) (selected-window-of frame)))))

;; Removing the first of two windows gives its rows to the one below,
;; which moves up to meet the top of the frame.
(test-equal '(#t ((0 23)))
  (let* ((frame (run-window-keys (frame-with "alpha\nbeta\n") C-x #\2))
         (windows (window-list frame)))
    ;; `*current-buffer*' is bound for the same reason `run-window-keys'
    ;; binds it: deleting the selected window selects another, and a
    ;; selection makes that window's buffer current - Emacs's
    ;; `Fselect_window' does it (`window.c:534') - so without this
    ;; binding the buffer this frame was showing stays current for every
    ;; test after this one.
    (parameterize ((*current-frame* frame) (*current-buffer* #f))
      (delete-window (car windows)))
    (list (tiles? frame) (window-rects frame))))

;; The last window cannot be removed: GNU Emacs signals an error rather
;; than leave a frame with no window.
(test-equal "Attempt to delete minibuffer or sole ordinary window"
  (let ((frame (frame-with "alpha\nbeta\n")))
    (parameterize ((*current-frame* frame))
      (guard (ex (else (exception-message ex)))
        (delete-window (selected-window-of frame))
        #f))))

;; Each window has its own mode line, and each says where its own point
;; is: the same buffer in two windows is at two places in it. Point has
;; been moved to index 3 in the buffer, which is the selected window's
;; point and so shows as column 3 - `%c' counts from zero, as GNU Emacs's
;; does - while the window the split made still holds the point it was
;; made with, column 0. Both windows said `C1' before this: the split
;; window and the new one were reading the same point, which is the bug
;; the two different numbers are here to catch.
;; The mode name is on the end of the line now: `mode-line-modes' is
;; where Emacs puts it, two spaces after the position.
;;
;; **Column Number mode is on for this test.** Emacs's default mode line
;; shows only the line number (`mode-line-position`'s `line-number-mode`
;; arm), so two windows on line 1 would read alike; the column is what
;; tells the two points apart, and with both modes on `mode-line-position`
;; draws ` (LINE,COL)` - the `line-number-mode` + `column-number-mode`
;; arm. It is turned on around the assertions and off again because it is
;; a *global* mode.
(test-equal '("-UUU:**- alpha.txt      All (1,3)      (Fundamental)"
              "-UUU:**- alpha.txt      All (1,0)      (Fundamental)")
  (let* ((frame (frame-with "alpha\nbeta\n"))
         (ed (frame-editor frame)))
    (set!text-editor-buffer-name ed "alpha.txt")
    (run-window-keys frame C-x #\2)
    (set-point ed (+ (buffer-pt ed) 3))
    ;; read inside the frame's context: `window-point' asks which window is
    ;; selected, and that is a fact about the current frame - outside it
    ;; every window answers with its own marker, which is where this test
    ;; was quietly reading both of them
    (dynamic-wind
     (lambda () (column-number-mode 1))
     (lambda ()
       (parameterize ((*current-frame* frame))
         (map (lambda (w) (mode-line-string w)) (window-list frame))))
     (lambda () (column-number-mode -1)))))

;; ...and it says so in the echo area too, in GNU Emacs's own words:
;; `define-minor-mode' messages `"%s %sabled%s"' (`easy-mmode.el:395')
;; with the pretty name `easy-mmode-pretty-mode-name' builds - which
;; keeps the " mode" - and " in current buffer", because the mode is not
;; global. `emacs -Q --batch' with `(call-interactively
;; 'overwrite-mode)' prints exactly these three lines.
;;
;; A *programmatic* call stays silent: the message is inside `(if
;; (called-interactively-p 'any) ...)', and a mode switched on by a
;; program that echoed would be wrong. Both halves are here.
(test-equal '("Overwrite mode enabled in current buffer"
              "Overwrite mode disabled in current buffer")
  (let* ((frame (frame-with "alpha\n"))
         (ed (frame-editor frame)))
    (parameterize ((*current-frame* frame))
      (list (begin (dispatch-key-event frame 'insertchar)
                   (frame-message frame))
            (begin (dispatch-key-event frame 'insertchar)
                   (frame-message frame))))))

;; The Insert key toggles overwrite mode, and the mode line says so: GNU
;; Emacs binds `[insert]' to `overwrite-mode' (`bindings.el:1438') and
;; `[insertchar]' too (`bindings.el:1441'), and `minor-mode-alist`'s
;; entry `(overwrite-mode overwrite-mode)' puts that variable's value -
;; the string " Ovwrt" - *inside* the mode-name parentheses, so the mode
;; line reads `(Fundamental Ovwrt)`.
;;
;; The lighter is what makes the key visible at all: until the next
;; character is typed the buffer is unchanged, so without it the Insert
;; key looks like it did nothing. It toggles back off on a second press.
(test-equal '("-UUU:**- alpha.txt      All L1     (Fundamental)"
              "-UUU:**- alpha.txt      All L1     (Fundamental Ovwrt)"
              "-UUU:**- alpha.txt      All L1     (Fundamental)")
  (let* ((frame (frame-with "alpha\nbeta\n"))
         (ed (frame-editor frame)))
    (set!text-editor-buffer-name ed "alpha.txt")
    (parameterize ((*current-frame* frame))
      (let ((w (car (window-list frame))))
        (list (mode-line-string w)
              (begin (dispatch-key-event frame 'insertchar)
                     (mode-line-string w))
              (begin (dispatch-key-event frame 'insertchar)
                     (mode-line-string w)))))))

;; The mode line is a *propertized* string, as GNU Emacs's
;; `format-mode-line` returns one: the buffer name carries
;; `mode-line-buffer-id` (`bindings.el`'s
;; `propertized-buffer-identification`), whose default spec is
;; `:weight bold` and which a theme may colour. The whole line used to be
;; joined with `string-append`, which drops text properties, so the name
;; was drawn like the rest of the line - and a terminal Emacs draws it
;; bold.
(test-equal 'mode-line-buffer-id
  (let* ((frame (frame-with "alpha\n"))
         (ed (frame-editor frame)))
    (set!text-editor-buffer-name ed "alpha.txt")
    (parameterize ((*current-frame* frame))
      (let* ((w (car (window-list frame)))
             (line (mode-line-string w))
             ;; the first `a' is the buffer name's, after "-UUU:**- "
             (at (string-index line #\a)))
        (get-text-property at 'face line)))))

;; `text-scale-mode`'s lighter is a *list* construct - `(" " text-scale-
;; mode-lighter)` (`face-remap.el:334`) - where `overwrite-mode`'s is a
;; symbol and a plain string before that. A list was spliced into
;; `minor-mode-alist` unquoted by `define-minor-mode`, so the mode line
;; evaluated it as *code*: `(" " ...)` is a call of the string " " as a
;; procedure. Quoting it is Emacs's `',lighter`, and it is what makes the
;; mode line read `(Fundamental +1)`.
;;
;; **A terminal cannot show the scaling itself** - the glyphs are the
;; terminal's font - so the lighter is the honest check here, and the
;; pixels are checked in `pgtk-tests.scm`.
(test-equal '("-UUU:**- alpha.txt      All L1     (Fundamental)"
              "-UUU:**- alpha.txt      All L1     (Fundamental +1)"
              "-UUU:**- alpha.txt      All L1     (Fundamental)")
  (let* ((frame (frame-with "alpha\nbeta\n"))
         (ed (frame-editor frame)))
    (set!text-editor-buffer-name ed "alpha.txt")
    (parameterize ((*current-frame* frame))
      (let ((w (car (window-list frame))))
        (list (mode-line-string w)
              (begin (text-scale-increase 1)
                     (mode-line-string w))
              (begin (text-scale-increase 0)
                     (mode-line-string w)))))))

;; **The `C-x C-` family is `text-scale-adjust`, and it works through the
;; real command loop** - a chord, then the *transient map* taking the next
;; bare key. That is the whole point of `text-scale-adjust` rather than
;; `text-scale-increase`: the key is read as an event (`event-basic-type`),
;; so the modifier does not matter, and the map Emacs installs afterwards
;; keeps it going.
;;
;; **It goes up, not down, and that is Emacs's behaviour on a terminal
;; too.** `text-scale-min-amount` is `log(1/frame-char-height)`, and a
;; terminal's character height is 1 pixel - `frame-char-height` answers 1
;; for a non-window frame (`frame.c:4345`) - so the minimum is 0 steps and
;; "Cannot decrease the font size any further" is the answer, on a
;; terminal, in both. Going *up* is bounded by the width in characters
;; instead, which is 80 here.
;;
;; `C-x C-+` is one step; a bare `+` after it is two; `0` back to nothing,
;; with the remapping gone entirely.
(test-equal '(1 "+1" 2 0 ())
  (let* ((frame (frame-with "alpha\nbeta\n"))
         (ed (frame-editor frame)))
    (parameterize ((*current-frame* frame))
      ;; `dispatch-key-event` takes the *key event* - the decoded form a
      ;; keymap is keyed by - which is what `kbd` answers and what the
      ;; read produces.
      (let ((send (lambda (key) (dispatch-key-event frame key))))
        (with-current-buffer ed
          (for-each send (vector->list (kbd "C-x C-+")))
          (let ((first (list (text-scale-mode-amount)
                             (text-scale-mode-lighter))))
            (send #\+)
            (let ((second (text-scale-mode-amount)))
              (send #\0)
              (append first
                      (list second
                            (text-scale-mode-amount)
                            (face-remapping-alist))))))))))

;; C-x 3 splits the selected window into two side by side, the new one
;; to the right, sharing the width. An even width divides evenly; an odd
;; one gives the extra column to the left window, as GNU Emacs does (81
;; columns divide 41 and 40 there).
(test-equal '(((0 0 40 23) (40 0 80 23)) ((0 0 41 23) (41 0 81 23)))
  (list (let ((frame (run-window-keys (frame-with "alpha\nbeta\n") C-x #\3)))
          (map window-edges (window-list frame)))
        (let* ((frame (new-frame (allocate-buffer) 24 81)))
          (run-window-keys frame C-x #\3)
          (map window-edges (window-list frame)))))

;; The two are separated by the frame's vertical border, one column wide,
;; which belongs to the window on its left: so the left window is 40
;; columns of which the last is the border, and shows text 39 wide,
;; while the right window's 40 are all text. This is what a text terminal
;; Emacs reports for the same split: `L=(0 1 40 23) LB=(0 1 39 22)
;; R=(40 1 80 23) RB=(40 1 80 22) TW=40 BW=39'.
(test-equal '(#t 39 40 #f)
  (let ((frame (frame-with "alpha\nbeta\n")))
    (run-window-keys frame C-x #\3)
    (parameterize ((*current-frame* frame))
      (let* ((windows (window-list frame))
             (left (car windows)) (right (cadr windows)))
        (list (window-right-border? left)
              (window-body-width left)
              (window-body-width right)
              (window-right-border? right))))))

;; A prefix argument is the SIZE, as it is in GNU Emacs: `C-u 30 C-x 3'
;; gives the left window thirty columns, and a negative size gives the
;; new window -SIZE.
(test-equal '(((0 0 30 23) (30 0 80 23)) ((0 0 50 23) (50 0 80 23)))
  (list (let ((frame (run-window-keys (frame-with "alpha\nbeta\n")
                                      C-u #\3 #\0 C-x #\3)))
          (map window-edges (window-list frame)))
        (let ((frame (frame-with "alpha\nbeta\n")))
          (parameterize ((*current-frame* frame))
            (split-window (selected-window-of frame) -30 #t))
          (map window-edges (window-list frame)))))

;; With no size asked for, both windows have to be wide enough to read:
;; GNU Emacs's `window-min-width' is 10.
(test-equal "Size of new window too small"
  (let* ((frame (frame-with "alpha\nbeta\n"))
         (window (selected-window-of frame)))
    (set!window-width window 18)
    (parameterize ((*current-frame* frame))
      (guard (ex (else (exception-message ex)))
        (split-window window #f #t)
        #f))))

;; Splitting right and below at once: the left window keeps the whole
;; height, and each is joined by the vertical border where they meet.
(test-equal '(((0 0 40 23) (40 0 80 12) (40 12 80 23)) (#t #f #f))
  (let ((frame (frame-with "alpha\nbeta\n")))
    (run-window-keys frame C-x #\3 C-x #\o C-x #\2)
    (parameterize ((*current-frame* frame))
      (list (map window-edges (window-list frame))
            (map window-right-border? (window-list frame))))))

;; Removing a window gives what it occupied to the windows it was
;; combined with. These are the shapes GNU Emacs produces for the same
;; sequences, read from a text terminal Emacs with `window-edges' (its
;; rows are one more than ours, its frames having a menu bar).

;; A window and its right-hand neighbour: either one left gives the
;; other the whole frame.
(test-equal '(((0 0 80 23)) ((0 0 80 23)))
  (list (let* ((frame (run-window-keys (frame-with "alpha\nbeta\n") C-x #\3))
               (left (car (window-list frame))))
          (parameterize ((*current-frame* frame)) (delete-window left))
          (map window-edges (window-list frame)))
        (let ((frame (run-window-keys (frame-with "alpha\nbeta\n")
                                      C-x #\3 C-x #\o C-x #\0)))
          (map window-edges (window-list frame)))))

;; Deleting the lower right of three: the window above it - the one it
;; was split from - grows back to the full height, and the left window is
;; untouched.
(test-equal '((0 0 40 23) (40 0 80 23))
  (let ((frame (run-window-keys (frame-with "alpha\nbeta\n")
                                C-x #\3 C-x #\o C-x #\2 C-x #\0)))
    (map window-edges (window-list frame))))

;; Deleting a window that is a whole column of the frame - the left-hand
;; window split in two, with the right-hand window beside them - gives
;; the columns to both of the windows beside it, so they both grow to the
;; full width.
(test-equal '((0 0 80 12) (0 12 80 23))
  (let ((frame (run-window-keys (frame-with "alpha\nbeta\n")
                                C-x #\3 C-x #\2 C-x #\o C-x #\o C-x #\0)))
    (map window-edges (window-list frame))))

;; Deleting the lower of a stack gives its rows to the window above it,
;; and deleting the upper gives them to the one below, which moves up.
;; The windows are compared as a set: which of them comes first in
;; `window-list' is GNU Emacs's window tree's business, and this frontend
;; keeps its windows in the order they were made.
(define (sorted-edges frame)
  (sort (map window-edges (window-list frame))
        (lambda (a b) (< (car a) (car b)))))

(test-equal '(((0 0 40 23) (40 0 80 23)) ((0 0 40 23) (40 0 80 23)))
  (list (let ((frame (run-window-keys (frame-with "alpha\nbeta\n")
                                      C-x #\3 C-x #\o C-x #\2 C-x #\0)))
          (sorted-edges frame))
        (let ((frame (run-window-keys (frame-with "alpha\nbeta\n")
                                      C-x #\3 C-x #\o C-x #\2
                                      C-x #\o C-x #\0)))
          (sorted-edges frame))))

;; A window's point is a MARKER, so it survives the text moving under
;; it while the window is not selected. Split, put the lower window's
;; point on the fifth character, edit above it in the upper window, and
;; come back: the point is on the same character still, which is what a
;; real Emacs reports for the same sequence (point 5 becomes 7 when two
;; characters are inserted in front of it).
(test-equal '(5 1 7 7)
  (let* ((frame (frame-with "one two three"))
         (ed (frame-editor frame)))
    (parameterize ((*current-frame* frame))
      ;; upper window: point at the start; lower window: point on "t" of "two"
      (run-window-keys frame C-x #\2 C-x #\o)
      (set-point ed 5)
      (set-window-point! (selected-window-of frame) 5)
      (let ((lower-point-before (window-point (selected-window-of frame))))
        (run-window-keys frame C-x #\o)        ; back to the upper window
        (let ((upper-point (buffer-pt ed)))
          (run-window-keys frame C-a #\X #\Y)  ; edit above the other window's point
          (run-window-keys frame C-x #\o)       ; and back down to it
          (list lower-point-before upper-point
                (buffer-pt ed)
                (window-point (selected-window-of frame))))))))

;; The same for the mark: Emacs moves a mark with the text too, so a
;; search that leaves the mark behind can still be returned to after the
;; buffer has been edited in front of it.
(test-equal '(5 7)
  (let* ((frame (frame-with "one two three"))
         (ed (frame-editor frame)))
    (set-marker (%mark-marker ed) 5 ed)
    (let ((mark-before (marker-position (%mark-marker ed))))
      (run-window-keys frame C-a #\X #\Y)     ; edit in front of the mark
      (list mark-before (marker-position (%mark-marker ed))))))

;; Deleting the *middle* of three windows gives its rows to the one it
;; was split from - its sibling in the tree - and nothing else moves.
;; This is the case the window tree exists for: the old code inferred the
;; takers by comparing row and column bands, found both the window above
;; and the one below adjacent to the middle one, and grew both, which
;; overlapped them. Read from GNU Emacs for the same sequence: its
;; `(window-edges)' for these leaves are (0 1 80 13) and (0 13 80 24),
;; ours being one row less at the top.
(test-equal '((0 12) (12 11))
  (let ((frame (run-window-keys (frame-with "alpha\nbeta\n")
                                C-x #\2 C-x #\2 C-x #\o C-x #\0)))
    (window-rects frame)))

;; ... and the windows that are left are still in their screen order, so
;; C-x o walks from the top one to the bottom one and round again, which
;; is what `other-window' does in GNU Emacs after the same deletion.
(test-equal '((12 11) (0 12) (12 11))
  (let ((frame (run-window-keys (frame-with "alpha\nbeta\n")
                                C-x #\2 C-x #\2 C-x #\o C-x #\0)))
    (let loop ((i 0) (seen '()))
      (if (= i 3)
          (reverse seen)
          (begin
            (run-window-keys frame C-x #\o)
            (loop (+ 1 i)
                  (cons (let ((w (selected-window-of frame)))
                          (list (window-top w) (window-height w)))
                        seen)))))))

;;--------------------------------------------------------------------
;; The mode line's format
;;
;; GNU Emacs's `mode-line-format' is a template that `format-mode-line'
;; evaluates; there is no hand-rolled string. Every value below was read
;; from a terminal Emacs running the same construct - `emacs -Q -nw', with
;; the answer written out from `(format-mode-line ...)' rather than
;; guessed, because `format-mode-line' returns "" in a batch Emacs and the
;; padding rules are not documented anywhere.

(test-begin "schemacs_ncurses_editor_mode_line_format")

(define (format-in frame f)
  (parameterize ((*current-frame* frame))
    (format-mode-line f (frame-selected-window frame))))

;; The constructs: the buffer name, the position, the modification state.
;; `%c' counts from zero - the leftmost column is displayed as 0, which is
;; Emacs's rule and not the engine's, whose columns start at one.
(test-equal '("probe" "1" "0" "1" "12" "%")
  (let ((frame (frame-with "hello\nworld\n")))
    (let ((ed (frame-editor frame)))
      (set!text-editor-buffer-name ed "probe")
      (set!buffer-read-only ed #t)
      (list (format-in frame "%b")
            (format-in frame "%l")
            (format-in frame "%c")
            (format-in frame "%C")
            (format-in frame "%i")
            (format-in frame "%%")))))

;; The three states of the modification indicator, which is two constructs
;; rather than one: `mode-line-modified' is `("%1*" "%1+")' in Emacs, and
;; a buffer that is both modified and read-only shows `%*' - `%*' gives
;; `%' for a read-only buffer, `%+' gives `*' for a modified one.
(test-equal '("--" "**" "%*" "%%")
  (let* ((frame (frame-with "hello\n"))
         (ed (frame-editor frame))
         (indicator (lambda () (format-in frame (list "%1*" "%1+")))))
    ;; visiting the text left the buffer modified, so it is cleared first
    ;; to get the third state - what an untouched buffer shows
    (with-current-buffer ed (set-buffer-modified-p #f))
    (let ((clean (indicator)))
      (with-current-buffer ed (insert "X"))
      (let ((modified (indicator)))
        (set!buffer-read-only ed #t)
        (let ((both (indicator)))
          (with-current-buffer ed (set-buffer-modified-p #f))
          (list clean modified both (indicator)))))))

;; A field pads a number on the left and anything else on the right, so
;; that digits line up as point moves; the `(N ...)' element form is a
;; different mechanism and pads on the right whatever it holds.
(test-equal '("     1" "  1" "probe       " "1     ")
  (let ((frame (frame-with "hello\n")))
    (set!text-editor-buffer-name (frame-editor frame) "probe")
    (list (format-in frame "%6l") (format-in frame "%3l")
          (format-in frame "%12b") (format-in frame (list 6 "%l")))))

;; ... and a name longer than the field is shown in full: the width of
;; `%N<spec>' is a *floor*, not a ceiling. `store_mode_line_noprop'
;; (xdisp.c) copies the whole string and pads with spaces only while the
;; count is below the field width - measured from a terminal Emacs 31,
;; where a 40-column buffer name reaches the mode line complete.
(test-equal "verylongfilename.txt"
  (let ((frame (frame-with "hello\n")))
    (set!text-editor-buffer-name (frame-editor frame)
                                 "verylongfilename.txt")
    (format-in frame "%12b")))

;; A format is a list of constructs, nested as deeply as it likes, and a
;; construct that is a procedure is called for its value: Emacs's `:eval'
;; holds a form because Emacs has an evaluator, and this holds the
;; procedure, which is the same thing without one.
(test-equal '("Untitled|1" "hello" "" "%y")
  (let ((frame (frame-with "hello\n")))
    (list (format-in frame (list "%b" "|" (list "%l")))
          ;; `:eval' is a keyword in Emacs Lisp and self-evaluating; in
          ;; Scheme it is a symbol and has to be quoted
          (format-in frame (list ':eval (lambda () "hello")))
          ;; a symbol is a variable to evaluate, and there is no variable
          ;; registry yet, so it is unbound and yields nothing - which is
          ;; what an unbound variable yields in Emacs too
          (format-in frame 'mode-line-mule-info)
          ;; a construct that is not implemented is printed as it stands
          (format-in frame "%y"))))

;; A DOS-coded buffer shows Emacs's mode-line EOL mnemonic, independently
;; of a Unix-coded buffer displayed in the same frame.
(test-equal '(#t #t #t)
  (let* ((frame (new-frame (allocate-buffer) 24 80))
         (window (selected-window-of frame))
         (dos (allocate-buffer))
         (unix (allocate-buffer)))
    (with-current-buffer dos (insert "dos\n"))
    (with-current-buffer unix (insert "unix\n"))
    ;; The buffer's variable holds a *coding system* now, as in Emacs -
    ;; its eol half is what the mnemonic is drawn from.
    (set-buffer-local-value! dos 'buffer-file-coding-system 'utf-8-dos)
    (set-buffer-local-value! unix 'buffer-file-coding-system 'utf-8-unix)
    (set-window-buffer! window dos)
    (let ((dos-mode (format-in frame (*mode-line-format*))))
      (set-window-buffer! window unix)
      (let ((unix-mode (format-in frame (*mode-line-format*))))
        (list (and (string-search-forward dos-mode "(DOS)" 0 #f) #t)
              (not (string-search-forward unix-mode "(DOS)" 0 #f))
              (and (string-search-forward dos-mode "(DOS)**-" 0 #f) #t))))))

;; The default format is the editor's mode line, and it says the buffer,
;; its own window's position and its modification state.
(test-equal #t
  (let* ((frame (frame-with "hello\nworld\n"))
         (ed (frame-editor frame)))
    (set!text-editor-buffer-name ed "probe.txt")
    (with-current-buffer ed (insert "X"))
    ;; point is where the insert left it, one character in, and `%c'
    ;; counts from zero - so 1, not 0. Column Number mode is on around
    ;; the check so the number is on the line at all.
    (dynamic-wind
     (lambda () (column-number-mode 1))
     (lambda ()
       (string=? "-UUU:**- probe.txt      All (1,1)      (Fundamental)"
                 (format-in frame (*mode-line-format*))))
     (lambda () (column-number-mode -1)))))

;; The `%l' cache is only good while nothing *before the line it names*
;; has changed - a line number counts from `point-min', so an edit above
;; the cached line moves it while an edit below does not. Emacs tests
;; exactly that (`BASE_LINE_NUMBER_VALID_P', xdisp.c:19393) and throws the
;; cache away when it fails. Without the test the mode line quietly shows
;; the wrong line: this failed 160 times out of 400 randomly-edited
;; states before it was added.
(test-equal '("501" "502" "502" "502")
  (let ((frame (frame-with
                (let loop ((i 0) (acc ""))
                  (if (= i 500)
                      acc
                      (loop (+ i 1)
                            (string-append acc "line " (number->string i) "\n")))))))
    (let ((ed (frame-editor frame))
          (w (frame-selected-window frame)))
      (set-point ed (buffer-z ed))
      ;; scroll the window onto point so that the cache is based on a line
      ;; that is *not* the first - otherwise no edit can go above it and
      ;; the test proves nothing
      (scroll-to-cursor! w)
      (let ((before (format-in frame "%l")))
        ;; a line inserted at the very top moves every line below it down
        ;; one, the cached base line included
        (set-point ed (buffer-beg ed))
        (with-current-buffer ed (insert "INSERTED\n"))
        (set-point ed (buffer-z ed))
        (list before
              (format-in frame "%l")
              ;; and again, now that a fresh cache has been made
              (begin (format-in frame "%l") (format-in frame "%l"))
              ;; the answer counted from scratch, which is what the
              ;; cache must never disagree with
              (number->string
               (+ 1 (%count-lines ed (buffer-beg ed)
                                 (buffer-pt ed)))))))))

(test-end "schemacs_ncurses_editor_mode_line_format")

;; display-buffer's popup split uses the same even split as C-x 2 rather
;; than reserving an arbitrary one-third for the new buffer.
(test-equal '((0 12) (12 11))
  (let ((frame (frame-with "alpha\nbeta\n"))
        (popup (allocate-buffer)))
    (parameterize ((*current-frame* frame))
      (display-buffer popup)
      (window-rects frame))))

;; `pop-to-buffer-same-window' shows the buffer in the *selected* window
;; and does not split: "preferably the same one". Its action is Emacs's
;; `display-buffer--same-window-action' (window.el:8166), whose first
;; element is `display-buffer-same-window' - "Display BUFFER in the
;; selected window. ... fails if ALIST has an `inhibit-same-window'
;; element whose value is non-nil" (window.el:8500). Passing a `nil'
;; action function instead fell through to the split policy, so every
;; `find-file' from a minibuffer left two windows with the old buffer
;; above - which is what broke the completion UI's M-<down> test.
(test-equal '(1 "beta")
  (let ((frame (frame-with "alpha\nbeta\n"))
        (other (allocate-buffer)))
    (parameterize ((*current-frame* frame))
      (with-current-buffer other (insert "beta"))
      (pop-to-buffer-same-window other)
      (list (length (window-list frame))
            (with-current-buffer (window-buffer (frame-selected-window frame))
              (buffer-substring-no-properties (point-min) (point-max)))))))

;; ...and `inhibit-same-window' still refuses it, which is the action's
;; own test
(test-equal 2
  (let ((frame (frame-with "alpha\nbeta\n"))
        (other (allocate-buffer)))
    (parameterize ((*current-frame* frame))
      (with-current-buffer other (insert "beta"))
      (display-buffer other (list #f (cons 'inhibit-same-window #t)))
      (length (window-list frame)))))

(test-end "schemacs_ncurses_editor_windows")

;;--------------------------------------------------------------------
;; The final line break
;;
;; GNU Emacs's `require-final-newline': a buffer that does not end in a
;; line break is given one when it is saved, which is what a file buffer
;; gets by default (`mode-require-final-newline' is t and the file modes
;; set the buffer's value from it). The variable's other values add it
;; when the file is visited instead, at both times, or never.

(test-begin "schemacs_ncurses_editor_final_newline")

;; Saving adds the missing line break, to the buffer as well as the file,
;; and leaves the buffer unmodified - Emacs inserts it into the buffer.
(test-equal '("--" "ab\n" "ab\n")
  (let ((result (visit* "/tmp/fe-nl.txt" "ab" (list C-x save-key))))
    (list (car result) (cadddr result) (caddr result))))

;; A file that already ends in one is left alone.
(test-equal '("ab\n" "ab\n")
  (let ((result (visit* "/tmp/fe-nl2.txt" "ab\n" (list C-x save-key))))
    (list (cadddr result) (caddr result))))

;; An empty buffer is left alone: Emacs asks for a non-empty buffer
;; before adding anything.
(test-equal '("" "")
  (let ((result (visit* "/tmp/fe-nl3.txt" "" (list C-x save-key))))
    (list (cadddr result) (caddr result))))

;; A read-only buffer is left alone, and saving it writes what it holds:
;; Emacs does not add a line break to a read-only buffer.
(test-equal '("ab" "ab")
  (let ((result (visit* "/tmp/fe-nl4.txt" "ab" (list C-x C-q C-x save-key))))
    (list (cadddr result) (caddr result))))

;; The variable's other values, as Emacs defines them. **The files are
;; `.bin', so they open in fundamental-mode**: a text file's mode sets
;; the buffer's `require-final-newline' from
;; `mode-require-final-newline' - which is Emacs's rule, and the test
;; below is the one that shows it - and the global value these three set
;; would not be read.
(test-equal '("ab" "ab")
  (parameterize ((*require-final-newline* #f))
    (let ((result (visit* "/tmp/fe-nl5.bin" "ab" (list C-x save-key))))
      (list (cadddr result) (caddr result)))))

(test-equal '("ab\n" "ab")
  (parameterize ((*require-final-newline* 'visit))
    (let ((result (visit* "/tmp/fe-nl6.bin" "ab" (list))))
      (list (cadddr result) (caddr result)))))

(test-equal '("ab\n" "ab\n")
  (parameterize ((*require-final-newline* 'visit-save))
    (let ((result (visit* "/tmp/fe-nl7.bin" "ab" (list C-x save-key))))
      (list (cadddr result) (caddr result)))))

;; ... and a text file's mode is what speaks there, so the *global* value
;; is not consulted at all. Measured on Emacs 31.1: visiting a `.txt'
;; holding "ab" with `require-final-newline' nil and saving gives "ab\n".
(test-equal '("ab\n" "ab\n")
  (parameterize ((*require-final-newline* #f))
    (let ((result (visit* "/tmp/fe-nl9.txt" "ab" (list C-x save-key))))
      (list (cadddr result) (caddr result)))))

;; A file whose line breaks are CRLF keeps them: the buffer holds the
;; line break as a newline and saving writes it back in the file's own
;; convention, so the newly added one is a CRLF too.
(test-equal '("ab\ncd\n" "ab\r\ncd\r\n")
  (let ((result (visit* "/tmp/fe-nl8.txt" "ab\r\ncd" (list C-x save-key))))
    (list (cadddr result) (caddr result))))

;; The visit-time rule is `after-find-file''s, and it works on the
;; buffer: the mode has already been set, and it is the mode that gives
;; `require-final-newline' its buffer-local value. The rule is asked of
;; three texts and of a file that cannot be written.
(define (nl-visit text local read-only?)
  (let ((b (get-buffer-create "*final-newline-test*")))
    (with-current-buffer b
      (erase-buffer)
      (insert text)
      (set-buffer-local-value! b 'require-final-newline local)
      (ensure-final-newline-on-visit read-only?)
      (buffer-string))))

(test-equal (list "ab\n" "ab\n" "ab" "ab")
  (parameterize ((*require-final-newline* #f))
    (list (nl-visit "ab" 'visit #f)
          (nl-visit "ab" 'visit-save #f)
          (nl-visit "ab" 'visit #t)
          ;; ... and with a value that adds at saving rather than
          ;; visiting, the text is left alone
          (nl-visit "ab" #t #f))))


;;--------------------------------------------------------------------
;; Buffers by name: `(schemacs buffer)', which the file commands
;; now go through

(test-begin "schemacs_ncurses_editor_buffers")

;; Visiting a file that is already visited uses the buffer that is already
;; showing it, rather than making a second one: GNU Emacs's
;; `find-file-noselect' answers with the buffer visiting the file, which
;; is what makes two visits one buffer and not two.
(test-equal '(#t 1)
  (parameterize ((*buffer-list* '()))
    (call-with-output-file "/tmp/fe-revisit.txt"
      (lambda (port) (display "once\n" port)))
    (let ((first (find-file-noselect "/tmp/fe-revisit.txt")))
      (let ((second (find-file-noselect "/tmp/fe-revisit.txt")))
        (list (eq? first second) (length (buffer-list)))))))

;; ... and the buffer keeps the name it was given when it was made, which
;; is the file without its directory.
(test-equal "fe-revisit.txt"
  (parameterize ((*buffer-list* '()))
    (let ((ed (find-file-noselect "/tmp/fe-revisit.txt")))
      (buffer-name ed))))

;; C-x k kills the buffer, and the window is given another one rather than
;; left showing a buffer that is gone. The replacement is `other-buffer',
;; which makes `*scratch*' when there is nothing else to show.
;;
;; **C-x k prompts first** - GNU Emacs's interactive spec is
;; `"bKill buffer: "' (`buffer.c:1890'), so the key puts up
;; `Kill buffer (default fe-kill.txt): ' and RET takes the default. The
;; echo area is *empty* afterwards: measured in Emacs 31.1,
;; `(current-message)' is nil after `(kill-buffer "zz")'.
;;
;; `with-file-buffer' answers with the status line and the file's contents,
;; not with the frame - it runs its thunk on the frame - so what the test
;; wants afterwards is captured inside the thunk.
(test-equal '("*scratch*" ("*scratch*") "")
  (let ((shown #f) (names #f) (message #f))
    (with-file-buffer "/tmp/fe-kill.txt" "text\n"
      (lambda (frame)
        ;; `C-x k' prompts (`"bKill buffer: "'), and the RET the *nested*
        ;; read takes is scripted on the display: `type' dispatches one
        ;; event and waits for it to finish, so a key the prompt reads
        ;; cannot be sent from here (this is what the test display's
        ;; script is for).
        (set! (test-display-script *test-display*) (list #\return))
        (type frame C-x #\k)
        (set! shown (buffer-name (frame-editor frame)))
        ;; **The echo buffer is in the buffer list**, as Emacs's
        ;; ` *Echo Area 0*` is - a frame makes one. Its leading space is
        ;; what marks it internal (and what `list-buffers` skips), so
        ;; the test looks at the buffers a user would see.
        (set! names (filter (lambda (n) (not (char=? #\space (string-ref n 0))))
                            (map buffer-name (buffer-list))))
        (set! message (frame-message frame))))
    (list shown names message)))

;; `kill-buffer' takes a buffer *or its name* - Emacs's `"bKill buffer: "'
;; is `callint.c''s `b', "name of existing buffer" - and answers `t' when
;; it killed one and nil when a query function refused (measured in Emacs
;; 31.1: `(let ((kill-buffer-query-functions (list (lambda () nil))))
;; (kill-buffer "qq"))' is nil, and `(kill-buffer "zz")' is t).
(test-equal '(#t #t #f)
  (let ((ed (allocate-buffer)))
    (parameterize ((*current-frame* (test-frame ed))
                   (*echo-area-buffer* #f)
                   (*buffer-list* '())
                   (*current-buffer* ed)
                   (*kill-buffer-query-functions* '()))
      (get-buffer-create "fe-named.txt")
      (list (kill-buffer "fe-named.txt")        ; by name
            (not (bufferp (get-buffer "fe-named.txt")))
            ;; a query function says no, and the answer is nil
            (parameterize ((*kill-buffer-query-functions*
                            (list (lambda () #f))))
              (kill-buffer (get-buffer-create "fe-refused.txt")))))))

;; ... and a name that is not a buffer at all signals, as Emacs's
;; `nsberror' does: `(kill-buffer "nothing")' is "No buffer named nothing"
;; rather than nil. The *key* cannot reach this, because `read-buffer' is
;; asked with REQUIRE-MATCH, so the prompt refuses the name first.
;; The message is checked in the shape `error' gives it - a format
;; template and its irritants - because that is how every message in the
;; tree is raised; `error-message-string' is Emacs's and does not exist
;; here.
(test-equal (list #t "No buffer named ~a" (list "no-such-buffer"))
  (parameterize ((*buffer-list* '())
                 (*current-buffer* #f))
    (guard (e (#t (list #t
                        (error-object-message e)
                        (error-object-irritants e))))
      (kill-buffer "no-such-buffer")
      (list #f #f #f))))

;; A modified buffer is asked about first, and `n' leaves it alone: the
;; window still shows it and it is still in the list.
(test-equal '("fe-kill2.txt" #t)
  (let ((shown #f) (still #f))
    (with-file-buffer "/tmp/fe-kill2.txt" "text\n"
      (lambda (frame)
        (with-current-buffer (frame-editor frame) (insert "edited"))
        ;; `C-x k', RET for the buffer name, then `n' and RET to the
        ;; modified-file question - which is asked *after* the name, as
        ;; `Fkill_buffer' asks it. All three of those keys are read inside
        ;; the command, so they are scripted.
        (set! (test-display-script *test-display*)
              (list #\return #\n #\return))
        (type frame C-x #\k)
        (set! shown (buffer-name (frame-editor frame)))
        (set! still (and (get-buffer "fe-kill2.txt") #t))))
    (list shown still)))


;;--------------------------------------------------------------------
;; A buffer's own keymap
;;
;; The lookup searches the current buffer's keymap before the global one,
;; which is what GNU Emacs's `read_key_sequence' does with
;; `current-local-map'. It is what gives a buffer like `*Completions*' or
;; a buffer list its own keys, and until it was wired the keymap slot was
;; stored and never consulted.

(test-begin "schemacs_ncurses_editor_buffer_keymap")

;; `M-z` is bound in no map here, so what happens to it says which keymaps
;; the lookup searched: bound in the buffer's own map, the command runs;
;; with no buffer map, the key is undefined and the echo area says so.
;;
;; It is `M-z` rather than something easier to type because the key has to
;; be one *neither* editor wants: C-z belongs to job control - GNU Emacs
;; binds it to `suspend-frame', which raises SIGTSTP itself - and C-c is
;; the mode-map prefix. `M-z` is `zap-to-char` in Emacs and nothing here,
;; and this test is about this editor's lookup, not about Emacs's map.
(define (press-m-z local?)
  ;; Every step is inside the `parameterize', the buffer included: a
  ;; `get-buffer-create' in the `let*' above it would run with the real
  ;; buffer list, find the buffer the previous call made, and inherit the
  ;; keymap it left on it.
  (let ((ed (allocate-buffer)))
    (parameterize ((*current-frame* (test-frame ed))
                   (*echo-area-buffer* #f)
                   (*buffer-list* '())
                   ;; #f: the buffer is made below, and the frame's
                   ;; notion is the window's buffer, which the
                   ;; `set-window-buffer!' below sets to it
                   (*current-buffer* #f)
                   (*current-keymap* #f)
                   (*search-pattern* #f)
                   (*search-case-fold?* #t)
                   (*kill-ring* '())
                   (*kill-ring-yank-pointer* '())
                   (*this-command* #f)
                   (*last-command* #f)
                   (*pending-undo-list* #f))
     (let ((frame (*current-frame*))
           (buffer (get-buffer-create "*own-keys*")))
      (set-window-buffer! (frame-selected-window frame) buffer)
      (when local?
        (let ((map (km:keymap '*own-keys*)))
          (km:define-key map (kbd "M-z") read-only-mode)
          (set!buffer-local-keymap buffer map)))
      ;; **A key is an *event*** - an integer carrying its modifier bits,
      ;; or a symbol - which is what `read-key-event' answers with and
      ;; what Emacs's `define-key' takes. `(kbd "M-z")' is the *key
      ;; sequence* and `(vector-ref (kbd "M-z") 0)' the one event, which
      ;; is what the binding above is made from too. Writing the binding
      ;; as a list of a modifier symbol and a character made it *two*
      ;; keys - a prefix `meta` with a `z` under it - so the lookup found
      ;; a prefix where it wanted a command and the dispatch waited for a
      ;; second key for ever.
      (dispatch-key-event frame (vector-ref (kbd "M-z") 0))
      (list (buffer-read-only? buffer)
            (frame-message frame))))))

(test-equal '(#t "Read-Only mode enabled in current buffer")
  (press-m-z #t))

;; M-z is zap-to-char now (simple.el:6739), so the undefined-key
;; question is asked of a key nothing binds: M-Z.
(define (press-m-Z)
  ;; press-m-z's harness, with the local rebinding left out.
  (let ((ed (allocate-buffer)))
    (parameterize ((*current-frame* (test-frame ed))
                   (*echo-area-buffer* #f)
                   (*buffer-list* '())
                   (*current-buffer* #f)
                   (*current-keymap* #f)
                   (*search-pattern* #f)
                   (*search-case-fold?* #t)
                   (*kill-ring* '())
                   (*kill-ring-yank-pointer* '())
                   (*this-command* #f)
                   (*last-command* #f)
                   (*pending-undo-list* #f))
      (let* ((buffer (get-buffer-create "*m-z*"))
             (frame (*current-frame*)))
        (set-window-buffer! (frame-selected-window frame) buffer)
        (*current-buffer* buffer)
        ;; The *event* for `M-Z', which is the symbol - a key that is not
        ;; a character. (Measured: `(event-convert-list '(meta ?Z))' is
        ;; `M-Z' in Emacs, and `(kbd "M-Z")' is a different key.)
        (dispatch-key-event frame 'M-Z)
        (list (buffer-read-only? buffer)
              (frame-message frame))))))

;; The message is GNU Emacs's `undefined' command's (`subr.el:1297'):
;; `(message "%s is undefined" (key-description ...))'. Measured in
;; Emacs 31.1, `(format "%s is undefined" (key-description (vector 'M-Z)))'
;; is `<M-Z> is undefined' - the angle brackets are the C's own rule for
;; a symbol whose name is too short to hold a modifier prefix.
(test-equal '(#f "<M-Z> is undefined")
  (press-m-Z))

(test-end "schemacs_ncurses_editor_buffer_keymap")


;;--------------------------------------------------------------------
;; The Buffer Menu: `(schemacs editor buffer-menu)', which is buff-menu.el

(test-begin "schemacs_ncurses_editor_buffer_menu")

(define (with-buffer-menu extra thunk)
  ;; A frame showing "shown.txt", with the buffers in EXTRA made - each
  ;; (NAME READ-ONLY MODIFIED) - and the buffer list made from that
  ;; frame. THUNK is given the list buffer's text.
  ;;--------------------------------------------------------------
  ;; **The marks are in the list buffer's text**, so a test that wants a
  ;; clean slate has to start from a fresh list buffer: the old
  ;; `(*Buffer-menu-marks* '())' binding cleared an alist that no longer
  ;; exists, and a reused `*Buffer List*' would carry the `>' tags of the
  ;; test before it - which is Emacs's own behaviour, the refresh
  ;; rebuilding the C column from the text it finds.
  (parameterize ((*buffer-list* '())
                 (*current-buffer* #f)
                 (*kill-buffer-query-functions* '()))
    (when (get-buffer "*Buffer List*")
      (kill-buffer (get-buffer "*Buffer List*")))
    (let* ((ed (get-buffer-create "shown.txt"))
           (frame (test-frame ed)))
      (parameterize ((*current-frame* frame) (*echo-area-buffer* #f))
        (set-window-buffer! (frame-selected-window frame) ed)
        (for-each (lambda (spec)
                    (let ((buffer (get-buffer-create (car spec))))
                      (when (cadr spec) (set!buffer-read-only buffer #t))
                      (when (caddr spec) (with-current-buffer buffer (insert "x")))))
                  extra)
        (thunk (with-current-buffer (list-buffers-noselect) (buffer-substring-no-properties (point-min) (point-max))))))))

(define (buffer-menu--mark! buffer char)
  ;; Put CHAR in the C column of BUFFER's line. The marks are *text* now,
  ;; so this is what a command does - find the line, set the column - and
  ;; there is no redraw: a redraw rebuilds the column from the `>' tags in
  ;; the text and would take this one off again, which is exactly what
  ;; Emacs does.
  ;;--------------------------------------------------------------
  (with-current-buffer (get-buffer "*Buffer List*")
    (Buffer-menu-beginning)
    (let loop ()
      (unless (eobp)
        (when (eq? (tabulated-list-get-id (current-buffer)) buffer)
          (tabulated-list-set-col (current-buffer) 0 (string char) #t))
        (forward-line 1)
        (loop)))))

(define (mentions? text what)
  (and (string-contains text what) #t))

;; The list has the column titles and a row for each buffer, and the C
;; column marks the buffer the list was made from with `.` - what GNU
;; Emacs's `list-buffers--refresh' does with its `old-buffer' argument.
(test-equal '(#t #t #t)
  (with-buffer-menu '()
    (lambda (text)
      (list (mentions? text "CRM Buffer")
            (mentions? text "shown.txt")
            (mentions? text ".   shown.txt")))))

;; A buffer whose name starts with a space is not listed - those are the
;; internal ones - and neither is the list buffer itself.
(test-equal '(#f #f)
  (with-buffer-menu (list (list " *internal*" #f #f))
    (lambda (text)
      (list (mentions? text "internal")
            (mentions? text "Buffer List")))))

;; The R and M columns: `%' for a buffer that is read-only and `*' for one
;; that has been changed.
(test-equal '(#t #t)
  (with-buffer-menu (list (list "ro.txt" #t #f) (list "mod.txt" #f #t))
    (lambda (text)
      ;; the three columns are one character each, so the R column is a
      ;; single space after the C column and the name follows the M column
      ;; directly
      (list (mentions? text "%  ro.txt")
            (mentions? text "* mod.txt")))))

;; Marking a buffer for deletion and then executing the marks kills it,
;; and the row shows the `D' mark while it is marked.
(test-equal '(#t #f)
  (with-buffer-menu (list (list "doomed.txt" #f #f))
    (lambda (text)
      ;; the commands act on the current buffer, which is the list while
      ;; the user is in it - the same buffer point is in
      (*current-buffer* (get-buffer "*Buffer List*"))
      (buffer-menu--mark! (get-buffer "doomed.txt") *Buffer-menu-del-char*)
      (let ((marked (with-current-buffer (get-buffer "*Buffer List*") (buffer-substring-no-properties (point-min) (point-max)))))
        (Buffer-menu-execute)
        (list (mentions? marked "D   doomed.txt")
              (get-buffer "doomed.txt"))))))

;; The keys of the list, sent the way a terminal sends them. Every test
;; above reaches the commands directly or through their marks, so none of
;; them ever asked which buffer a line is - and `Buffer-menu-buffer', the
;; one function that answers that, called a helper that had gone missing.
;; A key pressed in the list is what reaches it.
(define (with-buffer-menu-keys extra thunk)
  ;; A frame showing the buffer list, with the list buffer current so
  ;; that its own keymap is the one keys are looked up in. THUNK is given
  ;; the list buffer - named for the menu it is - and a procedure that
  ;; sends one key event.
  ;;
  ;; The buffers in EXTRA are made in order, and a buffer goes to the
  ;; front of the buffer list when it is made, so the list shows them in
  ;; the reverse of that order: after "shown.txt", the last of EXTRA is
  ;; the first line.
  ;;--------------------------------------------------------------
  ;; **The marks are in the list buffer's text**, so a test that wants a
  ;; clean slate has to start from a fresh list buffer: the old
  ;; `(*Buffer-menu-marks* '())' binding cleared an alist that no longer
  ;; exists, and a reused `*Buffer List*' would carry the `>' tags of the
  ;; test before it - which is Emacs's own behaviour, the refresh
  ;; rebuilding the C column from the text it finds.
  (parameterize ((*buffer-list* '())
                 (*current-buffer* #f)
                 (*kill-buffer-query-functions* '()))
    (when (get-buffer "*Buffer List*")
      (kill-buffer (get-buffer "*Buffer List*")))
    (let* ((ed (get-buffer-create "shown.txt"))
           (frame (test-frame ed)))
      (parameterize ((*current-frame* frame) (*echo-area-buffer* #f))
        (set-window-buffer! (frame-selected-window frame) ed)
        (for-each (lambda (spec)
                    (let ((buffer (get-buffer-create (car spec))))
                      (when (cadr spec) (set!buffer-read-only buffer #t))
                      (when (caddr spec) (with-current-buffer buffer (insert "x")))))
                  extra)
        (let ((list (list-buffers-noselect)))
          (set-window-buffer! (frame-selected-window frame) list)
          (*current-buffer* list)
          (thunk list (lambda (ev) (dispatch-input-event frame ev))))))))

;; Point starts on the first buffer's line, not on the titles' - which is
;; what `Buffer-menu-beginning' is for - and `n' walks down a line at a
;; time. With two buffers made after "shown.txt", the list is b.txt,
;; a.txt, shown.txt.
(test-equal '("b.txt" "a.txt" "shown.txt")
  (with-buffer-menu-keys (list (list "a.txt" #f #f) (list "b.txt" #f #f))
    (lambda (menu-buffer press!)
      (list (buffer-name (Buffer-menu-buffer))
            (begin (press! #\n) (buffer-name (Buffer-menu-buffer)))
            (begin (press! #\n) (buffer-name (Buffer-menu-buffer)))))))

;; Off the entries - on the titles' line - there is no buffer, as in
;; Emacs, where the line has no `tabulated-list-id'.
(test-equal #f
  (with-buffer-menu-keys '()
    (lambda (menu-buffer press!)
      (press! #\p)
      (Buffer-menu-buffer))))

;; `m' marks the buffer on the line and steps down, so pressing it twice
;; marks the first two lines.
(test-equal
  (string-append
   "CRM Buffer                 Size Mode             File\n"
   ">   b.txt                     0 Fundamental      \n"
   ">   a.txt                     0 Fundamental      \n"
   ".   shown.txt                 0 Fundamental      \n")
  (with-buffer-menu-keys (list (list "a.txt" #f #f) (list "b.txt" #f #f))
    (lambda (menu-buffer press!)
      (press! #\m)
      (press! #\m)
      (with-current-buffer menu-buffer (buffer-substring-no-properties (point-min) (point-max))))))

;; `%' toggles the read-only flag of the buffer on the line, and the R
;; column says which way it went.
(test-equal '(#t #t)
  (with-buffer-menu-keys (list (list "a.txt" #f #f) (list "b.txt" #f #f))
    (lambda (menu-buffer press!)
      (press! #\%)
      (list (buffer-read-only? (get-buffer "b.txt"))
            (mentions? (with-current-buffer menu-buffer (buffer-substring-no-properties (point-min) (point-max))) "%  b.txt")))))

;; `s' marks a buffer for saving and `x' saves it, which is what GNU
;; Emacs's `Buffer-menu-execute' does with `(with-current-buffer buffer
;; (save-buffer))'. Saving writes *that buffer's* file - not the file of
;; whatever buffer happens to be current - which is the thing a frame
;; argument got wrong: the frame is whichever window the user is in, and
;; the buffer to save is the one the line names.
(test-equal
  (list "saved\noriginal\n"
        (string-append
         "CRM Buffer                 Size Mode             File\n"
         ;; the log the save wrote: `message_dolog` made the buffer, so
         ;; the list holds its line - as Emacs's list holds one for the
         ;; `*Messages*' its `normal-top-level' makes. Read-only (`%')
         ;; and modified (`*'), the two flags `special-mode' and the
         ;; insert give it.
         " %* *Messages*               23 Fundamental      \n"
         ".   bm-save.txt              15 Fundamental      /tmp/bm-save.txt\n"))
  ;; **The marks are in the list buffer's text**, so a test that wants a
  ;; clean slate has to start from a fresh list buffer: the old
  ;; `(*Buffer-menu-marks* '())' binding cleared an alist that no longer
  ;; exists, and a reused `*Buffer List*' would carry the `>' tags of the
  ;; test before it - which is Emacs's own behaviour, the refresh
  ;; rebuilding the C column from the text it finds.
  (parameterize ((*buffer-list* '())
                 (*current-buffer* #f)
                 (*kill-buffer-query-functions* '()))
    (when (get-buffer "*Buffer List*")
      (kill-buffer (get-buffer "*Buffer List*")))
    ;; **The save says "Wrote ..." now, and a message is logged** - the
    ;; log is `message_dolog`, which creates `*Messages*` if it is not
    ;; there, and a new buffer joins the buffer list. So the list holds a
    ;; line for it, exactly as Emacs's does (Emacs makes `*Messages*' in
    ;; `normal-top-level', before anything else). Killing it first makes
    ;; the line deterministic: this save is what creates it, and what it
    ;; holds is this one message.
    (when (get-buffer "*Messages*")
      (kill-buffer (get-buffer "*Messages*")))
    (call-with-output-file "/tmp/bm-save.txt"
      (lambda (port) (display "original\n" port)))
    (let* ((ed (find-file-noselect "/tmp/bm-save.txt"))
           ;; the list is made from this buffer, so its line is marked `.`
           (frame (test-frame ed)))
      (parameterize ((*current-frame* frame) (*echo-area-buffer* #f))
        (set-window-buffer! (frame-selected-window frame) ed)
        (*current-buffer* ed)
        (with-current-buffer ed (insert "saved\n"))
        ;; now into the list, which becomes the current buffer - so if
        ;; `x' saved "the current buffer" it would save the list
        (set-window-buffer! (frame-selected-window frame)
                           (list-buffers-noselect))
        (*current-buffer* (get-buffer "*Buffer List*"))
        ;; `s' marks the buffer on this line for saving, `x' does it
        (dispatch-input-event frame #\s)
        (dispatch-input-event frame #\x)
        (list (call-with-input-file "/tmp/bm-save.txt"
                (lambda (port)
                  (let loop ((acc '()))
                    (let ((c (read-char port)))
                      (if (eof-object? c)
                          (list->string (reverse acc))
                          (loop (cons c acc)))))))
              (with-current-buffer (get-buffer "*Buffer List*") (buffer-substring-no-properties (point-min) (point-max))))))))

;; RET shows the buffer on the line in the selected window, replacing the
;; list. The key arrives as the byte 13 a terminal sends, which is why it
;; is bound as C-m.
(test-equal '("a.txt" #f)
  (with-buffer-menu-keys (list (list "a.txt" #f #f) (list "b.txt" #f #f))
    (lambda (menu-buffer press!)
      (press! #\n)
      (press! #\return)
      (list (buffer-name (window-buffer (frame-selected-window
                                         (*current-frame*))))
            ;; the list is off the frame's window, so nothing shows it
            (get-buffer-window (get-buffer "*Buffer List*"))))))

;;--------------------------------------------------------------------
;; The File column is `abbreviate-file-name`'d
;;
;; `Buffer-menu--pretty-file-name' (`buff-menu.el:890') shortens the file
;; a buffer visits - `~' for the home directory - and falls back to the
;; buffer's `list-buffers-directory', which is how a Dired buffer has
;; anything to show there at all. Emacs 31.1 gives the three answers
;; below for the same three buffers.

(test-equal '(#t #t #t #f)
  ;; **The marks are in the list buffer's text**, so a test that wants a
  ;; clean slate has to start from a fresh list buffer: the old
  ;; `(*Buffer-menu-marks* '())' binding cleared an alist that no longer
  ;; exists, and a reused `*Buffer List*' would carry the `>' tags of the
  ;; test before it - which is Emacs's own behaviour, the refresh
  ;; rebuilding the C column from the text it finds.
  (parameterize ((*buffer-list* '())
                 (*current-buffer* #f)
                 (*kill-buffer-query-functions* '()))
    (when (get-buffer "*Buffer List*")
      (kill-buffer (get-buffer "*Buffer List*")))
    (let* ((ed (get-buffer-create "shown.txt"))
           (frame (test-frame ed)))
      (parameterize ((*current-frame* frame) (*echo-area-buffer* #f))
        (set-window-buffer! (frame-selected-window frame) ed)
        ;; one under the home directory, one under /tmp
        (set!text-editor-file-name
         (get-buffer-create "home.txt") (expand-file-name "~/x.txt"))
        (set!text-editor-file-name
         (get-buffer-create "tmp.txt") "/tmp/y.txt")
        ;; and one that visits nothing but is *about* a directory, as a
        ;; Dired buffer is
        (set-buffer-local-value! (get-buffer-create "dir")
                                 'list-buffers-directory
                                 (expand-file-name "~/GITE/schemacs"))
        (let ((text (with-current-buffer (list-buffers-noselect) (buffer-substring-no-properties (point-min) (point-max)))))
          (list (mentions? text "~/x.txt")
                (mentions? text "/tmp/y.txt")
                (mentions? text "~/GITE/schemacs")
                ;; the un-abbreviated form is not there
                (mentions? text (expand-file-name "~/x.txt"))))))))

(test-end "schemacs_ncurses_editor_buffer_menu")


(test-end "schemacs_ncurses_editor_buffers")

(test-end "schemacs_ncurses_editor_final_newline")

;;--------------------------------------------------------------------
;; Commands run inside the minibuffer
;;
;; The minibuffer *is* the current buffer while it is being read, so the
;; ordinary editing commands act on it with no code of their own - and
;; nothing else in this file checks that, because they all reach the
;; minibuffer's API directly rather than through the command dispatcher.
;;
;; That gap hid a real bug: `current-editor' was moved to another library
;; while it still referenced a minibuffer accessor, so every command
;; errored *while the minibuffer was active* - and the command loop
;; swallows such an error into the echo area, where the prompt is drawn
;; over it. The symptom was typed text landing in the buffer behind the
;; prompt. Asserting the echo message is empty is what makes it visible.

(test-begin "schemacs_ncurses_editor_minibuffer_dispatch")

(define (with-real-prompt prompt initial evs)
  ;; `with-minibuffer`, but with the prompt **in the buffer**, as
  ;; `read_minibuf` puts it (`minibuf.c:858`) - the `field' property and
  ;; all. `with-minibuffer` above predates that and fabricates a buffer
  ;; holding only the input, which is why it cannot see the field motion
  ;; these tests are about.
  ;;--------------------------------------------------------------
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed))
         (mb-ed (allocate-buffer))
         (mb (make<minibuffer> mb-ed prompt minibuffer-local-map
                              #f minibuffer-history 0 #f)))
    (with-current-buffer ed (insert "abc"))
    (set-point ed (buffer-beg ed))
    (with-current-buffer mb-ed
      (let ((beg (buffer-beg mb-ed)))
        (insert prompt)
        (put-text-property beg (buffer-z mb-ed) 'front-sticky #t mb-ed)
        (put-text-property beg (buffer-z mb-ed) 'rear-nonsticky #t mb-ed)
        (put-text-property beg (buffer-z mb-ed) 'field #t mb-ed))
      (when initial (insert initial)))
    (set-point mb-ed (buffer-z mb-ed))
    (parameterize ((*current-frame* frame)
                   (*minibuffer* mb)
                   (*echo-area-buffer* mb-ed)
                   (*current-buffer* #f))
      (set-buffer mb-ed)
      (set!buffer-local-keymap mb-ed minibuffer-local-map)
      (for-each (lambda (ev) (dispatch-input-event frame ev)) evs)
      (list (minibuffer-contents-no-properties)
            (with-current-buffer ed
              (buffer-substring-no-properties (point-min) (point-max)))
            (frame-message frame)))))

(define (with-minibuffer prompt initial evs)
  ;; Run EVS with a minibuffer active over a buffer holding "abc", and
  ;; return (minibuffer-contents buffer-contents echo-message).
  ;;--------------------------------------------------------------
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed))
         (mb-ed (allocate-buffer))
         (mb (make<minibuffer> mb-ed prompt minibuffer-local-map
                              #f minibuffer-history 0 #f)))
    (with-current-buffer ed (insert "abc"))
    (set-point ed (buffer-beg ed))
    (when initial (with-current-buffer mb-ed (insert initial)))
    (set-point mb-ed (- (buffer-z mb-ed) (buffer-beg mb-ed)))
    (parameterize ((*current-frame* frame)
                   (*minibuffer* mb)
                   (*echo-area-buffer* mb-ed)
                   ;; What `read_minibuf' does with the current buffer:
                   ;; `record_unwind_current_buffer' and then the
                   ;; minibuffer's. Without it this test inherits whatever
                   ;; buffer the last one left current - a command that
                   ;; switches buffers makes it current now, as Emacs's
                   ;; `select-window' does - and the typing goes there
                   ;; instead of into the prompt.
                   (*current-buffer* #f)
                   (*search-pattern* #f)
                   (*search-case-fold?* #t)
                   (*kill-ring* '())
                   (*kill-ring-yank-pointer* '())
                   (*this-command* #f)
                   (*last-command* #f)
                   (*pending-undo-list* #f))
      ;; What `read-minibuffer-1' does with the current buffer and the
      ;; map: `Fset_buffer (minibuffer)' and `bset_keymap
      ;; (current_buffer, map)' (`minibuf.c:794', `:906'). The map is the
      ;; *buffer's*, not a parameter, so a click into another window
      ;; makes that window's map live.
      (set-buffer mb-ed)
      (set!buffer-local-keymap mb-ed minibuffer-local-map)
      (for-each (lambda (ev) (dispatch-input-event frame ev)) evs)
      (list (with-current-buffer mb-ed (buffer-substring-no-properties (point-min) (point-max)))
            (with-current-buffer ed (buffer-substring-no-properties (point-min) (point-max)))
            (frame-message frame)))))

;; Typing goes into the prompt, the buffer behind it is untouched, and
;; nothing errored.
(test-equal '("xyz" "abc" "")
  (with-minibuffer "Find file: " #f (list #\x #\y #\z)))

;; The line commands act on the prompt: C-a, type, C-e, C-b, C-d.
(test-equal '("bax" "abc" "")
  (with-minibuffer "" "axc" (list C-a #\b C-e C-b C-d)))

;; C-k kills to the end of the prompt's line, not the buffer's: with
;; point after the first character of "axc", "a" is what is left.
(test-equal '("a" "abc" "")
  (with-minibuffer "" "axc" (list C-a C-f C-k)))

;; The buffer's own contents survive a whole session in the prompt.
(test-equal "abc"
  (let ((result (with-minibuffer "> " #f (list #\a C-e C-a (integer->char 11)))))
    (list-ref result 1)))

;;--------------------------------------------------------------------
;; The prompt is a *field*, and motion stops at its edge
;;
;; `read_minibuf` puts the prompt in the buffer with the `field',
;; `front-sticky' and `rear-nonsticky' properties (`minibuf.c:858'), and
;; `line-beginning-position`/`line-end-position` hand their answers to
;; `constrain-to-field` (`editfns.c:717`, `:772`). That is what makes
;; `C-a` in a prompt land after the prompt instead of at the start of the
;; line - which is the start of the prompt, where `C-k` then kills it.
;; Measured on Emacs 31.1: `C-a` on "Find file: axc" leaves point at the
;; 'a', and `C-k` clears "axc" and nothing else.
;;--------------------------------------------------------------------

(test-begin "schemacs_ncurses_editor_minibuffer_fields")

;; C-a goes to the end of the prompt, and typing there inserts after it.
(test-equal '("axc" "abc" "")
  (with-real-prompt "Find file: " "axc" (list C-a)))

;; ...and C-k from there clears what was typed and leaves the prompt.
(test-equal '("" "abc" "")
  (with-real-prompt "Find file: " "axc" (list C-a C-k)))

;; C-e is the end of the input, not the end of the line, and C-b steps
;; back into the input rather than over the prompt.
(test-equal '("aXc" "abc" "")
  (with-real-prompt "Find file: " "ac" (list C-e C-b #\X)))

(test-end "schemacs_ncurses_editor_minibuffer_fields")

(test-end "schemacs_ncurses_editor_minibuffer_dispatch")

;;--------------------------------------------------------------------
;; Messages, the completions window, and the selection in it
;;
;; Six things GNU Emacs does that this editor did not, all of them
;; things a user sees rather than things a function returns - which is
;; why the pty battery covers them too. What is here is the part that
;; can be asserted without a terminal.

(test-begin "schemacs_ncurses_editor_completion_ui")

(define (message-frame)
  (test-frame (allocate-buffer)))

(define (prompt-frame)
  ;; A frame with a minibuffer being read, for the tests of what the
  ;; *prompt* puts in the echo area: `minibuffer-message` puts it in an overlay at the end of the
  ;; prompt's buffer (`minibuffer.el:848`), because the echo area's row is
  ;; showing the answer being typed. `message-overlay-text` reads it back,
  ;; which is what the renderer draws.
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed))
         (mb-ed (allocate-buffer)))
    (with-current-buffer mb-ed
      (insert "Find file: ")
      (let ((beg (buffer-beg mb-ed)) (end (buffer-z mb-ed)))
        (put-text-property beg end 'field #t mb-ed)))
    (let ((mb (make<minibuffer> mb-ed "Find file: " minibuffer-local-map
                               #f minibuffer-history 0 #f)))
      (set-window-buffer! (frame-minibuffer-window frame) mb-ed)
      (list frame mb))))

(define (message-overlay-text frame)
  ;; The `after-string` of the overlay `minibuffer-message` put at the end
  ;; of the prompt's buffer - `(point-max)` and nothing else, which is
  ;; what `minibuffer--message-overlay-pos` answers with no
  ;; `minibuffer-message` text property in the buffer. The prompt's
  ;; buffer is the one the frame's minibuffer window is showing
  ;; (`set-minibuffer-message` asks the same question).
  ;;
  ;; `overlays-in` and not `overlays-at`: Emacs's `overlays-at` leaves
  ;; out a zero-length overlay at the position ("Zero-length overlays
  ;; that start and stop at POS are not included in the return value",
  ;; `buffer.c:3910`), and this overlay is empty by construction.
  (let ((ed (window-buffer (frame-minibuffer-window frame))))
    (with-current-buffer ed
      (let loop ((ovs (overlays-in (- (point-max) 1) (point-max))))
        (cond ((null? ovs) #f)
              ((overlay-get (car ovs) 'after-string)
               (overlay-get (car ovs) 'after-string))
              (else (loop (cdr ovs))))))))

;; A message shown while the minibuffer is being read is enclosed in
;; `[...]' with a space in front, which is how Emacs marks it as the
;; editor talking rather than as part of the answer.
(test-equal " [No match]"
  (let* ((fm (prompt-frame)) (frame (car fm)))
    (parameterize ((*current-frame* frame) (*minibuffer* (cadr fm)))
      (minibuffer-message "No match")
      (message-overlay-text frame))))

;; ...and a message that is already written that way is not enclosed
;; twice: Emacs tests it with the regexp "\\` *\\[.+\\]\\'". Leading
;; and trailing spaces count, so " x " is not already enclosed and
;; becomes " [ x ]".
(test-equal '(" [No match]" " [ x ]")
  (let* ((fm (prompt-frame)) (frame (car fm)))
    (parameterize ((*current-frame* frame) (*minibuffer* (cadr fm)))
      (list (begin (minibuffer-message " [No match]")
                   (message-overlay-text frame))
            (begin (minibuffer-message " x ")
                   (message-overlay-text frame))))))

;; A message shown with `minibuffer-message' gets a timeout; one put
;; there plainly - by the command loop clearing the echo area, or by an
;; error report - gets none, and setting either takes the other's away.
;; Otherwise a message that was meant to stay would inherit the timeout
;; of the one before it and vanish early.
;;
;; The timeout is a *timer* and not a time, which is GNU Emacs's shape:
;; `minibuffer-message' arms `minibuffer-message-timer' with `run-at-time'
;; (minibuffer.el:861) and clearing the message cancels it
;; (`clear-minibuffer-message', :1050). So the test asks whether one is
;; armed, and that it is gone again.
(test-equal '(#t #f)
  (let* ((fm (prompt-frame)) (frame (car fm)))
    (parameterize ((*current-frame* frame) (*minibuffer* (cadr fm))
                   (*minibuffer-message-timeout* 2))
      (minibuffer-message "No match")
      ;; The timer is `minibuffer--message-timer` now, and not the
      ;; frame's: the message is the overlay's, so the timeout that takes
      ;; it down is the one armed beside it (`minibuffer.el:853`).
      (list (and (*minibuffer--message-timer*) #t)
            (begin (set!frame-message frame "plain")
                   (*minibuffer--message-timer*))))))

;; And the timer really does take the message down, which is what the
;; command loop used to do by timing its read. Run it by hand here: two
;; seconds is longer than a test can wait, and `timer-check!' is what the
;; loop calls to run whatever is ripe.
(test-equal (list " [No match]" #f)
  (let* ((fm (prompt-frame)) (frame (car fm)))
    (parameterize ((*current-frame* frame) (*minibuffer* (cadr fm))
                   (*minibuffer-message-timeout* 0))
      (minibuffer-message "No match")
      (list (message-overlay-text frame)
            ;; **Gone, not empty**: the message is an overlay, so there
            ;; is no text at all once it is deleted - Emacs's
            ;; `(current-message)' is nil after `clear_message`.
            (begin (timer-check!) (message-overlay-text frame))))))

;; `completion--message' says nothing at all when
;; `completion-show-inline-help' is off, which is what a user who has
;; turned it off expects.
(test-equal (list " [No match]" #f)
  (let* ((fm (prompt-frame)) (frame (car fm)))
    (parameterize ((*current-frame* frame) (*minibuffer* (cadr fm)))
      (list (begin (completion--message "No match")
                   (message-overlay-text frame))
            (begin (set!frame-message frame "")
                   (parameterize ((*completion-show-inline-help* #f))
                     (completion--message "No match"))
                   (message-overlay-text frame))))))

;; Replacing the minibuffer contents replaces them. They used to be
;; *prepended* to, because the deletion ran from the cursor - which the
;; engine deletes forward from, at the end of the text - before the
;; cursor was moved to the beginning. Choosing a completion then read
;; "scratch.mdsc" and stepping through the history was wrong the same
;; way.
(test-equal '("apple" "orange")
  (let* ((frame (test-frame (allocate-buffer)))
         (mb-ed (allocate-buffer))
         (mb (make<minibuffer> mb-ed "Fruit: " minibuffer-local-map
                              #f minibuffer-history 0 #f)))
    (with-current-buffer mb-ed (insert "ap"))
    (parameterize ((*current-frame* frame) (*minibuffer* mb))
      (minibuffer-set-contents! mb "apple")
      (let ((first (minibuffer-contents)))
        (minibuffer-set-contents! mb "orange")
        (list first (minibuffer-contents))))))

;; SPC completes a word in an ordinary completing minibuffer, and
;; inserts a space in a file-name one - because a file name may have a
;; space in it, which is the whole reason Emacs has
;; `minibuffer-local-filename-completion-map'.
(test-equal '(#t #t #f)
  (list ;; SPC in the completion map completes a word...
        (eq? minibuffer-complete-word
             (km:%keymap-lookup minibuffer-local-completion-map
                               (km:keymap-index '((#\space)))))
        ;; ...SPC in the file-name map inserts one...
        (eq? self-insert-command
             (km:%keymap-lookup minibuffer-local-filename-completion-map
                               (km:keymap-index '((#\space)))))
        ;; ...and the file-name map says nothing about TAB at all.
        (km:%keymap-lookup minibuffer-local-filename-completion-map
                          (km:keymap-index '(9)))))

;; Layering them is what `completing-read' does while a file name is
;; being read: SPC comes from the file-name map and everything else from
;; the base map, which is Emacs's `make-composed-keymap' with the base as
;; the parent.
;; ...and it is layered only while a file name is being read, which is
;; what `read-file-name' says by binding
;; `minibuffer-completing-file-name'.
(test-equal '(#t #t #t)
  (list
   (parameterize ((*minibuffer-completing-file-name* #t))
     (eq? self-insert-command
          (km:%keymap-lookup
           (completion--map-for minibuffer-local-completion-map)
           (km:keymap-index '((#\space))))))
   (parameterize ((*minibuffer-completing-file-name* #t))
     (eq? minibuffer-complete
          (km:%keymap-lookup
           (completion--map-for minibuffer-local-completion-map)
           (km:keymap-index '(9)))))
   ;; a buffer name is not a file name, and there SPC still completes a
   ;; word - the file-name map is not layered at all
   (eq? minibuffer-complete-word
        (km:%keymap-lookup
         (completion--map-for minibuffer-local-completion-map)
         (km:keymap-index '((#\space)))))))

;; The heading line is Emacs's format string with its one `%s' filled
;; in. Not through `format': that directive is Emacs's, and Guile spells
;; its own `~A', so the substitution is written out - which is what keeps
;; `completions-header-format' the same variable it is in Emacs.
(test-equal '("2 possible completions:\n" "no 3 here\n")
  (parameterize ((*completions-header-format* "%s possible completions:\n"))
    (list (completions-header-string 2)
          (parameterize ((*completions-header-format* "no %s here\n"))
            (completions-header-string 3)))))

;; The prefix argument's description, which is GNU Emacs's
;; `universal-argument--description'. It always begins `C-u', whatever
;; key began the argument - `M-6' included.
(test-equal '("C-u" "C-u C-u" "C-u 6" "C-u 66" "C-u -" "C-u -6" #f)
  (list (parameterize ((*prefix-cu* 1) (*prefix-digits* #f)) (prefix-argument-description))
        (parameterize ((*prefix-cu* 2) (*prefix-digits* #f)) (prefix-argument-description))
        (parameterize ((*prefix-cu* #f) (*prefix-digits* "6")) (prefix-argument-description))
        (parameterize ((*prefix-cu* #f) (*prefix-digits* "66")) (prefix-argument-description))
        (parameterize ((*prefix-cu* #f) (*prefix-digits* #f)
                       (*prefix-negative* #t)) (prefix-argument-description))
        (parameterize ((*prefix-cu* #f) (*prefix-digits* "6")
                       (*prefix-negative* #t)) (prefix-argument-description))
        (parameterize ((*prefix-cu* #f) (*prefix-digits* #f)
                       (*prefix-negative* #f)) (prefix-argument-description))))

;; Nothing is owed to the echo area until the keyboard has been quiet for
;; `echo-keystrokes' - which is why `M-6' followed at once by another key
;; shows nothing at all.
(test-equal '(#f #t #f)
  (list (begin (clear-prefix!) (prefix-echo-pending?))
        (begin (parameterize ((*prefix-cu* #f) (*prefix-digits* "6"))
                 (request-prefix-echo!)
                 (prefix-echo-pending?))
               #t)
        (begin (clear-prefix!) (prefix-echo-pending?))))

;; Filling the completions buffer writes the heading and the candidates
;; and *then* inserts the two help lines at `point-min' - an insertion in
;; the middle of a buffer whose text carries properties, which is where the
;; interval code used to come apart. The help has to end up above the
;; heading and the candidates, and the tree has to survive it.
;;
;; These tests call `display-completion-list` directly, so they stand in
;; for its *caller* and do the caller's half: `display-completion-list`
;; only appends now (GNU Emacs's contract - it goes to `point-max` and
;; inserts), and what empties the list is `temp-buffer-window-setup`
;; (`window.el:91`), which `minibuffer-completion-help` runs. Without the
;; wipe the previous list would still be in front of the new one, and
;; without clearing `buffer-read-only` the append would refuse.
(define (fill-completions! completions common-substring)
  (let ((buffer (get-buffer-create "*Completions*")))
    (set!buffer-read-only buffer #f)
    (set-point buffer (buffer-beg buffer))
    (with-current-buffer buffer (delete-region (point-min) (point-max))))
  (display-completion-list completions common-substring))

(test-equal (string-append
             "Type M-RET on a completion to select it.\n"
             "Type M-<down> or M-<up> to move point between completions.\n"
             "\n"
             "2 possible completions:\n"
             "apricot.txt\n"
             "apple.txt")
  (let ((frame (message-frame)))
    (parameterize ((*current-frame* frame))
      (fill-completions! '("apricot.txt" "apple.txt") "ap")
      (with-current-buffer (get-buffer "*Completions*") (buffer-substring-no-properties (point-min) (point-max))))))

;; With more candidates than a single column of them, the layout Emacs's
;; `completion--insert-strings' works out puts them on shared rows: as
;; many `LENGTH + 2' columns as the width takes - three for six
;; two-character candidates in 80 columns - each COLWIDTH wide, row by
;; row. The padding to a column is literal spaces here (Emacs lets a
;; `display' property align on redisplay), so the text is exact.
(test-equal (string-append
             "aa" (make-string 24 #\space) "ab" (make-string 24 #\space)
             "ac" "\n"
             "ad" (make-string 24 #\space) "ae" (make-string 24 #\space)
             "af")
  (let ((frame (message-frame)))
    (parameterize ((*current-frame* frame))
      (fill-completions! '("aa" "ab" "ac" "ad" "ae" "af") "")
      (let* ((text (with-current-buffer (get-buffer "*Completions*") (buffer-substring-no-properties (point-min) (point-max))))
             (after (string-append "possible completions:\n"))
             (at (string-contains text after)))
        (substring text (+ at (string-length after))
                   (string-length text))))))

;; `completions-format' bound to `one-column' is Emacs's other layout:
;; down the screen one per line, with no newline after the last
;; (`completion--insert-one-column' ends with Emacs's `delete-char -1').
(test-equal "aa\nab\nac"
  (let ((frame (message-frame)))
    (parameterize ((*current-frame* frame)
                   (*completions-format* 'one-column))
      (fill-completions! '("aa" "ab" "ac") "")
      (let* ((text (with-current-buffer (get-buffer "*Completions*") (buffer-substring-no-properties (point-min) (point-max))))
             (after (string-append "possible completions:\n"))
             (at (string-contains text after)))
        (substring text (+ at (string-length after))
                   (string-length text))))))

;; The layout is the *algorithm*, read from the window every time - not
;; a fixed result, as a hard-coded three columns would be. Twelve
;; twelve-character candidates in an 80-column frame make five columns
;; (the window's width decides), and in a 160-column frame six: the same
;; list, the same editor, a wider window, more columns.
(test-equal '(5 6)
  (let* ((names (let loop ((i 1) (acc '()))
                  (if (> i 12)
                      (reverse acc)
                      (loop (+ i 1)
                            (cons (string-append (make-string 11 #\a)
                                                 (number->string i))
                                  acc)))))
         (row-names
          (lambda (cols)
            (let* ((frame (new-frame (allocate-buffer) 24 cols))
                   (buffer (get-buffer-create "*Completions*")))
              (parameterize ((*current-frame* frame))
                ;; The buffer goes in the frame's window at its full width:
                ;; a nil ACTION would split the frame now (Emacs's
                ;; `display-buffer-fallback-action' splits before it reuses
                ;; or replaces a window), and a 160-column frame would then
                ;; measure an 80-column window.
                (display-buffer buffer '(display-buffer-same-window))
                (fill-completions! names "")
                (let* ((text (with-current-buffer buffer (buffer-substring-no-properties (point-min) (point-max))))
                       (at (string-contains text "possible completions:\n"))
                       (tail (substring text (+ at (string-length
                                                   "possible completions:\n"))
                                        (string-length text)))
                       (first-row (car (string-split tail #\newline))))
                  (length (filter (lambda (n)
                                    (string-contains first-row n))
                                  names))))))))
    (list (row-names 80) (row-names 160))))

;; ...and the interval tree that filling the buffer leaves behind is a
;; tree: every interval's total is its own length plus its two subtrees',
;; and no length is negative. (Positions are a *cache* - only the path the
;; last lookup walked has them right - so they are not asserted here.)
;;
;; The regression test for the insert-at-`point-min' bug itself is in
;; `intervals-tests.scm', where the tree's shape can be built exactly; the
;; pty battery catches it too. This is the cheaper invariant, on the
;; buffer the editor really builds.
(define (completions-tree-ok? candidates common-substring)
  (let ((frame (message-frame)))
    (parameterize ((*current-frame* frame))
      (guard (e (else #f))
        ;; A fresh `*Completions*' each time: the buffer is reused between
        ;; these checks, and an interval tree left over from the previous
        ;; fill would make this a different test. Emacs's `kill-buffer'
        ;; does the same thing (`set_buffer_intervals (b, NULL)').
        (let ((fresh (get-buffer-create "*Completions*")))
          (set!buffer-intervals fresh #f)
          (set!buffer-read-only fresh #f)
          (set-point fresh 0)
          (with-current-buffer fresh (delete-region (point-min) (point-max))))
        (display-completion-list candidates common-substring)
        (let* ((buffer (get-buffer "*Completions*"))
               (root (iv:buffer-intervals buffer))
               (chars (- (buffer-z buffer) (buffer-beg buffer))))
          ;; No interval is longer than its subtree, and a subtree's total
          ;; is its own length plus its children's. Positions are a *cache*
          ;; and are only trustworthy along the path the last lookup walked,
          ;; so they are not asserted here - totals and lengths are.
          (define (valid i)
            (or (not (iv:interval-type? i))
                (and (<= 0 (iv:interval-length i))
                     (= (iv:interval-total-length i)
                        (+ (iv:interval-length i)
                           (if (iv:interval-type? (iv:interval-left i))
                               (iv:interval-total-length (iv:interval-left i)) 0)
                           (if (iv:interval-type? (iv:interval-right i))
                               (iv:interval-total-length (iv:interval-right i)) 0)))
                     (valid (iv:interval-left i))
                     (valid (iv:interval-right i)))))
          (and (valid root)
               (= (iv:interval-total-length root) chars)))))))

(test-end "schemacs_ncurses_editor_completion_ui")

;;--------------------------------------------------------------------
;; The mark and the region
;;
;; The pieces Emacs spreads across four files, each tested where the
;; thing it is about lives: `mark-active' and `transient-mark-mode' are
;; `buffer.c''s, `region-beginning' and `region-end' are `editfns.c''s,
;; and the commands are simple.el's.

(test-begin "schemacs_ncurses_editor_mark")

(define (mark-frame text)
  ;; A frame over TEXT, so that the commands - which act on the selected
  ;; window's buffer through `(current-buffer)' - have somewhere to act.
  ;;--------------------------------------------------------------
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (with-current-buffer ed (insert text))
    (set-point ed 0)
    (list frame ed)))

;; Run keys the way the editor does, and answer the buffer and the mark as
;; the *test* sees them - outside the command, but with the same frame
;; current, which is what the commands and this both resolve
;; `(current-buffer)' through.
(define (with-mark-frame text thunk)
  (let* ((frame+ed (mark-frame text))
         (frame (car frame+ed))
         (ed (cadr frame+ed)))
    (parameterize ((*current-frame* frame) (*buffer-list* '())
                   (*current-buffer* #f)
                   ;; The command-loop state, bound fresh as the other
                   ;; harnesses here do: `*last-command*' is what makes two
                   ;; C-SPCs in a row a toggle, so a test that inherits it
                   ;; from the test before is testing that instead.
                   (*last-command* #f)
                   (*this-command* #f))
      (thunk frame ed))))

(define (keys! frame . evs)
  (for-each (lambda (ev) (dispatch-input-event frame ev)) evs))

(define C-SPC #\nul)   ; C-SPC and C-@ are the same byte, and both are NUL

;; C-SPC sets the mark at point and activates it; a second C-SPC at once
;; deactivates it again - the same key turning the region off.
(test-equal '(#t #t #f #f)
  (with-mark-frame "hello"
    (lambda (frame ed)
      (keys! frame C-SPC)
      (let ((set (list (mark-active) (region-active-p))))
        (keys! frame C-SPC)
        (append set (list (mark-active) (region-active-p)))))))

;; The region begins at whichever of point and mark is smaller, whichever
;; order they are in: here the mark is set after point, and then point is
;; moved back before it, so the two orders are both seen.
(test-equal '(5 5 3 5)
  (with-mark-frame "hello"
    (lambda (frame ed)
      (set-point ed 5)
      (keys! frame C-SPC)                       ; mark at 5, active
      (let ((at-point (list (region-beginning) (region-end))))
        (set-point ed 3)
        (append at-point (list (region-beginning) (region-end)))))))

;; `use-region-p' is false for an *empty* active region unless
;; `use-empty-active-region' says otherwise, which is what stops a
;; command acting on a region of no characters.
(test-equal '(#f #t)
  (with-mark-frame "hello"
    (lambda (frame ed)
      (keys! frame C-SPC)                       ; an empty region: point is the mark
      (list (use-region-p)
            (parameterize ((*use-empty-active-region* #t)) (use-region-p))))))

;; With no mark at all, asking for the region is an error and says so -
;; and with an *inactive* mark it is the other error, which is the one
;; that tells a command the user is not talking about a region. Commands
;; run inside the command loop, which reports an error in the echo area
;; rather than letting it out, so the echo area is what says so.
;; With Transient Mark mode on and no active mark, asking for the region
;; is `mark-inactive' - "The mark is not active now" - whether or not a
;; mark was ever set, because that is the first test the C makes. The "not
;; set" message is the *second*, and is reached only when the mode is off
;; or `mark-even-if-inactive' says the mark's position is wanted anyway.
(test-equal '("The mark is not active now"
              "The mark is not active now"
              "The mark is not set now, so there is no region"
              "No mark set in this buffer")
  (with-mark-frame "hello"
    (lambda (frame ed)
      ;; asked directly, so that the error is the function's rather than
      ;; the command loop's report of it
      (let ((unset (guard (e (else (error-object-message e)))
                     (region-beginning))))
        (keys! frame C-SPC C-SPC)               ; set the mark, then deactivate
        (let ((inactive (guard (e (else (error-object-message e)))
                          (region-beginning))))
          (keys! frame C-SPC)                   ; set it again, then drop it
          (push-mark #f #f)
          (set-mark #f)
          (let ((never-set (parameterize ((*mark-even-if-inactive* #t))
                             (guard (e (else (error-object-message e)))
                               (region-beginning)))))
            ;; ...and the command that exchanges point and mark says its own
            (keys! frame C-x C-x)
            (list unset inactive never-set (frame-message frame))))))))

;; `mark-whole-buffer' (C-x h) puts point at the beginning and the mark
;; at the end, and leaves the region active so that a command can act on
;; it.
(test-equal '(1 6 #t)
  (with-mark-frame "hello"
    (lambda (frame ed)
      (keys! frame C-x #\h)
      (list (buffer-pt ed) (mark #t) (region-active-p)))))

;; The mark ring: `push-mark' puts the old mark on it, and
;; `pop-to-mark-command' - `C-u C-SPC' - jumps back to the ring's mark and
;; pops it. (Two C-SPCs in a row do not push: the second one turns the
;; region off, as the test above shows.)
(test-equal '(1 4 2)
  (with-mark-frame "hello"
    (lambda (frame ed)
      (set-point ed 2)
      (keys! frame C-SPC)                       ; mark at 2
      (set-point ed 4)
      (push-mark)                               ; mark at 4, 2 pushed on the ring
      (let ((pushed (length (mark-ring))))
        (set-point ed 0)
        ;; `pop-to-mark-command' jumps to the mark - 4 - and then
        ;; `pop-mark' makes the ring's mark - 2 - the mark, which is what
        ;; "pop a new position for mark off the ring" means.
        (keys! frame C-u C-SPC)
        (list pushed (buffer-pt ed) (mark #t))))))

(test-end "schemacs_ncurses_editor_mark")

;;--------------------------------------------------------------------
;; The region's overlay is the window's, not the buffer's
;;
;; GNU Emacs 29+ keeps one region overlay per window in the window's
;; `internal-region-overlay` parameter (`simple.el:7332`), with the
;; `window` property so that `overlay_matches_window` (`buffer.c:3367`)
;; keeps it out of every other window. That is what lets two windows on
;; one buffer show different regions - and why the default, with
;; `highlight-nonselected-windows` nil, shows only the selected
;; window's. Measured on Emacs 31.1: setting a region in w1 and then
;; selecting w2 leaves w1's overlay *deleted*, and selecting w1 again
;; recomputes it from w1's `window-point` and the buffer's shared mark.

(test-begin "schemacs_ncurses_editor_region_overlay")

(define (region-overlay-state w)
  (let ((o (window-parameter w 'internal-region-overlay)))
    (if (overlayp o)
        (list (overlay-buffer o) (overlay-start o) (overlay-end o)
              (overlay-get o 'window))
        #f)))

(define (with-region-frame thunk)
  ;; Two side-by-side windows over "abcdefghij", the left one selected.
  ;;
  ;; `highlight-nonselected-windows` is a **plain variable**, not a
  ;; parameter - Emacs `defvar`s it and nothing `let`-binds it - so it is
  ;; saved and set by hand, not `parameterize`d.
  ;;--------------------------------------------------------------
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (with-current-buffer ed (insert "abcdefghij"))
    (let* ((w1 (frame-selected-window frame))
           ;; SIZE #f is Emacs's nil: `split-window`'s optional size, and
           ;; `nil` is not a value this test library binds.
           (w2 (split-window w1 #f 'right))
           (saved-highlight highlight-nonselected-windows))
      (dynamic-wind
        (lambda () (set! highlight-nonselected-windows #f))
        (lambda ()
          (parameterize ((*current-frame* frame)
                         (*current-buffer* #f)
                         (*buffer-list* '())
                         (*this-command* #f)
                         (*last-command* #f))
            ;; **`*current-frame*` must be bound first**: `select-window`
            ;; reads it, and a fabricated frame that is not current is
            ;; the hazard this file's header names.
            (select-window w1)
            (thunk frame ed w1 w2)))
        (lambda ()
          (set! highlight-nonselected-windows saved-highlight))))))

;; The selected window's overlay is [window-point, mark], carries the
;; `region` face and names that window - the three things the renderer's
;; `overlay_matches_window` filter reads.
(test-equal "the selected window's region is its own overlay"
  '(#t 2 4 region)
  (with-region-frame
   (lambda (frame ed w1 w2)
     (with-current-buffer ed (set-mark 4))
     (set-point ed 2)
     (render! frame)
     (let ((o (window-parameter w1 'internal-region-overlay)))
       (list (and (overlayp o) (eq? (overlay-get o 'window) w1))
             (overlay-start o) (overlay-end o)
             (overlay-get o 'face))))))

;; ...and a window that never showed the region has none.
(test-equal "a window that was never selected shows no region"
  '(#f #t)
  (with-region-frame
   (lambda (frame ed w1 w2)
     (with-current-buffer ed (set-mark 4))
     (set-point ed 2)
     (render! frame)
     (let ((o (window-parameter w2 'internal-region-overlay)))
       (list (and (overlayp o) (overlay-buffer o))
             (region-active-p))))))

;; **A window that loses the selection loses its region.** Emacs's
;; `redisplay--update-region-highlight` deletes the overlay of any
;; window that is not selected (`highlight-nonselected-windows` nil),
;; so moving to another window removes the highlight from the one left
;; behind. This renderer repaints every window every frame, so the hook
;; must run for every window or the old highlight would stay on screen -
;; the "remembered regions" behaviour that was reported by mistake.
(test-equal "a window that loses the selection loses its region"
  '(#f (4 11))
  (with-region-frame
   (lambda (frame ed w1 w2)
     (with-current-buffer ed (set-mark 4))
     (set-point ed 2)
     (render! frame)                    ; w1 shows [2,4]
     (select-window w2)                 ; w2's point is 11 (the insert's
                                        ; end), mark 4
     (render! frame)
     (let ((o1 (window-parameter w1 'internal-region-overlay))
           (o2 (window-parameter w2 'internal-region-overlay)))
       (list (and (overlayp o1) (overlay-buffer o1))
             (if (overlayp o2)
                 (list (overlay-start o2) (overlay-end o2))
                 #f))))))

;; **The mark is the buffer's, the point is the window's.** Working in
;; w2 moves the shared mark, so coming back to w1 gives [w1's point,
;; the *new* mark] - Emacs measured exactly that, not the region w1
;; last showed.
(test-equal "switching back recomputes the region from the window's point"
  '((6 8) (2 8))
  (with-region-frame
   (lambda (frame ed w1 w2)
     (with-current-buffer ed (set-mark 4))
     (set-point ed 2)
     (render! frame)                    ; w1 shows [2,4]
     (select-window w2)
     (with-current-buffer ed (set-mark 8))
     (set-point ed 6)                   ; w2's own point
     (render! frame)
     (let ((w2-state (region-overlay-state w2)))
       (select-window w1)
       (render! frame)
       (list (list (cadr w2-state) (caddr w2-state))
             (let ((o (window-parameter w1 'internal-region-overlay)))
               (list (overlay-start o) (overlay-end o))))))))

;; With `highlight-nonselected-windows` t every window keeps its own
;; overlay, each `[window-point, mark]` - three different regions in
;; three windows on one buffer, which is what the variable means.
(test-equal "highlight-nonselected-windows gives every window its own region"
  '((2 8) (6 8) #t)
  (with-region-frame
   (lambda (frame ed w1 w2)
     (with-current-buffer ed (set-mark 8))
     (set-point ed 2)
     (set-window-point! w2 6)
     ;; a plain variable: set it, do not `parameterize` it
     (set! highlight-nonselected-windows #t)
     (render! frame)
     (let ((o1 (window-parameter w1 'internal-region-overlay))
           (o2 (window-parameter w2 'internal-region-overlay)))
       (list (list (overlay-start o1) (overlay-end o1))
             (list (overlay-start o2) (overlay-end o2))
             (eq? (overlay-get o2 'window) w2))))))

;; **A blank line's row carries a glyph where its newline is.**
;; `display_line` calls `append_space_for_newline` (`xdisp.c:26597`):
;; "Add a space at the end of the line that is used to display the
;; cursor there" - and its face is the newline's (`it->face_id`), which
;; for a blank line inside the region is the region face. The cursor on
;; a blank line sits on that glyph, and `erase_phys_cursor` redraws the
;; *row's* glyph with its own face (`draw_phys_cursor_glyph`,
;; `xdisp.c:35105`). Without the glyph the cursor's cell was redrawn
;; from the buffer's newline instead - the default face - and a blank
;; line inside a region lost its first cell with the cursor parked on it.
(test-equal "a blank line's row carries the newline in the region's face"
  ;; `row->start` is the blank line's newline (5) and `row->end` is the
  ;; position after it, which is the next row's start (6).
  '(5 6 80 32 #t #t)
  (parameterize ((*buffer-list* '()) (*current-buffer* #f)
                 (*echo-area-buffer* #f) (*this-command* #f)
                 (*last-command* #f))
    (let* ((ed (allocate-buffer))
           (frame (test-frame ed)))
      (parameterize ((*current-frame* frame))
        (set-buffer ed)
        (insert "aaa\n\nbbb\n")
        (set-mark 9)                    ; the last line's newline
        (set-point ed 5)                ; the blank line's newline
        (render! frame)
        (let* ((w (frame-selected-window frame))
               (m (window-current-matrix w))
               (row (let loop ((i 0))
                      (let ((r (glyph-matrix-row-ref m i)))
                        (if (and r
                                 (<= (display-pos-pos (glyph-row-start r)) 5)
                                 (let ((endp (display-pos-pos (glyph-row-end r))))
                                   (or (< 5 endp)
                                       (and (= 5 endp)
                                            (glyph-row-for-charpos-p r 5)))))
                            r
                            (loop (+ i 1))))))
               (vec (glyph-row-glyphs row))
               (n (glyph-row-used row))
               (g0 (vector-ref vec 0))
               (gl (vector-ref vec (- n 1)))
               (rt (face->attribute 'region)))
          (list (display-pos-pos (glyph-row-start row))
                (display-pos-pos (glyph-row-end row))
                ;; the newline's own space glyph, then the fill to the
                ;; window's edge
                n
                (%glyph-char g0)
                (eqv? (glyph-face-id g0) rt)
                ;; and the fill carries the same face to the last cell
                (eqv? (glyph-face-id gl) rt)))))))

(test-end "schemacs_ncurses_editor_region_overlay")

;;--------------------------------------------------------------------
;; The kill ring
;;
;; `kill-ring' is a list of strings with the yank pointer somewhere in
;; it, and the commands over it: C-w, M-w, C-y and M-y. The parts that
;; can be asked directly are asked directly - the ring is a value, and
;; `current-kill''s rotation is arithmetic - and the commands are driven
;; by their keys.

(test-begin "schemacs_ncurses_editor_kill_ring")

(define (with-ring thunk)
  (parameterize ((*kill-ring* '())
                 (*kill-ring-yank-pointer* '())
                 (*kill-ring-max* 120)
                 (*this-command* #f)
                 (*kill-do-not-save-duplicates* #f))
    (thunk)))

;; `kill-new' puts the text at the front and points the yank pointer at
;; it; `kill-append' adds to that same entry rather than making another,
;; forwards or backwards.
(test-equal '(("abc") ("a" "b" "c" "abc"))
  (with-ring
   (lambda ()
     (kill-new "a")
     (kill-append "b" #f)                ; "a" + "b"
     (kill-append "c" #f)
     (let ((after-append (*kill-ring*)))
       (kill-new "c")
       (kill-new "b")
       (kill-new "a")
       (list after-append (*kill-ring*))))))

(test-equal "ba"
  (with-ring (lambda () (kill-new "a") (kill-append "b" #t) (car (*kill-ring*)))))

;; `kill-ring-max' is the most the ring keeps, and the oldest go first.
(test-equal 3
  (with-ring
   (lambda ()
     (parameterize ((*kill-ring-max* 3))
       (for-each kill-new '("a" "b" "c" "d"))
       (length (*kill-ring*))))))

;; `current-kill' counts *back* from the yank pointer and moves it, and
;; the arithmetic wraps - which is what keeps M-y going round the ring.
;; The answers are GNU Emacs's own, from `emacs --batch' with the same
;; ring and pointer - the rotation moves the pointer, so the third answer
;; is "a" and not "b", which is not what reading the code twice tells you.
(test-equal '("d" "c" "a" "b" "b")
  (with-ring
   (lambda ()
     (for-each kill-new '("a" "b" "c" "d"))
     (list (current-kill 0) (current-kill 1) (current-kill 2)
           (current-kill 3) (current-kill 4)))))

;; ... and `do-not-move' asks without moving.
(test-equal '("d" "d")
  (with-ring
   (lambda ()
     (for-each kill-new '("a" "b" "c" "d"))
     (list (current-kill 0 #t) (current-kill 0)))))

;; An empty ring is an error rather than an empty string.
(test-assert
  (with-ring (lambda () (guard (e (else #t)) (current-kill 0) #f))))

;; C-k twice joins the two lines into one kill, and C-y brings both back.
(test-equal '("hello\nworld" . 7)
  (run-keys "hello\nworld" (list C-k C-k C-y)))

;; ... and C-w kills the region, which C-y then puts back where point is.
(test-equal '("hello" . 3)
  (run-keys "hello" (list C-SPC C-f C-f C-w C-y)))

;; M-w copies the selected text, then consumes the deferred mark flag
;; before the following motion; the region does not grow after the copy.
(test-equal '("he" #f 3)
  (with-mark-frame "hello"
    (lambda (frame ed)
      (keys! frame C-SPC C-f C-f)
      (apply keys! (cons frame M-w))
      (let ((copied (car (*kill-ring*))))
        (keys! frame C-f)
        (list copied (mark-active) (text-editor-cursor-column ed))))))

;; M-w copies it instead, so the text is still there. The command loop
;; consumes the deferred deactivation flag before subsequent point motion.
(test-equal '(#f 3)
  (with-mark-frame "hello"
    (lambda (frame ed)
      (keys! frame C-SPC C-f C-f)
      (apply keys! (cons frame M-w))
      (keys! frame C-f)
      (list (mark-active) (text-editor-cursor-column ed)))))

(test-equal '("hellohe" . 8)
  (run-keys "hello" (append (list C-SPC C-f C-f) M-w (list C-e C-y))))

;; C-w with an *empty* region puts the empty string in the ring and does
;; nothing else, which is what GNU Emacs's `C-w' does with point on the
;; mark - checked against `emacs --batch' rather than guessed at.
(test-equal '("hello" . 1)
  (run-keys "hello" (list C-SPC C-w)))

;; A region that is not there at all is the error, in Emacs's words.
;;
;; **It is "not set", not "not active"**, and this test used to expect
;; the other one: `C-w` on a fresh buffer runs `kill-region`, whose
;; `(interactive "r")` goes through `callint.c`'s `check_mark`, which
;; asks whether the mark is *set* before whether it is active
;; (`callint.c:160`) - the opposite order from `region-beginning`'s
;; `region_limit` (`editfns.c:236`). Measured: both
;; `(call-interactively 'kill-region)` and the same with
;; `transient-mark-mode` on answer "The mark is not set now, so there is
;; no region".
(test-equal "The mark is not set now, so there is no region"
  (cadddr (run-keys* "hello" (list C-w))))

;; C-y then M-y replaces what the yank inserted with the kill before it.
;;
;; Reading this test takes care, because the `C-y' in the middle matters:
;; it is *not* a kill, so the second C-k starts a *new* ring entry rather
;; than joining the first - "if the previous command was also a kill
;; command, the text killed this time appends". So the ring is
;; `("\n" "hello")', C-y inserts the "\n", and M-y replaces it with the
;; "hello" underneath it: "hellohello", with the first C-k having taken
;; no line break, mg's `killline' rule that a break comes only when the
;; rest of the line is blank.
(test-equal '("hellohello" . 11)
  (run-keys "hello\n" (append (list C-k C-y C-k C-y) M-y)))

;; Three things in the ring, and C-y M-y M-y M-y M-y: the ring goes
;; round and round, which is what makes it a ring rather than a list with
;; an end. That is because `yank-pop' leaves `yank' as the command behind
;; it - `(setq this-command 'yank)' - so the next M-y still looks like it
;; follows a yank, for as long as you keep going. The first version here
;; did not say that, and the circling stopped after one step with "Previous
;; command was not a yank", which is also why the message was odd: the ring
;; is a list of texts, and the message was about the *command* that had to
;; have gone before.
;; the ring is newest first, so the latest kill - "three" - is what C-y
;; takes, and the rotation goes back from there: "three", "two", "one",
;; and then round to "three" again.
(test-equal '("three" "two" "one" "three" "two")
  (parameterize ((*kill-ring* '()) (*kill-ring-yank-pointer* '()))
  (with-mark-frame ""
    (lambda (frame ed)
      (for-each kill-new '("one" "two" "three"))
      (let loop ((n 0) (states '()))
        (if (= n 5)
            (reverse states)
            (begin
              ;; `keys!' takes the events as separate arguments, so the
              ;; sequence is applied in
              (apply keys! frame (if (= n 0) (list C-y) M-y))
              (loop (+ n 1)
                    (cons (with-current-buffer ed (buffer-substring-no-properties (point-min) (point-max))) states)))))))))
(test-end "schemacs_ncurses_editor_kill_ring")


(test-begin "schemacs_editor_cursor_type")

;; `cursor-type' is a per-buffer variable (`buffer.c'), and what it means
;; for the *cursor* is decided by `get_window_cursor_type' (`xdisp.c').
;; Both are pure functions of the buffer and the frame, so they are
;; testable without a display - and every expected value here is Emacs's
;; own rule read off `xdisp.c', not a guess:
;;
;;   t               the cursor specified for the frame
;;   nil             no cursor
;;   box, hollow     filled and hollow boxes
;;   bar, hbar       bars, whose default width is 2
;;   (bar . N)       a bar N wide
;;   anything else   a hollow box

(define (cursor-type-runs-text value)
  ;; The cursor type a `cursor-type' VALUE resolves to, as
  ;; `(TYPE WIDTH ACTIVE?)'.
  (let* ((ed (allocate-buffer))
         (frame (new-frame ed 24 80)))
    (parameterize ((*current-frame* frame))
      (set!buffer-cursor-type ed value)
      (get-window-cursor-type (frame-selected-window frame)))))

(define (cursor-type-of value) (car (cursor-type-runs-text value)))
(define (cursor-width-of value) (cadr (cursor-type-runs-text value)))
(define (cursor-spec-of value)
  ;; the type and width, without the `active?' third element
  (let ((r (cursor-type-runs-text value))) (list (car r) (cadr r))))

;; the default is t, which means the frame's own cursor - a filled box
(test-equal #t (buffer-cursor-type (allocate-buffer)))
(test-equal 'filled-box-cursor (cursor-type-of #t))
(test-equal 1 (cursor-width-of #t))

;; nil is no cursor at all, which is how a buffer turns its cursor off
(test-equal 'no-cursor (cursor-type-of #f))

(test-equal 'filled-box-cursor (cursor-type-of 'box))
(test-equal 'hollow-box-cursor (cursor-type-of 'hollow))

;; a bar and an hbar are 2 wide by default - a fact from the C, not the
;; frame's width
(test-equal (list 'bar-cursor 2) (cursor-spec-of 'bar))
(test-equal (list 'hbar-cursor 2) (cursor-spec-of 'hbar))
(test-equal (list 'bar-cursor 5) (cursor-spec-of '(bar . 5)))
(test-equal (list 'hbar-cursor 4) (cursor-spec-of '(hbar . 4)))
(test-equal 'filled-box-cursor (cursor-type-of '(box . 9)))

;; The C sets the *width* from the cdr before it looks at the car, so
;; `(hollow . 5)' is a hollow box five wide - Emacs's behaviour, not a
;; transcription slip.
(test-equal (list 'hollow-box-cursor 5) (cursor-spec-of '(hollow . 5)))

;; "Treat anything unknown as a hollow box cursor" - a bad value in an
;; .Xdefaults must not signal an error
(test-equal 'hollow-box-cursor (cursor-type-of 'nonsense))
(test-equal 'hollow-box-cursor (cursor-type-of '(nonsense . 3)))

;; A window that is not selected shows the cursor *modified*: a filled
;; box becomes hollow, which is `cursor-in-non-selected-windows' being t
(test-equal 'hollow-box-cursor
  (let* ((ed (allocate-buffer))
         (frame (new-frame ed 24 80))
         (other (car (window-list frame))))
    (parameterize ((*current-frame* frame))
      (set!frame-selected-window frame #f)
      (car (get-window-cursor-type other)))))

;; and a buffer can say what its non-selected windows show instead
(test-equal 'no-cursor
  (let* ((ed (allocate-buffer))
         (frame (new-frame ed 24 80))
         (other (car (window-list frame))))
    (parameterize ((*current-frame* frame))
      (set!buffer-cursor-in-non-selected-windows ed #f)
      (set!frame-selected-window frame #f)
      (car (get-window-cursor-type other)))))

(test-end "schemacs_editor_cursor_type")


(test-begin "schemacs_editor_line_wrap")

;; `truncate-lines' is nil by default, so a long line *wraps* onto
;; continuation rows. What decides that is `init_iterator' in `xdisp.c',
;; and what it lays out is one screen row at a time; the numbers here are
;; Emacs's own, and the last-cell rule was measured against `emacs -nw':
;; 100 `X' in an 80-column window came out 79 and a `\', then 21 below.

(define (rows-of text width wrap? word-wrap?)
  (line-display-rows text width wrap? word-wrap?))

;; a line that fits is one row, the whole line
(test-equal (list (cons 0 5)) (rows-of "short" 80 #t #f))

;; The marker's cell is reserved, so a row holds WIDTH-1 characters: that
;; is `it->last_visible_x -= it->continuation_pixel_width' (`xdisp.c':
;; 3509), which applies when the window has no right fringe - a
;; terminal's case, and this editor has no fringes at all.
(test-equal (list (cons 0 79) (cons 79 100))
  (rows-of (make-string 100 #\X) 80 #t #f))
(test-equal (list (cons 0 3) (cons 3 6) (cons 6 9) (cons 9 10))
  (rows-of (make-string 10 #\X) 4 #t #f))

;; truncating is one row whatever its length - `truncate-lines' non-nil
(test-equal (list (cons 0 100)) (rows-of (make-string 100 #\X) 80 #f #f))

;; Hard wrapping fills each row to the marker's cell: WIDTH-1 characters.
(test-equal (list (cons 0 7) (cons 7 14) (cons 14 15))
  (rows-of "aaa bbb ccc ddd" 8 #t #f))
;; with no space in reach, word wrapping breaks at the edge as it must
(test-equal (list (cons 0 7) (cons 7 14))
  (rows-of "aaaaaaabbbbbbb" 8 #t #t))

;; Word wrapping ends the row at the last space that *fits*, so a word is
;; not split. The space stays at the end of the row, which is what
;; `word-wrap' asks for - "wrapped at the space or tab character nearest
;; to the right window edge".
;;
;; NOT VERIFIED AGAINST EMACS, and the test says so rather than implying
;; otherwise. Emacs's `display_line' with `it->line_wrap == WORD_WRAP'
;; looks *ahead* for the next break opportunity rather than back for the
;; last space that fits, so it may well choose differently here; this is
;; the rule this tree implements, and the check against `emacs -nw' was
;; not made. Everything above it - the hard wrap, the reserved cell, the
;; truncation row - was measured.
(test-equal (list (cons 0 4) (cons 4 8) (cons 8 15))
  (rows-of "aaa bbb ccc ddd" 8 #t #t))

;; an empty line still gets a row of its own
(test-equal (list (cons 0 0)) (rows-of "" 80 #t #f))

;; Widening the window must not leave a character behind: every column of
;; the line is in exactly one row, in order.
(let* ((text (make-string 97 #\X))
       (rows (rows-of text 10 #t #f)))
  (test-equal text (apply string-append
                          (map (lambda (r) (substring text (car r) (cdr r)))
                               rows)))
  (test-equal 97 (apply + (map (lambda (r) (- (cdr r) (car r))) rows))))

;;------------------------------------------------------------------
;; Which of the two a *window* does
;;
;; `truncate-lines' is the buffer's and `truncate-partial-width-windows'
;; is the frame's - Emacs declares the first in `buffer.c' and the second
;; in `xdisp.c' - and a full-width window wraps unless the buffer says
;; otherwise.
;;------------------------------------------------------------------

(define (truncating-with setup)
  (let* ((ed (allocate-buffer))
         (frame (new-frame ed 24 80))
         (window (frame-selected-window frame)))
    (parameterize ((*current-frame* frame))
      (setup ed)
      (window-truncates-lines? window))))

(test-equal #f (truncating-with (lambda (ed) #t)))          ; the default: wraps
(test-equal #t
  (truncating-with (lambda (ed) (set!buffer-truncate-lines ed #t))))
(test-equal #f
  (truncating-with (lambda (ed) (set!buffer-word-wrap ed #t))))

;; A *partial-width* window is the other question, and the value of
;; `truncate-partial-width-windows' decides it: nil lets it wrap, t
;; truncates every partial-width window, and an integer truncates one
;; narrower than that many columns.
;;
;; **The window is made partial the way Emacs makes one, by splitting
;; the frame.** `window-full-width-p` compares the window's *pixel*
;; width with the frame's root window's (`window.el:2111`, and
;; `WINDOW_FULL_WIDTH_P` is the same comparison), so a root window
;; narrowed with `set!window-width` is still the root and still full
;; width - a state `set-window-total-width` on the root cannot produce
;; either. A split gives a window narrower than the root in pixels,
;; which is what the three cases below are about.
(define (partial-window-truncates width ptw)
  (let* ((ed (allocate-buffer))
         (frame (new-frame ed 24 80))
         (window (frame-selected-window frame)))
    (parameterize ((*current-frame* frame)
                   (*truncate-partial-width-windows* ptw))
      (split-window window width #t)
      ;; the left window is the one split off at WIDTH columns; the
      ;; right one takes the rest
      (window-truncates-lines? (car (window-list frame))))))

(test-equal #t (partial-window-truncates 40 #t))
(test-equal #f (partial-window-truncates 40 #f))
;; the integer is a *width*: a window wider than it still wraps
(test-equal #f (partial-window-truncates 60 50))

;; **Full width is a pixel question.** `WINDOW_FULL_WIDTH_P`
;; (`window.h:701`) compares the window's pixel width with the frame's
;; *root window*; `window-full-width-p` (`window.el:2111`) is the same
;; test. It was a column comparison here, and that broke every line of
;; a frame resized to a width that is not a whole number of columns:
;; `window--pixel-to-total` rounds a window's column count to the
;; nearest (`window.el:2816`, "this can make windows appear _larger_
;; than the containing frame (line/column-wise) because the latter's
;; sizes are not (yet) rounded"), so the root's children came out one
;; column wider than the frame and every window was treated as a
;; partial-width one - lines truncated instead of wrapping, no
;; continuation fringe, no scroll bar.
;;
;; The test fabricates the same disagreement directly, since the test
;; display's cell is one pixel: the window's pixels span the frame
;; while its column count is one past it.
(test-equal "a column count past the frame's is still full width"
  '(#t #f)
  (let* ((ed (allocate-buffer))
         (frame (new-frame ed 24 80))
         (window (frame-selected-window frame)))
    (parameterize ((*current-frame* frame)
                   (*truncate-partial-width-windows* #t))
      (split-window window 40 #t)
      (let ((left (car (window-list frame))))
        (set-window-pixel-width! left
                                 (window-pixel-width (frame-root-window frame)))
        (set!%window-width left 81)
        (list (window-full-width? left)
              (window-truncates-lines? left))))))

(test-end "schemacs_editor_line_wrap")

;;--------------------------------------------------------------------
;; Recentring when point moves off the top
;;
;; GNU Emacs does not make point the top line when it moves above the
;; window - it recentres. `redisplay_window`'s `recenter:' label
;; (xdisp.c:21150) seats the display iterator on point with
;; `it.current_y = it.last_visible_y' and then:
;;
;;     /* Set the window start half the height of the window backward
;;        from point.  */
;;     centering_position = window_box_height (w) / 2;
;;
;; That `else` is the whole of the default behaviour - the branch above
;; it needs `scroll-conservatively' over 100 or a numeric
;; `scroll-*-aggressively', and both defaults are 0 and nil.
;; `move_it_vertically_backward' turns the distance into lines with
;; `nlines = max (1, dy / default_line_pixel_height)' and walks back
;; that many, stopping on a line beginning.
;;
;; So the assertion below is the *rule*, not a transcription of a run:
;; the window start ends half a window's height of lines above point.
;; Before this it was point's own line, which is why `C-v C-v C-v' then
;; `C-p' scrolled one line where Emacs scrolls half a page.
;;--------------------------------------------------------------------

(test-begin "schemacs_ncurses_editor_recenter")

(test-equal '(#t #t)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame) (*current-buffer* #f)
                   (*this-command* #f) (*last-command* #f))
      (let loop ((i 0))
        (when (< i 300)
          (with-current-buffer ed (insert (string-append "line " (number->string i) "\n")))
          (loop (+ i 1))))
      (set-window-buffer! (frame-selected-window frame) ed)
      (set-point ed 1)
      (let* ((w (frame-selected-window frame))
             (half (quotient (window-body-height w) 2)))
        ;; scroll so point is at the top of the window
        (for-each (lambda (ev) (dispatch-input-event frame ev))
                  (list C-v C-v C-v))
        (scroll-to-cursor! w)
        (let ((before (%count-lines ed (buffer-beg ed)
                                   (window-start w))))
          ;; now move up one line, which puts point above the window
          (dispatch-input-event frame C-p)
          (scroll-to-cursor! w)
          (let* ((here (%count-lines ed (buffer-beg ed)
                                    (buffer-pt ed)))
                 (start (%count-lines ed (buffer-beg ed)
                                     (window-start w))))
            ;; the start went back half a window, not to point's own line
            (list (= start (- here half))
                  (< start before))))))))

;; ...and the same rule going *down*, which is the half that was missing.
;; Walking one line at a time until point falls off the bottom recentres
;; too: `try_scrolling' - the scroll-by-a-few-lines path, the one that
;; would move the window by a single line - is not even *called* at the
;; default settings (`xdisp.c:21109'), because `scroll-conservatively' and
;; `scroll-step' are both 0 and `scroll-*-aggressively' both nil. Control
;; falls through to `recenter:' whichever direction point left by.
;;
;; This scrolled by two lines instead until 2026-10-06, and the rule it
;; asserts is the same one the test above asserts: the start lands
;; `half' lines above point.
(test-equal '(#t #t)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame) (*current-buffer* #f)
                   (*this-command* #f) (*last-command* #f))
      (let loop ((i 0))
        (when (< i 300)
          (with-current-buffer ed (insert (string-append "line " (number->string i) "\n")))
          (loop (+ i 1))))
      (set-window-buffer! (frame-selected-window frame) ed)
      (set-point ed 1)
      (let* ((w (frame-selected-window frame))
             (half (quotient (window-body-height w) 2))
             (start-before (window-start w)))
        ;; one line at a time, until the window has had to move
        (let loop ((n 0))
          (when (and (< n 200) (= (window-start w) start-before))
            (dispatch-input-event frame C-n)
            (scroll-to-cursor! w)
            (loop (+ n 1))))
        (let* ((here (%count-lines ed (buffer-beg ed)
                                  (buffer-pt ed)))
               (start (%count-lines ed (buffer-beg ed)
                                   (window-start w))))
          (list (= start (- here half))
                (> start start-before)))))))

;; ...and a cursor that leaves the bottom *inside a wrapped line*, which
;; is the case whole-line recentring could not fix.
;;
;; `move_it_vertically_backward` (`xdisp.c:11276`) backs up
;; `nlines = max (1, dy / default_line_pixel_height)`
;; (`:11290`) *screen lines*, and it stops on the screen-row start it
;; reaches - part-way into a wrapped line when the line is taller than
;; that. `w->start` is set from the iterator's character position and
;; `w->start_at_line_beg` is computed from the character before it
;; (`:21451`), so Emacs 31.1 on a 33-column terminal with 307-character
;; lines answers `(window-start)` 341 after 500 `C-f` - the second
;; screen row of the second line, whose line starts at 309 - with point
;; 501. Walking whole lines left the start at the line's own beginning,
;; so a cursor more than half a window's rows into one line stayed below
;; the window for ever.
;;
;; The rule asserted here: after the redisplay, the cursor is on the
;; screen at row `body/2` from the top (the recentre rule), the start is
;; *not* a line beginning (the half-way point fell inside a line), and
;; the row-accurate mover walks back from point to exactly that start.
;; Two lines of 2000 characters so that one line is taller than the whole
;; window. Under the old whole-line walk the start could only be the
;; line's own beginning, which put point 22 rows down in a 22-row window:
;; the cursor was off the screen and no amount of redisplay moved it - the
;; report this test is for.
(test-equal '(#t #t #t #t)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame) (*current-buffer* #f)
                   (*this-command* #f) (*last-command* #f))
      (with-current-buffer ed
        (insert (make-string 2000 #\a))
        (insert "\n")
        (insert (make-string 2000 #\a))
        (insert "\n"))
      (set-window-buffer! (frame-selected-window frame) ed)
      (let* ((w (frame-selected-window frame))
             (half (quotient (window-body-height w) 2))
             ;; line 2 starts at 2002; column 1800 is twenty-two screen
             ;; rows into it - as far below the window's bottom as the
             ;; window is tall
             (point-pos (+ 2002 1800)))
        (set-point ed point-pos)
        (scroll-to-cursor! w)
        (let ((at (cursor-screen-position w))
              (start (window-start w)))
          (list (pair? at)
                (= (car at) (+ (window-body-top w) half))
                (not (window-start-at-line-beg w))
                (= start (window-move-screen-lines w (buffer-pt ed)
                                                   (- half)))))))))

(test-end "schemacs_ncurses_editor_recenter")

;;--------------------------------------------------------------------
;; The redisplay must not move point after `recenter' or after a forced
;; start that already has point on screen.
;;
;; Emacs's `recenter' writes `w->start' with `set_marker_both'
;; (`window.c:7439') and sets `optional_new_start' - it does *not* set
;; `w->force_start'. The difference only shows when point sits at the
;; end of the buffer: `redisplay_window`'s `force_start:` label moves
;; point into the window when it is not on screen ("Give up and just
;; move to the middle of the window", `xdisp.c:20823`), and the
;; positional stand-in for `cursor_row_fully_visible_p` used to call a
;; point at ZV invisible because the walk's answer at the buffer's end
;; is ZV itself - the last row drawn *is* the row that ends at ZV
;; (`ends_at_zv_p`), and Emacs draws the cursor on it.
;;
;; Measured through `M-> C-l` in a 24-row terminal: point ended 11
;; lines above the end instead of at it.
;;--------------------------------------------------------------------

(test-begin "schemacs_ncurses_editor_recenter_end")

(test-equal '(#t #t)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame) (*current-buffer* ed)
                   (*echo-area-buffer* #f))
      (let loop ((i 40))
        (unless (zero? i)
          (with-current-buffer ed
            (insert (string-append "line " (number->string i) "\n")))
          (loop (- i 1))))
      (set-window-buffer! (frame-selected-window frame) ed)
      (let ((w (frame-selected-window frame)))
        (with-current-buffer ed (goto-char (point-min)))
        (scroll-to-cursor! w)
        (end-of-buffer)
        (recenter #f)
        (scroll-to-cursor! w)
        (list (with-current-buffer ed (= (point) (point-max)))
              (if (cursor-screen-position w) #t #f))))))

;; ...and the same rule through `set-window-start', which *does* set
;; `w->force_start' (`window.c:1968'): a start that already has point
;; on screen is honoured and point is left alone. A five-line buffer
;; shown whole is the case whose bottom answer is ZV.
(test-equal '(#t #t)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame) (*current-buffer* ed)
                   (*echo-area-buffer* #f))
      (with-current-buffer ed (insert "aaa\nbbb\nccc\n"))
      (set-window-buffer! (frame-selected-window frame) ed)
      (let ((w (frame-selected-window frame)))
        (with-current-buffer ed (goto-char (point-max)))
        (set-window-start! w 1)
        (scroll-to-cursor! w)
        (list (with-current-buffer ed (= (point) (point-max)))
              (= (window-start w) 1))))))

(test-end "schemacs_ncurses_editor_recenter_end")

(test-begin "schemacs_ncurses_editor_frames")

;; Frames are a *list* now, and the model is GNU Emacs's: `Vframe_list'
;; (`frame.c:284') is pushed as each frame is made (`Fcons', `:1438',
;; `:1560'), `frame-list' answers a copy (`:2176'), selection does *not*
;; reorder it - `norecord' in `do_switch_frame' is about the window and
;; buffer record, not this list - and deletion `delq's (`:2895').
;;
;; Everything here is headless: `test-frame' is `(new-frame ed 24 80)', a
;; frame with no terminal to ask, so several can be held at once.
;;
;; **The assertions are by frame identity, not by name.** Emacs names
;; frames `F1', `F2', ... off a counter that lives as long as the editor
;; (`frame_next_F_name', kept on the keyboard object), so by the time a
;; test runs the numbers are in the hundreds and a literal `F2' is
;; meaningless.

(define (with-frames n thunk)
  (parameterize ((*frame-list* '()) (*current-frame* #f)
                 (*buffer-list* '()) (*current-buffer* #f))
    (let ((ed (get-buffer-create "*scratch*")))
      (let ((frames (let loop ((i 0) (acc '()))
                      (if (>= i n) (reverse acc)
                          (loop (+ i 1) (cons (new-frame ed 24 80) acc))))))
        (thunk frames)))))

(test-equal "frames join the list as they are made, newest first"
  ;; `make_frame' *pushes*, so the list runs newest-first, and the names
  ;; are handed out in creation order.
  '(#t #t)
  (with-frames 3
    (lambda (frames)
      (let ((created (map frame-name frames)))
        (list (equal? (*frame-list*) (reverse frames))
              (let loop ((n created) (ok #t))
                (cond ((null? n) ok)
                      ((char=? (string-ref (car n) 0) #\F)
                       (loop (cdr n) ok))
                      (else #f))))))))

(test-equal "selecting a frame does not reorder the list, and moves the display"
  '(#t #t #t)
  (with-frames 3
    (lambda (frames)
      (let ((a (car frames)) (b (cadr frames)))
        (select-frame a)
        (let ((before (*frame-list*)))
          (select-frame b)
          (list (equal? before (*frame-list*))
                (eq? (selected-frame) b)
                (eq? (current-display) (frame-output b))))))))

(test-equal "next and previous frame cycle, and wrap at both ends"
  ;; list is (c b a)
  '(#t #t #t #t #t #t)
  (with-frames 3
    (lambda (frames)
      (let ((a (car frames)) (b (cadr frames)) (c (caddr frames)))
        (list (eq? (next-frame a) c)        ; a is last, so it wraps
              (eq? (next-frame c) b)
              (eq? (next-frame b) a)
              (eq? (previous-frame a) b)
              (eq? (previous-frame b) c)
              (eq? (previous-frame c) a)))))) ; c is first, so it wraps

(test-equal "other-frame walks N frames, and backwards for a negative N"
  '(#t #t #t)
  (with-frames 3
    (lambda (frames)
      (let ((a (car frames)) (b (cadr frames)) (c (caddr frames)))
        (select-frame a)
        (other-frame 1)
        (let ((one (eq? (selected-frame) c)))
          (other-frame 1)
          (let ((two (eq? (selected-frame) b)))
            (other-frame -1)
            (list one two (eq? (selected-frame) c))))))))

;; **It answers nil, not the frame.** `Fdelete_frame` ends `return Qnil`
;; (`frame.c:3147'), so the frame it deleted is *not* what a caller gets
;; back - which matters at the REPL, where the return value is what gets
;; printed.
(test-equal "delete-frame removes it from the list, and answers nil"
  '(#t #t #t #t)
  (with-frames 3
    (lambda (frames)
      (let ((a (car frames)) (b (cadr frames)) (c (caddr frames)))
        (select-frame a)
        (let ((gone (delete-frame b)))
          (list (eq? gone #f)
                (equal? (*frame-list*) (list c a))
                (frame-live-p a)
                (not (frame-live-p b))))))))

(test-equal "deleting the selected frame selects another one"
  '(#t #t)
  (with-frames 2
    (lambda (frames)
      (let ((a (car frames)) (b (cadr frames)))
        (select-frame a)
        (delete-frame a)
        (list (not (frame-live-p a))
              (eq? (selected-frame) b))))))

;; **A nil FRAME is the selected frame** - Emacs's `decode_any_frame`:
;; "if (NILP (frame)) frame = selected_frame" (`frame.c:109') - and it is
;; the same call `(delete-frame)` with no argument makes, a missing
;; optional being a nil one. Anything that is not a frame at all is still
;; the type error `CHECK_FRAME' raises.
(test-equal "delete-frame takes a nil frame as the selected one"
  '(#t #t "Wrong type argument: framep")
  (with-frames 2
    (lambda (frames)
      (let ((a (car frames)) (b (cadr frames)))
        (select-frame a)
        (delete-frame #f)
        (list (not (frame-live-p a))
              (eq? (selected-frame) b)
              (guard (e (#t (error-object-message e)))
                (delete-frame 5)))))))

;; **The last frame is never silently deleted.** Emacs signals "Attempt to
;; delete the sole visible or iconified frame" without force
;; (`frame.c:2614') and "Attempt to delete the only frame" with it
;; (`:2617').
(test-equal "the last frame is refused, with Emacs's two messages"
  '("Attempt to delete the sole visible or iconified frame"
    "Attempt to delete the only frame")
  (with-frames 1
    (lambda (frames)
      (select-frame (car frames))
      (list (guard (e (#t (error-object-message e))) (delete-frame))
            ;; the second argument is FORCE, not the frame
            (guard (e (#t (error-object-message e)))
              (delete-frame (selected-frame) #t))))))

(test-equal "delete-other-frames leaves one, selects it, and answers nil"
  '(#t #t #t)
  (with-frames 3
    (lambda (frames)
      (let ((a (car frames)) (c (caddr frames)))
        (select-frame c)
        (let ((answer (delete-other-frames a)))
          (list (equal? (*frame-list*) (list a))
                (eq? (selected-frame) a)
                ;; Emacs answers nil - its body ends in a `dolist' - and a
                ;; real Emacs with two extra frames answers `nil' too.
                (eq? answer #f)))))))

;; **The frame's surface goes with it.** `delete_frame` ends with
;; `(*FRAME_TERMINAL (f)->delete_frame_hook) (f)` (`frame.c:2937`), and
;; `delete-frame` here did not ask any display anything: the frame left
;; `frame-list` while its window stayed on the screen. A window the editor
;; has no frame for is a window that cannot be typed in (`pgtk-frame-for`
;; walks `*frame-list*`) and whose `C-x 5 0` then complains about the sole
;; frame while two windows are visibly open - which is the bug this pair
;; of tests is the regression test for.
;;
;; The stub display counts what it was told to delete. A terminal's answer
;; is to destroy nothing (a tty's frames are screens on one terminal), so
;; the *count* is the whole observable, and it is enough: the call is what
;; was missing, not the drawing.
(test-equal "delete-frame takes the frame's surface off its display"
  '(1 2 2 #t)
  (let ((d (make <test-display>)))
    (parameterize ((current-display d) (*frame-list* '()) (*current-frame* #f)
                   (*buffer-list* '()) (*current-buffer* #f))
      (let ((ed (get-buffer-create "*scratch*")))
        (let* ((a (new-frame ed 24 80))
               (b (new-frame ed 24 80))
               (c (new-frame ed 24 80)))
          (select-frame a)
          (delete-frame b)
          (let ((one (test-display-frames-deleted d)))
            (delete-frame c)
            (let ((two (test-display-frames-deleted d)))
              ;; A *refused* deletion is not a deletion: the last frame's
              ;; surface must still be there.
              (guard (e (#t #f)) (delete-frame a))
              (list one two (test-display-frames-deleted d)
                    (equal? (*frame-list*) (list a))))))))))

(test-equal "delete-other-frames takes each other frame's surface off"
  '(2 #t)
  (let ((d (make <test-display>)))
    (parameterize ((current-display d) (*frame-list* '()) (*current-frame* #f)
                   (*buffer-list* '()) (*current-buffer* #f))
      (let ((ed (get-buffer-create "*scratch*")))
        (let ((a (new-frame ed 24 80))
              (b (new-frame ed 24 80))
              (c (new-frame ed 24 80)))
          (select-frame c)
          (delete-other-frames c)
          (list (test-display-frames-deleted d)
                ;; `a' and `b' are both gone; the display heard about
                ;; each, and the frame kept kept its.
                (and (equal? (*frame-list*) (list c))
                     (not (frame-live-p a))
                     (not (frame-live-p b)))))))))

;; `handle-delete-frame` (`frame.el:265') is the window manager's close
;; request. It read the frame out of the event and then answered the list
;; of *other* frames - Emacs's `(delete-frame frame t)` was not there - so
;; the request never deleted anything.
(test-equal "handle-delete-frame deletes the frame the event names"
  '(#t #t 1)
  (let ((d (make <test-display>)))
    (parameterize ((current-display d) (*frame-list* '()) (*current-frame* #f)
                   (*buffer-list* '()) (*current-buffer* #f))
      (let ((ed (get-buffer-create "*scratch*")))
        (let ((a (new-frame ed 24 80))
              (b (new-frame ed 24 80)))
          (select-frame a)
          ;; The event is `(delete-frame (FRAME))' - the shape
          ;; `make_lispy_event' builds (`keyboard.c:6235').
          (handle-delete-frame (list 'delete-frame (list b)))
          (list (not (frame-live-p b))
                (equal? (*frame-list*) (list a))
                (test-display-frames-deleted d)))))))

(test-equal "make-frame runs the hooks and the creation function, and does not select"
  '((before created after) #f)
  (parameterize ((*frame-list* '()) (*current-frame* #f))
    (let ((ed (get-buffer-create "*scratch*"))
          (log '()))
      (parameterize ((*before-make-frame-hook*
                      (list (lambda () (set! log (cons 'before log)))))
                     (*after-make-frame-functions*
                      (list (lambda (f) (set! log (cons 'after log)))))
                     (*frame-creation-function*
                      (lambda ()
                        (set! log (cons 'created log))
                        (new-frame ed 24 80))))
        (let ((f (make-frame)))
          (list (reverse log)
                ;; Emacs: "On graphical displays, this function does not
                ;; itself make the new frame the selected frame" - so
                ;; nothing is selected afterwards, the first frame or not.
                (selected-frame)))))))

(test-equal "with no creation function the display says so rather than crashing"
  '("This display cannot make more frames")
  (parameterize ((*frame-list* '()) (*current-frame* #f))
    (list (guard (e (#t (error-object-message e))) (make-frame)))))

(test-end "schemacs_ncurses_editor_frames")

;;--------------------------------------------------------------------
;; Two frames on one buffer
;;
;; A frame's window has its own point, and the buffer's point is the
;; selected frame's - GNU Emacs's `select_window_1' (`window.c:591'),
;; which `do_switch_frame' reaches through `Fselect_window'. Without it
;; every frame was pinned to one point and the two scrolled together.
;;
;; Every number below is Emacs 31.1's, measured in a pty on the same
;; twenty 11-character lines: point on line 10 is 111, on line 19 is 205.
;;--------------------------------------------------------------------

(test-begin "schemacs_ncurses_editor_frame_points")

(define (lines-text n)
  ;; N lines of eleven characters, which is what the positions below were
  ;; measured on: line K begins at 1 + (K - 1) * 11.
  ;;--------------------------------------------------------------
  (apply string-append
         (map (lambda (i) "aaaaaaaaaa\n")
              (let loop ((i 1) (acc '()))
                (if (> i n) (reverse acc) (loop (+ i 1) (cons i acc)))))))

(define (with-two-frames text thunk)
  ;; Two frames over the same buffer, the buffer's point at 1, and
  ;; nothing about frames left behind.
  ;;--------------------------------------------------------------
  (parameterize ((*frame-list* '()) (*current-frame* #f)
                 (*buffer-list* '()) (*current-buffer* #f))
    (let ((ed (allocate-buffer)))
      (with-current-buffer ed (insert text))
      (set-point ed 1)
      (thunk ed (test-frame ed) (test-frame ed)))))

;; Each frame keeps its own point, and selecting a frame hands its
;; window's point to the buffer - in both directions.
(test-equal '(111 1 205 111 205)
  (with-two-frames
   (lines-text 20)
   (lambda (ed f1 f2)
     (select-frame f1)
     (set-point ed 111)
     (select-frame f2)
     (let ((f2-point (buffer-pt ed)))
       (set-point ed 205)
       (select-frame f1)
       (let ((f1-point (buffer-pt ed)))
         (select-frame f2)
         (list 111 f2-point 205 f1-point
               (buffer-pt ed)))))))

;; A window that is not selected answers its own point, not the
;; buffer's - which is what `window-point' is (`window.c:1778': the
;; buffer's point only for the window `selected_window' names).
(test-equal '(111 205)
  (with-two-frames
   (lines-text 20)
   (lambda (ed f1 f2)
     (select-frame f1)
     (set-point ed 111)
     (select-frame f2)
     (set-point ed 205)
     (select-frame f1)
     (list (buffer-pt ed)
           (window-point (frame-selected-window f2))))))

;; A frame made while point is in the middle of a buffer opens there:
;; `set_window_buffer' sets the point marker from the buffer
;; (`window.c:4375'), so `C-x 5 2' shows the place you are, not the top.
(test-equal 111
  (with-two-frames
   (lines-text 20)
   (lambda (ed f1 f2)
     (select-frame f1)
     (set-point ed 111)
     (let ((new (test-frame ed)))
       (window-point (frame-selected-window new))))))

;; Scrolling is per window: the selected frame's window follows the
;; buffer's point, and the other frame's stays where its own point left
;; it. Measured on Emacs 31.1 with point at 300 in a 24-row frame: the
;; selected frame's start is 232 and the other frame's is still 1.
(test-equal '(#t #t)
  (with-two-frames
   (lines-text 60)
   (lambda (ed f1 f2)
     (let ((w1 (frame-selected-window f1))
           (w2 (frame-selected-window f2)))
       (select-frame f1)
       (set-point ed 300)
       (parameterize ((*current-frame* f1))
         (scroll-to-cursor! w1)
         (scroll-to-cursor! w2)
         (list (= 1 (window-start w2)) (> (window-start w1) 1)))))))

;; **Selecting a frame makes its window's buffer current.** Emacs's
;; `do_switch_frame' ends with
;;
;;   Fselect_window (f->selected_window, norecord);
;;
;; and `Fselect_window' *begins* with
;;
;;   Fset_buffer (w->contents);      /* `window.c:534' */
;;
;; - "Make the selected window's buffer current". Without that line the
;; current buffer stayed wherever the last `set-buffer' put it, so after
;; `C-x 5 o' every command still acted on the buffer the frame you *left*
;; was showing while the screen showed the other one. Each half is
;; checked by pinning the buffer with `set-buffer' first: with the
;; parameter unset the right answer arrives by accident, through
;; `current-editor', and the test would pass either way.
(test-equal '(#t #t)
  (parameterize ((*frame-list* '()) (*current-frame* #f)
                 (*buffer-list* '()) (*current-buffer* #f))
    (let ((a (allocate-buffer))
          (b (allocate-buffer)))
      (let ((fa (test-frame a))
            (fb (test-frame b)))
        (select-frame fa)
        (set-buffer b)
        (select-frame fb)
        (let ((at-b (eq? (current-buffer) b)))
          (select-frame fa)
          (list at-b (eq? (current-buffer) a)))))))

;; ...and selecting a *window* does it too, which is the same line of the
;; same function. `C-x o' between two windows on two buffers has to leave
;; commands acting on the one you switched to.
(test-equal '(#t #t)
  (parameterize ((*frame-list* '()) (*current-frame* #f)
                 (*buffer-list* '()) (*current-buffer* #f))
    (let* ((a (allocate-buffer))
           (b (allocate-buffer))
           (f (test-frame a)))
      (parameterize ((*current-frame* f))
        (run-window-keys f C-x #\2)
        (let ((w1 (car (window-list f)))
              (w2 (cadr (window-list f))))
          (set-window-buffer! w2 b)
          (set-buffer b)
          (select-window w1)
          (let ((at-a (eq? (current-buffer) a)))
            (select-window w2)
            (list at-a (eq? (current-buffer) b))))))))

;; **Every window knows the frame it is on** - GNU Emacs's `w->frame',
;; which is set as the window is made and never changes. A window the
;; split made is on the frame of the window it split: `frame =
;; WINDOW_FRAME (o)' (`window.c:5412'), `wset_frame (n, frame)'
;; (`:5583'). Redisplay reads it to find the frame a window belongs to
;; when the frame being *drawn* is not the selected one, which is the
;; whole of what a second `C-x 5 2' window is.
(test-equal '((#t #t) #t #t)
  (parameterize ((*frame-list* '()) (*current-frame* #f)
                 (*buffer-list* '()) (*current-buffer* #f))
    (let ((ed (allocate-buffer)))
      (let ((f1 (test-frame ed))
            (f2 (test-frame ed)))
        (parameterize ((*current-frame* f1))
          (run-window-keys f1 C-x #\2)
          (list ;; both windows the split left are on that frame
                (map (lambda (w) (eq? (window-frame w) f1))
                     (window-list f1))
                (eq? (window-frame (frame-selected-window f2)) f2)
                ;; and the answer is the window's frame and not the
                ;; *selected* one, which is f1 throughout
                (not (eq? (window-frame (frame-selected-window f2)) f1))))))))

;;--------------------------------------------------------------------
;; `mark-paragraph' (M-h) - the extend branch, and where point ends up

;; **A second M-h moves the *mark*, not point.** Emacs's body is
;;
;;   (set-mark (save-excursion
;;               (goto-char (mark))
;;               (forward-paragraph arg)
;;               (point)))
;;
;; and the `save-excursion' is load-bearing: the walk happens at the
;; mark, so without it point ends up wherever the walk stopped instead of
;; staying where the user left it.
;;
;; Measured in Emacs 31.1, on "aaa\n\nbbb\n\nccc\n" with point at 2:
;;
;;   after the first M-h:  point 1, mark 5
;;   after the second:     point 1, mark 10
;;
;; Ours had two departures in three lines - no excursion, and a `+ 1'
;; left over from when the mark was a zero-based index - so the second
;; press threw point to the end of the paragraphs it had just marked.
(test-equal '(1 5 1 10)
  (parameterize ((*buffer-list* '()) (*current-buffer* #f)
                 (*this-command* #f) (*last-command* #f)
                 (*kill-buffer-query-functions* #f))
    (let* ((ed (allocate-buffer))
           (frame (test-frame ed)))
      (parameterize ((*current-frame* frame) (*echo-area-buffer* #f))
        (set-window-buffer! (frame-selected-window frame) ed)
        (*current-buffer* ed)
        (with-current-buffer ed (insert "aaa\n\nbbb\n\nccc\n"))
        (goto-char 2)
        ;; The second call takes the *extend* branch, which is the one
        ;; whose body Emacs wraps in `save-excursion'. `last-command' is
        ;; what that branch tests, and the command loop sets it - a
        ;; direct call has to say so itself.
        (mark-paragraph 1 #t)
        (let ((p1 (point)) (m1 (marker-position (%mark-marker ed))))
          (*last-command* mark-paragraph)
          (mark-paragraph 1 #t)
          (list p1 m1 (point) (marker-position (%mark-marker ed))))))))

(test-end "schemacs_ncurses_editor_frame_points")

;;--------------------------------------------------------------------
;; Transposition - `C-t' (`transpose-chars') and `M-t'
;; (`transpose-words'), simple.el's.
;;
;; **Both were no-ops until 2026-10-13.** `%transpose-subr-1' cut the
;; first object with `(delete-and-extract-region (+ 1 (car pos1)) ...)' -
;; one character to the right of where Emacs's own `transpose-subr-1'
;; cuts (`(car pos1)`) - so the three edits cancelled and the buffer came
;; back unchanged. Every expectation below is `emacs -Q --batch''s own
;; answer for the same keys.

(test-begin "schemacs_ncurses_editor_transpose")

(define C-t (integer->char 20))
(define M-t (list ESC #\t))
(define (keys-to col)
  ;; C-a then COL `C-f's, then whatever the caller appends.
  (append (list C-a)
          (let loop ((i 0)) (if (< i col) (cons C-f (loop (+ i 1))) '()))))

;; Point before `d': the `c' and the `d' swap, and point moves one on.
(test-equal '("abdcef" . 5)
  (run-keys "abcdef" (append (keys-to 3) (list C-t))))

;; At end of line the previous two characters are exchanged, point stays.
(test-equal '("acb" . 4)
  (run-keys "abc" (append (keys-to 3) (list C-t))))

;; `M-t' drags the word before point past the following one.
(test-equal '("foo baz bar" . 12)
  (run-keys "foo bar baz" (append (keys-to 7) M-t)))

(test-end "schemacs_ncurses_editor_transpose")

(test-begin "schemacs_ncurses_editor_line_movement")

;;--------------------------------------------------------------------
;; Vertical motion: physical lines and visual lines
;;--------------------------------------------------------------------
;;
;; A 40-character line in a 20-column window takes three screen rows -
;; 19 cells each in the first two, the last cell of a wrapped row being
;; the continuation marker's - so `next-line` has two different answers
;; there. With `line-move-visual` (its default) point goes one screen row
;; at a time; with it nil, one *logical* line. Emacs's `line-move`
;; (`simple.el:8059`) is the function that chooses, and the choice is
;; this tree's since 2026-11-07.

(define (with-narrow-frame width text thunk)
  (parameterize ((*buffer-list* '()) (*current-buffer* #f)
                 (*echo-area-buffer* #f) (*last-command* #f))
    (let* ((ed (allocate-buffer))
           (frame (new-frame ed 24 width)))
      (parameterize ((*current-frame* frame))
        (set-buffer ed)
        (insert text)
        (goto-char 1)
        (thunk ed frame)))))

(test-equal "visual motion moves one screen row at a time"
  '(20 39)
  (with-narrow-frame 20 (string-append (make-string 40 #\a) "\nbb\n")
    (lambda (ed frame)
      (list (begin (next-line 1) (point))
            (begin (next-line 1) (point))))))

(test-equal "logical motion moves one buffer line at a time"
  42
  (with-narrow-frame 20 (string-append (make-string 40 #\a) "\nbb\n")
    (lambda (ed frame)
      (set-buffer-local-value! ed 'line-move-visual #f)
      (next-line 1)
      (point))))

;; **A command that calls `next-line' is its own `last-command'.**
;; Emacs's goal test names `this-command' for exactly that reason
;; (`simple.el:8141`, `` `(next-line previous-line ,this-command)``).
;; Magit remaps `<next-line>' to `magit-next-line', which then calls
;; `next-line': without the arm, each press recomputed the goal from the
;; just-clamped column and the run crawled down the edge of a short line
;; instead of holding the column.
(test-equal '(2 3)
  (with-narrow-frame 20 "abcdefghij\nxy\nabcdefghij\n"
    (lambda (ed frame)
      (let ((remapped (lambda () (next-line 1))))
        (set-point ed (+ (buffer-beg ed) 3))
        (*this-command* remapped)
        (remapped)                            ; line 2 is short: column 2
        (let ((first (text-editor-cursor-column ed)))
          (*last-command* remapped)
          (*this-command* remapped)
          (remapped)                          ; the goal survives: column 3
          (list first (text-editor-cursor-column ed)))))))


;; "A window that is horizontally scrolled also forces movement by logical
;; lines" - `line-move-visual`'s docstring. A truncated, scrolled line is
;; one row whatever its length, so the two answers coincide.
(test-equal "a horizontally scrolled window moves by logical lines"
  42
  (with-narrow-frame 20 (string-append (make-string 40 #\a) "\nbb\n")
    (lambda (ed frame)
      (set-window-hscroll! (window-of frame) 3)
      (next-line 1)
      (point))))

;; `previous-line` is the same walk with the sign turned round.
(test-equal '(21 2)
  (with-narrow-frame 20 (string-append (make-string 40 #\a) "\nbb\n")
    (lambda (ed frame)
      (goto-char 40)
      (list (begin (previous-line 1) (point))
            (begin (previous-line 1) (point))))))

;;--------------------------------------------------------------------
;; Visual Line mode, and the remapping its keymap is made of
;;--------------------------------------------------------------------
;;
;; `visual-line-mode` is `define-minor-mode` plus a map of *command
;; remappings* (`simple.el:8699`). The three subsystems that makes work -
;; `minor-mode-map-alist`, a `[remap ...]` binding, and
;; `command-remapping` at the dispatch point - did not exist before
;; 2026-11-07, so this is the first test that can see them.

(test-equal "the mode turns on word wrap and visual motion, and off again"
  '(#f unset #t #f #t unset unset)
  (with-narrow-frame 20 "abc\n"
    (lambda (ed frame)
      (let* ((before-wrap (buffer-local-value ed 'word-wrap #f))
             (before-truncate (buffer-local-value ed 'truncate-lines 'unset)))
        (visual-line-mode 1)
        (let* ((on-wrap (buffer-local-value ed 'word-wrap #f))
               (on-truncate (buffer-local-value ed 'truncate-lines 'unset))
               (on-visual (buffer-local-value ed 'line-move-visual 'unset)))
          (visual-line-mode -1)
          (list before-wrap before-truncate
                on-wrap on-truncate on-visual
                (buffer-local-value ed 'word-wrap 'unset)
                (buffer-local-value ed 'truncate-lines 'unset)))))))

(test-equal "the mode remaps kill-line, and stops when it is off"
  '(#f #t #f)
  (with-narrow-frame 20 "abc\n"
    (lambda (ed frame)
      (let ((off (command-remapping 'kill-line)))
        (visual-line-mode 1)
        (let ((on (command-remapping 'kill-line)))
          (visual-line-mode -1)
          (list off (eq? on kill-visual-line)
                (command-remapping 'kill-line)))))))

(test-equal "end-of-visual-line stops at the end of the screen row"
  20
  (with-narrow-frame 20 (string-append (make-string 40 #\a) "\n")
    (lambda (ed frame)
      (end-of-visual-line 1)
      (point))))


;; The goal column (`simple.el:7819`): `set-goal-column` records the
;; current column in the buffer's `goal-column`, which `line-move` then
;; moves to, and a prefix argument clears it again.
(test-equal "set-goal-column keeps the column, and an argument clears it"
  '(4 2 #f)
  (with-narrow-frame 20 "abcdef\nxy\nabcdef"
    (lambda (ed frame)
      (goto-char 5)
      (set-goal-column #f)
      (let ((goal (buffer-local-value ed 'goal-column #f)))
        (next-line 1)
        (let ((column (text-editor-cursor-column ed)))
          (set-goal-column #t)
          (list goal column
                (buffer-local-value ed 'goal-column 'unset)))))))

;; `custom-set-variables` (`custom.el:1039`) is what makes a `defcustom`
;; settable the Customize way: the value is installed and remembered in
;; `saved-value`.
(test-equal "custom-set-variables installs and remembers the value"
  '(5 (5))
  (with-narrow-frame 20 "abc\n"
    (lambda (ed frame)
      (custom-set-variables '(*goal-column* 5))
      (list (*goal-column*) (get '*goal-column* 'saved-value)))))

(test-end "schemacs_ncurses_editor_line_movement")

(test-begin "schemacs_ncurses_editor_narrow_start")

;; **A narrowing leaves the window's start marker outside the accessible
;; range, and the redisplay clips it, as the C does.** Markers are not
;; clipped by narrowing - measured on Emacs 31.1: `window-start` is still
;; 1 after narrowing to 9..15 - and `redisplay_window` clamps its
;; `startp` before any layout (`xdisp.c:20781`). Without the clamp
;; `scroll-to-cursor!` walked lines from position 1 while BEGV was 5,
;; `fetch-char` answered #f there, and that #f reached
;; `char-display-width`: `C-x n n` followed by a keystroke killed the Gtk
;; redisplay with "Wrong type argument". A fresh frame has no matrix, so
;; this takes the row walk - the path that read the unclipped start.
(test-equal "a narrowed window draws from the restriction's beginning"
  '(5 "bbb\nccc")
  (with-narrow-frame 40 "aaa\nbbb\nccc\n"
    (lambda (ed frame)
      (set-point ed 8)
      (narrow-to-region 5 12)
      (render! frame)
      (list (window-start (window-of frame))
            (with-current-buffer ed
              (buffer-substring-no-properties (point-min) (point-max)))))))

;; And the cursor is still where point is, drawn inside the restriction:
;; the row the narrowed window shows the cursor on is the first one.
(test-equal 0
  (with-narrow-frame 40 "aaa\nbbb\nccc\n"
    (lambda (ed frame)
      (set-point ed 8)
      (narrow-to-region 5 12)
      (render! frame)
      (car (cursor-screen-position (window-of frame))))))

;; **Narrowing scrolls every window showing the buffer.** The C's
;; `redisplay_window` cannot lay out a window whose start is outside
;; [BEGV, ZV]: every optimization it tries is guarded on `CHARPOS
;; (startp) >= BEGV && <= ZV`, so it falls through to the `recenter:`
;; label (`xdisp.c:21158`), seats the iterator on **PT** - the buffer's
;; point, not the window's - and walks back half a window. That is what
;; brings a window scrolled far away to the narrowed text; clamping its
;; start to ZV and laying out from there draws blank rows instead.
(test-equal "narrowing brings every window on the buffer to the text"
  '(#t)
  (parameterize ((*buffer-list* '()) (*current-buffer* #f)
                 (*echo-area-buffer* #f) (*last-command* #f))
    (let* ((ed (allocate-buffer))
           (frame (new-frame ed 24 80)))
      (parameterize ((*current-frame* frame))
        (set-buffer ed)
        (let loop ((i 0))
          (when (< i 100)
            (insert (string-append "line " (number->string i)
                                   " xxxxxxxxxxxxxxxxx\n"))
            (loop (+ i 1))))
        (goto-char 1)
        (let* ((w1 (frame-selected-window frame))
               (w2 (split-window w1 #f 'right)))
          (select-window w2)
          (goto-char (point-max))
          (render! frame)
          (select-window w1)
          (goto-char 800)
          (narrow-to-region 800 900)
          (render! frame)
          (list (pos-visible-in-window-p 800 w2)))))))

(test-end "schemacs_ncurses_editor_narrow_start")

(test-begin "schemacs_ncurses_editor_clip_changed")

;; **A temporary restriction does not redraw the frame.** GNU Emacs's
;; `clip_changed` (`buffer.h:705`) is a per-buffer flag:
;; `reconsider_clip_changes` (`xdisp.c:17293`) clears it when the bounds
;; are back to what the window's matrix was built from. Eshell's
;; argument parser wraps every command in `save-restriction` around a
;; `narrow-to-region`, and setting the global `windows-or-buffers-changed`
;; here made every command clear the frame and throw away every window's
;; matrix - the whole screen visibly redrew.
(test-equal "a temporary restriction does not request a frame redraw"
  '(#f #f #t #f #f)
  (with-narrow-frame 40 "aaa\nbbb\nccc\n"
    (lambda (ed frame)
      (set-point ed 5)
      (redisplay-frames!)
      (let* ((before-flag (windows-or-buffers-changed?))
             (before-clip (buffer-clip-changed ed)))
        (save-restriction (narrow-to-region 2 5))
        (let ((during-clip (buffer-clip-changed ed))
              (during-flag (windows-or-buffers-changed?)))
          (redisplay-frames!)
          (list before-clip before-flag during-clip during-flag
                (buffer-clip-changed ed)))))))

;; **A real narrowing rebuilds an already-drawn window.** The matrix's
;; recorded bounds (`window-last-begv`/`-zv`) no longer match the
;; buffer's restriction, so `window-matrix-valid?` refuses to skip it.
;; The rows it draws come from the restriction.
(test-equal "narrowing an already-drawn window redraws it"
  '(#t "bra" #f)
  (with-narrow-frame 40 "alpha\nbravo\ncharlie\n"
    (lambda (ed frame)
      (set-point ed 8)
      (redisplay-frames!)
      (set!test-display-glyphs (current-display) '())
      (narrow-to-region 7 18)
      (redisplay-frames!)
      (let* ((glyphs (test-display-glyphs (current-display)))
             (text (apply string-append (map car glyphs))))
        (list (pair? glyphs)
              (let loop ((i 0))
                (cond ((> (+ i 3) (string-length text)) #f)
                      ((string=? (substring text i (+ i 3)) "bra")
                       "bra")
                      (else (loop (+ i 1)))))
              (buffer-clip-changed ed))))))

(test-end "schemacs_ncurses_editor_clip_changed")

;;------------------------------------------------------------------
;; The line-break cache across a narrowing
;;
;; `find_newline` records "no line break here" runs in
;; `buf->newline_cache`, and those are facts about the *text*: Emacs's
;; `region_cache_forward` reads `BUF_BEG`/`BUF_Z` (`region-cache.c`), not
;; `BEGV`/`ZV`. Told the accessible range instead, an insertion while
;; narrowed shifted the cache's basis, and after `C-x n w` the rest of
;; the file was drawn as one line with `^J` where its newlines were - the
;; user's "if I then do C-x n w to widen, it's a hell of a mess".
;;
;; The redisplay is part of the reproduction: it is what records the
;; narrowed scan's knowledge, so the sequence is show, narrow, edit,
;; redraw, widen, redraw.
;;------------------------------------------------------------------

(test-begin "schemacs_ncurses_editor_narrow_cache")

(define (drawn-row-text row)
  (let loop ((runs (test-display-glyphs (current-display))) (out '()))
    (cond ((null? runs) (apply string-append (reverse out)))
          ((= (cadr (car runs)) row)
           (loop (cdr runs) (cons (car (car runs)) out)))
          (else (loop (cdr runs) out)))))

(test-equal "a widened buffer is drawn line by line, not as one ^J line"
  '(#t #t #f)
  (with-narrow-frame 80 "line-01\nline-02\nline-03\nline-04\nline-05\nline-06\n"
    (lambda (ed frame)
      (render! frame)                 ; the file is shown: the cache is primed
      (narrow-to-region 1 16)         ; "line-01\nline-02\n"
      (goto-char (point-max))
      (insert "x")
      (render! frame)                 ; and a redisplay while it is narrowed
      (widen)
      (render! frame)
      (list (not (string-contains (drawn-row-text 1) "^J"))
            (and (string-contains (drawn-row-text 2) "line-03") #t)
            (and (string-contains (drawn-row-text 1) "line-03") #t)))))

(test-end "schemacs_ncurses_editor_narrow_cache")


;;------------------------------------------------------------------
;; `*Messages*' keeps its point - `message_dolog`'s own rule
;;
;; Measured on Emacs 31.1: a message logged while point is in the middle
;; of `*Messages*' leaves point where it is, and one logged with point at
;; the end follows the new text. Without the first rule, marking a line
;; to copy it out of the log emitted "Mark set" as another message, which
;; moved point again - so the region could not be made.
;;------------------------------------------------------------------

(test-begin "schemacs_ncurses_editor_messages_buffer")

(message "first line of the log")
(message "second line of the log")

(test-equal "a message does not move point in *Messages*"
  2
  (with-current-buffer (get-buffer-create "*Messages*")
    (goto-char 2)
    (message "third line")
    (point)))

(test-assert "a message at the end of *Messages* follows the new text"
  (with-current-buffer (get-buffer-create "*Messages*")
    (goto-char (point-max))
    (message "fourth line")
    (= (point) (point-max))))

(test-assert "both messages reached the log"
  (with-current-buffer (get-buffer-create "*Messages*")
    (let ((text (buffer-substring-no-properties (point-min) (point-max))))
      (and (string-contains text "third line")
           (string-contains text "fourth line")))))

(test-end "schemacs_ncurses_editor_messages_buffer")

;;------------------------------------------------------------------
;; A window's buffer history - `window.el`'s `switch-to-prev-buffer`
;;------------------------------------------------------------------
;;
;; The window is where the history lives: `set-window-buffer!` records
;; the buffer it is leaving (`window.c:4475`), so stepping back returns
;; to it, and stepping forward returns to where you came from.

(test-begin "schemacs_ncurses_editor_buffer_history")

(test-equal '("hist-a")
  (parameterize ((*buffer-list* '()) (*current-buffer* #f))
    (let* ((a (get-buffer-create "hist-a"))
           (b (get-buffer-create "hist-b"))
           (frame (test-frame a)))
      (parameterize ((*current-frame* frame))
        (let ((window (frame-selected-window frame)))
          (set-window-buffer! window b)
          (map (lambda (entry) (buffer-name (car entry)))
               (window-prev-buffers window)))))))

(test-equal '("hist-c" "hist-b" "hist-c")
  (parameterize ((*buffer-list* '()) (*current-buffer* #f))
    (let* ((a (get-buffer-create "hist-a"))
           (b (get-buffer-create "hist-b"))
           (c (get-buffer-create "hist-c"))
           (frame (test-frame a)))
      (parameterize ((*current-frame* frame))
        (let ((window (frame-selected-window frame)))
          (set-window-buffer! window b)
          (set-window-buffer! window c)
          (let ((now (buffer-name (window-buffer window))))
            (switch-to-prev-buffer window)
            (let ((back (buffer-name (window-buffer window))))
              (switch-to-next-buffer window)
              (list now back (buffer-name (window-buffer window))))))))))

(test-end "schemacs_ncurses_editor_buffer_history")

;;------------------------------------------------------------------
;; Frame parameters, and `menu-bar-mode`
;;------------------------------------------------------------------

(test-begin "schemacs_ncurses_editor_frame_parameters")

;; A frame answers its name, its size and its menu bar lines without any
;; of them having been stored - `frame-parameters` computes them, as the C
;; does - and a stored value wins.
(test-equal '("F" 24 1 0 1 x)
  ;; **With the bar showing**, which is what a frame with no
  ;; `menu-bar-lines` parameter computes - the rest of this file's frames
  ;; turn it off to keep row 0 free (see the note at the top).
  (parameterize ((*default-frame-alist* '()))
  (let ((frame (test-frame (allocate-buffer))))
    (parameterize ((*current-frame* frame))
      (let ((name (frame-parameter frame 'name)))
        (list (substring name 0 1)
              (frame-parameter frame 'height)
              (frame-parameter frame 'menu-bar-lines)
              (begin (set-frame-parameter frame 'menu-bar-lines 0)
                     (frame-parameter frame 'menu-bar-lines))
              (begin (modify-frame-parameters
                      frame (list (cons 'menu-bar-lines 1) (cons 'mine 'x)))
                     (cdr (assq 'menu-bar-lines (frame-parameters frame))))
              (frame-parameter frame 'mine)))))))

;; `define-minor-mode`'s numeric rule, measured on Emacs 31.1: a prefix of
;; 1 or more enables, and 0 or a negative one disables.
(test-equal '(#f #t #f #t)
  (let ((frame (test-frame (allocate-buffer))))
    (parameterize ((*current-frame* frame)
                   (*frame-list* (list frame))
                   (*default-frame-alist* '()))
      (list (begin (menu-bar-mode 0) (*menu-bar-mode*))
            (begin (menu-bar-mode 1) (*menu-bar-mode*))
            (begin (menu-bar-mode -1) (*menu-bar-mode*))
            (begin (menu-bar-mode 2) (*menu-bar-mode*))))))

(test-equal '(0 1)
  (let ((frame (test-frame (allocate-buffer))))
    (parameterize ((*current-frame* frame)
                   (*frame-list* (list frame))
                   (*default-frame-alist* '()))
      (list (begin (menu-bar-mode -1)
                   (frame-parameter frame 'menu-bar-lines))
            (begin (menu-bar-mode 1)
                   (frame-parameter frame 'menu-bar-lines))))))

(test-end "schemacs_ncurses_editor_frame_parameters")

;;------------------------------------------------------------------
;; The minibuffer read and the buffer it is read in
;;------------------------------------------------------------------
;;
;; `read_minibuf` makes the minibuffer buffer current (`Fset_buffer
;; (minibuffer)`, `minibuf.c:794`) and gives it its keymap as a
;; *buffer-local* (`bset_keymap (current_buffer, map)`, `:906`) - not a
;; dynamic binding. That is what lets a click into another window make
;; that window's buffer current, and its own keys live, while the prompt
;; stays on screen.

(test-begin "schemacs_ncurses_editor_minibuffer_buffer")

;; The prompt's buffer carries the minibuffer's map - `bset_keymap
;; (current_buffer, map)` (`minibuf.c:906`) - and the map is *not* a
;; dynamic binding, so a click into another window makes that window's
;; buffer current without taking the prompt's keys with it.
(test-equal '(#t #f #t)
  (let* ((ed (allocate-buffer))
         (mb-ed (allocate-buffer))
         (mb (make<minibuffer> mb-ed "> " minibuffer-local-map
                              #f minibuffer-history 0 #f)))
    ;; what `read-minibuffer-1' sets up: `Fset_buffer (minibuffer)` and
    ;; `bset_keymap (current_buffer, map)` (`minibuf.c:794`, `:906`)
    (set-buffer mb-ed)
    (set!buffer-local-keymap mb-ed minibuffer-local-map)
    (list (eq? (buffer-local-keymap mb-ed) minibuffer-local-map)
          ;; the asking buffer never got that map
          (eq? (buffer-local-keymap ed) minibuffer-local-map)
          ;; and the map is not in `*current-keymap*' either: that would
          ;; pin it for the whole read
          (not (eq? (*current-keymap*) minibuffer-local-map)))))

;;----------------------------------------------------------------
;; **A realized face is interned per display**, which is `dispnew`'s
;; `lookup-face` (GNU Emacs's face cache, `xfaces.c`). Emacs's glyphs
;; carry a `face_id` - an integer - and `GLYPH_EQUAL_P` compares them with
;; `==`; here the token is an object, and `glyph-equal?` compares tokens
;; with `eqv?`. So unless the same attributes answer the *same object*
;; every time, every rebuilt row compares unequal to the one on screen and
;; `update_window` redraws the whole window: measured, 2311 bytes per
;; keystroke against GNU Emacs 31.1's 211, and the editor fell behind fast
;; typing. The display below answers a freshly consed list every call,
;; which is what the terminal's `realize-tty-face` does.
;;----------------------------------------------------------------
(define-class <list-token-display> (<test-display>))
(define-method (realize-face (d <list-token-display>) attrs)
  (list 'token attrs))

(test-equal "a face's token is one object for one set of attributes"
  '(#t #f)
  (let ((d (make <list-token-display>)))
    (list (eq? (lookup-face d '(:weight bold))
               (lookup-face d '(:weight bold)))
          ;; a different face is a different token
          (eq? (lookup-face d '(:weight bold))
               (lookup-face d '(:slant italic))))))

(test-equal "two displays realise the same face separately"
  #f
  (let ((a (make <list-token-display>))
        (b (make <list-token-display>)))
    (eq? (lookup-face a '(:weight bold))
         (lookup-face b '(:weight bold)))))

(test-end "schemacs_ncurses_editor_minibuffer_buffer")

;;--------------------------------------------------------------------
;; An error in the *read* does not end the command loop
;;
;; GNU Emacs's `command_loop_2` (`keyboard.c:1159`) is
;;
;;     do val = internal_condition_case (command_loop_1, handlers, cmd_error);
;;     while (!NILP (val));
;;
;; - the loop is *outside* the error guard, so `cmd_error` reports the
;; error and the loop reads again. This tree had the loop as the last form
;; of the guarded body, so the handler's own value - the "Quit" message a
;; quit makes - *became the value of the iteration* and the loop returned.
;;
;; Measured on a terminal: hold Down in Dired and press C-g while the
;; queued keys are still being read, and the editor exited with status 0
;; and no message at all. A C-g makes SIGINT the kernel delivers, so the
;; quit is raised inside the loop's read - by `maybe-quit` there now (it
;; was `read-key-event`'s when this was written; see "the quit is a key
;; here" below) - inside the guard and outside the per-command one, which
;; is exactly this shape.
;;--------------------------------------------------------------------

(define %quit-once #f)

(define-class <quitting-display> (<test-display>))

(define-method (read-input-event (d <quitting-display>) timeout)
  ;; The first read raises the quit; every later one answers the script,
  ;; as `(schemacs test-display)` does.
  (if %quit-once
      (begin (set! %quit-once #f) (signal-quit))
      (let ((script (test-display-script d)))
        (if (null? script)
            #f
            (begin (set!test-display-script d (cdr script))
                   (car script))))))

(test-begin "schemacs_tty_editor_error_loop")

;; The key scripted *after* the quit still runs, which is what "the loop
;; went on" means; and the quit was reported. Without the fix the buffer
;; is untouched ("abc") because the loop returned the moment the quit was
;; caught.
(test-equal "a quit raised by the read is reported and the loop goes on"
  "aabc"
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed))
         ;; **Not named `display`**: that is `(scheme write)`'s procedure,
         ;; and a local of that name shadows it for everything in the
         ;; body - measured, the first version died with "Wrong type to
         ;; apply: #<<quitting-display>>" from a call that meant the
         ;; procedure.
         (qd (make <quitting-display>)))
    (parameterize ((*current-frame* frame)
                   (*current-buffer* ed)
                   (*echo-area-buffer* #f)
                   (*frame-list* (list frame))
                   ;; **The empty list, as the other helpers here bind it.**
                   ;; `*buffer-list*` holds `(name . buffer)` *entries* -
                   ;; `(buffer-list)` is `(map cdr ...)` - so a list of
                   ;; bare buffers makes the Buffers menu's update do
                   ;; `(cdr #<buffer>)`.
                   (*buffer-list* '())
                   (current-display qd))
      (with-current-buffer ed (insert "abc"))
      (set-point ed 1)
      (set!test-display-script qd (list #\a))
      (set! %quit-once #t)
      (event-loop frame)
      (with-current-buffer ed
        (buffer-substring-no-properties (point-min) (point-max))))))

(test-end "schemacs_tty_editor_error_loop")

;;--------------------------------------------------------------------
;; The quit is a key here and a raise at the command loop
;;
;; GNU Emacs's `read_char` *answers* a pending C-g - `quit_char`, from its
;; interrupted branch (`keyboard.c:2817`) - and clears `Vquit_flag` only
;; when quitting was inhibited (`:2824`). The raise is
;; `read_key_sequence_vs`'s `maybe_quit ()` (`:12457`), and
;; `read_key_sequence` clears the flag after every key it reads
;; (`:11892`). This tree's `read-key-event` is `read_char` and called
;; `maybe-quit` itself, so a reader such as `read-quoted-char` got a
;; raised quit where Emacs gives it the character: measured at a pty,
;; `C-q C-g` said "Quit" whenever the C-g's SIGINT landed before the
;; read began, instead of inserting a ^G.
;;--------------------------------------------------------------------

(test-begin "schemacs_tty_editor_quit_read")

(test-equal "an inhibited read answers the quit character and clears the flag"
  (list quit-char #f)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed))
         (d (make <test-display>)))
    (parameterize ((*current-frame* frame)
                   (*current-buffer* ed)
                   (*echo-area-buffer* #f)
                   (*frame-list* (list frame))
                   (current-display d)
                   (*inhibit-quit* #t)
                   (*quit-flag* #t))
      (set!test-display-script d (list quit-char))
      (list (read-key-event -1) (*quit-flag*)))))

(test-equal "an uninhibited read answers it and leaves the flag set"
  (list quit-char #t)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed))
         (d (make <test-display>)))
    (parameterize ((*current-frame* frame)
                   (*current-buffer* ed)
                   (*echo-area-buffer* #f)
                   (*frame-list* (list frame))
                   (current-display d)
                   (*inhibit-quit* #f)
                   (*quit-flag* #t))
      (set!test-display-script d (list quit-char))
      (list (read-key-event -1) (*quit-flag*)))))

;; ...and the command loop is where that leftover flag becomes the quit.
;; The key scripted after it still runs, so "the loop goes on" is what is
;; being asserted.
(test-equal "the command loop raises a pending quit, then reads the key"
  "a"
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed))
         (d (make <test-display>)))
    (parameterize ((*current-frame* frame)
                   (*current-buffer* ed)
                   (*echo-area-buffer* #f)
                   (*frame-list* (list frame))
                   (*buffer-list* '())
                   (current-display d)
                   (*inhibit-quit* #f)
                   (*quit-flag* #t))
      (set!test-display-script d (list #\a))
      (event-loop frame)
      (with-current-buffer ed
        (buffer-substring-no-properties (point-min) (point-max))))))

;; ...and `C-q` quotes it: the inhibited first read is what makes a C-g
;; arriving before the read began the character rather than a quit.
(test-equal "quoted-insert inserts a quoted C-g that was already pending"
  "\a"
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed))
         (d (make <test-display>)))
    (parameterize ((*current-frame* frame)
                   (*current-buffer* ed)
                   (*echo-area-buffer* #f)
                   (*frame-list* (list frame))
                   (current-display d)
                   (*inhibit-quit* #f)
                   (*quit-flag* #t))
      (set!test-display-script d (list quit-char))
      (quoted-insert 1)
      (with-current-buffer ed
        (buffer-substring-no-properties (point-min) (point-max))))))

;; The handler records the quit and *then* wakes the wait: the wait returns
;; on the wake byte and reads the flag, so the byte before the flag would
;; lose the quit. Emacs's C handler longjmps out of `pselect` instead; a
;; Scheme handler runs at a safe point and cannot, so the wake is a
;; self-pipe - see `*signal-wake-function*`.
(test-equal "handle-interrupt sets the flag before it wakes the wait"
  '(#t #t)
  (let ((seen #f))
    (parameterize ((*quit-flag* #f)
                   (*signal-wake-function*
                    (lambda () (set! seen (*quit-flag*)))))
      (handle-interrupt 'sigint)
      (list seen (*quit-flag*)))))

(test-end "schemacs_tty_editor_quit_read")

(test-begin "schemacs_tty_editor_interactive_readers")

;; The `s'/`S'/`M' and `n'/`N' interactive codes read the minibuffer, and
;; `command.scm` is below `minibuffer.scm` - so the readers arrive as
;; seams, and a seam that nobody installs fails *at the keypress* with
;; "Interactive specification needs `read-string', which is not
;; installed". `command-tests.scm` stubs both to test the machinery; this
;; is the assertion that a real editor has the real ones, which is the
;; half a stub cannot show.
(test-equal "minibuffer.scm installs the s and n readers" '(#t #t)
            (list (procedure? (*read-string-function*))
                  (procedure? (*read-number-function*))))

;; ...and the four the C, v, x and X codes read with.
(test-equal "minibuffer.scm installs the C, v, x and X readers" '(#t #t #t #t)
            (list (procedure? (*read-command-function*))
                  (procedure? (*read-variable-function*))
                  (procedure? (*read-minibuffer-function*))
                  (procedure? (*eval-minibuffer-function*))))

;; ...and `files.scm` the two the file codes read with.
(test-equal "files.scm installs the f/F/G and D readers" '(#t #t)
            (list (procedure? (*interactive-read-file-name-function*))
                  (procedure? (*interactive-read-directory-name-function*))))

;; ...and the `c' code's reader (keyboard) and the echo clear that goes
;; with it (editfns).
(test-equal "keyboard and editfns install the c code's two" '(#t #t)
            (list (procedure? (*read-char-event-function*))
                  (procedure? (*message-clear-function*))))

;; ...and the two the k and K codes read with.
(test-equal "keyboard.scm installs the k and K readers" '(#t #t)
            (list (procedure? (*read-key-sequence-function*))
                  (procedure? (*read-key-sequence-vector-function*))))

;; ...and the one the a code reads a function name with.
(test-equal "minibuffer.scm installs the a reader" #t
            (procedure? (*interactive-read-function-name-function*)))

;; `special-mode-map` carries `:suppress t`: one `[remap
;; self-insert-command]` binding, plus the digits and `-` kept for prefix
;; arguments (`subr.el:1316`). Measured on Emacs 31.1 in a `special-mode`
;; buffer: `?a` resolves to `undefined`, `?5` to `digit-argument`, `?-` to
;; `negative-argument`.
(test-equal "special-mode-map remaps self-insert to undefined" 'undefined
            (km:%keymap-lookup special-mode-map
                              (vector 'remap 'self-insert-command)))
(test-equal "...and keeps the digits and minus for prefix arguments"
            (list 'digit-argument 'negative-argument)
            (list (km:%keymap-lookup special-mode-map (vector (char->integer #\5)))
                  (km:%keymap-lookup special-mode-map (vector (char->integer #\-)))))
;; ...and the reverse path that made every `[remap ...]` dead: the
;; lookup is handed a *name*, which is a string here.
(test-equal "command-remapping resolves a command name" 'undefined
            (let ((ed (allocate-buffer)))
              (with-current-buffer ed
                (set!buffer-local-keymap ed special-mode-map)
                (command-remapping "self-insert-command"))))

;; ...and `minibuffer.scm` the two the buffer codes read with.
(test-equal "minibuffer.scm installs the b and B readers" '(#t #t)
            (list (procedure? (*interactive-read-existing-buffer-function*))
                  (procedure? (*interactive-read-buffer-function*))))

(test-end "schemacs_tty_editor_interactive_readers")

;;--------------------------------------------------------------------
;; `read-key-sequence`'s answer, and the ESC prefix
;;
;; GNU Emacs's `Fread_key_sequence` answers a string only for events that
;; `make_event_array` (`alloc.c:3691`) can put in one - "characters that
;; are in 0...127", the meta bit discarded. This tree cannot carry the
;; meta bit in a string (a Guile string is Unicode, and Emacs's byte
;; 0xBA for `M-:` would read back as a different character), so a meta
;; event answers a vector. The "all integers" test this replaces called
;; `integer->char` on 134217786 and raised "Value out of range -1 to
;; <1114111>: 134217786" - the reported `C-h k M-:`.
;;
;; A terminal sends `M-:` as ESC then `:`, so the read must fold the ESC
;; prefix into the meta event (`read_key_sequence`'s `meta_prefix_char`
;; step); without it `C-h k` read a lone ESC and described "ESC".
;;--------------------------------------------------------------------

(define (read-keys-answer script vector?)
  ;; A fresh buffer and frame per read: `read-key-event` wants a display,
  ;; and `read-input-event` answers whatever the script holds.
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame) (*current-buffer* ed)
                   (*echo-area-buffer* #f)
                   (*unread-command-events* '()))
      (set! (test-display-script *test-display*) script)
      (if vector?
          (read-key-sequence-vector #f)
          (read-key-sequence #f)))))

(test-begin "schemacs_tty_editor_read_key_sequence")

(test-equal "ESC then : is the meta event, and answers a vector"
  (vector (+ #x8000000 58))
  (read-keys-answer (list #\x1b #\:) #f))

(test-equal "a plain character answers a string"
  "a"
  (read-keys-answer (list #\a) #f))

(test-equal "control characters fit a string, as in make_event_array"
  (string (integer->char 24) (integer->char 6))
  (read-keys-answer (list #\x18 #\x06) #f))

(test-equal "the -vector form always answers a vector"
  (vector 97)
  (read-keys-answer (list #\a) #t))

(test-end "schemacs_tty_editor_read_key_sequence")

;;--------------------------------------------------------------------
;; `read-file-name`'s dialog branch
;;
;; **A menu's or the tool bar's command gets a graphical chooser; a
;; typed key gets the minibuffer.** That is `read-file-name-default`'s
;; branch (`minibuffer.el:4112`) through `next-read-file-uses-dialog-p`
;; (`fileio.c:6574`), whose test is "the last nonmenu event is nil or a
;; cons" - a menu selection's keys are conses, a typed key is not.
;;
;; No terminal has a chooser, so the chooser itself is stubbed here: a
;; `<dialog-display>` is a `<test-display>` that answers
;; `window-system-display?` true and whose `x-file-dialog` records its
;; arguments and answers a fixed name. What is tested is everything
;; above the chooser - the branch, the `dialog-mustmatch` translation,
;; the folder flag, the history write - plus the record
;; `read_key_sequence` makes of what kind of event the last one was.
;; The Gtk dialog below that is checked live; see DEPARTURES.md.
;;--------------------------------------------------------------------

(define-class <dialog-display> (<test-display>))
(define-method (window-system-display? (d <dialog-display>)) #t)

(define %dialog-calls '())
(define-method (x-file-dialog (d <dialog-display>) prompt dir
                              default-filename mustmatch only-dir)
  (set! %dialog-calls
        (cons (list prompt dir default-filename mustmatch only-dir)
              %dialog-calls))
  "/tmp/read-file-name-chose.txt")

(define (with-dialog-stage last-event thunk)
  ;; Run THUNK in a frame on the stub chooser's display, with LAST-EVENT
  ;; as the event that "invoked the command", and answer
  ;; `(THUNK's value recorded-calls)'.
  ;;--------------------------------------------------------------
  (let ((d (make <dialog-display>)))
    (parameterize ((current-display d) (*frame-list* '()) (*current-frame* #f)
                   (*last-nonmenu-event* last-event))
      (let ((frame (new-frame (allocate-buffer) 24 80)))
        (select-frame frame)
        (set! %dialog-calls '())
        (let ((answer (thunk)))
          (list answer %dialog-calls))))))

(test-begin "schemacs_tty_editor_file_dialog")

(test-equal "a menu's Open gets the chooser, with Emacs's five arguments"
  '("/tmp/read-file-name-chose.txt"
    (("Find existing file: " "/tmp/" #f #t #f)))
  (with-dialog-stage
   (cons 'menu-bar-event 'open-file)
   (lambda () (read-file-name "Find existing file: " "/tmp/" #f #t))))

(test-equal "confirm means nil to a dialog, so a new file can be made"
  #f
  (let ((recorded (cadr (with-dialog-stage
                         (cons 'menu-bar-event 'open-file)
                         (lambda () (read-file-name "Find file: " "/tmp/" #f
                                                    'confirm))))))
    (list-ref (car recorded) 3)))

(test-equal "confirm-after-completion means nil too"
  #f
  (let ((recorded (cadr (with-dialog-stage
                         (cons 'menu-bar-event 'open-file)
                         (lambda () (read-file-name "Find file: " "/tmp/" #f
                                                    'confirm-after-completion))))))
    (list-ref (car recorded) 3)))

(test-equal "a real mustmatch stays true"
  #t
  (let ((recorded (cadr (with-dialog-stage
                         (cons 'menu-bar-event 'open-file)
                         (lambda () (read-file-name "Find file: " "/tmp/" #f
                                                    'lambda))))))
    (list-ref (car recorded) 3)))

(test-equal "read-directory-name asks for the folder chooser"
  '("/tmp/" "/tmp/" #f #t)
  (let ((recorded (cadr (with-dialog-stage
                         (cons 'menu-bar-event 'diropen)
                         (lambda () (read-directory-name "Dired (directory): "
                                                         "/tmp/"))))))
    (list (list-ref (car recorded) 1)  ; DIR
          (list-ref (car recorded) 2)  ; DEFAULT-FILENAME
          (list-ref (car recorded) 3)  ; MUSTMATCH
          (list-ref (car recorded) 4)))) ; ONLY-DIR - the predicate's flag

(test-equal "the chosen name goes into file-name-history"
  "/tmp/read-file-name-chose.txt"
  (begin
    (with-dialog-stage (cons 'menu-bar-event 'open-file)
                       (lambda () (read-file-name "Find existing file: "
                                                  "/tmp/" #f #t)))
    (car (history-entries file-name-history))))

;; `dired-read-dir-and-switches` takes `read-directory-name`'s arm when a
;; dialog is about to be used - "so the dialog code knows we want
;; directories. Some dialogs can only select directories or files when
;; popped up, not both" (`dired.el:1124`). Its other arm is
;; `read-file-name`, which a typed `C-x d` keeps, so wildcard completion
;; still works there.
(test-equal "dired's prompt asks for the folder chooser when a dialog is used"
  '("Dired (directory): " #t)
  (let ((recorded (cadr (with-dialog-stage
                         (cons 'menu-bar-event 'diropen)
                         (lambda () (dired-read-dir-and-switches ""))))))
    (list (list-ref (car recorded) 0)    ; PROMPT
          (list-ref (car recorded) 4)))) ; ONLY-DIR

;; `next-read-file-uses-dialog-p` itself, all three shapes of the event:
;; a menu's cons and a mouse event's cons take the dialog, a typed key
;; does not, and nil - "no event at all" - does, as in Emacs.
(test-equal "menu, mouse and keyboard events answer the predicate"
  '(#t #t #f)
  (list (car (with-dialog-stage (cons 'menu-bar-event 'open-file)
                                next-read-file-uses-dialog-p))
        (car (with-dialog-stage '(down-mouse-1 (frame 1 (0 . 0) 0))
                                next-read-file-uses-dialog-p))
        (car (with-dialog-stage 6 next-read-file-uses-dialog-p))))

(test-equal "nil means no event yet, which takes the dialog"
  '(#t)
  (list (car (with-dialog-stage #f next-read-file-uses-dialog-p))))

(test-equal "use-file-dialog nil turns the chooser off"
  '(#f #t)
  (let ((saved use-file-dialog))
    (set! use-file-dialog #f)
    (let ((off (car (with-dialog-stage (cons 'menu-bar-event 'open-file)
                                       next-read-file-uses-dialog-p))))
      (set! use-file-dialog saved)
      (list off
            (car (with-dialog-stage (cons 'menu-bar-event 'open-file)
                                    next-read-file-uses-dialog-p))))))

(test-equal "use-dialog-box nil turns it off as well"
  '(#f)
  (list (parameterize ((*use-dialog-box* #f))
          (car (with-dialog-stage (cons 'menu-bar-event 'open-file)
                                  next-read-file-uses-dialog-p)))))

;; The record `read_key_sequence` makes (`keyboard.c:12216`): a menu's
;; key is a cons and so is a mouse event, while a keyboard key is
;; itself.
(test-equal "a menu's key records its cons"
  '(menu-bar-event . open-file)
  (parameterize ((*last-nonmenu-event* #f))
    (record-nonmenu-event! (cons 'menu-bar-event 'open-file) 'open-file)
    (*last-nonmenu-event*)))

(test-equal "a mouse event records its own posn list"
  '(down-mouse-1 (frame 1 (0 . 0) 0))
  (parameterize ((*last-nonmenu-event* #f))
    (record-nonmenu-event! '(down-mouse-1 (frame 1 (0 . 0) 0)) 'down-mouse-1)
    (*last-nonmenu-event*)))

(test-equal "a keyboard key records the key itself"
  6
  (parameterize ((*last-nonmenu-event* #f))
    (record-nonmenu-event! 6 6)
    (*last-nonmenu-event*)))

(test-end "schemacs_tty_editor_file_dialog")

;;--------------------------------------------------------------------
;; post-command-hook, and its buffer-local entry
;;
;; `cc-mode` is the hook's first local user (`cc-mode.el:764' - "Add a
;; function to post-command-hook which looks for C
;; declarations/definitions so they get fontified" is not it; the hook
;; refreshes the mode line and the stale found-types). What is tested
;; here is the command loop's half: a local entry runs after the
;; command, and only in the buffer that owns it.

(test-begin "schemacs_tty_editor_post_command_hook")
(let* ((ed (allocate-buffer))
       (frame (test-frame ed))
       (log '()))
  (parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
                 (*current-buffer* ed)
                 (*this-command* #f) (*last-command* #f)
                 (*post-command-hook* '()))
    (set-window-buffer! (frame-selected-window frame) ed)
    (with-current-buffer ed (insert "abc"))
    (let ((fn (lambda () (set! log (cons 'ran log)))))
      (add-hook *post-command-hook* fn #f #t)
      (dispatch-key-event frame (char->integer #\d))
      (test-equal "a buffer-local post-command-hook runs after the command"
                  '(ran) log)
      (test-equal "the command itself did run"
                  "abcd"
                  (with-current-buffer ed
                    (buffer-substring-no-properties (point-min) (point-max))))
      ;; The same local entry must not run in a buffer that never made
      ;; one: `hook-value` would merge it from the wrong buffer's slot.
      (let ((other (allocate-buffer)))
        (parameterize ((*current-buffer* other))
          (set-buffer other)
          (set-window-buffer! (frame-selected-window frame) other)
          (dispatch-key-event frame (char->integer #\e))
          (test-equal "and does not run in another buffer" '(ran) log)))
      (remove-hook *post-command-hook* fn #t)
      (dispatch-key-event frame (char->integer #\f))
      (test-equal "after remove-hook LOCAL it no longer runs" '(ran) log))))
(test-end "schemacs_tty_editor_post_command_hook")


;;--------------------------------------------------------------------
;; Abbreviations through the real self-insert path, and TAB
;;
;; `internal_self_insert` expands an abbreviation when the character
;; being typed is not a word constituent and the one before it is
;; (`cmds.c:412'). The TAB binding is Emacs's `indent-for-tab-command`
;; now, which inserts a tab where `indent-relative` would not move and
;; reindents where it would - both measured on Emacs 31.1 first.

(test-begin "schemacs_tty_editor_abbrev_and_tab")
(let* ((tbl (make-abbrev-table))
       (ed (allocate-buffer))
       (frame (test-frame ed)))
  (define-abbrev tbl "tt" "testing")
  (parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
                 (*current-buffer* ed)
                 (*this-command* #f) (*last-command* #f))
    (set-window-buffer! (frame-selected-window frame) ed)
    (set!local-abbrev-table tbl)
    (set!abbrev-mode-variable! #t)
    (dispatch-key-event frame (char->integer #\t))
    (dispatch-key-event frame (char->integer #\t))
    (dispatch-key-event frame (char->integer #\space))
    (test-equal "a typed abbreviation expands on the following space"
                "testing "
                (with-current-buffer ed
                  (buffer-substring-no-properties (point-min) (point-max))))))

(let* ((ed (allocate-buffer))
       (frame (test-frame ed)))
  (parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
                 (*current-buffer* ed)
                 (*this-command* #f) (*last-command* #f))
    (set-window-buffer! (frame-selected-window frame) ed)
    (dispatch-key-event frame 9)
    (test-equal "TAB on an empty line inserts a tab (Emacs 31.1)"
                "\t"
                (with-current-buffer ed
                  (buffer-substring-no-properties (point-min) (point-max))))
    (test-equal "and point is after it" 2
                (with-current-buffer ed (point)))))

(let* ((ed (allocate-buffer))
       (frame (test-frame ed)))
  (parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
                 (*current-buffer* ed)
                 (*this-command* #f) (*last-command* #f))
    (set-window-buffer! (frame-selected-window frame) ed)
    (with-current-buffer ed (insert "    abc\n") (goto-char 9))
    (dispatch-key-event frame 9)
    (test-equal "TAB on an indented blank line reindents it (Emacs 31.1)"
                "    abc\n    "
                (with-current-buffer ed
                  (buffer-substring-no-properties (point-min) (point-max))))
    (test-equal "leaving point at the indentation's end" 13
                (with-current-buffer ed (point)))))

(test-end "schemacs_tty_editor_abbrev_and_tab")

;;--------------------------------------------------------------------
;; `pos-visible-in-window-p`'s PARTIALLY and POS t
;;
;; The measured groups below are Emacs 31.1's own answers, taken in an
;; `emacs -nw` pty with a window of 16 text rows over the same 100-line
;; buffer. `(new-frame ed 19 80)` is that geometry here: a 19-row frame
;; with the menu-bar row above the window and the minibuffer below
;; leaves the window 17 rows, its mode line one, and the text area 16.
;; The glyph-matrix group reads the same rule through the matrix arm,
;; at the 21 rows `render!` gives the window when it takes the test
;; display's size; the last two groups need a row taller than a
;; terminal's one cell and use a synthetic face height.
;;--------------------------------------------------------------------

(test-begin "schemacs_ncurses_editor_pos_visible")

(define (with-pos-visible-frame thunk)
  (parameterize ((*buffer-list* '()) (*current-buffer* #f)
                 (*echo-area-buffer* #f) (*last-command* #f))
    (let* ((ed (allocate-buffer))
           (frame (new-frame ed 19 80)))
      (parameterize ((*current-frame* frame))
        (set-buffer ed)
        (let loop ((i 0))
          (when (< i 100)
            (insert "line ")
            (insert (if (< i 10) "0" ""))
            (insert (number->string i))
            (insert " abcdefghijklmnopqrstuvwxyz\n")
            (loop (+ i 1))))
        (goto-char 1)
        (thunk ed frame (frame-selected-window frame))))))

(test-equal "a fully visible position answers Emacs's two-element (X Y) list"
  '((0 0) (9 2) (0 14) (34 15))
  (with-pos-visible-frame
   (lambda (ed frame w)
     (map (lambda (p) (pos-visible-in-window-p p w #t))
          (list 1 80 491 560)))))

(test-equal "the row after the last one that fits is not visible"
  '(#t #f #f #f)
  (with-pos-visible-frame
   (lambda (ed frame w)
     (list (pos-visible-in-window-p 560 w)
           (pos-visible-in-window-p 561 w)
           (pos-visible-in-window-p 700 w)
           (pos-visible-in-window-p (point-max) w)))))

;; PARTIALLY does not conjure a position that is wholly below the
;; window: Emacs answers nil for all three of these.
(test-equal "PARTIALLY is nil, not a list, for positions out of view"
  '(#f #f #f)
  (with-pos-visible-frame
   (lambda (ed frame w)
     (list (pos-visible-in-window-p 561 w #t)
           (pos-visible-in-window-p 700 w #t)
           (pos-visible-in-window-p (point-max) w #t)))))

(test-equal "POS t is the first position of the last visible row"
  '((0 15) #t)
  (with-pos-visible-frame
   (lambda (ed frame w)
     (list (pos-visible-in-window-p #t w #t)
           (pos-visible-in-window-p #t w)))))

(test-equal "POS t is point-max when the buffer ends before the window does"
  '((0 5) #t (0 5))
  (parameterize ((*buffer-list* '()) (*current-buffer* #f)
                 (*echo-area-buffer* #f) (*last-command* #f))
    (let* ((ed (allocate-buffer))
           (frame (new-frame ed 19 80)))
      (parameterize ((*current-frame* frame))
        (set-buffer ed)
        (let loop ((i 0))
          (when (< i 5)
            (insert "line ")
            (insert (if (< i 10) "0" ""))
            (insert (number->string i))
            (insert " abcdefghijklmnopqrstuvwxyz\n")
            (loop (+ i 1))))
        (goto-char 1)
        (let ((w (frame-selected-window frame)))
          (list (pos-visible-in-window-p #t w #t)
                (pos-visible-in-window-p #t w)
                (pos-visible-in-window-p (point-max) w #t)))))))

(test-equal "a horizontally scrolled position is visible with a negative X"
  '((-10 0) (22 0) (1 2))
  (with-pos-visible-frame
   (lambda (ed frame w)
     (set-window-hscroll! w 10)
     (map (lambda (p) (pos-visible-in-window-p p w #t))
          (list 1 33 82)))))

;; The redisplay resizes this frame to the test display's 24 rows (the
;; 19 was only the initial size), so the text area is 21 rows here and
;; the answers move with it. This is the glyph-matrix arm of the
;; geometry - the rows carry their own y and height - and the fallback
;; arm above was measured to agree.
(test-equal "the drawn glyph matrix gives the same answers"
  '(21 (0 16) (34 19) (0 20) #f)
  (with-pos-visible-frame
   (lambda (ed frame w)
     (render! frame)
     (list (window-body-height w)
           (pos-visible-in-window-p 561 w #t)
           (pos-visible-in-window-p 700 w #t)
           (pos-visible-in-window-p #t w #t)
           (pos-visible-in-window-p 736 w #t)))))

;; **A row taller than the frame's character height** is what
;; `text-scale-mode` produces, and a terminal's rows are all one cell
;; tall, so no Emacs tty can be asked for this table. The display below
;; answers every face a three-pixel row; the arithmetic being pinned is
;; `pos_visible_p`'s (`xdisp.c:1693`): a row of height 3 whose top is 15
;; in a 16-pixel text area is off by 2 at the bottom, shows 1 pixel, and
;; is row 5. It is also the case that found a crash in the row walk
;; (`list-ref` with index -1 when a line's first row did not fit), so
;; this group is that regression test as well as the six-element
;; answer: the crossing row is built, `window-end` is its end, and the
;; drawing layer clips it.
(define-class <tall-row-display> (<test-display>))

(define-method (face-metrics (d <tall-row-display>) attrs)
  (cons 1 2))

(define (with-tall-row-frame thunk)
  (parameterize ((*buffer-list* '()) (*current-buffer* #f)
                 (*echo-area-buffer* #f) (*last-command* #f))
    (let* ((display (make <tall-row-display> #:rows 19))
           (ed (allocate-buffer)))
      (parameterize ((current-display display))
        (let ((frame (new-frame ed 19 80)))
          (parameterize ((*current-frame* frame))
            (set-buffer ed)
            (let loop ((i 0))
              (when (< i 20)
                (insert "0123456789\n")
                (loop (+ i 1))))
            (goto-char 1)
            (thunk ed frame (frame-selected-window frame))))))))

(test-equal "a row cut at the text area's bottom answers the six-element list"
  '((0 12) (0 15 0 2 1 5) #f (4 15 0 2 1 5))
  (with-tall-row-frame
   (lambda (ed frame w)
     (list (pos-visible-in-window-p 45 w #t)
           (pos-visible-in-window-p 56 w #t)
           (pos-visible-in-window-p 56 w)
           (pos-visible-in-window-p 60 w #t)))))

(test-equal "POS t with a partially visible last row is nil unless PARTIALLY"
  '(#f (0 15 0 2 1 5) 67)
  (with-tall-row-frame
   (lambda (ed frame w)
     (render! frame)
     (list (pos-visible-in-window-p #t w)
           (pos-visible-in-window-p #t w #t)
           (window-end w)))))

(test-end "schemacs_ncurses_editor_pos_visible")

;;----------------------------------------------------------------
;; The debugger, through the command loop's error hook
;;----------------------------------------------------------------
;;
;; `with-debugger` is the tree's spelling of `signal_or_quit`'s
;; `maybe_call_debugger` call (`eval.c:2043`), and `debug` - the real one,
;; with its `*Backtrace*` buffer and recursive edit - is entered from it.
;; The debugger's own keys are read through the scripted display, so `c`
;; and `q` are real key events, and what this pins is the entry, the
;; buffer and the two ways out. `test/core/debug-test.scm` pins the
;; decisions; neither would see the other's bugs.

(define (debugger-run keys)
  ;; Raise inside `with-debugger` with KEYS scripted for the debugger, and
  ;; answer (RESULT MODE-NAME READ-ONLY CONTENTS): RESULT is the error the
  ;; guard caught, or #f when `q` discarded it; the rest is the
  ;; `*Backtrace*` buffer as the debugger left it.
  ;;--------------------------------------------------------------
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame)
                   (*current-buffer* #f)
                   (*buffer-list* '())
                   (*echo-area-buffer* #f)
                   (*last-command* #f)
                   (debug-on-error #t))
      (with-current-buffer ed (insert "hello"))
      (set!test-display-script *test-display* keys)
      (let ((result (guard (e (else e))
                      (with-debugger (lambda () (error "Debug probe"))))))
        (let ((b (get-buffer "*Backtrace*")))
          (list result
                (and b (with-current-buffer b
                         (list (mode-name)
                               (buffer-read-only? (current-buffer))
                               (buffer-string))))))))))

(test-begin "schemacs_ncurses_editor_debugger")

(test-assert "the debugger's c continues, and the error is re-raised"
  (let ((r (debugger-run (list #\c))))
    (and (not (eq? (car r) #f))
         (let ((b (cadr r)))
           (and b
                (string=? (car b) "Debugger")
                (cadr b)
                (and (string-contains (caddr b)
                                      "Debugger entered--Scheme error: Debug probe")
                     #t))))))

(test-assert "the debugger's q discards the error and keeps its buffer"
  (let ((r (debugger-run (list #\q))))
    (and (eq? (car r) #f)
         (let ((b (cadr r)))
           (and b
                (string=? (car b) "Debugger")
                (string-contains (caddr b) "Debug probe"))))))

(test-end "schemacs_ncurses_editor_debugger")


;;----------------------------------------------------------------
;; `recursion-depth` (`keyboard.c:12890`): command_loop_level +
;; minibuf_level. Emacs 31.1's own answers, measured in a pty with the
;; same three situations: an ordinary command 0, a command run from a
;; prompt 1, and a command run from `(recursive-edit)` 1.
;;----------------------------------------------------------------

(define %recursion-depth-seen #f)

(define-command (test-record-recursion-depth)
  "Record `(recursion-depth)` and leave the recursive edit."
  (interactive)
  (set! %recursion-depth-seen (recursion-depth))
  (exit-recursive-edit))

(km:define-key *default-keymap* (kbd "C-c z") test-record-recursion-depth)

(test-begin "schemacs_ncurses_editor_recursion_depth")

(test-equal "an ordinary command sees depth 0"
  0
  (recursion-depth))

(test-equal "a command run from (recursive-edit) sees depth 1, and 0 after it"
  '(1 0)
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame)
                   (*current-buffer* ed)
                   (*buffer-list* '())
                   (*unread-command-events* '()))
      (set! %recursion-depth-seen #f)
      (set! (test-display-script *test-display*)
            (list (integer->char 3) #\z))
      (recursive-edit)
      (list %recursion-depth-seen (recursion-depth)))))

(test-equal "a prompt is depth 1"
  1
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed))
         (seen #f))
    (parameterize ((*current-frame* frame)
                   (*current-buffer* ed)
                   (*buffer-list* '())
                   (*unread-command-events* '())
                   (*minibuffer-setup-hook*
                    (list (lambda () (set! seen (recursion-depth))))))
      (set! (test-display-script *test-display*)
            (list #\a #\b #\c 'return))
      (read-from-minibuffer "X: ")
      seen)))

(test-end "schemacs_ncurses_editor_recursion_depth")

(test-begin "schemacs_ncurses_editor_this_command")
;;--------------------------------------------------------------
;; GNU Emacs sets `Vthis_command = cmd' *before* running
;; `pre-command-hook' and runs `Vthis_command` **after** it
;; (`keyboard.c:1493`, `:1539`) - so a pre-command function may replace
;; the command about to run. Transient is built on it: its pre-command
;; turns the real command into `transient-noop`, `transient-undefined`
;; or a wrapped suffix. `this-original-command` keeps the binding the
;; key actually had (`:1493`).
;;--------------------------------------------------------------
(define-command (tty-loop-replaced-command uarg)
  "Insert `X' - unless the pre-command hook replaces this command."
  (interactive "p")
  (insert "X"))

(define-command (tty-loop-replacing-command uarg)
  "Insert `Y' - what the pre-command hook runs instead."
  (interactive "p")
  (insert "Y"))

(define tty-loop-C-c (integer->char 3))
(km:define-key *default-keymap* (kbd "C-c r") tty-loop-replaced-command)

(define (tty-loop-replace-hook)
  ;; The pre-command function the test below installs: the replacement
  ;; of `keyboard.c:1539`.
  (when (eq? (*this-command*) tty-loop-replaced-command)
    (*this-command* tty-loop-replacing-command)))

(test-equal "without the hook, the key's own command runs"
  "X"
  (car (run-keys "" (list tty-loop-C-c #\r))))

(test-equal "a pre-command hook replaces the command the loop runs"
  (list "Y" tty-loop-replaced-command)
  (dynamic-wind
   (lambda () (add-hook *pre-command-hook* tty-loop-replace-hook))
   (lambda ()
     (let ((text (car (run-keys "" (list tty-loop-C-c #\r)))))
       (list text (*this-original-command*))))
   (lambda () (remove-hook *pre-command-hook* tty-loop-replace-hook))))

(test-equal "and with the hook removed the original command runs again"
  "X"
  (car (run-keys "" (list tty-loop-C-c #\r))))

(test-end "schemacs_ncurses_editor_this_command")

(test-begin "schemacs_ncurses_editor_error_function")
;;--------------------------------------------------------------
;; Two `keyboard.c' primitives transient's runtime reads:
;; `this-command-keys-vector` (its premature-post-command test compares
;; the chord with `[]`) and `command-error-function` (its quit kludge
;; advises the value). Emacs 31.1 measured: the three readers answer a
;; string, a vector and a vector for the same recorded chord, and an
;; unhandled error calls the hook with data whose car is the condition
;; symbol.
;;--------------------------------------------------------------
(test-equal "the three key readers of a recorded chord"
  (list #t "a" #t #t)
  (parameterize ((*this-command-keys* (vector 97)))
    (list (vector? (this-command-keys-vector))
          (this-command-keys)
          (vector? (this-single-command-keys))
          (equal? (this-command-keys-vector) #(97)))))

(test-equal "an unhandled error is reported through command-error-function"
  'error
  (let ((old command-error-function)
        (seen 'none))
    (dynamic-wind
     (lambda ()
       (set! command-error-function
             (lambda (data context signal)
               (set! seen (car data))
               #f)))
     (lambda ()
       ;; C-f at the end of an empty buffer signals `end-of-buffer';
       ;; the command loop guards it and reports it here.
       (run-keys "" (list C-f))
       seen)
     (lambda () (set! command-error-function old)))))

(define-command (tty-quit-signal-command uarg)
  "Signal a quit, for the error hook's quit arm."
  (interactive "p")
  (signal-quit))
(km:define-key *default-keymap* (kbd "C-c q") tty-quit-signal-command)

(test-equal "a quit's data car is `quit'"
  'quit
  (let ((old command-error-function)
        (seen 'none))
    (dynamic-wind
     (lambda ()
       (set! command-error-function
             (lambda (data context signal)
               (set! seen (car data))
               #f)))
     (lambda ()
       (run-keys "" (list tty-loop-C-c #\q))
       seen)
     (lambda () (set! command-error-function old)))))

(test-end "schemacs_ncurses_editor_error_function")


;;----------------------------------------------------------------------
;; A wholly invisible line takes no screen row - `handle_invisible_prop`
;; (`xdisp.c:5206`): its newlines are hidden too, so the display closes
;; the run up. `window-line-rows-at` must answer 0 for such a line, or
;; every walk that counts display rows (the scroll decision, the echo
;; area's height, `last-visible-line-start`) overcounts by the number of
;; collapsed lines and - measured on the Magit status buffer - recentres
;; the window on every `C-n` past a collapsed section.
(test-begin "schemacs_ncurses_editor_invisible_rows")
(let* ((ed (allocate-buffer))
       (frame (new-frame ed 9 24)))
  (parameterize ((*current-frame* frame) (*current-buffer* ed)
                 (*echo-area-buffer* #f))
    (set-window-buffer! (frame-selected-window frame) ed)
    (let ((w (frame-selected-window frame)))
      (with-current-buffer ed
        (insert "a\nb\nc\nd\ne\nf\ng\nh\ni\nz\n")
        ;; lines 2..9 are wholly invisible, newlines included
        (put-text-property 3 19 'invisible #t))
      (test-equal "a hidden line has no rows; a visible one has its own"
        '(1 0 0 0 0 0 0 0 0 1)
        (map (lambda (p) (window-line-rows-at w p))
             '(1 3 5 7 9 11 13 15 17 19)))
      ;; Point is on the first visible line after the hidden block. The
      ;; row walk from the window start must see one visible row above
      ;; it, not one per hidden line, so it is on screen and the start
      ;; does not move. Before the fix the walk counted nine rows and
      ;; recentred.
      (set-window-point! w 19)
      (scroll-to-cursor! w)
      (test-equal "a hidden block above point does not make the window scroll"
        1 (window-start w))
      (test-equal "and the cursor is on screen" #t
        (pos-visible-in-window-p 19 w)))))

(test-end "schemacs_ncurses_editor_invisible_rows")


;;----------------------------------------------------------------------
;; `beginning-of-buffer` (`simple.el:1388`) moves point and pushes the
;; mark; it does not write the window's start. The version it replaces
;; called `set-window-start!`, which sets `w->update_mode_line` - so
;; every `M-<` rebuilt the frame's menu bar, and in a Magit buffer that
;; was seconds for a command that should be instant.
(test-begin "schemacs_ncurses_editor_buffer_moves")
(let* ((ed (allocate-buffer))
       (frame (new-frame ed 9 24)))
  (parameterize ((*current-frame* frame) (*current-buffer* ed)
                 (*echo-area-buffer* #f))
    (set-window-buffer! (frame-selected-window frame) ed)
    (let ((w (frame-selected-window frame)))
      (with-current-buffer ed
        (insert (let loop ((i 20) (acc ""))
                  (if (zero? i)
                      acc
                      (loop (- i 1)
                            (string-append (number->string i) "\n" acc)))))
        (goto-char 30))
      (let ((start-before (window-start w)))
        (set-update-mode-lines! #f)
        (beginning-of-buffer)
        (test-equal "M-< moves point to the beginning" 1 (with-current-buffer ed (point)))
        (test-equal "and leaves the window start to the redisplay"
          start-before (window-start w))
        (test-equal "and does not ask for the menu bar to be rebuilt"
          #f (update-mode-lines?))))))

(test-end "schemacs_ncurses_editor_buffer_moves")


;;----------------------------------------------------------------------
;; The mouse wheel: `mwheel.el`'s bindings, installed by the mode at
;; load, and `mwheel-scroll` over a real window. The front-end half (a
;; Gtk scroll-event becoming `(wheel-up POSN)`) is pgtk.scm's; this is
;; the command the binding reaches.
(test-begin "schemacs_ncurses_editor_mouse_wheel")
(let* ((ed (allocate-buffer))
       (frame (new-frame ed 24 80)))
  (parameterize ((*current-frame* frame) (*current-buffer* ed)
                 (*echo-area-buffer* #f))
    (set-window-buffer! (frame-selected-window frame) ed)
    (with-current-buffer ed
      (insert (let loop ((i 100) (acc ""))
                (if (zero? i)
                    acc
                    (loop (- i 1)
                          (string-append (number->string i) "\n" acc))))))
    (let ((w (frame-selected-window frame)))
      (test-assert "mouse-wheel-mode is on before any wheel turns"
        (mouse-wheel-mode-variable))
      (test-assert "the wheel's event is bound to mwheel-scroll"
        (eq? mwheel-scroll (key-binding (vector 'wheel-down))))
      (let ((start (window-start w)))
        (mwheel-scroll (list 'wheel-down (posn-at-x-y 5 5 frame)))
        (test-assert "a wheel-down event scrolls the selected window"
          (> (window-start w) start))))))

(test-end "schemacs_ncurses_editor_mouse_wheel")

;;------------------------------------------------------------------
;; ESC ESC ESC - the literal escape chain (`bindings.el:1222')
;;------------------------------------------------------------------
;; The tree folds a terminal's ESC into the meta bit at read time, which
;; would make the second ESC an M-ESC. When the raw pair is a prefix in
;; the active maps the pair is dispatched literally instead, so the third
;; ESC completes `keyboard-escape-quit'. These drive the display path
;; (`dispatch-input-event'), which is the one both front ends use.

(test-begin "schemacs_ncurses_editor_escape_chain")

(define (escape-chain-run count thunk)
  ;; A fresh buffer, region active, COUNT ESCs through the display path.
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
                   (*buffer-list* '()) (*current-buffer* #f)
                   (*last-command* #f) (*this-command* #f))
      (with-current-buffer ed (insert "abc"))
      (set-point ed (buffer-beg ed))
      (set-mark (buffer-beg ed))
      (activate-mark)
      (let ((before (region-active-p)))
        (let loop ((i 0))
          (if (< i count)
              (begin (dispatch-input-event frame 27) (loop (+ i 1)))
              #f))
        (thunk frame before)))))

;; `last-command` is the *symbol* the keymap holds, as Emacs's is; the
;; command's procedure is not what it records for a symbol binding.
(test-equal "ESC ESC ESC runs keyboard-escape-quit and clears the region"
  (list #t #f 'keyboard-escape-quit)
  (escape-chain-run
   3
   (lambda (frame before)
     (list before (region-active-p) (*last-command*)))))

(test-assert "two ESCs leave the literal prefix waiting, not M-ESC"
  (escape-chain-run
   2
   (lambda (frame before)
     (and (frame-keymap-state frame)
          (not (*last-command*))))))

(test-end "schemacs_ncurses_editor_escape_chain")

;;------------------------------------------------------------------
;; `window-line-height` (`window.c:2048')
;;------------------------------------------------------------------
;; The C returns (HEIGHT VPOS YPOS OFFBOT) in pixels for a text line,
;; the cursor's line (LINE nil), `mode-line`/`tab-line`, or a negative
;; line counted from the window's bottom. A one-cell-high test display
;; makes the expected rows literal; Emacs on a terminal answers the
;; same shape (its body is one row shorter because its echo area is a
;; window).

(test-begin "schemacs_ncurses_editor_window_line_height")

(define (wlh-frame!)
  ;; A frame over "aaa\nbbb\nccc\n" with point at the start, rendered; the
  ;; window is the answer. Call inside the frame parameters below.
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
                   (*frame-list* (list frame)))
      (set-window-buffer! (frame-selected-window frame) ed)
      (*current-buffer* ed)
      (with-current-buffer ed
        (insert "aaa\nbbb\nccc\n")
        (goto-char 1))
      (redisplay-frames!)
      (cons frame (frame-selected-window frame)))))

(define (wlh-query thunk)
  (let ((pair (wlh-frame!)))
    (parameterize ((*current-frame* (car pair)))
      (thunk (cdr pair)))))

(test-equal "line 0" '(1 0 0 0)
  (wlh-query (lambda (w) (window-line-height 0))))
(test-equal "line 1" '(1 1 1 0)
  (wlh-query (lambda (w) (window-line-height 1))))
(test-equal "line 2" '(1 2 2 0)
  (wlh-query (lambda (w) (window-line-height 2))))
(test-equal "line 3 (the empty line a final newline starts)" '(1 3 3 0)
  (wlh-query (lambda (w) (window-line-height 3))))
(test-equal "the cursor's own line (LINE nil)" '(1 0 0 0)
  (wlh-query (lambda (w) (window-line-height #f))))
(test-equal "a negative line is counted from the bottom"
  '(1 20 20 0)
  (wlh-query (lambda (w) (window-line-height -1))))
(test-equal "the mode line sits at the text bottom"
  '(1 0 21 0)
  (wlh-query (lambda (w) (window-line-height 'mode-line))))
(test-equal "no tab line asks about nothing" #f
  (wlh-query (lambda (w) (window-line-height 'tab-line))))

(test-end "schemacs_ncurses_editor_window_line_height")


;; GNU Emacs's `(margin SIDE [STRING])' display specification
;; (`handle_single_display_spec', `xdisp.c:6465') draws its string in a
;; window's display margin on a window-system frame and nothing at all on
;; a text terminal - and either way the text it covers produces no
;; character glyph. **Magit's log/status margin overlay is a one-character
;; `"o"' with this very spec** (`magit-margin.el:181'), so a renderer that
;; draws the carrier puts an "o" inside every commit hash
;; ("ao3ef1c4"). This tree carries no display margins; the carrier must
;; still be suppressed.
(test-begin "schemacs_ncurses_editor_display_margin")
(test-assert "the carrier of a margin display spec is not drawn"
  (let* ((frame (test-frame (allocate-buffer)))
         (ed (frame-editor frame)))
    (with-current-buffer ed
      (insert "a3ef1c4 master\n")
      (let ((o (make-overlay 2 8 #f #t)))
        (overlay-put o 'before-string
                     (propertize "o" 'display
                                 (list (list 'margin 'right-margin) " ")))))
    (parameterize ((*current-frame* frame))
      (render! frame)
      (let ((row-text (apply string-append
                             (map car (test-display-glyphs *test-display*)))))
        (and (not (string-contains row-text "ao3ef1c4"))
             (string-contains row-text "a3ef1c4 master")
             #t)))))

(test-assert "the same spec in buffer text is not drawn either"
  (let* ((frame (test-frame (allocate-buffer)))
         (ed (frame-editor frame)))
    (with-current-buffer ed
      (insert "ab")
      (add-text-properties 2 3 (list 'display
                                     (list (list 'margin 'right-margin)
                                           " "))
                           ed))
    (parameterize ((*current-frame* frame))
      (render! frame)
      (let ((row-text (apply string-append
                             (map car (test-display-glyphs *test-display*)))))
        ;; The spec's character is replaced, and on a terminal the margin
        ;; area has no width - so "ab" is drawn as "a" plus the padding.
        (and (not (string-contains row-text "ab"))
             #t)))))
(test-end "schemacs_ncurses_editor_display_margin")


;; With margins actually carried, a `(margin SIDE "STRING")' display
;; spec's string is drawn in the margin area and the text area starts
;; after the left margin. Emacs 31.1 in a pty with margins 3 and
;; "abcdef" carrying `(margin right-margin "XYZ")` on the 'b' draws
;; `   acdef ... XYZ` - text from column 3, the string in the right
;; margin's first columns.
(test-begin "schemacs_ncurses_editor_display_margins")
(let* ((frame (test-frame (allocate-buffer)))
       (ed (frame-editor frame)))
  (with-current-buffer ed
    (insert "abcdef\n")
    (add-text-properties 2 3
                         (list 'display (list (list 'margin 'right-margin)
                                              "XYZ"))))
  (parameterize ((*current-frame* frame))
    (set-window-margins (frame-selected-window frame) 3 3)
    (render! frame)
    (let* ((runs (test-display-glyphs *test-display*))
           (find (lambda (pred)
                   (let loop ((rs runs))
                     (cond ((null? rs) #f)
                           ((pred (car rs)) (car rs))
                           (else (loop (cdr rs))))))))
      (test-equal "the right margin string is drawn in the right margin area"
        (list "XYZ" 77)
        (let ((r (find (lambda (run) (string-contains (car run) "XYZ")))))
          (and r (list (car r) (caddr r)))))
      (test-equal "the text area starts after the left margin"
        (list 3 #t)
        (let ((r (find (lambda (run) (string-contains (car run) "acdef")))))
          (and r (list (caddr r) #t))))
      (test-equal "the left margin's own run starts at column 0"
        0
        (let ((r (find (lambda (run) (and (= (cadr run) 1)
                                           (string=? (car run) "   "))))))
          (and r (caddr r)))))
    ;; Removing the display spec clears the margin string: the row's
    ;; margin-area glyphs are part of the row, and `update_marginal_area`
    ;; clears the area to its edge.
    (with-current-buffer ed
      (remove-list-of-text-properties 2 3 '(display))
      ;; The display's record accumulates; start the second render from an
      ;; empty record so the assertion reads what this render drew.
    (set!test-display-glyphs *test-display* '())
    (parameterize ((*current-frame* frame))
      (render! frame)
      (test-assert "a removed margin string is not left on the row"
        ;; `update_text_area` skips glyphs both rows share, so the unchanged
        ;; text area is not written again; what this render writes for the
        ;; row is its margin areas' blanks, and no "XYZ".
        (let loop ((rs (test-display-glyphs *test-display*)) (blank? #f)
                   (bad #f))
          (cond ((null? rs) (and blank? (not bad)))
                ((string-contains (car (car rs)) "XYZ")
                 (loop (cdr rs) blank? #t))
                ((string=? (car (car rs)) "   ")
                 (loop (cdr rs) #t bad))
                (else (loop (cdr rs) blank? bad)))))))))
(test-end "schemacs_ncurses_editor_display_margins")


;;--------------------------------------------------------------------
;; `update_text_area` skips glyphs both rows share (`dispnew.c:4817`)
;;--------------------------------------------------------------------
;; The second redisplay of a line with one changed character writes that
;; character's run, not the whole row: the common prefix and suffix are
;; equal glyphs and are left on the screen.
(test-begin "schemacs_ncurses_editor_update_text_area")
(let* ((frame (test-frame (allocate-buffer)))
       (ed (frame-editor frame)))
  (with-current-buffer ed (insert "abcdef\n"))
  (parameterize ((*current-frame* frame))
    (render! frame)
    (set!test-display-glyphs *test-display* '())
    (with-current-buffer ed
      (delete-region 4 5)
      (goto-char 4)
      (insert "X"))
    (render! frame)
    (let ((runs (test-display-glyphs *test-display*)))
      ;; The mode line is redrawn too (the buffer became modified); the
      ;; changed character is the run "X" on the text row.
      (let ((x-run (let loop ((rs runs))
                     (cond ((null? rs) #f)
                           ((string-contains (car (car rs)) "X") (car rs))
                           (else (loop (cdr rs)))))))
        (test-equal "only the changed glyph is written"
          "X"
          (and x-run (car x-run)))
        (test-equal "at the changed buffer column"
          3
          (and x-run (caddr x-run)))
        (test-assert "the common prefix and suffix are not rewritten"
          (let loop ((rs runs))
            (cond ((null? rs) #t)
                  ((or (string-contains (car (car rs)) "abc")
                       (string-contains (car (car rs)) "def"))
                   #f)
                  (else (loop (cdr rs))))))))))
(test-end "schemacs_ncurses_editor_update_text_area")


;;--------------------------------------------------------------------
;; `read-char-exclusive` (`keyboard.c:11324`): non-character events are
;; ignored, not errors; the answer is an integer event code.
;;--------------------------------------------------------------------
(test-begin "schemacs_ncurses_editor_read_char_exclusive")
(test-equal "read-char-exclusive skips a non-character event"
  120
  (let* ((ed (allocate-buffer))
         (frame (test-frame ed)))
    (parameterize ((*current-frame* frame)
                   (*current-buffer* ed)
                   (*buffer-list* '())
                   (*unread-command-events* '()))
      (set! (test-display-script *test-display*) (list 'up #\x))
      (read-char-exclusive))))
(test-end "schemacs_ncurses_editor_read_char_exclusive")
