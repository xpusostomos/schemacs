(define-library (schemacs xdisp)
  ;; This library mirrors GNU Emacs's `xdisp.c': the redisplay. It draws
  ;; each window's rows of text, its mode line and the vertical border
  ;; beside it, then the echo area, then places the terminal cursor. What
  ;; it draws is derived entirely from state it can reach without knowing
  ;; about editing: the buffers the windows show, where their points are,
  ;; and the frame's echo area.
  ;;
  ;; Two things make that true, and both are why this library comes when
  ;; it does. The echo area is the frame's minibuffer *window*, drawn by
  ;; the same window loop as every other window - its buffer is the
  ;; prompt's during a read and the frame's echo buffer otherwise - so the
  ;; renderer has nothing to ask a minibuffer and paints no row by hand.
  ;; And a search match is nothing this library knows about at all: the
  ;; `isearch' and `lazy-highlight' faces reach it as *overlays* on the
  ;; buffer, through the same `attrs-at-buffer-position' every other face
  ;; comes through. A renderer that imported the minibuffer and the search
  ;; would sit in a cycle with them, and this is the knot the layout plan
  ;; cuts here - the search no longer has anything to tell it.
  ;;
  ;; See LAYOUT-PLAN.txt for the rule this library is a step of.

  (import
    (scheme base)
    (scheme case-lambda)
    (scheme char)
    ;; `display' is not in `(scheme base)' - it is `(scheme write)'s - and
    ;; `caddr' is `(scheme cxr)'s. The mode line's evaluator uses both, and
    ;; neither is missed until a mode line is drawn.
    (only (scheme write) display)
    (only (scheme cxr) caddr cadddr cddddr)
    ;; `filter' and `sort' order the overlay strings at a position, as
    ;; `load_overlay_strings' does with qsort.
    ;; `inexact->exact' is `posn-at-x-y''s: a mouse event's
    ;; coordinates arrive as inexact numbers and every cell here
    ;; is an exact one - `pgtk.sld''s `pgtk-ensure-surface!' makes
    ;; the same conversion for the same reason.
    (only (guile) delq filter sort string<? inexact->exact format cdddr
          make-hash-table hash-clear! hash-ref hash-set!
          hashq-set! hashq-ref hashq-remove!
          make-weak-key-hash-table
          ;; `string-pixel-width` measures the widest line of a string
          ;; that holds newlines, as the C's `buffer-text-pixel-size`
          ;; does over the work buffer.
          string-split)
    ;; The display interface: the redisplay draws through these generics
    ;; and never touches a terminal itself. `dispnew.sld' defines them,
    ;; and `term.sld' answers them for the curses terminal.
    (only (schemacs dispnew)
         noninteractive executing-kbd-macro
         ;; `get_window_cursor_type`'s `cursor_in_echo_area`
         ;; (`dispnew.c:7538`, read at `xdisp.c:34825`).
         *cursor-in-echo-area*
          current-display
          ;; `windows_or_buffers_changed` (`xdisp.c`): set by whoever
          ;; changes a face or forces a redisplay, read by the skip below.
          windows-or-buffers-changed? set-windows-or-buffers-changed!
          ;; `update_mode_lines` (`xdisp.c:775`): the cheaper flag, which
          ;; says only that the mode lines and the frame's menu bar have
          ;; to be recomputed. Set by a window or buffer switch; cleared
          ;; with the other one at the end of `redisplay-frames!`.
          update-mode-lines? set-update-mode-lines!
          write-glyphs! draw-box! draw-fringe!
          make-fringe-draw-params
          face-metrics face-text-width smallest-font-height display-cell-size clear-frame-area!
          fill-frame-remainder!
          clear-end-of-line! ensure-surface!
          update-window-begin! update-window-end!
          scroll-window-bits!
          update-begin! update-end!
          cursor-to! set-terminal-cursor!
          window-system-display?
          draw-window-cursor! erase-window-cursor! flush-display!
          ;; `FRAME_RIF (f)->define_frame_cursor` (`xdisp.c:36644`): the
          ;; hole that changes the pointer's shape over an area.
          display-define-frame-cursor
          ;; `FRAME_RIF (f)->draw_vertical_window_border` (`dispextern.h`),
          ;; the one-pixel separator a window-system frame draws between
          ;; side-by-side windows when it has no scroll bars.
          display-draw-vertical-border
          ;; The toolkit's scroll bar, which `set-vertical-scroll-bar`
          ;; creates, moves and sizes once per window per redisplay.
          display-set-window-scroll-bar display-redeem-scroll-bars
          realize-face
          lookup-face
          ;; how many pixels a cell is, which is what turns a mouse
          ;; event's coordinates into the cells the windows are
          ;; measured in - see `posn-at-x-y'.
          column-width line-height)
    ;; the markers, from marker.c's own library
    (only (schemacs marker) markerp marker-position set-marker)
    ;; `make-buffer-string` is `editfns.c:1561`'s and is
    ;; `intervals.scm`'s - it must live below `search.scm`, which
    ;; calls it and cannot import `editfns.scm` (2026-10-13).
    (only (schemacs intervals) make-buffer-string get string-intervals
          find-interval textget *default-text-properties* buffer-intervals
          interval-position interval-length interval-plist next-interval)
    ;; `symbol-value`'s fallback for a minor mode's variable.
    (only (schemacs data) default-value default-boundp)
    
    ;; The line arithmetic is `editfns.c`'s, and it lives there now.
    (only (schemacs editfns)
         *message-log-function*
         buffer-substring-no-properties delete-region goto-char insert
         point point-max point-min
         ;; `%n`, the narrowing indicator (`decode_mode_spec`'s `'n'`)
         buffer-narrowed-p
         ;; `reset_outermost_restrictions` and its unwind, as one
         ;; bracket around every redisplay (`xdisp.c:17440`).
         %with-outermost-restrictions
         ;; `mode-line-widen`
         widen
         ;; `:propertize' in the mode line is Emacs's `propertize',
         ;; `editfns.c:3296'.
         propertize
         text-editor-cursor-column
         text-editor-get-end-of-line
         text-editor-get-start-of-line
         ;; `window-text-pixel-size` asks whether a measured text ends its
         ;; line (`char-after` at the cut) and reads the walk inside
         ;; `save-excursion`.
         char-after char-before save-excursion
         ;; `message_dolog` keeps the log buffer's point in a *marker*, so
         ;; that it follows the text it was on when the oldest lines are
         ;; trimmed off the front.
         point-marker)
    ;; The mode-line mouse commands are `bindings.el`'s, and a command is
    ;; what `define-command` makes. `command.scm` is a leaf - it imports
    ;; nothing of this tree but `intervals` - so the renderer can have it.
    (only (schemacs command) define-command call-interactively)
    ;; The mode line's *text properties*: `format-mode-line' returns a
    ;; propertized string in Emacs, and `render-window!' draws its runs by
    ;; the faces those properties name. `text-property-list' and
    ;; `add-text-properties-from-list' are what carry the properties
    ;; across the truncation that fits the line to the window.
    (only (schemacs textprop)
          get-text-property get-char-property text-prop-means-invisible
          invisible-p text-property-list add-text-properties-from-list)
    ;; `concat' is `fns.c`'s and is what joins a mode line's runs - and
    ;; unlike `string-append' it copies the pieces' text properties, as
    ;; the C's does; `pad-line`'s padding goes on through it.
    (only (schemacs fns) concat equal-including-properties %substring)
    ;; `string-width` is `character.c`'s, and `string-pixel-width` below
    ;; is the cell-model measurement over it.
    (only (schemacs character) string-width)
    ;; `%count-lines' is `xdisp.c''s own (`:29903') and reads straight from
    ;; this file's library - it is placed in `fns.scm' beside the
    ;; `line-number-at-pos' that wants it, because this library is the top
    ;; of the graph and a definition up here could not be reached from
    ;; below. See the note on it there.
    (only (schemacs fns) %count-lines make-hash-table)
    ;; `easy-mmode--next`'s re-centring arrives through this seam; its
    ;; window queries are this file's (see the install at the end).
    (only (schemacs core easy-mmode)
          *easy-mmode-make-entry-visible-function*)
    (only (schemacs frame)
         *current-frame* *echo-area-buffer* *minibuffer*
         *window-scroll-function*
         *frame-cursor-type* *frame-focus* frame-height frame-width
         ;; `string-pixel-width` measures in the frame's cells, and the
         ;; scroll bar's rectangle is in pixels of both axes
         frame-char-width frame-char-height
         ;; `window-text-pixel-size` and `fit-window-to-buffer`: the
         ;; frame's pixel extents for the limits, and the window boxes,
         ;; scroll bar, divider and mode/tab line heights it adds up.
         frame-pixel-height frame-pixel-width
         ;; `fit-frame-to-buffer`: the frame's text and native sizes,
         ;; its edges, its position, its monitor and the parameters it
         ;; writes the result back through.
         frame-text-width frame-text-height frame-native-width
         frame-native-height
         frame-edges frame-position frame-parent frame-monitor-attributes
         frame-parameter modify-frame-parameters frame-resize-pixelwise
         window-box-width window-box-height window-right-fringe-width
         recenter set-window-start
         window-scroll-bar-height window-bottom-divider-width
         window-wants-tab-line window-wants-mode-line
         *window-mode-line-format-function* window-tab-line-height
         window-combined-p window-size window-total-height
         ;; `FRAME_MENU_BAR_LINES (f)` - whether this frame draws a bar -
         ;; and `f->menu_bar_vector`, where `display_menu_bar` records the
         ;; column it drew each item at.
         %frame-menu-bar-lines %frame-tab-bar-lines %frame-tool-bar-lines
         ;; `FRAME_HAS_VERTICAL_SCROLL_BARS (f)`, which decides whether a
         ;; separator is drawn between side-by-side windows at all.
         frame-has-vertical-scroll-bars?
         frame-top-margin
         *current-buffer*
         frame-menu-bar-items set!frame-menu-bar-items
         frame-menu-bar-items-used set!frame-menu-bar-items-used
         frame-tab-bar-items set!frame-tab-bar-items
         frame-tab-bar-items-used set!frame-tab-bar-items-used
         frame-tool-bar-items set!frame-tool-bar-items
         frame-tool-bar-items-used set!frame-tool-bar-items-used
         ;; `FRAME_GARBAGED_P` / `SET_FRAME_GARBAGED` (`frame.h:1173`),
         ;; consumed by `clear-garbaged-frames!`.
         frame-garbaged-p set-frame-garbaged! frame-minibuffer-window
         ;; The echo area's buffers are global and `set_message` rotates
         ;; them (`frame.scm`); the renderer displays the current one and
         ;; resizes the window it is in.
         echo-area-message-buffer *resize-mini-windows* *max-mini-window-height*
         grow-mini-window shrink-mini-window
         window-minibuffer-p
         ;; `mode-line-default-help-echo` (`bindings.el:128`) asks whether
         ;; this window is the whole frame, and whether the minibuffer
         ;; window under it can be resized.
         frame-root-window minibuffer-window-active-p
         frame-message frame-selected-window
         ;; `render!' binds the display from the frame it was handed: the
         ;; frame's `output' is Emacs's `output_data', and this is what
         ;; makes it load-bearing rather than a slot nobody reads
         frame-output
         ;; `redisplay-frames!' walks them, as Emacs's redisplay does
         *frame-list*
         ;; `w->cursor_off_p', which `internal-show-cursor' turns off and
         ;; the cursor type is resolved against
         window-cursor-off?
         sync-frame-size! window-body-height window-body-top window-wants-tab-line
         window-tab-line-height window-parameter window-last-tab-line
         set!window-last-tab-line
         ;; `window_text_bottom_y` for `pos-visible-in-window-p`: the
         ;; text area's bottom is the window's pixel height less this.
         window-mode-line-height
         window-body-width window-buffer set!window-buffer window-height window-left
         ;; The window's pixel rectangle, the authority `window-box-*'
         ;; and the mode line's bottom edge read.
         window-pixel-top window-pixel-height window-pixel-left window-pixel-width
         ;; `window_box' in pixels: the text area's left, width, top and
         ;; height, after the scroll bar, the fringes and the mode/tab
         ;; lines. The redisplay lays every row out in these.
         window-box-left window-box-width window-box-top window-box-height
         %window-left-margin-cols %window-right-margin-cols
         ;; The text area's first column and the bar's share of the
         ;; window: `WINDOW_BOX_LEFT_EDGE_X` and the scroll bar macros.
         window-body-left window-scroll-bar-cols window-left-scroll-bar-cols
         window-left-fringe-width window-right-fringe-width
         window-left-fringe-cols window-right-fringe-cols
         window-fringe-cols
         window-vertical-scroll-bar-type window-config-scroll-bar-width
         window-config-scroll-bar-cols window-scroll-bar-width window-live-p
         scroll-bar-adjust-thumb-portion
         *mark-window-redisplay-function*
         *adjust-frame-glyphs-function*
         window-list
         ;; `WINDOW_XFRAME (w)': the frame a window is on, which is what
         ;; the drawing of a window asks when the frame being drawn is
         ;; not the selected one
         window-frame
         selected-window *selected-window-override* *old-selected-window*
         window-point window-right-border? window-leftmost?
         window-top
         window-width
         ;; `w->start' and everything stored beside it: where the window's
         ;; display begins, where its last glyph was, and the line-number
         ;; cache `%l' counts from
         %window-start set-window-start! set-window-point!
         ;; `w->start_at_line_beg`: whether that start is a line
         ;; beginning. A window whose start is a *screen row* inside a
         ;; wrapped line has an `start_at_line_beg` of nil, and the
         ;; first row then draws the left continuation bitmap.
         window-start-at-line-beg
         ;; `w->force_start`: set by `set-window-start!`, honoured and
         ;; cleared by `scroll-to-cursor!` (`xdisp.c:20746`).
         window-force-start? set-window-force-start?!
         ;; the redisplay's own write of `w->start` - see frame.scm
         %window-start-set!
         %window-end-pos %window-end-vpos %window-end-valid?
         set!%window-end-pos set!%window-end-vpos set!%window-end-valid?
         %window-base-line-number %window-base-line-pos
         set!%window-base-line-number set!%window-base-line-pos
         ;; `w->hscroll' and its friends, which the hscroll display and
         ;; auto hscrolling read and write
         %window-hscroll %window-min-hscroll
         %window-old-point %window-suspend-auto-hscroll?
         set!%window-hscroll
         set!%window-old-point set!%window-suspend-auto-hscroll?
         ;; What the window's matrix was built from, and the question
         ;; `window_outdated` asks about it - the skip below.
         window-outdated?
         window-last-buffer set!window-last-buffer
         window-last-modified set!window-last-modified
         window-last-overlay-modified set!window-last-overlay-modified
         window-last-start set!window-last-start
         window-last-begv set!window-last-begv
         window-last-zv set!window-last-zv
         window-last-width set!window-last-width
         window-last-height set!window-last-height
         window-last-hscroll set!window-last-hscroll
         window-last-point set!window-last-point
         window-last-mark set!window-last-mark
         window-last-mode-line set!window-last-mode-line
         ;; `mark_window_display_accurate`'s walk over the window tree
         window-internal? window-type? window-children)
    ;; The fringe registry and logical-indicator mapping. `fringe.c`'s
    ;; drawing itself stays here, because face realization is this
    ;; library's; the bitmaps, their faces and the alist it chooses them
    ;; through are `(schemacs fringe)`'s.
    (only (schemacs fringe)
          lookup-fringe-bitmap
          get-logical-fringe-bitmap get-fringe-bitmap-data
          fringe-bitmap-bits fringe-bitmap-height fringe-bitmap-width
          fringe-bitmap-period fringe-bitmap-align fringe-bitmap-face
          fringe-align-center fringe-align-top fringe-align-bottom)
    (only (schemacs disp-table)
         char-display-width char-display-glyph display-text-width)
    ;; `current-line-display-column' is `indent.c''s walk - it moved out of
    ;; `disp-table.sld' on 2026-10-06, when it stopped being a second copy
    ;; of `scan_for_column' and became that function asked one question.
    ;; The line layout and `vertical-motion`, which are `indent.c`'s and
    ;; this renderer's both - one implementation, in the library below
    ;; both of them since 2026-11-07. What this file exports of them it
    ;; imports here, so its own callers keep their names.
    (only (schemacs indentc)
          current-line-display-column scan-for-column
          *truncate-partial-width-windows*
          line-display-texts buffer-line-texts-at buffer-line-texts
          window-line-start
          texts-glyph texts-width line-texts-width line-texts-column
          truncate-line pad-line
          window-full-width? window-truncates-lines? window-wraps?
          string->texts line-display-rows line-texts-rows hscroll-line-slice
          window-line-rows-at window-line-rows %window-line-rows
          window-line-slices-at window-line-slices %window-line-slices
          rows-above rows-row-of-column %row-of-position %row-beginning
          line-texts-offsets
          *line-measure-function* *line-unit-width-function*
          *line-reserve-width* *line-unit-width*
          *line-reserve-width-function*
          *line-slices-cache* make-line-slices-cache line-cache-next-generation!
          %call-with-line-measure
          vertical-motion line-next-start %visible-line-start window-start)
    ;; `mode-line-eol-desc' reads the buffer's coding system: its eol
    ;; half is what the mnemonic is drawn from.
    (only (schemacs coding)
          coding-system-eol-type coding-system-p coding-system-mnemonic)
    ;; `%z' names the terminal's coding systems on a terminal frame, and
    ;; `coding-system-eol-type-mnemonic' is `mule.el''s.
    (only (schemacs international mule)
          terminal-coding-system keyboard-coding-system
          *enable-multibyte-characters*)
    ;; The `face' text property, and the faces themselves. A face reaches
    ;; the display through these libraries and no others: the property
    ;; says which faces are in effect, `xfaces' merges them and folds
    ;; them down, and the display realizes what that means on itself
    ;; (`realize-face').
    (only (schemacs textprop)
          get-text-property next-single-property-change
          previous-single-property-change text-properties-at)
    (only (schemacs fileio) find-file-name-handler)
    (only (schemacs buffer)
          *transient-mark-mode*
          ;; `mark_window_display_accurate_1` records what the rows were
          ;; built from, and `window_outdated` asks for the same two ticks.
          buffer-modified-tick buffer-overlay-modified-tick
          current-buffer get-buffer get-buffer-create with-current-buffer
          text-editor-undo-list set!text-editor-undo-list
          text-editor-cache-long-scans set!text-editor-cache-long-scans
          buffer-auto-hscroll-mode buffer-cursor-in-non-selected-windows
          buffer-cursor-type buffer-hscroll-margin buffer-hscroll-step
          buffer-local-value set-buffer-local-value! buffer-truncate-lines
          ;; `w->last_mark` records the mark while it is active
          mark-active
          buffer-word-wrap local-variable-p
          ;; the buffer's own bounds and text, which the `%l' cache's
          ;; `BEG_UNCHANGED' accessors below read - `BEG' and `Z' are
          ;; `buffer.h:992''s macros and come from their own library, not
          ;; through the engine facade
          *inhibit-read-only*
          fetch-char buffer-beg buffer-z text-editor-text
          buffer-has-overlays?
          ;; `BEGV'/`ZV' and `b->clip_changed' (`buffer.h:705'): the
          ;; narrowing change the redisplay reconciles per window
          ;; (`reconsider_clip_changes`, `xdisp.c:17293').
          buffer-begv buffer-zv
          buffer-clip-changed set!buffer-clip-changed
          ;; `BVAR (b, mark)` - the slot itself, which redisplay reads
          ;; for the buffer it is drawing rather than the current one.
          %mark-marker
          ;; the mode line's mode name is the buffer's `mode-name'
          mode-name
          ;; and the overlays at a position are merged into its face
          overlay-end overlay-get overlay-priority overlay-start
          overlays-at overlays-in
          ;; `face_at_buffer_position`'s `*limit`: the next position a
          ;; face can change is the nearer of this and the next `face`
          ;; property change (`face-change-limit` below)
          next-overlay-change
          ;; `FETCH_CHAR` (`buffer.h`) - the raw read of a named
          ;; buffer. It has no Lisp name, and it was the engine's
          ;; until 2026-10-13.
          fetch-char set-point text-editor-buffer-name text-editor-file-name buffer-pt buffer-modified-p buffer-read-only?
          ;; `mode-line-toggle-modified`
          set-buffer-modified-p
          ;; `MODIFF > SAVE_MODIFF` in `try_window_id`'s unchanged check.
          text-editor-save-modiff)
    ;; `BEG_UNCHANGED' and `END_UNCHANGED' (`buffer.h:156`, `:160`) are
    ;; fields of the buffer's *text* - `buffer-text' is this tree's
    ;; `struct buffer_text' - alongside `UNCHANGED_MODIFIED` and
    ;; `OVERLAY_UNCHANGED_MODIFIED`. The redisplay is their reader; the
    ;; writers are `buffer-text`'s own gap moves and `insdel`'s
    ;; modification paths, plus `mark_window_display_accurate_1` below.
    (only (schemacs buffer-text)
          buffer-text-beg-unchanged set!buffer-text-beg-unchanged
          buffer-text-end-unchanged set!buffer-text-end-unchanged
          buffer-text-unchanged-modiff set!buffer-text-unchanged-modiff
          buffer-text-overlay-unchanged-modiff
          set!buffer-text-overlay-unchanged-modiff
          buffer-text-gpt buffer-text-modiff buffer-text-overlay-modiff
          ;; `BUF_BEG`/`BUF_Z` - the whole text's ends, which is what
          ;; `note_mouse_highlight` falls back to for a run with no
          ;; change at either edge.
          buffer-text-base buffer-text-z)
    ;; `message_dolog`'s `insert_1_both (..., prepare = false, ...)` runs
    ;; with no modification hooks (`xdisp.c:12431`'s own reason), which is
    ;; this parameter's switch - see `prepare-to-modify-buffer-1`.
    (only (schemacs insdel) *inhibit-modification-hooks*)
    ;; The row and its glyphs - `struct glyph`/`struct glyph_row`
    ;; (`dispextern.h`), and the two matrices a window keeps.
    (only (schemacs glyph)
          <glyph> make-glyph glyph? glyph-type-char
          %glyph-char glyph-face-id glyph-pixel-width glyph-voffset
          glyph-padding?
          set-glyph-char! set-glyph-face-id! set-glyph-pixel-width!
          set-glyph-type! set-glyph-padding! set-glyph-voffset!
          <glyph-row> make-glyph-row glyph-row?
          glyph-row-glyphs set-glyph-row-glyphs!
          glyph-row-used set-glyph-row-used!
          glyph-row-hash set-glyph-row-hash!
          glyph-row-left-margin-text set-glyph-row-left-margin-text!
          glyph-row-right-margin-text set-glyph-row-right-margin-text!
          glyph-row-has-overlay-strings? set-glyph-row-has-overlay-strings!
          glyph-row-enabled? set-glyph-row-enabled!
          glyph-row-mode-line? set-glyph-row-mode-line!
          glyph-row-truncated-on-right?
          set-glyph-row-truncated-on-right!
          glyph-row-truncated-on-left?
          glyph-row-continued? set-glyph-row-continued!
          glyph-row-continuation-line?
          set-glyph-row-continuation-line!
          glyph-row-displays-text? set-glyph-row-displays-text!
          glyph-row-ends-at-zv? set-glyph-row-ends-at-zv!
          glyph-row-fill-line? set-glyph-row-fill-line!
          glyph-row-start set-glyph-row-start!
          glyph-row-end set-glyph-row-end!
          glyph-row-x set-glyph-row-x!
          glyph-row-y set-glyph-row-y!
          glyph-row-ascent set-glyph-row-ascent!
          glyph-row-height set-glyph-row-height!
          glyph-row-pixel-width set-glyph-row-pixel-width!
          glyph-row-visible-height set-glyph-row-visible-height!
          glyph-row-left-fringe-bitmap set-glyph-row-left-fringe-bitmap!
          glyph-row-right-fringe-bitmap set-glyph-row-right-fringe-bitmap!
          glyph-row-left-user-fringe-bitmap
          set-glyph-row-left-user-fringe-bitmap!
          glyph-row-right-user-fringe-bitmap
          set-glyph-row-right-user-fringe-bitmap!
          glyph-row-left-user-fringe-face
          set-glyph-row-left-user-fringe-face!
          glyph-row-right-user-fringe-face
          set-glyph-row-right-user-fringe-face!
          glyph-row-left-fringe-face set-glyph-row-left-fringe-face!
          glyph-row-right-fringe-face set-glyph-row-right-fringe-face!
          glyph-row-left-fringe-offset set-glyph-row-left-fringe-offset!
          glyph-row-right-fringe-offset set-glyph-row-right-fringe-offset!
          glyph-row-fringe-bitmap-periodic?
          set-glyph-row-fringe-bitmap-periodic!
          glyph-row-overlay-arrow-bitmap
          set-glyph-row-overlay-arrow-bitmap!
          glyph-row-redraw-fringe-bitmaps?
          row-hash row-content-equal? copy-glyph-row!)
    (only (schemacs matrix)
          glyph-matrix-row-ref glyph-matrix-height glyph-matrix-width
          ;; the row vector, which `rows-above-in-window` walks
          glyph-matrix-rows
          ensure-window-matrices! window-current-matrix window-desired-matrix
          matrix-diff-rows matrix-mark-current! clear-glyph-matrix)

    ;; `overwrite-mode''s two mode-line lighters are `simple.el''s and
    ;; live beside the commands that set the variable; `minor-mode-alist'
    ;; below is what names them.
    (only (schemacs simple)
          *overwrite-mode-textual* *overwrite-mode-binary*
          ;; `mode-line-toggle-read-only` is `(read-only-mode 'toggle)`.
          read-only-mode
          ;; `redisplay_internal`'s `pre-redisplay-function`
          ;; (`xdisp.c:14267`): the window's region overlay is moved -
          ;; or deleted, for a window that is not selected - before its
          ;; rows are built.
          *pre-redisplay-functions*
          ;; the `*Messages*' buffer's own mode, which `message-dolog'
          ;; switches a newly made buffer into
          messages-buffer-mode
          ;; `end-of-buffer` asks `window-end` through this seam.
          *window-end-function*)
    ;; `run_window_change_functions` is `window.c`'s and lives in
    ;; `window.scm`; `redisplay_internal` calls it (`xdisp.c:17588`), so
    ;; this library calls it in `redisplay-frames!`. `window.scm` reaches
    ;; this one through `simple.scm`, which is a diamond and not a cycle.
    ;;
    ;; `window-at-side-p` is the question the pointer's shape asks
    ;; ("can this window's mode line be dragged?"), and `window.scm`
    ;; holds it for the same reason the mouse commands reach it there.
    (only (schemacs window) run-window-change-functions window-at-side-p
          ;; `fit-window-to-buffer` sizes through the same resize engine
          ;; the window tree uses: `window.el`'s functions live below
          ;; this library and are imported here for it.
          window-normalize-window window-size-fixed-p window-min-size
          window-max-delta window-resize-no-error window-preserve-size
          window-safe-min-pixel-height window-safe-min-pixel-width
          window-safe-min-height window-safe-min-width
          window-min-height window-min-width *window-resize-pixelwise*
          ;; `fit-frame-to-buffer` (`window.el:10089`, placed here with
          ;; its sibling): the frame normalizer and the margin
          ;; arithmetic.
          window-normalize-frame window--sanitize-margin window-safe-min-size
          ;; every mode-line command acts on the window that was clicked:
          ;; `(with-selected-window (posn-window (event-start event)) ...)`
          with-selected-window
          ;; the buffer-name item's two commands
          next-buffer previous-buffer)
    ;; `keymapp` decides whether a mode-line string under the pointer is
    ;; a clickable item - if it is, the pointer stays an arrow and the
    ;; mode line is not a resize handle at that glyph
    ;; (`xdisp.c:36805`).
    ;; `mode-line-default-help-echo` is a `bindings.el` defcustom.
    (only (schemacs custom) define-custom)
    (only (schemacs keymap) keymapp
          ;; `make-mode-line-mouse-map` is a sparse keymap with one entry
          make-sparse-keymap define-key
          ;; `bindings--sort-menu-keymap` walks the toggles map and
          ;; keeps its prompt.
          map-keymap keymap-prompt)
    ;; `minor-mode-alist' is `bindings.el`'s and lives in `subr.scm`,
    ;; beside `add-minor-mode' - **the one function that writes it**. It
    ;; is imported here rather than declared here, which it was until
    ;; 2026-10-14: two `(make-parameter ...)' forms of the same name meant
    ;; the mode line read one and `add-minor-mode' wrote the other, so a
    ;; minor mode registered the Emacs way never reached the mode line.
    (only (schemacs subr) *minor-mode-alist* run-hooks
          run-hook-with-args with-temp-buffer
          ;; `note-mouse-highlight` reads a position list the same way the
          ;; mouse commands do - including the string a click landed on,
          ;; which is where a mode-line item's `keymap` and `pointer`
          ;; properties live.
          event-start posn-window posn-point posn-area posn-string
          ;; The seam `event-start`/`event-end` take their point-position
          ;; fallback through; installed at the end of this file.
          *event--posn-at-point-function*
          ;; `mode-line-position`'s `%C` arm rewrites the format string,
          ;; as `mode-line-position`'s `:eval` does in `bindings.el`.
          string-replace)
    ;; `find_newline' (`search.c:675'), which is what the C's
    ;; `scan_newline' is - the line arithmetic `message-dolog' walks the
    ;; log with.
    (only (schemacs search) find-newline re-search-forward)
    (only (schemacs faces) *undefined-face-attribute*
          ;; `%z' asks whether this frame has a window system behind it,
          ;; and the mode line's `:box` is read with the base face as the
          ;; inheritance source.
          *window-system* face-attribute
          ;; The face table object itself, used as a change epoch by the
          ;; face-merge cache below (`set-face-attribute` replaces it).
          *face-attributes*)
    (only (schemacs xfaces)
          attribute-value face-attributes-empty face-realized-attributes
          merge-face-ref merge-face-vectors)
    )

  (export
   current-bidi-paragraph-direction
   *messages-buffer-name* *message-log-max*
   ;; The two hooks a menu bar is refreshed through (`xdisp.c`'s
   ;; DEFVARs, run by the front end's `set_frame_menubar`).
   *activate-menubar-hook* *menu-bar-update-hook*
   ;; `menu_bar_items` as a seam (`keyboard.scm` installs it), the
   ;; recursion guard, and the terminal's bar: `update_menu_bar` builds
   ;; the items and `display_menu_bar` draws the row.
   *menu-bar-items-function* *inhibit-menubar-update* *menu-updating-frame*
   *tab-bar-items-function* *tab-bar-keymap-function* *tab-bar-button-margin*
   ;; The tool bar's two seams and its item update (`update_tool_bar`).
   *tool-bar-items-function* *tool-bar-keymap-function* update-tool-bar
   tool-bar-style tool-bar-get-system-style
   ;; The seam a front end fills with the desktop's `toolbar-style`
   ;; setting - Emacs's `current_tool_bar_style`.
   *tool-bar-system-style-function*
   *global-mode-string* *mode-line-misc-info*
   overlay-arrow-position overlay-arrow-string
   ;; `Vinhibit_redisplay`, bound while a menu is up.
   *inhibit-redisplay*
   update-menu-bar display-menu-bar menu-item-width
   display-tty-menu-item
   ;; What a menu wrote over, for the redisplay that puts it back.
   invalidate-frame-rows!
   ;; `render!' and the mode line are what the rest calls. The search
   ;; highlight used to be here as a parameter; it is isearch's overlays
   ;; now, and the display only reads faces.
   window-line-height
   cursor-screen-position
   ;; the run computation, which is what a caller can test without a
   ;; terminal: `draw-line!' itself needs one
   line-face-runs
   ;; Exported for the test that pins Emacs's `extend_face_id` rule.
   extend-fill-token
   *mode-line-format* mode-line-format set!mode-line-format
   ;; `files.el`'s, here for the mode line's `%@`; `read-file-name` uses
   ;; it too, to stay on the minibuffer for a remote name.
   file-remote-p
   ;; The window whose mode line is being formatted - the C's rebinding
   ;; of `selected-window' around `display_mode_lines' - and the face
   ;; picker that reads it (`bindings.el:872').
   *mode-line-window* mode-line-window-selected-p
   ;; `bindings.el''s other mode-line variable, and the construct that
   ;; reads it. A minor mode with a lighter adds itself to the alist.
   mode-line-minor-modes
   ;; the two steps of one minor-mode indicator's evaluation, which
   ;; `describe-mode` reads too (`help-fns.el:2348`'s
   ;; `(format-mode-line (assq mode minor-mode-alist))`).
   minor-mode-indicator-value minor-mode-lighter
   face-at-buffer-position
   overlay-strings-at
   face->attribute
   ;; the cursor's type, which the tests check without a display
   get-specified-cursor-type
   get-window-cursor-type
   format-mode-line
   *line-number-display-limit* *line-number-display-limit-width*
   *truncate-partial-width-windows*
   line-display-rows
   line-display-width
   ;; `subr-x.el`'s, for want of a `subr-x` library above `frame.scm`
   string-pixel-width
   mode-line-string
   ;; `bindings.el`'s mode-line items and the commands they name
   make-mode-line-mouse-map
   mode-line-modified mode-line-remote mode-line-narrowed
   propertized-buffer-identification mode-line-buffer-identification
   mode-line-read-only-map mode-line-modified-map mode-line-widen-map
   mode-line-change-eol-map mode-line-buffer-identification-map
   mode-line-toggle-read-only mode-line-toggle-modified mode-line-widen
   mode-line-change-eol mode-line-previous-buffer mode-line-next-buffer
   ;; `bindings.el`'s coding-system item and its help text.
   mode-line-coding-system-map mode-line-mule-info-help-echo
   mode-line-coding-system-describe mode-line-coding-system-set
   *describe-coding-system-function*
   *set-buffer-file-coding-system-command*
   mode-line-read-only-help-echo mode-line-modified-help-echo
   mode-line-remote-help-echo
   ;; `bindings.el:128`'s default help text for the mode line, and the
   ;; option that chooses it.
   mode-line-default-help-echo *mode-line-default-help-echo*
   *scroll-margin* *maximum-scroll-margin*
   ;; The major mode's and minor modes' buttons: the two help strings,
   ;; their keymaps, the toggles map and its sorter (`bindings.el:404`),
   ;; and the run a click's flattened string is cut into.
   mode-line-major-mode-help-echo mode-line-minor-mode-help-echo
   mode-line-major-mode-keymap mode-line-minor-mode-keymap
   mode-line-mode-menu bindings--sort-menu-keymap string-property-run-at
   ;; The line and column item and its menu (`bindings.el:620-762`).
   mode-line-column-line-number-mode-map line-column-mode-menu
   mode-line-position--column-line-properties
   *mode-line-position* *mode-line-percent-position*
   *mode-line-position-line-format* *mode-line-position-column-format*
   *mode-line-position-column-line-format*
   *column-number-indicator-zero-based*
   percent99 mode-line-symbol-value
   *mode-line-process-status-function* register-mode-line-variable!
   invisible-p
   ;; The two evaluation steps a lighter goes through, which
   ;; `mouse.scm`'s completion table and `help-fns.scm`'s
   ;; `describe-minor-mode` family read.
   minor-mode-variable-true? minor-mode-indicator-value minor-mode-lighter
   render! redisplay-frames! redisplay *redisplay-in-progress* *after-redisplay-hook*
   fontification-functions set!fontification-functions!
   force-mode-line-update
   scroll-to-cursor!
   window-scroll window-move-screen-lines
   status-string
   window-end
   pos-visible-in-window-p
   get-display-property
   ;; `keyboard.c`'s `posn-at-point` and `subr.el`'s
   ;; `event--posn-at-point`, which is what `event-start` answers for a
   ;; keyboard key.
   posn-at-point event--posn-at-point
   window-line-rows
   window-line-slices
   ;; `xdisp.c`'s `window-text-pixel-size` and `window.el`'s
   ;; `fit-window-to-buffer` with the two font-height readers under it -
   ;; placed here, not in `window.scm`, because they measure through the
   ;; faces and `window.scm` is below this library (see the section at
   ;; the end of the file).
   window-text-pixel-size fit-window-to-buffer
   shrink-window-if-larger-than-buffer
   ;; `window.el`'s `fit-frame-to-buffer`, placed here with its sibling
   ;; for the same reason: it measures text with `window-text-pixel-size`.
   ;; The option of the same name is `*fit-frame-to-buffer*`, read
   ;; through `fit-frame-to-buffer-value` (the Lisp-1 collision).
   fit-frame-to-buffer fit-frame-to-buffer-1 fit-mini-frame-to-buffer
   fit-frame-to-buffer-value *fit-frame-to-buffer*
   fit-frame-to-buffer-margins fit-frame-to-buffer-sizes
   window-default-font-height window-default-line-height
   fit-window-to-buffer-horizontally
   posn-at-x-y buffer-posn-from-coords
   ;; the mouse face: `note_mouse_highlight`, `mouse-highlight`, and the
   ;; two the renderer's face walk splits on (`*drawing-window*` is the
   ;; binding that says which window's rows are being built)
   note-mouse-highlight clear-mouse-face! mouse-highlight mouse-face-at
   *drawing-window*
   ;; The help-echo machinery of `note_mouse_highlight`: the seam
   ;; `keyboard.scm`'s `show-help-echo` is installed through, and the
   ;; clear the front end calls when the pointer leaves the frame.
   *show-help-echo-function* clear-help-echo!
   help-echo-at string-help-echo-at
   ;; The seam `mode-line-change-eol` reaches `set-buffer-file-coding-system`
   ;; through; `mule-cmds.scm` installs it as it loads (it cannot be
   ;; imported here - `mule-cmds` imports `files`, which imports this).
   *set-buffer-file-coding-system-function*
   ;; the glyph the pointer is on, which is what decides whether a motion
   ;; report is a movement at all - see `remember-mouse-glyph'
   remember-mouse-glyph
   track-mouse
   window-start
   window-truncates-lines?
   vertical-motion
   )

  (begin

    ;; There used to be a `*search-highlight*' parameter here, and before
    ;; that a `window' slot the renderer read: the search commands publish
    ;; what they found and the renderer drew it. It is gone. The search
    ;; highlight is *isearch's overlays* - `isearch-highlight' puts the
    ;; `isearch' face on the current match and the lazy highlighter puts
    ;; `lazy-highlight' on the others, exactly as GNU Emacs does - and the
    ;; display reads them the way it reads every other face, through
    ;; `attrs-at-buffer-position'. The renderer no longer knows that
    ;; searching exists, which is the whole point: it cannot disagree with
    ;; the search about what matched.

    ;;----------------------------------------------------------------
    ;; The `display' text property
    ;;
    ;; GNU Emacs's `handle_display_prop' (`xdisp.c'): a character whose
    ;; `display' property is a string is *drawn* as that string, while the
    ;; buffer keeps the character and every position stays where it was.
    ;; Dired is what asks for it - `dired--insert-disk-space' writes
    ;; ": (15 GiB available)" over the header's colon - and that is the
    ;; STRING branch of the C. The other branches - `(space :align-to
    ;; ...)', images, `(when ...)', `(height ...)', `(raise ...)' - are
    ;; NOT ported, and a `display' value that is not a string is ignored
    ;; here rather than faked: nothing in this tree sets one.
    ;;
    ;; The renderer here draws from a line *string*, so the substitution
    ;; has to be carried beside it. What is carried is a vector with one
    ;; entry per *buffer column* of the line - the column being what every
    ;; slice, face run and cursor position in this file is expressed in,
    ;; so nothing else has to change. An entry is the substituted string
    ;; where the property stands, and the line's own character otherwise;
    ;; the glyph an entry is drawn as, and the number of cells it takes,
    ;; are `texts-glyph' and `texts-width' below.
    ;;
    ;; The character is kept rather than its glyph because a tab's glyph
    ;; depends on the column it is drawn at, and a wrapped row starts at
    ;; screen column zero - see `line-display-rows'.
    ;;------------------------------------------------------------------

    (define (recenter-window-on-cursor! window ed point-pos vheight)
      ;; Put WINDOW's start half a window's height *backward* from its
      ;; point - GNU Emacs's `recenter:' label (`xdisp.c:21150') at the
      ;; default settings, which is where every window whose point has
      ;; left it ends up.
      ;;
      ;; "Determine the window start relative to point": the C seats the
      ;; display iterator on point and sets
      ;;
      ;;     /* Set the window start half the height of the window
      ;;        backward from point.  */
      ;;     centering_position = window_box_height (w) / 2;
      ;;
      ;; (`xdisp.c:21230'), then walks back that far with
      ;; `move_it_vertically_backward (&it, centering_position)'
      ;; (`:21245') - by *rows*, so a wrapped line counts for the height
      ;; it takes, and it stops on a line beginning.
      ;;
      ;; **Both directions go through it**, and that is the part worth
      ;; having read the C for. `try_scrolling' - the scroll-by-a-few-
      ;; lines path, the one that would move the window by a single line
      ;; - is not even *called* at the default settings:
      ;;
      ;;     if ((0 < scroll_conservatively
      ;;          || 0 < emacs_scroll_step
      ;;          || temp_scroll_step
      ;;          || NUMBERP (scroll_up_aggressively)
      ;;          || NUMBERP (scroll_down_aggressively))
      ;;         && CHARPOS (startp) >= BEGV && ...)
      ;;       { ... try_scrolling ... }
      ;;
      ;; (`xdisp.c:21109'). `scroll-conservatively' and `scroll-step' are
      ;; both 0 and the two `aggressively' variables are both nil, so the
      ;; condition is false and control falls straight through to
      ;; `recenter:' whichever direction point left by. Scrolling by one
      ;; line is what a *configured* Emacs does; the default recentres.
      ;;
      ;; One guard after the walk (`:21250'): if the iterator was carried
      ;; past the top of the window the window starts at the beginning of
      ;; point's own line instead - "If cursor did not appear assume that
      ;; the middle of the window is in the first line of the window."
      ;; The guard is the `(>= n vheight)' arm below; a window tall enough
      ;; to centre in cannot reach it, and a one-row window always does.
      ;;
      ;; **The walk is by screen *rows*, and the start it produces can be
      ;; part-way into a wrapped line.** `move_it_vertically_backward`
      ;; backs up `nlines = max (1, dy / line height)` *screen lines*
      ;; (`xdisp.c:11290' - "Move iterator IT backward by a specified
      ;; y-distance"), which for a wrapped line are the line's own rows,
      ;; and the start it leaves is wherever that row begins. `w->start`
      ;; is then set from the iterator's character position
      ;; (`:21298') and `w->start_at_line_beg` is computed from the
      ;; character *before* it (`:21451') - nil for a row start inside a
      ;; line. Measured on Emacs 31.1: 500 `C-f` along 307-character
      ;; lines in a 33-column terminal leaves `(window-start)' at 341,
      ;; the second screen row of the second line (its line starts at
      ;; 309), with point 501 five rows below it.
      ;;
      ;; Walking whole *lines* - which this did - cannot put a cursor that
      ;; is more than half a window's rows into one line back on screen:
      ;; every step back was the whole line, the start stuck at the line
      ;; beginning, and the cursor stayed below the window for ever. The
      ;; walk here is `vertical-motion`'s (`indentc.scm`), row by row
      ;; through the slices of each line, and the start it answers is
      ;; `%row-beginning` - a position `%window-start-set!` records with
      ;; `start-at-line-beg` nil, so the first row draws the left
      ;; continuation bitmap (`start_display`, `xdisp.c:3864`).
      ;;--------------------------------------------------------------
      (let* ((pt (max (buffer-beg ed) (min point-pos (buffer-z ed))))
             ;; `move_it_vertically_backward` backs up while the distance
             ;; still to cover is *greater* than the requested one, so an
             ;; odd body's half (1.5 rows for three) takes **two** row
             ;; steps, not one: it is the ceiling, not the floor. A
             ;; three-row minibuffer with its point on the last row
             ;; starts on the first row, which is what makes a long
             ;; prompt show its beginning.
             (n (max 1 (quotient (+ vheight 1) 2)))
             (line-start (text-editor-get-start-of-line ed pt))
             (slices (window-line-slices-at window line-start))
             (k (%row-of-position window line-start (- pt line-start))))
        (%window-start-set!
         window
         (if (>= n vheight)
             line-start
             (let loop ((line line-start) (rows slices) (row k) (left n))
               (cond
                ((<= left 0) (%row-beginning line rows row))
                ((> row 0) (loop line rows (- row 1) (- left 1)))
                ((= line (buffer-beg ed)) (buffer-beg ed))
                (else
                 (let* ((prev (text-editor-get-start-of-line ed (- line 1)))
                        (prev-slices (window-line-slices-at window prev)))
                   (loop prev prev-slices
                         (max 0 (- (length prev-slices) 1))
                         (- left 1))))))))))

    (define (window-move-screen-lines window pos n)
      ;; POS moved N *screen rows* in WINDOW - negative toward the
      ;; beginning, positive toward the end - as Emacs's
      ;; `move_it_vertically`/`move_it_vertically_backward` do.
      ;;
      ;; **A screen row, not a line.** A wrapped line is several rows,
      ;; and `scroll-down-command` counting *lines* overshot by the
      ;; wrapping factor: in a split window of long lines one PageUp
      ;; moved twenty logical lines - eighty rows - and the redisplay's
      ;; `scroll-to-cursor!` put the window straight back, so the view
      ;; stuck. Measured, 300-character lines in an 80-column terminal:
      ;; `window-start` 5863, 5554, then 5554 for ever.
      ;;
      ;; **The answer is a screen-row start, which may be part-way into a
      ;; line.** `move_it_vertically` stops on the row it reaches, not on
      ;; a line beginning, so a page scroll through wrapped lines leaves
      ;; the window started mid-line - and POS, the position it moves
      ;; from, may itself be one, because the recentring walk
      ;; (`recenter-window-on-cursor!`) produces them. The walk is
      ;; `vertical-motion`'s (`indentc.scm`): within a line the rows are
      ;; its slices, and a row's position is `%row-beginning`.
      ;;
      ;; The old walk stepped whole *lines* and snapped back to their
      ;; starts; from a mid-line start it then counted the rows of the
      ;; line the start was in as if the start were its beginning, so a
      ;; page move from a recentred start went the wrong distance.
      ;;--------------------------------------------------------------
      (let* ((ed (window-buffer window))
             (line (text-editor-get-start-of-line ed pos))
             (slices (window-line-slices-at window line))
             (k (%row-of-position window line (- pos line))))
        (if (<= n 0)
            (let loop ((line line) (slices slices) (row k) (left (- n)))
              (cond
               ((<= left 0) (%row-beginning line slices row))
               ((> row 0) (loop line slices (- row 1) (- left 1)))
               ((= line (buffer-beg ed)) (buffer-beg ed))
               (else
                (let* ((prev (text-editor-get-start-of-line ed (- line 1)))
                       (prev-slices (window-line-slices-at window prev)))
                  (loop prev prev-slices
                        (max 0 (- (length prev-slices) 1))
                        (- left 1))))))
            (let loop ((line line) (slices slices) (row k) (left n))
              (cond
               ((<= left 0) (%row-beginning line slices row))
               ((< row (- (length slices) 1))
                (loop line slices (+ row 1) (- left 1)))
               (else
                (let ((next (line-next-start ed line)))
                  (if next
                      (loop next (window-line-slices-at window next)
                            0 (- left 1))
                      (buffer-z ed)))))))))

    (define (window-scroll window n)
      ;; GNU Emacs's `window_scroll` (`window.c`) as the two commands use
      ;; it: move WINDOW's view N screen lines (negative toward the
      ;; beginning) and keep point in the window.
      ;;
      ;; Answers `moved`, `beginning` or `end`, which is the distinction
      ;; the commands report in the echo area.
      ;;
      ;; Emacs's `window_scroll_pixel_based` scrolls the display down or
      ;; up and then, if point is outside the window, moves it to the
      ;; window's first or last line (`window_scroll_pixel_based`'s
      ;; `display_done`/`set_cursor_from_row` tail). **The point rule is
      ;; what the stall was**: point sat below the window, the command
      ;; judged it visible because the judgment counted lines, and the
      ;; next redisplay's `scroll-to-cursor!` scrolled back.
      ;;--------------------------------------------------------------
      (let* ((ed (window-buffer window))
             (old (marker-position (%window-start window)))
             (vheight (window-body-height window))
             (new (window-move-screen-lines window old n)))
        (cond
         ((= new old) (if (> n 0) 'end 'beginning))
         (else
          (%window-start-set! window new)
          (let ((point (buffer-pt ed))
                (bottom (window-move-screen-lines window new vheight)))
            (when (or (< point new) (>= point bottom))
              (set-point ed (if (> n 0)
                                new
                                ;; **The last line that *starts* in the
                                ;; window**, not the line 23 rows on: a
                                ;; line start that many rows down is on
                                ;; the first row below the window, so
                                ;; the redisplay judged point invisible
                                ;; and recentred straight back - the
                                ;; stall again, one row out.
                                (last-visible-line-start window new vheight)))))
          'moved))))

    (define (set-vertical-scroll-bar window)
      ;; GNU Emacs's `set_vertical_scroll_bar` (`xdisp.c:20271`): tell the
      ;; toolkit what WINDOW's vertical scroll bar should show, creating
      ;; or moving the widget as the window's rectangle has changed.
      ;;
      ;; The C computes the distances first, and its three facts are the
      ;; buffer's accessible range, the window's start and its end:
      ;;
      ;;   whole = ZV - BEGV
      ;;   start = marker_position (w->start) - BEGV
      ;;   end   = Z - w->window_end_pos - BEGV
      ;;
      ;; `w->window_end_pos` is "Z minus the position of the last glyph",
      ;; which is exactly this tree's `window-end` - recorded as the rows
      ;; are built. The mini window with no echo-area text answers zeros,
      ;; which makes the toolkit draw a full-length thumb.
      ;;--------------------------------------------------------------
      (let* ((side (window-vertical-scroll-bar-type window))
             (bar-pixels (if side
                             (window-config-scroll-bar-width window)
                             0))
             (data
              ;; **Host fast path (not in Emacs; DEPARTURES.md, 2026-12-23
              ;; second pass).** Skip the window-end/start scans for a
              ;; window with no scroll bar.
              (if (not (and side (window-buffer window)
                            (window-live-p window)))
                  '(0 0 0)
                  (let* ((buffer (window-buffer window))
                         (beg (buffer-beg buffer))
                         (zv (buffer-z buffer))
                         (end (- (window-end window) beg))
                         (start (- (window-start window) beg))
                         (whole (- zv beg)))
                    (when (< end start) (set! end start))
                    (when (< whole (- end start))
                      (set! whole (- end start)))
                    (list (- end start) start whole)))))
        ;; **The bar's box is the text area's pixels**, as
        ;; `pgtk_set_vertical_scroll_bar` asks `window_box (w, ANY_AREA,
        ;; ...)` (`pgtkterm.c:4248`): its y is `window_box_top` and its
        ;; height `window_box_height`, which excludes the mode, tab and
        ;; header lines but is otherwise the frame's pixels, not a row
        ;; count. The x is the box's own edge: the window's pixel left
        ;; for a left bar, the right fringe's outer edge for a right one
        ;; (`WINDOW_SCROLL_BAR_AREA_X`).
        (display-set-window-scroll-bar
         (current-display) window side
         (if (eq? side 'left)
             (- (window-box-left window)
                (window-left-fringe-width window)
                bar-pixels)
             (+ (window-box-left window)
                (window-box-width window)
                (window-right-fringe-width window)))
         (window-box-top window)
         bar-pixels
         (window-box-height window)
         (car data) (cadr data) (caddr data))))

    (define (last-visible-line-start window start vheight)
      ;; The start of the last line of WINDOW that begins within its
      ;; VHEIGHT rows, walking from START - the position
      ;; `window_scroll_pixel_based` leaves point on when it scrolls the
      ;; display down (Emacs's `move_it_vertically_backward` from the
      ;; bottom lands on such a line).
      ;;--------------------------------------------------------------
      (let ((ed (window-buffer window)))
        (let loop ((pos start) (used 0) (last start))
          (let ((next (line-next-start ed pos))
                (rows (window-line-rows-at window pos)))
            (if (or (not next) (>= (+ used rows) vheight))
                last
                (loop next (+ used rows) next))))))

    (define (current-matrix-row-start-index window line-start)
      ;; Index in WINDOW's current matrix of the enabled text row whose
      ;; first glyph starts at LINE-START, or #f. Unlike
      ;; `rows-above-in-window` this does not require the matrix to be
      ;; marked valid: on an edited buffer the rows above the edit are
      ;; still at their old indices and the cursor's own line usually
      ;; keeps its start, which is what the fast path in
      ;; `scroll-to-cursor!` needs to count the rows above the cursor
      ;; without laying them out again.
      ;;--------------------------------------------------------------
      (let ((current (window-current-matrix window)))
        (and current
             (let* ((rows (glyph-matrix-rows current))
                    (n (vector-length rows)))
               (let loop ((i 0))
                 (if (>= i n)
                     #f
                     (let ((row (vector-ref rows i)))
                       (cond
                        ((or (not row)
                             (not (glyph-row-enabled? row))
                             (not (glyph-row-displays-text? row)))
                         #f)
                        ((and (not (glyph-row-continuation-line? row))
                              (= (glyph-row-start row) line-start))
                         i)
                        ((> (glyph-row-start row) line-start) #f)
                        (else (loop (+ i 1)))))))))))

    (define (scroll-to-cursor! window)
      ;; Adjust WINDOW's start so that its point is visible, as GNU
      ;; Emacs's redisplay does before drawing each window.
      ;;
      ;; "Visible" means the cursor's *screen row*, not its buffer line:
      ;; a wrapped line is several rows tall, so a window whose start is
      ;; a line has to be able to say that the cursor's line begins above
      ;; it and the cursor's own row does not. **A window's start need not
      ;; be a line beginning**: recentring inside a wrapped line puts it
      ;; on a screen-row start part-way along a line (`start_at_line_beg`
      ;; nil - see `recenter-window-on-cursor!`), and the cursor may be on
      ;; that same line below the start. The walk below handles both.
      ;;
      ;; When point is not visible the answer is
      ;; `recenter-window-on-cursor!', in *either* direction - which is
      ;; `redisplay_window`'s whole start decision at the default
      ;; settings. This function's job is the one thing that decision
      ;; needs from the display: whether the cursor's own row is on the
      ;; screen, which is a question about rows and not about lines.
      ;;--------------------------------------------------------------
      ;; **The point of *this window*, not of the buffer.** The C's
      ;; redisplay asks `window_point (w)' for the position a window is
      ;; to be scrolled to (`xdisp.c:16809'):
      ;;
      ;;   if (w == XWINDOW (selected_window)) pt = PT;
      ;;   else pt = clip_to_bounds (BEGV, marker_position (w->pointm), ZV);
      ;;
      ;; Reading the buffer's own cursor instead is what made two frames
      ;; on one buffer scroll as one: every frame's window was scrolled
      ;; to the buffer's point, and only the selected window's point is
      ;; the buffer's. Measured on Emacs 31.1 with point at 300 in a
      ;; 24-row frame: the selected frame's start is 232 and the other
      ;; frame's is still 1.
      ;; **The window's point and start are clipped to the accessible
      ;; range, as the C clips both.** `window_point` does
      ;; `pt = clip_to_bounds (BEGV, marker_position (w->pointm), ZV)`
      ;; (`xdisp.c:16812`); `redisplay_window` clamps its `startp` the
      ;; same way before anything is laid out (`:20781`: "if (CHARPOS
      ;; (startp) < BEGV) SET_TEXT_POS (startp, BEGV, BEGV_BYTE); else if
      ;; (CHARPOS (startp) > ZV) ..."). **A narrowing moves BEGV/ZV and
      ;; leaves both markers where they were** - markers are not clipped
      ;; by narrowing, measured on Emacs 31.1: `window-start` is still 1
      ;; after narrowing to 9..15 - so both clamps are the ordinary case
      ;; after `C-x n n`, not a corner. Without them the row walk below
      ;; read positions before BEGV, where `fetch-char` answers #f, and
      ;; that #f reached `char-display-width`: the Gtk redisplay died
      ;; with "Wrong type argument" after `C-x n n` and a keystroke.
      (let* ((ed (window-buffer window))
             (vheight (window-body-height window))
             (pt (max (buffer-beg ed) (min (window-point window) (buffer-z ed))))
             (raw-start (max (buffer-beg ed)
                             (min (window-start window) (buffer-z ed))))
             (start
              ;; **A *forced* start is honoured, Z or not.** Measured on
              ;; Emacs 31.1: `(set-window-start w (point-max))' then
              ;; `(sit-for 0)' leaves `window-start` at `point-max' -
              ;; redisplay does not recentre a start Lisp just asked for,
              ;; and `mouse-scroll-subr' (`mouse.el:1708') depends on
              ;; that: it sets the start to point each step and stops
              ;; when `vertical-motion' at that start answers 0, so a
              ;; start recentred behind its back makes the drag bounce
              ;; 446->491 for ever instead of reaching the buffer's end.
              (if (and (> (buffer-z ed) (buffer-beg ed))
                       (= raw-start (buffer-z ed))
                       (not (window-force-start? window)))
                  (begin
                    ;; **A start at Z is not a start.**  `try_window`
                    ;; cannot lay a nonempty buffer out from its end, and
                    ;; `redisplay_window` gives up and recentres on point
                    ;; (`xdisp.c:20799`, the failure that sets
                    ;; `w->force_start` and reaches `recenter:`).  This is
                    ;; reachable in ordinary use: process output is
                    ;; inserted with `insert-before-markers` at a mark
                    ;; that can BE the window's start - a new, empty
                    ;; process buffer shown in the window - and the start
                    ;; marker then travels to the end with the text,
                    ;; leaving the text above the window.  Measured on
                    ;; Emacs 31.1 the same case answers `(window-start)` 1
                    ;; with the output on screen; here it was `point-max`
                    ;; and the rows were blank.
                    (recenter-window-on-cursor! window ed pt vheight)
                    (max (buffer-beg ed)
                         (min (window-start window) (buffer-z ed))))
                  raw-start)))
        (if (window-force-start? window)
            (begin
              ;; **`w->force_start`: the window starts where Lisp put
              ;; it.** `set-window-start` sets the flag (`window.c:1968`)
              ;; and `redisplay_window`'s `force_start:` label
              ;; (`xdisp.c:20746`) lays out from that start without
              ;; asking whether point is in view; if it is not, the C
              ;; moves *point* into the window instead - "Give up and
              ;; just move to the middle of the window" (`:20823`).
              ;; Without this the recentring below fought every caller
              ;; of `set-window-start`: a scroll bar dragged to the
              ;; middle of a buffer snapped straight back to point's
              ;; line on the very redisplay the drag's own `sit-for`
              ;; asked for.
              ;;
              ;; A forced start at Z on a nonempty buffer is the C's
              ;; failed `try_window`: it clears `force_start`, builds
              ;; nothing from Z, and on failure sets `force_start` back
              ;; to true and leaves the start at Z (`xdisp.c:20796`,
              ;; `:20800`, `:21614`). Leaving the flag cleared here let
              ;; the non-force path below treat the next redisplay's
              ;; start-at-Z as a reason to recentre, so a held mouse
              ;; drag that scrolled to the end of the buffer jumped back
              ;; half a screen on the command loop's own redisplay.
              (if (and (> (buffer-z ed) (buffer-beg ed))
                       (= start (buffer-z ed)))
                  (set-window-force-start?! window #t)
                  (begin
              (set-window-force-start?! window #f)
              ;; The end position belongs to the row *after* the last
              ;; one drawn, which is not visible - the same strict test
              ;; the fast path below makes. **Except at the end of the
              ;; buffer**: the last row drawn reaches `ZV` and carries
              ;; the position ZV on it, so a point there is on the screen
              ;; - Emacs asks `cursor_row_fully_visible_p` about the row
              ;; `try_window` built, whose `ends_at_zv_p` row contains ZV
              ;; (`xdisp.c:20810`, `:20834`). The walk answering `ZV`
              ;; means the last line was reached, so ZV is the bottom
              ;; row's own position and point there is visible. Without
              ;; this a forced start at the end of the buffer dragged
              ;; point to the middle of the window - measured with
              ;; `M-> C-l`: point ended 11 lines above the end.
              (let ((bottom (window-move-screen-lines window start vheight)))
                (unless (and (<= start pt)
                             (or (< pt bottom)
                                 (and (= pt (buffer-z ed))
                                      (= bottom (buffer-z ed)))))
                  (set-point ed (window-move-screen-lines
                                 window start (quotient vheight 2)))))
              #t)))
        ;; **The matrix drawn last time already answers it, when it is
        ;; still valid.** GNU Emacs's `try_cursor_movement`
        ;; (`xdisp.c:20700`) is this check: while point stays inside the
        ;; window's recorded text and nothing about the window has
        ;; changed, the cursor's row is on the screen because it was on
        ;; the screen a moment ago - no layout needed. Without it every
        ;; redisplay laid the window's lines out from its start to point
        ;; to count the rows, which on Gtk measured 1.5 ms and 325 KB of
        ;; garbage per keystroke *even when nothing had changed* (the
        ;; cursor-blink repaint paid it too). `(< pt end)` and not `<=`:
        ;; a position equal to the recorded end belongs to the row after
        ;; the last one drawn, which is the case that must scroll - and
        ;; it is rare enough to leave to the walk.
        (if (and (window-matrix-valid? window)
                 (<= start pt)
                 (< pt (window-end window)))
            #t
            (let ((cursor-start (text-editor-get-start-of-line ed pt)))
              (cond
               ((< pt start)
                ;; point is above the window's first row
                (recenter-window-on-cursor! window ed pt vheight))
               ((< cursor-start start)
                ;; **The window begins part-way into the cursor's line** -
                ;; a recentred start inside a wrapped line. The cursor is
                ;; below the start on that same line, so the fragment laid
                ;; out from the start says which row it is on; there are
                ;; no rows above it. `%row-of-position` and not
                ;; `rows-row-of-column`: a cursor on the line's newline is
                ;; at the end of the text, which is its *last* row, and
                ;; `rows-row-of-column` answers 0 past the end.
                (let ((k (%row-of-position window start (- pt start))))
                  (when (>= k vheight)
                    (recenter-window-on-cursor! window ed pt vheight))))
               (else
                ;; The rows above the cursor's line are unchanged when the
                ;; edit starts at or after that line, so the current matrix
                ;; already knows how many of them there are. Find the
                ;; cursor line's first row there and layout only the
                ;; cursor's own line; if the matrix cannot answer (a new
                ;; line has no row start yet, or the edit started above),
                ;; walk down from the window start as before.
                (let* ((text (text-editor-text ed))
                       (first-changed (+ (buffer-text-base text)
                                         (buffer-text-beg-unchanged text)))
                       (row-index
                        (and (integer? (window-last-start window))
                             (= start (window-last-start window))
                             (eq? (window-last-buffer window) ed)
                             (integer? (window-last-width window))
                             ;; `window-last-width` is recorded in the
                             ;; same units the matrix guard uses
                             ;; (`mark-window-display-accurate-1`: `window-body-width`,
                             ;; the column count) - comparing it with
                             ;; `window-box-width` (pixels on Gtk) never
                             ;; matched, so this fast path was dead on
                             ;; every GUI frame and each key where cursor
                             ;; visibility was checked fell back to
                             ;; laying the line out from the window start.
                             (= (window-last-width window)
                                (window-body-width window))
                             (integer? (window-last-height window))
                             (= (window-last-height window)
                                (window-body-height window))
                             (or (= (window-last-modified window)
                                    (buffer-modified-tick ed))
                                 (>= first-changed cursor-start))
                             (current-matrix-row-start-index window cursor-start))))
                  (if row-index
                      (let ((k (%row-of-position window cursor-start
                                                 (- pt cursor-start))))
                        (when (>= (+ row-index k) vheight)
                          (recenter-window-on-cursor! window ed pt vheight)))
                      ;; walk down from the start to the cursor's line,
                      ;; counting rows
                      (let loop ((pos start) (used 0))
                        (cond
                         ((>= used vheight)
                          ;; the cursor's line has fallen off the bottom
                          (recenter-window-on-cursor! window ed pt vheight))
                         ((= pos cursor-start)
                          ;; the cursor's line: visible only if its own row
                          ;; is (`%row-of-position`: a point on the newline
                          ;; of a wrapped line is on its last row)
                          (let ((k (%row-of-position window pos
                                                     (- pt cursor-start))))
                            (when (>= (+ used k) vheight)
                              ;; its row is below the window, so point is
                              ;; not visible
                              (recenter-window-on-cursor! window ed pt vheight))))
                         (else
                          (let ((next (line-next-start ed pos)))
                            ;; visible as it stands, or the walk ran past
                            ;; the end of the buffer, where there is
                            ;; nothing below to draw
                            (if next
                                (loop next
                                      (+ used (window-line-rows-at window pos)))
                                #t))))))))))))))

    (define (hscroll-window! window)
      ;; Auto hscrolling: bring WINDOW's point back into the window's
      ;; horizontal view when it has left it, before the window is drawn.
      ;; This is GNU Emacs's `hscroll_window_tree' (`xdisp.c:16625'),
      ;; which redisplay runs on every window before their matrices are
      ;; rebuilt, with the settings it reads off the buffer:
      ;; `auto-hscroll-mode' (t by default), `hscroll-margin' (5) and
      ;; `hscroll-step' (0).
      ;;
      ;; What it does, in the C's order:
      ;;
      ;;   * auto hscrolling that `scroll-left'/`scroll-right' suspended
      ;;     resumes when the window's point has moved since the last
      ;;     redisplay (`xdisp.c:16756': `w->suspend_auto_hscroll' clears
      ;;     when `window-point' differs from `old_pointm'), and the
      ;;     point is then remembered for the next comparison;
      ;;   * the cursor is in a *scroll margin* - within HSCROLL-MARGIN
      ;;     columns of the window's left edge while the window is
      ;;     already hscrolled, or within it of the right edge while the
      ;;     row is truncated there (`xdisp.c:16791-16800') - and the
      ;;     amount is then computed from the position of point on a line
      ;;     of infinite width.
      ;;
      ;; The amount is `hscroll-step''s: the default 0 means put point at
      ;; the window's horizontal centre (`xdisp.c:16851-16860',
      ;; `hscroll = max (0, it.current_x - text_area_width / 2)'), and a
      ;; measured `emacs -nw' confirms it: point at column 239 in an
      ;; 80-column window made `window-hscroll' 199 and the cursor sat in
      ;; column 40. The C's at-end-of-line variant (`text_area_width -
      ;; 4 * column_width' for the wanted position, `:16857') is not
      ;; ported: the iterator stops on the character at point, never on
      ;; the line break, and a point on the line break was measured
      ;; centring anyway (`goto-char' onto the break of a 250-column line
      ;; gave hscroll 210 = 250 - 80/2). The C's third trigger, for
      ;; `auto-hscroll-mode' = `current-line', belongs to that mode and
      ;; that mode is not ported.
      ;;
      ;; One knowing deviation: the C measures point's position from the
      ;; *cursor row of the previous redisplay* and converges over two
      ;; redisplays when point has moved to another line (a move onto a
      ;; short line from an hscrolled one resets the hscroll there). Here
      ;; the position is the point's own line's, so the same steady state
      ;; is reached in the one redisplay this renderer does.
      ;;--------------------------------------------------------------
      (let* ((ed (window-buffer window))
             (h (%window-hscroll window))
             (point (window-point window)))
        (when (and (%window-suspend-auto-hscroll? window)
                   (not (equal? point (%window-old-point window))))
          ;; "If the position of this window's point has explicitly
          ;; changed, no more suspend auto hscrolling" (`xdisp.c:16756')
          (set!%window-suspend-auto-hscroll? window #f))
        (set!%window-old-point window point)
        ;; **Nothing to decide when the window cannot be hscrolled.**
        ;; The two triggers below are "already hscrolled and the cursor
        ;; is in the left margin" and "the row is truncated at the right
        ;; edge and the cursor is in that margin". In a *wrapping*
        ;; window (`truncate-lines` off, the default) the second cannot
        ;; apply, and with `hscroll` 0 the first cannot either - so the
        ;; whole computation is skipped, and with it a layout of the
        ;; cursor's line on every redisplay. Measured on Gtk: the
        ;; cursor-line walk (`buffer-line-texts-at` and `scan_for_column`)
        ;; was ~1 ms and most of the allocation of a keystroke that had
        ;; changed nothing at all.
        (when (and (buffer-auto-hscroll-mode ed)
                   (or (> h 0) (not (window-wraps? window))))
        ;; The column is the *window's* point's, as the C's is
        ;; (`xdisp.c:16809' reads `marker_position (w->pointm)' for a
        ;; window that is not the selected one) - the buffer's own
        ;; cursor is only this window's point when it is the selected
        ;; one, so hscrolling a second frame's window would otherwise
        ;; follow the first frame's cursor.
        (let* ((start-of-point (text-editor-get-start-of-line ed point))
               (texts (buffer-line-texts-at window start-of-point))
               (width (window-body-width window))
               (margin (max 0 (buffer-hscroll-margin ed)))
               (point-x (if texts
                            (current-line-display-column
                             ed (- point start-of-point))
                            0))
               (cursor-x (max 0 (- point-x h)))
               (truncated-right?
                (and texts
                     (not (window-wraps? window))
                     (> (line-texts-width texts) (+ h width -1))))
               (step (buffer-hscroll-step ed))
               (wanted
                ;; `hscroll-step' 0 - neither a float nor a positive
                ;; integer is ported - centres point
                (quotient width 2))
               (new-h (max (max 0 (- point-x wanted))
                           (%window-min-hscroll window))))
          (when (and (not (%window-suspend-auto-hscroll? window))
                     (or (and (> h 0) (<= cursor-x margin))
                         (and truncated-right?
                              (>= cursor-x (- width margin))))
                     (not (= new-h h)))
            (set!%window-hscroll window new-h))))))

    (define *mode-line-window* (make-parameter #f))

    (define (mode-line-window-selected-p)
      ;; GNU Emacs's `mode-line-window-selected-p' (`bindings.el:872'):
      ;; "Return non-nil if we're updating the mode line for the selected
      ;; window. This function is meant to be called in `:eval' mode line
      ;; constructs to allow altering the look of the mode line depending
      ;; on whether the mode line belongs to the currently selected window
      ;; or not."
      ;;
      ;; The C compares `(selected-window)' against `old-selected-window',
      ;; because `display_mode_lines' *rebinds* `selected-window' to the
      ;; window whose mode line it is drawing and keeps the real one in
      ;; `old-selected-window' (`xdisp.c:29099'). This renderer does not
      ;; rebind `selected-window' - it binds `*mode-line-window*' around
      ;; the `format-mode-line' call - so the two sides are the same
      ;; comparison with the names the other way round.
      ;;
      ;; The C's second arm, a minibuffer active on some other window,
      ;; has no counterpart: the prompt is drawn on the selected frame
      ;; alone and `with-selected-window' is not ported.
      ;;--------------------------------------------------------------
      (eq? (selected-window) (*old-selected-window*)))

    ;;----------------------------------------------------------------
    ;; The mode line as a set of buttons - `bindings.el`'s own commands
    ;;----------------------------------------------------------------
    ;;
    ;; `mode-line-modified`, `mode-line-remote`, `%n` and the buffer
    ;; identification are *propertized strings* in Emacs: a `local-map`
    ;; (or `keymap`) property makes the characters a button and a
    ;; `mouse-face` makes them light up under the pointer. This renderer
    ;; honours both already - the click path reads the clicked string's
    ;; maps (`lookup-keymaps`, `keyboard.scm`) and `draw-mode-line!`
    ;; paints the `mouse-face` run - so what was missing was the
    ;; constructs themselves and the commands they name.
    ;;
    ;; **The `help-echo` properties are displayed by
    ;; `note_mouse_highlight`** (at the end of this file): Emacs shows
    ;; them through `show-help-function` (`keyboard.c:2259`) and
    ;; `tooltip.el`, and both are ported now.

    (define (mode-line-default-help-echo window)
      ;; GNU Emacs's `mode-line-default-help-echo` (`bindings.el:128`):
      ;; "Return default help echo text for WINDOW's mode line."
      ;;
      ;; This is the help a stretch of the mode line with no `help-echo`
      ;; property of its own shows - the C hangs it off the window as
      ;; `w->mode_line_help_echo` when the mode line is formatted and
      ;; `note_line_or_margin_highlight` falls back to it. The four
      ;; conditions are the C's, each spelling out when a mouse button
      ;; would do something: select the window, drag its bottom edge,
      ;; make it the only window, delete it.
      ;;--------------------------------------------------------------
      (let* ((frame (window-frame window))
             (line-1a
              ;; "Show text to select window only if the window is not
              ;; selected."
              (not (eq? window (frame-selected-window frame))))
             (line-1b
              ;; "Show text to drag mode line if either the window is not
              ;; at the bottom of its frame or the minibuffer window of
              ;; this frame can be resized." The check matches a
              ;; corresponding one in `mouse-drag-mode-line`.
              (or (not (window-at-side-p window 'bottom))
                  (let ((mini-window (frame-minibuffer-window frame)))
                    (and (eq? frame (window-frame mini-window))
                         (or (minibuffer-window-active-p mini-window)
                             (not (*resize-mini-windows*)))))))
             (line-2
              ;; "Show text make window occupy the whole frame only if it
              ;; doesn't already do that."
              (not (eq? window (frame-root-window frame))))
             (line-3
              ;; "Show text to delete window only if that's possible."
              (not (eq? window (frame-root-window frame)))))
        ;; The `if` is not a `when`: Elisp's nil for "no help" must be
        ;; `#f`, and this function's answer is passed to `(string? ...)`
        ;; - a `when` that does not fire answers the *unspecified* value,
        ;; which is true in Scheme.
        ;;
        ;; **Every piece is an `if` and not a `when`.** Elisp's `concat`
        ;; reads nil as "contributes nothing", which `(fns.c)`'s port
        ;; spells with `#f`; the *unspecified* value a `when` answers
        ;; when its test fails is not nil, and `concat` rejects it
        ;; ("Wrong type argument: sequencep"). This is the `when`-as-a-
        ;; value trap the handoffs name, met inside a `concat`.
        (if (or line-1a line-1b line-2 line-3)
            (concat
             (if (or line-1a line-1b)
                 (concat
                  "mouse-1: "
                  (if line-1a "Select window" #f)
                  (if line-1b
                      (if line-1a " (drag to resize)" "Drag to resize")
                      #f)
                  (if (or line-2 line-3) "\n" #f))
                 #f)
             (if line-2
                 (concat
                  "mouse-2: Make window occupy whole frame"
                  (if line-3 "\n" #f))
                 #f)
             (if line-3 "mouse-3: Remove window from frame" #f))
            #f)))

    (define-custom *scroll-margin* 0
      "Number of lines of margin at the top and bottom of a window.
Trigger automatic scrolling whenever point gets within this many lines
of the top or bottom of the window (see info node `Auto Scrolling')."
      ;; GNU Emacs's `scroll-margin` (`xdisp.c:38756') - a `cus-start'
      ;; user option despite being a C DEFVAR_INT.
      :type 'integer
      :group 'windows)

    (define-custom *maximum-scroll-margin* 0.25
      "Maximum effective value of `scroll-margin'.
Given as a fraction of the current window's lines.  The value should
be a floating point number between 0.0 and 0.5.  The effective maximum
is limited to (/ (1- window-lines) 2).  Non-float values for this
variable are ignored and the default 0.25 is used instead."
      ;; `xdisp.c:38762'.
      :type 'float
      :group 'windows)

    (define-custom *mode-line-default-help-echo* mode-line-default-help-echo
      "Default help text for the mode line.
If the value is a string, it specifies the tooltip or echo area
message to display when the mouse is moved over the mode line.
If the value is a function, call that function with one argument
- the window whose mode line to display.  If the text at the
mouse position has a `help-echo' text property, that overrides
this variable."
      :type '(choice (const :tag "No help" :value nil)
                     function
                     (string :tag "Text"))
      :group 'mode-line)

    (define *set-buffer-file-coding-system-function* (make-parameter #f))

    (define *set-buffer-file-coding-system-command* (make-parameter #f))
    ;; ^ The *command* - `bindings.el`'s coding-system item mouse-3 calls
    ;; it interactively, so it needs the prompt, which the one-argument
    ;; seam above does not have. `mule-cmds.scm` installs both.

    (define *describe-coding-system-function* (make-parameter #f))
    ;; ^ `describe-coding-system` (`mule-diag.el:408`), which is
    ;; `mule-diag.scm`'s and above this library; installed as it loads.
    ;; ^ The seam `mode-line-change-eol` reaches `set-buffer-file-coding-system`
    ;; through. That function is `mule-cmds.scm`'s, and `mule-cmds`
    ;; imports `files` and `minibuffer`, which import this library - so
    ;; the call has to come *down* from there, as `barf-if-buffer-read-only`
    ;; comes down into `command.scm`. `mule-cmds.scm` installs it as it
    ;; loads; a session without that library gets an error naming the
    ;; function, which is the honest report.

    (define (make-mode-line-mouse-map mouse function)
      ;; GNU Emacs's `make-mode-line-mouse-map` (`bindings.el:30`):
      ;; "Return a keymap with single entry for mouse key MOUSE on the
      ;; mode line. MOUSE is defined to run function FUNCTION with no
      ;; args in the buffer corresponding to the mode line clicked."
      ;;--------------------------------------------------------------
      (let ((map (make-sparse-keymap)))
        (define-key map (vector 'mode-line mouse) function)
        map))

    (define-command (mode-line-toggle-read-only event)
      "Like toggling `read-only-mode', for the mode-line."
      (interactive "e")
      (with-selected-window (posn-window (event-start event))
        (read-only-mode 'toggle)))

    (define-command (mode-line-toggle-modified event)
      "Toggle the buffer-modified flag from the mode-line."
      (interactive "e")
      (with-selected-window (posn-window (event-start event))
        (set-buffer-modified-p (not (buffer-modified-p)))
        (force-mode-line-update)))

    (define-command (mode-line-widen event)
      "Widen a buffer from the mode-line."
      (interactive "e")
      (with-selected-window (posn-window (event-start event))
        (widen)
        (force-mode-line-update)))

    (define-command (mode-line-change-eol event)
      "Cycle through the various possible kinds of end-of-line styles."
      (interactive "e")
      (with-selected-window (posn-window (event-start event))
        (let* ((eol (coding-system-eol-type
                     (buffer-local-value (current-buffer)
                                         'buffer-file-coding-system
                                         'utf-8-unix)))
               (set (or (*set-buffer-file-coding-system-function*)
                        (error "~a"
                               (string-append
                                "`set-buffer-file-coding-system' is not"
                                " available (import (schemacs international mule-cmds))")))))
          ;; `(cond ((eq eol 0) 'dos) ((eq eol 1) 'mac) (t 'unix))` in the
          ;; C, whose eol types are the integers this tree spells as
          ;; symbols - an undecided eol (`#f`) takes the same `unix`
          ;; branch there and here.
          (set (cond ((eq? eol 'unix) 'dos)
                     ((eq? eol 'dos) 'mac)
                     (else 'unix))))))

    ;; The buffer-name commands, `bindings.el:874-884`: a click on the
    ;; name goes to the previous buffer and mouse-3 to the next, in the
    ;; *clicked* window.

    (define-command (mode-line-previous-buffer event)
      "Like `previous-buffer', but temporarily select EVENT's window."
      (interactive "e")
      (with-selected-window (posn-window (event-start event))
        ;; `(previous-buffer)` in Emacs: the default count, and the quiet
        ;; arm - this tree's commands take the optional arguments
        ;; explicitly (the `split-window-below` rule).
        (previous-buffer #f #f)))

    (define-command (mode-line-next-buffer event)
      "Like `next-buffer', but temporarily select EVENT's window."
      (interactive "e")
      (with-selected-window (posn-window (event-start event))
        (next-buffer #f #f)))

    (define mode-line-read-only-map
      (make-mode-line-mouse-map 'mouse-1 mode-line-toggle-read-only))
    (define mode-line-modified-map
      (make-mode-line-mouse-map 'mouse-1 mode-line-toggle-modified))
    (define mode-line-widen-map
      (make-mode-line-mouse-map 'mouse-2 mode-line-widen))
    (define mode-line-change-eol-map
      (make-mode-line-mouse-map 'mouse-1 mode-line-change-eol))

    ;; The coding-system item's map - `bindings.el:74-88`. Emacs binds
    ;; two anonymous `(lambda (e) (interactive "e") ...)` functions;
    ;; here they are named commands, because a binding in this tree is a
    ;; procedure and only a command has an interactive specification.
    (define-command (mode-line-coding-system-describe event)
      "Describe WINDOW's buffer coding system from the mode line."
      (interactive "e")
      (with-selected-window (posn-window (event-start event))
        (let ((coding (buffer-local-value (window-buffer (selected-window))
                                          'buffer-file-coding-system
                                          'utf-8-unix)))
          (when (and (*enable-multibyte-characters*) coding)
            ((or (*describe-coding-system-function*)
                 (error "~a"
                        (string-append
                         "`describe-coding-system' is not available"
                         " (import (schemacs international mule-diag))")))
             coding)))))

    (define-command (mode-line-coding-system-set event)
      "Set the buffer coding system from the mode line."
      (interactive "e")
      (with-selected-window (posn-window (event-start event))
        (let ((command (*set-buffer-file-coding-system-command*)))
          (if command
              (call-interactively command)
              (error "~a"
                     (string-append
                      "`set-buffer-file-coding-system' is not available"
                      " (import (schemacs international mule-cmds))"))))))

    (define mode-line-coding-system-map
      (let ((map (make-sparse-keymap)))
        (define-key map (vector 'mode-line 'mouse-1)
                    mode-line-coding-system-describe)
        (define-key map (vector 'mode-line 'mouse-3)
                    mode-line-coding-system-set)
        map))

    (define (mode-line-mule-info-help-echo window object point)
      ;; GNU Emacs's `mode-line-mule-info-help-echo` (`bindings.el:188`):
      ;; "Return help text specifying WINDOW's buffer coding system."
      ;;--------------------------------------------------------------
      (with-current-buffer (window-buffer window)
        (let ((coding (buffer-local-value (current-buffer)
                                          'buffer-file-coding-system
                                          ;; `%z` reads it the same way,
                                          ;; with the same literal: the
                                          ;; variable is `files.scm`'s,
                                          ;; above this library.
                                          'utf-8-unix)))
          (if coding
              (format #f
                      (string-append
                       "Buffer coding system (~a): ~a\n"
                       "mouse-1: Describe coding system\n"
                       "mouse-3: Set coding system")
                      (if (*enable-multibyte-characters*) "multi-byte" "unibyte")
                      coding)
              "Buffer coding system: none specified"))))

    (define mode-line-buffer-identification-map
      ;; `bindings.el:775`'s `defvar-keymap` less its header-line half
      ;; (this tree has no header line): mouse-1 is the previous buffer,
      ;; mouse-3 the next. Emacs also binds the header line's `down-`
      ;; events to `ignore` "so that the global keymap won't shine
      ;; through"; the mode line needs none, its `down-mouse-1` being the
      ;; drag handle - and an unbound press on this map is disposed of by
      ;; the C's mouse-event fallback anyway.
      (let ((map (make-sparse-keymap)))
        (define-key map (vector 'mode-line 'mouse-1) mode-line-previous-buffer)
        (define-key map (vector 'mode-line 'mouse-3) mode-line-next-buffer)
        map))

    ;; The mode name's and the lighters' buttons - `bindings.el:571-596`.
    ;;
    ;; **Departure**: Emacs binds the two menus as `(menu-item ... :filter
    ;; ...)` values and `read_char`'s menu prompting pops the keymap a
    ;; filter answers. This tree has neither the filter arm in a key
    ;; lookup nor the menu-prompting path, so the presses are bound to
    ;; the commands `mouse.scm` defines that build the same menu and pop
    ;; it at the click (`mouse-menu-major-mode-menu`,
    ;; `mode-line-minor-mode-menu`). `mouse.el`'s own menu builders -
    ;; `mouse-menu-major-mode-map`, `bindings--sort-menu-keymap` - are
    ;; the C code, ported where they belong.

    (define mode-line-major-mode-help-echo
      ;; `bindings.el:600`
      "Major mode\nmouse-1: Display major mode menu\nmouse-2: Show help for major mode\nmouse-3: Toggle minor modes")

    (define mode-line-minor-mode-help-echo
      ;; `bindings.el:539`
      "Minor mode\nmouse-1: Display minor mode menu\nmouse-2: Show help for minor mode\nmouse-3: Toggle minor modes")

    (define mode-line-major-mode-keymap
      (let ((map (make-sparse-keymap)))
        (define-key map (vector 'mode-line 'down-mouse-1)
                    'mouse-menu-major-mode-menu)
        (define-key map (vector 'mode-line 'mouse-2) 'describe-mode)
        (define-key map (vector 'mode-line 'down-mouse-3)
                    'mode-line-minor-mode-menu)
        map))

    (define mode-line-minor-mode-keymap
      (let ((map (make-sparse-keymap)))
        (define-key map (vector 'mode-line 'down-mouse-1)
                    'mouse-minor-mode-menu)
        (define-key map (vector 'mode-line 'mouse-2)
                    'mode-line-minor-mode-help)
        (define-key map (vector 'mode-line 'down-mouse-3)
                    'mode-line-minor-mode-menu)
        map))

    ;; `bindings.el:404-460', the toggles menu and its sort. The entries
    ;; Emacs has whose modes this tree carries, with the same labels,
    ;; help strings and `:button` forms - less the ones this tree's
    ;; imports reach, which is what keeps a click from signalling.
    ;;
    ;; **The `:button` expressions name this tree's readers.** Emacs's
    ;; minor-mode variable and command share one symbol; here the
    ;; command is a procedure and the state is a buffer-local slot
    ;; whose accessor is the reader (`buffer-overwrite-mode`,
    ;; `font-lock-mode-on?`, `buffer-auto-fill-function`) - and
    ;; `menu-item-eval-property` evaluates the form in the ambient
    ;; module, the editor's user environment, which `imports.scm`
    ;; fills. A user's own `imports.scm` that omits a library disables
    ;; the item quietly, the same rule the menu-bar items live by.
    (define mode-line-mode-menu
      (let ((map (make-sparse-keymap "Minor Modes")))
        (define-key map (vector 'auto-fill-mode)
          '(menu-item "Auto fill (Fill)" auto-fill-mode
                      :help "Automatically insert new lines"
                      :button (:toggle . (buffer-auto-fill-function
                                          (current-buffer)))))
        (define-key map (vector 'font-lock-mode)
          '(menu-item "Font Lock" font-lock-mode
                      :help "Syntax coloring"
                      :button (:toggle . (font-lock-mode-on?))))
        (define-key map (vector 'overwrite-mode)
          '(menu-item "Overwrite (Ovwrt)" overwrite-mode
                      :help "Overwrite mode: typed characters replace existing text"
                      :button (:toggle . (buffer-overwrite-mode
                                          (current-buffer)))))
        map))

    (define (bindings--menu-item-string item)
      ;; GNU Emacs's `bindings--menu-item-string` (`bindings.el:404`):
      ;; "Return the menu-item string for ITEM, or nil if not a
      ;; menu-item." `(eval name t)` is the string itself for the
      ;; menus here, whose item names are literals.
      (cond
       ((and (pair? item) (eq? (car item) 'menu-item) (pair? (cdr item)))
        (let ((name (cadr item)))
          (and (string? name) name)))
       ((and (pair? item) (string? (car item)))
        (car item))
       (else #f)))

    (define (bindings--sort-menu-keymap map)
      ;; GNU Emacs's `bindings--sort-menu-keymap` (`bindings.el:410`);
      ;; "Sort the bindings in MAP in alphabetical order by menu-item
      ;; string. The order of bindings in a keymap matters only when it
      ;; is used as a menu."
      ;;
      ;; **The answer is a record keymap here**, where Emacs `nconc`s a
      ;; list keymap onto a fresh one: `x-popup-menu` takes the record.
      ;; The sorted entries are defined back to front, because
      ;; `define-key` prepends and a menu draws in the map's own order.
      (let ((bindings '())
            (prompt (keymap-prompt map)))
        (map-keymap
         (lambda (key item)
           (set! bindings (cons (cons key item) bindings)))
         map)
        (let ((sorted (sort bindings
                            (lambda (a b)
                              (string<? (or (bindings--menu-item-string (cdr a))
                                            "")
                                        (or (bindings--menu-item-string (cdr b))
                                            "")))))
              (out (make-sparse-keymap prompt)))
          (for-each
           (lambda (entry)
             (define-key out (vector (car entry)) (cdr entry)))
           (reverse sorted))
          out)))

    ;;----------------------------------------------------------------
    ;; The line and column item - `bindings.el:620-762'
    ;;----------------------------------------------------------------
    ;;
    ;; `mode-line-position` is what decides whether the line and column
    ;; show at all, and the percentages in front of them. The three
    ;; modes are `simple.scm`'s; their values are read through the
    ;; construct's symbol conditionals, which `mode-line-symbol-value`
    ;; resolves.

    (define mode-line-column-line-number-mode-map
      ;; `bindings.el:620`'s keymap. **Departure**: Emacs binds
      ;; `[mode-line down-mouse-1]` to the menu keymap itself and
      ;; `read_char`'s menu prompting pops it; this tree has no such
      ;; prompting, so the press is bound to the command `mouse.scm`
      ;; defines (`mode-line-line-column-menu`) - the same shape as the
      ;; mode name's and the lighters' menus.
      (let ((map (make-sparse-keymap)))
        (define-key map (vector 'mode-line 'down-mouse-1)
                    'mode-line-line-column-menu)
        map))

    (define line-column-mode-menu
      ;; The `menu-map` of `bindings.el:621-636', less the header-line
      ;; half. The `:button` forms name the modes' generated readers,
      ;; for the reason `mode-line-mode-menu`'s do.
      (let ((menu-map (make-sparse-keymap
                       "Toggle Line and Column Number Display")))
        (define-key menu-map (vector 'size-indication-mode)
          '(menu-item "Display Size Indication" size-indication-mode
                      :help "Toggle displaying a size indication in the mode-line"
                      :button (:toggle . (size-indication-mode-variable))))
        (define-key menu-map (vector 'line-number-mode)
          '(menu-item "Display Line Numbers" line-number-mode
                      :help "Toggle displaying line numbers in the mode-line"
                      :button (:toggle . (line-number-mode-variable))))
        (define-key menu-map (vector 'column-number-mode)
          '(menu-item "Display Column Numbers" column-number-mode
                      :help "Toggle displaying column numbers in the mode-line"
                      :button (:toggle . (column-number-mode-variable))))
        menu-map))

    (define mode-line-position--column-line-properties
      ;; `bindings.el:721`'s `defconst`, the properties the line and
      ;; column text carries.
      (list 'local-map mode-line-column-line-number-mode-map
            'mouse-face 'mode-line-highlight
            'help-echo "Line number and Column number\nmouse-1: Display Line and Column Mode Menu"))

    (define-custom *mode-line-percent-position* '(-3 "%p")
      "Specification of \"percentage offset\" of window through buffer.
This option specifies both the field width and the type of offset
displayed in `mode-line-position', a component of the default
`mode-line-format'.

 nil        -- do not display the percentage offset
 '(-3 \"%o\") -- size of text above the window top as percentage of
                   text outside the window
 '(-3 \"%p\") -- size of text above the window top as percentage of
                   all the buffer text
 '(-3 \"%P\") -- size of text above the window bottom as percentage
                   of all the buffer text
 '(6 \"%q\")  -- percentage offsets of both top and bottom of the
                   window, separated by a dash"
      :type '(choice (const :tag "No percentage" nil)
                     (cons integer string))
      :version "28.1"
      :group 'mode-line)

    (define-custom *mode-line-position-line-format* '(" L%l")
      "Format used to display line numbers in the mode line.
This is used when `line-number-mode' is switched on.  The \"%l\"
format spec will be replaced by the line number.

Also see `mode-line-position-column-line-format'."
      :type '(list string)
      :version "28.1"
      :group 'mode-line)

    (define-custom *mode-line-position-column-format* '(" C%c")
      "Format used to display column numbers in the mode line.
This is used when `column-number-mode' is switched on.  The
\"%c\" format spec is replaced by the zero-based column number,
and \"%C\" is replaced by the one-based column number.

Also see `mode-line-position-column-line-format'."
      :type '(list string)
      :version "28.1"
      :group 'mode-line)

    (define-custom *mode-line-position-column-line-format* '(" (%l,%c)")
      "Format used to display combined line/column numbers in the mode line.
This is used when `column-number-mode' and `line-number-mode' are
switched on.  The \"%c\" format spec will be replaced by the
column number, which is zero-based if
`column-number-indicator-zero-based' is non-nil, and one-based if
`column-number-indicator-zero-based' is nil."
      :type '(list string)
      :version "28.1"
      :group 'mode-line)

    (define-custom *column-number-indicator-zero-based* #t
      "When non-nil, mode line displays column numbers zero-based.

This variable has effect only when Column Number mode is turned on,
which displays column numbers in the mode line."
      :type 'boolean
      :group 'mode-line)

    ;; **The default is computed once, before the declaration.** Emacs
    ;; keeps `mode-line-position''s defcustom value as a quoted form
    ;; whose `:eval' entries are lambda *forms*; re-evaluating it gives
    ;; back the same constants. Here the entries are real closures, so a
    ;; standard kept as the constructor expression would make a fresh
    ;; copy at every `custom--standard-value' call - not `equal?' to the
    ;; parameter's value - and `customize-rogue' reported this option at
    ;; every startup. One shared value is the faithful answer.
    (define %mode-line-position-default
      (list
       (append (list ':propertize (list "" 'mode-line-percent-position))
               (list 'local-map mode-line-column-line-number-mode-map
                     'mouse-face 'mode-line-highlight
                     'help-echo "Window Scroll Percentage\nmouse-1: Display Line and Column Mode Menu"))
       (list 'size-indication-mode
             (list 8 (propertize " of %I"
                                 'local-map mode-line-column-line-number-mode-map
                                 'mouse-face 'mode-line-highlight
                                 'help-echo "Size indication mode\nmouse-1: Display Line and Column Mode Menu")))
       (list 'line-number-mode
             (list 'column-number-mode
                   (list 'column-number-indicator-zero-based
                         (list 10 (append
                                   (list ':propertize
                                         'mode-line-position-column-line-format)
                                   mode-line-position--column-line-properties))
                         (list 10 (append
                                   (list ':propertize
                                         (list ':eval
                                               (lambda ()
                                                 (string-replace
                                                  "%c" "%C"
                                                  (car (*mode-line-position-column-line-format*))))))
                                   mode-line-position--column-line-properties)))
                   (list 6 (append
                            (list ':propertize
                                  'mode-line-position-line-format)
                            mode-line-position--column-line-properties)))
             (list 'column-number-mode
                   (list 'column-number-indicator-zero-based
                         (list 6 (append
                                  (list ':propertize
                                        'mode-line-position-column-format)
                                  mode-line-position--column-line-properties))
                         (list 6 (append
                                  (list ':propertize
                                        (list ':eval
                                              (lambda ()
                                                (string-replace
                                                 "%c" "%C"
                                                 (car (*mode-line-position-column-format*))))))
                                  mode-line-position--column-line-properties)))))))

    (define-custom *mode-line-position* %mode-line-position-default
      "Mode line construct for displaying the position in the buffer.
Normally displays the buffer percentage and, optionally, the
buffer size, the line number and the column number."
      :type 'sexp
      :group 'mode-line)

    ;; The help text `bindings.el` hangs on these items. They read their
    ;; window rather than the current buffer, which is the C's contract
    ;; for a `help-echo` function - `(WINDOW OBJECT POS)`.

    (define (mode-line-read-only-help-echo window object point)
      "Return help text specifying WINDOW's buffer read-only status."
      (format #f "Buffer is ~a\nmouse-1: Toggle"
              (if (buffer-read-only? (window-buffer window))
                  "read-only"
                  "writable")))

    (define (mode-line-modified-help-echo window object point)
      "Return help text specifying WINDOW's buffer modification status."
      (format #f "Buffer is ~amodified\nmouse-1: Toggle modification state"
              (if (buffer-modified-p (window-buffer window)) "" "not ")))

    (define (mode-line-remote-help-echo window object point)
      (let ((dir (buffer-local-value (window-buffer window)
                                     'default-directory #f)))
        (if (string? dir)
            (string-append (if (file-remote-p dir)
                               "Current directory is remote: "
                               "Current directory is local: ")
                           dir)
            "Current directory is nil")))

    (define mode-line-modified
      ;; GNU Emacs's `mode-line-modified` (`bindings.el:251`): `%1*` for
      ;; the read-only flag and `%1+` for the modified one, each with its
      ;; own map and the highlight face. The `%1*` expansion inherits
      ;; these properties through `inherit-mode-line-properties`, which
      ;; is the C's `display_mode_element` applying the enclosing
      ;; string's properties to what a `%` produces.
      ;; **The `help-echo` values are the functions, not their symbols.**
      ;; `bindings.el` writes `'help-echo 'mode-line-read-only-help-echo`,
      ;; and Emacs resolves the symbol through its obarray because
      ;; `FUNCTIONP` is true for a symbol with a function definition.
      ;; This tree has no function obarray, so the value is the procedure
      ;; itself - the same choice a keymap here makes when it holds a
      ;; command. `show-help-echo` calls a procedure value and evaluates
      ;; anything else.
      (list (propertize "%1*"
                        'help-echo mode-line-read-only-help-echo
                        'local-map mode-line-read-only-map
                        'mouse-face 'mode-line-highlight)
            (propertize "%1+"
                        'help-echo mode-line-modified-help-echo
                        'local-map mode-line-modified-map
                        'mouse-face 'mode-line-highlight)))

    (define mode-line-remote
      ;; GNU Emacs's `mode-line-remote` (`bindings.el:269`): `%1@` with a
      ;; highlight face and a help string that says whether the buffer's
      ;; directory is remote.
      (list (propertize "%1@"
                        'mouse-face 'mode-line-highlight
                        'help-echo mode-line-remote-help-echo)))

    (define mode-line-narrowed
      ;; The `%n` element of Emacs's `mode-line-modes` (`bindings.el:605`)
      ;; with its map: "mouse-2: Remove narrowing from buffer".
      (propertize " Narrow"
                  'help-echo "mouse-2: Remove narrowing from buffer"
                  'mouse-face 'mode-line-highlight
                  'local-map mode-line-widen-map))

    (define (propertized-buffer-identification fmt)
      ;; GNU Emacs's `propertized-buffer-identification` (`bindings.el:786`):
      ;; "Return a list suitable for `mode-line-buffer-identification'.
      ;; FMT is a format specifier such as \"%12b\". This function adds
      ;; text properties for face, help-echo, and local-map to it."
      ;;--------------------------------------------------------------
      (list (propertize fmt
                        'face 'mode-line-buffer-id
                        'help-echo
                        "Buffer name\nmouse-1: Previous buffer\nmouse-3: Next buffer"
                        'mouse-face 'mode-line-highlight
                        'local-map mode-line-buffer-identification-map)))

    (define mode-line-buffer-identification
      ;; GNU Emacs's `mode-line-buffer-identification` (`bindings.el:797`),
      ;; whose default is `(propertized-buffer-identification "%12b")`.
      (propertized-buffer-identification "%12b"))

    (define mode-line-eol-desc-cache '())
    ;; ^ GNU Emacs's `mode-line-eol-desc-cache` (`bindings.el:99`): a list
    ;; of `(EOL MNEMONIC . DESC)` entries, the propertized descriptor
    ;; reused until the buffer's eol mnemonic changes. Caching it is not
    ;; optional: building the `help-echo` string with `format` and
    ;; `propertize`-ing the descriptor cost ~9 KB on every redisplay of
    ;; the default mode line (measured with the allocation probe).

    (define (mode-line-eol-desc)
      ;; The mode-line mnemonic for the EOL convention of WINDOW's buffer:
      ;; GNU Emacs's `mode-line-eol-desc' (`bindings.el:101'), which reads
      ;; `coding-system-eol-type' of `buffer-file-coding-system'.
      ;;
      ;; **It is the coding system's *eol type* and not a `line-break-*'
      ;; value**, which is what this read while the buffer's variable held
      ;; an eol convention instead of a coding system. The mnemonics are
      ;; `coding-system-eol-type-mnemonic''s (`mule.el`): `":"' for UNIX,
      ;; `"(DOS)"' for DOS and `"(Mac)"' for Mac, with an undecided eol
      ;; giving `eol-mnemonic-undecided', which is `":"' too.
      ;;
      ;; **The mnemonic is a button**: Emacs propertizes it with a
      ;; `keymap` for `mode-line-change-eol` and the highlight face, and
      ;; the help string names the convention. The cache is Emacs's own:
      ;; an entry for this eol is reused when its mnemonic still matches,
      ;; and the whole cache is flushed when a matching eol has a stale
      ;; mnemonic (a coding-system change under the same eol type).
      ;;--------------------------------------------------------------
      (let* ((window (*mode-line-window*))
             (cs (buffer-local-value (window-buffer window)
                                     'buffer-file-coding-system
                                     'utf-8-unix))
             (eol (coding-system-eol-type cs))
             (desc (cond ((eq? eol 'dos) "(DOS)")
                         ((eq? eol 'mac) "(Mac)")
                         (else ":")))
             (entry (assq eol mode-line-eol-desc-cache)))
        (if (and entry (equal? (cadr entry) desc))
            (cddr entry)
            (begin
              (when entry
                (set! mode-line-eol-desc-cache '()))
              (let ((new (propertize
                          desc
                          'help-echo
                          (format #f "End-of-line style: ~a\nmouse-1: Cycle"
                                  (cond ((eq? eol 'unix) "Unix-style LF")
                                        ((eq? eol 'dos) "DOS-style CRLF")
                                        ((eq? eol 'mac) "Mac-style CR")
                                        (else "Undecided")))
                          'keymap mode-line-change-eol-map
                          'mouse-face 'mode-line-highlight)))
                (set! mode-line-eol-desc-cache
                      (cons (cons eol (cons desc new))
                            mode-line-eol-desc-cache))
                new)))))

    (define %mode-line-mode-name-cache (make-hash-table))
    (define (mode-line-mode-name)
      ;; GNU Emacs's `mode-line-modes'' first element: the buffer's
      ;; `mode-name' between the delimiters `mode-line-modes-delimiters'
      ;; names - "(" and ")" by default, which is what makes a mode line
      ;; read `(Fundamental)'.
      ;;
      ;; GNU Emacs's `mode-line-modes` (`bindings.el:596') is
      ;; "(" MODE-NAME MODE-LINE-PROCESS %n MODE-LINE-MINOR-MODES ")" -
      ;; the lighters go *inside* the parentheses, which is what makes a
      ;; mode line read `(Fundamental Ovwrt)`. The two lighters start
      ;; with their own space, so nothing separates the name from them.
      ;;
      ;; Not ported from that construct: `mode-line-process` (no process
      ;; support) and the mouse maps on the name.
      ;;
      ;; **`%n` sits between the lighters and the `)`**, as the C's
      ;; construct has it, and is written out here rather than left as a
      ;; `%`-construct: this function builds the string the formatter
      ;; already expanded, so a `"%n"` in it would be printed as it
      ;; stands. A user's own `*mode-line-format*` that names `%n` gets it
      ;; from `mode-line-construct`.
      ;;--------------------------------------------------------------
      (let ((window (*mode-line-window*)))
        (if (not window)
            ""
            ;; `concat`, not `string-append`: the `%n` element is a
            ;; propertized string and only `concat` keeps its properties
            ;; (the `%1*` rule again).
            ;;
            ;; The mode name is the major-mode *button*: `bindings.el`'s
            ;; `(:propertize ("" mode-name) help-echo "Major mode..."
            ;; mouse-face mode-line-highlight local-map
            ;; mode-line-major-mode-keymap)` (`:601-611`).
            (concat "("
                    (let ((name (mode-name (window-buffer window))))
                      ;; **Host optimization (not in Emacs; DEPARTURES.md,
                      ;; 2026-12-23 tenth pass).** The mode name is a
                      ;; string that changes only on a mode switch; its
                      ;; propertized button string is cached by name.
                      (if (string? name)
                          (let ((hit (hash-ref %mode-line-mode-name-cache name #f)))
                            (or hit
                                (let ((s (propertize
                                          name
                                          'mouse-face 'mode-line-highlight
                                          'help-echo mode-line-major-mode-help-echo
                                          'local-map mode-line-major-mode-keymap)))
                                  (hash-set! %mode-line-mode-name-cache name s)
                                  s)))
                          (propertize
                           name
                           'mouse-face 'mode-line-highlight
                           'help-echo mode-line-major-mode-help-echo
                           'local-map mode-line-major-mode-keymap)))
                    ;; GNU Emacs's `mode-line-modes` puts `'("" mode-line-process)`
                    ;; here (`bindings.el:609'), between the mode name and
                    ;; `%n`: the value is itself a mode-line construct,
                    ;; which is how `compilation-start` shows `:run [0/1]`.
                    ;; A buffer with no `mode-line-process` contributes
                    ;; nothing.
                    (let ((process (buffer-local-value
                                    (window-buffer window) 'mode-line-process #f)))
                      (if process
                          (format-mode-line process window)
                          ""))
                    (mode-line-minor-modes)
                    (if (buffer-narrowed-p) mode-line-narrowed "")
                    ")"))))


    (define (minor-mode-indicator-value buffer indicator)
      ;; The *first* of the two evaluations an indicator goes through.
      ;; `minor-mode-alist` says "STRING need not be a string; any
      ;; mode-line construct is okay" - and `overwrite-mode`'s really is
      ;; not one: it is the symbol of the same name, which is the
      ;; *variable*, so what it stands for is that variable's value in
      ;; this buffer. That value is itself a symbol,
      ;; `overwrite-mode-textual` or `overwrite-mode-binary`, which
      ;; `minor-mode-lighter` below takes the second step on.
      ;;
      ;; Both steps collapsed into one is a bug worth naming: the
      ;; indicator was handed straight to `minor-mode-lighter`, which
      ;; looked for `overwrite-mode-textual` and was given
      ;; `overwrite-mode`, so every lighter came out empty and the mode
      ;; line said `(Fundamental)` in overwrite mode.
      ;;
      ;; **A list indicator is a mode-line construct and is evaluated**:
      ;; `text-scale-mode`'s is `(" " text-scale-mode-lighter)`, a space
      ;; and that variable's value in the buffer - which is how the
      ;; lighter reads ` +2`. The elements are evaluated and joined.
      ;;--------------------------------------------------------------
      (cond
       ((string? indicator) indicator)
       ((pair? indicator)
        (apply string-append
               (map (lambda (element)
                      (cond ((string? element) element)
                            ((symbol? element)
                             (let ((value (buffer-local-value buffer element #f)))
                               (if (string? value) value "")))
                            (else "")))
                    indicator)))
       ;; `symbol-value`'s rule: a buffer's own value if it has one,
       ;; otherwise the variable's *default* - which is where a `:global`
       ;; minor mode keeps its state (`default-value`, `data.scm`).
       ((symbol? indicator)
        (buffer-local-value buffer indicator (default-value indicator #f)))
       (else #f)))

    (define (minor-mode-lighter value)
      ;; The *second* evaluation: the symbol a variable held stands for
      ;; the string of the same name - `overwrite-mode-textual` is both
      ;; the name of the symbol and the name of the variable holding
      ;; " Ovwrt" (`simple.el:9384').
      ;;--------------------------------------------------------------
      (cond
       ((string? value) value)
       ((eq? value 'overwrite-mode-textual) *overwrite-mode-textual*)
       ((eq? value 'overwrite-mode-binary) *overwrite-mode-binary*)
       (else "")))

    (define (minor-mode-variable-true? buffer variable)
      ;; Whether VARIABLE - the first half of a `*minor-mode-alist*`
      ;; entry - is on in BUFFER. Emacs asks whether the variable is
      ;; bound and non-nil; this tree has no variable registry, so it is
      ;; asked of the buffer's own slots, where a `define-minor-mode`
      ;; mode's variable lives.
      ;;
      ;; `overwrite-mode` is not a flag: its value is the *kind* of
      ;; overwrite, `overwrite-mode-textual` or `-binary`, which is a
      ;; symbol and so true - the same answer the slot read gives, and
      ;; the one Emacs's `symbol-value` gives.
      ;;
      ;; The fallback is `symbol-value`'s: a variable with no local
      ;; value reads its *default*, which is where a `:global` minor
      ;; mode's state lives.
      ;;--------------------------------------------------------------
      (buffer-local-value buffer variable (default-value variable #f)))

    (define (mode-line-minor-modes)
      ;; GNU Emacs's `mode-line-minor-modes` (`bindings.el:468`), which
      ;; is `(:eval (mode-line--minor-modes))`: the lighters of the minor
      ;; modes that are on, concatenated.
      ;;
      ;; `mode-line--minor-modes` computes more than this - the
      ;; `mode-line-collapse-minor-modes` hiding, and the clickable menu
      ;; `mode-line--make-lighter-menu` makes - and neither is carried:
      ;; the hiding is a 31.1 option nothing here sets, and the menu is
      ;; `mouse.scm`'s `minor-mode-menu-from-indicator`, bound on the
      ;; lighters' own map below.
      ;;--------------------------------------------------------------
      (let ((window (*mode-line-window*)))
        (if (not window)
            ""
            (let ((buffer (window-buffer window)))
              ;; "Minor mode\nmouse-1: Display minor mode menu\n..." -
              ;; `mode-line--minor-modes`' propertized `("" ,visible)`
              ;; (`bindings.el:544-552`).
              ;;
              ;; **One string per lighter, not one for the group.** In
              ;; Emacs each element of `("" ,visible)` is its own string
              ;; object, so `posn-object` over a lighter is that lighter
              ;; - which is what lets `mouse-minor-mode-menu` find the
              ;; one clicked (measured: a click on the third lighter of
              ;; `(Fundamental Ovwrt Fill)` answers `" Fill"`). This
              ;; renderer flattens the line, so `mode-line-lighter` - an
              ;; index, the stand-in for that identity, as
              ;; `mode-line-elt-no` is for a format element - marks each
              ;; lighter's run, and the posn and hover walks stop at it.
              ;; `concat`, not `string-append`: the per-lighter
              ;; properties below would be dropped by the latter (the
              ;; `%1*` rule again).
              ;; **Host optimization (not in Emacs; DEPARTURES.md,
              ;; 2026-12-23 tenth pass).** Only non-empty lighters go in
              ;; the accumulator; with none active, return the empty
              ;; string directly instead of concatenating a list of
              ;; empty pieces.
              (let ((pieces
                     (let loop ((entries (*minor-mode-alist*))
                                (index 0)
                                (acc '()))
                       (if (null? entries)
                           acc
                           (let* ((entry (car entries))
                                  (lighter
                                   (if (minor-mode-variable-true? buffer (car entry))
                                       (minor-mode-lighter
                                        (minor-mode-indicator-value buffer
                                                                    (cadr entry)))
                                       "")))
                             (loop (cdr entries)
                                   (+ index 1)
                                   (if (string=? lighter "")
                                       acc
                                       (cons (propertize
                                              lighter
                                              'mouse-face 'mode-line-highlight
                                              'help-echo
                                              mode-line-minor-mode-help-echo
                                              'local-map
                                              mode-line-minor-mode-keymap
                                              'mode-line-lighter index)
                                             acc))))))))
                (if (null? pieces)
                    ""
                    (apply concat (reverse pieces))))))))

    (define (mode-line-front-space)
      ;; GNU Emacs's `mode-line-front-space' (`bindings.el:185'): "Mode
      ;; line construct to put at the front of the mode line." It is
      ;; `(:eval (if (display-graphic-p) " " "-"))' - a space in a window
      ;; and a dash on a terminal, and the dash is what makes a terminal
      ;; mode line read `-UUU:--' rather than starting at the mnemonic.
      ;;--------------------------------------------------------------
      (if (graphical-frame?) " " "-"))

    (define (mode-line-mule-info)
      ;; GNU Emacs's `mode-line-mule-info' (`bindings.el:203'): "Mode line
      ;; construct to report the multilingual environment. Normally it
      ;; displays current input method (if any activated) and mnemonics of
      ;; the following coding systems: coding system for saving or writing
      ;; the current buffer / coding system for keyboard input (on a text
      ;; terminal) / coding system for terminal output (on a text
      ;; terminal)."
      ;;
      ;; Emacs's is `("" (current-input-method ...) "%z" (:eval
      ;; (mode-line-eol-desc)))'. The input-method part is a conditional
      ;; construct on a variable and there are no input methods here, so
      ;; what is left is the two that matter - and they are spelled out
      ;; rather than named, because a symbol in this tree's format
      ;; resolves to nothing (see `*mode-line-format*').
      ;;--------------------------------------------------------------
      ;; The `%z` element carries the coding-system item's map, help
      ;; and highlight - `bindings.el:216-220`'s `(propertize "%z"
      ;; 'help-echo 'mode-line-mule-info-help-echo 'mouse-face
      ;; 'mode-line-highlight 'local-map mode-line-coding-system-map)`.
      ;; `expand-mode-line-string` copies a literal run's properties and
      ;; the `%z` construct's text inherits them, as `%1*` does.
      mode-line-mule-info-value)
    (define mode-line-mule-info-value
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; tenth pass).** Emacs's construct rebuilds this two-element list
      ;; (and propertizes `"%z"`) on every call. Every part of it is
      ;; constant, so it is built once and the returned list reused.
      (list (propertize "%z"
                        'help-echo mode-line-mule-info-help-echo
                        'mouse-face 'mode-line-highlight
                        'local-map mode-line-coding-system-map)
            (list ':eval mode-line-eol-desc)))

    (define *global-mode-string*
      ;; GNU Emacs's `global-mode-string` (`bindings.el`): "String that
      ;; appears in mode line of each buffer. Variable `mode-line-format'
      ;; refers to it; modes that want to display something in the mode
      ;; line append to it (`display-time-mode` puts the clock there)."
      ;;
      ;; **Nothing here appends to it yet** - there is no
      ;; `display-time-mode` - so it is the empty list, and
      ;; `tab-bar-format-global` draws nothing from it, which is what
      ;; Emacs does before the clock is turned on.
      ;;
      ;; A parameter, as `*mode-line-format*` beside it is: a mode
      ;; `setq`s it and the redisplay reads it, and a plain variable read
      ;; by a compiled library is folded to its load-time value.
      ;;--------------------------------------------------------------
      (make-parameter '()))

    (define *mode-line-misc-info*
      ;; GNU Emacs's `mode-line-misc-info` (`bindings.el:809`): "Mode
      ;; line construct for miscellaneous information. By default, this
      ;; shows the information specified by `global-mode-string`." It is
      ;; a defvar a mode `add-to-list`s (which-func does), so it is a
      ;; parameter here - and a compiled library that reads it without
      ;; assigning it would otherwise see its load-time value.
      (make-parameter
       '((global-mode-string ("" global-mode-string)))))

    (define overlay-arrow-position #f)
    ;; ^ GNU Emacs's `overlay-arrow-position' (`xdisp.c:38716'): "Marker
    ;; for where to display an arrow on top of the buffer text. This
    ;; must be the beginning of a line in order to work."
    ;;
    ;; A plain variable, as the C declares it - `occur--set-arrow' sets
    ;; it and `next-error` would. **The renderer does not draw overlay
    ;; arrows**: the C's `display_line` prepends `overlay-arrow-string`
    ;; to a line whose position matches an entry of
    ;; `overlay-arrow-variable-list`, and that walk is not ported. The
    ;; variable is carried so the commands that set it mean what they
    ;; say and a later renderer has something to read.

    (define overlay-arrow-string "=>")
    ;; ^ GNU Emacs's `overlay-arrow-string' (`xdisp.c:38724').

    (define *mode-line-format*
      ;; GNU Emacs's `mode-line-format': the template a window's mode line is
      ;; drawn from, evaluated by `FORMAT-MODE-LINE' below.
      ;;
      ;; The default is GNU Emacs's own for the parts this editor can show:
      ;; `mode-line-modified' (`("%1*" "%1+")' in `bindings.el', which is the
      ;; two-cell `--', `**' or `%%'), the buffer name in a twelve-wide field
      ;; (`mode-line-buffer-identification', `("%12b")' - a field that pads a
      ;; short name and leaves a long one alone), then the line and column
      ;; of the window's own point (`mode-line-position').
      ;;
      ;; Emacs's default also names variables in the format -
      ;; `mode-line-mule-info', `mode-line-position', `mode-line-modes'
      ;; and so on - and a symbol element is evaluated and its value
      ;; processed as a construct. `mode-line-position` is named that
      ;; way now that `mode-line-symbol-value` reads the three
      ;; registries the tree keeps (buffer slots, global defaults,
      ;; custom readers); the rest of the default is still spelled out
      ;; where this tree's construct is a function rather than a
      ;; variable.
      ;;--------------------------------------------------------------
      (make-parameter
       ;; `mode-line-front-space' and `mode-line-mule-info' first, which
       ;; is where Emacs's default puts them: the dash, then the coding
       ;; system mnemonics, then the end-of-line mnemonic - so a terminal
       ;; mode line reads `-UUU:' with a UTF-8 buffer in a UTF-8 terminal.
       ;;
       ;; **No space between the mnemonics and the flags**, and that is
       ;; measured rather than chosen: Emacs draws `-UU-:---' for an LF
       ;; file and `-UU-(DOS)---' for a CRLF one, so the end-of-line
       ;; mnemonic runs straight into `mode-line-modified'. This tree had
       ;; a space there and a test that pinned it, which is how a wrong
       ;; space becomes load-bearing.
       (list (list ':eval mode-line-front-space)
             (list ':eval mode-line-mule-info)
             mode-line-modified
             ;; `mode-line-remote', which Emacs has right here - between
             ;; `mode-line-modified' and `mode-line-window-dedicated'.
             mode-line-remote
             " "
             ;; `mode-line-buffer-identification' (`bindings.el:797`):
             ;; `%12b` carrying the `mode-line-buffer-id` face, so a
             ;; theme's colour for the buffer name is applied and the
             ;; default one makes it bold - and the map that makes a
             ;; click on the name go to the previous buffer.
             mode-line-buffer-identification
             ;; **`"   "` - three literal spaces** (`bindings.el:830`).
             ;; The field `%12b` pads a name shorter than twelve
             ;; characters, but a longer one is printed whole, and Emacs
             ;; keeps its distance from the position item with this
             ;; element. Without it a long file name ran straight into
             ;; the percentage ("file.groovy42%", Chris's report); with
             ;; a short name there were only the field's own padding
             ;; spaces, which is what made the gap look arbitrary.
             "   "
             ;; `mode-line-position' - named, as Emacs's default format
             ;; names it. A symbol element is evaluated and its value
             ;; processed as a construct (`mode-line-symbol-value`).
             'mode-line-position
             ;; `(project-mode-line project-mode-line-format)` - Emacs's
             ;; element (`bindings.el:832`). `project-mode-line` is
             ;; `project.el`'s defcustom (a parameter, named here without
             ;; its stars through `mode-line-symbol-value`'s custom
             ;; lookup), and `project-mode-line-format` is registered by
             ;; `project.scm` as the construct `(:eval (project-mode-line-
             ;; format))` - this tree's `:eval` holds a procedure where
             ;; Emacs evaluates a form. Until project.el is loaded the test
             ;; is false, as `featurep 'project` is in Emacs.
             (list 'project-mode-line 'project-mode-line-format)
       ;; and the mode name, where Emacs's default puts `mode-line-modes':
       ;; after the position, two spaces along. Emacs names the variable
       ;; in the format and evaluates it; there is no variable registry
       ;; here, so the construct that produces it is spelled out.
       "  "
       (list ':eval mode-line-mode-name)
       ;; `mode-line-misc-info` - Emacs's element (`bindings.el:836`),
       ;; whose default value is
       ;; `((global-mode-string ("" global-mode-string)))`: the
       ;; conditional shows a space and the variable when `read-passwd-mode`
       ;; or a mode has put something there. Naming the variable rather
       ;; than inlining the construct is what lets `which-func-mode` and
       ;; the rest of `mode-line-misc-info`'s users add to it.
       'mode-line-misc-info)))

    (define %default-mode-line-format (*mode-line-format*))
    ;; ^ **Host cache support (not in Emacs; DEPARTURES.md, 2026-12-23
    ;; second pass).** The default format list object itself, so the
    ;; mode-line text cache below can tell the built-in format from a
    ;; user's replacement.

    (define (mode-line-format)
      ;; GNU Emacs's `mode-line-format' as a buffer-local variable: the
      ;; buffer's own slot, else the global (`*mode-line-format*').
      ;; Ediff saves and rewrites it either side of a session.
      (buffer-local-value (current-buffer) 'mode-line-format
                          (*mode-line-format*)))
    (define (set!mode-line-format value)
      (set-buffer-local-value! (current-buffer) 'mode-line-format value))

    (define *line-number-display-limit*
      ;; GNU Emacs's `line-number-display-limit' (`xdisp.c:38806'):
      ;; "Maximum buffer size for which line number should be displayed.
      ;; If the buffer is bigger than this, the line number does not
      ;; appear in the mode line. A value of nil means no limit." Nil by
      ;; default, which is `#f' here.
      ;;--------------------------------------------------------------
      (make-parameter #f))

    (define *line-number-display-limit-width*
      ;; GNU Emacs's `line-number-display-limit-width' (`xdisp.c:38812'):
      ;; "Maximum line width (in characters) for line number display. If
      ;; the average length of the lines near point is bigger than this,
      ;; then the line number may be omitted from the mode line." 200.
      ;;--------------------------------------------------------------
      (make-parameter 200))

    (define (buffer-beg-unchanged ed)
      ;; GNU Emacs's `BEG_UNCHANGED' (`buffer.h:156'): how many characters
      ;; at the beginning of the buffer are known not to have changed
      ;; since the last redisplay finished. The `%l' cache is only good
      ;; while this still reaches past the line it remembers:
      ;;
      ;;     #define BASE_LINE_NUMBER_VALID_P(w)                      \
      ;;        (!current_buffer->clip_changed                     \
      ;;         && BEG_UNCHANGED >= (w)->base_line_pos)          \
      ;;
      ;; (`xdisp.c:19393'). The field itself lives on the buffer-text;
      ;; `mark-window-display-accurate-1` resets it after a completed
      ;; redisplay (`xdisp.c:18327`), and every modification shrinks it.
      ;;--------------------------------------------------------------
      (buffer-text-beg-unchanged (text-editor-text ed)))

    (define (mode-line-line-number window)
      ;; What `%l' prints: the line point is on, counting from 1 - GNU
      ;; Emacs's `decode_mode_spec`'s `'l'` case (`xdisp.c:29580`), whose
      ;; answer is `topline + nlines'. TOPLINE is the line the window's
      ;; *start* is on; NLINES is `count_lines (w->start, PT)'. Counting
      ;; from the window's start rather than from `point-min' is what
      ;; keeps the construct cheap - the same count measured 20.3ms from
      ;; `point-min' against 0.033ms from the window's start.
      ;;
      ;; TOPLINE would itself be another such count from `point-min', and
      ;; that is precisely what `w->base_line_number' and
      ;; `w->base_line_pos' exist to avoid: a line *somewhere above* the
      ;; window whose number is known, so that only the distance from it
      ;; to the window has to be counted. The cache is refreshed when it
      ;; has grown too near or too far from the window, and abandoned -
      ;; `base_line_pos' set to -1 - for a window whose lines are too
      ;; long to find one in.
      ;;
      ;; The cache is only good while nothing *before the line it names*
      ;; has changed: a line number counts from `point-min', so an edit
      ;; above the cached line moves it, while an edit below does not.
      ;; The C tests exactly that, as
      ;;
      ;;     !clip_changed && BEG_UNCHANGED >= w->base_line_pos
      ;;
      ;; (`BASE_LINE_NUMBER_VALID_P', `xdisp.c:19393'), and discards the
      ;; cache when it fails. Without the test the number goes stale and
      ;; the mode line quietly shows the wrong line - measured at 160 of
      ;; 400 randomly-edited states before this was added.
      ;;
      ;; Answers #f where the C prints "??": when the buffer is over
      ;; `line-number-display-limit', or when the cache was abandoned.
      ;;--------------------------------------------------------------
      (let* ((ed (window-buffer window))
             (startpos (window-start window))
             (height (window-body-height window))
             (base-pos (%window-base-line-pos window))
             (limit (*line-number-display-limit*))
             (toobig (and limit
                          (> (- (buffer-z ed)
                                (buffer-beg ed))
                             limit))))
        (if (or (= base-pos -1) toobig)
            #f
            (let* ((cached (%window-base-line-number window))
                   (use-cache (and (> cached 0) (> base-pos 0)
                                   (<= base-pos startpos)
                                   (>= (buffer-beg-unchanged ed)
                                       base-pos)))
                   (line (if use-cache cached 1))
                   (linepos (if use-cache base-pos (buffer-beg ed)))
                   (nlines (%count-lines ed linepos startpos))
                   (topline (+ nlines line)))
              ;; **Host optimization (not in Emacs; DEPARTURES.md,
              ;; 2026-12-23 tenth pass).** The line-number calculation was
              ;; a per-call closure `nlines-from-start`; call `%count-lines`
              ;; directly at the three sites instead of allocating it.
              (let ()
                (cond
                 ((= startpos (buffer-beg ed))
                  (set!%window-base-line-number window topline)
                  (set!%window-base-line-pos window (buffer-beg ed))
                  (+ topline (%count-lines ed startpos (window-point window))))
                 ;; "too close" to the window, too far from it, or never
                 ;; set: re-base it
                 ((or (< nlines (+ height 25))
                      (> nlines (+ (* height 3) 50))
                      (= linepos (buffer-beg ed)))
                  (let* ((wanted (+ (* height 2) 30))
                         (span (* (*line-number-display-limit-width*) wanted))
                         (limit-at (max (buffer-beg ed)
                                        (- startpos span)))
                         (gave-up (<= startpos limit-at))
                         (got (let loop ((n 0) (pos startpos))
                                (if (or (>= n wanted)
                                        (<= pos (buffer-beg ed)))
                                    (cons n pos)
                                    (loop (+ n 1)
                                          (text-editor-get-start-of-line
                                           ed (- pos 1)))))))
                    (if gave-up
                        ;; the lines were too long to find a base line in:
                        ;; give up on line numbers for this window
                        (begin
                          (set!%window-base-line-pos window -1)
                          (set!%window-base-line-number window 0)
                          #f)
                        (begin
                          (set!%window-base-line-number
                           window (- topline (car got)))
                          (set!%window-base-line-pos window (cdr got))
                          (+ topline (%count-lines ed startpos (window-point window)))))))
                 (else (+ topline (%count-lines ed startpos (window-point window))))))))))

    (define (decode-mode-spec-coding cs eol-flag)
      ;; GNU Emacs's `decode_mode_spec_coding' (`xdisp.c:29334'): the
      ;; mnemonic of the coding system CS, and - when EOL-FLAG - of its
      ;; end-of-line conversion after it. CS nil, or a name that is not a
      ;; coding system at all, is the C's "not yet decided" case: it
      ;; answers `-' on a multibyte buffer and the undecided eol.
      ;;
      ;; Emacs reaches the mnemonics through the coding system's plist;
      ;; here it is `coding-system-mnemonic', which is the same character.
      ;;--------------------------------------------------------------
      (if (not (coding-system-p cs))
          (string-append (if (*enable-multibyte-characters*) "-" " ")
                         (if eol-flag (eol-type-mnemonic #f) ""))
          (string-append (string (coding-system-mnemonic cs))
                         (if eol-flag (eol-type-mnemonic (coding-system-eol-type cs)) ""))))

    (define (eol-type-mnemonic eol)
      ;; GNU Emacs's `coding-system-eol-type-mnemonic' (`mule.el:1054'):
      ;; `eol-mnemonic-unix' is `:', `eol-mnemonic-dos' is `(DOS)',
      ;; `eol-mnemonic-mac' is `(Mac)' and `eol-mnemonic-undecided' is
      ;; `:' - which is the same question `mode-line-eol-desc' asks, and
      ;; answered the same way.
      ;;--------------------------------------------------------------
      (case eol
        ((dos) "(DOS)")
        ((mac) "(Mac)")
        (else ":")))

    (define (file-remote-p filename . rest)
      ;; GNU Emacs's `file-remote-p' (`files.el'): "Test whether FILE
      ;; specifies a location on a remote system." Emacs asks the file
      ;; name handlers - `(find-file-name-handler file 'file-remote-p)' -
      ;; and returns nil when none matches.  IDENTIFICATION and CONNECTED
      ;; are accepted and change nothing when no handler matches, as
      ;; Emacs's docstring says.
      ;;
      ;; It asks `find-file-name-handler' (TRAMP is one) and answers what
      ;; the handler says.  It lives *here* rather than in `files.sld'
      ;; because `%@' is in this library and `files.sld' is above it.
      ;;--------------------------------------------------------------
      (let ((identification (and (pair? rest) (car rest)))
            (connected (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (let ((handler (and filename
                            (find-file-name-handler filename 'file-remote-p))))
          (if handler
              (handler 'file-remote-p filename identification connected)
              #f))))

    (define (graphical-frame?)
      ;; GNU Emacs's `FRAME_WINDOW_P': whether this frame has a window
      ;; system behind it. It is what tells `%z' whether to name the
      ;; *terminal's* coding systems as well as the buffer's - a terminal
      ;; needs them and a window does not, "the terminal never needs to do
      ;; EOL conversion".
      ;;--------------------------------------------------------------
      (if (memq (*window-system*) '(x w32 ns pgtk)) #t #f))

    (define (percent99 n d)
      ;; GNU Emacs's `percent99` (`xdisp.c:29432`): "Return the
      ;; percentage N of D, rounded up, capped at 99." The C computes
      ;; `(d - 1 + 100.0 * n) / d` in floating point and truncates;
      ;; the same arithmetic over exact integers answers the same.
      ;;--------------------------------------------------------------
      (min (quotient (+ (* 100 n) (- d 1)) d) 99))

    (define (format-mode-line-percent2 n)
      ;; The C's `sprintf (buf, "%2d%%", n)`: N right-justified in a
      ;; two-character field, then a percent sign. Guile's `format` with
      ;; `~2d` allocates a fresh format parser and string port (~4.8 KB a
      ;; call, measured) for one `number->string` here - and percentage
      ;; constructs are formatted on every redisplay.
      ;;--------------------------------------------------------------
      (let ((digits (number->string n)))
        (if (< (string-length digits) 2)
            (string-append " " digits "%")
            (string-append digits "%"))))

    (define (window-bottom-position window)
      ;; GNU Emacs's `BUF_Z (b) - w->window_end_pos` - the buffer
      ;; position the window's last drawn glyph is at. The window's
      ;; `end-pos` is stored as a distance from the *text* end, so the
      ;; text's Z is added back here. Before the first redisplay the
      ;; answer is the end of the buffer, which prints "All"/"Bottom",
      ;; the same as a fresh Emacs window does.
      ;;--------------------------------------------------------------
      (let ((ed (window-buffer window)))
        (- (buffer-text-z (text-editor-text ed))
           (%window-end-pos window))))

    ;;----------------------------------------------------------------
    ;; The two seams the mode line needs from libraries above this one.
    ;;
    ;; `*mode-line-process-status-function*` is installed by
    ;; `process.scm` for `%s` (`xdisp.c:29824`).
    ;;
    ;; `*mode-line-variable-readers*` is the missing half of
    ;; `symbol-value` for a mode-line construct that names a *plain*
    ;; variable: this tree's plain variables have no symbol, so a
    ;; library that owns one - `compilation-mode-line-errors` is the
    ;; first - registers a reader here. It is the same registry idea as
    ;; `*font-lock-keyword-variables*`, and the same named departure
    ;; `describe-variable` records.
    ;;------------------------------------------------------------------
    (define *mode-line-process-status-function* (make-parameter #f))
    (define *mode-line-variable-readers* (make-hash-table))

    (define (register-mode-line-variable! symbol reader)
      "Make SYMBOL's value readable from a mode-line construct by calling READER."
      (hashq-set! *mode-line-variable-readers* symbol reader))

    (define (mode-line-construct spec window)
      ;; The text one `%'-construct stands for: GNU Emacs's
      ;; `decode_mode_spec'. SPEC is the character after the `%'.
      ;;
      ;; The constructs this editor can answer are the ones about the
      ;; buffer and the window's point, and the percentages of the
      ;; buffer above or below the window (`%o', `%p', `%P', `%q'). The
      ;; rest - the process (`%s') and the recursion depth (`%[',
      ;; `%]') - are printed as they stand, which is what Emacs does
      ;; with a construct it does not recognise either.
      ;;--------------------------------------------------------------
      ;; Only the constructs that ask for the position pay for it, and
      ;; they are computed inside their own case rather than in a `let*'
      ;; above: `decode_mode_spec' is called once per `%'-construct, so a
      ;; `let*' at the top of it computes the line and its text once per
      ;; construct in the format - five times over for the default mode
      ;; line, of which two constructs want them. Measured at line 20000
      ;; of a 20001-line buffer, that was 93ms for one mode line.
      (let ((ed (window-buffer window))
            (point-pos (window-point window)))
        (case spec
          ((#\%) "%")
          ((#\b) (or (text-editor-buffer-name ed) "*scratch*"))
          ((#\f) (or (text-editor-file-name ed) ""))
          ;; The line point is on, counting from 1 - see
          ;; `mode-line-line-number', which is the C's `'l'` case. The C
          ;; prints "??" where the number cannot be had.
          ((#\l) (let ((n (mode-line-line-number window)))
                    (if n (number->string n) "??")))
          ;; `%c' is GNU Emacs's `(current-column)': the *screen* column,
          ;; counting from zero - "the leftmost column is displayed as
          ;; zero", which a terminal Emacs confirms: `(format-mode-line
          ;; "%c")' at the start of a line is "0". The engine's column is
          ;; a character count, so the construct converts it through the
          ;; line's display widths - which is what makes it 3 rather than
          ;; 2 after a CJK character, as Emacs's is.
          ((#\c)
           (call-with-values
               (lambda () (scan-for-column ed point-pos +inf.0))
             (lambda (a col b c) (number->string col))))
          ;; `%C' is `%c' counting from one rather than zero
          ((#\C)
           (call-with-values
               (lambda () (scan-for-column ed point-pos +inf.0))
             (lambda (a col b c) (number->string (+ 1 col)))))
          ;; **`%n` is the narrowing indicator** (`xdisp.c:29737`): "Narrow"
          ;; with a leading space when the buffer is narrowed, and nothing
          ;; at all otherwise - `if (BUF_BEGV (b) > BUF_BEG (b) || BUF_ZV
          ;; (b) < BUF_Z (b)) return " Narrow";' and a fall-through to the
          ;; empty answer.
          ((#\n) (if (buffer-narrowed-p) " Narrow" ""))
          ;; `%*' is `%' read-only, `*' modified, `-' neither; `%+' is `*'
          ;; modified, `%' read-only, `-' neither; `%&' is `*' modified
          ((#\*) (if (buffer-read-only? ed)
                     "%"
                     (if (buffer-modified-p ed) "*" "-")))
          ((#\+) (if (buffer-modified-p ed)
                     "*"
                     (if (buffer-read-only? ed) "%" "-")))
          ((#\&) (if (buffer-modified-p ed) "*" "-"))
          ((#\i) (number->string (- (buffer-z ed) (buffer-beg ed))))
          ((#\I) (let ((n (- (buffer-z ed) (buffer-beg ed))))
                   (cond ((< n 10000) (number->string n))
                         ((< n 10000000)
                          (string-append (number->string (quotient n 1000)) "k"))
                         (else
                          (string-append (number->string (quotient n 1000000))
                                         "M")))))
          ;; The percentages - `xdisp.c:29757-29809`. `%o' is the
          ;; proportion of the window's travel through the buffer,
          ;; `%p' the text above the window top as a percentage of all
          ;; the text, `%P' the same for the window bottom, and `%q'
          ;; both at once. The "All"/"Top"/"Bottom" words are the C's,
          ;; and so is the `Top` prefix on `%P`.
          ((#\o)
           (let* ((toppos (window-start window))
                  (botpos (window-bottom-position window))
                  (begv (buffer-beg ed))
                  (zv (buffer-z ed)))
             (cond ((<= zv botpos)
                    (if (<= toppos begv) "All" "Bottom"))
                   ((<= toppos begv) "Top")
                   (else
                    (format-mode-line-percent2
                     (percent99 (- toppos begv)
                                (+ (- toppos begv) (- zv botpos))))))))
          ((#\p)
           (let* ((pos (window-start window))
                  (begv (buffer-beg ed))
                  (zv (buffer-z ed)))
             (if (<= (%window-end-pos window)
                     (- (buffer-text-z (text-editor-text ed)) zv))
                 (if (<= pos begv) "All" "Bottom")
                 (if (<= pos begv)
                     "Top"
                     (format-mode-line-percent2
                      (percent99 (- pos begv) (- zv begv)))))))
          ((#\P)
           (let* ((toppos (window-start window))
                  (botpos (window-bottom-position window))
                  (begv (buffer-beg ed))
                  (zv (buffer-z ed)))
             (if (<= zv botpos)
                 (if (<= toppos begv) "All" "Bottom")
                 (string-append
                  (if (< begv toppos) "Top" "")
                  (format-mode-line-percent2
                   (percent99 (- botpos begv) (- zv begv)))))))
          ((#\q)
           (let* ((toppos (window-start window))
                  (botpos (window-bottom-position window))
                  (begv (buffer-beg ed))
                  (zv (buffer-z ed)))
             (if (and (<= toppos begv) (<= zv botpos))
                 "All   "
                 (let ((top-perc (if (<= toppos begv)
                                     0
                                     (percent99 (- toppos begv)
                                                (- zv begv))))
                       (bot-perc (if (<= zv botpos)
                                     100
                                     (percent99 (- botpos begv)
                                                (- zv begv)))))
                   (if (= top-perc bot-perc)
                       (string-append (number->string top-perc) "%")
                       (string-append (number->string top-perc) "-"
                                      (number->string bot-perc) "%"))))))
          ;; `%z' is the buffer's coding system, `%Z' the same with its
          ;; end-of-line conversion. On a *terminal* Emacs names the
          ;; keyboard's and the terminal's first, in that order - so a
          ;; terminal frame showing a UTF-8 buffer reads `UUU'.
          ((#\z #\Z)
           (let ((eol? (char=? spec #\Z))
                 ;; The *buffer-local*, read raw, as `mode-line-eol-desc'
                 ;; reads it and for the same reason: `buffer-file-coding-
                 ;; system' is `files.sld''s and that library is above
                 ;; this one. The default is the same literal.
                 (buffer-cs (buffer-local-value (window-buffer window)
                                                'buffer-file-coding-system
                                                'utf-8-unix)))
             (if (graphical-frame?)
                 (decode-mode-spec-coding buffer-cs eol?)
                 (string-append
                  (decode-mode-spec-coding (keyboard-coding-system) #f)
                  (decode-mode-spec-coding (terminal-coding-system) #f)
                  (decode-mode-spec-coding buffer-cs eol?)))))
          ;; `%s' is the STATUS OF THE PROCESS in the buffer being
          ;; displayed (`xdisp.c:29824'): "no process" when the buffer
          ;; has none, else `symbol-name' of `process-status' - `run',
          ;; `exit', `signal', `stop', ...  The process layer is above
          ;; this one (`process.scm` imports `keyboard.scm`, which
          ;; imports this), so the status is asked through a seam that
          ;; `process.scm` installs as it loads.
          ((#\s)
           (if (not (*mode-line-process-status-function*))
               "no process"
               ((*mode-line-process-status-function*) (window-buffer window))))
          ;; `%@' is `mode-line-remote': "@" when the buffer's
          ;; `default-directory' is on a remote system and "-" when it is
          ;; not (`xdisp.c:29823'). It is the third character of the
          ;; `---' Emacs draws after the end-of-line mnemonic - measured,
          ;; `-UU-:---' for an LF file - and it is why this tree's mode
          ;; line read `--' there.
          ((#\@)
           (if (file-remote-p
                (buffer-local-value (window-buffer window)
                                    'default-directory
                                    "/"))
               "@" "-"))
          ;; `%-' is "enough dashes to fill the mode line": how many is only
          ;; known when the line is placed, so the drawing code pads instead
          ((#\-) "")
          (else (string #\% spec)))))

    (define (number-in-field? text)
      ;; Whether TEXT is a number, which is what decides which side a field
      ;; pads on. Measured from a terminal Emacs: `%6l' at the first line is
      ;; "     1" - a number is padded on the *left*, so that the digits line
      ;; up as point moves - and `%12b' is "probe       ", padded on the
      ;; right. The test is Emacs's: a leading digit or a minus sign.
      ;;--------------------------------------------------------------
      (and (> (string-length text) 0)
           (or (char-numeric? (string-ref text 0))
               (char=? (string-ref text 0) #\-))))

    (define (pad-mode-line-field text width)
      ;; TEXT in a field WIDTH wide, in the `%N<spec>' form: GNU Emacs pads a
      ;; number on the left and anything else on the right. The width is a
      ;; *floor*, not a ceiling: a text longer than the field is shown in
      ;; full. That is `store_mode_line_noprop' (xdisp.c), which copies the
      ;; whole string and then fills with spaces only while the count is
      ;; below the field width - a mode line just runs longer, and the
      ;; window edge is what cuts it off.
      ;;--------------------------------------------------------------
      (let ((len (string-length text)))
        (cond
         ((<= width len) text)
         ;; `concat`, so a propertized construct keeps its properties
         ;; through the field's padding.
         ((number-in-field? text)
          (concat (make-string (- width len) #\space) text))
         (else (concat text (make-string (- width len) #\space))))))

    (define (pad-mode-line-element text width)
      ;; TEXT in the field of an `(N ...)' element. This is a different
      ;; mechanism from `%N<spec>' and it pads differently: measured from the
      ;; same terminal Emacs, `(6 "%l")' at the first line is "1     " where
      ;; `%6l' is "     1". The element form is a *precision* - the text is
      ;; laid out to that width and short text simply does not fill it - so
      ;; the padding goes on the right whatever the text is.
      ;;--------------------------------------------------------------
      (let ((len (string-length text)))
        (if (>= len width)
            (mode-line-substring text 0 width)
            (concat text (make-string (- width len) #\space)))))

    (define (inherit-mode-line-properties text str position)
      ;; TEXT with the text properties the format string STR carries at
      ;; POSITION - the `%` that produced it. Emacs's `display_mode_element`
      ;; applies the enclosing string's properties to a copy of the string
      ;; it is about to expand (`xdisp.c:28520`), which is how a
      ;; `(propertize "%1*" 'local-map ...)` keeps its keymap on the
      ;; `-`/`*` the construct expands to.
      ;;--------------------------------------------------------------
      (let ((props (and (string? str)
                        (>= position 0)
                        (< position (string-length str))
                        (text-properties-at position str))))
        (if (null? props) text (apply propertize text props))))

    ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
    ;; eighth pass).** A top-level helper instead of the internal `tag`
    ;; closure the expander allocated per string element.
    (define (%mode-line-tag text elt-no)
      (if elt-no
          (propertize text 'mode-line-elt-no elt-no)
          text))

    (define (%expand-mode-line-string-1 str window elt-no)
      ;; STR with its `%'-constructs expanded: GNU Emacs's processing of a
      ;; string in a mode line. A `%' followed by digits is a field width, as
      ;; in `%12b'; a `%' followed by anything else is a construct. A `%' at
      ;; the very end is a literal `%'.
      ;;
      ;; **The properties travel with the literal characters.** This used
      ;; to `display` character by character into a string port, which
      ;; drops every text property - and the tab line's strings are
      ;; propertized (`keymap`, `face`, `tab`), so `format-mode-line`
      ;; rebuilt them bare and a tab could not be clicked even though the
      ;; string it was drawn from carried its keymap. The literal runs are
      ;; `mode-line-substring`s now, which copies the properties the way
      ;; the C's `substring` does, and only the *constructed* text (a
      ;; buffer name, a line number) arrives without them - which is what
      ;; Emacs gives it too.
      ;;--------------------------------------------------------------
      ;;
      ;; **Every character this expands carries the format element's
      ;; number** - GNU Emacs's `mode-line-elt-no`, added by
      ;; `store_mode_line_string` (`xdisp.c:29000`) to each part it
      ;; stores. It is what marks the boundaries of an element in the
      ;; flattened line: Emacs's redisplay tracks each element as its own
      ;; string object, and this property is the flattened stand-in for
      ;; that identity. `format-mode-line`'s own answer carries it too
      ;; (measured on Emacs 31.1: `(format-mode-line '("%z" "%1*" "%1+"))`
      ;; is `#("UUU--" 0 3 (mode-line-elt-no 2) 3 4 (mode-line-elt-no 3)
      ;; 4 5 (mode-line-elt-no 4))`).
      (let* ((elt-no elt-no)
             (n (string-length str))
             (has-percent?
              (let scan ((k 0))
                (cond ((>= k n) #f)
                      ((char=? (string-ref str k) #\%) #t)
                      (else (scan (+ k 1)))))))
        (cond
         ((not has-percent?)
          ;; The common literal element has no `%' at all: `propertize'
          ;; copies the string (properties included, as `copy-sequence`
          ;; copies intervals) and adds the element number in one copy,
          ;; where the walk below would have copied the literal through
          ;; `mode-line-substring', joined it with `concat' and then
          ;; copied it again to tag it. Measured on the default mode
          ;; line: ~6 KB of the ~76 KB a mode-line format allocated was
          ;; these double and triple copies of plain literal elements.
          (if elt-no
              (propertize str 'mode-line-elt-no elt-no)
              (mode-line-substring str 0 n)))
         ((let scan ((j 1) (width 0))
            (cond
             ((>= j n) #f)
             ((char-numeric? (string-ref str j))
              (scan (+ j 1)
                    (+ (* width 10)
                       (- (char->integer (string-ref str j))
                          (char->integer #\0)))))
             ((and (= (+ j 1) n)
                   (not (char=? (string-ref str j) #\%)))
              (cons width (string-ref str j)))
             (else #f)))
          =>
          (lambda (shape)
            ;; **A format string that is one `%' construct and nothing
            ;; else** - `"%z"`, `"%1*"`, `"%12b"`, the bulk of the
            ;; default mode line's strings. The general walk would copy
            ;; the constructed text through `inherit-mode-line-properties`,
            ;; pad it through `concat`, join it with `concat` and copy it
            ;; again in the final `tag`. Here the properties and the
            ;; element number go on in one `propertize`, and padding gets
            ;; only the element number, as the C's `store_mode_line_string`
            ;; gives it (`xdisp.c:29080`).
            (let* ((width (car shape))
                   (text (mode-line-construct (cdr shape) window))
                   (props (text-properties-at 0 str)))
              ;; **Host optimization (not in Emacs; DEPARTURES.md,
              ;; 2026-12-23 tenth pass).** When the field needs no padding
              ;; (the common `%1*`/`%1+`/`%z` shapes), tag the text and
              ;; apply its properties in one `propertize` instead of two
              ;; successive copies of the string and its interval tree.
              (if (<= width (string-length text))
                  (let ((merged (if elt-no
                                    (append props
                                            (list 'mode-line-elt-no elt-no))
                                    props)))
                    (if (pair? merged)
                        (apply propertize text merged)
                        text))
                  ;; The construct's properties (face, mouse-face, keymap)
                  ;; go on the constructed text only; `pad-mode-line-field`
                  ;; appends bare spaces, and the element number alone is
                  ;; added across both, as `store_mode_line_string` does.
                  (let* ((text (if (pair? props)
                                   (apply propertize text props)
                                   text))
                         (padded (pad-mode-line-field text width)))
                    (if elt-no
                        (propertize padded 'mode-line-elt-no elt-no)
                        padded))))))
         (else
        (let loop ((i 0) (pct #f) (width #f) (start 0) (acc '()))
          (if (>= i n)
              (let* ((pieces (reverse
                              (if (< start n)
                                  (cons (mode-line-substring str start n) acc)
                                  acc))))
                (%mode-line-tag (if (null? pieces) "" (apply concat pieces))
                                elt-no))
              (let ((c (string-ref str i)))
                (cond
                 ((and (char=? c #\%) (not width))
                  (loop (+ i 1) i 'pending start acc))
                 ((eq? width 'pending)
                  (cond
                   ((char-numeric? c)
                    (loop (+ i 1) pct (- (char->integer c) (char->integer #\0))
                          start acc))
                   ;; "`%%` is a literal `%`": one `%`, carrying the
                   ;; property of the `%` it came from.
                   ((char=? c #\%)
                    (loop (+ i 1) #f #f (+ i 1)
                          (let ((acc (if (< start pct)
                                         (cons (mode-line-substring str start pct)
                                               acc)
                                         acc)))
                            (cons (mode-line-substring str (- i 1) i) acc))))
                   (else
                    ;; **The construct's output carries the properties of
                    ;; the format string it was written in.** Emacs's
                    ;; `display_mode_element` copies a string and
                    ;; `set-text-properties`s it before the `%` walk
                    ;; (`xdisp.c:28520`), and `bindings.el` leans on that:
                    ;; `(propertize "%1*" 'local-map MAP)` is what makes
                    ;; the modified flag clickable, and `%` expands to `-`
                    ;; or `*` here.
                    (let ((text (inherit-mode-line-properties
                                 (mode-line-construct c window) str pct)))
                      (loop (+ i 1) #f #f (+ i 1)
                            (let ((acc (if (< start pct)
                                           (cons (mode-line-substring str start pct)
                                                 acc)
                                           acc)))
                              (cons text acc)))))))
                 ((integer? width)
                  (if (char-numeric? c)
                      (loop (+ i 1) pct (+ (* 10 width)
                                           (- (char->integer c) (char->integer #\0)))
                            start acc)
                      ;; **The properties go on the *constructed* text,
                      ;; not on the field's padding.** Emacs's
                      ;; `store_mode_line_string` adds the element's
                      ;; properties to the string it was given and then
                      ;; appends padding spaces that get only the
                      ;; `mode-line-elt-no` marker (`xdisp.c:29080`) - so
                      ;; `%12b`'s padding is not part of the buffer
                      ;; name's hover run and is not clickable.
                      (let ((text (pad-mode-line-field
                                   (inherit-mode-line-properties
                                    (mode-line-construct c window) str pct)
                                   width)))
                        (loop (+ i 1) #f #f (+ i 1)
                              (let ((acc (if (< start pct)
                                             (cons (mode-line-substring str start pct)
                                                   acc)
                                             acc)))
                                (cons text acc))))))
                 (else
                  (loop (+ i 1) pct width start acc))))))))))
    (define expand-mode-line-string
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed clauses avoid a rest list per string.
      (case-lambda
       ((str window) (%expand-mode-line-string-1 str window #f))
       ((str window elt-no) (%expand-mode-line-string-1 str window elt-no))))

    ;; `global-mode-string` is a *parameter*, not a `define-custom`, so
    ;; the registry is what lets a construct name it (see
    ;; `mode-line-symbol-value`'s three places). `read-passwd-mode` is the
    ;; first mode to put anything in it (`auth-source.scm`).
    (register-mode-line-variable! 'global-mode-string
                                  (lambda () (*global-mode-string*)))
    (register-mode-line-variable! 'mode-line-misc-info
                                  (lambda () (*mode-line-misc-info*)))

    (define %mode-line-starred-symbols (make-hash-table))
    (define (%mode-line-starred-symbol symbol)
      (or (hashq-ref %mode-line-starred-symbols symbol)
          (let ((starred (string->symbol
                          (string-append "*" (symbol->string symbol) "*"))))
            (hashq-set! %mode-line-starred-symbols symbol starred)
            starred)))

    (define (mode-line-symbol-value symbol buffer)
      ;; The value a mode-line construct names - GNU Emacs's
      ;; `symbol-value` as `display_mode_element` uses it, over the three
      ;; places this tree keeps variables:
      ;;
      ;;   1. the buffer's own slot (a `define-minor-mode` mode, a
      ;;      DEFVAR_PER_BUFFER like `truncate-lines`),
      ;;   2. the global default (`default-value`, where a `:global`
      ;;      minor mode's state lives),
      ;;   3. a customizable variable's reader (`define-custom` keeps it
      ;;      on the symbol as `custom-reader` - under the tree's
      ;;      starred spelling, so `mode-line-percent-position` in a
      ;;      construct finds `*mode-line-percent-position*`).
      ;;
      ;; **This is the "variable registry" the mode-line-format comment
      ;; used to say was missing.** It is not an obarray: a plain
      ;; `define`d variable is not reachable by name, which is the same
      ;; gap `describe-variable` has, and the reason the mode-line
      ;; variables are `define-custom`s.
      ;;--------------------------------------------------------------
      ;; The starred spelling is interned lazily: `define-custom` stores
      ;; its reader on the `*name*` symbol, but most symbols a mode line
      ;; asks about (minor-mode flags, `line-number-mode') have a local
      ;; or default binding, and building `"*name*"` + `string->symbol`
      ;; for each of them was several hundred bytes per resolution. The
      ;; table remembers the interned symbol for the ones that do need
      ;; it.
      ;;--------------------------------------------------------------
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; fifth pass).** The `custom-reader` lookup is only needed in the
      ;; final fallback; asking for it before the buffer-local and default
      ;; checks was an unnecessary symbol-property lookup for every mode
      ;; line flag.
      (cond
       ((and buffer (local-variable-p symbol buffer))
        (buffer-local-value buffer symbol #f))
       ((default-boundp symbol)
        (default-value symbol #f))
       ((hashq-ref *mode-line-variable-readers* symbol #f)
        ((hashq-ref *mode-line-variable-readers* symbol)))
       (else
        (let ((bare-reader (get symbol 'custom-reader)))
          (if bare-reader
              (bare-reader symbol)
              (let* ((starred (%mode-line-starred-symbol symbol))
                     (reader (get starred 'custom-reader)))
                (if reader (reader starred) #f)))))))

    (define (%format-mode-line-1 format window)
      ;; GNU Emacs's `format-mode-line': the mode line FORMAT produces for a
      ;; window, WINDOW being the second argument or the selected window.
      ;; A construct is a string, list, symbol, or nil; `:eval' holds a
      ;; zero-argument procedure in place of an Emacs Lisp form.
      ;;--------------------------------------------------------------
      (let ((window window))
        (parameterize ((*mode-line-window* window))
          ;; **Emacs's `mode_line_elt_no`** (`xdisp.c:13934`),
          ;; incremented on *entry* to `display_mode_element`
          ;; (`:28500`) for every element processed: a list and each of
          ;; its members get a number of their own, while a string's
          ;; `%`-expansions share the string's number (the C's note: "an
          ;; element could be stored by parts. For example, "a%b" is
          ;; stored as two elements ... but they should be considered as
          ;; one element"). It reaches the answer as the
          ;; `mode-line-elt-no` property, which is what makes an
          ;; element's hover run stop at the element's edge.
          (let ((element-number 0))
          (let process ((construct format))
            (set! element-number (+ element-number 1))
            (let ((this-element element-number))
            (cond
             ((not construct) "")
             ((string? construct) (expand-mode-line-string construct window this-element))
             ((integer? construct) "")
             ((symbol? construct)
              ;; "A symbol is evaluated and the result is processed as
              ;; a construct" (`display_mode_element`) - the same rule
              ;; the conditional form below uses for its test.
              (process (mode-line-symbol-value construct
                                              (window-buffer window))))
             ((pair? construct)
              (cond
               ((and (eq? (car construct) ':propertize)
                     (pair? (cdr construct)))
                ;; GNU Emacs's `propertized-buffer-identification' is
                ;; `(propertize "%12b" 'face 'mode-line-buffer-id)', and
                ;; the `:propertize' construct is how that reaches the
                ;; string `format-mode-line` returns: the properties are
                ;; name/value pairs after the expression, and they are
                ;; *added* to whatever properties the text already has
                ;; (`propertize` copies, then `add-text-properties`).
                (let ((text (process (cadr construct))))
                  (if (pair? (cddr construct))
                      (apply propertize text (cddr construct))
                      text)))
               ((and (eq? (car construct) ':eval)
                     (pair? (cdr construct)))
                (process ((cadr construct))))
               ((symbol? (car construct))
                ;; GNU Emacs's conditional element
                ;; (`display_mode_element`): "If the symbol's value is
                ;; non-nil, process the second element; otherwise
                ;; process the third, if any." This was a placeholder
                ;; that always took the *else* branch - harmless while
                ;; no format used one, wrong the moment
                ;; `mode-line-position` did.
                ;;
                ;; **`'()` is nil in Elisp**, and the test is the C's
                ;; `!NILP`: `global-mode-string` is empty until a mode
                ;; puts something there, and an empty list is *true* in
                ;; Scheme - taking the then-branch would draw the
                ;; element's separator for nothing (measured: the
                ;; default mode line grew a trailing space).
                (let ((value (mode-line-symbol-value
                              (car construct) (window-buffer window))))
                  (process (if (or (not value) (null? value))
                               (and (pair? (cdr construct))
                                    (pair? (cddr construct))
                                    (caddr construct))
                               (and (pair? (cdr construct))
                                    (cadr construct))))))
               ((integer? (car construct))
                (let* ((width (car construct))
                       (rest (if (pair? (cdr construct)) (cadr construct) #f))
                       (text (process rest)))
                  (if (< width 0)
                      (if (> (string-length text) (- width))
                          ;; `mode-line-substring`, not `substring`:
                          ;; `Fsubstring` carries the properties.
                          (mode-line-substring text 0 (- width))
                          text)
                      (pad-mode-line-element text width))))
               ;; `concat`, not `string-append`: the latter drops the
               ;; text properties of its pieces, so a `:propertize`
               ;; construct lost its face the moment it was joined to
               ;; the rest of the line. GNU Emacs's `format-mode-line`
               ;; joins with `concat` for exactly this reason.
               ((and (pair? construct) (null? (cdr construct)))
                ;; A one-element list is `("%1@")`, `("%12b")`, a
                ;; constructed inserters list: `apply concat` on one
                ;; propertized string would copy its whole interval tree
                ;; for the result - `mode-line-pad` copies the whole line
                ;; once already. The processed string is fresh from this
                ;; walk; returning it is Emacs's `concat` value with the
                ;; same characters and properties.
                (process (car construct)))
               (else (apply concat (map process construct)))))
             (else ""))))))))
    (define format-mode-line
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed one/two-argument clauses avoid a rest list
      ;; for the tab line, tab bar and mode line call sites.
      (case-lambda
       ((format) (%format-mode-line-1 format (selected-window)))
       ((format window) (%format-mode-line-1 format window))
       ((format window . more) (%format-mode-line-1 format window))))

    (define (window-mode-line-format window)
      ;; GNU Emacs's `display_mode_lines` choice of template
      ;; (`xdisp.c`): the window parameter `mode-line-format` when
      ;; non-nil, else the buffer's own `mode-line-format'. This tree's
      ;; `*mode-line-format*` is that variable's global value and
      ;; `set-buffer-local-value!` gives a buffer its own, as Emacs's
      ;; `setq-local` does - which is how `transient--insert-menu`
      ;; turns the mode line off in the menu buffer.
      (let ((parameter (window-parameter window 'mode-line-format)))
        (if (or (not parameter) (null? parameter))
            (buffer-local-value (window-buffer window)
                                'mode-line-format
                                (*mode-line-format*))
            parameter)))

    (define (window-mode-line-format-present? window)
      ;; `window_wants_mode_line` (`window.c:5980`): the parameter must
      ;; not be the symbol `none`, and either it or the buffer's format
      ;; must be non-nil.
      (let ((parameter (window-parameter window 'mode-line-format)))
        (cond ((eq? parameter 'none) #f)
              ((or (not parameter) (null? parameter))
               (let ((format (buffer-local-value
                              (window-buffer window) 'mode-line-format
                              (*mode-line-format*))))
                 (not (or (not format) (null? format)))))
              (else #t))))

    ;; The geometry asks `window-wants-mode-line' (frame.scm, below this
    ;; library) through the parameter it declares; this is the reader.
    (*window-mode-line-format-function* window-mode-line-format-present?)

    (define (mode-line-string window)
      ;; The window's mode line: GNU Emacs's `MODE-LINE-STRING' is what
      ;; its format produces for this window, which is the whole of it -
      ;; there is no hand-rolled string here any more. What the format
      ;; says, and what it may say, is in `*MODE-LINE-FORMAT*'.
      ;;
      ;; The name is the buffer's, not the file's: Emacs names a buffer
      ;; visiting a file after the file without its directory (that is
      ;; what `create-file-buffer' does), and names a buffer with no file
      ;; of its own - so a window can show "*Completions*", which visits
      ;; nothing.
      ;;
      ;; The hand-rolled indicator that used to be here is gone with it:
      ;; it reported `%%' for any read-only buffer, so a buffer that was
      ;; both modified and read-only showed `%%' when Emacs shows `%*'.
      ;; That is what `%1*' followed by `%1+' gives - see
      ;; ENGINE-FINDINGS.txt.
      ;;
      ;; The position is per window because point is: two windows on the
      ;; same buffer are at different places in it, and each mode line
      ;; says where its own window is.
      ;;--------------------------------------------------------------
      (parameterize ((*mode-line-window* window))
        (format-mode-line (window-mode-line-format window) window)))

    (define (status-string frame)
      ;; The mode line of the selected window, which is the one the
      ;; frame is about.
      ;;--------------------------------------------------------------
      (mode-line-string (frame-selected-window frame)))

    ;;----------------------------------------------------------------
    ;; A line addressed by its *position* rather than its number
    ;;
    ;; GNU Emacs's redisplay never holds a line number: `struct it' walks
    ;; the buffer with absolute buffer positions, so a row costs the line
    ;; it draws and nothing more. Asking the engine for line N instead
    ;; means scanning from `point-min' for every row, which makes a
    ;; window on line 20000 cost 20000 scans - measured at 417ms for 24
    ;; rows, against 0.4ms for the same 24 rows at the top of the buffer.
    ;;
    ;; The two functions below are the position-addressed forms of
    ;; `buffer-line-string' and `line-outer-size', and the walks use them
    ;; wherever they already know where the line starts. There is no
    ;; Emacs function to mirror them with - the C reads the characters
    ;; one at a time as it produces glyphs - so they are the same
    ;; departure `buffer-line-string' is, split in two.
    ;;
    ;; The window's start is a marker - `w->start' - so the walks have
    ;; the first line's position for nothing. What `find_newline''s
    ;; `region_cache' (search.c) would finish off is the scans that
    ;; remain, which start from `point-min': `buffer-line-string',
    ;; `line-outer-size' and `text-editor-line-count', and the line
    ;; numbers the mode line's cache still has to walk for.
    ;;------------------------------------------------------------------

    (define (line-string-at ed line-start)
      ;; The contents of the line beginning at buffer position LINE-START,
      ;; without the line break that ends it. One forward scan to the line
      ;; break and no further.
      ;;--------------------------------------------------------------
      (make-buffer-string ed line-start
                               (text-editor-get-end-of-line ed line-start)))

    (define (line-outer-size-at ed line-start)
      ;; How many characters the line beginning at LINE-START advances the
      ;; buffer by - its contents plus its line break. Zero for a position
      ;; with no line break after it, which is the buffer's last line.
      ;;--------------------------------------------------------------
      (let ((end (text-editor-get-end-of-line ed line-start)))
        (+ (- end line-start)
           (if (< end (buffer-z ed)) 1 0))))


    ;; `display-column-of' used to sit here - the screen column at which
    ;; buffer column COL of a line is drawn, as the display width of the
    ;; line's *prefix*. It walked the line string, so a `display' property
    ;; on the way was not counted, and both of its callers now go through
    ;; `line-texts-column' with the line's texts instead.

    ;;----------------------------------------------------------------
    ;; Faces

    ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23,
    ;; "concat's interval tree built once, vector-based face merge,
    ;; default-face cache" section).** The default face is merged onto an
    ;; empty set on every face run and every mode-line run. Its realized
    ;; plist is a fresh object when the face changes
    ;; (`set-face-attribute` replaces the alist), so caching by that
    ;; object's identity is safe without invalidation - and the buffer's
    ;; remapping is bypassed (not cached) when present, because a
    ;; buffer-local remapping list could be mutated in place.
    (define %default-attrs-cache-unset (list 'unset))
    (define %default-attrs-cache-key %default-attrs-cache-unset)
    (define %default-attrs-cache-value #f)
    (define %unremapped-default-attrs-key %default-attrs-cache-unset)
    (define %unremapped-default-attrs-value #f)

    (define (%current-face-remapping-alist)
      (let ((buffer (current-buffer)))
        (if (and buffer (local-variable-p 'face-remapping-alist buffer))
            (buffer-local-value buffer 'face-remapping-alist '())
            '())))

    (define (%merge-default-attrs pending)
      (let ((attrs (face-realized-attributes 'default)))
        (cond
         ((not pending)
          (if (and (null? (%current-face-remapping-alist))
                   (eq? attrs %default-attrs-cache-key))
              %default-attrs-cache-value
              (let* ((remapping (%current-face-remapping-alist))
                     (value (merge-face-ref 'default (face-attributes-empty))))
                (when (null? remapping)
                  (set! %default-attrs-cache-key attrs)
                  (set! %default-attrs-cache-value value))
                value)))
         (else
          (if (eq? attrs %unremapped-default-attrs-key)
              %unremapped-default-attrs-value
              (let ((value (merge-face-ref 'default (face-attributes-empty)
                                           (list 'default))))
                (set! %unremapped-default-attrs-key attrs)
                (set! %unremapped-default-attrs-value value)
                value))))))

    (define (default-face-attrs)
      ;; The buffer's `default' face as `face_at_buffer_position` starts
      ;; from: `merge_face_ref` over an empty set, which applies the
      ;; buffer's `face-remapping-alist` - Emacs's `lookup_basic_face`
      ;; for `DEFAULT_FACE_ID` (`xfaces.c:7005`). The *attributes*, not
      ;; the display's token: `face-text-width` measures a font request,
      ;; and a token is an integer on Gtk. Passing the token there made
      ;; every edge marker measure in the frame's font - a text-scaled
      ;; buffer's `$` and `\` were the wrong width (and so was the
      ;; appended newline's space), while the glyph itself drew scaled.
      ;;--------------------------------------------------------------
      (%merge-default-attrs #f))

    (define (unremapped-default-face-attrs)
      (%merge-default-attrs #t))

    ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
    ;; second pass).** Cached merged attributes for `face->attribute`:
    ;; the mode line asks for the same named face over the same base on
    ;; every redraw, and merging them builds two attribute lists each
    ;; time (~1 KB). The cached value is the *merged attributes* list,
    ;; not the display token: `lookup-face` still resolves the token and
    ;; is invalidated on a font change. Only used while no buffer
    ;; remapping is active, since a remapping can change
    ;; `merge-face-ref`'s answer.
    (define %face-attrs-cache-table (list 'unset))
    (define %base-attrs-cache-for #f)
    (define %base-attrs-cache '())
    (define %face-attrs-cache-for #f)
    (define %face-attrs-cache '())

    (define (%check-face-attrs-cache!)
      (let ((table (*face-attributes*)))
        (unless (eq? table %face-attrs-cache-table)
          (set! %face-attrs-cache-table table)
          (set! %base-attrs-cache-for #f)
          (set! %base-attrs-cache '())
          (set! %face-attrs-cache-for #f)
          (set! %face-attrs-cache '()))))

    (define (%cached-base-attrs base default-base)
      (if (not (symbol? base))
          (merge-face-ref base default-base)
          (begin
            (%check-face-attrs-cache!)
            (unless (eq? default-base %base-attrs-cache-for)
              (set! %base-attrs-cache-for default-base)
              (set! %base-attrs-cache '()))
            (let find ((entries %base-attrs-cache))
              (cond
               ((not (pair? entries))
                (let ((merged (merge-face-ref base default-base)))
                  (set! %base-attrs-cache
                        (cons (cons base merged) %base-attrs-cache))
                  merged))
               ((eq? (caar entries) base) (cdar entries))
               (else (find (cdr entries))))))))

    (define (%cached-face-merge face-name base base-attrs default-base)
      (cond
       ((or (not (symbol? face-name))
            (not (symbol? base))
            (not (null? (%current-face-remapping-alist))))
        (merge-face-vectors (if (symbol? face-name)
                                (face-realized-attributes face-name)
                                (merge-face-ref face-name '()))
                            base-attrs))
       (else
        (let ((face-attrs (face-realized-attributes face-name)))
          (%check-face-attrs-cache!)
          (unless (eq? default-base %face-attrs-cache-for)
            (set! %face-attrs-cache-for default-base)
            (set! %face-attrs-cache '()))
          (let find ((entries %face-attrs-cache))
            (cond
             ((not (pair? entries))
              (let ((merged (merge-face-vectors face-attrs base-attrs)))
                (set! %face-attrs-cache
                      (cons (list face-name base face-attrs base-attrs merged)
                            %face-attrs-cache))
                merged))
             ((and (eq? (car (car entries)) face-name)
                   (eq? (cadr (car entries)) base)
                   (eq? (caddr (car entries)) face-attrs)
                   (eq? (cadddr (car entries)) base-attrs))
              (list-ref (car entries) 4))
             (else (find (cdr entries)))))))))

    (define (%face->attribute-1 face-name base)
      ;; The display's drawing token for a *named* face: GNU Emacs's
      ;; `face_at_buffer_position' where the face is known by name, which
      ;; is what the mode line and the echo area need. The realized
      ;; attributes are merged here - BASE under any other, and the
      ;; default face under BASE - and the display turns them into its
      ;; token (`realize-face' is the display side of a face).
      ;;
      ;; BASE is the default face everywhere but the mode line. A mode
      ;; line's text properties name faces like `mode-line-buffer-id'
      ;; that carry only the attributes they change (`:weight bold'), and
      ;; the rest must come from the mode line's own face - Emacs merges
      ;; them onto `mode_line_face_id`, not onto `default` (`xdisp.c`'s
      ;; `display_mode_element` calls `face_at_string_position` with the
      ;; mode line's face as the base).
      ;;--------------------------------------------------------------
      (let* ((base base)
             ;; **The base starts from the *default* face's attributes**,
             ;; which is Emacs's `realize_named_face` (`xfaces.c:6590`):
             ;; it calls `get_lface_attributes_no_remap` for `default`,
             ;; then `merge_face_vectors (symbol_attrs, attrs)` - so a
             ;; basic face that names no `:foreground` takes the default
             ;; face's. `mode-line` with only a background and a box
             ;; (`tsdh-dark`'s) is white text in Emacs for that reason;
             ;; merging the face's own chain alone left the foreground
             ;; unspecified, and an unspecified foreground is black in
             ;; the Gtk backend and the terminal default on a tty.
             ;; **The *unremapped* default face.** `realize_named_face`
             ;; uses `get_lface_attributes_no_remap` for it: a buffer's
             ;; `face-remapping-alist` is applied to the face being looked
             ;; up (`default` for buffer text), not to the base every
             ;; named face is merged onto. Merging the remapped default
             ;; here made `text-scale-mode` scale the mode line as well -
             ;; its face would take the buffer's relative `:height` - and
             ;; that is not what Emacs does. The pending list suppresses
             ;; the remapping, which is the guard `merge-face-ref` already
             ;; carries for a remapping's own base.
             ;;
             ;; **One merge for the ordinary case.** The base is computed
             ;; once and reused: merging `default` onto itself rebuilds
             ;; the same attribute vector, and that copy was ~10 KB per
             ;; call in `draw-glyph-row!`, which asks for the default
             ;; token twice a row. `default-base` is the unremapped
             ;; default merged onto an empty vector - NOT the raw
             ;; `face-realized-attributes` plist, which carries an
             ;; `unspecified` entry for every attribute and so is a
             ;; different list from the one `face_at_buffer_position`
             ;; starts from (the row's default token and
             ;; `face->attribute 'default` must agree).
             (default-base
              (unremapped-default-face-attrs))
             (base-attrs
              (if (eq? base 'default)
                  default-base
                  (%cached-base-attrs base default-base))))
        (if (and (eq? face-name 'default) (eq? base 'default))
            ;; Default onto default is the default base itself: its own
            ;; attributes are already merged in.
            (lookup-face (current-display) base-attrs)
            (lookup-face (current-display)
                         (%cached-face-merge face-name base base-attrs
                                             default-base)))))
    (define face->attribute
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed clauses avoid a rest list per face.
      (case-lambda
       ((face-name) (%face->attribute-1 face-name 'default))
       ((face-name base) (%face->attribute-1 face-name base))))

    (define (face-change-limit ed position limit)
      ;; The next position at or after POSITION where the face can differ,
      ;; and at least POSITION+1: `face_at_buffer_position`'s `*limit`
      ;; (`xfaces.c`), which is
      ;;
      ;;     *limit = next_single_property_change (pos, Qface, ...);
      ;;     l = next_overlay_change (pos);
      ;;     if (l < *limit) *limit = l;
      ;;
      ;; - a run of one face is [POSITION, LIMIT) and nothing inside it
      ;; can change.
      ;;
      ;; **The region needs no split of its own**: it is an overlay now
      ;; (`redisplay--update-region-highlight`), and `next-overlay-change`
      ;; already reports its edges.
      ;;
      ;; **This is what makes a row cheap.** Asking for the face at every
      ;; character is ~13us a character here - 0.64ms for a 50-column
      ;; row, measured - because each ask re-merges the `default' face
      ;; and walks the interval tree. Emacs asks once per run for the
      ;; same reason, and the primitive it asks with is
      ;; `next_single_property_change`.
      ;;--------------------------------------------------------------
      (let* ((by-property
              (or (next-single-property-change position 'face ed limit) limit))
             (by-overlay (next-overlay-change position))
             ;; **The mouse face's edges split a run too.** Emacs paints
             ;; the highlight in a second pass (`show_mouse_face`), so its
             ;; edges need not be `face`-change points; this renderer
             ;; resolves the face per run, and a run is only one face if
             ;; nothing inside it changes. Without this a `mouse-face` run
             ;; in the middle of a line - Dired's file names are one -
             ;; took the token of the run it sat inside, and hovering
             ;; painted nothing there.
             (by-mouse
              (if (and mouse-highlight
                       %mouse-face-window
                       (eq? (*drawing-window*) %mouse-face-window))
                  (cond ((and (> %mouse-face-beg position)
                              (< %mouse-face-beg limit))
                         %mouse-face-beg)
                        ((and (>= position %mouse-face-beg)
                              (< position %mouse-face-end)
                              (> %mouse-face-end position)
                              (< %mouse-face-end limit))
                         %mouse-face-end)
                        (else limit))
                  limit))
             (next (min by-property by-overlay by-mouse)))
        (max (+ position 1) (min next limit))))

    (define (line-face-runs ed line-start len)
      ;; LINE-TEXT as maximal runs of characters that share one face:
      ;; `(FROM TO ATTRIBUTE ATTRS)' in buffer columns, ATTRIBUTE being
      ;; the display's token for the face `attrs-at-buffer-position'
      ;; finds. ATTRS is that face's merged attributes, kept because a
      ;; run's advance is measured from its *font* (`face-text-width'),
      ;; which the token alone cannot answer.
      ;;
      ;; The runs, not the characters, are what gets drawn: a terminal is
      ;; told "these cells are bold" once per run rather than once per
      ;; character, and the *walk* is by run too - `face-change-limit`
      ;; jumps to the next position the face can change, which is the
      ;; C's `*limit`, instead of asking at every character.
      ;;
      ;; So the comparison that finds a run's end is on the merged,
      ;; *unrealized* attributes, and the face is realized once per run.
      ;; Realizing per character is 15us on the GTK display against
      ;; 1.2us for the attribute lookup - twelve times the cost, to
      ;; intern a face a run is about to hand over unchanged. With a
      ;; search face on every row of a wide window that is most of a
      ;; redisplay, which is what made isearch look like it had hung on
      ;; Gtk; a terminal's realize is a cheap intern, so nothing showed
      ;; there.
      ;;--------------------------------------------------------------
      (cond
       ((= len 0) '())
       ((and (not (buffer-has-overlays? ed))
             (let ((tree (buffer-intervals ed)))
               (or (not tree) (null? tree)))
             (null? (*default-text-properties*))
             (not (and mouse-highlight
                       %mouse-face-window
                       (eq? (*drawing-window*) %mouse-face-window))))
        ;; **Host fast path (not in Emacs; DEPARTURES.md, 2026-12-23
        ;; fourth pass).** Emacs's display iterator is C and pays no
        ;; allocation per run; here a plain line has one face run - the
        ;; buffer's default - and the generic walk below asks the
        ;; property and overlay machinery at every run boundary for
        ;; nothing.
        (let ((attrs (default-face-attrs)))
          (list (list 0 len (lookup-face (current-display) attrs) attrs))))
       (else
          (let loop ((from 0) (acc '()))
            (if (>= from len)
                (reverse acc)
                (let* ((position (+ line-start from))
                       (attrs (attrs-at-buffer-position ed position))
                       (next (face-change-limit ed position (+ line-start len)))
                       (to (min len (max (+ from 1) (- next line-start)))))
                  (loop to
                        (cons (list from to
                                    (lookup-face (current-display) attrs)
                                    attrs)
                              acc))))))))

    (define (%display-line-measure-1 display ed line-start texts has-runs? runs-arg)
      ;; The per-column measure of TEXTS in DISPLAY - the body of
      ;; `%line-pixel-measure` once the display is known. It is split out
      ;; because `string-pixel-width` measures a temp buffer with the
      ;; current display and no window at all; a frame was never what the
      ;; font measurement needed.
      ;;--------------------------------------------------------------
      (let* ((len (vector-length texts))
             (unit (car (display-cell-size display)))
             (runs (if has-runs?
                       runs-arg
                       ;; The run walk reads the buffer's overlays, and a
                       ;; test (or a benchmark) can lay a line out with no
                       ;; current buffer at all. The line is ED's, so ED is
                       ;; what it is measured in - and the face token is
                       ;; the *display's*, so `current-display` is bound
                       ;; for the realization.
                       (with-current-buffer ed
                         (parameterize ((current-display display))
                           (line-face-runs ed line-start len)))))
             (single-run
              (and (pair? runs)
                   (null? (cdr runs))
                   (= (car (car runs)) 0)
                   (= (cadr (car runs)) len)))
             (single-attrs
              (and single-run (car (cdddr (car runs)))))
             ;; The usual plain line is one face run; keep its attrs in a
             ;; variable rather than filling a len-wide vector with the
             ;; same object.
             (attrs-vec (and (not single-run) (make-vector len #f)))
             (cache (and (not single-run) (make-vector len #f))))
        ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
        ;; fourth pass).** A single-run line needs no per-column cache
        ;; vector: `face-text-width` already caches advances, and the
        ;; vector was a fixed allocation on every line layout. Multi-run
        ;; lines keep their cache below.
        (if single-run
            (let ((attrs single-attrs))
              (lambda (i col)
                (let ((entry (vector-ref texts i)))
                  (if (and (char? entry) (char=? entry #\tab))
                      (max 1 (%text-advance
                              display attrs
                              (texts-glyph texts i (quotient col unit))))
                      (max 1 (%text-advance
                              display attrs
                              (texts-glyph texts i (quotient col unit))))))))
            (begin
              (let loop ((rs runs))
                (when (pair? rs)
                  (let ((from (car (car rs)))
                        (to (cadr (car rs)))
                        (attrs (car (cdddr (car rs)))))
                    (let fill ((i from))
                      (when (< i to)
                        (vector-set! attrs-vec i attrs)
                        (fill (+ i 1)))))
                  (loop (cdr rs))))
              (lambda (i col)
                (let ((entry (vector-ref texts i)))
                  (if (and (char? entry) (char=? entry #\tab))
                      (max 1 (%text-advance
                              display (vector-ref attrs-vec i)
                              (texts-glyph texts i
                                           (quotient col unit))))
                      (or (vector-ref cache i)
                          (let ((w (max 1 (%text-advance
                                           display (vector-ref attrs-vec i)
                                           (texts-glyph texts i
                                                        (quotient col unit))))))
                            (vector-set! cache i w)
                            w)))))))))
    (define %display-line-measure
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed clauses avoid a rest list per measurement.
      (case-lambda
       ((display ed line-start texts)
        (%display-line-measure-1 display ed line-start texts #f #f))
       ((display ed line-start texts runs)
        (%display-line-measure-1 display ed line-start texts #t runs))))

    (define (%line-pixel-measure-1 window ed line-start texts has-runs? runs-arg)
      ;; The advance of each column of TEXTS, in the display's own
      ;; horizontal units - the face font's `text_extents` on Gtk, the
      ;; character cells on a terminal (`face-text-width`). Answers
      ;; `(lambda (i col) width)`; a tab is measured at COL every time
      ;; because its advance depends on where it starts, and every other
      ;; column once, because its glyph string does not.
      ;;
      ;; PRECOMPUTED-RUNS, when given, is `line-face-runs`' answer the
      ;; caller already has; asking again would walk the line twice.
      ;;--------------------------------------------------------------
      ;; **No display, no per-face measurement.** A window built by a
      ;; test has no output device, and a benchmark may lay out a line
      ;; with no frame at all; the cell rule is then the right answer
      ;; (`texts-width` falls back when this answers `#f`). Asking a
      ;; `#f` display for its cell raised "No applicable method for
      ;; display-cell-size" from `vertical-motion` in the mouse and
      ;; scroll-bar suites.
      (let ((display (or (frame-output (window-frame window))
                         (current-display))))
        (if (not display)
            #f
            (if has-runs?
                (%display-line-measure display ed line-start texts runs-arg)
                (%display-line-measure display ed line-start texts)))))
    (define %line-pixel-measure
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed clauses avoid a rest list per line.
      (case-lambda
       ((window ed line-start texts)
        (%line-pixel-measure-1 window ed line-start texts #f #f))
       ((window ed line-start texts runs)
        (%line-pixel-measure-1 window ed line-start texts #t runs))))

    (define (%display-line-texts-width display ed line-start texts)
      ;; The whole line's width in DISPLAY's units, with each character
      ;; measured in its own face. This is `string-pixel-width`'s
      ;; measurement: Emacs runs the display iterator over a temp buffer,
      ;; and this is the same walk without needing a window.
      ;;--------------------------------------------------------------
      (let ((measure (%display-line-measure display ed line-start texts)))
        (let loop ((i 0) (col 0))
          (if (>= i (vector-length texts))
              col
              (loop (+ i 1) (+ col (measure i col)))))))

    (define (%window-horizontal-unit window)
      ;; One character cell of WINDOW's display in the display's own
      ;; horizontal units: `FRAME_COLUMN_WIDTH` in pixels on Gtk, 1 on a
      ;; terminal.
      ;;--------------------------------------------------------------
      (let ((d (or (frame-output (window-frame window)) (current-display))))
        (car (display-cell-size d))))

    (*line-measure-function* %line-pixel-measure)
    (*line-unit-width-function* %window-horizontal-unit)


    (define (%window-reserve-width window)
      ;; The advance of the edge marker in WINDOW's buffer's default
      ;; face - `init_iterator`'s `continuation_pixel_width` for a
      ;; wrapped line and `truncation_pixel_width` for a truncated one
      ;; (`xdisp.c:3427-3459`), which the layout subtracts from
      ;; `last_visible_x` when there is no fringe. A cell is the answer
      ;; only when the default face is the frame's font;
      ;; `text-scale-mode` makes it wider.
      ;;--------------------------------------------------------------
      (let ((display (or (frame-output (window-frame window))
                         (current-display)))
            (glyph (if (window-wraps? window) "\\" "$")))
        (and display
             (parameterize ((current-display display))
               (with-current-buffer (or (window-buffer window)
                                        (current-buffer))
                 (max 1 (face-text-width display
                                         (default-face-attrs)
                                         glyph)))))))
    (*line-reserve-width-function* %window-reserve-width)

    (define (draw-overlay-strings! entries row-y x)
      ;; Draw each `(OVERLAY . STRING)' of ENTRIES at X, in order, in the
      ;; overlay's own face, and answer the column the last one ended at.
      ;; GNU Emacs draws an overlay string with its overlay's face (the
      ;; `OVERLAY_STRING' case of `xdisp.c''s `display_string').
      ;;--------------------------------------------------------------
      (let loop ((rest entries) (x x))
        (if (null? rest)
            x
            (let* ((entry (car rest))
                   (text (cdr entry))
                   (face (overlay-get (car entry) 'face)))
              ;; A string with no `face' of its own is drawn in the
              ;; *default* face, as any other text without properties is
              ;; - not with "no face", which on a terminal is the
              ;; terminal's own colours and stops following a theme.
              (write-run! (current-display) (list text) row-y x
                          (face->attribute (or face 'default)))
              (loop (cdr rest) (+ x (line-display-width text)))))))

    (define (row-overlay-strings ed slice-start len)
      ;; The overlay strings to draw among the buffer columns of a row:
      ;; a vector of `(HEADS . TAILS)' indexed by column, `'()' where
      ;; there are none. The entry at LEN is the row's *end* - where the
      ;; `after-string' of an overlay that ends with the row goes.
      ;;
      ;; **#f when no overlay in the row carries a before- or
      ;; after-string.** `overlay-strings-at` asks `overlays-in` and the
      ;; invisible property per column and sorts a list at each; doing
      ;; that for all ~70 columns of a row with no overlay strings (the
      ;; ordinary editing case - a region overlay has neither) was a
      ;; large share of the ~545 KB allocated per keystroke. One query
      ;; over the row's range filters the candidates, and only when one
      ;; of them really has a non-empty string do we walk the columns.
      ;;--------------------------------------------------------------
      (if (not (buffer-has-overlays? ed))
          #f
          (let ((candidates
                 (let loop ((ovs (overlays-in (- slice-start 1)
                                              (+ slice-start len 1)))
                            (acc '()))
                   (cond
                    ((null? ovs) acc)
                    (else
                     (let* ((ov (car ovs))
                            (before (overlay-get ov 'before-string))
                            (after (overlay-get ov 'after-string)))
                       (if (or (and (string? before)
                                    (> (string-length before) 0))
                               (and (string? after)
                                    (> (string-length after) 0)))
                           (loop (cdr ovs) (cons ov acc))
                           (loop (cdr ovs) acc))))))))
            (if (null? candidates)
                #f
                (let ((v (make-vector (+ len 1) '())))
                  (let loop ((c 0))
                    (when (<= c len)
                      (let ((s (overlay-strings-at (+ slice-start c))))
                        (when (or (pair? (car s)) (pair? (cdr s)))
                          (vector-set! v c s))
                        (loop (+ c 1)))))
                  v)))))

    (define (%row-metrics-1 ed slice-start len last? runs-arg)
      ;; The ascent and height of one screen row, in pixels: Emacs's
      ;; `compute_line_metrics` (`xdisp.c:24077`), which accumulates
      ;;
      ;;     row->ascent = it->max_ascent;
      ;;     row->height = it->max_ascent + it->max_descent;
      ;;
      ;; over the faces the row's glyphs are drawn in - "the row is as
      ;; tall as the tallest face on it". A row with one face is that
      ;; face's metrics; a row with several takes the greatest ascent and
      ;; the greatest descent independently, which is the C's two maxima
      ;; and not the maximum of their sums.
      ;;
      ;; **The newline's glyph counts too when this row ends its line.**
      ;; `display_line` appends a space at the line's end
      ;; (`append_space_for_newline`, `xdisp.c:26597`) whose face is the
      ;; newline's own - or, at `ZV`, the `default_face_p` form's, which
      ;; `lookup_basic_face` makes the buffer's *remapped* `default`
      ;; (`:26083`). An empty line is nothing but that glyph, so its row
      ;; is the buffer's default face's height, not the frame's: a
      ;; text-scaled buffer's blank lines scale with its text. Using
      ;; `FRAME_LINE_HEIGHT` here - the C's fallback for a row that
      ;; displays nothing *at all* - made a shrunken buffer's blank
      ;; lines look like two or three of its text lines, and a zoomed
      ;; one's blank line shorter than the text around it.
      ;;
      ;; **This is what makes a scaled line taller than its neighbours**
      ;; rather than moving them, which is the whole point of
      ;; `text-scale-mode`.
      ;;--------------------------------------------------------------
      ;; **The faces are ED's**, so ED is the buffer the remapping is
      ;; read through - the display iterator's face comes from the buffer
      ;; it walks, and a measurement of a window that is not the selected
      ;; one must not take the selected buffer's `text-scale-mode`.
      (with-current-buffer ed
        (let* ((display (current-display))
               (newline-attrs
                (and last?
                     (if (>= (+ slice-start len) (buffer-z ed))
                         (default-face-attrs)
                         (attrs-at-buffer-position ed (+ slice-start len)))))
               (newline-m (and newline-attrs
                               (face-metrics display newline-attrs))))
          (let loop ((runs (if runs-arg
                               runs-arg
                               (line-face-runs ed slice-start len)))
                     (ascent 0)
                     (descent 0))
            (if (null? runs)
                (let ((a (if newline-m (max ascent (car newline-m)) ascent))
                      (d (if newline-m (max descent (cdr newline-m)) descent)))
                  (if (and (= a 0) (= d 0))
                      ;; A row with no glyph at all - the C's
                      ;; `max_ascent + max_descent == 0` case, whose height
                      ;; is `FRAME_LINE_HEIGHT` because it does not matter.
                      (let ((m (face-metrics display #f)))
                        (cons (car m) (+ (car m) (cdr m))))
                      (cons a (+ a d))))
                ;; `line-face-runs` already merged the face at this run's
                ;; start into `(FROM TO TOKEN ATTRS)`; use that ATTRS
                ;; instead of asking `attrs-at-buffer-position` again (a
                ;; face merge per run, on every row of every redisplay).
                (let* ((m (face-metrics display (car (cdddr (car runs)))))
                       (a (max ascent (car m)))
                       (d (max descent (cdr m))))
                  (loop (cdr runs) a d)))))))
    (define row-metrics
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed clauses avoid a rest list per row.
      (case-lambda
       ((ed slice-start len last?) (%row-metrics-1 ed slice-start len last? #f))
       ((ed slice-start len last? runs)
        (%row-metrics-1 ed slice-start len last? runs))))

    (define (line-display-width line-string)
      ;; The width of LINE-STRING in screen cells: the sum of its
      ;; characters' widths, each tab taken to its next stop in the
      ;; column it lands on.
      ;;
      ;; This is GNU Emacs's `string-width' (`character.c'), which is what
      ;; the mode line's field widths and the continuation glyph are
      ;; decided by. It is also the only answer that is right for a line
      ;; holding a wide character, where counting characters gives one
      ;; cell too few for each of them.
      ;;--------------------------------------------------------------
      (let loop ((i 0) (column 0))
        (if (>= i (string-length line-string))
            column
            (let ((ch (string-ref line-string i)))
              (loop (+ i 1) (+ column (char-display-width ch column)))))))

    (define (string-pixel-width string . args)
      ;; GNU Emacs's `string-pixel-width` (`subr-x.el:389`): "Return the
      ;; width of STRING in pixels. ... If BUFFER is non-nil, use the
      ;; face remappings, alternative and default properties from that
      ;; buffer when determining the width."
      ;;
      ;; **It lives here rather than in a `subr-x` library**, because it
      ;; needs the frame's cell size and `subr.scm` is below `frame.scm`.
      ;; It is the same placement `buffer-text-pixel-size` would have if
      ;; this tree had one.
      ;;
      ;; **The measurement is the display's**, not a cell product:
      ;; `buffer-text-pixel-size` runs the display iterator over the
      ;; string, and the iterator asks each face's font. The temp buffer
      ;; carries the string's text properties, so a tab caption in
      ;; `tab-line-tab-current`'s bold face measures in that face - which
      ;; is what `tab-bar-auto-width` needs. The selected window supplies
      ;; the display, exactly as Emacs's temp-buffer trick does.
      ;;
      ;; **BUFFER's face world travels into the work buffer**, as
      ;; `work-buffer--prepare-pixelwise` (`subr-x.el`) does: the three
      ;; variables it copies are the ones a face lookup consults. Emacs
      ;; copies a variable only when the originating buffer has a
      ;; *local* value, and so does this; `default-text-properties` is a
      ;; parameter here rather than a buffer-local, so it is bound around
      ;; the measurement instead of copied. `line-prefix`, `wrap-prefix`
      ;; and `display-line-numbers-disable` - which the C also sets on
      ;; the work buffer - have no reader in this renderer.
      ;;--------------------------------------------------------------
      (let ((buffer (and (pair? args) (car args))))
        (if (= (string-length string) 0)
            0
            (let ((display (or (and (*current-frame*)
                                    (frame-output (*current-frame*)))
                               (current-display))))
              (if (not display)
                  ;; No display at all (a batch probe): the old cell rule,
                  ;; which is the only measurement there is.
                  (* (apply max (map string-width
                                     (string-split string #\newline)))
                     (frame-char-width))
                  (with-temp-buffer
                    (let ((ed (current-buffer)))
                      (when buffer
                        (for-each
                         (lambda (v)
                           ;; `local-variable-p`, not a truth test on
                           ;; the value: a buffer whose local value *is*
                           ;; nil has a local binding all the same, and
                           ;; Emacs copies it.
                           (when (local-variable-p v buffer)
                             (set-buffer-local-value!
                              ed v (buffer-local-value buffer v))))
                         '(face-remapping-alist
                           char-property-alias-alist)))
                      (insert string)
                      (parameterize ((*default-text-properties*
                                      (if buffer
                                          (buffer-local-value
                                           buffer 'default-text-properties
                                           (*default-text-properties*))
                                          (*default-text-properties*))))
                        (let loop ((pos (point-min)) (widest 0))
                          (if (>= pos (point-max))
                              widest
                              (let* ((texts (line-display-texts ed pos))
                                     (width (%display-line-texts-width
                                             display ed pos texts))
                                     (next (line-next-start ed pos)))
                                (loop (or next (point-max))
                                      (max widest width)))))))))))))

    ;;----------------------------------------------------------------
    ;; The fringes
    ;;
    ;; `fringe.c`'s standard bitmaps, 8 columns by 8 rows and one byte a
    ;; row, the high bit the leftmost pixel. The continuation arrows are
    ;; what a wrapped line shows: `right-curly-arrow` at the end of the
    ;; continued row and `left-curly-arrow` at the start of the row that
    ;; continues it. `fringe.el`'s `fringe-indicator-alist` maps a
    ;; truncated line to the left/right arrows.
    ;;----------------------------------------------------------------

    (define (fringe-token index)
      ;; `draw_fringe_bitmap_1`'s face: the bitmap's own face merged
      ;; with `fringe` when it has one, else the fringe face alone.
      ;;--------------------------------------------------------------
      (let ((face (and (> index 0) (fringe-bitmap-face index))))
        (if face
            (face->attribute (list face 'fringe))
            (face->attribute 'fringe))))

    (define (fringe-token-for face index)
      ;; `draw_fringe_bitmap_1`'s face when the row names one: the face
      ;; is the user fringe's (`(left-fringe BITMAP FACE)`), or the
      ;; bitmap's own, merged over the `fringe` face. A row with no
      ;; bitmap (index 0) still repaints the gutter in the fringe face.
      ;;--------------------------------------------------------------
      (if (and (> index 0) face)
          (face->attribute (list face 'fringe))
          (fringe-token index)))

    (define (draw-fringe-bitmap! window row index left? . face-arg)
      ;; One bitmap in the left or right fringe: `fringe.c`'s
      ;; `draw_fringe_bitmap_1` (`:576`). The bitmap is clipped to the
      ;; gutter, centred in it, and aligned in the row by its own
      ;; ALIGN; a periodic bitmap starts at Y modulo its period. A
      ;; bitmap index of 0 draws no bits but still repaints the gutter,
      ;; which is the C's clear-the-fringe path.
      ;;--------------------------------------------------------------
      (let* ((face (if (pair? face-arg) (car face-arg) #f))
             (display (current-display))
             (box-left (window-box-left window))
             (box-width (window-box-width window))
             (gutter (if left? (window-left-fringe-width window)
                         (window-right-fringe-width window)))
             (fb (and (> index 0) (get-fringe-bitmap-data index)))
             (bw (if fb (fringe-bitmap-width fb) 0))
             (bh (if fb (fringe-bitmap-height fb) 0))
             (period (if fb (fringe-bitmap-period fb) 0))
             (wd (min bw gutter))
             (x (if left?
                    (- box-left wd (quotient (- gutter wd) 2))
                    (+ box-left box-width (quotient (- gutter wd) 2))))
             (y0 (glyph-row-y row))
             (dh (if (> period 0) (modulo y0 period) 0))
             (h (max 0 (- bh dh)))
             (align (if fb (fringe-bitmap-align fb) fringe-align-center))
             (y (+ y0
                   (cond ((eq? align fringe-align-center)
                          (quotient (- (glyph-row-height row) h) 2))
                         ((eq? align fringe-align-bottom)
                          (- (glyph-row-visible-height row) h))
                         (else 0))))
             (clear-x (if left? (- box-left gutter)
                          (+ box-left box-width))))
        ;; **The row's fields are not written here.** `fringe.c`'s
        ;; `update_window_fringes` has already chosen the physical
        ;; bitmap, face, offset and period and recorded them on the row
        ;; (`update-row-fringes!`), and `draw_row_fringe_bitmaps` only
        ;; draws what they say. Writing them again at draw time made the
        ;; draw path a second decider - and a row that was never drawn
        ;; kept whatever this had put there.
        (draw-fringe! display window row
                      (make-fringe-draw-params
                       x y wd h
                       (if fb (fringe-bitmap-bits fb) #f)
                       bw dh
                       clear-x y0 gutter (glyph-row-height row)
                       (fringe-token-for face index)
                       #f))))

    (define (draw-row-fringes! window row)
      ;; `draw_row_fringe_bitmaps` (`fringe.c:891`): draw the row's two
      ;; physical bitmaps. `update_window_fringes` (`fringe.c:966') has
      ;; already chosen them from the user bitmap or the
      ;; continuation/truncation indicators, and recorded them on the
      ;; row, so this reads the fields rather than deciding again -
      ;; deciding here as well is how the two could disagree.
      ;;--------------------------------------------------------------
      (let ((display (current-display)))
        (when (and display
                   (window-system-display? display)
                   (or (> (window-left-fringe-width window) 0)
                       (> (window-right-fringe-width window) 0)))
          (when (> (window-left-fringe-width window) 0)
            (draw-fringe-bitmap! window row
                                 (glyph-row-left-fringe-bitmap row) #t
                                 (glyph-row-left-fringe-face row)))
          (when (> (window-right-fringe-width window) 0)
            (draw-fringe-bitmap! window row
                                 (glyph-row-right-fringe-bitmap row) #f
                                 (glyph-row-right-fringe-face row))))))

    (define (draw-special-glyph! window row x glyph)
      ;; The continuation glyph (`\') or the truncation glyph (`$') in a
      ;; text row's COLUMN. It is a special display character, not buffer
      ;; text, and its face is the buffer's *remapped* default face -
      ;; `produce_special_glyphs` uses
      ;; `lookup_basic_face (it->w, it->f, DEFAULT_FACE_ID)`
      ;; (`xdisp.c:23971`), which applies `face-remapping-alist`, so a
      ;; `text-scale-mode` buffer's marker is the scaled size like the
      ;; text beside it. The *row's* metrics are used for the baseline
      ;; and the background, as `pgtk_draw_glyph_string` takes
      ;; `s->ybase = row->y + row->ascent` and `s->height = row->height`;
      ;; the frame's metrics here left a smaller-font marker in a taller
      ;; row and an unscaled strip under it.
      ;;--------------------------------------------------------------
      (let* ((display (current-display))
             (attrs (default-face-attrs))
             (token (lookup-face display attrs))
             (unit (car (display-cell-size display)))
             (w (max 1 (face-text-width display attrs glyph)))
             (g (make-glyph glyph token w 'char #f 0))
             (vec (vector g))
             (r (make-glyph-row vec 1 x (glyph-row-y row) 1
                                (glyph-row-ascent row)
                                (glyph-row-height row)
                                x (+ x w) #f)))
        (write-glyphs! display window r 'text x vec 1)))

    ;;----------------------------------------------------------------
    ;; The mouse face - `note_mouse_highlight` (`xdisp.c:37061`)
    ;;----------------------------------------------------------------
    ;;
    ;; Clickable text - anything with a `mouse-face` property, which is
    ;; what Occur's lines and Dired's file names have - is highlighted
    ;; while the pointer is over it. The face is not a face the buffer's
    ;; glyphs carry: it is painted over them while the mouse is there,
    ;; which is why the state lives beside the display and not in the
    ;; text. GNU Emacs keeps it in `Mouse_HLInfo`, one per display; this
    ;; tree's front end is one display, so there is one set.

    (define mouse-highlight #t)
    ;; ^ GNU Emacs's `mouse-highlight` (`frame.c:7592`): "If non-nil,
    ;; clickable text is highlighted when mouse is over it." A plain
    ;; variable, not a parameter: Emacs `defvar`s it, nothing `let`s it,
    ;; and a user turns it off with `setq'. The self-assignment is what
    ;; keeps the compiler from folding it into a constant - a variable a
    ;; user's init file sets is not one (the `menu-bar.el` rule).
    (set! mouse-highlight mouse-highlight)

    (define %mouse-face-window #f)
    (define %mouse-face-beg #f)
    (define %mouse-face-end #f)
    (define %mouse-face-attrs #f)
    (define %mouse-face-string #f)
    ;; ^ `Mouse_HLInfo`'s `mouse_face_window`, `mouse_face_beg_*`/
    ;; `mouse_face_end_*` and `mouse_face_face_id`: the window whose text
    ;; is under the pointer, the run to paint, and the face to paint it
    ;; with. Emacs also records the beg/end *rows and columns*; those are
    ;; derived here from the positions when the rows are built.
    ;;
    ;; **`mouse-face-string` is the string the run is in**, when the
    ;; pointer is over a mode line rather than buffer text - Emacs's
    ;; `note_line_or_margin_highlight` has the same two cases, and its
    ;; `mouse_face_beg_col`/`_end_col` count columns of the drawn string.
    ;; BEG and END are then *string* indices (as in the C, where the
    ;; property walk is over STRING), and a lit buffer position can never
    ;; be taken for a lit string index because `attrs-at-buffer-position`
    ;; ignores the run while this is set.

    (define *drawing-window* (make-parameter #f))
    ;; ^ Dynamic, for the same reason GNU Emacs's `it.w` is: bound around
    ;; one window's row build (`display-window!`), so the face code can
    ;; tell whether the row it is building belongs to the window the
    ;; pointer is over. Emacs's `show_mouse_face` knows because it is
    ;; handed the window; this renderer resolves faces position by
    ;; position instead, hence the binding.

    (define (overlay-applies-to-window? overlay)
      ;; GNU Emacs's `overlay_matches_window` (`buffer.c`, reached from
      ;; `sort_overlays`): "If we're interested in a specific window,
      ;; then ignore overlays that are limited to some other window."
      ;; The `window` property is what a region overlay carries so that
      ;; only its own window paints it. With no window being drawn -
      ;; `*drawing-window*` unbound, as a test asking for a face has it -
      ;; every overlay applies, which is the C's NULL window.
      ;;--------------------------------------------------------------
      (let ((w (overlay-get overlay 'window))
            (drawing (*drawing-window*)))
        (or (not w) (not drawing) (eq? w drawing))))

    (define (attrs-at-buffer-position ed position)
      ;; The *unrealized* face in effect at POSITION in ED: the merged
      ;; attribute vector GNU Emacs's `face_at_buffer_position' computes,
      ;; before anything is folded down to what the display can draw. The
      ;; `face' text property there - a face name, a property list, or a
      ;; list of either - is merged with the `default' face; `xfaces.c'
      ;; merges overlays after the text property, in *increasing* order
      ;; of priority so that the highest-priority one ends on top, which
      ;; is where the same list, sorted the same way, is merged here.
      ;;
      ;; **The active region is an overlay of the window's own now**, not
      ;; a face merged here: `redisplay--update-region-highlight`
      ;; (`simple.el:7332`) moves `window-parameter 'internal-region-overlay`
      ;; and puts the `window` property on it, and `sort_overlays`'s
      ;; `overlay_matches_window` (`buffer.c:3367`) is what keeps it out
      ;; of every other window. That is why the overlay loop below asks
      ;; which window it is drawing for.
      ;;
      ;; This is what the search highlight needs: `isearch' and
      ;; `lazy-highlight' are *overlay* faces in Emacs, so the face the
      ;; match is drawn with is this one with the search face merged
      ;; over it - NOT the search face alone, which is what replaces a
      ;; keyword's own colour with nothing.
      ;;
      ;; **The base is the *remapped* default face, not its global
      ;; definition.** The C begins with `default_face->lface' where
      ;; `default_face' came from `lookup_basic_face' (`xfaces.c:7005'),
      ;; which is the function that applies `face-remapping-alist' - so a
      ;; buffer whose `text-scale-mode' has remapped `default' starts from
      ;; the *scaled* face. Reading `face-realized-attributes` instead
      ;; takes the global definition, which is why `C-x +` used to make the
      ;; text wider and never taller: the glyphs were drawn at the scale
      ;; the display had been told, while every row was measured from the
      ;; unscaled default - so the rows below cut the taller glyphs off.
      ;;--------------------------------------------------------------
      (if (and mouse-highlight
               %mouse-face-window
               (not %mouse-face-string)
               (eq? (*drawing-window*) %mouse-face-window)
               (>= position %mouse-face-beg)
               (< position %mouse-face-end))
          ;; **One face for the whole run, and it is not the glyphs'
          ;; own.** GNU Emacs computes the mouse face once, at the
          ;; pointer's position, from the `default' face with the
          ;; `mouse-face' property merged over it - `face_at_buffer_position'
          ;; with MOUSE true (`xfaces.c:6955`) reads `Qmouse_face' for the
          ;; property name and starts from the default - and
          ;; `show_mouse_face` paints every glyph of the run with that one
          ;; face. The buffer's own faces under the highlight are not
          ;; consulted, which is why a search-hit line's colours become
          ;; the `highlight' face while the pointer is on it.
          ;;
          ;; **Departure**: Emacs does this as a second pass over the
          ;; built rows; this answers it where every other face is
          ;; decided. Same face, same run, same pixels.
          %mouse-face-attrs
          (if (and (not (buffer-has-overlays? ed))
                   (let ((tree (buffer-intervals ed)))
                     (or (not tree) (null? tree)))
                   (null? (*default-text-properties*)))
              ;; **Host fast path (not in Emacs; DEPARTURES.md,
              ;; 2026-12-23 fourth pass).** A plain buffer position
              ;; carries no face property, no overlay and no default
              ;; text properties: the answer is the buffer's default
              ;; face, and the generic walk below costs a property lookup
              ;; and an overlay query for it.
              (default-face-attrs)
              (let* ((attrs
                      (merge-face-ref (get-text-property position 'face ed)
                                      (default-face-attrs)))
                     (attrs
                      (let loop ((ovs (reverse (overlays-at position #t))) (attrs attrs))
                        (if (null? ovs)
                            attrs
                            (loop (cdr ovs)
                                  (if (overlay-applies-to-window? (car ovs))
                                      (merge-face-ref (overlay-get (car ovs) 'face) attrs)
                                      attrs))))))
                attrs))))

    (define (face-at-buffer-position ed position)
      ;; The display's token for the face in effect at POSITION in ED:
      ;; `attrs-at-buffer-position' folded down to what the terminal can
      ;; draw, which is the last thing `face_at_buffer_position' does.
      ;;
      ;; Emacs caches the realized face against the position, because
      ;; this runs per character; a cache is worth adding when the
      ;; renderer starts asking per character rather than per run.
      ;;--------------------------------------------------------------
      (lookup-face (current-display) (attrs-at-buffer-position ed position)))

    (define (overlay-strings-at position)
      ;; GNU Emacs's `load_overlay_strings' (xdisp.c:7104): the overlay
      ;; strings to draw at POSITION, as `(HEADS . TAILS)' - the
      ;; `before-string's that go before the character there and the
      ;; `after-string's that go after it.
      ;;
      ;; Only the overlays that *start or end* at POSITION are looked at,
      ;; which is what makes these strings appear once rather than along
      ;; the whole range, and only non-empty ones: a `before-string' of
      ;; "" is how an overlay says "put a face here", not "draw
      ;; something".
      ;;
      ;; The order is the C's `compare_overlay_entries' (xdisp.c:7044):
      ;; after-strings before before-strings when they come from
      ;; different overlays, after-strings by *decreasing* priority and
      ;; before-strings by *increasing* - so that the highest-priority
      ;; one ends up nearest the text either way.
      ;;
      ;; The `window` property is honoured, as `load_overlay_strings`
      ;; does (`xdisp.c:7158`): a string whose overlay belongs to another
      ;; window is not loaded. Not ported: the invisible-text rule, which
      ;; shows both the before- and after-strings of an overlay whose
      ;; text is hidden (there is no `invisible' property here).
      ;;--------------------------------------------------------------
      (let* ((here (current-buffer))
             ;; Would the iterator *visit* this position? Invisible text
             ;; is skipped by `handle_invisible_prop`, and overlay
             ;; strings are loaded only at positions the iterator
             ;; reaches - so a section's per-heading visibility
             ;; indicator, whose overlay is hidden under the section's
             ;; own `invisible' overlay, is not drawn once the section
             ;; is closed. The C still shows the before/after strings of
             ;; the overlay that *causes* the invisibility
             ;; (`load_overlay_strings`' `add_overlay_start`,
             ;; `xdisp.c:7085`), which the `own` test below keeps.
             (position-invisible
              (text-prop-means-invisible
               (get-char-property position 'invisible here) here))
             (entries
             ;; the C's query is over `[charpos - 1, charpos + 1]' - the
             ;; tree walk's coarse filter - and the exact `start ==
             ;; charpos' / `end == charpos' test comes after; an overlay
             ;; *ending* here is in `[position - 1, position)' and one
             ;; *starting* here is in `[position, position + 1)', so both
             ;; are wanted
             (let loop ((ovs (overlays-in (- position 1) (+ position 1)))
                        (acc '()))
               (cond
                ((null? ovs) (reverse acc))
                (else
                 (let* ((ov (car ovs))
                        (start (overlay-start ov))
                        (end (overlay-end ov))
                        (own-invisible
                         (text-prop-means-invisible
                          (overlay-get ov 'invisible) here))
                        (reached? (or (= position-invisible 0)
                                      (not (= own-invisible 0))))
                        (before (and reached?
                                     (overlay-applies-to-window? ov)
                                     (= start position)
                                     (overlay-get ov 'before-string)))
                        (after (and reached?
                                    (overlay-applies-to-window? ov)
                                    (= end position)
                                    (overlay-get ov 'after-string))))
                   (loop (cdr ovs)
                         (append (reverse
                                  (append
                                   (if (and (string? after) (< 0 (string-length after)))
                                       (list (list ov after #t)) '())
                                   (if (and (string? before) (< 0 (string-length before)))
                                       (list (list ov before #f)) '())))
                                 acc))))))))
        (let ((sorted (sort entries
                            (lambda (a b)
                              ;; the C's comparison, in the C's sense of
                              ;; "less": #t when A comes before B
                              (cond ((not (eq? (caddr a) (caddr b)))
                                     (if (eq? (car a) (car b))
                                         (caddr a)     ; same overlay: tail last
                                         (not (caddr a)))) ; tail before head
                                    ((not (= (overlay-priority (car a))
                                             (overlay-priority (car b))))
                                     (if (caddr a)
                                         (> (overlay-priority (car a))
                                            (overlay-priority (car b)))
                                         (< (overlay-priority (car a))
                                            (overlay-priority (car b)))))
                                    (else #f))))))
          ;; each entry keeps its overlay as well as its string, which
          ;; is the C's `string_overlays[]': the string is drawn in the
          ;; *overlay's* face, so the two cannot be separated
          (cons (map (lambda (e) (cons (car e) (cadr e)))
                     (filter (lambda (e) (not (caddr e))) sorted))
                (map (lambda (e) (cons (car e) (cadr e)))
                     (filter (lambda (e) (caddr e)) sorted))))))

    ;; `draw-match' and `highlight-matches' used to be here: the renderer
    ;; searched each drawn row for the pattern and painted what it found.
    ;; Both are gone with `*search-highlight*'. The matches are isearch's
    ;; overlays now and arrive through the ordinary face machinery, which
    ;; is also what fixed the row-by-row search's two blind spots - a
    ;; match spanning a line break, and a font-locked word losing its
    ;; colour inside a match.

    ;;----------------------------------------------------------------
    ;; The cursor's type
    ;;
    ;; How the cursor is drawn is a *type*, not a fixed box: Emacs's
    ;; `cursor-type' names a filled box, a hollow box, a bar, a
    ;; horizontal bar, or nothing at all, and the same variable decides
    ;; it per buffer. `phys-cursor-width` below answers how WIDE the
    ;; cursor is - the glyph's own advance, as `draw_phys_cursor_glyph`
    ;; leaves `w->phys_cursor_width` - and these two answer *what* it is.
    ;;------------------------------------------------------------------

    (define (get-specified-cursor-type arg width)
      ;; GNU Emacs's `get_specified_cursor_type': the cursor a
      ;; `cursor-type' value names, as `(TYPE . WIDTH)'. WIDTH is what the
      ;; caller already has - Emacs's C takes it by pointer and only
      ;; overwrites it for the values that name one.
      ;;
      ;; The order of the C is worth keeping, because one of its cases is
      ;; surprising: for `(CAR . CDR)' it sets the *width* from CDR
      ;; before it looks at CAR, so `(hollow . 5)' comes out a hollow box
      ;; five wide - CDR is read even though `hollow' names no width.
      ;; That is Emacs's behaviour, not a transcription slip.
      ;;--------------------------------------------------------------
      (cond
       ((not arg) (cons 'no-cursor width))
       ((eq? arg 'box) (cons 'filled-box-cursor width))
       ((eq? arg 'hollow) (cons 'hollow-box-cursor width))
       ;; a bar's default width is 2, in the C, and is not the frame's
       ((eq? arg 'bar) (cons 'bar-cursor 2))
       ((eq? arg 'hbar) (cons 'hbar-cursor 2))
       ((and (pair? arg)
             (exact-integer? (cdr arg))
             (<= 0 (cdr arg)))
        (cons (cond ((eq? (car arg) 'box) 'filled-box-cursor)
                    ((eq? (car arg) 'bar) 'bar-cursor)
                    ((eq? (car arg) 'hbar) 'hbar-cursor)
                    (else 'hollow-box-cursor))
              (cdr arg)))
       ;; "Treat anything unknown as a hollow box cursor. It was bad to
       ;; signal an error; people have trouble fixing .Xdefaults with
       ;; Emacs, when it has something bad in it." - xdisp.c
       (else (cons 'hollow-box-cursor width))))

    (define (get-window-cursor-type window)
      ;; GNU Emacs's `get_window_cursor_type': what cursor to draw in
      ;; WINDOW, as `(TYPE WIDTH ACTIVE?)'.
      ;;
      ;; This is the rule that makes a window that is not selected show a
      ;; *hollow* cursor rather than a filled one, and a buffer whose
      ;; `cursor-type' is nil show none at all.
      ;;
      ;; Two things the C has are left out, and named rather than
      ;; silently dropped: a *window* may carry its own `cursor-type'
      ;; parameter (`w->cursor_type', which this tree has no window
      ;; parameters for), and a glyph that is an image or a widget gets a
      ;; hollow box instead (`xwidget' and `image' glyph types, which
      ;; this renderer does not have).
      ;;--------------------------------------------------------------
      (let* ((buffer (window-buffer window))
             ;; **The window's own frame.** The C's first line is
             ;; `f = XFRAME (w->frame)' and its test is against *that*
             ;; frame's selected window (`xdisp.c:34847'):
             ;;
             ;;   else if (w != XWINDOW (f->selected_window)
             ;;            || f != FRAME_DISPLAY_INFO (f)->highlight_frame)
             (frame (window-frame window))
             (selected (and frame (frame-selected-window frame)))
             ;; Emacs: "Detect a nonselected window or nonselected
             ;; frame" - a frame that is not the display's highlight
             ;; frame is treated as a non-selected one, so its cursor is
             ;; a hollow box rather than a filled one.
             ;;
             ;; `*frame-focus*' is this tree's stand-in for
             ;; `highlight_frame', and it is a flag where the C has a
             ;; frame - so "the window's frame is the highlight frame" is
             ;; that flag *and* the frame being the selected one. With a
             ;; single frame this is exactly `(*frame-focus*)', which is
             ;; what the test used to read.
             (highlighted? (and (*frame-focus*)
                                (eq? frame (*current-frame*))))
             (non-selected (or (not (eq? window selected))
                               (not highlighted?)))
             (active? (not non-selected))
             (wanted (buffer-cursor-type buffer))
             (frame-cursor (*frame-cursor-type*))
             (specified
              (cond
               ;; Never display a cursor in a window whose buffer asks
               ;; for none.
               ((not wanted) (cons 'no-cursor 1))
               ;; `t' means "the cursor specified for the frame"
               ((eq? wanted #t) frame-cursor)
               (else (get-specified-cursor-type wanted 1)))))
        (let ((shown
               (if non-selected
                   (let ((alt (buffer-cursor-in-non-selected-windows buffer)))
                     (cond
                      ;; a value of its own is a cursor type of its own
                      ((not (eq? alt #t)) (get-specified-cursor-type alt 1))
                      ;; `t' means the usual cursor *modified*: a filled
                      ;; box becomes hollow, and a bar one pixel narrower
                      (else
                       (cons (if (eq? (car specified) 'filled-box-cursor)
                                 'hollow-box-cursor
                                 (car specified))
                             (if (and (eq? (car specified) 'bar-cursor)
                                      (> (cdr specified) 1))
                                 (- (cdr specified) 1)
                                 (cdr specified))))))
                   ;; "Use normal cursor if not blinked off."
                   (if (window-cursor-off? window)
                       (cons 'no-cursor (cdr specified))
                       specified))))
          ;; the C's `active_cursor' out-parameter, which says whether the
          ;; frame the window is on has the focus; no backend consults it
          ;; yet (`x_draw_window_cursor' takes it and never reads it)
          (list (car shown) (cdr shown) active?))))

    (define (phys-cursor-hpos row x)
      ;; GNU Emacs's `w->phys_cursor.hpos`: *which glyph* of ROW the
      ;; cursor sits on. Emacs records it as the display iterator laid the
      ;; row out; here the row carries each glyph's pixel advance, so the
      ;; glyph is the one whose span contains pixel X - the same walk
      ;; `%buffer-posn-from-pixels` makes for a click.
      ;;
      ;; **The index, not the pixel.** This used to be `(- column
      ;; glyph-row-x)`, which is a pixel offset; on a frame whose cells
      ;; are more than one pixel wide it almost always named a glyph past
      ;; the row's end and answered the default space, so a filled cursor
      ;; never showed the character under it on Gtk.
      ;;--------------------------------------------------------------
      (let* ((x0 (and row (glyph-row-x row)))
             (n (and row (glyph-row-used row))))
        (cond
         ((not (and row (> n 0))) 0)
         (else
          (let ((local (- x x0)))
            (if (< local 0)
                0
                (let loop ((i 0) (cum 0))
                  (cond
                   ((>= i n) (- n 1))
                   ((< local (+ cum (glyph-pixel-width
                                     (vector-ref (glyph-row-glyphs row) i))))
                    i)
                   (else
                    (loop (+ i 1)
                          (+ cum (glyph-pixel-width
                                  (vector-ref (glyph-row-glyphs row) i)))))))))))))

    (define (phys-cursor-glyph row hpos)
      ;; GNU Emacs's `get_phys_cursor_glyph` (`xdisp.c:37894`): the glyph
      ;; of the *row* the cursor sits on, at HPOS, as `(TEXT . TOKEN)`.
      ;;
      ;; **The row's glyph, not the buffer character's.** `display_line`
      ;; gives every line a space glyph where its newline is
      ;; (`append_space_for_newline`), carrying the newline's face, and
      ;; the cursor at the end of a line sits on that glyph -
      ;; `draw_phys_cursor_glyph` draws the row's glyph at the cursor's
      ;; hpos, so erasing the cursor redraws it with its own face. A
      ;; blank line inside the region therefore keeps its region colour
      ;; under the cursor. Taking the buffer's character instead (a
      ;; newline, whose displayed glyph is none) answered the default
      ;; face and wiped that cell.
      ;;--------------------------------------------------------------
      (let ((n (and row (glyph-row-used row))))
        (cond
         ((not (and row (> n 0)))
          ;; A row with no glyphs has nothing under the cursor to draw
          ;; back; the space beyond the text is what Emacs shows.
          (cons " " (face->attribute 'default)))
         ((or (< hpos 0) (>= hpos n))
          ;; `append_space_for_newline` gives a text row a space past its
          ;; last character, so this is the cell beyond the text - or the
          ;; one an hscrolled row gave up to the left truncation glyph -
          ;; and the default face is what fills it.
          (cons " " (face->attribute 'default)))
         (else
          (let ((g (vector-ref (glyph-row-glyphs row) hpos)))
            (cons (%glyph-char g) (glyph-face-id g)))))))

    (define (phys-cursor-width row hpos)
      ;; GNU Emacs's `w->phys_cursor_width` as `draw_phys_cursor_glyph`
      ;; computes it (`xdisp.c:35132`): the *glyph's* own advance, which
      ;; is what `draw_glyphs` returns less the cursor's x - "the glyph
      ;; under the cursor", so a wide character's cursor covers it whole
      ;; and a scaled face's cursor is the scaled glyph's width. The old
      ;; `cursor-cells` answered a frame-cell count instead, which is why
      ;; the cursor stayed frame-sized while the text scaled.
      ;;
      ;; No glyph (a row not built, or the cell past an hscrolled row's
      ;; end): the default face's space advance, which is what Emacs's
      ;; appended newline space measures.
      ;;--------------------------------------------------------------
      (let ((n (and row (glyph-row-used row))))
        (if (and row (> n 0) (>= hpos 0) (< hpos n))
            (max 1 (glyph-pixel-width (vector-ref (glyph-row-glyphs row) hpos)))
            (let ((display (current-display)))
              (if display
                  (max 1 (face-text-width display (default-face-attrs) " "))
                  1)))))

    (define (window-pixel-y window row)
      ;; The pixel y, within WINDOW's text area, at which screen row ROW
      ;; is drawn - the sum of the heights of the rows above it.
      ;;
      ;; Emacs reads this off its glyph matrix: every row there carries
      ;; `row->y`, written as the display iterator laid it out, and the
      ;; cursor's `w->cursor.y` is one of those. This tree lays the rows
      ;; out on demand instead, so the same sum is walked for - which is
      ;; what `move_it_vertically_backward` does in the C when it has to
      ;; re-derive a position rather than read a row.
      ;;--------------------------------------------------------------
      (let ((ed (window-buffer window)))
        (let loop ((r 0) (y 0) (line-start (window-start window)))
          (if (or (>= r row) (not line-start))
              y
              (let* ((texts (line-display-texts ed line-start))
                     (slices (%window-line-slices window texts line-start))
                     (want (min (- row r) (length slices))))
                (let inner ((rest slices) (n 0) (yy y))
                  (if (or (null? rest) (>= n want))
                      (let ((next (line-next-start ed line-start)))
                        (if next
                            (loop (+ r (length slices)) yy next)
                            yy))
                      (let* ((slice (car rest))
                             (m (row-metrics ed (+ line-start (car slice))
                                             (- (cdr slice) (car slice))
                                             (null? (cdr rest)))))
                        (inner (cdr rest) (+ n 1) (+ yy (cdr m)))))))))))

    (define (window-to-frame-pixel-y window y)
      ;; A pixel Y inside WINDOW's text area, as a frame pixel Y: GNU
      ;; Emacs's macro of the same name (`window.h:1078'),
      ;;
      ;;     #define WINDOW_TO_FRAME_PIXEL_Y(W, Y)  ((Y) + WINDOW_TOP_EDGE_Y (W))
      ;;
      ;; `WINDOW_TOP_EDGE_Y' is `WINDOW_TOP_PIXEL_EDGE', the frame y at
      ;; which the window starts, which here is its top row converted to
      ;; pixels. Everything the redisplay hands a display is in *frame*
      ;; pixels - `write-glyphs!` and `draw-window-cursor!` both draw into
      ;; the frame's one surface - so a window-relative y must cross this
      ;; before it is drawn. Without it every window below the first drew
      ;; its text over the top of the one above: a split window's lower
      ;; half painted at y 0, on top of the upper half's first rows.
      ;;--------------------------------------------------------------
      (+ y (window-box-top window)))

    (define (window-line-height . rest)
      ;; GNU Emacs's `window-line-height` (`window.c:2048`): "Return
      ;; height in pixels of text line LINE in window WINDOW." The
      ;; matrix is this library's, so the function is here; `window.c`
      ;; is `frame.scm`'s otherwise (a named placement departure).
      ;;
      ;; LINE nil means the cursor's line; `mode-line` and `tab-line`
      ;; answer their own row; a negative number counts from the end of
      ;; the window. The answer is (HEIGHT VPOS YPOS OFFBOT), and nil
      ;; when the display is not up to date.
      ;;--------------------------------------------------------------
      (let* ((line (if (pair? rest) (car rest) #f))
             (window (or (and (pair? rest) (pair? (cdr rest)) (cadr rest))
                         (selected-window))))
        (if (or noninteractive (not (window-live-p window)))
            #f
            (let* ((matrix (window-current-matrix window))
                   (nrows (and matrix (glyph-matrix-height matrix))))
              (if (or (not matrix) (not (window-matrix-valid? window)))
                  #f
                  (let* ((rows (glyph-matrix-rows matrix))
                         (max-y (window-box-height window))
                         (cell-h (frame-char-height (window-frame window)))
                         ;; Row Y's are frame coordinates; the C's are
                         ;; relative to the first text row, so the box's
                         ;; top is subtracted here.
                         (box-top (window-box-top window))
                         (row-y (lambda (row)
                                  (- (glyph-row-y row) box-top)))
                         (row-at (lambda (i)
                                   (and (>= i 0) (< i nrows)
                                        (glyph-matrix-row-ref matrix i))))
                         (found (lambda (i)
                                  (let* ((row (row-at i))
                                         (y (row-y row))
                                         (h (glyph-row-height row))
                                         (crop (max 0 (- (+ y h) max-y))))
                                    (list (- (+ h (min 0 y)) crop) i y crop)))))
                    (cond
                     ((not line)
                      (let ((pos (cursor-screen-position window)))
                        (if (not pos)
                            #f
                            (let* ((i (- (car pos) (window-body-top window)))
                                   (row (row-at i)))
                              (if (and row (glyph-row-enabled? row))
                                  (found i)
                                  #f)))))
                     ((eq? line 'tab-line)
                      (if (positive? (window-tab-line-height window))
                          (list cell-h 0 0 0)
                          #f))
                     ;; No header line is carried; `window_wants_header_line`
                     ;; is false everywhere here.
                     ((eq? line 'header-line) #f)
                     ((eq? line 'mode-line)
                      (if (window-wants-mode-line window)
                          (list cell-h 0
                                (+ (* (window-tab-line-height window) cell-h)
                                   max-y)
                                0)
                          #f))
                     ((integer? line)
                      ;; Walk the text rows whose bottoms are on screen,
                      ;; then count back from the bottom for a negative
                      ;; LINE, as the C does.
                      (let loop ((i 0) (n line))
                        (let ((row (row-at i)))
                          (if (and (or (< n 0) (< i n))
                                   row
                                   (glyph-row-enabled? row)
                                   (< (+ (row-y row)
                                         (glyph-row-height row))
                                      max-y))
                              (loop (+ i 1) n)
                              (let ((n (+ n 1)))
                                (cond
                                 ((or (not row) (not (glyph-row-enabled? row)))
                                  #f)
                                 ((< n 0)
                                  (let ((j (+ i n)))
                                    (if (< j 0)
                                        #f
                                        (let ((r (row-at j)))
                                          (if (and r (glyph-row-enabled? r))
                                              (found j)
                                              #f)))))
                                 (else (found i))))))))
                     (else #f))))))))

    (define (rows-above-in-window window line-start)
      ;; How many rows of WINDOW are above the line beginning at
      ;; LINE-START, answered from the glyph matrix instead of the buffer -
      ;; `rows-above`'s question, asked the way GNU Emacs asks it.
      ;;
      ;; **This is `try_cursor_movement`'s walk.** Emacs finds the row the
      ;; cursor is on by stepping through `w->current_matrix` and comparing
      ;; each row's `start` (`xdisp.c:19961`, `MATRIX_ROW_START_CHARPOS`),
      ;; and the matrix is exactly why that is cheap: a row *carries* the
      ;; position it was laid out from, so finding one costs a comparison
      ;; and not the layout of every line above it. `rows-above` lays out
      ;; each of those lines (`line-display-texts`, `line-texts-rows`) to
      ;; learn what the matrix already says - measured on a window of long
      ;; wrapped lines, 1.3 ms of a 2.8 ms keystroke.
      ;;
      ;; `#f` when the matrix cannot answer: it is not what the screen
      ;; holds (the window was not drawn this redisplay and something has
      ;; changed), or the line is not among its rows. The caller then falls
      ;; back to counting lines, which is always right and only slower.
      ;;------------------------------------------------------------------
      (and (window-matrix-valid? window)
           (let ((current (window-current-matrix window)))
             (and current
                  (let ((rows (glyph-matrix-rows current)))
                    (let loop ((i 0))
                      (cond ((>= i (vector-length rows)) #f)
                            ((not (vector-ref rows i)) #f)
                            ((= (glyph-row-start (vector-ref rows i)) line-start)
                             i)
                            ((> (glyph-row-start (vector-ref rows i)) line-start)
                             #f)
                            (else (loop (+ i 1))))))))))

    (define (window-layout-start window line-start)
      ;; Where WINDOW's layout of the line beginning at LINE-START
      ;; begins: the line's own beginning, unless the window begins
      ;; part-way into that line - a start inside a wrapped line, which
      ;; the recentring walk (`recenter-window-on-cursor!`) produces and
      ;; `%window-start-set!` records with `start_at_line_beg` nil - in
      ;; which case it is the window's start. Emacs's `start_display`
      ;; (`xdisp.c:3864`) makes the same distinction: a window start
      ;; that is not a line beginning lays the line out from that
      ;; position, and the first row carries the continuation width.
      ;;
      ;; The character before the start must be the line's newline for a
      ;; *previous* line to be the cursor's: LINE-START is the cursor's
      ;; own line, so any start greater than it is inside that same line.
      ;;--------------------------------------------------------------
      (let ((start (window-start window)))
        (if (< line-start start) start line-start)))

    (define (cursor-row-position window ed pt)
      ;; The cursor's screen position from the window's current glyph
      ;; matrix, or #f when the matrix cannot answer for this point.
      ;;
      ;; GNU Emacs's `set_cursor_from_row` (`xdisp.c:18634`) takes the
      ;; cursor's row and x from the built glyphs rather than laying the
      ;; line out again. This renderer's rows are one glyph per buffer
      ;; column (`line-slice-glyphs`), so the glyph index of PT in its
      ;; row is `PT - row->start` and the x is the sum of the preceding
      ;; glyphs' advances - the same numbers the row was drawn with.
      ;; Rows that carry overlay strings (`glyph-row-has-overlay-strings?`)
      ;; insert glyphs that are not buffer columns, and truncated or
      ;; hscrolled rows give up cells at the edges; those return #f so
      ;; `cursor-screen-position` falls back to the layout walk.
      ;;--------------------------------------------------------------
      (let ((current (window-current-matrix window)))
        (and current
             (zero? (%window-hscroll window))
             (let ((n (glyph-matrix-height current))
                   (box-left (window-box-left window))
                   (width (window-box-width window))
                   (unit (car (display-cell-size (current-display)))))
               (let ((limit (max 0 (- width unit))))
                 (let loop ((i 0))
                   (if (>= i n)
                       #f
                       (let ((row (glyph-matrix-row-ref current i)))
                         (cond
                          ((not (and row
                                     (glyph-row-enabled? row)
                                     (glyph-row-displays-text? row)))
                           (loop (+ i 1)))
                          ((and (<= (glyph-row-start row) pt)
                                (or (< pt (glyph-row-end row))
                                    (and (= pt (glyph-row-end row))
                                         (not (glyph-row-continued? row)))))
                           (and (not (glyph-row-has-overlay-strings? row))
                                (not (glyph-row-truncated-on-right? row))
                                (not (glyph-row-truncated-on-left? row))
                                (= (glyph-row-x row) box-left)
                                (let* ((offset (- pt (glyph-row-start row)))
                                       (used (glyph-row-used row))
                                       (glyphs (glyph-row-glyphs row)))
                                  (and (>= offset 0) (< offset used)
                                       (let sum ((k 0) (x 0))
                                         (if (>= k offset)
                                             (cons (+ i (window-body-top window))
                                                   (+ box-left
                                                      (max 0 (min x limit))))
                                             (let ((g (vector-ref glyphs k)))
                                               (sum (+ k 1)
                                                    (+ x (if (glyph? g)
                                                             (glyph-pixel-width g)
                                                             0))))))))))
                          ((> (glyph-row-start row) pt) #f)
                          (else (loop (+ i 1))))))))))))

    (define (cursor-screen-position window)
      ;; Where on the screen WINDOW's point belongs, as a pair, or #f
      ;; when it is scrolled out of view. In frame coordinates: the
      ;; window's own rows start below its top.
      ;;
      ;; It is the *window's* point that is placed, and only the
      ;; selected window shows a cursor - a terminal has one cursor, as
      ;; GNU Emacs draws only the selected window's. "The window's point"
      ;; is `window-point' and not the buffer's cursor: a window that is
      ;; not the selected one holds its own, and placing the cursor by
      ;; the buffer's put a second frame's cursor wherever the first
      ;; frame's point was.
      ;;
      ;; Point is always on a line the buffer really has - the engine
      ;; reports the end of a buffer whose last line has no break after
      ;; it as the end of that line, not as an empty line past it (see
      ;; `TEXT-EDITOR-INDEX-LINE-OFFSET'), which is where GNU Emacs puts
      ;; `point-max' too. A line break at the end of the buffer *does*
      ;; start an empty line, and that line gets a row of its own.
      ;;--------------------------------------------------------------
      (if (< (window-point window) (window-start window))
          ;; Point above the window's start is off screen. `scroll-bar-drag-1`
          ;; saves the excursion - as Emacs's does - so dragging the scroll
          ;; bar leaves point where it was while the window moves past it;
          ;; there is no cursor row to place, and the `column` below would be
          ;; negative and index `offsets` out of range.
          #f
          (or (cursor-row-position window (window-buffer window)
                                   (window-point window))
              (let* ((ed (window-buffer window))
             (pt (window-point window))
             (line-start (text-editor-get-start-of-line ed pt))
             ;; **The window may begin part-way into this line.** Its
             ;; start is then a screen-row start inside the line, and
             ;; what the cursor is placed against is the fragment laid
             ;; out from that start - the same fragment the row walk in
             ;; `display-window!` builds. Laying the whole line out and
             ;; counting rows from the line's own beginning would add
             ;; the rows that are scrolled above the window.
             (layout-start (window-layout-start window line-start))
             (column (- pt layout-start))
             (texts (line-display-texts ed layout-start))
             (rows (window-line-slices-at window layout-start))
             (width (window-box-width window))
             (vheight (window-body-height window))
             ;; The cursor's own row is not its line's row: a wrapped
             ;; line is several rows tall, so the rows above the cursor's
             ;; line have to be counted too - and within its line, the
             ;; rows before the one the cursor's column falls on. The
             ;; count above comes from the glyph matrix when it can answer
             ;; (see `rows-above-in-window`), which is what makes moving
             ;; point cost a cursor rather than a window. A fragment's
             ;; rows have nothing above them.
             ;; `%row-of-position`'s rule over the slices already in hand:
             ;; a column at or past the end of the text is on its last
             ;; row (a cursor on the newline).
             (k (let loop ((rest rows) (n 0))
                  (cond ((null? rest) (max 0 (- n 1)))
                        ((< column (cdr (car rest))) n)
                        (else (loop (cdr rest) (+ n 1))))))
             (screen-row (+ (if (= layout-start line-start)
                                (or (rows-above-in-window window line-start)
                                    (rows-above window line-start))
                                0)
                            k))
             ;; The column within its *row*: a continuation row starts at
             ;; screen column zero, so the cursor's display column is
             ;; measured from where its row begins, not the line.
             (row-start (car (list-ref rows k)))
             (unit (car (display-cell-size (current-display))))
             ;; **The cursor's x is pixels** (`w->cursor.x`), measured
             ;; with the same per-face advances the row was laid out
             ;; with: the line's offsets in display units, less the row's
             ;; own start, and - on an hscrolled line - the hscroll.
             (column-units
              (%call-with-line-measure
               window ed layout-start texts
               (lambda ()
                 (let* ((len (vector-length texts))
                        (offsets (list->vector
                                  (line-texts-offsets texts 0 len)))
                        (col-units (vector-ref offsets (min column len)))
                        (row-units (vector-ref offsets (min row-start len)))
                        (limit (max 0 (- width unit))))
                   (if (window-wraps? window)
                       (min (- col-units row-units) limit)
                       (max 0 (min (- col-units
                                      (* (%window-hscroll window) unit))
                                   limit))))))))
        ;; **`if' and not `when'.** A `when' whose test fails answers the
        ;; *unspecified* value, which is true in Scheme - so the caller's
        ;; `(when at ...)' drew a cursor at `(car #<unspecified>)' and
        ;; died. Measured: two frames, point 300 in the selected one, and
        ;; the other frame's cursor placement raised "Wrong type argument
        ;; in position 1 (expecting pair)". The docstring above has
        ;; always said `#f' here.
        (if (and (>= screen-row 0) (< screen-row vheight))
          (cons (+ screen-row (window-body-top window))
                (+ (window-box-left window) column-units))
          #f)))))

    (define (window-end window)
      ;; GNU Emacs's `window-end': "Return the end position of the text
      ;; visible in WINDOW." Emacs answers from `w->window_end_pos',
      ;; recorded as it drew; here the rows are laid out from the top line
      ;; by the same walk `render-window-rows!' makes.
      ;;
      ;; It is the end of the last *row* that fits, which is not the same
      ;; as the end of the last line: a line whose remaining rows fall off
      ;; the bottom ends the window part way through, and the answer is
      ;; where that row ends. A caller bounding a search is asking exactly
      ;; this - "is this match on the screen?" - so a whole-line answer
      ;; would reach below the window.
      ;;--------------------------------------------------------------
      ;;
      ;; When the window has been drawn and nothing has changed since,
      ;; the answer is already recorded - `w->window_end_pos' as a
      ;; distance from the end of the buffer, and the screen row it is
      ;; on. That is the whole point of those two fields: Emacs does not
      ;; find the end by walking the rows, it writes it down as it draws.
      ;; The walk below is for a window that has not been drawn yet.
      ;;--------------------------------------------------------------
      (let ((ed (window-buffer window))
            (vheight (window-body-height window)))
        (if (%window-end-valid? window)
            (- (buffer-z ed) (%window-end-pos window))
            (let loop ((pos (window-start window)) (row 0))
              (if (>= row vheight)
                  pos
                  ;; the walk carries POS, the line's own buffer position,
                  ;; so each line it crosses costs that line and not its
                  ;; distance from the beginning of the buffer
                  (let* ((texts (buffer-line-texts-at window pos))
                         (slices (%window-line-slices window texts pos))
                         (fits (- vheight row)))
                    (if (>= fits (length slices))
                        (let ((next (line-next-start ed pos)))
                          (if next
                              (loop next (+ row (length slices)))
                              ;; the buffer's last line: it starts no
                              ;; other, so that is where the text ends
                              (text-editor-get-end-of-line ed pos)))
                        ;; the line is cut off by the bottom of the
                        ;; window: the last row that fits ends it
                        (+ pos (cdr (list-ref slices (- fits 1)))))))))))

    (define (%last-visible-row-position window start tab-y last-visible-y)
      ;; GNU Emacs's POS t for `pos-visible-in-window-p`: "the first
      ;; position displayed on the last visible screen line in WINDOW, or
      ;; the end-of-buffer position, whichever comes first."
      ;;
      ;; The walk is this renderer's own, a row at a time from the
      ;; window's start, accumulating the heights the rows are drawn at.
      ;; The answer is the first position of the last row whose top is
      ;; above the text area's bottom - or ZV, when the buffer ends
      ;; before the window does, because then the end of the text is on
      ;; that last row. Measured on Emacs 31.1 in a window with 16 text
      ;; rows: a 100-line buffer answers the start of row 15, and a
      ;; five-line buffer answers `point-max'.
      ;;--------------------------------------------------------------
      (let ((ed (window-buffer window)))
        (let loop ((line-start start) (y tab-y) (last #f))
          (if (not line-start)
              (buffer-z ed)
              (let* ((texts (line-display-texts ed line-start))
                     (slices (%window-line-slices window texts line-start)))
                (if (null? slices)
                    (buffer-z ed)
                    (let inner ((rest slices) (row-y y) (row-start line-start)
                                (last last))
                      (cond
                       ((null? rest)
                        (let ((next (line-next-start ed line-start)))
                          (if next
                              (loop next row-y last)
                              (buffer-z ed))))
                       ((>= row-y last-visible-y)
                        (or last (buffer-beg ed)))
                       (else
                        (let* ((slice (car rest))
                               (metrics (row-metrics
                                         ed (+ line-start (car slice))
                                         (- (cdr slice) (car slice))
                                         (null? (cdr rest)))))
                          (inner (cdr rest)
                                 (+ row-y (cdr metrics))
                                 (if (null? (cdr rest))
                                     #f
                                     (+ line-start (car (cadr rest))))
                                 row-start)))))))))))

    (define (%pos-visible-geometry window pos cw ch tab-y window-top-y)
      ;; X, Y and the row's geometry for POS in WINDOW - the numbers
      ;; `pos_visible_p` (`xdisp.c:1693`) computes and
      ;; `pos-visible-in-window-p` returns, as
      ;; `(X Y TOP-Y BOTTOM-Y ROW-ASCENT SCREEN-ROW)`.
      ;;
      ;; **The matrix answers when it can.** A drawn row carries the y it
      ;; was laid out at and its own height (`w->current_matrix`), which
      ;; is what Emacs reads; `window-pixel-y` lays the rows above out
      ;; again to reach the same numbers when the matrix is not current.
      ;;
      ;; The row's own metrics are needed either way: a row is as tall
      ;; as its tallest face (`compute_line_metrics`), which is what
      ;; `row-metrics` answers, and `text-scale-mode` is what makes that
      ;; differ from the frame's character height. X is the glyph's
      ;; display column within its *row* (a continuation row starts at
      ;; column zero) times the frame's character width; a hscrolled
      ;; window subtracts its scroll from the display column, which is
      ;; what `pos_visible_p` does at the end. The y of the glyph itself
      ;; is the row's top plus the row's ascent less the glyph's own -
      ;; zero when the row has one face.
      ;;
      ;; **Not carried**: line-number glyphs (`display-line-numbers` is
      ;; not ported), display vectors, and bidi reordering, so a
      ;; position inside a `display` property that is several glyphs
      ;; long is measured at the text's own column rather than at the
      ;; vector's last glyph. Named in DEPARTURES.md.
      ;;--------------------------------------------------------------
      (let* ((ed (window-buffer window))
             (line-start (text-editor-get-start-of-line ed pos))
             ;; a window start inside this line - see the same binding in
             ;; `cursor-screen-position`
             (layout-start (window-layout-start window line-start))
             (column (- pos layout-start))
             (texts (line-display-texts ed layout-start))
             (slices (%window-line-slices window texts layout-start)))
        (if (null? slices)
            #f
            (let* ((k (%row-of-position window layout-start column))
                   (slice (and (< k (length slices))
                               (list-ref slices k))))
              (if (not slice)
                  #f
                  (let* ((from (car slice))
                         (to (cdr slice))
                         (metrics (row-metrics ed (+ layout-start from)
                                               (- to from)
                                               (= k (- (length slices) 1))))
                         (base-row (rows-above-in-window window line-start))
                         (screen-row (+ (or base-row
                                            (rows-above window line-start))
                                        k))
                         ;; **The matrix gives the pixel position.** A
                         ;; glyph row carries the y it was laid out at and
                         ;; its own height; the old walk multiplied a row
                         ;; index by the frame's line height, which is a
                         ;; different number once a face has scaled the
                         ;; row or the allocation has a partial row.
                         (coords (%window-position-pixel-coords window pos))
                         (row (and coords
                                   (%window-row-at-pixel-y window (car coords))))
                         (top-y (if coords
                                    (- (car coords)
                                       (window-pixel-top window))
                                    (+ tab-y
                                       (window-pixel-y window screen-row))))
                         (row-height (if row
                                         (glyph-row-height row)
                                         (cdr metrics)))
                         (row-ascent (if row
                                         (glyph-row-ascent row)
                                         (car metrics)))
                         (bottom-y (+ top-y row-height))
                         (h (%window-hscroll window))
                         (x (if coords
                                (- (cdr coords)
                                   (window-box-left window))
                                (if (> h 0)
                                    (* (- (list-ref
                                           (line-texts-offsets
                                            texts 0 (vector-length texts))
                                           column)
                                          h)
                                       cw)
                                    (let ((offsets (line-texts-offsets
                                                    texts from to)))
                                      (* (list-ref offsets
                                                   (max 0 (min (- column from)
                                                               (- to from))))
                                         cw)))))
                         (char-ascent
                          (if (and (>= column from) (< column to)
                                   (< pos (buffer-z ed)))
                              (car (face-metrics
                                    (frame-output (window-frame window))
                                    (attrs-at-buffer-position ed pos)))
                              row-ascent))
                         (y (max (+ top-y (max 0 (- row-ascent char-ascent)))
                                 window-top-y)))
                    (list x y top-y bottom-y row-ascent screen-row)))))))

    (define (%pos-visible-answer window pos cw ch tab-y window-top-y
                                 last-visible-y partially)
      ;; The answer `Fpos_visible_in_window_p` builds (`window.c:2046`):
      ;; nil for a position out of view, `t` for a fully visible one
      ;; without PARTIALLY, and otherwise the coordinates - two elements
      ;; when the character is fully visible, six when its row is cut off
      ;; at the top or bottom, which is the case
      ;; `show-paren-context-when-offscreen` asks about.
      ;;--------------------------------------------------------------
      (let ((geometry (%pos-visible-geometry window pos cw ch tab-y
                                             window-top-y)))
        (and geometry
             (let* ((x (list-ref geometry 0))
                    (y (list-ref geometry 1))
                    (top-y (list-ref geometry 2))
                    (bottom-y (list-ref geometry 3))
                    (screen-row (list-ref geometry 5))
                    (rtop (max 0 (- window-top-y top-y)))
                    (rbot (max 0 (- bottom-y last-visible-y)))
                    (rowh (max 0 (- (min bottom-y last-visible-y)
                                    (max top-y window-top-y))))
                    (visible? (if (< top-y window-top-y)
                                  (> bottom-y window-top-y)
                                  (< top-y last-visible-y)))
                    (fully? (and (= rtop 0) (= rbot 0))))
               (cond ((not visible?) #f)
                     ((not partially) (and fully? #t))
                     (fully? (list x y))
                     (else (list x y rtop rbot rowh screen-row)))))))

    (define (pos-visible-in-window-p position . args)
      ;; GNU Emacs's `pos-visible-in-window-p` (`window.c:1977`): "Return
      ;; non-nil if position POS is currently on the frame in WINDOW."
      ;;
      ;; POS defaults to WINDOW's point and WINDOW to the selected one.
      ;; A position is visible when its *row* is - fully visible when
      ;; the row lies wholly inside the text area (`it.last_visible_y`,
      ;; the window's pixel height less its mode line), and with
      ;; PARTIALLY non-nil a row cut off at the bottom answers its
      ;; coordinates with the off-window heights as four more elements.
      ;; PARTIALLY nil answers nil for a row that is only partly visible,
      ;; as the C's `fully_p` test does (`window.c:2040`):
      ;;
      ;;     fully_p = !rtop && !rbot;
      ;;     if (!NILP (partially) || fully_p) in_window = Qt;
      ;;
      ;; **POS t is the position the docstring describes**: the first
      ;; position of the last visible screen line, or the end of the
      ;; buffer when it comes first, and its answer is that position's
      ;; visibility.
      ;;
      ;; **A position is visible although horizontally scrolled out**
      ;; (`pos_visible_p`'s final `*x -= hscroll * column_width` only
      ;; moves X; it does not test it) - POS 1 of a window scrolled ten
      ;; columns right answers `(-10 0)` in Emacs 31.1, measured.
      ;;
      ;; **No frame is Emacs's no-redisplay answer**: a batch run has a
      ;; frame but has never laid glyphs out, so its answer is nil.
      ;; This tree's headless processes (the suites) have no current
      ;; frame at all, and asking `(selected-window)' on `#f' was an
      ;; error before. `blink-matching-open' asks this from cc-mode's
      ;; electric commands, which run in exactly such a process, so the
      ;; nil answer is what Emacs gives and what callers can rely on.
      ;;
      ;; **The crossing row is laid out and clipped**, as Emacs does
      ;; it: `display-window!` builds the row whose top is above the
      ;; text area's bottom and whose bottom crosses it (`try_window`'s
      ;; loop), and `write-glyphs!`/`clear-end-of-line!` clip a text
      ;; row's ink to the window's text area. So the six-element answer
      ;; describes a sliver the screen really shows. The Gtk backend
      ;; draws every row one cell high today (per-face fonts are named
      ;; in DEPARTURES.md); a terminal's rows cannot cross.
      ;;--------------------------------------------------------------
      (let* ((window (if (and (pair? args) (car args))
                         (car args)
                         (and (*current-frame*) (selected-window))))
             (partially (and (pair? args) (pair? (cdr args)) (cadr args))))
        (and window
             (let* ((frame (window-frame window))
                    (ed (window-buffer window))
                    (cw (frame-char-width frame))
                    (ch (frame-char-height frame))
                    (tab-y (* (window-tab-line-height window) ch))
                    (window-top-y tab-y)
                    ;; `window_text_bottom_y`: the window's pixel height
                    ;; less its mode line. Measured on a 16-row window:
                    ;; rows 0..15 are inside, row 16 is not.
                    (last-visible-y (+ tab-y (window-box-height window)))
                    (start (window-start window))
                    (beg (buffer-beg ed))
                    (zv (buffer-z ed)))
               ;; A frame with no display has never laid a glyph out -
               ;; Emacs's `FRAME_INITIAL_P` answers nil before any of
               ;; this (`xdisp.c:1703`), which is the batch frame's
               ;; answer; a frame that a suite makes without a display
               ;; has the same nothing behind it.
               (and (frame-output frame)
                    (>= start beg)
                    (<= start zv)
                    (let ((pos (cond ((eq? position #t)
                                      (%last-visible-row-position
                                       window start tab-y last-visible-y))
                                     ((not position) (window-point window))
                                     ((markerp position)
                                      (marker-position position))
                                     ((integer? position) position)
                                     (else
                                      (error "Wrong type argument: integer-or-marker-p")))))
                      ;; `pos_visible_p` also resets a window start
                      ;; outside [BEGV, ZV] to BEGV, but the C's caller
                      ;; has already refused that window
                      ;; (`window.c:2011`), so a position below the
                      ;; start is simply not visible.
                      (and (integer? pos)
                           (>= pos start)
                           (<= pos zv)
                           (%pos-visible-answer window pos cw ch tab-y
                                                window-top-y last-visible-y
                                                partially))))))))

    (define (%row-pixel-x-of-position row position)
      ;; The pixel x, relative to ROW's left edge, at which POSITION is
      ;; drawn: the sum of the advances of the glyphs before it. The
      ;; glyphs are one per buffer column for text rows.
      ;;--------------------------------------------------------------
      (let* ((glyphs (glyph-row-glyphs row))
             (used (glyph-row-used row))
             (idx (min (- position (glyph-row-start row)) used)))
        (let loop ((j 0) (x 0))
          (if (>= j idx)
              x
              (loop (+ j 1)
                    (+ x (glyph-pixel-width (vector-ref glyphs j))))))))

    (define (%window-position-pixel-coords window position)
      ;; The frame pixel `(Y . X)` at which POSITION is drawn in WINDOW,
      ;; from the glyph matrix: the row containing it and the advances
      ;; before it. `pos_visible_in_window_p`'s answer (`xdisp.c:1703`),
      ;; and what `posn-at-point` hands `posn_at_x_y`.
      ;;--------------------------------------------------------------
      (let ((matrix (or (window-current-matrix window)
                        (window-desired-matrix window))))
        (and matrix
             (let ((rows (glyph-matrix-rows matrix)))
               (let loop ((i 0))
                 (if (>= i (vector-length rows))
                     #f
                     (let ((row (vector-ref rows i)))
                       (if (and row
                                (glyph-row-enabled? row)
                                (>= position (glyph-row-start row))
                                (<= position (glyph-row-end row)))
                           (cons (glyph-row-y row)
                                 (+ (glyph-row-x row)
                                    (%row-pixel-x-of-position row position)))
                           (loop (+ i 1))))))))))

    (define (posn-at-point position window)
      ;; GNU Emacs's `posn-at-point` (`keyboard.c:13594`): "Return
      ;; position information for buffer position POS in WINDOW. POS
      ;; defaults to point in WINDOW; WINDOW defaults to the selected
      ;; window. ... Return nil if POS is not visible in WINDOW."
      ;;
      ;; The C asks `pos_visible_in_window_p` for the glyph's pixel
      ;; coordinates and hands them to `posn_at_x_y`; this asks the row
      ;; walk the cursor is placed with for the position's *cell*
      ;; (screen row and column), and hands that to `posn-at-x-y` in
      ;; pixels - the same two steps, over the geometry this tree's
      ;; renderer actually laid out.
      ;;
      ;; **What is not carried, and what each would take.** Emacs's posn
      ;; has the OBJECT, POS, (COL . ROW), IMAGE and size fields; this
      ;; answers the four fields `posn-at-x-y` builds, whose AREA-OR-POS
      ;; is the buffer position, which is all any caller here reads. A
      ;; position inside a `display` string or an invisible run is
      ;; answered as the cell it is drawn on, not the string, because
      ;; the posn is rebuilt from the coordinates.
      ;;--------------------------------------------------------------
      (let* ((window (or window
                         (and (*current-frame*) (selected-window))))
             (ed (and window (window-buffer window)))
             (pos (or position (and window (window-point window)))))
        (and window
             ed
             ;; **No display, no cells to measure.** A headless test
             ;; (the help suites) has no display object and asks this
             ;; through `event-start`; there is no screen for the
             ;; position to be on, which is the nil answer.
             (current-display)
             (>= pos (buffer-beg ed))
             (<= pos (buffer-z ed))
             (let ((coords (%window-position-pixel-coords window pos)))
               (if coords
                   (posn-at-x-y (cdr coords) (car coords)
                                (window-frame window))
                   (let* ((line-start (text-editor-get-start-of-line ed pos))
                    (layout-start (window-layout-start window line-start))
                    (column (- pos layout-start))
                    (rows (window-line-slices-at window layout-start))
                    (k (%row-of-position window layout-start column))
                    (texts (line-display-texts ed layout-start))
                    (row-start (car (list-ref rows k)))
                    (width (window-box-width window))
                    (screen-row (+ (if (= layout-start line-start)
                                       (or (rows-above-in-window window line-start)
                                           (rows-above window line-start))
                                       0)
                                   k))
                    (vheight (window-body-height window)))
               (and (>= screen-row 0) (< screen-row vheight)
                    (let* ((unit (column-width (current-display)))
                           (display-col (current-line-display-column ed column))
                           (cell-col (if (window-wraps? window)
                                         (min (- display-col
                                                 (line-texts-column texts
                                                                    (or row-start 0)))
                                              (quotient (max 0 (- width unit)) unit))
                                         (max 0
                                              (min (- display-col
                                                      (%window-hscroll window))
                                                   (quotient (max 0 (- width unit))
                                                             unit)))))
                           (row (+ screen-row (window-body-top window)))
                           (d (current-display)))
                      (posn-at-x-y (+ (window-box-left window)
                                      (* cell-col unit))
                                   (* row (line-height d))
                                   (window-frame window))))))))))

    (define (event--posn-at-point)
      ;; GNU Emacs's `event--posn-at-point` (`subr.el:1894`): the posn
      ;; `event-start` and `event-end` answer for anything that is not a
      ;; mouse event - a keyboard key, whose event is an integer or a
      ;; symbol, and nil. "Use `window-point` for the case when the
      ;; current buffer is temporarily switched to some other buffer",
      ;; and fall back to a short position list when point is off
      ;; screen.
      ;;
      ;; **`subr.el`'s function, placed here** (a named departure):
      ;; `event-start` is `subr.scm`'s and this needs a window and
      ;; `posn-at-point`, both above that library, so the fallback
      ;; arrives through `*event--posn-at-point-function*`.
      ;;
      ;; Not carried: the minibuffer-window arm - this tree's echo area
      ;; is an ordinary window and `(selected-window)` is it while a
      ;; prompt is up - and the `(setf (nth 5 posn) pos)` correction for
      ;; a posn whose OBJECT is a display string, because the posn
      ;; built here has no OBJECT field.
      ;;--------------------------------------------------------------
      (let ((window (and (*current-frame*) (selected-window))))
        (if (not window)
            #f
            (let ((pos (window-point window)))
              (or (posn-at-point pos window)
                  (list window pos (cons 0 0) 0))))))

    ;;----------------------------------------------------------------
    ;; Building rows - the C's `display_line`
    ;;----------------------------------------------------------------
    ;;
    ;; **This is the piece that makes a keystroke cheap.** GNU Emacs's
    ;; `display_line` (`xdisp.c`) does not draw: it fills a `glyph_row`
    ;; with `<glyph>`s, each carrying its character, its width and its
    ;; **face already resolved to an integer**. A redisplay builds the
    ;; rows a window should show and compares them with the ones it built
    ;; last time; the ones that match are not drawn at all.
    ;;
    ;; Before this, `draw-line!` was the only path: it walked a line's
    ;; characters, merged a face per run and handed Pango a string, for
    ;; every row of every window, on every keystroke. Measured at 16-25 ms
    ;; a key. Building a row instead costs ~0.011 ms, and *drawing* one
    ;; from a built row costs one `write-glyphs!` per run - so the saving
    ;; is not in the drawing, it is in not drawing the rows that did not
    ;; change.

    (define (%reset-glyph! g text token width)
      ;; Write one glyph into an existing `<glyph>`: the fields
      ;; `append_glyph` (`xdisp.c:6973') sets as it fills
      ;; `row->glyphs[area][row->used[area]++]`.
      ;;
      ;; **The record is reused, not replaced.** Emacs's glyph matrix is
      ;; a pool allocated once and written over every redisplay; this
      ;; tree's rows hold vectors of records, and making a fresh record
      ;; per cell per keystroke was 1,920 records - measured, 330 KB of
      ;; garbage for one 24x80 redisplay, which GC then had to collect
      ;; (half a keystroke's wall time). The vector `line-slice-glyphs`
      ;; and `extend-face-to-end-of-line` write into is the row's own
      ;; storage, and after `assign-row` swapped it out of the current
      ;; matrix it is nobody else's.
      ;;--------------------------------------------------------------
      (set-glyph-char! g text)
      (set-glyph-face-id! g token)
      (set-glyph-pixel-width! g width)
      (set-glyph-type! g glyph-type-char)
      (set-glyph-padding! g #f)
      (set-glyph-voffset! g 0)
      g)

    (define (%string-face-runs text base-attrs)
      ;; TEXT as maximal runs of its own `face` text properties, each
      ;; merged onto BASE-ATTRS: `(START END ATTRS)`, string indices.
      ;; GNU Emacs's `face_at_string_position` walk (`string_width`,
      ;; `font.c`) - the runs a string's own faces divide it into.
      ;;--------------------------------------------------------------
      (let ((len (string-length text)))
        (let loop ((from 0) (acc '()))
          (if (>= from len)
              (reverse acc)
              (let* ((face (get-text-property from 'face text))
                     (next (or (next-single-property-change
                                from 'face text len)
                               len))
                     (attrs (if face
                                (merge-face-ref face base-attrs)
                                base-attrs)))
                (loop next (cons (list from next attrs) acc)))))))

    (define (%text-advance display base-attrs text)
      ;; TEXT's advance in DISPLAY's units, with the faces TEXT carries in
      ;; its own text properties merged onto BASE-ATTRS - GNU Emacs's
      ;; `string_width` (`font.c`), which `gui_produce_glyphs` calls for a
      ;; `display` string and which walks the string's face runs rather
      ;; than measuring the whole thing in the iterator's face.
      ;;
      ;; A one-character text (the ordinary buffer glyph) has no run to
      ;; walk and takes the direct measurement.
      ;;--------------------------------------------------------------
      (if (or (not (string? text)) (<= (string-length text) 1))
          (face-text-width display base-attrs text)
          (let loop ((runs (%string-face-runs text base-attrs))
                     (total 0))
            (if (null? runs)
                total
                (let* ((run (car runs))
                       (chunk (substring text (car run) (cadr run))))
                  (loop (cdr runs)
                        (+ total (face-text-width display
                                                  (caddr run) chunk))))))))

    (define (%line-slice-glyphs-1 texts from to x0 line-start pool width runs-arg)
      ;; The `<glyph>`s of one screen row: the slice [FROM, TO) of the
      ;; line's TEXTS, started at cell X0.
      ;;
      ;; **FROM and TO are column offsets into the line**, which is what
      ;; `line-texts-glyphs` and `line-texts-offsets` take; LINE-START is
      ;; the buffer position the line begins at, so the buffer position of
      ;; column I is `(+ line-start from i)`. The face is asked about that
      ;; position - `face_at_buffer_position` takes a buffer position, and
      ;; passing the column offset instead asked about position 0, which
      ;; is out of range.
      ;;
      ;; **One glyph per buffer column, built in one walk**, which is
      ;; what `append_glyph` does for a character: `texts-glyph` and
      ;; `texts-width` already know display strings, tabs and wide
      ;; characters, so each column's string and width come straight from
      ;; them. This used to build two lists first - `line-texts-glyphs`
      ;; and `line-texts-offsets` - and walk those; Emacs's `display_line`
      ;; appends each glyph as it produces it and builds neither, and the
      ;; lists were ~18% of this redisplay's allocation (measured: 10.3 MB
      ;; against 8.4 MB for 50 keystrokes).
      ;;
      ;; **The walk stays here rather than in `indentc`**, where the two
      ;; accessors live. Moving it there would make their calls
      ;; same-library and the two lists disappear *and* keep the calls
      ;; cheap; but the accessors would then have to write `<glyph>`
      ;; records, and `indentc` is text layout, not display. Measured on
      ;; a loaded machine, this walk and the list-building one are the
      ;; same wall time; the allocation is the difference.
      ;;
      ;; **The face is realized once per RUN, not once per glyph.** That
      ;; is `line-face-runs`' rule and its own note says why: realizing is
      ;; ~15us on GTK against ~1.2us for the attribute lookup, twelve
      ;; times the cost, "to intern a face a run is about to hand over
      ;; unchanged". Asked per glyph it is 24 rows by 80 columns of
      ;; realizes on every keystroke - measured here at 15.2ms of a 19.8ms
      ;; `render!`, which is the whole reason a keystroke was slow. The
      ;; comparison that splits a run is on the *unrealized* attributes
      ;; (the C's `face_id` is likewise resolved when the row is built,
      ;; from a face already interned), so consecutive glyphs sharing a
      ;; face share the token the first one paid for.
      ;;--------------------------------------------------------------
      (let* ((n (- to from))
             ;; **The row's own glyph storage, kept across redisplays.**
             ;; `POOL` is what the desired row held - after `assign-row`
             ;; swapped it out of the current matrix, storage nobody else
             ;; references - and it is written over in place, as Emacs's
             ;; glyph pool is. Its length is a *capacity*: a row needs
             ;; room for the window's whole width, because
             ;; `extend-face-to-end-of-line` fills the rest of the row
             ;; with space glyphs, and it must be able to do that in the
             ;; same vector. `used` (below, `n`) is what is drawn; the
             ;; length never is.
             (capacity (max n width))
             (vec (if (and pool (>= (vector-length pool) capacity))
                      pool
                      (make-vector capacity #f)))
             ;; **The faces come from the runs, not from an ask per
             ;; glyph.** `line-face-runs` walks by `face-change-limit`,
             ;; so a row of one face costs one attribute merge and one
             ;; realize however wide it is; asking `attrs-at-buffer-position`
             ;; at every glyph was ~13us a character (measured) and ran
             ;; the whole row's cost up with the window's width. A
             ;; `display` string stands for the column it starts on, and
             ;; a run is in buffer columns, so the two line up: glyph I
             ;; is character FROM+I.
             (runs (if runs-arg
                       runs-arg
                       (line-face-runs (current-buffer)
                                       (+ line-start from) (- to from))))
             (display (current-display))
             (unit (car (display-cell-size display))))
        ;; **The walk**: column by column from FROM, carrying the
        ;; screen x in the display's *units* so a tab expands where it is
        ;; drawn; the runs are consumed in step - the first run still
        ;; covering column I is this glyph's face, and its attributes
        ;; measure the glyph's advance in that face's font.
        (let loop ((i 0) (col 0) (rs runs))
          (when (< i n)
            (let* ((rs (let skip ((rs rs))
                         (if (and (pair? rs) (pair? (cdr rs))
                                  (>= i (cadr (car rs))))
                             (skip (cdr rs))
                             rs)))
                   (text-index (+ from i))
                   (attrs (if (pair? rs)
                              (car (cdddr (car rs)))
                              (attrs-at-buffer-position
                               (current-buffer)
                               (+ line-start text-index))))
                   (token (if (pair? rs)
                              (caddr (car rs))
                              (lookup-face display attrs)))
                   (text (texts-glyph texts text-index (quotient col unit)))
                   (w (max 0 (%text-advance display attrs text))))
              (let ((slot (vector-ref vec i)))
                (if (glyph? slot)
                    (%reset-glyph! slot text token w)
                    (vector-set! vec i
                                 (make-glyph text token w
                                             glyph-type-char #f 0))))
              (loop (+ i 1) (+ col w) rs))))
        (cons vec n)))
    (define line-slice-glyphs
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed clauses avoid a rest list per row.
      (case-lambda
       ((texts from to x0 line-start pool width)
        (%line-slice-glyphs-1 texts from to x0 line-start pool width #f))
       ((texts from to x0 line-start pool width runs)
        (%line-slice-glyphs-1 texts from to x0 line-start pool width runs))))

    (define (%fringe-display-at text i)
      ;; The `(left-fringe BITMAP [FACE])' / `(right-fringe ...)' display
      ;; specification on character I of TEXT, as `(SIDE . BITMAP-ID)',
      ;; or #f. GNU Emacs's `handle_single_display_spec'
      ;; (`xdisp.c:6378') reads the same three elements; the text it
      ;; covers produces no character glyph anywhere - on a non-window
      ;; frame the C returns 1 ("POSITION has been advanced across the
      ;; text") and on a window-system frame it produces a FRINGE_BITMAP
      ;; glyph for the row's fringe instead.
      ;;--------------------------------------------------------------
      (let ((spec (get-text-property i 'display text)))
        (if (and (pair? spec)
                 (memq (car spec) '(left-fringe right-fringe))
                 (pair? (cdr spec))
                 (symbol? (cadr spec)))
            ;; `(SIDE BITMAP-ID FACE)': `handle_single_display_spec'
            ;; derives the row's fringe face from the spec's third
            ;; element over `FRINGE_FACE_ID' (`xdisp.c:6450-6469'); a
            ;; spec without one uses the frame's fringe face.
            (list (car spec) (lookup-fringe-bitmap (cadr spec))
                  (and (pair? (cddr spec)) (caddr spec)))
            #f)))

    (define (%string-fringe-display text)
      ;; The first fringe display specification in STRING, as
      ;; `(SIDE . BITMAP-ID)' - the C walks the string with the same
      ;; `handle_single_display_spec' it walks buffer text with.
      ;;--------------------------------------------------------------
      (let loop ((i 0))
        (if (>= i (string-length text))
            #f
            (let ((f (%fringe-display-at text i)))
              (if (and f (> (cadr f) 0)) f (loop (+ i 1)))))))

    (define (%margin-spec spec)
      ;; The `(margin SIDE STRING)' display specification SPEC, as
      ;; `(SIDE . STRING)', or #f. `handle_single_display_spec'
      ;; (`xdisp.c:6465') reads the value `((margin SIDE) STRING)': the
      ;; *first element is a list*, which is `display_prop_string_p`'s
      ;; test (`:6728`) and `handle_display_prop`'s (`:6026'). A margin
      ;; spec whose value is not a string is not a valid display spec,
      ;; and the text it covers is drawn as usual.
      ;;--------------------------------------------------------------
      (and (pair? spec)
           (pair? (car spec))
           (eq? (car (car spec)) 'margin)
           (pair? (cdr spec))
           (string? (cadr spec))
           (let ((side (and (pair? (cdr (car spec)))
                            (cadr (car spec)))))
             (and (memq side '(left-margin right-margin))
                  (cons side (cadr spec))))))

    (define (%margin-display-at text i)
      ;; Whether character I of TEXT carries a valid `(margin SIDE
      ;; STRING)' display specification - the text it covers produces no
      ;; character glyph, and the string is drawn in the margin area.
      ;;--------------------------------------------------------------
      (and (%margin-spec (get-text-property i 'display text)) #t))

    (define (%string-margin-display text)
      ;; The first margin display specification in STRING, as
      ;; `(SIDE . STRING)' - the overlay-string counterpart of
      ;; `%margin-spec'.
      ;;--------------------------------------------------------------
      (let loop ((i 0))
        (if (>= i (string-length text))
            #f
            (or (%margin-spec (get-text-property i 'display text))
                (loop (+ i 1))))))

    (define %no-margin-texts (cons #f #f))

    (define (row-margin-texts ed from to ovs any-strings?)
      ;; The margin strings for one row: `(LEFT . RIGHT)', each #f when
      ;; that margin has none. The C loads them from the text between the
      ;; row's positions and from the overlay strings the row carries
      ;; (`load_overlay_strings`), and a `(margin SIDE STRING)' property
      ;; anywhere in the row contributes to that side.
      ;;--------------------------------------------------------------
      ;; **Host fast path (not in Emacs; DEPARTURES.md, 2026-12-23 fifth
      ;; pass).** A plain buffer has no `display' property and no overlay
      ;; string, so no margin can be present; the property walk below
      ;; would ask `get-text-property` and `next-single-property-change`
      ;; at every row for nothing.
      (if (and (not any-strings?)
               (not (buffer-intervals ed))
               (not (buffer-has-overlays? ed))
               (null? (*default-text-properties*)))
          %no-margin-texts
          (let ((left #f) (right #f))
        (let loop ((pos from))
          (when (< pos to)
            (let ((m (%margin-spec (get-text-property pos 'display ed))))
              (when m
                (if (eq? (car m) 'left-margin)
                    (set! left (cdr m))
                    (set! right (cdr m)))))
            (loop (or (next-single-property-change pos 'display ed to) to))))
        (when any-strings?
          (let loop ((i 0))
            (when (< i (vector-length ovs))
              (let ((entry (vector-ref ovs i)))
                (when (pair? entry)
                  (for-each
                   (lambda (ov+str)
                     (let ((m (%string-margin-display (cdr ov+str))))
                       (when m
                         (if (eq? (car m) 'left-margin)
                             (set! left (cdr m))
                             (set! right (cdr m))))))
                   (append (car entry) (cdr entry)))))
              (loop (+ i 1)))))
        (cons left right))))

    (define (%push-overlay-string! push! display ov+str)
      ;; Push one overlay string's characters through PUSH!, each run in
      ;; its own face: the overlay's face merged with the string's own
      ;; `face` properties, which is `display_string`'s rule for an
      ;; overlay string. PUSH! takes (TEXT TOKEN WIDTH).
      ;;--------------------------------------------------------------
      (let* ((ov (car ov+str))
             (text (cdr ov+str))
             (base (merge-face-ref (or (overlay-get ov 'face) 'default)
                                   (face-attributes-empty))))
        (for-each
         (lambda (run)
           (let ((attrs (caddr run))
                 (token (lookup-face display (caddr run))))
             (let loop ((i (car run)))
               (when (< i (cadr run))
                 ;; A fringe display property makes its text produce no
                 ;; character glyph (`handle_single_display_spec'); the
                 ;; bitmap itself is put on the row separately.
                 (if (or (%fringe-display-at text i)
                         (%margin-display-at text i))
                     #f
                     (let ((ch (string (string-ref text i))))
                       (push! ch token
                              (max 1 (face-text-width display attrs ch)))))
                 (loop (+ i 1))))))
         (%string-face-runs text base))))

    (define (line-slice-glyphs-with-strings ed texts from to line-start ovs width)
      ;; The `<glyph>`s of one screen row when the row carries overlay
      ;; strings - GNU Emacs's `display_line` with `it->string` set.
      ;;
      ;; OVS is `row-overlay-strings`' vector: per buffer column of the
      ;; line, the `(before-string . after-string)` overlays there. In
      ;; Emacs the strings are *glyphs in the row*, pushed onto the
      ;; iterator by `get_overlay_strings` and appended by `append_glyph`
      ;; like any other character, so the row diff sees them and the
      ;; matrix carries them - which is why this builds glyphs rather
      ;; than drawing.
      ;;
      ;; **A second walk, and only for rows that have strings.** The
      ;; pool-reusing walk in `line-slice-glyphs` is what makes a
      ;; keystroke allocation-free, and a row with an overlay string is
      ;; rare enough (the echo row while a message shows) to pay for a
      ;; fresh vector. The strings' characters advance the screen column
      ;; as they go, so a tab after one expands from where the string
      ;; left off.
      ;;--------------------------------------------------------------
      (let* ((n (- to from))
             (display (current-display))
             (unit (car (display-cell-size display)))
             (specs '())
             (col 0)
             (push! (lambda (text token w)
                      (set! specs (cons (list text token w) specs))
                      (set! col (+ col w))))
             (push-string! (lambda (ov+str)
                             (%push-overlay-string! push! display ov+str))))
        (let loop ((i 0))
          (when (< i n)
            (let* ((linecol (+ from i))
                   (entry (and ovs (< linecol (vector-length ovs))
                               (vector-ref ovs linecol))))
              ;; an entry is `(HEADS . TAILS)' or the empty list
              (when (pair? entry) (for-each push-string! (car entry)))
              (let* ((text (texts-glyph texts linecol (quotient col unit)))
                     (attrs (attrs-at-buffer-position
                             ed (+ line-start linecol)))
                     (w (max 1 (%text-advance display attrs text))))
                (push! text (lookup-face display attrs) w))
              (when (pair? entry) (for-each push-string! (cdr entry)))
              (loop (+ i 1)))))
        ;; "The entry at LEN is the row's *end*" - the `after-string` of
        ;; an overlay that ends where the row does.
        (let ((entry (and ovs (< to (vector-length ovs)) (vector-ref ovs to))))
          (when (pair? entry) (for-each push-string! (cdr entry))))
        (let* ((specs (reverse specs))
               (made (length specs))
               (vec (make-vector (max made width) #f)))
          (let loop ((rest specs) (i 0))
            (when (pair? rest)
              (let ((spec (car rest)))
                (vector-set! vec i (make-glyph (car spec) (cadr spec) (caddr spec)
                                               glyph-type-char #f 0)))
              (loop (cdr rest) (+ i 1))))
          (cons vec made))))

    (define (extend-fill-token ed end last-token)
      ;; The face the rest of a row is filled with: GNU Emacs's
      ;; `extend_face_id` (`xdisp.c:24429`) -
      ;;
      ;;   (it->face_id == default_face->id || it->s != NULL)
      ;;   ? it->face_id
      ;;   : (it->glyph_row->ends_at_zv_p
      ;;      ? default_face->id
      ;;      : face_at_pos (it, LFACE_EXTEND_INDEX));
      ;;
      ;; END is the row end's buffer position - the line break, or
      ;; `point-max' for the buffer's last line - and LAST-TOKEN the token
      ;; of the row's last glyph.
      ;;
      ;; **`:extend` is what a face says about this.** `face_at_pos` with
      ;; the EXTEND filter merges only the faces at END that *specify*
      ;; `:extend` (`merge_named_face`, `xfaces.c:2527`), so the `isearch`
      ;; and `lazy-highlight` faces - neither has it - stop at the match,
      ;; while `region`, which has `:extend t`, reaches the edge of the
      ;; screen. This answers the last glyph's token when the merged
      ;; `:extend` is true and the default token when it is not. Emacs's
      ;; own fill face is the merge of the extending faces *alone*, which
      ;; differs from the last glyph's only when a non-extending face
      ;; covers END too - a font-locked word inside the region - and that
      ;; difference is named in DEPARTURES.md.
      ;;--------------------------------------------------------------
      (let ((default-token (face->attribute 'default))
            (extends?
             (lambda ()
               ;; `face_at_pos (it, LFACE_EXTEND_INDEX)` (`xdisp.c:24414`:
               ;; "Face extension extends the background and box of
               ;; IT->extend_face_id to the end of the line") asks the
               ;; `:extend` attribute and nothing else. The region's
               ;; mono branch is `:inverse-video t` with no `:extend`,
               ;; and Emacs measured on a vt100 paints only the
               ;; characters and the newline's own cell there - so an
               ;; inverse-video allowance here would paint to the edge
               ;; where Emacs stops.
               (let ((extend (attribute-value
                              (attrs-at-buffer-position ed end) ':extend)))
                 (and (not (eq? extend *undefined-face-attribute*))
                      extend)))))
        (cond
         ((>= end (buffer-z ed)) default-token)
         ;; **A row with no glyphs, or one whose text stops before the
         ;; region starts, still extends when the line break is in the
         ;; region.** The C's `it->face_id` at this call is the face of
         ;; the *newline* (or of the iterator's position at end of
         ;; line), not the last glyph's - so a blank line inside a
         ;; region is painted to the edge, which is what Emacs does.
         ((eqv? last-token default-token)
          (if (extends?) (face-at-buffer-position ed end) default-token))
         ((extends?) last-token)
         (else default-token))))

    (define (extend-face-to-end-of-line ed row end width)
      ;; GNU Emacs's `extend_face_to_end_of_line` (`xdisp.c:24379`):
      ;; fill the rest of the row with the *extend* face - a terminal
      ;; writes space glyphs, a window system a stretch of the same, and
      ;; this tree writes cells in both because a glyph is a cell here.
      ;;
      ;; **A terminal cannot paint a background it has not written**, so
      ;; the cells to the right of the text have to be written too. GNU
      ;; Emacs does exactly this - the function's own comment: "If the
      ;; text area is empty, a space glyph is added to it to carry the
      ;; face used for clearing the line" - and it is what makes a theme
      ;; change look the same across a whole line. Without it the row's
      ;; tail is erased with `clear_end_of_line` under the *terminal's*
      ;; default colours (`\e[39;49m` then `\e[K`), while the text is
      ;; written with the face's explicit RGB; when the terminal's
      ;; palette changes, the text keeps its colours and the erased tail
      ;; takes the new ones, so the line ends in a jagged outline.
      ;; Measured on Emacs 31.1 in a pty: every text row is written as
      ;; the text plus spaces to the last column, wrapped in the default
      ;; face's `\e[38;2;…m\e[48;2;…m … \e[39;49m`.
      ;;
      ;; **On a window system the fill is drawn only when it would paint
      ;; something.** The C's skip test (`xdisp.c:24440`) is "the extend
      ;; face's background equals the frame's, and it has no box,
      ;; underline or overline": the frame background is already there.
      ;; This tree's tokens say the same thing more bluntly - the fill is
      ;; made when the token is not the default face's - which paints a
      ;; region through the line break and across a blank line, and
      ;; leaves an ordinary row's tail to `draw-glyph-row!`'s clearing.
      ;;--------------------------------------------------------------
      (let* ((vec (glyph-row-glyphs row))
             (n (glyph-row-used row))
             (display (current-display))
             (unit (car (display-cell-size display)))
             ;; the units the row already covers, which is `it->current_x`
             ;; in the C: a glyph is one entry but a wide character is two
             ;; cells, so the count and the width are not the same number
             (used (let loop ((i 0) (w 0))
                     (if (>= i n)
                         w
                         (loop (+ i 1)
                               (+ w (glyph-pixel-width (vector-ref vec i)))))))
             ;; the cells still to fill, each one UNIT units wide. WIDTH
             ;; is now the text area's width in display units - the
             ;; `window_box_width' of the row - not a column count.
             (pad (max 0 (quotient (- width used) unit)))
             (token (and (> pad 0)
                         (extend-fill-token
                          ed end (if (> n 0)
                                     (glyph-face-id (vector-ref vec (- n 1)))
                                     (face->attribute 'default))))))
        ;; A window-system fill in the default face paints nothing.
        (when (and token
                   (or (not (window-system-display? (current-display)))
                       (not (eqv? token (face->attribute 'default)))))
          ;; **The padding is written into the row's own storage**, the
          ;; same vector `line-slice-glyphs` just filled. Emacs's
          ;; `extend_face_to_end_of_line` appends glyphs to the row
          ;; (`append_glyph`), and appending to a pool that is already
          ;; wide enough allocates nothing. A `make-vector` here made a
          ;; second 80-slot vector and up to 80 new glyph records for
          ;; every row on every keystroke, which was the larger half of
          ;; the redisplay's garbage.
          (let* ((need (+ n pad))
                 (vec (if (>= (vector-length vec) need)
                          vec
                          (let ((new (make-vector need #f)))
                            (let loop ((i 0))
                              (when (< i n)
                                (vector-set! new i (vector-ref vec i))
                                (loop (+ i 1))))
                            new))))
            (let loop ((i n))
              (when (< i need)
                (let ((slot (vector-ref vec i)))
                  (if (glyph? slot)
                      (%reset-glyph! slot " " token unit)
                      (vector-set! vec i
                                   (make-glyph " " token unit
                                               glyph-type-char #f 0))))
                (loop (+ i 1))))
            (set-glyph-row-glyphs! row vec)
            (set-glyph-row-used! row need)))))

    ;;----------------------------------------------------------------
    ;; `fontification-functions` (`xdisp.c:39022'), and the redisplay
    ;; hook that runs them (`handle_fontified_prop`, `xdisp.c:4667')
    ;;----------------------------------------------------------------
    ;;
    ;; "List of functions to call to fontify regions of text. Each
    ;; function is called with one argument POS. Functions must fontify a
    ;; region starting at POS in the current buffer, and give fontified
    ;; regions the property `fontified' with a non-nil value."
    ;;
    ;; Buffer-local, and set by `jit-lock-mode` (which lives in
    ;; `(schemacs jit-lock)`, above this library), so it is the
    ;; tree's per-buffer store rather than one of its hook parameters -
    ;; the same shape as `buffer-truncate-lines` above.
    ;;
    ;; **Not carried**: the `long-line-optimizations` narrowing, the
    ;; `memory-full` and `run-hooks` guards, and
    ;; `redisplay-skip-fontification-on-input` (nothing here reads
    ;; pending input from the renderer).
    (define (fontification-functions)
      (buffer-local-value (current-buffer) 'fontification-functions '()))
    (define (set!fontification-functions! value)
      (set-buffer-local-value! (current-buffer) 'fontification-functions value))

    (define *in-fontification-functions* (make-parameter #f))
    ;; ^ The C's `specbind (Qfontification_functions, Qnil)` (`:4702'):
    ;; while the functions run the variable is empty, so a fontifier that
    ;; causes a redisplay cannot recurse. A separate flag rather than a
    ;; rebound list, because the buffer's own list would win over a
    ;; parameter.

    (define (run-fontification-functions pos)
      ;; `handle_fontified_prop`: text whose `fontified` property is nil,
      ;; and whose position is before `Z`, is fontified before it is laid
      ;; out - each function is called with POS and fontifies a region
      ;; starting there.
      ;;--------------------------------------------------------------
      (when (and (not (*in-fontification-functions*))
                 (< pos (point-max))
                 (not (get-text-property pos 'fontified)))
        (let ((fns (fontification-functions)))
          (when (pair? fns)
            (parameterize ((*in-fontification-functions* #t))
              (for-each (lambda (f) (f pos)) fns))))))

    (define (append-space-for-newline! ed row n line-end)
      ;; GNU Emacs's `append_space_for_newline` (`xdisp.c:24191`), the
      ;; call display_line makes when the iterator is at the end of a
      ;; line (`:26597`): "Add a space at the end of the line that is
      ;; used to display the cursor there."
      ;;
      ;; **The row needs a glyph at the newline.** Everything above the
      ;; buffer level treats the newline as the line's terminator and
      ;; gives it no glyph of its own, so this row had none there: a
      ;; blank line's row was empty and only `extend_face_to_end_of_line`
      ;; painted anything. The cursor, though, is drawn on the glyph at
      ;; point (`draw_phys_cursor_glyph` draws the *row's* glyph at the
      ;; cursor's hpos), and a blank line's point is exactly on that
      ;; newline - so with no glyph the cursor's erase had nothing to
      ;; redraw and took the buffer character's face instead, wiping the
      ;; region's first cell to the default background.
      ;;
      ;; **The face is the newline's** - `it->face_id` in the C, which
      ;; for a blank line inside a region is the region face - except at
      ;; `ZV`, where the C calls the `default_face_p` form (`:26083`):
      ;; the space past the buffer's last character is drawn in the
      ;; default face.
      ;;
      ;; The glyph goes after the text's glyphs and before the fill, so
      ;; `extend_face_to_end_of_line` sees it as the row's last glyph -
      ;; which is what `it->face_id` is at its own call.
      ;;--------------------------------------------------------------
      (let* ((attrs (if (>= line-end (buffer-z ed))
                        (default-face-attrs)
                        (attrs-at-buffer-position ed line-end)))
             (token (lookup-face (current-display) attrs))
             (vec (glyph-row-glyphs row))
             (need (+ n 1))
             (vec (if (>= (vector-length vec) need)
                      vec
                      (let ((new (make-vector need #f)))
                        (let loop ((i 0))
                          (when (< i n)
                            (vector-set! new i (vector-ref vec i))
                            (loop (+ i 1))))
                        new))))
        (let ((slot (vector-ref vec n))
              ;; **The space's own advance**, not a frame cell: `PRODUCE_
              ;; GLYPHS` in `append_space_for_newline` (`xdisp.c:24288`)
              ;; draws it with the face's font, and the C measures
              ;; `char_width` from that font (`:24233`). A text-scaled
              ;; buffer's space is wider or narrower than the frame's
              ;; cell, and the row's width, the cursor at end of line and
              ;; the fill's start all follow it.
              (advance (max 1 (face-text-width (current-display) attrs " "))))
          (if (glyph? slot)
              (%reset-glyph! slot " " token advance)
              (vector-set! vec n (make-glyph " " token advance
                                             glyph-type-char #f 0))))
        (set-glyph-row-glyphs! row vec)
        (set-glyph-row-used! row need)
        need))

    (define (update-row-fringes! window row)
      ;; GNU Emacs's `update_window_fringes` (`fringe.c:966'), the part
      ;; this renderer carries: for each row, choose the physical left
      ;; and right fringe bitmaps from the row's *user* bitmap and its
      ;; continuation/truncation state, and record the face and offset
      ;; the drawing reads. The C recomputes these into the current
      ;; matrix and marks `redraw_fringe_bitmaps_p` when they change;
      ;; here the fields are part of the desired row, and `row_equal_p`
      ;; already compares them (`glyph.scm`), so a changed user bitmap
      ;; redraws the row even when no glyph changed.
      ;;
      ;; Not carried here, as before this pass: the buffer-boundary and
      ;; empty-line indicators (`indicate_buffer_boundaries`,
      ;; `indicate_empty_lines`), the overlay arrow, and the cursor
      ;; bitmaps - the row fields exist and `row_equal_p` compares them,
      ;; but nothing sets them.
      ;;--------------------------------------------------------------
      (let* ((left-width (window-left-fringe-width window))
             (right-width (window-right-fringe-width window))
             (user-left (glyph-row-left-user-fringe-bitmap row))
             (user-right (glyph-row-right-user-fringe-bitmap row))
             (left (cond
                    ((zero? left-width) 0)
                    ((> user-left 0) user-left)
                    ((and (not (window-wraps? window))
                          (> (%window-hscroll window) 0))
                     (get-logical-fringe-bitmap 'truncation #f #f))
                    ((glyph-row-continuation-line? row)
                     (get-logical-fringe-bitmap 'continuation #f #f))
                    (else 0)))
             (right (cond
                     ((zero? right-width) 0)
                     ((> user-right 0) user-right)
                     ((glyph-row-truncated-on-right? row)
                      (get-logical-fringe-bitmap 'truncation #t #f))
                     ((glyph-row-continued? row)
                      (get-logical-fringe-bitmap 'continuation #t #f))
                     (else 0))))
        (set-glyph-row-left-fringe-bitmap! row left)
        (set-glyph-row-left-fringe-face!
         row (if (> user-left 0)
                 (glyph-row-left-user-fringe-face row)
                 (and (> left 0) (fringe-bitmap-face left))))
        (set-glyph-row-left-fringe-offset! row 0)
        (set-glyph-row-right-fringe-bitmap! row right)
        (set-glyph-row-right-fringe-face!
         row (if (> user-right 0)
                 (glyph-row-right-user-fringe-face row)
                 (and (> right 0) (fringe-bitmap-face right))))
        (set-glyph-row-right-fringe-offset! row 0)
        ;; `periodic_p` (`fringe.c:1255`): either physical bitmap's own
        ;; period, which `draw_fringe_bitmap_1` uses to start part-way
        ;; into its rows on a scrolled row. Recorded on the row so
        ;; `row_equal_p` compares it, as the C does.
        (set-glyph-row-fringe-bitmap-periodic!
         row
         (let ((lf (and (> left 0) (get-fringe-bitmap-data left)))
               (rf (and (> right 0) (get-fringe-bitmap-data right))))
           (or (and lf (> (fringe-bitmap-period lf) 0))
               (and rf (> (fringe-bitmap-period rf) 0))
               #f)))
        row))

    (define (build-row! window ed row texts from to x0 y width
                        line-start more? truncated? row-width fill-width
                        metrics continuation-start? . rest)
      ;; Fill ROW from one screen row of a line: `display_line`.
      ;;
      ;; The row keeps the glyphs, the geometry it was drawn at, the two
      ;; markers the last cell carries (`$` for a truncated line, `\` for
      ;; a continued one) and the buffer positions it covers. The hash is
      ;; taken once, here, which is what `row_equal_p` compares first.
      ;;
      ;; **Overlay `before-string`/`after-string` are glyphs in the row**,
      ;; which is what GNU Emacs makes of them (`get_overlay_strings`
      ;; pushes the string onto the iterator and `append_glyph` puts it in
      ;; the row, `xdisp.c:6920`). They used not to be carried at all,
      ;; because nothing in this tree could make one; `minibuffer-message`
      ;; makes one now - the `[No match]` and `[Sole completion]` text
      ;; after a prompt - so a row that has any is built by
      ;; `line-slice-glyphs-with-strings`.
      ;;--------------------------------------------------------------
      ;; `handle_fontified_prop`: a row whose first position is not yet
      ;; fontified is fontified *before* it is built, so the glyphs see
      ;; the faces the fontifier put down. Emacs checks the property as
      ;; its iterator reaches each position; checking each row's start is
      ;; the same rule at the same granularity the row builder has.
      (run-fontification-functions (+ line-start from))
      (let* ((ovs (row-overlay-strings ed (+ line-start from) (- to from)))
             (any-strings?
              (and ovs
                   (let loop ((i 0))
                     (cond ((>= i (vector-length ovs)) #f)
                           ((null? (vector-ref ovs i)) (loop (+ i 1)))
                           (else #t)))))
             (made (if any-strings?
                       (line-slice-glyphs-with-strings
                        ed texts from to line-start ovs
                        (+ (- to from)
                           (quotient width
                                     (car (display-cell-size
                                           (current-display))))))
                       (line-slice-glyphs texts from to x0 line-start
                                          (glyph-row-glyphs row)
                                          (+ (- to from)
                                             (quotient
                                              width
                                              (car (display-cell-size
                                                    (current-display)))))
                                          (if (pair? rest) (car rest) #f))))
             (vec (car made))
             (n (cdr made))
             (margins (row-margin-texts ed (+ line-start from)
                                        (+ line-start to) ovs any-strings?)))
        (set-glyph-row-glyphs! row vec)
        (set-glyph-row-used! row n)
        (set-glyph-row-left-margin-text! row (car margins))
        (set-glyph-row-right-margin-text! row (cdr margins))
        (set-glyph-row-has-overlay-strings! row any-strings?)
        ;; **A fringe display property's bitmap belongs to the row's
        ;; fringe**, not to the text: `handle_single_display_spec` makes
        ;; a FRINGE_BITMAP glyph for the row (`xdisp.c:6378`), which
        ;; `draw_row_fringe_bitmaps` draws in preference to the
        ;; continuation/truncation indicators. The carrier text already
        ;; produces no character glyph (see `%push-overlay-string!`).
        ;; **Every row is assigned both user bitmaps, zero included.**
        ;; `display_line` sets `row->left_user_fringe_bitmap` from the
        ;; iterator's value and *then resets the iterator*
        ;; (`xdisp.c:26887`-`:26892`), so a row that carries no spec has
        ;; 0, never whatever the row object held before. Assigning only
        ;; the non-zero ones left a section's indicator bitmap on a row
        ;; reused for unrelated text - the side fringe filled with
        ;; indicators that did not belong there.
        (let ((left 0) (left-face #f) (right 0) (right-face #f))
          (when any-strings?
            (let loop ((i 0))
              (when (< i (vector-length ovs))
                (let ((entry (vector-ref ovs i)))
                  (when (pair? entry)
                    (for-each
                     (lambda (ov+str)
                       (let ((f (%string-fringe-display (cdr ov+str))))
                         (when f
                           (if (eq? (car f) 'left-fringe)
                               (begin (set! left (cadr f))
                                      (set! left-face (caddr f)))
                               (begin (set! right (cadr f))
                                      (set! right-face (caddr f)))))))
                     (append (car entry) (cdr entry))))
                  (loop (+ i 1))))))
          (set-glyph-row-left-user-fringe-bitmap! row left)
          (set-glyph-row-left-user-fringe-face! row left-face)
          (set-glyph-row-right-user-fringe-bitmap! row right)
          (set-glyph-row-right-user-fringe-face! row right-face))
        ;; **The newline's own space glyph**, which `display_line` adds
        ;; when the row reaches the end of its line (`xdisp.c:26597`).
        ;; A row cut off at the right edge (`truncated?`) has not reached
        ;; the newline, and a continued row is not the line's end.
        (when (and (not more?) (not truncated?))
          (append-space-for-newline! ed row n (+ line-start to)))
        ;; **The row is filled to the window's edge**, which is
        ;; `display_line`'s call to `extend_face_to_end_of_line`
        ;; (`xdisp.c:24379`). On a terminal the fill is glyphs because a
        ;; terminal can only colour what it writes; on a window system it
        ;; is the C's `append_stretch_glyph` - one run with the *extend*
        ;; face, which is what paints a region through the line break and
        ;; across a blank line to the edge of the window. The default
        ;; face fills nothing there (the frame's background is already
        ;; the default face's) and `draw-glyph-row!` still clears a
        ;; shorter row's tail. FILL-WIDTH is the row's text area for a
        ;; continued or truncated row and that area plus the right-edge
        ;; reserve for an ordinary one - the C's fill runs through
        ;; `it->last_visible_x` inclusive, so the ordinary row reaches the
        ;; window's last cell and the special row leaves it to the marker.
        (extend-face-to-end-of-line ed row (+ line-start to) fill-width)
        (set-glyph-row-x! row x0)
        (set-glyph-row-y! row y)
        ;; `compute_line_metrics`: the row is as tall as the tallest face
        ;; on it, which `row-metrics` has already worked out.
        (set-glyph-row-ascent! row (car metrics))
        (set-glyph-row-height! row (cdr metrics))
        (set-glyph-row-pixel-width! row width)
        (set-glyph-row-start! row (+ line-start from))
        (set-glyph-row-end! row (+ line-start to))
        (set-glyph-row-mode-line! row #f)
        (set-glyph-row-continued! row more?)
        ;; `MATRIX_ROW_CONTINUATION_LINE_P` (`dispextern.h:1300`): the
        ;; row starts part-way into its line, so the left fringe draws
        ;; the continuation bitmap. The window's *first* row counts when
        ;; the window start is inside a line (`start_at_line_beg` nil,
        ;; `start_display`'s `continuation_lines_width > 0`,
        ;; `xdisp.c:3864-3876`) - the window begins part-way into the
        ;; line even though the row begins at a screen row.
        (set-glyph-row-continuation-line! row
                                          (or (> from 0)
                                              (and continuation-start? #t)))
        (set-glyph-row-truncated-on-right! row truncated?)
        (set-glyph-row-displays-text! row #t)
        ;; `ends_at_zv_p`: the row reaches the end of the accessible
        ;; text. For a complete line this means the line has no newline
        ;; inside the restriction, so `row-end-charpos` must not add one.
        (set-glyph-row-ends-at-zv!
         row (and (not more?) (not truncated?)
                  (>= (+ line-start to) (buffer-zv ed))))
        (set-glyph-row-fill-line! row (>= row-width width))
        (update-row-fringes! window row)
        (set-glyph-row-hash! row (row-hash row))
        (set-glyph-row-enabled! row #t)
        row))

    (define (build-blank-row! row ed x0 y width metrics)
      ;; GNU Emacs's `display_line` for a screen row past the end of the
      ;; buffer: `prepare_desired_row`, whose own comment is "Clear the
      ;; result glyph row and enable it", and then
      ;; `extend_face_to_end_of_line`, which on a terminal produces the
      ;; blank glyphs that carry the default face across the row.
      ;;
      ;; **The row is enabled and holds glyphs, and that is the point.**
      ;; A row left disabled is one the diff can never skip: the current
      ;; matrix holds what was last drawn while the desired row holds
      ;; nothing, so the row was cleared again on *every* redisplay. That
      ;; cost nothing while a clear was `ce` (three bytes); once a
      ;; terminal row is filled to the edge it is three bytes for each of
      ;; the blank rows below the text, per keystroke. Measured typing
      ;; one character into a one-line buffer: 2227 bytes per keystroke
      ;; against GNU Emacs 31.1's 211, and with it the editor fell behind
      ;; fast typing and ran the backlog off in bursts. Emacs builds the
      ;; row the first time and it compares equal for ever after.
      ;;--------------------------------------------------------------
      ;; **The row's glyph storage is kept**, which is
      ;; `prepare_desired_row`'s "row->enabled_p = true; row->used =
      ;; 0": a blank row is written from slot 0 by
      ;; `extend-face-to-end-of-line`, and writing over the row's own
      ;; glyphs allocates nothing. Resetting the vector here made every
      ;; blank row below the text allocate its width in glyph records
      ;; again on every redisplay.
      (set-glyph-row-used! row 0)
      ;; the same rule `build-row!` follows; a row past the end of the
      ;; buffer ends at `point-max`, so its fill face is the default
      ;; face and a window-system row gets no glyphs from it.
      (extend-face-to-end-of-line ed row (buffer-z ed) width)
      (set-glyph-row-x! row x0)
      (set-glyph-row-y! row y)
      (set-glyph-row-ascent! row (car metrics))
      (set-glyph-row-height! row (cdr metrics))
      (set-glyph-row-pixel-width! row width)
      (set-glyph-row-start! row (buffer-z ed))
      (set-glyph-row-end! row (buffer-z ed))
      (set-glyph-row-mode-line! row #f)
      (set-glyph-row-continued! row #f)
      (set-glyph-row-continuation-line! row #f)
      (set-glyph-row-truncated-on-right! row #f)
      ;; A blank row carries no fringe anything: `prepare_desired_row`
      ;; clears the row first (`xdisp.c`), and a reused row object kept
      ;; its predecessor's user bitmap otherwise - the spurious
      ;; indicators in the gutter.
      (set-glyph-row-left-user-fringe-bitmap! row 0)
      (set-glyph-row-left-user-fringe-face! row #f)
      (set-glyph-row-right-user-fringe-bitmap! row 0)
      (set-glyph-row-right-user-fringe-face! row #f)
      (set-glyph-row-left-fringe-bitmap! row 0)
      (set-glyph-row-left-fringe-face! row #f)
      (set-glyph-row-right-fringe-bitmap! row 0)
      (set-glyph-row-right-fringe-face! row #f)
      (set-glyph-row-left-fringe-offset! row 0)
      (set-glyph-row-right-fringe-offset! row 0)
      (set-glyph-row-fringe-bitmap-periodic! row #f)
      (set-glyph-row-displays-text! row #f)
      (set-glyph-row-has-overlay-strings! row #f)
      ;; **This row *is* the end of its line**, which is what
      ;; `ends_at_zv_p` means - the C's flag for a row whose last
      ;; character is the last of the buffer.
      (set-glyph-row-ends-at-zv! row #t)
      (set-glyph-row-fill-line! row #t)
      (set-glyph-row-hash! row (row-hash row))
      (set-glyph-row-enabled! row #t)
      row)

    ;;----------------------------------------------------------------
    ;; `update_window` - build the desired rows, draw the ones that changed
    ;;----------------------------------------------------------------
    ;;
    ;; **This is the C's `dispnew.c` loop, and it is where the speed comes
    ;; from.** `display_line` fills the desired matrix; the update walks
    ;; the desired and current matrices together and draws only the rows
    ;; that differ. A cursor move changes the cursor's row and the mode
    ;; line, so two rows are drawn out of twenty-four.

    (define (%required-matrix-rows window)
      ;; GNU Emacs's `required_matrix_height` (`dispnew.c:1758`) for a
      ;; window-system frame: the body's pixel height divided by the
      ;; *smallest font* the display has opened, rounded up, plus one
      ;; partially visible line at each end and three for the tab, header
      ;; and mode line rows. A terminal's matrix is its line count.
      ;;
      ;; **This is why a smaller font shows more lines.** The number of
      ;; glyph rows is not the frame's line count: a buffer scaled down
      ;; fits more lines in the same pixels, and the matrix must have a
      ;; row for each.
      ;;--------------------------------------------------------------
      (let ((display (frame-output (window-frame window))))
        (if (not (and display (window-system-display? display)))
            (window-body-height window)
            (let* ((ch (max 1 (smallest-font-height display)))
                   (pixels (window-box-height window)))
              (+ (quotient (+ pixels ch -1) ch) 2 3)))))

    (define (window-reusable-line-rows current ed row y line-start reuse-table
                                       x0 vheight y-limit)
      ;; Rows of the current matrix that can stand in for the line at
      ;; LINE-START in the desired matrix, or #f. This is the reusable-row
      ;; part of GNU Emacs's `try_window_reusing_current_matrix`
      ;; (`xdisp.c:21796`): a line whose first row starts at LINE-START and
      ;; whose continuation rows chain from it, all enabled, unchanged and
      ;; fitting the text box, is copied instead of laid out again.
      ;; Returns the source row list (first to last), or #f.
      ;;--------------------------------------------------------------
      (let* ((cand (and (pair? reuse-table) (assoc line-start reuse-table)))
             (idx (and cand (cdr cand))))
        (and idx
             (let collect ((i idx) (acc '()))
               (let ((r (glyph-matrix-row-ref current i)))
                 (cond
                  ((not (and r
                             (glyph-row-enabled? r)
                             (glyph-row-displays-text? r)
                             (= (glyph-row-x r) x0)
                             (if (null? acc)
                                 (and (not (glyph-row-continuation-line? r))
                                      (= (glyph-row-start r) line-start))
                                 (and (glyph-row-continuation-line? r)
                                      (= (glyph-row-start r)
                                         (glyph-row-end (car acc)))))))
                   #f)
                  ((glyph-row-continued? r)
                   (collect (+ i 1) (cons r acc)))
                  (else
                   (let* ((rows (reverse (cons r acc)))
                          ;; The next line begins after this line's
                          ;; newline; when the line ends at Z there is no
                          ;; next line and this one is left to the normal
                          ;; builder.
                          (next-start (line-next-start ed line-start)))
                     (and next-start
                          (let fit ((rs rows) (rr row) (yy y))
                            (cond
                             ((null? rs) rows)
                             ((or (>= rr vheight) (>= yy y-limit)) #f)
                             (else
                              (fit (cdr rs) (+ rr 1)
                                   (+ yy (glyph-row-height (car rs))))))))))))))))

    (define (window-reuse-line! window desired ed row y line-start rows)
      ;; Copy the reusable source ROWS into the desired matrix starting at
      ;; ROW and Y, update the window's end position, and answer
      ;; `(next-row next-y next-line-start)'. The caller has already
      ;; checked that all rows fit and that the line has a next line.
      ;;--------------------------------------------------------------
      (let* ((k (length rows))
             (next-y (let sum ((rs rows) (h 0))
                       (if (null? rs)
                           (+ y h)
                           (sum (cdr rs) (+ h (glyph-row-height (car rs)))))))
             (next-start (line-next-start ed line-start)))
        (let copy ((rs rows) (r row) (yy y))
          (when (pair? rs)
            (let ((slot (glyph-matrix-row-ref desired r)))
              (when slot
                (copy-glyph-row! slot (car rs))
                (set-glyph-row-y! slot yy)))
            (copy (cdr rs) (+ r 1)
                  (+ yy (glyph-row-height (car rs))))))
        (set!%window-end-pos window (- (buffer-z ed) next-start))
        (set!%window-end-vpos window (+ row k -1))
        (set!%window-end-valid? window #t)
        (list (+ row k) next-y next-start)))

    (define (row-end-charpos row)
      ;; GNU Emacs's `MATRIX_ROW_END_CHARPOS (row)` (`dispextern.h:1220`)
      ;; for this tree's row records. A row's stored `end` is the
      ;; position of the newline that ends a complete line (or the
      ;; exclusive end of a wrapped/truncated slice); Emacs's
      ;; `display_line` has consumed that newline before it records
      ;; `row->end`, so its end position is one past it - except on a
      ;; row that reaches the accessible end where there is no newline
      ;; (`ends-at-zv`, which `build-row!` sets when the line ends at or
      ;; past `ZV`). The comparison must not read the current buffer at
      ;; `end`: in the current matrix the position is from before the
      ;; edit, and the character now there is shifted text, not the
      ;; newline the row ended on.
      ;;--------------------------------------------------------------
      (let ((e (glyph-row-end row)))
        (if (and (not (glyph-row-continued? row))
                 (not (glyph-row-truncated-on-right? row))
                 (not (glyph-row-ends-at-zv? row)))
            (+ e 1)
            e)))

    (define (find-last-unchanged-at-beg-row ed current y-limit first-changed)
      ;; GNU Emacs's `find_last_unchanged_at_beg_row` (`xdisp.c:22310`):
      ;; "Return the last row in the current matrix of W that is not
      ;; affected by changes at the start of current_buffer that occurred
      ;; since W's current matrix was built. Value is null if no such row
      ;; exists."
      ;;
      ;; Conservative for this row builder: only a complete, unwrapped,
      ;; untruncated line may be the last reused top row, because the
      ;; builder here resumes at whole buffer lines.
      ;;--------------------------------------------------------------
      (let ((n (glyph-matrix-height current))
            (found #f))
        (let loop ((i 0))
          (if (>= i n)
              found
              (let ((row (glyph-matrix-row-ref current i)))
                (if (not (and row
                              (glyph-row-enabled? row)
                              (glyph-row-displays-text? row)
                              (< (glyph-row-start row) first-changed)))
                    found
                    (let ((endp (row-end-charpos row)))
                      (when (and (<= endp first-changed)
                                 (not (glyph-row-ends-at-zv? row))
                                 (not (and (= endp first-changed)
                                           (glyph-row-continued? row)))
                                 (< endp (buffer-zv ed))
                                 (not (glyph-row-continued? row))
                                 (not (glyph-row-continuation-line? row))
                                 (not (glyph-row-truncated-on-right? row))
                                 (< (glyph-row-start row) (buffer-zv ed)))
                        (set! found i))
                      (if (>= (+ (glyph-row-y row) (glyph-row-height row))
                              y-limit)
                          found
                          (loop (+ i 1))))))))))

    (define (find-first-unchanged-at-end-row window ed current)
      ;; GNU Emacs's `find_first_unchanged_at_end_row` (`xdisp.c:22367`)
      ;; - "Find the first glyph row in the current matrix of W that is
      ;; not affected by changes at the end of current_buffer" - answering
      ;; `(ROW-INDEX . DELTA)' or #f. DELTA is the number of characters by
      ;; which positions in the unchanged text after the changes differ
      ;; from what the current matrix recorded.
      ;;--------------------------------------------------------------
      (let* ((text (text-editor-text ed))
             (end-unchanged (buffer-text-end-unchanged text))
             (wep (%window-end-pos window)))
        (if (>= wep end-unchanged)
            #f
            (let* ((evpos (%window-end-vpos window))
                   (row (and (integer? evpos)
                             (glyph-matrix-row-ref current evpos))))
              (if (not (and row (glyph-row-displays-text? row)))
                  #f
                  (let* ((zold (+ (row-end-charpos row) wep))
                         (delta (- (buffer-text-z text) zold))
                         (last-unchanged-pos
                          (+ (- (buffer-text-z text) end-unchanged)
                             (buffer-text-base text)))
                         (last-unchanged-pos-old
                          (- last-unchanged-pos delta)))
                    (let loop ((i evpos) (found #f))
                      (if (<= i 0)
                          (and found (cons found delta))
                          (let ((r (glyph-matrix-row-ref current i)))
                            (if (or (not r)
                                    (not (glyph-row-enabled? r))
                                    (not (glyph-row-displays-text? r)))
                                (and found (cons found delta))
                                (begin
                                  (when (>= (glyph-row-start r)
                                            last-unchanged-pos-old)
                                    (set! found i))
                                  (loop (- i 1) found))))))))))))

    (define (try-window-id-plan window ed current)
      ;; The decision half of GNU Emacs's `try_window_id`
      ;; (`xdisp.c:22603`), adapted to this renderer's desired/current
      ;; split: instead of rotating the current matrix in place, the
      ;; desired matrix is built with the top and bottom unchanged row
      ;; runs copied from the current one and only the changed middle
      ;; lines laid out again.
      ;;
      ;; Answers a vector `#(TOP-COUNT START-ROW START-Y START-LINE
      ;; STOP-POS BOTTOM-INDEX BOTTOM-Y DELTA)' or #f when the conditions
      ;; for the optimization do not hold (in which case the caller lays
      ;; the window out normally). `display-window!` uses it, and
      ;; `try-window-id-reuse-bottom!` copies the bottom run.
      ;;--------------------------------------------------------------
      (and current
           (not (window-minibuffer-p window))
           (not (windows-or-buffers-changed?))
           (not (frame-garbaged-p (window-frame window)))
           (not (buffer-clip-changed ed))
           (eq? (window-last-buffer window) ed)
           (integer? (window-last-modified window))
           (not (= (window-last-modified window) 0))
           (> (buffer-modified-tick ed) (window-last-modified window))
           (integer? (window-last-overlay-modified window))
           (= (window-last-overlay-modified window)
              (buffer-overlay-modified-tick ed))
           (integer? (window-last-begv window))
           (= (window-last-begv window) (buffer-begv ed))
           ;; `ZV` normally changes when text is inserted or deleted, so
           ;; unlike `window-matrix-valid?` this does not require it to
           ;; equal the recorded value; a narrowing change sets
           ;; `buffer-clip-changed` above instead.
           (>= (buffer-zv ed) (buffer-begv ed))
           (integer? (window-last-width window))
           (= (window-last-width window) (window-body-width window))
           (integer? (window-last-height window))
           (= (window-last-height window) (window-body-height window))
           (integer? (window-last-hscroll window))
           (= (window-last-hscroll window) 0)
           (= (%window-hscroll window) 0)
           (integer? (window-last-start window))
           (= (window-last-start window) (window-start window))
           (window-start-at-line-beg window)
           (%window-end-valid? window)
           (not (buffer-word-wrap ed))
           (let* ((text (text-editor-text ed))
                  (base (buffer-text-base text))
                  (z (buffer-text-z text))
                  (gpt (buffer-text-gpt text))
                  (modiff (buffer-text-modiff text))
                  (save-modiff (text-editor-save-modiff ed))
                  (len (- z base))
                  (beg0 (buffer-text-beg-unchanged text))
                  (end0 (buffer-text-end-unchanged text))
                  (gpt-off (- gpt base))
                  (changed-condition
                   (or (> modiff save-modiff) (> (+ beg0 end0) len)))
                  (beg-unchanged
                   (if changed-condition (min beg0 gpt-off) beg0))
                  (end-unchanged
                   (if changed-condition (min end0 (- len gpt-off)) end0)))
             ;; `BUF_COMPUTE_UNCHANGED`'s write-back, done in place as
             ;; the C does (`xdisp.c:22750-22755`).
             (when changed-condition
               (set!buffer-text-beg-unchanged text beg-unchanged)
               (set!buffer-text-end-unchanged text end-unchanged))
             (let* ((first-changed (+ base beg-unchanged))
                    (last-changed (- z end-unchanged))
                    (start (window-start window))
                    (y-limit (+ (window-box-top window)
                                (window-box-height window)))
                    (row0 (glyph-matrix-row-ref current 0))
                    (endrow (glyph-matrix-row-ref
                             current (%window-end-vpos window))))
               (and (>= start (buffer-beg ed))
                    (<= start (buffer-z ed))
                    (< start first-changed)
                    row0
                    (glyph-row-enabled? row0)
                    (= (glyph-row-start row0) start)
                    endrow
                    (not (= (glyph-row-start endrow)
                            (row-end-charpos endrow)))
                    (let* ((top (find-last-unchanged-at-beg-row
                                 ed current y-limit first-changed))
                           (bottom-raw (find-first-unchanged-at-end-row
                                        window ed current)))
                      (or top bottom-raw)
                      (let* ((bottom1
                              (if (not bottom-raw)
                                  #f
                                  (let ((bi (car bottom-raw))
                                        (delta (cdr bottom-raw)))
                                    (let skip ((i bi))
                                      (let ((r (glyph-matrix-row-ref
                                                current i)))
                                        (if (and r
                                                 (glyph-row-continuation-line?
                                                  r)
                                                 (glyph-row-displays-text? r)
                                                 (< (+ (glyph-row-y r)
                                                       (glyph-row-height r))
                                                    y-limit))
                                            (skip (+ i 1))
                                            (let ((r2 (glyph-matrix-row-ref
                                                       current i)))
                                              (if (and r2
                                                       (glyph-row-displays-text?
                                                        r2)
                                                       (< (+ (glyph-row-y r2)
                                                             (glyph-row-height r2))
                                                          y-limit))
                                                  (cons i delta)
                                                  #f))))))))
                             (bottom (if bottom1
                                         (let ((sp (+ (glyph-row-start
                                                       (glyph-matrix-row-ref
                                                        current (car bottom1)))
                                                      (cdr bottom1))))
                                           (and (>= sp (buffer-beg ed))
                                                (<= sp (buffer-z ed))
                                                (= sp (text-editor-get-start-of-line
                                                       ed sp))
                                                (> sp start)
                                                bottom1))
                                         #f))
                             (top (and top
                                       (if (or (not bottom)
                                               (< top (car bottom)))
                                           top
                                           #f))))
                        (and (or top bottom)
                             (let* ((top-count (if top (+ top 1) 0))
                                    (start-row (if top (+ top 1) 0))
                                    (start-y
                                     (if top
                                         (let ((tr (glyph-matrix-row-ref
                                                    current top)))
                                           (+ (glyph-row-y tr)
                                              (glyph-row-height tr)))
                                         (window-box-top window)))
                                    (start-line
                                     (if top
                                         (row-end-charpos
                                          (glyph-matrix-row-ref current top))
                                         start))
                                    (stop-pos
                                     (and bottom
                                          (+ (glyph-row-start
                                              (glyph-matrix-row-ref
                                               current (car bottom)))
                                             (cdr bottom))))
                                    (bottom-idx (and bottom (car bottom)))
                                    (bottom-y
                                     (and bottom
                                          (glyph-row-y
                                           (glyph-matrix-row-ref
                                            current (car bottom)))))
                                    (delta (and bottom (cdr bottom))))
                               (vector top-count start-row start-y start-line
                                       stop-pos bottom-idx bottom-y delta))))))))))

    (define (try-window-id-reuse-bottom! window ed current desired edit-plan
                                        mrow my vheight y-limit)
      ;; The bottom half of the `try_window_id` adaptation: copy the
      ;; unchanged run of rows starting at BOTTOM-INDEX from the current
      ;; matrix into the desired matrix, shifted by DVpos rows and DY
      ;; pixels, with their buffer positions adjusted by DELTA. This is
      ;; Emacs's `rotate_matrix`/`increment_matrix_positions`/
      ;; `shift_glyph_matrix` plus the scroll copy, done by building the
      ;; new desired matrix directly. Sets `window_end_pos` and
      ;; `window_end_vpos` from the last copied text row and answers #t,
      ;; or #f when the run cannot be placed.
      ;;--------------------------------------------------------------
      (let* ((frow (vector-ref edit-plan 5))
             (fy (vector-ref edit-plan 6))
             (delta (vector-ref edit-plan 7))
             (dy (- my fy))
             (dvpos (- mrow frow)))
        (if (not (and (>= dy 0) (>= dvpos 0)))
            #f
            (let copy ((i frow) (last-text-row #f))
              (cond
               ((>= i (glyph-matrix-height current))
                (if last-text-row
                    (begin
                      (set!%window-end-vpos window last-text-row)
                      (set!%window-end-pos
                       window
                       (- (buffer-z ed)
                          (row-end-charpos
                           (glyph-matrix-row-ref desired last-text-row))))
                      (set!%window-end-valid? window #t)
                      #t)
                    #f))
               (else
                (let* ((src (glyph-matrix-row-ref current i))
                       (dst-index (+ i dvpos))
                       (dst (and (>= dst-index 0) (< dst-index vheight)
                                 (glyph-matrix-row-ref desired dst-index))))
                  (if (and src dst (glyph-row-enabled? src)
                           (< (+ (glyph-row-y src) dy) y-limit))
                      (begin
                        (copy-glyph-row! dst src)
                        (set-glyph-row-y! dst (+ (glyph-row-y src) dy))
                        (set-glyph-row-start!
                         dst (+ (glyph-row-start src) delta))
                        (set-glyph-row-end! dst (+ (glyph-row-end src) delta))
                        (copy (+ i 1)
                              (if (glyph-row-displays-text? src)
                                  dst-index
                                  last-text-row)))
                      (if last-text-row
                          (begin
                            (set!%window-end-vpos window last-text-row)
                            (set!%window-end-pos
                             window
                             (- (buffer-z ed)
                                (row-end-charpos
                                 (glyph-matrix-row-ref desired
                                                       last-text-row))))
                            (set!%window-end-valid? window #t)
                            #t)
                          #f)))))))))

    (define (display-window! window)
      ;; GNU Emacs's `redisplay_window` (`xdisp.c`) for one window: bring
      ;; the desired matrix up to date with the buffer.
      ;;
      ;; This draws nothing. It builds rows - the expensive per-frame work
      ;; of walking the buffer and resolving faces - and leaves them in
      ;; the desired matrix for `update-window!` to compare.
      ;;--------------------------------------------------------------
      ;; **Which window's rows these are**, so `attrs-at-buffer-position`
      ;; can paint the mouse face over the run the pointer is on - the
      ;; equivalent of Emacs handing the window to `show_mouse_face`.
      (parameterize ((*drawing-window* window))
      ;; **The window's buffer is the current one while its rows are
      ;; built.** GNU Emacs's `redisplay_window` does
      ;; `set_buffer_internal (XBUFFER (w->contents))` for exactly this
      ;; reason: a face's realization reads buffer-local state -
      ;; `face-remapping-alist`, which `text-scale-mode` and its kin
      ;; adjust - and `face-at-buffer-position` asks the *current* buffer
      ;; for the face at a position. Without it the face was looked up in
      ;; whichever buffer happened to be current, and a position past that
      ;; buffer's end raised "Args out of range" - which is what `C-x C-f`
      ;; did, because the minibuffer's buffer is current while a prompt is
      ;; up and the window is showing the file.
      (with-current-buffer (window-buffer window)
      (let* ((ed (window-buffer window))
             ;; **The text area in pixels**, GNU Emacs's `window_box':
             ;; its left offset (scroll bar + left fringe), its width
             ;; less both fringes, its top below the tab line and its
             ;; height less the mode and tab lines. Every x below is a
             ;; pixel.
             (width (window-box-width window))
             (x0 (window-box-left window))
             ;; `init_iterator` measures both special glyphs
             ;; (`xdisp.c:3427-3459`) and uses the one the line's wrap
             ;; mode needs: `truncation_pixel_width` for a truncated
             ;; line, `continuation_pixel_width` for a wrapped one.
             ;; They are measured in the buffer's default face, as
             ;; `produce_special_glyphs`' `lookup_basic_face` uses it.
             (truncation-glyph-width
              (let ((display (current-display)))
                (max 1 (face-text-width display (default-face-attrs)
                                        "$"))))
             (continuation-glyph-width
              (let ((display (current-display)))
                (max 1 (face-text-width display (default-face-attrs)
                                        "\\"))))
             ;; The room `init_iterator` leaves at the right edge for the
             ;; special glyph, when a right fringe is not there to draw
             ;; it (`xdisp.c:3509-3518`).
             (right-reserve
              (and (zero? (window-right-fringe-width window))
                   (if (window-wraps? window)
                       continuation-glyph-width
                       truncation-glyph-width)))
             ;; **The matrix's row capacity, not the frame's line
             ;; count**, on a window-system display: a buffer scaled down
             ;; has more lines than the frame's lines and each is a glyph
             ;; row (`required_matrix_height`). The pixel bottom below is
             ;; still the window's own.
             (vheight (let* ((d (current-display))
                             (m (window-desired-matrix window))
                             (rows (and m (glyph-matrix-rows m))))
                        (if (and rows (window-system-display? d))
                            (vector-length rows)
                            (window-body-height window))))
             ;; **The text area's bottom in pixels**, GNU Emacs's
             ;; `window_text_bottom_y`.
             (y-limit (+ (window-box-top window)
                         (window-box-height window)))
             (desired (window-desired-matrix window))
             (current (window-current-matrix window))
             ;; `try_window_reusing_current_matrix` (`xdisp.c:21796`): the
             ;; current matrix's rows are reusable when nothing but the
             ;; window start has changed. Guard the whole set of
             ;; conditions the C checks before attempting the reuse; the
             ;; table indexes unchanged lines by the buffer position their
             ;; first row begins at.
             (reuse-table
              (if (and desired current
                       (window-system-display? (current-display))
                       (not (windows-or-buffers-changed?))
                       (not (frame-garbaged-p (window-frame window)))
                       (not (window-minibuffer-p window))
                       (not (window-outdated? window))
                       (not (buffer-clip-changed ed))
                       (eq? (window-last-buffer window) ed)
                       (equal? (window-last-begv window) (buffer-begv ed))
                       (equal? (window-last-zv window) (buffer-zv ed))
                       (integer? (window-last-width window))
                       (= (window-last-width window) (window-body-width window))
                       (integer? (window-last-height window))
                       (= (window-last-height window) (window-body-height window))
                       (integer? (window-last-hscroll window))
                       (= (window-last-hscroll window) (%window-hscroll window))
                       (integer? (window-last-start window))
                       (not (= (window-last-start window) (window-start window)))
                       (let ((first (glyph-matrix-row-ref current 0)))
                         (and first
                              (glyph-row-enabled? first)
                              (= (glyph-row-y first) (window-box-top window)))))
                  (let ((tbl '())
                        (n (min (glyph-matrix-height current)
                                (glyph-matrix-height desired))))
                    (let loop ((i 0))
                      (when (< i n)
                        (let ((r (glyph-matrix-row-ref current i)))
                          (when (and r
                                     (glyph-row-enabled? r)
                                     (glyph-row-displays-text? r)
                                     (not (glyph-row-continuation-line? r))
                                     (< (glyph-row-start r) (buffer-z ed)))
                            (set! tbl (cons (cons (glyph-row-start r) i) tbl))))
                        (loop (+ i 1))))
                    tbl)
                  '()))
             ;; GNU Emacs's `try_window_id` (`xdisp.c:22603`) decision
             ;; for this renderer's desired/current matrices: reuse the
             ;; unchanged rows above and below an edit instead of laying
             ;; out the whole window. #f when the conditions do not hold
             ;; (scrolling, overlays, resize, etc.).
             (edit-plan (try-window-id-plan window ed current)))
        ;; **The desired matrix starts empty**, as `redisplay_window`
        ;; clears it (`clear_glyph_matrix (w->desired_matrix)`) before a
        ;; from-scratch layout. A row this redisplay does not reach - and
        ;; with variable row heights a tall line can keep the walk from
        ;; reaching the bottom slots - must not stay enabled from the
        ;; previous one: `update_window` would draw its stale pixels over
        ;; the rows above it.
        (when desired (clear-glyph-matrix desired))
        ;; **A window start outside [BEGV, ZV] goes to `recenter:`.**
        ;; `redisplay_window` cannot call `start_display` there: every
        ;; optimization it tries is guarded with `CHARPOS (startp) >=
        ;; BEGV && <= ZV`, so an out-of-range start falls through them
        ;; all to the `recenter:` label (`xdisp.c:21158`), which seats
        ;; the iterator on **PT** - the buffer's point, not this
        ;; window's - and walks back half a window's height. That is
        ;; what scrolls every window showing a narrowed buffer to the
        ;; narrowed text: a narrowing moves BEGV/ZV and leaves each
        ;; window's start *marker* where it was (markers are not
        ;; clipped by narrowing - measured on Emacs 31.1, `window-start`
        ;; is still 1 after narrowing to 9..15). Clamping the start to
        ;; ZV instead and laying out from there drew a window that had
        ;; been scrolled past the restriction as blank rows, which is
        ;; what the user saw.
        ;;
        ;; The force_start case's clamp (`xdisp.c:20781`) is the other
        ;; branch and is `scroll-to-cursor!`'s.
        (let ((start (window-start window)))
          (unless (and (>= start (point-min)) (<= start (point-max)))
            (recenter-window-on-cursor!
             window ed
             (max (buffer-beg ed) (min (buffer-pt ed) (buffer-z ed)))
             ;; The frame's line count, not the matrix's capacity: the
             ;; matrix has extra rows for a smaller font, and Emacs's
             ;; centring walks back `window_box_height / 2` pixels - the
             ;; body, not the spare slots.
             (window-body-height window))))
        ;; The top unchanged rows of `try_window_id` are copied straight
        ;; from the current matrix; only what changed below them is built
        ;; again.
        (when edit-plan
          (let ((top-count (vector-ref edit-plan 0)))
            (let copy-top ((i 0))
              (when (< i top-count)
                (let ((src (glyph-matrix-row-ref current i))
                      (dst (glyph-matrix-row-ref desired i)))
                  (when (and src dst (glyph-row-enabled? src))
                    (copy-glyph-row! dst src)))
                (copy-top (+ i 1))))))
        ;; If the reused top rows already fill the window, nothing below
        ;; was displayed; text changing after the window end still moves
        ;; `Z`, so the recorded distance from `Z` to the last displayed
        ;; row has to follow it (the C updates `window_end_pos` in its
        ;; "changes below the window" shortcut, `xdisp.c:22822`).
        (when (and edit-plan
                   (or (>= (vector-ref edit-plan 1) vheight)
                       (>= (vector-ref edit-plan 2) y-limit))
                   (%window-end-valid? window))
          (let* ((erow (glyph-matrix-row-ref current (%window-end-vpos window)))
                 (zold (and erow
                            (+ (row-end-charpos erow) (%window-end-pos window))))
                 (delta (and zold
                             (- (buffer-text-z (text-editor-text ed)) zold))))
            (when (and delta (not (= delta 0)))
              (set!%window-end-pos window (+ (%window-end-pos window) delta))
              (set!%window-end-valid? window #t))))
        (let loop ((row (if edit-plan (vector-ref edit-plan 1) 0))
                   (y (if edit-plan (vector-ref edit-plan 2)
                          (window-box-top window)))
                   (line-start
                    (if edit-plan (vector-ref edit-plan 3)
                        (%visible-line-start ed (window-start window))))
                   ;; EP is the edit plan passed as a loop argument rather
                   ;; than closed over: adding one more captured local to
                   ;; this huge recursive closure makes Guile 3.0.11 at -O2
                   ;; miscompile it and crash (see DEPARTURES).
                   (ep edit-plan))
          (if (and ep
                   (vector-ref ep 4)
                   (= line-start (vector-ref ep 4))
                   (>= y (vector-ref ep 6))
                   (>= row (vector-ref ep 5))
                   (< row vheight)
                   (< y y-limit))
              ;; Reached the first unchanged row at the end: copy it and
              ;; every unchanged row below it into the desired matrix from
              ;; the current one (shifted vertically by the rows just
              ;; built), then this window is done.
              (begin
                (try-window-id-reuse-bottom! window ed current desired
                                             ep row y vheight y-limit)
                #t)
          (if (or (>= row vheight) (>= y y-limit) (not desired))
              #t
              (let ((reused
                     (and (pair? reuse-table)
                          (window-reusable-line-rows
                           current ed row y line-start reuse-table
                           x0 vheight y-limit))))
                (if reused
                    (let* ((nxt (window-reuse-line!
                                 window desired ed row y line-start reused))
                           (nr (car nxt))
                           (ny (cadr nxt))
                           (ns (caddr nxt)))
                      (if (or (>= ny y-limit) (>= nr vheight))
                          #t
                          (loop nr ny (%visible-line-start ed ns) ep)))
                    (let* ((texts (line-display-texts ed line-start))
                           (slices (%window-line-slices window texts line-start)))
                      (if (null? slices)
                    ;; past the buffer's end: the remaining rows are blank
                    ;; rows, **built and enabled** rather than left out -
                    ;; `display_line` is called for them for as long as
                    ;; the window has room (`try_window`'s `while
                    ;; (it.current_y < it.last_visible_y)`) and
                    ;; `prepare_desired_row` enables each one. Built
                    ;; rows compare equal on the next redisplay and are
                    ;; skipped; unbuilt ones are cleared again every time.
                    (let ((metrics (row-metrics ed line-start 0 #t)))
                      (let blank ((r row) (yy y))
                        ;; A blank row whose top is above the text area's
                        ;; bottom is built too, including the one that
                        ;; crosses it - `try_window`'s loop asks only that
                        ;; `it.current_y < it.last_visible_y`, and the
                        ;; drawing layer clips the crossing row.
                        (if (and (< r vheight) (< yy y-limit))
                            (let ((slot (glyph-matrix-row-ref desired r)))
                              (when slot
                                (build-blank-row! slot ed x0 yy width metrics))
                              (blank (+ r 1) (+ yy (cdr metrics))))
                            #t)))
                    (let* ((drawn (min (length slices) (- vheight row)))
                           (next-row
                            (let rloop ((rest slices) (k 0) (yy y) (r row))
                              ;; `try_window`'s `while (it.current_y <
                              ;; it.last_visible_y)`: a row is laid out
                              ;; while its *top* is above the text area's
                              ;; bottom. The row whose top is above it and
                              ;; whose bottom crosses it **is** laid out,
                              ;; which is what Emacs does; the drawing
                              ;; layer clips its ink
                              ;; (`get_glyph_string_clip_rects`), and the
                              ;; next row's top is then past the limit so
                              ;; this stops.
                              (if (or (>= k drawn) (null? rest) (>= yy y-limit))
                                  (cons r yy)
                                  (let* ((slice (car rest))
                                         (slice-start (+ line-start (car slice)))
                                         (slice-len (- (cdr slice) (car slice)))
                                         ;; The face runs of this row's slice,
                                         ;; computed once: `row-metrics` and
                                         ;; `line-slice-glyphs` both need them,
                                         ;; and each used to call
                                         ;; `line-face-runs` separately.
                                         (runs (line-face-runs ed slice-start
                                                               slice-len))
                                         (metrics (row-metrics
                                                   ed slice-start slice-len
                                                   (null? (cdr rest)) runs))
                                         (slot (and desired
                                                    (glyph-matrix-row-ref desired r))))
                                    (when slot
                                      ;; **A row of an hscrolled line gives
                                      ;; its first cell to the left
                                      ;; truncation glyph.** The slice
                                      ;; `%window-line-slices` returns is
                                      ;; already shifted, but Emacs does not
                                      ;; *push* the text right for the
                                      ;; marker: `$` overwrites the cell at
                                      ;; the hscroll column and the text runs
                                      ;; from the second cell across WIDTH-1.
                                      ;; The row is drawn from X0+1 across
                                      ;; one cell fewer; `draw-glyph-row!`
                                      ;; puts the `$` before it.
                                      (let* ((unit (car (display-cell-size
                                                         (current-display))))
                                             (hscrolled?
                                              (and (not (window-wraps? window))
                                                   (> (%window-hscroll window) 0)))
                                             ;; **No cell is given up
                                             ;; when the frame has a left
                                             ;; fringe**: the truncation
                                             ;; is the fringe bitmap and
                                             ;; the text starts at the
                                             ;; hscroll column
                                             ;; (`insert_left_trunc_glyphs`
                                             ;; is GUI-and-no-fringe
                                             ;; only, `xdisp.c:23908`).
                                             (left-reserve
                                              (and hscrolled?
                                                   (zero? (window-left-fringe-width window))))
                                             (row-x (if left-reserve
                                                        (+ x0 truncation-glyph-width)
                                                        x0))
                                             ;; The row's text area is
                                             ;; `last_visible_x -
                                             ;; first_visible_x`: the box
                                             ;; width less the special
                                             ;; glyph's room at the right
                                             ;; and, for a line drawn one
                                             ;; cell in, the truncation
                                             ;; glyph's room at the left.
                                             (row-width (max 0
                                                             (- width
                                                                (if left-reserve
                                                                    truncation-glyph-width
                                                                    0)
                                                                (or right-reserve 0))))
                                             (continued? (pair? (cdr rest)))
                                             ;; Cut off at the right
                                             ;; edge - `row->
                                             ;; truncated_on_right_p`,
                                             ;; which `display_line`
                                             ;; sets only when
                                             ;; `it->line_wrap` is
                                             ;; TRUNCATE. A *wrapped*
                                             ;; line whose last row is
                                             ;; short is not truncated,
                                             ;; and marking it so put a
                                             ;; `$' after the wrapped
                                             ;; tail that Emacs never
                                             ;; draws.
                                             ;;
                                             ;; On an hscrolled line the
                                             ;; edge moves by the
                                             ;; hscroll alone; the room
                                             ;; the left truncation
                                             ;; glyph takes is not part
                                             ;; of the line's own
                                             ;; display width.
                                             (truncated?
                                              (and (not (window-wraps? window))
                                                   (null? (cdr rest))
                                                   (> (line-texts-width texts)
                                                      (+ (if hscrolled?
                                                             (* (%window-hscroll window)
                                                                unit)
                                                             0)
                                                         (- width
                                                            (or right-reserve 0))))))
                                             ;; **`extend_face_to_end_of_line`
                                             ;; fills through
                                             ;; `last_visible_x`
                                             ;; inclusive** (`xdisp.c:24813`:
                                             ;; `while (it->current_x <=
                                             ;; it->last_visible_x)`), so an
                                             ;; ordinary short row still
                                             ;; reaches the window's last
                                             ;; cell. A continued or
                                             ;; truncated row must not: its
                                             ;; last cell belongs to the
                                             ;; special glyph, which
                                             ;; `draw-glyph-row!` draws over
                                             ;; it.
                                             (fill-width (if (or continued? truncated?)
                                                             row-width
                                                             (+ row-width
                                                                (or right-reserve 0)))))
                                        (build-row! window ed slot texts (car slice) (cdr slice)
                                                    row-x yy row-width line-start
                                                    continued? truncated?
                                                    0 fill-width metrics
                                                    ;; is this the window's
                                                    ;; first row, in a line
                                                    ;; that began above it?
                                                    (and (not (window-start-at-line-beg window))
                                                         (= line-start (window-start window)))
                                                    runs)))
                                    (rloop (cdr rest) (+ k 1)
                                           (+ yy (cdr metrics)) (+ r 1)))))))
                      ;; **`w->window_end_pos` is recorded here, as the
                      ;; rows are built.** The C writes it in
                      ;; `display_line` as it walks (`xdisp.c`), and
                      ;; `window-end` reads it back as `Z - pos` - "the
                      ;; end of the last *row* that fits", which is what a
                      ;; caller bounding a search or a scroll means. It
                      ;; used to be written by `render-window-rows!`, which
                      ;; the glyph-matrix path replaced; nothing wrote it
                      ;; after that, so `window-end` fell back to its own
                      ;; walk and `mouse-scroll-subr` - which measures from
                      ;; `(window-end)` - left point above the last visible
                      ;; row.
                      (let* ((last-row (car next-row))
                             (rows-drawn (- (car next-row) row))
                             (cut? (< rows-drawn (length slices)))
                             (next (line-next-start ed line-start))
                             (end (cond (cut?
                                         ;; this line was cut off by the
                                         ;; bottom: the last row built -
                                         ;; the one that crossed it - ends
                                         ;; it. `rows-drawn` is never zero
                                         ;; here: the loop lays a row out
                                         ;; whenever its top is above the
                                         ;; limit and the line has one.
                                         (+ line-start
                                            (cdr (list-ref
                                                  slices (- rows-drawn 1)))))
                                        (next next)
                                        (else (text-editor-get-end-of-line
                                               ed line-start)))))
                        (set!%window-end-pos window (- (buffer-z ed) end))
                        (set!%window-end-vpos window (- last-row 1))
                        (set!%window-end-valid? window #t)
                        ;; `try_window`'s loop continues only while the
                        ;; top of the next row is above the text area's
                        ;; bottom; once it is not (the crossing row was
                        ;; the last one laid out) there is nothing more
                        ;; on the screen to record.
                        (if (or (>= (cdr next-row) y-limit)
                                (>= (car next-row) vheight))
                            #t
                            (if next
                                (loop (car next-row) (cdr next-row)
                                      (%visible-line-start ed next) ep)
                                ;; **Past the buffer's end the rows below
                                ;; the last line are built too**, which is
                                ;; `try_window`'s loop - `while
                                ;; (it.current_y < it.last_visible_y)`
                                ;; calls `display_line` for as long as the
                                ;; window has room, and
                                ;; `prepare_desired_row` enables each row
                                ;; it starts. A built blank row compares
                                ;; equal to the last one drawn and is
                                ;; skipped from then on; a row left
                                ;; unbuilt is one the diff cannot match,
                                ;; so it was cleared - as a whole row of
                                ;; spaces, on a terminal - on every
                                ;; redisplay.
                                (let ((metrics (row-metrics ed line-start 0 #t)))
                                  (let blank ((r (car next-row))
                                              (yy (cdr next-row)))
                                    (if (and (< r vheight) (< yy y-limit))
                                        (let ((slot (glyph-matrix-row-ref
                                                     desired r)))
                                          (when slot
                                            (build-blank-row! slot ed x0 yy
                                                              width metrics))
                                          (blank (+ r 1)
                                                 (+ yy (cdr metrics))))
                                        #t))))))))))))))))))

    (define (blank-uncovered-window-area! window desired)
      ;; Clear the physical pixels of WINDOW below the last row it laid
      ;; out, in the default face. GNU Emacs does not blank a *disabled
      ;; matrix row by its index*: `update_window` only draws enabled
      ;; rows, and the frame's own fixed-height rows that no window row
      ;; covered are cleared by the frame update. A disabled row has no
      ;; `y` - the rows above it may be taller than a frame line - so
      ;; mapping its index to `index * FRAME_LINE_HEIGHT` painted blank
      ;; strips across the scaled rows above it (and left the tail
      ;; underneath them) once `text-scale-mode` made rows taller.
      ;; Clearing from the last laid-out row's bottom to the window's
      ;; text bottom is the same guarantee at this renderer's level.
      ;;--------------------------------------------------------------
      (let* ((display (current-display))
             (cell (cdr (display-cell-size display)))
             (metrics (face-metrics display #f))
             (bottom (+ (window-box-top window) (window-box-height window)))
             (rows (glyph-matrix-rows desired))
             (top (let loop ((i 0) (y (window-box-top window)))
                    (if (>= i (vector-length rows))
                        y
                        (let ((row (vector-ref rows i)))
                          (loop (+ i 1)
                                (if (and row (glyph-row-enabled? row))
                                    (+ (glyph-row-y row)
                                       (glyph-row-height row))
                                    y)))))))
        (let loop ((y top))
          (when (< y bottom)
            (clear-end-of-line-row! display window 0 y
                                    (window-box-left window)
                                    (window-box-width window)
                                    (face->attribute 'default)
                                    metrics)
            ;; The gutters too: a band no row covers must not keep the
            ;; previous fringe background or arrow. The synthetic row is
            ;; the band's geometry with no flags, so `draw-row-fringes!`
            ;; fills both fringes and draws no bitmap.
            (let ((band (make-glyph-row (vector) 0 (window-box-left window) y
                                        (window-box-width window) 0
                                        (min cell (- bottom y)) 0 0 #f)))
              (draw-row-fringes! window band)
              ;; The margins of a band no row covers: Emacs's empty rows
              ;; still carry their margin areas, painted in the `margin`
              ;; face (`display_row`). The clear above used the default
              ;; face; these two runs put the margin face back.
              (draw-row-margins! window band))
            (loop (+ y cell))))))

    ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
    ;; eighth pass).** Top-level helpers instead of per-call internal
    ;; `define`s: this runs for every window on every `update-window!`,
    ;; and two closures per call were pure allocation.
    (define (%mark-invisible-invalidate! current n from)
      (let down ((j (+ from 1)))
        (when (< j n)
          (let ((c (glyph-matrix-row-ref current j)))
            (when c (set-glyph-row-enabled! c #f)))
          (down (+ j 1)))))

    (define (%mark-invisible-first-crossing rows n yb)
      (let loop ((i 0))
        (cond ((>= i n) #f)
              ((let ((r (glyph-matrix-row-ref rows i)))
                 (and r
                      (glyph-row-enabled? r)
                      (>= (+ (glyph-row-y r) (glyph-row-height r)) yb)))
               i)
              (else (loop (+ i 1))))))

    (define (mark-invisible-current-rows! window current desired)
      ;; GNU Emacs's `update_window` (`dispnew.c:4518`): "Mark all rows
      ;; below the last visible one in the current matrix as invalid.
      ;; This is necessary because of variable line heights. Consider
      ;; the case of three successive redisplays, where the first
      ;; displays 5 lines, the second 3 lines, and the third 5 lines
      ;; again. If the second redisplay wouldn't mark rows in the
      ;; current matrix invalid, the third redisplay might be tempted
      ;; to optimize redisplay based on lines displayed in the first
      ;; redisplay."
      ;;
      ;; **That is exactly a text-scale cycle**, and it is where the
      ;; corrupted last line came from: scaling up lays out five tall
      ;; rows that paint over the whole window, and scaling back down
      ;; lays out more small rows. The current matrix still claimed the
      ;; rows below the tall layout's last row showed the small lines
      ;; they had held *before* the zoom, so `matrix-diff-rows` skipped
      ;; them and the tall rows' ink stayed on screen. A fresh render
      ;; of the same window start has no such history and is correct,
      ;; which is what made the damage look like a drawing fault rather
      ;; than a stale matrix.
      ;;
      ;; The C walks the *desired* rows - each enabled one whose bottom
      ;; reaches the text area's bottom is the last on the screen, and
      ;; every current row below it is invalidated. If no desired row
      ;; crosses (the C's `!invisible_rows_marked` fallback), the same
      ;; walk over the current matrix finds the first row that does.
      ;;--------------------------------------------------------------
      (let ((yb (+ (window-box-top window) (window-box-height window)))
            (n (min (glyph-matrix-height current)
                    (glyph-matrix-height desired))))
        ;; `for (i = vpos + 1; i < current->nrows - 1; ++i)
        ;;    SET_MATRIX_ROW_ENABLED_P (current, i, false)'
        (let ((crossing (%mark-invisible-first-crossing desired n yb)))
          (if crossing
              (%mark-invisible-invalidate! current n crossing)
              ;; The C's second pass, only `if (!invisible_rows_marked)'.
              (let ((c (%mark-invisible-first-crossing current n yb)))
                (when c (%mark-invisible-invalidate! current n c)))))))

    (define (scrolling-window-copies! window current desired)
      ;; **Host fast path (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; fourth pass).** `scrolling_window` below is the port of the C
      ;; routine; this wrapper avoids its closure allocations in the
      ;; common redisplay where no row moved vertically. It scans rows
      ;; directly and only enters the closure-building body when a row
      ;; really differs.
      (let* ((yb (+ (window-box-top window) (window-box-height window)))
             (height (min (glyph-matrix-height current)
                          (glyph-matrix-height desired))))
        (let scan ((i 0))
          (if (>= i height)
              '()
              (let ((d (glyph-matrix-row-ref desired i))
                    (c (glyph-matrix-row-ref current i)))
                (if (and c d
                         (glyph-row-enabled? c)
                         (glyph-row-enabled? d)
                         (not (glyph-row-redraw-fringe-bitmaps? d))
                         (= (glyph-row-y c) (glyph-row-y d))
                         (<= (+ (glyph-row-y c) (glyph-row-height c)) yb)
                         (<= (+ (glyph-row-y d) (glyph-row-height d)) yb)
                         (eqv? (glyph-row-ascent c) (glyph-row-ascent d))
                         (eqv? (glyph-row-height c) (glyph-row-height d))
                         (row-content-equal? c d))
                    (scan (+ i 1))
                    (scrolling-window-copies-slow! window current desired)))))))

    (define (%scroll-row-at matrix i)
      (glyph-matrix-row-ref matrix i))
    (define (%scroll-enabled? row)
      (and row (glyph-row-enabled? row)))
    (define (%scroll-row-match? a b)
      ;; Equal content, and the same row geometry the pixel copy moves:
      ;; `row_equal_p` compares ascent and visible height; the copied
      ;; band's height is the row's, so height is compared too.
      (and (eqv? (glyph-row-ascent a) (glyph-row-ascent b))
           (eqv? (glyph-row-height a) (glyph-row-height b))
           (row-content-equal? a b)))
    (define (%scroll-row-bottom row)
      (+ (glyph-row-y row) (glyph-row-height row)))

    (define (%scroll-has-moved? current desired first-old last-old
                                 first-new last-new)
      ;; **Host pre-check (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; fourth pass).** A row can only be copied by `scrolling_window`
      ;; when some changed row matches a row of the other matrix at a
      ;; *different* y. Without that, skip the entry-table and run-table
      ;; allocations entirely.
      (let outer ((i first-new))
        (cond ((>= i last-new) #f)
              (else
               (let ((d (%scroll-row-at desired i)))
                 (if (not (%scroll-enabled? d))
                     (outer (+ i 1))
                     (let inner ((j first-old))
                       (cond ((>= j last-old) (outer (+ i 1)))
                             ((let ((c (%scroll-row-at current j)))
                                (and (%scroll-enabled? c)
                                     (not (= (glyph-row-y c) (glyph-row-y d)))
                                     (%scroll-row-match? c d)))
                              #t)
                             (else (inner (+ j 1)))))))))))

    (define (scrolling-window-copies-slow! window current desired)
      ;; GNU Emacs's `scrolling_window` (`dispnew.c:5277`): find rows that
      ;; only moved vertically since the last redisplay, copy their pixels
      ;; with the backend's `scroll_run_hook` (`pgtk_scroll_run`,
      ;; `pgtkterm.c:3138`), and answer the destination row indices whose
      ;; pixels are now already correct. The comparison uses
      ;; `row-content-equal?` (the C's `row_equal_p`, which ignores y), as
      ;; the C does; `row-equal?` in the diff below is the `update_window`
      ;; test that also compares y.
      ;;
      ;; The algorithm is the one dispnew.c documents: skip equal rows at
      ;; the top and bottom, hash the changed band, take rows unique and
      ;; equal in both matrices as anchors, extend each into a run, and
      ;; move runs largest-first, truncating or invalidating smaller runs
      ;; whose destination or source overlaps a moved run. It answers #f
      ;; when a copy failed (the caller then draws every row), and '() when
      ;; there was nothing to copy.
      ;;--------------------------------------------------------------
      (let* ((display (current-display))
             (yb (+ (window-box-top window) (window-box-height window)))
             (height (min (glyph-matrix-height current)
                          (glyph-matrix-height desired))))
        (let ((first-new #f) (first-old #f))
          ;; Skip over rows equal at the start (`dispnew.c:5290`).
          (let scan-top ((i 0))
            (cond
             ((>= i height)
              (set! first-new height)
              (set! first-old height))
             (else
              (let ((d (%scroll-row-at desired i))
                    (c (%scroll-row-at current i)))
                (if (and (%scroll-enabled? c) (%scroll-enabled? d)
                         (not (glyph-row-redraw-fringe-bitmaps? d))
                         (= (glyph-row-y c) (glyph-row-y d))
                         (<= (%scroll-row-bottom c) yb)
                         (<= (%scroll-row-bottom d) yb)
                         (%scroll-row-match? c d))
                    (scan-top (+ i 1))
                    (begin
                      (set! first-new i)
                      (set! first-old i)))))))
          (if (or (>= first-new height)
                  (not (%scroll-enabled? (%scroll-row-at desired first-new))))
              '()
              (let ((last-new #f) (last-old #f))
                ;; `dispnew.c:5342`: index after the desired row that reaches
                ;; the bottom boundary; give up if a deselected desired row
                ;; appears before it.
                (let scan-new ((i (+ first-new 1)))
                  (cond
                   ((>= i height) (set! last-new height))
                   ((not (%scroll-enabled? (%scroll-row-at desired i))) (set! last-new #f))
                   (else
                    (let ((b (%scroll-row-bottom (%scroll-row-at desired i))))
                      (if (>= b yb)
                          (set! last-new (if (<= b yb) (+ i 1) i))
                          (scan-new (+ i 1)))))))
                (if (not last-new)
                    '()
                    (begin
                      ;; `dispnew.c:5361`: the same boundary in the current
                      ;; matrix, without looking at its enabled flag.
                      (let scan-old ((i (+ first-old 1)))
                        (if (>= i height)
                            (set! last-old height)
                            (let ((b (%scroll-row-bottom (%scroll-row-at current i))))
                              (if (>= b yb)
                                  (set! last-old (if (<= b yb) (+ i 1) i))
                                  (scan-old (+ i 1))))))
                      ;; `dispnew.c:5377`: skip over rows equal at the bottom.
                      (let bottom ((i last-new) (j last-old))
                        (if (and (> (- i 1) first-new)
                                 (> (- j 1) first-old)
                                 (%scroll-enabled? (%scroll-row-at current (- j 1)))
                                 (= (glyph-row-y (%scroll-row-at current (- j 1)))
                                    (glyph-row-y (%scroll-row-at desired (- i 1))))
                                 (not (glyph-row-redraw-fringe-bitmaps?
                                       (%scroll-row-at desired (- i 1))))
                                 (%scroll-row-match? (%scroll-row-at desired (- i 1))
                                             (%scroll-row-at current (- j 1))))
                            (bottom (- i 1) (- j 1))
                            (begin (set! last-new i) (set! last-old j))))
                      (if (= last-new first-new)
                          '()
                          (if (not (%scroll-has-moved?
                                    current desired first-old last-old
                                    first-new last-new))
                              '()
                          (let ((entries '())
                                (old-lines (make-vector height #f))
                                (new-lines (make-vector height #f))
                                (run-slots (make-vector (max 1 height) #f))
                                (nruns 0))
                            ;; `add_row_entry` (`dispnew.c:5225`): equal rows
                            ;; share one entry, with a use count in each
                            ;; matrix and, for desired, the last vpos.
                            (define (find-entry row)
                              (let loop ((es entries))
                                (cond ((null? es) #f)
                                      ((%scroll-row-match? (vector-ref (car es) 0) row)
                                       (car es))
                                      (else (loop (cdr es))))))
                            (define (add-entry row)
                              (or (find-entry row)
                                  (let ((e (vector row 0 0 0)))
                                    (set! entries (cons e entries))
                                    e)))
                            ;; `runs` sorted by copied pixel lines,
                            ;; descending (`dispnew.c:5532`).
                            (define (insert-run! run)
                              (let loop ((p 0))
                                (if (and (< p nruns)
                                         (> (vector-ref
                                             (vector-ref run-slots p) 5)
                                            (vector-ref run 5)))
                                    (loop (+ p 1))
                                    (begin
                                      (let shift ((q nruns))
                                        (when (> q p)
                                          (vector-set! run-slots q
                                                       (vector-ref run-slots (- q 1)))
                                          (shift (- q 1))))
                                      (vector-set! run-slots p run)
                                      (set! nruns (+ nruns 1))))))
                            (let loop ((i first-old))
                              (when (< i last-old)
                                (let ((c (%scroll-row-at current i)))
                                  (when (%scroll-enabled? c)
                                    (let ((e (add-entry c)))
                                      (vector-set! old-lines i e)
                                      (vector-set! e 1
                                                   (+ (vector-ref e 1) 1)))))
                                (loop (+ i 1))))
                            (let loop ((i first-new))
                              (when (< i last-new)
                                (let* ((d (%scroll-row-at desired i))
                                       (e (add-entry d)))
                                  (vector-set! e 2 (+ (vector-ref e 2) 1))
                                  (vector-set! e 3 i)
                                  (vector-set! new-lines i e))
                                (loop (+ i 1))))
                            ;; `dispnew.c:5480`: anchors are rows unique and
                            ;; equal in both matrices; extend each backwards
                            ;; and forwards while the paired entries agree.
                            (let loop ((i first-old))
                              (cond
                               ((>= i last-old) #t)
                               ((let ((ol (vector-ref old-lines i)))
                                  (and ol
                                       (= (vector-ref ol 1) 1)
                                       (= (vector-ref ol 2) 1)))
                                (let* ((ol (vector-ref old-lines i))
                                       (new-line (vector-ref ol 3))
                                       (c (%scroll-row-at current i))
                                       (d (%scroll-row-at desired new-line))
                                       ;; #(current-vpos current-y
                                       ;;   desired-vpos desired-y nrows height)
                                       (run (vector i (glyph-row-y c)
                                                    new-line (glyph-row-y d)
                                                    1 (glyph-row-height c))))
                                  (let back ((p (- i 1)) (q (- new-line 1)))
                                    (when (and (> p first-old) (> q first-new)
                                               (eq? (vector-ref old-lines p)
                                                    (vector-ref new-lines q)))
                                      (let ((h (glyph-row-height (%scroll-row-at current p))))
                                        (vector-set! run 0 (- (vector-ref run 0) 1))
                                        (vector-set! run 1 (- (vector-ref run 1) h))
                                        (vector-set! run 2 (- (vector-ref run 2) 1))
                                        (vector-set! run 3 (- (vector-ref run 3) h))
                                        (vector-set! run 4 (+ (vector-ref run 4) 1))
                                        (vector-set! run 5 (+ (vector-ref run 5) h)))
                                      (back (- p 1) (- q 1))))
                                  (let fwd ((p (+ i 1)) (q (+ new-line 1)))
                                    (when (and (< p last-old) (< q last-new)
                                               (eq? (vector-ref old-lines p)
                                                    (vector-ref new-lines q)))
                                      (let ((h (glyph-row-height (%scroll-row-at current p))))
                                        (vector-set! run 4 (+ (vector-ref run 4) 1))
                                        (vector-set! run 5 (+ (vector-ref run 5) h)))
                                      (fwd (+ p 1) (+ q 1))))
                                  (insert-run! run)
                                  (loop (+ i (vector-ref run 4)))))
                               (else (loop (+ i 1)))))
                            ;; `dispnew.c:5558`: move runs largest-first, so
                            ;; a run never copies those it overwrote.
                            (let* ((sb (if (window-vertical-scroll-bar-type window)
                                           (window-config-scroll-bar-width window)
                                           0))
                                   (left-bar? (eq? (window-vertical-scroll-bar-type window)
                                                   'left))
                                   (copy-x (+ (window-pixel-left window)
                                              (if left-bar? sb 0)))
                                   (copy-width (max 0 (- (window-pixel-width window)
                                                         sb)))
                                   (box-top (window-box-top window))
                                   (box-bottom (+ box-top (window-box-height window)))
                                   (ok #t)
                                   (copied '()))
                              (let loop ((i 0))
                                (when (< i nruns)
                                  (let* ((r (vector-ref run-slots i))
                                         (nrows (vector-ref r 4)))
                                    (when (> nrows 0)
                                      (let ((cy (vector-ref r 1))
                                            (dy (vector-ref r 3))
                                            (rh (vector-ref r 5)))
                                        ;; `pgtk_scroll_run`: copy the band,
                                        ;; clipping at the text box's top
                                        ;; and bottom so neither a tab line
                                        ;; nor a mode line is dragged along.
                                        (when (not (= cy dy))
                                          (let* ((copy-height
                                                  (if (< dy cy)
                                                      (let ((h (if (> (+ cy rh) box-bottom)
                                                                   (- box-bottom cy)
                                                                   rh)))
                                                        (if (< dy box-top)
                                                            (let ((d (- box-top dy)))
                                                              (set! dy (+ dy d))
                                                              (set! cy (+ cy d))
                                                              (- h d))
                                                            h))
                                                      (if (> (+ dy rh) box-bottom)
                                                          (- box-bottom dy)
                                                          rh))))
                                            (when (and ok (> copy-height 0))
                                              (unless (and (> copy-width 0)
                                                           (scroll-window-bits!
                                                            display copy-x cy dy
                                                            copy-width copy-height))
                                                (set! ok #f)))))
                                        ;; Truncate runs that copy to where
                                        ;; this run copied, and invalidate
                                        ;; runs that copy from there
                                        ;; (`dispnew.c:5572`).
                                        (let jloop ((j (- nruns 1)))
                                          (when (> j i)
                                            (let ((p (vector-ref run-slots j)))
                                              (when (> (vector-ref p 4) 0)
                                                (let ((truncated? #f))
                                                  (when (and (< (vector-ref p 3)
                                                                (+ (vector-ref r 3)
                                                                   (vector-ref r 5)))
                                                             (> (+ (vector-ref p 3)
                                                                   (vector-ref p 5))
                                                                (vector-ref r 3)))
                                                    (if (< (vector-ref p 3)
                                                           (vector-ref r 3))
                                                        (begin
                                                          (vector-set! p 4
                                                                       (- (vector-ref r 2)
                                                                          (vector-ref p 2)))
                                                          (vector-set! p 5
                                                                       (- (vector-ref r 3)
                                                                          (vector-ref p 3)))
                                                          (set! truncated? #t))
                                                        (let ((nrows-copied
                                                               (- (+ (vector-ref r 2)
                                                                     (vector-ref r 4))
                                                                  (vector-ref p 2))))
                                                          (if (<= (vector-ref p 4)
                                                                  nrows-copied)
                                                              (vector-set! p 4 0)
                                                              (let ((height-copied
                                                                     (- (+ (vector-ref r 3)
                                                                           (vector-ref r 5))
                                                                        (vector-ref p 3))))
                                                                (vector-set! p 0 (+ (vector-ref p 0)
                                                                                    nrows-copied))
                                                                (vector-set! p 2 (+ (vector-ref p 2)
                                                                                    nrows-copied))
                                                                (vector-set! p 4 (- (vector-ref p 4)
                                                                                    nrows-copied))
                                                                (vector-set! p 1 (+ (vector-ref p 1)
                                                                                    height-copied))
                                                                (vector-set! p 3 (+ (vector-ref p 3)
                                                                                    height-copied))
                                                                (vector-set! p 5 (- (vector-ref p 5)
                                                                                    height-copied))
                                                                (set! truncated? #t))))))
                                                  (when (and (not (= (vector-ref r 1)
                                                                     (vector-ref r 3)))
                                                             (< (vector-ref p 1)
                                                                (+ (vector-ref r 3)
                                                                   (vector-ref r 5)))
                                                             (> (+ (vector-ref p 1)
                                                                   (vector-ref p 5))
                                                                (vector-ref r 3)))
                                                    (vector-set! p 4 0))
                                                  (when (and truncated?
                                                             (> (vector-ref p 4) 0))
                                                    (let ((k (- nruns 1)))
                                                      (let find-k ()
                                                        (when (or (= 0 (vector-ref
                                                                        (vector-ref run-slots k) 4))
                                                                  (< (vector-ref
                                                                      (vector-ref run-slots k) 5)
                                                                     (vector-ref p 5)))
                                                          (set! k (- k 1))
                                                          (find-k)))
                                                      (when (< j k)
                                                        (let shift ((t j))
                                                          (when (< t k)
                                                            (vector-set! run-slots t
                                                                         (vector-ref run-slots (+ t 1)))
                                                            (shift (+ t 1)))))
                                                      (vector-set! run-slots k p))))))
                                              (jloop (- j 1)))))
                                        ;; Rows at the destination are
                                        ;; now on screen (Emacs assigns
                                        ;; them to the current matrix and
                                        ;; disables the desired ones).
                                        (let ((dv (vector-ref r 2))
                                              (rn (vector-ref r 4)))
                                          (let add ((k 0))
                                            (when (< k rn)
                                              (set! copied (cons (+ dv k) copied))
                                              (add (+ k 1)))))))
                                    (loop (+ i 1))))
                              (and ok copied))))))))))))

    (define (update-window! window)
      ;; GNU Emacs's `update_window` (`dispnew.c:4400`): draw the rows the
      ;; desired matrix has that the current one does not.
      ;;
      ;; **Rows that match are not drawn at all**, which is the whole
      ;; point: `row_equal?` compares the hash first, so an unchanged row
      ;; costs one integer comparison.
      ;;--------------------------------------------------------------
      (let ((current (window-current-matrix window))
            (desired (window-desired-matrix window)))
        (when (and current desired)
          (update-window-begin! (current-display))
          ;; **The window's buffer is current while its rows are drawn**,
          ;; as it is while they are built: the default face's token is
          ;; the buffer's (its `face-remapping-alist` is what a
          ;; text-scaled buffer changes), and a split whose other buffer
          ;; is at a different scale cleared this window's tails in the
          ;; wrong face. Emacs realizes faces per buffer for the same
          ;; reason.
          (with-current-buffer (window-buffer window)
          (let* ((diffs (matrix-diff-rows current desired))
                 ;; Before anything is drawn, try `scrolling_window`'s copy
                 ;; of rows that only moved vertically. The copy must read
                 ;; the surface before this redisplay paints or clears any
                 ;; band, so it runs here, ahead of the clears and draws.
                 (scrolled (and (window-system-display? (current-display))
                                (scrolling-window-copies!
                                 window current desired))))
            ;; **The area below the last laid-out row is cleared every
            ;; time**, not only when a diffed row is disabled. A row that
            ;; the *current* matrix has not enabled either is no diff at
            ;; all, so after a big zoom followed by a shrink the pixels
            ;; the old layout put below the new one survived both lists -
            ;; the slivers between rows at the previous zoom level.
            (blank-uncovered-window-area! window desired)
            (if (eq? scrolled #f)
                ;; A copy failed partway: redraw every desired row so the
                ;; frame is still right.
                (let ((n (min (glyph-matrix-height current)
                              (glyph-matrix-height desired))))
                  (let loop ((i 0))
                    (when (< i n)
                      (let ((d (glyph-matrix-row-ref desired i)))
                        (when (and d (glyph-row-enabled? d))
                          (draw-glyph-row! window d)))
                      (loop (+ i 1)))))
                (for-each (lambda (i)
                            (unless (memv i scrolled)
                              (let ((d (glyph-matrix-row-ref desired i)))
                                (when (and d (glyph-row-enabled? d))
                                  (draw-glyph-row! window d)))))
                          diffs))))
          ;; **Rows below the last visible one are no longer on the
          ;; screen**, whatever the current matrix claimed - the C's
          ;; `update_window` invalidation for variable line heights.
          ;; Without it a shrink after a zoom skips exactly the rows the
          ;; zoom painted over. See the comment on the helper.
          (mark-invisible-current-rows! window current desired)
          (matrix-mark-current! current desired)
          (update-window-end! (current-display)))))

    (define (blank-glyph-row! window index desired-row)
      ;; Blank one row of WINDOW: the cells are written as spaces in the
      ;; default face - `update_window`'s "this row is not enabled" case,
      ;; which is `clear_end_of_line` across the row's whole width
      ;; (`dispnew.c`).
      ;;--------------------------------------------------------------
      ;; **The row index, not the row's `y`.** A row that was never built
      ;; - every row past the end of the buffer - still carries the y its
      ;; record was made with (0), so blanking from the record wiped the
      ;; window's first line once for every empty row.
      (let* ((y (+ (window-box-top window)
                   (* index (frame-char-height (window-frame window)))))
             (metrics (face-metrics (current-display) #f)))
        (clear-end-of-line-row! (current-display) window index y
                                (window-box-left window)
                                (window-box-width window)
                                (face->attribute 'default)
                                metrics)))

    (define (%margin-glyph-vector display attrs token width text)
      ;; WIDTH cells for one margin area: TEXT's characters as glyphs,
      ;; starting at the area's left edge and clipped to its width, and
      ;; spaces for the rest. GNU Emacs's margin area is a row-sized
      ;; glyph array whose blanks are space glyphs and whose string is
      ;; `display_string`'s; this builds the same cells at draw time.
      ;;--------------------------------------------------------------
      (let* ((vec (make-vector width))
             (i 0)
             (col 0))
        (when text
          (let loop ((k 0))
            (when (< k (string-length text))
              (let* ((ch (string (string-ref text k)))
                     (w (max 1 (face-text-width display attrs ch))))
                (if (> (+ col w) width)
                    #f
                    (begin
                      (vector-set! vec i
                                   (make-glyph ch token w 'char #f 0))
                      (set! i (+ i 1))
                      (set! col (+ col w))
                      (loop (+ k 1))))))))
        (let fill ((j i))
          (when (< j width)
            (vector-set! vec j
                         (make-glyph " " token
                                     (max 1 (face-text-width display attrs " "))
                                     'char #f 0))
            (fill (+ j 1))))
        vec))

    (define (draw-row-margins! window row)
      ;; Draw the window's left and right margin areas for ROW - the
      ;; blanks and the `(margin SIDE STRING)' text. Emacs draws them as
      ;; glyphs in the row's margin areas (`display_row`); here they are
      ;; built into a small vector and handed to the backend as a run
      ;; `write-glyphs!` already knows how to write, with the area name
      ;; so the backend clips to the margin rather than to the text box.
      ;;--------------------------------------------------------------
      ;; **WINDOW may be #f**: `update-window!` writes a frame matrix
      ;; row (the mode line's, the continuation marker's) with no window,
      ;; and that row has no margins.
      (when window
       (let* ((display (current-display))
              (lc (%window-left-margin-cols window))
              (rc (%window-right-margin-cols window)))
        (when (or (> lc 0) (> rc 0))
          (let* ((unit (car (display-cell-size display)))
                 (attrs (merge-face-ref 'margin (face-attributes-empty)))
                 (token (lookup-face display attrs))
                 (left (glyph-row-left-margin-text row))
                 (right (glyph-row-right-margin-text row)))
            (when (> lc 0)
              (write-glyphs! display window row 'left-margin
                             (- (window-box-left window) (* lc unit))
                             (%margin-glyph-vector display attrs token lc left)
                             lc))
            (when (> rc 0)
              (write-glyphs! display window row 'right-margin
                             (+ (window-box-left window)
                                (window-box-width window))
                             (%margin-glyph-vector display attrs token rc right)
                             rc)))))))

    (define (draw-glyph-row! window row)
      ;; Draw a built row: one `write-glyphs!` per run of glyphs that share
      ;; a face - the C's `fill_glyph_string` run rule, which is exactly
      ;; "same face_id".
      ;;
      ;; The glyphs of a `<glyph-row>` are one per buffer column and each
      ;; carries its own face token, so the runs are found here rather
      ;; than in the face machinery - which is the point: no property
      ;; lookup, no face merge, no realization on the draw path.
      ;;
      ;; Three things GNU Emacs's `update_window` does with a row that
      ;; this has to do too, and each was a visible bug when it did not:
      ;;
      ;;  * **a run is drawn at its own column**, so a row does not paint
      ;;    each run over the last one;
      ;;  * **the cells past the end of the text are blanked**, because a
      ;;    terminal's `addstr` writes only what it is handed - "the new
      ;;    row is shorter than the old one" (`dispnew.c:4960`). Without
      ;;    it a shorter row kept the previous one's tail, which is how
      ;;    visiting a second file left the first one's lines on screen;
      ;;  * **`$` or `\` goes in the last cell** when the row is cut off
      ;;    or continues, in the default face (`produce_special_glyphs`).
      ;;--------------------------------------------------------------
      (let* ((glyphs (glyph-row-glyphs row))
             (n (glyph-row-used row))
             (y (glyph-row-y row))
             (x0 (glyph-row-x row))
             (display (current-display))
             (width (window-box-width window))
             (box-left (window-box-left window))
             ;; **The window's box edge in pixels**, and no cell
             ;; reserved for a marker. Emacs cuts the text where the
             ;; next character would cross `it->last_visible_x' and puts
             ;; the special glyph *at that x*, letting its own (possibly
             ;; scaled) width overflow and clip. Reserving a frame cell
             ;; here put the marker in the last cell whatever size its
             ;; face was.
             (limit (+ box-left width))
             ;; `produce_special_glyphs` gives each marker its own
             ;; face-sized advance; a scaled or proportional default face
             ;; need not make `$' and `\' the same width.
             (truncation-glyph-width
              (max 1 (face-text-width display (default-face-attrs) "$")))
             (continuation-glyph-width
              (max 1 (face-text-width display (default-face-attrs) "\\"))))
        ;; **The row is handed over whole, and the backend splits it into
        ;; runs** - `write_glyphs`' argument list, `(w, row, string, area,
        ;; len)`. The split moved out of here when the interface was
        ;; re-shaped: Emacs has it below the boundary (`fill_glyph_string`
        ;; for a window system, `tty_write_glyphs_1`'s own loop for a
        ;; terminal), and a redisplay that split for both back ends had an
        ;; opinion it should not have had.
        (draw-row-margins! window row)
        (when (> n 0)
          (write-glyphs! (current-display) window row 'text x0 glyphs n))
        ;; the cells past the text, blanked in the default face
        (let ((end (+ x0 (let sum ((i 0) (n2 0))
                            (if (>= i n) n2
                                (sum (+ i 1)
                                     (+ n2 (glyph-pixel-width
                                            (vector-ref glyphs i)))))))))
          ;; **The row's own height.** A synthesized frame-metric row
          ;; cleared only `FRAME_LINE_HEIGHT` pixels of a scaled row's
          ;; tail, leaving the rest of the old line under it - the
          ;; "cleared to the end of the line at the wrong zoom level"
          ;; sliver. `clear_end_of_line` clears the row's whole
          ;; rectangle.
          (when (< end limit)
            (clear-end-of-line-row! (current-display) window 0 y end
                                    (- limit end)
                                    (face->attribute 'default)
                                    (cons (glyph-row-ascent row)
                                          (- (glyph-row-height row)
                                             (glyph-row-ascent row))))))
        ;; The left truncation glyph, when the row was drawn one cell in
        ;; from the window's left edge - what `display-window!` does for
        ;; an hscrolled line. `$` fills the cell at the hscroll column
        ;; rather than pushing the text right (`insert_left_trunc_glyphs`,
        ;; `xdisp.c:23908`). The test is in pixels: `x0` is the row's
        ;; pixel x, so comparing it with the body's *cell* column drew a
        ;; `$` in every window that did not start at column 0.
        (when (and (zero? (window-left-fringe-width window))
                   (> x0 box-left))
          (draw-special-glyph! window row box-left "$"))
        ;; **The special glyph follows the text, at the face's size.**
        ;; `display_line` cuts the row where the next character would
        ;; cross `last_visible_x` and calls `produce_special_glyphs`
        ;; there; a continued row is then filled with continuation
        ;; glyphs to the row's edge (`xdisp.c:26411`), so a
        ;; `text-scale-mode` buffer shows scaled `\`s across the gap, not
        ;; one frame-sized glyph in the last cell.
        ;; **The fringes are a gutter, so the glyph does not eat text.**
        ;; `init_iterator` subtracts the continuation glyph's width from
        ;; `last_visible_x` only when the window has *no* right fringe
        ;; (`xdisp.c:3510`); with one, the marker is a fringe bitmap and
        ;; the text uses the whole text area. A terminal has no fringes
        ;; and keeps the `$`/`\` glyphs.
        (when (zero? (window-right-fringe-width window))
          (let ((end (+ x0 (let sum ((i 0) (n2 0))
                              (if (>= i n) n2
                                  (sum (+ i 1)
                                       (+ n2 (glyph-pixel-width
                                              (vector-ref glyphs i))))))))
                (token (face->attribute 'default)))
            (cond ((glyph-row-continued? row)
                   (let ((advance continuation-glyph-width))
                     (let loop ((x end))
                       (when (< x limit)
                         (draw-special-glyph! window row x "\\")
                         (loop (+ x advance))))))
                  ((glyph-row-truncated-on-right? row)
                   (draw-special-glyph! window row
                                        (min end (- limit truncation-glyph-width))
                                        "$")))))
        ;; The gutters, in the fringe face: a curved arrow at the end of a
        ;; continued line and at the start of the row that continues it.
        (draw-row-fringes! window row)))

    (define (%clear-end-of-line-row!-1 display window index y x width token metrics)
      ;; Blank [X, X+WIDTH) - in display units - of the row at pixel Y:
      ;; GNU Emacs's `clear_end_of_line (w, row, area, x)`, whose backend
      ;; takes the row's y from `row` and the width from `window_box_width
      ;; (w, area)`. This tree's callers have the y and the width
      ;; already, so the row is synthesised with the frame's metrics, as
      ;; `write-run!` does.
      ;;--------------------------------------------------------------
      (when (> width 0)
        (let* ((metrics metrics))
          (clear-end-of-line! display window
                              (make-glyph-row (vector) 0 x y width
                                              (car metrics)
                                              (+ (car metrics) (cdr metrics))
                                              x x #f)
                              'text x width token))))
    (define clear-end-of-line-row!
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed clauses avoid a rest list per row.
      (case-lambda
       ((display window index y x width token)
        (%clear-end-of-line-row!-1 display window index y x width token
                                   (face-metrics display #f)))
       ((display window index y x width token metrics)
        (%clear-end-of-line-row!-1 display window index y x width token metrics))))

    (define (fill-row-pixel-remainder! window y face)
      ;; The frame's last *partial* cell of WINDOW's row at pixel Y:
      ;; GNU Emacs's `fill_stretch_glyph` lets the row's last glyph take
      ;; the pixels between the last whole cell and the frame's edge.
      ;; The mode line and the tab line are padded to whole cells, so
      ;; their last run ends at `window-width` cells; this paints the
      ;; fewer-than-one-cell remainder in the row's face. Without it a
      ;; frame whose width is not a multiple of the character width - a
      ;; 461-pixel window at 8-pixel cells, 57 columns and 5 pixels -
      ;; showed the frame's background there, and the bar looked short
      ;; by up to a cell (Chris: "half a dozen pixels").
      ;;--------------------------------------------------------------
      ;; **The leftover is the window's *pixel* width modulo the cell**,
      ;; not `pixel-width - width-in-cells x unit`: a window whose column
      ;; count rounds up (461 pixels at 8-pixel cells is 58 columns) has
      ;; `width x unit` past the edge, and the paint has to land on the
      ;; last whole cell's edge regardless of what the count says.
      (let* ((display (current-display))
             (unit (car (display-cell-size display)))
             (used (* (quotient (window-pixel-width window) unit) unit))
             (gap (- (window-pixel-width window) used)))
        (when (> gap 0)
          ;; **Clipped to the frame, not to the window's text box**: the
          ;; mode line and tab line run the window's whole width, and
          ;; that includes the scroll bar's columns; the box's right edge
          ;; is left of the remainder, so a window-clipped fill is cut to
          ;; nothing.
          (clear-end-of-line-row! display #f 0 y
                                  (+ (* (window-left window) unit) used)
                                  gap
                                  (face->attribute face)))))

    (define (fill-line-end-row! display window index y x width token . args)
      ;; Fill [X, X+WIDTH) of the row at pixel Y so that the *line* carries
      ;; TOKEN to its edge. X and WIDTH are in *cells* here - they come
      ;; from the window's column geometry - and are converted to the
      ;; display's units for the backend.
      ;;
      ;; GNU Emacs's `extend_face_to_end_of_line` (`xdisp.c:24379`) is
      ;; called while the row is built, so its padding is glyphs; the two
      ;; rows that are cleared at draw time rather than built - a row past
      ;; the end of the buffer and the echo area's - have to be filled the
      ;; same way, or they keep the terminal's own colours where the rest
      ;; of the line has the face's. On a window system `clear-end-of-line!`
      ;; paints the background, which is the same result; on a terminal it
      ;; emits `ce`, which erases under whatever colours are current - not
      ;; the face's - so the cells have to be written.
      ;;--------------------------------------------------------------
      (let ((unit (car (display-cell-size display))))
        (when (> width 0)
          (if (window-system-display? display)
              (clear-end-of-line-row! display window index y
                                      (* x unit) (* width unit) token
                                      (if (pair? args) (car args) #f))
              (write-run! display (list (make-string width #\space))
                          y x token)))))

    ;; **The fragment row and glyph vector are reused.** `write-glyphs!`
    ;; consumes them synchronously - the three backends only read glyphs
    ;; and the row's metrics before returning - so one scratch vector and
    ;; one row per process serve every `write-run!` call. Building fresh
    ;; `<glyph>` records and one-character strings for every cell of a
    ;; mode line was ~70 KB per redisplay, the largest remaining draw
    ;; allocation; GNU Emacs's fragment writes reuse its glyph storage
    ;; likewise.
    (define %write-run-glyphs (vector))
    (define %write-run-row #f)
    (define %write-run-char-cache (make-vector 256 #f))

    (define (write-run-char-string ch)
      ;; The one-character string for CH, cached for code points below
      ;; 256 (where every ordinary mode-line character lives); the glyph
      ;; record holds this string, as `char-display-glyph` does for buffer
      ;; cells.
      ;;--------------------------------------------------------------
      (let ((code (char->integer ch)))
        (if (< code 256)
            (or (vector-ref %write-run-char-cache code)
                (let ((s (string ch)))
                  (vector-set! %write-run-char-cache code s)
                  s))
            (string ch))))

    (define (write-run! display glyphs y x token)
      ;; Draw a fragment - a list of strings, one per run - at Y and cell
      ;; column X in TOKEN: a one-run `write-glyphs!`. The backends split
      ;; by face themselves; here every glyph carries TOKEN, as before.
      ;;--------------------------------------------------------------
      (let* ((unit (car (display-cell-size display)))
             (n (let loop ((rest glyphs) (n 0))
                  (cond ((null? rest) n)
                        ((string? (car rest))
                         (loop (cdr rest) (+ n (string-length (car rest)))))
                        (else (loop (cdr rest) (+ n 1)))))))
        (unless (>= (vector-length %write-run-glyphs) n)
          (set! %write-run-glyphs
                (make-vector (max n 128) #f)))
        (let fill ((rest glyphs) (i 0))
          (cond
           ((null? rest) #f)
           ((string? (car rest))
            (let* ((s (car rest))
                   (len (string-length s)))
              (if (= len 1)
                  (let ((g (or (vector-ref %write-run-glyphs i)
                               (let ((new (make-glyph s token unit
                                                      glyph-type-char #f 0)))
                                 (vector-set! %write-run-glyphs i new)
                                 new))))
                    (set-glyph-char! g s)
                    (set-glyph-face-id! g token)
                    (set-glyph-pixel-width! g unit)
                    (set-glyph-type! g glyph-type-char)
                    (set-glyph-padding! g #f)
                    (set-glyph-voffset! g 0))
                  (let loop ((k 0))
                    (when (< k len)
                      (let* ((idx (+ i k))
                             (ch (string-ref s k))
                             (cell (write-run-char-string ch))
                             (g (or (vector-ref %write-run-glyphs idx)
                                    (let ((new (make-glyph cell token unit
                                                           glyph-type-char #f 0)))
                                      (vector-set! %write-run-glyphs idx new)
                                      new))))
                        (set-glyph-char! g cell)
                        (set-glyph-face-id! g token)
                        (set-glyph-pixel-width! g unit)
                        (set-glyph-type! g glyph-type-char)
                        (set-glyph-padding! g #f)
                        (set-glyph-voffset! g 0))
                      (loop (+ k 1)))))
              (fill (cdr rest) (+ i len))))
           (else
            (let ((g (or (vector-ref %write-run-glyphs i)
                         (let ((new (make-glyph (car rest) token unit
                                                glyph-type-char #f 0)))
                           (vector-set! %write-run-glyphs i new)
                           new))))
              (set-glyph-char! g (car rest))
              (set-glyph-face-id! g token)
              (set-glyph-pixel-width! g unit)
              (set-glyph-type! g glyph-type-char)
              (set-glyph-padding! g #f)
              (set-glyph-voffset! g 0))
            (fill (cdr rest) (+ i 1)))))
        (when (> n 0)
          ;; **The fragment's row carries the frame's metrics.** The
          ;; baseline a run is drawn on and the height its background
          ;; fills come from the row (`compute_line_metrics` writes
          ;; `row->ascent`/`row->height` before the row is drawn), and a
          ;; fragment has not been through that walk; it is one line of
          ;; the frame's font.
          (let ((metrics (face-metrics display #f)))
            (unless %write-run-row
              (set! %write-run-row
                    (make-glyph-row (vector) 0 (* x unit) y (max 1 n)
                                    (car metrics)
                                    (+ (car metrics) (cdr metrics))
                                    (* x unit) (* x unit) #f)))
            (let ((row %write-run-row))
              (set-glyph-row-used! row n)
              (set-glyph-row-x! row (* x unit))
              (set-glyph-row-y! row y)
              (set-glyph-row-pixel-width! row (max 1 n))
              (set-glyph-row-ascent! row (car metrics))
              (set-glyph-row-height! row (+ (car metrics) (cdr metrics)))
              (write-glyphs! display #f row 'text (* x unit)
                             %write-run-glyphs n))))))

    (define (row->pixel-y row)
      ;; The pixel y of screen row ROW, counting from the frame's top, as
      ;; the sum of the heights of the rows above it.
      ;;
      ;; **This is only right for rows that have never been laid out** -
      ;; the mode line, the echo area, a window border, and a window that
      ;; has not been drawn yet. The text rows are drawn by the walk in
      ;; `render-line-rows!`, which has their real heights and gives each
      ;; its own y. Emacs has the same split: `it->current_y` for text,
      ;; and `row->y` recorded once a row has been laid out.
      ;;
      ;; **A row is a *cell*, and a cell is `FRAME_LINE_HEIGHT` pixels** -
      ;; not `line-height`, which answers in this redisplay's own unit (1
      ;; on a windowed display, where a row is 20 pixels of real font).
      ;; `write-glyphs!` takes a pixel y, so multiplying by the redisplay
      ;; unit put the mode line at row 22 *pixels* from the top instead of
      ;; 440 - near the top of the window, which is exactly what Chris
      ;; saw: "it shows the mode line at the top".
      ;;--------------------------------------------------------------
      (* row (cdr (display-cell-size (current-display)))))

    ;;----------------------------------------------------------------
    ;; The mode line's text properties
    ;;
    ;; GNU Emacs's `format-mode-line` answers a *propertized* string:
    ;; the buffer name carries `mode-line-buffer-id`, and a theme that
    ;; sets that face colours it. Scheme's `substring` and
    ;; `string-append` do not carry a string's properties the way
    ;; Emacs's do, so the truncation and padding that fit the line to
    ;; the window go through these two - without them the whole line
    ;; was plain by the time it reached the display, which is why the
    ;; buffer name was drawn like the rest of the mode line.
    ;;------------------------------------------------------------------

    (define (mode-line-substring str start end)
      ;; GNU Emacs's `substring` keeps text properties ("The value is a
      ;; copy of SUBSTRING's elements; its properties are copied") -
      ;; `text_property_list` and `add_text_properties_from_list` moved
      ;; with the C's own range, so the triples are absolute and the
      ;; copy's offset is START.
      ;;--------------------------------------------------------------
      (if (not (string-intervals str))
          ;; No interval tree: the substring already carries every
          ;; property there is (none). `text-property-list` would have
          ;; walked `validate-interval-range` and built a range list only
          ;; to hand it to `add-text-properties-from-list` with nothing in
          ;; it - the literal elements of the default mode line hit this
          ;; on every redisplay.
          (substring str start end)
          (let ((copy (substring str start end)))
            (add-text-properties-from-list copy
                                           (text-property-list str start end #f)
                                           (- start))
            copy)))

    (define (mode-line-truncate str width)
      ;; `truncate-line` at the mode line, keeping its text properties.
      ;;--------------------------------------------------------------
      (cond ((<= (string-length str) width) str)
            ((<= width 0) "")
            (else (mode-line-substring str 0 width))))

    (define (mode-line-pad str width)
      ;; `pad-line` at the mode line, keeping its text properties:
      ;; `concat` rather than `string-append` because only `concat` is
      ;; `fns.c`'s and copies the pieces' properties.
      ;;--------------------------------------------------------------
      (let ((len (string-length str)))
        (if (< width len)
            (mode-line-truncate str width)
            (concat str (make-string (- width len) #\space)))))

    (define (%mode-line-face-runs line)
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; tenth pass).** `line` as runs of `(FROM TO FACE)` - what
      ;; `draw-mode-line!` needs. The walk is a direct forward walk of the
      ;; string's interval tree, merging adjacent runs of the same face.
      ;; It used to call `text-property-list` (which built a triple list
      ;; per interval in reverse and then reversed it), `reverse` it and
      ;; build the runs through a second reversed list - ~4 KB for an
      ;; 80-column mode line of 16 intervals. Gaps with no properties and
      ;; runs whose effective `face` is equal are merged so the runs are
      ;; the same maximal face runs the character walk produced.
      ;;--------------------------------------------------------------
      (let* ((len (string-length line))
             (root (string-intervals line)))
        (if (or (not root) (<= len 0))
            (if (> len 0) (list (list 0 len #f)) '())
            (let loop ((i (find-interval root 0)) (pos 0) (acc '()))
              (if (or (not i) (>= pos len))
                  (let ((acc (if (< pos len)
                                 (cons (list pos len #f) acc)
                                 acc)))
                    (reverse acc))
                  (let* ((i-pos (max pos (interval-position i)))
                         (i-end (min len (+ (interval-position i)
                                            (interval-length i))))
                         (face (textget (interval-plist i) 'face))
                         (acc (if (> i-pos pos)
                                  (cons (list pos i-pos #f) acc)
                                  acc))
                         (acc (if (and (pair? acc)
                                       (eq? (caddr (car acc)) face))
                                  (let ((prev (car acc)))
                                    (set-car! (cdr prev) i-end)
                                    acc)
                                  (cons (list i-pos i-end face) acc))))
                    (loop (next-interval i) i-end acc)))))))

    (define (%draw-mode-line!-1 line base row-y x0 mouse-arg)
      ;; DRAW LINE at X0 in BASE, one `write-glyphs!` per run of equal
      ;; `face` text property, merged onto BASE - GNU Emacs's
      ;; `display_mode_element` drawing each run with
      ;; `face_at_string_position` under the mode line's face id. A run
      ;; with no face is the mode line's own.
      ;;
      ;; A run whose face carries `:box` also gets `draw-box!` around it.
      ;; **The box's vertical edges are only where the boxed region
      ;; begins and ends**, which is Emacs's `start_of_box_run_p` and
      ;; `end_of_box_run_p`: `restore_face_box_flags` (`xdisp.c:7426`)
      ;; sets the start only when the *previous* face had no box, so a
      ;; run of adjacent boxed faces - a mode line's buffer name over the
      ;; mode-line face, say - is one box and not a row of them.
      ;;
      ;; **The fifth argument is the mouse-face run under the pointer**,
      ;; `(BEG END VALUE)`, when this line is the one being hovered:
      ;; those characters are drawn with VALUE merged over the face they
      ;; already have, which is `face_at_string_position` with MOUSE true
      ;; and the glyph's own face as the base (`xdisp.c:36955`). A run
      ;; of text is therefore split where the hover begins and ends, and
      ;; each piece is drawn as its own run.
      ;;--------------------------------------------------------------
      (let* ((mouse mouse-arg)
             (m-beg (and mouse (car mouse)))
             (m-end (and mouse (cadr mouse)))
             (m-value (and mouse (caddr mouse)))
             (len (string-length line))
             (runs (%mode-line-face-runs line))
             ;; The runs split at the hover's edges. A run that the hover
             ;; does not touch stays one piece, which is the ordinary
             ;; mode line with no pointer on it.
             (segments
              (let loop ((rest runs) (acc '()))
                (if (null? rest)
                    acc
                    (let* ((run (car rest))
                           (i (car run))
                           (j (cadr run))
                           (face (caddr run)))
                      (loop (cdr rest)
                            (append
                             acc
                             (if (and mouse (< (max i m-beg) (min j m-end)))
                                 (let ((mid-beg (max i m-beg))
                                       (mid-end (min j m-end)))
                                   (append
                                    (if (< i mid-beg)
                                        (list (list i mid-beg face #f))
                                        '())
                                    (list (list mid-beg mid-end face #t))
                                    (if (< mid-end j)
                                        (list (list mid-end j face #f))
                                        '())))
                                 (list (list i j face #f)))))))))
             ;; **The base merge, base token, and every repeated face's
             ;; token/box are computed once per line.** `merge-face-ref`
             ;; and `face->attribute` build fresh attribute lists (a
             ;; `mode-line-active` token was ~3.5 KB), and a mode line
             ;; has many runs with the same face or no face at all; the
             ;; old map asked for the base merge and token once per run,
             ;; which was the bulk of `draw-mode-line!`'s allocation.
             (base-ref (merge-face-ref base '()))
             (seg-cache '())
             (face-info
              (lambda (face lit?)
                (let ((key (cons lit? face)))
                  (let find ((entries seg-cache))
                    (cond
                     ((null? entries)
                      (let* ((from-ref
                              (if lit?
                                  (merge-face-ref m-value (if face face '()))
                                  (if face (merge-face-ref face '()) '())))
                             (attrs (merge-face-vectors from-ref base-ref))
                             (box (let ((v (attribute-value attrs ':box)))
                                    (and (not (eq? v
                                                   *undefined-face-attribute*))
                                         v)))
                             (token (cond
                                     (lit? (face->attribute from-ref base))
                                     (face (face->attribute face base))
                                     (else (face->attribute base base))))
                             (info (list attrs box token)))
                        (set! seg-cache (cons (cons key info) seg-cache))
                        info))
                     ((equal? (caar entries) key) (cdar entries))
                     (else (find (cdr entries))))))))
             ;; The token and the box of each piece, once: the same
             ;; work either side of a hover boundary, and the box of the
             ;; *next* piece is what closes the previous one.
             (prepared
              (map (lambda (seg)
                     (let* ((face (caddr seg))
                            (lit? (cadddr seg))
                            (info (face-info face lit?))
                            (box (cadr info))
                            (token (caddr info)))
                       (list (car seg) (cadr seg) token box lit?)))
                   segments)))
        (let loop ((rest prepared) (prev-boxed? #f) (prev-lit? #f))
          (when (pair? rest)
            (let* ((piece (car rest))
                   (i (car piece))
                   (j (cadr piece))
                   (token (caddr piece))
                   (box (cadddr piece))
                   (lit? (list-ref piece 4))
                   (next (if (pair? (cdr rest)) (cadr rest) #f))
                   (next-boxed? (and next (cadddr next) #t))
                   (next-lit? (and next (list-ref next 4)))
                   ;; `pgtk_draw_glyph_string` (`pgtkterm.c:2048`): the
                   ;; box's vertical edges are where the boxed *run*
                   ;; begins and ends, **and a mouse-face run always gets
                   ;; them** - `(hl == DRAW_MOUSE_FACE && (prev == NULL
                   ;; || prev->hl != s->hl))`. The mode line's own face
                   ;; has a box too, so without the second rule a
                   ;; highlight inside the line's box lost its left and
                   ;; right edges and drew only the top and bottom ones.
                   (left? (or (and (not prev-boxed?) #t)
                              (and lit? (not prev-lit?))))
                   (right? (or (and (not next-boxed?) #t)
                               (and lit? (not next-lit?)))))
              ;; **Host optimization (not in Emacs; DEPARTURES.md,
              ;; 2026-12-23, "concat's interval tree built once" section).**
              ;; The run's characters only: its face and box were read
              ;; above, and `write-run!` is handed the resolved TOKEN, so
              ;; copying the run's text properties here (via
              ;; `mode-line-substring`) was pure allocation on every
              ;; redisplay - the mode line's many runs each copied their
              ;; interval tree to have it ignored.
              (write-run! (current-display)
                          (list (substring line i j))
                          row-y (+ x0 i)
                          token)
              (when box
                (draw-box! (current-display) box token (+ x0 i) row-y
                           (- j i)
                           (cdr (display-cell-size (current-display)))
                           left? right?))
              (loop (cdr rest) (and box #t) (and lit? #t)))))
        ;; **`write_row`'s last three lines, which apply to any row.** A
        ;; mode line that fills the window arms the terminal's wrap;
        ;; `cmplus` books that as "moved to the next row", so `cm` ends
        ;; one row below the picture and every later `cursor_to` is off
        ;; by one. GNU Emacs ends `write_row` with `cursor_to (f, vpos,
        ;; 0)` for exactly this, and the mode line goes through
        ;; `write_row` there as well. Measured, without it a 23-row
        ;; frame drew 62.
        (cursor-to! (current-display) #f row-y x0)))
    (define draw-mode-line!
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed clauses avoid a rest list per drawn line.
      (case-lambda
       ((line base row-y x0) (%draw-mode-line!-1 line base row-y x0 #f))
       ((line base row-y x0 mouse) (%draw-mode-line!-1 line base row-y x0 mouse))))

    (define (reconsider-clip-changes! window)
      ;; GNU Emacs's `reconsider_clip_changes` (`xdisp.c:17293'):
      ;;
      ;;   if (b->clip_changed
      ;;       && w->window_end_valid
      ;;       && w->current_matrix->buffer == b
      ;;       && w->current_matrix->zv == BUF_ZV (b)
      ;;       && w->current_matrix->begv == BUF_BEGV (b))
      ;;     b->clip_changed = false;
      ;;
      ;; What it decides: a narrowing that was undone before redisplay
      ;; (`save-restriction` around parsing, as Eshell's argument parser
      ;; does) left the bounds the window's matrix was built from, so
      ;; there is nothing to redraw and the flag is cleared. Only when
      ;; the bounds really differ does the window have to be rebuilt.
      ;;--------------------------------------------------------------
      (let ((buffer (window-buffer window)))
        (when (and buffer
                   (buffer-clip-changed buffer)
                   (%window-end-valid? window)
                   (eq? (window-last-buffer window) buffer)
                   (window-last-begv window)
                   (window-last-zv window)
                   (= (window-last-begv window) (buffer-begv buffer))
                   (= (window-last-zv window) (buffer-zv buffer)))
          (set!buffer-clip-changed buffer #f))))

    (define (window-matrix-valid? window)
      ;; Whether the window's glyph matrices still describe what should be
      ;; on the screen, so that this redisplay can leave them alone.
      ;;
      ;; GNU Emacs's version of this question is two: `window_outdated`
      ;; (`window.c:231`) for the buffer, and `current_matrix_up_to_date_p`
      ;; (`xdisp.c:20576`) for everything else - the window's size, its
      ;; start, the horizontal scroll, and whether a redisplay has been
      ;; forced. When both say yes, `redisplay_window` runs
      ;; `try_cursor_movement` or `try_window_reusing_current_matrix` and
      ;; builds nothing: a `C-n` in the middle of a window costs a cursor
      ;; repaint.
      ;;--------------------------------------------------------------
      (reconsider-clip-changes! window)
      (let ((buffer (window-buffer window)))
        (and (not (windows-or-buffers-changed?))
           (not (frame-garbaged-p (window-frame window)))
           (not (window-outdated? window))
           ;; `current_matrix_up_to_date_p`'s `!current_buffer->clip_changed'
           ;; (`xdisp.c:20589'), and the matrix's recorded bounds against
           ;; the buffer's - so a window showing a buffer another window
           ;; already redrew for the same narrowing cannot look fresh when
           ;; its own matrix was built from the old bounds.
           (or (not buffer) (not (buffer-clip-changed buffer)))
           (or (not buffer)
               (and (window-last-begv window)
                    (= (window-last-begv window) (buffer-begv buffer))
                    (= (window-last-zv window) (buffer-zv buffer))))
           ;; `w->start`: the same position the rows were built from. The
           ;; marker follows edits, so this only means anything together
           ;; with the ticks above - and `set-window-start!` can move it
           ;; with no buffer change at all (`recenter`).
           (let ((start (%window-start window)))
             (and start
                  (= (marker-position start) (window-last-start window))))
           (= (window-body-width window) (window-last-width window))
           (= (window-body-height window) (window-last-height window))
           (= (%window-hscroll window) (window-last-hscroll window))
           ;; **The region needs no question of its own here.** It is an
           ;; overlay of the window's now
           ;; (`redisplay--update-region-highlight`), and
           ;; `redisplay--update-region-highlight` moving it raises
           ;; `OVERLAY_MODIFF`, which is the `window-outdated?` tick
           ;; compared above.
           )))

    (define (mark-window-display-accurate-1 window accurate-p)
      ;; GNU Emacs's `mark_window_display_accurate_1` (`xdisp.c:18304`):
      ;; "Mark the display of leaf window W as accurate or inaccurate. If
      ;; ACCURATE_P, mark display of W as accurate. If !ACCURATE_P,
      ;; arrange for W to be redisplayed the next time
      ;; `redisplay_internal` is called."
      ;;
      ;; **The inaccurate direction is not optional once the redisplay
      ;; skips windows.** `redraw_frame` (`dispnew.c:3212`) clears the
      ;; surface and then ends with `mark_window_display_accurate
      ;; (FRAME_ROOT_WINDOW (f), 0)`, because a matrix that was built
      ;; against a screen which has since been wiped is not a matrix the
      ;; screen holds - and the C says so by zeroing the two ticks. A
      ;; renderer that wipes the screen and skips the windows whose ticks
      ;; still match paints nothing at all: measured, the file was on
      ;; screen, a second redisplay cleared it, and the buffer stayed
      ;; blank until a resize changed the window's size and forced a
      ;; rebuild.
      ;;
      ;; `w->last_had_star` and the `prevent_redisplay_optimizations_p`
      ;; reset are not carried - nothing here reads them. The
      ;; `clip_changed` reset and the matrix's recorded BEGV/ZV *are*:
      ;; `b->clip_changed = false`, `current_matrix->begv = BUF_BEGV (b)`
      ;; and `->zv = BUF_ZV (b)` (`xdisp.c:18320`, `:18334-18335`), which
      ;; is what `reconsider-clip-changes!` compares against.
      ;;--------------------------------------------------------------
      (let ((buffer (window-buffer window)))
        (set!window-last-modified
         window (if (and accurate-p buffer)
                    (buffer-modified-tick buffer)
                    ;; "W->last_modified = accurate_p ? BUF_MODIFF (b) : 0"
                    ;; - and a fresh buffer's tick is 1, so 0 is behind it.
                    0))
        (set!window-last-overlay-modified
         window (if (and accurate-p buffer)
                    (buffer-overlay-modified-tick buffer)
                    0))
        ;; `b->clip_changed = false' (`xdisp.c:18320'): the window now
        ;; shows the buffer's current restrictions, so the flag has done
        ;; its job. An inaccurate marking leaves the recorded bounds
        ;; clear, so `reconsider-clip-changes!' will not trust them.
        (unless accurate-p
          (set!window-last-begv window #f)
          (set!window-last-zv window #f))
        ;; The mode line row goes the same way: a frame whose surface was
        ;; just wiped has no row of ours on the screen, whatever was drawn
        ;; on it before.
        (unless accurate-p
          (set!window-last-mode-line window #f))
        ;; ...and so does the tab line's. **A cache is only good while the
        ;; screen still holds what it records**, and a window that has been
        ;; switched to another buffer - so that `window-wants-tab-line` is
        ;; false for a while and nothing redraws the row - comes back with
        ;; its old record intact. Without this the tab line row stayed
        ;; blank after `C-x <right>' `C-x <left>' when the formatted line
        ;; happened to be the same string it had been, which is the common
        ;; case for a window cycling between two buffers.
        (unless accurate-p
          (set!window-last-tab-line window #f))
        (when accurate-p
          (when buffer
            (set!buffer-clip-changed buffer #f)
            ;; `BUF_UNCHANGED_MODIFIED = BUF_MODIFF`,
            ;; `BUF_OVERLAY_UNCHANGED_MODIFIED = BUF_OVERLAY_MODIFF`,
            ;; `BUF_BEG_UNCHANGED = BUF_GPT - BUF_BEG`,
            ;; `BUF_END_UNCHANGED = BUF_Z - BUF_GPT`
            ;; (`xdisp.c:18328-18331`). Everything the rows were built
            ;; from is current as of now, so the next modification's
            ;; `BUF_COMPUTE_UNCHANGED` can record the exact changed range
            ;; and `try_window_id` can reuse the rows outside it.
            (let* ((text (text-editor-text buffer))
                   (mod (buffer-text-modiff text))
                   ;; Only when no window that shows this buffer is still
                   ;; behind that modification: Emacs resets these fields
                   ;; after redisplaying every window of the buffer
                   ;; (`propagate_buffer_redisplay`), and a second window
                   ;; (or frame) still holding a pre-edit matrix needs the
                   ;; original changed range to run `try_window_id`.
                   (all-current?
                    (let fsloop ((fs (*frame-list*)))
                      (if (null? fs)
                          #t
                          (let wsloop ((ws (window-list (car fs) #t)))
                            (cond
                             ((null? ws) (fsloop (cdr fs)))
                             ((and (eq? (window-buffer (car ws)) buffer)
                                   (or (not (integer?
                                             (window-last-modified (car ws))))
                                       (< (window-last-modified (car ws)) mod)))
                              #f)
                             (else (wsloop (cdr ws)))))))))
              (when all-current?
                (set!buffer-text-unchanged-modiff text mod)
                (set!buffer-text-overlay-unchanged-modiff
                 text (buffer-text-overlay-modiff text))
                (set!buffer-text-beg-unchanged
                 text (- (buffer-text-gpt text) (buffer-text-base text)))
                (set!buffer-text-end-unchanged
                 text (- (buffer-text-z text) (buffer-text-gpt text)))))
            (set!window-last-begv window (buffer-begv buffer))
            (set!window-last-zv window (buffer-zv buffer)))
          (let ((start (%window-start window)))
            (set!window-last-buffer window buffer)
            (set!window-last-start window (and start (marker-position start)))
            (set!window-last-width window (window-body-width window))
            (set!window-last-height window (window-body-height window))
            (set!window-last-hscroll window (%window-hscroll window))
            ;; `w->last_point` - "if (w == XWINDOW (selected_window))
            ;; w->last_point = BUF_PT (b); else w->last_point =
            ;; marker_position (w->pointm)" (`xdisp.c:18352').
            (set!window-last-point window (window-point window))
            ;; and `w->last_mark`, -1 when the mark is not active
            ;; (`:18359'). Emacs records it for text conversion, and the
            ;; condition is the C's: the buffer's mark is set *and*
            ;; `mark-active`, with no transient-mark-mode question.
            (set!window-last-mark
             window (if (and (mark-active)
                             (marker-position (%mark-marker buffer)))
                        (marker-position (%mark-marker buffer))
                        -1))))))

    (define (mark-window-display-accurate windows accurate-p)
      ;; GNU Emacs's `mark_window_display_accurate` (`xdisp.c:18407`),
      ;; which walks the window tree rooted at its argument.
      ;;
      ;; **Departure**: Emacs hands it the root window and follows
      ;; `w->contents`/`w->next`; this tree's frame keeps a list of top
      ;; windows (`frame-windows`), so the walk takes that list and
      ;; recurses into `window-children`. Same leaves, same order.
      ;;--------------------------------------------------------------
      (for-each
       (lambda (window)
         (if (window-internal? window)
             (mark-window-display-accurate (window-children window)
                                           accurate-p)
             (mark-window-display-accurate-1 window accurate-p)))
       windows))

    ;;----------------------------------------------------------------
    ;; Mode-line text cache
    ;;
    ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
    ;; second pass).** `render-window-mode-line!` is called on every
    ;; redisplay, and the default mode line is formatted even when
    ;; nothing it shows has changed (typing inside one line changes
    ;; point but not the line number, percentage, flags or mode).
    ;; Formatting it allocates ~30 KB of strings and intervals per key.
    ;; GNU Emacs does not cache the string; it formats in C and compares
    ;; glyph rows. Here the format is expensive, so remember the text and
    ;; pad against a key of the inputs the built-in default format reads.
    ;; Every `%-mode-line-...-key` helper and `%mode-line-padded-line`
    ;; below exists only for this cache. Any customised format, position
    ;; construct or project-mode-line display bypasses the cache
    ;; (`%mode-line-string-key` answers #f), so its semantics are
    ;; unchanged.
    ;;------------------------------------------------------------------
    (define %mode-line-text-cache (make-weak-key-hash-table))

    (define (%mode-line-minor-modes-key buffer)
      ;; **Host cache key (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; second and fourth passes).** GNU Emacs formats the mode line in
      ;; C and has no cache; this key feeds `%mode-line-text-cache`.
      ;; Only active non-empty lighters are recorded, because an
      ;; inactive mode contributes no text to the formatted line and
      ;; allocating `(index "")` for every inactive entry was waste.
      (let loop ((entries (*minor-mode-alist*)) (index 0) (acc '()))
        (if (not (pair? entries))
            (reverse acc)
            (let* ((entry (car entries))
                   (lighter
                    (if (minor-mode-variable-true? buffer (car entry))
                        (minor-mode-lighter
                         (minor-mode-indicator-value buffer (cadr entry)))
                        #f)))
              (loop (cdr entries)
                    (+ index 1)
                    (if (or (not lighter)
                            (and (string? lighter)
                                 (string=? lighter "")))
                        acc
                        (cons (cons index lighter) acc)))))))

    (define (%mode-line-position-key buffer window)
      (let* ((line-mode (mode-line-symbol-value 'line-number-mode buffer))
             (col-mode (mode-line-symbol-value 'column-number-mode buffer))
             (size-mode (mode-line-symbol-value 'size-indication-mode buffer))
             (line-shown? (and line-mode (not (null? line-mode)) #t))
             (col-shown? (and col-mode (not (null? col-mode)) #t)))
        (list line-shown?
              col-shown?
              (and size-mode (not (null? size-mode)) #t)
              (if (and size-mode (not (null? size-mode)))
                  (- (buffer-z buffer) (buffer-beg buffer))
                  #f)
              (if (or line-shown? col-shown?)
                  (mode-line-line-number window)
                  #f)
              (if col-shown?
                  (call-with-values
                      (lambda ()
                        (scan-for-column buffer (window-point window) +inf.0))
                    (lambda (a col b c) col))
                  #f)
              (*mode-line-percent-position*)
              (*mode-line-position-line-format*)
              (*mode-line-position-column-format*)
              (*mode-line-position-column-line-format*)
              (*column-number-indicator-zero-based*))))

    (define (%mode-line-percent-key window)
      ;; The answers the four percentage constructs would print, as
      ;; numbers/words rather than formatted strings. The mode-line text
      ;; cache only needs to know whether they changed; formatting all four
      ;; to strings on every redisplay cost ~1.5 KB just to compare them.
      ;;--------------------------------------------------------------
      (let* ((ed (window-buffer window))
             (toppos (window-start window))
             (botpos (window-bottom-position window))
             (begv (buffer-beg ed))
             (zv (buffer-z ed))
             (text-z (buffer-text-z (text-editor-text ed)))
             (o (cond ((<= zv botpos)
                       (if (<= toppos begv) 'all 'bottom))
                      ((<= toppos begv) 'top)
                      (else
                       (percent99 (- toppos begv)
                                  (+ (- toppos begv) (- zv botpos))))))
             (p (if (<= (%window-end-pos window) (- text-z zv))
                    (if (<= toppos begv) 'all 'bottom)
                    (if (<= toppos begv)
                        'top
                        (percent99 (- toppos begv) (- zv begv)))))
             (P (if (<= zv botpos)
                    (if (<= toppos begv) 'all 'bottom)
                    (cons (if (< begv toppos) #t #f)
                          (percent99 (- botpos begv) (- zv begv)))))
             (q (if (and (<= toppos begv) (<= zv botpos))
                    'all
                    (let ((top-perc (if (<= toppos begv)
                                        0
                                        (percent99 (- toppos begv)
                                                   (- zv begv))))
                          (bot-perc (if (<= zv botpos)
                                        100
                                        (percent99 (- botpos begv)
                                                   (- zv begv)))))
                      (cons top-perc bot-perc)))))
        (list o p P q)))

    (define (%mode-line-string-key window)
      (let* ((buffer (window-buffer window))
             (fmt (window-mode-line-format window)))
        (if (not (and (eq? fmt %default-mode-line-format)
                      (eq? (*mode-line-position*) %mode-line-position-default)
                      ;; Any customisation of the position sub-formats
                      ;; could print `%l'/`%c' under modes our key does
                      ;; not track (or change the constructs); bypass.
                      (equal? (*mode-line-percent-position*) '(-3 "%p"))
                      (equal? (*mode-line-position-line-format*) '(" L%l"))
                      (equal? (*mode-line-position-column-format*) '(" C%c"))
                      (equal? (*mode-line-position-column-line-format*)
                              '(" (%l,%c)"))
                      (not (let ((v (mode-line-symbol-value
                                     'project-mode-line buffer)))
                             (and v (not (null? v)))))))
            #f
            (let* ((dir (buffer-local-value buffer 'default-directory "/"))
                   (text (text-editor-text buffer))
                   (narrowed? (or (> (buffer-begv buffer) (buffer-text-base text))
                                  (< (buffer-zv buffer) (buffer-text-z text)))))
              (list (%mode-line-percent-key window)
                    (buffer-modified-p buffer)
                    (buffer-read-only? buffer)
                    (text-editor-buffer-name buffer)
                    (buffer-local-value buffer 'buffer-file-coding-system
                                        'utf-8-unix)
                    (keyboard-coding-system)
                    (terminal-coding-system)
                    (graphical-frame?)
                    (file-remote-p dir)
                    (mode-name buffer)
                    (buffer-local-value buffer 'mode-line-process #f)
                    (if (buffer-narrowed-p) #t #f)
                    (and narrowed? #t)
                    (%mode-line-minor-modes-key buffer)
                    (%mode-line-position-key buffer window)
                    (*mode-line-misc-info*)
                    (*global-mode-string*))))))

    (define (%mode-line-padded-line window width)
      (let* ((key (%mode-line-string-key window)))
        (if (not key)
            (mode-line-pad
             (mode-line-truncate
              (parameterize ((*old-selected-window* (selected-window))
                             (*selected-window-override* window))
                (mode-line-string window))
              width)
             width)
            (let* ((entry (hashq-ref %mode-line-text-cache window))
                   (hit? (and entry (equal? key (car entry)))))
              (if (and hit? (= width (caddr entry)))
                  (cadddr entry)
                  (let* ((raw (if hit?
                                  (cadr entry)
                                  (parameterize
                                      ((*old-selected-window* (selected-window))
                                       (*selected-window-override* window))
                                    (mode-line-string window))))
                         (padded (mode-line-pad
                                  (mode-line-truncate raw width)
                                  width)))
                    (hashq-set! %mode-line-text-cache window
                                (list key raw width padded))
                    padded))))))

    (define (%same-mode-line-record? last record)
      (and (pair? last)
           (pair? (cddddr last))
           (pair? (cdr (cddddr last)))
           (eq? (car last) (car record))
           (eq? (cadr last) (cadr record))
           (= (caddr last) (caddr record))
           (= (cadddr last) (cadddr record))
           (equal? (list-ref last 4) (list-ref record 4))
           (= (list-ref last 5) (list-ref record 5))))

    (define (render-window-mode-line! window)
      ;; Draw WINDOW's mode line and its vertical border - the part of a
      ;; window that is not glyph rows.
      ;;
      ;; **`update_window`'s diff, for the row the mode line occupies.**
      ;; GNU Emacs builds the mode line into the window's desired glyph
      ;; matrix (`display_mode_line`) and then compares that row with the
      ;; current matrix like any other, so an unchanged mode line costs
      ;; nothing. This tree draws it directly, outside the matrices, so
      ;; the same comparison is made here against what was last written:
      ;; the padded string, the face (which flips when the window is
      ;; selected), and **the row and column it went to** - a row compared
      ;; by content alone would be skipped at a position nothing had ever
      ;; been written to, which is what a split window that moved its mode
      ;; line up needs.
      ;;
      ;; Two things invalidate it beyond the content: a theme or face
      ;; change (`windows-or-buffers-changed?`, set by
      ;; `set-face-attribute`), and a surface that is about to be wiped
      ;; (`frame-garbaged-p`, and `mark-window-display-accurate-1` clears
      ;; the field when it wipes one).
      ;;--------------------------------------------------------------
      ;; **The mode line runs the window's whole width, the scroll bar
      ;; area included.** `display_mode_line` builds the row with
      ;; `full_width_p` set, so its face covers the fringes and the scroll
      ;; bar area and a toolkit bar does not interrupt it - and
      ;; `coordinates_in_window` tests `ON_MODE_LINE` before the scroll
      ;; bar columns (`window.c:1396-1418`), so a click there is a
      ;; mode-line click. Drawing it only across the body left the bar
      ;; columns as a gap at the right edge, with the bar of the window
      ;; below meeting this window's bar through it.
      (let* ((x0 (window-left window))
             (width (window-width window))
             ;; **The border is the window's last column.** It is *not*
             ;; `x0 + width`: that span is the mode line's, which now
             ;; covers the scroll bar area too, while the separator
             ;; column is the last cell of the window (the one
             ;; `window-body-width` leaves out of the body).
             (border (and (window-right-border? window)
                          (+ (window-left window) (window-width window) -1)))
             ;; **The mode line sits at the window's pixel bottom.** The
             ;; C places it by `WINDOW_PIXEL_HEIGHT` and
             ;; `WINDOW_MODE_LINE_HEIGHT`, not by a row index: a window
             ;; whose allocation is not a whole number of lines has a
             ;; partial last row, and `(top + total_lines - 1) * line_height`
             ;; puts the mode line one partial row too high - over the
             ;; last text row, which is the corruption seen after a zoom
             ;; down from a large font.
             (y (- (+ (window-pixel-top window)
                      (window-pixel-height window))
                   (line-height (current-display))))
             ;; `display_mode_lines` (`xdisp.c:29099`) rebinds
             ;; `selected_window` to WINDOW for the format and keeps the
             ;; real one in `old_selected_window`; `%mode-line-padded-line`
             ;; does that binding and caches both the raw and the padded
             ;; text when the built-in default format is in use and its
             ;; inputs are unchanged.
             (line (%mode-line-padded-line window width))
             (face (if (eq? window (selected-window))
                       'mode-line-active
                       'mode-line-inactive))
             ;; **The hover run, if the pointer is on this line.** The
             ;; string the pointer found must be this line - a redisplay
             ;; formats a fresh string every time, so the test is by
             ;; content and properties, as the record's is - and then
             ;; `(BEG END VALUE)` is painted over it.
             (mouse-run
              (and (eq? window %mouse-face-window)
                   %mouse-face-string
                   (equal-including-properties line %mouse-face-string)
                   (list %mouse-face-beg %mouse-face-end %mouse-face-attrs)))
             ;; **The run is part of the record**: a mode line whose text
             ;; did not change still has to be redrawn when the pointer
             ;; moves onto or off its items. **The window's pixel width
             ;; is too**: a resize can leave the text, its face and its
             ;; row unchanged while the last, partial cell - the pixels
             ;; `fill-row-pixel-remainder!` fills - does not, and a
             ;; record without it skipped the redraw and kept a bar that
             ;; stopped at the old edge.
             (record (list line face y x0 mouse-run
                           (window-pixel-width window))))
        (unless (and (not (windows-or-buffers-changed?))
                     (not (frame-garbaged-p (window-frame window)))
                     ;; **Properties count**, which `equal?` does not see:
                     ;; the same characters with another face is another
                     ;; row. A cached line is the same string object, so
                     ;; **Host optimization (DEPARTURES.md, 2026-12-23
                     ;; second pass):** compare the record's other fields
                     ;; directly instead of walking the string and its
                     ;; interval tree again.
                     (let ((last (window-last-mode-line window)))
                       (or (%same-mode-line-record? last record)
                           (equal-including-properties last record))))
          (draw-mode-line! line face y x0 mouse-run)
          (fill-row-pixel-remainder! window y face)
          (set!window-last-mode-line window record))
        ;; **The separator between side-by-side windows.** GNU Emacs
        ;; draws it one of two ways, and this is the branch:
        ;;
        ;; * a window-system frame **with vertical scroll bars draws
        ;;   nothing** - `gui_draw_vertical_border` (`xdisp.c:37926`):
        ;;   "Don't do it for frames with vertical scroll bars because
        ;;   either the right scroll bar of a window, or the left scroll
        ;;   bar of its neighbor will suffice as a border." The bars are
        ;;   the separator; a column of `|' glyphs beside them is this
        ;;   renderer's invention and not Emacs's.
        ;; * a window-system frame **without** them draws a one-pixel
        ;;   line in the `vertical-border` face, from the top of the text
        ;;   area to its bottom - the C's `window_box_edges` + `y1 -= 1`
        ;;   - so it stops above the mode line (`xdisp.c:37946`).
        ;; * a terminal draws the `|' glyph in the window's last cell on
        ;;   every row of the window, mode line included, which is not
        ;;   this hook at all: `build_frame_matrix_from_leaf_window`
        ;;   replaces each row's last glyph with `right_border_glyph`
        ;;   (`dispnew.c:2574-2599`).
        ;;
        ;; Both of the C's branches are drawn - the right border of a
        ;; non-rightmost window and the left border of a non-leftmost one
        ;; land on the same column in this model, where the column
        ;; belongs to the window on the left (`window-right-border?`), so
        ;; one call draws what the two would.
        (when border
          (cond
           ((window-system-display? (current-display))
            (unless (frame-has-vertical-scroll-bars? (window-frame window))
              (let ((x1 (+ (window-box-left window)
                           (window-box-width window)))
                    (y0 (window-box-top window))
                    (y1 (+ (window-box-top window)
                           (window-box-height window) -1)))
                ;; `gui_draw_vertical_border` (`xdisp.c:37917'): the box's
                ;; right edge, less one pixel when there is no left
                ;; fringe; the line stops above the mode line.
                (display-draw-vertical-border
                 (current-display) window
                 (if (zero? (window-left-fringe-width window))
                     (- x1 1)
                     x1)
                 y0 y1))))
           (else
            (let loop ((row (window-top window))
                       (end (+ (window-top window) (window-height window))))
              (when (< row end)
                (write-run! (current-display) (list "|") (row->pixel-y row)
                            border (face->attribute 'vertical-border))
                (loop (+ 1 row) end))))))))

    (define (render-window-tab-line! window)
      ;; Draw WINDOW's tab line: the row above its text.
      ;;
      ;; GNU Emacs's `display_mode_line` with `TAB_LINE_ACTIVE_FACE_ID`
      ;; (`xdisp.c:28220`), reached from `display_mode_lines` for a
      ;; window `window_wants_tab_line` says wants one. The format is the
      ;; window parameter `tab-line-format' when the window names one,
      ;; and the *buffer's* `tab-line-format' otherwise
      ;; (`xdisp.c:28182`) - which is the variable `tab-line-mode` sets.
      ;;
      ;; **The string is `format-mode-line`'s**, the same evaluator the
      ;; mode line uses: `tab-line-format`'s default value is
      ;; `(:eval (tab-line-format))`, whose procedure returns one
      ;; propertized string with a face run per tab. `draw-mode-line!`
      ;; already draws runs of `face` properties, `:box` included, so a
      ;; tab's box and its face come from the string itself.
      ;;
      ;; The base face is `tab-line-active`/`tab-line-inactive` by
      ;; window selection, as the mode line's is (`faces.el:3039`: both
      ;; inherit `tab-line`, which is what gives the row its background).
      ;;--------------------------------------------------------------
      (when (window-wants-tab-line window)
      ;; The tab line spans the window's whole width for the mode line's
      ;; reason: the scroll bar starts below it, so this row has no bar
      ;; columns to leave out.
      (let* ((x0 (window-left window))
             (width (window-width window))
             (y (window-pixel-top window))
             (format (or (window-parameter window 'tab-line-format)
                         (buffer-local-value (window-buffer window)
                                             'tab-line-format #f)))
             (line (mode-line-pad
                    (mode-line-truncate
                     (parameterize ((*old-selected-window* (selected-window))
                                    (*selected-window-override* window)
                                    (*mode-line-window* window))
                       (format-mode-line format window))
                     width)
                    width))
             (face (if (eq? window (selected-window))
                       'tab-line-active
                       'tab-line-inactive))
             (record (list line face y x0 (window-pixel-width window))))
        (unless (and (not (windows-or-buffers-changed?))
                     (not (frame-garbaged-p (window-frame window)))
                     ;; the mode line's rule, and the reason it matters
                     ;; more here: a tab line's characters stay the same
                     ;; while its faces follow the current tab.
                     (equal-including-properties (window-last-tab-line window)
                                                 record))
          (draw-mode-line! line face y x0)
          (fill-row-pixel-remainder! window y face)
          (set!window-last-tab-line window record)))))

    (define (force-mode-line-update . args)
      ;; GNU Emacs's `force-mode-line-update` (`buffer.c:1543`): mark the
      ;; mode line, or every mode line with ALL, for redrawing. "This
      ;; function also forces recomputation of the menu bar menus and the
      ;; frame title."
      ;;
      ;; **It sets `update_mode_lines` ONLY** - the C's body is
      ;; `update_mode_lines = 10` for ALL and `bset_update_mode_line` for
      ;; the current buffer's windows, and it never touches
      ;; `windows_or_buffers_changed`. It set both here until
      ;; 2026-11-20, and that is a *stronger* flag than the C: it makes
      ;; the redisplay treat the frame as garbaged (clear the surface,
      ;; throw the matrices away), where the C merely recomputes the mode
      ;; lines and the bars. The difference is observable: a search calls
      ;; this on every key (`isearch-update`), and with the strong flag
      ;; every key garbage-collected the frame - which lost the search's
      ;; own match highlight, caught by `tools/pty-check.py`'s
      ;; `isearch-multiline`.
      ;;
      ;; The two flags are distinct here for the same reason they are in
      ;; the C: `update-mode-lines?` means "the mode lines and the bars
      ;; have to be re-made", `windows-or-buffers-changed?` means "no
      ;; glyph matrix can be trusted". A caller that changes what the
      ;; mode line or the bar *says* wants the first.
      ;;--------------------------------------------------------------
      (set-update-mode-lines! #t)
      #f)

    (define *inhibit-redisplay* (make-parameter #f))
    ;; ^ GNU Emacs's `Vinhibit_redisplay` (`xdisp.c`, DEFVAR_BOOL "A
    ;; non-nil value means ignore redisplay requests"): "This is set
    ;; while a menu is active, to avoid messing the screen if some timer
    ;; calls `sit-for` or a similar function." The tty menu binds it for
    ;; as long as it is up; `render!` itself does not consult it, which
    ;; is the C's split - `update_frame_with_menu` is how a menu repaints
    ;; the frame underneath it.

    (define *deferred-accurate-box*
      ;; While `redisplay-frames!` walks the frame list this holds a
      ;; one-element list whose car is the windows rendered but not yet
      ;; marked accurate; #f outside it, so a direct `render!` marks at
      ;; once. See `mark-window-display-accurate-1` for why the buffer's
      ;; unchanged bookkeeping waits until every window showing it has
      ;; been redrawn.
      (make-parameter #f))

    (define (redisplay-frames!)
      ;; Draw every frame. **GNU Emacs's redisplay is a loop over all of
      ;; them** - `FOR_EACH_FRAME (tail, frame)' (`xdisp.c:14350',
      ;; `:14291') - and that is why a second window keeps up when you
      ;; type in the first. This tree drew only the frame the command loop
      ;; was handed, so a frame that was *not* selected was drawn by
      ;; nobody at all: `make-frame' does not select the new frame (Emacs
      ;; is explicit about that, `frame.el:1055'), so `C-x 5 2' made a
      ;; window and then painted nothing into it.
      ;;
      ;; **One frame per display.** A terminal shows one frame at a time -
      ;; Emacs's `tty->top_frame' - so frames that share a display are
      ;; drawn only where the selected frame's display is, or each would
      ;; be painted over the last on a terminal holding several. A GUI
      ;; frame has its own display here, so all of them are drawn.
      ;;--------------------------------------------------------------
      (if (*inhibit-redisplay*)
          #f
          ;; `reset_outermost_restrictions` (`xdisp.c:17440'): "called
          ;; when redisplay starts, so that if a Lisp function executed
          ;; during redisplay calls (redisplay) while labeled
          ;; restrictions are in effect, these restrictions will not
          ;; become visible on display." `editfns.scm` carries the
          ;; pair; the wind is the C's specpdl unwind.
          (%with-outermost-restrictions
           (lambda ()
            (begin
            ;; **`run_window_change_functions`** (`xdisp.c:17588`): "Run
            ;; window change functions for each live frame. This function
            ;; must be called from a 'safe' position in
            ;; `redisplay_internal`." Emacs runs it after the echo-area
            ;; work and *before* any frame is drawn, and only when a
            ;; redisplay happens at all - `redisplay_internal` returns
            ;; early under `inhibit-redisplay` (`xdisp.c:17402`), which
            ;; is this branch's test.
            ;;
            ;; It is `window.c`'s function and lives in `window.scm`.
            ;; That library imports this one through `simple`, so the
            ;; import here is a diamond and not a cycle.
            (run-window-change-functions)
            (let ((deferred (list '()))
                  (selected (*current-frame*)))
              (parameterize ((*deferred-accurate-box* deferred))
                (let loop ((frames (*frame-list*)))
                  (cond ((null? frames) #f)
                        (else
                         (let ((f (car frames)))
                           (when (or (eq? f selected)
                                     (not (eq? (frame-output f)
                                               (and selected
                                                    (frame-output selected)))))
                             (render! f)))
                           (loop (cdr frames))))))
              ;; `mark_window_display_accurate` after every frame has been
              ;; redisplayed (`xdisp.c:18038`), and in the C's window
              ;; order (the body windows of a frame before its
              ;; minibuffer, which was already marked while the echo
              ;; buffer was installed).
              (for-each (lambda (w)
                          (when (window-buffer w)
                            (mark-window-display-accurate-1 w #t)))
                        (reverse (car deferred))))
            ;; **The flag is cleared once every frame has been drawn**,
            ;; which is where `redisplay_internal` clears it (`xdisp.c`):
            ;; it means "something changed since the last redisplay", and
            ;; after this one nothing has.
            (set-windows-or-buffers-changed! #f)
            ;; "update_mode_lines = 0; windows_or_buffers_changed = 0"
            ;; (`xdisp.c:18166`), the two of them together.
            (set-update-mode-lines! #f)
            ;; **And now nothing is being drawn**, so a front end may act
            ;; on what arrived while it was. A Gtk frame queues an input
            ;; event that comes in while a picture is being painted (the
            ;; cursor-blink timer repaints straight from a Gtk source),
            ;; and there is no read of its own to collect it; this is the
            ;; moment that is over. Emacs has no such hook - its command
            ;; loop reads the keyboard again the moment redisplay
            ;; returns - and the terminal front end has no queue to
            ;; drain, so the hook is #f there and costs one test.
            (when (*after-redisplay-hook*)
              ((*after-redisplay-hook*))))))))

    (define (redisplay . force)
      ;; GNU Emacs's `redisplay` (`dispnew.c:7020`): "Perform redisplay.
      ;; Optional arg FORCE exists for historical reasons and is ignored.
      ;; Value is t if redisplay has been performed, nil if executing a
      ;; keyboard macro."
      ;;
      ;; `swallow_events (true)` has no counterpart here; the redisplay
      ;; itself is `redisplay-frames!`, which is what every caller in
      ;; this tree uses. The answer is Emacs's: t, or nil during a
      ;; keyboard macro.
      ;;--------------------------------------------------------------
      (if executing-kbd-macro
          #f
          (begin (redisplay-frames!) #t)))

    (define *after-redisplay-hook* (make-parameter #f))
    ;; ^ A thunk run after every redisplay has finished, for a front end
    ;; that owns the main loop and has queued input to dispatch. `#f` for
    ;; a front end whose read is the wait (the terminal's).

    (define *redisplay-in-progress* (make-parameter #f))
    ;; ^ GNU Emacs's `redisplaying_p` (`xdisp.c:`: "True means we are in
    ;; the middle of `redisplay_internal`"). It is what stops a redisplay
    ;; that a redisplay has asked for: `redisplay_internal` answers early
    ;; when it is already set. This tree needs it for the same reason and
    ;; one more - a front end that dispatches an event from a signal
    ;; handler must not do it here, or a window resize signal fired by the
    ;; drawing itself would run `ignore` and redisplay again, and again.

    (define *phys-cursors* (make-weak-key-hash-table))
    ;; ^ Where each frame's cursor was last *painted*, and what was under
    ;; it, as `(DISPLAY WINDOW ROW COLUMN WIDTH HEIGHT ASCENT TEXT
    ;; TOKEN)' - GNU Emacs's `w->phys_cursor` and its
    ;; `phys_cursor_width`/`-height`/`-ascent` (`window.h`), plus the
    ;; glyph to redraw.
    ;;
    ;; The cursor is drawn over a row, so it has to be taken off again
    ;; before the next one is drawn; Emacs does that in `erase_phys_cursor`
    ;; (`xdisp.c:35146`) by redrawing the glyph underneath. A display
    ;; whose frame is repainted whole never showed the need; one that
    ;; draws only the rows that changed does - moving the cursor left a
    ;; trail of boxes behind it.
    ;;
    ;; **Keyed by frame, and not one global record.** Emacs keeps the
    ;; record per *window* (`w->phys_cursor`), and its redisplay erases a
    ;; window's cursor when that window is redisplayed. This renderer
    ;; draws one cursor per frame - the frame's selected window - and
    ;; redraws every frame on every pass, so a single record made the
    ;; *last frame redisplayed* the only one with a cursor: rendering the
    ;; second frame erased the first's. The window the record belongs to
    ;; travels in it, which is what lets a cursor be erased after the
    ;; frame's selection has moved to another window.

    (define (erase-phys-cursor! frame)
      ;; GNU Emacs's `erase_phys_cursor` for FRAME's recorded cursor:
      ;; put the glyph that was under it back.
      ;;--------------------------------------------------------------
      (let ((saved (hashq-ref *phys-cursors* frame)))
        (when saved
          (hashq-remove! *phys-cursors* frame)
          (apply erase-window-cursor! saved))))

    (define (note-phys-cursor! frame display window row column
                               width height ascent text token)
      (hashq-set! *phys-cursors* frame
                  (list display window row column
                        width height ascent text token)))

    (define (clear-garbaged-frames! frame windows)
      ;; GNU Emacs's `clear_garbaged_frames` (`xdisp.c:13699`) for the one
      ;; frame being redisplayed. Its own note is the reason this is a
      ;; flag and not a clear:
      ;;
      ;;   This function is used where the old redisplay called
      ;;   redraw_garbaged_frames which in turn called redraw_frame which
      ;;   in turn called clear_frame.  The call to clear_frame was a
      ;;   source of flickering.  I believe a clear_frame is not
      ;;   necessary.  It should suffice in the new redisplay to
      ;;   invalidate all current matrices, and ensure a complete
      ;;   redisplay of all windows.
      ;;
      ;; **So the frame is never cleared, and this is what replaced the
      ;; `clear-frame-area!` that `render!` used to do unconditionally.**
      ;; Clearing the surface and then drawing only what the matrix diff
      ;; calls changed is not a redisplay - every row the diff skipped
      ;; stayed erased. That is what made paging to the end of a buffer
      ;; flicker between two screens, and it is why the scroll decision
      ;; (which reads `window-end`, computed from the row walk) and the
      ;; picture on the screen disagreed.
      ;;
      ;; A garbaged frame invalidates every current matrix, which is what
      ;; makes the diff select every row, and only then clears the
      ;; surface - once, before anything is drawn. A resize garbages the
      ;; frame too (`sync-frame-size!`), because the toolkit has already
      ;; thrown the old contents away.
      ;;--------------------------------------------------------------
      ;; **One rule for both front ends: a frame is repainted when it is
      ;; garbaged, and otherwise only the rows that changed.** The
      ;; terminal is no exception - `write-glyphs!` is handed a row, a
      ;; column and a run of glyphs and emits exactly that, with no scroll
      ;; region and no insert/delete character anywhere in the output
      ;; path - but it took four more rules before the diff could be
      ;; trusted, and they are all named in DEPARTURES.md: a raised
      ;; `OVERLAY_MODIFF`, a current row that was never on the screen
      ;; counting as blank, the region's point and mark, and `SET_FRAME_VISIBLE`'s
      ;; redisplay after a suspend. Measured on a 24x80 terminal over a
      ;; 59-line file, one `C-n` now writes ~250 bytes - the cursor's row
      ;; and the mode line - where the whole-screen repaint wrote the
      ;; frame.
      ;;
      ;; What a terminal *needs*, and what the C gives it in
      ;; `redraw_frame` (`dispnew.c:3212`), is the pair below: clear the
      ;; surface, and tell every window its matrix is no longer the
      ;; screen. **Skipping without the second half is what put a blank
      ;; screen on a fresh frame**: the first redisplay drew the file, a
      ;; second redisplay cleared the surface and skipped every window
      ;; whose ticks still matched, and the file only came back when a
      ;; resize changed a window's size and forced a rebuild.
      ;; **A buffer's restriction moving is not a full repaint.**
      ;; `narrow_to_region`/`Fwiden` set the buffer's `clip_changed`
      ;; (`editfns.c:2989`, `buffer.h:705`); the redisplay reconciles it
      ;; per window (`reconsider_clip_changes`, `xdisp.c:17293`) and only
      ;; a window whose matrix was built from other bounds is rebuilt.
      ;; That is why `%clip-changed!` no longer sets
      ;; `windows-or-buffers-changed?`: doing so cleared the frame and
      ;; threw away every matrix for any temporary `save-restriction`,
      ;; and Eshell's argument parser wraps every command in one.
      (when (or (frame-garbaged-p frame)
                (windows-or-buffers-changed?))
        ;; **A graphical frame is cleared when it is garbaged.** Emacs can
        ;; repaint a garbaged frame without clearing because its glyph
        ;; matrices cover every pixel; this renderer's cover the frame's
        ;; whole *cells*, and an allocation that is not a multiple of the
        ;; line height (or a font change while the toolkit resizes) leaves
        ;; a band no row ever paints. It is exactly the band where the
        ;; previous font's rows survive - the "line or two at the bottom"
        ;; after a zoom. A full clear costs one pass on a resize or a
        ;; font/theme change, never on a keystroke.
        (when (or (not (graphical-frame?))
                  (frame-garbaged-p frame))
          (clear-frame-area! (current-display)))
        (for-each (lambda (w)
                    (ensure-window-matrices! w (window-body-width w)
                                            (window-body-height w))
                    (let ((m (window-current-matrix w)))
                      (when m (clear-glyph-matrix m))))
                  windows)
        ;; **And the windows are told their matrices are no longer the
        ;; screen.** `redraw_frame` (`dispnew.c:3212`) ends with
        ;; `mark_window_display_accurate (FRAME_ROOT_WINDOW (f), 0)` for
        ;; exactly this reason: the surface was just wiped, so no window's
        ;; recorded state describes what is on it any more. Without it the
        ;; redisplay skipped every window whose ticks still matched and
        ;; the screen stayed blank - the file was drawn, the second
        ;; redisplay cleared it, and nothing brought it back until a
        ;; resize changed the window's size (see the note on
        ;; `mark-window-display-accurate-1`).
        (mark-window-display-accurate windows #f)
        (set-frame-garbaged! frame #f)))

    (define (echo-area-text-rows window)
      ;; How many screen rows the text in WINDOW takes at the window's
      ;; width - what `resize_mini_window` measures in pixels
      ;; (`move_it_to (&it, ZV, ...)`, `xdisp.c:13360`) and what this
      ;; renderer measures in rows. An empty buffer is one row.
      ;;--------------------------------------------------------------
      (let ((ed (window-buffer window)))
        (if (not ed)
            1
            (with-current-buffer ed
              (let loop ((pos (point-min)) (rows 0))
                (if (>= pos (point-max))
                    (max 1 rows)
                    (let ((next (line-next-start ed pos)))
                      (loop (or next (point-max))
                            (+ rows (window-line-rows-at window pos))))))))))

    (define redisplay-adhoc-scroll-in-resize-mini-windows #t)
    ;; ^ GNU Emacs's `redisplay_adhoc_scroll_in_resize_mini_windows`
    ;; (`xdisp.c:39526'): "By default, start display at the beginning" -
    ;; `resize_mini_window` sets the window's start itself, to BEGV when
    ;; the text fits or to a row near ZV when it does not, so the general
    ;; recentring does not fight it. Emacs sets it true at init.

    (define (%mini-start-back-rows window ed rows)
      ;; `move_it_vertically_backward (&it, height - unit)' from ZV and
      ;; `move_it_by_lines (&it, 0)': the start of the screen row ROWS
      ;; above the last one. Walks screen rows, as the recentring does.
      ;;--------------------------------------------------------------
      (let* ((zv (buffer-z ed))
             (line (text-editor-get-start-of-line ed zv))
             (slices (window-line-slices-at window line))
             (k (%row-of-position window line (- zv line))))
        (let loop ((line line) (slices slices) (row k) (left rows))
          (cond
           ((<= left 0) (%row-beginning line slices row))
           ((> row 0) (loop line slices (- row 1) (- left 1)))
           ((= line (buffer-beg ed)) (buffer-beg ed))
           (else
            (let* ((prev (text-editor-get-start-of-line ed (- line 1)))
                   (prev-slices (window-line-slices-at window prev)))
              (loop prev prev-slices
                    (max 0 (- (length prev-slices) 1))
                    (- left 1))))))))

    (define (resize-mini-window! window exact-p)
      ;; GNU Emacs's `resize_mini_window` (`xdisp.c:13310`): give the
      ;; minibuffer window the rows its text needs, within
      ;; `max-mini-window-height`, and take them from the window above.
      ;;
      ;; EXACT-P is the C's: `grow-only` shrinks the window back only when
      ;; EXACT-P or when the echo area is empty ("they return to their
      ;; normal size when the minibuffer is closed, or the echo area
      ;; becomes empty", `resize-mini-windows`).
      ;;--------------------------------------------------------------
      (and (window-minibuffer-p window)
           (let ((mode (*resize-mini-windows*)))
             (and mode
                  (let* ((ed (window-buffer window))
                         (frame (window-frame window))
                         (old (window-height window))
                         (frame-rows (frame-height frame))
                         (max-spec (*max-mini-window-height*))
                         (max-rows
                          (cond ((and (number? max-spec) (integer? max-spec))
                                 max-spec)
                                ((number? max-spec)
                                 (inexact->exact (floor (* max-spec frame-rows))))
                                ;; "max_height = windows_height / 4"
                                (else (quotient frame-rows 4))))
                         ;; "Correct that max. height if it's bogus."
                         (max-rows (max 1 (min max-rows frame-rows)))
                         (text-rows (echo-area-text-rows window))
                         (height (max 1 (min text-rows max-rows))))
                    ;; "By default, start display at the beginning."
                    (when (and redisplay-adhoc-scroll-in-resize-mini-windows ed)
                      (%window-start-set! window (buffer-beg ed)))
                    ;; "Compute a suitable window start": text that fits
                    ;; starts at BEGV; text taller than the maximum backs
                    ;; up from ZV by one row less than the maximum, so the
                    ;; end is what is shown.
                    (when (and redisplay-adhoc-scroll-in-resize-mini-windows ed)
                      (%window-start-set!
                       window
                       (if (<= text-rows max-rows)
                           (buffer-beg ed)
                           (%mini-start-back-rows
                            window ed (max 0 (- max-rows 1))))))
                    (cond ((eq? mode 'grow-only)
                           ;; "Let it grow only, until we display an
                           ;; empty message, in which case the window
                           ;; shrinks again."
                           (cond ((> height old)
                                  (grow-mini-window window (- height old)))
                                 ((and (< height old)
                                       ;; "BEGV == ZV" of the *echo
                                       ;; buffer*, not of whatever
                                       ;; buffer happens to be current
                                       (or exact-p
                                           (with-current-buffer
                                               (window-buffer window)
                                             (= (point-min) (point-max)))))
                                  (shrink-mini-window window))))
                          ;; "Always resize to exact size needed."
                          ((not (= height old))
                           (grow-mini-window window (- height old))))
                    (not (= old (window-height window))))))))

    (define %render-line-slices-cache (make-line-slices-cache))
    ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23 ninth
    ;; pass).** `render!` used to allocate a fresh per-render cache table
    ;; on every keystroke (~2.1 KB). One cache is reused and given a new
    ;; generation at the start of a top-level render; a nested render
    ;; (already inside a render's dynamic extent) reuses the outer cache,
    ;; whose entries still name the ticks and geometry they were built
    ;; for and remain correct.
    (define (render! frame)
      ;; Draw every window, then the echo area, then place the terminal
      ;; cursor at the selected window's point. Each window has its own
      ;; mode line, as GNU Emacs gives each window one; the echo area
      ;; belongs to the frame and is drawn last, over the bottom row.
      ;;--------------------------------------------------------------
      ;; **Draw on the frame's own display, and only the display.**
      ;; `current-display' is what every draw call below reaches for
      ;; (Emacs reaches `FRAME_TERMINAL (f)' the same way). With one
      ;; frame this is an identity rebind; with two it is what stops
      ;; frame B being drawn into A's window. The `or' is for the test
      ;; frames, whose output is #f.
      ;;
      ;; **`*current-frame*' is deliberately not bound here.** It was, so
      ;; that `selected-window' inside the drawing would answer the
      ;; frame being drawn - but `selected-window' is not "the frame
      ;; being drawn", it is Emacs's `selected_window', the selected
      ;; window of the *selected* frame, and redisplay's frame loop
      ;; (`FOR_EACH_FRAME', `xdisp.c:14350') never changes it. Binding it
      ;; made the drawn frame look selected, and `window-point'
      ;; (`frame.sld') answers *the buffer's* point for the selected
      ;; window - so while frame B was drawn it was scrolled to frame A's
      ;; point, and the two frames scrolled together however far apart
      ;; they were left.
      ;;
      ;; What the drawing actually needs about the frame it now asks for
      ;; by name: `window-frame' (`WINDOW_XFRAME (w)') for the mode-line
      ;; face and the cursor type, `(frame-selected-window frame)' and
      ;; `(window-list frame)' below for the rest.
      ;;
      ;; The call sites below are deliberately *not* rewritten to take a
      ;; display: they are the redisplay's oldest and most fragile code,
      ;; and rebinding here is the same answer for every one of them.
      (parameterize ((current-display (or (frame-output frame)
                                          (current-display)))
                     (*redisplay-in-progress* #t)
                     ;; Host optimization (not in Emacs; DEPARTURES.md,
                     ;; 2026-12-23 ninth pass): reuse and clear one table.
                     (*line-slices-cache*
                      (or (*line-slices-cache*)
                          (begin
                            (line-cache-next-generation! %render-line-slices-cache)
                            %render-line-slices-cache))))
      (sync-frame-size! frame)
      (let* ((width (frame-width frame))
             (height (frame-height frame))
            ;; the *leaves*: a window that holds children shows no buffer
            ;; and has no mode line of its own, so what is drawn is the
            ;; windows at the bottom of the tree.
            ;;
            ;; **The minibuffer window is always one of them**, which is
            ;; the MINIBUF t form of `window-list`: the echo area is a
            ;; window now, so it is drawn by the same loop as any other
            ;; and nothing special-cases it. `render-window-mode-line!`
            ;; is what skips it - a minibuffer window has no mode line
            ;; (`MINI_WINDOW_P`).
            (windows (window-list frame #t))
            (body (delq (frame-minibuffer-window frame) windows)))
        ;; **The surface outside the cell grid is painted the frame's
        ;; background.** A window allocation need not be a whole number
        ;; of `FRAME_LINE_HEIGHT' cells, and a frame size can lag a font
        ;; change; either leaves a band below or beside the last row
        ;; that no window row covers, where the previous font's pixels
        ;; survive. Emacs's frame is its allocation and its glyph matrix
        ;; covers it; this call is the host compensation.
        ;; **Only the part of the band no window reaches is filled.**
        ;; The minibuffer window's box is the frame's last row and
        ;; reaches the allocation's bottom (the pixel window model makes
        ;; it so), so that band is row content: filling it here - before
        ;; the row diff, which may then skip the row - erased the bottom
        ;; half of the minibuffer's last line. `fill-row-pixel-
        ;; remainder!' and the run writer paint a row's own sub-cell
        ;; remainder; this fills only what is outside every window.
        (let ((display (current-display)))
          (when display
            (let loop ((ws windows) (bottom 0) (right 0))
              (if (null? ws)
                  (fill-frame-remainder! display frame bottom right)
                  (let ((w (car ws)))
                    (loop (cdr ws)
                          (max bottom (+ (window-pixel-top w)
                                         (window-pixel-height w)))
                          (max right (+ (window-pixel-left w)
                                        (window-pixel-width w)))))))))
        ;; **`prepare_menu_bars`'s `pre-redisplay-function` call**
        ;; (`xdisp.c:14267`), which `redisplay--pre-redisplay-functions`
        ;; (`simple.el:7391`) makes the hook walk: each window's
        ;; `pre-redisplay-functions` run with that window's buffer
        ;; current, before any row is built. The default entry is
        ;; `redisplay--update-region-highlight`, which moves the
        ;; window's region overlay - and an overlay change is what makes
        ;; `window_outdated?` say the matrix is stale, so a window whose
        ;; region moved is rebuilt below.
        ;;
        ;; **Only the selected window shows a region** - the hook runs
        ;; for every window and `redisplay--update-region-highlight`
        ;; deletes the overlay of every window that is not selected
        ;; (`highlight-nonselected-windows` nil). Moving to another
        ;; window therefore removes the highlight from the window left
        ;; behind, which is Emacs's behaviour: the C deletes that
        ;; window's overlay when it redisplays it, and the old pixels
        ;; survive only where Emacs has not repainted. This renderer
        ;; repaints every window every frame, so skipping a window here
        ;; would leave a stale highlight in it - which is exactly the
        ;; "remembered regions" bug that was reported and then withdrawn.
        ;; With `highlight-nonselected-windows` true every window's hook
        ;; keeps it, each `[window-point, mark]`.
        (for-each (lambda (w)
                    (let ((b (window-buffer w)))
                      (when b
                        (with-current-buffer b
                          (run-hook-with-args
                           (*pre-redisplay-functions*) w)))))
                  windows)
        ;; **The frame is not cleared.** GNU Emacs has no `clear_frame` in
        ;; the per-keystroke path at all: `update_window` writes into the
        ;; existing surface and the toolkit composites it, which is only
        ;; possible because a row that did not change is left alone. So a
        ;; `clear-frame-area!` here - which this used to do, though the
        ;; comment below already said it must not - wipes exactly the rows
        ;; the diff is about to skip, and they stay wiped until something
        ;; else marks them dirty. That is what made paging to the end
        ;; flash between two screens: the scroll decided from a window
        ;; whose rows had been erased, and each redisplay erased and
        ;; half-painted again.
        ;;
        ;; What still needs clearing is a surface that holds nothing of
        ;; ours: a frame drawn for the first time, and one just resized,
        ;; where the toolkit has already thrown the old contents away.
        ;; the surface exists before anything is drawn into it, whether
        ;; or not this redisplay clears
        (ensure-surface! (current-display))
        ;; **The cursor comes off before the frame is drawn.** It is
        ;; painted *into* the surface, so a row that the diff does not
        ;; select would keep the box the cursor left behind - Emacs's
        ;; `redisplay_window` calls `erase_phys_cursor` for the same
        ;; reason, and it is the only thing an incremental redisplay
        ;; needs that a full repaint got for free.
        (erase-phys-cursor! frame)
        ;; **The cursor is hidden for the whole frame update**, which is
        ;; `update_frame`'s `update_begin`/`update_end` pair
        ;; (`dispnew.c`), and for a terminal it is `tty_hide_cursor`/
        ;; `tty_show_cursor`. Without it the user watches the cursor walk
        ;; the screen as the rows are written - measured, it visibly
        ;; jumps to the mode line and back on every keystroke.
        (update-begin! (current-display))
        (clear-garbaged-frames! frame windows)
        ;; **The menu bar is built and drawn before the windows**, which
        ;; is `redisplay_internal`'s order: `update_menu_bar` runs before
        ;; any display line is filled "because it can call eval"
        ;; (`xdisp.c:14421`), and `display_menu_bar` draws the frame's
        ;; first rows. On a terminal it is a row of text; a window-system
        ;; frame's bar is its toolkit's and both calls return at once.
        (update-menu-bar frame)
        (update-tab-bar frame)
        (update-tool-bar frame)
        ;; **Drawn only when the bar was recomputed** - Emacs reaches
        ;; `display_menu_bar` from `redisplay_window`'s
        ;; `if (update_mode_line && selected window)` block
        ;; (`xdisp.c:21522-21551`), not on every redisplay. Without the
        ;; guard the bar's row is rewritten on every pass, and since a
        ;; terminal hides the cursor for any write, that alone made the
        ;; cursor flash on a keystroke that changed nothing else.
        (unless (window-system-display? (current-display))
          (when (and (> (%frame-menu-bar-lines frame) 0)
                     (or (windows-or-buffers-changed?)
                         (update-mode-lines?)
                         (= 0 (frame-menu-bar-items-used frame))))
            (display-menu-bar frame)))
        ;; The tab bar is drawn *below* the menu bar - the C's
        ;; `display_tab_bar` starts its iterator one row down when the
        ;; menu bar has a row (`xdisp.c:14717`) - and on a toolkit frame
        ;; too, where it is the first row of the text area.
        (when (and (> (%frame-tab-bar-lines frame) 0)
                   (or (windows-or-buffers-changed?)
                       (update-mode-lines?)
                       (= 0 (frame-tab-bar-items-used frame))))
          (display-tab-bar frame))
        ;; Only the selected window is scrolled to show its point here:
        ;; it is the one point moves in, and its buffer is the one
        ;; commands act on. A window that is not selected keeps the view
        ;; it had, as GNU Emacs leaves a window's start alone until it
        ;; is displayed with its own point.
        ;; **`w->force_start` is consumed by the redisplay for every
        ;; window, not only the selected one.** The C clears it in
        ;; `redisplay_window`'s `force_start:` label (`xdisp.c:20746`)
        ;; whether or not the window is selected. This renderer runs the
        ;; start decision for the selected window alone - the force
        ;; branch of `scroll-to-cursor!` moves the *buffer's* point,
        ;; which is the displayed point only in the selected window - so
        ;; for the others the flag is cleared here. The caller's start is
        ;; already written, which is what the flag asks for, and clearing
        ;; it keeps it from being honoured stale the next time that
        ;; window is selected. Without this a TAB in a `*Completions*`
        ;; window (whose scroll-to-top branch calls `set-window-start!`,
        ;; as Emacs's `completion--scroll-completions` does) left the
        ;; flag set until that window's next `M-<down>`.
        (let ((selected (frame-selected-window frame)))
          (for-each (lambda (w)
                      (unless (eq? w selected)
                        (set-window-force-start?! w #f)))
                    body))
        (let ((selected (frame-selected-window frame)))
          (when selected (scroll-to-cursor! selected)))
        ;; auto hscrolling, for every window: `hscroll_window_tree'
        ;; walks the tree before any matrix is rebuilt
        ;; (`redisplay_internal', `xdisp.c'), and only the selected
        ;; window's *start* is scrolled, while hscrolling is a property
        ;; each window's own point decides
        (for-each hscroll-window! body)
        ;; **Build the rows, then draw the ones that changed.** GNU
        ;; Emacs's `redisplay_window` then `update_window`: the first makes
        ;; the desired matrix, the second compares it with what is on the
        ;; screen and draws only the difference. A cursor move therefore
        ;; costs the cursor's row and the mode line, not the frame.
        ;;
        ;; The frame is not cleared. That is not an optimisation but a
        ;; requirement: a row that is not re-drawn must still be on the
        ;; surface, and `clear-frame-area!` is what would wipe it. It is
        ;; still called when the frame is new or has been resized, where
        ;; every row genuinely must be painted.
        ;; **A window whose matrix is still good is left alone.** GNU
        ;; Emacs's `redisplay_window` asks `window_outdated` and
        ;; `current_matrix_up_to_date_p` and, when both are happy, builds
        ;; nothing at all - `try_cursor_movement` just moves the cursor
        ;; (`xdisp.c:20946`). That is the difference between a redisplay
        ;; that costs a window and one that costs a cursor: measured, a
        ;; `C-n` in the middle of a window used to rebuild every row of it
        ;; and now rebuilds none.
        ;;
        ;; **The mode line is still drawn**, below: it carries the line
        ;; and column, which change with every cursor motion, and Emacs
        ;; draws it for the same reason (`update_mode_lines`).
        ;;
        ;; A window that is *not* fresh is rebuilt and then diffed, which
        ;; is `try_window` and `update_window`.
        ;; **The echo area, before the window loop**, which is where
        ;; `redisplay_internal` puts `echo_area_display` (`xdisp.c:14425`):
        ;; the selected frame's minibuffer window displays the *echo
        ;; buffer* while there is a current message, and its own buffer
        ;; (` *Minibuf-0*`, or the prompt's) otherwise.
        ;;
        ;; The buffer is swapped in for the display and put back
        ;; afterwards, which is exactly `with_echo_area_buffer`'s
        ;; `wset_buffer` (`xdisp.c:12984`) - the window's own buffer is
        ;; never the echo buffer. Emacs reaches the same place through
        ;; `display_echo_area`, which also resizes the window first: a
        ;; message longer than the frame is wider than one row, and
        ;; `resize_mini_window` gives it the rows it needs from the
        ;; window above.
        ;; "`if (!NILP (echo_area_buffer[0]) || minibuf_level == 0)`"
        ;; (`xdisp.c:13783`) - **the echo area is displayed with no
        ;; message too**, which is what lets a grown minibuffer window
        ;; shrink back ("they return to their normal size ... when the
        ;; echo area becomes empty", `resize-mini-windows`).
        ;;
        ;; **An active prompt is resized for the same reason.** The
        ;; minibuffer window's row is the prompt's, and a prompt longer
        ;; than the window is wide wraps - `redisplay_window` calls
        ;; `resize_mini_window (w, false)` for it (`xdisp.c:20575`,
        ;; "we could have a message produced by set-minibuffer-message
        ;; displayed in the mini-window as an overlay, so resize the
        ;; mini-window if needed"), and `redisplay_internal` does the
        ;; same when the selected window is the minibuffer
        ;; (`:17575`). Without it a two-row prompt showed only its
        ;; first row - "only the top half of the minibuffer is
        ;; visible". The call is grow-only in the default mode, so a
        ;; prompt does not shrink the window and an empty echo buffer
        ;; does ("until we display an empty message, in which case the
        ;; window shrinks again", `resize-mini-window`, `:13432`).
        (let* ((mini (frame-minibuffer-window frame))
               (echo (and mini
                          (eq? frame (*current-frame*))
                          (echo-area-message-buffer)))
               (display-mini? (and mini (eq? frame (*current-frame*))
                                   (window-buffer mini)))
               (saved (and echo
                           (list (window-buffer mini)
                                 (window-point mini)
                                 (marker-position (%window-start mini)))))
               ;; Windows whose display was rebuilt this pass. They are
               ;; marked accurate only after *every* window has been
               ;; redisplayed, as GNU Emacs's `redisplay_internal` does
               ;; ("because this call resets flags in buffers which are
               ;; needed for proper redisplay", `xdisp.c:18038`):
               ;; `mark_window_display_accurate_1` resets `BEG_UNCHANGED`
               ;; and the `UNCHANGED_MODIFIED` ticks, so doing it per
               ;; window destroyed the changed-range information the
               ;; next window on the same buffer needs for `try_window_id`.
               (built-windows '()))
          (when display-mini?
            (when echo
              (set!window-buffer mini echo)
              (set-window-point! mini 1)
              (%window-start-set! mini 1))
            (resize-mini-window! mini #f))
          ;; One window at a time, build then draw, which is
          ;; `redisplay_window`'s own order.
          (for-each (lambda (w)
                    ;; A window with no buffer is never fresh - there is
                    ;; nothing to be fresh *about* - and `window-outdated?`
                    ;; has no buffer to ask either.
                    (unless (and (window-buffer w) (window-matrix-valid? w))
                      ;; **The matrix has room for the smallest font**
                      ;; (`required_matrix_height`): a buffer scaled down
                      ;; fits more lines in the same pixels than the
                      ;; frame's line count, and each needs a row.
                      (let* ((cols (window-body-width w))
                             (rows (max (window-body-height w)
                                        (%required-matrix-rows w))))
                        (ensure-window-matrices! w cols rows)
                        ;; **A window that shows no buffer builds
                        ;; nothing.** The minibuffer window is one until a
                        ;; prompt is read (`minibuffer-window-active-p`),
                        ;; and Emacs's `redisplay_window` likewise has
                        ;; nothing to display for a window whose
                        ;; `w->contents` is nil. Its current matrix is
                        ;; emptied instead, so the diff draws nothing over
                        ;; the row and the echo-area block below is what
                        ;; paints there.
                        (if (window-buffer w)
                            (begin
                              (display-window! w)
                              ;; A smaller face can be realized *while*
                              ;; the rows are built; Emacs notices
                              ;; (`fonts_changed`) and lays the window out
                              ;; again in the larger matrix
                              ;; (`need_larger_matrices`, `xdisp.c:21610`).
                              (let ((need (%required-matrix-rows w)))
                                (when (> need rows)
                                  (ensure-window-matrices! w cols need)
                                  (display-window! w)))
                              (set! built-windows (cons w built-windows)))
                            (let ((m (window-current-matrix w)))
                              (when m (clear-glyph-matrix m))))
                        (update-window! w)))
                    ;; **The scroll bar is updated for every window, fresh
                    ;; or not.** GNU Emacs's early paths out of
                    ;; `redisplay_window` jump to `finish_scroll_bars`
                    ;; (`xdisp.c:20543`, `:20563`), so a window that
                    ;; needed no rows still has its thumb position
                    ;; brought up to date; the bar is outside the glyph
                    ;; matrix and the row diff knows nothing about it.
                    ;;
                    ;; **A minibuffer window has no bar**, and the C says
                    ;; so by leaving `redisplay_window` before that label:
                    ;; `if (MINI_WINDOW_P (w)) ... goto finish_menu_bars`
                    ;; (`xdisp.c:20532`) - which is *past*
                    ;; `finish_scroll_bars` (`:21616`). `window-scroll-bars`
                    ;; still reports the frame's two columns for it
                    ;; (measured on Emacs 31.1), but nothing draws one.
                    (unless (window-minibuffer-p w)
                      (set-vertical-scroll-bar w)))
                    windows)
          ;; Now that every window of this frame has been displayed and
          ;; drawn, mark the rebuilt ones accurate. Under
          ;; `redisplay-frames!` the body windows are deferred until the
          ;; other frames are done too, so a buffer shown in more than
          ;; one frame keeps its changed-range bookkeeping until all of
          ;; its windows have been redisplayed. The minibuffer window is
          ;; marked now because the echo buffer installed for its display
          ;; is restored just below.
          (let ((box (*deferred-accurate-box*)))
            (for-each
             (lambda (w)
               (when (window-buffer w)
                 (if (and box (not (window-minibuffer-p w)))
                     (set-car! box (cons w (car box)))
                     (mark-window-display-accurate-1 w #t))))
             built-windows))
          ;; A bar whose window has gone is destroyed - the C's
          ;; `judge_scroll_bars_hook`, at the end of the frame's
          ;; redisplay.
          (display-redeem-scroll-bars (current-display) windows)
          ;; ...and the minibuffer window's own buffer back, with the
          ;; start and point it had.
          (when saved
            (set!window-buffer mini (car saved))
            (set-window-point! mini (cadr saved))
            (%window-start-set! mini (caddr saved))))
        ;; **No mode line for the minibuffer window**, which is Emacs's
        ;; `MINI_WINDOW_P` test in `display_mode_lines`: a minibuffer
        ;; window is one row and that row is its text.
        ;; The tab line first: it is the row above the text, and
        ;; `display_mode_lines` draws mode line, tab line, header line in
        ;; that order (`xdisp.c:28166`) because each `display_mode_line`
        ;; claims the next free row from the bottom - here the rows are
        ;; fixed, so the order does not matter and the tab line is drawn
        ;; where it is read.
        (for-each render-window-tab-line! body)
        (for-each render-window-mode-line! body)
        ;; Place the terminal cursor: in the minibuffer while one is
        ;; active (Emacs's `cursor-in-echo-area'), else at the selected
        ;; window's point - the only window whose cursor is drawn, there
        ;; being one cursor on a terminal.
        ;; **The cursor is the selected window's, and the echo area
        ;; needs no branch of its own.** GNU Emacs's
        ;; `get_window_cursor_type` (`xdisp.c:34825`) asks whether
        ;; `w == XWINDOW (echo_area_window)`; the echo area gets a cursor
        ;; only while `cursor-in-echo-area` says so, and otherwise the
        ;; selected window does. While a prompt is read the minibuffer
        ;; window **is** the selected window (`read_minibuf`'s
        ;; `Fselect_window (minibuf_window)`, `minibuf.c:841`), so the
        ;; ordinary path puts the cursor on the prompt - at point in the
        ;; input, which is where it belongs. Click into another window
        ;; and that window is selected, so the cursor goes there and the
        ;; prompt stays drawn, which is what typing there looks like.
        ;;
        ;; **This used to be two branches**, because the echo row was
        ;; painted by hand and was not a window: the prompt's column had
        ;; to be composed from the prompt's width and the buffer's
        ;; column. It is buffer text now, so the row's own scan counts
        ;; it.
        (let ((selected (or (and (*cursor-in-echo-area*)
                                 (frame-minibuffer-window frame))
                            (frame-selected-window frame))))
          ;; **A window with no buffer has no cursor to draw.** GNU
          ;; Emacs's frame is made with `make_minibuffer_window`, whose
          ;; `w->contents` is nil until `read_minibuf`'s
          ;; `set_window_buffer` (`minibuf.c:840`), and `redisplay_window`
          ;; has nothing to walk for one. This block used to read the
          ;; glyph under the cursor through the buffer with both #f in
          ;; that state - `window-point` of a bufferless window is its
          ;; unset marker - and the line scan raised "Wrong type argument
          ;; in position 2: #f".
          (when (and selected (window-buffer selected))
            (let ((at (cursor-screen-position selected)))
              (when at
                (let* ((buffer (window-buffer selected))
                       (cursor (get-window-cursor-type selected))
                       ;; the row the cursor's point is on, in the matrix
                       ;; `update-window!` has just marked current
                       (index (- (car at) (window-body-top selected)))
                       (matrix (window-current-matrix selected))
                       (row (and matrix (glyph-matrix-row-ref matrix index)))
                       (column (cdr at))
                       ;; **`w->phys_cursor.hpos`**: the glyph the cursor
                       ;; sits on, which is the one whose advance contains
                       ;; the cursor's pixel x - an *index*, where this
                       ;; used to hand the pixel offset on as one.
                       (hpos (phys-cursor-hpos row column))
                       ;; the glyph under the cursor is the *row's*
                       ;; (`get_phys_cursor_glyph`) - the row
                       ;; `update-window!` has just marked current for
                       ;; this window
                       (glyph (phys-cursor-glyph row hpos))
                       ;; **`w->phys_cursor_width`, and the row's
                       ;; metrics**: `display_and_set_cursor`
                       ;; (`xdisp.c:35379`) sets `phys_cursor_ascent` and
                       ;; `phys_cursor_height` from the glyph *row* and
                       ;; leaves the width `draw_phys_cursor_glyph`'s
                       ;; answer - the glyph's own advance. Frame-cell
                       ;; sizes here are what made the cursor absurdly
                       ;; small at a big text scale and absurdly big at a
                       ;; small one.
                       (cursor-width (phys-cursor-width row hpos))
                       (metrics (or (and row
                                         (cons (glyph-row-ascent row)
                                               (glyph-row-height row)))
                                    (let ((m (face-metrics (current-display)
                                                           (default-face-attrs))))
                                      (cons (car m) (+ (car m) (cdr m))))))
                       (cursor-y (or (and row (glyph-row-y row))
                                     (window-to-frame-pixel-y
                                      selected
                                      (window-pixel-y selected index)))))
                  (note-phys-cursor!
                   frame
                   (current-display)
                   selected
                   cursor-y
                   column
                   cursor-width
                   (cdr metrics) (car metrics)
                   (car glyph) (cdr glyph))
                  (draw-window-cursor! (current-display)
                                       selected
                                       cursor-y
                                       column
                                       cursor-width
                                       (cdr metrics) (car metrics)
                                       (car cursor) (cadr cursor)
                                       (car glyph) (cdr glyph)))))))
        ;; **The display's own cursor is placed once the frame's text is
        ;; written.** GNU Emacs's `update_frame` ends with
        ;; `tty_set_cursor` (`dispnew.c`), which reads the cursor
        ;; position the redisplay recorded (`w->cursor`) and addresses
        ;; the hardware cursor there; the visibility is `update_begin`/
        ;; `update_end`'s. It is a separate step from drawing the cursor
        ;; even on a window-system display, where the default method does
        ;; nothing because the toolkit owns its cursor.
        ;;
        ;; Placing it here, before `update-end!` shows it, is the order
        ;; in Emacs's own `update_frame_with_menu` - and it is the order
        ;; that cannot be seen: the cursor is addressed while
        ;; `update-begin!` still has it hidden, so it never appears at
        ;; whatever cell the last glyph write left it in.
        (let ((phys (hashq-ref *phys-cursors* frame)))
          (when phys
            ;; `(DISPLAY WINDOW ROW COLUMN ...)': the cursor is placed at
            ;; the row and column, not at the window that carries them.
            (set-terminal-cursor! (list-ref phys 0)
                                  (list-ref phys 2)
                                  (list-ref phys 3))))
        ;; The screen is what was drawn: the display's flush, which for
        ;; this terminal honours the full-repaint `clear-frame-area!'
        ;; asked for (partial-update optimizations desync the physical
        ;; terminal when lines merge).
        (update-end! (current-display))
        (flush-display! (current-display))
        )))


    ;;----------------------------------------------------------------
    ;; Where the mouse is
    ;;
    ;; What a mouse event carries: GNU Emacs's `make_lispy_position'
    ;; (`keyboard.c') as `posn-at-x-y' (`keyboard.c:13009') reaches it.
    ;; It is here rather than in `keyboard.sld' for the reason the rest
    ;; of this file's walks are: the half that finds a *character* is
    ;; `buffer_posn_from_coords', which is `xdisp.c''s, and it has to
    ;; walk rows exactly as the renderer does or the two will disagree
    ;; about which row a wrapped line's second half is on.
    ;;------------------------------------------------------------------

    (define track-mouse #f)
    ;; ^ GNU Emacs's `track-mouse' - a C variable of `xdisp.c' - which is
    ;; whether the display makes an *event* of pointer motion at all.
    ;; Nil, this tree's #f, means it does not: an ordinary pass of the
    ;; pointer over a window is not a key, because Emacs does not make
    ;; one, and a front end that reported motion whenever it happened
    ;; would hand the command loop a `mouse-movement' it has nothing
    ;; bound for - "undefined key" on every move.
    ;;
    ;; `mouse-drag-track' sets it for as long as a drag is being tracked,
    ;; which is the only time the editor wants to know where the pointer
    ;; is, and `pgtk.sld''s motion handler reads it before queueing
    ;; anything (the other values Emacs knows - `drag-tracking',
    ;; `dropping', `drag-source' - are all true here, which is the same
    ;; test the C's front ends make: `!NILP (track_mouse)').
    ;;
    ;; **A plain variable and not a parameter**, because Emacs's is a
    ;; plain Lisp variable: `mouse-drag-track' `setq's it, saves the old
    ;; value in `old-track-mouse' and puts it back from the cleanup its
    ;; transient map runs on exit. There is no dynamic extent for a
    ;; parameter to be the analogue of - the cleanup runs after the
    ;; command that installed it has returned.
    ;;--------------------------------------------------------------

    (define (%posn-char-at texts from to column)
      ;; The offset within TEXTS of the character drawn at display COLUMN,
      ;; walking `from' to `to' and adding each text's own width - a wide
      ;; character takes two columns and a `display' property's string takes
      ;; its own - so counting characters would land a cell to the left of
      ;; what was clicked.
      ;;
      ;; The accumulation is `texts-width''s and `scan_for_column''s, which
      ;; is the walk the row was *drawn* with, so this cannot disagree with
      ;; what is on the screen. It walked the line's characters instead,
      ;; which is right only for a line no `display' property stands in -
      ;; and the one line in this tree that has one is Dired's disk-space
      ;; header, which is exactly where a click would land a cell out.
      ;;
      ;; It stops at `to': a click past the end of a slice is the end of
      ;; the slice.
      ;;--------------------------------------------------------------
      (let loop ((i from) (c 0))
        (if (or (>= i to) (>= c column))
            (min i to)
            (loop (+ i 1) (+ c (texts-width texts i c))))))

    (define (remember-mouse-glyph frame x y)
      ;; GNU Emacs's `remember_mouse_glyph' (`xdisp.c:2778'): "Return the
      ;; extents of glyph in FRAME for mouse event generation", as
      ;; `(X Y WIDTH HEIGHT)' in the frame's own units.
      ;;
      ;; **What it is for.** `note_mouse_movement' (`pgtkterm.c:5892')
      ;; remembers the glyph the pointer was last reported on and treats a
      ;; report that is still inside it as *no movement at all* - "If not,
      ;; ask for another motion event, so we can check again the next time
      ;; it moves." That filter is what makes a drag past the edge of a
      ;; window keep scrolling while the pointer is held out there: a
      ;; mouse reports its position many times a second, and only the
      ;; reports that leave the glyph become events a command can see.
      ;;
      ;; **A glyph here is the cell.** Emacs's version reads the window's
      ;; *glyph matrix* and answers the rectangle of the glyph under the
      ;; pointer in pixels - two cells wide for a wide character, the whole
      ;; row for a mode line glyph. This tree has no glyph matrix: a window
      ;; is drawn from the buffer a line at a time, and a character is one
      ;; cell wide except a wide one, which is two (`char-display-width').
      ;; So the extents are the cell, which is what Emacs answers for an
      ;; ordinary character anyway, and its `virtual_glyph' branch - "if
      ;; there is no glyph under the mouse, divide the screen into a grid
      ;; of the smallest glyph in the frame" - is the same answer for
      ;; everything else.
      ;;
      ;; The one place the two differ is a *wide* character: Emacs
      ;; remembers it as two cells wide, so a pointer moving within it is
      ;; not movement, where here it is. The difference can only make this
      ;; tree report *more* movement than Emacs and never less, and the
      ;; `mouse-position' query the drag scrolls by is unaffected by it.
      ;;--------------------------------------------------------------
      (let ((display (frame-output frame)))
        (list x y
              (if display (column-width display) 1)
              (if display (line-height display) 1))))

    (define (%window-row-at-pixel-y window y)
      ;; The desired/current glyph row whose pixel band contains Y, or
      ;; `#f`. GNU Emacs reads the row from `w->current_matrix` in
      ;; `buffer_posn_from_coords`; the rows' `y` are frame pixels and
      ;; their heights are the faces' (`row->y`, `row->height`).
      ;;--------------------------------------------------------------
      (let ((matrix (or (window-current-matrix window)
                        (window-desired-matrix window))))
        (and matrix
             (let ((rows (glyph-matrix-rows matrix)))
               (let loop ((i 0))
                 (if (>= i (vector-length rows))
                     #f
                     (let ((row (vector-ref rows i)))
                       (if (and row (glyph-row-enabled? row)
                                (>= y (glyph-row-y row))
                                (< y (+ (glyph-row-y row)
                                        (glyph-row-height row))))
                           row
                           (loop (+ i 1))))))))))

    (define (%buffer-posn-from-pixels window y x)
      ;; The buffer position drawn at frame pixel (X, Y) in WINDOW -
      ;; `buffer_posn_from_coords`'s glyph walk (`xdisp.c:17110`), not a
      ;; cell division. Each glyph's `pixel_width` is its face font's
      ;; advance, so a click in a proportional or scaled row lands on the
      ;; character actually under the pointer.
      ;;
      ;; The row's glyphs are one per buffer column for text this
      ;; redisplay builds, so the glyph index is the column offset from
      ;; `row->start`. Overlay-string glyphs are the exception: they are
      ;; additional glyphs with no buffer column of their own, and a click
      ;; in one answers through the index it lands on (named in
      ;; DEPARTURES.md).
      ;;--------------------------------------------------------------
      (let ((row (%window-row-at-pixel-y window y)))
        (if (not row)
            ;; No matrix (first display): fall back to the window's start,
            ;; which is the only position known to be there.
            (window-start window)
            (let* ((start (glyph-row-start row))
                   (end (glyph-row-end row))
                   (glyphs (glyph-row-glyphs row))
                   (used (glyph-row-used row))
                   (local (- x (glyph-row-x row))))
              (if (< local 0)
                  start
                  (let loop ((i 0) (cum 0))
                    (cond
                     ((>= i used) end)
                     ((< local (+ cum (glyph-pixel-width
                                       (vector-ref glyphs i))))
                      (+ start i))
                     (else
                      (loop (+ i 1)
                            (+ cum (glyph-pixel-width
                                    (vector-ref glyphs i))))))))))))

    (define (buffer-posn-from-coords window row column)
      ;; GNU Emacs's `buffer_posn_from_coords' (`xdisp.c'): the buffer
      ;; position of the character at ROW and COLUMN within WINDOW, both
      ;; counted from the window's own top-left corner. This tree counts
      ;; *cells* where the C counts pixels and glyphs.
      ;;
      ;; The walk is the renderer's own - the same `line-display-texts'
      ;; and `%window-line-slices' that `render-window-rows!' uses,
      ;; advanced by the same `line-next-start', and landing within a row
      ;; by `%posn-char-at', which is the row's own measure - which is what
      ;; makes the answer agree with what is on the screen. A second walk written by hand would be
      ;; free to disagree, and this file has a section on how that goes.
      ;;
      ;; #f when the coordinates are past the end of the text: there is
      ;; no character there to point at.
      ;;--------------------------------------------------------------
      (let ((ed (window-buffer window))
            (vheight (window-body-height window))
            (start (window-start window)))
        ;; LAST-END carries the end of the line the walk last passed, and
        ;; is what a click *below* the text answers: there is no character
        ;; on that row, and Emacs's `buffer_posn_from_coords' walks the
        ;; rows it can and stops at the last one it reached, so a click
        ;; under a short file puts point at the end of the text. #f means
        ;; the window had no text at all to answer with.
        (let loop ((r 0) (line-start start) (last-end #f))
          (cond
           ((>= r vheight) last-end)
           ((not line-start) last-end)
           (else
            (let* ((texts (line-display-texts ed line-start))
                   (slices (%window-line-slices window texts line-start)))
              (cond
               ((null? slices) last-end)
               ((< row (+ r (length slices)))
                (let ((slice (list-ref slices (- row r))))
                  (+ line-start
                     (%posn-char-at texts (car slice) (cdr slice)
                                    column))))
               ((not (line-next-start ed line-start))
                (text-editor-get-end-of-line ed line-start))
               (else
                (loop (+ r (length slices))
                      (line-next-start ed line-start)
                      (text-editor-get-end-of-line ed line-start))))))))))

    (define (%tab-line-string-at line pos)
      ;; The tab line's string that POS was drawn from, and POS's index in
      ;; it: the `(STRING . POS)` OBJECT field of a position list.
      ;;
      ;; **GNU Emacs's redisplay stores one of these per string** that
      ;; `format-mode-line` lays out (`store_mode_line_string`,
      ;; `xdisp.c:27444`), so `posn-string` on a tab-line hit gives *that
      ;; tab's own string* - which is what `tab-line--get-tab-property`
      ;; reads its `tab` property at position 1 of (`tab-line.el:854`).
      ;; This renderer formats the whole row into one string, so the
      ;; segment is rebuilt from the `tab` property's run: a tab's string
      ;; is `(concat SEPARATOR TAB-STRING)` (`tab-line.el:718`), so it
      ;; begins one character before the run - and a click on the
      ;; separator belongs to the string that follows it. Without this,
      ;; position 1 of the *whole row* is always the first tab, so every
      ;; click selected the first tab (and a click on a close button
      ;; closed it).
      ;;
      ;; A position outside any `tab` run - the scroll arrows, the `+`
      ;; button, the empty separator at the end - answers the whole row,
      ;; which is what it answered before and all those commands read.
      ;;--------------------------------------------------------------
      (let* ((len (string-length line))
             (pos (max 0 (min pos (max 0 (- len 1)))))
             (here (get-text-property pos 'tab line))
             (next (and (< (+ pos 1) len)
                        (get-text-property (+ pos 1) 'tab line))))
        (if (not (or here next))
            (cons line pos)
            ;; The run of one `tab` value, walked rather than asked of
            ;; `previous-single-property-change`: that answers nil at the
            ;; *first* character of a run, and 4 (not 5) at the start of
            ;; the next one - Emacs's own answers, measured - which is not
            ;; a boundary this can use directly.
            (let* ((start (if here pos (+ pos 1)))
                   (value (get-text-property start 'tab line))
                   (start (let loop ((i start))
                            (if (and (> i 0)
                                     (equal? (get-text-property (- i 1) 'tab line)
                                             value))
                                (loop (- i 1))
                                i)))
                   (end (let loop ((i start))
                          (if (and (< i len)
                                   (equal? (get-text-property i 'tab line)
                                           value))
                              (loop (+ i 1))
                              i)))
                   (seg-start (max 0 (- start 1))))
              (cons (%substring line seg-start end)
                    (- pos seg-start))))))

    (define (current-bidi-paragraph-direction . args)
      ;; GNU Emacs's `current-bidi-paragraph-direction'
      ;; (`xdisp.c:26952'): "Return paragraph direction at point in
      ;; BUFFER. Value is either `left-to-right' or `right-to-left'."
      ;;
      ;; **This redisplay has no bidi iterator**, so the C's three-way
      ;; gate - `bidi-display-reordering', multibyte-ness and
      ;; `redisplay__inhibit_bidi' (`:26975'-`:26980') - is not carried,
      ;; and a paragraph whose direction the bidi algorithm would have
      ;; to determine is laid out left to right, which is what the
      ;; renderer does. What *is* honoured is the buffer-local
      ;; `bidi-paragraph-direction' (`:26981'): a caller that sets it
      ;; gets the answer Emacs would give. Its global default is not
      ;; carried - there is no `setq-default' for it here - which is
      ;; the named departure.
      ;;--------------------------------------------------------------
      (let* ((buffer (if (and (pair? args) (car args))
                         (car args)
                         (current-buffer)))
             (explicit (and buffer
                            (buffer-local-value buffer
                                                'bidi-paragraph-direction
                                                #f))))
        (or explicit 'left-to-right)))

    (define (posn-at-x-y x y frame)
      ;; GNU Emacs's `posn-at-x-y' (`keyboard.c:13009'), which is
      ;; `make_lispy_position' with a timestamp of 0 and the frame's
      ;; default text area: the *position list* a mouse event carries,
      ;;
      ;;   (WINDOW AREA-OR-POS (X . Y) TIMESTAMP)
      ;;
      ;; which the `posn-' accessors in `subr.sld' walk.
      ;;
      ;; **X and Y are pixels, and everything below is cells**, so this
      ;; is where the display is asked how big a cell is. Emacs's
      ;; `window_from_coordinates' takes pixels and converts against each
      ;; window's own edges; a cell is one column and one row of the
      ;; frame here, for every window in it.
      ;;
      ;; The window is found by its own screen rectangle, which every
      ;; window carries (`window-top', `window-left', `window-width',
      ;; `window-height' - Emacs's `w->top_line' and its neighbours). A
      ;; response on its last row is the mode line, which is the one
      ;; non-text area this tree has: a press on a border, a fringe or a
      ;; scroll bar has no window here to be on, and Emacs's other area
      ;; symbols are not answered.
      ;;--------------------------------------------------------------
      (let ((column (quotient (inexact->exact (round x))
                              (column-width (current-display))))
            (row (quotient (inexact->exact (round y))
                           (line-height (current-display))))
            (x-pixel (inexact->exact (round x)))
            (y-pixel (inexact->exact (round y))))
        (let loop ((rest (window-list frame)))
          (cond
           ((< row (frame-top-margin frame))
            ;; **The menu bar and the tab bar.** GNU Emacs's
            ;; `make_lispy_position` answers `(FRAME menu-bar (X . Y)
            ;; TIME)' for a position in the frame's top margin, which is
            ;; what `menu-bar-open-mouse` and `popup-menu` read - and
            ;; `tab-bar` for the rows the tab bar occupies, which is what
            ;; `tab-bar--event-to-item` reads. **The tab bar's rows are
            ;; below the menu bar's** - `display_tab_bar` starts its
            ;; iterator at `FRAME_MENU_BAR_LINES` (`xdisp.c:14717`).
            (list frame
                  (if (< row (- (frame-top-margin frame)
                                (%frame-tab-bar-lines frame)))
                      'menu-bar
                      'tab-bar)
                  (cons x y) 0))
           ((null? rest)
            ;; Outside every window: Emacs answers the frame, and the
            ;; position of a frame is the frame.
            (list frame #f (cons x y) 0))
           (else
            (let* ((w (car rest))
                   (left (window-left w))
                   (width (window-width w))
                   (w-top-px (window-pixel-top w))
                   (w-left-px (window-pixel-left w))
                   (w-height-px (window-pixel-height w))
                   (w-width-px (window-pixel-width w))
                   (bar-px (if (window-vertical-scroll-bar-type w)
                               (window-config-scroll-bar-width w)
                               0))
                   (bar-left (if (eq? (window-vertical-scroll-bar-type w) 'left)
                                 w-left-px
                                 (- (+ w-left-px w-width-px) bar-px))))
              (if (and (>= y-pixel w-top-px)
                       (< y-pixel (+ w-top-px w-height-px))
                       (>= x-pixel w-left-px)
                       (< x-pixel (+ w-left-px w-width-px)))
                  ;; **The posn stores coordinates RELATIVE to the
                  ;; window**, which is what `make_lispy_position` does
                  ;; (`keyboard.c:5896`: "Pixel coordinates relative to
                  ;; the window corner") and what `x_popup_menu_1` adds
                  ;; the window's pixel edges back to; a text-area click
                  ;; is relative to the text area's own corner
                  ;; (`:5909`). Storing the frame pixels instead makes
                  ;; every reader that adds an origin count them twice -
                  ;; a mode-line menu opened a whole cell-size away from
                  ;; the click.
                  (cond
                   ;; **`ON_VERTICAL_BORDER`: a line row's grabbable edge.**
                   ;; `coordinates_in_window` tests the mode, header and
                   ;; tab line rows *before* the scroll bar columns, and
                   ;; answers `ON_VERTICAL_BORDER` for the one-column strip
                   ;; at the window's edge - the part of the line that sits
                   ;; over a toolkit scroll bar - "to be able to resize
                   ;; windows horizontally in case we're using toolkit
                   ;; scroll bars" (`window.c:1405-1418`). `note_mouse_
                   ;; highlight` answers the horizontal-drag cursor for it
                   ;; and the help string "drag-mouse-1: resize"
                   ;; (`xdisp.c:37257`), and `[vertical-line down-mouse-1]`
                   ;; is `mouse-drag-vertical-line`.
                   ((and (or (and (> (window-tab-line-height w) 0)
                                  (>= y-pixel w-top-px)
                                  (< y-pixel (window-box-top w)))
                             (and (>= y-pixel (+ (window-box-top w)
                                                 (window-box-height w)))
                                  (< y-pixel (+ w-top-px w-height-px))
                                  (not (window-minibuffer-p w))))
                         (let ((side (window-vertical-scroll-bar-type w)))
                           (or (and (memq side '(#f right))
                                    (window-right-border? w)
                                    (= column (+ left width -1)))
                               (and (eq? side 'left)
                                    (not (window-leftmost? w))
                                    (= column left)))))
                    (list w 'vertical-line
                          (cons (- x-pixel w-left-px) (- y-pixel w-top-px)) 0))
                   ;; **The tab line.** GNU Emacs's `coordinates_in_window`
                   ;; tests `WINDOW_WANTS_TAB_LINE_P` before the mode line
                   ;; and answers `(WINDOW tab-line (X . Y) TIME OBJECT)`,
                   ;; where OBJECT is the string drawn there and the
                   ;; character in it - the same `posn-string` shape a click
                   ;; on a display string gives, and the reason a tab can be
                   ;; clicked at all: `current_active_maps` reads the
                   ;; string's `keymap' property from it.
                   ;;
                   ;; The string is the one the last redisplay drew
                   ;; (`window-last-tab-line`, this renderer's record of it),
                   ;; so the answer agrees with what is on the screen.
                   ((and (> (window-tab-line-height w) 0)
                         (>= y-pixel w-top-px)
                         (< y-pixel (window-box-top w)))
                    (let* ((record (window-last-tab-line w))
                           (line (and record (car record)))
                           ;; The tab line is drawn across the window's
                           ;; whole width from its left edge, fringes
                           ;; included (`display_tab_bar`), so the
                           ;; character under the pointer is measured
                           ;; from there and not from the text area.
                           (pos (- column left)))
                      (if (and line (string? line)
                               (>= pos 0) (< pos (string-length line)))
                          (list w 'tab-line
                                (cons (- x-pixel w-left-px)
                                      (- y-pixel w-top-px)) 0
                                (%tab-line-string-at line pos))
                          (list w 'tab-line
                                (cons (- x-pixel w-left-px)
                                      (- y-pixel w-top-px)) 0))))
                   ((and (>= y-pixel (+ (window-box-top w)
                                        (window-box-height w)))
                         (< y-pixel (+ w-top-px w-height-px))
                           ;; **A minibuffer window has no mode line**, so
                           ;; its one row is text - GNU Emacs's
                           ;; `coordinates_in_window` asks
                           ;; `WINDOW_WANTS_MODELINE_P`, which is false for
                           ;; `MINI_WINDOW_P`. Reporting `mode-line` here
                           ;; is what made a click on the prompt a click on
                           ;; nothing: `posn-point` is nil for that area, so
                           ;; the prompt was selected but point never moved
                           ;; in it.
                           (not (window-minibuffer-p w)))
                    ;; **The mode line's string is the event's object**,
                    ;; which is GNU Emacs's `store_mode_line_string`
                    ;; (`xdisp.c`): the redisplay records each string it
                    ;; lays down in the glyph row, so a click's position
                    ;; carries `(STRING . CHARPOS)` and
                    ;; `current_active_maps` can read that string's
                    ;; `keymap`/`local-map` properties. Without it every
                    ;; mode-line item looked like plain mode line and
                    ;; nothing in `bindings.el` was clickable.
                    (let* ((record (window-last-mode-line w))
                           (line (and record (car record)))
                           ;; The mode line spans the window's pixels
                           ;; (`display_mode_line`), fringes and all.
                           (pos (- column left)))
                      (if (and line (string? line)
                               (>= pos 0) (< pos (string-length line)))
                          (list w 'mode-line
                                (cons (- x-pixel w-left-px)
                                      (- y-pixel w-top-px)) 0
                                (cons line pos))
                          (list w 'mode-line
                                (cons (- x-pixel w-left-px)
                                      (- y-pixel w-top-px)) 0))))
                   ;; **The scroll bar columns answer the bar only below
                   ;; the lines above.** `coordinates_in_window` tests
                   ;; the mode line and tab line *first*
                   ;; (`window.c:1396-1418`) and the scroll bar columns
                   ;; after them (`:1466`), so a point in the bar columns
                   ;; on the mode line row is a mode-line point - the
                   ;; mode line is drawn across the bar area, and clicking
                   ;; there drags the window edge. The toolkit widget
                   ;; really is over the body columns, so a real click
                   ;; never reaches here; a posn asked for from Lisp does.
                   ((and (> bar-px 0)
                         (>= x-pixel bar-left)
                         (< x-pixel (+ bar-left bar-px)))
                    (list w 'vertical-scroll-bar
                          (cons (- x-pixel w-left-px) (- y-pixel w-top-px))
                          0))
                   ;; **A text row's border column.** With no scroll
                   ;; bars the vertical border is the window's last
                   ;; column, and `coordinates_in_window` answers
                   ;; `ON_VERTICAL_BORDER` for it (`window.c:1448-1453`) -
                   ;; the horizontal-drag handle.
                   ((and (not (window-vertical-scroll-bar-type w))
                         (window-right-border? w)
                         (let* ((display (frame-output (window-frame w)))
                                (graphical (and display
                                                (window-system-display? display)))
                                (border-x
                                 (if graphical
                                     (+ (window-box-left w)
                                        (window-box-width w))
                                     (- (+ w-left-px w-width-px) 1))))
                           (and (>= x-pixel border-x)
                                (< x-pixel (+ border-x 1)))))
                    (list w 'vertical-line
                          (cons (- x-pixel w-left-px) (- y-pixel w-top-px))
                          0))
                   ;; **The fringes.** `coordinates_in_window`
                   ;; answers `ON_LEFT_FRINGE`/`ON_RIGHT_FRINGE` for the
                   ;; gutter pixels (`window.c:1465`), before the text
                   ;; area's own mapping. They are pixels, not columns:
                   ;; an 8-pixel fringe is narrower than a zoomed cell.
                   ((< x-pixel (window-box-left w))
                    (list w 'left-fringe
                          (cons (- x-pixel w-left-px)
                                (- y-pixel (window-box-top w))) 0))
                   ((>= x-pixel (+ (window-box-left w)
                                   (window-box-width w)))
                    (list w 'right-fringe
                          (cons (- x-pixel w-left-px)
                                (- y-pixel (window-box-top w))) 0))
                   (else
                    (list w (%buffer-posn-from-pixels w y-pixel x-pixel)
                          (cons (- x-pixel (window-box-left w))
                                (- y-pixel (window-box-top w)))
                          0)))
                  (loop (cdr rest)))))))))

    ;;----------------------------------------------------------------
    ;; What the pointer is over - `note_mouse_highlight` (`xdisp.c:37061`)
    ;;----------------------------------------------------------------

    (define (mouse-face-at window position)
      ;; The `mouse-face` in effect at POSITION in WINDOW, as
      ;; `(VALUE BEG END)`, or #f. GNU Emacs's
      ;; `get_char_property_and_overlay` half of `note_mouse_highlight`
      ;; (`xdisp.c:37523`): "Find the highest priority overlay with a
      ;; mouse-face", and when there is none, the text property - with
      ;; the run its `previous-single-property-change` and
      ;; `next-single-property-change` answer, bounded by the window's
      ;; visible text as the C bounds them.
      ;;--------------------------------------------------------------
      (let ((buffer (window-buffer window)))
        (with-current-buffer buffer
          (let ((overlay
                 (let loop ((ovs (overlays-at position #t)))
                   ;; `overlays-at` with SORTED is already in *decreasing*
                   ;; priority order (`buffer.c`), which is the order the
                   ;; C's own loop reads backwards.
                   (cond ((null? ovs) #f)
                         ((overlay-get (car ovs) 'mouse-face) (car ovs))
                         (else (loop (cdr ovs)))))))
            (if overlay
                (list (overlay-get overlay 'mouse-face)
                      (overlay-start overlay)
                      (overlay-end overlay))
                (let ((value (get-text-property position 'mouse-face)))
                  (and value
                       (list value
                             (or (previous-single-property-change
                                  (+ position 1) 'mouse-face
                                  buffer (window-start window))
                                 (buffer-text-base (text-editor-text buffer)))
                             (or (next-single-property-change
                                  position 'mouse-face
                                  buffer (window-end window))
                                 (buffer-text-z (text-editor-text buffer)))))))))))

    (define (clear-mouse-face!)
      ;; GNU Emacs's `clear_mouse_face` (`xdisp.c:35680`): take the
      ;; highlight off the window that has it, and answer whether there
      ;; was one to take off.
      ;;--------------------------------------------------------------
      (if (not %mouse-face-window)
          #f
          (begin
            (mark-window-display-accurate-1 %mouse-face-window #f)
            (set! %mouse-face-window #f)
            (set! %mouse-face-beg #f)
            (set! %mouse-face-end #f)
            (set! %mouse-face-attrs #f)
            (set! %mouse-face-string #f)
            #t)))

    ;;----------------------------------------------------------------
    ;; The pointer's shape - `define_frame_cursor1` (`xdisp.c:36592`)
    ;;----------------------------------------------------------------
    ;;
    ;; `note_mouse_highlight` decides two things: which text wears the
    ;; mouse face, and what shape the pointer has over the area under it
    ;; ("Change the mouse pointer according to what is under it",
    ;; `xdisp.c:36790`, and the `set_cursor:` label at `:37701`). The
    ;; shape is *not* gated on `mouse-highlight` - that variable only
    ;; decides whether text lights up - and that is why the cursor is
    ;; noted before the face machinery below.

    (define (pointer-kind pointer)
      ;; GNU Emacs's `define_frame_cursor1`'s mapping of a `pointer` text
      ;; property value to a cursor (`xdisp.c:36600`). An unknown value is
      ;; the nontext cursor, as there.
      ;;--------------------------------------------------------------
      (case pointer
        ((arrow) 'nontext)
        ((hand) 'hand)
        ((text) 'text)
        ((hdrag) 'horizontal-drag)
        ((nhdrag) 'vertical-drag)
        ((vdrag) 'scrollbar)
        ((hourglass) 'hourglass)
        ((modeline) 'modeline)
        (else 'nontext)))

    (define (mode-line-draggable? window area)
      ;; Whether AREA is a line whose window edge can be dragged - the C's
      ;; `draggable_window_top_line`/`_bottom_line` (`xdisp.c:36777`):
      ;;
      ;;   bottom = ON_MODE_LINE && (!WINDOW_BOTTOMMOST_P (w)
      ;;                             || minibuf_level
      ;;                             || NILP (Vresize_mini_windows))
      ;;   top    = (ON_HEADER_LINE || ON_TAB_LINE) && !WINDOW_TOPMOST_P (w)
      ;;
      ;; `minibuf_level` is "a prompt is up", which this tree's
      ;; `*minibuffer*` answers; a minibuffer window is resized even at
      ;; the frame's bottom because `mouse-drag-mode-line` allows it for
      ;; the same two reasons (`mouse.el:1088`).
      ;;--------------------------------------------------------------
      (cond
       ((eq? area 'mode-line)
        (or (not (window-at-side-p window 'bottom))
            (*minibuffer*)
            (not (*resize-mini-windows*))))
       ((eq? area 'tab-line)
        (not (window-at-side-p window 'top)))
       (else #f)))

    (define (string-mouse-face-at string position)
      ;; The `mouse-face` in effect at POSITION in STRING, as
      ;; `(VALUE BEG END)`, or #f - GNU Emacs's
      ;; `note_line_or_margin_highlight` (`xdisp.c:36899`).
      ;;
      ;; The run is the *string*'s: the backward walk starts at
      ;; `charpos + 1` so that a run beginning at the character under the
      ;; pointer is included, the forward walk at the character itself,
      ;; and a walk that finds nothing is the string's own edge. That is
      ;; the C's `Fprevious_single_property_change (charpos + 1, ...)`
      ;; and `Fnext_single_property_change (pos, ...)` with their nil
      ;; answers replaced by 0 and `SCHARS`.
      ;;--------------------------------------------------------------
      ;;
      ;; **The run cannot cross a format element either.** In Emacs each
      ;; element is its own string object, so the property walk within it
      ;; stops at its edge; this tree's line is one flattened string, and
      ;; `mode-line-elt-no` is the stand-in for that identity. Without
      ;; it the four adjacent items of Emacs's default line (`:`, the two
      ;; flags and the remote flag, all sharing the `mode-line-highlight`
      ;; value) lit up together, where Emacs boxes them one at a time.
      ;;--------------------------------------------------------------
      (let ((n (string-length string)))
        (and (> n 0)
             (let* ((pos (min (max position 0) (- n 1)))
                    (value (get-text-property pos 'mouse-face string)))
               (and value
                    (let ((beg (or (previous-single-property-change
                                    (+ pos 1) 'mouse-face string #f)
                                   0))
                          (end (or (next-single-property-change
                                    pos 'mouse-face string #f)
                                   n))
                          (elt-beg
                           (or (previous-single-property-change
                                (+ pos 1) 'mode-line-elt-no string #f)
                               0))
                          (elt-end
                           (or (next-single-property-change
                                pos 'mode-line-elt-no string #f)
                               n))
                          ;; A lighter's own run, for the reason the
                          ;; element's is here: Emacs's lighters are
                          ;; separate string objects, and hovering one
                          ;; lights only it.
                          (lit-beg
                           (or (previous-single-property-change
                                (+ pos 1) 'mode-line-lighter string #f)
                               0))
                          (lit-end
                           (or (next-single-property-change
                                pos 'mode-line-lighter string #f)
                               n)))
                      (list value
                            (max beg elt-beg lit-beg)
                            (min end elt-end lit-end))))))))

    (define (string-pointer-at string position)
      ;; The `pointer` text property of STRING at POSITION, clamped to the
      ;; string - "CHARPOS can be beyond the last position of STRING due,
      ;; e.g., to min-width 'display' property" (`xdisp.c:36736`).
      ;;--------------------------------------------------------------
      (let ((n (string-length string)))
        (and (> n 0)
             (get-text-property (min (max position 0) (- n 1))
                                'pointer string))))

    (define (string-property-run-at posn prop)
      ;; The substring of POSN's string around its position that shares
      ;; PROP's value - what Emacs gets free from a posn's *string
      ;; object*: each mode-line element there is a string of its own, so
      ;; `posn-object` is exactly the run. This renderer's mode line is
      ;; one flattened string, so the run is cut out here.
      ;;
      ;; It is how a click on the minor-mode lighters finds `(""
      ;; ,visible)` - the string `lookup-minor-mode-from-indicator`
      ;; compares against a lighter (`mouse.el:298`, `bindings.el:956`).
      ;;--------------------------------------------------------------
      (let ((s (posn-string posn)))
        (and (pair? s)
             (let* ((string (car s))
                    (n (string-length string)))
               (and (> n 0)
                    (let* ((pos (min (max (cdr s) 0) (- n 1)))
                           (run (lambda (p)
                                  (list (or (previous-single-property-change
                                             (+ pos 1) p string #f)
                                            0)
                                        (or (next-single-property-change
                                             pos p string #f)
                                            n))))
                           (own (run prop))
                           ;; The walk cannot cross a format element
                           ;; (`mode-line-elt-no`) any more than a
                           ;; lighter's own run (`mode-line-lighter`) -
                           ;; both stand in for the per-string identity
                           ;; Emacs's redisplay keeps.
                           (elt (run 'mode-line-elt-no))
                           (lit (run 'mode-line-lighter)))
                      (substring string
                                 (max (car own) (car elt) (car lit))
                                 (min (cadr own) (cadr elt) (cadr lit)))))))))

    (define (string-keymap-at? string position)
      ;; Whether the string under the pointer is a clickable mode-line
      ;; item: `get_text_property (pos, Qlocal_map, string)` or `Qkeymap`
      ;; that is a keymap (`xdisp.c:36802`). Such a glyph keeps the
      ;; nontext pointer - the mode line is not a resize handle there.
      ;;--------------------------------------------------------------
      (let ((n (string-length string)))
        (and (> n 0)
             (let ((pos (min (max position 0) (- n 1))))
               (or (keymapp (get-text-property pos 'local-map string))
                   (keymapp (get-text-property pos 'keymap string)))))))

    (define (text-pointer-at window position)
      ;; The `pointer` property under a text position: overlays first, in
      ;; decreasing priority order, then the buffer's text property
      ;; (`xdisp.c:37660`).
      ;;--------------------------------------------------------------
      (let ((buffer (window-buffer window)))
        (with-current-buffer buffer
          (let loop ((overlays (overlays-at position)))
            (cond ((null? overlays)
                   (get-text-property position 'pointer buffer))
                  ((overlay-get (car overlays) 'pointer)
                   (overlay-get (car overlays) 'pointer))
                  (else (loop (cdr overlays))))))))

    (define (frame-cursor-for-posn posn run)
      ;; What the pointer's shape is over POSN - the C's `set_cursor:`
      ;; decision, in its order: a `pointer` property wins over
      ;; everything; then the named areas; then the text area, where a
      ;; `mouse-face` run answers the hand cursor.
      ;;--------------------------------------------------------------
      (let* ((area (posn-area posn))
             (window (posn-window posn))
             (position (posn-point posn))
             (string (posn-string posn))
             (pointer
              (or (and (pair? string) (string-pointer-at (car string)
                                                        (cdr string)))
                  (and (window-type? window)
                       (integer? position)
                       (text-pointer-at window position)))))
        (cond
         (pointer (pointer-kind pointer))
         ((memq area '(menu-bar tab-bar)) 'nontext)
         ;; `ON_VERTICAL_SCROLL_BAR` and `ON_HORIZONTAL_SCROLL_BAR` answer
         ;; the display's own scroll-bar cursors (`xdisp.c:36617`):
         ;; `vertical_scroll_bar_cursor` is `GDK_SB_V_DOUBLE_ARROW` and
         ;; `horizontal_scroll_bar_cursor` `GDK_SB_H_DOUBLE_ARROW`
         ;; (`pgtkterm.c:7243-7248`).
         ((eq? area 'vertical-scroll-bar) 'scrollbar)
         ((eq? area 'horizontal-scroll-bar) 'horizontal-scrollbar)
         ((eq? area 'vertical-line) 'horizontal-drag)
         ((memq area '(mode-line tab-line))
          (if (and (window-type? window)
                   (mode-line-draggable? window area)
                   (not (and (pair? string)
                             (string-keymap-at? (car string) (cdr string)))))
              'vertical-drag
              'nontext))
         (run 'hand)
         (else 'text))))

    (define (note-frame-cursor frame posn run)
      ;; Ask the display to show the shape the area under the pointer
      ;; asks for - `FRAME_RIF (f)->define_frame_cursor`
      ;; (`xdisp.c:37702`). A display with no pointer (a terminal) does
      ;; nothing: its method is the default.
      ;;--------------------------------------------------------------
      (let ((display (and frame (frame-output frame))))
        (and display
             (display-define-frame-cursor display frame
                                          (frame-cursor-for-posn posn run)))))

    ;;----------------------------------------------------------------
    ;; The help echo - `note_mouse_highlight`'s other half
    ;;----------------------------------------------------------------
    ;;
    ;; "If the mouse moved onto or out of a `mouse-face` region, start
    ;; displaying the highlighted text" is half of `note_mouse_highlight`
    ;; (`xdisp.c:37061`); the other half is the `help-echo` property, the
    ;; text a tooltip shows. The C finds it in three places - an overlay's
    ;; property, the buffer's text property, or the *string* drawn on a
    ;; mode line or tab line - and hands it, with the window and object it
    ;; was found in, to `show_help_echo` (`keyboard.c:2259`), which runs
    ;; the display function `tooltip.el` installs.
    ;;
    ;; **A named departure**: the C makes a `help-echo` *event* and
    ;; `read_char` shows it between commands, so a help function's
    ;; side-effects run in the command loop. This renderer calls
    ;; `show-help-echo` from the motion handler itself, as it already
    ;; does for the mouse face, because this front end's pointer events
    ;; are dispatched from Gtk signals and there is no read to carry the
    ;; event. `show_help_echo` swallows errors either way, so what runs
    ;; where is the only difference.

    (define *show-help-echo-function* (make-parameter #f))
    ;; ^ `show_help_echo` is `keyboard.c`'s and this library is below
    ;; `keyboard.scm`, so the call comes *up* through this parameter,
    ;; which `keyboard.scm` installs at load - the `*menu-bar-items-function*`
    ;; pattern in reverse. #f until then, and nothing is shown.

    (define %help-echo-previous #f)
    ;; ^ The C's `help_echo_string` as the last motion left it. The motion
    ;; handler generates a help event when either the new value or this
    ;; one is non-nil, which is what makes moving off a help item clear
    ;; the tooltip.

    (define (window-mode-line-help-echo window)
      ;; `display_mode_lines`' computation of `w->mode_line_help_echo`
      ;; (`xdisp.c:28141`): the buffer-local option is a function of the
      ;; window or a string, and nil is "use the string's own property or
      ;; nothing". Emacs computes it when the mode line is formatted; the
      ;; answer is the same at hover time and this asks then.
      ;;--------------------------------------------------------------
      (let ((default (buffer-local-value (window-buffer window)
                                         'mode-line-default-help-echo
                                         (*mode-line-default-help-echo*))))
        (cond ((procedure? default)
               (let ((value (default window)))
                 (and (string? value) value)))
              ((string? default) default)
              (else #f))))

    (define (string-help-echo-at string position)
      ;; The `help-echo` property in the string drawn at POSITION - the
      ;; C's `Fget_text_property (pos, Qhelp_echo, string)` with its
      ;; clamp (`xdisp.c:36732`: "CHARPOS can be beyond the last position
      ;; of STRING due, e.g., to min-width `display' property").
      ;;--------------------------------------------------------------
      (let ((n (string-length string)))
        (and (> n 0)
             (get-text-property (min (max position 0) (- n 1))
                                'help-echo string))))

    (define (text-help-echo-at window position)
      ;; The help echo of the buffer text at POSITION, as
      ;; `(HELP WINDOW OBJECT POS)` - the C's `check_help_echo`
      ;; (`xdisp.c:37583`): the highest-priority overlay with the
      ;; property first, then the text property. OBJECT is the overlay
      ;; when one answered, the buffer otherwise.
      ;;--------------------------------------------------------------
      (let ((buffer (window-buffer window)))
        (with-current-buffer buffer
          (let loop ((overlays (overlays-at position #t)))
            (cond
             ((null? overlays)
              (let ((help (get-text-property position 'help-echo buffer)))
                (and help (list help window buffer position))))
             ((overlay-get (car overlays) 'help-echo)
              (list (overlay-get (car overlays) 'help-echo)
                    window (car overlays) position))
             (else (loop (cdr overlays))))))))

    (define (help-echo-at posn)
      ;; What POSN is over, as `(HELP WINDOW OBJECT POS)` or #f. The
      ;; string case is `note_line_or_margin_highlight`'s
      ;; (`xdisp.c:36749`), and the mode-line fallback is its
      ;; `w->mode_line_help_echo` arm: only the mode line has one, and
      ;; its object is nil with position -1.
      ;;--------------------------------------------------------------
      (let ((window (posn-window posn))
            (area (posn-area posn))
            (string-pos (posn-string posn)))
        (cond
         ((pair? string-pos)
          (let ((string (car string-pos))
                (position (cdr string-pos)))
            (cond
             ((string-help-echo-at string position)
              => (lambda (help) (list help window string position)))
             ((and (eq? area 'mode-line) (window-type? window))
              (let ((help (window-mode-line-help-echo window)))
                (and help (list help window #f -1))))
             (else #f))))
         ;; "If the mouse is on a part of the mode line without any text
         ;; (e.g. past the right edge of the mode line text), use that
         ;; window's mode line help echo if it has been set"
         ;; (`xdisp.c:36741`). The C reaches this arm with STRING being
         ;; nil, which is a posn with no `posn-string` here.
         ((and (eq? area 'mode-line) (window-type? window))
          (let ((help (window-mode-line-help-echo window)))
            (and help (list help window #f -1))))
         ((and (window-type? window) (integer? (posn-point posn)))
          (text-help-echo-at window (posn-point posn)))
         (else #f))))

    (define (clear-help-echo!)
      ;; The C's leave path (`pgtkterm.c`'s button/leave handlers store a
      ;; nil help event): tell the display there is no help any more.
      ;; The front end calls this when the pointer leaves the frame; a
      ;; motion to a position with no help reaches the same state through
      ;; `note-mouse-highlight`.
      ;;--------------------------------------------------------------
      (when %help-echo-previous
        (let ((show (*show-help-echo-function*)))
          (when show (show #f #f #f #f))))
      (set! %help-echo-previous #f))

    (define (%note-help-echo help-entry)
      ;; Hand HELP-ENTRY to the display when the C would generate a help
      ;; event: the new value or the previous one is non-nil. A repeat of
      ;; the same help goes out again, because the C does too - the
      ;; deduplication is `tooltip-show-help`'s `(equal previous-help
      ;; msg)`, which keeps a repeated string from restarting the
      ;; tooltip's delay.
      ;;--------------------------------------------------------------
      (when (or help-entry %help-echo-previous)
        (let ((show (*show-help-echo-function*)))
          (when show
            (show (and help-entry (car help-entry))
                  (and help-entry (cadr help-entry))
                  (and help-entry (caddr help-entry))
                  (and help-entry (cadddr help-entry))))))
      (set! %help-echo-previous help-entry))

    (define (note-mouse-highlight frame x y)
      ;; GNU Emacs's `note_mouse_highlight` (`xdisp.c:37061`): what the
      ;; `mouse-face` machinery runs on every pointer movement - "If the
      ;; mouse moved onto or out of a mouse-face region, start displaying
      ;; the highlighted text on FRAME". X and Y are in the display's
      ;; coordinate unit - `posn-at-x-y`'s, which is cells where the C
      ;; reads pixels - and negative ones mean the pointer has gone,
      ;; which is the C's `note_mouse_highlight (frame, -1, -1)`.
      ;;
      ;; The face is the `default` face with the `mouse-face` value
      ;; merged over it, computed once at the position under the pointer -
      ;; `attrs-at-buffer-position` then paints the whole run with it
      ;; while `*drawing-window*` is the window it belongs to.
      ;;
      ;; Answers #t when the highlight changed and the screen has to be
      ;; redrawn. **Departure**: Emacs paints the run from here
      ;; (`show_mouse_face` draws into the current output); this marks
      ;; the window's matrix stale and redraws, because the unit of
      ;; painting in this renderer is the frame.
      ;;
      ;; **Departure**: a position below the last line of text answers
      ;; the end of that line (`buffer_posn_from_coords` does the same),
      ;; so a `mouse-face` run ending at `point-max` stays lit while the
      ;; pointer is on the blank rows under it. Emacs finds no glyph
      ;; there and clears.
      ;;--------------------------------------------------------------
      (let* ((gone? (or (not frame) (< x 0) (< y 0)))
             (posn (and (not gone?) (posn-at-x-y x y frame)))
             (window (and posn (posn-window posn)))
             (position (and posn (posn-point posn)))
             ;; What the pointer is over, for the tooltip. Emacs sets the
             ;; help variables before the cursor decision and the face
             ;; work, and identical positions go out again - see
             ;; `%note-help-echo`.
             (help-entry (and (not gone?) posn (help-echo-at posn)))
             (run (and mouse-highlight
                       (window-type? window)
                       (integer? position)
                       (mouse-face-at window position)))
             ;; **A mode line is not a buffer position at all** - the posn
             ;; has no `posn-point' - it has the *drawn string* and the
             ;; character in it (`store_mode_line_string`), and that is
             ;; where `bindings.el`'s mode-line items keep their
             ;; `mouse-face`. Emacs's `note_line_or_margin_highlight`
             ;; takes the same two cases: a buffer position, or a string
             ;; and a character in it.
             (string-run
              (and mouse-highlight
                   (pair? posn)
                   (eq? (posn-area posn) 'mode-line)
                   (let ((s (posn-string posn)))
                     (and (pair? s)
                          (string-mouse-face-at (car s) (cdr s)))))))
        ;; The help echo is not gated on `mouse-highlight` in the C
        ;; either: that variable only decides whether text lights up.
        (%note-help-echo help-entry)
        ;; The pointer's shape, before the face: the C's `set_cursor` is
        ;; the last thing `note_mouse_highlight` does, but it is the part
        ;; that has nothing to do with `mouse-highlight`, and a mode line
        ;; resized by the pointer is exactly this. A negative position is
        ;; the pointer leaving: the C returns without changing the shape.
        (unless gone?
          (note-frame-cursor frame posn run))
        (let ((changed?
               (cond
                ((or gone? (not mouse-highlight)) (clear-mouse-face!))
                (string-run
                 (let ((value (car string-run))
                       (string (car (posn-string posn))))
                   (if (and (eq? window %mouse-face-window)
                            (eq? string %mouse-face-string)
                            (= (cadr string-run) %mouse-face-beg)
                            (= (caddr string-run) %mouse-face-end)
                            (equal? value %mouse-face-attrs))
                       #f
                       (begin
                         (unless (eq? window %mouse-face-window)
                           (clear-mouse-face!))
                         (set! %mouse-face-window window)
                         (set! %mouse-face-string string)
                         (set! %mouse-face-beg (cadr string-run))
                         (set! %mouse-face-end (caddr string-run))
                         ;; The *value*, not a merged vector: the mode
                         ;; line merges it over the glyph's own face -
                         ;; `face_at_string_position` with MOUSE true and
                         ;; `glyph->face_id` as the base (`xdisp.c:36955`)
                         ;; - where the buffer-text branch below merges
                         ;; over the default face, as the C does there.
                         (set! %mouse-face-attrs value)
                         (mark-window-display-accurate-1 window #f)
                         #t))))
                ((or (not (window-type? window)) (not run))
                 (clear-mouse-face!))
                (else
                 (let ((attrs
                        (merge-face-ref
                         (car run)
                         (merge-face-ref 'default (face-attributes-empty)))))
                   (if (and (eq? window %mouse-face-window)
                            (not %mouse-face-string)
                            (= (cadr run) %mouse-face-beg)
                            (= (caddr run) %mouse-face-end)
                            (equal? attrs %mouse-face-attrs))
                       #f
                       (begin
                         (unless (eq? window %mouse-face-window)
                           (clear-mouse-face!))
                         (set! %mouse-face-window window)
                         (set! %mouse-face-string #f)
                         (set! %mouse-face-beg (cadr run))
                         (set! %mouse-face-end (caddr run))
                         (set! %mouse-face-attrs attrs)
                         (mark-window-display-accurate-1 window #f)
                         #t)))))))
          (when (and changed? (not (*redisplay-in-progress*)))
            (redisplay-frames!))
          changed?)))

    ;;----------------------------------------------------------------
    ;; The menu bar's two hooks - `xdisp.c`'s own, not `menu-bar.el`'s
    ;;------------------------------------------------------------------
    ;;
    ;; `set_frame_menubar` runs both before it recomputes the bar
    ;; (`xmenu.c:994-1000`): `activate-menubar-hook` first - the Lucid
    ;; hook, which lets a package *set* the bar wholesale - and then
    ;; `menu-bar-update-hook`, where a menu that rebuilds itself
    ;; registers (`menu-bar.el` puts `menu-bar-update-buffers` there).
    ;; They are `xdisp.c`'s DEFVARs (`:39113`, `:39128`), so they live
    ;; here rather than with the menus that use them.

    (define *activate-menubar-hook* (make-parameter '()))
    ;; ^ GNU Emacs's `activate-menubar-hook' (`xdisp.c:39128').

    (define *menu-bar-update-hook* (make-parameter '()))
    ;; ^ GNU Emacs's `menu-bar-update-hook' (`xdisp.c:39113'): "Hook run
    ;; before displaying a menu bar, usually to make the menu contents up
    ;; to date. Each function is called with no args and should update
    ;; the frame's menu bar contents."

    (define *menu-bar-items-function* (make-parameter #f))

    (define *tab-bar-button-margin* (make-parameter 1))
    ;; ^ GNU Emacs's `tab-bar-button-margin` (`xdisp.c:38972`, `DEFVAR_INT`):
    ;; "Margin around tab-bar buttons in pixels. If an integer, use that
    ;; for both horizontal and vertical margins. Otherwise, value should
    ;; be a pair of integers `(HORZ . VERT)' with HORZ specifying the
    ;; horizontal margin, and VERT specifying the vertical margin." A C
    ;; variable, and not in `cus-start.el` - so a plain parameter and not
    ;; a `define-custom`, as the C rule says. `tab-bar.el`'s two button
    ;; icons read it.

    (define *tab-bar-items-function* (make-parameter #f))
    ;; ^ `tab_bar_items` is `keyboard.c`'s, in the library above this
    ;; one, so the redisplay asks for the tab bar's items through a seam
    ;; as it does for the menu bar's.

    (define *tab-bar-keymap-function* (make-parameter #f))
    ;; ^ `tab-bar-make-keymap` (`tab-bar.el`) is what the C reaches
    ;; through the `[tab-bar]' binding's `:filter`, and that library is
    ;; above this one too.
    ;; ^ `menu_bar_items' (`keyboard.c:8641'), as a seam.
    ;;
    ;; **A departure, and the same one `*record-window-buffer-function*`
    ;; is.** In Emacs this file calls `menu_bar_items` across files; here
    ;; the redisplay is `xdisp.scm` and the bar's items are
    ;; `keyboard.scm`'s, which imports this library - so the edge would
    ;; be a cycle. `keyboard.scm` installs its own `menu-bar-items` at
    ;; load time, and nothing else sets it.

    (define *inhibit-menubar-update* (make-parameter #f))
    ;; ^ GNU Emacs's `inhibit_menubar_update` (`xdisp.c:14406'): "If
    ;; called recursively during a menu update, do nothing. This can
    ;; happen when, for instance, an `activate-menubar-hook` causes a
    ;; redisplay."

    (define *menu-updating-frame* (make-parameter #f))
    ;; ^ GNU Emacs's `menu-updating-frame` (`xdisp.c:39131`, a
    ;; `DEFVAR_LISP`): "The frame for which the menu bar is being
    ;; computed." The C sets it before it calls `menu_bar_items` and
    ;; leaves it (the toolkit's `set_frame_menubar` sets it again); here
    ;; it is a parameter bound around that build, which is the same
    ;; extent for every reader. `menu-bar-frame-for-menubar`
    ;; (`menu-bar.el`) asks it first, so a frame whose bar is being built
    ;; while it is not the selected one still answers its own
    ;; `:visible`/`:button` questions.

    (define (update-menu-bar frame)
      ;; GNU Emacs's `update_menu_bar` (`xdisp.c:14422'): recompute the
      ;; frame's menu bar items before the frame is drawn.
      ;;
      ;; **The terminal's half only.** A window-system frame's bar is
      ;; rebuilt by its own backend (`set_frame_menubar`, which this
      ;; tree's gtk front end does in its `flush-display!`); a terminal's
      ;; bar is a row of text this redisplay draws, so its items are this
      ;; redisplay's to build.
      ;;
      ;; The hooks run *here* for the same reason `set_frame_menubar` runs
      ;; them there: they are what makes a bar whose contents change with
      ;; the buffer - the Buffers menu - current at the moment it is
      ;; drawn.
      ;;
      ;; **And for the reason `set_frame_menubar` runs them only sometimes
      ;; too.** `redisplay_window` reaches that function for a window whose
      ;; `update_mode_line` is set (`xdisp.c:21522`), and `update_menu_bar`
      ;; has the same guard of its own (`xdisp.c:14449`); the hooks and the
      ;; item read are the expensive part of this function. A bar that has
      ;; never been built falls through, so the first redisplay draws it.
      ;;--------------------------------------------------------------
      (when (and (not (window-system-display? (current-display)))
                 (> (%frame-menu-bar-lines frame) 0)
                 (*menu-bar-items-function*)
                 (not (*inhibit-menubar-update*))
                 (or (windows-or-buffers-changed?)
                     (update-mode-lines?)
                     (= 0 (frame-menu-bar-items-used frame))))
        (parameterize ((*inhibit-menubar-update* #t)
                       (*menu-updating-frame* frame))
          (run-hooks (*activate-menubar-hook*))
          (run-hooks (*menu-bar-update-hook*))
          (let* ((items ((*menu-bar-items-function*)))
                 (vector (make-vector (* 4 (length items)) #f)))
            (let loop ((rest items) (i 0))
              (unless (null? rest)
                (let ((quad (car rest)))
                  (vector-set! vector i (list-ref quad 0))
                  (vector-set! vector (+ i 1) (list-ref quad 1))
                  (vector-set! vector (+ i 2) (list-ref quad 2))
                  (vector-set! vector (+ i 3) 0)
                  (loop (cdr rest) (+ i 4)))))
            (set!frame-menu-bar-items frame vector)
            ;; **The slot count**, not the item count: Emacs's
            ;; `menu_bar_items_used` is `ASIZE` of the vector and the
            ;; walk below steps four slots at a time. Storing the item
            ;; count here made the bar draw one item and stop.
            (set!frame-menu-bar-items-used frame (* 4 (length items)))))))

    (define (update-tab-bar frame)
      ;; GNU Emacs's `update_tab_bar` (`xdisp.c:14291`): recompute the
      ;; frame's tab bar items before the frame is drawn.
      ;;
      ;; **The terminal's half only**, for the reason `update-menu-bar`
      ;; gives: a window-system frame's tab bar is its toolkit's.
      ;;
      ;; **The keymap is rebuilt first.** The C reaches the tab bar's
      ;; keymap through `[tab-bar]`'s `:filter` (`get_keyelt`'s
      ;; `menu_item_eval_property` arm), and this tree's keymap lookup
      ;; does not apply filters - the evaluating function is
      ;; `keyboard.c`'s and `keymap.scm` is below it. The filter's work
      ;; is done here instead: `tab-bar-make-keymap` is asked for the
      ;; current keymap and the walk below then finds it as it finds any
      ;; other binding. A named departure, and the observable result is
      ;; the C's.
      ;;--------------------------------------------------------------
      ;; **Drawn on a toolkit frame too, as Emacs draws it.** GNU
      ;; Emacs's Gtk build has no tab-bar widget; its redisplay draws
      ;; the bar into `f->tab_bar_window` below the menu bar, and this
      ;; tree draws it as the first row of the text area on both kinds
      ;; of display (see `frame-top-margin`). So there is no
      ;; window-system guard here - unlike `update-menu-bar`, whose bar
      ;; *is* a toolkit widget.
      (when (and (> (%frame-tab-bar-lines frame) 0)
                 (*tab-bar-items-function*)
                 (or (windows-or-buffers-changed?)
                     (update-mode-lines?)
                     (= 0 (frame-tab-bar-items-used frame))))
        (let* ((items ((*tab-bar-items-function*)))
               ;; `TAB_BAR_ITEM_NSLOTS` is 6 - KEY, ENABLED, SELECTED,
               ;; CAPTION, BINDING, HELP (`dispextern.h:3408`) - where the
               ;; menu bar's item has 5.
               (vector (make-vector (* 6 (length items)) #f)))
          (let loop ((rest items) (i 0))
            (unless (null? rest)
              (let ((quad (car rest)))
                (vector-set! vector i (list-ref quad 0))
                (vector-set! vector (+ i 1) (list-ref quad 1))
                (vector-set! vector (+ i 2) (list-ref quad 2))
                (vector-set! vector (+ i 3) (list-ref quad 3))
                (vector-set! vector (+ i 4) (list-ref quad 4))
                (vector-set! vector (+ i 5) (list-ref quad 5))
                (loop (cdr rest) (+ i 6)))))
          (set!frame-tab-bar-items frame vector)
          (set!frame-tab-bar-items-used frame (* 6 (length items))))))

    (define *tool-bar-items-function* (make-parameter #f))

    (define *tool-bar-keymap-function* (make-parameter #f))
    ;; ^ `tool_bar_items` (`keyboard.c`) and `tool-bar-make-keymap`
    ;; (`tool-bar.el`), both above this library, so the redisplay asks
    ;; for them through seams as it does for the other two bars. The
    ;; keymap is what the C reaches through `[tool-bar]`'s `:filter`
    ;; (`get_keyelt`'s `menu_item_eval_property` arm), and this tree's
    ;; keymap lookup does not apply filters - the same departure
    ;; `*tab-bar-keymap-function*` records.

    (define (update-tool-bar frame)
      ;; GNU Emacs's `update_tool_bar` (`xdisp.c:15673`): recompute the
      ;; frame's tool bar items before the frame is drawn.
      ;;
      ;; Under `HAVE_EXT_TOOL_BAR` - which a Gtk build is - the only
      ;; thing this does is fill `f->tool_bar_items`; the toolkit widget
      ;; is rebuilt from it by the front end (`update_frame_tool_bar`,
      ;; `gtkutil.c:5843`), and the glyph-drawing half of the C is not
      ;; compiled at all. A terminal frame in such a build therefore has
      ;; no tool bar, which is `emacs -nw`'s behaviour: the row-drawing
      ;; code exists only in builds with no toolkit bar.
      ;;
      ;; **Emacs reads the items with the frame selected and its
      ;; selected window's buffer current** (`set_buffer_internal_1`
      ;; with `selected_frame`/`selected_window` saved and restored
      ;; around it), "because the calculation of the tool-bar keymap
      ;; uses the selected frame" (`xdisp.c:15740`) -
      ;; `tool-bar-make-keymap` asks
      ;; `(frame-parameter nil 'tool-bar-position)`. The bindings below
      ;; are that extent, and they matter because `render!` draws frames
      ;; other than the selected one too.
      ;;
      ;; The guard is the menu bar's (`xdisp.c:15713`): a keystroke that
      ;; changed nothing does not re-parse a bar.
      ;;--------------------------------------------------------------
      (when (and ;; `FRAME_EXTERNAL_TOOL_BAR (f)`: the C's `do_update`
                 ;; under `HAVE_EXT_TOOL_BAR` (`xdisp.c:15676`). A
                 ;; terminal frame in a Gtk build never gets it - the
                 ;; parameter handler that packs the widget is the Gtk
                 ;; one - so it computes no items at all, which is why
                 ;; `emacs -nw` has no tool bar rather than an
                 ;; invisible one.
                 (window-system-display? (frame-output frame))
                 (> (%frame-tool-bar-lines frame) 0)
                 (*tool-bar-items-function*)
                 (or (windows-or-buffers-changed?)
                     (update-mode-lines?)
                     (= 0 (frame-tool-bar-items-used frame))))
        (let ((window (frame-selected-window frame)))
          (parameterize ((*current-frame* frame)
                         (*current-buffer* (and window (window-buffer window)))
                         (*selected-window-override* window))
            (let ((vector (list->vector
                           (apply append ((*tool-bar-items-function*))))))
              ;; "Redisplay the tool-bar if we changed it."
              (let ((old (frame-tool-bar-items frame)))
                (unless (and old
                             (= (vector-length vector) (vector-length old))
                             (equal? vector old))
                  (set!frame-tool-bar-items frame vector)
                  ;; The slot count, as `frame-menu-bar-items-used`
                  ;; stores it: twelve per item.
                  (set!frame-tool-bar-items-used frame
                                                 (vector-length vector)))))))))

    (define tool-bar-style #f)
    ;; ^ GNU Emacs's `tool-bar-style` (a DEFVAR in `xdisp.c:39003`):
    ;; "Tool bar style to use. It can be one of image - show images only;
    ;; text - show text only; both - show both, text below image;
    ;; both-horiz - show text to the right of the image; text-image-horiz
    ;; - show text to the left of the image; any other - use system
    ;; default or image if no system default." A plain variable - nothing
    ;; `let`-binds it - with the self-assignment a user's `set!` needs
    ;; against the compiler's constant folding.
    (set! tool-bar-style tool-bar-style)

    (define *tool-bar-system-style-function* (make-parameter #f))
    ;; ^ Emacs's `current_tool_bar_style` (`xsettings.c:71`) is a C
    ;; variable filled from the desktop's own setting
    ;; (`org.gnome.desktop.interface`'s `toolbar-style`, `:227`) by the
    ;; toolkit build. This tree's editor core does not talk to a desktop
    ;; setting - only a front end can - so the read arrives through this
    ;; seam, which the Gtk front end installs with the GSettings reader
    ;; (`pgtk.scm`). `#f` means "no system style known", which is what
    ;; Emacs answers on a desktop that has no such setting.

    (define (tool-bar-get-system-style)
      ;; GNU Emacs's `tool-bar-get-system-style` (a DEFUN in
      ;; `xsettings.c:1348`): "Get the system tool bar style. If no
      ;; system tool bar style is known, return `tool-bar-style' if set
      ;; to a known style. Otherwise return image."
      ;;
      ;; Emacs's order: an explicitly set `tool-bar-style` wins; else
      ;; the desktop's setting; else `image`. Its Gtk build reads the
      ;; setting through GSettings, which on a GNOME-style desktop is
      ;; usually `both-horiz` - which is why Emacs's tool bar shows a
      ;; text label beside every icon and this tree's used not to.
      ;;--------------------------------------------------------------
      (if (memq tool-bar-style
                '(image text both both-horiz text-image-horiz))
          tool-bar-style
          (or (and (*tool-bar-system-style-function*)
                   ((*tool-bar-system-style-function*)))
              'image)))

    (define (display-tab-bar frame)
      ;; GNU Emacs's `display_tab_bar` (`xdisp.c:14696`) for a terminal:
      ;; "an ordinary screen line" drawn *below* the menu bar - the C's
      ;; iterator starts at `(FRAME_MENU_BAR_LINES (f) > 0 ? 1 : 0)`
      ;; (`:14717`) - with the `tab-bar` face, each item's caption laid
      ;; out left to right and its starting column recorded for the
      ;; click (`make_lispy_event`'s tty tab-bar branch reads the same
      ;; slots `display-menu-bar` records).
      ;;
      ;; The captions are strings with `face` properties of their own
      ;; (`tab-bar-tab` for the current tab, `tab-bar-tab-inactive` for
      ;; the rest), which `draw-mode-line!` draws run by run - the same
      ;; drawer the mode line and the tab line use.
      ;;--------------------------------------------------------------
      (let* ((dsp (current-display))
             (items (frame-tab-bar-items frame))
             (used (frame-tab-bar-items-used frame))
             (width (frame-width frame))
             ;; **The tab bar sits below the menu bar's rows** - and on a
             ;; toolkit frame those are *zero* rows (the bar is a widget),
             ;; so the offset is the top margin minus the tab bar's own
             ;; lines, not `%frame-menu-bar-lines` (whose default is 1).
             (y (row->pixel-y (- (frame-top-margin frame)
                                 (%frame-tab-bar-lines frame))))
             (text
              (let loop ((i 0) (x 0) (acc ""))
                (if (>= i used)
                    acc
                    (let* ((name (vector-ref items (+ i 3)))
                           ;; **`(space :align-to N)`**: a caption whose
                           ;; `display` property says where it starts is
                           ;; padded to that column - what
                           ;; `tab-bar-format-align-right` builds, and
                           ;; what the C's renderer honours through
                           ;; `display_string`'s `:align-to`. The unit is
                           ;; this renderer's, a cell.
                           (spec (get-text-property 0 'display name))
                           (target (and (pair? spec) (eq? (car spec) 'space)
                                        (pair? (cdr spec))
                                        (eq? (cadr spec) ':align-to)
                                        (caddr spec)))
                           (pad (if (and target (number? target))
                                    (max 0 (- target x))
                                    0)))
                      ;; **The spec replaces the character it is on**, as
                      ;; `(space :align-to N)` does in the C's
                      ;; `display_string`: the caption *is* the padding
                      ;; and nothing else, so the next item starts at
                      ;; column N. Drawing the space as well put the next
                      ;; item one column past the frame's edge.
                      ;; **`concat`, not `string-append`.** The C's
                      ;; renderer copies each caption with its text
                      ;; properties (`store_mode_line_string` adds the
                      ;; element's properties and `display_string` keeps
                      ;; them), and `tab-bar-format` leans on that:
                      ;; `tab-bar-tab-name-format-face` puts the current
                      ;; tab's `tab-bar-tab` face and the others'
                      ;; `tab-bar-tab-inactive` on the caption, and the
                      ;; close button's `close-tab` property and a menu
                      ;; item's `menu-item` property too. `string-append`
                      ;; builds a fresh string and drops all of it - so
                      ;; every tab was drawn in the bar's own face and
                      ;; looked alike. This is the same rule the mode
                      ;; line and the tab line follow.
                      (if target
                          (loop (+ i 6) (+ x pad)
                                (concat acc
                                        (if (> pad 0)
                                            (make-string pad #\space)
                                            "")))
                          (loop (+ i 6) (+ x (menu-item-width name))
                                (concat acc name))))))))
        (draw-mode-line! (concat
                          text (make-string (max 0 (- width (string-length text)))
                                            #\space))
                         'tab-bar y 0)))

    (define (menu-item-width string)
      ;; GNU Emacs's `menu_item_width` (`menu.c:1027`): the width of a
      ;; menu item in *cells* - `CHARACTER_WIDTH` per character, so a
      ;; wide character counts two. The display's `line-display-width` is
      ;; the same measure, which is why it is used here.
      ;;--------------------------------------------------------------
      (line-display-width string))

    (define (invalidate-frame-rows! frame covered)
      ;; FRAME's screen no longer holds what its glyph matrices say, for
      ;; the rows in COVERED - a list of `(Y . HEIGHT)` - because the
      ;; terminal wrote over them.
      ;;
      ;; This is the half of `screen_update` that Emacs gets from its
      ;; *saved glyph matrix*: `restore_desired_matrix` puts the rows
      ;; back into the desired matrix and `update_frame_with_menu` diffs
      ;; them against the current one, so only the cells that differ are
      ;; written. This tree keeps no frame matrix, but the per-window
      ;; current matrices *are* the screen-behind for the text rows, so
      ;; the same effect comes from invalidating exactly the rows the
      ;; menu covered: `update_window` then rewrites those rows and
      ;; skips every other one. The mode line, the echo area and the menu
      ;; bar are redrawn by every redisplay anyway.
      ;;
      ;; **Row granularity, not cell** - `update_text_area` is still not
      ;; ported, so a row is this redisplay's smallest unit. That is the
      ;; existing departure, not a new one.
      ;;--------------------------------------------------------------
      (define (row-covered? row)
        (let loop ((rest covered))
          (and (pair? rest)
               (or (and (>= row (car (car rest)))
                        (< row (+ (car (car rest)) (cdr (car rest)))))
                   (loop (cdr rest))))))
      (for-each
       (lambda (w)
         ;; A minibuffer window's one row is the echo area, redrawn whole
         ;; by every redisplay; there is no matrix of its text to spoil.
         (unless (window-minibuffer-p w)
           (let ((top (window-top w))
                 (body (window-body-height w))
                 (m (window-current-matrix w)))
             (when (and m (window-buffer w))
               (let loop ((i 0) (hit #f))
                 (if (>= i body)
                     ;; Only a window that lost a row is marked: one that
                     ;; kept all of its own is left to the skip.
                     (when hit (mark-window-display-accurate-1 w #f))
                     (let ((row (glyph-matrix-row-ref m i)))
                       (when (and row (row-covered? (+ top i)))
                         ;; `!current_row->enabled_p` is the diff's own
                         ;; "the screen is not this" test.
                         (set-glyph-row-enabled! row #f)
                         (set! hit #t))
                       (loop (+ i 1) hit))))))))
       (window-list frame)))

    (define (display-menu-bar frame)
      ;; GNU Emacs's `display_menu_bar` (`xdisp.c:27756`), for the
      ;; terminal: the bar is "an ordinary screen line", drawn with the
      ;; `menu` face, and each item's column is recorded in the vector for
      ;; `menu-bar-menu-at-x-y`.
      ;;
      ;; Each item is followed by one space (the C displays
      ;; `SCHARS (string) + 1' characters), and the rest of the row is
      ;; filled out in the menu face - `extend_face_to_end_of_line`.
      ;;--------------------------------------------------------------
      (let* ((dsp (current-display))
             (items (frame-menu-bar-items frame))
             (used (frame-menu-bar-items-used frame))
             (width (frame-width frame))
             (token (face->attribute 'menu))
             (y (row->pixel-y 0)))
        (write-run! dsp (list (make-string (max 1 width) #\space)) y 0
                    token)
        (let loop ((i 0) (x 0))
          (when (< i used)
            (let ((name (vector-ref items (+ i 1))))
              ;; "Remember where item was displayed."
              (vector-set! items (+ i 3) x)
              (let ((text (string-append name " ")))
                (when (< x width)
                  (write-run! dsp (list text) y x token))
                (loop (+ i 4) (+ x (menu-item-width text)))))))))

    (define (display-tty-menu-separator text width)
      ;; GNU Emacs's `display_tty_menu_separator` (`xdisp.c:27967`): the
      ;; cells of a separator row - the `--space` blank, the
      ;; `--double-line` rule of `=`, or a rule of `-`.
      ;;
      ;; The C reads `standard-display-table`'s box glyphs for the rule;
      ;; nothing here sets one, so the characters are the C's own
      ;; defaults. Answers WIDTH cells: the rule is WIDTH-2 long and is
      ;; padded to the one cell short of WIDTH that the left space leaves
      ;; - which is `Fmake_string (width - 1)` then `display_string (...
      ;; width ...)` in the C.
      ;;--------------------------------------------------------------
      (let ((c (cond ((string=? text "--space") #\space)
                     ((string=? text "--double-line") #\=)
                     (else #\-))))
        (string-append " " (make-string (max 0 (- width 2)) c) " ")))

    (define (display-tty-menu-item display text width token x y submenu
                                   separator?)
      ;; GNU Emacs's `display_tty_menu_item` (`xdisp.c:28003`): one menu
      ;; line at row Y, column X, WIDTH cells wide - "pad with a space on
      ;; the left, display the menu item, pad with spaces to WIDTH", and
      ;; `" >"` when the item opens a submenu.
      ;;
      ;; **Two departures, both because there is no glyph matrix.** The C
      ;; writes into `f->desired_matrix` and lets `update_frame_with_menu`
      ;; deliver the result; a terminal here *is* the screen, so the row
      ;; is written where it goes. And SEPARATOR? is passed in rather
      ;; than tested here: the predicate is `menu_separator_name_p`
      ;; (`keyboard.c:8608`) and that library is above this one. The
      ;; layout is the C's, cell for cell.
      ;;--------------------------------------------------------------
      (let* ((line (if separator?
                       (display-tty-menu-separator text width)
                       (let* ((pad (max 0 (- width 1 (menu-item-width text)
                                             (if submenu 2 0)))))
                         (string-append " " text
                                        (if submenu " >" "")
                                        (make-string pad #\space))))))
        (write-run! display (list line) (row->pixel-y y) x token)))

    ;;----------------------------------------------------------------
    ;; The `*Messages*' buffer - `message_dolog' and what feeds it
    ;;------------------------------------------------------------------

    (define *messages-buffer-name* (make-parameter "*Messages*"))
    ;; ^ GNU Emacs's `messages-buffer-name' (`xdisp.c:38597'): "Name of
    ;; the buffer in which `message' logs its messages."

    (define-custom *message-log-max* 1000
      "Maximum number of lines to keep in the message log buffer.\nIf nil, disable message logging.  If t, log messages but don’t truncate\nthe buffer when it becomes large."
      :type '(choice (const :tag "Disable" #f) (integer :menu-tag "lines" :format "%v") (other :tag "Unlimited" #t))
      :group 'debug
      :version "24.3")
    ;; ^ GNU Emacs's `message-log-max' (`xdisp.c:38859'): "Maximum number
    ;; of lines to keep in the `*Messages*' buffer. If nil, disable
    ;; message logging." It was declared in `editfns.scm' until
    ;; 2026-10-14 - "the variable waiting for the buffer" - and both it
    ;; and the name above are `xdisp.c`'s: `Fmessage' reads neither, and
    ;; `message-dolog' below reads both.

    (define (message--back-lines from count)
      ;; `scan_newline (FROM, BEG, COUNT)' (`search.c:986'), which is
      ;; `find_newline' with the byte arguments -1: "Move COUNT line
      ;; boundaries back from FROM", stopping at the buffer's beginning.
      ;;
      ;; The C moves point; here the position comes back and the callers
      ;; say where point goes, which is the tree's convention for a scan.
      ;;--------------------------------------------------------------
      (call-with-values
          (lambda () (find-newline (current-buffer) from count (point-min)))
        (lambda (pos found) pos)))

    (define (message--times tail)
      ;; The N of the C's `sprintf (dupstr, " [%"PRIdMAX" times]", dups)'
      ;; read back - `strtoimax' and the `" times]\n"' after it
      ;; (`xdisp.c:12465'), which is how a folded line says how many times
      ;; it happened. #f when TAIL is not that.
      ;;--------------------------------------------------------------
      (and (>= (string-length tail) 10)
           (string=? (substring tail 0 2) " [")
           (let loop ((i 2))
             (cond ((>= i (string-length tail)) #f)
                   ((char-numeric? (string-ref tail i)) (loop (+ i 1)))
                   ;; `" times]"' is **seven** characters - space, t, i, m,
                   ;; e, s, ] - and the C wants the newline after it, so a
                   ;; match spans i .. i+8.
                   ((and (> i 2)
                         (<= (+ i 8) (string-length tail))
                         (string=? (substring tail i (+ i 7)) " times]")
                         (char=? (string-ref tail (+ i 7)) #\newline))
                    ;; **`n + 1', the C's own return**: a line already
                    ;; saying " [n times]" has now been seen n+1 times
                    ;; (`xdisp.c:12568'), and the caller prints what it
                    ;; is handed. Returning N rather than N+1 left every
                    ;; count stuck at two.
                    (+ 1 (string->number (substring tail 2 i))))
                   (else #f)))))

    (define (message-log-check-duplicate prev-bol this-bol)
      ;; GNU Emacs's `message_log_check_duplicate' (`xdisp.c:12535'):
      ;; "See if this line duplicates the previous one. If so, combine
      ;; duplicates." 0 means no; anything else is the number of times the
      ;; line has now been seen.
      ;;
      ;; **The `...' rule is the C's own**: a line that *differs* still
      ;; counts as a duplicate when the previous one had `...' just before
      ;; the difference - a continued line is folded onto what it
      ;; continues. `seen_dots' is the C's bool, and it answers 1, not 2.
      ;;--------------------------------------------------------------
      (let* ((ed (current-buffer))
             (len (- (buffer-z ed) 1 this-bol))
             (p1 prev-bol)
             (p2 this-bol))
        (let loop ((i 0) (seen-dots #f))
          (if (>= i len)
              ;; The whole of the new line matched, so the previous line is
              ;; at least as long: what follows it decides.
              (let ((tail (buffer-substring-no-properties
                           (+ p1 len) (min (buffer-z ed) (+ p1 len 32)))))
                (cond ((and (> (string-length tail) 0)
                            (char=? (string-ref tail 0) #\newline))
                       2)
                      (else (or (message--times tail) 0))))
              ;; **The C's `seen_dots' test is not exclusive with the
              ;; comparison** (`xdisp.c:12543'): at each index it first
              ;; looks back three characters for `...' *and then* compares
              ;; the two lines at that same index. Written as two `cond'
              ;; clauses the dots clause won and the comparison at that
              ;; index was skipped - so a line that differed exactly where
              ;; the dots ended ran to the end of the loop and the tail
              ;; check answered 0, and "abc...Q" did not fold onto
              ;; "abc...xyz" the way Emacs folds it.
              (let ((seen-dots (or seen-dots
                                   (and (>= i 3)
                                        (char=? (fetch-char ed (+ p1 (- i 3))) #\.)
                                        (char=? (fetch-char ed (+ p1 (- i 2))) #\.)
                                        (char=? (fetch-char ed (+ p1 (- i 1))) #\.)))))
                (if (not (char=? (fetch-char ed (+ p1 i)) (fetch-char ed (+ p2 i))))
                    (if seen-dots 1 0)
                    (loop (+ i 1) seen-dots)))))))

    (define (message-dolog text nlflag)
      ;; GNU Emacs's `message_dolog' (`xdisp.c:12340'): append TEXT to the
      ;; `*Messages*' buffer - the half of `message' that is not the echo
      ;; area: "The message also goes into the `*Messages*' buffer, if
      ;; `message-log-max' is non-nil."
      ;;
      ;; NLFLAG says the text is a whole line. Only a whole line is folded
      ;; against its predecessor, and only a whole line counts towards
      ;; `message-log-max'.
      ;;
      ;; The C switches to the buffer, does the work and switches back,
      ;; saving point and the restrictions with markers; `with-current-buffer'
      ;; is the same thing said once.
      ;;--------------------------------------------------------------
      (when (*message-log-max*)
        (let* ((name (if (string? (*messages-buffer-name*))
                         (*messages-buffer-name*)
                         "*Messages*"))
               (new? (not (get-buffer name)))
               ;; The C's `oldbuf' and `old_deactivate_mark' (`xdisp.c:12357'),
               ;; both read from the *edited* buffer before the switch.
               (old-buffer (current-buffer))
               (old-deactivate-mark
                (buffer-local-value old-buffer 'deactivate-mark #f)))
          ;; **The buffer is read-only and the log writes to it anyway.**
          ;; `messages-buffer-mode' is a `special-mode', which makes the
          ;; buffer read-only, and the C's `insert_1_both (..., prepare =
          ;; false, ...)' is what skips the check - `prepare_to_modify_buffer'
          ;; is the thing that consults `inhibit-read-only', so that is
          ;; what stands in for it here. `PREPARE false' skips the *whole*
          ;; of `prepare_to_modify_buffer', though, and the hooks with it
          ;; - "we aren't prepared to run modification hooks", the C's own
          ;; words at `:12431' - so `inhibit-modification-hooks' is bound
          ;; beside it. The flag that matters here is
          ;; `deactivate_mark': when the log buffer *is* the edited buffer
          ;; (`*Messages*' is the one buffer that always is), an
          ;; unprepared insert would clear the very region `C-SPC ... M-w'
          ;; is making, which is why Emacs saves and restores it below.
          (parameterize ((*inhibit-read-only* #t)
                         (*inhibit-modification-hooks* #t))
          (with-current-buffer (get-buffer-create name)
            ;; "If we created it, set the major-mode."
            (when new? (messages-buffer-mode))
            ;; **The log buffer's point is saved, and put back.**
            ;; `message_dolog` reads `PT == Z` first and restores point
            ;; at the end: at the end it follows the new text, anywhere
            ;; else it stays where it was - as a *marker*, so trimming
            ;; the oldest lines moves it back with the text it was on.
            ;;
            ;; Without this every message yanked point to the end of
            ;; `*Messages*`, and marking a line to copy it out ran
            ;; `(message "Mark set")`, which moved point again - so the
            ;; region could not be made.
            (let ((point-at-end? (= (point) (point-max)))
                  (old-point (point-marker)))
            ;; "This is safe because we don't have undo in this buffer" -
            ;; and it does not cache long scans, the C's second line.
            ;;
            ;; `#t' is Emacs's `Qt' here: this tree's `buffer-undo-list'
            ;; keeps Emacs's sentinel, and `text-editor-undo-recording?'
            ;; is the C's `!EQ (..., Qt)'.
            (set!text-editor-undo-list (current-buffer) #t)
            (set!text-editor-cache-long-scans (current-buffer) #f)
            (goto-char (point-max))
            (insert text)
            (when nlflag
              (insert "\n")
              (let ((this-bol (message--back-lines (point-max) -2)))
                ;; "See if this line duplicates the previous one."
                (when (> this-bol (point-min))
                  (let ((prev-bol (message--back-lines this-bol -2)))
                    (let ((dups (message-log-check-duplicate prev-bol this-bol)))
                      ;; **`(not (zero? dups))', and not `dups'.** The C's
                      ;; `if (dups)' is false for 0, and 0 is *true* in
                      ;; Scheme - so written as a bare test this deletes the
                      ;; previous line for a line that is *not* a duplicate
                      ;; as well, which is how the first line of the log
                      ;; disappeared.
                      (when (and dups (not (zero? dups)))
                        (delete-region prev-bol this-bol)
                        (when (> dups 1)
                          (goto-char (- (point-max) 1))
                          (insert " [" (number->string dups) " times]")))))))
              ;; "If we have more than the desired maximum number of lines
              ;; in the `*Messages*' buffer now, delete the oldest ones."
              (when (and (exact-integer? (*message-log-max*)) (>= (*message-log-max*) 0))
                (delete-region
                 (point-min)
                 (message--back-lines (point-max)
                                      (- 0 (*message-log-max*) 1))))
              (if point-at-end?
                  (goto-char (point-max))
                  (goto-char (marker-position old-point)))
              (set-marker old-point #f)))))
          ;; `Vdeactivate_mark = old_deactivate_mark' (`xdisp.c:12526'),
          ;; written back after `set_buffer_internal (oldbuf)' - the
          ;; edited buffer's own flag, exactly as it was found.
          (set-buffer-local-value! old-buffer 'deactivate-mark
                                   old-deactivate-mark))))

    (define (log-message text)
      ;; GNU Emacs's `log_message' (`xdisp.c:12569'), the half of
      ;; `message3' that runs before the display: log TEXT if it is a
      ;; string, and do nothing at all if it is not - which is how
      ;; `message3_nolog''s empty case leaves the log alone.
      ;;
      ;; The C also clears the echo area and cancels the echoing here.
      ;; That side is the frame's in this tree and `editfns.scm` does it
      ;; at the display, one statement later.
      ;;
      ;; Not ported: `message_log_maybe_newline', which flushes a partial
      ;; line written by `print' - there is no `print' to the echo area
      ;; here.
      ;;--------------------------------------------------------------
      (when (string? text)
        (message-dolog text #t)))

    ;; The seam the log arrives through: `editfns.scm`'s `message` calls
    ;; this before it displays, as `message3' calls `log_message'.
    (*message-log-function* log-message)

    ;; **The scroll seam** (`frame.scm`'s `*window-scroll-function*`):
    ;; `scroll-up-command` is `simple.el`'s and a screen line is this
    ;; library's, so the command calls through here. Installed at load.
    (*window-scroll-function* window-scroll)
    (*window-end-function* window-end)

    ;; **The redisplay seam** (`frame.scm`'s
    ;; `*mark-window-redisplay-function*`): `set-window-scroll-bars` is
    ;; `window.c`'s and the glyph matrix is this library's, so marking a
    ;; window for redisplay goes through here. Installed at load.
    (*mark-window-redisplay-function*
     (lambda (window) (mark-window-display-accurate-1 window #f)))

    ;; **`adjust_frame_glyphs`' half a layout change needs** (`frame.scm`'s
    ;; `*adjust-frame-glyphs-function*`): every window's current and
    ;; desired matrix is emptied and the window marked inaccurate, so the
    ;; next redisplay builds every row and, having no current row to
    ;; compare it with, draws it. GNU Emacs does this by freeing the
    ;; matrices (`free_window_matrices`) and allocating them again empty;
    ;; a cleared matrix is the same state.
    ;;
    ;; **The surface is not cleared.** `adjust_frame_glyphs` does not
    ;; clear the screen either: the point is that every row is drawn
    ;; again, and the windows tile the frame, so every pixel they cover -
    ;; including the mode line a deleted window left behind - is
    ;; repainted.
    (*adjust-frame-glyphs-function*
     (lambda (frame)
       (for-each
        (lambda (w)
          (let ((current (window-current-matrix w))
                (desired (window-desired-matrix w)))
            (when current (clear-glyph-matrix current))
            (when desired (clear-glyph-matrix desired)))
          (mark-window-display-accurate-1 w #f))
        (window-list frame #t))))

    ;; **The point-position seam** (`subr.scm`'s
    ;; `*event--posn-at-point-function*`): `event-start` and `event-end`
    ;; answer the posn at point for anything that is not a mouse event,
    ;; as `subr.el` does, and the window it needs is here. Installed at
    ;; load; a caller outside a running display keeps the old #f.
    (*event--posn-at-point-function* event--posn-at-point)

    ;;----------------------------------------------------------------
    ;; `window-text-pixel-size' (`xdisp.c:12081') and
    ;; `fit-window-to-buffer' (`window.el:10330')
    ;;----------------------------------------------------------------
    ;;
    ;; **Placement departure.** The DEFUN is `xdisp.c`'s and the Lisp
    ;; function is `window.el`'s; both are here, because
    ;; `fit-window-to-buffer` measures through the display's faces and
    ;; `xdisp.scm` is the lowest library that has them - `window.scm` is
    ;; below this one and a library cannot call upward (the rule
    ;; AGENTS.md states for state in the wrong library). Emacs's
    ;; `window.el` can call the C function because every Lisp file lives
    ;; in one obarray.
    ;;
    ;; **The measure is this renderer's layout walk, not the C's display
    ;; iterator.** `window_text_pixel_size` moves a `struct it` over the
    ;; text and reads its ascent and descent; this walks the same lines
    ;; through `line-texts-rows` and `row-metrics` - the walk the
    ;; redisplay draws from - so the answer is what a redisplay of the
    ;; window would produce. The C's cons form of FROM (a vertical pixel
    ;; offset into the line) is not carried: its car is used and the
    ;; offset is ignored, named here.

    (define-custom fit-window-to-buffer-horizontally #f
      "Non-nil means `fit-window-to-buffer' can resize windows horizontally.
If this is nil, `fit-window-to-buffer' never resizes windows
horizontally.  If this is `only', it can resize windows
horizontally only.  Any other value means `fit-window-to-buffer'
can resize windows in both dimensions."
      :type 'boolean
      :version "24.4"
      :group 'help)
    ;; ^ GNU Emacs's `fit-window-to-buffer-horizontally'
    ;; (`window.el:9959'), a defcustom and so a parameter here.

    (define (window-default-font-height . rest)
      ;; GNU Emacs's `window-default-font-height` (`window.el:9927`):
      ;; "Return height in pixels of WINDOW's default face font. The
      ;; return value accounts for any remapping of the default face
      ;; font on WINDOW's frame."
      ;;
      ;; Emacs asks `(face-font 'default frame)` and `font-info`'s height
      ;; slot; a frame here has one cell height, which is what that
      ;; slot answers when the frame's font is the default face's - the
      ;; `display-multi-font-p` branch it guards is a frame whose font
      ;; parameter names another font, which this tree does not have. A
      ;; buffer's `text-scale-mode` remapping is deliberately not part of
      ;; the frame's answer (it is the *buffer's* default face).
      ;;--------------------------------------------------------------
      (let* ((window (window-normalize-window
                      (and (pair? rest) (car rest)) #t))
             (frame (window-frame window)))
        (frame-char-height frame)))

    (define (window-default-line-height . rest)
      ;; GNU Emacs's `window-default-line-height` (`window.el:9945`):
      ;; "Return height in pixels of a text line in WINDOW, including
      ;; any line spacing defined for WINDOW's buffer or frame."
      ;;
      ;; **`line-spacing` is not carried**: this renderer lays rows out
      ;; at their glyphs' height and has no line-spacing pass (the tree
      ;; has no `line-spacing` variable), so the spacing term is zero and
      ;; the answer is the font height - which is Emacs's answer for a
      ;; buffer and frame that set no spacing.
      ;;--------------------------------------------------------------
      (window-default-font-height (and (pair? rest) (car rest))))

    (define (%wtps-nonempty-line-start ed)
      ;; FROM = t: "the minimum accessible position that starts a
      ;; non-empty line" (`xdisp.c:12090`). An empty line is one whose
      ;; first character is a newline, or one that starts at Z.
      ;;--------------------------------------------------------------
      (let ((beg (buffer-beg ed)) (z (buffer-z ed)))
        (let loop ((p beg))
          (if (and (< p z) (char=? (char-after p) #\newline))
              (loop (+ p 1))
              p))))

    (define (%wtps-nonempty-line-end ed)
      ;; TO = t: "the maximum accessible position that ends a non-empty
      ;; line". Walk back over the newlines that terminate empty lines;
      ;; the first non-newline character's line end is the answer - the
      ;; position of that line's newline, or Z for an unterminated last
      ;; line.
      ;;--------------------------------------------------------------
      (let ((beg (buffer-beg ed)))
        (let loop ((p (buffer-z ed)))
          (if (and (> p beg) (char=? (char-before p) #\newline))
              (loop (- p 1))
              p))))

    (define (%wtps-mode-lines-height frame window mode-lines)
      ;; The height in pixels of the mode line and the tab line, as
      ;; MODE-LINES asks for them (`xdisp.c:12042-12075`): t means
      ;; whichever are shown, `mode-line` or `tab-line` names one. The
      ;; header line is not carried - this tree draws none.
      ;;
      ;; A mode line here is one frame line high, and the tab line is
      ;; `window-tab-line-height` rows of them.
      ;;--------------------------------------------------------------
      (let ((char-height (frame-char-height frame)))
        (+ (if (and (or (eq? mode-lines #t) (eq? mode-lines 'tab-line))
                    (window-wants-tab-line window))
               (* (window-tab-line-height window) char-height)
               0)
           (if (and (or (eq? mode-lines #t) (eq? mode-lines 'mode-line))
                    (window-wants-mode-line window))
               char-height
               0))))

    (define (window-text-pixel-size window . rest)
      ;; GNU Emacs's `window-text-pixel-size` (`xdisp.c:12081`): "Return
      ;; the dimensions of the text of WINDOW's buffer in pixels. ...
      ;; The return value is a cons of the maximum pixel-width of any
      ;; text line and the pixel-height of all the text lines in the
      ;; accessible portion of buffer text."
      ;;
      ;; WINDOW defaults to the selected one. FROM defaults to the
      ;; minimum accessible position (t stands for the first position
      ;; that starts a non-empty line), TO to the maximum (t stands for
      ;; the last position that ends a non-empty line). X-LIMIT caps the
      ;; width - nil is the window body's pixel width and t means no
      ;; cap. Y-LIMIT caps the height, nil meaning none. MODE-LINES nil,
      ;; t, `mode-line` or `tab-line` add those lines' heights.
      ;; IGNORE-LINE-AT-END says not to count the screen row that holds
      ;; TO.
      ;;
      ;; **The vertical limit stops the walk.** The C's `move_it_to`
      ;; stops at `max_y`; the loop below stops once the accumulated
      ;; height passes Y-LIMIT, so a tall buffer is not walked in full.
      ;;--------------------------------------------------------------
      (let* ((window (window-normalize-window window #t))
             (from (and (pair? rest) (car rest)))
             (to (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (x-limit (and (pair? rest) (pair? (cdr rest))
                           (pair? (cddr rest)) (caddr rest)))
             (y-limit (and (pair? rest) (pair? (cdr rest))
                           (pair? (cddr rest)) (pair? (cdddr rest))
                           (cadddr rest)))
             (mode-lines (and (pair? rest) (pair? (cdr rest))
                              (pair? (cddr rest)) (pair? (cdddr rest))
                              (pair? (cddddr rest)) (list-ref rest 4)))
             (ignore-line-at-end (and (pair? rest) (pair? (cdr rest))
                                      (pair? (cddr rest))
                                      (pair? (cdddr rest))
                                      (pair? (cddddr rest))
                                      (pair? (cdr (cddddr rest)))
                                      (list-ref rest 5)))
             (ed (window-buffer window))
             (frame (window-frame window))
             (start (cond ((not from) (buffer-beg ed))
                          ((eq? from #t) (%wtps-nonempty-line-start ed))
                          ((pair? from) (car from))
                          (else from)))
             (end (cond ((not to) (buffer-z ed))
                        ((eq? to #t) (%wtps-nonempty-line-end ed))
                        (else to)))
             (max-x (cond ((eq? x-limit #t) (expt 2 30))
                          ((number? x-limit) x-limit)
                          (else (window-box-width window))))
             (max-y (if (number? y-limit) y-limit (expt 2 30)))
             (mode-height (%wtps-mode-lines-height frame window mode-lines)))
        (if (>= start end)
            (cons 0 mode-height)
            (let ((max-w 0) (height 0) (last-row-height 0))
              (with-current-buffer ed
                ;; `row-metrics` reads the faces through
                ;; `current-display`, which a redisplay binds; a caller
                ;; outside one (a command) still needs the window's own
                ;; display object.
                (parameterize ((current-display
                                (or (frame-output frame)
                                    (current-display))))
                  (let loop ((pos start))
                    (if (or (not pos) (>= pos end) (> height max-y))
                        #f
                        (let* ((raw-texts (line-display-texts ed pos))
                               (limit (min end (buffer-z ed)))
                               (n (min (vector-length raw-texts)
                                       (- limit pos)))
                               (texts (if (= n (vector-length raw-texts))
                                          raw-texts
                                          (vector-copy raw-texts 0 n)))
                               ;; Does the measured text end its line? A
                               ;; row that does carries `display_line`'s
                               ;; appended newline glyph (`append_space_for_newline`),
                               ;; whose face is the newline's - or, at Z,
                               ;; the buffer's remapped default. A cut
                               ;; through the middle of a line has no
                               ;; newline to count.
                               (line-ends? (or (>= (+ pos n) (buffer-z ed))
                                               (char=? (char-after (+ pos n))
                                                       #\newline))))
                          (%call-with-line-measure
                           window ed pos texts
                           (lambda ()
                             (let* ((wraps? (window-wraps? window))
                                    (word-wrap (buffer-word-wrap ed))
                                    (reserve (if (zero?
                                                  (window-right-fringe-width
                                                   window))
                                                 (or (*line-reserve-width*)
                                                     (*line-unit-width*))
                                                 0))
                                    (slices (line-texts-rows
                                             texts max-x wraps? word-wrap
                                             reserve)))
                               (set! max-w
                                     (max max-w
                                          (min (line-texts-width texts)
                                               max-x)))
                               (let rows ((rest slices))
                                 (when (pair? rest)
                                   (let* ((slice (car rest))
                                          (m (row-metrics
                                              ed (+ pos (car slice))
                                              (- (cdr slice) (car slice))
                                              (and line-ends?
                                                   (null? (cdr rest))))))
                                     (set! height (+ height (cdr m)))
                                     (set! last-row-height (cdr m))
                                     (rows (cdr rest))))))))
                          (loop (line-next-start ed pos)))))))
              (when (and ignore-line-at-end (> height 0))
                (set! height (max 0 (- height last-row-height))))
              (cons max-w
                    (+ (min height max-y) mode-height))))))

    (define-command (fit-window-to-buffer . rest)
      "Adjust size of WINDOW to display its buffer's contents exactly.
WINDOW must be a live window and defaults to the selected one.

If WINDOW is part of a vertical combination, adjust WINDOW's
height.  The new height is calculated from the actual height of
the accessible portion of its buffer.  The optional argument
MAX-HEIGHT specifies a maximum height and defaults to the height
of WINDOW's frame.  The optional argument MIN-HEIGHT specifies a
minimum height and defaults to `window-min-height'.  Both
MAX-HEIGHT and MIN-HEIGHT are specified in lines and include mode
and header line and a bottom divider, if any.

If WINDOW is part of a horizontal combination and the value of
the option `fit-window-to-buffer-horizontally' is non-nil, adjust
WINDOW's width.  The new width of WINDOW is calculated from the
maximum length of its buffer's lines that follow the current
start position of WINDOW.  The optional argument MAX-WIDTH
specifies a maximum width and defaults to the width of WINDOW's
frame.  The optional argument MIN-WIDTH specifies a minimum width
and defaults to `window-min-width'.  Both MAX-WIDTH and MIN-WIDTH
are specified in columns and include fringes, margins, a
scrollbar and a vertical divider, if any.

Optional argument PRESERVE-SIZE non-nil means to preserve the
size of WINDOW (see `window-preserve-size').

Fit pixelwise if the option `window-resize-pixelwise' is non-nil.
If WINDOW is its frame's root window and the option
`fit-frame-to-buffer' is non-nil, call `fit-frame-to-buffer' to
adjust the frame's size.

Note that even if this function makes WINDOW large enough to show
_all_ parts of its buffer you might not see the first part when
WINDOW was scrolled.  If WINDOW is resized horizontally, you will
not see the top of its buffer unless WINDOW starts at its minimum
accessible position."
      ;; `window.el:10330'.
      ;;--------------------------------------------------------------
      (interactive '())
      (let* ((window (window-normalize-window (and (pair? rest) (car rest)) #t))
             (max-height (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (min-height (and (pair? rest) (pair? (cdr rest))
                              (pair? (cddr rest)) (caddr rest)))
             (max-width (and (pair? rest) (pair? (cdr rest))
                             (pair? (cddr rest)) (pair? (cdddr rest))
                             (cadddr rest)))
             (min-width (and (pair? rest) (pair? (cdr rest))
                             (pair? (cddr rest)) (pair? (cdddr rest))
                             (pair? (cddddr rest)) (list-ref rest 4)))
             (preserve-size (and (pair? rest) (pair? (cdr rest))
                                 (pair? (cddr rest)) (pair? (cdddr rest))
                                 (pair? (cddddr rest))
                                 (pair? (cdr (cddddr rest)))
                                 (list-ref rest 5))))
        (if (eq? window (frame-root-window window))
            ;; Fit WINDOW's frame to buffer. The `if` rather than a
            ;; `when`: Scheme's `when` answers the unspecified value,
            ;; which is true, where Emacs's nil is not.
            (if (fit-frame-to-buffer-value)
                (fit-frame-to-buffer
                 (window-frame window)
                 max-height min-height max-width min-width
                 (and (memq (fit-frame-to-buffer-value)
                            '(vertically horizontally))
                      (fit-frame-to-buffer-value)))
                #f)
            (let* ((pixelwise (*window-resize-pixelwise*))
                   (frame (window-frame window))
                   (char-height (frame-char-height frame)))
              (cond
               ;; If WINDOW is vertically combined, try to resize it
               ;; vertically.
               ((and (not (eq? (fit-window-to-buffer-horizontally) 'only))
                     (not (window-size-fixed-p window 'preserved))
                     (window-combined-p window))
                (let* ((line-height (window-default-line-height window))
                       (total-height (window-size window #f pixelwise))
                       (min-height
                        ;; Sanitize MIN-HEIGHT.
                        (if (number? min-height)
                            ;; Can't get smaller than
                            ;; `window-safe-min-height'.
                            (max (if pixelwise
                                     (* line-height min-height)
                                     min-height)
                                 (if pixelwise
                                     (window-safe-min-pixel-height window)
                                     window-safe-min-height))
                            ;; Preserve header and mode line if present.
                            (max (if pixelwise
                                     (* line-height (window-min-height))
                                     (window-min-height))
                                 (window-min-size window #f window
                                                  pixelwise))))
                       (max-height
                        ;; Sanitize MAX-HEIGHT.
                        (if (number? max-height)
                            (min (+ total-height
                                    (window-max-delta window #f window #f
                                                      #t #f pixelwise))
                                 (if pixelwise
                                     (* line-height max-height)
                                     (quotient (* line-height max-height)
                                               line-height)))
                            (+ total-height
                               (window-max-delta window #f window #f
                                                 #t #f pixelwise))))
                       (height (+ (cdr (window-text-pixel-size
                                        window #f #t #f
                                        (frame-pixel-height frame) #t))
                                  (window-scroll-bar-height window)
                                  (window-bottom-divider-width window))))
                  ;; Vertically we always want to fit the entire buffer.
                  ;; WINDOW's height can't get larger than its frame's
                  ;; pixel height. Its width remains fixed.
                  ;; Round height.
                  (unless pixelwise
                    (set! height
                          (quotient (+ height char-height -1) char-height)))
                  (set! height (max min-height (min max-height height)))
                  (unless (= height total-height)
                    (window-preserve-size window)
                    (window-resize-no-error
                     window (- height total-height) #f window pixelwise)
                    (when preserve-size
                      (window-preserve-size window #f #t)))))
               ;; If WINDOW is horizontally combined, try to resize it
               ;; horizontally.
               ((and (fit-window-to-buffer-horizontally)
                     (not (window-size-fixed-p window #t 'preserved))
                     (window-combined-p window #t))
                (let* ((char-width (frame-char-width frame))
                       (total-width (window-size window #t pixelwise))
                       (min-width
                        ;; Sanitize MIN-WIDTH.
                        (if (number? min-width)
                            ;; Can't get smaller than
                            ;; `window-safe-min-width'.
                            (max (if pixelwise
                                     (* char-width min-width)
                                     min-width)
                                 (if pixelwise
                                     (window-safe-min-pixel-width window)
                                     window-safe-min-width))
                            ;; Preserve fringes, margins, scrollbars if
                            ;; present.
                            (max (if pixelwise
                                     (* char-width (window-min-width))
                                     (window-min-width))
                                 (window-min-size window #f window
                                                  pixelwise))))
                       (max-width
                        ;; Sanitize MAX-WIDTH.
                        (if (number? max-width)
                            (min (+ total-width
                                    (window-max-delta window #t window #f
                                                      #t #f pixelwise))
                                 (if pixelwise
                                     (* char-width max-width)
                                     max-width))
                            (+ total-width
                               (window-max-delta window #t window #f
                                                 #t #f pixelwise))))
                       ;; When fitting horizontally, assume that WINDOW's
                       ;; start position remains unaltered. WINDOW can't
                       ;; get wider than its frame's pixel width, its
                       ;; height remains unaltered.
                       (width (+ (car (window-text-pixel-size
                                       window (window-start window) #f
                                       (frame-pixel-width
                                        (window-frame window))
                                       ;; Add one line-height to assure
                                       ;; that we're on the safe side.
                                       (* (if pixelwise
                                              (window-box-height window)
                                              (window-body-height window))
                                          (if pixelwise 1 char-height))))
                                 (- (* total-width
                                       (if pixelwise 1 char-width))
                                    (if pixelwise
                                        (window-box-width window)
                                        (window-body-width window))))))
                  (unless pixelwise
                    (set! width
                          (quotient (+ width char-width -1) char-width)))
                  (set! width (max min-width (min max-width width)))
                  (unless (= width total-width)
                    (window-preserve-size window #t)
                    (window-resize-no-error
                     window (- width total-width) #t window pixelwise)
                    (when preserve-size
                      (window-preserve-size window #t #t))))))))))


    (define (shrink-window-if-larger-than-buffer . args)
      ;; GNU Emacs's `shrink-window-if-larger-than-buffer' (`window.el:10498'):
      ;; "Shrink height of WINDOW if its buffer doesn't need so many lines."
      ;; It is `window.el`'s, placed beside `fit-window-to-buffer` for the
      ;; same reason that function is here.
      ;;--------------------------------------------------------------
      (let ((window (window-normalize-window
                     (and (pair? args) (car args)) #t)))
        (if (and (window-combined-p window)
                 (pos-visible-in-window-p (point-min) window))
            (fit-window-to-buffer window (window-total-height window))
            #f)))

    ;;----------------------------------------------------------------
    ;; `fit-frame-to-buffer` (`window.el:10089') and
    ;; `fit-mini-frame-to-buffer` (`window.el:10084')
    ;;----------------------------------------------------------------
    ;;
    ;; **Placement departure**, the same one `fit-window-to-buffer` above
    ;; makes: these are `window.el`'s functions, and they live here
    ;; because `fit-frame-to-buffer-1` measures with
    ;; `window-text-pixel-size` - the face layer is below `window.scm`,
    ;; and a library cannot call upward. The frame primitives they use
    ;; (`frame-edges`, `frame-text-width`, `frame-position`,
    ;; `frame-monitor-attributes`, `modify-frame-parameters`) are
    ;; `frame.scm`'s and imported.

    (define (%fit-nth n lst)
      ;; Emacs's `nth` of a short list is nil - `(nth 3 nil)` is nil -
      ;; where `fns.scm`'s raises out of range. The margin and size
      ;; lists a user sets can be short, so every read of one goes
      ;; through this. Argument order is Emacs's, `(N LIST)`, because
      ;; every caller is a transcribed `(nth N LIST)`.
      ;;--------------------------------------------------------------
      (if (and (pair? lst) (>= n 0))
          (if (zero? n) (car lst) (%fit-nth (- n 1) (cdr lst)))
          #f))

    (define-custom *fit-frame-to-buffer* #f
      "Non-nil means `fit-window-to-buffer' can fit a frame to its buffer.
A frame is fit if and only if its root window is a live window
and this option is non-nil.  If this is `horizontally', frames
are resized horizontally only.  If this is `vertically', frames
are resized vertically only.  Any other non-nil value means
frames can be resized in both dimensions."
      :type 'boolean
      :version "24.4"
      :group 'help)
    ;; ^ GNU Emacs's `fit-frame-to-buffer` (`window.el:9979'). **The
    ;; name is starred because Emacs has a variable and a function of
    ;; this name and this tree is a Lisp-1.** The command keeps the
    ;; Emacs name - it is what `fit-window-to-buffer` and M-x call - and
    ;; the option, the user interface an init file writes, is read
    ;; through `fit-frame-to-buffer-value`. That is the `fringe-mode`
    ;; precedent: the command keeps the name, the variable takes the
    ;; stars.

    (define (fit-frame-to-buffer-value)
      ;; The value of the option `fit-frame-to-buffer`, which in Emacs
      ;; is the variable of the same name. The function of that name is
      ;; the command below.
      ;;--------------------------------------------------------------
      (*fit-frame-to-buffer*))

    (define-custom fit-frame-to-buffer-margins '(#f #f #f #f)
      "Margins around frame for `fit-frame-to-buffer'.
This specifies the numbers of pixels to be left free on the left,
above, on the right, and below a frame fitted to its buffer.  Set
this to avoid obscuring other desktop objects like the taskbar.
The default is nil for each side, which means to not add margins.

The value specified here can be overridden for a specific frame
by that frame's `fit-frame-to-buffer-margins' parameter, if
present.  See also `fit-frame-to-buffer-sizes'."
      :version "24.4"
      :type '(list (choice :tag "Left" (const :tag "None" nil) (integer :tag "Pixels" :size 5))
                   (choice :tag "Top" (const :tag "None" nil) (integer :tag "Pixels" :size 5))
                   (choice :tag "Right" (const :tag "None" nil) (integer :tag "Pixels" :size 5))
                   (choice :tag "Bottom" (const :tag "None" nil) (integer :tag "Pixels" :size 5)))
      :group 'help)

    (define-custom fit-frame-to-buffer-sizes '(#f #f #f #f)
      "Size boundaries of frame for `fit-frame-to-buffer'.
This list specifies the total maximum and minimum numbers of
lines and the maximum and minimum numbers of columns of the body
of the root window of any frame that shall be fit to its buffer.
Any value specified by this variable will be overridden by the
corresponding argument of `fit-frame-to-buffer', if non-nil.

On window systems where the menubar can wrap, fitting a frame to
its buffer may swallow the last line(s).  Specifying an
appropriate minimum width value here can avoid such wrapping.

See also `fit-frame-to-buffer-margins'."
      :version "24.4"
      :type '(list (choice :tag "Maximum Height" (const :tag "None" nil) (integer :tag "Lines" :size 5))
                   (choice :tag "Minimum Height" (const :tag "None" nil) (integer :tag "Lines" :size 5))
                   (choice :tag "Maximum Width" (const :tag "None" nil) (integer :tag "Columns" :size 5))
                   (choice :tag "Minimum Width" (const :tag "None" nil) (integer :tag "Columns" :size 5)))
      :group 'help)

    (define-command (fit-frame-to-buffer . rest)
      "Adjust size of FRAME to display the contents of its buffer exactly.
FRAME can be any live frame and defaults to the selected one.
Fit only if FRAME's root window is live.

MAX-HEIGHT, MIN-HEIGHT, MAX-WIDTH and MIN-WIDTH specify bounds on
the new total size of FRAME's root window.  MIN-HEIGHT and
MIN-WIDTH default to the values of `window-min-height' and
`window-min-width' respectively.  These arguments are specified
in the canonical character width and height of FRAME.

If the optional argument ONLY is `vertically', resize the frame
vertically only.  If ONLY is `horizontally', resize the frame
horizontally only.

The new position and size of FRAME can be additionally determined
by customizing the options `fit-frame-to-buffer-sizes' and
`fit-frame-to-buffer-margins' or setting the corresponding
parameters of FRAME.

Any leading or trailing empty lines of the buffer content are not
considered."
      (interactive '())
      (fit-frame-to-buffer-1
       (and (pair? rest) (list-ref rest 0))
       (and (pair? rest) (pair? (cdr rest)) (list-ref rest 1))
       (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
            (list-ref rest 2))
       (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
            (pair? (cdddr rest)) (list-ref rest 3))
       (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
            (pair? (cdddr rest)) (pair? (cddddr rest)) (list-ref rest 4))
       (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
            (pair? (cdddr rest)) (pair? (cddddr rest))
            (pair? (cdr (cddddr rest))) (list-ref rest 5))
       #t #t))

    (define (fit-frame-to-buffer-1 frame max-height min-height max-width
                                   min-width only from to)
      "Helper function for `fit-frame-to-buffer'.
FROM and TO are the buffer positions to determine the size to fit
to, see `window-text-pixel-size'.  The remaining arguments are as
for `fit-frame-to-buffer'."
      ;;
      ;; **The C guard `(unless (fboundp 'display-monitor-attributes-list)
      ;; (user-error ...))` is not carried**: it exists in Emacs for
      ;; builds without a window system that lack the function. This
      ;; tree defines it unconditionally (`frame.scm`), and on a
      ;; terminal it answers the screen the way Emacs's own tty backend
      ;; does - measured, `emacs -nw -Q` answers geometry `(0 0 80 24)`
      ;; for an 80x24 terminal.
      ;;
      ;; `(frame-edges frame 'outer-edges)` answers the same rectangle
      ;; as the native edges here (no decorations are known); Emacs's
      ;; `outer-width` arithmetic is the same either way.
      ;;--------------------------------------------------------------
      (set! frame (window-normalize-frame frame))
      (when (window-live-p (frame-root-window frame))
        (let* ((char-width (frame-char-width frame))
               (char-height (frame-char-height frame))
               ;; WINDOW is FRAME's root window.
               (window (frame-root-window frame))
               (line-height (window-default-line-height window))
               (parent (frame-parent frame))
               (monitor-attributes
                (unless parent (frame-monitor-attributes frame)))
               ;; FRAME's parent or display sizes.  Used in connection
               ;; with margins.
               (geometry
                (unless parent (cdr (assq 'geometry monitor-attributes))))
               (parent-or-display-width
                (if parent (frame-native-width parent) (%fit-nth 2 geometry)))
               (parent-or-display-height
                (if parent (frame-native-height parent) (%fit-nth 3 geometry)))
               ;; FRAME's parent or workarea sizes.  Used when no
               ;; margins are specified.
               (parent-or-workarea
                (if parent
                    (list 0 0 parent-or-display-width parent-or-display-height)
                    (cdr (assq 'workarea monitor-attributes))))
               ;; The outer size of FRAME.  Needed to calculate the
               ;; margins around the root window's body that have to
               ;; remain untouched by fitting.
               (outer-edges (frame-edges frame 'outer-edges))
               (outer-width (if outer-edges
                                (- (%fit-nth 2 outer-edges) (%fit-nth 0 outer-edges))
                                ;; A poor guess.
                                (frame-pixel-width frame)))
               (outer-height (if outer-edges
                                 (- (%fit-nth 3 outer-edges) (%fit-nth 1 outer-edges))
                                 ;; Another poor guess.
                                 (frame-pixel-height frame)))
               ;; The text size of FRAME.  Needed to specify FRAME's
               ;; text size after the root window's body's new sizes
               ;; have been calculated.
               (text-width (frame-text-width frame))
               (text-height (frame-text-height frame))
               ;; WINDOW's body size.
               (body-width (window-box-width window))
               (body-height (window-box-height window))
               ;; The difference between FRAME's outer size and WINDOW's
               ;; body size.
               (outer-minus-body-width (- outer-width body-width))
               (outer-minus-body-height (- outer-height body-height))
               ;; The difference between FRAME's text size and WINDOW's
               ;; body size (these values "should" be positive).
               (text-minus-body-width (- text-width body-width))
               (text-minus-body-height (- text-height body-height))
               ;; The current position of FRAME.
               (position (frame-position frame))
               (left (car position))
               (top (cdr position))
               ;; The margins specified for FRAME.  These represent
               ;; pixel offsets from the left, top, right and bottom
               ;; edge of the display or FRAME's parent's native
               ;; rectangle and have to take care of the display's
               ;; taskbar and other obstacles.  If they are
               ;; unspecified, constrain the resulting frame to its
               ;; workarea or the parent frame's native rectangle.
               (margins (or (frame-parameter frame 'fit-frame-to-buffer-margins)
                            (fit-frame-to-buffer-margins)))
               (margins (if (pair? margins) margins '()))
               ;; Convert margins into pixel offsets from the
               ;; left-top corner of FRAME's display or parent.
               (left-margin (if (%fit-nth 0 margins)
                                (window--sanitize-margin
                                 (%fit-nth 0 margins) 0 parent-or-display-width)
                                (%fit-nth 0 parent-or-workarea)))
               (top-margin (if (%fit-nth 1 margins)
                               (window--sanitize-margin
                                (%fit-nth 1 margins) 0 parent-or-display-height)
                               (%fit-nth 1 parent-or-workarea)))
               (right-margin (if (%fit-nth 2 margins)
                                 (- parent-or-display-width
                                    (window--sanitize-margin
                                     (%fit-nth 2 margins) left-margin
                                     parent-or-display-width))
                                 (+ (%fit-nth 0 parent-or-workarea)
                                    (%fit-nth 2 parent-or-workarea))))
               (bottom-margin (if (%fit-nth 3 margins)
                                  (- parent-or-display-height
                                     (window--sanitize-margin
                                      (%fit-nth 3 margins) top-margin
                                      parent-or-display-height))
                                  (+ (%fit-nth 1 parent-or-workarea)
                                     (%fit-nth 3 parent-or-workarea))))
               ;; Minimum and maximum sizes specified for FRAME.
               (sizes (or (frame-parameter frame 'fit-frame-to-buffer-sizes)
                          (fit-frame-to-buffer-sizes)))
               (sizes (if (pair? sizes) sizes '()))
               ;; Calculate the minimum and maximum pixel sizes of FRAME
               ;; from the values provided by the MAX-HEIGHT, MIN-HEIGHT,
               ;; MAX-WIDTH and MIN-WIDTH arguments or, if these are nil,
               ;; from those provided by `fit-frame-to-buffer-sizes'.
               (max-height
                (min
                 (cond
                  ((number? max-height) (* max-height line-height))
                  ((number? (%fit-nth 0 sizes)) (* (%fit-nth 0 sizes) line-height))
                  (else parent-or-display-height))
                 ;; The following is the maximum height that fits into
                 ;; the top and bottom margins.
                 (max (- bottom-margin top-margin outer-minus-body-height) 0)))
               (min-height
                (cond
                 ((number? min-height) (* min-height line-height))
                 ((number? (%fit-nth 1 sizes)) (* (%fit-nth 1 sizes) line-height))
                 (else (window-safe-min-size window #f #t))))
               (max-width
                (unless (eq? only 'vertically)
                  (min
                   (cond
                    ((number? max-width) (* max-width char-width))
                    ((number? (%fit-nth 2 sizes)) (* (%fit-nth 2 sizes) char-width))
                    (else parent-or-display-width))
                   ;; The following is the maximum width that fits into
                   ;; the left and right margins.
                   (max (- right-margin left-margin outer-minus-body-width) 0))))
               (min-width
                (cond
                 ((number? min-width) (* min-width char-width))
                 ((number? (%fit-nth 3 sizes)) (* (%fit-nth 3 sizes) char-width))
                 (else (window-safe-min-size window #t #t))))
               ;; Note: Currently, for a new frame the sizes of the
               ;; header and mode line may be estimated incorrectly
               (size (window-text-pixel-size window from to max-width max-height))
               (width (max (car size) min-width))
               (height (max (cdr size) min-height)))
          ;; Don't change height or width when the window's size is
          ;; fixed in either direction or ONLY forbids it. Emacs reads
          ;; the buffer-local `window-size-fixed` of the current buffer.
          (let ((fixed (buffer-local-value (current-buffer) 'window-size-fixed #f)))
            (cond
             ((or (eq? fixed 'width) (eq? only 'vertically))
              (set! width #f))
             ((or (eq? fixed 'height) (eq? only 'horizontally))
              (set! height #f))))
          ;; Fit width to constraints.
          (when width
            (unless frame-resize-pixelwise
              ;; Round to character sizes.
              (set! width (* (quotient (+ width char-width -1) char-width)
                             char-width)))
            ;; The new outer width (in pixels).
            (set! outer-width (+ width outer-minus-body-width))
            ;; Maybe move FRAME to preserve margins.
            (let ((right (+ left outer-width)))
              (cond
               ((> right right-margin)
                ;; Move frame to left.
                (set! left (max left-margin (- left (- right right-margin)))))
               ((< left left-margin)
                ;; Move frame to right.
                (set! left left-margin)))))
          ;; Fit height to constraints.
          (when height
            (unless frame-resize-pixelwise
              (set! height (* (quotient (+ height char-height -1) char-height)
                              char-height)))
            ;; The new outer height.
            (set! outer-height (+ height outer-minus-body-height))
            ;; Preserve margins.
            (let ((bottom (+ top outer-height)))
              (cond
               ((> bottom bottom-margin)
                ;; Move frame up.
                (set! top (max top-margin (- top (- bottom bottom-margin)))))
               ((< top top-margin)
                ;; Move frame down.
                (set! top top-margin)))))
          ;; Apply our changes.
          (unless frame-resize-pixelwise
            ;; When 'frame-resize-pixelwise' is nil, a frame cannot be
            ;; necessarily fit completely even if the window's calculated
            ;; width and height are integral multiples of the frame's
            ;; character width and height.  The size hints Emacs produces
            ;; are inept to handle that when the combined sizes of the
            ;; frame's fringes, scroll bar and internal border are not an
            ;; integral multiple of the frame's character width
            ;; (Bug#74866).  Consequently, the window manager will round
            ;; sizes down and this may cause lines getting wrapped.  To
            ;; avoid that, round sizes up here which will, however, leave
            ;; a blank space at the end of the longest line(s).
            (let ((remainder (remainder text-minus-body-width char-width)))
              (unless (zero? remainder)
                (set! text-minus-body-width
                      (+ text-minus-body-width (- char-width remainder)))))
            (let ((remainder (remainder text-minus-body-height char-height)))
              (unless (zero? remainder)
                (set! text-minus-body-height
                      (+ text-minus-body-height (- char-height remainder))))))
          (set! text-width
                (if width
                    (+ width text-minus-body-width)
                    (frame-text-width frame)))
          (set! text-height
                (if height
                    (+ height text-minus-body-height)
                    (frame-text-height frame)))
          (modify-frame-parameters
           frame
           (list (cons 'left left) (cons 'top top)
                 ;; `(width . (text-pixels . N))', the dotted shape
                 ;; `gui_set_frame_parameters_1` reads with `XCDR`
                 ;; (`frame.c:5391`).
                 (cons 'width (cons 'text-pixels text-width))
                 (cons 'height (cons 'text-pixels text-height)))))))

    (define-command (fit-mini-frame-to-buffer . rest)
      "Adjust size of minibuffer FRAME to display its contents.
FRAME should be a minibuffer-only frame and defaults to the
selected one.  Unlike `fit-frame-to-buffer' FRAME will fit to the
contents of its buffer with any leading or trailing empty lines
included."
      (interactive '())
      (fit-frame-to-buffer-1 (and (pair? rest) (list-ref rest 0))
                             #f #f #f #f #f #f #f))

    ;;----------------------------------------------------------------
    ;; `get-display-property` (`xdisp.c:5877') and its `find_display_property`
    ;;----------------------------------------------------------------
    ;;
    ;; The DEFUN reads the `display' text property at POSITION and pulls
    ;; SPEC out of a display specification. `find_display_property` is
    ;; `xdisp.c:5696`.
    (define (%find-display-property disp spec)
      (define (element-matches? elem)
        (and (pair? elem) (pair? (cdr elem)) (eq? (car elem) spec)))
      (define (found elem)
        (let ((val (cdr elem)))
          (if (and (pair? val) (null? (cdr val)))
              (car val)
              val)))
      (let ((result #f))
        (cond
         ((not disp) #f)
         ((vector? disp)
          (let loop ((i 0))
            (cond ((>= i (vector-length disp)) #f)
                  ((element-matches? (vector-ref disp i))
                   (found (vector-ref disp i)))
                  (else (loop (+ i 1))))))
         ((and (pair? disp) (pair? (car disp)))
          ;; A list of display specs.
          (let loop ((rest disp))
            (cond ((not (pair? rest)) #f)
                  ((element-matches? (car rest)) (found (car rest)))
                  (else (loop (if (pair? (cdr rest)) (cdr rest) '()))))))
         ((and (pair? disp) (pair? (cdr disp)) (eq? (car disp) spec))
          (found disp))
         (else #f))))

    (define (get-display-property position spec . rest)
      "Get the value of the display specification SPEC at POSITION.
SPEC is the car of the display specification to fetch, e.g. `height'.

OBJECT is either a string or a buffer to fetch the specification from.
If omitted, OBJECT defaults to the current buffer.

If PROPERTIES is non-nil, look for value of SPEC in PROPERTIES instead
of the properties at POSITION."
      (let* ((object (if (pair? rest) (car rest) #f))
             (properties (if (and (pair? rest) (pair? (cdr rest)))
                             (cadr rest)
                             #f))
             (properties (if (or (not properties) (null? properties))
                             (get-text-property position 'display object)
                             properties)))
        (%find-display-property properties spec)))

    ;;----------------------------------------------------------------
    ;; `easy-mmode-define-navigation`'s re-centring
    ;; (`easy-mmode.el:800'-`:820`)
    ;;----------------------------------------------------------------
    ;;
    ;; `easy-mmode--next` moves and then makes the whole entry visible;
    ;; the window queries are this file's, so it arrives through the
    ;; seam `(schemacs core easy-mmode)` declares. Emacs's
    ;; `(called-interactively-p 'interactive)` gate is not carried - the
    ;; caller is the generated `BASE-next` command, so every use here is
    ;; interactive.
    (define (easy-mmode--make-entry-visible re endfun)
      (if (and (*current-frame*)
               (eq? (current-buffer) (window-buffer (selected-window))))
          (let ((endpt (or (save-excursion
                             (if endfun (endfun)
                                 (re-search-forward re #f #t 2)))
                           (point-max))))
            (if (not (pos-visible-in-window-p endpt #f #t))
                (let ((ws (window-start (selected-window))))
                  (recenter (list 0))
                  ;; recenter scrolled in the wrong direction!
                  (if (< (window-start (selected-window)) ws)
                      (set-window-start (selected-window) ws)))))))

    (*easy-mmode-make-entry-visible-function*
     easy-mmode--make-entry-visible)
    ))
