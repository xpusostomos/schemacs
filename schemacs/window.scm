(define-library (schemacs window)
  ;; This library mirrors GNU Emacs's `window.el': the window commands -
  ;; `split-window-below' (C-x 2), `split-window-right' (C-x 3),
  ;; `delete-window' (C-x 0), `delete-other-windows' (C-x 1) and
  ;; `other-window' (C-x o) - and the geometry they work in.
  ;;
  ;; The window *record* and its geometry queries are in
  ;; `(schemacs frame)', which is `window.c`'s half (`window-edges',
  ;; `window-body-height', `window-right-border?'); what is here is the
  ;; half that makes and removes windows.
  ;;
  ;; **The window tree is Emacs's**: a window's `parent` is an internal
  ;; window holding a list of children, `split-window` puts a new window
  ;; in the combination it belongs to when the C's `combination_limit`
  ;; rule says so, and `delete-window` asks that parent which sibling
  ;; takes the space over. What is left of the old flat-list model is
  ;; the *direction* of a combination: it is read off the children's
  ;; rectangles, because this record has no `w->horizontal`
  ;; (`window-stacked?`, `frame.scm`). Everything that would be
  ;; ambiguous with one child - the axis of a combination about to lose
  ;; its second-to-last window - is read before the tree is changed, as
  ;; the C reads `WINDOW_HORIZONTAL_COMBINATION_P (p)` before unlinking.
  ;;
  ;; See LAYOUT-PLAN.txt for the rule this library is a step of.

  (import
    ;; `define-custom' - the C variables `cus-start.el' makes
    ;; customizable (see the declaration below).
    (only (schemacs custom) define-custom)
    (scheme base)
    (scheme char)
    ;; `split-window-below' and `split-window-right' take an optional
    ;; size, which is a `case-lambda'.
    (scheme case-lambda)
    (only (schemacs command) define-alias
          current-prefix-arg define-command uarg->integer)
    ;; `cursor-in-echo-area` is `dispnew.c`'s and is re-exported here; the
    ;; redisplay that reads it is above this library, not below.
    (only (schemacs dispnew) *cursor-in-echo-area*)
    (only (schemacs marker) build-marker copy-marker marker-position
          set-marker make-marker markerp marker-last-position unchain-marker)
    ;; `catch`/`throw` is the C's `throw 'found`; Guile's escape
    ;; continuation is `let/ec`.
    (only (ice-9 control) let/ec)
    ;; The saved vector's parent/prev indices are looked up in a hash
    ;; table of window to index, as the C's `temslot` is a number in the
    ;; window and the lookup there is free. Guile's hash tables are not
    ;; `(scheme base)`'s.
    ;; `exact->inexact`/`inexact->exact` are Guile's: the resize engine
    ;; keeps the normal sizes as floats, as the C's `w->normal_lines` and
    ;; `w->normal_cols` are.
    (only (guile) make-hash-table hashq-ref hashq-set! exact->inexact inexact->exact
          caddr cdddr)
    (only (ice-9 control) let/ec)
    ;; `switch-to-prev-buffer-skip-regexp` is matched against a buffer
    ;; name: `search.c`'s `string-match`.
    (only (schemacs search) string-match string-match-p)
    
    ;; `define-key' and the global map: the window keys are stated here,
    ;; beside the commands they run.
    (only (schemacs keymap)
         define-key
         *default-keymap*)
    (only (schemacs frame)
          ;; the window's own hscroll state, which `set-window-hscroll!'
          ;; and the scroll commands maintain
          %window-hscroll
          set!%window-hscroll %window-min-hscroll set!%window-min-hscroll
          %window-suspend-auto-hscroll? set!%window-suspend-auto-hscroll?
          *current-frame* frame-height frame-width frame-top-margin
          ;; re-exported below; a `define-library` cannot export a name
          ;; it has not imported.
          window-buffer
          frame-minibuffer-window minibuffer-window
          ;; `FRAME_WINDOW_CHANGE`, which the window-tree functions set
          ;; (`window.c:3715`, `:4427`, `:4896`, `:5681`, `:5828'), and
          ;; the stamp and live-window count the change functions read
          ;; and bump
          set!frame-window-change frame-window-change
          frame-change-stamp set!frame-change-stamp
          frame-old-selected-window set!frame-old-selected-window
          frame-number-of-windows set!frame-number-of-windows
          *frame-list*
          *mark-window-redisplay-function*
          ;; `adjust_frame_glyphs`, which every DEFUN that rewrites a
          ;; window tree calls - the matrices it empties are the
          ;; redisplay's, so it arrives through frame.scm's seam.
          adjust-frame-glyphs
          window-type?
          *minibuffer*
          *post-command-hook* window-text-width window-text-height
          make<window>
          make-frame select-frame frame-list frame-visible-p
          frame-selected-window frame-windows select-window
          selected-window
          set!frame-windows set!window-children set!window-height
          set!window-left set!window-parent set!window-top
          set-window-buffer! set!window-width
          window-buffer window-children
          window-edges window-frame window-height window-left window-list
          window-parent
          window-stacked? set-window-combination-axis!
          window-body-width window-body-height window-top window-width
          window-box-width window-box-height
          window-internal?
          ;; The raw cell and pixel setters: `resize_frame_windows`
          ;; writes the minibuffer window's two views separately, as the
          ;; C does (`window.c:5122`), because a frame whose drawing area
          ;; is not a whole number of lines has a root whose rounded line
          ;; count and exact pixel height disagree on purpose.
          set!%window-top set!%window-height set!%window-width
          set!%window-pixel-top set!%window-pixel-width
          set!%window-pixel-height
          %window-start set!%window-start
          %window-start-at-line-beg set!%window-start-at-line-beg
          set-window-start! set-window-point! window-point
          ;; The buffer history, and the seam `set-window-buffer!` records
          ;; through.
          %window-prev-buffers set!%window-prev-buffers
          %window-next-buffers set!%window-next-buffers
          %window-old-point
          *record-window-buffer-function*
          ;; `current-window-configuration`/`set-window-configuration`
          ;; are window.c's and live in this library; these are what they
          ;; read and write.
          %window-point set!%window-point
          set!window-buffer set!frame-selected-window
          window-parameters set-window-parameter
          window-minibuffer-p *minibuffer*
          frame-list frame-live-p select-frame delete-frame
          ;; `window-persistent-parameters` - which is window.c's
          ;; variable, and what `current-window-configuration` saves.
          *window-persistent-parameters*
          ;; The window tree's algebra and the size registers - the
          ;; `window.c` half of the size chapter, which the resize
          ;; engine and the state functions below are built on.
          frame-root-window frame-root-window-p
          window-live-p window-child window-next-sibling window-prev-sibling frame?
          window-pixel-edges
          window-last-child window-top-child window-left-child
          window-combination-p window-combined-p
          window-total-height window-total-width
          window-pixel-height window-pixel-width
          window-pixel-left window-pixel-top window-size
          window-normal-size
          window-set-parent-and-normal-sizes
          window-combination-limit set-window-combination-limit
          window-dedicated-p set-window-dedicated-p
          window-fringes set-window-fringes
          window-margins set-window-margins
          window-scroll-bars set-window-scroll-bars
          window-vscroll set-window-vscroll
          window-mode-line-height window-header-line-height
          window-scroll-bar-width window-scroll-bar-height
          window-right-divider-width window-bottom-divider-width
          window-new-pixel set-window-new-pixel
          window-new-total set-window-new-total
          window-new-normal set-window-new-normal
          window-resize-apply window-resize-apply-total
          %window-resize-apply-1 %window-resize-check
          ;; The pixel setters `resize_frame_windows` writes with, and
          ;; the seam it is installed through.
          set-window-pixel-left! set-window-pixel-top! set-window-pixel-width!
          set-window-pixel-height! window-wants-mode-line
          *resize-frame-windows-function* *window-pixel-to-total-function*
          *window--resize-root-window-vertically-function*
          ;; `window-start` is `window.c`'s; the redisplay's marker,
          ;; answered as a position.
          window-start
          ;; The frame's character size, and what the minibuffer
          ;; window's own resizing is called.
          frame-char-height frame-char-width frame-type? selected-frame
          *resize-mini-windows* grow-mini-window shrink-mini-window
          minibuffer-window-active-p window-tab-line-height
          window-parameter
          ;; The window-change record: what each window was when
          ;; `run-window-change-functions` last ran (`window.h`'s
          ;; `change_stamp`, `old_buffer` and the four old sizes).
          window-change-stamp set!window-change-stamp
          window-old-buffer set!window-old-buffer
          window-old-pixel-width set!window-old-pixel-width
          window-old-pixel-height set!window-old-pixel-height
          window-old-body-pixel-width set!window-old-body-pixel-width
          window-old-body-pixel-height set!window-old-body-pixel-height
          ;; The `display-buffer' action protocol's frame queries: which
          ;; frames to search, whether a frame may be used, and raising
          ;; the one a window landed on.
          frame-parameter set-frame-parameter make-frame-visible raise-frame
          visible-frame-list last-nonminibuffer-frame
          window-list-1 next-window window-use-time display-graphic-p
          frame-pixel-width frame-pixel-height
          frame-first-window framep window-minibuffer-p)
    ;; `display-buffer' puts what it shows in the buffer list's
    ;; most-recently-used order, which is Emacs's `record_buffer';
    ;; `pop-to-buffer' makes a buffer current by name when a string is
    ;; what it was given, and `switch-to-buffer' does the same.
    (only (schemacs core syntax-macros) dolist while-e)
    (only (schemacs core gv) gv-define-simple-setter)
    (only (schemacs buffer)
          bury-buffer default-directory erase-buffer
          get-buffer-create
          overlays-in overlay-get overlay-put
          kill-all-local-variables %kill-buffer other-buffer
          *scratch-buffer-name* *other-buffer-scratch-function*
          set-buffer save-current-buffer
          set!buffer-default-directory set!buffer-file-name set!buffer-read-only
          set-buffer-modified-p
          with-current-buffer set-buffer-local-value!
          *inhibit-read-only* buffer-pt bufferp
          set-point buffer-beg buffer-z
          buffer-list buffer-live-p buffer-name current-buffer
          buffer-local-value get-buffer
          *buffer-list-update-hook*)
    ;; `run-hooks' is `subr.el''s, and the two temp-buffer hooks below
    ;; are run through it.
    ;; `assq-delete-all` and `delq` are `subr.el`'s - `record-window-buffer`
    ;; drops an older entry with the first, and the history lists with the
    ;; second.
    ;; `enlarge-window` reads `this-command` (`window.el:3751`) through
    ;; the seam `indent.scm` defines for the same variable - a thunk,
    ;; installed by `simple.scm`. The import is acyclic: indent does not
    ;; reach window.scm.
    (only (schemacs indent) *this-command-function*)
    ;; `quit-window-kill-buffer` may hold a list of major modes, and
    ;; `quit-window` asks `derived-mode-p` about the buffer's own
    ;; (`window.el:5590`). `(schemacs core derived)` reaches `buffer`,
    ;; `subr` and `search`, none of which imports this library.
    (only (schemacs core derived) derived-mode-p)
    ;; `/=` is `data.c`'s, and `quit-restore-window` compares sizes with
    ;; it as the Lisp does.
    (only (schemacs data) /= mod)
    (only (schemacs symbol-props) get)
    ;; The side-window options' initializer, and the echo-area message
    ;; `window--sides-check` reports a reset with.
    (only (schemacs custom) custom-initialize-default)
    (only (schemacs editfns) *message-function*)
    (only (schemacs fns) mapc %assoc nreverse)
    (only (schemacs frame) set!%window-height set!%window-width
          set!%window-top set!%window-left window-internal?)
    (only (schemacs subr) assq-delete-all delq kbd run-hooks user-error nth
          with-temp-buffer ignore-errors cdr-safe car-safe add-hook remove-hook)
    ;; `window--display-buffer`'s `body-function` fills a read-only
    ;; special buffer with modification hooks off, as `window.el:7802`
    ;; binds them.
    (only (schemacs insdel) *inhibit-modification-hooks*)
    ;; `temp-buffer-window-show' puts point at the beginning of the
    ;; buffer it is about to show, which `goto-char' is.
    (only (schemacs editfns) buffer-size char-before format goto-char message
          narrow-to-region point-max point-min save-excursion
          save-restriction widen)
    ;; `count-screen-lines` measures with `vertical-motion` and asks
    ;; whether the window truncates; indentc is below this library and
    ;; does not import it.
    (only (schemacs indentc) current-column vertical-motion
          window-truncates-lines? window-full-width?
          *truncate-partial-width-windows*)
    )

  (export
   delete-other-windows
   delete-window
   display-buffer *display-buffer-overriding-action*
   window-max-chars-per-line window-screen-lines
   *overflow-newline-into-fringe-function*
   display-buffer--same-window-action
   display-buffer-record-window *display-buffer-mark-dedicated*
   ;; The `display-buffer' action protocol - the functions, the options
   ;; they read, and the registry that stands in for the obarray.
   display-buffer-same-window display-buffer-reuse-window
   display-buffer-pop-up-window display-buffer-use-some-window
   display-buffer-pop-up-frame display-buffer-in-previous-window
   display-buffer-at-bottom display-buffer--maybe-at-bottom
   display-buffer--other-frame-action display-buffer-other-frame
   display-buffer--maybe-same-window display-buffer--maybe-pop-up-window
   display-buffer--maybe-pop-up-frame display-buffer--maybe-pop-up-frame-or-window
   display-buffer-override-next-command other-window-prefix other-frame-prefix
   *switch-to-buffer-obey-display-actions*
   *last-input-event-function* window-swap-states
   window--maybe-raise-frame
   display-buffer-below-selected
   display-buffer-no-window
   pop-up-windows pop-up-frames display-buffer-reuse-frames
   pop-up-frame-function pop-up-frame-alist
   same-window-buffer-names same-window-regexps same-window-p
   split-window-preferred-function split-window-preferred-direction
   split-height-threshold split-width-threshold even-window-sizes
   split-window-sensibly window--try-to-split-window window-splittable-p
   window--even-window-sizes window-full-width-p window-no-other-p
   get-lru-window get-mru-window get-largest-window
   get-window-with-predicate some-window
   display-buffer--lru-window register-display-buffer-action!
   delete-other-windows-vertically window-in-direction
   window--in-direction-2 window--pop-up-frames window--frame-usable-p
   *posn-at-point-function* *active-minibuffer-window-function*
   *ignore-window-parameters*
   ;; Side windows - `window.el:646-1310'.  The options, the placement
   ;; function `display-buffer' resolves by symbol, and the helpers a
   ;; caller (transient, the mouse code) asks about a side window.
   display-buffer-in-side-window window-toggle-side-windows
   window-with-parameter window-total-size
   *window-sides-vertical* *window-sides-reversed* *window-sides-slots*
   window--sides-shown set!window--sides-shown
   *window--sides-inhibit-check*
   window--sides-check window--sides-check-failed
   window--sides-reverse-all window--sides-reverse-frame
   window--sides-reverse-side window--sides-reverse-on-frame-p
   window--sides-reverse window--sides-verticalize
   window--sides-verticalize-frame
   window--make-major-side-window window--make-major-side-window-next-to
   get-buffer-window
   get-buffer-window-list
   list-substitute
   list-without
   other-window
   *window-configuration-change-hook*
   run-window-change-functions
   pop-to-buffer
   quit-window
   quit-windows-on
   *quit-window-kill-buffer* *quit-window-hook*
   *quit-restore-window-no-switch*
   pop-to-buffer-same-window
   force-window-update
   split-window
   split-window-below
   split-window-vertically
   split-main-window-below
   split-window-right
   split-window-horizontally
   switch-to-buffer
   switch-to-buffer-other-window switch-to-buffer-other-frame
   window-normalize-buffer-to-switch-to
   ;; Window configurations - `window.c`'s, restored and recorded here.
   current-window-configuration set-window-configuration
   window-configuration-p window-configuration-frame
   *window-restore-killed-buffer-windows*
   ;; A window's buffer history - `window.el`'s.
   window-prev-buffers set-window-prev-buffers
   window-next-buffers set-window-next-buffers
   record-window-buffer unrecord-window-buffer
   set-window-buffer-start-and-point
   switch-to-prev-buffer switch-to-next-buffer
   next-buffer previous-buffer
   *switch-to-visible-buffer* *switch-to-prev-buffer-skip*
   *switch-to-prev-buffer-skip-regexp*
   *read-buffer-to-switch*
   *set-buffer-major-mode-function*
   *get-scratch-buffer-create-function*
   window-min-height
   *cursor-in-echo-area*
   window-min-width
   quit-restore-window
   temp-buffer-window-setup
   temp-buffer-window-show
   window-live-p
   with-current-buffer-window
   with-selected-window save-selected-window save-window-excursion
   walk-windows
   *temp-buffer-window-setup-hook* *temp-buffer-window-show-hook*
   window-position
   window-hscroll count-screen-lines
   set-window-hscroll!
   scroll-left
   scroll-right
   ;; The size arithmetic - `window.el`'s half of the size chapter.
   window-safe-min-height window-safe-min-width *window-resize-pixelwise*
   *window-combination-resize* *window-combination-limit*
   scroll-error-top-bottom
   window-normalize-window adjust-window-trailing-edge window-at-side-p one-window-p
   window-normalize-frame window-normalize-buffer
   delete-windows-on kill-buffer-quit-windows
   window--sanitize-margin
   *window-resize-pixelwise* window-valid-p frame-char-size
   window-safe-min-pixel-height window-min-pixel-height
   window-safe-min-pixel-width window-min-pixel-width
   window-safe-min-size window-min-size window--min-size-ignore-p
   window-normal-size window-size
   window--min-size-1 window-sizable window-sizable-p
   window-preserve-size window-preserved-size window--preserve-size
   window-body-size
   enlarge-window shrink-window shrink-window-horizontally
   window--size-fixed-1 window-size-fixed-p window-right
   window--min-delta-1 window-min-delta window--max-delta-1 window-max-delta
   window--resizable window--resizable-p window-resizable window-resizable-p
   window--size-to-pixel window--pixel-to-total
   window--resize-reset window--resize-reset-1 window--resize-apply-p
   balance-windows balance-windows-1 balance-windows-2
   window--resize-child-windows window--resize-child-windows-normal
   window--resize-child-windows-skip-p
   window--resize-siblings window--resize-this-window
   window--resize-mini-window window-resize window-resize-no-error
   window-full-height-p truncated-partial-width-window-p
   window-right-sibling window-left-sibling
   split-window-no-error window-deletable-p frame-deletable-p
   delete-window-internal recombine-windows
   walk-window-subtree window--check
   ;; The tree walks, and the two ways of asking about a combination -
   ;; `window.el`'s - plus `window.c`'s `combine-windows`.
   walk-window-tree-1 walk-window-tree window-child-count window-main-window
   combine-windows
   ;; Window states - `window.el:6370`.
   window--state-assq window--state-ref window--state-normalize-buffer-name
   window--state-get-1 window-state-get
   window-state-put-list window-state-put-stale-windows
   window-state-put-kept-windows window-state-put-selected-window
   window--state-put-1 window--state-put-2 window-state-put
   window-state-buffers
   )

  (begin

    (define *read-buffer-to-switch* (make-parameter #f))
    ;; ^ How a buffer name is read for `switch-to-buffer' and the commands
    ;; that use it. GNU Emacs reads it with `read-buffer-to-switch'
    ;; (`window.el:9485'), which is *this file's* function - and it cannot
    ;; be defined here: it completes with `internal-complete-buffer-except'
    ;; and installs the table through `minibuffer-with-setup-hook', and
    ;; both are `(schemacs minibuffer)', which is built on this
    ;; library. So this library says *what* to read and the minibuffer
    ;; library says *how*, the way `*frame-creation-function*' already
    ;; works here: `(schemacs minibuffer)' sets it as it loads.
    ;; The prompt it is given is Emacs's own, "Switch to buffer: ".

    (define *set-buffer-major-mode-function* (make-parameter #f))

    ;; ^ How a buffer created by `window-normalize-buffer-to-switch-to'
    ;; gets its major mode. `set-buffer-major-mode' is `buffer.c''s
    ;; function (`:2283') and its port lives in `(schemacs files)',
    ;; which is built on this library - a mode *command* is found through
    ;; the command table - so this library holds the seam and `files.scm'
    ;; installs it as it loads, as it does for the `f' interactive
    ;; code's reader. Emacs calls it from the create branch below and
    ;; from `other_buffer_safely' and `shell-command'; the first of those
    ;; is this one.
    ;;
    ;; It matters beyond tidiness: a new buffer that never runs a major
    ;; mode never runs `after-change-major-mode-hook', so no
    ;; `define-globalized-minor-mode' reaches it - `C-x b NAME' made a
    ;; buffer with no font-lock and no `tab-line-mode' where Emacs's has
    ;; both.

    (define *get-scratch-buffer-create-function* (make-parameter #f))
    ;; ^ How the `"*scratch*"' arm below makes its buffer.
    ;; `get-scratch-buffer-create' is `simple.el`'s and its port lives in
    ;; `(schemacs startup)` - `simple.scm` is below `files.scm`,
    ;; where `initial-major-mode` lives, and startup is where both are
    ;; reachable - so this library holds the seam and `startup.scm`
    ;; installs it as it loads, as `files.scm` installs the mode seam
    ;; above. Emacs's arm is `(get-scratch-buffer-create)`, which is
    ;; `(or (get-buffer X) (let ((b (get-buffer-create X))) ...))`; the
    ;; fallback here is the bare buffer, for an editor started without
    ;; the boot - a test or a probe - so it gets a `*scratch*` rather
    ;; than an error.

    ;; `*cursor-in-echo-area*` is `dispnew.c`'s (`DEFVAR_BOOL` at
    ;; `:7538`) and lives in `(schemacs dispnew)` now: the
    ;; redisplay reads it in `get_window_cursor_type` (`xdisp.c:34825`),
    ;; and this library is above the renderer. It is re-exported here
    ;; from the import above, so every name that reached it through this
    ;; library still does.

    ;;----------------------------------------------------------------
    ;; Windows
    ;;
    ;; The commands that make, remove and move between windows, named
    ;; and bound as GNU Emacs names and binds them: C-x 2
    ;; `split-window-below', C-x 1 `delete-other-windows', C-x 0
    ;; `delete-window' and C-x o `other-window'. Only splits one above
    ;; the other are made for now, which is the shape the completions
    ;; window needs; `split-window-right' (C-x 3) is the other half of
    ;; the work, and the window record already carries the columns for
    ;; it.

    (define-custom window-min-height
      ;; The smallest a window may be made, in rows including its mode
      ;; line: GNU Emacs's `window-min-height'. Splitting a window into
      ;; pieces smaller than this signals an error rather than making a
      ;; window nothing can be read in.
      ;;--------------------------------------------------------------
      4
      "The minimum total height, in lines, of any window.
The value has to accommodate one text line, a mode and header
line, a horizontal scroll bar and a bottom divider, if present.
A value less than `window-safe-min-height' is ignored.  The value
of this variable is honored when windows are resized or split.

Applications should never rebind this variable.  To resize a
window to a height less than the one specified here, an
application should instead call `window-resize' with a non-nil
IGNORE argument.  In order to have `split-window' make a window
shorter, explicitly specify the SIZE argument of that function."
      :type 'natnum :group 'windows :version "24.1")

    (define-custom window-min-width
      ;; The narrowest a window may be made, in columns: GNU Emacs's
      ;; `window-min-width'.
      ;;--------------------------------------------------------------
      10
      "The minimum total width, in columns, of any window.
The value has to accommodate two text columns as well as margins,
fringes, a scroll bar and a right divider, if present.  A value
less than `window-safe-min-width' is ignored.  The value of this
variable is honored when windows are resized or split.

Applications should never rebind this variable.  To resize a
window to a width less than the one specified here, an
application should instead call `window-resize' with a non-nil
IGNORE argument.  In order to have `split-window' make a window
narrower, explicitly specify the SIZE argument of that function."
      :type 'natnum :group 'windows :version "24.1")

    (define (window-position window windows)
      ;; Where WINDOW sits in the list WINDOWS, or #f when it is not
      ;; there.
      ;;--------------------------------------------------------------
      (let loop ((i 0) (rest windows))
        (cond
         ((null? rest) #f)
         ((eq? (car rest) window) i)
         (else (loop (+ 1 i) (cdr rest))))))

    (define (list-without item lst)
      (cond
       ((null? lst) '())
       ((eq? (car lst) item) (cdr lst))
       (else (cons (car lst) (list-without item (cdr lst))))))

    (define (list-substitute item replacement lst)
      ;; LST with ITEM replaced by REPLACEMENT. A split puts an internal
      ;; window where a leaf stood, in the leaf's own place in the list, so
      ;; that the order the windows are in - and with it the cyclic order
      ;; `OTHER-WINDOW' walks - is the order they are arranged in.
      ;;--------------------------------------------------------------
      (cond
       ((null? lst) '())
       ((eq? (car lst) item) (append replacement (cdr lst)))
       (else (cons (car lst) (list-substitute item replacement (cdr lst))))))

    (define (make-window-parent window new before? top height left width)
      ;; The internal window a split inserts in WINDOW's place: it holds
      ;; WINDOW and NEW, and occupies what WINDOW occupied before the split.
      ;;
      ;; GNU Emacs makes a *new* internal window here and leaves WINDOW a
      ;; leaf, so that a command holding WINDOW across a split still holds a
      ;; window that shows a buffer, and the split window stays the selected
      ;; one. Only leaves hold a buffer or point, which is why this one has
      ;; neither.
      ;;--------------------------------------------------------------
      ;; An internal window shows no buffer, and so has neither a start
      ;; nor a point: the C asserts exactly that of one
      ;; (`eassert (!BUFFERP (w->contents) && NILP (w->start) && NILP
      ;; (w->pointm))', `window.c:219').
      (make<window> (window-frame window) #f #f #f #f 0 0 #f 0 0
                            top height left width
                            (window-parent window)
                            (if before? (list new window) (list window new))
                            0 0 #f 0 '() '()
                            #f 0 0 0 0 0 0 0 -1 #f '() #f
                          0 #f 0 0 0 0))

    (define (install-window-parent! frame window parent)
      ;; Put PARENT where WINDOW was in the tree, in WINDOW's own place in
      ;; the list, so that the order the windows are in - and with it the
      ;; cyclic order `OTHER-WINDOW' walks - is the order they are arranged
      ;; in. Its children take their parent from it.
      ;;--------------------------------------------------------------
      (let ((grandparent (window-parent window)))
        (set!window-parent (car (window-children parent)) parent)
        (set!window-parent (cadr (window-children parent)) parent)
        (if grandparent
            (set!window-children
             grandparent
             (list-substitute window (list parent) (window-children grandparent)))
            (set!frame-windows
             frame (list-substitute window (list parent)
                                    (frame-windows frame))))
        parent))

    (define (%children-through children stop)
      ;; CHILDREN from its first element through STOP, inclusive: the run
      ;; `combine-windows` takes out of its parent's sibling list. A leaf
      ;; of this tree's representation - Emacs keeps siblings as a chain
      ;; of `w->next` pointers and has nothing to name the run with.
      ;;--------------------------------------------------------------
      (let loop ((rest children) (acc '()))
        (cond ((null? rest) (reverse acc))
              ((eq? (car rest) stop) (reverse (cons stop acc)))
              (else (loop (cdr rest) (cons (car rest) acc))))))

    (define (%children-before children first)
      ;; CHILDREN up to but not including FIRST.
      ;;--------------------------------------------------------------
      (let loop ((rest children) (acc '()))
        (cond ((null? rest) (reverse acc))
              ((eq? (car rest) first) (reverse acc))
              (else (loop (cdr rest) (cons (car rest) acc))))))

    (define (combine-windows first last)
      ;; GNU Emacs's `combine-windows` (`window.c:5213`): "Combine
      ;; windows from FIRST to LAST inclusive. FIRST and LAST must be
      ;; different, valid windows in the same combination, that is,
      ;; windows with the same parent window. If LAST is not reachable
      ;; from FIRST by applying `window-next-sibling` repeatedly, invert
      ;; FIRST and LAST. If FIRST has no previous and LAST has no next
      ;; sibling, return nil. Otherwise, make a new parent window whose
      ;; first child window becomes FIRST and whose last child window
      ;; becomes LAST, insert that parent window in the window tree in
      ;; lieu of the windows starting with FIRST and ending with LAST and
      ;; return the new parent window."
      ;;
      ;; **It is `window.c`'s and stands beside `split-window`** for the
      ;; reason that one does: the machinery that makes an internal
      ;; window and puts it in the tree is in this library, not in
      ;; `(schemacs frame)`.
      ;;
      ;; Two departures, both of the representation. The C writes
      ;; `w->prev`/`w->next` and `XWINDOW (p->parent)->contents`; here a
      ;; combination is a list, so the splice is one list rebuild. And
      ;; the C ends by calling `window_set_parent_and_normal_sizes` on
      ;; the new parent and on its parent to record fractional normal
      ;; sizes; normal sizes here are derived from the rectangles
      ;; (`window-normal-size`), so setting PARENT's rectangle is the
      ;; whole of it.
      ;;--------------------------------------------------------------
      (let ((f first) (l last))
        (when (eq? f l)
          ;; The C's "Don't make a matryoshka window."
          (error "Cannot combine a window with itself"))
        ;; "If LAST is not reachable from FIRST by applying
        ;; `window-next-sibling` repeatedly, invert FIRST and LAST."
        (let ((w (let walk ((w f))
                   (if (or (eq? w l) (not (window-next-sibling w)))
                       w
                       (walk (window-next-sibling w))))))
          (unless (eq? w l)
            (let ((w2 (let walk ((w l))
                        (if (or (eq? w f) (not (window-next-sibling w)))
                            w
                            (walk (window-next-sibling w))))))
              (if (eq? w2 f)
                  (let ((tmp f)) (set! f l) (set! l tmp))
                  (error "Windows to combine must be children of same parent")))))
        (if (and (not (window-prev-sibling f)) (not (window-next-sibling l)))
            ;; "FIRST and LAST are already the first and last child of
            ;; their parent."
            #f
            (let* ((parent (window-parent f))
                   ;; The direction the parent divided its children. The
                   ;; C reads `XWINDOW (f->parent)->horizontal`
                   ;; (`window.c:5267`); `window-left-child` is the
                   ;; public spelling of that field here.
                   (horflag (and (window-left-child parent) #t))
                   (kids (window-children parent))
                   (inside (%children-through (memq f kids) l))
                   (p (make<window> (window-frame f) #f #f #f #f 0 0 #f 0 0
                                    (window-top f) (window-height f)
                                    (window-left f) (window-width f)
                                    parent inside
                                    0 0 #f 0 '() '()
                                    #f 0 0 0 0 0 0 0 -1 #f '() #f
                          0 #f 0 0 0 0)))
              (set-window-combination-axis! p (if horflag
                                                   'horizontal
                                                   'vertical))
              ;; "Set up PARENT's positions and sizes": the union of the
              ;; run's rectangles.
              (if horflag
                  (begin
                    (set!window-width p (+ (window-left l) (window-width l)
                                           (- (window-left f))))
                    (set!window-height p (window-height f)))
                  (begin
                    (set!window-height p (+ (window-top l) (window-height l)
                                            (- (window-top f))))
                    (set!window-width p (window-width f))))
              ;; "Fix parent slots for PARENT's children" - they are
              ;; PARENT's now. Their normal sizes follow from these
              ;; rectangles, which is what `window_set_parent_and_normal_sizes`
              ;; computes in the C, and PARENT's own share of its
              ;; siblings follows from its own rectangle the same way.
              (for-each (lambda (child) (set!window-parent child p)) inside)
              ;; "Splice in PARENT into the window tree" - the C's four
              ;; pointer writes, here one list rebuild.
              (let ((new-kids (append (%children-before kids f)
                                      (list p)
                                      (cdr (memq l kids)))))
                (if parent
                    (set!window-children parent new-kids)
                    (set!frame-windows (window-frame f) new-kids)))
              p))))

    (define (force-window-update . args)
      ;; GNU Emacs's `force-window-update' (`window.c`): "Force
      ;; re-display of all windows of OBJECT" - mark them so the next
      ;; redisplay rebuilds them whether or not they look out of date.
      ;;
      ;; **It has work to do now.** The comment here used to say the
      ;; redisplay rebuilt every window on every frame - true before the
      ;; row diff - and `wset_redisplay` was therefore a no-op. The skip
      ;; reads each window's recorded matrix state, so a face or font
      ;; change that leaves the text alone (a buffer's `text-scale-mode'
      ;; remapping is the one that found this) has to mark the window, or
      ;; the new size shows only after a resize. OBJECT is a window, a
      ;; buffer, a frame, or nil for the selected frame's windows; any
      ;; window showing the buffer, or on the frame, is marked.
      ;;--------------------------------------------------------------
      (let ((object (if (pair? args) (car args) #f)))
        (for-each
         (lambda (frame)
           (for-each
            (lambda (w)
              (when (or (not object)
                        (eq? object frame)
                        (eq? object w)
                        (eq? object (window-buffer w)))
                ((*mark-window-redisplay-function*) w)))
            (window-list frame)))
         (*frame-list*))
        #f))

    (define (list-insert-after item new lst)
      ;; LST with NEW inserted directly after ITEM. The list spelling of
      ;; the C's `wset_next (o, new)' / `wset_prev (o->next, new)' pair -
      ;; which is how `split-window` puts the new window *after* the one
      ;; it split, and how `delete-window` takes it out again.
      ;;--------------------------------------------------------------
      (cond ((null? lst) (list new))
            ((eq? (car lst) item) (cons item (cons new (cdr lst))))
            (else (cons (car lst) (list-insert-after item new (cdr lst))))))

    (define (list-insert-before item new lst)
      ;; LST with NEW inserted directly before ITEM: SIDE `above`/`left`
      ;; puts the new window *before* the one it split, the other half
      ;; of the C's `wset_prev`/`wset_next` pair (`window.c:5586`).
      ;;--------------------------------------------------------------
      (cond ((null? lst) (list new))
            ((eq? (car lst) item) (cons new lst))
            (else (cons (car lst) (list-insert-before item new (cdr lst))))))

    (define (%split-window-install! frame window new horizontal before?
                                    top height left width
                                    p-top p-height p-left p-width)
      ;; Where `split-window` puts the new window, which is the C's
      ;; `combination_limit` decision (`window.c:5427`): "Set
      ;; combination_limit if we have to make a new parent window. We do
      ;; that if either `window-combination-limit` is t, or OLD has no
      ;; parent, or OLD is ortho-combined."
      ;;
      ;; Otherwise the new window becomes OLD's next sibling in the
      ;; combination OLD is already in - which is what makes splitting
      ;; the bottom window of a three-window frame a combination of
      ;; three rather than a combination of two nested in another two.
      ;; OLD keeps its rectangle's start and gives up SIZE along the
      ;; split axis; the other siblings are untouched, which is what the
      ;; C's `window_resize_apply` computes when
      ;; `window-combination-resize` is nil.
      ;;
      ;; **"Directly assign orthogonal coordinates and sizes."**
      ;; (`window.c:5622'.) The C gives NEW the OLD window's exact
      ;; pixel rectangle *across* the split axis - `pixel_left` and
      ;; `pixel_width` for a vertical split, `pixel_top` and
      ;; `pixel_height` for a horizontal one - before
      ;; `window_resize_apply` resizes only along that axis:
      ;;
      ;;   if (horflag)
      ;;     { n->pixel_top = o->pixel_top; n->pixel_height = o->pixel_height; }
      ;;   else
      ;;     { n->pixel_left = o->pixel_left; n->pixel_width = o->pixel_width; }
      ;;
      ;; **The pixels, not the cells.** NEW is made from OLD's cell
      ;; rectangle, and a frame's inner size is not always a whole
      ;; number of columns or lines: a 420-pixel-wide frame at 9-pixel
      ;; columns is 46 columns and 6 pixels over, so a window made from
      ;; `total_cols' alone is 414 pixels wide. Measured on a Gtk frame:
      ;; after `C-x 2' at that width the two children were 420 and 414,
      ;; `window_resize_check`'s "every child must match its parent"
      ;; then failed on the first *horizontal* frame resize, and
      ;; `resize_frame_windows`' "play safe" arm dropped the whole
      ;; resize - the frame got wider and its windows did not, leaving
      ;; the right half of the screen blank. Emacs never sees that tree
      ;; because it assigns the pixels here.
      ;;--------------------------------------------------------------
      (if horizontal
          (begin
            (set-window-pixel-top! new p-top)
            (set-window-pixel-height! new p-height))
          (begin
            (set-window-pixel-left! new p-left)
            (set-window-pixel-width! new p-width)))
      (let* ((parent (window-parent window))
             ;; "OLD is ortho-combined": the parent divided its children
             ;; along the other axis, so the two cannot be siblings.
             (ortho (and parent
                         (if horizontal
                             (window-top-child parent)
                             (window-left-child parent))))
             (combination-limit (or (eq? (*window-combination-limit*) #t)
                                    (not parent)
                                    ortho)))
        (if combination-limit
            (let ((p (install-window-parent!
                      frame window
                      (make-window-parent window new before?
                                          top height left width))))
              ;; **The parent takes WINDOW's *pixel* rectangle.** Emacs
              ;; makes the parent from the old window's rectangle
              ;; (`Fsplit_window_internal`), and this tree's rectangles
              ;; are cells, so `make-window-parent` derived the parent's
              ;; pixels as cells times the frame's line height. On a
              ;; frame whose pixel height is not a whole number of lines
              ;; - a Gtk frame usually is not - that multiply adds the
              ;; remainder back, the parent claims more pixels than the
              ;; window it replaced, and the resize engine places the new
              ;; window over its siblings instead of below them: the
              ;; completion list drew on top of the frame's other windows
              ;; and the minibuffer floated above a blank band.
              ;;
              ;; The rectangle is passed in because it must be read
              ;; *before* the split mutates the old window's cell size -
              ;; a window whose `%pixel-height` was never stored falls
              ;; back to cells times the line height, which is the
              ;; post-split size once the mutation has happened.
              ;;--------------------------------------------------------
              (set-window-pixel-left! p p-left)
              (set-window-pixel-top! p p-top)
              (set-window-pixel-width! p p-width)
              (set-window-pixel-height! p p-height)
              ;; The new combination's axis - `w->vchild`/`w->hchild` in
              ;; the C, which a split sets with its direction
              ;; (`window.c:5500`: `wset_hchild`/`wset_vchild`).
              (set-window-combination-axis! p (if horizontal
                                                   'horizontal
                                                   'vertical))
              ;; **Emacs's pixel sizing of the two children.**
              ;; `split-window` computes `new-pixel-size` and then always
              ;; does `(set-window-new-pixel window (- old-pixel-size
              ;; new-pixel-size))` (`window.el:5896'), whether or not
              ;; WINDOW is a combination; `split-window-internal`
              ;; resizes a combination's children by the delta and
              ;; applies the pixel sizes. This tree's split only wrote
              ;; cell sizes for a leaf, so on a frame whose pixel height
              ;; is not a whole number of lines the old window kept its
              ;; pre-split pixel height and the new window's pixels were
              ;; derived from rows - the two together overflowed the
              ;; parent, and the completion window landed on top of its
              ;; siblings with the minibuffer above a blank band.
              ;;
              ;; `p-height`/`p-width` are the split window's pixel size
              ;; on the axis being split, read *before* the split changed
              ;; its cell size; the new window's pixel size on that axis
              ;; is what its rows or columns come to. **The axis is not
              ;; optional**: a horizontal split of an 80-column frame
              ;; whose windows are 22 rows tall took `22 - new-width` and
              ;; gave the left window zero pixels, which the terminal
              ;; suite saw as `(0 0 0 23)` window edges.
              ;;--------------------------------------------------------
              (let* ((new-pixels (window-size new horizontal #t))
                     (old-pixels (- (if horizontal p-width p-height)
                                    new-pixels)))
                (window--resize-reset frame horizontal)
                (set-window-new-pixel new new-pixels)
                (set-window-new-pixel window (max 0 old-pixels))
                (when (window-internal? window)
                  ;; "Get entire space from WINDOW" (`window.el:5945`):
                  ;; an internal window's children give up the new
                  ;; window's share in the proportion the resize engine
                  ;; uses, which is the same rule the delete that takes
                  ;; the new window away hands it back by.
                  (window--resize-this-window window (- new-pixels)
                                              horizontal #f))
                (%window-resize-apply-1 p horizontal)
                (window--pixel-to-total frame horizontal))
              (window-set-parent-and-normal-sizes p)
              p)
            (begin
              ;; The ortho test above guarantees PARENT divides its
              ;; children on this axis; a combination made before the
              ;; axis was stored gets it here.
              (set-window-combination-axis! parent (if horizontal
                                                        'horizontal
                                                        'vertical))
              (set!window-parent new parent)
              (set!window-children
               parent
               (if before?
                   (list-insert-before window new (window-children parent))
                   (list-insert-after window new (window-children parent))))
              ;; **The sibling split sizes the two windows in pixels
              ;; too.** `split-window` sets the new window's pixel size
              ;; and gives WINDOW the difference (`window.el:5960`), and
              ;; `split-window-internal` then applies the parent's
              ;; children (`window.c:5680`). Writing only the cell sizes
              ;; made the new window's pixels the row count times the
              ;; line height, while the old window kept its exact pixel
              ;; height, so on a frame whose drawing area is not a whole
              ;; number of lines the two overflowed the parent by the
              ;; remainder - the completion window's overlap, one split
              ;; deeper.
              (let* ((new-pixels (window-size new horizontal #t))
                     ;; OLD's size *before* the split changed its cell
                     ;; size: `split-window` reads `old-pixel-size` at
                     ;; the top (`window.el:5825`) and only then does
                     ;; `(set-window-new-pixel window (- old new))`.
                     ;; Reading it here would answer the row count the
                     ;; split just wrote times the line height - the
                     ;; rows the old window *keeps* - and the subtraction
                     ;; would give it zero pixels.
                     (old-pixels (if horizontal p-width p-height)))
                (window--resize-reset frame horizontal)
                (set-window-new-pixel new new-pixels)
                (set-window-new-pixel window (max 0 (- old-pixels new-pixels)))
                (window--resize-this-window window (- new-pixels)
                                            horizontal #f)
                (%window-resize-apply-1 parent horizontal)
                (window--pixel-to-total frame horizontal))
              (window-set-parent-and-normal-sizes parent)
              new))))

    (define (%split-window-assign-side! new window side parent-before)
      ;; `split-window`'s tail (`window.el:5954-5972`): when the split was
      ;; made with `window-combination-resize` equal to `side`, the new
      ;; window is a side window, and a split of a side root gives the
      ;; new parent the same `window-side` parameter.
      ;;--------------------------------------------------------------
      (when (eq? (*window-combination-resize*) 'side)
        (let ((window-side
               (or (window-parameter window 'window-side)
                   (cond ((eq? side 'above) 'top)
                         ((eq? side 'below) 'bottom)
                         (else side)))))
          (set-window-parameter new 'window-side window-side)
          ;; The C's `new_parent`: only a split that needed a NEW parent
          ;; gives that parent WINDOW's side; otherwise `window-parent
          ;; new` is the existing combination, and marking it a side
          ;; window would make the tree invalid (`window.el:5963').
          (when (and (not (eq? (window-parent new) parent-before))
                     (window-parameter window 'window-side))
            (set-window-parameter (window-parent new)
                                  'window-side window-side)))))

    (define (split-window window size . args)
      ;; `FRAME_WINDOW_CHANGE` (`window.c:5681`). **At the top rather
      ;; than at the C's end**, where this function has two return points
      ;; and the C one; a split that raises leaves the flag set where the
      ;; C's would not, and the next run finds nothing changed and runs
      ;; no hook - which is the same outcome, one pass earlier.
      ;;--------------------------------------------------------------
      ;; WINDOW may be nil, meaning the selected window - the Lisp
      ;; wrapper normalizes it first (`window.el:5715`, "WINDOW ...
      ;; defaults to the selected one"), and `windmove' and
      ;; `display-buffer' both rely on it.
      (if (not window) (set! window (selected-window)))
      (set!frame-window-change (window-frame window) #t)
      ;; GNU Emacs's `split-window' - `Fsplit_window' in window.c - the
      ;; one primitive every split is: divide the live window WINDOW in
      ;; two, the first part SIZE rows (or columns, for a horizontal
      ;; split) and the rest going to the new one - a positive SIZE on
      ;; the first part, a negative one -SIZE on the second, and half
      ;; and half (or close to it) when there is no SIZE.
      ;;
      ;; **SIDE and PIXELWISE are Emacs's** (`window.el:2833`): SIDE nil
      ;; (or `below`) puts the new window below, `above` above,
      ;; `left`/`right` beside it; `up` and `down` are `above` and
      ;; `below`, and any other non-nil value - `t` included - is
      ;; `right`, which is why the tree's old boolean HORIZONTAL callers
      ;; still mean what they meant. PIXELWISE means SIZE is pixels.
      ;;
      ;; **The tree's rectangles are cells**, so a pixel SIZE is turned
      ;; into cells here, at the edge; `window--state-put-1` splits with
      ;; pixel sizes and applies the exact sizes itself afterwards.
      ;;--------------------------------------------------------------
      (let* ((side (window--opt args 0))
             (pixelwise (window--opt args 1))
             (side (cond ((not side) 'below)
                         ((eq? side 'up) 'above)
                         ((eq? side 'down) 'below)
                         ((memq side '(below above right left)) side)
                         (else 'right)))
             (horizontal (memq side '(left right)))
             (before? (memq side '(above left)))
             (frame (window-frame window))
             (size (if (and pixelwise (number? size))
                       (let* ((step (if horizontal
                                        (frame-char-width frame)
                                        (frame-char-height frame)))
                              (cells (round (/ (abs size) step))))
                         (if (< size 0) (- cells) cells))
                       size)))
        ;; GNU Emacs's `split-window` prologue (`window.el:5758-5799').
        (window--check frame)
        ;; If WINDOW's frame has a side window and WINDOW is the frame's
        ;; root window, split the frame's main window instead
        ;; (Bug#73627).
        (when (and (eq? window (frame-root-window frame))
                   (not (*ignore-window-parameters*))
                   (window-with-parameter 'window-side #f frame))
          (set! window (window-main-window frame)))
        ;; A side window cannot be split unless the caller says so by
        ;; binding `window-combination-resize` to `side`.
        (when (and (not (eq? (*window-combination-resize*) 'side))
                   (window-parameter window 'window-side))
          (error "Cannot split side window or parent of side window"))
        ;; If WINDOW has a side-window sibling, force a new parent so
        ;; the side arrangement survives the split.
        (parameterize
            ((*window-combination-limit*
              (if (and (not (eq? (*window-combination-resize*) 'side))
                       (or (let ((s (window-prev-sibling window)))
                             (and s (window-parameter s 'window-side)))
                           (let ((s (window-next-sibling window)))
                             (and s (window-parameter s 'window-side)))))
                  #t
                  (*window-combination-limit*))))
        (if horizontal
          (let* ((frame (window-frame window))
                 ;; The C's reference window (`window.c:5443`): "if
                 ;; OLD is live, use it as reference window. Use the
                 ;; frame's selected window as reference window"
                 ;; otherwise - an internal window can be split, and the
                 ;; new window then shows what the selected window shows.
                 (refer (if (window-live-p window)
                            window
                            (frame-selected-window frame)))
                 (width (window-width window))
                 (left (cond ((not size) (floor-quotient (+ width 1) 2))
                             ((< 0 size) size)
                             (else (- width (abs size)))))
                 (right (- width left))
                 ;; The old window's pixel rectangle *as it stands now*:
                 ;; the setters below write its cell size, and a window
                 ;; with no stored `%pixel-width` derives pixels from
                 ;; cells, so reading it afterwards would answer the
                 ;; split size rather than the rectangle being replaced.
                 (p-top (window-pixel-top window))
                 (p-height (window-pixel-height window))
                 (p-left (window-pixel-left window))
                 (p-width (window-pixel-width window))
                 (parent-before (window-parent window)))
            (when (or (< left 1) (< right 1)
                      (and (not size)
                           (or (< left (window-min-width))
                               (< right (window-min-width)))))
              (error "Size of new window too small"))
            (let ((top (window-top window))
                  (start (window-left window))
                  (height (window-height window)))
              ;; SIDE `left`: the new window takes the first part, and
              ;; OLD keeps its SIZE but moves after it.
              (when before?
                (if (window-internal? window)
                    (set!%window-left window (+ start right))
                    (set!window-left window (+ start right))))
              ;; See the vertical branch's note on the internal case.
              (if (window-internal? window)
                  (set!%window-width window left)
                  (set!window-width window left))
              (let ((new (make<window>
                          ;; the new window is on the frame of the one
                          ;; it split: `frame = WINDOW_FRAME (o)'
                          ;; (`window.c:5412'), `wset_frame (n, frame)'
                          ;; (`:5583')
                          (window-frame window)
                          (window-buffer refer)
                          ;; **`build-marker` and not `copy-marker`**: it
                          ;; is the C's way to make a marker when it has
                          ;; the buffer in hand (`alloc.c:3801`), which is
                          ;; this position - the window carries its buffer
                          ;; from construction. GNU Emacs makes the two
                          ;; markers *empty* in `make_window`
                          ;; (`window.c:4612`, `Fmake_marker`) and
                          ;; attaches them in `set_window_buffer`
                          ;; (`set_marker_both`, `:4375`); this tree's
                          ;; window takes its buffer as a constructor
                          ;; argument, which is a window.c shape left for
                          ;; when that file is next opened.
                          (build-marker (window-buffer refer)
                                        (buffer-pt (window-buffer refer)))
                          ;; the start and whether it is a line beginning
                          ;; are copied together, as the C copies them
                          ;; (`save_window_save', `window.c:8374`)
                          (build-marker (window-buffer refer)
                                        (marker-position (%window-start refer)))
                          (%window-start-at-line-beg refer)
                          0 0 #f 0 0
                          top
                          height
                          (if before? start (+ start left))
                          right
                          #f '()
                          0 0 #f 0 '() '()
                          #f 0 0 0 0 0 0 0 -1 #f '() #f
                          0 #f 0 0 0 0)))
                (%split-window-install! frame window new horizontal before?
                                        top height start width
                                        p-top p-height p-left p-width)
                (%split-window-assign-side! new window side parent-before)
                ;; `adjust_frame_glyphs (f)` (`window.c:5677`): a leaf
                ;; split is the C's other `adjust_frame_glyphs` site, and
                ;; the grown/new window must draw every row it owns.
                (adjust-frame-glyphs frame)
                ;; See the vertical branch's note on `window--check`.
                (window--check frame)
                new)))
          (let* ((frame (window-frame window))
                 (refer (if (window-live-p window)
                            window
                            (frame-selected-window frame)))
                 (height (window-height window))
                 (upper (cond ((not size) (floor-quotient (+ height 1) 2))
                              ((< 0 size) size)
                              (else (- height (abs size)))))
                 (lower (- height upper))
                 ;; Read before `set!window-height` below mutates the
                 ;; cell size - see the horizontal branch's note.
                 (p-top (window-pixel-top window))
                 (p-height (window-pixel-height window))
                 (p-left (window-pixel-left window))
                 (p-width (window-pixel-width window))
                 (parent-before (window-parent window)))
            (when (or (< upper 1) (< lower 1)
                      (and (not size)
                           (or (< upper (window-min-height))
                               (< lower (window-min-height)))))
              (error "Size of new window too small"))
            (let ((top (window-top window))
                  (left (window-left window))
                  (width (window-width window)))
              ;; SIDE `above`: the new window takes the first part, and
              ;; OLD keeps its SIZE but moves below it.
              (when before?
                (if (window-internal? window)
                    (set!%window-top window (+ top lower))
                    (set!window-top window (+ top lower))))
              ;; An internal window's pixel size must survive until
              ;; `window_resize_apply' writes it: the C changes only its
              ;; new sizes here. The derived cell setter would shrink
              ;; its `%pixel-height' at once, and
              ;; `window--resize-child-windows''s parent-total would
              ;; then be 0 (`split-window' on a combination).
              (if (window-internal? window)
                  (set!%window-height window upper)
                  (set!window-height window upper))
              (let ((new (make<window>
                          ;; the new window is on the frame of the one
                          ;; it split: `frame = WINDOW_FRAME (o)'
                          ;; (`window.c:5412'), `wset_frame (n, frame)'
                          ;; (`:5583')
                          (window-frame window)
                          (window-buffer refer)
                          (build-marker (window-buffer refer)
                                       (buffer-pt (window-buffer refer)))
                          (build-marker (window-buffer refer)
                                       (marker-position (%window-start refer)))
                          (%window-start-at-line-beg refer)
                          0 0 #f 0 0
                          (if before? top (+ top upper))
                          lower
                          left
                          width
                          #f '()
                          0 0 #f 0 '() '()
                          #f 0 0 0 0 0 0 0 -1 #f '() #f
                          0 #f 0 0 0 0)))
                (%split-window-install! frame window new horizontal before?
                                        top height left width
                                        p-top p-height p-left p-width)
                (%split-window-assign-side! new window side parent-before)
                ;; `adjust_frame_glyphs (f)` (`window.c:5677`).
                (adjust-frame-glyphs frame)
                ;; `window--check` (`window.el:5977'): the side/atomic
                ;; configuration the split just made, checked as Emacs
                ;; checks it - splitting a live side window into two
                ;; siblings is what it reports.
                (window--check frame)
                new)))))))
    (define (split-main-window-below buffer size)
      ;; Show BUFFER in a new window at the bottom of the frame, SIZE rows
      ;; tall and spanning the frame's whole width: GNU Emacs's
      ;; `display-buffer-at-bottom' does `(split-window-no-error
      ;; (window-main-window))'.  With no side windows the main window
      ;; is the frame's root window; with them it is the non-side area
      ;; beside them, which is what a full-width bottom band must split.
      ;; Splitting it is what makes a completion list a full-width
      ;; window at the bottom even in a frame that is divided left and
      ;; right: the window above keeps its own arrangement and gives up
      ;; SIZE rows at the bottom.
      ;;--------------------------------------------------------------
      ;;
      ;; **It is `split-window` now** - "Splitting the *root* is what
      ;; makes a completion list a full-width window at the bottom even
      ;; in a frame that is divided left and right" - because
      ;; `split-window` can split an internal window and takes its
      ;; children's share through the resize engine, which is the rule
      ;; the delete gives them back by. The hand-rolled version this
      ;; replaces shrank only the child touching the bottom edge, so the
      ;; list closing again left the two file windows at 18/5 rather
      ;; than the 12/11 they started at.
      ;;--------------------------------------------------------------
      ;;
      ;; **SIZE is the new window's**, which is `split-window`'s negative
      ;; SIZE: "SIZE specifies the new number of lines for WINDOW (or the
      ;; new window if SIZE is negative)" (`window.el:5669`). A positive
      ;; SIZE would make the *upper* window SIZE rows and hand the list
      ;; everything else.
      (let ((window (split-window (window-main-window) (- size) #f)))
        (set-window-buffer! window buffer)
        window))

    ;; `absorb-into!` lived here: it grew a window and every child that
    ;; touched the same edge, and it was how this tree shrank and grew a
    ;; frame's windows by rectangles. Its last caller was the
    ;; hand-written `split-main-window-below`, which `split-window` now
    ;; does properly; with the delete on the resize engine the two size
    ;; models disagreed (`DEPARTURES.md`, "Splitting a window into an
    ;; existing combination"), so it is gone rather than left to be
    ;; picked up again.

    (define (get-buffer-window . args)
      ;; The window showing BUFFER-OR-NAME, or false when none does: GNU
      ;; Emacs's `get-buffer-window', which is `window.c''s - it is where
      ;; a buffer can be found by looking at the windows.
      ;;
      ;; BUFFER-OR-NAME is optional, as in Emacs (the current buffer), and
      ;; ALL-FRAMES chooses the frames to look at - `occur-1' asks with
      ;; `all-frames', because the *Occur* buffer may be showing on
      ;; another frame. Emacs's meanings: nil is the selected frame, t is
      ;; every frame, a frame is that frame; 0 and `visible' are the
      ;; visible frames, and every frame here is visible, so they are t.
      ;;--------------------------------------------------------------
      (let* ((thing (if (pair? args) (car args) (current-buffer)))
             (buffer (cond ((not thing) (current-buffer))
                           ((bufferp thing) thing)
                           (else (get-buffer thing))))
             (all (and (pair? args) (pair? (cdr args)) (cadr args)))
             (frames (cond ((or (eq? all #t) (eqv? all 0)
                                (eq? all 'visible) (eq? all 'all-frames))
                            (*frame-list*))
                           ((and all (not (symbol? all)) (not (number? all)))
                            (list all))
                           (else (list (*current-frame*)))))
             (in-frame (lambda (frame)
                         (let loop ((rest (window-list frame #t)))
                           (cond ((null? rest) #f)
                                 ((eq? (window-buffer (car rest)) buffer)
                                  (car rest))
                                 (else (loop (cdr rest))))))))
        (let loop ((rest frames))
          (cond ((null? rest) #f)
                ((in-frame (car rest)))
                (else (loop (cdr rest)))))))

    (define (get-buffer-window-list . args)
      ;; "Return list of all windows displaying BUFFER-OR-NAME, or nil if
      ;; none" - GNU Emacs's `get-buffer-window-list' (`window.el:2656'),
      ;; which walks `window-list-1 (selected-window) MINIBUF ALL-FRAMES'
      ;; and keeps the windows showing the buffer, in window-list order.
      ;;
      ;; BUFFER-OR-NAME, MINIBUF and ALL-FRAMES are as in
      ;; `get-buffer-window' above - the same frame choice and the same
      ;; three-way MINIBUF rule (`window-list' carries it).
      ;;
      ;; INDIRECT is not carried: it appends the windows whose buffer is
      ;; an indirect buffer of this one, and this tree has no indirect
      ;; buffers (`buffer-base-buffer' answers nil for every buffer), so
      ;; the C's loop would add nothing.
      ;;--------------------------------------------------------------
      (let* ((thing (if (pair? args) (car args) (current-buffer)))
             (buffer (cond ((not thing) (current-buffer))
                           ((bufferp thing) thing)
                           (else (get-buffer thing))))
             (minibuf (and (pair? args) (pair? (cdr args)) (cadr args)))
             (all (and (pair? args) (pair? (cdr args))
                       (pair? (cdr (cdr args)))
                       (car (cdr (cdr args)))))
             (frames (cond ((or (eq? all #t) (eqv? all 0)
                                (eq? all 'visible) (eq? all 'all-frames))
                            (*frame-list*))
                           ((and all (not (symbol? all)) (not (number? all)))
                            (list all))
                           (else (list (*current-frame*))))))
        ;; `(dolist (window window-list) (when (eq (window-buffer window)
        ;; buffer) (setq windows (cons window windows))))', then
        ;; `nreverse' - so the answer keeps the window-list order.
        (let loop ((frames frames) (acc '()))
          (cond ((null? frames) (reverse acc))
                (else
                 (loop (cdr frames)
                       (let inner ((rest (window-list (car frames) minibuf))
                                   (acc acc))
                         (cond ((null? rest) acc)
                               ((eq? (window-buffer (car rest)) buffer)
                                (inner (cdr rest) (cons (car rest) acc)))
                               (else (inner (cdr rest) acc))))))))))

    ;;------------------------------------------------------------------
    ;; Side windows - `window.el:646-1310'
    ;;
    ;; A side window is an ordinary window carrying a `window-side'
    ;; window parameter (`left', `top', `right' or `bottom') and a
    ;; `window-slot' number, arranged at the frame's edge.  GNU Emacs
    ;; implements them in Lisp on top of `split-window': the major side
    ;; window is made by splitting the frame's *main* window, so a
    ;; bottom side window spans the frame's whole width even when the
    ;; main area is divided left and right - which is what makes
    ;; transient's menu a full-width band rather than the bottom half of
    ;; one column.
    ;;
    ;; **The bidi arms are not carried**: this tree has no
    ;; `bidi-paragraph-direction', so a `window-sides-reversed' value of
    ;; `bidi' lays side windows out in the `nil' (left-to-right) order.
    ;; `window-sides-vertical' and the slot options are carried whole.
    ;;------------------------------------------------------------------

    (define (window--sides-verticalize-frame . args)
      ;; GNU Emacs's `window--sides-verticalize-frame' (`window.el:1216'):
      ;; "Maybe change side windows layout on specified FRAME."
      ;;--------------------------------------------------------------
      (let* ((frame (window-normalize-frame (window--opt args 0)))
             (root (frame-root-window frame))
             (main (window-main-window frame)))
        (when (and (not (eq? main root))
                   (not (eq? (window-parent main) root))
                   (window-combined-p main (*window-sides-vertical*)))
          (parameterize ((*window--sides-inhibit-check* #t)
                         (*ignore-window-parameters* #t))
            (let* ((first (window-child root))
                   (first-state
                    (and first (window-parameter first 'window-side)
                         (window-state-get first)))
                   (last (window-last-child root))
                   (last-state
                    (and last (window-parameter last 'window-side)
                         (window-state-get last)))
                   (dummy (get-buffer-create " *dummy*")))
              (dynamic-wind
                (lambda () #f)
                (lambda ()
                  (when first-state (delete-window first))
                  (when last-state (delete-window last))
                  (let ((major #f))
                    (when first-state
                      (set! major
                            (window--make-major-side-window
                             dummy
                             (if (*window-sides-vertical*) 'top 'left) 0))
                      (window-state-put first-state major #t))
                    (when last-state
                      (set! major
                            (window--make-major-side-window
                             dummy
                             (if (*window-sides-vertical*) 'bottom 'right) 0))
                      (window-state-put last-state major #t))))
                (lambda ()
                  (let ((dummy-buffer (get-buffer " *dummy*")))
                    (when dummy-buffer (%kill-buffer dummy-buffer))))))))))

    (define (window--sides-verticalize symbol value)
      ;; GNU Emacs's `window--sides-verticalize' (`window.el:1230'):
      ;; helper for customizing `window-sides-vertical'.
      ;;--------------------------------------------------------------
      ((get symbol 'custom-writer) symbol value)
      (dolist (frame (frame-list))
        (window--sides-verticalize-frame frame)))

    (define (window--sides-reverse-on-frame-p frame)
      ;; GNU Emacs's `window--sides-reverse-on-frame-p' (`window.el:879'):
      ;; "Return non-nil when side windows should appear reversed on
      ;; FRAME."
      ;;
      ;; Only the option's own arm is carried. The three `bidi' arms ask
      ;; `bidi-paragraph-direction', which this tree does not have, so a
      ;; `bidi' value answers nil - the `nil' order, named at the section
      ;; header.
      ;;--------------------------------------------------------------
      (let ((value (*window-sides-reversed*)))
        (cond
         ((or (eq? value #f) (eq? value #t)) value)
         (else #f))))

    (define (window--sides-reverse-all)
      ;; GNU Emacs's `window--sides-reverse-all' (`window.el:1244'):
      ;; "Maybe reverse side windows on all frames."
      ;;--------------------------------------------------------------
      (unless (*window--sides-inhibit-check*)
        (dolist (frame (frame-list))
          (window--sides-reverse-frame frame))))

    (define (window--sides-reverse-frame frame)
      ;; GNU Emacs's `window--sides-reverse-frame' (`window.el:1250'):
      ;; "Maybe reverse side windows on FRAME." The `bidi' arm that
      ;; records `window-sides-main-selected-window' is not carried
      ;; (no bidi).
      ;;--------------------------------------------------------------
      (window--sides-reverse-side frame 'top)
      (window--sides-reverse-side frame 'bottom))

    (define (window--sides-reverse-side frame side)
      ;; GNU Emacs's `window--sides-reverse-side' (`window.el:1261'):
      ;; "Maybe reverse windows on SIDE of FRAME."
      ;;--------------------------------------------------------------
      (parameterize ((*window--sides-inhibit-check* #t))
        (let ((major (window-with-parameter 'window-side side frame #t)))
        (when (and major (not (window-live-p major)))
          (let* ((first (window-child major))
                 (reversed (> (window-parameter first 'window-slot)
                              (window-parameter
                               (window-next-sibling first) 'window-slot)))
                 (reverse (window--sides-reverse-on-frame-p frame)))
            (unless (eq? reversed reverse)
              (let ((last (window-last-child major)))
                (while-e (and (not (eq? first last))
                              (not (eq? first (window-next-sibling last))))
                  (window-swap-states first last #t)
                  (set! first (window-next-sibling first))
                  (set! last (window-prev-sibling last))))))))))

    (define (window--sides-reverse symbol value)
      ;; GNU Emacs's `window--sides-reverse' (`window.el:1280'): helper
      ;; for customizing `window-sides-reversed'.
      ;;--------------------------------------------------------------
      ((get symbol 'custom-writer) symbol value)
      (remove-hook *buffer-list-update-hook* window--sides-reverse-all)
      (remove-hook *window-configuration-change-hook* window--sides-reverse-all)
      (dolist (frame (frame-list))
        (set-frame-parameter frame 'window-sides-main-selected-window #f))
      (when (eq? value 'bidi)
        (add-hook *buffer-list-update-hook* window--sides-reverse-all)
        (add-hook *window-configuration-change-hook* window--sides-reverse-all))
      (window--sides-reverse-all))

    (define-custom *window-sides-vertical* #f
      "If non-nil, left and right side windows occupy full frame height.
If nil, top and bottom side windows occupy full frame width."
      :type 'boolean
      :initialize custom-initialize-default
      :set window--sides-verticalize
      :group 'windows
      :version "26.1")

    (define-custom *window-sides-reversed* #f
      "Whether top/bottom side windows appear in reverse order.
When this is nil, side windows on the top and bottom of a frame
are always drawn from left to right with increasing slot values.
When this is t, side windows on the top and bottom of a frame are
always drawn from right to left with increasing slot values.

When this is `bidi', the drawing order is like that for the value
t if the value of `bidi-paragraph-direction' is `right-to-left'
in the buffer most recently shown in the window selected within
the main window area of this frame.  (This tree has no bidi, so
`bidi' is drawn in the nil order.)

The layout of side windows on the left or right of a frame is not
affected by the value of this variable."
      :type '(choice (const :tag "Never" #f)
                     (const :tag "Bidi" bidi)
                     (const :tag "Always" #t))
      :initialize custom-initialize-default
      :set window--sides-reverse
      :group 'windows
      :version "26.1")

    (define-custom *window-sides-slots* '(#f #f #f #f)
      "Number of available side window slots on each side of a frame.
The value is a list of four elements specifying the maximum
number of side windows that may be created on the left, top,
right and bottom side of any frame.

If an element is a number, `display-buffer-in-side-window' will
refrain from making a new side window if the number of windows on
that side is equal to or exceeds that number.  Rather, it will
reuse the window whose `window-slot' value is nearest to the slot
specified via its ALIST argument.  If an element is nil, this
means there's no bound on the number of windows on that side."
      :type 'list
      :version "24.1"
      :risky #t
      :group 'windows)

    (define (window--sides-shown . args)
      ;; GNU Emacs's `window--sides-shown' (`window.el:866', a
      ;; `defvar-local'): "Non-nil if this buffer was shown in a side
      ;; window once."
      ;;--------------------------------------------------------------
      (let ((buffer (or (window--opt args 0) (current-buffer))))
        (buffer-local-value buffer 'window--sides-shown #f)))
    (define (set!window--sides-shown value . args)
      (let ((buffer (or (window--opt args 0) (current-buffer))))
        (set-buffer-local-value! buffer 'window--sides-shown value)
        value))

    (define *window--sides-inhibit-check* (make-parameter #f))
    ;; ^ GNU Emacs's `window--sides-inhibit-check' (`window.el:876'):
    ;; "Non-nil means inhibit any checks on side windows." Emacs
    ;; `let`-binds it around the routines that rearrange side windows,
    ;; so it is a parameter.

    (define (window-with-parameter parameter . args)
      ;; GNU Emacs's `window-with-parameter' (`window.el:646'): "Return
      ;; first window on FRAME with PARAMETER non-nil."
      ;;--------------------------------------------------------------
      (let ((value (window--opt args 0))
            (frame (window--opt args 1))
            (any (window--opt args 2))
            (minibuf (window--opt args 3)))
        (let/ec found
          (walk-window-tree
           (lambda (window)
             (let ((this-value (window-parameter window parameter)))
               (when (and this-value
                          (or (not value) (equal? value this-value)))
                 (found window))))
           (or frame (selected-frame)) any minibuf)
          #f)))

    (define (window-total-size . args)
      ;; GNU Emacs's `window-total-size' (`window.el:1483'): "Return the
      ;; total height or width of WINDOW." ROUND is not carried: the
      ;; pixel arithmetic here is the window's exact size.
      ;;--------------------------------------------------------------
      (let ((window (window--opt args 0))
            (horizontal (window--opt args 1)))
        (if horizontal
            (window-total-width window)
            (window-total-height window))))

    (define (window--make-major-side-window-next-to side)
      ;; GNU Emacs's `window--make-major-side-window-next-to'
      ;; (`window.el:938'): "Return window to split for making a major
      ;; side window."
      ;;
      ;; The C's `(setq window ...)` used as a condition is
      ;; `(begin (set! window ...) window)` here: Guile's `set!` answers
      ;; the unspecified value, which is true, so the plain `set!`
      ;; spelling took the branch for every side and called
      ;; `window-next-sibling` on #f.
      ;;--------------------------------------------------------------
      (let ((root (frame-root-window))
            (window #f))
        (parameterize ((*window--sides-inhibit-check* #t))
          (cond
           ((or (and (eq? side 'left)
                     (begin (set! window
                                  (window-with-parameter
                                   'window-side 'right #f #t))
                            window))
                (and (eq? side 'top)
                     (begin (set! window
                                  (window-with-parameter
                                   'window-side 'bottom #f #t))
                            window)))
            (window-prev-sibling window))
           ((or (and (eq? side 'right)
                     (begin (set! window
                                  (window-with-parameter
                                   'window-side 'left #f #t))
                            window))
                (and (eq? side 'bottom)
                     (begin (set! window
                                  (window-with-parameter
                                   'window-side 'top #f #t))
                            window)))
            (window-next-sibling window))
           ((memq side '(left right))
            (cond
             ((*window-sides-vertical*) root)
             ((begin (set! window
                           (window-with-parameter 'window-side 'top #f #t))
                     window)
              (window-next-sibling window))
             ((begin (set! window
                           (window-with-parameter
                            'window-side 'bottom #f #t))
                     window)
              (window-prev-sibling window))
             (else root)))
           ((memq side '(top bottom))
            (cond
             ((not (*window-sides-vertical*)) root)
             ((begin (set! window
                           (window-with-parameter 'window-side 'left #f #t))
                     window)
              (window-next-sibling window))
             ((begin (set! window
                           (window-with-parameter
                            'window-side 'right #f #t))
                     window)
              (window-prev-sibling window))
             (else root)))
           (else root)))))

    (define (window--make-major-side-window buffer side slot . args)
      ;; GNU Emacs's `window--make-major-side-window' (`window.el:991'):
      ;; "Display BUFFER in a new major side window on the selected
      ;; frame."
      ;;--------------------------------------------------------------
      (let* ((alist (if (pair? args) (car args) '()))
             (left-or-right (memq side '(left right)))
             (next-to (window--make-major-side-window-next-to side))
             (on-side (cond ((eq? side 'top) 'above)
                            ((eq? side 'bottom) 'below)
                            (else side)))
             (window
              (parameterize ((*window--sides-inhibit-check* #t)
                             (*window-combination-resize* 'side)
                             (*window-combination-limit* #f)
                             (*ignore-window-parameters* #t))
                (split-window-no-error next-to #f on-side)))
             (alist
              (if (assq 'dedicated alist)
                  alist
                  (cons (cons 'dedicated
                              (or (*display-buffer-mark-dedicated*) 'side))
                        alist))))
        (when window
          ;; Protect the sibling (the main-window group) from
          ;; recombination (`window.el:1015', Bug#80665).
          (let ((sibling (or (window-prev-sibling window)
                             (window-next-sibling window))))
            (when (and sibling (window-child sibling))
              (set-window-combination-limit sibling #t)))
          ;; "Initialize `window-side' parameter of new window to SIDE
          ;; and make that parameter persistent."
          (set-window-parameter window 'window-side side)
          (unless (member '(window-side . writable)
                          (*window-persistent-parameters*))
            (*window-persistent-parameters*
             (cons '(window-side . writable)
                   (*window-persistent-parameters*))))
          (set-window-parameter window 'window-slot slot)
          (unless (member '(window-slot . writable)
                          (*window-persistent-parameters*))
            (*window-persistent-parameters*
             (cons '(window-slot . writable)
                   (*window-persistent-parameters*))))
          ;; Auto-adjust the size unless one was explicitly requested.
          (unless (if left-or-right
                      (cdr-safe (assq 'window-width alist))
                      (cdr-safe (assq 'window-height alist)))
            (set! alist
                  (cons (cons (if left-or-right 'window-width 'window-height)
                              (quotient
                               (window-total-size (frame-root-window)
                                                  left-or-right)
                               4))
                        alist)))
          (with-current-buffer buffer
            (set!window--sides-shown #t))
          ;; Install BUFFER in the new window and return WINDOW.
          (window--display-buffer buffer window 'window alist))))

    (define (display-buffer-in-side-window buffer alist)
      ;; GNU Emacs's `display-buffer-in-side-window' (`window.el:1048'):
      ;; "Display BUFFER in a side window of the selected frame."
      ;;--------------------------------------------------------------
      (let* ((side (or (cdr-safe (assq 'side alist)) 'bottom))
             (slot (or (cdr-safe (assq 'slot alist)) 0))
             (left-or-right (memq side '(left right))))
        (unless (memq side '(top bottom left right))
          (error "Invalid side ~a specified" side))
        (unless (number? slot)
          (error "Invalid slot ~a specified" slot))
        (let* ((major (window-with-parameter 'window-side side #f #t))
               (reversed (window--sides-reverse-on-frame-p (selected-frame)))
               (windows
                (cond
                 ((window-live-p major) (list major))
                 ((window-valid-p major)
                  (let* ((first (window-child major))
                         (next (window-next-sibling first))
                         (windows (if next (list next first) (list first))))
                    (when next
                      (set! reversed
                            (> (window-parameter first 'window-slot)
                               (window-parameter next 'window-slot)))
                      (let loop ((next (window-next-sibling next)))
                        (when next
                          (set! windows (cons next windows))
                          (loop (window-next-sibling next)))))
                    (if reversed windows (nreverse windows))))
                 (else '())))
               (slots (and major (max 1 (window-child-count major))))
               (max-slots
                (nth (cond ((eq? side 'left) 0)
                           ((eq? side 'top) 1)
                           ((eq? side 'right) 2)
                           (else 3))
                     (*window-sides-slots*)))
               (alist (if (assq 'dedicated alist)
                          alist
                          (cons (cons 'dedicated
                                      (or (*display-buffer-mark-dedicated*)
                                          'side))
                                alist)))
               (window #f)
               (this-window #f) (this-slot #f)
               (prev-window #f) (next-window #f)
               (best-window #f) (best-slot #f) (abs-slot #f))
          (parameterize ((*window--sides-inhibit-check* #t))
            (cond
             ((and (number? max-slots) (<= max-slots 0))
              ;; No side-slots available on this side.
              #f)
             ((not (pair? windows))
              ;; No major side window exists on this side: make one.
              (window--make-major-side-window buffer side slot alist))
             (else
              ;; Scan the windows on SIDE.
              (for-each
               (lambda (window)
                 (set! this-slot (window-parameter window 'window-slot))
                 (cond
                  ;; The following should not happen and probably be
                  ;; checked by `window--sides-check'.
                  ((not (number? this-slot)) #f)
                  ((= this-slot slot)
                   ;; A window with a matching slot has been found.
                   (set! this-window window))
                  (else
                   ;; Check if this window has a better slot value wrt
                   ;; the slot of the window we want.
                   (set! abs-slot
                         (if (or (and (> this-slot 0) (> slot 0))
                                 (and (< this-slot 0) (< slot 0)))
                             (abs (- slot this-slot))
                             (+ (abs slot) (abs this-slot))))
                   (unless (and best-slot (<= best-slot abs-slot))
                     (set! best-window window)
                     (set! best-slot abs-slot))
                   (if reversed
                       (cond ((<= this-slot slot)
                              (set! next-window window))
                             ((not prev-window)
                              (set! prev-window window)))
                       (cond ((<= this-slot slot)
                              (set! prev-window window))
                             ((not next-window)
                              (set! next-window window)))))))
               windows)
              ;; `this-window' is the first window with the same SLOT,
              ;; `prev-window' the window with the largest slot < SLOT
              ;; (a new window is created after it), `next-window' the
              ;; one with the smallest slot > SLOT (created before it),
              ;; `best-window' has the smallest absolute difference.
              (or (and this-window
                       ;; Reuse `this-window'.
                       (begin
                         (with-current-buffer buffer
                           (set!window--sides-shown #t))
                         (window--display-buffer buffer this-window
                                                 'reuse alist)))
                  (and (or (not max-slots) (< slots max-slots))
                       (or (and next-window
                                ;; Make the new window before
                                ;; `next-window'.
                                (let ((next-side (if left-or-right
                                                     'above 'left)))
                                  (parameterize
                                      ((*window-combination-resize* 'side))
                                    (set! window
                                          (split-window-no-error
                                           next-window #f next-side))
                                    window)))
                           (and prev-window
                                ;; Make the new window after
                                ;; `prev-window'.
                                (let ((prev-side (if left-or-right
                                                     'below 'right)))
                                  (parameterize
                                      ((*window-combination-resize* 'side))
                                    (set! window
                                          (split-window-no-error
                                           prev-window #f prev-side))
                                    window))))
                       (set-window-parameter window 'window-slot slot)
                       (with-current-buffer buffer
                         (set!window--sides-shown #t))
                       (window--display-buffer buffer window 'window
                                               alist))
                  (and best-window
                       ;; Reuse `best-window'.
                       (begin
                         ;; Give best-window the new slot value.
                         (set-window-parameter best-window 'window-slot slot)
                         (with-current-buffer buffer
                           (set!window--sides-shown #t))
                         (window--display-buffer buffer best-window
                                                 'reuse alist))))))))))

    (define (window-toggle-side-windows . args)
      ;; GNU Emacs's `window-toggle-side-windows' (`window.el:1213'):
      ;; "Toggle display of side windows on specified FRAME."
      ;;--------------------------------------------------------------
      (let* ((frame (window-normalize-frame (window--opt args 0)))
             (state (frame-parameter frame 'window-state)))
        (parameterize ((*window--sides-inhibit-check* #t))
          (cond
           ((window-with-parameter 'window-side #f frame)
            ;; At least one side window exists: remove all of them after
            ;; saving FRAME's state in its `window-state' parameter.
            (set-frame-parameter
             frame 'window-state (window-state-get (frame-root-window frame)))
            (parameterize ((*ignore-window-parameters* #t))
              (delete-other-windows (window-main-window frame))))
           (state
            ;; A window state was saved for FRAME: restore it and put the
            ;; current root window into its main window.
            (parameterize ((*window-combination-resize* #t))
              (let ((main-state
                     (window-state-get (frame-root-window frame))))
                (window-state-put state (frame-root-window frame) #t)
                (window-state-put main-state (window-main-window frame))))
            (window--sides-reverse-frame frame))
           (else
            (error "No side windows state found"))))))

    (define (window--sides-check-failed frame)
      ;; GNU Emacs's `window--sides-check-failed' (`window.el:1333'):
      ;; "Helper function for `window--sides-check'." Emacs wraps the
      ;; body in `(catch 'failed ...)` but signals before every
      ;; `(throw 'failed t)`, so the signal is the whole contract; the
      ;; port keeps the checks and lets the error out.
      ;;--------------------------------------------------------------
      (unless (window-main-window frame)
        (error "Frame ~a has no main window" frame))
      (dolist (side '(left top right bottom))
        (let ((window (window-with-parameter 'window-side side frame #t)))
          (when window
            ;; If WINDOW is live there must be no other window on this
            ;; frame with the same `window-side' parameter.
            (if (window-live-p window)
                (walk-window-tree
                 (lambda (this)
                   (when (and (eq? (window-parameter this 'window-side) side)
                              (not (eq? this window)))
                     (error "Window ~a has same side ~a as window ~a but no common parent"
                            this side window)))
                 frame #t 'nomini)
                (walk-window-tree
                 (lambda (this)
                   (if (eq? (window-parent this) window)
                       (unless (eq? (window-parameter this 'window-side) side)
                         (error "Window ~a has not same side ~a as its parent ~a"
                                this side window))
                       (when (and (eq? (window-parameter this 'window-side)
                                       side)
                                  (not (eq? this window)))
                         (error "Window ~a has same side ~a as major side window ~a but its parent is ~a"
                                this side window (window-parent this)))))
                 frame #t 'nomini)))))
      #f)

    (define (window--sides-check frame)
      ;; GNU Emacs's `window--sides-check' (`window.el:1369'): "Check
      ;; side windows configuration of FRAME... If the configuration is
      ;; invalid, reset the `window-side' parameters of all windows on
      ;; FRAME."
      ;;--------------------------------------------------------------
      (when (and (not (*window--sides-inhibit-check*))
                 (window-with-parameter 'window-side #f frame #t)
                 (window--sides-check-failed frame))
        ;; Reset all `window-side' parameters.
        (walk-window-tree
         (lambda (window)
           (set-window-parameter window 'window-side #f))
         frame #t 'nomini)
        ((*message-function*)
         ;; `editfns.scm`'s `format` is Emacs's - the template first,
         ;; not Guile's destination argument.
         (format "Side windows configuration reset for frame ~a"
                 frame))))

    ;; GNU Emacs's `display-buffer-overriding-action' (`window.el:8393'):
    ;; "The action to override all other actions in `display-buffer'."
    ;; Emacs `let'-binds it (`next-error-no-select'), so it is a
    ;; parameter.
    (define *display-buffer-overriding-action* (make-parameter #f))

    (define (display-buffer--inhibit-same-window? action)
      ;; Whether ACTION refuses the selected window. GNU Emacs's
      ;; `display-buffer' reads that two ways: a non-list ACTION means
      ;; `inhibit-same-window' outright - which is what `pop-to-buffer''s
      ;; second argument is, and so what `switch-to-buffer-other-window'
      ;; passes - and an action alist may say it in an
      ;; `inhibit-same-window' entry, which is how Emacs's
      ;; `Buffer-menu-other-window' binds `display-buffer-overriding-action'.
      ;;--------------------------------------------------------------
      ;; **`'()` is true in Scheme where Elisp's nil is false**, so the
      ;; empty action list needs its own arm: `(list? '())` is #t and
      ;; `(cdr '())` raises. Emacs's `(and action (not (listp action)))`
      ;; answers nil for it.
      (cond ((not action) #f)
            ((null? action) #f)
            ((not (list? action)) #t)
            (else
             (let ((entry (assq 'inhibit-same-window (cdr action))))
               (and entry (cdr entry) #t)))))

    (define display-buffer--same-window-action
      ;; GNU Emacs's `display-buffer--same-window-action' (window.el:8166):
      ;; "A `display-buffer' action for displaying in the same window.
      ;; Specifies to call `display-buffer-same-window'."
      ;;--------------------------------------------------------------
      (list 'display-buffer-same-window (cons 'inhibit-same-window #f)))

    (define (display-buffer-record-window type window buffer)
      ;; GNU Emacs's `display-buffer-record-window' (`window.el:6986'):
      ;; "Record information for window used by `display-buffer'."
      ;;
      ;; The `quit-restore` parameter is the four-element list Emacs
      ;; documents: the first element is `window`, `frame`, `same` or
      ;; `other`; the second is `window`, `frame`, or the tuple of the
      ;; buffer previously shown with its start, point, size and
      ;; combination direction; the third is the window selected when
      ;; the parameter was created; the fourth is BUFFER.
      ;;
      ;; **The third element is what `quit-window` selects afterwards**,
      ;; and for the `*Completions*` window it is the minibuffer window -
      ;; the window selected when TAB displayed the list. That is the
      ;; whole mechanism behind "RET in the completion list returns to
      ;; the prompt".
      ;;
      ;; `window-point-insertion-type` is read buffer-locally as the C
      ;; reads `Vwindow_point_insertion_type`; this tree has the slot
      ;; (`messages-buffer-mode` sets it) and no global variable, so the
      ;; buffer-local read is all there is.
      ;;--------------------------------------------------------------
      (cond
       ((eq? type 'reuse)
        (let ((quit-restore (window-parameter window 'quit-restore)))
          (if (eq? (window-buffer window) buffer)
              ;; WINDOW shows BUFFER already. Update WINDOW's
              ;; quit-restore parameter, if any.
              (when (pair? quit-restore)
                (set-car! quit-restore 'same)
                ;; The selected-window might have changed in between
                ;; (Bug#20353).
                (unless (or (eq? window (selected-window))
                            (eq? window (%quit-restore-nth quit-restore 2)))
                  (set-car! (cddr quit-restore) (selected-window))))
              ;; WINDOW shows another buffer.
              (with-current-buffer (window-buffer window)
                (set-window-parameter
                 window (if quit-restore 'quit-restore-prev 'quit-restore)
                 (list 'other
                       ;; A quintuple of WINDOW's buffer, start, point,
                       ;; height and combination direction.
                       (list (current-buffer) (window-start window)
                             ;; Preserve window-point-insertion-type
                             ;; (Bug#12855).
                             (copy-marker
                              (window-point window)
                              (buffer-local-value (current-buffer)
                                                  'window-point-insertion-type))
                             (if (window-combined-p window)
                                 (window-total-height window)
                                 (window-total-width window))
                             (window-combined-p window))
                       (selected-window) buffer))))))
       ((eq? type 'window)
        ;; WINDOW has been created on an existing frame.
        (set-window-parameter
         window 'quit-restore
         (list 'window 'window (selected-window) buffer)))
       ((eq? type 'frame)
        ;; WINDOW has been created on a new frame.
        (set-window-parameter
         window 'quit-restore
         (list 'frame 'frame (selected-window) buffer)))
       ((eq? type 'tab)
        ;; WINDOW is the selected window and BUFFER was created in a new
        ;; tab.
        (set-window-parameter
         window 'quit-restore
         (list 'tab 'tab (selected-window) buffer)))))

    (define (window--display-buffer buffer window type . args)
      ;; GNU Emacs's `window--display-buffer' (`window.el:5207'):
      ;; "Display BUFFER in WINDOW. WINDOW must be a live window chosen
      ;; by a buffer display action function for showing BUFFER. TYPE
      ;; tells whether WINDOW existed already before that action function
      ;; was called or is a new window created by that function."
      ;;
      ;; The action-alist tail - `bump-use-time`, `body-function`,
      ;; `window-height`, `window-width`, `preserve-size` - is not
      ;; carried: this tree's `display-buffer` has one display policy
      ;; rather than a list of action functions, and none of its callers
      ;; pass an alist entry for them. The dedicated handling is, because
      ;; it changes which `quit-window` branch applies.
      ;;--------------------------------------------------------------
      (let ((alist (if (pair? args) (car args) '())))
        (when (and (buffer-live-p buffer) (window-live-p window))
          (display-buffer-record-window type window buffer)
          (unless (eq? buffer (window-buffer window))
            ;; Unless WINDOW already shows BUFFER reset its dedicated
            ;; flag.
            (set-window-dedicated-p window #f)
            (set-window-buffer! window buffer))
          (let ((alist-dedicated (assq 'dedicated alist)))
            ;; Maybe dedicate WINDOW to BUFFER if asked for.
            (cond
             ;; Don't dedicate WINDOW if it is dedicated because it
             ;; shows BUFFER already or it is reused and is not a side
             ;; window.
             ((or (window-dedicated-p window)
                  (and (eq? type 'reuse)
                       (not (window-parameter window 'window-side)))))
             ;; Otherwise, if ALIST contains a 'dedicated entry, use
             ;; that entry's value (which may be nil).
             (alist-dedicated
              (set-window-dedicated-p window (cdr alist-dedicated)))
             ;; Otherwise, if 'display-buffer-mark-dedicated' is
             ;; non-nil, use that.
             ((*display-buffer-mark-dedicated*)
              (set-window-dedicated-p window (*display-buffer-mark-dedicated*)))))
          (when (memq type '(window frame tab))
            (set-window-prev-buffers window '()))
          ;; `body-function` (`window.el:7800`): a function the display
          ;; action runs to fill the window *after* it is shown. The
          ;; completion list's `display-buffer-at-bottom` action is its
          ;; one caller here; `inhibit-read-only` and
          ;; `inhibit-modification-hooks` are bound because the function
          ;; writes a read-only buffer.
          (let ((body-function (cdr-safe (assq 'body-function alist))))
            (when (procedure? body-function)
              (parameterize ((*inhibit-read-only* #t)
                             (*inhibit-modification-hooks* #t))
                (body-function window))))
          ;; **The `window-height`/`window-width` entries of ALIST**, the
          ;; part of `window--display-buffer` that resizes the window the
          ;; action chose (`window.el:7807-7930`). This is how
          ;; `warning--display-buffer` sizes a `*Warnings*` window to ten
          ;; lines: `(window-height . (lambda (window)
          ;; (fit-window-to-buffer window 10)))`.
          ;;
          ;; **The `frame` arms are not carried** - they need
          ;; `frame-text-width`/`-height`, which this tree does not have,
          ;; and this `display-buffer` never creates a frame. The
          ;; `window` arms are Emacs's, with PIXELWISE body sizes taken
          ;; from the window's box in pixels.
          ;;
          ;; `resize-temp-buffer-window-inhibit`, which the C sets in
          ;; every arm, belongs to `temp-buffer-resize-mode` and is not
          ;; ported; there is no reader for it here.
          (let* ((frame (window-frame window))
                 (quit-restore (window-parameter window 'quit-restore))
                 (window-height (assq 'window-height alist))
                 (height (and window-height (cdr window-height)))
                 (window-width (assq 'window-width alist))
                 (width (and window-width (cdr window-width))))
            (when (or (eq? type 'window)
                      (and (pair? quit-restore)
                           (eq? (car quit-restore) 'same)
                           (eq? (nth 1 quit-restore) 'window)))
              ;; Adjust HEIGHT of WINDOW if asked for.
              (cond
               ((not height) #f)
               ((number? height)
                (let* ((new-height
                        (if (integer? height)
                            height
                            (round (* (window-total-height
                                       (frame-root-window window))
                                      height))))
                       (delta (- new-height (window-total-height window))))
                  (when (and (window--resizable-p window delta #f 'safe)
                             (window-combined-p window))
                    (window-resize window delta #f 'safe))))
               ((and (pair? height) (eq? (car height) 'body-lines))
                (let* ((delta (- (* (frame-char-height frame) (cdr height))
                                 (window-box-height window))))
                  (and (window--resizable-p window delta #f 'safe
                                            #f #f #f #t)
                       (window-combined-p window)
                       (window-resize window delta #f 'safe #t))))
               ((procedure? height)
                (ignore-errors (height window))))
              ;; Adjust WIDTH of WINDOW if asked for.
              (cond
               ((not width) #f)
               ((number? width)
                (let* ((new-width
                        (if (integer? width)
                            width
                            (round (* (window-total-width
                                       (frame-root-window window))
                                      width))))
                       (delta (- new-width (window-total-width window))))
                  (when (and (window--resizable-p window delta #t 'safe)
                             (window-combined-p window #t))
                    (window-resize window delta #t 'safe))))
               ((and (pair? width) (eq? (car width) 'body-lines))
                (let* ((delta (- (* (frame-char-width frame) (cdr width))
                                 (window-box-width window))))
                  (and (window--resizable-p window delta #t 'safe
                                            #f #f #f #t)
                       (window-combined-p window #t)
                       (window-resize window delta #t 'safe #t))))
               ((procedure? width)
                (ignore-errors (width window)))))
          window))))

    (define *display-buffer-mark-dedicated* (make-parameter #f))
    ;; ^ GNU Emacs's `display-buffer-mark-dedicated' (`window.el:8022'):
    ;; "If non-nil, `display-buffer' marks the windows it creates as
    ;; dedicated." Emacs `let`-binds it (`minibuffer-completion-help`
    ;; binds it to `soft`), so it is a parameter.

    ;;----------------------------------------------------------------
    ;; The `display-buffer' action protocol - `window.el`'s
    ;;----------------------------------------------------------------
    ;;
    ;; `display-buffer' takes an ACTION: `(FUNCTIONS . ALIST)', where
    ;; FUNCTIONS is an action function, a list of them, or nil.  Each is
    ;; called with (BUFFER ALIST) until one answers a window.  Emacs
    ;; resolves a function name through its obarray; this tree has no
    ;; obarray, so a *symbol* in an action list is resolved through the
    ;; registry below, which the libraries defining such functions fill
    ;; as they load (`register-display-buffer-action!').  A procedure is
    ;; used as it stands.
    ;;
    ;; The optionals are `window--opt` reads, as elsewhere in this file.
    ;; `window--opt` is defined further down; a module-level reference to
    ;; a later definition is resolved when the library finishes loading.
    ;;--------------------------------------------------------------

    ;;----------------------------------------------------------------
    ;; `same-window-p' and the two lists it reads (`window.el:7355-7397')
    ;;
    ;; `display-buffer--maybe-same-window' (`display-buffer's fallback
    ;; action list) is its one user, and it is what lets a user say "show
    ;; this buffer in the selected window". The elements of both lists
    ;; may be a name (or regexp) or a cons cell whose car is one; the
    ;; cdr is a leftover from the days it held display parameters.
    ;;----------------------------------------------------------------

    (define-custom same-window-buffer-names
      '()
      "List of names of buffers that should be displayed in the \"same\" window.
`display-buffer', `pop-to-buffer' and other buffer display functions
will show a buffer in the selected window when its name matches an
element of this list.  Elements of the list may also be cons cells
whose cars are buffer names.  How the value is used is described in
the docstring of `same-window-p'."
      :type '(repeat (choice string (cons string t)))
      :group 'windows)

    (define-custom same-window-regexps
      '()
      "List of regexps saying which buffers should be displayed in the \"same\" window.
`display-buffer', `pop-to-buffer' and other buffer display functions
will show a buffer in the selected window when its name matches one
of these regexps.  Elements of the list may also be cons cells whose
cars are regexps.  How the value is used is described in the
docstring of `same-window-p'."
      :type '(repeat (choice regexp (cons regexp t)))
      :group 'windows)

    (define (same-window-p buffer-name)
      ;; GNU Emacs's `same-window-p' (`window.el:7377'): "Return non-nil
      ;; if buffer BUFFER-NAME would be shown in the \"same\" window."
      ;;--------------------------------------------------------------
      (cond
       ((not (string? buffer-name)) #f)
       ((member buffer-name (same-window-buffer-names)) #t)
       ((%assoc buffer-name (same-window-buffer-names)) #t)
       (else
        (let loop ((rest (same-window-regexps)))
          (cond
           ((null? rest) #f)
           ((let ((regexp (car rest)))
              (or (and (string? regexp)
                       (string-match-p regexp buffer-name))
                  (and (pair? regexp)
                       (string? (car regexp))
                       (string-match-p (car regexp) buffer-name))))
            #t)
           (else (loop (cdr rest))))))))

    (define-custom pop-up-windows
      #t
      "Non-nil means `display-buffer' should make a new window.
This variable is provided mainly for backward compatibility and
should not be used in new code."
      :type 'boolean
      :group 'windows)

    (define-custom pop-up-frames
      #f
      "Whether `display-buffer' should make a separate frame.
If nil, never make a separate frame.
If the value is `graphic-only', make a separate frame
on graphic displays only.
Any other non-nil value means always make a separate frame."
      :type '(choice
              (const :tag "Never" nil)
              (const :tag "On graphic displays" graphic-only)
              (const :tag "Always" t))
      :group 'windows)

    (define-custom display-buffer-reuse-frames
      #f
      "Non-nil means `display-buffer' should reuse frames.
If the buffer in question is already displayed in a frame, raise
that frame."
      :type 'boolean
      :group 'windows)

    (define-custom split-window-preferred-function
      (lambda (window) (split-window-sensibly window))
      "A function to split a window for `display-buffer'.
The function is called with one argument, a window, and should
return the new window, or nil if it did not split the window."
      :type 'function
      :group 'windows)

    (define-custom split-window-preferred-direction
      'longest
      "The first direction tried when Emacs needs to split a window.
If set to `vertical', `split-window-sensibly' tries to split
vertically first and then horizontally.
If set to `horizontal' it does the opposite.
If set to `longest' (the default), the first direction tried
depends on the frame shape: in landscape orientation it will be
like `horizontal', in portrait orientation it will be like
`vertical'."
      :type '(choice (const :tag "Split longest side first" longest)
                     (const :tag "Split width first" horizontal)
                     (const :tag "Split height first" vertical))
      :group 'windows)

    (define-custom split-height-threshold
      80
      "Minimum height for splitting the selected window into two windows.
Splitting is done only if the selected window is at least this
many lines high.  Putting the value to nil disables vertical
splitting."
      :type '(choice (const :tag "Disable vertical splitting" nil)
                     integer)
      :group 'windows)

    (define-custom split-width-threshold
      150
      "Minimum width for splitting windows horizontally.
If a window is at least this many columns wide, it may be able to
split into two side-by-side windows, provided `split-height-threshold'
allows.  Putting the value to nil disables horizontal splitting."
      :type '(choice (const :tag "Disable horizontal splitting" nil)
                     integer)
      :group 'windows)

    (define-custom even-window-sizes
      #t
      "If non-nil `display-buffer' will try to even window sizes.
Otherwise `display-buffer' will leave the window configuration
alone.  Special values are `height-only' to even heights only and
`width-only' to even widths only.  Any other value means to even
any of them."
      :type '(choice
              (const :tag "Never" nil)
              (const :tag "Side-by-side windows only" width-only)
              (const :tag "Windows above or below only" height-only)
              (const :tag "Always" t))
      :group 'windows)

    ;; GNU Emacs's `ignore-window-parameters` (`window.el:76'): "If
    ;; non-nil, ignore `window-atom' and `window-side' parameters while
    ;; splitting and deleting windows unless the `ignore' parameter of
    ;; the respective window is t." Emacs `let`-binds it around the
    ;; side-window routines, so it is a parameter.
    (define *ignore-window-parameters* (make-parameter #f))

    (define *display-buffer-action-functions* (make-hash-table))

    (define (register-display-buffer-action! name function)
      ;; The stand-in for Emacs's obarray lookup (`functionp` on the
      ;; symbol in an action list): a library defining an action function
      ;; records it here as it loads, and `display-buffer' resolves the
      ;; symbol through this table.  A procedure in an action list needs
      ;; no registration.
      (hashq-set! *display-buffer-action-functions* name function))

    (define (window-full-width-p . args)
      ;; GNU Emacs's `window-full-width-p' (`window.c`): "Return t if
      ;; WINDOW is as wide as its frame.  WINDOW must be a valid window
      ;; and defaults to the selected one."  The test is `indentc.scm`'s
      ;; `window-full-width?` (`WINDOW_FULL_WIDTH_P`), which is this
      ;; library's lower half.
      (window-full-width?
       (window-normalize-window (window--opt args 0) #t)))

    (define (window-no-other-p . args)
      ;; GNU Emacs's `window-no-other-p' (`window.el:431').
      (let ((window (window-normalize-window (window--opt args 0) #t)))
        (and (not (*ignore-window-parameters*))
             (window-parameter window 'no-other-window))))

    (define (get-window-with-predicate predicate . args)
      ;; GNU Emacs's `get-window-with-predicate' (`window.el:2468'):
      ;; "Return a live window satisfying PREDICATE... Windows are
      ;; scanned starting with the window following the selected window.
      ;; If no window satisfies PREDICATE, return DEFAULT."
      (let* ((minibuf (if (pair? args) (car args) #f))
             (all-frames (if (and (pair? args) (pair? (cdr args)))
                             (list-ref args 1) #f))
             (default (if (and (pair? args) (pair? (cdr args))
                               (pair? (cddr args)))
                          (list-ref args 2) #f))
             (windows (window-list-1 (next-window #f minibuf all-frames)
                                     minibuf all-frames)))
        (let loop ((ws windows))
          (cond ((null? ws) default)
                ((predicate (car ws)) (car ws))
                (else (loop (cdr ws)))))))

    (define some-window get-window-with-predicate)
    ;; ^ `(defalias 'some-window 'get-window-with-predicate)'.

    (define (get-lru-window . args)
      ;; GNU Emacs's `get-lru-window' (`window.el:2511').
      (let ((all-frames (window--opt args 0))
            (dedicated (window--opt args 1))
            (not-selected (window--opt args 2))
            (no-other (window--opt args 3)))
        (let ((windows (window-list-1 #f 'nomini all-frames))
              (best-window #f) (best-time #f)
              (second-best-window #f) (second-best-time #f))
          (for-each
           (lambda (window)
             (when (and (or dedicated (not (window-dedicated-p window)))
                        (or (not not-selected)
                            (not (eq? window (selected-window))))
                        (or (not no-other) (not (window-no-other-p window))))
               (let ((time (window-use-time window)))
                 (if (or (eq? window (selected-window))
                         (not (window-full-width-p window)))
                     (when (or (not second-best-time) (< time second-best-time))
                       (set! second-best-time time)
                       (set! second-best-window window))
                     (when (or (not best-time) (< time best-time))
                       (set! best-time time)
                       (set! best-window window))))))
           windows)
          (or best-window second-best-window))))

    (define (get-mru-window . args)
      ;; GNU Emacs's `get-mru-window' (`window.el:2589').
      (let ((all-frames (window--opt args 0))
            (dedicated (window--opt args 1))
            (not-selected (window--opt args 2))
            (no-other (window--opt args 3)))
        (let ((best-window #f) (best-time #f))
          (for-each
           (lambda (window)
             (let ((time (window-use-time window)))
               (when (and (or dedicated (not (window-dedicated-p window)))
                          (or (not not-selected)
                              (not (eq? window (selected-window))))
                          (or (not no-other) (not (window-no-other-p window)))
                          (or (not best-time) (> time best-time)))
                 (set! best-time time)
                 (set! best-window window))))
           (window-list-1 #f 'nomini all-frames))
          best-window)))

    (define (get-largest-window . args)
      ;; GNU Emacs's `get-largest-window' (`window.el:2589').  Its
      ;; `no-other' test is `(or (not no-other) (window-no-other-p
      ;; window))' in Emacs 31 - the `not' is missing there - and that
      ;; is copied as it stands.
      (let ((all-frames (window--opt args 0))
            (dedicated (window--opt args 1))
            (not-selected (window--opt args 2))
            (no-other (window--opt args 3)))
        (let ((best-size 0) (best-window #f))
          (for-each
           (lambda (window)
             (when (and (or dedicated (not (window-dedicated-p window)))
                        (or (not not-selected)
                            (not (eq? window (selected-window))))
                        (or (not no-other) (window-no-other-p window)))
               (let ((size (* (window-pixel-height window)
                              (window-pixel-width window))))
                 (when (> size best-size)
                   (set! best-size size)
                   (set! best-window window)))))
           (window-list-1 #f 'nomini all-frames))
          best-window)))

    (define (window--frame-usable-p frame)
      ;; GNU Emacs's `window--frame-usable-p' (`window.el:7693'):
      ;; "Return FRAME if it can be used to display a buffer."  A live
      ;; frame whose root window is itself the minibuffer window is a
      ;; minibuffer-only frame and is not usable; every other live frame
      ;; is.
      (if (frame-live-p frame)
          (let ((window (frame-root-window frame)))
            (if (and (window-live-p window)
                     (window-minibuffer-p window))
                #f
                frame))
          #f))

    (define (window--pop-up-frames alist)
      ;; GNU Emacs's `window--pop-up-frames' (`window.el:7417').
      (let* ((override (assq 'pop-up-frames alist))
             (pop-up (if override (cdr override) (pop-up-frames))))
        (if (eq? pop-up 'graphic-only)
            (display-graphic-p)
            pop-up)))

    (define (window--maybe-raise-frame frame)
      ;; GNU Emacs's `window--maybe-raise-frame' (`window.el:7931').
      ;; The minibuffer-selected-window arm is not carried:
      ;; `minibuffer-selected-window` is `minibuffer.scm`'s and this
      ;; library is below it.  With no minibuffer up it contributes
      ;; nothing in Emacs either.
      (make-frame-visible frame)
      (unless (or (frame-parameter frame 'no-focus-on-map)
                  (frame-parameter frame 'no-accept-focus)
                  (eq? frame (selected-frame)))
        (raise-frame frame)))

    (define (window-splittable-p window . args)
      ;; GNU Emacs's `window-splittable-p' (`window.el:7470').
      (let ((horizontal (window--opt args 0)))
        (if (and (window-live-p window)
                 (not (window-parameter window 'window-side)))
          (with-current-buffer (window-buffer window)
            (if horizontal
                ;; A window can be split horizontally when its width is
                ;; not fixed, it is at least `split-width-threshold'
                ;; columns wide and at least twice as wide as
                ;; `window-min-width' and 2.
                (and (not (window-size-fixed-p window #t 'preserved))
                     (integer? (split-width-threshold))
                     (>= (window-width window)
                         (max (split-width-threshold)
                              (* 2 (max (window-min-width) 2)))))
                ;; A window can be split vertically when its height is
                ;; not fixed, it is at least `split-height-threshold'
                ;; lines high, and at least twice as high as
                ;; `window-min-height' and 2 if it has a mode line or 1.
                (and (not (window-size-fixed-p window #f 'preserved))
                     (integer? (split-height-threshold))
                     (>= (window-height window)
                         (max (split-height-threshold)
                              (* 2 (max (window-min-height)
                                        (if (window-mode-line-height window)
                                            2
                                            1)))))))))))

    (define (split-window-sensibly . args)
      ;; GNU Emacs's `split-window-sensibly' (`window.el:7602').
      (let ((window (or (window--opt args 0) (selected-window))))
        (or (if (or (eq? (split-window-preferred-direction) 'horizontal)
                    (and (eq? (split-window-preferred-direction) 'longest)
                         (window--frame-landscape-p (window-frame window))))
                (or (window--try-horizontal-split window)
                    (window--try-vertical-split window))
                (or (window--try-vertical-split window)
                    (window--try-horizontal-split window)))
            (and
             ;; If WINDOW is the only usable window on its frame (it is
             ;; the only one or, not being the only one, all the other
             ;; ones are dedicated) and is not the minibuffer window, try
             ;; to split it vertically disregarding the value of
             ;; `split-height-threshold'.
             (let ((frame (window-frame window)))
               (or (eq? window (frame-root-window frame))
                   (let/ec done
                     (walk-window-tree
                      (lambda (w)
                        (unless (or (eq? w window) (window-dedicated-p w))
                          (done #f)))
                      frame #f 'nomini)
                     #t)))
             (not (window-minibuffer-p window))
             (parameterize ((split-height-threshold 0))
               (window--try-vertical-split window))))))

    (define (window--try-vertical-split window)
      ;; GNU Emacs's `window--try-vertical-split' (`window.el').
      (if (window-splittable-p window)
          (with-selected-window window
            (split-window-below))
          #f))

    (define (window--try-horizontal-split window)
      ;; GNU Emacs's `window--try-horizontal-split' (`window.el').
      (if (window-splittable-p window #t)
          (with-selected-window window
            (split-window-right))
          #f))

    (define (window--frame-landscape-p . args)
      ;; GNU Emacs's `window--frame-landscape-p' (`window.el').
      (let ((frame (or (window--opt args 0) (selected-frame))))
        (if (display-graphic-p frame)
            (> (frame-pixel-width frame) (frame-pixel-height frame))
            ;; On a terminal, displayed characters are usually roughly
            ;; twice as tall as they are wide.
            (> (frame-width frame) (* 2 (frame-height frame))))))

    (define (window--try-to-split-window window . args)
      ;; GNU Emacs's `window--try-to-split-window' (`window.el:7667').
      (let ((alist (or (window--opt args 0) '())))
        (and (window-live-p window)
             (not (frame-parameter (window-frame window) 'unsplittable))
             (let* ((limit (if (or (eq? (*window-combination-limit*) 'display-buffer)
                                  (and (eq? (*window-combination-limit*)
                                            'window-size)
                                       (or (cdr-safe (assq 'window-height alist))
                                           (cdr-safe (assq 'window-width alist)))))
                               #t
                               (*window-combination-limit*)))
                    (new-window
                     (parameterize ((*window-combination-limit* limit))
                       ;; Since `split-window-preferred-function' might
                       ;; throw an error use a guard.
                       (guard (e (else #f))
                         ((split-window-preferred-function) window)))))
               (and (window-live-p new-window) new-window)))))

    (define (display-buffer--lru-window alist)
      ;; GNU Emacs's `display-buffer--lru-window' (`window.el:9206').
      (let ((windows (window-list-1 #f 'nomini (cdr-safe (assq 'lru-frames alist))))
            (lru-time (cdr-safe (assq 'lru-time alist)))
            (min-width (cdr-safe (assq 'window-min-width alist)))
            (min-height (cdr-safe (assq 'window-min-height alist)))
            (not-this-window (cdr-safe (assq 'inhibit-same-window alist)))
            (best-window #f) (best-time #f)
            (second-best-window #f) (second-best-time #f))
        (for-each
         (lambda (window)
           (when (and (not (window-dedicated-p window))
                      (or (not not-this-window)
                          (not (eq? window (selected-window)))))
             (let ((time (window-use-time window)))
               (unless (and (number? lru-time) (> time lru-time))
                 (if (or (eq? window (selected-window))
                         (and min-width
                              (or (and (number? min-width)
                                       (< (window-width window) min-width))
                                  (and (eq? min-width 'full-width)
                                       (not (window-full-width-p window)))))
                         (and min-height
                              (or (and (number? min-height)
                                       (< (window-height window) min-height))
                                  (and (eq? min-height 'full-height)
                                       (not (window-full-height-p window))))))
                     ;; This window is either selected or does not meet
                     ;; the size restrictions - so it's only a second
                     ;; best choice.
                     (when (or (not second-best-time)
                               (< time second-best-time))
                       (set! second-best-time time)
                       (set! second-best-window window))
                     ;; This window is not selected and does meet the
                     ;; size restrictions.  It's the best choice so far.
                     (when (or (not best-time) (< time best-time))
                       (set! best-time time)
                       (set! best-window window)))))))
         windows)
        (or best-window second-best-window)))

    (define (window--even-window-sizes window)
      ;; GNU Emacs's `window--even-window-sizes' (`window.el:7726').
      (when (and (= (window-child-count (window-parent window)) 2)
                 (eq? (window-parent (selected-window))
                      (window-parent window)))
        (cond
         ((and (not (memq (even-window-sizes) '(#f height-only)))
               (window-combined-p window #t)
               (> (window-total-width (selected-window))
                  (window-total-width window)))
          (guard (e (else #f))
            (enlarge-window
             (quotient (- (window-total-width window)
                          (window-total-width (selected-window)))
                       2)
             #t)))
         ((and (not (memq (even-window-sizes) '(#f width-only)))
               (window-combined-p window)
               (> (window-total-height (selected-window))
                  (window-total-height window)))
          (guard (e (else #f))
            (enlarge-window
             (quotient (- (window-total-height window)
                          (window-total-height (selected-window)))
                       2)))))))

    (define-command (delete-other-windows-vertically . rest)
      ;; GNU Emacs's `delete-other-windows-vertically' (`window.el:4544').
      "Delete the windows in the same column with WINDOW, but not WINDOW itself.
This may be a useful alternative binding for \\[delete-other-windows]
 if you often split windows horizontally."
      (interactive '())
      (let* ((window (or (window--opt rest 0) (selected-window)))
             (edges (window-edges window))
             (w window)
             (delenda '()))
        (let loop ()
          (set! w (next-window w 1))
          (unless (eq? w window)
            (let ((e (window-edges w)))
              (when (and (= (car e) (car edges))
                         (= (car (cdr (cdr e))) (car (cdr (cdr edges)))))
                (set! delenda (cons w delenda))))
            (loop)))
        (for-each delete-window delenda)))

    (define *posn-at-point-function* (make-parameter #f))
    (define *active-minibuffer-window-function* (make-parameter #f))

    (define (window--in-direction-2 window posn . args)
      ;; GNU Emacs's `window--in-direction-2' (`window.el:2305').
      (let ((horizontal (window--opt args 0)))
        (if horizontal
            (let ((top (window-pixel-top window)))
              (if (> top posn)
                  (- top posn)
                  (- posn top (window-pixel-height window))))
            (let ((left (window-pixel-left window)))
              (if (> left posn)
                  (- left posn)
                  (- posn left (window-pixel-width window)))))))

    (define (window-in-direction direction . args)
      ;; GNU Emacs's `window-in-direction' (`window.el:2322').
      (let ((window (window-normalize-window (window--opt args 0) #t))
            (ignore (window--opt args 1))
            (sign (window--opt args 2))
            (wrap (window--opt args 3))
            (minibuf (window--opt args 4)))
        (cond ((eq? direction 'up) (set! direction 'above))
              ((eq? direction 'down) (set! direction 'below))
              ((not (memq direction '(above below left right)))
               (error "Wrong direction ~a" direction)))
        (let* ((frame (window-frame window))
               (hor (memq direction '(left right)))
               (first (if hor
                          (window-pixel-left window)
                          (window-pixel-top window)))
               (last (+ first (window-size window hor #t)))
               ;; The column / row value of `posn-at-point' can be nil
               ;; for the mini-window, guard against that.
               (posn
                (cond
                 ((and (number? sign) (< sign 0))
                  (if hor
                      (- (+ (window-pixel-top window)
                             (window-pixel-height window))
                           1)
                      (- (+ (window-pixel-left window)
                             (window-pixel-width window))
                           1)))
                 ((and (number? sign) (> sign 0))
                  (if hor
                      (window-pixel-top window)
                      (window-pixel-left window)))
                 (else
                  (let* ((fn (*posn-at-point-function*))
                         (posn (and fn (fn (window-point window) window)))
                         (posn-cons (and posn (nth 2 posn))))
                    (if hor
                        (+ (or (cdr-safe posn-cons) 1) (window-pixel-top window))
                        (+ (or (car-safe posn-cons) 1) (window-pixel-left window)))))))
               (best-edge
                (cond ((eq? direction 'below) (frame-pixel-height frame))
                      ((eq? direction 'right) (frame-pixel-width frame))
                      (else -1)))
               (best-edge-2 best-edge)
               (best-diff-2 (if hor
                                (frame-pixel-height frame)
                                (frame-pixel-width frame)))
               (best #f) (best-2 #f) (best-diff-2-new #f))
          (walk-window-tree
           (lambda (w)
             (let* ((w-top (window-pixel-top w))
                    (w-left (window-pixel-left w)))
               (cond
                ((or (eq? window w)
                     ;; Ignore ourselves.
                     (and (window-no-other-p w)
                          ;; Ignore W unless IGNORE is non-nil.
                          (not ignore))))
                (hor
                 (cond
                  ((and (<= w-top posn)
                        (< posn (+ w-top (window-pixel-height w))))
                   ;; W is to the left or right of WINDOW and covers POSN.
                   (when (or (and (eq? direction 'left)
                                  (or (and (<= w-left first) (> w-left best-edge))
                                      (and wrap
                                           (window-at-side-p window 'left)
                                           (window-at-side-p w 'right))))
                             (and (eq? direction 'right)
                                  (or (and (>= w-left last) (< w-left best-edge))
                                      (and wrap
                                           (window-at-side-p window 'right)
                                           (window-at-side-p w 'left)))))
                     (set! best-edge w-left)
                     (set! best w)))
                  ((and (or (and (eq? direction 'left)
                                 (<= (+ w-left (window-pixel-width w)) first))
                            (and (eq? direction 'right) (<= last w-left)))
                        ;; W is to the left or right of WINDOW but does
                        ;; not cover POSN.
                        (set! best-diff-2-new
                              (window--in-direction-2 w posn hor))
                        (or (< best-diff-2-new best-diff-2)
                            (and (= best-diff-2-new best-diff-2)
                                 (if (eq? direction 'left)
                                     (> w-left best-edge-2)
                                     (< w-left best-edge-2)))))
                   (set! best-edge-2 w-left)
                   (set! best-diff-2 best-diff-2-new)
                   (set! best-2 w))))
                ((and (<= w-left posn)
                      (< posn (+ w-left (window-pixel-width w))))
                 ;; W is above or below WINDOW and covers POSN.
                 (when (or (and (eq? direction 'above)
                                (or (and (<= w-top first) (> w-top best-edge))
                                    (and wrap
                                         (window-at-side-p window 'top)
                                         (if (let ((fn (*active-minibuffer-window-function*)))
                                               (and fn (fn)))
                                             (minibuffer-window-active-p w)
                                             (window-at-side-p w 'bottom)))))
                           (and (eq? direction 'below)
                                (or (and (>= w-top first) (< w-top best-edge))
                                    (and wrap
                                         (if (let ((fn (*active-minibuffer-window-function*)))
                                               (and fn (fn)))
                                             (minibuffer-window-active-p window)
                                             (window-at-side-p window 'bottom))
                                         (window-at-side-p w 'top)))))
                   (set! best-edge w-top)
                   (set! best w)))
                ((and (or (and (eq? direction 'above)
                               (<= (+ w-top (window-pixel-height w)) first))
                          (and (eq? direction 'below) (<= last w-top)))
                      ;; W is above or below WINDOW but does not cover
                      ;; POSN.
                      (set! best-diff-2-new
                            (window--in-direction-2 w posn hor))
                      (or (< best-diff-2-new best-diff-2)
                          (and (= best-diff-2-new best-diff-2)
                               (if (eq? direction 'above)
                                   (> w-top best-edge-2)
                                   (< w-top best-edge-2)))))
                 (set! best-edge-2 w-top)
                 (set! best-diff-2 best-diff-2-new)
                 (set! best-2 w)))))
           frame #f minibuf)
          (or best best-2))))

    (define (display-buffer-same-window buffer alist)
      ;; GNU Emacs's `display-buffer-same-window' (`window.el:8500').
      (if (or (cdr-safe (assq 'inhibit-same-window alist))
              (window-minibuffer-p (selected-window))
              (window-dedicated-p (selected-window)))
          #f
          (window--display-buffer buffer (selected-window) 'reuse alist)))

    (define (display-buffer-reuse-window buffer alist)
      ;; GNU Emacs's `display-buffer-reuse-window' (`window.el:8549').
      ;; `reuse-indirect' is not carried - this tree has no indirect
      ;; buffers (`buffer-base-buffer` answers nil for every buffer).
      (let* ((reusable-frames (assq 'reusable-frames alist))
             (frames (cond (reusable-frames (cdr reusable-frames))
                           ((window--pop-up-frames alist) 0)
                           ((display-buffer-reuse-frames) 0)
                           (else (last-nonminibuffer-frame))))
             (inhibit-same (cdr-safe (assq 'inhibit-same-window alist)))
             (window
              ;; Avoid calling `get-buffer-window-list' if the selected
              ;; window already shows BUFFER and can be used.
              (if (and (eq? buffer (window-buffer (selected-window)))
                       (not inhibit-same))
                  (selected-window)
                  ;; Preferably use a window on the selected frame, if
                  ;; such a window exists.
                  (let* ((windows-raw
                          (get-buffer-window-list buffer 'nomini frames #f))
                         (windows (if inhibit-same
                                      (delq (selected-window) windows-raw)
                                      windows-raw))
                         (first (if (pair? windows) (car windows) #f))
                         (this-frame (selected-frame)))
                    (cond
                     ((not first) #f)
                     ((eq? (window-frame first) this-frame) first)
                     (else
                      (or (let/ec found
                            (for-each
                             (lambda (next)
                               (when (eq? (window-frame next) this-frame)
                                 (found next)))
                             (cdr windows))
                            #f)
                          first)))))))
        (if (window-live-p window)
            (let ((result (window--display-buffer buffer window 'reuse alist)))
              (unless (cdr-safe (assq 'inhibit-switch-frame alist))
                (window--maybe-raise-frame (window-frame window)))
              result)
            #f)))

    (define (display-buffer-pop-up-window buffer alist)
      ;; GNU Emacs's `display-buffer-pop-up-window' (`window.el:8750').
      (let ((frame (or (window--frame-usable-p (selected-frame))
                       (window--frame-usable-p (last-nonminibuffer-frame))))
            (window #f))
        (if (and (or (not (frame-parameter (or frame (selected-frame)) 'unsplittable))
                     ;; If the selected frame cannot be split, look at
                     ;; `last-nonminibuffer-frame'.
                     (and (eq? frame (selected-frame))
                          (begin (set! frame (last-nonminibuffer-frame)) frame)
                          (window--frame-usable-p frame)
                          (not (frame-parameter frame 'unsplittable))))
                   ;; Attempt to split largest or least recently used
                   ;; window.
                   ;; **The `set!`'s value in a test position must be
                   ;; written out**: Guile's `set!` answers the
                   ;; unspecified value, which is true, where Emacs's
                   ;; `setq` answers the new value - so when both splits
                   ;; failed the branch was entered with WINDOW false and
                   ;; `(window-frame window)` raised "expecting struct:
                   ;; #f". Reached with two windows whose split is not
                   ;; allowed (`split-window-sensibly` answers nil for
                   ;; both directions).
                   (begin
                     (set! window
                           (or (window--try-to-split-window
                                (get-largest-window frame #t) alist)
                               (window--try-to-split-window
                                (get-lru-window frame #t) alist)))
                     window))
            (let ((result (window--display-buffer buffer window 'window alist)))
              (unless (cdr-safe (assq 'inhibit-switch-frame alist))
                (window--maybe-raise-frame (window-frame window)))
              result)
          #f)))

    (define (display-buffer-use-some-window buffer alist)
      ;; GNU Emacs's `display-buffer-use-some-window' (`window.el:9265').
      (let* ((not-this-window (cdr-safe (assq 'inhibit-same-window alist)))
             (some-window-method (cdr-safe (assq 'some-window alist)))
             (frame (or (window--frame-usable-p (selected-frame))
                        (window--frame-usable-p (last-nonminibuffer-frame))))
             (window
              ;; Reuse an existing window.
              (or (cond
                   ((memq some-window-method '(#f lru))
                    (display-buffer--lru-window
                     ;; If ALIST specifies `lru-frames' or
                     ;; `window-min-width' let them prevail.
                     (append alist
                             (list (cons 'lru-frames frame)
                                   (cons 'window-min-width 'full-width)))))
                   ((eq? some-window-method 'mru)
                    (get-mru-window #f #f #t))
                   ((procedure? some-window-method)
                    (some-window-method buffer alist)))
                  (let ((w (get-buffer-window buffer 'visible)))
                    (unless (and not-this-window
                                 (eq? w (selected-window)))
                      w))
                  (get-largest-window 'visible #f not-this-window)
                  (let ((w (get-buffer-window buffer 0)))
                    (unless (and not-this-window
                                 (eq? w (selected-window)))
                      w))
                  (get-largest-window 0 #f not-this-window)))
             (quit-restore (and (window-live-p window)
                                (window-parameter window 'quit-restore)))
             (quint (and quit-restore (nth 1 quit-restore))))
        (if (window-live-p window)
          (begin
          ;; If the window was used by `display-buffer' before, try to
          ;; resize it to its old height but don't signal an error.
          (when (and (list? quint)
                     (integer? (nth 3 quint))
                     (eq? (nth 4 quint) (window-combined-p window))
                     (> (nth 3 quint) (window-total-height window)))
            (guard (e (else #f))
              (window-resize window (- (nth 3 quint)
                                       (window-total-height window)))))
          (let ((result (window--display-buffer buffer window 'reuse alist)))
            (window--even-window-sizes window)
            (unless (cdr-safe (assq 'inhibit-switch-frame alist))
              (window--maybe-raise-frame (window-frame window)))
            result))
          #f)))

    ;; The rest of `display-buffer-fallback-action` (`window.el:8138'):
    ;; the pieces that decide between "same window", "an existing window"
    ;; and "a new window". `display-buffer' runs them in that order after
    ;; the ACTION's own functions, and the split arm is *third* - before
    ;; `display-buffer-use-some-window' - which is what makes a popup
    ;; window appear beside the current one rather than replace what
    ;; another window shows.
    (define-custom pop-up-frame-function
      (lambda () (make-frame (pop-up-frame-alist)))
      "Function to call to make a new frame for `display-buffer'."
      :type 'function
      :group 'frames)

    (define-custom pop-up-frame-alist
      '()
      "Alist of parameters for automatically generated new frames.
If non-nil, the value you specify here is used by the default
`pop-up-frame-function' for the creation of new frames."
      :type '(repeat (cons symbol sexp))
      :group 'frames)

    (define (display-buffer--maybe-same-window buffer alist)
      ;; GNU Emacs's `display-buffer--maybe-same-window'
      ;; (`window.el:8537'): "If `same-window-p' returns non-nil for
      ;; BUFFER's name, call `display-buffer-same-window' and return its
      ;; value. Otherwise, return nil."
      ;;--------------------------------------------------------------
      (and (same-window-p (buffer-name buffer))
           (display-buffer-same-window buffer alist)))

    (define (display-buffer-pop-up-frame buffer alist)
      ;; GNU Emacs's `display-buffer-pop-up-frame' (`window.el:8719'):
      ;; "Display BUFFER in a new frame. This works by calling
      ;; `pop-up-frame-function'."
      ;;
      ;; `pop-up-frame-alist` is `let`-bound in the C, so it is
      ;; `parameterize`d here.
      ;;--------------------------------------------------------------
      (let* ((params (cdr-safe (assq 'pop-up-frame-parameters alist)))
             (frame #f)
             (window #f))
        (parameterize ((pop-up-frame-alist
                        (append (or params '()) (pop-up-frame-alist))))
          (if (and (pop-up-frame-function)
                   ;; Make BUFFER current so `make-frame' will use it as
                   ;; the new frame's buffer (bug#15133).
                   (with-current-buffer buffer
                     (begin (set! frame ((pop-up-frame-function))) frame))
                   (set! window (frame-selected-window frame)))
              (let ((result (window--display-buffer buffer window 'frame alist)))
                (unless (cdr-safe (assq 'inhibit-switch-frame alist))
                  (window--maybe-raise-frame frame))
                result)
              #f))))

    (define (display-buffer--maybe-pop-up-frame buffer alist)
      ;; GNU Emacs's `display-buffer--maybe-pop-up-frame'
      ;; (`window.el:8801'): "Try displaying BUFFER based on
      ;; `pop-up-frames'."
      ;;--------------------------------------------------------------
      (and (window--pop-up-frames alist)
           (display-buffer-pop-up-frame buffer alist)))

    (define (display-buffer--maybe-pop-up-window buffer alist)
      ;; GNU Emacs's `display-buffer--maybe-pop-up-window'
      ;; (`window.el:8812'): "If `pop-up-windows' is non-nil, try with
      ;; `display-buffer-pop-up-window'."
      ;;--------------------------------------------------------------
      (and (pop-up-windows)
           (display-buffer-pop-up-window buffer alist)))

    (define (display-buffer--maybe-pop-up-frame-or-window buffer alist)
      ;; GNU Emacs's `display-buffer--maybe-pop-up-frame-or-window'
      ;; (`window.el:8788').
      ;;--------------------------------------------------------------
      (or (display-buffer--maybe-pop-up-frame buffer alist)
          (display-buffer--maybe-pop-up-window buffer alist)))

    (define (display-buffer-in-previous-window buffer alist)
      ;; GNU Emacs's `display-buffer-in-previous-window'
      ;; (`window.el:9127'): "Display BUFFER in a window previously
      ;; showing it."
      ;;
      ;; The order of preference is the C's: a window that showed BUFFER
      ;; before and is not selected, then one ALIST's `previous-window'
      ;; names, then the selected window when one of those two rules
      ;; allows it. **A `previous-window` given as a symbol naming a
      ;; variable is not carried** - this tree has no `symbol-value` for
      ;; a library variable - so only a window object is read.
      ;;--------------------------------------------------------------
      (let* ((alist-entry (assq 'reusable-frames alist))
             (inhibit-same-window (cdr-safe (assq 'inhibit-same-window alist)))
             (frames (cond (alist-entry (cdr alist-entry))
                           ((window--pop-up-frames alist) 0)
                           ((display-buffer-reuse-frames) 0)
                           (else (last-nonminibuffer-frame))))
             (previous-window (cdr-safe (assq 'previous-window alist)))
             (best-window #f)
             (second-best-window #f))
        ;; Scan windows whether they have shown the buffer recently.
        (let/ec best
          (for-each
           (lambda (window)
             (when (and (assq buffer (window-prev-buffers window))
                        (not (window-dedicated-p window)))
               (if (eq? window (selected-window))
                   (unless inhibit-same-window
                     (set! second-best-window window))
                   (begin
                     (set! best-window window)
                     (best #t)))))
           (window-list-1 (frame-first-window) 'nomini frames)))
        ;; When ALIST has a `previous-window' entry, that entry may
        ;; override anything we found so far.
        (when (and previous-window (symbol? previous-window))
          (set! previous-window #f))
        (let ((window previous-window))
          (when (and window
                     (window-live-p window)
                     (or (eq? buffer (window-buffer window))
                         (not (window-dedicated-p window))))
            (if (eq? window (selected-window))
                (unless inhibit-same-window
                  (set! second-best-window window))
                (set! best-window window))))
        ;; Return best or second best window found.
        (let ((window (or best-window second-best-window)))
          (if window
              (window--display-buffer buffer window 'reuse alist)
              #f))))

    ;; The edge/split helpers `display-buffer-in-direction' stands on,
    ;; and the action function itself (`window.el:8870', `:8914', `:8934').
    (define (windows-sharing-edge . args)
      ;; "Return list of live windows sharing the same edge with WINDOW."
      ;; The tree's `window-edges' is the cell rectangle and takes one
      ;; argument, where the C asks for the pixelwise and body forms.
      (let* ((window (window-normalize-window (window--opt args 0)))
             (edge (or (window--opt args 1) 'left))
             (within (window--opt args 2)))
        (when (and within (window-live-p window))
          (error "Cannot share edge from within live window ~s" window))
        (let* ((wedges (window-edges window))
               (horizontal (memq edge '(left right)))
               (n (cond ((eq? edge 'left) 0)
                        ((eq? edge 'above) 1)
                        ((eq? edge 'right) 2)
                        ((eq? edge 'below) 3)
                        (else #f))))
          (unless (number? n)
            (error "Invalid EDGE ~s" edge))
          (let ((o (mod (+ 2 n) 4))
                (p (if horizontal 1 0))
                (q (if horizontal 3 2))
                (windows '()))
            (walk-window-tree
             (lambda (other)
               (let ((other-edges (window-edges other)))
                 (when (and (not (eq? window other))
                            (= (nth n wedges)
                               (nth (if within n o) other-edges))
                            (cond
                             ((= (nth p wedges) (nth p other-edges)) #t)
                             ((< (nth p wedges) (nth p other-edges))
                              (< (nth p other-edges) (nth q wedges)))
                             (else
                              (< (nth p wedges) (nth q other-edges)))))
                   (set! windows (cons other windows)))))
             (window-frame window) #f 'nomini)
            (reverse windows)))))

    (define (window--try-to-split-window-in-direction window direction alist)
      ;; "Try to split WINDOW in DIRECTION. DIRECTION is passed as SIDE
      ;; argument to `split-window-no-error'."
      (and (not (frame-parameter (window-frame window) 'unsplittable))
           ;; Emacs `let'-binds `window-combination-limit'; it is a
           ;; parameter here.
           (parameterize
               ((*window-combination-limit*
                 ;; When `window-combination-limit' equals
                 ;; `display-buffer' or equals `resize-window' and a
                 ;; `window-height' or `window-width' alist entry are
                 ;; present, bind it to t so resizing steals space
                 ;; preferably from the window that was split.
                 (if (or (eq? (*window-combination-limit*) 'display-buffer)
                         (and (eq? (*window-combination-limit*) 'window-size)
                              (or (cdr-safe (assq 'window-height alist))
                                  (cdr-safe (assq 'window-width alist)))))
                     #t
                     (*window-combination-limit*))))
             (let ((new-window (split-window-no-error window #f direction)))
               (and (window-live-p new-window) new-window)))))

    (define (display-buffer-in-direction buffer alist)
      ;; "Try to display BUFFER in a direction specified by ALIST."
      (let ((direction (cdr-safe (assq 'direction alist))))
        (when direction
          (let ((window (cdr-safe (assq 'window alist)))
                (within #f) (windows #f) (other-window-shows-buffer #f)
                (other-window #f))
            ;; Sanitize WINDOW.
            (cond
             ((or (eq? window 'main)
                  (memq direction '(top bottom leftmost rightmost)))
              (set! window (window-main-window)))
             ((eq? window 'root)
              (set! window (frame-root-window)))
             ((window-valid-p window) #t)
             (else
              (set! window (selected-window))))
            (set! within (not (window-live-p window)))
            ;; Sanitize DIRECTION
            (cond
             ((memq direction '(left above right below)) #t)
             ((eq? direction 'leftmost)
              (set! direction 'left))
             ((memq direction '(top up))
              (set! direction 'above))
             ((eq? direction 'rightmost)
              (set! direction 'right))
             ((memq direction '(bottom down))
              (set! direction 'below))
             (else
              (set! direction 'below)))
            ;; `temp-buffer-resize-mode' is not ported; the C's
            ;; `resize-temp-buffer-window' arm has no counterpart, so
            ;; the fit entry is always the one added.
            (set! alist
                  (append alist
                          (list (cons 'window-height 'fit-window-to-buffer))))

            (set! windows (windows-sharing-edge window direction within))
            (mapc (lambda (other)
                    (cond
                     ((and (not other-window-shows-buffer)
                           (eq? buffer (window-buffer other)))
                      (set! other-window-shows-buffer #t)
                      (set! other-window other))
                     ((not other-window)
                      (set! other-window other))))
                  windows)
            (or (and other-window-shows-buffer
                     (window--display-buffer buffer other-window 'reuse alist))
                (and (begin
                       (set! other-window
                             (window--try-to-split-window-in-direction
                              window direction alist))
                       other-window)
                     (window--display-buffer buffer other-window 'window alist))
                (and (begin (set! window other-window) window)
                     (not (window-dedicated-p other-window))
                     (not (window-minibuffer-p other-window))
                     (window--display-buffer buffer other-window 'reuse alist)))))))

    (define (display-buffer-below-selected buffer alist)
      ;; GNU Emacs's `display-buffer-below-selected' (`window.el:9025').
      (let ((min-height (cdr-safe (assq 'window-min-height alist)))
            (window #f))
        (or (and (begin (set! window (window-in-direction 'below)) window)
                 (eq? buffer (window-buffer window))
                 (or (not (number? min-height))
                     (>= (window-height window) min-height)
                     ;; `window--display-buffer' can resize this window
                     ;; if and only if it has a `quit-restore' parameter
                     ;; certifying that it always showed BUFFER before.
                     (let ((height (window-height window))
                           (quit-restore (window-parameter window 'quit-restore)))
                       (and quit-restore
                            (eq? (nth 1 quit-restore) 'window)
                            (window-resizable-p window
                                                (- min-height height)))))
                 (window--display-buffer buffer window 'reuse alist))
            (and (not (frame-parameter (selected-frame) 'unsplittable))
                 (or (not (number? min-height))
                     (window-sizable-p #f (- min-height)))
                 (let ((window (parameterize ((split-height-threshold 0)
                                              (split-width-threshold #f))
                                 (window--try-to-split-window
                                  (selected-window) alist))))
                   (when window
                     (window--display-buffer buffer window 'window alist))))
            (and (begin (set! window (window-in-direction 'below)) window)
                 (not (window-dedicated-p window))
                 (or (not (number? min-height))
                     ;; A window that showed another buffer before cannot
                     ;; be resized.
                     (>= (window-height window) min-height))
                 (window--display-buffer buffer window 'reuse alist)))))

    (define (display-buffer-no-window buffer alist)
      ;; GNU Emacs's `display-buffer-no-window` (`window.el:9406`):
      ;; "Display BUFFER in no window." It answers `fail` only when the
      ;; caller said `allow-no-window`; otherwise nil lets the next
      ;; action try.
      ;;--------------------------------------------------------------
      (when (cdr (assq 'allow-no-window alist))
        'fail))

    (define (%display-buffer-action-function-list f)
      ;; Emacs's `(if (functionp x) (list x) x)' over the FUNCTIONS part
      ;; of an action, with a symbol resolved through the registry.
      (cond ((procedure? f) (list f))
            ((symbol? f)
             (let ((p (hashq-ref *display-buffer-action-functions* f)))
               (if p (list p) '())))
            ((pair? f)
             (apply append
                    (map (lambda (g) (%display-buffer-action-function-list g))
                         f)))
            (else '())))

    (define (display-buffer--run-action-functions buffer action)
      ;; Try ACTION's functions in order, until one answers a window.
      (cond
       ((procedure? action)
        ;; A procedure ACTION - this tree's callers pass one when they
        ;; mean a single action function (`dired-mark-pop-up` passes
        ;; `display-buffer-below-selected`).  Emacs treats a non-list
        ;; ACTION as "another window"; a procedure is the one non-list
        ;; value this tree reads as a function, which is recorded as a
        ;; departure.
        (action buffer '()))
       ((pair? action)
        (let ((functions (%display-buffer-action-function-list (car action)))
              (alist (cdr action)))
          (let loop ((fs functions))
            (cond ((null? fs) #f)
                  (else (or ((car fs) buffer alist)
                            (loop (cdr fs))))))))
       (else #f)))

    (define display-buffer--other-frame-action
      ;; GNU Emacs's `display-buffer--other-frame-action'
      ;; (`window.el:8173').  A defvar, not a defcustom.
      (list (list 'display-buffer-reuse-window 'display-buffer-pop-up-frame)
            (cons 'reusable-frames 0)
            (cons 'inhibit-same-window #t)))

    (define-command (display-buffer-other-frame buffer)
      ;; GNU Emacs's `display-buffer-other-frame` (`window.el:8450`).
      (interactive "bDisplay buffer in other frame: ")
      (display-buffer buffer display-buffer--other-frame-action #t))

    (define (display-buffer-at-bottom buffer alist)
      ;; GNU Emacs's `display-buffer-at-bottom' (`window.el:9091`).
      (let ((bottom-window #f) (bottom-window-shows-buffer #f) (window #f))
        (walk-window-tree
         (lambda (window)
           (cond ((window-in-direction 'below window))
                 ((and (not bottom-window-shows-buffer)
                       (eq? buffer (window-buffer window)))
                  (set! bottom-window-shows-buffer #t)
                  (set! bottom-window window))
                 ((not bottom-window)
                  (set! bottom-window window))))
         #f #f 'nomini)
        (or (and bottom-window-shows-buffer
                 (window--display-buffer buffer bottom-window 'reuse alist))
            (and (not (frame-parameter #f 'unsplittable))
                 (begin (set! window (split-window-no-error
                                      (window-main-window) #f #f))
                        window)
                 (window--display-buffer buffer window 'window alist))
            (and (begin (set! window bottom-window) window)
                 (not (window-dedicated-p window))
                 (window--display-buffer buffer window 'reuse alist)))))

    (define (display-buffer--maybe-at-bottom buffer alist)
      ;; GNU Emacs's `display-buffer--maybe-at-bottom' (`window.el:9078`).
      ;; `temp-buffer-resize-mode` is not ported (it is off by default
      ;; and `temp-buffer-window-show` here does not read it either), so
      ;; the C's `(if temp-buffer-resize-mode ...)` takes its nil arm.
      (let ((alist (append alist
                           (list (cons 'window-height 'fit-window-to-buffer)))))
        (or (display-buffer--maybe-same-window buffer alist)
            (display-buffer-reuse-window buffer alist)
            (display-buffer--maybe-pop-up-frame buffer alist)
            (display-buffer-at-bottom buffer alist))))

    (define (display-buffer buffer . args)
      ;; GNU Emacs's `display-buffer' (`window.el:8183') so far as this
      ;; tree carries it: ACTION's action functions are tried in order
      ;; (see `display-buffer--run-action-functions` above), and when
      ;; none answers a window the one policy in
      ;; `%display-buffer-fallback` - this tree's stand-in for
      ;; `display-buffer-fallback-action` - takes over.
      ;;
      ;; Emacs combines function lists from
      ;; `display-buffer-overriding-action`, the `display-buffer-alist`
      ;; and `display-buffer-default-alist` matches, the ACTION
      ;; argument, `display-buffer-base-action` and
      ;; `display-buffer-fallback-action`.  This tree carries the
      ;; overriding action, the argument, and the fallback; the two
      ;; alists and the base action are not modelled (nothing here sets
      ;; them), and their users' action functions would be resolved
      ;; through the registry if a list named them.
      ;;--------------------------------------------------------------
      (let* ((action (or (*display-buffer-overriding-action*)
                         (if (pair? args) (car args) #f)))
             (window (display-buffer--run-action-functions buffer action)))
        (if window
            window
            (apply %display-buffer-fallback buffer args))))

    (define (%display-buffer-fallback buffer . args)
      ;; The action list GNU Emacs's `display-buffer' falls back on when
      ;; the ACTION's own functions all fail - `display-buffer-fallback-
      ;; action' (`window.el:8138'), in the C's order:
      ;;
      ;;   display-buffer--maybe-same-window
      ;;   display-buffer-reuse-window
      ;;   display-buffer--maybe-pop-up-frame-or-window   ; pop-up-window
      ;;   display-buffer-in-previous-window
      ;;   display-buffer-use-some-window
      ;;   display-buffer-pop-up-frame
      ;;
      ;; **The split comes before "some other window".** That is what
      ;; makes a buffer with a nil ACTION (or one merely adding alist
      ;; entries) appear in a *new* window beside what is on screen
      ;; rather than replacing another window's buffer - measured on
      ;; Emacs 31.1: an 80x23 terminal frame with one window becomes two
      ;; windows of 11 lines each, and a 200-column frame gets two windows
      ;; side by side. The old one-policy fallback tried "some other
      ;; window" first, split only when there was nowhere else, and never
      ;; side by side - which is why Magit's diff and revision windows
      ;; replaced the status buffer instead of opening beside it.
      ;;
      ;; The split choice is `split-window-sensibly`'s (`window.el:7602'):
      ;; horizontal first when the frame is landscape and wide enough
      ;; (`split-width-threshold`, 150), otherwise vertical when tall
      ;; enough (`split-height-threshold`, 80), and vertical regardless
      ;; when the window is its frame's only one.
      ;;
      ;; Emacs also binds `split-window-keep-point` to t around the whole
      ;; of `display-buffer' (`window.el:8402'); this tree's windows keep
      ;; their own point through a split already, so there is nothing to
      ;; bind.
      ;;
      ;; A window that starts showing a buffer takes the buffer's own
      ;; point, which is what Emacs's `set_window_buffer' does with
      ;; `(set-marker w->pointm (buffer's point) buffer)'. It matters for
      ;; a buffer that has been put in order before being shown - the
      ;; Buffer Menu moves point onto its first line as it draws - where
      ;; leaving the window's point at the beginning would put it back on
      ;; the titles.
      ;;--------------------------------------------------------------
      (let* ((action (or (*display-buffer-overriding-action*)
                         (if (pair? args) (car args) #f)))
             ;; "Handle the old form of the first argument:"
             ;; `(inhibit-same-window (and action (not (listp action))))'
             ;; - a non-list ACTION means "not this window", and is not
             ;; an action list (`window.el:8405').  A *procedure* ACTION
             ;; is this tree's spelling of a single action function (see
             ;; `display-buffer--run-action-functions`), not that old
             ;; form, so it is excluded.
             ;;
             ;; **`'()` is true here where Elisp's nil is false**, so the
             ;; empty list needs its own test.
             (alist (append (if (and action
                                    (not (procedure? action))
                                    (not (null? action))
                                    (not (pair? action)))
                               (list (cons 'inhibit-same-window #t))
                               '())
                            ;; **The action's *entries* are its cdr.**
                            ;; ACTION is `(FUNCTION . ALIST)`. Occur passes
                            ;; `(nil (category . occur))` - an entry with
                            ;; no function at all, as Emacs's own
                            ;; `occur-1` does (`replace.el:2327`).
                            (if (pair? action) (cdr action) '()))))
        (or (display-buffer--maybe-same-window buffer alist)
            (display-buffer-reuse-window buffer alist)
            (display-buffer--maybe-pop-up-frame-or-window buffer alist)
            (display-buffer-in-previous-window buffer alist)
            (display-buffer-use-some-window buffer alist)
            (display-buffer-pop-up-frame buffer alist))))

    (define (window-normalize-buffer-to-switch-to buffer-or-name)
      ;; GNU Emacs's `window-normalize-buffer-to-switch-to'
      ;; (`window.el:9508'): "If BUFFER-OR-NAME is nil, return the buffer
      ;; returned by `other-buffer'. Else, if a buffer specified by
      ;; BUFFER-OR-NAME exists, return that buffer. If no such buffer
      ;; exists, create a buffer with the name BUFFER-OR-NAME and return
      ;; that buffer." It is what makes `C-x b newname' give a new buffer
      ;; rather than an error.
      ;;
      ;; Emacs's `pcase' has three arms and its middle one is `"*scratch*"'
      ;; -> `(get-scratch-buffer-create)'. **Two pieces of that are not
      ;; carried**: `get-scratch-buffer-create' is `simple.el''s
      ;; (`:11547') and lives above this library, and what it adds over
      ;; `get-buffer-create' - `initial-major-mode' and
      ;; `initial-scratch-message' - are `startup.el''s variables, which
      ;; this tree does not have (its `*scratch*' is made bare by the front
      ;; ends).
      ;;
      ;; The `_` arm is `(or (get-buffer X) (let ((b (get-buffer-create X)))
      ;; (set-buffer-major-mode b) b))', and the mode call reaches this
      ;; library through `*set-buffer-major-mode-function*' - see its
      ;; comment above.
      ;;--------------------------------------------------------------
      (cond ((not buffer-or-name) (other-buffer))
            ((and (string? buffer-or-name)
                  (string=? buffer-or-name *scratch-buffer-name*))
             ;; `(get-scratch-buffer-create)' in the C - through the
             ;; seam, see its comment above.
             (if (*get-scratch-buffer-create-function*)
                 ((*get-scratch-buffer-create-function*))
                 (get-buffer-create *scratch-buffer-name*)))
            ;; Emacs's own `_` arm is `(or (get-buffer X) (get-buffer-create
            ;; X))', and its `get-buffer' answers a *buffer* argument too.
            ;; This tree's does not - `buffer.sld''s takes a name - so the
            ;; buffer case is spelled out.
            ((bufferp buffer-or-name) buffer-or-name)
            ((string? buffer-or-name)
             (or (get-buffer buffer-or-name)
                 (let ((buffer (get-buffer-create buffer-or-name)))
                   (let ((set-mode (*set-buffer-major-mode-function*)))
                     (when set-mode (set-mode buffer)))
                   buffer)))
            (else (error "not a buffer or a buffer name" buffer-or-name))))

    (define (pop-to-buffer buffer-or-name . args)
      ;; Show BUFFER-OR-NAME in some window and select that window: GNU
      ;; Emacs's `pop-to-buffer'. ACTION is Emacs's second argument, passed
      ;; to `display-buffer'; NORECORD says not to put the buffer at the
      ;; front of the recently-selected list.
      ;;--------------------------------------------------------------
      (let* ((action (if (pair? args) (car args) #f))
             (norecord (if (and (pair? args) (pair? (cdr args)))
                           (cadr args)
                           #f))
             (buffer (window-normalize-buffer-to-switch-to buffer-or-name))
             (window (display-buffer buffer action)))
        ;; Emacs's own tail (`window.el:9458`): select the window it
        ;; found - `select-window` makes the buffer current, swaps the
        ;; points and records it unless NORECORD - and fall back to
        ;; `set-buffer` when `display-buffer` supplied no window at all.
        (if window
            (select-window window norecord)
            (set-buffer buffer))
        buffer))

    (define (pop-to-buffer-same-window buffer . args)
      ;; Show BUFFER in some window, preferring the selected one: GNU
      ;; Emacs's `pop-to-buffer-same-window', which is `pop-to-buffer' with
      ;; an action that allows the selected window.
      ;;--------------------------------------------------------------
      (pop-to-buffer buffer display-buffer--same-window-action
                     (if (pair? args) (car args) #f)))

    ;;----------------------------------------------------------------
    ;; `display-buffer-override-next-command` (`window.el:9764') and the
    ;; option it turns on (`window.el:9571')
    ;;
    ;; The override is pushed onto `display-buffer-overriding-action`,
    ;; which `display-buffer` reads first, and removed by a
    ;; `post-command-hook` entry once the next command has run.
    ;; `minibuffer-selected-window` is `minibuffer.scm`'s, above this
    ;; library, so the window selected when the override was made is
    ;; `(selected-window)` - a command sets an override from the
    ;; command loop, where no prompt is being read. The echo string
    ;; (`prefix-command-echo-keystrokes-functions`) is not carried:
    ;; that hook is not ported, so the prompt echo is absent.
    ;;----------------------------------------------------------------

    (define-custom *switch-to-buffer-obey-display-actions* #f
      "If non-nil, `switch-to-buffer' runs `pop-to-buffer-same-window' instead.
This means that when switching the buffer it respects display actions
specified by `display-buffer-overriding-action', `display-buffer-alist'
and other display related variables.  So `switch-to-buffer' will display
the buffer in the window specified by the rules from these variables."
      :type 'boolean
      :group 'windows)

    (define *last-input-event-function* (make-parameter (lambda () #f)))
    ;; ^ The seam for `last-input-event`, which is `keyboard.scm`'s
    ;; `*last-read-event*`; keyboard installs it as it loads.

    (define (display-buffer-override-next-command pre-function . args)
      "Set `display-buffer-overriding-action' for the next command.
PRE-FUNCTION is called to prepare the window where the buffer should be
displayed.  This function takes two arguments BUFFER and ALIST, and
should return a cons with the displayed window and its type.  See the
meaning of these values in `window--display-buffer'.
Optional POST-FUNCTION is called after the buffer is displayed in the
window; the function takes two arguments: an old and new window.
Optional string argument ECHO can be used to add a prefix to the
command echo keystrokes that should describe the current prefix state.
This returns an \"exit function\", which can be called with no argument
to deactivate this overriding action."
      (let* ((post-function (and (pair? args) (car args)))
             (echo (and (pair? args) (pair? (cdr args)) (cadr args)))
             (old-window (selected-window))
             (new-window #f)
             (minibuffer-depth (*minibuffer*))
             (obey-display (*switch-to-buffer-obey-display-actions*))
             (previous-action (*display-buffer-overriding-action*))
             (command ((*this-command-function*))))
        (letrec*
            ((clearfun
              (lambda ()
                (*switch-to-buffer-obey-display-actions* obey-display)
                (*display-buffer-overriding-action* previous-action)))
             (exitfun
              (lambda ()
                (clearfun)
                (remove-hook *post-command-hook* postfun)
                (when post-function
                  (post-function old-window new-window))))
             (postfun
              (lambda ()
                ;; Remove the hook immediately after exiting the
                ;; minibuffer, but not immediately after adding it by the
                ;; command that set the override, and not on a mouse
                ;; event (more related events may follow). A mouse
                ;; event's `last-input-event` is a cons here;
                ;; `mouse-event-p` is `mouse.scm`'s, above this library.
                (unless (or (and (not minibuffer-depth) (*minibuffer*))
                            (eq? ((*this-command-function*)) command)
                            (let ((ev ((*last-input-event-function*))))
                              (and (pair? ev) #t)))
                  (exitfun))))
             (action
              (lambda (buffer alist)
                ;; Only while not inside a minibuffer read that began
                ;; after the override was set (Emacs compares numeric
                ;; depths; this tree's is a presence test - see above).
                (unless (and (not minibuffer-depth) (*minibuffer*))
                  (let* ((ret (pre-function buffer alist))
                         (window (car ret))
                         (type (cdr ret)))
                    (set! new-window
                          (window--display-buffer buffer window type alist))
                    ;; Reset display-buffer-overriding-action after the
                    ;; first display-buffer action (bug#39722).
                    (clearfun)
                    new-window)))))
          ;; ECHO (`prefix-command-echo-keystrokes-functions`) is not
          ;; carried; see this section's note.
          (if echo echo #f)
          (add-hook *post-command-hook* postfun)
          (*switch-to-buffer-obey-display-actions* #t)
          (*display-buffer-overriding-action*
           (cons (list action) '()))
          exitfun)))

    (define-command (other-window-prefix)
      "Display the buffer of the next command in a new window.
The next buffer is the buffer displayed by the next command invoked
immediately after this command (ignoring reading from the minibuffer).
In case of multiple consecutive mouse events such as <down-mouse-1>,
a mouse release event <mouse-1>, <double-mouse-1>, <triple-mouse-1>
all bound commands are handled until one of them displays a buffer.
Creates a new window before displaying the buffer.
When `switch-to-buffer-obey-display-actions' is non-nil,
`switch-to-buffer' commands are also supported."
      (interactive '())
      (display-buffer-override-next-command
       (lambda (buffer alist)
         (let ((alist (append '((inhibit-same-window . #t)) alist))
               (window #f) (type #f))
           (if (begin (set! window (display-buffer-pop-up-window buffer alist))
                      window)
               (set! type 'window)
               (begin
                 (set! window (display-buffer-use-some-window buffer alist))
                 (set! type 'reuse)))
           (cons window type)))
       #f "[other-window]")
      (message "Display next command buffer in a new window..."))

    (define-command (other-frame-prefix)
      "Display the buffer of the next command in a new frame.
The next buffer is the buffer displayed by the next command invoked
immediately after this command (ignoring reading from the minibuffer).
In case of multiple consecutive mouse events such as <down-mouse-1>,
a mouse release event <mouse-1>, <double-mouse-1>, <triple-mouse-1>
all bound commands are handled until one of them displays a buffer.
Creates a new frame before displaying the buffer.
When `switch-to-buffer-obey-display-actions' is non-nil,
`switch-to-buffer' commands are also supported."
      ;; Placement departure: Emacs has this in frame.el, which is below
      ;; this library here and cannot call the window display functions.
      (interactive '())
      (display-buffer-override-next-command
       (lambda (buffer alist)
         (cons (display-buffer-pop-up-frame
                buffer (append '((inhibit-same-window . #t))
                               alist))
               'frame))
       #f "[other-frame]")
      (message "Display next command buffer in a new frame..."))

    (define-command (switch-to-buffer buffer-or-name . args)
      "Display buffer BUFFER-OR-NAME in the selected window.

WARNING: This is NOT the way to work on another buffer temporarily
within a Lisp program!  Use `set-buffer' instead.  That avoids
messing with the `window-buffer' correspondences.

If the selected window cannot display the specified buffer
because it is a minibuffer window or strongly dedicated to
another buffer, call `pop-to-buffer' to select the buffer in
another window.

If called interactively, read the buffer name using `read-buffer'.
The variable `confirm-nonexistent-file-or-buffer' determines
whether to request confirmation before creating a new buffer.
See `read-buffer' for features related to input and completion
of buffer names.

BUFFER-OR-NAME may be a buffer, a string (a buffer name), or nil.
If BUFFER-OR-NAME is a string that does not identify an existing
buffer, create a buffer with that name.  If BUFFER-OR-NAME is
nil, switch to the buffer returned by `other-buffer'.

If optional argument NORECORD is non-nil, do not put the buffer
at the front of the buffer list, and do not make the window
displaying it the most recently selected one.

Return the buffer switched to."
      ;; The interactive spec is Emacs's. Its first step computes
      ;; `force-same-window' from `window-minibuffer-p' (this tree has no
      ;; minibuffer window - the echo area stands for it),
      ;; `window-dedicated-p' and `switch-to-buffer-in-dedicated-window'
      ;; (there are no dedicated windows here), and for an ordinary window
      ;; that answers `force-same-window' - so the list Emacs passes is
      ;; `(list NEWNAME nil force-same-window)', and the two we can give it
      ;; are nil for NORECORD and that symbol.
      ;;
      ;; **The name is read through `*read-buffer-to-switch*'** and not by
      ;; calling `read-buffer-to-switch' directly: that function is
      ;; `window.el''s but it completes with
      ;; `internal-complete-buffer-except' and installs the table through
      ;; `minibuffer-with-setup-hook', and both live in
      ;; `(schemacs minibuffer)', which is built on this library.
      ;; The minibuffer library sets this parameter as it loads.
      (interactive (list (let ((read-name (*read-buffer-to-switch*)))
                           (if read-name
                               (read-name "Switch to buffer: ")
                               (error "No buffer-name reader is installed")))
                         #f 'force-same-window))
      ;; Display BUFFER-OR-NAME in the *selected* window. The window shows
      ;; it from its first line, and the window's point is the buffer's - a
      ;; window is a view of a buffer, not a copy of it.
      ;;
      ;; **Emacs's next branches are not here**, each for the reason its
      ;; test is missing: `(eq buffer (window-buffer nil))' is the no-op
      ;; case, then the minibuffer window and a dedicated window. What is
      ;; left is the C's ending - plus
      ;; `switch-to-buffer-obey-display-actions`, which routes through
      ;; `pop-to-buffer-same-window` so a display action (a windmove
      ;; display override, say) decides the window.
      ;;
      ;; The argument may be a buffer or a name, as in Emacs, and a name
      ;; with no buffer behind it makes one - Emacs's `switch-to-buffer'
      ;; does that too, so `C-x b newname RET' gives a new buffer rather
      ;; than an error. The buffer becomes the most recently used one,
      ;; which is Emacs's `record_buffer', unless NORECORD says otherwise;
      ;; Emacs's third argument, FORCE-SAME-WINDOW, is about minibuffer and
      ;; dedicated windows, which are not modelled here.
      ;;--------------------------------------------------------------
      ;; `. args' and not three fixed parameters: NORECORD and
      ;; FORCE-SAME-WINDOW are optional in Emacs - "do not put the buffer at
      ;; the front of the buffer list" and the error-rather-than-pop case -
      ;; and this tree's callers inside the editor pass only the buffer, as
      ;; Emacs's do. The interactive spec above supplies Emacs's three.
      (let* ((norecord (if (pair? args) (car args) #f))
             (buffer (window-normalize-buffer-to-switch-to buffer-or-name))
             (window (selected-window)))
        (when (*switch-to-buffer-obey-display-actions*)
          (pop-to-buffer-same-window buffer norecord))
        (unless (*switch-to-buffer-obey-display-actions*)
          (set-window-buffer! window buffer))
        ;; Emacs's tail: `(unless norecord (select-window
        ;; (selected-window)))' (`window.el:9700`) - selecting the
        ;; window that is already selected is the C's way to call
        ;; `record_buffer' from Lisp (`window.c:540`) - and then
        ;; `(set-buffer buffer)'.
        ;; **`(selected-window)` and not the WINDOW captured above**: the
        ;; obey-display branch has already selected a window, and Emacs's
        ;; tail selects whichever is selected now.
        (unless norecord
          (select-window (selected-window)))
        ;; The C's last line is `(set-buffer buffer)' (window.el:9706):
        ;; switching to a buffer *switches to it*, so the commands that
        ;; follow act on it. Without this the window showed the new buffer
        ;; while the current buffer stayed where it was - and since
        ;; `(current-buffer)' falls back to the frame's editor only while
        ;; `*current-buffer*' is unset, the editor looked right in a front
        ;; end that never sets it and was wrong in one that does. The GTK
        ;; front end sets it to `*scratch*' at startup, so there every
        ;; command acted on an empty buffer: the arrows said "Beginning of
        ;; buffer" and "End of buffer" at once, and `dired-mark' walked a
        ;; buffer with no listing in it for ever.
        (set-buffer buffer)
        buffer))

    ;;----------------------------------------------------------------
    ;; A window's buffer history - `window.el:4564-5010`
    ;;----------------------------------------------------------------
    ;;
    ;; The entries are `(BUFFER START POINT)`: the window's start and
    ;; point for a buffer it showed before. They are what `C-x <left>`
    ;; and `C-x <right>` walk, and what the Buffers menu's "Next/Previous
    ;; Buffer" entries call.
    ;;
    ;; **What is not carried**, each because the thing its test reads does
    ;; not exist here: every branch on a *window parameter*
    ;; (`window-side`, `quit-restore`, `quit-restore-prev`), every branch
    ;; on a *frame parameter* (`buffer-predicate`), the minibuffer-window
    ;; branch (the echo area stands in for the minibuffer and is not a
    ;; window), and the dedicated-window check (nothing here dedicates a
    ;; window). What is left is the walk itself.

    (define (window-prev-buffers . args)
      ;; GNU Emacs's `window-prev-buffers` (`window.c:2322`): the buffers
      ;; WINDOW showed before the one it shows, as `(BUFFER START POS)`
      ;; triples, most recently replaced first.
      ;;--------------------------------------------------------------
      (%window-prev-buffers (or (and (pair? args) (car args))
                                (selected-window))))

    (define (set-window-prev-buffers window value)
      ;; GNU Emacs's `set-window-prev-buffers` (`window.c:2339`): "Set
      ;; WINDOW's previous buffers to PREV-BUFFERS." Answers the value,
      ;; as the C does.
      ;;--------------------------------------------------------------
      (set!%window-prev-buffers window value)
      value)

    (define (window-next-buffers . args)
      ;; GNU Emacs's `window-next-buffers` (`window.c:2353`): the buffers
      ;; `switch-to-prev-buffer` has stepped off, which
      ;; `switch-to-next-buffer` puts back first.
      ;;--------------------------------------------------------------
      (%window-next-buffers (or (and (pair? args) (car args))
                                (selected-window))))

    (define (set-window-next-buffers window value)
      ;; GNU Emacs's `set-window-next-buffers` (`window.c:2376`).
      ;;--------------------------------------------------------------
      (set!%window-next-buffers window value)
      value)

    (define-custom *switch-to-visible-buffer* #t
      "If non-nil, allow switching to an already visible buffer.
If this variable is non-nil, `switch-to-prev-buffer' and
`switch-to-next-buffer' may switch to an already visible buffer.
If this variable is nil, `switch-to-prev-buffer' and
`switch-to-next-buffer' always try to avoid switching to a buffer
that is already visible in another window on the same frame."
      :type 'boolean :group 'windows :version "24.1")
    ;; ^ GNU Emacs's `switch-to-visible-buffer` (`window.el:4685`): "If
    ;; this variable is non-nil, `switch-to-prev-buffer' and
    ;; `switch-to-next-buffer' may switch to a buffer that is visible in
    ;; some other window" - off, they skip such buffers.

    (define-custom *switch-to-prev-buffer-skip* #f
      "Buffers `switch-to-prev-buffer' should skip.
If this variable is nil, `switch-to-prev-buffer' may switch to
any buffer, including those already shown in other windows.

If this variable is non-nil, `switch-to-prev-buffer' will refrain
from switching to certain buffers according to the value of this
variable:

- `this' means do not switch to a buffer shown on the frame that
  hosts the window `switch-to-prev-buffer' is acting upon.

- `visible' means do not switch to a buffer shown on any visible
  frame.

- 0 (the number zero) means do not switch to a buffer shown on
  any visible or iconified frame.

- t means do not switch to a buffer shown on any live frame.

If this option specifies a function, that function is called with
three arguments - the WINDOW argument of `switch-to-prev-buffer',
a buffer `switch-to-prev-buffer' intends to switch to and the
BURY-OR-KILL argument of `switch-to-prev-buffer'.  If that
function returns non-nil, `switch-to-prev-buffer' will not switch
to that buffer.

Since `switch-to-prev-buffer' is called by `bury-buffer',
`replace-buffer-in-windows' and `quit-restore-window' among
others, customizing this option may also affect the behavior of
Emacs when a window is quit or a buffer gets buried or killed.

The value of this option is consulted by `switch-to-next-buffer'
as well.  In that case, if this option specifies a function, it
will be called with the third argument nil.

Under certain circumstances `switch-to-prev-buffer' may ignore
this option, for example, when there is only one buffer left.

Also see `switch-to-prev-buffer-skip-regexp'."
      :type '(choice (const :tag "Never" nil) (const :tag "This frame" this) (const :tag "Visible frames" visible) (const :tag "Visible and iconified frames" 0) (const :tag "Any frame" t) (function :tag "Function")) :group 'windows :version "27.1")
    ;; ^ GNU Emacs's `switch-to-prev-buffer-skip` (`window.el:4699`): nil,
    ;; `t`, `visible`, `0`, or a function of WINDOW, BUFFER and
    ;; BURY-OR-KILL.

    (define-custom *switch-to-prev-buffer-skip-regexp* #f
      "Buffers that `switch-to-prev-buffer' and `switch-to-next-buffer' should skip.
The value can either be a regexp or a list of regexps.  Buffers whose
names match these regexps are skipped by `switch-to-prev-buffer'
and `switch-to-next-buffer', unless there's no other buffer to
switch to.

Also see `switch-to-prev-buffer-skip'."
      :type '(choice regexp (repeat regexp)) :group 'windows :version "29.1")
    ;; ^ GNU Emacs's `switch-to-prev-buffer-skip-regexp` (`:4749`): a
    ;; regexp, or a list of them, naming buffers never to switch to.

    (define (switch-to-prev-buffer-skip-p skip window buffer . args)
      ;; GNU Emacs's `switch-to-prev-buffer-skip-p` (`window.el:4762`):
      ;; whether BUFFER should be skipped for WINDOW.
      ;;
      ;; The C's non-function SKIP is a frame, and asks
      ;; `(get-buffer-window buffer skip)` - "is BUFFER shown on that
      ;; frame". This tree's `get-buffer-window` takes no frame: there is
      ;; one buffer list and a window's frame is its own, so the answer is
      ;; "is it shown in any window", which is what a single-frame editor
      ;; asks anyway.
      ;;--------------------------------------------------------------
      (or (and skip
               (if (procedure? skip)
                   (apply skip window buffer args)
                   (get-buffer-window buffer)))
          (and (*switch-to-prev-buffer-skip-regexp*)
               (let ((name (buffer-name buffer))
                     (regexps (let ((r (*switch-to-prev-buffer-skip-regexp*)))
                                (if (list? r) r (list r)))))
                 (let loop ((rest regexps))
                   (and (pair? rest)
                        (or (string-match (car rest) name)
                            (loop (cdr rest)))))))))

    (define (record-window-buffer . args)
      ;; GNU Emacs's `record-window-buffer` (`window.el:4590`): "Add the
      ;; buffer currently shown in WINDOW to the list of WINDOW's previous
      ;; buffers."
      ;;
      ;; The C calls this from `Fset_window_buffer` (`window.c:4475`)
      ;; *before* the buffer is replaced, which is why the entry can still
      ;; read the window's buffer, start and point.
      ;;--------------------------------------------------------------
      (let* ((window (or (and (pair? args) (car args)) (selected-window)))
             (buffer (window-buffer window))
             (prev-buffers (%window-prev-buffers window))
             (entry (assq buffer prev-buffers)))
        (when entry
          (set! prev-buffers (assq-delete-all buffer prev-buffers)))
        ;; "Reset WINDOW's next buffers. If needed, they are resurrected
        ;; by `switch-to-prev-buffer' and `switch-to-next-buffer'."
        (set!%window-next-buffers window '())
        ;; "For normal windows do not record insignificant buffers" - a
        ;; name starting with a space is one.
        (unless (char=? #\space (string-ref (buffer-name buffer) 0))
          (let ((start (marker-position (%window-start window)))
                (point (window-point window)))
            (set! entry
                  (cons buffer
                        (with-current-buffer buffer
                          (if entry
                              ;; "We have an entry, update marker
                              ;; positions."
                              (list (set-marker (list-ref entry 1) start buffer)
                                    (set-marker (list-ref entry 2) point buffer))
                              (list (build-marker buffer start)
                                    (build-marker buffer point))))))
            (set!%window-prev-buffers window (cons entry prev-buffers))
            (run-hooks (*buffer-list-update-hook*))))))

    ;; The seam `set-window-buffer!` records through - see
    ;; `*record-window-buffer-function*` in `frame.scm`.
    (*record-window-buffer-function* record-window-buffer)

    (define (unrecord-window-buffer window buffer . args)
      ;; GNU Emacs's `unrecord-window-buffer` (`window.el:4642`), without
      ;; the `quit-restore` half: "Make BUFFER disappear from most
      ;; components specified by the object of WINDOW." What is here is
      ;; the two it can reach - the previous-buffers alist and the
      ;; next-buffers list.
      ;;--------------------------------------------------------------
      (set!%window-prev-buffers
       window
       (delq (assq buffer (%window-prev-buffers window))
             (%window-prev-buffers window)))
      (set!%window-next-buffers window
                                 (delq buffer (%window-next-buffers window))))

    (define (set-window-buffer-start-and-point window buffer . args)
      ;; GNU Emacs's `set-window-buffer-start-and-point` (`window.el:4670'):
      ;; show BUFFER in WINDOW, and put the window's start and point at
      ;; what the history recorded for it.
      ;;
      ;; START and POINT are "a number or marker" - the `window-prev-buffers'
      ;; entries carry markers, while a `quit-restore' record (`window.el:4043')
      ;; carries integers - so they go straight to `set-window-start'/
      ;; `set-window-point', which coerce both, exactly as Emacs passes
      ;; them. Calling `marker-position' here (as this port did) made the
      ;; integer from a `quit-restore' record an error: "Wrong type
      ;; argument in position 1 (expecting struct): 1", raised out of
      ;; `magit-commit-assert' -> `quit-restore-window'.
      ;;
      ;; The start is set with NOFORCE (`window.el:4709'): a restore must
      ;; not move point merely because the remembered start would hide it.
      ;;--------------------------------------------------------------
      (let* ((window (window-normalize-window window #t))
             (start (and (pair? args) (car args)))
             (point (and (and (pair? args) (pair? (cdr args))) (cadr args)))
             (selected (eq? window (selected-window)))
             (current (eq? (window-buffer window) (current-buffer)))
             (dedicated-side (eq? (window-dedicated-p window) 'side)))
        (set-window-buffer! window buffer)
        (when dedicated-side
          (set-window-dedicated-p window 'side))
        (when (and selected current)
          (set-buffer buffer))
        (when start
          ;; Don't force window-start here (even if POINT is nil).
          (set-window-start! window start #t))
        (when point
          (set-window-point! window point))))

    (define (switch-to-prev-buffer . args)
      ;; GNU Emacs's `switch-to-prev-buffer` (`window.el:4782`): "In
      ;; WINDOW switch to previous buffer. Return the buffer switched to,
      ;; nil if no suitable buffer could be found."
      ;;
      ;; BURY-OR-KILL says the buffer being left is about to go, so it is
      ;; not offered again; `append` keeps its entry but moves it to the
      ;; end of the list, so it is less likely to come back.
      ;;--------------------------------------------------------------
      (let* ((window (or (and (pair? args) (car args)) (selected-window)))
             (bury-or-kill (and (and (pair? args) (pair? (cdr args)))
                                (cadr args)))
             ;; Emacs's `(window-side (window-parameter window
             ;; 'window-side))`: a side window never switches to a buffer
             ;; from the frame's list (`window.el:4865'), and a buffer
             ;; shown in a side window before is skipped as a candidate
             ;; there.
             (window-side (window-parameter window 'window-side))
             (old-buffer (window-buffer window))
             ;; "Save this since it's destroyed by `set-window-buffer'."
             (next-buffers (%window-next-buffers window))
             (skip (cond ((or (procedure? (*switch-to-prev-buffer-skip*))
                              (memq (*switch-to-prev-buffer-skip*)
                                    '(t visible 0)))
                          (*switch-to-prev-buffer-skip*))
                         ((or (*switch-to-prev-buffer-skip*)
                              (not (*switch-to-visible-buffer*)))
                          #t)
                         (else #f)))
             (new-buffer #f)
             (skipped #f))
        (let/ec found
          ;; "Scan WINDOW's previous buffers first, skipping entries of
          ;; next buffers."
          (for-each
           (lambda (entry)
             (let ((buffer (car entry)))
               (when (and (not (eq? buffer old-buffer))
                          (buffer-live-p buffer)
                          ;; "When BURY-OR-KILL is nil, avoid switching to
                          ;; a buffer in WINDOW's next buffers list."
                          (or bury-or-kill (not (memq buffer next-buffers))))
                 (if (switch-to-prev-buffer-skip-p skip window buffer bury-or-kill)
                     (set! skipped buffer)
                     (begin
                       (set-window-buffer-start-and-point
                        window buffer (list-ref entry 1) (list-ref entry 2))
                       (found #t))))))
           (%window-prev-buffers window))
          ;; "Scan reverted buffer list of WINDOW's frame next, skipping
          ;; entries of next buffers." Skip this step for side windows
          ;; (`window.el:4855').
          (unless window-side
            (for-each
             (lambda (buffer)
               (when (and (buffer-live-p buffer)
                          (not (eq? buffer old-buffer))
                          (not (char=? #\space (string-ref (buffer-name buffer) 0)))
                          ;; "Skip buffers shown in a side window before."
                          (not (window--sides-shown buffer))
                          (or bury-or-kill (not (memq buffer next-buffers))))
                 (if (switch-to-prev-buffer-skip-p skip window buffer bury-or-kill)
                     (set! skipped (or skipped buffer))
                     (begin
                       (set! new-buffer buffer)
                       (set-window-buffer-start-and-point window new-buffer)
                       (found #t)))))
             (if bury-or-kill (buffer-list) (reverse (buffer-list)))))
          ;; "Scan reverted next buffers last (must not use nreverse
          ;; here!)"
          (unless bury-or-kill
            (for-each
             (lambda (buffer)
               (let ((entry (assq buffer (%window-prev-buffers window))))
                 (when (and (buffer-live-p buffer)
                            (not (eq? buffer old-buffer))
                            entry)
                   (if (switch-to-prev-buffer-skip-p skip window buffer bury-or-kill)
                       (set! skipped (or skipped buffer))
                       (begin
                         (set! new-buffer buffer)
                         (set-window-buffer-start-and-point
                          window new-buffer (list-ref entry 1) (list-ref entry 2))
                         (found #t))))))
             (reverse next-buffers)))
          (when (and skipped (not (procedure? (*switch-to-prev-buffer-skip*))))
            ;; "Show first skipped buffer, unless skip was a function."
            (set! new-buffer skipped)
            (set-window-buffer-start-and-point window new-buffer)))
        (if bury-or-kill
            (let ((entry (and (eq? bury-or-kill 'append)
                              (assq old-buffer (%window-prev-buffers window)))))
              (unrecord-window-buffer window old-buffer)
              (when entry
                ;; "Append old-buffer's entry to list of WINDOW's
                ;; previous buffers so it's less likely to get switched
                ;; to soon."
                (set!%window-prev-buffers
                 window (append (%window-prev-buffers window) (list entry)))))
            ;; "Move `old-buffer' to head of WINDOW's restored list of
            ;; next buffers."
            (set!%window-next-buffers
             window (cons old-buffer (delq old-buffer next-buffers))))
        ;; "Return new-buffer."
        new-buffer))

    (define (switch-to-next-buffer . args)
      ;; GNU Emacs's `switch-to-next-buffer` (`window.el:4915`): "In
      ;; WINDOW switch to next buffer." The opposite direction to
      ;; `switch-to-prev-buffer`, and it reads the same lists in the
      ;; opposite order.
      ;;--------------------------------------------------------------
      (let* ((window (or (and (pair? args) (car args)) (selected-window)))
             ;; A side window never shows a buffer from the frame's
             ;; list (`window.el:4965'), and buffers shown in a side
             ;; window before are skipped there.
             (window-side (window-parameter window 'window-side))
             (old-buffer (window-buffer window))
             (next-buffers (%window-next-buffers window))
             (skip (cond ((or (procedure? (*switch-to-prev-buffer-skip*))
                              (memq (*switch-to-prev-buffer-skip*)
                                    '(t visible 0)))
                          (*switch-to-prev-buffer-skip*))
                         ((or (*switch-to-prev-buffer-skip*)
                              (not (*switch-to-visible-buffer*)))
                          #t)
                         (else #f)))
             (new-buffer #f)
             (skipped #f))
        (let/ec found
          ;; "Scan WINDOW's next buffers first."
          (for-each
           (lambda (buffer)
             (let ((entry (assq buffer (%window-prev-buffers window))))
               (when (and (buffer-live-p buffer)
                          (not (eq? buffer old-buffer))
                          entry)
                 (if (switch-to-prev-buffer-skip-p skip window buffer)
                     (set! skipped buffer)
                     (begin
                       (set! new-buffer buffer)
                       (set-window-buffer-start-and-point
                        window new-buffer (list-ref entry 1) (list-ref entry 2))
                       (found #t))))))
           next-buffers)
          ;; "Scan the buffer list of WINDOW's frame next, skipping
          ;; previous buffers entries." Skip this step for side
          ;; windows.
          (unless window-side
            (for-each
             (lambda (buffer)
               (when (and (buffer-live-p buffer)
                          (not (eq? buffer old-buffer))
                          (not (char=? #\space (string-ref (buffer-name buffer) 0)))
                          ;; "Skip buffers shown in a side window before."
                          (not (window--sides-shown buffer))
                          (not (assq buffer (%window-prev-buffers window))))
                 (if (switch-to-prev-buffer-skip-p skip window buffer)
                     (set! skipped (or skipped buffer))
                     (begin
                       (set! new-buffer buffer)
                       (set-window-buffer-start-and-point window new-buffer)
                       (found #t)))))
             (buffer-list)))
          ;; "Scan WINDOW's reverted previous buffers last (must not use
          ;; nreverse here!)"
          (for-each
           (lambda (entry)
             (let ((buffer (car entry)))
               (when (and (not (eq? new-buffer buffer))
                          (not (eq? old-buffer buffer))
                          (buffer-live-p buffer))
                 (set! new-buffer buffer)
                 (if (switch-to-prev-buffer-skip-p skip window buffer)
                     (set! skipped (or skipped buffer))
                     (begin
                       (set-window-buffer-start-and-point
                        window buffer (list-ref entry 1) (list-ref entry 2))
                       (found #t))))))
           (reverse (%window-prev-buffers window)))
          (when (and skipped (not (procedure? (*switch-to-prev-buffer-skip*))))
            (set! new-buffer skipped)
            (set-window-buffer-start-and-point window new-buffer)))
        ;; "Remove `new-buffer' from and restore WINDOW's next buffers."
        (set!%window-next-buffers window (delq new-buffer next-buffers))
        new-buffer))

    (define-command (next-buffer arg interactive)
      "In selected window switch to ARGth next buffer.
Call `switch-to-next-buffer' unless the selected window is the
minibuffer window or is dedicated to its buffer."
      ;; "p\np": the prefix argument, and whether this is interactive -
      ;; which is what decides between an error and a quiet nil when
      ;; there is no next buffer.
      ;;--------------------------------------------------------------
      (interactive (list (uarg->integer 1 (current-prefix-arg)) #t))
      (let ((count (or arg 1)))
        (let loop ((n 0))
          (when (< n count)
            (when (and (not (switch-to-next-buffer)) interactive)
              (error "No next buffer"))
            (loop (+ n 1))))))

    (define-command (previous-buffer arg interactive)
      "In selected window switch to ARGth previous buffer.
Call `switch-to-prev-buffer' unless the selected window is the
minibuffer window or is dedicated to its buffer."
      (interactive (list (uarg->integer 1 (current-prefix-arg)) #t))
      (let ((count (or arg 1)))
        (let loop ((n 0))
          (when (< n count)
            (when (and (not (switch-to-prev-buffer)) interactive)
              (error "No previous buffer"))
            (loop (+ n 1))))))

    ;; `bindings.el`'s pair for them: `(define-key ctl-x-map [right]
    ;; 'next-buffer)' and its two neighbours, stated here beside the
    ;; commands as this library states its other keys.
    (define-key *default-keymap* (kbd "C-x <right>") next-buffer)
    (define-key *default-keymap* (kbd "C-x <left>") previous-buffer)

    ;;----------------------------------------------------------------
    ;; Window configurations
    ;;
    ;; GNU Emacs's `Fcurrent_window_configuration' (`window.c:8395') and
    ;; `Fset_window_configuration' (`:7661'), with `save_window_save'
    ;; (`:8263') beneath the first.
    ;;
    ;; **They are window.c's and live in this library, which is
    ;; window.el's.** Restoring a configuration has to ask whether a
    ;; buffer is still alive and, when it is not, find another one - and
    ;; `(schemacs frame)', which is window.c's half in this tree,
    ;; is *below* the library that owns buffers (`buffer.scm` imports
    ;; `frame.scm`). The seam pattern the tree uses elsewhere
    ;; (`*record-window-buffer-function*`, just above) could carry a
    ;; `buffer-live-p` down, but these two procedures are all of
    ;; window.c that would ask.
    ;;
    ;; The saved shape is the C's: one flat vector of saved windows in
    ;; the pre-order `save_window_save` walks, each holding **the window
    ;; object itself** and its parent's and previous sibling's *indices
    ;; into that vector* - which is what `wset_temslot` and `p->parent`
    ;; are in the C. Because the vector holds the objects, restoring a
    ;; configuration puts back windows that were deleted since - Emacs's
    ;; own "Kludge Alert! Mark all windows now on frame as `deleted'.
    ;; Restoring the new configuration `undeletes' any that are in it"
    ;; (`window.c:7810') - and their buffer history, which travels in
    ;; the object.
    ;;
    ;; Not carried, each because the window record has no such field:
    ;; the pixel geometry and the three `normal_*' fractions,
    ;; `dedicated', `combination_limit', the display table, the margins,
    ;; fringes and scroll bars, and `old_pointm'. The *function* arm of
    ;; `window-restore-killed-buffer-windows` is not carried either (the
    ;; two values that decide it, nil and t, are), and neither is the
    ;; frame resize the C ends with - `adjust_frame_size (f, -1, -1, 4,
    ;; ...)` asks for none.
    ;;----------------------------------------------------------------

    (define *window-restore-killed-buffer-windows*
      ;; GNU Emacs's `window-restore-killed-buffer-windows`
      ;; (`syms_of_window`): "Control restoring windows whose buffer was
      ;; killed. ... - t means to restore the window and show some other
      ;; buffer in it. - `delete' means to try to delete the window. -
      ;; `dedicated' means to try to delete the window if and only if it
      ;; is dedicated to its buffer. - nil, the default, which means that
      ;; `set-window-configuration' will try to delete the window if and
      ;; only if it is dedicated to its buffer".
      ;;
      ;; A parameter because a ported caller `let`-binds it - tab-bar's
      ;; `tab-bar-select-tab` binds it around the restore - which is the
      ;; test AGENTS.md gives for the two. `delete` and `dedicated` are
      ;; carried as values but delete nothing here: this tree has no
      ;; `dedicated' field, so a window is never dedicated and the two
      ;; arms reduce to nil's. Named here rather than silently accepted.
      ;;--------------------------------------------------------------
      (make-parameter #f))

    (define-record-type <window-configuration>
      (make<window-configuration> frame saved selected-window current-buffer
                                  saved-frame)
      window-configuration?
      ;; `window-configuration-frame` (`window.c:7647'): "Return the
      ;; frame that CONFIG ... is about."
      (frame window-configuration-frame)
      ;; The flat saved vector - `data->saved_windows`.
      (saved window-configuration-saved-windows)
      ;; `data->current_window`: `FRAME_SELECTED_WINDOW (f)' when the
      ;; configuration was recorded.
      (selected-window window-configuration-selected-window)
      ;; `data->f_current_buffer`.
      (current-buffer window-configuration-current-buffer)
      ;; `data->selected_frame`, which is not necessarily `frame`.
      (saved-frame window-configuration-saved-frame))

    (define (window-configuration-p object)
      ;; GNU Emacs's `window-configuration-p` (`window.c:7640'): "Return
      ;; t if OBJECT is a window-configuration object." The record's own
      ;; predicate - `window-configuration?` - is the `-?` spelling the
      ;; record type gives; this is the name Emacs's callers use.
      ;;--------------------------------------------------------------
      (window-configuration? object))

    (define-record-type <saved-window>
      (make<saved-window> window buffer start point start-at-line-beg
                          top height left width hscroll min-hscroll
                          suspend-auto-hscroll? parameters parent prev)
      saved-window?
      (window saved-window-window)
      (buffer saved-window-buffer)
      (start saved-window-start)
      (point saved-window-point)
      (start-at-line-beg saved-window-start-at-line-beg)
      (top saved-window-top)
      (height saved-window-height)
      (left saved-window-left)
      (width saved-window-width)
      (hscroll saved-window-hscroll)
      (min-hscroll saved-window-min-hscroll)
      (suspend-auto-hscroll? saved-window-suspend-auto-hscroll?)
      (parameters saved-window-parameters)
      ;; Indices into the saved vector, as `p->parent`/`p->prev` are.
      (parent saved-window-parent)
      (prev saved-window-prev))

    (define (%window-tree-order frame)
      ;; `save_window_save`'s walk: a window, then its children, then its
      ;; siblings. Answers two values: the flat pre-order list, and a
      ;; table from each window to its previous sibling (or #f).
      ;;--------------------------------------------------------------
      (let ((order '())
            (prev-of (make-hash-table)))
        (define (walk w prev)
          (hashq-set! prev-of w prev)
          (set! order (cons w order))
          (let loop ((kids (window-children w)) (p #f))
            (unless (null? kids)
              (walk (car kids) p)
              (loop (cdr kids) (car kids)))))
        (let loop ((wins (frame-windows frame)) (p #f))
          (unless (null? wins)
            (walk (car wins) p)
            (loop (cdr wins) (car wins))))
        (values (reverse order) prev-of)))

    (define (%saved-window-parameters w)
      ;; `save_window_save`'s walk over `window-persistent-parameters`:
      ;; "Save values for persistent window parameters." The variable is
      ;; `((PARAM . SAVE?) ...)` and a parameter whose SAVE? is nil is
      ;; skipped; a parameter the window has no value for is saved as
      ;; nil, and one it has is saved with its value. The C pushes onto
      ;; the front, so the saved order is the reverse of the variable's.
      ;;
      ;; The C's cycle *detection* on the variable is not carried - its
      ;; answer is to reset the variable to nil, which `set!` cannot do
      ;; to another library's parameter from here anyway.
      ;;--------------------------------------------------------------
      (let loop ((pers (*window-persistent-parameters*)) (acc '()))
        (cond ((null? pers) acc)
              ((and (pair? (car pers)) (cdr (car pers)))
               (let ((par (assq (car (car pers)) (window-parameters w))))
                 (loop (cdr pers)
                       (cons (cons (car (car pers)) (and par (cdr par)))
                             acc))))
              (else (loop (cdr pers) acc)))))

    (define (current-window-configuration . args)
      ;; "Return an object representing the current window configuration
      ;; of FRAME. If FRAME is nil or omitted, use the selected frame.
      ;; This describes the number of windows, their sizes and current
      ;; buffers, and for each displayed buffer, where display starts,
      ;; and the position of point. An exception is made for point in
      ;; the current buffer: its value is -not- saved."
      ;;--------------------------------------------------------------
      (let ((frame (or (and (pair? args) (car args)) (*current-frame*))))
        (call-with-values (lambda () (%window-tree-order frame))
          (lambda (order prev-of)
            (let* ((n (length order))
                   (windows (list->vector order))
                   (index (make-hash-table))
                   (saved (make-vector n)))
              (let loop ((i 0))
                (unless (= i n)
                  (hashq-set! index (vector-ref windows i) i)
                  (loop (+ i 1))))
              (let loop ((i 0))
                (unless (= i n)
                  (let* ((w (vector-ref windows i))
                         (buf (window-buffer w))
                         ;; "If w is the selected window, then get the
                         ;; value of point from the buffer; pointm is
                         ;; garbage in the selected window."
                         (point (cond ((not buf) #f)
                                      ((eq? w (selected-window))
                                       (build-marker buf (buffer-pt buf)))
                                      ((%window-point w)
                                       (copy-marker (%window-point w)))
                                      (else #f)))
                         (start (and buf (%window-start w)
                                     (copy-marker (%window-start w))))
                         (parent (window-parent w))
                         (prev (hashq-ref prev-of w)))
                    (vector-set! saved i
                                 (make<saved-window>
                                  w buf start point
                                  (%window-start-at-line-beg w)
                                  (window-top w) (window-height w)
                                  (window-left w) (window-width w)
                                  (%window-hscroll w) (%window-min-hscroll w)
                                  (%window-suspend-auto-hscroll? w)
                                  (%saved-window-parameters w)
                                  (and parent (hashq-ref index parent))
                                  (and prev (hashq-ref index prev))))
                    (loop (+ i 1)))))
              (make<window-configuration> frame saved
                                          (frame-selected-window frame)
                                          (current-buffer)
                                          (*current-frame*)))))))

    (define (%restore-window-marker! window buffer get set position)
      ;; Write MARKER at POSITION in BUFFER, making the marker if the
      ;; window has none yet - the C's `set_marker_restricted` on
      ;; `w->start`/`w->pointm`, whose markers exist from `make_window`
      ;; and here are made lazily.
      ;;--------------------------------------------------------------
      (let ((marker (get window)))
        (cond (marker (set-marker marker (and position (marker-position position))
                                  buffer))
              ((not position) #f)
              (else (set window (build-marker buffer (marker-position position)))))))

    (define (set-window-configuration configuration . args)
      ;; **`FRAME_WINDOW_CHANGE` is set unconditionally** (`window.c:8082`),
      ;; even when the configuration is identical to the current one.
      ;; That is the *first* gate only: `run-window-change-functions` then
      ;; asks whether any window really changed buffer or size or was
      ;; deleted, and a restore of the layout the frame already has runs
      ;; no hook - measured on Emacs 31.1, and pinned in `window-tests`.
      ;; Set at the top rather than at the end where the C sets it: the
      ;; flag is read at the next redisplay, and the only difference is a
      ;; restore that errors half-way through.
      ;; "Set the configuration of windows and buffers as specified by
      ;; CONFIGURATION. ... Normally, this function selects the frame of
      ;; the CONFIGURATION, but if DONT-SET-FRAME is non-nil, it leaves
      ;; selected the frame which was current at the start of the
      ;; function. If DONT-SET-MINIWINDOW is non-nil, the mini-window of
      ;; the frame doesn't get set to the corresponding element of
      ;; CONFIGURATION. ... If CONFIGURATION was made from a frame that
      ;; is now deleted, only frame-independent values can be restored.
      ;; In this case, the return value is nil. Otherwise the value is
      ;; t."
      ;;
      ;; `window-restore-killed-buffer-windows` is read from this
      ;; library's parameter, not Emacs's variable - see its note.
      ;;--------------------------------------------------------------
      (unless (window-configuration? configuration)
        (error "Wrong type argument: window-configuration-p" configuration))
      ;; `FRAME_WINDOW_CHANGE` (`window.c:8082`), **unconditionally** -
      ;; which is what makes a restore that revives a deleted window a
      ;; change even though nothing on the frame moved.
      (let ((f (window-configuration-frame configuration)))
        (when f (set!frame-window-change f #t)))
      (let* ((dont-set-frame (and (pair? args) (car args) #t))
             (dont-set-miniwindow
              (and (pair? args) (pair? (cdr args)) (cadr args) #t))
             (frame (window-configuration-frame configuration))
             (saved (window-configuration-saved-windows configuration))
             (n (vector-length saved))
             (recorded (window-configuration-selected-window configuration))
             (new-current-buffer
              (let ((b (window-configuration-current-buffer configuration)))
                (and b (buffer-live-p b) b)))
             ;; The C's `old_point`: a point to restore at the end for a
             ;; buffer that the selected window does not show. Its
             ;; long comment on the three-way choice is the reason all
             ;; three arms are here.
             (old-point
              (cond
               ((not new-current-buffer) -1)
               ((eq? new-current-buffer (current-buffer))
                (if (and recorded
                         (eq? (window-buffer recorded) new-current-buffer)
                         (selected-window)
                         (eq? (window-buffer (selected-window))
                              new-current-buffer)
                         (not (eq? (selected-window) recorded)))
                    (or (and (%window-point recorded)
                             (marker-position (%window-point recorded)))
                        -1)
                    (buffer-pt new-current-buffer)))
               (else
                (if (and recorded
                         (eq? (window-buffer recorded) new-current-buffer)
                         (not (eq? (selected-window) recorded)))
                    (or (and (%window-point recorded)
                             (marker-position (%window-point recorded)))
                        -1)
                    (buffer-pt new-current-buffer))))))
        (when (frame-live-p frame)
          ;; "If a window we restore gets another buffer, record the
          ;; window's old buffer" - the C's first loop, which runs
          ;; before the tree is torn down.
          (let loop ((k 0))
            (unless (= k n)
              (let* ((p (vector-ref saved k))
                     (w (saved-window-window p))
                     (old (window-buffer w))
                     (new (saved-window-buffer p)))
                (when (and old
                           (not (eq? old new))
                           new
                           (buffer-live-p new)
                           (not (eq? new (*minibuffer*))))
                  ((*record-window-buffer-function*) w)))
              (loop (+ k 1))))
          ;; "Swap out" point from the selected window's buffer into the
          ;; window itself, before the tree is restored.
          (let ((sw (selected-window)))
            (when (and sw (window-buffer sw) (%window-point sw))
              (set-marker (%window-point sw)
                          (buffer-pt (window-buffer sw))
                          (window-buffer sw))))
          ;; Rebuild the window tree from the saved vector. The windows
          ;; that were on the frame and are not in the configuration are
          ;; left detached - the C's "delete_all_child_windows", which
          ;; only *marks* them deleted because the saved vector still
          ;; names the ones it will undelete.
          (let ((old-windows
                 (let walk ((ws (frame-windows frame)) (acc '()))
                   (cond ((null? ws) acc)
                         ((window-internal? (car ws))
                          (walk (window-children (car ws))
                                (walk (cdr ws) (cons (car ws) acc))))
                         (else (walk (cdr ws) (cons (car ws) acc))))))
                (saved-index (make-hash-table))
                (children (make-hash-table))
                (roots '()))
            (let loop ((k 0))
              (unless (= k n)
                (hashq-set! saved-index (saved-window-window (vector-ref saved k)) k)
                (loop (+ k 1))))
            (let loop ((k 0))
              (unless (= k n)
                (let* ((p (vector-ref saved k))
                       (w (saved-window-window p))
                       (pi (saved-window-parent p))
                       (parent (and pi
                                    (saved-window-window (vector-ref saved pi)))))
                  (set!window-parent w parent)
                  (when (not parent)
                    (set! roots (append roots (list w))))
                  ;; The vector is in the C's sibling order, so
                  ;; appending each window as it is met puts a parent's
                  ;; children in their own order.
                  (when parent
                    (hashq-set! children parent
                               (append (or (hashq-ref children parent) '())
                                       (list w))))
                  (loop (+ k 1)))))
            (let loop ((k 0))
              (unless (= k n)
                (let ((w (saved-window-window (vector-ref saved k))))
                  (set!window-children w (or (hashq-ref children w) '())))
                (loop (+ k 1))))
            (for-each (lambda (w)
                        (unless (hashq-ref saved-index w)
                          (set!window-parent w #f)
                          (set!window-children w '())))
                      old-windows)
            (set!frame-windows frame roots))
          ;; Restore each saved window's own state.
          (let loop ((k 0))
            (unless (= k n)
              (let* ((p (vector-ref saved k))
                     (w (saved-window-window p))
                     (buf (saved-window-buffer p)))
                (set!window-top w (saved-window-top p))
                (set!window-height w (saved-window-height p))
                (set!window-left w (saved-window-left p))
                (set!window-width w (saved-window-width p))
                (set!%window-hscroll w (saved-window-hscroll p))
                (set!%window-min-hscroll w (saved-window-min-hscroll p))
                (set!%window-suspend-auto-hscroll?
                 w (saved-window-suspend-auto-hscroll? p))
                ;; "Restore any window parameters that have been saved.
                ;; Parameters that have not been saved are left alone."
                (for-each
                 (lambda (pers)
                   (when (pair? pers)
                     (if (cdr pers)
                         (set-window-parameter w (car pers) (cdr pers))
                         (let ((par (assq (car pers) (window-parameters w))))
                           (when (and par (cdr par))
                             (set-cdr! par #f))))))
                 (saved-window-parameters p))
                (cond
                 ;; "If saved buffer is alive, install it, unless it's a
                 ;; minibuffer we explicitly prohibit."
                 ((and (not (window-internal? w))
                       buf (buffer-live-p buf)
                       (or (not dont-set-miniwindow)
                           (not (window-minibuffer-p w))))
                  (unless (eq? (window-buffer w) buf)
                    (set!window-buffer w buf))
                  (set!%window-start-at-line-beg
                   w (saved-window-start-at-line-beg p))
                  (%restore-window-marker! w buf %window-start
                                           set!%window-start
                                           (saved-window-start p))
                  (%restore-window-marker! w buf %window-point
                                           set!%window-point
                                           (saved-window-point p))
                  ;; "As documented in Fcurrent_window_configuration,
                  ;; don't restore the location of point in the buffer
                  ;; which was current when the window configuration was
                  ;; recorded."
                  (when (and (not (eq? buf new-current-buffer))
                             (eq? buf (current-buffer)))
                    (goto-char (marker-position (%window-point w)))))
                 ((window-internal? w) #f)
                 ;; "Keep window's old buffer; make sure the markers are
                 ;; real."
                 ((let ((cur (window-buffer w)))
                    (and cur (buffer-live-p cur)))
                  (let ((cur (window-buffer w)))
                    (unless (%window-start w)
                      (set!%window-start w (build-marker cur 1)))
                    (unless (%window-point w)
                      (set!%window-point w (build-marker cur (buffer-pt cur))))
                    (set!%window-start-at-line-beg w #t)))
                 ;; "Leaf window has no live buffer, get one."
                 (else
                  (let ((other (or (other-buffer (current-buffer))
                                   (get-buffer-create *scratch-buffer-name*))))
                    (set!window-buffer w other)
                    (set!%window-start w (build-marker other 1))
                    (set!%window-point w (build-marker other 1))
                    (set!%window-start-at-line-beg w #t))))
                (loop (+ k 1)))))
          ;; "Arrange *not* to restore point in the buffer that was
          ;; current when the window configuration was saved." The C
          ;; writes `old_point` into the recorded window's pointm
          ;; *before* selecting it, because `select_window` is what
          ;; hands that marker to the buffer.
          (when (and recorded new-current-buffer
                     (eq? (window-buffer recorded) new-current-buffer)
                     (%window-point recorded))
            (set-marker (%window-point recorded) (max 1 old-point)
                        new-current-buffer))
          ;; "select_window (data->current_window, Qt, true)": select the
          ;; window the configuration was recorded with. Emacs's
          ;; `select_window` also selects the frame the window is on;
          ;; here that is `select-frame`'s job below, and when the
          ;; configuration is of *another* frame only that frame's slot
          ;; is written - our `select-window` reads `(*current-frame*)`,
          ;; and pointing it at another frame's window would put that
          ;; window in the wrong frame's slot.
          (cond ((not recorded) #f)
                ((eq? frame (*current-frame*)) (select-window recorded))
                (else (set!frame-selected-window frame recorded)))
          ;; "do_switch_frame (NILP (dont_set_frame) ? data->selected_frame
          ;; : old_frame)".
          (let ((saved-frame (window-configuration-saved-frame configuration)))
            (when (and (not dont-set-frame)
                       saved-frame
                       (frame-live-p saved-frame))
              (select-frame saved-frame)))
          ;; "If the new current buffer doesn't appear in the selected
          ;; window, go to its old point."
          (when new-current-buffer
            (set-buffer new-current-buffer)
            (unless (eq? (window-buffer (selected-window))
                         new-current-buffer)
              (goto-char (max 1 old-point)))))
        ;; `adjust_frame_glyphs (f)` (`window.c:8054`): the restored
        ;; tree hands windows rectangles and buffers they were not
        ;; showing, so no current row is a picture of the screen.
        (when (frame-live-p frame) (adjust-frame-glyphs frame))
        (and (frame-live-p frame) #t)))

    (define (switch-to-buffer-other-frame buffer-or-name . args)
      ;; GNU Emacs's `switch-to-buffer-other-frame` (`window.el:9736`):
      ;; `pop-to-buffer` with `display-buffer--other-frame-action`, which
      ;; first reuses a window on some *visible* frame (never the
      ;; selected one) and otherwise pops up a new frame. This tree's
      ;; `display-buffer` has one policy and no
      ;; `display-buffer-pop-up-frame`, so the action's two steps are
      ;; written out here - a named departure.
      ;;--------------------------------------------------------------
      (let* ((norecord (if (pair? args) (car args) #f))
             (buffer (window-normalize-buffer-to-switch-to buffer-or-name))
             (window
              (let loop ((frames (frame-list)))
                (cond
                 ((null? frames) #f)
                 ((eq? (car frames) (*current-frame*)) (loop (cdr frames)))
                 ((not (frame-visible-p (car frames))) (loop (cdr frames)))
                 (else
                  ;; `(reusable-frames . visible)' walks that frame's
                  ;; windows (`window.el:8643').
                  (let wloop ((ws (window-list (car frames) #t)))
                    (cond ((null? ws) (loop (cdr frames)))
                          ((eq? (window-buffer (car ws)) buffer) (car ws))
                          (else (wloop (cdr ws))))))))))
        (if window
            (begin
              (select-frame (window-frame window) norecord)
              (select-window window norecord)
              buffer)
            (let ((frame (make-frame)))
              (select-frame frame norecord)
              (let ((window (frame-selected-window frame)))
                (set-window-buffer! window buffer)
                (select-window window norecord)
                buffer)))))

    (define (switch-to-buffer-other-window buffer-or-name . args)
      ;; Select BUFFER-OR-NAME in another window: GNU Emacs's
      ;; `switch-to-buffer-other-window', which is `pop-to-buffer' with an
      ;; ACTION that refuses the selected window - so the buffer goes in
      ;; the other window and *that* window is selected, which is what
      ;; leaves the Buffer Menu where it was.
      ;;--------------------------------------------------------------
      (pop-to-buffer buffer-or-name #t (if (pair? args) (car args) #f)))


    (define *window-configuration-change-hook* (make-parameter '()))
    ;; ^ GNU Emacs's `window-configuration-change-hook` (`window.c:9227`):
    ;; "Normal hook run when the buffer in the window changes ...".
    ;;
    ;; **The hook `tab-bar-history-mode` runs on.** A change is noticed
    ;; Emacs's way: the four window-tree functions set the frame's
    ;; `FRAME_WINDOW_CHANGE` flag (`window.c:3715`, `:4427`, `:4896`,
    ;; `:5681`, `:5828`), and `run-window-change-functions` - which the
    ;; redisplay calls where `redisplay_internal` calls it
    ;; (`xdisp.c:17588`) - walks the frames whose flag is set, asks
    ;; whether any window really changed buffer or size or was deleted,
    ;; and runs this hook if so. A parameter because a hook is
    ;; `let`-bound around code that runs it.

    (define %old-selected-frame #f)
    ;; ^ `old_selected_frame` (`window.c:3958`): the frame that was
    ;; selected when window change functions last ran, so the next run
    ;; can tell whether a frame event was a *selection* change. Not
    ;; dynamically bound, so a plain variable.

    (define %window-change-record-frames #f)
    ;; ^ `window_change_record_frames` (`window.c:3947`): whether this
    ;; run of `run-window-change-functions` saw a change worth recording.
    ;; `window_change_record` does nothing when it is false, which is
    ;; what keeps the bookkeeping off the ordinary redisplay.

    (define (window-sub-list window windows)
      ;; GNU Emacs's `window_sub_list` (`window.c:3884`): "Return list of
      ;; live windows constructed by traversing any window sub-tree
      ;; rooted at WINDOW in preorder followed by right siblings of
      ;; WINDOW... The returned list is in reverse order."
      ;;--------------------------------------------------------------
      (let loop ((w window) (acc windows))
        (cond ((not w) acc)
              ((window-internal? w)
               (loop (window-next-sibling w)
                     (window-sub-list (window-child w) acc)))
              (else (loop (window-next-sibling w) (cons w acc))))))

    (define (%window-body-pixel-width window)
      ;; `window_body_width (w, WINDOW_BODY_IN_PIXELS)`: this tree has no
      ;; stored pixel width, so it is the body's columns times the
      ;; frame's character width - the same product `window-pixel-width`
      ;; is.
      ;;--------------------------------------------------------------
      (* (window-body-width window) (frame-char-width (window-frame window))))

    (define (%window-body-pixel-height window)
      ;; `window_body_height (w, WINDOW_BODY_IN_PIXELS)`.
      ;;--------------------------------------------------------------
      (* (window-body-height window) (frame-char-height (window-frame window))))

    (define (window-change-record-windows window stamp number)
      ;; GNU Emacs's `window_change_record_windows` (`window.c:3913`):
      ;; set each live window's change stamp, old buffer and four old
      ;; sizes to what they are now, and answer how many live windows
      ;; that was. "When not called by itself recursively, WINDOW is its
      ;; frame's root window, STAMP is the current change stamp of
      ;; WINDOW's frame and NUMBER is 0."
      ;;--------------------------------------------------------------
      (let loop ((w window) (n number))
        (cond ((not w) n)
              ((window-internal? w)
               (loop (window-next-sibling w)
                     (window-change-record-windows (window-child w) stamp n)))
              (else
               (set!window-change-stamp w stamp)
               (set!window-old-buffer w (window-buffer w))
               (set!window-old-pixel-width w (window-pixel-width w))
               (set!window-old-pixel-height w (window-pixel-height w))
               (set!window-old-body-pixel-width w (%window-body-pixel-width w))
               (set!window-old-body-pixel-height w (%window-body-pixel-height w))
               (loop (window-next-sibling w) (+ n 1))))))

    (define (window-change-record)
      ;; GNU Emacs's `window_change_record` (`window.c:3957`): "For each
      ;; frame that has recorded changes, record its selected window,
      ;; update Fchange stamp, record the states of all its live windows
      ;; via `window_change_record_windows` and reset its `window_change`
      ;; and `window_state_change` flags."
      ;;
      ;; The C's `FRAME_WINDOW_STATE_CHANGE` is not carried: only the
      ;; Lisp function `set-frame-window-state-change` (`frame.c:5047`)
      ;; ever sets it, and nothing here calls one.
      ;;--------------------------------------------------------------
      (when %window-change-record-frames
        (for-each
         (lambda (frame)
           ;; "Record FRAME's selected window."
           (set!frame-old-selected-window frame (frame-selected-window frame))
           ;; "Bump up FRAME's change stamp. If this wraps, make it 1 to
           ;; avoid that a new window (whose change stamp is always set
           ;; to 0) gets reported as 'existing before'."
           (let ((stamp (+ (frame-change-stamp frame) 1)))
             (set!frame-change-stamp frame (if (= stamp 0) 1 stamp)))
           ;; "Bump up the change stamps of all live windows on this
           ;; frame so the next call of this function can tell whether
           ;; any of them 'existed before'."
           (set!frame-number-of-windows
            frame
            (window-change-record-windows (frame-root-window frame)
                                          (frame-change-stamp frame) 0))
           ;; "Reset our flags."
           (set!frame-window-change frame #f))
         (*frame-list*)))
      (set! %old-selected-frame (*current-frame*)))

    (define (run-window-configuration-change-hook frame)
      ;; `run_window_configuration_change_hook` (`window.c:3786`): "The
      ;; buffer-local values are run with the window showing the buffer
      ;; selected. The default value is run with the frame specified by
      ;; F selected. All functions are called with the selected window's
      ;; buffer current."
      ;;
      ;; **Not carried**: the buffer-local half (`Flocal_variable_p` over
      ;; `(window-list frame lambda)`, then selecting each window) - a
      ;; buffer-local hook slot is a thing this tree's parameters do not
      ;; have, and nothing here sets one. `f->can_set_window_size` and
      ;; `f->after_make_frame` are Gtk sizing state, also not carried;
      ;; `Vrun_hooks` has no counterpart.
      ;;
      ;; FRAME is selected by binding `*current-frame*` rather than by
      ;; Emacs's `select_frame_norecord`: the selection is what
      ;; `(selected-frame)` answers, and the frame list does not record
      ;; one of these.
      ;;--------------------------------------------------------------
      (when (frame-type? frame)
        (parameterize ((*current-frame* frame))
          (run-hooks (*window-configuration-change-hook*)))))

    (define (window-buffer-change? frame window frame-window-change)
      ;; `window_buffer_change` (`window.c:4174`): "A 'buffer change'
      ;; means either the window's buffer changed or the window was not
      ;; part of this frame the last time window change functions were run
      ;; for it."
      ;;--------------------------------------------------------------
      (and frame-window-change
           (or (not (eq? (window-buffer window) (window-old-buffer window)))
               (not (= (window-change-stamp window)
                       (frame-change-stamp frame))))))

    (define (window-size-change? frame window frame-window-change)
      ;; `window_size_change` (`window.c:4186`): "A 'size change' means
      ;; either a buffer change or that the total or body size of the
      ;; window has changed."
      ;;--------------------------------------------------------------
      (and frame-window-change
           (or (window-buffer-change? frame window frame-window-change)
               (not (= (window-pixel-width window)
                       (window-old-pixel-width window)))
               (not (= (window-pixel-height window)
                       (window-old-pixel-height window)))
               (not (= (%window-body-pixel-width window)
                       (window-old-body-pixel-width window)))
               (not (= (%window-body-pixel-height window)
                       (window-old-body-pixel-height window))))))

    (define (any-window-either? yes? no? windows)
      ;; The two flags `run_window_change_functions`'s window walk
      ;; accumulates (`window.c:4211`): whether any window of WINDOWS
      ;; answers `yes?`, or, failing that, `no?`. Written as one walk
      ;; because the C computes both in the same loop.
      ;;--------------------------------------------------------------
      (cond ((null? windows) #f)
            ((yes? (car windows)) #t)
            ((no? (car windows)) #t)
            (else (any-window-either? yes? no? (cdr windows)))))

    (define (run-window-change-functions-for-frame frame selected-frame-change)
      ;; `run_window_change_functions`'s frame loop body
      ;; (`window.c:4124`-`:4310`) for one frame.
      ;;--------------------------------------------------------------
      (let* ((frame-window-change (frame-window-change frame))
             (frame-selected-change
              (and selected-frame-change
                   (or (eq? frame %old-selected-frame)
                       (eq? frame (*current-frame*)))))
             (frame-selected-window-change
              (not (eq? (frame-old-selected-window frame)
                        (frame-selected-window frame)))))
        ;; "Either we are not allowed to run hooks for this frame or no
        ;; window change has been reported for it since the last time we
        ;; ran window change functions on it."
        (when (and (frame-live-p frame)
                   (or frame-window-change frame-selected-change
                       frame-selected-window-change))
          (let* ((windows (reverse (window-sub-list (frame-root-window frame) '())))
                 (number-of-windows (length windows))
                 ;; "The following loop collects all data needed to tell
                 ;; whether the default value of a hook shall be run".
                 (frame-size-change
                  (any-window-either?
                   (lambda (w) (window-size-change? frame w frame-window-change))
                   (lambda (w) #f)
                   windows))
                 (frame-buffer-change
                  (any-window-either?
                   (lambda (w) (window-buffer-change? frame w frame-window-change))
                   (lambda (w) #f)
                   windows))
                 ;; "When the number of windows on a frame has decreased,
                 ;; at least one window of that frame was deleted."
                 (window-deleted
                  (< number-of-windows (frame-number-of-windows frame))))
            ;; "A frame has changed state when a size or buffer change
            ;; occurred, its selected window has changed, when it was
            ;; (de-)selected or its window state change flag was set" -
            ;; the record is kept for the next run. **This comes before
            ;; the hook**, as the C has it (`window.c:4296` then
            ;; `:4308`), so a hook that signals still leaves the record
            ;; due.
            (when (or frame-selected-change frame-selected-window-change
                      frame-buffer-change window-deleted frame-size-change)
              (set! %window-change-record-frames #t))
            ;; "A frame's configuration changed when one of its windows
            ;; has changed buffer or size or at least one window was
            ;; deleted."
            (when (or frame-size-change window-deleted)
              (run-window-configuration-change-hook frame))))))

    (define (run-window-change-functions)
      ;; GNU Emacs's `run_window_change_functions` (`window.c:4111`),
      ;; "called from a 'safe' position in `redisplay_internal`".
      ;;
      ;; **The three families of per-window hooks are not carried** -
      ;; `window-buffer-change-functions`, `window-size-change-functions`
      ;; and `window-selection-change-functions`, local and default, and
      ;; the `window-state-change-hook` they feed. What they need is kept,
      ;; because it is what decides whether the *configuration* hook
      ;; runs: `frame_size_change || window_deleted` (`:4300`).
      ;;
      ;; **Not carried**: the `Qinhibit_redisplay` binding around it
      ;; (`:4121`), which lives in `xdisp.scm` and is above this library;
      ;; `report_selected_window_change` (the input method); and
      ;; `f->can_set_window_size`/`f->after_make_frame`, which are Gtk
      ;; sizing state.
      ;;--------------------------------------------------------------
      (let ((selected-frame-change
             (not (eq? (*current-frame*) %old-selected-frame))))
        (set! %window-change-record-frames #f)
        ;; `window_change_record` is the C's `record_unwind_protect_void`
        ;; (`:4122`), so it runs even when a hook signals - which is what
        ;; keeps a failing hook from re-running for ever.
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (for-each (lambda (frame)
                        (run-window-change-functions-for-frame
                         frame selected-frame-change))
                      (*frame-list*)))
          (lambda () (window-change-record)))))

    (define (recombine-windows window)
      ;; GNU Emacs's `recombine_windows` (`window.c:2612`): "If WINDOW can
      ;; be deleted, delete it" is the neighbouring function; this one
      ;; splices WINDOW's children into its parent when WINDOW and its
      ;; parent are combinations of the same direction and WINDOW has no
      ;; `combination-limit` set - which is what stops a delete leaving a
      ;; combination of one kind nested in another of the same kind.
      ;;--------------------------------------------------------------
      (let* ((parent (window-parent window))
             (kids (window-children window)))
        (when (and parent
                   (not (window-combination-limit window))
                   (pair? kids)
                   ;; "WINDOW and PARENT are both either a vertical or a
                   ;; horizontal combination."
                   (eq? (and (window-left-child parent) #t)
                        (and (window-left-child window) #t)))
          (for-each (lambda (child) (set!window-parent child parent)) kids)
          (set!window-children
           parent (list-substitute window kids (window-children parent)))
          (set!window-children window '())
          (set!window-parent window #f))))

    (define (unshow-buffer window)
      ;; GNU Emacs's `unshow_buffer` (`window.c:2501`): "Record info on
      ;; buffer window W is displaying when it is about to cease to
      ;; display that buffer."
      ;;
      ;; Not carried: the C's `b->last_window_start` write (this tree
      ;; does not store that buffer slot - see `set-window-buffer!`) and
      ;; its `last_selected_window` exception (that buffer slot is not
      ;; carried either). What is left is the point rule: "Point in the
      ;; selected window's buffer is actually stored in that buffer, and
      ;; the window's pointm isn't used. So don't clobber point in that
      ;; buffer."
      ;;--------------------------------------------------------------
      (let* ((buffer (window-buffer window))
             (selected (selected-window))
             (selected-buffer (and selected (window-buffer selected)))
             (point (%window-point window)))
        (when (and buffer point
                   (not (eq? buffer selected-buffer)))
          (set-point buffer
                     (min (max (marker-position point) (buffer-beg buffer))
                          (buffer-z buffer))))))

    (define (delete-all-child-windows window)
      ;; GNU Emacs's static `delete_all_child_windows` (`window.c:8155`),
      ;; which has no Lisp name. Every leaf beneath WINDOW is
      ;; disconnected from its buffer - the buffer goes to `old-buffer`
      ;; and, "for the sake of possible resurrection in
      ;; `Fset_window_configuration`", to the `combination-limit` slot -
      ;; and the internal windows lose their children.
      ;;
      ;; The C walks `w->next` (its children are a threaded list); this
      ;; tree's children are a list, so the loop is `for-each`.
      ;;--------------------------------------------------------------
      (for-each
       (lambda (child)
         (if (pair? (window-children child))
             (begin
               (delete-all-child-windows child)
               (set!window-children child '()))
             (let ((buffer (window-buffer child)))
               (when buffer
                 (set!window-old-buffer child buffer)
                 (unshow-buffer child)
                 (when (%window-point child)
                   (unchain-marker (%window-point child)))
                 ;; `old_pointm` is a marker in the C and the
                 ;; integer it holds here (the record's own note
                 ;; says so), so there is a marker to unchain only
                 ;; once something has stored one.
                 (when (markerp (%window-old-point child))
                   (unchain-marker (%window-old-point child)))
                 (when (%window-start child)
                   (unchain-marker (%window-start child)))
                 (set-window-combination-limit child buffer)
                 (set!window-buffer child #f)))))
       (window-children window)))

    (define (delete-window-internal window)
      ;; GNU Emacs's `delete-window-internal` (`window.c:5691`): "Remove
      ;; WINDOW from its frame. WINDOW defaults to the selected window.
      ;; Return nil. Signal an error when WINDOW is the only window on
      ;; its frame."
      ;;
      ;; **The sizes have already been handed out** by `delete-window`
      ;; before this runs: the resize engine wrote the new sizes into the
      ;; `new-*` registers and this applies them with the C's
      ;; `window_resize_apply (p, horflag)`. A window whose buffer and
      ;; children are both gone has been deleted already and is a no-op,
      ;; as the C's `NILP (w->contents)` test says.
      ;;--------------------------------------------------------------
      (if (and (not (window-buffer window)) (null? (window-children window)))
          #f
          (let ((parent (window-parent window)))
            (cond
             ((not parent)
              ;; "Never delete a minibuffer or frame root window."
              (error "Attempt to delete minibuffer or sole ordinary window"))
             ((and (not (window-prev-sibling window))
                   (not (window-next-sibling window)))
              ;; "Rather bow out here, this case should be handled on the
              ;; Elisp level."
              (error "Attempt to delete sole window of parent"))
             (else
              (let* ((frame (window-frame window))
                     (selected (frame-selected-window frame))
                     (sibling (or (window-prev-sibling window)
                                  (window-next-sibling window)))
                     ;; **Read before the unlink**: a combination left
                     ;; with one child has no axis to read off the
                     ;; rectangles, and `window-left-child` calls a
                     ;; one-child list horizontal. The C reads
                     ;; `WINDOW_HORIZONTAL_COMBINATION_P (p)` before it
                     ;; touches the tree too (`window.c:5717`).
                     (horizontal (and (window-left-child parent) #t))
                     (rest (list-without window (window-children parent))))
                ;; "Unlink WINDOW from window tree."
                (set!window-children parent rest)
                ;; "We can delete WINDOW now": the sizes the engine
                ;; computed go in, and every window's rectangle follows.
                (window-resize-apply frame horizontal)
                ;; `wset_next (w, Qnil);` is the unlink above (the
                ;; siblings are one list here) and
                ;; `free_window_matrices (w)` has no counterpart - this
                ;; tree's matrices are rebuilt by `adjust-frame-glyphs`
                ;; at the end.
                ;;
                ;; **Then WINDOW's *contents* are deleted** - its buffer
                ;; (`window.c:5776'-`:5785`) or every window beneath it
                ;; (`delete_all_child_windows`, `:5772`) - and
                ;; `wset_buffer (w, Qnil)` is the last of it. That nil
                ;; is what `WINDOW_LIVE_P` reads, so it is what
                ;; `window-live-p` answers here: a deleted window that
                ;; kept its buffer answered live, and Magit's `q`
                ;; (`magit-mode-quit-window`) guards its follow-up
                ;; `delete-window` with exactly that test - the deleted
                ;; window has no parent, so the command signalled
                ;; "Attempt to delete minibuffer or sole ordinary
                ;; window" instead of finishing quietly.
                (if (pair? (window-children window))
                    (begin
                      (delete-all-child-windows window)
                      (set!window-children window '()))
                    (let ((buffer (window-buffer window)))
                      (when buffer
                        (set!window-old-buffer window buffer)
                        (unshow-buffer window)
                        (when (%window-point window)
                          (unchain-marker (%window-point window)))
                        (when (markerp (%window-old-point window))
                          (unchain-marker (%window-old-point window)))
                        (when (%window-start window)
                          (unchain-marker (%window-start window)))
                        (set!window-buffer window #f))))
                (when (= (length rest) 1)
                  ;; "A matryoshka where SIBLING has become the only
                  ;; child of PARENT": put SIBLING into PARENT's place.
                  (let ((child (car rest))
                        (grandparent (window-parent parent)))
                    (set!window-parent child grandparent)
                    (if grandparent
                        (set!window-children
                         grandparent
                         (list-substitute parent
                                          (list child)
                                          (window-children grandparent)))
                        (set!frame-windows
                         frame
                         (list-substitute parent (list child)
                                          (frame-windows frame))))
                    ;; "Try to merge SIBLING into its new parent."
                    (recombine-windows child)))
                (set!window-parent window #f)
                ;; `adjust_frame_glyphs (f)` (`window.c:5808`), after the
                ;; resize applied the sizes: the surviving windows own
                ;; rows that were not theirs (or were clipped) before.
                (adjust-frame-glyphs frame)
                ;; "if (!WINDOW_LIVE_P (FRAME_SELECTED_WINDOW (f)))"
                ;; (`window.c:5836`): the deleted window may have been
                ;; the selected one, and then the frame's first window
                ;; takes its place. `Fselect_window (new, Qt)` is the
                ;; `norecord` arm when this is the selected frame's
                ;; window; otherwise only the frame's own slot moves.
                (when (not (window-live-p (frame-selected-window frame)))
                  (let ((new (car (window-list frame))))
                    (if (eq? (frame-selected-window frame) (selected-window))
                        (select-window new #t)
                        (set!frame-selected-window frame new))))
                ;; `FRAME_WINDOW_CHANGE (f) = true;` (`window.c:5852`), at
                ;; the end of the C's success branch - a *failed* delete
                ;; is not a window change.
                (set!frame-window-change frame #t)
                #f))))))

    (define-command (delete-window window)
      ;; GNU Emacs's `delete-window` (`window.el:4318`): "Delete
      ;; specified WINDOW... Return nil."
      ;;
      ;; **The space goes to ONE sibling**: "Emacs 23 preferably gives
      ;; WINDOW's space to its left sibling" - the resize engine grows
      ;; the previous sibling, or the next one when there is no previous,
      ;; by the deleted window's whole size. Giving every sibling a
      ;; share, which this did while every combination had two children,
      ;; would grow the frame by one window's worth per sibling.
      ;;
      ;; Not carried, each for want of what it reads: the
      ;; `delete-window` window parameter (this tree's window parameters
      ;; exist, but no caller sets that one), `window--check`'s atomic
      ;; window handling (there are no atomic windows), and
      ;; `delete-window-choose-selected` (this tree has no MRU list).
      ;; The "Attempt to delete main window of frame" check is carried
      ;; below, because side windows make the main window different from
      ;; the root.
      "Delete WINDOW, giving its space to a sibling.
WINDOW defaults to the selected one. Return nil."
      (interactive (list (selected-window)))
      (let* ((frame (window-frame window))
             (parent (window-parent window)))
        (when (not parent)
          (error "Attempt to delete minibuffer or sole ordinary window"))
        ;; `window.el:4362`: the main window of a frame with side
        ;; windows is not the root, and deleting it would destroy the
        ;; main area while the side windows stayed.
        (when (eq? window (window-main-window frame))
          (error "Attempt to delete main window of frame ~a" frame))
        (let* ((horizontal (and (window-left-child parent) #t))
               (size (window-size window horizontal #t))
               (sibling (or (window-prev-sibling window)
                            (window-next-sibling window))))
          (parameterize ((*window-combination-resize*
                          (or (*window-combination-resize*)
                              (window-parameter parent 'window-side))))
            (window--resize-reset frame horizontal)
            (cond
             ((and (not (eq? (*window-combination-resize*) #t))
                   sibling
                   (window-sizable-p sibling size horizontal #f #t))
              ;; "Resize WINDOW's sibling."
              (window--resize-this-window sibling size horizontal #f #t)
              (set-window-new-normal
               sibling (+ (window-normal-size sibling horizontal)
                          (window-normal-size window horizontal))))
             ((window--resizable-p window (- size) horizontal #f #f #f #t #t)
              ;; "Can do without resizing fixed-size windows."
              (window--resize-siblings window (- size) horizontal))
             (else
              ;; "Can't do without resizing fixed-size windows."
              (window--resize-siblings window (- size) horizontal #t))))
          (delete-window-internal window)
          (window--pixel-to-total frame horizontal))
        #f))

    (define-command (delete-other-windows . rest)
      "Make the selected window the only window on the frame."
      (interactive (list (selected-window)))
      ;; GNU Emacs's `delete-other-windows': make WINDOW - optional,
      ;; the selected window by default (`window.el`'s
      ;; `(delete-other-windows &optional window)') - the frame's only
      ;; window, filling the frame.
      ;;--------------------------------------------------------------
      (let ((window (or (and (pair? rest) (car rest)) (selected-window)))
            (frame (*current-frame*)))
        ;; `Fdelete_other_windows_internal` ends `Fselect_window (window,
        ;; Qnil)` (`window.c:3712`), which records the buffer too.
        (select-window window)
        ;; **`FRAME_WINDOW_CHANGE`** - the C's `Fdelete_other_windows_internal`
        ;; sets it itself, at the end (`window.c:3715`), where this
        ;; function assigns the rectangle directly instead of running the
        ;; resize engine. Without it, deleting the other windows is the
        ;; one window change nothing hears about.
        (set!frame-window-change frame #t)
        ;; **The text area begins below the menu bar**, Emacs's
        ;; `FRAME_TOP_MARGIN` - the row the bar is drawn in is not the
        ;; window's to use.
        (set!window-top window (frame-top-margin frame))
        (set!window-left window 0)
        (set!window-height window (max 1 (- (frame-height frame) 1
                                            (frame-top-margin frame))))
        (set!window-width window (frame-width frame))
        ;; WINDOW becomes the only window of the frame, so it is no longer
        ;; inside anything and holds nothing: the tree is one leaf.
        (set!window-parent window #f)
        (set!window-children window '())
        ;; **The minibuffer window is not in the window tree and is not
        ;; deleted by this.** GNU Emacs's frame has a root window holding
        ;; the ordinary windows and a *separate* `f->minibuffer_window`
        ;; (`frame.h`); deleting the other windows rebuilds the *root*
        ;; tree and never touches the minibuffer window. This tree keeps
        ;; the same two facts in `frame-windows` (the body) and
        ;; `frame-minibuffer-window`, and `window-list` composes them.
        (set!frame-windows frame (list window))
        ;; `adjust_frame_glyphs (f)` (`window.c:3712`), the C's last act
        ;; before it returns: the kept window has grown into rows it was
        ;; clipped to - some only partly painted - so every matrix is
        ;; emptied and the next redisplay draws every row. Without it the
        ;; diff skipped the rows it judged equal and left the discarded
        ;; window's mode line and text on the surface: Chris's C-x 1 on
        ;; a split with the upper window's text scaled.
        (adjust-frame-glyphs frame)
        window))

    (define-command (split-window-below . rest)
      ;; GNU Emacs's `split-window-below' (window.el), the command C-x 2
      ;; runs: split the selected window, or WINDOW-TO-SPLIT when one is
      ;; given, in two, one above the other. An interactive call reads
      ;; the prefix argument and the selected window itself, which is
      ;; exactly what Emacs's own `(interactive ...)' does - it reads
      ;; `current-prefix-arg' for the size.
      "Split the selected window into two windows, one above the other."
      (interactive (list (and (current-prefix-arg)
                              (uarg->integer 1 (current-prefix-arg)))
                         (selected-window)))
      ;; GNU Emacs's `split-window-below' checks this one itself,
      ;; because `split-window' would not.  WINDOW-TO-SPLIT is optional
      ;; and nil means the selected window, which `split-window'
      ;; normalises there; this library's `split-window` takes the
      ;; window itself, so it is resolved here.
      (let ((size (window--opt rest 0))
            (window-to-split (window--opt rest 1)))
        (when (and size (< size 0) (< (- size) (window-min-height)))
          (error "Size of new window too small"))
        (split-window (or window-to-split (selected-window)) size #f)))

    (define-command (split-window-right . rest)
      ;; GNU Emacs's `split-window-right' (window.el), the command C-x 3
      ;; runs - the side-by-side mirror of `split-window-below'.
      "Split the selected window into two, side by side."
      (interactive (list (and (current-prefix-arg)
                              (uarg->integer 1 (current-prefix-arg)))
                         (selected-window)))
      ;; GNU Emacs's `split-window-right' checks this one itself,
      ;; because `split-window' would not.  WINDOW-TO-SPLIT is optional
      ;; and nil means the selected window; see `split-window-below`.
      (let ((size (window--opt rest 0))
            (window-to-split (window--opt rest 1)))
        (when (and size (< size 0) (< (- size) (window-min-width)))
          (error "Size of new window too small"))
        (split-window (or window-to-split (selected-window)) size #t)))

    ;; Selecting a window in GNU Emacs also puts its buffer at the front of
    ;; the buffer list, which is what makes the Buffer Menu list the buffers
    ;; in the order they were last looked at. That is `record_buffer' in
    ;; `window.c', which reaches into buffer.c's alist because in C the two
    ;; halves are one program; here they are two libraries and
    ;; `(select-window)' is in `(schemacs frame)', which cannot reach
    ;; the buffer list - the buffer library imports it - so the window
    ;; commands below record for themselves. `pop-to-buffer' and
    ;; `switch-to-buffer' do it with their own NORECORD argument.

    ;; GNU Emacs's obsolete aliases (`window.el`: `split-window-vertically'
    ;; is `split-window-below' and `split-window-horizontally' is
    ;; `split-window-right'), kept because ediff's options name them.
    (define-alias split-window-vertically split-window-below)
    (define-alias split-window-horizontally split-window-right)

    (define-custom *quit-window-kill-buffer* #f
      "Non-nil means `quit-window' will try to kill buffer of WINDOW it quits.
If this variable is nil (the default), `quit-window' will bury WINDOW's
buffer if the KILL argument is nil and kill it otherwise.
If this is t, `quit-window' will try to kill WINDOW's buffer regardless
of the value of KILL.
If this is a list of major modes, `quit-window' will kill the WINDOW's
buffer regardless of the value of KILL if that buffer's major mode is
either a member of this list or is derived from a member of this list.
For any other value, `quit-window' will kill the buffer only if KILL is
non-nil and bury it otherwise."
      :type '(choice (boolean :tag "All major modes")
                     (repeat (symbol :tag "major mode")))
      :version "31.1"
      :group 'windows)

    (define-custom *quit-window-hook* '()
      "Hook run before performing any other actions in the `quit-window' command."
      :type 'hook
      :version "27.1"
      :group 'windows)
    ;; ^ GNU Emacs's `quit-window-hook` (`window.el:5344'). A
    ;; `define-custom` like every other user option here, and a
    ;; parameter like every other hook, so `add-hook` can reach it.

    (define-custom *quit-restore-window-no-switch* #f
      "Non-nil means `quit-restore-window' preferably won't switch buffers.
If this is nil, `quit-restore-window' unconditionally calls
`switch-to-prev-buffer' unless the window is dedicated or has been made
by `display-buffer'.  If this is t, `quit-restore-window' will try to
delete the window unless a live buffer exists that was previously shown
in that window.  If this is the symbol `skip-first', it will switch to a
previous buffer only if there are at least two of them.

The net effect of making this non-nil is that if `quit-restore-window'
doesn't find a suitable buffer previously shown in the window, it will
rather try to delete the window (and maybe its frame) than show a buffer
the window has never shown before."
      :type '(choice (const :tag "Switch to previous buffer" nil)
                     (const :tag "Skip previous buffer" skip-first)
                     (const :tag "Try to delete window" t))
      :version "31.1"
      :group 'windows)

    (define-command (quit-window . args)
      ;; GNU Emacs's `quit-window' (`window.el:5572'): "Quit WINDOW and
      ;; bury its buffer. WINDOW must be a live window and defaults to
      ;; the selected one. With prefix argument KILL non-nil, kill the
      ;; buffer instead of burying it."
      ;;
      ;; The work is `quit-restore-window`'s, as in Emacs; this command
      ;; is the hook, the `quit-window-kill-buffer` rule, and the
      ;; choice between killing and burying.
      ;;
      ;; **It used to be a hand-written pair here** - bury the buffer,
      ;; delete the window if there was another one - with no
      ;; `quit-restore` state behind it. That is why RET in
      ;; `*Completions*` left the cursor in a regular buffer instead of
      ;; the minibuffer: `choose-completion` quits the completion
      ;; window first, and the window's `quit-restore` parameter is
      ;; what remembers which window was selected when it was shown.
      ;;--------------------------------------------------------------
      "Quit WINDOW and bury its buffer.
WINDOW must be a live window and defaults to the selected one.
With prefix argument KILL non-nil, kill the buffer instead of
burying it.  If `quit-window-kill-buffer' is non-nil, perhaps
kill the buffer even if KILL is nil; see the doc string of
that variable for the details."
      (interactive "P")
      (let* ((kill (window--opt args 0))
             (window (window--opt args 1))
             (kill-from-mode
              (with-current-buffer
                  (window-buffer (window-normalize-window window))
                ;; Run the hook from the buffer implied to get any
                ;; buffer-local values.
                (run-hooks *quit-window-hook*)
                (or (eq? (*quit-window-kill-buffer*) #t)
                    (and (pair? (*quit-window-kill-buffer*))
                         (derived-mode-p (*quit-window-kill-buffer*)))))))
        (quit-restore-window window
                             (if (or kill kill-from-mode) 'kill 'bury))))

    (define-command (other-window count . rest)
      "Select another window in cyclic ordering of windows, COUNT
windows on from the selected one; a negative COUNT goes the other way."
      (interactive "p")
      ;; Select the COUNT-th window on from the selected one, cycling
      ;; round the frame's windows: GNU Emacs's `other-window'. A negative
      ;; COUNT goes the other way, which is how a command that has just
      ;; moved to a window it made gets back to the one it came from.
      ;;
      ;; ALL-FRAMES (`other-window''s second argument, `window.el') makes
      ;; the cycle run across every live frame's windows - ediff's frame
      ;; skipping needs it; `next-window' is the C's walk for that case.
      ;;--------------------------------------------------------------
      (let ((all-frames (and (pair? rest) (car rest))))
        (if all-frames
            (let loop ((n count) (w (selected-window)))
              (if (= n 0)
                  (select-window w)
                  (let ((next (next-window w 'lambda all-frames)))
                    (if (eq? next w)
                        (select-window w)
                        (loop (if (> n 0) (- n 1) (+ n 1)) next)))))
            (let* ((windows (window-list))
                   (n (length windows))
                   (at (window-position (selected-window) windows))
                   (window (list-ref windows (modulo (+ at count) n))))
              ;; `select-window` makes the buffer current, swaps the points
              ;; and records the buffer (`window.c:534`, `:575-583`) -
              ;; Emacs's `other-window` is this one call. The hand-written
              ;; `set-buffer` and `record-buffer!` this replaces were here
              ;; because this tree's `select-window` could not do them;
              ;; that was the hole the mouse click fell through.
              (select-window window)
              window))))


    ;; Horizontal scrolling. `window-hscroll' and `set-window-hscroll'
    ;; are `window.c:1289''s - the setter clips to zero or more and
    ;; suspends auto hscrolling, and `scroll-left'/`scroll-right' are
    ;; `window.c:7101' and `:7127', bound to C-x < and C-x > as
    ;; `bindings.el' does. GNU Emacs disables both commands for new
    ;; users (`put 'scroll-left 'disabled t'); this tree has no
    ;; disabled-command machinery yet, so the keys run them.
    (define (window-hscroll window)
      ;; How many display columns WINDOW's lines are scrolled left by.
      ;;--------------------------------------------------------------
      (%window-hscroll window))

    (define (set-window-hscroll! window ncol)
      ;; Scroll WINDOW NCOL columns from the left margin. Clipped, as
      ;; `set_window_hscroll' clips (`window.c:1289'), and any change
      ;; suspends auto hscrolling (`window.c:1305') until the window's
      ;; point moves. The "prevent redisplay shortcuts" the C also does
      ;; has no counterpart here - there are none.
      ;;--------------------------------------------------------------
      (let ((h (max 0 ncol)))
        (unless (= (%window-hscroll window) h)
          (set!%window-hscroll window h))
        (set!%window-suspend-auto-hscroll? window #t)
        h))

    (define (count-screen-lines . args)
      ;; GNU Emacs's `count-screen-lines' (window.el:9866): "Return the
      ;; number of screen lines in the region. ... If region ends with a
      ;; newline, ignore it unless optional third argument
      ;; COUNT-FINAL-NEWLINE is non-nil. ... Like `vertical-motion',
      ;; `count-screen-lines' always uses the current buffer, regardless
      ;; of which buffer is displayed in WINDOW."
      ;;
      ;; `truncated-partial-width-window-p' is not ported as its own
      ;; function; `window-truncates-lines?' is this tree's one answer to
      ;; the same question (`init_iterator`'s four tests). WINDOW
      ;; defaults to the selected one, as in the C.
      ;;--------------------------------------------------------------
      (let* ((beg (and (pair? args) (car args)))
             (end (and (pair? args) (pair? (cdr args)) (cadr args)))
             (count-final-newline
              (and (pair? args) (pair? (cdr args)) (pair? (cddr args))
                   (caddr args)))
             (window (or (and (pair? args) (pair? (cdr args))
                              (pair? (cddr args)) (pair? (cdddr args))
                              (car (cdddr args)))
                         (selected-window))))
        (if (not beg) (set! beg (point-min)))
        (if (not end) (set! end (point-max)))
        (if (= beg end)
            0
            (let* ((start (min beg end))
                   (finish (max beg end))
                   ;; "When END is invisible because lines are truncated
                   ;; in WINDOW, `vertical-motion' returns a number that
                   ;; is 1 larger than it should. We need to fix that."
                   (end-invisible-p
                    (and (window-truncates-lines? window)
                         (save-excursion
                           (goto-char finish)
                           (> (- (current-column) (window-hscroll window))
                              (window-body-width window)))))
                   (count 0))
              (save-excursion
                (save-restriction
                  (widen)
                  (narrow-to-region
                   start
                   (if (and (not count-final-newline)
                            (eqv? #\newline (char-before finish)))
                       (- finish 1)
                       finish))
                  (goto-char start)
                  (set! count (vertical-motion (buffer-size) window))
                  (if end-invisible-p count (+ count 1))))))))

    (define-command (scroll-left . rest)
      "Scroll selected window display ARG columns left.
Default for ARG is window width minus 2.
Value is the total amount of leftward horizontal scrolling in
effect after the change.
If SET-MINIMUM is non-nil, the new scroll amount becomes the
lower bound for automatic scrolling, i.e. automatic scrolling
will not scroll a window to a column less than the value returned
by this function.  This happens in an interactive call."
      ;; The interactive spec is `^P\np' (`window.c:7101'): the raw
      ;; prefix for ARG and the *count* for SET-MINIMUM - a count is
      ;; always a number, 1 when no prefix was typed, so every
      ;; interactive call sets the minimum, and a plain Lisp call, whose
      ;; SET-MINIMUM is nil, does not. The `^' (shift selection) has no
      ;; counterpart here and the `\n' is only a prompt separator.
      (interactive (list (current-prefix-arg)
                         (uarg->integer 1 (current-prefix-arg))))
      (let ((arg (if (pair? rest) (car rest) #f))
            (set-minimum (if (and (pair? rest) (pair? (cdr rest)))
                             (cadr rest)
                             #f)))
        (let* ((window (selected-window))
               (requested (cond ((not arg)
                                 (- (window-body-width window) 2))
                                (else (uarg->integer 1 arg))))
               (result (set-window-hscroll!
                        window
                        (+ (window-hscroll window) requested))))
          (when set-minimum
            (set!%window-min-hscroll window (window-hscroll window)))
          result)))

    (define-command (scroll-right . rest)
      "Scroll selected window display ARG columns right.
Default for ARG is window width minus 2.
Value is the total amount of leftward horizontal scrolling in
effect after the change.
If SET-MINIMUM is non-nil, the new scroll amount becomes the
lower bound for automatic scrolling, i.e. automatic scrolling
will not scroll a window to a column less than the value returned
by this function.  This happens in an interactive call."
      (interactive (list (current-prefix-arg)
                         (uarg->integer 1 (current-prefix-arg))))
      (let ((arg (if (pair? rest) (car rest) #f))
            (set-minimum (if (and (pair? rest) (pair? (cdr rest)))
                             (cadr rest)
                             #f)))
        (let* ((window (selected-window))
               (requested (cond ((not arg)
                                 (- (window-body-width window) 2))
                                (else (uarg->integer 1 arg))))
               (result (set-window-hscroll!
                        window
                        (- (window-hscroll window) requested))))
          (when set-minimum
            (set!%window-min-hscroll window (window-hscroll window)))
          result)))

    ;; The window keys, on the ones GNU Emacs binds them to.
    ;; GNU Emacs's `(define-key map "b" #'switch-to-buffer)' is in the
    ;; `ctl-x-map' it builds at `subr.el:1746'. This tree has no
    ;; `bindings.el' and binds a command's keys where the command is, as
    ;; the C-x 2/3/1 window keys just below are bound here.
    (define-key *default-keymap* (kbd "C-x b") switch-to-buffer)

    (define-key *default-keymap* (kbd "C-x 2")
      split-window-below)
    (define-key *default-keymap* (kbd "C-x 3")
      split-window-right)
    (define-key *default-keymap* (kbd "C-x 1")
      delete-other-windows)
    (define-key *default-keymap* (kbd "C-x 0")
      delete-window)
    (define-key *default-keymap* (kbd "C-x o")
      other-window)
    ;; `bindings.el' binds scroll-left and scroll-right here - the keys
    ;; for which GNU Emacs has the disabled-command guard this tree
    ;; cannot express yet.
    (define-key *default-keymap* (kbd "C-x <")
      scroll-left)
    (define-key *default-keymap* (kbd "C-x >")
      scroll-right)

    (define *temp-buffer-window-setup-hook* (make-parameter '()))
    (define *temp-buffer-window-show-hook* (make-parameter '()))
    ;; ^ GNU Emacs's `temp-buffer-window-setup-hook' and
    ;; `temp-buffer-window-show-hook' (window.el): "Normal hook run
    ;; before [after] setting up [showing] a temporary buffer" - the
    ;; first runs with the buffer current and empty, the second with its
    ;; window selected. Nothing hangs off either here yet; they are the
    ;; extension points `temp-buffer-window-setup' and
    ;; `temp-buffer-window-show' run in Emacs.

    (define-syntax with-selected-window
      ;; GNU Emacs's `with-selected-window': "Execute the forms in BODY
      ;; with WINDOW as the selected window." It selects WINDOW, which
      ;; Emacs does with a `norecord' argument so that a temporary
      ;; selection does not reorder the buffer list, and restores the
      ;; window that was selected however BODY leaves - which is the
      ;; `unwind-protect' in the C, a `dynamic-wind' here.
      ;;--------------------------------------------------------------
      ;;
      ;; **`'norecord` and the buffer restore are Emacs's**
      ;; (`subr.el:5262`): the selection and the restore both pass
      ;; NORECORD, and `save-current-buffer` puts back the buffer the
      ;; body may have changed. Without them a temporary selection - and
      ;; there are hundreds - would reorder the buffer list against
      ;; Emacs's own rule, which is what `select-window` now records.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((with-selected-window window body ...)
         (let ((saved-window (selected-window))
               (saved-buffer (current-buffer)))
           (dynamic-wind
             (lambda () (select-window window 'norecord))
             (lambda () body ...)
             (lambda ()
               (when (window-live-p saved-window)
                 (select-window saved-window 'norecord))
               (set-buffer saved-buffer)))))))

    (define (walk-windows fun . rest)
      ;; GNU Emacs's `walk-windows` (`window.el:2226`): "Cycle through
      ;; all live windows, calling FUN for each one."
      ;;
      ;; The first window walked is `window-list-1`'s first, which for an
      ;; ALL-FRAMES that names a frame is that frame's `frame-first-window`
      ;; - not the selected window. MINIBUF follows `window-list-1`'s
      ;; rule; starting from the minibuffer window forces MINIBUF, as in
      ;; Emacs.
      ;;--------------------------------------------------------------
      (let* ((minibuf (and (pair? rest) (car rest)))
             (all-frames (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (minibuf (if (window-minibuffer-p) #t minibuf)))
        (save-selected-window
          (for-each fun
                    (window-list-1 (and (framep all-frames)
                                        (frame-first-window all-frames))
                                   minibuf all-frames)))))

    (define-syntax save-selected-window
      ;; GNU Emacs's `save-selected-window' (window.el): "Execute BODY,
      ;; then select the previously selected window. The value returned
      ;; is the value of the last form in BODY."
      ;;
      ;; Emacs also saves and restores "the selected window in each
      ;; frame". `select-window` here does not switch frames - the
      ;; departure recorded at that function - so a selection made from
      ;; inside BODY never moves another frame's, and the selected window
      ;; is the whole of what needs putting back.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((save-selected-window body ...)
         (let ((saved-window (selected-window)))
           ;; **`save-current-buffer` is the C's own wrapper**, and it is
           ;; load-bearing: restoring the selected window runs
           ;; `select-window`, whose first act is
           ;; `Fset_buffer (w->contents)` - so without this the current
           ;; buffer would become the selected window's, not the buffer
           ;; the body was given (`window.el:70`: "This macro saves and
           ;; restores the current buffer, since otherwise its normal
           ;; operation could make a different buffer current").
           (save-current-buffer
            (lambda ()
              (dynamic-wind
                (lambda () #f)
                (lambda () body ...)
                (lambda ()
                  (when (window-live-p saved-window)
                    ;; NORECORD is Emacs's (`window.el:57`): "does not
                    ;; alter the buffer list ordering".
                    (select-window saved-window 'norecord))))))))))

    (define-syntax save-window-excursion
      ;; GNU Emacs's `save-window-excursion' (`subr.el:5304'):
      ;; "Execute BODY, then restore previous window configuration.
      ;; This macro saves the window configuration on the selected frame,
      ;; executes BODY, then calls `set-window-configuration' to restore
      ;; the saved window configuration.  The return value is the last
      ;; form in BODY.  The window configuration is also restored if BODY
      ;; exits nonlocally."
      ;;
      ;; **Placement departure**: Emacs has this in `subr.el`, but a
      ;; `subr.scm` macro cannot reach `current-window-configuration` -
      ;; `(schemacs window)` is above it - so the macro lives
      ;; beside the two functions it names, as `save-selected-window`
      ;; does. The C's `unwind-protect` is the tree's `dynamic-wind`.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((save-window-excursion body ...)
         (let ((wconfig (current-window-configuration)))
           (dynamic-wind
             (lambda () #f)
             (lambda () body ...)
             (lambda () (set-window-configuration wconfig)))))))

    (define (%quit-restore-nth list n)
      ;; `(nth N LIST)` with Emacs's nil answers: a parameter that is
      ;; absent is #f here, and `(car #f)` would raise where Elisp's
      ;; `(car nil)` answers nil. `quit-restore-window` reads a list
      ;; that may not be there at all.
      ;;--------------------------------------------------------------
      (let loop ((rest list) (i 0))
        (cond ((not (pair? rest)) #f)
              ((= i n) (car rest))
              (else (loop (cdr rest) (+ i 1))))))

    (define (window--delete . args)
      ;; GNU Emacs's `window--delete` (`window.el:5060'): "Delete WINDOW
      ;; if possible. Optional argument DEDICATED-ONLY non-nil means to
      ;; delete WINDOW only if it's dedicated to its buffer. Optional
      ;; argument KILL means the buffer shown in window will be killed.
      ;; Return non-nil if WINDOW gets deleted or its frame is
      ;; auto-hidden."
      ;;
      ;; **Not carried**: the `'tab` arm - this tree's `window-deletable-p`
      ;; never answers `'tab` - and `frame-auto-hide-function`, which is
      ;; not ported (no iconification). A frame is deleted when KILL is
      ;; true and otherwise left alone, which is what Emacs does when
      ;; `frame-auto-hide-function` holds no function.
      ;;--------------------------------------------------------------
      (let* ((window (window-normalize-window (window--opt args 0) #t))
             (dedicated-only (window--opt args 1))
             (kill (window--opt args 2)))
        (unless (and dedicated-only (not (window-dedicated-p window)))
          (let ((deletable (window-deletable-p window)))
            (cond
             ((eq? deletable 'tab) 'tab)
             ((eq? deletable 'frame)
              (let ((frame (window-frame window)))
                (when kill (delete-frame frame)))
              'frame)
             (deletable
              (delete-window window)
              #t)
             (else #f))))))

    (define (window--quit-restore-select-window window . args)
      ;; GNU Emacs's `window--quit-restore-select-window`
      ;; (`window.el:5369'): "Select WINDOW after having quit another
      ;; one. Do not select an inactive minibuffer window."
      ;;
      ;; `set-frame-selected-window` on the *selected* frame is
      ;; `Fselect_window` itself (`window.c:480'), so the point swap and
      ;; the buffer change happen; on another frame it records the
      ;; window and `select-frame` then runs the C's
      ;; `Fselect_window (f->selected_window, norecord)`.
      ;;--------------------------------------------------------------
      (let ((frame (window--opt args 0)))
        (when (and (window-live-p window)
                   (or (not (window-minibuffer-p window))
                       (minibuffer-window-active-p window)))
          ;; If WINDOW is not on the selected frame, don't switch to
          ;; another frame.
          (unless (and (eq? frame (selected-frame))
                       (not (eq? frame (window-frame window))))
            (set! frame (window-frame window))
            (if (eq? frame (selected-frame))
                (select-window window)
                (begin
                  (set!frame-selected-window frame window)
                  (select-frame frame)))))))

    (define (quit-restore-window window bury-or-kill)
      ;; GNU Emacs's `quit-restore-window' (`window.el:5383'): "Quit
      ;; WINDOW and deal with its buffer. According to information stored
      ;; in WINDOW's `quit-restore' and `quit-restore-prev' parameters
      ;; either (1) delete WINDOW and its frame, (2) delete WINDOW but
      ;; leave its frame alone, (3) restore the buffer previously shown in
      ;; WINDOW, or (4) make WINDOW display some other buffer."
      ;;
      ;; **This is what makes RET in `*Completions*` behave like Emacs.**
      ;; `display-buffer` records the window that was selected when it
      ;; showed the buffer - for the completion list, the minibuffer
      ;; window - and the second branch below deletes the completion
      ;; window and selects that one again. Without the parameter the
      ;; completion window was deleted by hand and the cursor was left in
      ;; whichever regular window the deletion happened to choose, which
      ;; is the departure Chris reported.
      ;;
      ;; Not carried, each with what it waits for: the `'tab` arm
      ;; (`window-deletable-p` never answers `'tab` here), the frame
      ;; auto-hide function (no iconification), and `window-side`
      ;; windows (nothing sets that parameter).
      ;;--------------------------------------------------------------
      (let* ((window (window-normalize-window window #t))
             (buffer (window-buffer window))
             (quit-restore (window-parameter window 'quit-restore))
             (quit-restore-prev (window-parameter window 'quit-restore-prev))
             (quit-restore-2 (%quit-restore-nth quit-restore 2))
             (quit-restore-prev-2 (%quit-restore-nth quit-restore-prev 2))
             (prev-buffer
              (let loop ((bufs (window-prev-buffers window)))
                (cond ((null? bufs) #f)
                      ((and (not (eq? (car (car bufs)) buffer))
                            (buffer-live-p (car (car bufs))))
                       (car (car bufs)))
                      (else (loop (cdr bufs))))))
             (dedicated (window-dedicated-p window))
             (frame (window-frame window))
             (quint #f)
             (reset-prev #f))
        (cond
         ;; First try to delete dedicated windows that are not side
         ;; windows.
         ((and dedicated (not (eq? dedicated 'side))
               (window--delete window #t
                               (if (memq bury-or-kill '(kill killing)) #t #f)))
          ;; If the previously selected window is still alive, select it.
          (window--quit-restore-select-window quit-restore-2 frame))
         ((and (not prev-buffer)
               (or (memq (%quit-restore-nth quit-restore 1) '(frame tab))
                   (and (eq? (%quit-restore-nth quit-restore 1) 'window)
                        ;; If the window has been created on an existing
                        ;; frame and ended up as the sole window on that
                        ;; frame, do not delete it (Bug#12764).
                        (not (eq? window (frame-root-window window)))))
               (eq? (%quit-restore-nth quit-restore 3) buffer)
               ;; Delete WINDOW if possible.
               (window--delete window #f (eq? bury-or-kill 'kill)))
          ;; If the previously selected window is still alive, select it.
          (window--quit-restore-select-window quit-restore-2 frame))
         ((and (or (and (*quit-restore-window-no-switch*) (not prev-buffer))
                   ;; Ignore first of the previous buffers if
                   ;; `quit-restore-window-no-switch` says so.
                   (and (eq? (*quit-restore-window-no-switch*) 'skip-first)
                        (not (pair? (cdr (window-prev-buffers window))))))
               ;; Delete WINDOW if possible.
               (window--delete window #f
                               (if (memq bury-or-kill '(kill killing)) #t #f)))
          ;; If the previously selected window is still alive, select it.
          (window--quit-restore-select-window quit-restore-2 frame))
         ((or (and (let ((c (%quit-restore-nth quit-restore-prev 1)))
                     (set! quint c)
                     (pair? c))
                   (buffer-live-p (car quint))
                   (eq? (%quit-restore-nth quit-restore-prev 3) buffer)
                   ;; Use selected window from quit-restore-prev.
                   (begin (set! quit-restore-2 quit-restore-prev-2) #t)
                   ;; We want to reset quit-restore-prev only.
                   (begin (set! reset-prev #t) #t))
              (and (let ((c (%quit-restore-nth quit-restore 1)))
                     (set! quint c)
                     (pair? c))
                   (buffer-live-p (car quint))
                   (eq? (%quit-restore-nth quit-restore 3) buffer)))
          ;; Show another buffer stored in quit-restore(-prev) parameter.
          (when (and (integer? (%quit-restore-nth quint 3))
                     ;; Make sure the actual combination type of WINDOW
                     ;; matches the one stored in the new fifth subslot of
                     ;; the second slot of the `quit-restore-prev` or
                     ;; `quit-restore` parameter. Otherwise we might end
                     ;; up with a window unexpectedly resizing in the
                     ;; wrong direction (Rahguzar's scenario for
                     ;; Bug#81614).
                     (eq? (%quit-restore-nth quint 4) (window-combined-p window))
                     (if (window-combined-p window)
                         (/= (%quit-restore-nth quint 3)
                             (window-total-height window))
                         (/= (%quit-restore-nth quint 3)
                             (window-total-width window))))
            ;; Try to resize WINDOW to its old height but don't signal
            ;; an error.
            (guard (e (else #f))
              (window-resize
               window
               (- (%quit-restore-nth quint 3)
                  (if (window-combined-p window)
                      (window-total-height window)
                      (window-total-width window)))
               (window-combined-p window #t))))
          (set-window-dedicated-p window #f)
          ;; Restore WINDOW's previous buffer, start and point position.
          (set-window-buffer-start-and-point
           window (%quit-restore-nth quint 0)
           (%quit-restore-nth quint 1) (%quit-restore-nth quint 2))
          ;; Restore the `side` dedicated flag as well.
          (when (eq? dedicated 'side)
            (set-window-dedicated-p window 'side))
          ;; Deal with the buffer we just removed from WINDOW.
          (let ((entry (and (eq? bury-or-kill 'append)
                            (assq buffer (window-prev-buffers window)))))
            (when (memq bury-or-kill '(bury burying kill killing))
              ;; Remove buffer from WINDOW's previous and next buffers.
              (unrecord-window-buffer window buffer))
            (when entry
              ;; Append old buffer's entry to list of WINDOW's previous
              ;; buffers so it's less likely to get switched to soon but
              ;; `display-buffer-in-previous-window` can nevertheless
              ;; find it.
              (set-window-prev-buffers
               window (append (window-prev-buffers window) (list entry)))))
          ;; Reset the quit-restore(-prev) parameter.
          (set-window-parameter window 'quit-restore-prev #f)
          (unless reset-prev
            ;; If quit-restore-prev was not used, reset the quit-restore
            ;; parameter
            (set-window-parameter window 'quit-restore #f))
          ;; If WINDOW is the selected window and the previously selected
          ;; window is still alive, try to select that window. But do
          ;; that only if WINDOW is either the selected window or we are
          ;; neither "burying" nor "killing".
          (unless (and (not (eq? window (selected-window)))
                       (memq bury-or-kill '(killing burying)))
            (window--quit-restore-select-window quit-restore-2)))
         (else
          ;; Show some other buffer in WINDOW and leave the
          ;; quit-restore(-prev) parameters alone (Juri's idea).
          ;; Make sure that WINDOW is no more dedicated.
          (set-window-dedicated-p window #f)
          ;; Try to switch to a previous buffer. Delete the window only
          ;; if that is not possible (Bug#48367).
          (if (switch-to-prev-buffer window bury-or-kill)
              (when (eq? dedicated 'side)
                (set-window-dedicated-p window 'side))
              (window--delete window #f
                              (if (memq bury-or-kill '(kill killing)) #t #f)))))
        ;; Deal with the buffer.
        (cond
         ((not (buffer-live-p buffer)) #f)
         ((eq? bury-or-kill 'kill) (%kill-buffer buffer))
         ((eq? bury-or-kill 'bury) (bury-buffer buffer)))
        #f))

    ;; `display-buffer-below-selected` is a real action function now,
    ;; defined with the rest of the protocol above; it used to be a data
    ;; list this library recognised by name.

    (define (temp-buffer-window-setup buffer-or-name)
      ;; GNU Emacs's `temp-buffer-window-setup' (window.el:3287): "Set
      ;; up temporary buffer specified by BUFFER-OR-NAME. Return the
      ;; buffer." The buffer is emptied and given a plain state - no
      ;; file, no local variables, not read-only - so that a caller can
      ;; print into it and show it.
      ;;
      ;; Two of the C's steps have nothing to do here and are named:
      ;; `delete-all-overlays' (there is no such function in this tree;
      ;; the overlays a `*Completions*' or `*Marked Files*' buffer would
      ;; carry are not made), and `inhibit-modification-hooks' (there are
      ;; no modification hooks to inhibit).
      ;;--------------------------------------------------------------
      (let ((old-dir (default-directory))
            (buffer (get-buffer-create buffer-or-name)))
        (with-current-buffer buffer
          (kill-all-local-variables)
          (set!buffer-default-directory buffer old-dir)
          (set!buffer-read-only buffer #f)
          (set!buffer-file-name buffer #f)
          (parameterize ((*inhibit-read-only* #t))
            (erase-buffer)
            (run-hooks *temp-buffer-window-setup-hook*)))
        buffer))

    (define (temp-buffer-window-show buffer . args)
      ;; GNU Emacs's `temp-buffer-window-show' (window.el:3303): "Show
      ;; temporary buffer BUFFER in a window. Return the window showing
      ;; BUFFER. Pass ACTION as action argument to `display-buffer'."
      ;;
      ;; The `window-combination-limit' binding around the call is about
      ;; which window gives up the space when the buffer is shown;
      ;; nothing here models that. `temp-buffer-resize-mode' is off by
      ;; default, so its `resize-temp-buffer-window' (and so
      ;; `fit-window-to-buffer') does not run, and `minibuffer-scroll-window'
      ;; is a variable this tree has not needed yet.
      ;;--------------------------------------------------------------
      (let ((action (if (pair? args) (car args) #f)))
        (with-current-buffer buffer
          (set-buffer-modified-p #f)
          (set!buffer-read-only buffer #t)
          (goto-char (point-min))
          (let ((window (display-buffer buffer action)))
            (when window
              (set-window-hscroll! window 0)
              (with-selected-window window
                (run-hooks *temp-buffer-window-show-hook*)))
            window))))

    (define-syntax with-current-buffer-window
      ;; GNU Emacs's `with-current-buffer-window': "Evaluate BODY with a
      ;; buffer BUFFER-OR-NAME current and show that buffer." The value
      ;; is the last form of BODY, passed to QUIT-FUNCTION together with
      ;; the window when there is one - which is how `dired-mark-pop-up'
      ;; gets its confirmation to run with the window selected and to
      ;; take the window down again afterwards.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((with-current-buffer-window buffer-or-name action quit-function
                                     body ...)
         (let* ((window #f)
                (value #f)
                (buffer (temp-buffer-window-setup buffer-or-name)))
           (with-current-buffer buffer
             (set! value (let () body ...))
             (set! window (temp-buffer-window-show buffer action)))
           (if (procedure? quit-function)
               (quit-function window value)
               value)))))


        ;;------------------------------------------------------------------
    ;; Window sizes - `window.el`'s half
    ;;
    ;; The tree's algebra is `frame.scm`'s (it is `window.c`'s); the
    ;; arithmetic that decides *whether* a window may change size, and
    ;; the state format that records and restores a layout, are
    ;; `window.el`'s and are here. They are here rather than in
    ;; `frame.scm` for one reason: they read `window-size-fixed` from the
    ;; buffer a window shows, and `buffer.scm` is above `frame.scm`.
    ;;
    ;; **Sizes are canonical units** - rows and columns - until the C's
    ;; own pixel arithmetic needs pixels, where the code multiplies by
    ;; `frame-char-size` exactly as the C divides by it. On a terminal
    ;; the two are the same numbers.
    ;;------------------------------------------------------------------

    (define window-safe-min-height 1)
    (define window-safe-min-width 2)
    ;; ^ Emacs 31's `defcustom`s and their defaults: the absolute minimum
    ;; a window may be in any circumstances (`window.el:437').
    ;;
    ;; `*window-resize-pixelwise*' is `window.c`'s own DEFVAR_BOOL
    ;; (`:9575') and lives with the other window variables below, not
    ;; as a second binding here.
    ;;
    ;; `window-combination-resize` (`:245`) *is* `let`-bound - by
    ;; `delete-window` (`:4372`), around the resize engine - so it is a
    ;; parameter, and `*...*` because that is what a dynamically bound
    ;; name looks like here.
    (define-custom *window-combination-resize* #f
      "If t, resize window combinations proportionally.\nIf this variable is nil, splitting a window gets the entire screen space\nfor displaying the new window from the window to split.  Deleting and\nresizing a window preferably resizes one adjacent window only.\n\nIf this variable is t, splitting a window tries to get the space\nproportionally from all windows in the same combination.  This means\nthat one can also split a window that is otherwise too small or of fixed\nsize.  Resizing and deleting a window then proportionally resizes all\nwindows in the same combination.\n\nOther values are reserved for future use.\n\nA specific split operation may ignore the value of this variable if it\nis affected by a non-nil value of ‘window-combination-limit’.  If you\nwant to use a sequence of ‘split-window’ calls to produce a specific,\npredefined layout of windows on a frame, bind this variable temporarily\nto nil."
      :type 'boolean
      :group 'windows
      :version "24.1")
    ;; ^ "If non-nil, `split-window' will try to resize the sibling
    ;; windows of the window it splits to preserve their sizes. If nil,
    ;; it will try to preserve their normal sizes." The parameter exists
    ;; for the same reason `delete-window` binds it: the resize engine
    ;; reads it several frames down.
    ;;
    ;; `window-combination-limit` is `window.c`'s DEFVAR_LISP
    ;; (`:9512`), default `window-size`, and `window--state-put-1` binds
    ;; it (`window.el:6554`), so it is a parameter too.
    (define-custom *window-combination-limit* 'window-size
      "If non-nil, splitting a window makes a new parent window.\nThe following values are recognized:\n\nnil means splitting a window will create a new parent window only if the\n    window has no parent window or the window shall become part of a\n    combination orthogonal to the one it is part of.\n\n‘window-size’ means that splitting a window for displaying a buffer\n    makes a new parent window provided ‘display-buffer’ is supposed to\n    explicitly set the window’s size due to the presence of a\n    ‘window-height’ or ‘window-width’ entry in the alist used by\n    ‘display-buffer’.  Otherwise, this value is handled like nil.\n\n‘temp-buffer-resize’ means that splitting a window for displaying a\n    temporary buffer via ‘with-temp-buffer-window’ makes a new parent\n    window only if ‘temp-buffer-resize-mode’ is enabled.  Otherwise,\n    this value is handled like nil.\n\n‘temp-buffer’ means that splitting a window for displaying a temporary\n    buffer via ‘with-temp-buffer-window’ always makes a new parent\n    window.  Otherwise, this value is handled like nil.\n\n‘display-buffer’ means that splitting a window for displaying a buffer\n    always makes a new parent window.  Since temporary buffers are\n    displayed by the function ‘display-buffer’, this value is stronger\n    than ‘temp-buffer’.  Splitting a window for other purpose makes a\n    new parent window only if needed.\n\nt means that splitting a window always creates a new parent window.  If\n    all splits behave this way, each frame’s window tree is a binary\n    tree and every window but the frame’s root window has exactly one\n    sibling.\n\nThe default value is ‘window-size’.  Other values are reserved for\nfuture use."
      :type '(choice (const :tag "Never" :value #f) (const :tag "If requested via buffer display alist" :value window-size) (const :tag "With Temp Buffer Resize mode" :value temp-buffer-resize) (const :tag "For temporary buffers" :value temp-buffer) (const :tag "For buffer display" :value display-buffer) (other :tag "Always" :value #t))
      :group 'windows
      :version "26.1")
    ;; ^ "If non-nil, `split-window' makes a new parent window. If the
    ;; value is t, a combination is always created... If it is
    ;; `window-size', a new combination is created if the resulting size
    ;; of the parent window would be too small... A value of nil means
    ;; always reuse the parent window." Only `t` changes what
    ;; `split-window` does here: the C tests `EQ (... Qt)` and treats
    ;; everything else - nil and `window-size` alike - as "reuse the
    ;; parent when the direction allows it".

    ;; `window-size-fixed` is a `defvar-local` (`window.el:1517`) and has
    ;; no definition here: this tree's buffer-local values are a
    ;; per-buffer table keyed by symbol, so a buffer that never set it
    ;; reads the default `nil` - which is what the one consult in
    ;; `window--size-fixed-1` asks the table for.

    (define (window--opt args i)
      ;; The Ith element of an optional-argument list, or #f. The tree's
      ;; spelling of `&optional` where a `case-lambda` cannot express it.
      ;;--------------------------------------------------------------
      (let loop ((rest args) (n i))
        (cond ((null? rest) #f)
              ((= n 0) (car rest))
              (else (loop (cdr rest) (- n 1))))))

    (define (window-normalize-window window . args)
      ;; GNU Emacs's `window-normalize-window` (`window.el:379`): "If
      ;; WINDOW is nil, return the selected window. Otherwise, if WINDOW
      ;; is a live or an internal window, return WINDOW; if LIVE-ONLY is
      ;; non-nil, return WINDOW for a live window only."
      ;;--------------------------------------------------------------
      (let ((live-only (window--opt args 0)))
        (cond
         ((not window) (selected-window))
         (live-only
          (if (window-live-p window)
              window
              (error "~a is not a live window" window)))
         ((or (window-live-p window) (window-internal? window)) window)
         (else (error "~a is not a valid window" window)))))

    (define-custom kill-buffer-quit-windows #f
      "Non-nil means killing buffers shall quit windows.
If this is nil, killing a buffer may only delete windows dedicated to
that buffer.  Otherwise, `kill-buffer' has `quit-restore-window' deal
with any window showing the buffer to be killed.  That function may
delete such a window even if it's not dedicated to its buffer.  Also,
`delete-windows-on' will use `quit-restore-window' as fallback when a
window cannot be deleted otherwise."
      :type 'boolean
      :version "31.1"
      :group 'windows)

    (define (window-normalize-buffer buffer-or-name)
      ;; GNU Emacs's `window-normalize-buffer` (`window.el:343`):
      ;; "Return buffer specified by BUFFER-OR-NAME."
      ;;--------------------------------------------------------------
      (let ((buffer
             (cond
              ((not buffer-or-name) (current-buffer))
              ((bufferp buffer-or-name) buffer-or-name)
              ((string? buffer-or-name) (get-buffer buffer-or-name))
              (else (error "No such buffer ~a" buffer-or-name)))))
        (if (buffer-live-p buffer)
            buffer
            (error "No such live buffer ~a" buffer-or-name))))

    (define-command (delete-windows-on . rest)
      "Delete all windows showing BUFFER-OR-NAME.
BUFFER-OR-NAME may be a buffer or the name of an existing buffer
and defaults to the current buffer."
      (interactive '())
      ;; The interactive spec prompts with `read-buffer` and a
      ;; `get-buffer-window` predicate; the prompt machinery is
      ;; minibuffer.scm's and this library is below it, so the spec is
      ;; the empty one and the command is the programmatic call (a
      ;; named departure - it is M-x only in Emacs too, where the
      ;; prompt is the whole of its interactive behaviour).
      (let ((buffer-or-name (and (pair? rest) (car rest)))
            (frame (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (let ((buffer (window-normalize-buffer buffer-or-name))
              ;; Handle the "inverted" meaning of the FRAME argument wrt
              ;; other `window-list-1` based functions.
              (frames (cond ((not frame) #t)
                            ((eq? frame #t) #f)
                            (else frame))))
          (for-each
           (lambda (window)
             (if (eq? (window-buffer window) buffer)
                 ;; Don't run 'window-deletable-functions'.
                 (let ((deletable (window-deletable-p window #t))
                       (dedicated (window-dedicated-p window)))
                   (cond
                    ((and (eq? deletable 'frame) dedicated)
                     ;; Delete frame if and only if window is dedicated.
                     (delete-frame (window-frame window)))
                    ((eq? deletable #t)
                     ;; Delete window.
                     (delete-window window))
                    ((kill-buffer-quit-windows)
                     (quit-restore-window window 'bury)
                     (when (window-live-p window)
                       ;; Unrecord BUFFER in this window.
                       (unrecord-window-buffer window buffer #t)))
                    (else
                     ;; In window switch to previous buffer.
                     (set-window-dedicated-p window #f)
                     (switch-to-prev-buffer window 'bury)
                     ;; Restore the dedicated 'side' flag.
                     (when (eq? dedicated 'side)
                       (set-window-dedicated-p window 'side))
                     (when (window-live-p window)
                       ;; Unrecord BUFFER in this window.
                       (unrecord-window-buffer window buffer #t)))))
                 ;; If a window doesn't show BUFFER, unrecord BUFFER in it.
                 (unrecord-window-buffer window buffer #t)))
           (window-list-1 #f 'nomini frames)))))

    (define (window-normalize-frame . args)
      ;; GNU Emacs's `window-normalize-frame` (`frame.el`): "Return the
      ;; frame of FRAME. FRAME must be a live frame or a valid window;
      ;; nil stands for the selected frame."
      ;;
      ;; **Placement departure**: the function is `frame.el`'s and it
      ;; needs `window-normalize-window`, which is this library's -
      ;; `frame.scm` is below this one and cannot call upward.
      ;;--------------------------------------------------------------
      (let ((thing (window--opt args 0)))
        (cond ((not thing) (selected-frame))
              ((frame-type? thing) thing)
              (else (window-frame (window-normalize-window thing))))))

    (define (window--sanitize-margin margin left right)
      ;; GNU Emacs's `window--sanitize-margin` (`window.el:10071`):
      ;; "Return MARGIN if it's a number between LEFT and RIGHT. Return
      ;; 0 otherwise."
      ;;
      ;; **Placement departure**: `window.el` puts it beside
      ;; `fit-frame-to-buffer`, which this tree keeps in `xdisp.scm`
      ;; (measuring text needs the face layer, and `window.scm` is below
      ;; it). The arithmetic belongs here; `xdisp.scm` imports it.
      ;;--------------------------------------------------------------
      (if (and (number? margin)
               (<= left (- right margin)) (<= margin right))
          margin
          0))

    (define (window-valid-p thing)
      ;; GNU Emacs's `window-valid-p` (`window.c`): "Return t if OBJECT
      ;; is a valid window." A valid window is either a live window or an
      ;; internal window; a deleted one is neither.
      ;;--------------------------------------------------------------
      (and (window-type? thing)
           (or (window-live-p thing) (window-internal? thing))
           #t))

    (define *window-resize-pixelwise* (make-parameter #f))
    ;; ^ GNU Emacs's `*window-resize-pixelwise*` (`window.c:9575`): "Non-nil
    ;; means resize windows pixelwise." A *parameter*, by the tree's
    ;; convention for a variable the ported Elisp `let`-binds:
    ;; `transient--fit-window-to-buffer` binds it around a fit, so a
    ;; plain variable cannot carry the value (the `fringe-mode`
    ;; precedent applies only to names; a plain `let` of a parameter's
    ;; name is no binding at all).

    (define (frame-char-size window-or-frame . args)
      ;; GNU Emacs's `frame-char-size` (`window.el:405`): the frame's
      ;; character height, or its width when HORIZONTAL.
      ;;--------------------------------------------------------------
      (let* ((horizontal (window--opt args 0))
             (frame (cond ((window-valid-p window-or-frame)
                           (window-frame window-or-frame))
                          ((frame-type? window-or-frame) window-or-frame)
                          (else (selected-frame)))))
        (if horizontal (frame-char-width frame) (frame-char-height frame))))

    (define (window-safe-min-pixel-height . args)
      ;; GNU Emacs's `window-safe-min-pixel-height` (`window.el:446`).
      ;;--------------------------------------------------------------
      (* window-safe-min-height
         (frame-char-size (window-normalize-window (window--opt args 0)))))

    (define (window-min-pixel-height . args)
      ;; GNU Emacs's `window-min-pixel-height` (`window.el:467`).
      ;;--------------------------------------------------------------
      (let ((window (window--opt args 0)))
        (* (max (if (window-minibuffer-p window) 1 (window-min-height))
                window-safe-min-height)
           (frame-char-size window))))

    (define (window-safe-min-pixel-width . args)
      ;; GNU Emacs's `window-safe-min-pixel-width` (`window.el:478`).
      ;;--------------------------------------------------------------
      (* window-safe-min-width
         (frame-char-size (window-normalize-window (window--opt args 0)) #t)))

    (define (window-min-pixel-width . args)
      ;; GNU Emacs's `window-min-pixel-width` (`window.el:499`).
      ;;--------------------------------------------------------------
      (let ((window (window--opt args 0)))
        (* (max (window-min-width) window-safe-min-width)
           (frame-char-size window #t))))

    (define (window-safe-min-size . args)
      ;; GNU Emacs's `window-safe-min-size` (`window.el:1587`).
      ;;--------------------------------------------------------------
      (let ((window (window-normalize-window (window--opt args 0)))
            (horizontal (window--opt args 1))
            (pixelwise (window--opt args 2)))
        (if pixelwise
            (if horizontal
                (* window-safe-min-width (frame-char-width (window-frame window)))
                (* window-safe-min-height (frame-char-height (window-frame window))))
            (if horizontal window-safe-min-width window-safe-min-height))))

    (define (window-min-size . args)
      ;; GNU Emacs's `window-min-size` (`window.el:1605`): "Return the
      ;; minimum size of WINDOW."
      ;;--------------------------------------------------------------
      (window--min-size-1 (window-normalize-window (window--opt args 0))
                          (window--opt args 1)
                          (window--opt args 2)
                          (window--opt args 3)))

    (define (window--min-size-ignore-p window ignore)
      ;; GNU Emacs's `window--min-size-ignore-p` (`window.el:1615`).
      ;;--------------------------------------------------------------
      (if (window-valid-p ignore)
          (eq? window ignore)
          (not (memq ignore '(#f preserved)))))

    (define (window--min-size-1 window horizontal ignore pixelwise)
      ;; GNU Emacs's `window--min-size-1` (`window.el:1621`).
      ;;
      ;; The C's vertical branch adds pixel heights; this tree's
      ;; `window-*-height` queries answer rows, so the sum is taken in
      ;; rows and multiplied by the character height once.
      ;;--------------------------------------------------------------
      (let ((sub (window-child window)))
        (if sub
            (let ((value 0))
              (if (window-combined-p sub horizontal)
                  ;; "The minimum size of an iso-combination is the sum
                  ;; of the minimum sizes of its child windows."
                  (let loop ((sub sub))
                    (when sub
                      (set! value (+ value (window--min-size-1 sub horizontal ignore pixelwise)))
                      (loop (window-next-sibling sub))))
                  ;; "The minimum size of an ortho-combination is the
                  ;; maximum of the minimum sizes of its child windows."
                  (let loop ((sub sub))
                    (when sub
                      (set! value (max value (window--min-size-1 sub horizontal ignore pixelwise)))
                      (loop (window-next-sibling sub)))))
              value)
            (let ((buffer (window-buffer window)))
              (cond
               ((not buffer) 0)
               ((window-size-fixed-p window horizontal ignore)
                ;; "The minimum size of a fixed size window is its size."
                (window-size window horizontal pixelwise))
               ((eq? ignore 'safe)
                ;; "If IGNORE equals `safe' return the safe value."
                (window-safe-min-size window horizontal pixelwise))
               (horizontal
                (let* ((char-size (frame-char-size window #t))
                       (fringes (window-fringes window))
                       (margins (window-margins window))
                       (min-margins (window-parameter window 'min-margins))
                       (left-min-margin (and min-margins
                                             (number? (car min-margins))
                                             (car min-margins)))
                       (right-min-margin (and min-margins
                                              (number? (cdr min-margins))
                                              (cdr min-margins)))
                       (pixel-width
                        (+ (window-safe-min-size window #t #t)
                           (* (or left-min-margin (car margins) 0) char-size)
                           (* (or right-min-margin (cdr margins) 0) char-size)
                           (car fringes) (cadr fringes)
                           (window-scroll-bar-width window)
                           (window-right-divider-width window))))
                  (if pixelwise
                      (max (if (*window-resize-pixelwise*)
                               pixel-width
                               (* (ceiling (/ pixel-width char-size)) char-size))
                           (if (window--min-size-ignore-p window ignore)
                               0
                               (window-min-pixel-width window)))
                      (max (ceiling (/ pixel-width char-size))
                           (if (window--min-size-ignore-p window ignore)
                               0
                               (window-min-width))))))
               (else
                (let* ((char-size (frame-char-size window))
                       (rows (+ (window-safe-min-size window)
                                (window-tab-line-height window)
                                (window-header-line-height window)
                                (window-scroll-bar-height window)
                                (window-mode-line-height window)
                                (window-bottom-divider-width window)))
                       (pixel-height (* rows char-size)))
                  (if pixelwise
                      (max (if (*window-resize-pixelwise*)
                               pixel-height
                               (* (ceiling (/ pixel-height char-size)) char-size))
                           (if (window--min-size-ignore-p window ignore)
                               0
                               (window-min-pixel-height window)))
                      (max (ceiling (/ pixel-height char-size))
                           (if (window--min-size-ignore-p window ignore)
                               0
                               (window-min-height)))))))))))

    (define (window-sizable window delta . args)
      ;; GNU Emacs's `window-sizable` (`window.el:1718`).
      ;;--------------------------------------------------------------
      (let ((horizontal (window--opt args 0))
            (ignore (window--opt args 1))
            (pixelwise (window--opt args 2)))
        (set! window (window-normalize-window window))
        (cond
         ((< delta 0)
          (let ((min-size (window-min-size window horizontal ignore pixelwise))
                (size (window-size window horizontal pixelwise)))
            (if (<= size min-size)
                0
                (max (- min-size size) delta))))
         ((> delta 0)
          (if (window-size-fixed-p window horizontal ignore) 0 delta))
         (else 0))))

    (define (window-sizable-p window delta . args)
      ;; GNU Emacs's `window-sizable-p` (`window.el:1756`).
      ;;--------------------------------------------------------------
      (set! window (window-normalize-window window))
      (if (> delta 0)
          (>= (window-sizable window delta (window--opt args 0)
                              (window--opt args 1) (window--opt args 2))
              delta)
          (<= (window-sizable window delta (window--opt args 0)
                              (window--opt args 1) (window--opt args 2))
              delta)))

    (define (%window-parameter-ref parameter n)
      ;; `(nth N PARAMETER)' for a window parameter that may be absent -
      ;; Emacs's `(nth 1 parameter)' on nil answers nil.
      ;;--------------------------------------------------------------
      (let loop ((p parameter) (k n))
        (cond ((not (pair? p)) #f)
              ((= k 0) (car p))
              (else (loop (cdr p) (- k 1))))))

    (define (window-preserve-size . args)
      ;; GNU Emacs's `window-preserve-size' (`window.el:1538'):
      ;; "Preserve height of specified WINDOW's body. ... PRESERVE t
      ;; means to preserve the current height/width ... PRESERVE nil
      ;; means to stop preserving ..."
      ;;
      ;; The restraint is the `window-preserved-size' window parameter,
      ;; a list of the buffer it was taken in and the two sizes.
      ;;--------------------------------------------------------------
      (let* ((window (window-normalize-window (window--opt args 0) #t))
             (horizontal (window--opt args 1))
             (preserve (window--opt args 2))
             (parameter (window-parameter window 'window-preserved-size))
             (get (lambda (n) (%window-parameter-ref parameter n)))
             ;; `(window-body-width window t)' is `window-body-size'
             ;; asked pixelwise - the same relation Emacs's two
             ;; definitions have, and this tree's pixel is a cell times
             ;; the frame's character size.
             (size (and preserve (window-body-size window horizontal #t)))
             (width (if horizontal size (get 1)))
             (height (if horizontal (get 2) size)))
        (set-window-parameter
         window 'window-preserved-size
         (list (window-buffer window) width height))))

    (define (window-preserved-size . args)
      ;; GNU Emacs's `window-preserved-size` (`window.el:1545`).
      ;;--------------------------------------------------------------
      (let ((window (window-normalize-window (window--opt args 0) #t))
            (horizontal (window--opt args 1)))
        (let ((parameter (window-parameter window 'window-preserved-size)))
          ;; An `if` and not a `when`: a `when` whose test fails answers
          ;; the *unspecified* value, which is true, and the one caller
          ;; reads this in an `or`.
          (if (and (pair? parameter) (eq? (car parameter) (window-buffer window)))
              (list-ref parameter (if horizontal 1 2))
              #f))))

    (define (window--preserve-size window horizontal)
      ;; GNU Emacs's `window--preserve-size` (`window.el:1556`).
      ;;--------------------------------------------------------------
      (let ((size (window-preserved-size window horizontal)))
        (and (number? size)
             (= size (window-body-size window horizontal #t))
             #t)))

    (define (window-body-size . args)
      ;; GNU Emacs's `window-body-size` (`window.el:2120`).
      ;;--------------------------------------------------------------
      (let ((window (window--opt args 0))
            (horizontal (window--opt args 1))
            (pixelwise (window--opt args 2)))
        (if horizontal
            (if pixelwise
                (* (window-body-width window) (frame-char-width (window-frame window)))
                (window-body-width window))
            (if pixelwise
                (* (window-body-height window) (frame-char-height (window-frame window)))
                (window-body-height window)))))

    (define (window--size-fixed-1 window horizontal ignore)
      ;; GNU Emacs's `window--size-fixed-1` (`window.el:1766`).
      ;;--------------------------------------------------------------
      (let ((sub (window-child window)))
        (if sub
            (if (window-combined-p sub horizontal)
                ;; "An iso-combination is fixed size if all its child
                ;; windows are fixed-size."
                (let loop ((sub sub))
                  (cond ((not sub) #t)
                        ((not (window--size-fixed-1 sub horizontal ignore)) #f)
                        (else (loop (window-next-sibling sub)))))
                ;; "An ortho-combination is fixed-size if at least one of
                ;; its child windows is fixed-size."
                (let loop ((sub sub))
                  (cond ((not sub) #f)
                        ((window--size-fixed-1 sub horizontal ignore) #t)
                        (else (loop (window-next-sibling sub))))))
            ;; "WINDOW is a live window."
            (let ((fixed (and (window-buffer window)
                              (buffer-local-value (window-buffer window)
                                                  'window-size-fixed #f))))
              (and (or (not (window-valid-p ignore)) (not (eq? window ignore)))
                   (or (and (not (eq? ignore 'preserved))
                            (window--preserve-size window horizontal))
                       (if horizontal
                           (and (memq fixed '(width t)) #t)
                           (and (memq fixed '(height t)) #t))))))))

    (define (window-size-fixed-p . args)
      ;; GNU Emacs's `window-size-fixed-p` (`window.el:1804`).
      ;;--------------------------------------------------------------
      (let ((window (window-normalize-window (window--opt args 0)))
            (horizontal (window--opt args 1))
            (ignore (window--opt args 2)))
        (if (or (window-valid-p ignore) (memq ignore '(#f preserved)))
            (window--size-fixed-1 window horizontal ignore)
            #f)))

    (define (window--min-delta-1 window delta horizontal ignore trail noup pixelwise)
      ;; GNU Emacs's `window--min-delta-1` (`window.el:1814`).
      ;;--------------------------------------------------------------
      (if (not (window-parent window))
          ;; "If we can't go up, return zero."
          0
          (let* ((parent (window-parent window))
                 (sub (window-child parent)))
            (let ((done
                   (if (window-combined-p sub horizontal)
                       ;; "In an iso-combination throw DELTA if we find at
                       ;; least one child window and that window is either
                       ;; not fixed-size or we can ignore fixed-sizeness."
                       (let ((skip (eq? trail 'after)))
                         (let loop ((sub sub))
                           (cond
                            ((not sub) #f)
                            ((eq? sub window)
                             (set! skip (eq? trail 'before))
                             (loop (window-next-sibling sub)))
                            (skip (loop (window-next-sibling sub)))
                            ((window-size-fixed-p sub horizontal ignore)
                             (loop (window-next-sibling sub)))
                            (else 'done))))
                       ;; "In an ortho-combination set DELTA to the minimum
                       ;; value by which other child windows can shrink."
                       (let loop ((sub sub))
                         (cond
                          ((not sub) #f)
                          (else
                           (unless (eq? sub window)
                             (set! delta
                                   (min delta
                                        (max (- (window-size sub horizontal pixelwise 'ceiling)
                                                (window-min-size sub horizontal ignore pixelwise))
                                             0))))
                           (loop (window-next-sibling sub))))))))
              (cond ((eq? done 'done) delta)
                    (noup delta)
                    (else (window--min-delta-1 parent delta horizontal ignore
                                               trail #f pixelwise)))))))

    (define (window-min-delta . args)
      ;; GNU Emacs's `window-min-delta` (`window.el:1857`).
      ;;--------------------------------------------------------------
      (let* ((window (window-normalize-window (window--opt args 0)))
             (horizontal (window--opt args 1))
             (ignore (window--opt args 2))
             (trail (window--opt args 3))
             (noup (window--opt args 4))
             (nodown (window--opt args 5))
             (pixelwise (window--opt args 6))
             (size (window-size window horizontal pixelwise 'floor))
             (minimum (window-min-size window horizontal ignore pixelwise)))
        (cond
         (nodown
          ;; "If NODOWN is t, try to recover the entire size of WINDOW."
          (window--min-delta-1 window size horizontal ignore trail noup pixelwise))
         ((<= size minimum)
          ;; "If NODOWN is nil and WINDOW's size is already at its
          ;; minimum, there's nothing to recover."
          0)
         (else
          (window--min-delta-1 window (- size minimum) horizontal ignore
                               trail noup pixelwise)))))

    (define (window--max-delta-1 window delta horizontal ignore trail noup pixelwise)
      ;; GNU Emacs's `window--max-delta-1` (`window.el:1914`).
      ;;--------------------------------------------------------------
      (if (not (window-parent window))
          ;; "Can't go up. Return DELTA."
          delta
          (let* ((parent (window-parent window))
                 (sub (window-child parent))
                 (fixed #f))
            (if (window-combined-p sub horizontal)
                ;; "For an iso-combination calculate how much we can get
                ;; from other child windows."
                (let ((skip (eq? trail 'after)))
                  (let loop ((sub sub))
                    (when sub
                      (cond
                       ((eq? sub window) (set! skip (eq? trail 'before)))
                       (skip #f)
                       (else
                        (set! delta
                              (+ delta
                                 (max (- (window-size sub horizontal pixelwise 'floor)
                                         (window-min-size sub horizontal ignore pixelwise))
                                      0)))))
                      (loop (window-next-sibling sub)))))
                ;; "For an ortho-combination throw DELTA when at least one
                ;; child window is fixed-size." The throw's value is DELTA
                ;; either way, so a fixed sibling and NOUP mean the same
                ;; thing: stop here.
                (let loop ((sub sub))
                  (when sub
                    (when (and (not (eq? sub window))
                               (window-size-fixed-p sub horizontal ignore))
                      (set! fixed #t))
                    (loop (window-next-sibling sub)))))
            (if (or fixed noup)
                ;; "When NOUP is nil, DELTA is all we can get."
                delta
                ;; "Else try with parent of WINDOW, passing the DELTA we
                ;; recovered so far."
                (window--max-delta-1 parent delta horizontal ignore trail #f pixelwise)))))

    (define (window-max-delta . args)
      ;; GNU Emacs's `window-max-delta` (`window.el:1953`).
      ;;--------------------------------------------------------------
      (let ((window (window-normalize-window (window--opt args 0)))
            (horizontal (window--opt args 1))
            (ignore (window--opt args 2))
            (trail (window--opt args 3))
            (noup (window--opt args 4))
            (nodown (window--opt args 5))
            (pixelwise (window--opt args 6)))
        (if (and (not nodown) (window-size-fixed-p window horizontal ignore))
            ;; "With IGNORE and NODOWN nil return zero if WINDOW has fixed
            ;; size."
            0
            (window--max-delta-1 window 0 horizontal ignore trail noup pixelwise))))

    (define (window--resizable window delta . args)
      ;; GNU Emacs's `window--resizable` (`window.el:1987`).
      ;;--------------------------------------------------------------
      (let ((horizontal (window--opt args 0))
            (ignore (window--opt args 1))
            (trail (window--opt args 2))
            (noup (window--opt args 3))
            (nodown (window--opt args 4))
            (pixelwise (window--opt args 5)))
        (set! window (window-normalize-window window))
        (cond
         ((< delta 0)
          (max (- (window-min-delta window horizontal ignore trail noup nodown pixelwise))
               delta))
         ((> delta 0)
          (min (window-max-delta window horizontal ignore trail noup nodown pixelwise)
               delta))
         (else 0))))

    (define (window--resizable-p window delta . args)
      ;; GNU Emacs's `window--resizable-p` (`window.el:2031`).
      ;;--------------------------------------------------------------
      (set! window (window-normalize-window window))
      (if (> delta 0)
          (>= (apply window--resizable window delta args) delta)
          (<= (apply window--resizable window delta args) delta)))

    (define (window-resizable window delta . args)
      ;; GNU Emacs's `window-resizable` (`window.el:2048`).
      ;;--------------------------------------------------------------
      (apply window--resizable (window-normalize-window window) delta args))

    (define (window-resizable-p window delta . args)
      ;; GNU Emacs's `window-resizable-p` (`window.el:2079`).
      ;;--------------------------------------------------------------
      (apply window--resizable-p (window-normalize-window window) delta args))

    (define (window--size-to-pixel window size . args)
      ;; GNU Emacs's `window--size-to-pixel` (`window.el:2721`).
      ;;--------------------------------------------------------------
      (let ((horizontal (window--opt args 0))
            (pixelwise (window--opt args 1))
            (round-maybe (window--opt args 2)))
        (set! window (window-normalize-window window))
        (let ((char-size (frame-char-size window horizontal)))
          (if pixelwise
              (if (and round-maybe (not (*window-resize-pixelwise*)))
                  (* (round (/ size char-size)) char-size)
                  size)
              (* size char-size)))))

    (define (window--pixel-to-total-1 window horizontal char-size)
      ;; GNU Emacs's `window--pixel-to-total-1` (`window.el:2743`).
      ;;--------------------------------------------------------------
      (let ((child (window-child window)))
        (if (window-combination-p window horizontal)
            ;; "In an iso-combination distribute sizes proportionally."
            (let ((remainder (window-new-total window)))
              ;; "Initialize total sizes to each child's floor."
              (let loop ((child child))
                (when child
                  (let ((size (max (quotient (window-size child horizontal #t) char-size) 1)))
                    (set-window-new-total child size)
                    (set! remainder (- remainder size))
                    (loop (window-next-sibling child)))))
              ;; "Distribute remainder."
              (let loop ((remainder remainder))
                (when (> remainder 0)
                  (let inner ((child (window-last-child window))
                              (best-child #f)
                              (best-rem 0))
                    (cond
                     ((not child)
                      ;; "We MUST have a best-child here."
                      (set-window-new-total best-child 1 #t)
                      (loop (- remainder 1)))
                     (else
                      (when (and (<= (window-new-total child)
                                     (quotient (window-size child horizontal #t) char-size))
                                 (> (modulo (window-size child horizontal #t) char-size)
                                    best-rem))
                        (set! best-child child)
                        (set! best-rem (modulo (window-size child horizontal #t) char-size)))
                      (inner (window-prev-sibling child) best-child best-rem))))))
              ;; "Recurse."
              (let loop ((child child))
                (when child
                  (window--pixel-to-total-1 child horizontal char-size)
                  (loop (window-next-sibling child)))))
            ;; "In an ortho-combination assign new sizes directly."
            (let ((size (window-new-total window)))
              (let loop ((child child))
                (when child
                  (set-window-new-total child size)
                  (window--pixel-to-total-1 child horizontal char-size)
                  (loop (window-next-sibling child))))))))

    (define (window--pixel-to-total . args)
      ;; GNU Emacs's `window--pixel-to-total` (`window.el:2785`).
      ;;--------------------------------------------------------------
      (let* ((frame (or (window--opt args 0) (selected-frame)))
             (horizontal (window--opt args 1))
             (char-size (frame-char-size frame horizontal))
             (root (frame-root-window frame))
             (root-size (window-size root horizontal #t))
             (mini (let ((mini (frame-minibuffer-window frame)))
                     (and mini (eq? (window-frame mini) frame)
                          (not (eq? mini root))
                          mini)))
             (mini-size (and mini (window-size mini horizontal #t))))
        ;; "We round the line/column sizes of windows here to the nearest
        ;; integer."
        (if (and mini (not horizontal))
            (begin
              (set-window-new-total root (max (quotient root-size char-size) 1))
              (set-window-new-total mini (max (quotient mini-size char-size) 1))
              (let loop ((lines (- (round (/ (+ root-size mini-size) char-size))
                                   (+ (window-new-total root) (window-new-total mini)))))
                (when (> lines 0)
                  (if (>= (modulo root-size (window-new-total root))
                          (modulo mini-size (window-new-total mini)))
                      (set-window-new-total root 1 #t)
                      (set-window-new-total mini 1 #t))
                  (loop (- lines 1)))))
            (begin
              (set-window-new-total root (round (/ root-size char-size)))
              (when mini
                ;; "This is taken in the horizontal case only."
                (set-window-new-total mini (round (/ mini-size char-size))))))
        (unless (window-buffer root)
          (window--pixel-to-total-1 root horizontal char-size))
        ;; "Apply the new sizes."
        (window-resize-apply-total frame horizontal)))

    (define (resize-frame-windows frame size horizontal)
      ;; GNU Emacs's `resize_frame_windows` (`window.c:5046`) for a frame
      ;; whose size has just changed: SIZE is the frame's new *inner
      ;; pixel* size on one axis (`FRAME_INNER_WIDTH`/`HEIGHT`, the top
      ;; margin and internal borders excluded) and HORIZONTAL says which
      ;; axis is being changed. `change_frame_size_1` calls it once per
      ;; axis (`frame.c:1043`, `:1078`), and `frame.scm`'s wrapper does
      ;; the same, converting its cells first.
      ;;
      ;; **The mechanism is the resize engine, and that is the point.**
      ;; The root window is handed the pixel *difference* and
      ;; `window--resize-this-window` distributes it by the children's
      ;; stored normal sizes, which are kept across the resize. The
      ;; ratio walk this replaces recomputed each child's share from the
      ;; cell heights it had at that moment, so every zoom step rounded
      ;; and a 50:50 split drifted (Chris: 75:25 after a huge font and
      ;; then a tiny one).
      ;;--------------------------------------------------------------
      (%resize-frame-windows-axis frame size horizontal))

    (define (%window-body-pixels window unit)
      ;; `window_body_height (w, WINDOW_BODY_IN_PIXELS)` (`window.c:1120`)
      ;; as far as this tree has the pieces: a header line, a horizontal
      ;; scroll bar and a bottom divider do not exist here.
      ;;--------------------------------------------------------------
      (max 0 (- (window-pixel-height window)
                (* (window-tab-line-height window) unit)
                (* (window-mode-line-height window) unit))))

    (define (%resize-frame-windows-axis frame size horizontal)
      ;; One axis of `resize_frame_windows` (`window.c:5046`). SIZE is
      ;; the frame's new inner size in pixels, as the C's is.
      ;;--------------------------------------------------------------
      (let* ((root (frame-root-window frame))
             (unit (if horizontal (frame-char-width frame)
                       (frame-char-height frame)))
             (mini (frame-minibuffer-window frame))
             (margin (frame-top-margin frame))
             ;; "int mini_height = ... unit + m->pixel_height -
             ;; window_body_height (m, PIXELS)": the minibuffer window's
             ;; whole height. A minibuffer window has no mode or tab
             ;; line, so its body is its height and this is one unit -
             ;; and a frame resize collapses a grown minibuffer window
             ;; back to the echo row, as the C's closing assignment does.
             (mini-height
              (and mini (not horizontal)
                   (+ unit
                      (window-pixel-height mini)
                      (- (%window-body-pixels mini unit)))))
             ;; `size`: the frame's inner size in pixels. Emacs's
             ;; `FRAME_INNER_HEIGHT` (`frame.h:1820`) excludes the top
             ;; margin - the menu and tab bars - and the minibuffer row
             ;; is inside it, coming out below.
             (size (max 0 size))
             (new-pixel-size (max (if horizontal size (- size mini-height))
                                  unit))
             (old-pixel-size (if horizontal
                                 (window-pixel-width root)
                                 (window-pixel-height root)))
             (top-pixels (* margin unit)))
        (cond
         ;; "if (new_pixel_size == old_pixel_size && (horflag ||
         ;; r->pixel_top == FRAME_TOP_MARGIN_HEIGHT (f)))": nothing to
         ;; do - except when the top margin moved (a menu or tab bar
         ;; change passes the same size on purpose).
         ((and (= new-pixel-size old-pixel-size)
               (or horizontal
                   (= (window-pixel-top root) top-pixels)))
          #t)
         ((not (window-combination-p root))
          ;; "For a leaf root window just set the size."
          (if horizontal
              (set-window-pixel-width! root new-pixel-size)
              (begin
                (set!window-top root margin)
                (set-window-pixel-top! root top-pixels)
                (set-window-pixel-height! root new-pixel-size)))
          (when (not (= new-pixel-size old-pixel-size))
            (set!frame-window-change frame #t)))
         (else
          (unless horizontal
            (set!window-top root margin)
            (set-window-pixel-top! root top-pixels))
          (let ((delta (- new-pixel-size old-pixel-size)))
            ;; `resize_root_window (root, delta, ..., pixelwise t)' - the
            ;; C's `window--resize-root-window`: give the root the
            ;; difference, which the engine spreads over the children by
            ;; their normal sizes. The C tries the ordinary minimum sizes
            ;; first and `ignore' t ("reasonable minimum sizes") second.
            (define (try! ignore?)
              (when (window-sizable-p root delta horizontal ignore? #t)
                (window--resize-reset frame horizontal)
                (window--resize-this-window root delta horizontal ignore? #t))
              (if (and (%window-resize-check root horizontal)
                       (= new-pixel-size (window-new-pixel root)))
                  (begin
                    (%window-resize-apply-1 root horizontal)
                    ;; `window_pixel_to_total (r->frame, horflag)': the
                    ;; cell sizes follow the pixels.
                    (window--pixel-to-total frame horizontal)
                    #t)
                  #f))
            ;; "Play safe": when neither attempt produces a layout the
            ;; check accepts, the tree is left as it was.
            (or (try! #f) (try! #t) #f))))
        ;; "if (FRAME_HAS_MINIBUF_P (f) && !FRAME_MINIBUF_ONLY_P (f))":
        ;; the echo row is the frame's last one, placed from the root's
        ;; new bottom edge.
        (when mini
          ;; **The cell and pixel views of the mini window are written
          ;; separately, and they may disagree on purpose.** The C
          ;; (`window.c:5122-5136`) sets `m->total_lines` to
          ;; `mini_height / unit` and `m->pixel_height` to `mini_height`,
          ;; then `m->top_line` to `r->top_line + r->total_lines` and
          ;; `m->pixel_top` to `r->pixel_top + r->pixel_height`. When the
          ;; frame's drawing area is not a whole number of lines the
          ;; root's `total_lines` is rounded *up* by
          ;; `window--pixel-to-total` while its pixel height stays exact,
          ;; so the mini's cell top is one row past its pixel top's row.
          ;; The deriving setters (`set!window-top` and friends) would
          ;; recompute the pixel top from that rounded cell top and put
          ;; the echo row in the middle of the last text row - the 3-pixel
          ;; band above the minibuffer Chris saw at some font sizes.
          (if horizontal
              (begin
                (set!%window-width mini (quotient new-pixel-size unit))
                (set!%window-pixel-width mini new-pixel-size))
              (begin
                (set!%window-height mini (quotient mini-height unit))
                (set!%window-pixel-height mini mini-height)
                (set!%window-top mini (+ (window-top root)
                                         (window-height root)))
                (set!%window-pixel-top mini (+ (window-pixel-top root)
                                               (window-pixel-height root))))))))

    (define (window--resize-reset . args)
      ;; GNU Emacs's `window--resize-reset` (`window.el:2826`).
      ;;--------------------------------------------------------------
      (window--resize-reset-1
       (frame-root-window (or (window--opt args 0) (selected-frame)))
       (window--opt args 1)))

    (define (window--resize-reset-1 window horizontal)
      ;; GNU Emacs's `window--resize-reset-1` (`window.el:2837`).
      ;;--------------------------------------------------------------
      ;; "Register old size in the new total size."
      (set-window-new-pixel window (window-size window horizontal #t))
      (set-window-new-total window (window-size window horizontal))
      ;; "Reset new normal size."
      (set-window-new-normal window)
      (when (window-child window)
        (window--resize-reset-1 (window-child window) horizontal))
      (when (window-next-sibling window)
        (window--resize-reset-1 (window-next-sibling window) horizontal)))

    (define (window--resize-apply-p frame . args)
      ;; GNU Emacs's `window--resize-apply-p` (`window.el:2888`): whether
      ;; any window on FRAME has a new size that differs from its own.
      ;; `walk-window-tree` visits internal windows too, so this does.
      ;;--------------------------------------------------------------
      (let ((horizontal (window--opt args 0)))
        (let walk ((window (frame-root-window frame)))
          (and window
               (or (not (= (window-new-pixel window)
                           (window-size window horizontal #t)))
                   (let loop ((kids (window-children window)))
                     (cond ((null? kids) #f)
                           ((walk (car kids)) #t)
                           (else (loop (cdr kids))))))))))

    ;; `balance-windows` (`window.el:6126', `:6203', `:6220')
    (define (balance-windows-2 window horizontal)
      ;; "Subroutine of `balance-windows-1'."
      (let* ((char-size (if (*window-resize-pixelwise*)
                            1
                            (frame-char-size window horizontal)))
             (first (window-child window))
             (number-of-children 0)
             (rest 0)
             (parent-size (window-new-pixel window))
             (total-sum parent-size)
             (failed #f) (size #f) (sub-total #f) (sub-delta #f)
             (sub-amount #f))
        (let loop ((sub first))
          (when sub
            (if (window-size-fixed-p sub horizontal)
                (begin
                  (set! total-sum
                        (- total-sum (window-size sub horizontal #t)))
                  (set-window-new-normal sub 'ignore))
                (set! number-of-children (+ number-of-children 1)))
            (loop (window-right sub))))

        (set! failed #t)
        (let loop ((rounds 0))
          (when (and failed (> number-of-children 0))
            (set! size (quotient total-sum number-of-children))
            (set! failed #f)
            (let loop2 ((sub first))
              (when (and sub (not failed))
                ;; Ignore child windows that should be ignored or are
                ;; stuck.
                (unless (window--resize-child-windows-skip-p sub)
                  (set! sub-total (window-size sub horizontal #t))
                  (set! sub-delta (- size sub-total))
                  (set! sub-amount
                        (window-sizable sub sub-delta horizontal #f #t))
                  ;; Register the new total size for this child window.
                  (set-window-new-pixel sub (+ sub-total sub-amount))
                  (unless (= sub-amount sub-delta)
                    (set! total-sum (- total-sum sub-total sub-amount))
                    (set! number-of-children (- number-of-children 1))
                    ;; We failed and need a new round.
                    (set! failed #t)
                    (set-window-new-normal sub 'skip)))
                ;; Emacs's `(setq sub (window-right sub))'
                (loop2 (window-right sub))))
            (loop (+ rounds 1))))

        (when (> number-of-children 0)
          (set! rest (mod total-sum number-of-children))
          ;; Fix rounding by trying to enlarge non-stuck windows by one
          ;; line (column) until `rest' is zero.
          (let loop ((sub first))
            (when (and sub (> rest 0))
              (unless (window--resize-child-windows-skip-p window)
                (set-window-new-pixel sub (min rest char-size) #t)
                (set! rest (- rest char-size)))
              (loop (window-right sub)))))

        ;; Fix rounding by trying to enlarge stuck windows by one line
        ;; (column) until `rest' equals zero.
        (let loop ((sub first))
          (when (and sub (> rest 0))
            (unless (eq? (window-new-normal sub) 'ignore)
              (set-window-new-pixel sub (min rest char-size) #t)
              (set! rest (- rest char-size)))
            (loop (window-right sub))))

        (let loop ((sub first))
          (when sub
            ;; Record new normal sizes.
            (set-window-new-normal
             sub (/ (if (eq? (window-new-normal sub) 'ignore)
                        (window-size sub horizontal #t)
                        (window-new-pixel sub))
                    (exact->inexact parent-size)))
            ;; Recursively balance each window's child windows.
            (balance-windows-1 sub horizontal)
            (loop (window-right sub))))))

    (define (balance-windows-1 window . args)
      ;; "Subroutine of `balance-windows'."
      (let ((horizontal (window--opt args 0)))
        (if (window-child window)
            (let ((sub (window-child window)))
              (if (window-combined-p sub horizontal)
                  (balance-windows-2 window horizontal)
                  (let ((size (window-new-pixel window)))
                    (let loop ((sub sub))
                      (when sub
                        (set-window-new-pixel sub size)
                        (balance-windows-1 sub horizontal)
                        (loop (window-right sub))))))))))

    (define-command (balance-windows . rest)
      ;; "Balance the sizes of windows shown on the selected frame."
      (interactive '())
      (let ((window-or-frame (and (pair? rest) (car rest))))
        (let* ((window
                (cond
                 ((or (not window-or-frame)
                      (frame-live-p window-or-frame))
                  (frame-root-window window-or-frame))
                 ((or (window-live-p window-or-frame)
                      (window-child window-or-frame))
                  window-or-frame)
                 (else
                  (error "Not a window or frame ~a" window-or-frame))))
               (frame (window-frame window)))
          ;; Balance vertically.
          (window--resize-reset (window-frame window))
          (balance-windows-1 window)
          (when (window--resize-apply-p frame)
            (window-resize-apply frame)
            (window--pixel-to-total frame))
          ;; Balance horizontally.
          (window--resize-reset (window-frame window) #t)
          (balance-windows-1 window #t)
          (when (window--resize-apply-p frame #t)
            (window-resize-apply frame #t)
            (window--pixel-to-total frame #t)))))

    (define (window--resize-child-windows-skip-p window)
      ;; GNU Emacs's `window--resize-child-windows-skip-p`
      ;; (`window.el:3049`).
      ;;--------------------------------------------------------------
      (memq (window-new-normal window) '(ignore stuck skip)))

    (define (window--resize-child-windows-normal parent horizontal window this-delta . args)
      ;; GNU Emacs's `window--resize-child-windows-normal`
      ;; (`window.el:3053`): set the children's shares from what they
      ;; should have contributed for THIS-DELTA.
      ;;--------------------------------------------------------------
      (let ((trail (window--opt args 0))
            (other-delta (window--opt args 1)))
        (let* ((parent-total (window-size parent horizontal #t))
               (delta-normal
                (if (and (= (- this-delta) (window-size window horizontal #t))
                         (or (not other-delta) (= other-delta 0)))
                    ;; "When WINDOW gets deleted and we can return its
                    ;; entire space to its siblings, use WINDOW's normal
                    ;; size as the normal delta."
                    (- (window-normal-size window horizontal))
                    ;; "In any other case calculate the normal delta from
                    ;; the relation of THIS-DELTA to the total size of
                    ;; PARENT."
                    (/ (exact->inexact this-delta) parent-total)))
               (skip (eq? trail 'after)))
          ;; "Set parent-normal to the sum of the normal sizes of all
          ;; child windows of PARENT that shall be resized."
          (let ((parent-normal
                 (let loop ((sub (window-child parent)) (sum 0.0) (skip skip))
                   (cond ((not sub) sum)
                         ((eq? sub window) (loop (window-next-sibling sub) sum (eq? trail 'before)))
                         (skip (loop (window-next-sibling sub) sum skip))
                         (else (loop (window-next-sibling sub)
                                     (+ sum (window-normal-size sub horizontal))
                                     skip))))))
            ;; "Set the new normal size of all child windows of PARENT
            ;; from what they should have contributed for recovering
            ;; THIS-DELTA lines."
            (let loop ((sub (window-child parent)) (skip (eq? trail 'after)))
              (when sub
                (cond ((eq? sub window) (loop (window-next-sibling sub) (eq? trail 'before)))
                      (skip (loop (window-next-sibling sub) skip))
                      (else
                       (let ((old-normal (window-normal-size sub horizontal)))
                         (set-window-new-normal
                          sub (min 1.0
                                   (max (- old-normal
                                           (* (/ old-normal parent-normal) delta-normal))
                                        0.0))))
                       (loop (window-next-sibling sub) skip)))))
            (when (number? other-delta)
              ;; "Set the new normal size of windows from what they should
              ;; have contributed for recovering OTHER-DELTA lines."
              (let ((delta-normal (/ (exact->inexact parent-total)
                                     (+ parent-total other-delta))))
                (let loop ((sub (window-child parent)) (skip (eq? trail 'after)))
                  (when sub
                    (cond ((eq? sub window) (loop (window-next-sibling sub) (eq? trail 'before)))
                          (skip (loop (window-next-sibling sub) skip))
                          (else
                           (set-window-new-normal
                            sub (min 1.0
                                     (max (* (window-new-normal sub) delta-normal)
                                          0.0)))
                           (loop (window-next-sibling sub) skip)))))))
            ;; "Set the new normal size of WINDOW to what is left by the
            ;; sum of the normal sizes of its siblings."
            (set-window-new-normal
             window
             (let loop ((sub (window-child parent)) (sum 0.0))
               (cond ((not sub) (min 1.0 (max (- 1.0 sum) 0.0)))
                     ((eq? sub window) (loop (window-next-sibling sub) sum))
                     ((not (number? (window-new-normal sub)))
                      (loop (window-next-sibling sub)
                            (+ sum (window-normal-size sub horizontal))))
                     (else (loop (window-next-sibling sub)
                                 (+ sum (window-new-normal sub)))))))))))

    (define (window--resize-child-windows parent delta . args)
      ;; GNU Emacs's `window--resize-child-windows` (`window.el:3108`).
      ;;--------------------------------------------------------------
      (let ((horizontal (window--opt args 0))
            (window (window--opt args 1))
            (ignore (window--opt args 2))
            (trail (window--opt args 3))
            (edge (window--opt args 4))
            (char-size (window--opt args 5)))
        (let* ((first (window-child parent))
               (last (window-last-child parent))
               (parent-total (+ (window-size parent horizontal #t) delta))
               (char-size (or char-size
                              (and (*window-resize-pixelwise*) 1)
                              (frame-char-size window horizontal)))
               (best-window #f) (best-value #f) (best-delta #f))
          (let* ((sub (let loop ((w first))
                        (if (and (window-next-sibling w)
                                 (or (and (eq? trail 'before)
                                          (not (window--resize-child-windows-skip-p
                                                (window-next-sibling w))))
                                     (and (eq? trail 'after)
                                          (window--resize-child-windows-skip-p w))))
                            (loop (window-next-sibling w))
                            w)))
                 (adjacent
                  (and edge (memq trail '(before after))
                       (if horizontal
                           (if (eq? trail 'before)
                               (= (+ (window-pixel-left sub) (window-pixel-width sub)) edge)
                               (= (window-pixel-left sub) edge))
                           (if (eq? trail 'before)
                               (= (+ (window-pixel-top sub) (window-pixel-height sub)) edge)
                               (= (window-pixel-top sub) edge)))
                       (window-sizable-p sub delta horizontal ignore #t))))
            (if adjacent
              ;; "Resize only windows adjacent to EDGE."
              (begin
                (window--resize-this-window sub delta horizontal ignore #t trail edge)
                (if (and window (eq? (window-parent sub) parent))
                    (begin
                      ;; "Assign new normal sizes."
                      (set-window-new-normal
                       sub (/ (exact->inexact (window-new-pixel sub)) parent-total))
                      (set-window-new-normal
                       window (- (window-normal-size window horizontal)
                                 (- (window-new-normal sub)
                                    (window-normal-size sub horizontal)))))
                    (window--resize-child-windows-normal parent horizontal sub 0 trail delta))
                ;; "Return 'normalized to notify `window--resize-siblings'
                ;; that normal sizes have been already set."
                'normalized)
              ;; "Resize all windows proportionally."
              (begin
                (let loop ((sub last))
                  (when sub
                    (cond
                     ((or (window--resize-child-windows-skip-p sub)
                          ;; "Ignore windows to skip and fixed-size child
                          ;; windows - in the latter case make it a window
                          ;; to skip."
                          (and (not ignore)
                               (window-size-fixed-p sub horizontal ignore)
                               (set-window-new-normal sub 'ignore)))
                      #f)
                     ((< delta 0)
                      ;; "When shrinking store the number of lines/cols we
                      ;; can get from this window here together with the
                      ;; total/normal size factor."
                      (set-window-new-normal
                       sub
                       (cons (window-min-delta sub horizontal ignore trail #t #f #t)
                             (- (/ (exact->inexact (window-size sub horizontal #t))
                                   parent-total)
                                (window-normal-size sub horizontal)))))
                     ((> delta 0)
                      ;; "When enlarging store the total/normal size factor
                      ;; only."
                      (set-window-new-normal
                       sub
                       (- (/ (exact->inexact (window-size sub horizontal #t))
                             parent-total)
                          (window-normal-size sub horizontal)))))
                    (loop (window-prev-sibling sub))))

                (cond
                 ((< delta 0)
                  ;; "Shrink windows by delta."
                  (set! best-window #t)
                  (let while ()
                    (when (and best-window (not (= delta 0)))
                      (set! best-window #f)
                      (set! best-value #f)
                      (let inner ((sub last))
                        (when sub
                          (when (and (pair? (window-new-normal sub))
                                     (not (<= (car (window-new-normal sub)) 0))
                                     (or (not best-value)
                                         (> (cdr (window-new-normal sub)) best-value)))
                            (set! best-window sub)
                            (set! best-value (cdr (window-new-normal sub))))
                          (inner (window-prev-sibling sub))))
                      (when best-window
                        (set! best-delta (min (car (window-new-normal best-window))
                                              char-size (- delta)))
                        (set! delta (+ delta best-delta))
                        (set-window-new-pixel best-window (- best-delta) #t)
                        (set-window-new-normal
                         best-window
                         (if (= (car (window-new-normal best-window)) best-delta)
                             'skip
                             (cons (- (car (window-new-normal best-window)) best-delta)
                                   (- (/ (exact->inexact (window-new-pixel best-window))
                                         parent-total)
                                      (window-normal-size best-window horizontal))))))
                      (while))))
                 ((> delta 0)
                  ;; "Enlarge windows by delta."
                  (set! best-window #t)
                  (let while ()
                    (when (and best-window (not (= delta 0)))
                      (set! best-window #f)
                      (set! best-value #f)
                      (let inner ((sub last))
                        (when sub
                          (when (and (number? (window-new-normal sub))
                                     (or (not best-value)
                                         (< (window-new-normal sub) best-value)))
                            (set! best-window sub)
                            (set! best-value (window-new-normal sub)))
                          (inner (window-prev-sibling sub))))
                      (when best-window
                        (set! best-delta (min delta char-size))
                        (set! delta (- delta best-delta))
                        (set-window-new-pixel best-window best-delta #t)
                        (set-window-new-normal
                         best-window
                         (- (/ (exact->inexact (window-new-pixel best-window))
                               parent-total)
                            (window-normal-size best-window horizontal))))
                      (while)))))

                (when best-window
                  (let loop ((sub last))
                    (when sub
                      (when (or (pair? (window-new-normal sub))
                                (number? (window-new-normal sub)))
                        ;; "Reset new normal size fields so
                        ;; `window-resize-apply' won't use them to apply
                        ;; new sizes."
                        (set-window-new-normal sub))
                      (unless (eq? (window-new-normal sub) 'ignore)
                        ;; "Resize this window's child windows
                        ;; (back-engineering delta from sub's old and new
                        ;; total sizes)."
                        (let ((delta (- (window-new-pixel sub)
                                        (window-size sub horizontal #t))))
                          (unless (and (= delta 0) (not trail))
                            (window--resize-this-window sub delta horizontal
                                                        ignore #f trail edge))))
                      (loop (window-prev-sibling sub)))))))))))

    (define (window--resize-siblings window delta . args)
      ;; GNU Emacs's `window--resize-siblings` (`window.el:3286`).
      ;;--------------------------------------------------------------
      (let ((horizontal (window--opt args 0))
            (ignore (window--opt args 1))
            (trail (window--opt args 2))
            (edge (window--opt args 3))
            (char-size (window--opt args 4)))
        (when (window-parent window)
          (let ((parent (window-parent window))
                (delta delta))
            (if (window-combined-p (window-child parent) horizontal)
                ;; "In an iso-combination try to extract DELTA from
                ;; WINDOW's siblings."
                (let ((this-delta #f))
                  ;; "Decide which windows shall be left alone."
                  (let loop ((sub (window-child parent)) (skip (eq? trail 'after)))
                    (when sub
                      (cond
                       ((eq? sub window)
                        ;; "Make sure WINDOW is left alone when resizing
                        ;; its siblings."
                        (set-window-new-normal sub 'ignore)
                        (loop (window-next-sibling sub) (eq? trail 'before)))
                       (skip
                        ;; "Make sure this sibling is left alone when
                        ;; resizing its siblings."
                        (set-window-new-normal sub 'ignore)
                        (loop (window-next-sibling sub) skip))
                       (else
                        ;; "Set this-delta to t to signal that we found a
                        ;; sibling of WINDOW whose size is not fixed."
                        (unless (window-size-fixed-p sub horizontal ignore)
                          (set! this-delta #t))
                        (loop (window-next-sibling sub) skip)))))
                  ;; "Set this-delta to what we can get from WINDOW's
                  ;; siblings."
                  (set! this-delta
                        (if (= (- delta) (window-size window horizontal #t))
                            ;; "A deletion, presumably."
                            (if this-delta delta 0)
                            ;; "Any other form of resizing."
                            (window--resizable window delta horizontal ignore
                                               trail #t #f #t)))
                  ;; "Set other-delta to what we still have to get from
                  ;; ancestor windows of parent."
                  (let ((other-delta (- delta this-delta)))
                    (unless (= other-delta 0)
                      ;; "Unless we got everything from WINDOW's siblings,
                      ;; PARENT must be resized by other-delta lines or
                      ;; columns."
                      (set-window-new-pixel parent other-delta #t))
                    (if (= this-delta 0)
                        ;; "We haven't got anything from WINDOW's siblings
                        ;; but we must update the normal sizes to respect
                        ;; other-delta."
                        (window--resize-child-windows-normal
                         parent horizontal window this-delta trail other-delta)
                        (begin
                          ;; "We did get something from WINDOW's siblings
                          ;; which means we have to resize their child
                          ;; windows."
                          (unless (eq? (window--resize-child-windows
                                        parent (- this-delta) horizontal
                                        window ignore trail edge char-size)
                                       'normalized)
                            ;; "Set the normal sizes."
                            (window--resize-child-windows-normal
                             parent horizontal window this-delta trail other-delta))
                          ;; "Set DELTA to what we still have to get from
                          ;; ancestor windows."
                          (set! delta other-delta)))))
                ;; "In an ortho-combination all siblings of WINDOW must be
                ;; resized by DELTA."
                (begin
                  (set-window-new-pixel parent delta #t)
                  (let loop ((sub (window-child parent)))
                    (when sub
                      (unless (eq? sub window)
                        (window--resize-this-window sub delta horizontal ignore #t))
                      (loop (window-next-sibling sub))))))
            (unless (= delta 0)
              ;; "Go up."
              (window--resize-siblings parent delta horizontal ignore trail edge char-size))))))

    (define (window--resize-this-window window delta . args)
      ;; GNU Emacs's `window--resize-this-window` (`window.el:3385`).
      ;;--------------------------------------------------------------
      (let ((horizontal (window--opt args 0))
            (ignore (window--opt args 1))
            (add (window--opt args 2))
            (trail (window--opt args 3))
            (edge (window--opt args 4))
            (char-size (window--opt args 5)))
        (when add
          ;; "Add DELTA to the new total size of WINDOW."
          (set-window-new-pixel window delta #t))
        (let ((sub (window-child window)))
          (cond
           ((not sub) #f)
           ((window-combined-p sub horizontal)
            ;; "In an iso-combination resize child windows according to
            ;; their normal sizes."
            (window--resize-child-windows window delta horizontal #f ignore
                                          trail edge char-size))
           (else
            ;; "In an ortho-combination resize each child window by
            ;; DELTA."
            (let loop ((sub sub))
              (when sub
                (window--resize-this-window sub delta horizontal ignore #t trail edge char-size)
                (loop (window-next-sibling sub)))))))))

    (define (window--resize-root-window-vertically window delta pixelwise)
      ;; GNU Emacs's `window--resize-root-window-vertically`
      ;; (`window.el:3450`): "Resize root window WINDOW vertically by
      ;; DELTA lines. ... Return the number of lines [pixels] that were
      ;; recovered." `grow_mini_window` (`window.c:5919`) is its caller:
      ;; the minibuffer window's growth is taken from the root through
      ;; *this* engine, so a root that is a combination gives the pixels
      ;; to its children by their normal sizes rather than leaving them
      ;; where they were.
      ;;
      ;; The two directions are deliberately different, and the C says
      ;; why: shrinking emulates an edge drag to avoid resizing other
      ;; windows if possible (bug#12419), and growing resizes
      ;; proportionally so windows get their original sizes back.
      ;;--------------------------------------------------------------
      (let* ((frame (window-frame window))
             (pixel-delta (if pixelwise
                              delta
                              (* (frame-char-height frame) delta)))
             (ignore #f))
        (cond
         ((= pixel-delta 0) #f)
         ((< pixel-delta 0)
          (set! pixel-delta
                (window-sizable window pixel-delta #f #f pixelwise))
          (window--resize-reset frame)
          ;; "When shrinking the root window, emulate an edge drag in
          ;;  order to not resize other windows if we can avoid it"
          (window--resize-this-window
           window pixel-delta #f ignore #t 'before
           (+ (window-pixel-top window) (window-pixel-height window)))
          ;; "Don't record new normal sizes to make sure that shrinking
          ;;  back proportionally works as intended."
          (walk-window-tree
           (lambda (w) (set-window-new-normal w 'ignore)) frame #t))
         ((> pixel-delta 0)
          (window--resize-reset frame)
          (unless (window-sizable window pixel-delta #f #f pixelwise)
            (set! ignore #t))
          ;; "When growing the root window, resize proportionally."
          (window--resize-this-window window pixel-delta #f ignore #t)))
        ;; "Return the possibly adjusted DELTA."
        (if pixelwise
            pixel-delta
            (quotient pixel-delta (frame-char-height frame)))))

    (define (window--resize-mini-window window delta)
      ;; GNU Emacs's `window--resize-mini-window` (`window.el:2853`), over
      ;; this tree's `grow-mini-window` - which is
      ;; `resize_mini_window`'s answer to the same question: the mini
      ;; window grows into the root window's rows, and a negative DELTA
      ;; shrinks it ("If DELTA is negative, this may shrink the
      ;; minibuffer window", `window.c:5901`). The C clamps DELTA to the
      ;; minimum the mini window needs and the maximum the root can give
      ;; before applying it; `grow-mini-window` clamps to the frame
      ;; itself, so the same clamp is spelled once, there.
      ;;--------------------------------------------------------------
      (when (and (window-minibuffer-p window) (not (= delta 0)))
        (grow-mini-window window
                          (inexact->exact
                           (round (/ delta (frame-char-height (window-frame window))))))))

    (define (window-resize window delta . args)
      ;; GNU Emacs's `window-resize` (`window.el:2901`): "Resize WINDOW
      ;; vertically by DELTA lines." Positive grows, negative shrinks,
      ;; and other windows in the combination take up or give the space.
      ;;--------------------------------------------------------------
      (let ((horizontal (window--opt args 0))
            (ignore (window--opt args 1))
            (pixelwise (window--opt args 2)))
        (set! window (window-normalize-window window))
        (let* ((frame (window-frame window))
               (delta (window--size-to-pixel window delta horizontal pixelwise #t)))
          (cond
           ((eq? window (frame-root-window frame))
            (error "Cannot resize the root window of a frame"))
           ((window-minibuffer-p window)
            (if horizontal
                (error "Cannot resize minibuffer window horizontally")
                (window--resize-mini-window window delta)))
           ((and (not horizontal)
                 (window-full-height-p window)
                 (or (not *resize-mini-windows*)
                     (minibuffer-window-active-p (frame-minibuffer-window frame))))
            ;; "If WINDOW is full height and either `resize-mini-windows'
            ;; is nil or the minibuffer window is active, resize the
            ;; minibuffer window."
            (window--resize-mini-window (frame-minibuffer-window frame) (- delta)))
           ((or (window--resizable-p window delta horizontal ignore #f #f #f #t)
                (and (not ignore)
                     (set! ignore 'preserved)
                     (window--resizable-p window delta horizontal ignore #f #f #f #t)))
            (window--resize-reset frame horizontal)
            (window--resize-this-window window delta horizontal ignore #t)
            (let ((sibling (and (not (eq? (*window-combination-resize*) #t))
                                (window-combined-p window horizontal)
                                (or (window-right-sibling window)
                                    (window-left-sibling window)))))
              (if (and sibling
                       (window-sizable-p sibling (- delta) horizontal ignore #t))
                  ;; "If window-combination-resize is nil, WINDOW is part
                  ;; of an iso-combination, and WINDOW's neighboring right
                  ;; or left sibling can be resized as requested, resize
                  ;; that sibling."
                  (let ((normal-delta (/ (exact->inexact delta)
                                         (window-size (window-parent window) horizontal #t))))
                    (window--resize-this-window sibling (- delta) horizontal #f #t)
                    (set-window-new-normal
                     window (+ (window-normal-size window horizontal) normal-delta))
                    (set-window-new-normal
                     sibling (- (window-normal-size sibling horizontal) normal-delta)))
                  ;; "Otherwise, resize all other windows in the same
                  ;; combination."
                  (window--resize-siblings window delta horizontal ignore)))
            (when (window--resize-apply-p frame horizontal)
              (if (window-resize-apply frame horizontal)
                  (window--pixel-to-total frame horizontal)
                  (error "Failed to apply resizing ~a" window))))
           (else
            (error "Cannot resize window ~a" window))))))

    (define (window-resize-no-error window delta . args)
      ;; GNU Emacs's `window-resize-no-error` (`window.el:2995`).
      ;;--------------------------------------------------------------
      (let ((horizontal (window--opt args 0))
            (ignore (window--opt args 1))
            (pixelwise (window--opt args 2)))
        (if (window--resizable-p window delta horizontal ignore #f #f #f pixelwise)
            (window-resize window delta horizontal ignore pixelwise)
            #f)))

    (define (%window-this-command)
      ;; `this-command' as `enlarge-window' reads it, through
      ;; `indent.scm`'s seam (a thunk; `simple.scm` installs it, and its
      ;; default answers nil).
      ((*this-command-function*)))

    (define-command (enlarge-window delta . rest)
      "Make the selected window DELTA lines taller.
Interactively, if no argument is given, make the selected window
one line taller.  If optional argument HORIZONTAL is non-nil,
make selected window wider by DELTA columns.  If DELTA is
negative, shrink selected window by -DELTA lines or columns."
      (interactive "p")
      (let ((horizontal (if (pair? rest) (car rest) #f))
            (minibuffer-window (minibuffer-window)))
        (when (window-preserved-size #f horizontal)
          (window-preserve-size #f horizontal))
        (cond
         ((= delta 0) #f)
         ((window-size-fixed-p #f horizontal)
          (user-error "Selected window has fixed size"))
         ((window-minibuffer-p)
          (if horizontal
              (user-error "Cannot resize minibuffer window horizontally")
              (window--resize-mini-window
               (selected-window)
               (* delta (frame-char-height (selected-frame))))))
         ((and (not horizontal)
               (window-full-height-p)
               (eq? (window-frame minibuffer-window) (selected-frame))
               (not *resize-mini-windows*))
          ;; "If the selected window is full height and
          ;; `resize-mini-windows' is nil, resize the minibuffer window."
          (window--resize-mini-window
           minibuffer-window (* (- delta) (frame-char-height (selected-frame)))))
         ((window--resizable-p #f delta horizontal)
          (window-resize #f delta horizontal))
         ((window--resizable-p #f delta horizontal 'preserved)
          (window-resize #f delta horizontal 'preserved))
         ((eq? (%window-this-command) enlarge-window)
          ;; "For backward compatibility don't signal an error unless
          ;; this command is `enlarge-window(-horizontally)'."
          (if horizontal
              (user-error "Cannot enlarge selected window horizontally")
              (user-error "Cannot enlarge selected window vertically")))
         (else
          (window-resize
           #f (if (> delta 0)
                  (window-max-delta #f horizontal)
                  (- (window-min-delta #f horizontal)))
           horizontal)))))

    (define-command (shrink-window delta . rest)
      "Make the selected window DELTA lines smaller.
Interactively, if no argument is given, make the selected window
one line smaller.  If optional argument HORIZONTAL is non-nil,
make selected window narrower by DELTA columns.  If DELTA is
negative, enlarge selected window by -DELTA lines or columns."
      (interactive "p")
      (let ((horizontal (if (pair? rest) (car rest) #f)))
        (when (window-preserved-size #f horizontal)
          (window-preserve-size #f horizontal))
        (if (= delta 0)
            #f
            (enlarge-window (- delta) horizontal))))

    (define-command (shrink-window-horizontally delta)
      "Make selected window DELTA columns narrower.
Interactively, if no argument is given, make selected window one
column narrower."
      (interactive "p")
      (shrink-window delta #t))


    (define (adjust-window-trailing-edge window delta . args)
      ;; GNU Emacs's `adjust-window-trailing-edge` (`window.el:3528`):
      ;; "Move WINDOW's bottom edge by DELTA lines. Optional argument
      ;; HORIZONTAL non-nil means move WINDOW's right edge by DELTA
      ;; columns. ... If the edge can't be moved by DELTA lines or
      ;; columns, move it as far as possible in the desired direction."
      ;;
      ;; This is what a mode-line drag calls (`mouse-drag-line`,
      ;; `mouse.el:871`). DELTA is in lines/columns unless PIXELWISE;
      ;; the C turns one into the other with the frame's character size,
      ;; and here a cell *is* the display's pixel - `frame-char-size` is
      ;; 1 on a terminal and the frame's cell size on a toolkit display.
      ;;--------------------------------------------------------------
      (let ((horizontal (window--opt args 0))
            (pixelwise (window--opt args 1)))
        (set! window (window-normalize-window window))
        (let* ((frame (window-frame window))
               (minibuffer-window (frame-minibuffer-window frame))
               (right window)
               (left #f)
               (first-left #f)
               (first-right #f)
               (this-delta 0)
               (min-delta 0)
               (max-delta 0)
               (ignore #f))
          (unless pixelwise
            (set! pixelwise #t)
            (set! delta (* delta (frame-char-size window horizontal))))
          ;; Find the edge we want to move: the topmost window in a
          ;; vertical combination (or the leftmost in a horizontal one)
          ;; that has a sibling on the far side.
          ;; **RIGHT can become nil mid-walk**, and `window-parent` is a
          ;; record accessor: Elisp's `(window-parent nil)` means the
          ;; *selected* window (`decode_any_window`), ours raises
          ;; "expecting struct". Emacs's `while` also ends the moment the
          ;; parent is nil - that is what the walk-up is looking for - so
          ;; the nil test is the loop's own termination, written out.
          (let loop ()
            (when (and right
                       (or (not (window-combined-p right horizontal))
                           (not (window-right-sibling right)))
                       (set! right (window-parent right)))
              (loop)))
          (cond
           ;; "Resize the minibuffer window if it's on the same frame as
           ;; and immediately below WINDOW and it's either active or
           ;; `resize-mini-windows' is nil."
           ((and (not right) (not horizontal)
                 (eq? (window-frame minibuffer-window) frame)
                 (= (nth 1 (window-pixel-edges minibuffer-window))
                    (nth 3 (window-pixel-edges window)))
                 (or (not *resize-mini-windows*)
                     (minibuffer-window-active-p minibuffer-window)))
            (window--resize-mini-window minibuffer-window (- delta)))
           ;; **`set!` is not `setq`.** Elisp's `(not (setq left right))`
           ;; is true when RIGHT was nil; a Scheme `set!` answers the
           ;; *unspecified* value, which is true, so written that way the
           ;; test was never true and a nil LEFT went on to
           ;; `window-min-size` - "Wrong type argument ... #f", or from a
           ;; drag a window with no right sibling raising where Emacs says
           ;; "No window on the right of this one".
           ((let ((l right))
              (set! left l)
              (or (not l)
                  (let ((r (window-right-sibling l)))
                    (set! right r)
                    (not r))))
            (if horizontal
                (user-error "No window on the right of this one")
                (user-error "No window below this one")))
           (else
            ;; "Set LEFT to the first resizable window on the left. This
            ;; step is needed to handle fixed-size windows."
            (set! first-left left)
            (let loop ()
              (when (and left
                         (or (window-size-fixed-p left horizontal)
                             (and (< delta 0)
                                  (<= (window-size left horizontal #t)
                                      (window-min-size left horizontal #f #t)))))
                (set! left
                      (or (window-left-sibling left)
                          (begin
                            (let up ()
                              (when (and (begin (set! left (window-parent left)) left)
                                         (not (window-combined-p left horizontal)))
                                (up)))
                            (window-left-sibling left))))
                (loop)))
            (unless left
              ;; "We have to resize a size-preserved window. Start again
              ;; with the window initially on the left."
              (set! ignore 'preserved)
              (set! left first-left)
              (let loop ()
                (when (and left
                           (or (window-size-fixed-p left horizontal 'preserved)
                               (and (< delta 0)
                                    (<= (window-size left horizontal #t)
                                        (window-min-size left horizontal 'preserved #t)))))
                  (set! left
                        (or (window-left-sibling left)
                            (begin
                              (let up ()
                                (when (and (begin (set! left (window-parent left)) left)
                                           (not (window-combined-p left horizontal)))
                                  (up)))
                              (window-left-sibling left))))
                  (loop)))
              (unless left
                (if horizontal
                    (user-error "No resizable window on the left of this one")
                    (user-error "No resizable window above this one"))))
            ;; "Set RIGHT to the first resizable window on the right."
            (set! first-right right)
            (let loop ()
              (when (and right
                         (or (window-size-fixed-p right horizontal)
                             (and (> delta 0)
                                  (<= (window-size right horizontal #t)
                                      (window-min-size right horizontal 'preserved #t)))))
                (set! right
                      (or (window-right-sibling right)
                          (begin
                            (let up ()
                              (when (and (begin (set! right (window-parent right)) right)
                                         (not (window-combined-p right horizontal)))
                                (up)))
                            (window-right-sibling right))))
                (loop)))
            (unless right
              (set! ignore 'preserved)
              (set! right first-right)
              (let loop ()
                (when (and right
                           (or (window-size-fixed-p right horizontal 'preserved)
                               (and (> delta 0)
                                    (<= (window-size right horizontal #t)
                                        (window-min-size right horizontal 'preserved #t)))))
                  (set! right
                        (or (window-right-sibling right)
                            (begin
                              (let up ()
                                (when (and (begin (set! right (window-parent right)) right)
                                           (not (window-combined-p right horizontal)))
                                  (up)))
                              (window-right-sibling right))))
                  (loop)))
              (unless right
                (if horizontal
                    (user-error "No resizable window on the right of this one")
                    (user-error "No resizable window below this one"))))
            ;; LEFT and RIGHT (which might be both internal windows) are
            ;; now the two windows we want to resize.
            (cond
             ((> delta 0)
              (set! max-delta
                    (window--max-delta-1 left 0 horizontal ignore 'after #f pixelwise))
              (set! min-delta
                    (window--min-delta-1 right (- delta) horizontal ignore 'before #f pixelwise))
              (when (or (< max-delta delta) (> min-delta (- delta)))
                ;; "We can't get the whole DELTA - move as far as possible."
                (set! delta (min max-delta (- min-delta))))
              (unless (= delta 0)
                (window--resize-reset frame horizontal)
                ;; "Try to enlarge LEFT first."
                (set! this-delta
                      (window--resizable left delta horizontal ignore 'after #f #f pixelwise))
                (unless (= this-delta 0)
                  (window--resize-this-window
                   left this-delta horizontal ignore #t 'before
                   (if horizontal
                       (+ (window-pixel-left left) (window-pixel-width left))
                       (+ (window-pixel-top left) (window-pixel-height left)))))
                ;; "Shrink windows on right of LEFT."
                (window--resize-siblings
                 left delta horizontal ignore 'after
                 (if horizontal
                     (window-pixel-left right)
                     (window-pixel-top right)))))
             ((< delta 0)
              (set! max-delta
                    (window--max-delta-1 right 0 horizontal ignore 'before #f pixelwise))
              (set! min-delta
                    (window--min-delta-1 left delta horizontal ignore 'after #f pixelwise))
              (when (or (< max-delta (- delta)) (> min-delta delta))
                (set! delta (max (- max-delta) min-delta)))
              (unless (= delta 0)
                (window--resize-reset frame horizontal)
                ;; "Try to enlarge RIGHT."
                (set! this-delta
                      (window--resizable right (- delta) horizontal ignore 'before #f #f pixelwise))
                (unless (= this-delta 0)
                  (window--resize-this-window
                   right this-delta horizontal ignore #t 'after
                   (if horizontal
                       (window-pixel-left right)
                       (window-pixel-top right))))
                ;; "Shrink windows on left of RIGHT."
                (window--resize-siblings
                 right (- delta) horizontal ignore 'before
                 (if horizontal
                     (+ (window-pixel-left left) (window-pixel-width left))
                     (+ (window-pixel-top left) (window-pixel-height left)))))))
            (unless (= delta 0)
              ;; "Don't report an error in the standard case."
              (when (window--resize-apply-p frame horizontal)
                (if (window-resize-apply frame horizontal)
                    (window--pixel-to-total frame horizontal)
                    ;; "But do report an error if applying the changes
                    ;; fails."
                    (error "Failed adjusting window ~a" window)))))))))

    (define (window-full-height-p . args)
      ;; GNU Emacs's `window-full-height-p` (`window.el:2104`).
      ;;--------------------------------------------------------------
      (let ((window (window-normalize-window (window--opt args 0))))
        (if (window-minibuffer-p window)
            (eq? window (frame-root-window (window-frame window)))
            (= (window-pixel-height window)
               (window-pixel-height (frame-root-window (window-frame window)))))))

    (define (truncated-partial-width-window-p . args)
      ;; GNU Emacs's `truncated-partial-width-window-p` (`window.el:11308'):
      ;; "Return non-nil if lines in WINDOW are specifically truncated due
      ;; to its width. ... Return nil if WINDOW is not a partial-width
      ;; window (regardless of the value of `truncate-lines'). Otherwise,
      ;; consult the value of `truncate-partial-width-windows' for the
      ;; buffer shown in WINDOW."
      ;;
      ;; **A placement departure**: the function's neighbours in
      ;; `window.el` are `mouse-autoselect-window` and the process-window
      ;; size machinery, neither of which is ported; it sits here, beside
      ;; the other full-size predicates, where `window-full-width?`
      ;; (indentc's, `init_iterator`'s test) is what it asks.
      ;;--------------------------------------------------------------
      (let ((window (window-normalize-window (window--opt args 0) #t)))
        (unless (window-full-width? window)
          (let ((t-p-w-w
                 (buffer-local-value (window-buffer window)
                                     'truncate-partial-width-windows
                                     (*truncate-partial-width-windows*))))
            (if (exact-integer? t-p-w-w)
                (< (window-total-width window) t-p-w-w)
                t-p-w-w)))))

    (define (window-at-side-p . args)
      ;; GNU Emacs's `window-at-side-p` (`window.el:2276`): "Return t if
      ;; WINDOW is at SIDE of its containing frame. ... SIDE can be any
      ;; of the symbols `left', `top', `right' or `bottom'. The default
      ;; value nil is handled like `bottom'."
      ;;--------------------------------------------------------------
      (let* ((window (window-normalize-window (window--opt args 0)))
             (side (window--opt args 1))
             (edge (cond ((eq? side 'left) 0)
                         ((eq? side 'top) 1)
                         ((eq? side 'right) 2)
                         (else 3))))
        (= (nth edge (window-pixel-edges window))
           (nth edge (window-pixel-edges (frame-root-window (window-frame window)))))))

    (define (one-window-p . args)
      ;; GNU Emacs's `one-window-p` (`window.el:4145`): "Return non-nil
      ;; if the selected window is the only window. Optional arg NOMINI
      ;; non-nil means don't count the minibuffer even if it is active.
      ;; Otherwise, the minibuffer is counted when it is active."
      ;;
      ;; **Departure**: Emacs answers by comparing `next-window` with the
      ;; selected window; `next-window` is not carried (C-x o is
      ;; `other-window`'s own walk), so this counts the windows the same
      ;; rules select. ALL-FRAMES's `visible`/0 cases are all live frames
      ;; here - nothing iconifies.
      ;;--------------------------------------------------------------
      (let* ((nomini (window--opt args 0))
             (all-frames (window--opt args 1))
             (minibuf (if nomini 'never #f))
             (frames (cond ((eq? all-frames #t) (*frame-list*))
                           ((eq? all-frames 'visible) (*frame-list*))
                           ((eq? all-frames 0) (*frame-list*))
                           ((frame? all-frames) (list all-frames))
                           (else (list (*current-frame*)))))
             (count 0))
        (for-each
         (lambda (frame)
           (when (frame-live-p frame)
             (set! count (+ count (length (window-list frame minibuf))))))
         frames)
        (= count 1)))

    (define (window-right window)
      ;; GNU Emacs's `window-right` (`window.el:308'): "Return WINDOW's
      ;; right sibling. Return nil if WINDOW is the root window of its
      ;; frame." The tree has no `window-left` counterpart: `window-left'
      ;; is the record's rectangle accessor, which Emacs spells through
      ;; `window-edges'.
      (and window (window-parent window) (window-next-sibling window)))

    (define (window-right-sibling window)
      ;; GNU Emacs's `window-right` (`window.el:308`): "Return WINDOW's
      ;; right sibling. Return nil if WINDOW is the root window of its
      ;; frame." Emacs calls this `window-right`; this tree already
      ;; spells `window-left` for the *column* of a window's left edge
      ;; (Emacs's `window-left-column`), so the pair cannot take Emacs's
      ;; names here.
      ;;--------------------------------------------------------------
      (and window (window-parent window) (window-next-sibling window)))

    (define (window-left-sibling window)
      ;; GNU Emacs's `window-left` (`window.el:314`) - see the note above.
      ;;--------------------------------------------------------------
      (and window (window-parent window) (window-prev-sibling window)))

    (define (split-window-no-error window size side . args)
      ;; GNU Emacs's `split-window-no-error` (`window.el:5992`): "This
      ;; function is like `split-window' but does not signal an error when
      ;; WINDOW cannot be split." SIDE is Emacs's `below`/`right`; the
      ;; tree's `split-window` takes the boolean HORIZONTAL instead.
      ;;--------------------------------------------------------------
      (guard (e (#t #f))
        (split-window (window-normalize-window window) size
                      side (window--opt args 0))))

    (define (window-deletable-p . args)
      ;; GNU Emacs's `window-deletable-p` (`window.el:4199`): "Return t if
      ;; WINDOW can be safely deleted from its frame."
      ;;
      ;; Not carried: the tab branch (`'tab` - closing the window's tab
      ;; instead of the window; this tree's tab bar closes windows the
      ;; other way round), the atomic-window branch (`window-atom` -
      ;; there are no atomic windows here), and `window-deletable-functions`
      ;; - nothing in this tree runs that hook.
      ;;--------------------------------------------------------------
      (let ((window (window-normalize-window (window--opt args 0))))
        (cond
         ((frame-root-window-p window)
          ;; "WINDOW's frame can be deleted only if there are other
          ;; frames on the same terminal."
          (if (frame-deletable-p (window-frame window)) 'frame #f))
         ((window-minibuffer-p window)
          ;; "If WINDOW is the minibuffer window of a non-minibuffer-only
          ;; frame, it cannot be deleted separately."
          #f)
         (else #t))))

    (define (frame-deletable-p . args)
      ;; GNU Emacs's `frame-deletable-p` (`frame.el:195`), reduced: a
      ;; frame here can be deleted when it is not the last one. Emacs
      ;; also refuses a frame that hosts the active minibuffer and one
      ;; whose terminal has no other frame; there is one minibuffer per
      ;; frame here and no terminal objects.
      ;;--------------------------------------------------------------
      (or (window--opt args 0) (selected-frame))
      (> (length (frame-list)) 1))

    (define (walk-window-tree-1 fun window any . args)
      ;; GNU Emacs's `walk-window-tree-1` (`window.el:586`): "Helper
      ;; function for `walk-window-tree` and `walk-window-subtree`" - a
      ;; pre-order, depth-first walk of the siblings starting at WINDOW,
      ;; descending into the children of an internal window. SUB-ONLY
      ;; walks only the subtree rooted at WINDOW, not its siblings.
      ;;--------------------------------------------------------------
      (let ((sub-only (window--opt args 0)))
        (let loop ((w window))
          (when w
            (let ((buffer (window-buffer w)))
              (when (or buffer any) (fun w))
              (unless buffer
                (walk-window-tree-1 fun (window-left-child w) any)
                (walk-window-tree-1 fun (window-top-child w) any))
              (unless sub-only
                (loop (window-next-sibling w))))))))

    (define (walk-window-tree fun . args)
      ;; GNU Emacs's `walk-window-tree` (`window.el:614`): "Run function
      ;; FUN on each live window of FRAME" - with ANY, on all live and
      ;; internal windows - and with MINIBUF deciding about the
      ;; minibuffer window exactly as `window-list`'s argument does: t
      ;; means always, nil means only while it is active, and neither
      ;; means never.
      ;;--------------------------------------------------------------
      (let* ((frame (or (window--opt args 0) (selected-frame)))
             (any (window--opt args 1))
             (minibuf (window--opt args 2))
             (root (frame-root-window frame))
             (mini (frame-minibuffer-window frame)))
        (unless (eq? root mini)
          (walk-window-tree-1 fun root any))
        (when (and (window-live-p mini)
                   (eq? (window-frame mini) frame)
                   (or (eq? minibuf #t)
                       (and (not minibuf) (minibuffer-window-active-p mini))))
          (fun mini))))

    (define (window-child-count window)
      ;; GNU Emacs's `window-child-count` (`window.el:325`): "Return
      ;; number of WINDOW's child windows."
      ;;--------------------------------------------------------------
      (let ((count 0)
            (w (and (window-type? window) (window-child window))))
        (let loop ((w w))
          (when w
            (set! count (+ count 1))
            (loop (window-next-sibling w))))
        count))

    (define (window-main-window . args)
      ;; GNU Emacs's `window-main-window` (`window.el:914`): "Return the
      ;; main window of specified FRAME. If FRAME has no side windows,
      ;; return FRAME's root window. Otherwise, return either an internal
      ;; non-side window such that all other non-side windows on FRAME
      ;; descend from it, or the single live non-side window of FRAME."
      ;;
      ;; `window-side` is a window parameter (`display-buffer-in-side-
      ;; window` sets it, and `split-window` propagates it for
      ;; `window-combination-resize` `side`), so the walk finds the main
      ;; window whenever side windows exist and answers the root
      ;; otherwise.
      ;;--------------------------------------------------------------
      (let ((frame (or (window--opt args 0) (selected-frame)))
            (main #f))
        (walk-window-tree
         (lambda (window)
           (when (and (not (window-parameter window 'window-side))
                      (or (let ((sibling (window-prev-sibling window)))
                            (and sibling
                                 (window-parameter sibling 'window-side)))
                          (let ((sibling (window-next-sibling window)))
                            (and sibling
                                 (window-parameter sibling 'window-side)))))
             (set! main window)))
         frame #t 'nomini)
        (or main (frame-root-window frame))))

    (define (walk-window-subtree fun . args)
      ;; GNU Emacs's `walk-window-subtree` (`window.el:632`): "Run
      ;; function FUN on the subtree of windows rooted at WINDOW", live
      ;; windows only unless ANY.
      ;;
      ;; It is `walk-window-tree-1` with SUB-ONLY, which is how Emacs
      ;; spells it too - the sub-only walk also applies FUN to the root
      ;; when it is internal and ANY is set, which is what the C's
      ;; `(when (or buffer any) ...)` does.
      ;;--------------------------------------------------------------
      (let ((window (window-normalize-window (window--opt args 0)))
            (any (window--opt args 1)))
        (walk-window-tree-1 fun window any #t)))

    (define (window--check . args)
      ;; GNU Emacs's `window--check` (`window.el:1390`) checks side and
      ;; atomic windows. Atomic windows are not carried (the
      ;; `window-atom` parameter is read by nothing here), so only the
      ;; side half runs.
      ;;--------------------------------------------------------------
      (window--sides-check (window-normalize-frame (window--opt args 0)))
      #t)

    ;;------------------------------------------------------------------
    ;; Window states - `window.el:6370`
    ;;
    ;; A window state is the layout of a frame's windows as plain data:
    ;; the tree's shape, each window's size in pixels and as a fraction
    ;; of its parent, and the buffer, point and start it was showing.
    ;; `window-state-get` records one and `window-state-put` restores it
    ;; - into the same frame or into another - which is what a tab in
    ;; `tab-bar.el` stores and what a desktop file would.
    ;;------------------------------------------------------------------

    (define (window--state-ref key list)
      ;; `(cdr (assq KEY LIST))` with Elisp's nil: `#f` when the entry is
      ;; missing, where `(cdr #f)` would raise.
      ;;--------------------------------------------------------------
      (let ((entry (window--state-assq key list)))
        (and entry (cdr entry))))

    (define (window--state-assq key list)
      ;; Emacs's `(assq KEY LIST)` as it behaves on a window state or a
      ;; node of one. A node is its type symbol consed onto its alist, so
      ;; the entries sit one cons deeper than a plain alist's and the C's
      ;; `Fassq` - which compares `XCAR (XCAR (tail))` - reaches them;
      ;; Scheme's `assq` would instead try `(car 'leaf)`. The pair test
      ;; here is what the C's `XCAR` of a non-cons silently answers nil
      ;; for.
      ;;--------------------------------------------------------------
      (let loop ((tail list))
        (cond ((not (pair? tail)) #f)
              ((and (pair? (car tail)) (eq? (car (car tail)) key)) (car tail))
              (else (loop (cdr tail))))))

    (define (window--state-normalize-buffer-name buffer)
      ;; GNU Emacs's `window--state-normalize-buffer-name`
      ;; (`window.el:6370`): a buffer's name, which is what a state
      ;; written to a file can record - a buffer object does not survive
      ;; the write.
      ;;--------------------------------------------------------------
      (if (string? buffer) buffer (buffer-name buffer)))

    (define (window--state-get-1 window writable)
      ;; GNU Emacs's `window--state-get-1` (`window.el:6381`): the
      ;; subtree at WINDOW as the type symbol followed by the alist of
      ;; what is recorded, and then the states of the children when
      ;; WINDOW is internal.
      ;;
      ;; WRITABLE non-nil means the state must survive a round trip
      ;; through a file: point and start are recorded as positions rather
      ;; than markers, and only the parameters declared `writable` are
      ;; kept.
      ;;--------------------------------------------------------------
      (let* ((type (cond ((window-top-child window) 'vc)
                         ((window-left-child window) 'hc)
                         (else 'leaf)))
             (buffer (window-buffer window))
             (selected (eq? window (selected-window)))
             (next-buffers
              (if (window-live-p window)
                  (delq #f (map (lambda (buffer)
                                  (and (buffer-live-p buffer) buffer))
                                (window-next-buffers window)))
                  '()))
             (prev-buffers
              (if (window-live-p window)
                  (delq #f (map (lambda (entry)
                                  (and (buffer-live-p (car entry)) entry))
                                (window-prev-buffers window)))
                  '()))
             (head
              (append
               (list type)
               (if (window-next-sibling window) '() (list (cons 'last #t)))
               (list (cons 'pixel-width (window-pixel-width window))
                     (cons 'pixel-height (window-pixel-height window))
                     (cons 'total-width (window-total-width window))
                     (cons 'total-height (window-total-height window))
                     (cons 'normal-height (window-normal-size window #f))
                     (cons 'normal-width (window-normal-size window #t)))
               (if (window-live-p window)
                   '()
                   (list (cons 'combination-limit (window-combination-limit window))))
               ;; **The accumulator is `acc`, not `list`**: Emacs's
               ;; `let` binds a variable named `list` and builds its
               ;; answer with a backquote, but here `list` is the
               ;; procedure, and a variable of that name shadows it -
               ;; `(list (cons 'parameters list))` would then apply the
               ;; accumulator. (It did, as soon as a window carried any
               ;; parameter at all.)
               (let ((parameters (window-parameters window))
                     (acc '()))
                 ;; "Make copies of those window parameters whose
                 ;; persistence property is `writable' if WRITABLE is
                 ;; non-nil and non-nil if WRITABLE is nil."
                 (for-each
                  (lambda (par)
                    ;; `(cdr (assq ...))` on a miss is nil in Elisp; the
                    ;; empty list here has to be spelled out.
                    (let ((entry (assq (car par) (*window-persistent-parameters*))))
                      (let ((pers (and entry (cdr entry))))
                        (when (and pers (or (not writable) (eq? pers 'writable)))
                          (set! acc (cons (cons (car par) (cdr par)) acc))))))
                  parameters)
                 ;; "Add `clone-of` parameter if necessary."
                 (let ((entry (assq 'clone-of (*window-persistent-parameters*))))
                   (let ((pers (and entry (cdr entry))))
                     (when (and pers (or (not writable) (eq? pers 'writable))
                                (not (assq 'clone-of acc)))
                       (set! acc (cons (cons 'clone-of window) acc)))))
                 (if (pair? acc) (list (cons 'parameters acc)) '()))
               (if buffer
                   ;; "All buffer related things go in here."
                   (let ((point (window-point window))
                         (start (window-start window)))
                     (list
                      (cons 'buffer
                            (cons (if writable
                                      (window--state-normalize-buffer-name buffer)
                                      buffer)
                                  (list
                                   (cons 'selected selected)
                                   (cons 'hscroll (window-hscroll window))
                                   (cons 'fringes (window-fringes window))
                                   (cons 'margins (window-margins window))
                                   (cons 'scroll-bars (window-scroll-bars window))
                                   (cons 'vscroll (window-vscroll window))
                                   (cons 'dedicated (window-dedicated-p window))
                                   (cons 'point
                                         (if writable
                                             point
                                             (with-current-buffer buffer
                                               (copy-marker point))))
                                   (cons 'start
                                         (if writable
                                             start
                                             (with-current-buffer buffer
                                               (copy-marker start)))))))))
                   '())
               (if (pair? next-buffers)
                   (list (cons 'next-buffers
                               (if writable
                                   (map window--state-normalize-buffer-name next-buffers)
                                   next-buffers)))
                   '())
               (if (pair? prev-buffers)
                   (list (cons 'prev-buffers
                               (if writable
                                   (map (lambda (entry)
                                          (list (window--state-normalize-buffer-name (car entry))
                                                (marker-position (cadr entry))
                                                (marker-position (list-ref entry 2))))
                                        prev-buffers)
                                   prev-buffers)))
                   '())))
             (tail
              (if (memq type '(vc hc))
                  (let loop ((window (window-child window)) (list '()))
                    (cond ((not window) (reverse list))
                          (else (loop (window-next-sibling window)
                                      (cons (window--state-get-1 window writable) list)))))
                  '())))
        (append head tail)))

    (define (window-state-get . args)
      ;; GNU Emacs's `window-state-get` (`window.el:6461`): "Return state
      ;; of WINDOW as a Lisp object." The car is the constraints on the
      ;; size of WINDOW - the minimum sizes the state can be restored at
      ;; under each IGNORE - and the cdr is the subtree.
      ;;
      ;; **Markers and buffers, not positions and names**: WRITABLE is
      ;; nil by default, and a state that stays in memory can name the
      ;; buffer object itself and mark its point with markers, so an edit
      ;; between the save and the restore moves the point with the text.
      ;;--------------------------------------------------------------
      (let ((window (or (window--opt args 0) (frame-root-window)))
            (writable (window--opt args 1)))
        (unless (window-valid-p window)
          (error "~a is not a live or internal window" window))
        (cons
         (list (cons 'min-height (window-min-size window))
               (cons 'min-width (window-min-size window #t))
               (cons 'min-height-ignore (window-min-size window #f #t))
               (cons 'min-width-ignore (window-min-size window #t #t))
               (cons 'min-height-safe (window-min-size window #f 'safe))
               (cons 'min-width-safe (window-min-size window #t 'safe))
               (cons 'min-pixel-height (window-min-size window #f #f #t))
               (cons 'min-pixel-width (window-min-size window #t #f #t))
               (cons 'min-pixel-height-ignore (window-min-size window #f #t #t))
               (cons 'min-pixel-width-ignore (window-min-size window #t #t #t))
               (cons 'min-pixel-height-safe (window-min-size window #f 'safe #t))
               (cons 'min-pixel-width-safe (window-min-size window #t 'safe #t)))
         (window--state-get-1 window writable))))

    (define window-state-put-list '())
    (define window-state-put-stale-windows '())
    (define window-state-put-kept-windows '())
    (define window-state-put-selected-window #f)
    ;; ^ GNU Emacs's four `defvar`s (`window.el:6449`), which
    ;; `window-state-put` and its two helpers pass state through. Read
    ;; and `set!`-ed, never `let`-bound, so plain variables.

    (define (window--state-put-1 state window ignore totals pixelwise)
      ;; GNU Emacs's `window--state-put-1` (`window.el:6534`): rebuild
      ;; the tree under WINDOW from STATE, splitting for every child but
      ;; the last.
      ;;
      ;; **"Make sure to make a new parent window for a horizontal or
      ;; vertical combination embedded in one of the same type"**
      ;; (`window.el:6552`, Bug#50867 and Bug#64405): the state records
      ;; the combination the node belongs to, and a node whose children
      ;; would otherwise be flattened into its own parent by
      ;; `split-window`'s sibling rule gets a parent of its own.
      ;;--------------------------------------------------------------
      (let ((type (car state)))
        (set! state (cdr state))
        (cond
         ((eq? type 'leaf)
          ;; "For a leaf window just add unprocessed entries to
          ;; `window-state-put-list'."
          (set! window-state-put-list (cons (cons window state) window-state-put-list)))
         ((memq type '(vc hc))
          (let* ((horizontal (eq? type 'hc))
                 (total (window-size window horizontal pixelwise))
                 (first #t)
                 (window-combination-limit
                  (and (or (eq? (window--state-ref 'combination-limit state) #t)
                           (and horizontal (window-combined-p window #t))
                           (and (not horizontal) (window-combined-p window)))
                       #t))
                 (new #f))
            (parameterize ((*window-combination-limit* window-combination-limit))
            (for-each
             (lambda (item)
               ;; "Find the next child window. WINDOW always points to the
               ;; real window that we want to fill with what we find here."
               (when (memq (car item) '(leaf vc hc))
                 (if (window--state-assq 'last item)
                     ;; "The last child window."
                     (set! new #f)
                     ;; "Not the last child window, prepare for splitting
                     ;; WINDOW. SIZE is the new (and final) size of the old
                     ;; window."
                     (let ((size
                            (if totals
                                ;; "Use total size."
                                (cdr (window--state-assq
                                      (if horizontal 'pixel-width 'pixel-height)
                                      item))
                                ;; "Use normalized size and round."
                                (inexact->exact
                                 (round (* total
                                           (cdr (window--state-assq
                                                 (if horizontal 'normal-width 'normal-height)
                                                 item))))))))
                       ;; "Use safe sizes, we try to resize later."
                       (set! size
                             (max size
                                  (if horizontal
                                      (* window-safe-min-width
                                         (if pixelwise
                                             (frame-char-width (window-frame window))
                                             1))
                                      (* window-safe-min-height
                                         (if pixelwise
                                             (frame-char-height (window-frame window))
                                             1)))))
                       (if (window-sizable-p window (- size) horizontal 'safe pixelwise)
                           (begin
                             (set! new (split-window-no-error window size horizontal pixelwise)))
                           ;; "Give up if we can't resize window down to
                           ;; safe sizes."
                           (error "Cannot resize window ~a" window))
                       (when first
                         (set! first #f)
                         ;; "When creating the first child window add for
                         ;; parent unprocessed entries to
                         ;; `window-state-put-list'."
                         (set! window-state-put-list
                               (cons (cons (window-parent window) state)
                                     window-state-put-list)))))
                 ;; "Now process the current window (either the one we've
                 ;; just split or the last child of its parent)."
                 (window--state-put-1 item window ignore totals pixelwise)
                 ;; "Continue with the last window split off."
                 (set! window new)))
             state)))))))

    (define (window--state-put-2 ignore pixelwise)
      ;; GNU Emacs's `window--state-put-2` (`window.el:6591`): give every
      ;; window its parameters, its buffer and its sizes.
      ;;--------------------------------------------------------------
      (for-each
       (lambda (item)
         (let* ((window (car item))
                (combination-limit (window--state-ref 'combination-limit item))
                (parameters (window--state-ref 'parameters item))
                (state (window--state-ref 'buffer item))
                (next-buffers (window--state-ref 'next-buffers item))
                (prev-buffers (window--state-ref 'prev-buffers item)))
           (when combination-limit
             (set-window-combination-limit window combination-limit))
           ;; "Reset window's parameters and assign saved ones."
           (for-each
            (lambda (parameter)
              (set-window-parameter window (car parameter) #f))
            (window-parameters window))
           (when parameters
             (for-each
              (lambda (parameter)
                (set-window-parameter window (car parameter) (cdr parameter)))
              parameters))
           ;; "Process buffer related state."
           (when state
             (let* ((old-buffer-or-name (car state))
                    (buffer (get-buffer old-buffer-or-name))
                    (state (cdr state))
                    (dedicated (window--state-ref 'dedicated state)))
               (if (buffer-live-p buffer)
                   (with-current-buffer buffer
                     (set-window-buffer! window buffer)
                     (set-window-hscroll! window (window--state-ref 'hscroll state))
                     (let ((fringes (window--state-ref 'fringes state)))
                       (set-window-fringes window (car fringes) (cadr fringes)))
                     (let ((margins (window--state-ref 'margins state)))
                       (set-window-margins window (car margins) (cdr margins)))
                     (let ((scroll-bars (window--state-ref 'scroll-bars state)))
                       (set-window-scroll-bars
                        window (car scroll-bars) (list-ref scroll-bars 2)
                        (list-ref scroll-bars 3) (list-ref scroll-bars 5)
                        (list-ref scroll-bars 6)))
                     (set-window-vscroll window (window--state-ref 'vscroll state))
                     ;; "Adjust vertically."
                     (if (or (memq (buffer-local-value buffer 'window-size-fixed #f)
                                   '(t height))
                             (window-preserved-size window))
                         ;; "A fixed height window, try to restore the
                         ;; original size."
                         (let ((delta (- (cdr (window--state-assq
                                               (if pixelwise 'pixel-height 'total-height)
                                               item))
                                         (window-size window #f pixelwise))))
                           (when (window--resizable-p window delta #f #f #f #f #f pixelwise)
                             (window-resize window delta #f #f pixelwise)))
                         ;; "Else check whether the window is not high enough."
                         (let* ((min-size (window-min-size window #f ignore pixelwise))
                                (delta (- min-size (window-size window #f pixelwise))))
                           (when (and (> delta 0)
                                      (window--resizable-p window delta #f ignore #f #f #f pixelwise))
                             (window-resize window delta #f ignore pixelwise))))
                     ;; "Adjust horizontally."
                     (if (or (memq (buffer-local-value buffer 'window-size-fixed #f)
                                   '(t width))
                             (window-preserved-size window #t))
                         (let ((delta (- (cdr (window--state-assq
                                               (if pixelwise 'pixel-width 'total-width)
                                               item))
                                         (window-size window #t pixelwise))))
                           (when (window--resizable-p window delta #t #f #f #f #f pixelwise)
                             (window-resize window delta #t #f pixelwise)))
                         (let* ((min-size (window-min-size window #t ignore pixelwise))
                                (delta (- min-size (window-size window #t pixelwise))))
                           (when (and (> delta 0)
                                      (window--resizable-p window delta #t ignore #f #f #f pixelwise))
                             (window-resize window delta #t ignore pixelwise))))
                     ;; "Set dedicated status."
                     (set-window-dedicated-p window dedicated)
                     ;; "Install positions (maybe we should do this after
                     ;; all windows have been created and sized)."
                     (guard (e (#t #f))
                       (set-window-start! window
                                          (let ((start (window--state-ref 'start state)))
                                            (if (markerp start) (marker-position start) start)))
                       (set-window-point! window
                                          (let ((point (window--state-ref 'point state)))
                                            (if (markerp point) (marker-position point) point))))
                     ;; "Select window if it's the selected one.")
                     (when (window--state-ref 'selected state)
                       (select-window window)
                       (set! window-state-put-selected-window window))
                     (set-window-next-buffers
                      window
                      (delq #f (map (lambda (buffer)
                                      (set! buffer (get-buffer buffer))
                                      (and (buffer-live-p buffer) buffer))
                                    (or next-buffers '()))))
                     (set-window-prev-buffers
                      window
                      (delq #f (map (lambda (entry)
                                      (let ((buffer (get-buffer (list-ref entry 0)))
                                            (m1 (list-ref entry 1))
                                            (m2 (list-ref entry 2)))
                                        (and (buffer-live-p buffer)
                                             (list buffer
                                                   (if (markerp m1) m1
                                                       (set-marker (make-marker) m1 buffer))
                                                   (if (markerp m2) m2
                                                       (set-marker (make-marker) m2 buffer))))))
                                    (or prev-buffers '())))))
                   (unless (window-minibuffer-p window)
                     ;; "Preferably show a buffer previously shown in this
                     ;; window."
                     (switch-to-prev-buffer window)
                     (cond
                      ((procedure? (*window-restore-killed-buffer-windows*))
                       (let* ((start (window--state-ref 'start state))
                              (start-pos (if (markerp start) (marker-last-position start) start))
                              (point (window--state-ref 'point state))
                              (point-pos (if (markerp point) (marker-last-position point) point)))
                         (set! window-state-put-kept-windows
                               (cons (list window old-buffer-or-name
                                           start-pos point-pos dedicated #f)
                                     window-state-put-kept-windows))))
                      ((or (and dedicated
                                (eq? (*window-restore-killed-buffer-windows*) 'dedicated))
                           (memq (*window-restore-killed-buffer-windows*) '(#f delete)))
                       ;; "Try to delete the window."
                       (set! window-state-put-stale-windows
                             (cons window window-state-put-stale-windows)))
                      (else #f))
                     (set-window-dedicated-p window #f)))))))
       window-state-put-list))

    (define (window-state-put state . args)
      ;; GNU Emacs's `window-state-put` (`window.el:6769`): "Put window
      ;; state STATE into WINDOW."
      ;;
      ;; IGNORE non-nil means ignore minimum window sizes and fixed size
      ;; restrictions; IGNORE `safe` means windows may go as small as
      ;; `window-safe-min-*`. `window-restore-killed-buffer-windows`
      ;; decides what happens to a window whose saved buffer was killed.
      ;;--------------------------------------------------------------
      (set! window-state-put-stale-windows '())
      (set! window-state-put-kept-windows '())
      (let ((window (window--opt args 0))
            (ignore (window--opt args 1)))
        ;; "When WINDOW is internal or nil, reduce it to a live one, then
        ;; create a new window on the same frame to put STATE into."
        (unless (window-live-p window)
          (let ((root window))
            (set! window
                  (if root
                      (let walk ((w root))
                        (cond ((not w) (selected-window))
                              ((and (window-live-p w)
                                    (not (window-parameter w 'window-side)))
                               w)
                              (else
                               (or (and (pair? (window-children w)) (walk (window-child w)))
                                   (walk (window-next-sibling w))))))
                      (selected-window)))
            ;; `delete-other-windows-internal`: make WINDOW the frame's
            ;; only window before the new one is made beside it.
            (when (window-live-p window)
              (delete-other-windows window))
            ;; "Create a new window to replace the existing one."
            ;; `(prog1 (split-window window window-safe-min-width t)
            ;;        (delete-window window))`: the OLD window is the one
            ;; deleted, so that the new one is what the state is put
            ;; into.
            (let ((new (guard (e (#t #f))
                         (split-window window window-safe-min-width #t))))
              (when new
                (let ((old window))
                  (set! window new)
                  (delete-window old))))))
        (set-window-dedicated-p window #f)
        (let* ((frame (window-frame window))
               (head (car state))
               ;; "We check here (1) whether the total sizes of root window
               ;; of STATE and that of WINDOW are equal so we can avoid
               ;; calculating new sizes, and (2) if we do have to resize
               ;; whether we can do so without violating size
               ;; restrictions."
               (pixelwise (and (window--state-ref 'pixel-width state)
                               (window--state-ref 'pixel-height state)))
               (totals (or (and pixelwise
                                (= (window-pixel-width window)
                                   (window--state-ref 'pixel-width state))
                                (= (window-pixel-height window)
                                   (window--state-ref 'pixel-height state)))
                           (and (= (window-total-width window)
                                   (window--state-ref 'total-width state))
                                (= (window-total-height window)
                                   (window--state-ref 'total-height state)))))
               (min-height (cdr (assq (if pixelwise 'min-pixel-height 'min-height) head)))
               (min-width (cdr (assq (if pixelwise 'min-pixel-width 'min-width) head))))
          (when (and (not totals)
                     (or (> min-height (window-size window #f pixelwise))
                         (> min-width (window-size window #t pixelwise)))
                     (or (not ignore)
                         (begin
                           (set! min-height
                                 (cdr (assq (if pixelwise
                                                'min-pixel-height-ignore
                                                'min-height-ignore)
                                            head)))
                           (set! min-width
                                 (cdr (assq (if pixelwise
                                                'min-pixel-width-ignore
                                                'min-width-ignore)
                                            head)))
                           (or (> min-height (window-size window #f pixelwise))
                               (> min-width (window-size window #t pixelwise)))
                           (or (not (eq? ignore 'safe))
                               (begin
                                 (set! min-height
                                       (cdr (assq (if pixelwise
                                                      'min-pixel-height-safe
                                                      'min-height-safe)
                                                  head)))
                                 (set! min-width
                                       (cdr (assq (if pixelwise
                                                      'min-pixel-width-safe
                                                      'min-width-safe)
                                                  head)))
                                 (or (> min-height (window-size window #f pixelwise))
                                     (> min-width (window-size window #t pixelwise))))))))
            (error "Window ~a too small to accommodate state" window))
          (set! state (cdr state))
          (set! window-state-put-list '())
          (set! window-state-put-selected-window #f)
          ;; "Work on the windows of a temporary buffer to make sure that
          ;; splitting proceeds regardless of any buffer local values of
          ;; `window-size-fixed`."
          (with-temp-buffer
            (set-window-buffer! window (current-buffer))
            (window--state-put-1 state window #f totals pixelwise)
            (window--state-put-2 ignore pixelwise))

          (when (window-live-p window-state-put-selected-window)
            (select-window window-state-put-selected-window))
          (let loop ((stale window-state-put-stale-windows))
            (when (pair? stale)
              (let ((window (car stale)))
                ;; "Avoid that `window-deletable-p' throws an error if
                ;; window was already deleted when exiting
                ;; `with-temp-buffer' above."
                (when (and (window-valid-p window)
                           (eq? (window-deletable-p window) #t))
                  (delete-window window)))
              (loop (cdr stale))))
          (when (procedure? (*window-restore-killed-buffer-windows*))
            ((*window-restore-killed-buffer-windows*)
             frame window-state-put-kept-windows 'state)
            (set! window-state-put-kept-windows '()))
          (window--check frame))))

    (define (window-swap-states . args)
      "Swap the states of live windows WINDOW-1 and WINDOW-2.
WINDOW-1 must specify a live window and defaults to the selected
one.  WINDOW-2 must specify a live window and defaults to the
window following WINDOW-1 in the cyclic ordering of windows,
excluding minibuffer windows and including live windows on all
visible frames.

Optional argument SIZE non-nil means to try swapping the sizes of
WINDOW-1 and WINDOW-2 as well.  A value of `height' means to swap
heights only, a value of `width' means to swap widths only, while
t means to swap both widths and heights, if possible.  Frames are
not resized by this function."
      ;; GNU Emacs's `window-swap-states` (`window.el:6917').  The sizes
      ;; are `window-text-width`/`-height`, whose PIXELWISE form is the
      ;; cell count here (see their note in frame.scm).
      ;;--------------------------------------------------------------
      ;; Emacs's `(&optional window-1 window-2 size)': SIZE is the third
      ;; argument. It used to read the *second* - the window - which
      ;; then made every swap run the size branch with nil widths and
      ;; compare a number with #f.
      (let ((window-1 (window-normalize-window
                       (and (pair? args) (car args)) #t))
            (window-2 (and (pair? args) (cadr args)))
            (size (and (pair? args) (pair? (cdr args)) (pair? (cddr args))
                       (caddr args))))
        (if window-2
            (unless (window-live-p window-2)
              (error "~a is not a live window" window-2))
            (set! window-2 (next-window window-1 'nomini 'visible)))
        (unless (eq? window-1 window-2)
          (let* ((height (memq size '(t height)))
                 (width (memq size '(t width)))
                 (state-1 (window-state-get window-1))
                 (width-1 (and width (window-text-width window-1 #t)))
                 (height-1 (and height (window-text-height window-1 #t)))
                 (state-2 (window-state-get window-2))
                 (width-2 (and width (window-text-width window-2 #t)))
                 (height-2 (and height (window-text-height window-2 #t)))
                 (old #f)
                 (preserved #f))
            ;; Swap basic states.
            (window-state-put state-1 window-2 #t)
            (window-state-put state-2 window-1 #t)
            ;; Swap overlays with `window' property.
            (with-current-buffer (window-buffer window-1)
              (dolist (overlay (overlays-in (point-min) (point-max)))
                (let ((window (overlay-get overlay 'window)))
                  (cond
                   ((not window) #f)
                   ((eq? window window-1)
                    (overlay-put overlay 'window window-2))
                   ((eq? window window-2)
                    (overlay-put overlay 'window window-1))))))
            (unless (eq? (window-buffer window-1) (window-buffer window-2))
              (with-current-buffer (window-buffer window-2)
                (dolist (overlay (overlays-in (point-min) (point-max)))
                  (let ((window (overlay-get overlay 'window)))
                    (cond
                     ((not window) #f)
                     ((eq? window window-1)
                      (overlay-put overlay 'window window-2))
                     ((eq? window window-2)
                      (overlay-put overlay 'window window-1)))))))
            ;; Try to swap window sizes.
            (when size
              (unless (= (begin (set! old (window-text-width window-1 #t))
                                old)
                         width-2)
                (window-resize-no-error window-1 (- width-2 old) #t #t #t))
              (unless (= (begin (set! old (window-text-width window-2 #t))
                                old)
                         width-1)
                (set! preserved (window-preserved-size window-1 #t))
                (window-preserve-size window-1 #t #t)
                (window-resize-no-error window-2 (- width-1 old) #t #t #t)
                (window-preserve-size window-1 #t preserved))
              (unless (= (begin (set! old (window-text-height window-1 #t))
                                old)
                         height-2)
                (window-resize-no-error window-1 (- height-2 old) #f #t #t))
              (unless (= (begin (set! old (window-text-height window-2 #t))
                                old)
                         height-1)
                (set! preserved (window-preserved-size window-1))
                (window-preserve-size window-1 #f #t)
                (window-resize-no-error window-2 (- height-1 old) #f #t #t)
                (window-preserve-size window-1 #f preserved)))))))

    (define (window-state-buffers state)
      ;; GNU Emacs's `window-state-buffers` (`window.el:6900`): "Return
      ;; all buffers saved to the given window state STATE."
      ;;--------------------------------------------------------------
      (let ((buffer (let ((entry (window--state-assq 'buffer state)))
                      (and entry (cadr entry))))
            (buffers (let loop ((items (if (pair? (car state))
                                           (list (cdr state))
                                           (cdr state)))
                                (acc '()))
                       (cond ((null? items) (reverse acc))
                             ((memq (car (car items)) '(leaf vc hc))
                              (loop (cdr items)
                                    (append (reverse (window-state-buffers (car items)))
                                            acc)))
                             (else (loop (cdr items) acc))))))
        (if buffer (cons buffer buffers) buffers)))

    ;; The frame-resize seam (`frame.scm`'s
    ;; `*resize-frame-windows-function*`): `change_frame_size` is
    ;; `dispnew.c`'s and this tree's version is `frame.scm`'s, while the
    ;; resize engine is `window.el`'s and lives here - so the call goes
    ;; through the seam, installed as this library loads.
    (*resize-frame-windows-function* resize-frame-windows)
    (*window-pixel-to-total-function* window--pixel-to-total)
    ;; ...and `grow_mini_window`'s: the root gives the minibuffer its
    ;; pixels through the same resize engine.
    (*window--resize-root-window-vertically-function*
     window--resize-root-window-vertically)

    ;; `other-buffer`'s scratch fallback. GNU Emacs's `Fother_buffer`
    ;; calls the Lisp function `get-scratch-buffer-create`, whose port is
    ;; `startup.scm`'s; `buffer.scm` is below this library, so it asks
    ;; through its own seam and this chains to the one above. Until
    ;; `startup.scm` loads, a bare `*scratch*` is made, which is what the
    ;; C would do with no function to call.
    (*other-buffer-scratch-function*
     (lambda ()
       (if (*get-scratch-buffer-create-function*)
           ((*get-scratch-buffer-create-function*))
           (get-buffer-create *scratch-buffer-name*))))

    (define-custom scroll-error-top-bottom #f
      "Move point to top/bottom of buffer before signaling a scrolling error.
A value of nil means just signal an error if no more scrolling possible.
A value of t means point moves to the beginning or the end of the buffer
\(depending on scrolling direction) when no more scrolling possible.
When point is already on that position, then signal an error."
      :type 'boolean :group 'windows :version "24.1")
    ;; ^ GNU Emacs's `scroll-error-top-bottom' (`window.el:10956'). The
    ;; scroll commands' use of it is not carried here; View mode's
    ;; `view-really-at-end` reads it (`view.el:701`) and that is the
    ;; reader this option has today.

    (define (quit-windows-on . args)
      ;; GNU Emacs's `quit-windows-on` (`window.el:5601`): "Quit all
      ;; windows showing BUFFER-OR-NAME."
      ;;
      ;; `bury-buffer-internal` is buffer.c's C function here - the
      ;; effect is `(bury-buffer)` on that buffer, which is what the
      ;; C does without the display bookkeeping this tree does not
      ;; have (no window-local buffer lists beyond `prev-buffers`).
      ;;--------------------------------------------------------------
      (let* ((buffer-or-name (if (pair? args) (car args) #f))
             (kill (if (and (pair? args) (pair? (cdr args))) (cadr args) #f))
             (frame (if (and (pair? args) (pair? (cdr args)) (pair? (cddr args)))
                        (caddr args) #f))
             (buffer (cond ((not buffer-or-name) (current-buffer))
                           ((bufferp buffer-or-name) buffer-or-name)
                           (else (get-buffer buffer-or-name))))
             (frames (cond ((not frame) #t) ((eq? frame #t) #f) (else frame))))
        (for-each
         (lambda (window)
           (if (eq? (window-buffer window) buffer)
               (begin
                 (with-current-buffer buffer
                   (run-hooks *quit-window-hook*))
                 (quit-restore-window
                  window (if kill 'killing 'burying))))
           (if (window-live-p window)
               (unrecord-window-buffer window buffer #t)))
         (window-list-1 #f #f frames))
        (cond ((not (buffer-live-p buffer)) #f)
              (kill (%kill-buffer buffer))
              (else (with-current-buffer buffer (bury-buffer))))))

    ;; Emacs resolves an action's function names through its obarray;
    ;; here the registry is filled with the built-in action functions as
    ;; the library loads.  `display-buffer-same-window` is among them:
    ;; `display-buffer--run-action-functions` runs it like any other
    ;; action function, and the fallback's first step
    ;; (`display-buffer--maybe-same-window`) is what answers for a
    ;; `same-window-p` name.
    (register-display-buffer-action!
     'display-buffer-same-window display-buffer-same-window)
    (register-display-buffer-action!
     'display-buffer-reuse-window display-buffer-reuse-window)
    (register-display-buffer-action!
     'display-buffer-pop-up-window display-buffer-pop-up-window)
    (register-display-buffer-action!
     'display-buffer-pop-up-frame display-buffer-pop-up-frame)
    (register-display-buffer-action!
     'display-buffer-in-previous-window display-buffer-in-previous-window)
    (register-display-buffer-action!
     'display-buffer-use-some-window display-buffer-use-some-window)
    (register-display-buffer-action!
     'display-buffer-below-selected display-buffer-below-selected)
    (register-display-buffer-action!
     'display-buffer-in-side-window display-buffer-in-side-window)
    (register-display-buffer-action!
     'display-buffer-in-direction display-buffer-in-direction)
    (register-display-buffer-action!
     'display-buffer-no-window display-buffer-no-window)
    (register-display-buffer-action!
     'display-buffer-at-bottom display-buffer-at-bottom)
    (register-display-buffer-action!
     'display-buffer--maybe-at-bottom display-buffer--maybe-at-bottom)

    (define *overflow-newline-into-fringe-function*
      (make-parameter (lambda () #t)))
    ;; ^ a seam: `overflow-newline-into-fringe` lives in `(schemacs
    ;; fringe)`, which imports this library.

    (define (window-max-chars-per-line . args)
      "Return the number of characters that can be displayed on one line in WINDOW.
WINDOW is optional and defaults to the selected one.  **Named
departure**: `line-number-display-width` is not carried, so the
line-number term is zero; this tree's `window-font-width` is the
frame's cell width, so `window-body-width` is already the character
count."
      (let* ((window (if (and (pair? args) (car args))
                         (window-normalize-window (car args) #t)
                         (selected-window)))
             (ncols (window-body-width window))
             (fringes (window-fringes window))
             (lfringe (car fringes))
             (rfringe (cadr fringes)))
        (if (and (display-graphic-p)
                 ((*overflow-newline-into-fringe-function*))
                 (not (eq? lfringe 0))
                 (not (eq? rfringe 0)))
            ncols
            (- ncols 1))))

    (define (window-screen-lines)
      "Return the number of screen lines in the text area of the selected window.
This tree is a cell grid, so the answer is the window's body height as
a float; the C divides the pixel edges by the default line height."
      (exact->inexact (window-body-height (selected-window))))

    ;;----------------------------------------------------------------
    ;; The generalized-variable places of this file - see the note in
    ;; `frame.scm`; `gv.el` registers them in gv.el itself.
    ;;----------------------------------------------------------------

    (gv-define-simple-setter window-hscroll set-window-hscroll!)
    (gv-define-simple-setter window-prev-buffers set-window-prev-buffers)
    (gv-define-simple-setter window-next-buffers set-window-next-buffers)



    ))
