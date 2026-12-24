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
    (only (guile) delq filter sort string<? inexact->exact format cdddr logxor logand logior eval current-module
          make-hash-table hashq-set! hashq-ref hashq-remove!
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
          update-window-begin! update-window-end! scroll-window-bits!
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
          realized-face-attributes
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
    (only (schemacs intervals) make-buffer-string get
          *default-text-properties*)
    ;; `symbol-value`'s fallback for a minor mode's variable.
    (only (schemacs data) default-value default-boundp bool-vector-ref bool-vector?)
    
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
          get-text-property get-char-property get-char-property-and-overlay
          next-property-change next-char-property-change
          next-single-char-property-change
          previous-single-char-property-change
          *window-object-buffer-function* *overlay-matches-window-function*
          text-prop-means-invisible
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
    (only (schemacs fns) %count-lines)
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
         window-vscroll
         ;; `w->cursor` (`window.h:91`): the four `struct cursor_pos`
         ;; fields `set_cursor_from_row` writes and the redisplay reads.
         window-cursor-x set!window-cursor-x
         window-cursor-y set!window-cursor-y
         window-cursor-hpos set!window-cursor-hpos
         window-cursor-vpos set!window-cursor-vpos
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
          fringe-align-center fringe-align-top fringe-align-bottom
          indicate-empty-lines)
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
          current-line-display-column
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
          %call-with-line-measure
          vertical-motion line-next-start %visible-line-start window-start)
    ;; `mode-line-eol-desc' reads the buffer's coding system: its eol
    ;; half is what the mnemonic is drawn from.
    (only (schemacs category) char-category-set)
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
          bufferp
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
          fetch-char buffer-beg buffer-z text-editor-text buffer-tab-width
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
          set-buffer-modified-p)
    ;; `BEG_UNCHANGED' (`buffer.h:156') is a field of the buffer's *text* -
    ;; `buffer-text' is this tree's `struct buffer_text' - and the two
    ;; accessors below are the only readers and writers of it here.
    (only (schemacs buffer-text)
          buffer-text-beg-unchanged set!buffer-text-beg-unchanged
          buffer-text-end-unchanged set!buffer-text-end-unchanged
          buffer-text-unchanged-modified set!buffer-text-unchanged-modified
          buffer-text-overlay-unchanged-modified
          set!buffer-text-overlay-unchanged-modified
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
          glyph-area-text glyph-area-left-margin glyph-area-right-margin
          glyph-area-last glyph-area-any
          <display-pos> make-display-pos display-pos? copy-display-pos
          display-pos-pos set-display-pos-pos!
          display-pos-overlay-string-index
          set-display-pos-overlay-string-index!
          display-pos-string-pos set-display-pos-string-pos!
          display-pos-dpvec-index set-display-pos-dpvec-index!
          <glyph> make-glyph glyph? glyph-type glyph-type-char glyph-type-stretch
          %glyph-char glyph-char->string
          glyph-charpos set-glyph-charpos!
          glyph-object set-glyph-object!
          glyph-frame set-glyph-frame!
          glyph-face-id glyph-pixel-width glyph-voffset
          glyph-padding? glyph-ascent glyph-descent
          glyph-multibyte? glyph-left-box-line? glyph-right-box-line?
          glyph-overlaps-vertically? glyph-not-available? glyph-avoid-cursor?
          set-glyph-ascent! set-glyph-descent!
          set-glyph-multibyte! set-glyph-left-box-line!
          set-glyph-right-box-line! set-glyph-overlaps-vertically!
          set-glyph-not-available! set-glyph-avoid-cursor!
          set-glyph-char! set-glyph-face-id! set-glyph-pixel-width!
          set-glyph-type! set-glyph-padding! set-glyph-voffset!
          <glyph-row> make-glyph-row glyph-row?
          glyph-row-glyphs set-glyph-row-glyphs!
          glyph-row-used set-glyph-row-used!
          glyph-row-hash set-glyph-row-hash!
          glyph-row-left-margin-text set-glyph-row-left-margin-text!
          glyph-row-right-margin-text set-glyph-row-right-margin-text!
          glyph-row-enabled? set-glyph-row-enabled!
          glyph-row-mode-line? set-glyph-row-mode-line!
          set-glyph-row-tab-line!
          glyph-row-truncated-on-left? set-glyph-row-truncated-on-left!
          glyph-row-truncated-on-right?
          set-glyph-row-truncated-on-right!
          glyph-row-continued? set-glyph-row-continued!
          glyph-row-continuation-line?
          set-glyph-row-continuation-line!
          glyph-row-displays-text? set-glyph-row-displays-text!
          glyph-row-ends-at-zv? set-glyph-row-ends-at-zv!
          glyph-row-exact-window-width-line?
          set-glyph-row-exact-window-width-line!
          glyph-row-fill-line? set-glyph-row-fill-line!
          glyph-row-indicate-empty-line? set-glyph-row-indicate-empty-line!
          glyph-row-start set-glyph-row-start!
          glyph-row-end set-glyph-row-end!
          glyph-row-x set-glyph-row-x!
          glyph-row-y set-glyph-row-y!
          glyph-row-ascent set-glyph-row-ascent!
          glyph-row-height set-glyph-row-height!
          glyph-row-pixel-width set-glyph-row-pixel-width!
          glyph-row-phys-ascent set-glyph-row-phys-ascent!
          glyph-row-phys-height set-glyph-row-phys-height!
          glyph-row-minpos set-glyph-row-minpos!
          glyph-row-maxpos set-glyph-row-maxpos!
          glyph-row-extra-line-spacing set-glyph-row-extra-line-spacing!
          glyph-row-starts-in-middle-of-char?
          set-glyph-row-starts-in-middle-of-char!
          glyph-row-ends-in-newline-from-string?
          set-glyph-row-ends-in-newline-from-string!
          glyph-row-ends-in-ellipsis? set-glyph-row-ends-in-ellipsis!
          glyph-row-continuation-lines-width
          set-glyph-row-continuation-lines-width!
          glyph-row-contains-overlapping-glyphs?
          set-glyph-row-contains-overlapping-glyphs!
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
          glyph-row-for-charpos-p
          glyph-row-stipple? set-glyph-row-stipple!
          glyph-row-redraw-fringe-bitmaps?
          set-glyph-row-redraw-fringe-bitmaps!
          glyph-row-overlapped? set-glyph-row-overlapped!
          glyph-row-full-width? glyph-row-reversed? set-glyph-row-reversed!
          glyph-row-cursor-in-fringe?
          glyph-row-mouse-face? set-glyph-row-mouse-face!
          glyph-equal?
          row-content-equal? row-equal?
          row-hash)
    (only (schemacs matrix)
          glyph-matrix-row-ref glyph-matrix-height glyph-matrix-width
          glyph-matrix-nrows
          ;; the row vector, which `rows-above-in-window` walks
          glyph-matrix-rows
          ensure-window-matrices! window-current-matrix window-desired-matrix
          matrix-diff-rows matrix-mark-current! assign-row clear-glyph-matrix
          clear-glyph-row glyph-matrix-no-scrolling?
          set-glyph-matrix-no-scrolling!
          glyph-matrix-tab-line? glyph-matrix-header-line?
          rotate-matrix increment-row-positions increment-matrix-positions)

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
          next-buffer previous-buffer
          ;; `overflow-newline-into-fringe`, installed by `(schemacs fringe)`
          ;; (the seam xdisp's move_it reads as `IT_OVERFLOW_NEWLINE_INTO_FRINGE`)
          *overflow-newline-into-fringe-function*)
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
          *window-system* face-attribute)
    (only (schemacs xfaces)
          attribute-value face-attributes-empty face-realized-attributes
          merge-face-ref merge-face-vectors
          face-with-height smaller-face face-absolute-height)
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
   *line-prefix* line-prefix set!line-prefix
   *wrap-prefix* wrap-prefix set!wrap-prefix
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
   ;; the display iterator (`struct it`, `xdisp.c`)
   it-character it-composition it-glyphless it-image it-stretch it-eob
   it-truncation it-continuation it-xwidget
   truncate word-wrap window-wrap
   get-from-buffer get-from-display-vector get-from-string
   get-from-c-string get-from-image get-from-stretch get-from-xwidget
   handled-normally handled-recompute-props handled-overlay-string-consumed
   handled-return
   <it> make-it it? init-iterator reseat reseat-1
   get-next-display-element set-iterator-to-next it-push! it-pop!
   it-at-end-of-line? it-at-end? it-charpos set-it-charpos!
   it-string-charpos set-it-string-charpos!
   compute-stop-pos handle-stop next-element-from-buffer
   next-element-from-string next-element-from-display-vector
   it-method it-what it-c it-len it-char-to-display it-face-id
   it-glyph-row set-it-glyph-row!
   it-string it-string-nchars it-end-charpos it-stop-charpos
   it-position it-object it-current it-sp it-line-wrap
   it-first-visible-x it-last-visible-x it-last-visible-y
   it-current-x it-current-y it-pixel-width it-ascent it-descent
   it-nglyphs it-selective it-ctl-arrow it-hpos it-vpos it-current-y
   it-char-to-display it-start it-continuation-lines-width
   set-it-first-visible-x! set-it-last-visible-x!
   append-glyph produce-glyphs take-vertical-position-into-account
   copy-it display-line compute-line-metrics produce-special-glyphs
   display-string reseat-to-string insert-left-trunc-glyphs pad-mode-line
   append-space-for-newline
   ;; moving the iterator without producing glyphs (`xdisp.c:10060`)
   move-undefined move-pos-match-or-zv move-x-reached
   move-line-continued move-line-truncated move-newline-or-cr
   move-to-x move-to-y move-to-vpos move-to-pos
   move-it-in-display-line-to move-it-in-display-line move-it-past-eol
   move-it-to
   back-to-previous-line-start back-to-previous-visible-line-start
   reseat-at-previous-visible-line-start
   default-line-pixel-height line-bottom-y
   move-it-by-lines move-it-vertically-backward move-it-vertically
   start-display partial-line-height fast-move-it-horizontally
   in-display-vector-p string-from-display-spec window-hscroll-limited
   in-ellipses-for-invisible-text-p init-from-display-pos
   init-to-row-start init-to-row-end pos-visible-p
   hscrolling-current-line?
   it-glyph-not-available it-dpvec it-dpend it-sp
   ;; the cursor's type, which the tests check without a display
   get-specified-cursor-type
   get-window-cursor-type
   format-mode-line
   *line-number-display-limit* *line-number-display-limit-width*
   *truncate-partial-width-windows* *word-wrap-by-category*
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
   ;; Phase 3 row reuse helpers (`dispnew.c`, `xdisp.c`)
   adjust-window-ends find-last-row-displaying-text
   row-containing-pos
   find-last-unchanged-at-beg-row
   find-first-unchanged-at-end-row
   ;; Cursor placement from the glyph matrix (`xdisp.c:18634`)
   single-display-spec-string-p display-prop-string-p
   string-buffer-position-lim string-buffer-position
   cursor-row-p set-cursor-from-row
   ;; Reusing the current matrix for a new window start (`xdisp.c:21796`)
   row-partially-visible-p try-window-reusing-current-matrix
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
              (let ((buffer (window-buffer window)))
                (if (not (and buffer (window-live-p window)))
                    (list 0 0 0)
                    (let* ((beg (buffer-beg buffer))
                           (zv (buffer-z buffer))
                           (end (- (window-end window) beg))
                           (start (- (window-start window) beg))
                           (whole (- zv beg)))
                      (when (< end start) (set! end start))
                      (when (< whole (- end start))
                        (set! whole (- end start)))
                      (list (- end start) start whole))))))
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
                ;; walk down from the start to the cursor's line, counting
                ;; rows
                (let loop ((pos start) (used 0))
                  (cond
                   ((>= used vheight)
                    ;; the cursor's line has fallen off the bottom
                    (recenter-window-on-cursor! window ed pt vheight))
                   ((= pos cursor-start)
                    ;; the cursor's line: visible only if its own row is
                    ;; (`%row-of-position`: a point on the newline of a
                    ;; wrapped line is on its last row)
                    (let ((k (%row-of-position window pos (- pt cursor-start))))
                      (when (>= (+ used k) vheight)
                        ;; its row is below the window, so point is not
                        ;; visible
                        (recenter-window-on-cursor! window ed pt vheight))))
                   (else
                    (let ((next (line-next-start ed pos)))
                      ;; visible as it stands, or the walk ran past the end
                      ;; of the buffer, where there is nothing below to draw
                      (if next
                          (loop next
                                (+ used (window-line-rows-at window pos)))
                          #t))))))))))))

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
      ;; `auto-hscroll-mode' = `current-line', is carried by the display
      ;; iterator's `display-line` (`x_incr`), not by this bridge path;
      ;; it moves here when the row builder switches to the iterator.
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

    (define (mode-line-eol-desc)
      ;; The mode-line mnemonic for the EOL convention of WINDOW's buffer:
      ;; GNU Emacs's `mode-line-eol-desc' (`bindings.el:101'), which reads
      ;; `coding-system-eol-type' of `buffer-file-coding-system'.
      ;;
      ;; **It is the coding system's *eol type* and not a `line-break-*'
      ;; value**, which is what this read while the buffer's variable held
      ;; an eol convention instead of a coding system. The mnemonics are
      ;; `coding-system-eol-type-mnemonic''s (`mule.el'): `":"' for UNIX,
      ;; `"(DOS)"' for DOS and `"(Mac)"' for Mac, with an undecided eol
      ;; giving `eol-mnemonic-undecided', which is `":"' too.
      ;;
      ;; **The mnemonic is a button**: Emacs propertizes it with a
      ;; `keymap` for `mode-line-change-eol` and the highlight face, and
      ;; the help string names the convention. Emacs caches the string
      ;; per eol (`mode-line-eol-desc-cache`); a mode line is formatted
      ;; once per redisplay and the string is a handful of characters, so
      ;; the cache is not worth its state here.
      ;;--------------------------------------------------------------
      (let* ((window (*mode-line-window*))
             (cs (buffer-local-value (window-buffer window)
                                     'buffer-file-coding-system
                                     'utf-8-unix))
             (eol (coding-system-eol-type cs))
             (desc (cond ((eq? eol 'dos) "(DOS)")
                         ((eq? eol 'mac) "(Mac)")
                         (else ":"))))
        (propertize desc
                    'help-echo
                    (format #f "End-of-line style: ~a\nmouse-1: Cycle"
                            (cond ((eq? eol 'unix) "Unix-style LF")
                                  ((eq? eol 'dos) "DOS-style CRLF")
                                  ((eq? eol 'mac) "Mac-style CR")
                                  (else "Undecided")))
                    'keymap mode-line-change-eol-map
                    'mouse-face 'mode-line-highlight)))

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
                    (propertize (mode-name (window-buffer window))
                                'mouse-face 'mode-line-highlight
                                'help-echo mode-line-major-mode-help-echo
                                'local-map mode-line-major-mode-keymap)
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
              (apply concat
                     (let loop ((entries (*minor-mode-alist*))
                                (index 0)
                                (acc '()))
                       (if (null? entries)
                           (reverse acc)
                           (let* ((entry (car entries))
                                  (lighter
                                   (if (minor-mode-variable-true? buffer (car entry))
                                       (minor-mode-lighter
                                        (minor-mode-indicator-value buffer
                                                                    (cadr entry)))
                                       "")))
                             (loop (cdr entries)
                                   (+ index 1)
                                   (cons (if (string=? lighter "")
                                             ""
                                             (propertize
                                              lighter
                                              'mouse-face 'mode-line-highlight
                                              'help-echo
                                              mode-line-minor-mode-help-echo
                                              'local-map
                                              mode-line-minor-mode-keymap
                                              'mode-line-lighter index))
                                         acc))))))))))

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
      ;; since `set!buffer-beg-unchanged!' was last called. The `%l' cache
      ;; is only good while this still reaches past the line it remembers:
      ;;
      ;;     #define BASE_LINE_NUMBER_VALID_P(w)                      \
      ;;        (!current_buffer->clip_changed                     \
      ;;         && BEG_UNCHANGED >= (w)->base_line_pos)          \
      ;;
      ;; (`xdisp.c:19393').
      ;;
      ;; **Both accessors live here because both of the C's ends of this
      ;; field are `xdisp.c`'s.** The read is that validity rule, and the
      ;; write is `xdisp.c:18327`'s `BUF_BEG_UNCHANGED (b) = BUF_GPT (b)
      ;; - BUF_BEG (b)` - "everything is current as of now". `insdel.c`
      ;; shrinks the field as it modifies (`:1607', `:1749', `:2060') and
      ;; does that through `buffer-text` directly, which is where the
      ;; field really is.
      ;;--------------------------------------------------------------
      (buffer-text-beg-unchanged (text-editor-text ed)))

    (define (set!buffer-beg-unchanged! ed)
      ;; Say that everything the buffer holds is current as of now, so
      ;; that `buffer-beg-unchanged' counts from here. The C does this
      ;; from `mark_window_display_accurate_1', once per redisplay
      ;; (`xdisp.c:18327'); here the only reader is the `%l' cache, so it
      ;; is done when that cache is written - the same statement, made at
      ;; the one moment it is needed.
      ;;--------------------------------------------------------------
      (set!buffer-text-beg-unchanged
       (text-editor-text ed)
       (- (buffer-z ed) (buffer-beg ed))))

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
              (let ((nlines-from-start
                     (lambda () (%count-lines ed startpos (window-point window)))))
                (cond
                 ((= startpos (buffer-beg ed))
                  (set!%window-base-line-number window topline)
                  (set!%window-base-line-pos window (buffer-beg ed))
                  (set!buffer-beg-unchanged! ed)
                  (+ topline (nlines-from-start)))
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
                          (set!buffer-beg-unchanged! ed)
                          (+ topline (nlines-from-start))))))
                 (else (+ topline (nlines-from-start)))))))))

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
      ;; **Every name is local here, and that is the honest answer rather
      ;; than a stub.** `*file-name-handler-alist*' is empty - there is no
      ;; Tramp and no archive handler - so `find-file-name-handler'
      ;; answers #f for everything, which is the same thing Emacs answers
      ;; on a machine with no handlers loaded. It lives *here* rather than
      ;; in `files.sld' because `%@' is in this library and `files.sld' is
      ;; above it; when a handler list arrives it moves down beside
      ;; `find-file-name-handler', which is `fileio.sld''s.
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
      (let* ((ed (window-buffer window))
             (point-pos (window-point window))
             (line-start (text-editor-get-start-of-line ed point-pos))
             ;; How many characters point is from the start of its line,
             ;; counting from zero. That is not yet `current-column': the
             ;; C's `current-column' (`indent.c:298') is the number of
             ;; *screen* columns, which is not the number of characters
             ;; when the line holds a tab or a wide character - nor when a
             ;; `display' property stands on the way, which moves the
             ;; columns after it along. The display widths are applied
             ;; below.
             (column (- point-pos line-start)))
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
          ((#\c) (number->string
                  (line-texts-column
                   (line-display-texts ed line-start)
                   column)))
          ;; `%C' is `%c' counting from one rather than zero
          ((#\C) (number->string
                  (+ 1 (line-texts-column
                        (line-display-texts ed line-start)
                        column))))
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
                    (format #f "~2d%"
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
                     (format #f "~2d%" (percent99 (- pos begv)
                                                  (- zv begv)))))))
          ((#\P)
           (let* ((toppos (window-start window))
                  (botpos (window-bottom-position window))
                  (begv (buffer-beg ed))
                  (zv (buffer-z ed)))
             (if (<= zv botpos)
                 (if (<= toppos begv) "All" "Bottom")
                 (string-append
                  (if (< begv toppos) "Top" "")
                  (format #f "~2d%" (percent99 (- botpos begv)
                                               (- zv begv)))))))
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
                       (format #f "~d%" top-perc)
                       (format #f "~d-~d%" top-perc bot-perc))))))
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

    (define (expand-mode-line-string str window . rest)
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
      (let* ((elt-no (and (pair? rest) (car rest)))
             (n (string-length str)))
        (define (tag text)
          (if elt-no
              (propertize text 'mode-line-elt-no elt-no)
              text))
        (let loop ((i 0) (pct #f) (width #f) (start 0) (acc '()))
          (if (>= i n)
              (let* ((pieces (reverse
                              (if (< start n)
                                  (cons (mode-line-substring str start n) acc)
                                  acc))))
                (tag (if (null? pieces) "" (apply concat pieces))))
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
                  (loop (+ i 1) pct width start acc))))))))

    ;; `global-mode-string` is a *parameter*, not a `define-custom`, so
    ;; the registry is what lets a construct name it (see
    ;; `mode-line-symbol-value`'s three places). `read-passwd-mode` is the
    ;; first mode to put anything in it (`auth-source.scm`).
    (register-mode-line-variable! 'global-mode-string
                                  (lambda () (*global-mode-string*)))
    (register-mode-line-variable! 'mode-line-misc-info
                                  (lambda () (*mode-line-misc-info*)))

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
      (let ((starred (string->symbol
                      (string-append "*" (symbol->string symbol) "*"))))
        (let ((reader (or (get symbol 'custom-reader)
                          (get starred 'custom-reader))))
          (cond
           ((and buffer (local-variable-p symbol buffer))
            (buffer-local-value buffer symbol #f))
           ((default-boundp symbol)
            (default-value symbol #f))
           ((hashq-ref *mode-line-variable-readers* symbol #f)
            ((hashq-ref *mode-line-variable-readers* symbol)))
           (reader
            (reader (if (get symbol 'custom-reader) symbol starred)))
           (else #f)))))

    (define (format-mode-line format . args)
      ;; GNU Emacs's `format-mode-line': the mode line FORMAT produces for a
      ;; window, WINDOW being the second argument or the selected window.
      ;; A construct is a string, list, symbol, or nil; `:eval' holds a
      ;; zero-argument procedure in place of an Emacs Lisp form.
      ;;--------------------------------------------------------------
      (let ((window (if (pair? args) (car args) (selected-window))))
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
               (else (apply concat (map process construct)))))
             (else ""))))))))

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
      (merge-face-ref 'default (face-attributes-empty)))

    (define (face->attribute face-name . args)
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
      (let* ((base (if (pair? args) (car args) 'default))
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
             (base-attrs (merge-face-ref
                          base
                          (merge-face-ref 'default (face-attributes-empty)
                                          (list 'default)))))
        (lookup-face (current-display)
                      (merge-face-vectors
                       ;; **A named face is the table's**, and anything
                       ;; else - a list of faces, an anonymous plist,
                       ;; `(:inherit (tab-line-tab-special tab-line-tab))'
                       ;; as `tab-line.el` writes it - is a face *reference*
                       ;; and goes through `merge_face_ref`, which is the
                       ;; function that knows all three forms.
                       (if (symbol? face-name)
                           (face-realized-attributes face-name)
                           (merge-face-ref face-name '()))
                       base-attrs))))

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
      (if (= len 0)
          '()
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
                              acc)))))))

    (define (%display-line-measure display ed line-start texts
                                   . precomputed-runs)
      ;; The per-column measure of TEXTS in DISPLAY - the body of
      ;; `%line-pixel-measure` once the display is known. It is split out
      ;; because `string-pixel-width` measures a temp buffer with the
      ;; current display and no window at all; a frame was never what the
      ;; font measurement needed.
      ;;--------------------------------------------------------------
      (let* ((len (vector-length texts))
             (unit (car (display-cell-size display)))
             (runs (if (pair? precomputed-runs)
                       (car precomputed-runs)
                       ;; The run walk reads the buffer's overlays, and a
                       ;; test (or a benchmark) can lay a line out with no
                       ;; current buffer at all. The line is ED's, so ED is
                       ;; what it is measured in - and the face token is
                       ;; the *display's*, so `current-display` is bound
                       ;; for the realization.
                       (with-current-buffer ed
                         (parameterize ((current-display display))
                           (line-face-runs ed line-start len)))))
             (attrs-vec (make-vector len #f))
             (cache (make-vector len #f)))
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
                      w)))))))

    (define (%line-pixel-measure window ed line-start texts . precomputed-runs)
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
            (apply %display-line-measure display ed line-start texts
                   precomputed-runs))))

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
      ;;--------------------------------------------------------------
      (let ((v (make-vector (+ len 1) '())))
        (let loop ((c 0))
          (when (<= c len)
            (let ((s (overlay-strings-at (+ slice-start c))))
              (when (or (pair? (car s)) (pair? (cdr s)))
                (vector-set! v c s))
              (loop (+ c 1)))))
        v))

    (define (row-metrics ed slice-start len last?)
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
          (let loop ((runs (line-face-runs ed slice-start len))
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
                (let* ((m (face-metrics display
                                        (attrs-at-buffer-position
                                         ed (+ slice-start (caar runs)))))
                       (a (max ascent (car m)))
                       (d (max descent (cdr m))))
                  (loop (cdr runs) a d)))))))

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
             (g (%new-char-glyph 0 #f (char->integer
                                       (string-ref glyph 0))
                                 token w))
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

    (define (overlay-applies-to-window? overlay . rest)
      ;; GNU Emacs's `overlay_matches_window` (`buffer.c`, reached from
      ;; `sort_overlays`): "If we're interested in a specific window,
      ;; then ignore overlays that are limited to some other window."
      ;; The `window` property is what a region overlay carries so that
      ;; only its own window paints it. With no window being drawn -
      ;; `*drawing-window*` unbound, as a test asking for a face has it -
      ;; every overlay applies, which is the C's NULL window.
      ;;--------------------------------------------------------------
      (let ((w (overlay-get overlay 'window))
            (drawing (if (pair? rest) (car rest) (*drawing-window*))))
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
          (let* ((attrs
                  (merge-face-ref (get-text-property position 'face ed)
                                  (merge-face-ref 'default
                                                  (face-attributes-empty))))
                 (attrs
                  (let loop ((ovs (reverse (overlays-at position #t))) (attrs attrs))
                    (if (null? ovs)
                        attrs
                        (loop (cdr ovs)
                              (if (overlay-applies-to-window? (car ovs))
                                  (merge-face-ref (overlay-get (car ovs) 'face) attrs)
                                  attrs))))))
            attrs)))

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
          (cons 32 (face->attribute 'default)))
         ((or (< hpos 0) (>= hpos n))
          ;; `append_space_for_newline` gives a text row a space past its
          ;; last character, so this is the cell beyond the text - or the
          ;; one an hscrolled row gave up to the left truncation glyph -
          ;; and the default face is what fills it.
          (cons 32 (face->attribute 'default)))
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
                            ((= (display-pos-pos (glyph-row-start (vector-ref rows i)))
                                line-start)
                             i)
                            ((> (display-pos-pos (glyph-row-start (vector-ref rows i)))
                                line-start)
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
          #f))))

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
            ;; `BUF_Z (b) - w->window_end_pos` (`window.c:1898`): the
            ;; text's Z, not the restriction's ZV.
            (- (buffer-text-z (text-editor-text ed)) (%window-end-pos window))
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
      ;; drawn: the sum of the advances of the glyphs whose `charpos`
      ;; precedes POSITION. A display string expands to several glyphs
      ;; sharing its column's charpos.
      ;;--------------------------------------------------------------
      (let* ((glyphs (glyph-row-glyphs row))
             (used (glyph-row-used row)))
        ;; A glyph carries the buffer position it came from (`charpos`), so
        ;; the glyphs before POSITION are those with a smaller charpos;
        ;; a display string's several glyphs all share their column's
        ;; position and are summed together once POSITION is past that
        ;; column.
        (let loop ((j 0) (x 0))
          (if (>= j used)
              x
              (let ((cp (glyph-charpos (vector-ref glyphs j))))
                (cond
                 ;; A glyph with no buffer position of its own - the
                 ;; appended space for a newline (`append_space_for_newline`
                 ;; clears the position) - is not a stop and does not
                 ;; advance the answer for the newline's own position.
                 ((not (and (integer? cp) (> cp 0)))
                  (loop (+ j 1) x))
                 ((>= cp position)
                  x)
                 (else
                  (loop (+ j 1)
                        (+ x (glyph-pixel-width
                              (vector-ref glyphs j)))))))))))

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
                                (>= position (display-pos-pos (glyph-row-start row)))
                                (let ((endp (display-pos-pos (glyph-row-end row))))
                                  (or (< position endp)
                                      (and (= position endp)
                                           (glyph-row-for-charpos-p row position)))))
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

    (define (%reset-glyph! g charpos object code token width)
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
      (set-glyph-charpos! g charpos)
      (set-glyph-object! g object)
      (set-glyph-char! g code)
      (set-glyph-face-id! g token)
      (set-glyph-pixel-width! g width)
      (set-glyph-type! g glyph-type-char)
      (set-glyph-padding! g #f)
      (set-glyph-voffset! g 0)
      g)

    (define (%new-char-glyph charpos object code token width)
      ;; A fresh `<glyph>` for CODE at CHARPOS in OBJECT, with the token,
      ;; width and Emacs's remaining zero defaults.
      (let ((g (make-glyph code token width glyph-type-char #f 0)))
        (set-glyph-charpos! g charpos)
        (set-glyph-object! g object)
        g))

    (define (%glyph-vector-ensure! vec needed)
      ;; Return VEC with room for at least NEEDED glyphs; copies the old
      ;; contents and doubles when it grows. The row builder's pool is
      ;; normally already large enough; this is for rows whose display
      ;; strings expand to more glyphs than buffer columns.
      ;;--------------------------------------------------------------
      (if (>= (vector-length vec) needed)
          vec
          (let* ((old-len (vector-length vec))
                 (new-len (max needed (if (= old-len 0) 1 (* 2 old-len))))
                 (new (make-vector new-len #f)))
            (let loop ((i 0))
              (when (< i old-len)
                (vector-set! new i (vector-ref vec i))
                (loop (+ i 1))))
            new)))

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

    (define (line-slice-glyphs ed texts from to x0 line-start pool width)
      ;; The `<glyph>`s of one screen row: the slice [FROM, TO) of the
      ;; line's TEXTS, started at cell X0.
      ;;
      ;; **One glyph per character**, as Emacs's `display_line` appends
      ;; through `append_glyph`: a `display` string, a tab expansion or a
      ;; control-character notation is split into its characters, each a
      ;; `CHAR_GLYPH` whose `u.ch` is an integer code point. The glyph's
      ;; `charpos` is the buffer position of the column it came from
      ;; (every glyph expanded from one column shares that position), and
      ;; its `object` is ED.
      ;;--------------------------------------------------------------
      (let* ((ncols (- to from))
             (initial (max ncols width 0))
             (vec (if (and pool (>= (vector-length pool) initial))
                      pool
                      (make-vector initial #f)))
             (runs (line-face-runs (current-buffer)
                                   (+ line-start from) ncols))
             (display (current-display))
             (unit (car (display-cell-size display))))
        (let loop ((i 0) (col 0) (rs runs) (gi 0))
          (if (>= i ncols)
              (cons vec gi)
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
                     (len (string-length text))
                     (pos (+ line-start text-index))
                     (text-runs (if (<= len 1)
                                    (list (list 0 len attrs))
                                    (%string-face-runs text attrs))))
                (let emit-runs ((trs text-runs) (col col) (gi gi))
                  (if (null? trs)
                      (loop (+ i 1) col rs gi)
                      (let* ((run (car trs))
                             (r0 (car run))
                             (r1 (cadr run))
                             (rattrs (caddr run))
                             (rtoken (lookup-face display rattrs)))
                        (let emit-chars ((k r0) (col col) (gi gi))
                          (if (>= k r1)
                              (emit-runs (cdr trs) col gi)
                              (let* ((ch (string-ref text k))
                                     (code (char->integer ch))
                                     (ch-str (string ch))
                                     (w (max 0 (face-text-width
                                                display rattrs ch-str)))
                                     (vec (if (>= gi (vector-length vec))
                                              (%glyph-vector-ensure!
                                               vec (+ gi 1))
                                              vec))
                                     (slot (vector-ref vec gi)))
                                (if (glyph? slot)
                                    (%reset-glyph! slot pos ed code rtoken w)
                                    (vector-set! vec gi
                                                 (%new-char-glyph
                                                  pos ed code rtoken w)))
                                (emit-chars (+ k 1) (+ col w) (+ gi 1)))))))))))))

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

    (define (row-margin-texts ed from to ovs any-strings?)
      ;; The margin strings for one row: `(LEFT . RIGHT)', each #f when
      ;; that margin has none. The C loads them from the text between the
      ;; row's positions and from the overlay strings the row carries
      ;; (`load_overlay_strings`), and a `(margin SIDE STRING)' property
      ;; anywhere in the row contributes to that side.
      ;;--------------------------------------------------------------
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
        (cons left right)))

    (define (%push-overlay-string! push! display ov+str pos)
      ;; Push one overlay string's characters through PUSH!, each run in
      ;; its own face: the overlay's face merged with the string's own
      ;; `face` properties, which is `display_string`'s rule for an
      ;; overlay string. PUSH! takes (CODE TOKEN WIDTH POSITION OBJECT).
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
                     (let* ((ch (string-ref text i))
                            (ch-str (string ch)))
                       (push! (char->integer ch) token
                              (max 0 (face-text-width display attrs ch-str))
                              pos text)))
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
      ;; than drawing. Each character is one integer-code `<glyph>`.
      ;;--------------------------------------------------------------
      (let* ((n (- to from))
             (display (current-display))
             (unit (car (display-cell-size display)))
             (specs '())
             (col 0)
             (push! (lambda (code token w pos object)
                      (set! specs (cons (list code token w pos object) specs))
                      (set! col (+ col w))))
             (push-string! (lambda (ov+str pos)
                             (%push-overlay-string! push! display ov+str pos))))
        (let loop ((i 0))
          (when (< i n)
            (let* ((linecol (+ from i))
                   (pos (+ line-start linecol))
                   (entry (and ovs (< linecol (vector-length ovs))
                               (vector-ref ovs linecol))))
              ;; an entry is `(HEADS . TAILS)' or the empty list
              (when (pair? entry)
                (for-each (lambda (s) (push-string! s pos)) (car entry)))
              (let* ((text (texts-glyph texts linecol (quotient col unit)))
                     (attrs (attrs-at-buffer-position
                             ed pos))
                     (len (string-length text))
                     (text-runs (if (<= len 1)
                                    (list (list 0 len attrs))
                                    (%string-face-runs text attrs))))
                (for-each
                 (lambda (run)
                   (let ((r0 (car run))
                         (r1 (cadr run))
                         (rattrs (caddr run))
                         (rtoken (lookup-face display (caddr run))))
                     (let loop ((k r0))
                       (when (< k r1)
                         (let* ((ch (string-ref text k))
                                (ch-str (string ch)))
                           (push! (char->integer ch) rtoken
                                  (max 0 (face-text-width
                                          display rattrs ch-str))
                                  pos ed))
                         (loop (+ k 1))))))
                 text-runs))
              (when (pair? entry)
                (for-each (lambda (s) (push-string! s pos)) (cdr entry)))
              (loop (+ i 1)))))
        ;; "The entry at LEN is the row's *end*" - the `after-string` of
        ;; an overlay that ends where the row does.
        (let ((entry (and ovs (< to (vector-length ovs)) (vector-ref ovs to))))
          (when (pair? entry)
            (for-each (lambda (s) (push-string! s (+ line-start to)))
                      (cdr entry))))
        (let* ((specs (reverse specs))
               (made (length specs))
               (vec (make-vector (max made width) #f)))
          (let loop ((rest specs) (i 0))
            (when (pair? rest)
              (let ((spec (car rest)))
                (vector-set! vec i
                             (%new-char-glyph (cadddr spec) (car (cddddr spec))
                                              (car spec) (cadr spec)
                                              (caddr spec))))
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
                      (%reset-glyph! slot end ed 32 token unit)
                      (vector-set! vec i
                                   (%new-char-glyph end ed 32 token unit))))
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
              (%reset-glyph! slot line-end ed 32 token advance)
              (vector-set! vec n (%new-char-glyph
                                  line-end ed 32 token advance))))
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
                        metrics continuation-start?)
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
      ;; `prepare_desired_row` (`xdisp.c:11450`): a desired row is
      ;; cleared before `display_line` fills it, so a reused row carries
      ;; no flag or fringe state from its previous contents.
      (clear-glyph-row row)
      (run-fontification-functions (+ line-start from))
      (let* ((ovs (row-overlay-strings ed (+ line-start from) (- to from)))
             (any-strings?
              (let loop ((i 0))
                (cond ((>= i (vector-length ovs)) #f)
                      ((null? (vector-ref ovs i)) (loop (+ i 1)))
                      (else #t))))
             (made (if any-strings?
                       (line-slice-glyphs-with-strings
                        ed texts from to line-start ovs
                        (+ (- to from)
                           (quotient width
                                     (car (display-cell-size
                                           (current-display))))))
                       (line-slice-glyphs ed texts from to x0 line-start
                                          (glyph-row-glyphs row)
                                          (+ (- to from)
                                             (quotient
                                              width
                                              (car (display-cell-size
                                                    (current-display))))))))
             (vec (car made))
             (n (cdr made))
             (margins (row-margin-texts ed (+ line-start from)
                                        (+ line-start to) ovs any-strings?)))
        (set-glyph-row-glyphs! row vec)
        (set-glyph-row-used! row n)
        (set-glyph-row-left-margin-text! row (car margins))
        (set-glyph-row-right-margin-text! row (cdr margins))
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
        (set-glyph-row-start! row (make-display-pos (+ line-start from) -1 -1 -1))
        (set-glyph-row-end! row (make-display-pos (+ line-start to) -1 -1 -1))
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
        (set-glyph-row-ends-at-zv! row #f)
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
      (clear-glyph-row row)
      ;; the same rule `build-row!` follows; a row past the end of the
      ;; buffer ends at `point-max`, so its fill face is the default
      ;; face and a window-system row gets no glyphs from it.
      (extend-face-to-end-of-line ed row (buffer-z ed) width)
      (set-glyph-row-x! row x0)
      (set-glyph-row-y! row y)
      (set-glyph-row-ascent! row (car metrics))
      (set-glyph-row-height! row (cdr metrics))
      (set-glyph-row-pixel-width! row width)
      (set-glyph-row-start! row (make-display-pos (buffer-z ed) -1 -1 -1))
      (set-glyph-row-end! row (make-display-pos (buffer-z ed) -1 -1 -1))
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

    ;;----------------------------------------------------------------
    ;; The display iterator - `struct it` (`dispextern.h:2430`, `xdisp.c`)
    ;;----------------------------------------------------------------
    ;;
    ;; GNU Emacs walks the buffer the redisplay is about to draw with a
    ;; display iterator (`struct it`): `get_next_display_element` loads
    ;; the next display element (a character, from a string, from a
    ;; display table vector or from a stretch), `display_line` lays it
    ;; out into a glyph row and `set_iterator_to_next` advances it.
    ;; This section ports that machinery. `display_line` and the
    ;; `move_it_*` family are the next tranche; the bridge row builder
    ;; above stays the production path until they cover its features.

    ;; `enum display_element_type` (`dispextern.h:2285`)
    (define it-character 0)
    (define it-composition 1)
    (define it-glyphless 2)
    (define it-image 3)
    (define it-stretch 4)
    (define it-eob 5)
    (define it-truncation 6)
    (define it-continuation 7)
    (define it-xwidget 8)

    ;; `enum line_wrap_method` (`dispextern.h:2338`)
    (define truncate 0)
    (define word-wrap 1)
    (define window-wrap 2)

    ;; `enum it_method` (`dispextern.h:2371`)
    (define get-from-buffer 0)
    (define get-from-display-vector 1)
    (define get-from-string 2)
    (define get-from-c-string 3)
    (define get-from-image 4)
    (define get-from-stretch 5)
    (define get-from-xwidget 6)

    ;; `enum prop_handled` (`xdisp.c:979`)
    (define handled-normally 0)
    (define handled-recompute-props 1)
    (define handled-overlay-string-consumed 2)
    (define handled-return 3)

    ;; `enum glyphless_display_method` (`dispextern.h:2347`)
    (define glyphless-display-thin-space 0)
    (define glyphless-display-empty-box 1)
    (define glyphless-display-acronym 2)
    (define glyphless-display-hex-code 3)

    ;; `enum move_it_result` (`xdisp.c:1028`) and `enum move_operation_enum`
    ;; (`dispextern.h:2977`)
    (define move-undefined 0)
    (define move-pos-match-or-zv 1)
    (define move-x-reached 2)
    (define move-line-continued 3)
    (define move-line-truncated 4)
    (define move-newline-or-cr 5)
    (define move-to-x #x01)
    (define move-to-y #x02)
    (define move-to-vpos #x04)
    (define move-to-pos #x08)

    ;; `TEXT_PROP_DISTANCE_LIMIT` (`xdisp.c:831`)
    (define text-prop-distance-limit 100)

    ;; `OVERLAY_STRING_CHUNK_SIZE` (`dispextern.h:2565`)
    (define overlay-string-chunk-size 16)
    ;; `IT_STACK_SIZE` (`dispextern.h:2389`)
    (define it-stack-size 5)

    (define-record-type <it-stack-entry>
      (%make-it-stack-entry string string-nchars end-charpos stop-charpos
                            prev-stop base-level-stop face-id object
                            position current from-overlay area method
                            paragraph-embedding multibyte
                            string-from-display-prop string-from-prefix-prop
                            display-ellipsis avoid-cursor from-disp-prop
                            line-wrap voffset space-width font-height
                            slice-x slice-y slice-width slice-height)
      it-stack-entry?
      (string it-stack-entry-string set-it-stack-entry-string!)
      (string-nchars it-stack-entry-string-nchars
                     set-it-stack-entry-string-nchars!)
      (end-charpos it-stack-entry-end-charpos
                   set-it-stack-entry-end-charpos!)
      (stop-charpos it-stack-entry-stop-charpos
                    set-it-stack-entry-stop-charpos!)
      (prev-stop it-stack-entry-prev-stop set-it-stack-entry-prev-stop!)
      (base-level-stop it-stack-entry-base-level-stop
                       set-it-stack-entry-base-level-stop!)
      (face-id it-stack-entry-face-id set-it-stack-entry-face-id!)
      (object it-stack-entry-object set-it-stack-entry-object!)
      (position it-stack-entry-position set-it-stack-entry-position!)
      (current it-stack-entry-current set-it-stack-entry-current!)
      (from-overlay it-stack-entry-from-overlay
                    set-it-stack-entry-from-overlay!)
      (area it-stack-entry-area set-it-stack-entry-area!)
      (method it-stack-entry-method set-it-stack-entry-method!)
      (paragraph-embedding it-stack-entry-paragraph-embedding
                           set-it-stack-entry-paragraph-embedding!)
      (multibyte it-stack-entry-multibyte
                 set-it-stack-entry-multibyte!)
      (string-from-display-prop it-stack-entry-string-from-display-prop
                                set-it-stack-entry-string-from-display-prop!)
      (string-from-prefix-prop it-stack-entry-string-from-prefix-prop
                               set-it-stack-entry-string-from-prefix-prop!)
      (display-ellipsis it-stack-entry-display-ellipsis
                        set-it-stack-entry-display-ellipsis!)
      (avoid-cursor it-stack-entry-avoid-cursor
                    set-it-stack-entry-avoid-cursor!)
      (from-disp-prop it-stack-entry-from-disp-prop
                      set-it-stack-entry-from-disp-prop!)
      (line-wrap it-stack-entry-line-wrap set-it-stack-entry-line-wrap!)
      (voffset it-stack-entry-voffset set-it-stack-entry-voffset!)
      (space-width it-stack-entry-space-width set-it-stack-entry-space-width!)
      (font-height it-stack-entry-font-height
                   set-it-stack-entry-font-height!)
      (slice-x it-stack-entry-slice-x set-it-stack-entry-slice-x!)
      (slice-y it-stack-entry-slice-y set-it-stack-entry-slice-y!)
      (slice-width it-stack-entry-slice-width
                   set-it-stack-entry-slice-width!)
      (slice-height it-stack-entry-slice-height
                    set-it-stack-entry-slice-height!))

    (define (make-it-stack-entry)
      (%make-it-stack-entry #f 0 0 0 0 0 -1 #f 0 0 #f glyph-area-text
                            get-from-buffer 0 #f #f #f #f #f #f
                            truncate 0 #f #f #f #f #f #f))

    ;; `struct it` (`dispextern.h:2430`). The bidi, composition and
    ;; image/xwidget sub-structures are omitted - none is carried here -
    ;; and positions are one-based character positions, since there are
    ;; no byte positions in this tree.
    (define-record-type <it>
      (%make-it
       window w f method
       stop-charpos prev-stop base-level-stop end-charpos
       s string-nchars multibyte tab-line
       header-line string-from-display-prop string-from-prefix-prop from-disp-prop
       ellipsis avoid-cursor dp dpvec
       dpend dpvec-char-len dpvec-face-id saved-face-id
       ctl-chars start current n-overlay-strings
       overlay-strings-charpos overlay-strings string-overlays string
       from-overlay stack sp selective
       what face-id selective-display-ellipsis ctl-arrow
       face-box start-of-box-run end-of-box-run overlay-strings-at-end-processed
       ignore-overlay-strings-at-pos glyph-not-available starts-in-middle-of-char face-before-selective
       constrain-row-ascent-descent line-number-produced align-visually line-wrap
       base-face-id c len char-to-display
       glyphless-method image-id space-width voffset
       tab-width font-height object position
       truncation-pixel-width continuation-pixel-width first-visible-x last-visible-x
       last-visible-y extra-line-spacing extra-line-spacing-above max-extra-line-spacing
       override-ascent override-descent override-boff glyph-row
       area nglyphs pixel-width ascent
       descent max-ascent max-descent phys-ascent
       phys-descent max-phys-ascent max-phys-descent current-x
       wrap-prefix-width continuation-lines-width current-y first-vpos
       vpos hpos lnum lnum-width
       lnum-pixel-width pt-lnum stretch-adjust left-user-fringe-bitmap
       right-user-fringe-bitmap left-user-fringe-face-id right-user-fringe-face-id bidi
       paragraph-embedding min-width-property min-width-start
       slice-x slice-y slice-width slice-height)
      it?
      (window it-window set-it-window!)
      (w it-w set-it-w!)
      (f it-f set-it-f!)
      (method it-method set-it-method!)
      (stop-charpos it-stop-charpos set-it-stop-charpos!)
      (prev-stop it-prev-stop set-it-prev-stop!)
      (base-level-stop it-base-level-stop set-it-base-level-stop!)
      (end-charpos it-end-charpos set-it-end-charpos!)
      (s it-s set-it-s!)
      (string-nchars it-string-nchars set-it-string-nchars!)
      (multibyte it-multibyte set-it-multibyte!)
      (tab-line it-tab-line set-it-tab-line!)
      (header-line it-header-line set-it-header-line!)
      (string-from-display-prop it-string-from-display-prop
                                set-it-string-from-display-prop!)
      (string-from-prefix-prop it-string-from-prefix-prop
                               set-it-string-from-prefix-prop!)
      (from-disp-prop it-from-disp-prop set-it-from-disp-prop!)
      (ellipsis it-ellipsis set-it-ellipsis!)
      (avoid-cursor it-avoid-cursor set-it-avoid-cursor!)
      (dp it-dp set-it-dp!)
      (dpvec it-dpvec set-it-dpvec!)
      (dpend it-dpend set-it-dpend!)
      (dpvec-char-len it-dpvec-char-len set-it-dpvec-char-len!)
      (dpvec-face-id it-dpvec-face-id set-it-dpvec-face-id!)
      (saved-face-id it-saved-face-id set-it-saved-face-id!)
      (ctl-chars it-ctl-chars set-it-ctl-chars!)
      (start it-start set-it-start!)
      (current it-current set-it-current!)
      (n-overlay-strings it-n-overlay-strings
                         set-it-n-overlay-strings!)
      (overlay-strings-charpos it-overlay-strings-charpos
                               set-it-overlay-strings-charpos!)
      (overlay-strings it-overlay-strings set-it-overlay-strings!)
      (string-overlays it-string-overlays set-it-string-overlays!)
      (string it-string set-it-string!)
      (from-overlay it-from-overlay set-it-from-overlay!)
      (stack it-stack set-it-stack!)
      (sp it-sp set-it-sp!)
      (selective it-selective set-it-selective!)
      (what it-what set-it-what!)
      (face-id it-face-id set-it-face-id!)
      (selective-display-ellipsis it-selective-display-ellipsis
                                  set-it-selective-display-ellipsis!)
      (ctl-arrow it-ctl-arrow set-it-ctl-arrow!)
      (face-box it-face-box set-it-face-box!)
      (start-of-box-run it-start-of-box-run set-it-start-of-box-run!)
      (end-of-box-run it-end-of-box-run set-it-end-of-box-run!)
      (overlay-strings-at-end-processed it-overlay-strings-at-end-processed
                                        set-it-overlay-strings-at-end-processed!)
      (ignore-overlay-strings-at-pos it-ignore-overlay-strings-at-pos
                                     set-it-ignore-overlay-strings-at-pos!)
      (glyph-not-available it-glyph-not-available
                           set-it-glyph-not-available!)
      (starts-in-middle-of-char it-starts-in-middle-of-char
                                set-it-starts-in-middle-of-char!)
      (face-before-selective it-face-before-selective
                             set-it-face-before-selective!)
      (constrain-row-ascent-descent it-constrain-row-ascent-descent
                                    set-it-constrain-row-ascent-descent!)
      (line-number-produced it-line-number-produced
                            set-it-line-number-produced!)
      (align-visually it-align-visually set-it-align-visually!)
      (line-wrap it-line-wrap set-it-line-wrap!)
      (base-face-id it-base-face-id set-it-base-face-id!)
      (c it-c set-it-c!)
      (len it-len set-it-len!)
      (char-to-display it-char-to-display set-it-char-to-display!)
      (glyphless-method it-glyphless-method set-it-glyphless-method!)
      (image-id it-image-id set-it-image-id!)
      (space-width it-space-width set-it-space-width!)
      (voffset it-voffset set-it-voffset!)
      (tab-width it-tab-width set-it-tab-width!)
      (font-height it-font-height set-it-font-height!)
      (object it-object set-it-object!)
      (position it-position set-it-position!)
      (truncation-pixel-width it-truncation-pixel-width
                              set-it-truncation-pixel-width!)
      (continuation-pixel-width it-continuation-pixel-width
                                set-it-continuation-pixel-width!)
      (first-visible-x it-first-visible-x set-it-first-visible-x!)
      (last-visible-x it-last-visible-x set-it-last-visible-x!)
      (last-visible-y it-last-visible-y set-it-last-visible-y!)
      (extra-line-spacing it-extra-line-spacing
                          set-it-extra-line-spacing!)
      (extra-line-spacing-above it-extra-line-spacing-above
                                set-it-extra-line-spacing-above!)
      (max-extra-line-spacing it-max-extra-line-spacing
                              set-it-max-extra-line-spacing!)
      (override-ascent it-override-ascent set-it-override-ascent!)
      (override-descent it-override-descent set-it-override-descent!)
      (override-boff it-override-boff set-it-override-boff!)
      (glyph-row it-glyph-row set-it-glyph-row!)
      (area it-area set-it-area!)
      (nglyphs it-nglyphs set-it-nglyphs!)
      (pixel-width it-pixel-width set-it-pixel-width!)
      (ascent it-ascent set-it-ascent!)
      (descent it-descent set-it-descent!)
      (max-ascent it-max-ascent set-it-max-ascent!)
      (max-descent it-max-descent set-it-max-descent!)
      (phys-ascent it-phys-ascent set-it-phys-ascent!)
      (phys-descent it-phys-descent set-it-phys-descent!)
      (max-phys-ascent it-max-phys-ascent set-it-max-phys-ascent!)
      (max-phys-descent it-max-phys-descent set-it-max-phys-descent!)
      (current-x it-current-x set-it-current-x!)
      (wrap-prefix-width it-wrap-prefix-width set-it-wrap-prefix-width!)
      (continuation-lines-width it-continuation-lines-width
                                set-it-continuation-lines-width!)
      (current-y it-current-y set-it-current-y!)
      (first-vpos it-first-vpos set-it-first-vpos!)
      (vpos it-vpos set-it-vpos!)
      (hpos it-hpos set-it-hpos!)
      (lnum it-lnum set-it-lnum!)
      (lnum-width it-lnum-width set-it-lnum-width!)
      (lnum-pixel-width it-lnum-pixel-width set-it-lnum-pixel-width!)
      (pt-lnum it-pt-lnum set-it-pt-lnum!)
      (stretch-adjust it-stretch-adjust set-it-stretch-adjust!)
      (left-user-fringe-bitmap it-left-user-fringe-bitmap
                               set-it-left-user-fringe-bitmap!)
      (right-user-fringe-bitmap it-right-user-fringe-bitmap
                                set-it-right-user-fringe-bitmap!)
      (left-user-fringe-face-id it-left-user-fringe-face-id
                                set-it-left-user-fringe-face-id!)
      (right-user-fringe-face-id it-right-user-fringe-face-id
                                 set-it-right-user-fringe-face-id!)
      (bidi it-bidi set-it-bidi!)
      (paragraph-embedding it-paragraph-embedding
                           set-it-paragraph-embedding!)
      (min-width-property it-min-width-property set-it-min-width-property!)
      (min-width-start it-min-width-start set-it-min-width-start!)
      (slice-x it-slice-x set-it-slice-x!)
      (slice-y it-slice-y set-it-slice-y!)
      (slice-width it-slice-width set-it-slice-width!)
      (slice-height it-slice-height set-it-slice-height!))

    (define (make-it)
      (%make-it
       #f #f #f get-from-buffer
       0 0 0 0
       #f 0 #t #f
       #f #f #f #f
       #f #f #f #f
       0 0 -1 -1
       (make-vector 16 0) (make-display-pos 0 -1 -1 -1) (make-display-pos 0 -1 -1 -1) 0
       0 (make-vector overlay-string-chunk-size #f) (make-vector overlay-string-chunk-size #f) 0
       0 (make-vector it-stack-size #f) 0 0
       it-eob -1 0 #t
       0 0 0 0
       0 0 0 0
       0 0 0 truncate
       -1 0 0 0
       glyphless-display-thin-space -1 #f 0
       8 #f #f 0
       0 0 0 0
       0 0 0 0
       -1 0 0 #f
       glyph-area-text 0 0 0
       0 0 0 0
       0 0 0 0
       0 0 0 0
       0 0 0 0
       0 0 0 0
       0 -1 -1 0
       0 #f 0
       #f #f #f #f))

    (define (copy-it it)
      ;; A value copy of an iterator record, the C's `SAVE_IT`.
      (let ((c (make-it)))
        (set-it-window! c (it-window it))
        (set-it-w! c (it-w it))
        (set-it-f! c (it-f it))
        (set-it-method! c (it-method it))
        (set-it-stop-charpos! c (it-stop-charpos it))
        (set-it-prev-stop! c (it-prev-stop it))
        (set-it-base-level-stop! c (it-base-level-stop it))
        (set-it-end-charpos! c (it-end-charpos it))
        (set-it-s! c (it-s it))
        (set-it-string-nchars! c (it-string-nchars it))
        (set-it-multibyte! c (it-multibyte it))
        (set-it-tab-line! c (it-tab-line it))
        (set-it-header-line! c (it-header-line it))
        (set-it-string-from-display-prop! c (it-string-from-display-prop it))
        (set-it-string-from-prefix-prop! c (it-string-from-prefix-prop it))
        (set-it-from-disp-prop! c (it-from-disp-prop it))
        (set-it-ellipsis! c (it-ellipsis it))
        (set-it-avoid-cursor! c (it-avoid-cursor it))
        (set-it-dp! c (it-dp it))
        (set-it-dpvec! c (it-dpvec it))
        (set-it-dpend! c (it-dpend it))
        (set-it-dpvec-char-len! c (it-dpvec-char-len it))
        (set-it-dpvec-face-id! c (it-dpvec-face-id it))
        (set-it-saved-face-id! c (it-saved-face-id it))
        (set-it-ctl-chars! c (it-ctl-chars it))
        (set-it-start! c (it-start it))
        (set-it-current! c (copy-display-pos (it-current it)))
        (set-it-n-overlay-strings! c (it-n-overlay-strings it))
        (set-it-overlay-strings-charpos! c (it-overlay-strings-charpos it))
        (set-it-overlay-strings! c (it-overlay-strings it))
        (set-it-string-overlays! c (it-string-overlays it))
        (set-it-string! c (it-string it))
        (set-it-from-overlay! c (it-from-overlay it))
        (set-it-stack! c (it-stack it))
        (set-it-sp! c (it-sp it))
        (set-it-selective! c (it-selective it))
        (set-it-what! c (it-what it))
        (set-it-face-id! c (it-face-id it))
        (set-it-selective-display-ellipsis! c (it-selective-display-ellipsis it))
        (set-it-ctl-arrow! c (it-ctl-arrow it))
        (set-it-face-box! c (it-face-box it))
        (set-it-start-of-box-run! c (it-start-of-box-run it))
        (set-it-end-of-box-run! c (it-end-of-box-run it))
        (set-it-overlay-strings-at-end-processed! c (it-overlay-strings-at-end-processed it))
        (set-it-ignore-overlay-strings-at-pos! c (it-ignore-overlay-strings-at-pos it))
        (set-it-glyph-not-available! c (it-glyph-not-available it))
        (set-it-starts-in-middle-of-char! c (it-starts-in-middle-of-char it))
        (set-it-face-before-selective! c (it-face-before-selective it))
        (set-it-constrain-row-ascent-descent! c (it-constrain-row-ascent-descent it))
        (set-it-line-number-produced! c (it-line-number-produced it))
        (set-it-align-visually! c (it-align-visually it))
        (set-it-line-wrap! c (it-line-wrap it))
        (set-it-base-face-id! c (it-base-face-id it))
        (set-it-c! c (it-c it))
        (set-it-len! c (it-len it))
        (set-it-char-to-display! c (it-char-to-display it))
        (set-it-glyphless-method! c (it-glyphless-method it))
        (set-it-image-id! c (it-image-id it))
        (set-it-space-width! c (it-space-width it))
        (set-it-voffset! c (it-voffset it))
        (set-it-tab-width! c (it-tab-width it))
        (set-it-font-height! c (it-font-height it))
        (set-it-object! c (it-object it))
        (set-it-position! c (it-position it))
        (set-it-truncation-pixel-width! c (it-truncation-pixel-width it))
        (set-it-continuation-pixel-width! c (it-continuation-pixel-width it))
        (set-it-first-visible-x! c (it-first-visible-x it))
        (set-it-last-visible-x! c (it-last-visible-x it))
        (set-it-last-visible-y! c (it-last-visible-y it))
        (set-it-extra-line-spacing! c (it-extra-line-spacing it))
        (set-it-extra-line-spacing-above! c (it-extra-line-spacing-above it))
        (set-it-max-extra-line-spacing! c (it-max-extra-line-spacing it))
        (set-it-override-ascent! c (it-override-ascent it))
        (set-it-override-descent! c (it-override-descent it))
        (set-it-override-boff! c (it-override-boff it))
        (set-it-glyph-row! c (it-glyph-row it))
        (set-it-area! c (it-area it))
        (set-it-nglyphs! c (it-nglyphs it))
        (set-it-pixel-width! c (it-pixel-width it))
        (set-it-ascent! c (it-ascent it))
        (set-it-descent! c (it-descent it))
        (set-it-max-ascent! c (it-max-ascent it))
        (set-it-max-descent! c (it-max-descent it))
        (set-it-phys-ascent! c (it-phys-ascent it))
        (set-it-phys-descent! c (it-phys-descent it))
        (set-it-max-phys-ascent! c (it-max-phys-ascent it))
        (set-it-max-phys-descent! c (it-max-phys-descent it))
        (set-it-current-x! c (it-current-x it))
        (set-it-wrap-prefix-width! c (it-wrap-prefix-width it))
        (set-it-continuation-lines-width! c (it-continuation-lines-width it))
        (set-it-current-y! c (it-current-y it))
        (set-it-first-vpos! c (it-first-vpos it))
        (set-it-vpos! c (it-vpos it))
        (set-it-hpos! c (it-hpos it))
        (set-it-lnum! c (it-lnum it))
        (set-it-lnum-width! c (it-lnum-width it))
        (set-it-lnum-pixel-width! c (it-lnum-pixel-width it))
        (set-it-pt-lnum! c (it-pt-lnum it))
        (set-it-stretch-adjust! c (it-stretch-adjust it))
        (set-it-left-user-fringe-bitmap! c (it-left-user-fringe-bitmap it))
        (set-it-right-user-fringe-bitmap! c (it-right-user-fringe-bitmap it))
        (set-it-left-user-fringe-face-id! c (it-left-user-fringe-face-id it))
        (set-it-right-user-fringe-face-id! c (it-right-user-fringe-face-id it))
        (set-it-bidi! c (it-bidi it))
        (set-it-paragraph-embedding! c (it-paragraph-embedding it))
        (set-it-min-width-property! c (it-min-width-property it))
        (set-it-min-width-start! c (it-min-width-start it))
        (set-it-slice-x! c (it-slice-x it))
        (set-it-slice-y! c (it-slice-y it))
        (set-it-slice-width! c (it-slice-width it))
        (set-it-slice-height! c (it-slice-height it))
        c))


    (define (restore-it! dst src)
      ;; GNU Emacs's `RESTORE_IT` (`xdisp.c:848`): copy the snapshot SRC
      ;; over DST in place. `current` is a value (display_pos), copied so
      ;; the live iterator cannot mutate the snapshot's position.
      (let ((c dst) (it src))
        (set-it-current! c (copy-display-pos (it-current it)))
        (set-it-start! c (copy-display-pos (it-start it)))
        (set-it-window! c (it-window it))
        (set-it-w! c (it-w it))
        (set-it-f! c (it-f it))
        (set-it-method! c (it-method it))
        (set-it-stop-charpos! c (it-stop-charpos it))
        (set-it-prev-stop! c (it-prev-stop it))
        (set-it-base-level-stop! c (it-base-level-stop it))
        (set-it-end-charpos! c (it-end-charpos it))
        (set-it-s! c (it-s it))
        (set-it-string-nchars! c (it-string-nchars it))
        (set-it-multibyte! c (it-multibyte it))
        (set-it-tab-line! c (it-tab-line it))
        (set-it-header-line! c (it-header-line it))
        (set-it-string-from-display-prop! c (it-string-from-display-prop it))
        (set-it-string-from-prefix-prop! c (it-string-from-prefix-prop it))
        (set-it-from-disp-prop! c (it-from-disp-prop it))
        (set-it-ellipsis! c (it-ellipsis it))
        (set-it-avoid-cursor! c (it-avoid-cursor it))
        (set-it-dp! c (it-dp it))
        (set-it-dpvec! c (it-dpvec it))
        (set-it-dpend! c (it-dpend it))
        (set-it-dpvec-char-len! c (it-dpvec-char-len it))
        (set-it-dpvec-face-id! c (it-dpvec-face-id it))
        (set-it-saved-face-id! c (it-saved-face-id it))
        (set-it-ctl-chars! c (it-ctl-chars it))
        (set-it-start! c (copy-display-pos (it-start it)))
        (set-it-n-overlay-strings! c (it-n-overlay-strings it))
        (set-it-overlay-strings-charpos! c (it-overlay-strings-charpos it))
        (set-it-overlay-strings! c (it-overlay-strings it))
        (set-it-string-overlays! c (it-string-overlays it))
        (set-it-string! c (it-string it))
        (set-it-from-overlay! c (it-from-overlay it))
        (set-it-stack! c (it-stack it))
        (set-it-sp! c (it-sp it))
        (set-it-selective! c (it-selective it))
        (set-it-what! c (it-what it))
        (set-it-face-id! c (it-face-id it))
        (set-it-selective-display-ellipsis! c (it-selective-display-ellipsis it))
        (set-it-ctl-arrow! c (it-ctl-arrow it))
        (set-it-face-box! c (it-face-box it))
        (set-it-start-of-box-run! c (it-start-of-box-run it))
        (set-it-end-of-box-run! c (it-end-of-box-run it))
        (set-it-overlay-strings-at-end-processed! c (it-overlay-strings-at-end-processed it))
        (set-it-ignore-overlay-strings-at-pos! c (it-ignore-overlay-strings-at-pos it))
        (set-it-glyph-not-available! c (it-glyph-not-available it))
        (set-it-starts-in-middle-of-char! c (it-starts-in-middle-of-char it))
        (set-it-face-before-selective! c (it-face-before-selective it))
        (set-it-constrain-row-ascent-descent! c (it-constrain-row-ascent-descent it))
        (set-it-line-number-produced! c (it-line-number-produced it))
        (set-it-align-visually! c (it-align-visually it))
        (set-it-line-wrap! c (it-line-wrap it))
        (set-it-base-face-id! c (it-base-face-id it))
        (set-it-c! c (it-c it))
        (set-it-len! c (it-len it))
        (set-it-char-to-display! c (it-char-to-display it))
        (set-it-glyphless-method! c (it-glyphless-method it))
        (set-it-image-id! c (it-image-id it))
        (set-it-space-width! c (it-space-width it))
        (set-it-voffset! c (it-voffset it))
        (set-it-tab-width! c (it-tab-width it))
        (set-it-font-height! c (it-font-height it))
        (set-it-object! c (it-object it))
        (set-it-position! c (it-position it))
        (set-it-truncation-pixel-width! c (it-truncation-pixel-width it))
        (set-it-continuation-pixel-width! c (it-continuation-pixel-width it))
        (set-it-first-visible-x! c (it-first-visible-x it))
        (set-it-last-visible-x! c (it-last-visible-x it))
        (set-it-last-visible-y! c (it-last-visible-y it))
        (set-it-extra-line-spacing! c (it-extra-line-spacing it))
        (set-it-extra-line-spacing-above! c (it-extra-line-spacing-above it))
        (set-it-max-extra-line-spacing! c (it-max-extra-line-spacing it))
        (set-it-override-ascent! c (it-override-ascent it))
        (set-it-override-descent! c (it-override-descent it))
        (set-it-override-boff! c (it-override-boff it))
        (set-it-glyph-row! c (it-glyph-row it))
        (set-it-area! c (it-area it))
        (set-it-nglyphs! c (it-nglyphs it))
        (set-it-pixel-width! c (it-pixel-width it))
        (set-it-ascent! c (it-ascent it))
        (set-it-descent! c (it-descent it))
        (set-it-max-ascent! c (it-max-ascent it))
        (set-it-max-descent! c (it-max-descent it))
        (set-it-phys-ascent! c (it-phys-ascent it))
        (set-it-phys-descent! c (it-phys-descent it))
        (set-it-max-phys-ascent! c (it-max-phys-ascent it))
        (set-it-max-phys-descent! c (it-max-phys-descent it))
        (set-it-current-x! c (it-current-x it))
        (set-it-wrap-prefix-width! c (it-wrap-prefix-width it))
        (set-it-continuation-lines-width! c (it-continuation-lines-width it))
        (set-it-current-y! c (it-current-y it))
        (set-it-first-vpos! c (it-first-vpos it))
        (set-it-vpos! c (it-vpos it))
        (set-it-hpos! c (it-hpos it))
        (set-it-lnum! c (it-lnum it))
        (set-it-lnum-width! c (it-lnum-width it))
        (set-it-lnum-pixel-width! c (it-lnum-pixel-width it))
        (set-it-pt-lnum! c (it-pt-lnum it))
        (set-it-stretch-adjust! c (it-stretch-adjust it))
        (set-it-left-user-fringe-bitmap! c (it-left-user-fringe-bitmap it))
        (set-it-right-user-fringe-bitmap! c (it-right-user-fringe-bitmap it))
        (set-it-left-user-fringe-face-id! c (it-left-user-fringe-face-id it))
        (set-it-right-user-fringe-face-id! c (it-right-user-fringe-face-id it))
        (set-it-bidi! c (it-bidi it))
        (set-it-paragraph-embedding! c (it-paragraph-embedding it))
        (set-it-min-width-property! c (it-min-width-property it))
        (set-it-min-width-start! c (it-min-width-start it))
        (set-it-slice-x! c (it-slice-x it))
        (set-it-slice-y! c (it-slice-y it))
        (set-it-slice-width! c (it-slice-width it))
        (set-it-slice-height! c (it-slice-height it))
        dst))
    (define (it-charpos it)
      (display-pos-pos (it-current it)))

    (define (set-it-charpos! it pos)
      (set-display-pos-pos! (it-current it) pos)
      pos)

    (define (it-string-charpos it)
      (display-pos-string-pos (it-current it)))

    (define (set-it-string-charpos! it pos)
      (set-display-pos-string-pos! (it-current it) pos)
      pos)

    (define (it-at-end-of-line? it)
      (and (= (it-what it) it-character)
           (or (= (it-c it) 10)
               (and (= (it-c it) 13) (it-selective it)))))

    (define (it-at-end? it)
      (= (it-what it) it-eob))

    (define (it-face-box? it)
      ;; `it->face_box_p`: whether the current face has a box. The face
      ;; token's attributes are available through `face-attribute` only
      ;; for named faces, so the iterator's face is the realized token;
      ;; `box` is carried through the face's merged attributes by the
      ;; display's face layer. For now the box run flags are false; the
      ;; flags are preserved for `display_line`'s drawing rules.
      (it-face-box it))

    (define (it-push! it . rest)
      ;; GNU Emacs's `push_it` (`xdisp.c:7327`): save the iterator's
      ;; current state on its stack before descending into a string, a
      ;; display property or an overlay string.
      ;;--------------------------------------------------------------
      (let* ((position (if (and (pair? rest) (car rest))
                           (car rest)
                           (it-position it)))
             (sp (it-sp it))
             (p (vector-ref (it-stack it) sp)))
        (unless p
          (set! p (make-it-stack-entry))
          (vector-set! (it-stack it) sp p))
        (set-it-stack-entry-stop-charpos! p (it-stop-charpos it))
        (set-it-stack-entry-prev-stop! p (it-prev-stop it))
        (set-it-stack-entry-base-level-stop! p (it-base-level-stop it))
        (set-it-stack-entry-face-id! p (it-face-id it))
        (set-it-stack-entry-string! p (it-string it))
        (set-it-stack-entry-method! p (it-method it))
        (set-it-stack-entry-from-overlay! p (it-from-overlay it))
        (set-it-stack-entry-position! p position)
        (set-it-stack-entry-current! p (copy-display-pos (it-current it)))
        (set-it-stack-entry-end-charpos! p (it-end-charpos it))
        (set-it-stack-entry-string-nchars! p (it-string-nchars it))
        (set-it-stack-entry-area! p (it-area it))
        (set-it-stack-entry-multibyte! p (it-multibyte it))
        (set-it-stack-entry-avoid-cursor! p (it-avoid-cursor it))
        (set-it-stack-entry-space-width! p (it-space-width it))
        (set-it-stack-entry-font-height! p (it-font-height it))
        (set-it-stack-entry-voffset! p (it-voffset it))
        (set-it-stack-entry-string-from-display-prop!
         p (it-string-from-display-prop it))
        (set-it-stack-entry-string-from-prefix-prop!
         p (it-string-from-prefix-prop it))
        (set-it-stack-entry-display-ellipsis! p #f)
        (set-it-stack-entry-line-wrap! p (it-line-wrap it))
        (set-it-stack-entry-paragraph-embedding!
         p (it-paragraph-embedding it))
        (set-it-stack-entry-from-disp-prop! p (it-from-disp-prop it))
        (set-it-stack-entry-slice-x! p (it-slice-x it))
        (set-it-stack-entry-slice-y! p (it-slice-y it))
        (set-it-stack-entry-slice-width! p (it-slice-width it))
        (set-it-stack-entry-slice-height! p (it-slice-height it))
        (set-it-sp! it (+ sp 1))))

    (define (it-pop! it)
      ;; GNU Emacs's `pop_it` (`xdisp.c:7450`): restore the state saved
      ;; by `it-push!` and return to the object below.
      ;;--------------------------------------------------------------
      (let* ((sp (- (it-sp it) 1))
             (p (vector-ref (it-stack it) sp))
             ;; The C saves and restores the box-run flags around the
             ;; object; the face layer's box state is not carried on the
             ;; iterator yet, so the flags are left as they are.
             (from-display-prop (it-from-disp-prop it)))
        (set-it-sp! it sp)
        (set-it-stop-charpos! it (it-stack-entry-stop-charpos p))
        (set-it-prev-stop! it (it-stack-entry-prev-stop p))
        (set-it-base-level-stop! it (it-stack-entry-base-level-stop p))
        (set-it-face-id! it (it-stack-entry-face-id p))
        (set-it-current! it (copy-display-pos (it-stack-entry-current p)))
        (set-it-position! it (it-stack-entry-position p))
        (set-it-string! it (it-stack-entry-string p))
        (set-it-from-overlay! it (it-stack-entry-from-overlay p))
        (unless (string? (it-string it))
          (set-it-string-charpos! it -1))
        (set-it-method! it (it-stack-entry-method p))
        (cond
         ((= (it-method it) get-from-buffer)
          (set-it-object! it (window-buffer (it-window it))))
         ((= (it-method it) get-from-string)
          (set-it-object! it (it-string it)))
         ((= (it-method it) get-from-display-vector)
          (if (it-s it)
              (set-it-method! it get-from-c-string)
              (if (string? (it-string it))
                  (set-it-method! it get-from-string)
                  (begin
                    (set-it-method! it get-from-buffer)
                    (set-it-object! it (window-buffer (it-window it))))))))
        (set-it-end-charpos! it (it-stack-entry-end-charpos p))
        (set-it-string-nchars! it (it-stack-entry-string-nchars p))
        (set-it-area! it (it-stack-entry-area p))
        (set-it-multibyte! it (it-stack-entry-multibyte p))
        (set-it-avoid-cursor! it (it-stack-entry-avoid-cursor p))
        (set-it-space-width! it (it-stack-entry-space-width p))
        (set-it-font-height! it (it-stack-entry-font-height p))
        (set-it-voffset! it (it-stack-entry-voffset p))
        (set-it-string-from-display-prop!
         it (it-stack-entry-string-from-display-prop p))
        (set-it-string-from-prefix-prop!
         it (it-stack-entry-string-from-prefix-prop p))
        (set-it-line-wrap! it (it-stack-entry-line-wrap p))
        (set-it-paragraph-embedding!
         it (it-stack-entry-paragraph-embedding p))
        (set-it-from-disp-prop! it (it-stack-entry-from-disp-prop p))
        (set-it-slice-x! it (it-stack-entry-slice-x p))
        (set-it-slice-y! it (it-stack-entry-slice-y p))
        (set-it-slice-width! it (it-stack-entry-slice-width p))
        (set-it-slice-height! it (it-stack-entry-slice-height p))
        (set-it-align-visually! it #f)
        (when from-display-prop
          ;; `iterate_out_of_display_property`'s bidi resync is absent
          ;; (no bidi); nothing else to do without reordering.
          #t)
        it))

    (define (reseat-1 it pos set-stop-p)
      ;; GNU Emacs's `reseat_1` (`xdisp.c:8071`): put IT at POS in the
      ;; current buffer without looking up properties.
      ;;--------------------------------------------------------------
      (let ((ed (current-buffer)))
        (set-it-current! it (make-display-pos pos -1 -1 -1))
        (set-it-position! it pos)
        (set-it-end-charpos! it (buffer-zv ed))
        (set-it-dpvec! it #f)
        (set-it-string-charpos! it -1)
        (set-it-string! it #f)
        (set-it-method! it get-from-buffer)
        (set-it-object! it (window-buffer (it-window it)))
        (set-it-area! it glyph-area-text)
        (set-it-multibyte! it #t)
        (set-it-sp! it 0)
        (set-it-string-from-display-prop! it #f)
        (set-it-string-from-prefix-prop! it #f)
        (set-it-from-disp-prop! it #f)
        (set-it-face-before-selective! it #f)
        (when set-stop-p
          (set-it-stop-charpos! it pos)
          (set-it-base-level-stop! it pos))
        (set-it-min-width-property! it #f)
        it))

    (define (underlying-face-id it)
      ;; GNU Emacs's `underlying_face_id` (`xdisp.c:4965`): the face ID
      ;; under IT's current position in a string - the nearest stack
      ;; entry that is iterating buffer text, else IT's base face.
      ;;--------------------------------------------------------------
      (let loop ((i (- (it-sp it) 1))
                 (face-id (it-base-face-id it)))
        (if (< i 0)
            face-id
            (let ((e (vector-ref (it-stack it) i)))
              (loop (- i 1)
                    (if (not (string? (it-stack-entry-string e)))
                        (it-stack-entry-face-id e)
                        face-id))))))

    (define (face-for-overlay-string it overlay)
      ;; GNU Emacs's `face_for_overlay_string` (`xfaces.c:7097`): the
      ;; base face for an overlay string, using the buffer's text
      ;; properties at the iterator position and disregarding the face
      ;; properties of all overlays (as that function does). OVERLAY is
      ;; accepted for shape; the current C does not consult its face.
      ;;--------------------------------------------------------------
      (let* ((display (current-display))
             (ed (current-buffer))
             (pos (it-charpos it))
             (prop (if (<= pos (buffer-z ed))
                       (get-text-property pos 'face ed)
                       #f))
             (attrs (if (not prop)
                        (default-face-attrs)
                        (merge-face-ref prop (default-face-attrs)))))
        (lookup-face display attrs)))

    (define (face-at-string-position it str spos base-face-id)
      ;; GNU Emacs's `face_at_string_position` (`xfaces.c:7169`): merge
      ;; STR's `face` property at SPOS over the base face's attributes.
      ;; The base is the realized face token BASE-FACE-ID; its
      ;; attributes are read from the display face table.
      ;;--------------------------------------------------------------
      (let* ((display (current-display))
             (prop (get-text-property spos 'face str))
             (base-attrs (or (realized-face-attributes display base-face-id)
                             (default-face-attrs))))
        (if (not prop)
            (if (realized-face-attributes display base-face-id)
                base-face-id
                (lookup-face display base-attrs))
            (lookup-face display (merge-face-ref prop base-attrs)))))

    (define (%it-from-overlay it)
      ;; The overlay whose string IT is delivering: the current
      ;; overlay-string slot, or, when nested in a string, the overlay
      ;; found by walking the stack (`handle_face_prop`, `xdisp.c:4818`).
      ;;--------------------------------------------------------------
      (let ((idx (display-pos-overlay-string-index (it-current it))))
        (if (>= idx 0)
            (vector-ref (it-string-overlays it)
                        (modulo idx overlay-string-chunk-size))
            (let loop ((i (- (it-sp it) 1)))
              (if (< i 0)
                  #f
                  (let* ((e (vector-ref (it-stack it) i))
                         (ei (display-pos-overlay-string-index
                              (it-stack-entry-current e))))
                    (cond
                     ((>= ei 0)
                      (vector-ref (it-string-overlays it)
                                  (modulo ei overlay-string-chunk-size)))
                     ((it-stack-entry-from-overlay e)
                      (it-stack-entry-from-overlay e))
                     (else (loop (- i 1))))))))))

    (define (handle-face-prop it)
      ;; GNU Emacs's `handle_face_prop` (`xdisp.c:4910`): recompute the
      ;; face at the iterator's position. Buffer text asks
      ;; `face-at-buffer-position`; string text asks
      ;; `face_at_string_position` over the right base face.
      ;;--------------------------------------------------------------
      (if (string? (it-string it))
          (let* ((display (current-display))
                 (str (it-string it))
                 (spos (it-string-charpos it))
                 (from-overlay (%it-from-overlay it))
                 (base-face-id
                  (cond
                   (from-overlay
                    (face-for-overlay-string it from-overlay))
                   ((and (it-string-from-display-prop it)
                         (not (= (it-area it) glyph-area-text)))
                    (lookup-face
                     display
                     (merge-face-ref 'margin (face-attributes-empty))))
                   (else (underlying-face-id it))))
                 (new-face-id (face-at-string-position
                               it str spos base-face-id)))
            (when (not (eqv? new-face-id (it-face-id it)))
              (set-it-face-id! it new-face-id))
            handled-normally)
          (let ((new-face-id
                 (face-at-buffer-position (current-buffer) (it-charpos it))))
            (when (not (eqv? new-face-id (it-face-id it)))
              (set-it-face-id! it new-face-id))
            handled-normally)))

    (define (handle-fontified-prop it)
      ;; GNU Emacs's `handle_fontified_prop` (`xdisp.c:4666`): text whose
      ;; `fontified` property is nil is fontified before it is laid out.
      ;; A handler that changed the property returns
      ;; `HANDLED_RECOMPUTE_PROPS`; the C also bounds it by the
      ;; `fontification-functions` hook being non-empty.
      ;;--------------------------------------------------------------
      (if (and (not (string? (it-string it)))
               (not (it-s it))
               (pair? (fontification-functions))
               (< (it-charpos it) (buffer-zv (current-buffer)))
               (not (get-text-property (it-charpos it) 'fontified
                                       (current-buffer))))
          (let ((pos (it-charpos it)))
            (run-fontification-functions pos)
            (if (get-text-property pos 'fontified (current-buffer))
                handled-recompute-props
                handled-normally))
          handled-normally))

    (define (emacs-nil? x)
      ;; This tree's two nil objects: #f and the empty list.
      (or (not x) (null? x)))

    (define (it-object-pos it object)
      (if (string? object) (it-string-charpos it) (it-charpos it)))

    (define (set-it-object-pos! it object pos)
      (if (string? object)
          (set-it-string-charpos! it pos)
          (set-it-charpos! it pos)))

    (define (it-frame-window-p it)
      (let ((display (frame-output (it-f it))))
        (and display (window-system-display? display))))

    (define (next-element-from-image it)
      ;; GNU Emacs's `next_element_from_image` (`xdisp.c:9720`): deliver the
      ;; image display element (for this tree, a fringe bitmap's no-image
      ;; marker). Always true.
      (set-it-what! it it-image)
      #t)

    (define (next-element-from-stretch it)
      ;; GNU Emacs's `next_element_from_stretch` (`xdisp.c:9725`).
      (set-it-what! it it-stretch)
      #t)

    (define (display-prop-end it object start)
      ;; GNU Emacs's `display_prop_end` (`xdisp.c:6039`): the position of
      ;; the end of the `display` property starting at START in OBJECT.
      (let ((end (next-single-char-property-change start 'display object)))
        (or end
            (if (string? object) (string-length object)
                (buffer-zv (current-buffer))))))

    (define (display-eval-form form bindings)
      ;; GNU Emacs's `dsafe_eval` (`xdisp.c:3170`) and the `specbind`
      ;; block in `handle_single_display_spec` (`:6160`): evaluate FORM
      ;; with the named bindings, answering Emacs nil (#f) on an error.
      ;;
      ;; **Departure**: Scheme has no `specbind`; the bindings are
      ;; lambda parameters of the evaluated expression, so a direct
      ;; reference to one of them works while a function FORM calls does
      ;; not see them dynamically (DEPARTURES.md, Phase 2j).
      ;;--------------------------------------------------------------
      (guard (e (else #f))
        (cond
         ((or (string? form) (number? form) (char? form) (boolean? form))
          form)
         ((null? form) '())
         (else
          (let* ((params (map car bindings))
                 (args (map cdr bindings))
                 (proc (eval (list 'lambda params form) (current-module))))
            (apply proc args))))))

    (define (display-min-width it charpos object width-spec)
      ;; GNU Emacs's `display_min_width` (`xdisp.c:5773`): "Handle
      ;; 'display' property '(min-width (WIDTH))' at CHARPOS in OBJECT."
      ;; Converts the width still missing from `it->min_width_start` to
      ;; `it->current_x` into a stretch glyph. Widths are in pixels on a
      ;; window-system frame and in columns on a terminal, as the C's
      ;; two branches are.
      ;;--------------------------------------------------------------
      (let ((stringp (string? object)))
        (when (and (not (emacs-nil? (it-min-width-property it)))
                   (not (eq? width-spec (it-min-width-property it))))
          (let ((at-end
                 (if stringp
                     (or (and (= charpos 0)
                              (not (eq? (it-min-width-property it)
                                        (get-display-property
                                         0 'min-width object))))
                         (and (> charpos 0)
                              (eq? (it-min-width-property it)
                                   (get-display-property
                                    (- charpos 1) 'min-width object))))
                     (and (> charpos (buffer-begv (current-buffer)))
                          (eq? (it-min-width-property it)
                               (get-display-property
                                (- charpos 1) 'min-width object))))))
            (when at-end
              (let ((w #f))
                (if (it-frame-window-p it)
                    (let* ((width-spec (car (it-min-width-property it)))
                           (r (it-calc-pixel-width-or-height
                               it width-spec #t -1))
                           (width (- (cadr r)
                                     (- (it-current-x it)
                                        (it-min-width-start it)))))
                      (when (and (car r) (> width 0)
                                 (not (and (= (it-line-wrap it) truncate)
                                           (> (+ (it-current-x it) width)
                                              (it-last-visible-x it)))))
                        (set! w (it-truncate width))))
                    (let* ((width-spec (car (it-min-width-property it)))
                           (r (it-calc-pixel-width-or-height
                               it width-spec #t -1))
                           (col-width (max 1 (frame-char-width (it-f it))))
                           (width (- (cadr r)
                                     (quotient (- (it-current-x it)
                                                  (it-min-width-start it))
                                               col-width))))
                      (when (and (car r) (> width 0)
                                 (not (and (= (it-line-wrap it) truncate)
                                           (> (+ (it-current-x it) width)
                                              (it-last-visible-x it)))))
                        (set! w (it-truncate width)))))
                (when w
                  (set-it-object! it (list 'space ':width w))
                  (produce-stretch-glyph it)
                  (if (= (it-area it) glyph-area-text)
                      (begin
                        (set-it-current-x!
                         it (+ (it-current-x it) (it-pixel-width it)))
                        (when (and (> (it-continuation-lines-width it) 0)
                                   (it-string-from-prefix-prop it))
                          (set-it-wrap-prefix-width! it (it-current-x it))))))
                (set-it-min-width-property! it #f)))))
        ;; "We're at the start of a `min-width' sequence -- record the
        ;; position and the property."
        (when (pair? width-spec)
          (let ((at-start
                 (if stringp
                     (and (= charpos 0)
                          (not (eq? (it-min-width-property it)
                                    (get-display-property
                                     0 'min-width object))))
                     (or (= charpos (buffer-begv (current-buffer)))
                         (and (> charpos (buffer-begv (current-buffer)))
                              (not (eq? width-spec
                                        (get-display-property
                                         (- charpos 1) 'min-width object))))))))
            (when at-start
              (set-it-min-width-property! it width-spec)
              (set-it-min-width-start! it (it-current-x it)))))))

    (define (handle-single-display-spec it spec object overlay start-pos bufpos
                                        display-replaced frame-window enable-eval)
      ;; GNU Emacs's `handle_single_display_spec` (`xdisp.c:6121`): the
      ;; `when`, `height`, `space-width`, `min-width`, `slice`, `raise`,
      ;; fringe, margin, string and `(space ...)` display specs. Value
      ;; is nonzero when SPEC replaces the display of the text it
      ;; covers. ENABLE-EVAL is the C's enable_eval_p.
      ;;--------------------------------------------------------------
      (if (and (pair? spec) (eq? (car spec) 'when)
               (not (pair? (cdr spec))))
          0
          (let* ((when-form
                  (if (and (pair? spec) (eq? (car spec) 'when))
                      (let ((rest (cdr spec)))
                        (set! spec (cddr spec))
                        (car rest))
                      #t))
                 (form
                  (cond
                   ((emacs-nil? when-form) when-form)
                   ((eq? when-form #t) when-form)
                   (enable-eval
                    (display-eval-form
                     when-form
                     (list (cons 'object (if (emacs-nil? object)
                                             (current-buffer)
                                             object))
                           (cons 'position start-pos)
                           (cons 'buffer-position bufpos))))
                   (else #f))))
            (if (emacs-nil? form)
                0
                (cond
                 ((and (pair? spec) (eq? (car spec) 'height)
                       (pair? (cdr spec)))
                  (when (and it (it-frame-window-p it))
                    (let ((font-height (cadr spec)))
                      (set-it-font-height!
                       it (and (not (emacs-nil? font-height)) font-height))
                      (if (not (emacs-nil? font-height))
                          (let* ((display (current-display))
                                 (face-id (it-face-id it))
                                 (new-height -1))
                            (cond
                             ((and (pair? font-height)
                                   (memq (car font-height) '(+ -))
                                   (pair? (cdr font-height))
                                   (integer? (cadr font-height))
                                   (exact? (cadr font-height))
                                   (>= (cadr font-height) 0))
                              (let ((steps (cadr font-height)))
                                (when (eq? (car font-height) '+)
                                  (set! steps (- steps)))
                                (set-it-face-id!
                                 it (smaller-face display face-id steps))))
                             ((and (procedure? font-height) enable-eval)
                              (let ((height
                                     (guard (e (else #f))
                                       (font-height
                                        (face-absolute-height
                                         display face-id)))))
                                (when (number? height)
                                  (set! new-height
                                        (it-truncate height)))))
                             ((number? font-height)
                              (let* ((default-token
                                      (lookup-face display
                                                   (default-face-attrs)))
                                     (default-height
                                      (face-absolute-height
                                       display default-token)))
                                (set! new-height
                                      (it-truncate
                                       (* font-height default-height)))))
                             (enable-eval
                              (let ((value
                                     (display-eval-form
                                      font-height
                                      (list
                                       (cons 'height
                                             (face-absolute-height
                                              display face-id))))))
                                (when (number? value)
                                  (set! new-height
                                        (it-truncate value))))))
                            (when (> new-height 0)
                              (set-it-face-id!
                               it (face-with-height display
                                                    (it-face-id it)
                                                    new-height)))))))
                  0)
                 ((and (pair? spec) (eq? (car spec) 'space-width)
                       (pair? (cdr spec)))
                  (when (and it (it-frame-window-p it))
                    (let ((value (cadr spec)))
                      (when (and (number? value) (> value 0))
                        (set-it-space-width! it value))))
                  0)
                 ((and (pair? spec) (eq? (car spec) 'min-width)
                       (pair? (cdr spec))
                       (pair? (cadr spec)))
                  (when it
                    (let ((pos (if (string? object)
                                   (it-string-charpos it)
                                   bufpos)))
                      (display-min-width it pos object (cadr spec))))
                  0)
                 ((and (pair? spec) (eq? (car spec) 'slice))
                  (when (and it (it-frame-window-p it))
                    (let ((tem (cdr spec)))
                      (when (pair? tem)
                        (set-it-slice-x! it (car tem))
                        (set! tem (cdr tem))
                        (when (pair? tem)
                          (set-it-slice-y! it (car tem))
                          (set! tem (cdr tem))
                          (when (pair? tem)
                            (set-it-slice-width! it (car tem))
                            (set! tem (cdr tem))
                            (when (pair? tem)
                              (set-it-slice-height! it (car tem))))))))
                  0)
                 ((and (pair? spec) (eq? (car spec) 'raise)
                       (pair? (cdr spec)))
                  (when (and it (it-frame-window-p it))
                    (let ((value (cadr spec)))
                      (when (number? value)
                        (let* ((display (current-display))
                               (attrs (or (realized-face-attributes
                                           display (it-face-id it))
                                          (default-face-attrs)))
                               (m (face-metrics display attrs))
                               (total (+ (car m) (cdr m)))
                               (h (if (> total 0)
                                      total
                                      (frame-char-height (it-f it)))))
                          (set-it-voffset!
                           it (- (it-truncate (* value h))))))))
                  0)
                 ((and it (it-string-from-display-prop it)) 0)
       (else
        (let* ((start start-pos)
               (end (and it
                         (if overlay
                             (let* ((ed (current-buffer))
                                    (begv (buffer-begv ed))
                                    (zv (buffer-zv ed))
                                    (oe (overlay-end overlay)))
                               (min (max begv oe) zv))
                             (display-prop-end it object start)))))
          ;; "Characters having this form of property are not displayed,
          ;; so we have to find the end of the property." Advance the
          ;; saved current position so `push_it` records the end.
          (when it
            (set-it-object-pos! it object end)
            (set-it-stop-charpos! it end))
          (cond
           ;; `(left-fringe BITMAP [FACE])' / `(right-fringe ...)'.
           ((and (pair? spec)
                 (memq (car spec) '(left-fringe right-fringe))
                 (pair? (cdr spec)))
            (let* ((value (cadr spec))
                   (bitmap (if (symbol? value)
                               (lookup-fringe-bitmap value)
                               0)))
              (if (or (not frame-window)
                      ;; A non-window-system frame draws no fringe: the
                      ;; text is skipped, position stays at the
                      ;; property's end. With no IT (the spec-only probe
                      ;; `handle_display_spec` is called with) C only
                      ;; examines SPEC and returns 1.
                      (not it)
                      (not (integer? bitmap))
                      (zero? bitmap))
                  1
                  (begin
                    (it-push! it end)
                    (let* ((display (current-display))
                           (default-token
                            (lookup-face display (default-face-attrs)))
                           (face-name (and (pair? (cddr spec))
                                           (caddr spec))))
                      (set-it-area! it glyph-area-text)
                      (set-it-what! it it-image)
                      (set-it-image-id! it -1)
                      (set-it-position! it start)
                      (set-it-object! it object)
                      (set-it-method! it get-from-image)
                      (set-it-from-overlay! it #f)
                      (set-it-face-id! it default-token)
                      (set-it-from-disp-prop! it #t)
                      ;; "Say that we haven't consumed the characters
                      ;; with `display` property yet."
                      (set-it-object-pos! it object start)
                      (if (eq? (car spec) 'left-fringe)
                          (begin
                            (set-it-left-user-fringe-bitmap! it bitmap)
                            (set-it-left-user-fringe-face-id! it face-name))
                          (begin
                            (set-it-right-user-fringe-bitmap! it bitmap)
                            (set-it-right-user-fringe-face-id! it face-name)))
                      1)))))
           (else
            ;; Prepare to handle `((margin left-margin) ...)',
            ;; `((margin right-margin) ...)' and plain strings.
            (let* ((location-side #f)
                   (location-unbound #t)
                   (value #f))
              (if (and (pair? spec) (pair? (car spec)))
                  (let* ((tem (car spec))
                         (side (and (pair? (cdr tem)) (cadr tem))))
                    (if (and (eq? (car tem) 'margin)
                             (or (not side)
                                 (memq side '(left-margin right-margin))))
                        (begin
                          (set! location-unbound #f)
                          (set! location-side side)
                          (set! value (and (pair? (cdr spec)) (cadr spec)))))))
              (if location-unbound
                  (set! value spec))
              (let ((valid-p (or (string? value)
                                 (and (pair? value)
                                      (eq? (car value) 'space)))))
                (if (and valid-p (zero? display-replaced))
                    (if (not it)
                        ;; "Callers need to know whether the display spec
                        ;; is any kind of `(space ...)' spec that is
                        ;; about to affect text-area display."
                        (if (and (pair? value)
                                 (eq? (car value) 'space)
                                 (not location-side))
                            2
                            1)
                        (begin
                          (it-push! it end)
                          (set-it-from-overlay! it (or overlay #f))
                          (set-it-from-disp-prop! it #t)
                          (if (not location-side)
                              (set-it-area! it glyph-area-text)
                              (begin
                                (set-it-area!
                                 it (if (eq? location-side 'right-margin)
                                        glyph-area-right-margin
                                        glyph-area-left-margin))
                                (let* ((display (current-display))
                                       (margin-token
                                        (lookup-face display
                                                     (merge-face-ref
                                                      'margin
                                                      (face-attributes-empty)))))
                                  (set-it-face-id! it margin-token))))
                          (if (string? value)
                              (begin
                                (set-it-string! it value)
                                (set-it-multibyte! it #t)
                                (set-display-pos-overlay-string-index!
                                 (it-current it) -1)
                                (set-it-string-charpos! it 0)
                                (set-it-end-charpos! it (string-length value))
                                (set-it-string-nchars! it (string-length value))
                                (set-it-method! it get-from-string)
                                (set-it-stop-charpos! it 0)
                                (set-it-prev-stop! it 0)
                                (set-it-base-level-stop! it 0)
                                (set-it-string-from-display-prop! it #t)
                                ;; When a display property replaces buffer
                                ;; text, current.pos is reset to the start
                                ;; until pop_it restores the end position.
                                (if (not (string? object))
                                    (set-it-charpos! it start))
                                (if (string? object)
                                    (set-it-string-charpos! it 0))
                                1)
                              (if (and (pair? value)
                                       (eq? (car value) 'space))
                                  (begin
                                    (set-it-method! it get-from-stretch)
                                    (set-it-object! it value)
                                    (set-it-object-pos! it object start)
                                    (set-it-position! it start)
                                    (if (= (it-area it) glyph-area-text) 2 1))
                                  (begin
                                    (set-it-object-pos! it object start)
                                    0)))))
                    (begin
                      (when it
                        (set-it-object-pos! it object start))
                      0)))))))))))))

    (define (handle-display-spec it spec object overlay start-pos bufpos
                                 display-replaced frame-window)
      ;; GNU Emacs's `handle_display_spec` (`xdisp.c:5980`): a single
      ;; spec, a list of specs, or a vector of them, with the C's
      ;; `(disable-eval PROP)` wrapper.
      ;;--------------------------------------------------------------
      (let ((enable-eval #t)
            (replacing 0))
        (when (and (pair? spec) (eq? (car spec) 'disable-eval))
          (set! enable-eval #f)
          (set! spec (if (pair? (cdr spec)) (cadr spec) #f)))
        (cond
         ((and (pair? spec)
               (not (memq (car spec)
                          '(image xwidget space when slice space-width height
                            raise left-fringe right-fringe min-width)))
               (not (and (pair? (car spec))
                         (eq? (car (car spec)) 'margin)))
               (not (emacs-nil? (car spec))))
          (let loop ((rest spec))
            (when (pair? rest)
              (let ((rv (handle-single-display-spec
                         it (car rest) object overlay start-pos bufpos
                         replacing frame-window enable-eval)))
                (when (not (zero? rv))
                  (set! replacing rv)
                  (if (or (not it) (string? object))
                      #f
                      (loop (cdr rest))))))))
         ((vector? spec)
          (let loop ((i 0))
            (when (< i (vector-length spec))
              (let ((rv (handle-single-display-spec
                         it (vector-ref spec i) object overlay start-pos
                         bufpos replacing frame-window enable-eval)))
                (when (not (zero? rv))
                  (set! replacing rv)
                  (if (or (not it) (string? object))
                      #f
                      (loop (+ i 1))))))))
         (else
          (set! replacing
                (handle-single-display-spec
                 it spec object overlay start-pos bufpos
                 replacing frame-window enable-eval))))
        replacing))

    (define (handle-display-prop it)
      ;; GNU Emacs's `handle_display_prop` (`xdisp.c:5910`): set up IT
      ;; from the `display` property at its current position.
      ;;--------------------------------------------------------------
      (let* ((window (it-window it))
             (is-string (string? (it-string it)))
             (object (if is-string (it-string it) (window-buffer window)))
             (bufpos (it-charpos it))
             (start-pos (if is-string (it-string-charpos it) bufpos))
             (lookup-object (if is-string object window))
             (result (get-char-property-and-overlay
                      start-pos 'display lookup-object))
             (propval (car result))
             (overlay (cdr result)))
        ;; Reset the iterator values set from display property values.
        (set-it-slice-x! it #f)
        (set-it-slice-y! it #f)
        (set-it-slice-width! it #f)
        (set-it-slice-height! it #f)
        (set-it-space-width! it #f)
        (set-it-font-height! it #f)
        (set-it-voffset! it 0)
        (if (not (it-string-from-display-prop it))
            (set-it-area! it glyph-area-text))
        ;; Handle min-width ends.
        (when (and (not (emacs-nil? (it-min-width-property it)))
                   (emacs-nil? (%find-display-property propval 'min-width)))
          (let* ((pos (if is-string start-pos bufpos))
                 (start (if is-string 0 (buffer-begv (current-buffer)))))
            (when (or (> pos start)
                      (and is-string (= (it-sp it) 0)))
              (display-min-width it pos object #f))))
        (if (emacs-nil? propval)
            handled-normally
            (let ((replaced (handle-display-spec
                             it propval object overlay start-pos bufpos
                             0 (it-frame-window-p it))))
              (if (not (zero? replaced))
                  handled-return
                  handled-normally)))))

    (define (skip-invisible pos next-boundary to window)
      ;; GNU Emacs's `skip_invisible` (`indent.c:217`): "Skip over
      ;; invisible text starting at POS. ... Return the position of the
      ;; first visible character, or TO." Answers `(values POS
      ;; NEXT-BOUNDARY)`, where NEXT-BOUNDARY is the next position a
      ;; re-check is needed.
      ;;--------------------------------------------------------------
      (let* ((ed (current-buffer))
             (overlay-limit (let ((o (next-overlay-change pos))) (or o to)))
             (proplimit (next-property-change pos ed to))
             (proplimit (if (and proplimit (< overlay-limit proplimit))
                            overlay-limit
                            proplimit)))
        (if (or (> proplimit (+ pos 100)) (>= proplimit to))
            (set! next-boundary proplimit)
            (begin
              (set! proplimit (min (+ pos 100) to))
              (when (< overlay-limit proplimit)
                (set! proplimit overlay-limit))
              (set! next-boundary
                    (let ((e (next-single-property-change
                              pos 'invisible ed proplimit)))
                      (if e e proplimit)))))
        (let* ((prop (get-char-property pos 'invisible window))
               (inv-p (text-prop-means-invisible prop ed)))
          ;; "When counting columns (window == nil), don't skip over
          ;; ellipsis text."
          ;; `skip_invisible` returns *next_boundary_p when the text is
          ;; invisible, else POS; NEXT-BOUNDARY is always the out value.
          (if (if window (not (zero? inv-p)) (= inv-p 1))
              (values next-boundary next-boundary)
              (values pos next-boundary)))))

    (define (handle-invisible-prop it)
      ;; GNU Emacs's `handle_invisible_prop` (`xdisp.c:5206`), the
      ;; non-bidi subset including the overlay-string branches.
      ;;--------------------------------------------------------------
      (let* ((window (it-window it))
             (ed (current-buffer))
             (is-string (string? (it-string it)))
             (curpos (if is-string (it-string-charpos it) (it-charpos it)))
             (str (it-string it))
             (endpos (if is-string (string-length str) (buffer-zv ed)))
             (lookup (if is-string #f
                         (get-char-property-and-overlay
                          curpos 'invisible window)))
             (prop (if is-string
                       (get-text-property curpos 'invisible str)
                       (car lookup)))
             (overlay (if is-string #f (cdr lookup)))
             (invis (text-prop-means-invisible prop ed)))
        (if (or (zero? invis) (>= curpos (it-end-charpos it)))
            handled-normally
            (let ((display-ellipsis-p (= invis 2)))
              (if is-string
                  (let ((limit endpos))
                    (let loop ((end-charpos curpos) (endpos endpos) (invis invis))
                      (let* ((next (next-single-property-change
                                    end-charpos 'invisible str limit))
                             (next (if next next limit))
                             (endpos2 next)
                             (prop2 (if (< endpos2 limit)
                                        (get-text-property endpos2 'invisible str)
                                        #f))
                             (invis2 (if (< endpos2 limit)
                                         (text-prop-means-invisible prop2 ed)
                                         0)))
                        (when (= invis2 2)
                          (set! display-ellipsis-p #t))
                        (if (and (not (zero? invis2)) (< endpos2 limit))
                            (loop endpos2 endpos2 invis2)
                            (begin
                              (when display-ellipsis-p
                                (set-it-ellipsis! it #t))
                              (if (< endpos2 limit)
                                  (begin
                                    (set-it-string-charpos! it endpos2)
                                    handled-recompute-props)
                                  (if (and (>= (display-pos-overlay-string-index
                                                (it-current it)) 0)
                                           (not display-ellipsis-p))
                                      (begin
                                        (next-overlay-string it)
                                        handled-overlay-string-consumed)
                                      (begin
                                        (set-it-string-charpos! it limit)
                                        handled-recompute-props))))))))
                  ;; Buffer branch.
                  (let ((newpos
                         (let loop ((tem curpos) (invis invis))
                           (let-values (((newpos next-stop)
                                         (skip-invisible tem #f (buffer-zv ed)
                                                         window)))
                             (let ((invis2
                                    (if (or (= newpos tem)
                                            (>= newpos (buffer-zv ed)))
                                        0
                                        (text-prop-means-invisible
                                         (get-char-property newpos 'invisible window)
                                         ed))))
                               (when (= invis2 2)
                                 (set! display-ellipsis-p #t))
                               (if (not (zero? invis2))
                                   (loop next-stop invis2)
                                   newpos))))))
                    (set-it-charpos! it newpos)
                    (when (and display-ellipsis-p
                               (not (string? (it-object it))))
                      ;; Glyphs of the ellipsis get the last invisible
                      ;; position as their charpos (`xdisp.c:5601`).
                      (set-it-position! it (- newpos 1)))
                    (if (and (not overlay)
                             (get-overlay-strings it (it-stop-charpos it)))
                        (begin
                          (when (> (it-sp it) 0)
                            (let ((p (vector-ref (it-stack it)
                                                 (- (it-sp it) 1))))
                              (set-it-stack-entry-display-ellipsis!
                               p display-ellipsis-p)
                              (set-it-stack-entry-stop-charpos!
                               p (display-pos-pos
                                  (it-stack-entry-current p)))))
                          handled-recompute-props)
                        (if display-ellipsis-p
                            (begin
                              (set-it-ellipsis! it #t)
                              handled-return)
                            handled-recompute-props))))))))

    (define (setup-for-ellipsis it len)
      ;; GNU Emacs's `setup_for_ellipsis` (`xdisp.c:5653`): "Make
      ;; iterator IT return `...' next. Replaces LEN characters from
      ;; buffer." There is no display table here, so the default dots
      ;; vector is always used.
      ;;--------------------------------------------------------------
      (let ((default-invis-vector (vector 46 46 46)))
        (set-it-dpvec! it default-invis-vector)
        (set-it-dpend! it 3)
        (set-it-dpvec-char-len! it len)
        (set-display-pos-dpvec-index! (it-current it) 0)
        (set-it-dpvec-face-id! it -1)
        (when (>= (it-saved-face-id it) 0)
          (set-it-face-id! it (it-saved-face-id it)))
        (when (= (it-method it) get-from-buffer)
          (set-it-ignore-overlay-strings-at-pos! it #f))
        (set-it-method! it get-from-display-vector)
        (set-it-ellipsis! it #t)))

    (define (compare-overlay-entries e1 e2)
      ;; GNU Emacs's `compare_overlay_entries` (`xdisp.c:7044`): a
      ;; strcmp-like comparison of `(OVERLAY STRING PRIORITY AFTER-P)`
      ;; entries. After-strings from different overlays come first,
      ;; sorted by decreasing priority; before-strings sorted by
      ;; increasing priority; an overlay's own before-string precedes
      ;; its after-string.
      ;;--------------------------------------------------------------
      (let ((o1 (car e1)) (o2 (car e2))
            (p1 (caddr e1)) (p2 (caddr e2))
            (a1 (cadddr e1)) (a2 (cadddr e2)))
        (cond
         ((not (eq? a1 a2))
          (if (eq? o1 o2)
              (if a1 1 -1)
              (if a1 -1 1)))
         ((not (= p1 p2))
          (if a1
              (if (< p2 p1) -1 1)
              (if (< p1 p2) -1 1)))
         (else 0))))

    (define (load-overlay-strings it charpos)
      ;; GNU Emacs's `load_overlay_strings` (`xdisp.c:7104`): fill
      ;; IT's overlay-string chunk from IT's buffer position (or
      ;; CHARPOS when positive), recording the total count and where
      ;; it was computed.
      ;;--------------------------------------------------------------
      (let* ((here (current-buffer))
             (pos (if (or (not charpos) (<= charpos 0))
                      (it-charpos it)
                      charpos))
             (entries
              (let loop ((ovs (overlays-in (- pos 1) (+ pos 1)))
                         (acc '()))
                (if (null? ovs)
                    (reverse acc)
                    (let* ((ov (car ovs))
                           (start (overlay-start ov))
                           (end (overlay-end ov))
                           (w (overlay-get ov 'window))
                           (skip (and (window-type? w)
                                      (not (eq? w (it-window it)))))
                           (invis (if skip 0
                                      (text-prop-means-invisible
                                       (overlay-get ov 'invisible) here))))
                      (if (or skip
                              (and (not (= end pos)) (not (= start pos))))
                          (loop (cdr ovs) acc)
                          (let* ((pri (let ((pr (overlay-get ov 'priority)))
                                        (if (integer? pr) pr 0)))
                                 (before (and (or (= start pos)
                                                  (and (= end pos)
                                                       (not (= invis 0))))
                                              (overlay-get ov 'before-string)))
                                 (after (and (or (= end pos)
                                                 (and (= start pos)
                                                      (not (= invis 0))))
                                             (overlay-get ov 'after-string)))
                                 (acc (if (and (string? after)
                                               (> (string-length after) 0))
                                          (cons (list ov after pri #t) acc)
                                          acc))
                                 (acc (if (and (string? before)
                                               (> (string-length before) 0))
                                          (cons (list ov before pri #f) acc)
                                          acc)))
                            (loop (cdr ovs) acc)))))))
             (sorted (if (> (length entries) 1)
                         (sort entries
                               (lambda (a b)
                                 (< (compare-overlay-entries a b) 0)))
                         entries))
             (n (length sorted))
             (j (display-pos-overlay-string-index (it-current it))))
        (set-it-n-overlay-strings! it n)
        (set-it-overlay-strings-charpos! it pos)
        (let ((strs (it-overlay-strings it))
              (ovs (it-string-overlays it)))
          (let loop ((i 0) (tail sorted))
            (when (and (< i overlay-string-chunk-size) (pair? tail))
              (let ((e (car tail)))
                (vector-set! strs i (cadr e))
                (vector-set! ovs i (car e)))
              (loop (+ i 1) (cdr tail)))))))

    (define (get-overlay-strings-1 it charpos compute-stop-p)
      ;; GNU Emacs's `get_overlay_strings_1` (`xdisp.c:7229`): load the
      ;; first overlay-string chunk at CHARPOS, push the buffer state
      ;; and set IT up to deliver from the first overlay string.
      ;; Answers true when at least one overlay string was found.
      ;;--------------------------------------------------------------
      (set-display-pos-overlay-string-index! (it-current it) 0)
      (load-overlay-strings it charpos)
      (if (> (it-n-overlay-strings it) 0)
          (begin
            (when compute-stop-p (compute-stop-pos it))
            (if (not (and (string? (it-string it))
                          (= (string-length (it-string it)) 0)))
                (it-push! it #f))
            (set-it-string-charpos! it 0)
            (set-it-string! it (vector-ref (it-overlay-strings it) 0))
            (set-it-from-overlay! it #f)
            (set-it-stop-charpos! it 0)
            (set-it-end-charpos!
             it (string-length (it-string it)))
            (set-it-prev-stop! it 0)
            (set-it-base-level-stop! it 0)
            (set-it-multibyte! it #t)
            (set-it-method! it get-from-string)
            (set-it-from-disp-prop! it #f)
            #t)
          (begin
            (set-display-pos-overlay-string-index! (it-current it) -1)
            #f)))

    (define (get-overlay-strings it charpos)
      ;; GNU Emacs's `get_overlay_strings` (`xdisp.c:7309`).
      ;;--------------------------------------------------------------
      (set-it-string! it #f)
      (set-it-method! it get-from-buffer)
      (get-overlay-strings-1 it charpos #t)
      (string? (it-string it)))

    (define (handle-overlay-change it)
      ;; GNU Emacs's `handle_overlay_change` (`xdisp.c:6918`).
      ;;--------------------------------------------------------------
      (if (and (not (string? (it-string it)))
               (get-overlay-strings it 0))
          handled-recompute-props
          handled-normally))

    (define (next-overlay-string it)
      ;; GNU Emacs's `next_overlay_string` (`xdisp.c:6935`): advance
      ;; IT to the next overlay string, or restore the state saved
      ;; before the first one when they are exhausted.
      ;;--------------------------------------------------------------
      (let ((index (+ (display-pos-overlay-string-index (it-current it)) 1)))
        (set-display-pos-overlay-string-index! (it-current it) index)
        (if (= index (it-n-overlay-strings it))
            (begin
              (when (> (it-sp it) 0)
                (let ((p (vector-ref (it-stack it) (- (it-sp it) 1))))
                  (set-it-ellipsis!
                   it (it-stack-entry-display-ellipsis p))))
              (it-pop! it)
              (set-display-pos-overlay-string-index! (it-current it) -1)
              (set-it-n-overlay-strings! it 0)
              (when (and (> (it-sp it) 0)
                         (string? (it-string it))
                         (= (string-length (it-string it)) 0))
                (it-pop! it))
              (when (= (it-overlay-strings-charpos it) (it-charpos it))
                (set-it-ignore-overlay-strings-at-pos! it #t))
              (when (and (not (string? (it-string it)))
                         (>= (it-charpos it) (it-end-charpos it))
                         (>= (it-overlay-strings-charpos it)
                             (it-end-charpos it)))
                (set-it-overlay-strings-at-end-processed! it #t))
              (set-it-overlay-strings-charpos! it -1))
            (let ((i (modulo index overlay-string-chunk-size)))
              (when (and (> index 0) (= i 0))
                (load-overlay-strings it (it-overlay-strings-charpos it)))
              (let ((str (vector-ref (it-overlay-strings it) i)))
                (set-it-string! it str)
                (set-it-multibyte! it #t)
                (set-it-string-charpos! it 0)
                (set-it-method! it get-from-string)
                (set-it-stop-charpos! it 0)
                (set-it-end-charpos! it (string-length str))
                (set-it-prev-stop! it 0)
                (set-it-base-level-stop! it 0)))))
      it)

    (define (compute-stop-pos it)
      ;; GNU Emacs's `compute_stop_pos` (`xdisp.c:4329`): "Compute
      ;; IT->stop_charpos from text property and overlay change
      ;; information for IT's current position." No compositions are
      ;; carried, and the 100-character scan limit of
      ;; `TEXT_PROP_DISTANCE_LIMIT` applies to the buffer branch.
      ;;--------------------------------------------------------------
      (if (string? (it-string it))
          (let* ((str (it-string it))
                 (spos (it-string-charpos it))
                 (end (it-end-charpos it))
                 (slen (string-length str))
                 (limit (min end slen))
                 (prop-stop
                  (lambda (prop)
                    (let ((p (next-single-property-change
                              spos prop str limit)))
                      (if p p limit))))
                 (candidates
                  (list (next-property-change spos str limit)
                        (prop-stop 'fontified)
                        (prop-stop 'face)
                        (prop-stop 'invisible)
                        (prop-stop 'display)))
                 (stop
                  (let loop ((cs candidates) (best #f))
                    (if (not (pair? cs))
                        (if best best end)
                        (let ((p (car cs)))
                          (if (and p (< p limit))
                              (loop (cdr cs)
                                    (if (or (not best) (< p best)) p best))
                              (loop (cdr cs) best)))))))
            (set-it-stop-charpos! it (max spos stop))
            (it-stop-charpos it))
          (let* ((ed (current-buffer))
                 (charpos (it-charpos it))
                 (end (min (it-end-charpos it) (buffer-zv ed)))
                 (limit (min end (+ charpos text-prop-distance-limit)))
                 (overlay (let ((p (next-overlay-change charpos)))
                            (if (and p (> p charpos) (< p end)) p end)))
                 (prop-stop
                  (lambda (prop)
                    (let ((p (next-single-property-change
                              charpos prop ed limit)))
                      (if p p limit))))
                 (stop (min end overlay
                            (prop-stop 'fontified)
                            (prop-stop 'face)
                            (prop-stop 'invisible)
                            (prop-stop 'display)))
                 ;; The tree resolves the mouse face in the row's faces
                 ;; (`face-at-buffer-position`) rather than Emacs's
                 ;; post-pass `show_mouse_face`, so the run's edges are
                 ;; stops too - the same rule `face-change-limit` uses.
                 (stop
                  (if (and mouse-highlight
                           %mouse-face-window
                           (eq? (*drawing-window*) %mouse-face-window))
                      (cond ((and (> %mouse-face-beg charpos)
                                  (< %mouse-face-beg stop))
                             %mouse-face-beg)
                            ((and (>= charpos %mouse-face-beg)
                                  (< charpos %mouse-face-end)
                                  (> %mouse-face-end charpos)
                                  (< %mouse-face-end stop))
                             %mouse-face-end)
                            (else stop))
                      stop)))
            (set-it-stop-charpos! it stop) stop)))

    (define (handle-stop it)
      ;; GNU Emacs's `handle_stop` (`xdisp.c:4189`): "Called when IT
      ;; reaches IT->stop_charpos. Handle text property and overlay
      ;; changes. Set IT->stop_charpos to the next position where to
      ;; stop."
      ;;--------------------------------------------------------------
      (set-it-dpvec! it #f)
      (set-display-pos-dpvec-index! (it-current it) -1)
      (let ((handle-overlay-change-p
             (not (it-ignore-overlay-strings-at-pos it))))
        (set-it-ellipsis! it #f)
        (when (it-selective-display-ellipsis it)
          (set-it-saved-face-id! it (it-face-id it)))
        (let loop ()
          (let ((handled handled-normally))
            ;; The C for-loop breaks as soon as a handler answers
            ;; RECOMPUTE or RETURN; OVERLAY_STRING_CONSUMED continues to
            ;; the next handler.
            (set! handled (handle-fontified-prop it))
            (unless (or (= handled handled-recompute-props)
                        (= handled handled-return))
              (set! handled (handle-face-prop it)))
            (unless (or (= handled handled-recompute-props)
                        (= handled handled-return))
              (set! handled (handle-display-prop it)))
            (unless (or (= handled handled-recompute-props)
                        (= handled handled-return))
              (set! handled (handle-invisible-prop it)))
            (when (= handled handled-overlay-string-consumed)
              (set! handle-overlay-change-p #f))
            (cond
             ((= handled handled-return)
              ;; "We still want to show before and after strings from
              ;; overlays even if the actual buffer text is replaced."
              ;; A true value of `get-overlay-strings-1` pushes the stack
              ;; and sets IT to the overlay string.
              (let ((no-overlays?
                     (or (not handle-overlay-change-p)
                         (> (it-sp it) 1)
                         (and (< (display-pos-overlay-string-index
                                  (it-current it)) 0)
                              (not (get-overlay-strings-1 it 0 #f))))))
                (if no-overlays?
                    (begin
                      (when (it-ellipsis it)
                        (setup-for-ellipsis it 0))
                      (when (and (string? (it-string it))
                                 (= (string-length (it-string it)) 0))
                        (it-pop! it))
                      handled)
                    (begin
                      (if (and (string? (it-string it))
                               (= (string-length (it-string it)) 0))
                          (it-pop! it)
                          (begin
                            (set-it-string-from-display-prop! it #f)
                            (set-it-from-disp-prop! it #f)
                            (set! handle-overlay-change-p #f)))
                      (if (it-ellipsis it)
                          (begin
                            (setup-for-ellipsis it 0)
                            handled)
                          (loop))))))
             (else
              ;; "Don't check for overlay strings below when set to
              ;; deliver characters from a display vector."
              (unless (= handled handled-recompute-props)
                (when (= (it-method it) get-from-display-vector)
                  (set! handle-overlay-change-p #f))
                (when handle-overlay-change-p
                  (set! handled (handle-overlay-change it))))
              (if (it-ellipsis it)
                  (begin
                    (setup-for-ellipsis it 0)
                    handled)
                  (if (= handled handled-recompute-props)
                      (loop)
                      (begin
                        (when (= handled handled-normally)
                          (compute-stop-pos it))
                        handled))))))))
        it)

    (define (reseat it pos force-p)
      ;; GNU Emacs's `reseat` (`xdisp.c:7997`): "Change IT's current
      ;; position to POS in current_buffer. If FORCE_P, always check for
      ;; text properties at the new position. Otherwise, text
      ;; properties are only looked up if POS >= IT->stop_charpos."
      ;;--------------------------------------------------------------
      (let ((original-pos (it-charpos it)))
        (reseat-1 it pos #f)
        (when (or force-p
                  (> pos (it-stop-charpos it))
                  (< pos original-pos))
          (handle-stop it)
          (set-it-prev-stop! it 0)
          (set-it-base-level-stop! it 0))
        it))

    (define (next-element-from-display-vector it)
      ;; GNU Emacs's `next_element_from_display_vector` (`xdisp.c:9353`).
      ;; The display table is not carried, so a display vector only
      ;; arises from the control-character translation built by
      ;; `get-next-display-element`; the entries are character codes and
      ;; `dpvec-face-id` is the face for the whole vector.
      ;;--------------------------------------------------------------
      (set-it-face-id! it (it-saved-face-id it))
      (let* ((dpvec (it-dpvec it))
             (index (display-pos-dpvec-index (it-current it)))
             (len (it-dpend it)))
        (if (and dpvec (>= index 0) (< index len))
            (begin
              (set-it-c! it (vector-ref dpvec index))
              (set-it-len! it 1)
              (when (>= (it-dpvec-face-id it) 0)
                (set-it-face-id! it (it-dpvec-face-id it)))
              (set-it-what! it it-character)
              #t)
            (begin
              (set-it-c! it 32)
              (set-it-len! it 1)
              (set-it-what! it it-character)
              #t))))

    (define (next-element-from-buffer it)
      ;; GNU Emacs's `next_element_from_buffer` (`xdisp.c:9833`). No
      ;; bidi, composition or selective display is carried; overlay
      ;; strings are read by the overlay handler tranche that follows.
      ;;--------------------------------------------------------------
      (let ((charpos (it-charpos it)))
        (cond
         ((>= charpos (it-stop-charpos it))
          (if (>= charpos (it-end-charpos it))
              (let ((overlay-strings-follow-p
                     (if (it-overlay-strings-at-end-processed it)
                         #f
                         (begin
                           (set-it-overlay-strings-at-end-processed! it #t)
                           (get-overlay-strings it 0)))))
                (if overlay-strings-follow-p
                    (get-next-display-element it)
                    (begin
                      (set-it-what! it it-eob)
                      (set-it-position! it (display-pos-pos (it-current it)))
                      #f)))
              (begin
                (handle-stop it)
                (set-it-ignore-overlay-strings-at-pos! it #f)
                (get-next-display-element it))))
         (else
          (set-it-ignore-overlay-strings-at-pos! it #f)
          (let* ((ed (current-buffer))
                 (ch (fetch-char ed charpos))
                 (c (if ch (char->integer ch) 0)))
            (set-it-what! it it-character)
            (set-it-object! it (window-buffer (it-window it)))
            (set-it-position! it charpos)
            (set-it-c! it c)
            (set-it-len! it 1)
            #t)))))

    (define (next-element-from-string it)
      ;; GNU Emacs's `next_element_from_string` (`xdisp.c:9477`) for the
      ;; parts not involving composition or bidi.
      ;;--------------------------------------------------------------
      (let* ((str (it-string it))
             (spos (it-string-charpos it))
             (overlay-index
              (display-pos-overlay-string-index (it-current it))))
        (if (< spos (it-end-charpos it))
            (if (>= spos (it-stop-charpos it))
                (begin
                  (handle-stop it)
                  (get-next-display-element it))
                (let ((position spos))
                  (cond
                   ((>= overlay-index 0)
                    (if (>= spos (string-length str))
                        (begin
                          (set-it-what! it it-eob)
                          #f)
                        (begin
                          (set-it-what! it it-character)
                          (set-it-object! it str)
                          (set-it-position! it position)
                          (set-it-c! it (char->integer (string-ref str spos)))
                          (set-it-len! it 1)
                          #t)))
                   ((>= spos (it-string-nchars it))
                    (set-it-what! it it-character)
                    (set-it-object! it str)
                    (set-it-position! it -1)
                    (set-it-c! it 32)
                    (set-it-len! it 1)
                    #t)
                   (else
                    (if (and (>= spos 0) (< spos (string-length str)))
                        (set-it-c! it (char->integer (string-ref str spos)))
                        (set-it-c! it 32))
                    (set-it-len! it 1)
                    (set-it-what! it it-character)
                    (set-it-object! it str)
                    (set-it-position! it position)
                    #t))))
            (begin
              (set-it-what! it it-eob)
              #f))))

    (define (it-control-char-displayed-specially? it c)
      ;; The control branch of `get_next_display_element`
      ;; (`xdisp.c:8440`): tabs and newlines are not translated in the
      ;; text area unless a mode line or `avoid_cursor_p` asks for it.
      ;;--------------------------------------------------------------
      (and (or (< c 32) (= c 127))
           (or (not (= (it-area it) glyph-area-text))
               (and (it-glyph-row it)
                    (or (glyph-row-mode-line? (it-glyph-row it))
                        (it-avoid-cursor it)))
               (and (not (= c 9)) (not (= c 10))))))

    (define (it-make-control-vector it c)
      ;; The `ctrl_chars` vector of `get_next_display_element`: either
      ;; caret notation (`^C`) when `ctl-arrow_p` is true, or the escape
      ;; glyph and a three-digit octal code (`\001`).
      ;;--------------------------------------------------------------
      (let ((vec (it-ctl-chars it)))
        (cond
         ((it-ctl-arrow it)
          (vector-set! vec 0 94)               ; ^
          (vector-set! vec 1 (logxor c 64))
          2)
         (else
          (let* ((oct (number->string c 8))
                 (oct (string-append
                       (make-string (max 0 (- 3 (string-length oct))) #\0)
                       oct)))
            (vector-set! vec 0 92)             ; \
            (vector-set! vec 1 (char->integer (string-ref oct 0)))
            (vector-set! vec 2 (char->integer (string-ref oct 1)))
            (vector-set! vec 3 (char->integer (string-ref oct 2)))
            4)))))

    (define (get-next-display-element it)
      ;; GNU Emacs's `get_next_display_element` (`xdisp.c:8440`): load
      ;; IT with the next display element. The display table, glyphless
      ;; characters, non-ASCII space/hyphen and composition arms are not
      ;; carried; the control-character translation and display vectors
      ;; are.
      ;;--------------------------------------------------------------
      (let loop ()
        (let ((success-p
               (cond
                ((= (it-method it) get-from-buffer)
                 (next-element-from-buffer it))
                ((= (it-method it) get-from-string)
                 (next-element-from-string it))
                ((= (it-method it) get-from-display-vector)
                 (next-element-from-display-vector it))
                ((= (it-method it) get-from-image)
                 (next-element-from-image it))
                ((= (it-method it) get-from-stretch)
                 (next-element-from-stretch it))
                ((= (it-method it) get-from-c-string)
                 ;; C strings are a display-layer input this tree's
                 ;; mode line does not use; the method is carried for
                 ;; the stack's restore rules only.
                 (begin (set-it-what! it it-eob) #f))
                (else #f))))
          ;; If we are at the end of a string with something on the
          ;; stack, pop and continue with the previous object.
          (if (and (not success-p) (> (it-sp it) 0))
              (begin
                (set-iterator-to-next it #f)
                (loop))
              (begin
                (if (= (it-what it) it-character)
                    (if (and success-p (not (it-dpvec it)))
                        (let ((c (it-c it)))
                          (if (it-control-char-displayed-specially? it c)
                              (let ((len (it-make-control-vector it c)))
                                (set-it-dpvec-char-len! it (it-len it))
                                (set-it-dpvec! it (it-ctl-chars it))
                                (set-it-dpend! it len)
                                (set-display-pos-dpvec-index!
                                 (it-current it) 0)
                                (set-it-dpvec-face-id! it (it-face-id it))
                                (set-it-saved-face-id! it (it-face-id it))
                                (set-it-method! it get-from-display-vector)
                                (set-it-ellipsis! it #f)
                                (loop))
                              (begin
                                (set-it-char-to-display! it c)
                                success-p)))
                        (begin
                          (set-it-char-to-display! it (it-c it))
                          success-p))
                    success-p))))))

    (define (back-to-previous-line-start it)
      ;; GNU Emacs's `back_to_previous_line_start` (`xdisp.c:7573`):
      ;; put IT at the start of the previous text line.
      ;;--------------------------------------------------------------
      (let ((cp (- (it-charpos it) 1)))
        (let-values (((pos _found)
                      (find-newline (current-buffer) cp -1 #f)))
          (set-it-charpos! it pos))))

    (define (back-to-previous-visible-line-start it)
      ;; GNU Emacs's `back_to_previous_visible_line_start`
      ;; (`xdisp.c:7811`): move IT to the previous visible line start,
      ;; skipping invisible text and lines whose newline is replaced by
      ;; a display property. It does not change IT's current_x and hpos.
      ;; Composition and selective-display indentation are not carried.
      ;;--------------------------------------------------------------
      (let ((window (it-window it))
            (ed (current-buffer)))
        (let loop ()
          (when (> (it-charpos it) (buffer-begv ed))
            (back-to-previous-line-start it)
            (cond
             ((<= (it-charpos it) (buffer-begv ed))
              #t)
             ((not (= (text-prop-means-invisible
                       (get-char-property (- (it-charpos it) 1)
                                          'invisible window)
                       ed)
                      0))
              (loop))
             ((<= (it-charpos it) (buffer-begv ed))
              #t)
             (else
              (let* ((original (copy-it it))
                     (it2 (copy-it it))
                     (pos (- (it-charpos it) 1)))
                ;; Composition is not carried.
                (set-it-charpos! it2 pos)
                (set-it-sp! it2 0)
                (set-it-string-from-display-prop! it2 #f)
                (set-it-from-disp-prop! it2 #f)
                (if (= (handle-display-prop it2) handled-return)
                    (let* ((result
                            (get-char-property-and-overlay
                             pos 'display (current-buffer)))
                           (val (car result))
                           (overlay (cdr result))
                           (beg
                            (if (and (not (emacs-nil? val)) overlay)
                                (overlay-start overlay)
                                (if (not (emacs-nil? val))
                                    (let ((b (previous-single-property-change
                                              (+ pos 1) 'display ed
                                              (buffer-begv ed))))
                                      (if b b (buffer-begv ed)))
                                    #f))))
                      (restore-it! it original)
                      (if beg
                          (begin
                            (set-it-charpos! it
                                             (max beg (buffer-begv ed)))
                            (loop))
                          #t))
                    (begin
                      (restore-it! it original)
                      #t)))))))
        (set-it-continuation-lines-width! it 0)))

    (define (reseat-at-previous-visible-line-start it)
      ;; GNU Emacs's `reseat_at_previous_visible_line_start`
      ;; (`xdisp.c:7899`).
      ;;--------------------------------------------------------------
      (back-to-previous-visible-line-start it)
      (reseat it (display-pos-pos (it-current it)) #t))

    (define (reseat-at-next-visible-line-start it on-newline-p)
      ;; GNU Emacs's `reseat_at_next_visible_line_start`
      ;; (`xdisp.c:7916`), without selective display or invisible text
      ;; (the invisible handler tranche is next). Moves to the start of
      ;; the next line; when ON-NEWLINE-P, leaves the iterator on the
      ;; newline that ends the current line.
      ;;--------------------------------------------------------------
      (let ((newline-found-p #f))
        (if (and (= (it-what it) it-character)
                 (= (it-c it) 10)
                 (= (it-position it) (it-charpos it)))
            (begin
              (set-iterator-to-next it #f)
              (set-it-c! it 0)
              (set! newline-found-p #t))
            (let loop ((n 0))
              (cond
               (newline-found-p #t)
               ((>= n 500) #t)
               (else
                (if (not (get-next-display-element it))
                    #t
                    (begin
                      (set! newline-found-p
                        (and (= (it-what it) it-character)
                             (= (it-c it) 10)))
                      (set-iterator-to-next it #f)
                      (loop (+ n 1))))))))
        (if (and on-newline-p newline-found-p)
            (if (string? (it-string it))
                (when (> (it-string-charpos it) 0)
                  (set-it-string-charpos!
                   it (- (it-string-charpos it) 1)))
                (when (> (it-charpos it) (buffer-begv (current-buffer)))
                  (set-it-charpos! it (- (it-charpos it) 1))
                  (reseat it (it-charpos it) #f)))
            #t)
        it))

    (define (set-iterator-to-next it reseat-p)
      ;; GNU Emacs's `set_iterator_to_next` (`xdisp.c:8899`): "Move IT to
      ;; the next display element." The buffer, string and display
      ;; vector arms are carried; strings on the stack pop at their end.
      ;;--------------------------------------------------------------
      (cond
       ((= (it-method it) get-from-buffer)
        (cond
         ((and (it-at-end-of-line? it) reseat-p)
          (reseat-at-next-visible-line-start it #f))
         (else
          (set-it-charpos! it (+ (it-charpos it) 1)))))
       ((= (it-method it) get-from-string)
        (let ((str (it-string it))
              (overlay-index (display-pos-overlay-string-index (it-current it))))
          (if (>= overlay-index 0)
              (if (>= (it-string-charpos it) (string-length str))
                  (begin
                    (display-min-width it (it-string-charpos it) str #f)
                    (set-it-ellipsis! it #f)
                    (next-overlay-string it)
                    (when (it-ellipsis it)
                      (setup-for-ellipsis it 0)))
                  (set-it-string-charpos!
                   it (+ (it-string-charpos it) 1)))
              (if (>= (it-string-charpos it) (it-end-charpos it))
                  (when (and (= (it-string-charpos it) (string-length str))
                             (> (it-sp it) 0))
                    (display-min-width it (it-string-charpos it) str #f)
                    (it-pop! it)
                    (when (= (it-method it) get-from-string)
                      (set-iterator-to-next it reseat-p)))
                  (set-it-string-charpos!
                   it (+ (it-string-charpos it) 1))))))
       ((= (it-method it) get-from-display-vector)
        (let ((index (+ (display-pos-dpvec-index (it-current it)) 1)))
          (set-display-pos-dpvec-index! (it-current it) index)
          (set-it-face-id! it (it-saved-face-id it))
          (when (>= index (it-dpend it))
            (let ((recheck-faces (it-ellipsis it)))
              (cond
               ((it-s it) (set-it-method! it get-from-c-string))
               ((string? (it-string it)) (set-it-method! it get-from-string))
               (else
                (set-it-method! it get-from-buffer)
                (set-it-object! it (window-buffer (it-window it)))))
              (set-it-dpvec! it #f)
              (set-display-pos-dpvec-index! (it-current it) -1)
              (cond
               ((< (it-dpvec-char-len it) 0)
                (reseat-at-next-visible-line-start it #t))
               ((> (it-dpvec-char-len it) 0)
                (set-it-len! it (it-dpvec-char-len it))
                (set-iterator-to-next it reseat-p)))
              (when recheck-faces
                (if (= (it-method it) get-from-string)
                    (set-it-stop-charpos! it (it-string-charpos it))
                    (set-it-stop-charpos! it (it-charpos it))))))))
       ((or (= (it-method it) get-from-image)
            (= (it-method it) get-from-stretch)
            (= (it-method it) get-from-xwidget))
        (it-pop! it)
        (when (= (it-method it) get-from-string)
          (set-iterator-to-next it reseat-p)))
       (else #t))
      it)

    (define (hscrolling-current-line? window)
      ;; GNU Emacs's `hscrolling_current_line_p` (`xdisp.c:3074`):
      ;; whether WINDOW auto-hscrolls only the line showing point.
      ;;--------------------------------------------------------------
      (and (not (%window-suspend-auto-hscroll? window))
           (eq? (buffer-auto-hscroll-mode (window-buffer window))
                'current-line)))

    (define (init-iterator it window charpos row base-face-id)
      ;; GNU Emacs's `init_iterator` (`xdisp.c:3253`): "Initialize IT for
      ;; displaying the text of window W in window W's frame." CHARPOS
      ;; is #f for "no buffer position" (the C's negative); ROW is the
      ;; desired glyph row or #f; BASE-FACE-ID is `'default` for
      ;; `DEFAULT_FACE_ID` or a realized face token. Bidi, composition,
      ;; display tables, images and the frame's `no_special_glyphs`
      ;; slot are not carried.
      ;;--------------------------------------------------------------
      (let* ((ed (window-buffer window))
             (frame (window-frame window))
             (display (current-display))
             (default-base? (or (eq? base-face-id 'default)
                                (eq? base-face-id #f)))
             (base-token (if default-base?
                             (lookup-face display (default-face-attrs))
                             base-face-id))
             (ptw (buffer-local-value ed 'truncate-partial-width-windows
                                      (*truncate-partial-width-windows*)))
             (line-wrap
              (if (and default-base?
                       (= (%window-hscroll window) 0)
                       (or (window-full-width? window)
                           (not ptw)
                           (and (exact-integer? ptw)
                                (<= ptw (window-width window))))
                       (not (buffer-truncate-lines ed)))
                  (if (buffer-word-wrap ed) word-wrap window-wrap)
                  truncate))
             (display-width (frame-char-width frame))
             (first-visible-x
              (if default-base?
                  (if (hscrolling-current-line? window)
                      (if (> (%window-min-hscroll window) 0)
                          (* (%window-min-hscroll window) display-width)
                          0)
                      (* (window-hscroll-limited window frame) display-width))
                  0))
             (body-width (window-box-width window))
             (last-visible-x
              (if default-base?
                  (+ first-visible-x body-width)
                  (window-pixel-width window)))
             (trunc-width
              (if (= line-wrap truncate)
                  (max 1 (face-text-width display (default-face-attrs) "$"))
                  0))
             (cont-width
              (if (not (= line-wrap truncate))
                  (max 1 (face-text-width display (default-face-attrs) "\\"))
                  0))
             (last-visible-x
              (if (and default-base?
                       (= (window-right-fringe-width window) 0))
                  (- last-visible-x
                     (if (= line-wrap truncate) trunc-width cont-width))
                  last-visible-x))
             (tab-line-p (and default-base?
                              (window-wants-tab-line window)))
             (tab-height-px (* (if tab-line-p 1 0)
                               (frame-char-height frame)))
             (last-visible-y
              (+ tab-height-px
                 (if default-base?
                     (window-box-height window)
                     (window-pixel-height window)))))
        (set-it-window! it window)
        (set-it-w! it window)
        (set-it-f! it frame)
        (set-it-method! it get-from-buffer)
        (set-it-stop-charpos! it 0)
        (set-it-prev-stop! it 0)
        (set-it-base-level-stop! it 0)
        (set-it-end-charpos! it 0)
        (set-it-s! it #f)
        (set-it-string-nchars! it 0)
        (set-it-multibyte! it #t)
        (set-it-tab-line! it tab-line-p)
        (set-it-header-line! it #f)
        (set-it-string-from-display-prop! it #f)
        (set-it-string-from-prefix-prop! it #f)
        (set-it-from-disp-prop! it #f)
        (set-it-ellipsis! it #f)
        (set-it-avoid-cursor! it #f)
        (set-it-dp! it #f)
        (set-it-dpvec! it #f)
        (set-it-dpend! it 0)
        (set-it-dpvec-char-len! it 0)
        (set-it-dpvec-face-id! it -1)
        (set-it-saved-face-id! it -1)
        (set-it-start! it (make-display-pos 0 -1 -1 -1))
        (set-it-current! it (make-display-pos 0 -1 -1 -1))
        (set-it-n-overlay-strings! it 0)
        (set-it-overlay-strings-charpos! it 0)
        (set-it-overlay-strings! it (make-vector overlay-string-chunk-size #f))
        (set-it-string-overlays! it (make-vector overlay-string-chunk-size #f))
        (set-it-string! it #f)
        (set-it-from-overlay! it #f)
        (set-it-sp! it 0)
        (set-it-selective! it 0)
        (set-it-what! it it-character)
        (set-it-face-id! it -1)
        (let ((sde (buffer-local-value ed 'selective-display-ellipses #t)))
          (set-it-selective-display-ellipsis!
           it (not (emacs-nil? sde))))
        (set-it-ctl-arrow! it #t)
        (set-it-face-box! it #f)
        (set-it-start-of-box-run! it #f)
        (set-it-end-of-box-run! it #f)
        (set-it-overlay-strings-at-end-processed! it #f)
        (set-it-ignore-overlay-strings-at-pos! it #f)
        (set-it-glyph-not-available! it #f)
        (set-it-starts-in-middle-of-char! it #f)
        (set-it-face-before-selective! it #f)
        (set-it-constrain-row-ascent-descent! it #f)
        (set-it-line-number-produced! it #f)
        (set-it-align-visually! it #f)
        (set-it-line-wrap! it line-wrap)
        (set-it-base-face-id! it base-token)
        (set-it-c! it 0)
        (set-it-len! it 0)
        (set-it-char-to-display! it 0)
        (set-it-glyphless-method! it glyphless-display-thin-space)
        (set-it-image-id! it -1)
        (set-it-space-width! it #f)
        (set-it-voffset! it 0)
        (set-it-tab-width! it (buffer-tab-width ed))
        (set-it-font-height! it #f)
        (set-it-object! it #f)
        (set-it-position! it 0)
        (set-it-truncation-pixel-width! it trunc-width)
        (set-it-continuation-pixel-width! it cont-width)
        (set-it-first-visible-x! it first-visible-x)
        (set-it-last-visible-x! it last-visible-x)
        (set-it-last-visible-y! it last-visible-y)
        (set-it-extra-line-spacing! it 0)
        (set-it-extra-line-spacing-above! it 0)
        (set-it-max-extra-line-spacing! it 0)
        (set-it-override-ascent! it -1)
        (set-it-override-descent! it 0)
        (set-it-override-boff! it 0)
        (set-it-glyph-row! it row)
        (set-it-area! it glyph-area-text)
        (set-it-nglyphs! it 0)
        (set-it-pixel-width! it 0)
        (set-it-ascent! it 0)
        (set-it-descent! it 0)
        (set-it-max-ascent! it 0)
        (set-it-max-descent! it 0)
        (set-it-phys-ascent! it 0)
        (set-it-phys-descent! it 0)
        (set-it-max-phys-ascent! it 0)
        (set-it-max-phys-descent! it 0)
        (set-it-current-x! it 0)
        (set-it-wrap-prefix-width! it 0)
        (set-it-continuation-lines-width! it 0)
        (set-it-current-y! it tab-height-px)
        (set-it-first-vpos! it 0)
        (set-it-vpos! it 0)
        (set-it-hpos! it 0)
        (set-it-lnum! it 0)
        (set-it-lnum-width! it 0)
        (set-it-lnum-pixel-width! it 0)
        (set-it-pt-lnum! it 0)
        (set-it-stretch-adjust! it 0)
        (set-it-left-user-fringe-bitmap! it 0)
        (set-it-right-user-fringe-bitmap! it 0)
        (set-it-left-user-fringe-face-id! it -1)
        (set-it-right-user-fringe-face-id! it -1)
        (set-it-bidi! it #f)
        (set-it-paragraph-embedding! it 0)
        (set-it-min-width-property! it #f)
        (set-it-min-width-start! it 0)
        (set-it-slice-x! it #f)
        (set-it-slice-y! it #f)
        (set-it-slice-width! it #f)
        (set-it-slice-height! it #f)
        (set-it-face-id! it base-token)
        (when charpos
          (set-it-stop-charpos! it charpos)
          (set-it-end-charpos! it (buffer-zv ed))
          (set-it-object! it ed)
          (set-it-current! it (make-display-pos charpos -1 -1 -1))
          (set-it-position! it charpos)
          (set-it-face-id! it base-token)
          (set-it-start! it (copy-display-pos (it-current it)))
          (reseat it (it-charpos it) #t))
        it))

    (define (take-vertical-position-into-account it)
      ;; GNU Emacs's `take_vertical_position_into_account`
      ;; (`xdisp.c:32486`): "Change IT->ascent and IT->height according to
      ;; the setting of IT->voffset."
      ;;--------------------------------------------------------------
      (let ((voffset (it-voffset it)))
        (when (not (= voffset 0))
          (if (< voffset 0)
              (set-it-ascent! it (- (it-ascent it) voffset))
              (set-it-descent! it (+ (it-descent it) voffset)))))
      it)

    (define (append-glyph it)
      ;; GNU Emacs's `append_glyph` (`xdisp.c:32302`, the GUI form) and
      ;; the terminal form (`term.c:1544`): add one or more glyphs to
      ;; IT's glyph row in its current area.
      ;;--------------------------------------------------------------
      (let* ((row (it-glyph-row it))
             (area (it-area it))
             (vec (glyph-row-glyphs row area))
             (used (glyph-row-used row area)))
        (when (>= used (vector-length vec))
          (set! vec (%glyph-vector-ensure! vec (+ used 1)))
          (set-glyph-row-glyphs! row vec area))
        (let* ((g (or (vector-ref vec used)
                      (let ((ng (make-glyph (it-char-to-display it)
                                            (it-face-id it) 0
                                            glyph-type-char
                                            (it-multibyte it) 0)))
                        (vector-set! vec used ng)
                        ng))))
          (set-glyph-charpos! g (it-position it))
          (set-glyph-object! g (it-object it))
          (set-glyph-frame! g (it-f it))
          (let ((pw (it-pixel-width it)))
            (if (> pw 0)
                (begin
                  (set-glyph-pixel-width! g pw)
                  (set-glyph-padding! g #f))
                (begin
                  (set-glyph-pixel-width! g 1)
                  (set-glyph-padding! g #t))))
          (set-glyph-ascent! g (it-ascent it))
          (set-glyph-descent! g (it-descent it))
          (set-glyph-voffset! g (it-voffset it))
          (set-glyph-type! g glyph-type-char)
          (set-glyph-avoid-cursor! g (it-avoid-cursor it))
          (set-glyph-multibyte! g (it-multibyte it))
          (set-glyph-left-box-line! g (it-start-of-box-run it))
          (set-glyph-right-box-line! g (it-end-of-box-run it))
          (set-glyph-overlaps-vertically!
           g (or (> (it-phys-ascent it) (it-ascent it))
                 (> (it-phys-descent it) (it-descent it))))
          (set-glyph-not-available! g (it-glyph-not-available it))
          (set-glyph-face-id! g (it-face-id it))
          (set-glyph-char! g (it-char-to-display it))
          (set-glyph-row-used! row (+ used 1) area))
        it))

    (define (it-truncate x)
      ;; C truncation toward zero for a real number. The iterator's enum
      ;; constant `truncate` shadows Scheme's `truncate` in this library.
      (inexact->exact (if (>= x 0) (floor x) (ceiling x))))

    (define (it-plist-get plist key)
      (let loop ((rest plist))
        (cond ((not (and (pair? rest) (pair? (cdr rest)))) #f)
              ((eq? (car rest) key) (cadr rest))
              (else (loop (cddr rest))))))

    (define (it-calc-pixel-width-or-height it prop width-p align-to)
      ;; GNU Emacs's `calc_pixel_width_or_height` (`xdisp.c:30476`), the
      ;; subset the stretch display specs need. Answers `(OK PIXELS
      ;; ALIGN-TO)`. Units in mm/cm and images/xwidgets are not carried;
      ;; window-element align targets are relative to the text area,
      ;; which is the coordinate `it-current-x` is in.
      ;;--------------------------------------------------------------
      (define (ok px al) (list #t px al))
      (define (no) (list #f 0 align-to))
      (cond
       ((not prop) (ok 0 align-to))
       ((symbol? prop)
        (let ((name (symbol->string prop)))
          (cond
           ((and (= (string-length name) 2)
                 (member name '("in" "mm" "cm")))
            (no))
           ((eq? prop 'height)
            (if (not (it-frame-window-p it))
                (ok 1 align-to)
                (let* ((display (current-display))
                       (attrs (or (realized-face-attributes
                                   display (it-face-id it))
                                  (default-face-attrs)))
                       (m (face-metrics display attrs)))
                  (ok (+ (car m) (cdr m)) align-to))))
           ((eq? prop 'width)
            (if (not (it-frame-window-p it))
                (ok 1 align-to)
                (let* ((display (current-display))
                       (attrs (or (realized-face-attributes
                                   display (it-face-id it))
                                  (default-face-attrs))))
                  (ok (max 1 (face-text-width display attrs " "))
                      align-to))))
           ((eq? prop 'text)
            (ok (if width-p
                    (window-box-width (it-window it))
                    (window-box-height (it-window it)))
                align-to))
           ((and align-to (< align-to 0)
                 (memq prop '(left right center left-fringe right-fringe
                                   left-margin right-margin scroll-bar)))
            (let* ((window (it-window it))
                   (w (window-box-width window))
                   (target (cond ((eq? prop 'left) 0)
                                 ((eq? prop 'right) w)
                                 ((eq? prop 'center) (quotient w 2))
                                 ((memq prop '(left-fringe left-margin
                                             scroll-bar)) 0)
                                 (else w))))
              (ok 0 target)))
           ((memq prop '(left-fringe right-fringe left-margin right-margin
                         scroll-bar))
            (let ((window (it-window it))
                  (cw (frame-char-width (it-f it))))
              (cond
               ((eq? prop 'left-fringe)
                (ok (window-left-fringe-width window) align-to))
               ((eq? prop 'right-fringe)
                (ok (window-right-fringe-width window) align-to))
               ((eq? prop 'left-margin)
                (ok (* cw (%window-left-margin-cols window)) align-to))
               ((eq? prop 'right-margin)
                (ok (* cw (%window-right-margin-cols window)) align-to))
               (else (ok (window-scroll-bar-width window) align-to)))))
           (else (no)))))
       ((number? prop)
        (let* ((base (if width-p
                         (frame-char-width (it-f it))
                         (frame-char-height (it-f it))))
               (px (* prop base)))
          (ok px align-to)))
       ((pair? prop)
        (let ((head (car prop)) (tail (cdr prop)))
          (cond
           ((and (symbol? head) (memq head '(+ -)))
            (let loop ((rest tail) (acc 0) (first #t))
              (if (not (pair? rest))
                  (ok (if (eq? head '-) (- acc) acc) align-to)
                  (let ((r (it-calc-pixel-width-or-height
                            it (car rest) width-p align-to)))
                    (if (not (car r))
                        (no)
                        (loop (cdr rest)
                              (if first
                                  (* (if (eq? head '-) -1 1) (cadr r))
                                  (+ acc (cadr r)))
                              #f))))))
           ((number? head)
            (if (not (pair? tail))
                (ok head align-to)
                (let ((r (it-calc-pixel-width-or-height
                          it tail width-p align-to)))
                  (if (car r)
                      (ok (* head (cadr r)) (caddr r))
                      (no)))))
           (else (no)))))
       (else (no))))

    (define (append-stretch-glyph it object width height ascent)
      ;; GNU Emacs's `append_stretch_glyph` (`xdisp.c:32780`), the L2R
      ;; text-area cases.
      ;;--------------------------------------------------------------
      (let* ((row (it-glyph-row it))
             (area (it-area it))
             (vec (glyph-row-glyphs row area))
             (used (glyph-row-used row area)))
        (when (>= used (vector-length vec))
          (set! vec (%glyph-vector-ensure! vec (+ used 1)))
          (set-glyph-row-glyphs! row vec area))
        (let ((g (or (vector-ref vec used)
                     (let ((ng (make-glyph 32 (it-face-id it) width
                                          glyph-type-stretch #f 0)))
                       (vector-set! vec used ng)
                       ng))))
          (set-glyph-charpos! g (it-position it))
          (set-glyph-object! g object)
          (set-glyph-frame! g (it-f it))
          (set-glyph-pixel-width! g width)
          (set-glyph-ascent! g ascent)
          (set-glyph-descent! g (- height ascent))
          (set-glyph-voffset! g (it-voffset it))
          (set-glyph-type! g glyph-type-stretch)
          (set-glyph-multibyte! g (it-multibyte it))
          (set-glyph-left-box-line! g (it-start-of-box-run it))
          (set-glyph-right-box-line! g (it-end-of-box-run it))
          (set-glyph-overlaps-vertically! g #f)
          (set-glyph-padding! g #f)
          (set-glyph-not-available! g #f)
          (set-glyph-avoid-cursor! g (it-avoid-cursor it))
          (set-glyph-face-id! g (it-face-id it))
          (set-glyph-char! g 32)
          (set-glyph-row-used! row (+ used 1) area)))
      it)

    (define (produce-stretch-glyph it)
      ;; GNU Emacs's `produce_stretch_glyph` (`xdisp.c:32978`): a
      ;; `(space ...)` display element. The GUI branch creates one
      ;; STRETCH_GLYPH of the requested width/height; the terminal branch
      ;; creates WIDTH space character glyphs, as the C does.
      ;;--------------------------------------------------------------
      (let* ((object (it-object it))
             (plist (if (and (pair? object) (eq? (car object) 'space))
                        (cdr object)
                        '()))
             (display (current-display))
             (window (it-window it))
             (frame (it-f it))
             (gui? (it-frame-window-p it))
             (base-attrs (or (realized-face-attributes
                              display (it-face-id it))
                             (default-face-attrs)))
             (metrics (face-metrics display base-attrs))
             (width 0)
             (zero-width-ok #f)
             (align-to -1))
        (let ((prop (it-plist-get plist ':width)))
          (if prop
              (let ((r (it-calc-pixel-width-or-height it prop #t -1)))
                (if (car r)
                    (begin
                      (set! zero-width-ok #t)
                      (set! width (it-truncate (cadr r))))))))
        (if (and (= width 0) (not zero-width-ok))
            (let ((prop (it-plist-get plist ':relative-width)))
              (if (and (number? prop) (> prop 0))
                  (let* ((under (if (> (it-sp it) 0)
                                    (it-stack-entry-string
                                     (vector-ref (it-stack it)
                                                 (- (it-sp it) 1)))
                                    (it-string it)))
                         (it2 (copy-it it))
                         (code #f))
                    (set-it-glyph-row! it2 #f)
                    (set-it-what! it2 it-character)
                    (if (string? under)
                        (let ((p (it-string-charpos it)))
                          (if (and (>= p 0) (< p (string-length under)))
                              (set! code (char->integer
                                          (string-ref under p)))))
                        (let ((ch (fetch-char (window-buffer window)
                                              (it-charpos it))))
                          (if ch (set! code (char->integer ch)))))
                    (if code
                        (begin
                          (set-it-c! it2 code)
                          (set-it-char-to-display! it2 code)
                          (set-it-len! it2 1)
                          (produce-glyphs it2)
                          (set! width
                                (it-truncate
                                 (* prop (it-pixel-width it2))))))))))
        (if (and (= width 0) (not zero-width-ok))
            (let ((prop (it-plist-get plist ':align-to)))
              (if prop
                  (let ((r (it-calc-pixel-width-or-height it prop #t -1)))
                    (if (car r)
                        (let* ((x (+ (it-current-x it)
                                     (if (it-align-visually it)
                                         0
                                         (it-continuation-lines-width it))))
                               (al (caddr r))
                               (al (if (< al 0) 0 al))
                               (w (max 0 (it-truncate
                                          (+ (cadr r) al (- x))))))
                          (set! zero-width-ok #t)
                          (set! width w)))))))
        (if (and (= width 0) (not zero-width-ok))
            (set! width (frame-char-width frame)))
        (when (or (< width 0) (and (= width 0) (not zero-width-ok)))
          (set! width 1))
        (let* ((total (+ (car metrics) (cdr metrics)))
               (default-height (if (> total 0)
                                   total
                                   (frame-char-height frame)))
               (height 1)
               (zero-height-ok #f)
               (ascent 0))
          (if gui?
              (begin
                (let ((prop (it-plist-get plist ':height)))
                  (if prop
                      (let ((r (it-calc-pixel-width-or-height it prop #f -1)))
                        (if (car r)
                            (begin
                              (set! zero-height-ok #t)
                              (set! height (it-truncate
                                            (cadr r))))))))
                (if (and (= height 1) (not zero-height-ok))
                    (let ((prop (it-plist-get plist ':relative-height)))
                      (if (and (number? prop) (> prop 0))
                          (set! height (it-truncate
                                        (* default-height prop))))))
                (if (and (= height 1) (not zero-height-ok)
                         (not (it-plist-get plist ':height))
                         (not (let ((p (it-plist-get plist ':relative-height)))
                                (and (number? p) (> p 0)))))
                    (set! height default-height))
                (when (or (< height 0) (and (= height 0) (not zero-height-ok)))
                  (set! height 1))
                (let ((prop (it-plist-get plist ':ascent)))
                  (cond
                   ((and (number? prop) (> prop 0) (<= prop 100))
                    (set! ascent (it-truncate
                                  (/ (* height prop) 100.0))))
                   (prop
                    (let ((r (it-calc-pixel-width-or-height it prop #f -1)))
                      (if (car r)
                          (set! ascent
                                (min (max 0 (it-truncate
                                             (cadr r)))
                                     height)))))
                   (else
                    (set! ascent
                          (if (> total 0)
                              (quotient (* height (car metrics)) total)
                              height))))))
              (begin (set! height 1) (set! ascent 0)))
          (when (and (> width 0) (= (it-area it) glyph-area-text)
                     (not (= (it-line-wrap it) truncate))
                     (> (+ (it-current-x it) width) (it-last-visible-x it)))
            (set! width (- (it-last-visible-x it) (it-current-x it)))
            (when gui? (set! width (- width 1))))
          (when (and (> width 0) (> height 0) (it-glyph-row it))
            (let* ((object-for-glyph
                    (if (> (it-sp it) 0)
                        (it-stack-entry-string
                         (vector-ref (it-stack it) (- (it-sp it) 1)))
                        (it-string it)))
                   (object-for-glyph
                    (if (string? object-for-glyph)
                        object-for-glyph
                        (window-buffer window)))
                   (o-object (it-object it)))
              (if gui?
                  (append-stretch-glyph it object-for-glyph
                                        width height ascent)
                  (begin
                    (set-it-object! it object-for-glyph)
                    (set-it-char-to-display! it 32)
                    (set-it-c! it 32)
                    (set-it-pixel-width! it 1)
                    (set-it-len! it 1)
                    (let loop ((n width))
                      (when (> n 0)
                        (append-glyph it)
                        (loop (- n 1))))
                    (set-it-object! it o-object)))))
          (set-it-pixel-width! it width)
          (if gui?
              (begin
                (set-it-ascent! it ascent)
                (set-it-phys-ascent! it ascent)
                (set-it-descent! it (- height ascent))
                (set-it-phys-descent! it (- height ascent))
                (set-it-nglyphs!
                 it (if (and (> width 0) (> height 0)) 1 0))
                (take-vertical-position-into-account it))
              (set-it-nglyphs! it width))))
      it)

    (define (produce-glyphs it)
      ;; GNU Emacs's `gui_produce_glyphs` (`xdisp.c:33774`) and the
      ;; terminal `produce_glyphs` (`term.c:1640`) for the character
      ;; elements this tree carries. `face-text-width` and `face-metrics`
      ;; are the font-driver boundary: they answer the advance and the
      ;; ascent/descent the C reads from `struct font`/`struct face`.
      ;; Tabs use the terminal branch (space glyphs) for both displays
      ;; until `STRETCH_GLYPH` is carried.
      ;;--------------------------------------------------------------
      (let* ((display (current-display))
             (extra-line-spacing (it-extra-line-spacing it))
             (extra-line-spacing-above (it-extra-line-spacing-above it)))
        (set-it-glyph-not-available! it #f)
        (cond
         ((= (it-what it) it-character)
          (let ((char (it-char-to-display it)))
            (cond
             ((and (not (= char 10)) (not (= char 9)))
              (set-it-nglyphs! it 1)
              (let* ((attrs (or (realized-face-attributes
                                 display (it-face-id it))
                                (default-face-attrs)))
                     (metrics (face-metrics display attrs)))
                (if (>= (it-override-ascent it) 0)
                    (begin
                      (set-it-ascent! it (it-override-ascent it))
                      (set-it-descent! it (it-override-descent it)))
                    (begin
                      (set-it-ascent! it (car metrics))
                      (set-it-descent! it (cdr metrics))))
                (set-it-phys-ascent! it (it-ascent it))
                (set-it-phys-descent! it (it-descent it))
                (let ((w (face-text-width
                          display attrs
                          (glyph-char->string char))))
                  (when (and (= char 32)
                             (number? (it-space-width it)))
                    (set! w (it-truncate (* w (it-space-width it)))))
                  (set-it-pixel-width! it w))
                (when (it-constrain-row-ascent-descent it)
                  (when (> (it-descent it) (it-max-descent it))
                    (set-it-ascent!
                     it (+ (it-ascent it)
                           (- (it-descent it) (it-max-descent it))))
                    (set-it-descent! it (it-max-descent it)))
                  (when (> (it-ascent it) (it-max-ascent it))
                    (set-it-descent!
                     it (min (it-max-descent it)
                             (+ (it-descent it)
                                (- (it-ascent it) (it-max-ascent it)))))
                    (set-it-ascent! it (it-max-ascent it)))
                  (set-it-phys-ascent!
                   it (min (it-phys-ascent it) (it-ascent it)))
                  (set-it-phys-descent!
                   it (min (it-phys-descent it) (it-descent it)))
                  (set! extra-line-spacing 0))
                (take-vertical-position-into-account it)
                (when (it-glyph-row it)
                  (append-glyph it))
                (when (= (it-pixel-width it) 0)
                  (set-it-pixel-width! it 1))))
             ((= char 10)
              (set-it-override-ascent! it -1)
              (set-it-pixel-width! it 0)
              (set-it-nglyphs! it 0)
              (let* ((attrs (or (realized-face-attributes
                                 display (it-face-id it))
                                (default-face-attrs)))
                     (metrics (face-metrics display attrs)))
                (set-it-ascent! it (if (>= (it-override-ascent it) 0)
                                       (it-override-ascent it)
                                       (car metrics)))
                (set-it-descent! it (if (>= (it-override-ascent it) 0)
                                        (it-override-descent it)
                                        (cdr metrics)))
                (set-it-phys-ascent! it (it-ascent it))
                (set-it-phys-descent! it (it-descent it))))
             (else
              ;; tab (the terminal branch)
              (let* ((attrs (or (realized-face-attributes
                                 display (it-face-id it))
                                (default-face-attrs)))
                     (space-width
                      (max 1 (face-text-width display attrs " ")))
                     (tab-width (* (it-tab-width it) space-width))
                     (x (+ (it-current-x it)
                           (if (it-string-from-prefix-prop it)
                               0
                               (if (> (it-continuation-lines-width it) 0)
                                   (- (it-continuation-lines-width it)
                                      (it-wrap-prefix-width it))
                                   0))))
                     (x0 x)
                     (next-tab-x
                      (* (quotient (+ 1 x tab-width -1) tab-width)
                         tab-width))
                     (next-tab-x
                      (if (< (- next-tab-x x) space-width)
                          (+ next-tab-x tab-width)
                          next-tab-x))
                     (nspaces (- next-tab-x x0)))
                (when (it-glyph-row it)
                  (let ((n nspaces))
                    (set-it-char-to-display! it 32)
                    (set-it-pixel-width! it 1)
                    (set-it-len! it 1)
                    (let loop ()
                      (when (> n 0)
                        (append-glyph it)
                        (set! n (- n 1))
                        (loop)))))
                (set-it-pixel-width! it nspaces)
                (set-it-nglyphs! it nspaces)
                (let ((metrics (face-metrics display attrs)))
                  (set-it-ascent! it (car metrics))
                  (set-it-descent! it (cdr metrics)))
                (set-it-phys-ascent! it (it-ascent it))
                (set-it-phys-descent! it (it-descent it)))))))
         ((= (it-what it) it-stretch)
          (produce-stretch-glyph it))
         (else
          ;; Non-character display elements (glyphless, images) are the
          ;; later display-property tranche.
          (set-it-pixel-width! it 0)
          (set-it-nglyphs! it 0)))
        ;; done:
        (when (= (it-area it) glyph-area-text)
          (set-it-current-x! it (+ (it-current-x it) (it-pixel-width it)))
          (when (and (> (it-continuation-lines-width it) 0)
                     (it-string-from-prefix-prop it))
            (set-it-wrap-prefix-width! it (it-current-x it))))
        (when (> extra-line-spacing 0)
          (set-it-descent!
           it (+ (it-descent it)
                 (- extra-line-spacing extra-line-spacing-above)))
          (set-it-ascent! it (+ (it-ascent it) extra-line-spacing-above))
          (when (> extra-line-spacing (it-max-extra-line-spacing it))
            (set-it-max-extra-line-spacing! it extra-line-spacing)))
        (set-it-max-ascent! it (max (it-max-ascent it) (it-ascent it)))
        (set-it-max-descent! it (max (it-max-descent it) (it-descent it)))
        (set-it-max-phys-ascent!
         it (max (it-max-phys-ascent it) (it-phys-ascent it)))
        (set-it-max-phys-descent!
         it (max (it-max-phys-descent it) (it-phys-descent it)))
        it))

    (define (append-space-for-newline it default-face-p)
      ;; GNU Emacs's `append_space_for_newline` (`xdisp.c:24191`): "Append
      ;; one space to the glyph row of iterator IT ... so that there is
      ;; always one glyph at the end of a glyph row that the cursor can be
      ;; set on". The line-height, fill-column-indicator and R2L branches
      ;; are not carried; the saved and restored iterator fields are the
      ;; C's.
      ;;--------------------------------------------------------------
      (let* ((row (it-glyph-row it))
             (n (glyph-row-used row glyph-area-text)))
        (let ((saved-what (it-what it))
              (saved-c (it-c it))
              (saved-len (it-len it))
              (saved-char-to-display (it-char-to-display it))
              (saved-x (it-current-x it))
              (saved-face-id (it-face-id it))
              (saved-box-end (it-end-of-box-run it))
              (saved-position (it-position it))
              (saved-object (it-object it)))
          (set-it-what! it it-character)
          (set-it-position! it 0)
          (set-it-object! it #f)
          (set-it-len! it 1)
          (when default-face-p
            (set-it-face-id! it (lookup-face (current-display)
                                             (default-face-attrs))))
          (set-it-c! it 32)
          (set-it-char-to-display! it 32)
          (produce-glyphs it)
          ;; On a window-system frame the appended glyph takes the row's
          ;; accumulated max metrics (`g->ascent = it->max_ascent`), and
          ;; an empty row's height is left for compute_line_metrics.
          (when (and (window-system-display? (current-display))
                     (= n 0))
            (let ((g (vector-ref (glyph-row-glyphs row glyph-area-text) n)))
              (set-glyph-ascent! g (it-max-ascent it))
              (set-glyph-descent! g (it-max-descent it))
              (set-glyph-row-height! row 0)))
          (set-it-override-ascent! it -1)
          (set-it-constrain-row-ascent-descent! it #f)
          (set-it-current-x! it saved-x)
          (set-it-object! it saved-object)
          (set-it-position! it saved-position)
          (set-it-what! it saved-what)
          (set-it-face-id! it saved-face-id)
          (set-it-len! it saved-len)
          (set-it-c! it saved-c)
          (set-it-char-to-display! it saved-char-to-display)
          (set-it-end-of-box-run! it saved-box-end)
          #t)))

    (define (produce-special-glyphs it what)
      ;; GNU Emacs's `produce_special_glyphs` (`xdisp.c:33198`): produce
      ;; the truncation (`$`) or continuation (`\`) glyph in the
      ;; default face, through a temporary iterator copy, and copy its
      ;; pixel width and glyph count back. The display-table, bidi and
      ;; GUI stretch-align branches are not carried.
      ;;--------------------------------------------------------------
      (let* ((window (it-window it))
             (row (it-glyph-row it))
             (display (current-display))
             (ch (if (= what it-continuation) 92 36))
             (temp (make-it)))
        (set-it-window! temp window)
        (set-it-w! temp window)
        (set-it-f! temp (it-f it))
        (set-it-glyph-row! temp row)
        (set-it-area! temp (it-area it))
        (set-it-current-x! temp (it-current-x it))
        (set-it-last-visible-x! temp (it-last-visible-x it))
        (set-it-first-visible-x! temp (it-first-visible-x it))
        (set-it-last-visible-y! temp (it-last-visible-y it))
        (set-it-tab-width! temp (it-tab-width it))
        (set-it-multibyte! temp (it-multibyte it))
        (set-it-avoid-cursor! temp (it-avoid-cursor it))
        (set-it-voffset! temp 0)
        (set-it-position! temp -1)
        (set-it-object! temp #f)
        (set-it-face-id! temp (lookup-face display (default-face-attrs)))
        (set-it-what! temp it-character)
        (set-it-c! temp ch)
        (set-it-char-to-display! temp ch)
        (set-it-len! temp 1)
        (produce-glyphs temp)
        (set-it-pixel-width! it (it-pixel-width temp))
        (set-it-nglyphs! it (it-nglyphs temp))
        it))

    (define (compute-line-metrics it)
      ;; GNU Emacs's `compute_line_metrics` (`xdisp.c:24077`): compute the
      ;; row's width, height, visible height and hash; reset the
      ;; iterator's max metrics.
      ;;--------------------------------------------------------------
      (let* ((row (it-glyph-row it))
             (window (it-window it))
             (frame (it-f it))
             (display (current-display)))
        ;; Heights come from the faces' metrics on every display: the
        ;; terminal branch of the C sets height 1 because a terminal's
        ;; faces all have the frame's cell height, and this tree's
        ;; displays answer that cell through `face-metrics' (`(0 . 1)'
        ;; on a real terminal, the configured cell on a test display,
        ;; a scaled face's height under text-scale-mode).
        (when (= (glyph-row-height row) 0)
          (when (= (+ (it-max-ascent it) (it-max-descent it)) 0)
            (set-it-max-descent! it (frame-char-height frame))
            (set-it-max-phys-descent! it (frame-char-height frame)))
          (set-glyph-row-ascent! row (it-max-ascent it))
          (set-glyph-row-height!
           row (+ (it-max-ascent it) (it-max-descent it)))
          (set-glyph-row-phys-ascent! row (it-max-phys-ascent it))
          (set-glyph-row-phys-height!
           row (+ (it-max-phys-ascent it) (it-max-phys-descent it)))
          (set-glyph-row-extra-line-spacing!
           row (it-max-extra-line-spacing it)))
        (if (window-system-display? display)
            (let* ((vec (glyph-row-glyphs row glyph-area-text))
                   (n (glyph-row-used row glyph-area-text))
                   (w (let loop ((i 0) (w (glyph-row-x row)))
                        (if (>= i n)
                            w
                            (loop (+ i 1)
                                  (+ w (glyph-pixel-width
                                        (vector-ref vec i))))))))
              (set-glyph-row-pixel-width! row w))
            ;; A terminal counts cells: one pixel per glyph. The
            ;; continuation/truncation glyph occupies a cell but is not
            ;; part of the line's own width.
            (set-glyph-row-pixel-width!
             row (- (glyph-row-used row glyph-area-text)
                    (if (glyph-row-continued? row)
                        (it-continuation-pixel-width it)
                        (if (glyph-row-truncated-on-right? row)
                            (it-truncation-pixel-width it)
                            0)))))
        (let ((visible (glyph-row-height row))
              (y (glyph-row-y row))
              (min-y (* (if (it-tab-line it) 1 0)
                        (frame-char-height frame)))
              (max-y (it-last-visible-y it)))
          (when (< y min-y)
            (set! visible (- visible (- min-y y))))
          (when (> (+ y (glyph-row-height row)) max-y)
            (set! visible
                  (- visible
                     (- (+ y (glyph-row-height row)) max-y))))
          (set-glyph-row-visible-height! row visible))
        (set-glyph-row-hash! row (row-hash row))
        (set-it-max-ascent! it 0)
        (set-it-max-descent! it 0)
        (set-it-max-phys-ascent! it 0)
        (set-it-max-phys-descent! it 0)
        it))

    (define-custom *word-wrap-by-category* #f
      "Non-nil means also wrap after characters of a certain category.\nNormally when `word-wrap' is on, Emacs only breaks lines after\nwhitespace characters.  When this option is turned on, Emacs also\nbreaks lines after characters that have the \"|\" category (defined in\ncharacters.el).  This is useful for allowing breaking after CJK\ncharacters and improves the word-wrapping for CJK text mixed with\nLatin text."
      :type 'boolean
      :group 'display
      :version "28.1")

    (define (it-displaying-whitespace? it)
      ;; GNU Emacs's `IT_DISPLAYING_WHITESPACE` (`xdisp.c:538`).
      ;;--------------------------------------------------------------
      (or (and (= (it-what it) it-character)
               (or (= (it-c it) 32) (= (it-c it) 9)))
          (let ((ch (cond
                     ((string? (it-string it))
                      (let ((p (it-string-charpos it)))
                        (if (and (>= p 0)
                                 (< p (string-length (it-string it))))
                            (char->integer
                             (string-ref (it-string it) p))
                            #f)))
                     (else
                      (let ((p (it-charpos it)))
                        (if (<= p (buffer-zv (current-buffer)))
                            (let ((c (fetch-char (current-buffer) p)))
                              (if c (char->integer c) #f))
                            #f))))))
            (and (integer? ch) (or (= ch 32) (= ch 9))))))

    (define (it-char-has-category? it cat)
      ;; GNU Emacs's `it_char_has_category` (`xdisp.c:569`): the current
      ;; character's category set contains CAT.
      ;;--------------------------------------------------------------
      (let ((ch (cond
                 ((= (it-what it) it-character) (it-c it))
                 ((string? (it-string it))
                  (let ((p (it-string-charpos it)))
                    (if (and (>= p 0)
                             (< p (string-length (it-string it))))
                        (char->integer (string-ref (it-string it) p))
                        #f)))
                 (else
                  (let ((p (it-charpos it)))
                    (if (<= p (buffer-zv (current-buffer)))
                        (let ((c (fetch-char (current-buffer) p)))
                          (if c (char->integer c) #f))
                        #f))))))
        (if (or (not (integer? ch)) (= ch 0))
            #f
            (let ((set (char-category-set ch)))
              (and (bool-vector? set)
                   (bool-vector-ref set (char->integer cat)))))))

    (define (char-can-wrap-before? it)
      ;; GNU Emacs's `char_can_wrap_before` (`xdisp.c:577`).
      ;;--------------------------------------------------------------
      (if (not (*word-wrap-by-category*))
          (not (it-displaying-whitespace? it))
          (and (not (it-displaying-whitespace? it))
               (not (it-char-has-category? it #\>)))))

    (define (char-can-wrap-after? it)
      ;; GNU Emacs's `char_can_wrap_after` (`xdisp.c:599`).
      ;;--------------------------------------------------------------
      (if (not (*word-wrap-by-category*))
          (it-displaying-whitespace? it)
          (or (it-displaying-whitespace? it)
              (and (it-char-has-category? it #\|)
                   (not (it-char-has-category? it #\<))))))

    (define (update-row-metrics-from-it! row it)
      ;; The two metric updates in `display_line`'s loop
      ;; (`xdisp.c:26205` and `:26544`): the row is the tallest face seen.
      ;;--------------------------------------------------------------
      (set-glyph-row-ascent!
       row (max (glyph-row-ascent row) (it-max-ascent it)))
      (set-glyph-row-height!
       row (max (glyph-row-height row)
                (+ (it-max-ascent it) (it-max-descent it))))
      (set-glyph-row-phys-ascent!
       row (max (glyph-row-phys-ascent row) (it-max-phys-ascent it)))
      (set-glyph-row-phys-height!
       row (max (glyph-row-phys-height row)
                (+ (it-max-phys-ascent it) (it-max-phys-descent it))))
      (set-glyph-row-extra-line-spacing!
       row (max (glyph-row-extra-line-spacing row)
                (it-max-extra-line-spacing it)))
      row)

    ;;----------------------------------------------------------------
    ;; `line-prefix` and `wrap-prefix` (`xdisp.c:39140`-`:39164`) and
    ;; the display-time prefix machinery (`:25088`-`:25263`).
    ;;----------------------------------------------------------------
    ;;
    ;; Both are `DEFVAR_LISP` + `make-variable-buffer-local` in Emacs: a
    ;; parameter is the global value (`*line-prefix*`), and the accessor
    ;; reads the buffer's own slot first, as `mode-line-format` above.
    (define *line-prefix* (make-parameter #f))
    (define (line-prefix)
      (buffer-local-value (current-buffer) 'line-prefix (*line-prefix*)))
    (define (set!line-prefix value)
      (set-buffer-local-value! (current-buffer) 'line-prefix value))
    (define *wrap-prefix* (make-parameter #f))
    (define (wrap-prefix)
      (buffer-local-value (current-buffer) 'wrap-prefix (*wrap-prefix*)))
    (define (set!wrap-prefix value)
      (set-buffer-local-value! (current-buffer) 'wrap-prefix value))

    (define (push-prefix-prop it prop from-buffer)
      ;; GNU Emacs's `push_prefix_prop` (`xdisp.c:25097`): push the string,
      ;; stretch or image PROP so it renders at the current position.
      ;; Images are not carried here.
      ;;--------------------------------------------------------------
      (let ((phony-display-string
             (and from-buffer (string? (it-string it))
                  (it-string-from-display-prop it))))
        (it-push! it)
        (when phony-display-string
          (set-it-string-from-display-prop! it #f))
        (cond
         ((string? prop)
          (if (= (string-length prop) 0)
              (begin (it-pop! it) #f)
              (begin
                (set-it-string! it prop)
                (set-it-string-from-prefix-prop! it #t)
                (set-it-multibyte! it #t)
                (set-display-pos-overlay-string-index! (it-current it) -1)
                (set-it-string-charpos! it 0)
                (set-it-end-charpos! it (string-length prop))
                (set-it-string-nchars! it (string-length prop))
                (set-it-method! it get-from-string)
                (set-it-stop-charpos! it 0)
                (set-it-prev-stop! it 0)
                (set-it-base-level-stop! it 0)
                (set-it-paragraph-embedding! it 0)
                #t)))
         ((and (pair? prop) (eq? (car prop) 'space))
          (set-it-method! it get-from-stretch)
          (set-it-object! it prop)
          (set-it-string-from-prefix-prop! it #t)
          #t)
         (else
          (it-pop! it)
          #f))))

    (define (get-it-property it prop)
      ;; GNU Emacs's `get_it_property` (`xdisp.c:25179`): the char
      ;; property PROP at IT's current position in its object.
      ;;--------------------------------------------------------------
      (let ((object (it-object it)))
        (cond
         ((string? object)
          (get-char-property (it-string-charpos it) prop object))
         ((bufferp object)
          (get-char-property (it-charpos it) prop (it-window it)))
         (else #f))))

    (define (get-line-prefix-it-property it prop)
      ;; GNU Emacs's `get_line_prefix_it_property` (`xdisp.c:25211`):
      ;; the property at IT's position, and whether it came from buffer
      ;; text. Checks the underlying buffer too when IT is showing a
      ;; string on the stack. Answers `(values PREFIX FROM-BUFFER)`.
      ;;--------------------------------------------------------------
      (let* ((prefix (get-it-property it prop))
             (from-buffer (bufferp (it-object it))))
        (if (and (emacs-nil? prefix) (> (it-sp it) 0)
                 (string? (it-object it)))
            (values (get-char-property (it-charpos it) prop
                                       (window-buffer (it-window it)))
                    #t)
            (values prefix from-buffer))))

    (define (handle-line-prefix it)
      ;; GNU Emacs's `handle_line_prefix` (`xdisp.c:25232`): see if
      ;; there is a line- or wrap-prefix and push it on IT.
      ;;--------------------------------------------------------------
      (let* ((wrap-prop (> (it-continuation-lines-width it) 0))
             (prefix #f)
             (from-buffer #f))
        (if wrap-prop
            (let-values (((p fb)
                          (get-line-prefix-it-property it 'wrap-prefix)))
              (set! prefix p)
              (set! from-buffer fb)
              (when (emacs-nil? prefix)
                (set! prefix
                      (buffer-local-value (window-buffer (it-window it))
                                          'wrap-prefix (*wrap-prefix*)))))
            (let-values (((p fb)
                          (get-line-prefix-it-property it 'line-prefix)))
              (set! prefix p)
              (set! from-buffer fb)
              (when (emacs-nil? prefix)
                (set! prefix
                      (buffer-local-value (window-buffer (it-window it))
                                          'line-prefix (*line-prefix*))))))
        (when (and (not (emacs-nil? prefix))
                   (push-prefix-prop it prefix from-buffer))
          ;; "If the prefix is wider than the window, and we try to wrap
          ;; it, it would acquire its own wrap prefix, and so on till the
          ;; iterator stack overflows. So, don't wrap the prefix."
          (set-it-line-wrap! it truncate)
          (set-it-avoid-cursor! it #t)
          ;; "Interpreting :align-to relative to the beginning of the
          ;; logical line effectively renders this feature unusable, so
          ;; we make an exception for this use of :align-to."
          (when (and wrap-prop (pair? prefix) (eq? (car prefix) 'space))
            (set-it-align-visually! it #t)))))

    ;; `this_line_min_pos` (`xdisp.c:694`): the smallest buffer position
    ;; a `move_it` pass on the current screen line has seen. A plain
    ;; library variable, as the C's is a file static; `display_line`
    ;; and `move_it` read and update it.
    (define %this-line-min-pos 0)

    (define (it-overflow-newline-into-fringe? it)
      ;; GNU Emacs's `IT_OVERFLOW_NEWLINE_INTO_FRINGE` (`xdisp.c:522`):
      ;; a window-system frame with a non-empty right fringe, the
      ;; option on, and the iterator exactly at the line's right edge.
      ;; The bidi R2L arm uses the left fringe; bidi is not carried.
      ;;--------------------------------------------------------------
      (and ((*overflow-newline-into-fringe-function*))
           (it-frame-window-p it)
           (> (window-right-fringe-width (it-window it)) 0)
           (= (it-current-x it) (it-last-visible-x it))))

    (define (move-it-in-display-line-to it to-charpos to-x op)
      ;; GNU Emacs's `move_it_in_display_line_to` (`xdisp.c:10111`):
      ;; move IT within one display line without producing glyphs
      ;; (`it->glyph_row` is nulled). Returns one of the `move_*`
      ;; result codes. Bidi, composition, and line numbers (including
      ;; `maybe_produce_line_number`) are not carried.
      ;;--------------------------------------------------------------
      (let* ((saved-glyph-row (it-glyph-row it))
             (wrap-it #f)
             (atpos-it #f)
             (atx-it #f)
             (may-wrap #f)
             (prev-method (it-method it))
             (prev-pos (it-charpos it))
             (saw-smaller-pos (< prev-pos to-charpos))
             (this-line-subject-to-line-prefix 0)
             (moved-to-next #f)
             (saved-start-of-box-run (it-start-of-box-run it))
             (result move-undefined))
        (define (move-to-pos-bit?)
          (not (zero? (logand op move-to-pos))))
        (define (move-to-x-bit?)
          (not (zero? (logand op move-to-x))))
        (define (buffer-pos-reached?)
          ;; `BUFFER_POS_REACHED_P` (`xdisp.c:10169`), without bidi
          ;; and composition: the position is at or past TO_CHARPOS,
          ;; and the element came from the buffer (or the last entry
          ;; of a display vector).
          (and (move-to-pos-bit?)
               (bufferp (it-object it))
               (let ((cp (it-charpos it)))
                 (or (= cp to-charpos) (> cp to-charpos)))
               (or (= (it-method it) get-from-buffer)
                   (and (= (it-method it) get-from-display-vector)
                        (>= (+ (display-pos-dpvec-index (it-current it)) 1)
                            (it-dpend it))))))
        (set-it-glyph-row! it #f)
        ;; `if (it->bidi_p)` setup is not carried.
        (when (= (it-hpos it) 0)
          ;; Line numbers are not carried, so `should_produce_line_number`
          ;; and `maybe_produce_line_number` are omitted.
          (when (and (= (it-area it) glyph-area-text)
                     (not (it-string-from-prefix-prop it)))
            (handle-line-prefix it))
          (set! this-line-subject-to-line-prefix
                (if (it-string-from-prefix-prop it) 1 0)))
        (when (< (it-charpos it) %this-line-min-pos)
          (set! %this-line-min-pos (it-charpos it)))
        (set! saved-start-of-box-run (it-start-of-box-run it))
        (let ((path
               (call-with-current-continuation
                (lambda (exit)
                  (define (break!) (exit 'restore))
                  (define (done-early!) (exit 'done))
                  (define (goto-buffer-pos-reached! x ascent descent)
                    (set-it-current-x! it x)
                    (set-it-max-ascent! it ascent)
                    (set-it-max-descent! it descent)
                    (set! result move-pos-match-or-zv)
                    (break!))
                  (let loop ()
                    ;; Stop if we moved beyond TO_CHARPOS after an
                    ;; image, display string or stretch glyph.
                    (when (and (move-to-pos-bit?)
                               (bufferp (it-object it))
                               (= (it-method it) get-from-buffer)
                               (> (it-charpos it) to-charpos))
                      (if (or (not (= (it-line-wrap it) word-wrap))
                              (not wrap-it))
                          (begin
                            (set! result move-pos-match-or-zv)
                            (break!))
                          (when (and (= (it-line-wrap it) word-wrap)
                                     (not atpos-it))
                            (set! atpos-it (copy-it it)))))
                    (when (not (get-next-display-element it))
                      (set! result move-pos-match-or-zv)
                      (break!))
                    (if (= (it-line-wrap it) truncate)
                        (when (and (buffer-pos-reached?)
                                   (or (> (it-pixel-width it) 0)
                                       (> (it-charpos it) to-charpos)
                                       (not (= (it-area it) glyph-area-text))))
                          (set! result move-pos-match-or-zv)
                          (break!))
                        (when (and (= (it-line-wrap it) word-wrap)
                                   (= (it-area it) glyph-area-text))
                          (let ((next-may-wrap #f))
                            (cond
                             ((char-can-wrap-after? it)
                              (set! next-may-wrap #t))
                             (else
                              (set! next-may-wrap #f)))
                            (when (and may-wrap (char-can-wrap-before? it))
                              (cond
                               (atpos-it
                                (restore-it! it atpos-it)
                                (set! result move-pos-match-or-zv)
                                (done-early!))
                               (atx-it
                                (restore-it! it atx-it)
                                (set! result move-x-reached)
                                (done-early!))
                               (else
                                (set! wrap-it (copy-it it)))))
                            (set! may-wrap next-may-wrap))))
                    ;; Remember the line height and x before produce_glyphs.
                    (let* ((ascent (it-max-ascent it))
                           (descent (it-max-descent it))
                           (x (it-current-x it)))
                      (set! saved-start-of-box-run (it-start-of-box-run it))
                      (produce-glyphs it)
                      (set! moved-to-next #f)
                      (cond
                       ((not (= (it-area it) glyph-area-text))
                        (set! prev-method (it-method it))
                        (when (= (it-method it) get-from-buffer)
                          (set! prev-pos (it-charpos it)))
                        (set-iterator-to-next it #t)
                        (set! moved-to-next #t)
                        (when (< (it-charpos it) %this-line-min-pos)
                          (set! %this-line-min-pos (it-charpos it)))
                        (loop))
                       ((> (it-nglyphs it) 0)
                        (let ((single-glyph-width
                               (quotient (it-pixel-width it)
                                         (it-nglyphs it)))
                              (x-before-this-char x)
                              (hpos-before-this-char (it-hpos it)))
                          (let glyph-loop ((i 0) (gx x))
                            (when (< i (it-nglyphs it))
                              (let ((new-x (+ gx single-glyph-width)))
                                (when (and (move-to-x-bit?) (> new-x to-x))
                                  (if (buffer-pos-reached?)
                                      (if (or (not (= (it-line-wrap it) word-wrap))
                                              (not wrap-it))
                                          (goto-buffer-pos-reached!
                                           gx ascent descent)
                                          (when (and (= (it-line-wrap it) word-wrap)
                                                     (not atpos-it))
                                            (set! atpos-it (copy-it it))
                                            (set-it-current-x! atpos-it gx)
                                            (set-it-max-ascent! atpos-it ascent)
                                            (set-it-max-descent! atpos-it descent)))
                                      (if (or (not (= (it-line-wrap it) word-wrap))
                                              (not wrap-it))
                                          (begin
                                            (set-it-current-x! it gx)
                                            (set! result move-x-reached)
                                            (break!))
                                          (when (and (= (it-line-wrap it) word-wrap)
                                                     (not atx-it))
                                            (set! atx-it (copy-it it))
                                            (set-it-current-x! atx-it gx)
                                            (set-it-max-ascent! atx-it ascent)
                                            (set-it-max-descent! atx-it descent)))))
                                (if (and (not (= (it-line-wrap it) truncate))
                                         (or (> new-x (it-last-visible-x it))
                                             (and (= new-x (it-last-visible-x it))
                                                  (it-frame-window-p it)
                                                  (> (window-right-fringe-width
                                                      (it-window it)) 0)))
                                         (or (= this-line-subject-to-line-prefix 0)
                                             (and (not (= i 0))
                                                  (or (> gx (it-last-visible-x it))
                                                      (and (= gx (it-last-visible-x it))
                                                           (it-frame-window-p it)
                                                           (> (window-right-fringe-width
                                                               (it-window it)) 0))))))
                                    (let ((moved-forward #f))
                                      (let ((lnum-offset
                                             (if (and (it-lnum-width it)
                                                      (> (it-lnum-width it) 0))
                                                 (+ (it-lnum-width it) 2)
                                                 0)))
                                        (if (or (= (it-hpos it) lnum-offset)
                                                (and (= new-x (it-last-visible-x it))
                                                     (it-frame-window-p it)))
                                            (begin
                                              (set-it-hpos! it (+ (it-hpos it) 1))
                                              (set-it-current-x! it new-x)
                                              (when (= i (- (it-nglyphs it) 1))
                                                (when (buffer-pos-reached?)
                                                  (let ((can-wrap #t))
                                                    (when (and (= (it-line-wrap it) word-wrap)
                                                               wrap-it
                                                               may-wrap
                                                               (it-overflow-newline-into-fringe? it))
                                                      (let ((tem-it (copy-it it)))
                                                        (set-iterator-to-next it #t)
                                                        (when (and (get-next-display-element it)
                                                                   (not (char-can-wrap-before? it)))
                                                          (set! can-wrap #f))
                                                        (restore-it! it tem-it)))
                                                    (when (or (not (= (it-line-wrap it) word-wrap))
                                                              (not wrap-it)
                                                              (and may-wrap
                                                                   can-wrap
                                                                   (it-overflow-newline-into-fringe? it)))
                                                      (set-it-hpos! it hpos-before-this-char)
                                                      (set-it-current-x! it x-before-this-char)
                                                      (set! result move-pos-match-or-zv)
                                                      (break!))
                                                    (when (and (= (it-line-wrap it) word-wrap)
                                                               (not atpos-it))
                                                      (set! atpos-it (copy-it it))
                                                      (set-it-current-x! atpos-it x-before-this-char)
                                                      (set-it-hpos! atpos-it hpos-before-this-char))))
                                                (set! prev-method (it-method it))
                                                (when (= (it-method it) get-from-buffer)
                                                  (set! prev-pos (it-charpos it)))
                                                (set-iterator-to-next it #t)
                                                (set! moved-to-next #t)
                                                (when (< (it-charpos it) %this-line-min-pos)
                                                  (set! %this-line-min-pos (it-charpos it)))
                                                (when (or (not (it-frame-window-p it))
                                                          (= (window-right-fringe-width
                                                              (it-window it)) 0)
                                                          (it-overflow-newline-into-fringe? it))
                                                  (when (not (get-next-display-element it))
                                                    (set! result move-pos-match-or-zv)
                                                    (break!))
                                                  (set! moved-forward #t)
                                                  (when (buffer-pos-reached?)
                                                    (cond
                                                     ((it-at-end-of-line? it)
                                                      (set! result move-pos-match-or-zv)
                                                      (break!))
                                                     ((or (and (not (= prev-method get-from-stretch))
                                                               (not (= prev-method get-from-image)))
                                                          (not (= (it-line-wrap it) word-wrap)))
                                                      (set! result move-line-continued)
                                                      (break!))))
                                                  (when (and (it-at-end-of-line? it)
                                                             (or (not (= (it-line-wrap it) word-wrap))
                                                                 (not wrap-it)
                                                                 (it-overflow-newline-into-fringe? it)))
                                                    (set! result move-newline-or-cr)
                                                    (break!)))))
                                            (begin
                                              (set-it-current-x! it gx)
                                              (set-it-max-ascent! it ascent)
                                              (set-it-max-descent! it descent))))
                                      ;; If the screen line ends with
                                      ;; whitespace, or we are under
                                      ;; word-wrap, choose the wrap point.
                                      (if (and may-wrap
                                               (it-overflow-newline-into-fringe? it)
                                               (or (not moved-forward)
                                                   (char-can-wrap-before? it)))
                                          (when (and (move-to-x-bit?)
                                                     (= new-x (it-last-visible-x it))
                                                     atx-it)
                                            (restore-it! it atx-it)
                                            (set! atpos-it #f)
                                            (set! atx-it #f)
                                            (set! result move-x-reached)
                                            (break!))
                                          (when wrap-it
                                            (restore-it! it wrap-it)
                                            (set! atpos-it #f)
                                            (set! atx-it #f)))
                                      (set! result move-line-continued)
                                      (break!)))
                                (when (buffer-pos-reached?)
                                  (if (or (not (= (it-line-wrap it) word-wrap))
                                          (not wrap-it))
                                      (goto-buffer-pos-reached! gx ascent descent)
                                      (when (and (= (it-line-wrap it) word-wrap)
                                                 (not atpos-it))
                                        (set! atpos-it (copy-it it))
                                        (set-it-current-x! atpos-it gx)
                                        (set-it-max-ascent! atpos-it ascent)
                                        (set-it-max-descent! atpos-it descent))))
                                (when (> new-x (it-first-visible-x it))
                                  ;; `line_number_pending` is omitted with
                                  ;; line numbers.
                                  (set-it-hpos! it (+ (it-hpos it) 1)))
                                (glyph-loop (+ i 1) new-x))))))
                       ((buffer-pos-reached?)
                        (goto-buffer-pos-reached! x ascent descent))
                       ((and (move-to-x-bit?) (>= (it-current-x it) to-x))
                        (set! result move-x-reached)
                        (break!)))
                      ;; Is this a line end?
                      (when (it-at-end-of-line? it)
                        (set! result move-newline-or-cr)
                        (when (and (= (it-line-wrap it) truncate)
                                   (<= (it-current-x it) (it-first-visible-x it))
                                   (= (it-char-to-display it) 10))
                          (set-it-max-ascent! it (it-ascent it))
                          (set-it-max-descent! it (it-descent it)))
                        (set-it-constrain-row-ascent-descent! it #f)
                        (break!))
                      (set! prev-method (it-method it))
                      (when (= (it-method it) get-from-buffer)
                        (set! prev-pos (it-charpos it)))
                      (set-iterator-to-next it #t)
                      (set! moved-to-next #t)
                      (cond
                       ((and (= this-line-subject-to-line-prefix 1)
                             (not (it-string-from-prefix-prop it)))
                        (set! this-line-subject-to-line-prefix 2))
                       ((and (= this-line-subject-to-line-prefix 2)
                             (not (it-string-from-prefix-prop it)))
                        (set! this-line-subject-to-line-prefix 0)))
                      (when (< (it-charpos it) %this-line-min-pos)
                        (set! %this-line-min-pos (it-charpos it)))
                      (when (< (it-charpos it) to-charpos)
                        (set! saw-smaller-pos #t))
                      ;; Stop if lines are truncated and x is past the
                      ;; right edge of the window.
                      (when (and (= (it-line-wrap it) truncate)
                                 (>= (it-current-x it) (it-last-visible-x it)))
                        (if (or (not (it-frame-window-p it))
                                (= (window-right-fringe-width (it-window it)) 0)
                                (it-overflow-newline-into-fringe? it))
                            (let ((at-eob (not (get-next-display-element it))))
                              (cond
                               ((or at-eob (buffer-pos-reached?))
                                (set! result move-pos-match-or-zv)
                                (break!))
                               ((it-at-end-of-line? it)
                                (set! result move-newline-or-cr)
                                (break!))))
                            (begin
                              (set! result move-line-truncated)
                              (break!)))
                        (set! result move-line-truncated)
                        (break!))
                      (loop)))))))
          (when (not (eq? path 'done))
            ;; Restore the saved iterator state (the C's post-loop
            ;; restore of wrap_it / atpos_it / atx_it).
            (cond
             ((and (= result move-line-continued)
                   (= (it-line-wrap it) word-wrap)
                   wrap-it
                   (or (and atpos-it
                            (< (it-current-x wrap-it) (it-current-x atpos-it)))
                       (and atx-it
                            (< (it-current-x wrap-it) (it-current-x atx-it)))))
              (restore-it! it wrap-it))
             (atpos-it
              (restore-it! it atpos-it))
             (atx-it
              (restore-it! it atx-it)))))
        (when (not moved-to-next)
          (set-it-start-of-box-run! it saved-start-of-box-run))
        (set-it-glyph-row! it saved-glyph-row)
        result))

    (define (move-it-in-display-line it to-charpos to-x op)
      ;; GNU Emacs's `move_it_in_display_line` (`xdisp.c:10884`).
      ;;--------------------------------------------------------------
      (if (and (= (it-line-wrap it) word-wrap)
               (not (zero? (logand op move-to-x))))
          (let ((save-it (copy-it it)))
            (let ((skip (move-it-in-display-line-to it to-charpos to-x op)))
              (when (= skip move-line-continued)
                (let ((prev-x (max (- (it-current-x it) 1) 0)))
                  (restore-it! it save-it)
                  (move-it-in-display-line-to it -1 prev-x move-to-x)))))
          (move-it-in-display-line-to it to-charpos to-x op)))

    (define (move-it-past-eol it)
      ;; GNU Emacs's `move_it_past_eol` (`xdisp.c:11487`): move IT past
      ;; the end of the text line it is in. The stop position is the
      ;; buffer's Z (end of text), as the C uses, not ZV.
      ;;--------------------------------------------------------------
      (let ((rc (move-it-in-display-line-to
                 it (buffer-text-z (text-editor-text (current-buffer)))
                 0 move-to-pos)))
        (when (= rc move-newline-or-cr)
          (set-iterator-to-next it #f))))

    ;; `last_height` (`xdisp.c:819`): ascent and height of the last line
    ;; processed by `move_it_to`; `line_bottom_y` and
    ;; `move_it_vertically_backward` read it.
    (define %last-height 0)

    (define (it-pos-valid-after-move? it)
      ;; GNU Emacs's `IT_POS_VALID_AFTER_MOVE_P` (`xdisp.c:10074`).
      ;;--------------------------------------------------------------
      (or (not (= (it-method it) get-from-string))
          (= (it-string-charpos it) 0)))

    (define (move-it-to it to-charpos to-x to-y to-vpos op)
      ;; GNU Emacs's `move_it_to` (`xdisp.c:10931`): move IT forward until
      ;; it satisfies the criteria in TO-CHARPOS, TO-X, TO-Y and TO-VPOS
      ;; selected by OP. Returns the maximum pixel length of any line
      ;; scanned, never more than `last_visible_x`. Bidi is not carried.
      ;;--------------------------------------------------------------
      (let ((skip #f)
            (skip2 move-x-reached)
            (line-height 0)
            (line-start-x 0)
            (reached 0)
            (max-current-x 0)
            (backup-it #f))
        (call-with-current-continuation
         (lambda (out)
           (define (out!) (out))
           (let loop ()
             (cond
              ((not (zero? (logand op move-to-vpos)))
               ;; If no TO_CHARPOS and no TO_X specified, stop at the
               ;; start of the line TO_VPOS.
               (if (zero? (logand op (logior move-to-x move-to-pos)))
                   (if (= (it-vpos it) to-vpos)
                       (begin (set! reached 1) (out!))
                       (set! skip (move-it-in-display-line-to it -1 -1 0)))
                   (begin
                     (when (= (it-vpos it) to-vpos)
                       (set! reached 2)
                       (out!))
                     (set! skip (move-it-in-display-line-to
                                 it to-charpos to-x op))
                     (cond
                      ((or (= skip move-pos-match-or-zv)
                           (= (it-vpos it) to-vpos))
                       (set! reached 3)
                       (out!))
                      ((and (= skip move-x-reached)
                            (not (= (it-vpos it) to-vpos)))
                       (set! skip (move-it-in-display-line-to
                                   it to-charpos -1 move-to-pos))
                       (when (= skip move-pos-match-or-zv)
                         (set! reached 4)
                         (out!)))))))
              ((not (zero? (logand op move-to-y)))
               (when (= (it-line-wrap it) word-wrap)
                 (set! backup-it (copy-it it)))
               (set! skip (move-it-in-display-line-to
                           it to-charpos
                           (if (not (zero? (logand op move-to-x))) to-x 0)
                           (logior move-to-x (logand op move-to-pos))))
               (cond
                ((= skip move-pos-match-or-zv)
                 (set! reached 5))
                ((= skip move-x-reached)
                 (set! line-height (+ (it-max-ascent it)
                                      (it-max-descent it)))
                 (if (and (>= to-y (it-current-y it))
                          (< to-y (+ (it-current-y it) line-height)))
                     (begin (set! reached 6) (out!))
                     (begin
                       (set! backup-it (copy-it it))
                       (set! skip2 (move-it-in-display-line-to
                                    it to-charpos -1
                                    (logand op move-to-pos)))
                       (set! line-height (+ (it-max-ascent it)
                                            (it-max-descent it)))
                       (if (and (>= to-y (it-current-y it))
                                (< to-y (+ (it-current-y it) line-height)))
                           (let ((max-ascent (it-max-ascent it))
                                 (max-descent (it-max-descent it)))
                             (restore-it! it backup-it)
                             (set-it-max-ascent! it max-ascent)
                             (set-it-max-descent! it max-descent)
                             (set! reached 6))
                           (begin
                             (set! skip skip2)
                             (when (= skip move-pos-match-or-zv)
                               (set! reached 7)
                               (when (and (> to-charpos 0)
                                          (not (= (it-charpos it) to-charpos))
                                          (eq? (> (it-charpos backup-it)
                                                  to-charpos)
                                               (> (it-charpos it) to-charpos)))
                                 (let ((max-ascent (it-max-ascent it))
                                       (max-descent (it-max-descent it)))
                                   (restore-it! it backup-it)
                                   (set-it-max-ascent! it max-ascent)
                                   (set-it-max-descent! it max-descent)))))))))
                (else
                 (set! line-height (+ (it-max-ascent it)
                                      (it-max-descent it)))
                 (when (and (>= to-y (it-current-y it))
                            (< to-y (+ (it-current-y it) line-height)))
                   (when (> to-y (it-current-y it))
                     (set! max-current-x
                           (max (it-current-x it) max-current-x)))
                   (when (and (= skip move-line-continued)
                              (= (it-line-wrap it) word-wrap))
                     (let ((prev-x (max (- (it-current-x it) 1) 0)))
                       (restore-it! it backup-it)
                       (set! skip (move-it-in-display-line-to
                                   it -1 prev-x move-to-x))))
                   (set! reached 6))))
               (when (not (= reached 0))
                 (set! max-current-x (max (it-current-x it) max-current-x))
                 (out!)))
              ((and (bufferp (it-object it))
                    (or (= (it-method it) get-from-buffer)
                        (= (it-method it) get-from-stretch))
                    (>= (it-charpos it) to-charpos))
               (set! skip move-pos-match-or-zv))
              (else
               (set! skip (move-it-in-display-line-to
                           it to-charpos -1 move-to-pos))))
             (cond
              ((= skip move-pos-match-or-zv)
               (set! max-current-x (max (it-current-x it) max-current-x))
               (set! reached 8)
               (out!))
              ((= skip move-newline-or-cr)
               (set! max-current-x (max (it-current-x it) max-current-x))
               (when (not (it-overflow-newline-into-fringe? it))
                 (set-it-override-ascent! it -1))
               (set-iterator-to-next it #t)
               (set-it-continuation-lines-width! it 0))
              ((= skip move-line-truncated)
               (set! max-current-x (it-last-visible-x it))
               (set-it-continuation-lines-width! it 0)
               (reseat-at-next-visible-line-start it #f)
               (let ((zv (buffer-zv (current-buffer))))
                 (when (and (not (zero? (logand op move-to-pos)))
                            (or (> (it-charpos it) to-charpos)
                                (and (= (it-charpos it) to-charpos)
                                     (= to-charpos zv)
                                     (or (<= zv 1)
                                         (let ((ch (fetch-char
                                                    (current-buffer)
                                                    (- zv 1))))
                                           (not (and ch
                                                     (char=? ch #\newline)))))
                                     (or (= (it-sp it) 0)
                                         (and (string? (it-string it))
                                              (let ((oi (display-pos-overlay-string-index
                                                         (it-current it))))
                                                (or (< oi 0)
                                                    (and (>= oi 0)
                                                         (>= oi (- (it-n-overlay-strings it)
                                                                   1)))))
                                              (>= (it-string-charpos it)
                                                  (it-end-charpos it)))))))
                   (set! reached 9)
                   (out!))))
              ((= skip move-line-continued)
               (set! max-current-x (it-last-visible-x it))
               (if (= (it-c it) 9)
                   (begin
                     (set-it-continuation-lines-width!
                      it (+ (it-continuation-lines-width it)
                            (it-last-visible-x it)))
                     (when (and (not (= (it-current-x it)
                                        (it-last-visible-x it)))
                                (not (zero? (logand op move-to-vpos)))
                                (zero? (logand op (logior move-to-x move-to-pos))))
                       (set! line-start-x
                             (+ (- (it-current-x it) (it-last-visible-x it))
                                (it-pixel-width it)))
                       (when (it-frame-window-p it)
                         ;; `face->font->space_width`; the face's space
                         ;; advance stands in for the font metric here.
                         (let* ((display (current-display))
                                (attrs (or (realized-face-attributes
                                            display (it-face-id it))
                                           (default-face-attrs)))
                                (space-width (face-text-width
                                              display attrs " ")))
                           (when (< line-start-x space-width)
                             (set! line-start-x
                                   (+ line-start-x
                                      (* (it-tab-width it) space-width))))))
                       (set-iterator-to-next it #f)))
                   (set-it-continuation-lines-width!
                    it (+ (it-continuation-lines-width it)
                          (it-current-x it)))))
              (else
               (error "move_it_to: unexpected skip result" skip)))
             ;; Reset/increment for the next run.
             (set-it-current-x! it line-start-x)
             (set-it-wrap-prefix-width! it 0)
             (set! line-start-x 0)
             (set-it-hpos! it 0)
             (set-it-line-number-produced! it #f)
             (set-it-current-y! it (+ (it-current-y it)
                                      (it-max-ascent it)
                                      (it-max-descent it)))
             (set-it-vpos! it (+ (it-vpos it) 1))
             (set! %last-height (+ (it-max-ascent it)
                                   (it-max-descent it)))
             (set-it-max-ascent! it 0)
             (set-it-max-descent! it 0)
             (loop))))
        ;; out:
        ;; On text terminals, a position in the middle of a
        ;; multi-character glyph displayed on the next line is moved to
        ;; the next line (`xdisp.c:11425`).
        (when (and (not (it-frame-window-p it))
                   (not (zero? (logand op move-to-pos)))
                   (= (it-charpos it) to-charpos)
                   (= (it-what it) it-character)
                   (> (it-nglyphs it) 1)
                   (= (it-line-wrap it) window-wrap)
                   (= (it-current-x it) (- (it-last-visible-x it) 1))
                   (not (= (it-c it) 10))
                   (not (= (it-c it) 9))
                   (%window-end-valid? (it-w it))
                   (< (it-vpos it) (%window-end-vpos (it-w it))))
          (set-it-continuation-lines-width!
           it (+ (it-continuation-lines-width it) (it-current-x it)))
          (set-it-current-x! it 0)
          (set-it-hpos! it 0)
          (set-it-max-ascent! it 0)
          (set-it-max-descent! it 0)
          (set-it-wrap-prefix-width! it 0)
          (set-it-current-y! it (+ (it-current-y it)
                                   (it-max-ascent it)
                                   (it-max-descent it)))
          (set-it-vpos! it (+ (it-vpos it) 1))
          (set! %last-height (+ (it-max-ascent it)
                                (it-max-descent it))))
        max-current-x))

    (define (default-line-pixel-height window)
      ;; GNU Emacs's `default_line_pixel_height` (`xdisp.c:1595`).
      ;; `extra-line-spacing` (the buffer-local property and the frame's
      ;; slot) is not carried this tree, so the default is the frame's
      ;; line height.
      ;;--------------------------------------------------------------
      (frame-char-height (window-frame window)))

    (define (line-bottom-y it)
      ;; GNU Emacs's `line_bottom_y` (`xdisp.c:1511`). May modify IT.
      ;;--------------------------------------------------------------
      (let* ((line-height (+ (it-max-ascent it) (it-max-descent it)))
             (line-top-y (it-current-y it)))
        (when (= line-height 0)
          (cond
           ((not (= %last-height 0))
            (set! line-height %last-height))
           ((< (it-charpos it) (buffer-zv (current-buffer)))
            (move-it-by-lines it 1)
            (set! line-height
                  (if (or (not (= (it-max-ascent it) 0))
                          (not (= (it-max-descent it) 0)))
                      (+ (it-max-ascent it) (it-max-descent it))
                      %last-height)))
           (else
            (let ((row (it-glyph-row it)))
              (set-it-glyph-row! it #f)
              (set-it-what! it it-character)
              (set-it-c! it 32)
              (set-it-char-to-display! it 32)
              (set-it-len! it 1)
              (produce-glyphs it)
              (set! line-height (+ (it-ascent it) (it-descent it)))
              (set-it-glyph-row! it row)))))
        (+ line-top-y line-height)))

    (define (move-it-by-lines it dvpos)
      ;; GNU Emacs's `move_it_by_lines` (`xdisp.c:11506`): move IT by
      ;; DVPOS screen lines; DVPOS 0 means the start of the screen line.
      ;; Bidi is not carried.
      ;;--------------------------------------------------------------
      (cond
       ((= dvpos 0)
        (move-it-vertically-backward it 0)
        (set! %last-height 0))
       ((> dvpos 0)
        (move-it-to it -1 -1 -1 (+ (it-vpos it) dvpos) move-to-vpos)
        (when (not (it-pos-valid-after-move? it))
          (move-it-to it
                      (+ (it-charpos it)
                         (if (it-string-from-display-prop it) 1 0))
                      -1 -1 -1 move-to-pos)))
       (else
        (let* ((ed (current-buffer))
               (begv (buffer-begv ed))
               (zv (buffer-zv ed))
               (frame (it-f it))
               (nchars-per-row
                (quotient (- (it-last-visible-x it) (it-first-visible-x it))
                          (frame-char-width frame)))
               (hit-pos-limit #f)
               (pos-limit 0)
               (start-charpos 0)
               (orig-charpos 0))
          (set! dvpos (+ dvpos (it-vpos it)))
          (set! orig-charpos (it-charpos it))
          (move-it-vertically-backward it 0)
          (set! dvpos (- dvpos (it-vpos it)))
          (set! start-charpos (it-charpos it))
          (if (or (= (it-line-wrap it) truncate) (= nchars-per-row 0))
              (set! pos-limit begv)
              (set! pos-limit (max (+ start-charpos (* dvpos nchars-per-row))
                                   begv)))
          (let loop ((i (- dvpos)))
            (if (and (> i 0) (> (it-charpos it) pos-limit))
                (begin
                  (back-to-previous-visible-line-start it)
                  (loop (- i 1)))
                (when (and (> i 0) (<= (it-charpos it) pos-limit))
                  (set! hit-pos-limit #t))))
          (reseat it (display-pos-pos (it-current it)) #t)
          ;; Move further back if we end up in a string or an image.
          (let loop ()
            (when (not (it-pos-valid-after-move? it))
              (set! dvpos (+ dvpos (it-vpos it)))
              (move-it-vertically-backward it 0)
              (set! dvpos (- dvpos (it-vpos it)))
              (if (not (it-pos-valid-after-move? it))
                  (begin
                    (back-to-previous-visible-line-start it)
                    (reseat it (display-pos-pos (it-current it)) #t)
                    (set! dvpos (- dvpos 1))
                    (loop)))))
          (set-it-current-x! it 0)
          (set-it-hpos! it 0)
          (set-it-wrap-prefix-width! it 0)
          (let ((initial-backup (copy-it it)))
            (let ((it2 (copy-it it)))
              (set-it-vpos! it2 0)
              (set-it-current-y! it2 0)
              (move-it-to it2 start-charpos -1 -1 -1 move-to-pos)
              (set-it-vpos! it (- (it-vpos it) (it-vpos it2)))
              (set-it-current-y! it (- (it-current-y it) (it-current-y it2)))
              (set-it-current-x! it 0)
              (set-it-hpos! it 0)
              (set-it-wrap-prefix-width! it 0)
              (let ((saved-adjusted (copy-it it)))
                (cond
                 ((> (it-vpos it2) (- dvpos))
                  (let ((delta (+ (it-vpos it2) dvpos)))
                    (move-it-to it -1 -1 -1 (+ (it-vpos it) delta)
                                move-to-vpos)
                    (when (or (> (- (it-vpos it)
                                    (it-vpos saved-adjusted))
                                 delta)
                              (= (it-charpos it) orig-charpos))
                      (restore-it! it saved-adjusted))))
                 ((and hit-pos-limit (> pos-limit begv)
                       (< dvpos 0) (< (it-vpos it2) (- dvpos)))
                  (set! dvpos (+ dvpos (it-vpos it2)))
                  (restore-it! it initial-backup)
                  (let loop ((i (- dvpos)))
                    (when (> i 0)
                      (back-to-previous-visible-line-start it)
                      (set-it-vpos! it (- (it-vpos it) 1))
                      (loop (- i 1))))
                  (reseat-1 it (display-pos-pos (it-current it)) #t))
                 (else
                  (restore-it! it initial-backup))))))))))

    (define (move-it-vertically-backward it dy)
      ;; GNU Emacs's `move_it_vertically_backward` (`xdisp.c:11276`).
      ;; Move IT backward by DY pixels; DY 0 moves to the start of the
      ;; screen line or BEGV.
      ;;--------------------------------------------------------------
      (let ((nchars-per-row
             (quotient (- (it-last-visible-x it) (it-first-visible-x it))
                       (frame-char-width (it-f it)))))
        (let move-further-back ((dy dy))
          (let* ((ed (current-buffer))
                 (begv (buffer-begv ed))
                 (start-pos (it-charpos it))
                 (nlines (max 1 (quotient dy (default-line-pixel-height
                                              (it-window it)))))
                 (pos-limit
                  (if (or (= (it-line-wrap it) truncate)
                          (= nchars-per-row 0))
                      begv
                      (max (- start-pos (* nlines nchars-per-row)) begv))))
            (let loop ((n nlines))
              (when (and (> n 0) (> (it-charpos it) pos-limit))
                (back-to-previous-visible-line-start it)
                (loop (- n 1))))
            (reseat-1 it (display-pos-pos (it-current it)) #t)
            (set-it-wrap-prefix-width! it 0)
            (set-it-current-x! it 0)
            (set-it-hpos! it 0)
            (set-it-continuation-lines-width! it 0)
            (let* ((backup-a (copy-it it))
                   (it2 (copy-it it))
                   (to-pos start-pos))
              (set-it-max-ascent! it2 0)
              (set-it-max-descent! it2 0)
              (let loop ()
                (move-it-to it2 to-pos -1 -1 (+ (it-vpos it2) 1)
                            (if (> to-pos 0)
                                (logior move-to-pos move-to-vpos)
                                move-to-vpos))
                (when (>= (it-charpos it2) start-pos)
                  (set! to-pos -1))
                (let ((stop?
                       (or (it-pos-valid-after-move? it2)
                           (and (= (it-method it2) get-from-string)
                                (= (it-charpos it2) start-pos)
                                (> (it-string-charpos it2) 0)
                                (let ((str (it-string it2)))
                                  (and (string? str)
                                       (< (- (it-string-charpos it2) 1)
                                          (string-length str))
                                       (char=? (string-ref
                                                str
                                                (- (it-string-charpos it2) 1))
                                               #\newline)))))))
                  (unless stop? (loop))))
              (let* ((it3 (copy-it it2)))
                (move-it-to it2 start-pos -1 -1 -1 move-to-pos)
                (let ((h (- (it-current-y it2) (it-current-y it))))
                  (let ((nlines (- (it-vpos it2) (it-vpos it))))
                    (set-it-vpos! it (- (it-vpos it) nlines))
                    (set-it-current-y! it (- (it-current-y it) h))
                    (if (= dy 0)
                        (begin
                          (restore-it! it backup-a)
                          (when (> nlines 0)
                            (move-it-by-lines it nlines))
                          ;; Bidi-only repositioning omitted.
                          #t)
                        (let* ((target-y (+ (it-current-y it) h (- dy)))
                               (y0 (it-current-y it3)))
                          (set! %last-height 0)
                          (let* ((y1 (line-bottom-y it3))
                                 (line-height (- y1 y0)))
                            (restore-it! it backup-a)
                            (cond
                             ((and (< target-y (it-current-y it))
                                   (> (- (it-current-y it) target-y)
                                      (min (window-box-height (it-window it))
                                           (quotient (* line-height 2) 3)))
                                   (> (it-charpos it) begv))
                              (move-further-back
                               (- (it-current-y it) target-y)))
                             ((and (>= target-y (+ (it-current-y it)
                                                   line-height))
                                   (< (it-charpos it) (buffer-zv ed)))
                              (if (not (it-frame-window-p it))
                                  (move-it-vertically
                                   it (- target-y (it-current-y it)))
                                  (let ((last-pos (copy-it it))
                                        (last-y (it-current-y it))
                                        (last-vpos (it-vpos it)))
                                    (let loop ()
                                      (move-it-by-lines it 1)
                                      (when (and (> target-y (it-current-y it))
                                                 (< (it-charpos it)
                                                    (buffer-zv ed)))
                                        (loop)))
                                    (when (> (it-current-y it) target-y)
                                      (reseat it
                                              (display-pos-pos (it-current last-pos))
                                              #t)
                                      (set-it-current-y! it last-y)
                                      (set-it-vpos! it last-vpos)))))
                             (else #t)))))))))))))

    (define (move-it-vertically it dy)
      ;; GNU Emacs's `move_it_vertically` (`xdisp.c:11463`): move IT by
      ;; DY pixels; negative moves backward, 0 to the line start.
      ;;--------------------------------------------------------------
      (if (<= dy 0)
          (move-it-vertically-backward it (- dy))
          (let ((ed (current-buffer))
                (zv (buffer-zv (current-buffer))))
            (move-it-to it zv -1 (+ (it-current-y it) dy) -1
                        (logior move-to-pos move-to-y))
            (when (and (= (it-charpos it) zv)
                       (> zv (buffer-begv ed))
                       (let ((ch (fetch-char ed (- zv 1))))
                         (not (and ch (char=? ch #\newline)))))
              (move-it-by-lines it 0)))))

    (define (window-hscroll-limited window frame)
      ;; GNU Emacs's `window_hscroll_limited` (`xdisp.c:1650`): limit an
      ;; enormous hscroll so the iterator's pixel x's do not overflow.
      ;;--------------------------------------------------------------
      (let* ((hscroll (%window-hscroll window))
             (window-text-width (window-box-width window))
             (colwidth (frame-char-width frame))
             (limit (- (quotient (- #x7fffffff window-text-width)
                                 colwidth)
                       1)))
        (if (> hscroll limit) limit hscroll)))

    (define (string-from-display-spec spec)
      ;; GNU Emacs's `string_from_display_spec` (`xdisp.c:1626`): the
      ;; first string in a display specification, or the spec itself.
      ;;--------------------------------------------------------------
      (if (vector? spec)
          (let loop ((i 0))
            (if (< i (vector-length spec))
                (let ((el (vector-ref spec i)))
                  (if (string? el) el (loop (+ i 1))))
                spec))
          (let loop ((s spec))
            (if (pair? s)
                (if (string? (car s)) (car s) (loop (cdr s)))
                s))))

    (define (in-ellipses-for-invisible-text-p pos window)
      ;; GNU Emacs's `in_ellipses_for_invisible_text_p` (`xdisp.c:3948`):
      ;; whether POS names an ellipsis displayed for invisible text.
      ;;--------------------------------------------------------------
      (let ((charpos (display-pos-pos pos)))
        (and (>= (display-pos-dpvec-index pos) 0)
             (< (display-pos-overlay-string-index pos) 0)
             (< (display-pos-string-pos pos) 0)
             (> charpos (buffer-begv (current-buffer)))
             (let ((prop (get-char-property charpos 'invisible window)))
               (and (= (text-prop-means-invisible prop (current-buffer)) 0)
                    (let ((prev (get-char-property (- charpos 1)
                                                   'invisible window)))
                      (= (text-prop-means-invisible prev (current-buffer))
                         2)))))))

    (define (%string-has-newline? string)
      (let loop ((i 0))
        (and (< i (string-length string))
             (or (char=? (string-ref string i) #\newline)
                 (loop (+ i 1))))))

    (define (init-from-display-pos it window pos)
      ;; GNU Emacs's `init_from_display_pos` (`xdisp.c:3985`): initialize
      ;; IT from a saved display position (overlay string, display-vector
      ;; index, ellipsis position). Value is false when the overlay
      ;; strings at POS include newlines. Bidi is omitted.
      ;;--------------------------------------------------------------
      (let* ((charpos (display-pos-pos pos))
             (overlay-strings-with-newlines #f))
        (init-iterator it window
                       (if (in-ellipses-for-invisible-text-p pos window)
                           (- charpos 1)
                           charpos)
                       #f 'default)
        ;; Scan the current overlay-string chunk for embedded newlines.
        (let loop ((i 0))
          (when (and (< i (it-n-overlay-strings it))
                     (< i overlay-string-chunk-size))
            (let ((s (vector-ref (it-overlay-strings it) i)))
              (if (and (string? s) (%string-has-newline? s))
                  (set! overlay-strings-with-newlines #t)
                  (loop (+ i 1))))))
        ;; If position is within an overlay string, set up IT to the
        ;; right overlay string.
        (when (>= (display-pos-overlay-string-index pos) 0)
          (when (= (it-method it) get-from-image)
            (it-pop! it))
          (let ((oi (display-pos-overlay-string-index pos)))
            (when (>= oi overlay-string-chunk-size)
              (let ((n (quotient oi overlay-string-chunk-size)))
                (set-display-pos-overlay-string-index!
                 (it-current it) 0)
                (let loop ((n n))
                  (when (> n 0)
                    (load-overlay-strings it 0)
                    (set-display-pos-overlay-string-index!
                     (it-current it)
                     (+ (display-pos-overlay-string-index (it-current it))
                        overlay-string-chunk-size))
                    (loop (- n 1))))))
            (set-display-pos-overlay-string-index! (it-current it) oi)
            (let ((str (vector-ref (it-overlay-strings it)
                                   (modulo oi overlay-string-chunk-size))))
              (set-it-string! it str)
              (set-display-pos-string-pos!
               (it-current it) (display-pos-string-pos pos))
              (set-it-method! it get-from-string)
              (set-it-end-charpos! it (string-length str)))))
        ;; Recorded position in a display-property string.
        (when (>= (display-pos-string-pos pos) 0)
          (set-display-pos-string-pos!
           (it-current it) (display-pos-string-pos pos)))
        ;; Restore position in display-vector translations.
        (when (>= (display-pos-dpvec-index pos) 0)
          (when (not (it-dpvec it))
            (get-next-display-element it))
          (set-display-pos-dpvec-index!
           (it-current it) (display-pos-dpvec-index pos)))
        (not overlay-strings-with-newlines)))

    (define (init-to-row-start it window row)
      ;; GNU Emacs's `init_to_row_start` (`xdisp.c:4132`): "Initialize IT
      ;; for stepping through current_buffer in window W starting at
      ;; ROW->start." CHECK_IT is a debug assertion with no counterpart.
      ;;--------------------------------------------------------------
      (init-from-display-pos it window (glyph-row-start row))
      (set-it-start! it (copy-display-pos (glyph-row-start row)))
      (set-it-continuation-lines-width!
       it (glyph-row-continuation-lines-width row))
      it)

    (define (init-to-row-end it window row)
      ;; GNU Emacs's `init_to_row_end` (`xdisp.c:4148`): "Initialize IT
      ;; for stepping through current_buffer in window W starting in the
      ;; line following ROW, i.e. starting at ROW->end. Value is false if
      ;; there are overlay strings with newlines at ROW's end position,
      ;; or if the following row begins with bidi-reordered characters
      ;; that could be composed." Bidi and composition are not carried,
      ;; so the C's second refusal cannot arise; the
      ;; `get_next_display_element` call is kept because it sets up the
      ;; iterator's next element.
      ;;--------------------------------------------------------------
      (let ((success #f))
        (when (init-from-display-pos it window (glyph-row-end row))
          (if (glyph-row-continued? row)
              (set-it-continuation-lines-width!
               it (+ (glyph-row-continuation-lines-width row)
                     (glyph-row-pixel-width row))))
          (get-next-display-element it)
          (set! success #t))
        success))

    (define (%pos-visible-row-x it)
      ;; `it->glyph_row->x` in `pos_visible_p`; a window whose desired
      ;; matrix has not been made yet has no row (the C always has one).
      ;;--------------------------------------------------------------
      (let ((row (it-glyph-row it)))
        (if row (glyph-row-x row) 0)))

    (define (pos-visible-p window charpos)
      ;; GNU Emacs's `pos_visible_p` (`xdisp.c:1693`): whether the buffer
      ;; position CHARPOS is visible in WINDOW, and the glyph's pixel
      ;; geometry. CHARPOS is -1 for "no buffer position" (the C's
      ;; negative; `pos-visible-in-window-p` passes it for POS t). The
      ;; value is `#f` when not visible, otherwise the C's output
      ;; parameters as `(X Y RTOP RBOT ROWH VPOS)`.
      ;;
      ;; Named departures: mode-line, tab-line and header-line heights
      ;; are this renderer's row heights (there are no per-window
      ;; `mode_line_height` fields and `display_mode_line` is not called
      ;; from here); line numbers, bidi and composition are not carried.
      ;;--------------------------------------------------------------
      (let* ((frame (window-frame window))
             (display (current-display)))
        (if (not (frame-output frame))
            #f
            (with-current-buffer (window-buffer window)
              (let* ((ed (current-buffer))
                     (begv (buffer-begv ed))
                     (zv (buffer-zv ed))
                     (top (let ((s (window-start window)))
                            (if (or (> s zv) (< s begv)) begv s)))
                     (tab-line-px (* (if (window-wants-tab-line window) 1 0)
                                     (frame-char-height frame)))
                     (window-top-y tab-line-px))
                (if (and (>= charpos 0) (> top charpos))
                    #f
                    (let* ((it (make-it))
                           (visible-p #f)
                           (x 0) (y 0) (rtop 0) (rbot 0) (rowh 0) (vpos 0))
                      (start-display it window top)
                      (move-it-to it charpos -1
                                  (- (it-last-visible-y it) 1) -1
                                  (logior (if (>= charpos 0) move-to-pos 0)
                                          move-to-y))
                      (if (and (>= charpos 0)
                               (>= (it-charpos it) charpos))
                          ;; We have reached CHARPOS, or passed it.
                          (let ((top-x (it-current-x it))
                                (top-y (it-current-y it))
                                (save-it (copy-it it))
                                (bottom-y 0))
                            (set! %last-height 0)
                            (set! bottom-y (line-bottom-y it))
                            (set! visible-p
                                  (if (< top-y window-top-y)
                                      (> bottom-y window-top-y)
                                      (if (< top-y (it-last-visible-y it))
                                          #t #f)))
                            (restore-it! it save-it)
                            (when visible-p
                              (cond
                               ((= (it-method it) get-from-display-vector)
                                ;; We stopped on the last glyph of a display
                                ;; vector. Try and recompute.
                                (if (or (< charpos 2) (>= top charpos))
                                    (set! top-x (%pos-visible-row-x it))
                                    (let* ((it2 (make-it))
                                           (it2-prev #f))
                                      (start-display it2 window top)
                                      (set-it-glyph-row! it2 #f)
                                      (move-it-to it2 (- charpos 1)
                                                  -1 -1 -1 move-to-pos)
                                      (if (not (= (it-charpos it2)
                                                  (- charpos 1)))
                                          (set! it2-prev (copy-it it2))
                                          (let loop ()
                                            (get-next-display-element it2)
                                            (produce-glyphs it2)
                                            (set! it2-prev (copy-it it2))
                                            (set-iterator-to-next it2 #t)
                                            (if (and (= (it-method it2)
                                                        get-from-display-vector)
                                                     (< (it-charpos it2)
                                                        charpos))
                                                (loop))))
                                      (if (or (it-at-end-of-line? it2-prev)
                                              (> (it-current-x it2-prev)
                                                 (it-last-visible-x it2-prev)))
                                          (set! top-x (%pos-visible-row-x it))
                                          (begin
                                            (set! top-x (it-current-x it2-prev))
                                            (set! top-y (it-current-y it2-prev)))))))
                               ((not (= (it-charpos it) charpos))
                                ;; We have overshot PT because it is covered
                                ;; by a display property that replaces the
                                ;; text it covers.
                                (let* ((cpos charpos)
                                       (spec (get-char-property cpos 'display))
                                       (string (string-from-display-spec spec))
                                       (newline-in-string
                                        (and (string? string)
                                             (%string-has-newline? string)))
                                       (replacing-spec-p
                                        (and (not (emacs-nil? spec))
                                             (not (zero?
                                                   (handle-display-spec
                                                    #f spec #f #f cpos cpos 0
                                                    (it-frame-window-p it)))))))
                                  (when replacing-spec-p
                                    (let* ((endpos (next-single-char-property-change
                                                    cpos 'display))
                                           (startpos (previous-single-char-property-change
                                                      endpos 'display))
                                           (start startpos)
                                           (it3 (make-it)))
                                      (start-display it3 window top)
                                      (when (> start top)
                                        (move-it-to it3 (- start 1)
                                                    -1 -1 -1 move-to-pos))
                                      (if (and (= (it-method it3) get-from-buffer)
                                               (let ((ch (fetch-char
                                                          (current-buffer)
                                                          (it-charpos it3))))
                                                 (or (= (it-c it3) 10)
                                                     (and ch
                                                          (char=? ch #\newline)))))
                                          (move-it-by-lines it3 1)
                                          (if (= (move-it-in-display-line-to
                                                  it3 -1
                                                  (+ (it-current-x it3)
                                                     (it-pixel-width it3))
                                                  move-to-x)
                                                 move-line-continued)
                                              (begin
                                                (move-it-by-lines it3 1)
                                                (if (= (it-line-wrap it3) word-wrap)
                                                    (move-it-by-lines it3 -1)))))
                                      (set! top-y (it-current-y it3))
                                      (start-display it3 window top)
                                      (set-it-glyph-row! it3 #f)
                                      (move-it-to it3 -1 0 top-y -1
                                                  (logior move-to-x move-to-y))
                                      (let ((it3-moved #f)
                                            (top-x-before-string
                                             (it-current-x it3)))
                                        (let loop ()
                                          (when (get-next-display-element it3)
                                            (if (not (eq? (it-object it3) string))
                                                (set! top-x-before-string
                                                      (it-current-x it3)))
                                            (produce-glyphs it3)
                                            (if (or (>= (it-charpos it3) charpos)
                                                    (it-at-end-of-line? it3))
                                                #t
                                                (begin
                                                  (set! it3-moved #t)
                                                  (set-iterator-to-next it3 #f)
                                                  (loop)))))
                                        (set! top-x
                                              (- (it-current-x it3)
                                                 (it-pixel-width it3)))
                                        (if (and it3-moved newline-in-string
                                                 (not (= (it-charpos it3) charpos))
                                                 (eq? (it-object it3) string))
                                            (set! top-x top-x-before-string))))))))
                              (set! x top-x)
                              (if (and (= (it-ascent it) 0)
                                       (= (it-what it) it-image)
                                       (not (= (it-method it) get-from-image))
                                       (< (it-image-id it) 0)
                                       (> (it-max-ascent it) 0))
                                  (set! y (max top-y window-top-y))
                                  (set! y (max (+ top-y
                                                  (max 0 (- (it-max-ascent it)
                                                            (it-ascent it))))
                                               window-top-y)))
                              (set! rtop (max 0 (- window-top-y top-y)))
                              (set! rbot (max 0 (- bottom-y (it-last-visible-y it))))
                              (set! rowh (max 0 (- (min bottom-y
                                                        (it-last-visible-y it))
                                                   (max top-y window-top-y))))
                              (set! vpos (it-vpos it))))
                          ;; Either we were asked to provide info about
                          ;; WINDOW_END, or CHARPOS is in the partially
                          ;; visible glyph row at end of window.
                          (let ((it2 (copy-it it)))
                            (if (and (< (it-charpos it) zv)
                                     (let ((ch (fetch-char ed (it-charpos it))))
                                       (and ch (not (char=? ch #\newline)))))
                                (move-it-by-lines it 1)
                                #f)
                            (if (or (< charpos (it-charpos it))
                                    (and (= (it-what it) it-eob)
                                         (= charpos (it-charpos it))))
                                (begin
                                  (set! visible-p #t)
                                  (move-it-to it2 charpos -1 -1 -1 move-to-pos)
                                  (set! x (it-current-x it2))
                                  (if (and (= (it-ascent it2) 0)
                                           (= (it-what it2) it-image)
                                           (not (= (it-method it2) get-from-image))
                                           (< (it-image-id it2) 0)
                                           (> (it-max-ascent it2) 0))
                                      (set! y (it-current-y it2))
                                      (set! y (+ (it-current-y it2)
                                                 (it-max-ascent it2)
                                                 (- (it-ascent it2)))))
                                  (set! rtop (max 0 (- (it-current-y it2))))
                                  (let ((bottom (+ (it-current-y it2)
                                                   (it-max-ascent it2)
                                                   (it-max-descent it2))))
                                    (set! rbot (max 0 (- bottom
                                                         (it-last-visible-y it))))
                                    (set! rowh (max 0 (- (min bottom
                                                              (it-last-visible-y it))
                                                         (max (max (it-current-y it2)
                                                                   tab-line-px)
                                                              0)))))
                                  (set! vpos (it-vpos it2))))))
                      (if visible-p
                          (let ((hs (or (%window-hscroll window) 0)))
                            (when (> hs 0)
                              (set! x (- x (* (window-hscroll-limited window frame)
                                              (frame-char-width frame)))))
                            (list x y rtop rbot rowh vpos))
                          #f))))))))

    (define (start-display it window pos)
      ;; GNU Emacs's `start_display` (`xdisp.c:3846`): initialize IT for
      ;; stepping through the current buffer in WINDOW starting at POS.
      ;; Header lines are not carried, so the first vpos is the tab
      ;; line's row. Bidi is omitted.
      ;;--------------------------------------------------------------
      (let* ((matrix (window-desired-matrix window))
             (first-vpos (if (window-wants-tab-line window) 1 0))
             (row (and matrix (glyph-matrix-row-ref matrix first-vpos))))
        (init-iterator it window pos row 'default)
        (set-it-first-vpos! it first-vpos)
        (when (not (= (it-line-wrap it) truncate))
          (let* ((method (it-method it))
                 (ed (current-buffer))
                 (start-at-line-beg-p
                  (or (= pos (buffer-begv ed))
                      (let ((ch (fetch-char ed (- pos 1))))
                        (and ch (char=? ch #\newline))))))
            (when (not start-at-line-beg-p)
              (let ((first-y (it-current-y it))
                    (it2 #f)
                    (continuation-width 0))
                (when (not (= method get-from-buffer))
                  (set! it2 (copy-it it)))
                (reseat-at-previous-visible-line-start it)
                (move-it-to it pos -1 -1 -1 move-to-pos)
                (let ((new-x (+ (it-current-x it) (it-pixel-width it))))
                  (cond
                   ((and (> (it-current-x it) 0)
                         (not (= (it-line-wrap it) truncate))
                         (or (> new-x (it-last-visible-x it))
                             (and (= new-x (it-last-visible-x it))
                                  (it-frame-window-p it)
                                  (> (window-right-fringe-width window) 0))))
                    (when (and (or (>= (display-pos-dpvec-index
                                        (it-current it))
                                       0)
                                   (>= (display-pos-overlay-string-index
                                        (it-current it))
                                       0))
                               (not (= (it-c it) 10)))
                      (set-iterator-to-next it #t)
                      (move-it-in-display-line-to it -1 -1 0))
                    (set-it-continuation-lines-width!
                     it (+ (it-continuation-lines-width it)
                           (it-current-x it))))
                   ((>= (display-pos-dpvec-index (it-current it)) 0)
                    (set-display-pos-dpvec-index! (it-current it) 0))))
                (set! continuation-width (it-continuation-lines-width it))
                (when (not (= method get-from-buffer))
                  (restore-it! it it2)
                  (set-it-continuation-lines-width! it continuation-width))
                (set-it-max-ascent! it 0)
                (set-it-max-descent! it 0)
                (set-it-max-phys-ascent! it 0)
                (set-it-max-phys-descent! it 0)
                (set-it-current-y! it first-y)
                (set-it-vpos! it 0)
                (set-it-current-x! it 0)
                (set-it-hpos! it 0)
                (set-it-wrap-prefix-width! it 0)))))))

    (define (partial-line-height it-origin)
      ;; GNU Emacs's `partial_line_height` (`xdisp.c:11651`): pixel height
      ;; of the part of the last visible line below `last_visible_y`.
      ;; `long_line_optimizations_p` is not carried.
      ;;--------------------------------------------------------------
      (let ((it (copy-it it-origin))
            (partial-height 0))
        (move-it-to it (buffer-zv (current-buffer)) -1
                    (it-last-visible-y it) -1
                    (logior move-to-pos move-to-y))
        (if (= (it-what it) it-eob)
            (let ((vis-height (- (it-last-visible-y it)
                                 (it-current-y it)))
                  (height (+ (it-ascent it) (it-descent it))))
              (set! partial-height (if (< vis-height height) vis-height 0)))
            (let ((last-line-y (it-current-y it)))
              (move-it-by-lines it 1)
              (set! partial-height
                    (if (> (it-current-y it) (it-last-visible-y it))
                        (- (it-last-visible-y it) last-line-y)
                        0))))
        partial-height))

    (define (fast-move-it-horizontally it nchars)
      ;; GNU Emacs's `fast_move_it_horizontally` (`xdisp.c:11697`):
      ;; approximate horizontal skip for long truncated lines.
      ;; Byte positions are the same as character positions here.
      ;;--------------------------------------------------------------
      (let* ((ed (current-buffer))
             (zv (buffer-zv ed))
             (begv (buffer-begv ed))
             (here (it-charpos it)))
        (let-values (((nl-pos _found)
                      (find-newline ed here 1 #f)))
          (let ((move-result move-undefined)
                (new-pos 0))
            (if (> (- nl-pos here) nchars)
                (begin
                  (set! new-pos (+ here nchars))
                  (set! move-result move-x-reached))
                (let ((ch (and (> nl-pos begv)
                               (fetch-char ed (- nl-pos 1)))))
                  (if (or (< nl-pos zv)
                          (and (> nl-pos begv)
                               ch (char=? ch #\newline)))
                      (begin
                        (set! nl-pos (- nl-pos 1))
                        (set! move-result move-newline-or-cr))
                      (set! move-result move-pos-match-or-zv))
                  (set! new-pos nl-pos)))
            (reseat it new-pos #f)
            move-result))))

    ;;----------------------------------------------------------------
    ;; Cursor placement from the glyph matrix (`set_cursor_from_row`)
    ;;----------------------------------------------------------------

    (define (single-display-spec-string-p prop string)
      ;; GNU Emacs's `single_display_spec_string_p` (`xdisp.c:6680`):
      ;; whether the display specification PROP displays exactly STRING,
      ;; skipping a leading `when FORM' and a `(margin LOCATION ...)'
      ;; wrapper. The comparison is `eq?`, as the C's `EQ` compares the
      ;; glyph's string object with the property's.
      ;;--------------------------------------------------------------
      (cond
       ((eq? prop string) #t)
       (else
        (let* ((p1 (if (and (pair? prop) (eq? (car prop) 'when))
                       (let ((rest (cdr prop)))
                         (if (pair? rest)
                             (cons 'ok (cdr rest))
                             #f))
                       (cons 'ok prop))))
          (if (not p1)
              #f
              (let ((p (cdr p1)))
                (if (and (pair? p) (eq? (car p) 'margin))
                    (let* ((rest (cdr p))
                           (rest2 (and (pair? rest) (cdr rest))))
                      (if (and (pair? rest) (pair? rest2))
                          (or (eq? rest2 string)
                              (and (pair? rest2) (eq? (car rest2) string)))
                          #f))
                    (or (eq? p string)
                        (and (pair? p) (eq? (car p) string))))))))))

    (define (display-prop-string-p prop string)
      ;; GNU Emacs's `display_prop_string_p` (`xdisp.c:6724`): "Return
      ;; true if STRING appears in the `display' property PROP." A cons
      ;; that is neither a `when' form nor a `((margin ...) ...)' spec is
      ;; a list of sub-properties; a vector is a vector of them.
      ;;--------------------------------------------------------------
      (cond
       ((and (pair? prop)
             (not (eq? (car prop) 'when))
             (not (and (pair? (car prop))
                       (eq? (car (car prop)) 'margin))))
        (let loop ((p prop))
          (cond ((not (pair? p)) #f)
                ((single-display-spec-string-p (car p) string) #t)
                (else (loop (cdr p))))))
       ((vector? prop)
        (let loop ((i 0))
          (cond ((>= i (vector-length prop)) #f)
                ((single-display-spec-string-p (vector-ref prop i) string) #t)
                (else (loop (+ i 1))))))
       (else (single-display-spec-string-p prop string))))

    (define (string-buffer-position-lim string from to back-p)
      ;; GNU Emacs's `string_buffer_position_lim` (`xdisp.c:6755`): "Look
      ;; for STRING in overlays and text properties in the current
      ;; buffer, between character positions FROM and TO (excluding TO).
      ;; ... Value is the first character position where STRING was
      ;; found, or zero if it wasn't found before hitting TO."
      ;;--------------------------------------------------------------
      (let* ((ed (current-buffer))
             (begv (buffer-begv ed))
             (zv (buffer-zv ed))
             (pos (max from begv))
             (limit (if back-p (max to begv) (min to zv)))
             (found #f))
        (if (not back-p)
            (let loop ()
              (when (and (not found) (not (= pos limit)))
                (let ((prop (get-char-property pos 'display ed)))
                  (if (and (not (emacs-nil? prop))
                           (display-prop-string-p prop string))
                      (set! found #t)
                      (begin
                        (set! pos (next-single-char-property-change
                                   pos 'display ed limit))
                        (loop))))))
            (let loop ()
              (when (and (not found) (not (= pos limit)))
                (let ((prop (get-char-property pos 'display ed)))
                  (if (and (not (emacs-nil? prop))
                           (display-prop-string-p prop string))
                      (set! found #t)
                      (begin
                        (set! pos (previous-single-char-property-change
                                   pos 'display ed limit))
                        (loop)))))))
        (if found pos 0)))

    (define (string-buffer-position string around-charpos)
      ;; GNU Emacs's `string_buffer_position` (`xdisp.c:6810`):
      ;; "Determine which buffer position in current buffer STRING comes
      ;; from. AROUND_CHARPOS is an approximate position where it could
      ;; come from. Value is the buffer position or 0 if it couldn't be
      ;; determined."
      ;;--------------------------------------------------------------
      (let* ((ed (current-buffer))
             (zv (buffer-zv ed))
             (begv (buffer-begv ed))
             (forward-limit (min (+ around-charpos 1000) zv))
             (found (string-buffer-position-lim string around-charpos
                                                forward-limit #f)))
        (if (not (= found 0))
            found
            (let ((backward-limit (max (- around-charpos 1000) begv)))
              (string-buffer-position-lim string around-charpos
                                          backward-limit #t)))))

    (define (cursor-row-p row . rest)
      ;; GNU Emacs's `cursor_row_p` (`xdisp.c:25077`): "Return true if
      ;; glyph row ROW is a good candidate for displaying the cursor."
      ;; This tree's redisplay does not set the buffer point to the
      ;; window's point while building a window's rows, so the point is
      ;; an optional argument; without one the current buffer's point is
      ;; read, as `PT` is in C.
      ;;--------------------------------------------------------------
      (let ((pt (if (pair? rest)
                    (car rest)
                    (buffer-pt (current-buffer)))))
        (glyph-row-for-charpos-p row pt)))

    (define (set-cursor-from-row window row matrix delta delta-bytes dy dvpos)
      ;; GNU Emacs's `set_cursor_from_row` (`xdisp.c:18634`): "Set the
      ;; cursor in window W to the glyph in ROW that corresponds to PT."
      ;;
      ;; This is the left-to-right path of the C function. Bidi
      ;; reordering is not carried anywhere in this tree, so no row is
      ;; reversed and the `row->reversed_p` branches are omitted; the
      ;; `this_line_*` statics the C sets for the selected window are
      ;; left to the `try_cursor_movement`/`redisplay_internal`
      ;; optimisation that is not ported yet. `window`'s own point is
      ;; this window's `PT` (the C has temporarily set PT to `w->pointm`
      ;; for a window that is not the selected one).
      ;;--------------------------------------------------------------
      (call/cc
       (lambda (return)
         (let* ((vec (glyph-row-glyphs row))
                (used (glyph-row-used row))
                (end used)
                (glyphs-end used)
                (glyph 0)
                (x (glyph-row-x row))
                (ed (current-buffer))
                (pt (min (buffer-zv ed)
                         (max (buffer-begv ed) (window-point window))))
                (pt-old (- pt delta))
                (last-pos (+ (glyph-row-minpos row) delta))
                (pos-before (+ (glyph-row-minpos row) delta))
                (pos-after (+ (glyph-row-maxpos row) delta))
                (glyph-before -1)
                (glyph-after end)
                (cursor #f)
                (match-with-avoid-cursor #f)
                (string-seen #f)
                (bpos-max pos-before)
                (bpos-min pos-after)
                (bpos-covered 0)
                (string-from-text-prop #f))
           (if (glyph-row-mode-line? row)
               #f
               (begin
                 ;; Skip over glyphs not having an object at the start
                 ;; and the end of the row. These are special glyphs
                 ;; like truncation marks on terminal frames.
                 (when (glyph-row-displays-text? row)
                   (let loop ()
                     (when (and (< glyph end)
                                (emacs-nil? (glyph-object (vector-ref vec glyph)))
                                (< (glyph-charpos (vector-ref vec glyph)) 0))
                       (set! x (+ x (glyph-pixel-width (vector-ref vec glyph))))
                       (set! glyph (+ glyph 1))
                       (loop)))
                   (let loop ()
                     (when (and (> end glyph)
                                (emacs-nil? (glyph-object (vector-ref vec (- end 1))))
                                (<= (glyph-charpos (vector-ref vec (- end 1))) 0))
                       (set! end (- end 1))
                       (loop)))
                   (set! glyph-before (- glyph 1))
                   (set! glyph-after end))
                 ;; Step 1: find the glyph whose character position
                 ;; corresponds to point, or the two closest glyphs.
                 (let ((stopped #f))
                   (let loop ()
                     (when (and (not stopped)
                                (< glyph end)
                                (not (emacs-nil? (glyph-object
                                                  (vector-ref vec glyph)))))
                       (let* ((g (vector-ref vec glyph))
                              (obj (glyph-object g)))
                         (cond
                          ((bufferp obj)
                           (let ((dpos (- (glyph-charpos g) pt-old)))
                             (when (> (glyph-charpos g) bpos-max)
                               (set! bpos-max (glyph-charpos g)))
                             (when (< (glyph-charpos g) bpos-min)
                               (set! bpos-min (glyph-charpos g)))
                             (if (not (glyph-avoid-cursor? g))
                                 (cond
                                  ((= dpos 0)
                                   (set! match-with-avoid-cursor #f)
                                   (set! stopped #t))
                                  ((and (< dpos 0)
                                        (> dpos (- pos-before pt-old)))
                                   (set! pos-before (glyph-charpos g))
                                   (set! glyph-before glyph))
                                  ((and (> dpos 0)
                                        (< dpos (- pos-after pt-old)))
                                   (set! pos-after (glyph-charpos g))
                                   (set! glyph-after glyph))
                                  (else #f))
                                 (when (= dpos 0)
                                   (set! match-with-avoid-cursor #t)))))
                          ((and (string? obj) (not (glyph-avoid-cursor? g)))
                           (let* ((glyph-pos (glyph-charpos g))
                                  (chprop (get-char-property
                                           glyph-pos 'cursor obj)))
                             (if (not (emacs-nil? chprop))
                                 (let ((prop-pos
                                        (string-buffer-position-lim
                                         obj pos-before pos-after #f)))
                                   (when (>= prop-pos pos-before)
                                     (set! bpos-max prop-pos))))
                             (if (and (integer? chprop) (exact? chprop))
                                 (begin
                                   (set! bpos-covered (+ bpos-max chprop))
                                   (if (and (<= bpos-max pt-old)
                                            (>= bpos-covered pt-old))
                                       (begin
                                         (set! cursor glyph)
                                         (set! stopped #t))
                                       (set! string-seen #t)))
                                 (set! string-seen #t))))
                          (else #f))
                         (unless stopped
                           (set! x (+ x (glyph-pixel-width g)))
                           (set! glyph (+ glyph 1))
                           (loop))))))
                 ;; Step 2: if no exact match for point, find a proper
                 ;; place among the glyphs between GLYPH-BEFORE and
                 ;; GLYPH-AFTER.
                 (if (not (or (and (>= glyph 0)
                                   (< glyph glyphs-end)
                                   (bufferp (glyph-object (vector-ref vec glyph)))
                                   (= (glyph-charpos (vector-ref vec glyph))
                                      pt-old))
                              (and (<= bpos-max pt-old)
                                   (<= pt-old bpos-covered))))
                     (let* ((cur-glyph (and (>= glyph 0)
                                            (< glyph (vector-length vec))
                                            (vector-ref vec glyph)))
                            (cur-obj (and cur-glyph (glyph-object cur-glyph)))
                            (empty-line-p
                             (and (< glyph glyphs-end)
                                  (emacs-nil? cur-obj)
                                  (> (glyph-charpos cur-glyph) 0)
                                  (not (or (glyph-row-continued? row)
                                           (glyph-row-truncated-on-right? row))))))
                       (cond
                        ((and (glyph-row-ends-in-ellipsis? row)
                              (= pos-after last-pos))
                         (let ((ellipsis-pos
                                (glyph-charpos (vector-ref vec (- glyph 1)))))
                           (let loop ()
                             (when (and (> glyph 0)
                                        (= (glyph-charpos
                                            (vector-ref vec (- glyph 1)))
                                           ellipsis-pos))
                               (set! glyph (- glyph 1))
                               (set! x (- x (glyph-pixel-width
                                             (vector-ref vec glyph))))
                               (loop)))
                           (set! x (+ x (glyph-pixel-width
                                         (vector-ref vec glyph))))
                           (set! glyph (+ glyph 1))))
                        (match-with-avoid-cursor
                         (set! cursor glyph-after)
                         (set! x -1))
                        (string-seen
                         (let ((pos pos-before)
                               (row-end-pos (+ (glyph-row-maxpos row) delta))
                               (incr 1)
                               (goto-compute? #f))
                           (set! x -1)
                           (when (glyph-row-ends-in-newline-from-string? row)
                             (set! glyph-after end)
                             (set! pos-after row-end-pos))
                           (let* ((start (min glyph-before glyph-after))
                                  (stop (max glyph-before glyph-after)))
                             (set! glyph (+ start incr))
                             (let outer ()
                               (when (< glyph stop)
                                 (let ((g (and (>= glyph 0)
                                               (< glyph (vector-length vec))
                                               (vector-ref vec glyph))))
                                   (if (and g
                                            (string? (glyph-object g))
                                            (not (glyph-avoid-cursor? g)))
                                       (let* ((str (glyph-object g))
                                              (lim (+ pos-after
                                                      (if (= pos-after row-end-pos)
                                                          1 0))))
                                         (set! string-from-text-prop #f)
                                         (let ((tem (string-buffer-position-lim
                                                     str pos lim #f)))
                                           (if (or (= tem 0) (<= pos tem))
                                               (if (or (= tem 0)
                                                       (= tem pt-old)
                                                       (and (> (- tem pt-old) 0)
                                                            (< tem pos-after)))
                                                   (let ((strpos (glyph-charpos g)))
                                                     (when (not (= tem 0))
                                                       (set! cursor glyph)
                                                       (set! string-from-text-prop #t))
                                                     (let inner ()
                                                       (if (not
                                                            (and (< glyph stop)
                                                                 (let ((gg (and
                                                                            (>= glyph 0)
                                                                            (< glyph (vector-length vec))
                                                                            (vector-ref vec glyph))))
                                                                   (and gg
                                                                        (eq? (glyph-object gg) str)))))
                                                           #t
                                                           (let* ((gg (vector-ref vec glyph))
                                                                  (gpos (glyph-charpos gg))
                                                                  (cprop (get-char-property
                                                                          gpos 'cursor
                                                                          (glyph-object gg))))
                                                             (cond
                                                              ((not (emacs-nil? cprop))
                                                               (set! cursor glyph))
                                                              (else
                                                               (when (and (not (= tem 0))
                                                                          (< (glyph-charpos gg) strpos))
                                                                 (set! strpos (glyph-charpos gg))
                                                                 (set! cursor glyph))
                                                               (set! glyph (+ glyph incr))
                                                               (inner))))))
                                                     (if (or (= tem pt-old)
                                                             (and (> (- tem pt-old) 0)
                                                                  (< tem pos-after)))
                                                         (set! goto-compute? #t)
                                                         (when (not (= tem 0))
                                                           (set! pos (+ tem 1)))))
                                                   #f)
                                               #f))
                                         (if goto-compute?
                                             #t
                                             (begin
                                               (let skip ()
                                                 (when (and (< glyph stop)
                                                            (let ((gg (and
                                                                       (>= glyph 0)
                                                                       (< glyph (vector-length vec))
                                                                       (vector-ref vec glyph))))
                                                              (and gg
                                                                   (eq? (glyph-object gg) str))))
                                                   (set! glyph (+ glyph incr))
                                                   (skip)))
                                               (outer))))
                                       (begin
                                         (set! glyph (+ glyph incr))
                                         (outer)))))
                             (if (not goto-compute?)
                                 (let* ((end-glyph (and (>= end 0)
                                                        (< end (vector-length vec))
                                                        (vector-ref vec end)))
                                        (end-obj (and end-glyph
                                                      (glyph-object end-glyph))))
                                   (if (and (not cursor)
                                            (>= glyph end)
                                            (< end glyphs-end)
                                            (string? end-obj)
                                            (glyph-row-continued? row))
                                       (return #f)
                                       #f))
                                 #f)))))
                        ((and (glyph-row-truncated-on-left? row)
                              (< pt-old bpos-min))
                         (set! cursor glyph-before)
                         (set! x -1))
                        ((or (and (glyph-row-truncated-on-right? row)
                                  (> pt-old bpos-max))
                             (and (not empty-line-p)
                                  (< glyph-after glyphs-end)))
                         (set! cursor glyph-after)
                         (set! x -1)))))
                 ;; compute_x:
                 (when cursor
                   (set! glyph cursor))
                 (when (and (= glyph glyphs-end)
                            (= pos-before pos-after)
                            (> (vector-length vec) 0)
                            (string? (glyph-object (vector-ref vec 0))))
                   (set! glyph 0))
                 (when (< x 0)
                   (let loop ((g 0) (xx (glyph-row-x row)))
                     (if (< g glyph)
                         (loop (+ g 1)
                               (+ xx (glyph-pixel-width (vector-ref vec g))))
                         (set! x xx))))
                 ;; ROW could be part of a continued line: only replace
                 ;; a previously examined candidate row when this one is
                 ;; closer to point or comes from a cursor-property
                 ;; string, as the C's candidate comparison does.
                 (let ((cvpos (window-cursor-vpos window)))
                   (when (and (>= cvpos 0)
                              (< cvpos (vector-length (glyph-matrix-rows matrix)))
                              (let ((cand (glyph-matrix-row-ref matrix cvpos)))
                                (and cand
                                     (not (eq? cand row))
                                     (<= (glyph-row-minpos cand) pt-old)
                                     (<= pt-old (glyph-row-maxpos cand))
                                     (cursor-row-p cand pt))))
                     (let* ((cand (glyph-matrix-row-ref matrix cvpos))
                            (cand-hpos (window-cursor-hpos window))
                            (cand-used (glyph-row-used cand))
                            (g1 (and (>= cand-hpos 0)
                                     (< cand-hpos cand-used)
                                     (vector-ref (glyph-row-glyphs cand)
                                                 cand-hpos)))
                            (new-glyph (and (>= glyph 0)
                                            (< glyph glyphs-end)
                                            (< glyph (vector-length vec))
                                            (vector-ref vec glyph)))
                            (new-obj (and new-glyph (glyph-object new-glyph))))
                       (when (or (not (and (>= glyph 0)
                                           (< glyph glyphs-end)))
                                 (and g1
                                      (>= cand-hpos 0)
                                      (< cand-hpos cand-used)
                                      (let ((cand-obj (glyph-object g1)))
                                        (or (and (bufferp cand-obj)
                                                 (or (= (glyph-charpos g1) pt-old)
                                                     (and (bufferp new-obj)
                                                          (< (abs (- (glyph-charpos g1) pt-old))
                                                             (abs (- (glyph-charpos new-glyph)
                                                                     pt-old))))))
                                            (and (string? cand-obj)
                                                 (or (not (emacs-nil? (get-char-property
                                                                       (glyph-charpos g1)
                                                                       'cursor cand-obj)))
                                                     (and (eq? cand-obj new-obj)
                                                          string-from-text-prop)
                                                     (and (emacs-nil? new-obj)
                                                          (not (= (if new-glyph (glyph-charpos new-glyph) 0)
                                                                  pt-old)))))))))
                         (return #f))
                       (when (and (not (or (and (bufferp new-obj)
                                                (= (glyph-charpos new-glyph) pt-old))
                                           (and (not (glyph-row-continued? row))
                                                (emacs-nil? new-obj)
                                                (= (if new-glyph (glyph-charpos new-glyph) 0) 0)
                                                (= pt-old (- (glyph-row-maxpos row) 1)))))
                                  (< (- (glyph-row-maxpos cand) (glyph-row-minpos cand))
                                     (- (glyph-row-maxpos row) (glyph-row-minpos row))))
                         (return #f))))
                 (set!window-cursor-hpos window glyph)
                 (set!window-cursor-x window x)
                 (let ((row-vpos
                        (let loop ((i 0))
                          (cond ((>= i (vector-length (glyph-matrix-rows matrix))) 0)
                                ((eq? (glyph-matrix-row-ref matrix i) row) i)
                                (else (loop (+ i 1)))))))
                   (set!window-cursor-vpos window (+ row-vpos dvpos)))
                 (set!window-cursor-y window (+ (glyph-row-y row) dy))
                 #t)))))))


    (define (in-display-vector-p it)
      ;; GNU Emacs's `in_display_vector_p` (`xdisp.c:11733`).
      ;;--------------------------------------------------------------
      (and (= (it-method it) get-from-display-vector)
           (> (display-pos-dpvec-index (it-current it)) 0)
           (not (= (display-pos-dpvec-index (it-current it))
                   (it-dpend it)))))

    (define (display-line it cursor-vpos)
      ;; GNU Emacs's `display_line` (`xdisp.c:25880`): fill IT's glyph row
      ;; from the buffer/string elements the iterator produces. This
      ;; first tranche carries plain text, faces, tabs, newlines,
      ;; window-wrap and truncation on the text area, and
      ;; `auto-hscroll-mode` = `current-line`'s `x_incr`, and the
      ;; cursor placement at the end of the function (`set_cursor_from_row`,
      ;; `xdisp.c:26907`). Not carried yet: bidi and R2L rows and line
      ;; numbers. `it->glyph_row` is not advanced (no matrix pointer
      ;; arithmetic; the caller supplies the next row).
      ;; the caller supplies the next row).
      ;;--------------------------------------------------------------
      (let* ((row (it-glyph-row it))
             (window (it-window it))
             (display (current-display))
             (first-visible-x (it-first-visible-x it))
             (last-visible-x (it-last-visible-x it))
             (hscroll-this-line
              (and (>= cursor-vpos 0)
                   (= (it-vpos it)
                      (- cursor-vpos
                         (if (window-wants-tab-line window) 1 0)))
                   (hscrolling-current-line? window)))
             (x-incr
              (if hscroll-this-line
                  (* (- (window-hscroll-limited window (it-f it))
                        (%window-min-hscroll window))
                     (frame-char-width (it-f it)))
                  0))
             (saved-first-visible-x first-visible-x)
             (saved-last-visible-x last-visible-x))
        ;; The C's `extend_face_to_end_of_line` fills through
        ;; `it->last_visible_x` inclusive on a terminal (each character
        ;; is one pixel), so the width it fills to is one cell wider
        ;; than the last-visible column boundary; on a window-system
        ;; display the stretch glyph ends at the boundary itself.
        (define (fill-width)
          (let ((w (- last-visible-x first-visible-x)))
            (if (window-system-display? display)
                w
                (+ w (frame-char-width (it-f it))))))
        (if (not row)
            #f
            (let ((may-wrap #f)
                  (pending-handle-line-prefix #f)
                  (this-line-subject-to-line-prefix #f)
                  (wrap-it (copy-it it))
                  (prev-it (copy-it it))
                  (wrap-x 0)
                  (wrap-row-used -1)
                  (wrap-row-ascent 0)
                  (wrap-row-height 0)
                  (wrap-row-phys-ascent 0)
                  (wrap-row-phys-height 0)
                  (wrap-row-extra-line-spacing 0))
              (define (finish-row!)
                ;; `row->end = it->current` and the row's metrics, hash
                ;; and next-line iterator state.  Before the metrics, a
                ;; non-empty hscrolled row gets left-truncation glyphs
                ;; (`xdisp.c:26768`).
                (when (and (> first-visible-x 0)
                           (not (= (it-charpos it)
                                   (display-pos-pos (glyph-row-start row)))))
                  (when (or (not (it-frame-window-p it))
                            (= (window-left-fringe-width window) 0))
                    (insert-left-trunc-glyphs it))
                  (set-glyph-row-truncated-on-left! row #t))
                (set-glyph-row-end! row (copy-display-pos (it-current it)))
                (set-glyph-row-minpos! row (display-pos-pos (it-start it)))
                (set-glyph-row-maxpos! row (it-charpos it))
                (compute-line-metrics it)
                (set-glyph-row-ends-in-ellipsis!
                 row (and (= (it-method it) get-from-display-vector)
                          (it-ellipsis it)))
                (set-glyph-row-left-user-fringe-bitmap!
                 row (it-left-user-fringe-bitmap it))
                (set-glyph-row-left-user-fringe-face!
                 row (it-left-user-fringe-face-id it))
                (set-glyph-row-right-user-fringe-bitmap!
                 row (it-right-user-fringe-bitmap it))
                (set-glyph-row-right-user-fringe-face!
                 row (it-right-user-fringe-face-id it))
                (set-it-left-user-fringe-bitmap! it 0)
                (set-it-left-user-fringe-face-id! it 0)
                (set-it-right-user-fringe-bitmap! it 0)
                (set-it-right-user-fringe-face-id! it 0)
                (set-it-wrap-prefix-width! it 0)
                (set-it-current-x! it 0)
                (set-it-hpos! it 0)
                (set-it-current-y!
                 it (+ (it-current-y it) (glyph-row-height row)))
                (set-it-vpos! it (+ (it-vpos it) 1))
                (set-it-start! it (copy-display-pos (it-current it))))

              (define (continue-or-end!)
                (if (it-at-end-of-line? it)
                    (let ((used-before (glyph-row-used row glyph-area-text)))
                      (set-glyph-row-ends-in-newline-from-string!
                       row (string? (it-object it)))
                      (append-space-for-newline it #f)
                      (extend-face-to-end-of-line
                       (current-buffer) row (it-position it)
                       (fill-width))
                      (when (= used-before 0)
                        (let ((vec (glyph-row-glyphs row glyph-area-text)))
                          (when (> (vector-length vec) 0)
                            (set-glyph-charpos! (vector-ref vec 0)
                                                (it-position it)))))
                      (set-iterator-to-next it #t)
                      (set-it-continuation-lines-width! it 0)
                      (finish-row!))
                    (begin
                      (set-iterator-to-next it #t)
                      (if (and (= (it-line-wrap it) truncate)
                               (if (window-system-display? display)
                                   (>= (it-current-x it) last-visible-x)
                                   (> (it-current-x it) last-visible-x)))
                          (let ()
                            (when (zero? (window-right-fringe-width window))
                              (let* ((vec (glyph-row-glyphs row glyph-area-text))
                                     (n (glyph-row-used row glyph-area-text)))
                                (let loop ((i (- n 1)))
                                  (if (and (> i 0)
                                           (glyph-padding? (vector-ref vec i)))
                                      (loop (- i 1))
                                      (when (> (it-current-x it) last-visible-x)
                                        (set-glyph-row-used! row i glyph-area-text)
                                        (produce-special-glyphs
                                         it it-truncation))))))
                            (set-glyph-row-truncated-on-right! row #t)
                            (set-it-continuation-lines-width! it 0)
                            (reseat-at-next-visible-line-start it #f)
                            (when (and (>= (it-charpos it)
                                           (buffer-zv (current-buffer)))
                                       (or (<= (buffer-zv (current-buffer)) 1)
                                           (let ((ch (fetch-char
                                                      (current-buffer)
                                                      (- (buffer-zv
                                                          (current-buffer))
                                                         1))))
                                             (not (and ch (char=? ch #\newline))))))
                              (set-glyph-row-ends-at-zv! row #t))
                            (finish-row!))
                          (element-loop)))))

              (define (back-to-wrap!)
                ;; `back_to_wrap:` (`xdisp.c:26434`): restore the row and
                ;; iterator to the saved word-wrap point, fill the rest of
                ;; the row with the face of the element before the wrap,
                ;; then resume at the wrap point with the continuation
                ;; offset for the next row.
                ;;------------------------------------------------------
                (restore-it! it prev-it)
                (set-glyph-row-used! row wrap-row-used glyph-area-text)
                (set-glyph-row-ascent! row wrap-row-ascent)
                (set-glyph-row-height! row wrap-row-height)
                (set-glyph-row-phys-ascent! row wrap-row-phys-ascent)
                (set-glyph-row-phys-height! row wrap-row-phys-height)
                (set-glyph-row-extra-line-spacing!
                 row wrap-row-extra-line-spacing)
                (set-glyph-row-continued! row #t)
                (set-glyph-row-ends-at-zv! row #f)
                (set-glyph-row-exact-window-width-line! row #f)
                (extend-face-to-end-of-line
                 (current-buffer) row (it-position it)
                 (fill-width))
                (restore-it! it wrap-it)
                (set-it-continuation-lines-width!
                 it (+ (it-continuation-lines-width it) wrap-x)))

              (define (element-loop)
                (if (get-next-display-element it)
                    (let* ((x (it-current-x it))
                           (area (it-area it))
                           (n-before (glyph-row-used row area))
                           (hpos-before (it-hpos it))
                           (x-before x)
                           (saved-ascent (it-max-ascent it))
                           (saved-descent (it-max-descent it))
                           (saved-phys-ascent (it-max-phys-ascent it))
                           (saved-phys-descent (it-max-phys-descent it)))
                      ;; Word-wrap wrap-point bookkeeping
                      ;; (`xdisp.c:26140`-`:26170`), done before the
                      ;; element is produced.
                      (when (and (= (it-line-wrap it) word-wrap)
                                 (= (it-area it) glyph-area-text))
                        (when (and may-wrap (char-can-wrap-before? it))
                          (restore-it! wrap-it it)
                          (set! wrap-x x)
                          (set! wrap-row-used
                                (glyph-row-used row glyph-area-text))
                          (set! wrap-row-ascent (glyph-row-ascent row))
                          (set! wrap-row-height (glyph-row-height row))
                          (set! wrap-row-phys-ascent
                                (glyph-row-phys-ascent row))
                          (set! wrap-row-phys-height
                                (glyph-row-phys-height row))
                          (set! wrap-row-extra-line-spacing
                                (glyph-row-extra-line-spacing row)))
                        (set! may-wrap (char-can-wrap-after? it))
                        (when may-wrap
                          (restore-it! prev-it it)))
                      (produce-glyphs it)
                      (if (not (= area glyph-area-text))
                          (begin
                            ;; "If this display element was in marginal
                            ;; areas, continue with the next one."
                            (let ((area-after (it-area it))
                                  (ng (it-nglyphs it)))
                              (update-row-metrics-from-it! row it)
                              (set-iterator-to-next it #t)
                              (when (and (not (window-system-display? display))
                                         (not (= (it-area it) area-after))
                                         (> ng 1)
                                         (< (glyph-row-used row area-after)
                                            (+ n-before ng)))
                                (set-glyph-row-used! row n-before area-after)))
                            (when (and pending-handle-line-prefix
                                       (= (it-area it) glyph-area-text))
                              (set! pending-handle-line-prefix #f)
                              (handle-line-prefix it)
                              (set! this-line-subject-to-line-prefix
                                    (it-string-from-prefix-prop it)))
                            (element-loop))
                      (let* ((vec (glyph-row-glyphs row glyph-area-text))
                             (nglyphs (- (glyph-row-used row glyph-area-text)
                                         n-before)))
                        (if (and (> nglyphs 0)
                                 (or (< (it-current-x it) last-visible-x)
                                     (and (not (= (it-line-wrap it) truncate))
                                          (= nglyphs 1)
                                          this-line-subject-to-line-prefix)))
                            (begin
                              (set-it-hpos! it (+ hpos-before nglyphs))
                              (update-row-metrics-from-it! row it)
                              (when (and (< (- (it-current-x it)
                                               (it-pixel-width it))
                                            first-visible-x)
                                         (not #f)) ; row->reversed_p is false
                                (set-glyph-row-x!
                                 row (- x first-visible-x)))
                              (continue-or-end!))
                            (let ((continued #f))
                              (let gloop ((i 0) (gx x))
                                (if (>= i nglyphs)
                                    (update-row-metrics-from-it! row it)
                                    (let* ((glyph (vector-ref vec (+ n-before i)))
                                           (new-x (+ gx (glyph-pixel-width glyph))))
                                      (if (and (not (= (it-line-wrap it) truncate))
                                               (> new-x last-visible-x)
                                               (or (not this-line-subject-to-line-prefix)
                                                   (and (> i 0)
                                                        (> gx last-visible-x))))
                                          (begin
                                            (if (or (= (it-hpos it) 0)
                                                    (<= wrap-row-used 0))
                                                (if (= (it-hpos it) 0)
                                                    (if (and (= i (- nglyphs 1))
                                                             (> wrap-row-used 0)
                                                             (or (not may-wrap)
                                                                 (not (char-can-wrap-before? it))))
                                                        (back-to-wrap!)
                                                        (begin
                                                          (set-glyph-row-continued! row #t)
                                                          (set-it-current-x! it new-x)
                                                          (set-it-continuation-lines-width!
                                                           it (+ (it-continuation-lines-width it)
                                                                 new-x))
                                                          (set-it-hpos! it (+ (it-hpos it) 1))
                                                          (when (= i (- nglyphs 1))
                                                            (set-iterator-to-next it #t))))
                                                    (begin
                                                      (set-glyph-row-used!
                                                       row (+ n-before i) glyph-area-text)
                                                      (set-it-current-x! it x-before)
                                                      (set-it-continuation-lines-width!
                                                       it (+ (it-continuation-lines-width it)
                                                             gx))
                                                      (when (zero? (window-right-fringe-width
                                                                    window))
                                                        (produce-special-glyphs
                                                         it it-continuation))
                                                      (set-glyph-row-continued! row #t)
                                                      (set-it-max-ascent! it saved-ascent)
                                                      (set-it-max-descent! it saved-descent)
                                                      (set-it-max-phys-ascent!
                                                       it saved-phys-ascent)
                                                      (set-it-max-phys-descent!
                                                       it saved-phys-descent)))
                                                (back-to-wrap!))
                                            (set! continued #t))
                                          (begin
                                            (when (> new-x first-visible-x)
                                              (set-it-hpos!
                                               it (+ (it-hpos it) 1))
                                              (when (< gx first-visible-x)
                                                (set-glyph-row-x!
                                                 row (- gx first-visible-x))))
                                            (gloop (+ i 1) new-x))))))
                              (update-row-metrics-from-it! row it)
                              (if continued
                                  (finish-row!)
                                  (continue-or-end!)))))))
                    ;; End of buffer/string.
                    (let ((row-has-glyphs #f))
                      ;; Maybe add a space at the end of this line that
                      ;; is used to display the cursor there under X.
                      ;; Set the charpos of the first glyph of blank
                      ;; lines not corresponding to any text to -1.
                      (if (it-overflow-newline-into-fringe? it)
                          (set-glyph-row-exact-window-width-line! row #t)
                          (if (or (and (append-space-for-newline it #t)
                                       (= (glyph-row-used row glyph-area-text)
                                          1))
                                  (= (glyph-row-used row glyph-area-text) 0)
                                  (begin
                                    (set! row-has-glyphs
                                          (%row-text-area-empty row))
                                    row-has-glyphs))
                              (begin
                                (when (> (glyph-row-used row glyph-area-text) 0)
                                  (let ((vec (glyph-row-glyphs
                                              row glyph-area-text)))
                                    (set-glyph-charpos!
                                     (vector-ref vec 0) -1)))
                                ;; Don't reset the displays_text_p flag if
                                ;; we are displaying line numbers or
                                ;; line-prefix.
                                (when (not row-has-glyphs)
                                  (set-glyph-row-displays-text! row #f))
                                (when (and (indicate-empty-lines)
                                           (not (window-minibuffer-p
                                                 (it-window it))))
                                  (set-glyph-row-indicate-empty-line! row #t)))))
                      (set-it-continuation-lines-width! it 0)
                      (set-it-font-height! it #f)
                      (set-it-voffset! it 0)
                      (set-glyph-row-ends-at-zv! row #t)
                      ;; A row that ends at ZV still extends the last face
                      ;; when the default face is remapped or the window
                      ;; has margins (`xdisp.c:26102`).
                      (when (or (assq 'default (buffer-local-value
                                                (current-buffer)
                                                'face-remapping-alist '()))
                                (> (%window-left-margin-cols (it-window it)) 0)
                                (> (%window-right-margin-cols (it-window it)) 0))
                        (extend-face-to-end-of-line
                         (current-buffer) row (it-position it)
                         (fill-width)))
                      (finish-row!))))
              (define (%row-text-area-empty row)
                ;; GNU Emacs's `row_text_area_empty` (`xdisp.c:25850`): true
                ;; when every text-area glyph in ROW is an empty one
                ;; (object nil and charpos <= 0).
                ;;------------------------------------------------------
                (let ((vec (glyph-row-glyphs row))
                      (n (glyph-row-used row)))
                  (let loop ((i 0))
                    (if (>= i n)
                        #t
                        (let ((g (vector-ref vec i)))
                          (if (or (not (emacs-nil? (glyph-object g)))
                                  (> (glyph-charpos g) 0))
                              #f
                              (loop (+ i 1))))))))

              ;; prepare_desired_row's clearing and the row's initial state
              (clear-glyph-row row)
              (set-glyph-row-enabled! row #t)
              (set-glyph-row-y! row (it-current-y it))
              (set-glyph-row-start! row (copy-display-pos (it-start it)))
              (set-glyph-row-continuation-lines-width!
               row (it-continuation-lines-width it))
              (set-glyph-row-displays-text! row #t)
              (set-glyph-row-starts-in-middle-of-char!
               row (it-starts-in-middle-of-char it))
              (set-it-starts-in-middle-of-char! it #f)
              (set-it-stretch-adjust! it 0)
              (set-it-line-number-produced! it #f)
              ;; Move over display elements that are not visible because
              ;; the window is hscrolled (`xdisp.c:25963`). For the
              ;; cursor's line under `auto-hscroll-mode` = `current-line`,
              ;; `x_incr` is that line's own hscroll less the window's
              ;; `min_hscroll` (`xdisp.c:25933`).
              (if (< (it-current-x it) (+ first-visible-x x-incr))
                  (begin
                    (set! %this-line-min-pos
                          (display-pos-pos (glyph-row-start row)))
                    (when hscroll-this-line
                      (set! first-visible-x (+ first-visible-x x-incr))
                      (set! last-visible-x (+ last-visible-x x-incr))
                      (set-it-first-visible-x! it first-visible-x)
                      (set-it-last-visible-x! it last-visible-x))
                    (let ((move-result
                           (move-it-in-display-line-to
                            it (buffer-zv (current-buffer))
                            first-visible-x
                            (logior move-to-pos move-to-x))))
                      (when (and (< (it-current-x it) first-visible-x)
                                 (or (= move-result move-newline-or-cr)
                                     (= move-result move-pos-match-or-zv)))
                        (set-it-current-x! it first-visible-x)
                        (set-it-wrap-prefix-width! it 0))
                      (set-it-line-number-produced! it #f)))
                  (if (= (it-area it) glyph-area-text)
                      (begin
                        (handle-line-prefix it)
                        (set! this-line-subject-to-line-prefix
                              (it-string-from-prefix-prop it)))
                      (set! pending-handle-line-prefix #t)))
              ;; Get the initial row height: that of the text hscrolled in.
              (set-glyph-row-ascent! row (it-max-ascent it))
              (set-glyph-row-height!
               row (+ (it-max-ascent it) (it-max-descent it)))
              (set-glyph-row-phys-ascent! row (it-max-phys-ascent it))
              (set-glyph-row-phys-height!
               row (+ (it-max-phys-ascent it) (it-max-phys-descent it)))
              (set-glyph-row-extra-line-spacing!
               row (it-max-extra-line-spacing it))
              (element-loop)
              ;; Maybe set the cursor (`xdisp.c:26907`): "In bidi-reordered
              ;; rows, keep checking for proper cursor position even if one
              ;; has been found already" is omitted with bidi; the
              ;; `cvpos < 0` arm is the C's ordinary one.
              (let* ((w (it-window it))
                     (cvpos (window-cursor-vpos w))
                     (ed (current-buffer))
                     (pt-row (min (buffer-zv ed)
                                  (max (buffer-begv ed) (window-point w)))))
                (when (and (< cvpos 0)
                           (>= pt-row (glyph-row-minpos row))
                           (<= pt-row (glyph-row-maxpos row))
                           (cursor-row-p row pt-row))
                  (set-cursor-from-row w row
                                       (window-desired-matrix w)
                                       0 0 0 0)))
              (let ((result (glyph-row-displays-text? row)))
                ;; Restore the first and last visible X if they were
                ;; adjusted for current-line hscrolling (`xdisp.c:26932`).
                (when hscroll-this-line
                  (set-it-first-visible-x! it saved-first-visible-x)
                  (set-it-last-visible-x! it saved-last-visible-x))
                result)))))

    (define (reseat-to-string it s string charpos precision field-width
                              multibyte)
      ;; GNU Emacs's `reseat_to_string` (`xdisp.c:8141`): initialize IT
      ;; for iterating a string from CHARPOS, with PRECISION and
      ;; FIELD-WIDTH. The C-string arms are not carried: when S is
      ;; non-false it is treated as the string (this tree has no unibyte
      ;; C strings), and when both S and STRING are given STRING's text
      ;; properties are ignored by stopping at END_CHARPOS, as the C's
      ;; `display_string` does.
      ;;--------------------------------------------------------------
      (let* ((str (or string s))
             (len (string-length str)))
        (set-it-stop-charpos! it -1)
        (set-it-current! it (make-display-pos 0 -1 charpos -1))
        (set-display-pos-overlay-string-index! (it-current it) -1)
        (set-display-pos-dpvec-index! (it-current it) -1)
        (when (>= multibyte 0)
          (set-it-multibyte! it (> multibyte 0)))
        (set-it-string! it str)
        (set-it-s! it #f)
        (set-it-end-charpos! it len)
        (set-it-string-nchars! it len)
        (set-it-method! it get-from-string)
        (set-it-end-charpos! it len)
        (when (and (> precision 0)
                   (> (- (it-end-charpos it) charpos) precision))
          (set-it-end-charpos! it (+ charpos precision))
          (set-it-string-nchars! it (+ charpos precision)))
        (when (< field-width 0)
          (set! field-width 10000000))
        (when (> field-width (- (it-end-charpos it) charpos))
          (set-it-end-charpos! it (+ charpos field-width)))
        (set-it-stop-charpos! it charpos)
        (set-it-prev-stop! it charpos)
        (set-it-base-level-stop! it 0)
        it))

    (define (copy-glyph-into! dst src)
      ;; Copy one `<glyph>`'s fields into another, C's struct assignment in
      ;; `insert_left_trunc_glyphs`.
      ;;--------------------------------------------------------------
      (set-glyph-charpos! dst (glyph-charpos src))
      (set-glyph-object! dst (glyph-object src))
      (set-glyph-frame! dst (glyph-frame src))
      (set-glyph-pixel-width! dst (glyph-pixel-width src))
      (set-glyph-ascent! dst (glyph-ascent src))
      (set-glyph-descent! dst (glyph-descent src))
      (set-glyph-voffset! dst (glyph-voffset src))
      (set-glyph-type! dst (glyph-type src))
      (set-glyph-multibyte! dst (glyph-multibyte? src))
      (set-glyph-left-box-line! dst (glyph-left-box-line? src))
      (set-glyph-right-box-line! dst (glyph-right-box-line? src))
      (set-glyph-overlaps-vertically! dst (glyph-overlaps-vertically? src))
      (set-glyph-padding! dst (glyph-padding? src))
      (set-glyph-not-available! dst (glyph-not-available? src))
      (set-glyph-avoid-cursor! dst (glyph-avoid-cursor? src))
      (set-glyph-face-id! dst (glyph-face-id src))
      (set-glyph-char! dst (%glyph-char src))
      dst)

    (define (insert-left-trunc-glyphs it)
      ;; GNU Emacs's `insert_left_trunc_glyphs` (`xdisp.c:23908`): insert
      ;; truncation glyphs at the start of IT's row. The R2L arm is not
      ;; carried (no bidi).
      ;;--------------------------------------------------------------
      (let* ((window (it-window it))
             (row (it-glyph-row it))
             (display (current-display))
             (scratch (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f))
             (truncate-it (copy-it it)))
        (set-it-current-x! truncate-it 0)
        (set-it-wrap-prefix-width! truncate-it 0)
        (set-it-face-id! truncate-it (lookup-face display (default-face-attrs)))
        (set-it-glyph-row! truncate-it scratch)
        (set-it-area! truncate-it glyph-area-text)
        (set-glyph-row-used! scratch 0 glyph-area-text)
        (set-it-position! truncate-it -1)
        (set-it-object! truncate-it #f)
        (produce-special-glyphs truncate-it it-truncation)
        (let* ((svec (glyph-row-glyphs scratch glyph-area-text))
               (tused (glyph-row-used scratch glyph-area-text))
               (vec (glyph-row-glyphs row glyph-area-text))
               (used (glyph-row-used row glyph-area-text))
               (gui? (window-system-display? display)))
          (when gui?
            (set-glyph-row-x! row 0)
            (let ((w 0) (g 0))
              (let loop ()
                (when (and (< g used)
                           (< w (it-truncation-pixel-width it)))
                  (set! w (+ w (glyph-pixel-width (vector-ref vec g))))
                  (set! g (+ g 1))
                  (loop)))
              (when (> (- g tused) 0)
                (let ((move-by (- g tused)))
                  (let shift ((i g))
                    (when (< i used)
                      (let* ((dst (- i move-by))
                             (dg (or (vector-ref vec dst)
                                     (make-glyph 32 0 1 glyph-type-char #f 0))))
                        (vector-set! vec dst dg)
                        (copy-glyph-into! dg (vector-ref vec i))
                        (shift (+ i 1)))))
                  (set! used (- used move-by))
                  (set-glyph-row-used! row used glyph-area-text)))
              (when (and (glyph-row-truncated-on-right? row)
                         (zero? (window-right-fringe-width window))
                         (>= used 2))
                (let ((gl (vector-ref vec (- used 2))))
                  (when (and gl
                             (eq? (glyph-type gl) glyph-type-stretch))
                    (set-glyph-pixel-width!
                     gl (+ (glyph-pixel-width gl)
                           (- w (it-truncation-pixel-width it)))))))))
          (when (< (vector-length vec) (max used tused))
            (let ((nvec (%glyph-vector-ensure! vec (max used tused))))
              (set-glyph-row-glyphs! row nvec glyph-area-text)
              (set! vec nvec)))
          (let loop ((i 0))
            (when (< i tused)
              (let ((dg (or (vector-ref vec i)
                            (make-glyph 32 0 1 glyph-type-char #f 0))))
                (vector-set! vec i dg)
                (copy-glyph-into! dg (vector-ref svec i))
                (loop (+ i 1)))))
          (set! used (max used tused))
          (set-glyph-row-used! row used glyph-area-text)
          (when (not gui?)
            (let ploop ((to tused))
              (when (< to used)
                (let ((tg (vector-ref vec to)))
                  (when (and tg (glyph-padding? tg))
                    (let inner ((j 0) (dest to))
                      (when (< j tused)
                        (when (>= dest (vector-length vec))
                          (let ((nvec (%glyph-vector-ensure! vec (+ dest 1))))
                            (set-glyph-row-glyphs! row nvec glyph-area-text)
                            (set! vec nvec)))
                        (let ((dg (or (vector-ref vec dest)
                                      (make-glyph 32 0 1 glyph-type-char #f 0))))
                          (vector-set! vec dest dg)
                          (copy-glyph-into! dg (vector-ref svec j))
                          (inner (+ j 1) (+ dest 1)))))
                    (set! used (max used (+ to tused)))
                    (set-glyph-row-used! row used glyph-area-text)
                    (ploop (+ to tused))))))))
          row))


    (define (pad-mode-line it mode-line-p)
      ;; GNU Emacs's `pad_mode_line` (`xdisp.c:33412`): append one `-` or
      ;; space glyph in the base face for a truncated terminal mode line.
      ;;--------------------------------------------------------------
      (let* ((temp (copy-it it))
             (ch (if mode-line-p 45 32)))
        (set-it-object! temp #f)
        (set-it-current! temp (make-display-pos 0 -1 -1 -1))
        (set-it-position! temp -1)
        (set-it-what! temp it-character)
        (set-it-c! temp ch)
        (set-it-char-to-display! temp ch)
        (set-it-face-id! temp (it-base-face-id it))
        (set-it-len! temp 1)
        (produce-glyphs temp)
        (set-it-pixel-width! it (it-pixel-width temp))
        (set-it-nglyphs! it (it-nglyphs temp))
        it))

    (define (display-string string lisp-string face-string face-string-pos
                            start it field-width precision max-x multibyte)
      ;; GNU Emacs's `display_string` (`xdisp.c:30068`): display a string
      ;; into IT's glyph row, returning the number of columns displayed.
      ;; The C-string `string` argument is treated as a Lisp string here
      ;; (no unibyte strings); `face_string` sets up the iterator's face;
      ;; the hscroll skip goes through `move_it_in_display_line_to`.
      ;;--------------------------------------------------------------
      (let* ((display (current-display))
             (row (it-glyph-row it))
             (hpos-at-start (it-hpos it))
             (saved-face-id (it-face-id it)))
        (reseat-to-string it string lisp-string start precision field-width
                          multibyte)
        (when string
          (set-it-stop-charpos! it (it-end-charpos it)))
        (when (string? face-string)
          (set-it-face-id!
           it (face-at-string-position it face-string face-string-pos
                                       (it-base-face-id it)))
          (when (emacs-nil? lisp-string)
            (let* ((disp (get-text-property 0 'display face-string))
                   (mw (%find-display-property disp 'min-width)))
              (when mw
                (display-min-width it 0 face-string mw)))))
        (if (<= max-x 0)
            (set! max-x (it-last-visible-x it))
            (set! max-x (min max-x (it-last-visible-x it))))
        ;; Skip over display elements that are not visible because IT's
        ;; window is hscrolled (`xdisp.c:30124`).
        (when (< (it-current-x it) (it-first-visible-x it))
          (move-it-in-display-line-to it 100000 (it-first-visible-x it)
                                      (logior move-to-pos move-to-x)))
        (set-glyph-row-ascent! row (it-max-ascent it))
        (set-glyph-row-height!
         row (+ (it-max-ascent it) (it-max-descent it)))
        (set-glyph-row-phys-ascent! row (it-max-phys-ascent it))
        (set-glyph-row-phys-height!
         row (+ (it-max-phys-ascent it) (it-max-phys-descent it)))
        (set-glyph-row-extra-line-spacing!
         row (it-max-extra-line-spacing it))
        (let ((it-charpos (if (string? (it-string it))
                              (it-string-charpos it)
                              (it-charpos it))))
          (let loop ()
            (when (< (it-current-x it) max-x)
              (if (not (get-next-display-element it))
                  #t
                  (let* ((x-before (it-current-x it))
                         (n-before (glyph-row-used row glyph-area-text)))
                    (produce-glyphs it)
                    (let* ((vec (glyph-row-glyphs row glyph-area-text))
                           (nglyphs (- (glyph-row-used row glyph-area-text)
                                       n-before))
                           (i 0)
                           (x x-before))
                      (let gloop ()
                        (if (>= i nglyphs)
                            #t
                            (let* ((glyph (vector-ref vec (+ n-before i)))
                                   (w (glyph-pixel-width glyph))
                                   (new-x (+ x w)))
                              (if (and (not (= (it-line-wrap it) truncate))
                                       (> new-x max-x))
                                  (begin
                                    (if (glyph-padding? glyph)
                                        (begin
                                          (set-glyph-row-used!
                                           row n-before glyph-area-text)
                                          (set-it-current-x! it x-before))
                                        (begin
                                          (set-glyph-row-used!
                                           row (+ n-before i) glyph-area-text)
                                          (set-it-current-x! it x)))
                                    #f)
                                  (begin
                                    (when (< new-x (it-first-visible-x it))
                                      (error "Glyph is off the left margin"))
                                    (set-it-hpos! it (+ (it-hpos it) 1))
                                    (when (< x (it-first-visible-x it))
                                      (set-glyph-row-x!
                                       row (- x (it-first-visible-x it))))
                                    (update-row-metrics-from-it! row it)
                                    (set! x new-x)
                                    (set! i (+ i 1))
                                    (gloop))))))
                      (when (= i nglyphs)
                        (if (it-at-end-of-line? it)
                            (begin
                              (set-it-continuation-lines-width! it 0)
                              #t)
                            (begin
                              (set-iterator-to-next it #t)
                              (set! it-charpos
                                    (if (string? (it-string it))
                                        (it-string-charpos it)
                                        (it-charpos it)))
                              (if (and (= (it-line-wrap it) truncate)
                                       (>= (it-current-x it)
                                           (it-last-visible-x it)))
                                  (begin
                                    (when (<= it-charpos (it-string-nchars it))
                                      (when (not (window-system-display? display))
                                        (when (> (it-current-x it)
                                                 (it-last-visible-x it))
                                          (let* ((used
                                                  (glyph-row-used row
                                                                  glyph-area-text))
                                                 (mode-line-p
                                                  (glyph-row-mode-line? row)))
                                            (let find ((ii (- used 1)))
                                              (if (and (> ii 0)
                                                       (glyph-padding?
                                                        (vector-ref
                                                         (glyph-row-glyphs
                                                          row glyph-area-text)
                                                         ii)))
                                                  (find (- ii 1))
                                                  (let fill ((ii ii))
                                                    (if (< ii used)
                                                        (begin
                                                          (set-glyph-row-used!
                                                           row ii glyph-area-text)
                                                          (if mode-line-p
                                                              (pad-mode-line
                                                               it mode-line-p)
                                                              (produce-special-glyphs
                                                               it it-truncation))
                                                          (fill (+ ii 1)))))))))
                                        (produce-special-glyphs it it-truncation))
                                      (set-glyph-row-truncated-on-right! row #t))
                                    #t)
                                  (loop))))))))
          (when (and (> (it-first-visible-x it) 0) (> it-charpos 0))
            (when (or (not (window-system-display? display))
                      (zero? (window-left-fringe-width (it-window it))))
              (insert-left-trunc-glyphs it))
            (set-glyph-row-truncated-on-left! row #t)))
        (set-it-face-id! it saved-face-id)
        (- (it-hpos it) hpos-at-start)))))

    (define (it-displays-text row)
      (glyph-row-displays-text? row))

    ;;----------------------------------------------------------------
    ;; Row reuse helpers (`dispnew.c` / `xdisp.c`)
    ;;----------------------------------------------------------------

    (define (adjust-window-ends window row current?)
      ;; GNU Emacs's `adjust_window_ends` (`xdisp.c:3064`): record where
      ;; the last row displaying text ends. POS is the distance from
      ;; the buffer text's Z (not the restriction's ZV), as the C uses
      ;; `Z' here; VPOS is the row's index in the matrix that was just
      ;; built (desired unless CURRENT?).
      ;;--------------------------------------------------------------
      (let* ((ed (window-buffer window))
             (text (text-editor-text ed))
             (matrix (if current?
                         (window-current-matrix window)
                         (window-desired-matrix window)))
             (rows (and matrix (glyph-matrix-rows matrix)))
             (n (if rows (vector-length rows) 0))
             (vpos (let loop ((i 0))
                     (cond ((>= i n) #f)
                           ((eq? (vector-ref rows i) row) i)
                           (else (loop (+ i 1)))))))
        (set!%window-end-pos
         window
         (- (buffer-text-z text)
            (display-pos-pos (glyph-row-end row))))
        (set!%window-end-vpos window (or vpos 0))))

    (define (find-last-row-displaying-text matrix it . rest)
      ;; GNU Emacs's `find_last_row_displaying_text` (`xdisp.c:22215`):
      ;; the last row in MATRIX displaying text, optionally starting at
      ;; the row REST's first element. IT gives the dimensions of the
      ;; display. Answers #f if MATRIX is empty.
      ;;--------------------------------------------------------------
      (let* ((rows (glyph-matrix-rows matrix))
             (n (vector-length rows))
             (start-i
              (if (pair? rest)
                  (let ((start (car rest)))
                    (let loop ((i 0))
                      (cond
                       ((>= i n) n)
                       ((eq? (vector-ref rows i) start) i)
                       (else (loop (+ i 1))))))
                  0))
             (last-y (+ (window-pixel-top (it-window it))
                        (it-last-visible-y it))))
        (let loop ((i start-i) (row-found #f))
          (if (>= i n)
              row-found
              (let ((row (vector-ref rows i)))
                (if (and row (glyph-row-displays-text? row))
                    (let ((found row))
                      (if (>= (+ (glyph-row-y row) (glyph-row-height row))
                              last-y)
                          found
                          (loop (+ i 1) found)))
                    row-found))))))

    (define (row-containing-pos window charpos start-row end-row dy)
      ;; GNU Emacs's `row_containing_pos` (`xdisp.c:22490`): the glyph
      ;; row in WINDOW's current matrix containing CHARPOS, searching
      ;; rows [START-ROW, END-ROW) (END-ROW #f means to the end).
      ;; Rows are identified by their matrix index here (the C walks
      ;; pointers); DY shifts the window bottom the same way. The C
      ;; branches on `bidi-display-reordering`; this tree has no bidi
      ;; reordering, so its Emacs default t is used and the glyph scan
      ;; picks the nearest glyph row among overlapping continued rows.
      ;;--------------------------------------------------------------
      (let* ((matrix (window-current-matrix window))
             (rows (and matrix (glyph-matrix-rows matrix)))
             (n (if rows (vector-length rows) 0))
             (start-i (let loop ((i 0))
                        (cond ((>= i n) #f)
                              ((eq? (vector-ref rows i) start-row) i)
                              (else (loop (+ i 1))))))
             (end-i (if end-row
                        (let loop ((i 0))
                          (cond ((>= i n) n)
                                ((eq? (vector-ref rows i) end-row) i)
                                (else (loop (+ i 1)))))
                        n)))
        (if (not start-i)
            #f
            (let ((last-y (- (+ (window-box-top window)
                                (window-box-height window))
                             dy)))
              (if (or (>= start-i end-i)
                      (not (glyph-row-enabled? (vector-ref rows start-i))))
                  #f
                  (let loop ((i start-i)
                             (best-row #f)
                             (mindif (+ (buffer-zv (window-buffer window)) 1)))
                    (if (or (>= i n) (>= i end-i))
                        #f
                        (let ((row (vector-ref rows i)))
                          (if (or (not row) (not (glyph-row-enabled? row)))
                              #f
                              (if (> (+ (glyph-row-y row) (glyph-row-height row))
                                     last-y)
                                  #f
                                  (let ((endpos (display-pos-pos (glyph-row-end row)))
                                        (startpos (display-pos-pos (glyph-row-start row))))
                                    (if (and (not (or (< endpos charpos)
                                                      (and (= endpos charpos)
                                                           (not (glyph-row-for-charpos-p
                                                                 row charpos)))))
                                             (>= charpos startpos))
                                        (if (and (not best-row)
                                                 (not (glyph-row-continued? row)))
                                            row
                                            ;; Glyph scan of continued/bidi rows.
                                            (let* ((vec (glyph-row-glyphs row))
                                                   (used (glyph-row-used row)))
                                              (let glyph-loop ((gi 0)
                                                               (mi mindif)
                                                               (br best-row))
                                                (if (>= gi used)
                                                    (loop (+ i 1) br mi)
                                                    (let* ((g (vector-ref vec gi))
                                                           (obj (glyph-object g)))
                                                      (if (and (not (string? obj))
                                                               (> (glyph-charpos g) 0)
                                                               (< (abs (- (glyph-charpos g)
                                                                          charpos))
                                                                  mi))
                                                          (let ((mi2 (abs (- (glyph-charpos g)
                                                                             charpos))))
                                                            (if (= mi2 0)
                                                                row
                                                                (glyph-loop (+ gi 1)
                                                                            mi2 row)))
                                                          (glyph-loop (+ gi 1) br mi)))))))
                                        (if (and best-row
                                                 (not (glyph-row-continued? row)))
                                            best-row
                                            (loop (+ i 1) best-row mindif))))))))))))))

    (define (find-last-unchanged-at-beg-row w)
      ;; GNU Emacs's `find_last_unchanged_at_beg_row` (`xdisp.c:22243`):
      ;; the last row in W's current matrix not affected by changes at
      ;; the beginning of the buffer since the matrix was built.
      ;;--------------------------------------------------------------
      (let* ((ed (window-buffer w))
             (text (text-editor-text ed))
             (first-changed-pos (+ (buffer-text-base text)
                                   (buffer-text-beg-unchanged text)))
             (zv (buffer-zv ed))
             (matrix (window-current-matrix w))
             (rows (and matrix (glyph-matrix-rows matrix)))
             (n (if rows (vector-length rows) 0))
             (yb (+ (window-box-top w) (window-box-height w))))
        (let loop ((i 0) (row-found #f))
          (if (>= i n)
              row-found
              (let ((row (vector-ref rows i)))
                (if (and row
                         (glyph-row-displays-text? row)
                         (< (display-pos-pos (glyph-row-start row))
                            first-changed-pos))
                    (let* ((endpos (display-pos-pos (glyph-row-end row)))
                           (row-found
                            (if (and (<= endpos first-changed-pos)
                                     (not (glyph-row-ends-at-zv? row))
                                     (not (and (= endpos first-changed-pos)
                                               (or (glyph-row-continued? row)
                                                   (glyph-row-exact-window-width-line? row))))
                                     (<= endpos zv))
                                row row-found)))
                      (if (>= (+ (glyph-row-y row) (glyph-row-height row)) yb)
                          row-found
                          (loop (+ i 1) row-found)))
                    row-found))))))

    (define (find-first-unchanged-at-end-row w)
      ;; GNU Emacs's `find_first_unchanged_at_end_row` (`xdisp.c:22344`),
      ;; answering `(values ROW DELTA DELTA-BYTES)`. Byte positions are
      ;; not carried, so DELTA-BYTES is always 0 (named departure).
      ;;--------------------------------------------------------------
      (let* ((ed (window-buffer w))
             (text (text-editor-text ed))
             (z (buffer-text-z text))
             (beg (buffer-text-base text))
             (end-unchanged (buffer-text-end-unchanged text))
             (window-end-pos (%window-end-pos w)))
        (if (>= window-end-pos end-unchanged)
            (values #f 0 0)
            (let* ((matrix (window-current-matrix w))
                   (rows (and matrix (glyph-matrix-rows matrix)))
                   (n (if rows (vector-length rows) 0))
                   (vpos (%window-end-vpos w))
                   (row (and rows (>= vpos 0) (< vpos n) (vector-ref rows vpos))))
              (if (not (and row (glyph-row-displays-text? row)))
                  (values #f 0 0)
                  (let* ((row-end (display-pos-pos (glyph-row-end row)))
                         (z-old (+ row-end window-end-pos))
                         (delta (- z z-old))
                         (last-unchanged-pos (+ (- z end-unchanged) beg))
                         (last-unchanged-pos-old (- last-unchanged-pos delta)))
                    (let loop ((i vpos) (found #f))
                      (if (<= i 0)
                          (values found delta 0)
                          (let ((r (vector-ref rows i)))
                            (if (or (not r)
                                    (not (glyph-row-enabled? r))
                                    (not (glyph-row-displays-text? r)))
                                (values found delta 0)
                                (loop (- i 1)
                                      (if (>= (display-pos-pos (glyph-row-start r))
                                              last-unchanged-pos-old)
                                          r found))))))))))))

    (define (%finish-displayed-row! window slot ed x0)
      ;; The post-`display_line` steps `display-window!` has always done
      ;; for one newly built row: move the iterator's text-area-relative
      ;; x and window-relative y into the frame pixels the matrices store,
      ;; attach the margin strings and fringe bitmaps, and hash the row.
      ;;
      ;; If `display_line` placed the window cursor on this row, the
      ;; cursor's own position is moved into the same frame-pixel
      ;; coordinates as the row (`window-cursor-x`/`-y`; the C keeps
      ;; `w->cursor.x` relative to the text area and `y` relative to the
      ;; window, a named departure from the C's matrix coordinate system
      ;; here).
      ;;--------------------------------------------------------------
      (set-glyph-row-x! slot (+ x0 (glyph-row-x slot)))
      (set-glyph-row-y! slot (+ (window-pixel-top window)
                                (glyph-row-y slot)))
      ;; Margin strings: the draw path still reads the row's two margin
      ;; carriers (`draw-row-margins!`) until margin areas are drawn as
      ;; glyphs.
      (let* ((from
              (max (buffer-begv ed)
                   (min (buffer-zv ed)
                        (display-pos-pos (glyph-row-start slot)))))
             (to
              (max from
                   (min (buffer-zv ed)
                        (display-pos-pos (glyph-row-end slot)))))
             (ovs (if (< from to)
                      (row-overlay-strings ed from (max 0 (- to from)))
                      (vector)))
             (any-strings?
              (let oloop ((i 0))
                (cond ((>= i (vector-length ovs)) #f)
                      ((null? (vector-ref ovs i)) (oloop (+ i 1)))
                      (else #t))))
             (margins (row-margin-texts ed from to ovs any-strings?)))
        (set-glyph-row-left-margin-text! slot (car margins))
        (set-glyph-row-right-margin-text! slot (cdr margins)))
      (update-row-fringes! window slot)
      (set-glyph-row-hash! slot (row-hash slot))
      (let* ((vpos (window-cursor-vpos window))
             (m (window-desired-matrix window))
             (cursor-row (and m (>= vpos 0) (glyph-matrix-row-ref m vpos))))
        (when (eq? cursor-row slot)
          (set!window-cursor-x window (+ (window-cursor-x window) x0))
          (set!window-cursor-y window
                               (+ (window-cursor-y window)
                                  (window-pixel-top window))))))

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
             (desired (window-desired-matrix window)))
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
        ;; `try_window` (`xdisp.c:21687`): `start_display` at the window's
        ;; start, then `display_line` for every row while its top is
        ;; above the text area's bottom.
        (let* ((it (make-it))
               ;; `try_window` (`xdisp.c:21693`): remember the old cursor
               ;; vpos for display_line's current-line hscroll check, then
               ;; mark the cursor unknown until a row claims it.
               (cursor-vpos (window-cursor-vpos window)))
          (set!window-cursor-vpos window -1)
          (start-display it window (window-start window))
          (let loop ((row 0)
                     (last-text-row #f)
                     (last-text-vpos 0))
            (if (or (not desired)
                    (>= row vheight)
                    (>= (it-current-y it) (it-last-visible-y it)))
                (begin
                  ;; `adjust_window_ends` (`xdisp.c:3064`): the end of the
                  ;; last row that displays text.
                  (if last-text-row
                      (adjust-window-ends window last-text-row #f)
                      (begin
                        (set!%window-end-pos
                         window (- (buffer-text-z (text-editor-text ed))
                                   (buffer-zv ed)))
                        (set!%window-end-vpos window 0)))
                  (set!%window-end-valid? window #t)
                  #t)
                (let ((slot (glyph-matrix-row-ref desired row)))
                  (if (not slot)
                      (begin
                        (set!%window-end-valid? window #t)
                        #t)
                      (begin
                        (set-it-glyph-row! it slot)
                        (let ((displays-text (display-line it cursor-vpos)))
                          (%finish-displayed-row! window slot ed x0)
                          (loop (+ row 1)
                                (if displays-text slot last-text-row)
                                (if displays-text row last-text-vpos)))))))))))))
    (define (%uncovered-window-top window desired)
      ;; The bottom pixel of the last row DESIRED laid out (the C's frame
      ;; clear covers everything below the last enabled row). `scrolling_window`
      ;; disables the desired rows it reuses, so the caller must read this
      ;; BEFORE the scroll runs and pass it to the blanking below.
      ;;--------------------------------------------------------------
      (let ((rows (glyph-matrix-rows desired)))
        (let loop ((i 0) (y (window-box-top window)))
          (if (>= i (vector-length rows))
              y
              (let ((row (vector-ref rows i)))
                (loop (+ i 1)
                      (if (and row (glyph-row-enabled? row))
                          (+ (glyph-row-y row) (glyph-row-height row))
                          y)))))))

    (define (blank-uncovered-window-area! window desired . rest)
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
             (top (if (pair? rest)
                      (car rest)
                      (%uncovered-window-top window desired))))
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
        (define (invalidate-below! from)
          (let down ((j (+ from 1)))
            (when (< j n)
              (let ((c (glyph-matrix-row-ref current j)))
                (when c (set-glyph-row-enabled! c #f)))
              (down (+ j 1)))))
        ;; The row index of the first enabled row in ROWS whose bottom
        ;; reaches the text area's bottom, or #f.
        (define (first-crossing rows)
          (let loop ((i 0))
            (cond ((>= i n) #f)
                  ((let ((r (glyph-matrix-row-ref rows i)))
                     (and r
                          (glyph-row-enabled? r)
                          (>= (+ (glyph-row-y r) (glyph-row-height r)) yb)))
                   i)
                  (else (loop (+ i 1))))))
        (let ((crossing (first-crossing desired)))
          (if crossing
              (invalidate-below! crossing)
              ;; The C's second pass, only `if (!invisible_rows_marked)'.
              (let ((c (first-crossing current)))
                (when c (invalidate-below! c)))))))

    ;;----------------------------------------------------------------
    ;; `scrolling_window` (`dispnew.c:5277`) and `scroll_run_hook`
    ;;----------------------------------------------------------------
    ;;
    ;; Rows that only moved vertically are copied on the display instead
    ;; of being drawn. `row_entry` and `run` are the C's two helper
    ;; structs; the hash table is a vector of buckets keyed by the row
    ;; hash, the same scheme as the C's `row_table`.

    (define-record-type <scroll-entry>
      (%make-scroll-entry row old-uses new-uses new-line-number)
      scroll-entry?
      (row scroll-entry-row)
      (old-uses scroll-entry-old-uses set-scroll-entry-old-uses!)
      (new-uses scroll-entry-new-uses set-scroll-entry-new-uses!)
      (new-line-number scroll-entry-new-line-number
                       set-scroll-entry-new-line-number!))

    (define-record-type <scroll-run>
      (%make-scroll-run current-vpos current-y desired-vpos desired-y
                        nrows height)
      scroll-run?
      (current-vpos scroll-run-current-vpos set-scroll-run-current-vpos!)
      (current-y scroll-run-current-y set-scroll-run-current-y!)
      (desired-vpos scroll-run-desired-vpos set-scroll-run-desired-vpos!)
      (desired-y scroll-run-desired-y set-scroll-run-desired-y!)
      (nrows scroll-run-nrows set-scroll-run-nrows!)
      (height scroll-run-height set-scroll-run-height!))

    (define (%scroll-run-hook! window run)
      ;; GNU Emacs's `scroll_run_hook` (`dispnew.c:5567`) as the PGTK
      ;; backend implements it in `pgtk_scroll_run` (`pgtkterm.c:3138`):
      ;; clip the run's band to the window's text area (without the mode
      ;; line, and without dragging a tab line from above) and hand the
      ;; frame-pixel rectangle to the display's `scroll-window-bits!`.
      ;; This tree's row y is already a frame pixel; Emacs's is
      ;; window-relative and its hook converts with
      ;; WINDOW_TO_FRAME_PIXEL_Y.
      ;;--------------------------------------------------------------
      (let* ((display (current-display))
             (sb (if (window-vertical-scroll-bar-type window)
                     (window-config-scroll-bar-width window)
                     0))
             (left-bar? (eq? (window-vertical-scroll-bar-type window) 'left))
             (x (+ (window-pixel-left window) (if left-bar? sb 0)))
             (width (max 0 (- (window-pixel-width window) sb)))
             (box-top (window-box-top window))
             (box-bottom (+ box-top (window-box-height window)))
             (from-y (scroll-run-current-y run))
             (to-y (scroll-run-desired-y run))
             (height (scroll-run-height run)))
        (let ((height (if (< to-y from-y)
                          (let ((h (if (> (+ from-y height) box-bottom)
                                       (- box-bottom from-y)
                                       height)))
                            (if (< to-y box-top)
                                (let ((d (- box-top to-y)))
                                  (set! from-y (+ from-y d))
                                  (set! to-y (+ to-y d))
                                  (- h d))
                                h))
                          (if (> (+ to-y height) box-bottom)
                              (- box-bottom to-y)
                              height))))
          (if (or (<= width 0) (<= height 0))
              #t
              (scroll-window-bits! display x from-y to-y width height)))))

    (define (row-partially-visible-p window row yb)
      ;; GNU Emacs's `MATRIX_ROW_PARTIALLY_VISIBLE_P` (`dispextern.h:1269`)
      ;; over a row stored in this tree's frame-pixel coordinates: the
      ;; window's text top is `window-box-top`, its text bottom YB.
      ;;--------------------------------------------------------------
      (and (not (= (glyph-row-height row) (glyph-row-visible-height row)))
           (or (< (glyph-row-y row) (window-box-top window))
               (> (+ (glyph-row-y row) (glyph-row-height row)
                     (- (glyph-row-extra-line-spacing row)))
                  yb))))

    (define (try-window-reusing-current-matrix w)
      ;; GNU Emacs's `try_window_reusing_current_matrix` (`xdisp.c:21796`):
      ;; "Try redisplay of window W showing an unchanged buffer with a
      ;; different window start than the last time it was displayed by
      ;; reusing its current matrix. Value is true if successful."
      ;;
      ;; The C's matrix rows are relative to the window's top and carry a
      ;; mode-line row at the end; this tree's matrices hold text rows
      ;; only and in frame pixels (`display-window!` adds the window's
      ;; pixel origin), so every row Y and the iterator's Y are converted
      ;; at the seam here. Bidi, `cursor_type_changed`,
      ;; `show-trailing-whitespace`, line numbers, the overlay arrow and
      ;; the tab/header-line visibility checks are not carried (named
      ;; departures). The scroll copy goes through `%scroll-run-hook!`
      ;; like `scrolling_window`; a host copy that returns #f gives up
      ;; with the desired matrix cleared, before the current matrix is
      ;; changed.
      ;;--------------------------------------------------------------
      (call/cc
       (lambda (return)
         (let* ((display (current-display))
                (current (window-current-matrix w))
                (desired (window-desired-matrix w)))
           (if (or (not (window-system-display? display))
                   (windows-or-buffers-changed?)
                   (not current)
                   (not desired))
               (return #f)
               (let* ((ed (window-buffer w))
                      (rows (glyph-matrix-rows current))
                      (nrows (vector-length rows))
                      (top (window-pixel-top w))
                      (yb (+ (window-box-top w) (window-box-height w)))
                      (bottom-vpos nrows)
                      (start-row (glyph-matrix-row-ref current 0)))
                 (if (not start-row)
                     (return #f)
                     (if (or (not (zero? (window-vscroll w)))
                             (row-partially-visible-p w start-row yb))
                         (return #f)
                         (begin
                           (clear-glyph-matrix desired)
                           (parameterize ((*drawing-window* w))
                             (with-current-buffer ed
                               (let* ((it (make-it))
                                      (new-start (window-start w))
                                      (start (glyph-row-minpos start-row))
                                      (start-vpos 0)
                                      (start-i 0)
                                      (pt (min (buffer-zv ed)
                                               (max (buffer-begv ed)
                                                    (window-point w))))
                                      (fail
                                       (lambda ()
                                         (clear-glyph-matrix desired)
                                         (return #f))))
                                 (if (<= new-start start)
                                     ;; The new start is before the old
                                     ;; matrix's first row: display new
                                     ;; rows at the top until they align
                                     ;; with a reusable old row.
                                     (begin
                                       (if (in-ellipses-for-invisible-text-p
                                            (glyph-row-start start-row) w)
                                           (return #f)
                                           #f)
                                       (start-display it w new-start)
                                       (if (and (> (it-charpos it) start)
                                                (>= (it-charpos it)
                                                    (display-pos-pos
                                                     (glyph-row-end start-row))))
                                           (fail)
                                           (begin
                                             (set!window-cursor-vpos w -1)
                                             (let ((last-text-row #f)
                                                   (last-reused-text-row #f)
                                                   (drow 0)
                                                   (done #f))
                                               (let outer ()
                                                 (when (and (not done)
                                                            (< (it-current-y it)
                                                               (it-last-visible-y it)))
                                                   ;; If we have reached
                                                   ;; into START row the
                                                   ;; line boundaries moved:
                                                   ;; advance the start row.
                                                   (let advance ()
                                                     (when (> (it-charpos it) start)
                                                       (set! start-i (+ start-i 1))
                                                       (if (>= start-i nrows)
                                                           (fail)
                                                           (let ((sr (glyph-matrix-row-ref
                                                                      current start-i)))
                                                             (set! start-row sr)
                                                             (set! start (glyph-row-minpos sr))
                                                             (if (or (= start-i (- nrows 1))
                                                                     (not (zero? (window-vscroll w)))
                                                                     (row-partially-visible-p
                                                                      w sr yb)
                                                                     (= start (buffer-zv ed)))
                                                                 (fail)
                                                                 (begin
                                                                   (set! start-vpos start-i)
                                                                   (advance)))))))
                                                   (if (and (= (it-charpos it) start)
                                                            (< (display-pos-dpvec-index
                                                                (it-current it)) 0))
                                                       (set! done #t)
                                                       (let ((slot (glyph-matrix-row-ref
                                                                    desired drow)))
                                                         (if (not slot)
                                                             (set! done #t)
                                                             (begin
                                                               (set-it-glyph-row! it slot)
                                                               (set-glyph-row-reversed! slot #f)
                                                               (let ((displays
                                                                      (display-line it -1)))
                                                                 (%finish-displayed-row!
                                                                  w slot ed
                                                                  (window-box-left w))
                                                                 (when displays
                                                                   (set! last-text-row slot)))
                                                               (set! drow (+ drow 1))
                                                               (outer)))))))
                                               ;; A value of current_y below
                                               ;; last_visible_y means we
                                               ;; stopped at the previous
                                               ;; window start and have at
                                               ;; least one reusable row.
                                               (when (< (it-current-y it)
                                                        (it-last-visible-y it))
                                                 (let* ((nrows-scrolled
                                                         (- (it-vpos it) start-vpos))
                                                        (dy (- (+ top (it-current-y it))
                                                               (glyph-row-y start-row))))
                                                   (when (< (window-cursor-vpos w) 0)
                                                     (let ((row
                                                            (row-containing-pos
                                                             w pt
                                                             (glyph-matrix-row-ref
                                                              current 0)
                                                             #f dy)))
                                                       (if row
                                                           (set-cursor-from-row
                                                            w row current 0 0
                                                            dy nrows-scrolled)
                                                           (fail))))
                                                   ;; Scroll the display before
                                                   ;; the current matrix changes.
                                                   (let ((run-current-y (glyph-row-y start-row))
                                                         (run-desired-y (+ top (it-current-y it)))
                                                         (run-height (- (it-last-visible-y it)
                                                                        (it-current-y it))))
                                                     (when (and (> run-height 0)
                                                                (not (= run-current-y
                                                                        run-desired-y)))
                                                       (let ((run (%make-scroll-run
                                                                   0 run-current-y
                                                                   0 run-desired-y
                                                                   0 run-height)))
                                                         (update-window-begin! display)
                                                         (when (eq? %mouse-face-window w)
                                                           (clear-mouse-face!))
                                                         (let ((ok (%scroll-run-hook! w run)))
                                                           (update-window-end! display)
                                                           (unless ok (fail))))))
                                                   ;; Shift current matrix down.
                                                   (rotate-matrix current start-vpos
                                                                  bottom-vpos
                                                                  nrows-scrolled)
                                                   ;; Disable lines that must
                                                   ;; be updated.
                                                   (let dloop ((i 0))
                                                     (when (< i nrows-scrolled)
                                                       (let ((r (glyph-matrix-row-ref
                                                                 current
                                                                 (+ start-vpos i))))
                                                         (when r
                                                           (set-glyph-row-enabled! r #f)))
                                                       (dloop (+ i 1))))
                                                   ;; Re-compute Y positions of
                                                   ;; the reused rows.
                                                   (let ((icy (it-current-y it)))
                                                     (let loop ((i (+ start-vpos nrows-scrolled)))
                                                       (cond
                                                        ((>= i bottom-vpos)
                                                         (set-it-current-y! it icy))
                                                        (else
                                                         (let ((row (glyph-matrix-row-ref
                                                                     current i)))
                                                           (set-glyph-row-y! row (+ top icy))
                                                           (set-glyph-row-visible-height!
                                                            row (glyph-row-height row))
                                                           (when (< (glyph-row-y row)
                                                                    (window-box-top w))
                                                             (set-glyph-row-visible-height!
                                                              row
                                                              (- (glyph-row-visible-height row)
                                                                 (- (window-box-top w)
                                                                    (glyph-row-y row)))))
                                                           (when (> (+ (glyph-row-y row)
                                                                       (glyph-row-height row))
                                                                    yb)
                                                             (set-glyph-row-visible-height!
                                                              row
                                                              (- (glyph-row-visible-height row)
                                                                 (- (+ (glyph-row-y row)
                                                                       (glyph-row-height row))
                                                                    yb))))
                                                           (when (glyph-row-fringe-bitmap-periodic? row)
                                                             (set-glyph-row-redraw-fringe-bitmaps!
                                                              row #t))
                                                           (set! icy (+ icy (glyph-row-height row)))
                                                           (when (glyph-row-displays-text? row)
                                                             (set! last-reused-text-row row))
                                                           (if (>= (+ (glyph-row-y row)
                                                                       (glyph-row-height row))
                                                                   (+ top (it-last-visible-y it)))
                                                               (begin
                                                                 (set-it-current-y! it icy)
                                                                 (let dloop ((j (+ i 1)))
                                                                   (when (< j bottom-vpos)
                                                                     (let ((r (glyph-matrix-row-ref
                                                                               current j)))
                                                                       (when r
                                                                         (set-glyph-row-enabled! r #f)
                                                                         (set-glyph-row-mode-line! r #f)
                                                                         (set-glyph-row-tab-line! r #f)))
                                                                     (dloop (+ j 1)))))
                                                               (loop (+ i 1))))))))))
                                             ;; Update window_end_pos etc.
                                             (cond (last-reused-text-row
                                                    (adjust-window-ends
                                                     w last-reused-text-row #t))
                                                   (last-text-row
                                                    (adjust-window-ends
                                                     w last-text-row #f))
                                                   (else
                                                    (set!%window-end-pos
                                                     w (- (buffer-text-z
                                                           (text-editor-text ed))
                                                          (buffer-zv ed)))
                                                    (set!%window-end-vpos w 0)))
                                             (set!%window-end-valid? w #f)
                                             (set-glyph-matrix-no-scrolling! desired #t)
                                             (return #t)))))
                                     ;; The new start is after the old
                                     ;; matrix's first row: scroll the
                                     ;; current matrix up and display new
                                     ;; rows at the bottom.
                                     (if (> new-start start)
                                         (begin
                                           (let* ((first-reusable-i
                                                   (let loop ((i start-vpos))
                                                     (let ((r (and (< i nrows)
                                                                   (glyph-matrix-row-ref
                                                                    current i))))
                                                       (if (and r
                                                                (glyph-row-enabled? r)
                                                                (< (+ (glyph-row-y r)
                                                                      (glyph-row-height r))
                                                                   yb)
                                                                (< (glyph-row-minpos r)
                                                                   new-start))
                                                           (loop (+ i 1))
                                                           i)))))
                                             (if (or (>= first-reusable-i nrows)
                                                     (let ((r (glyph-matrix-row-ref
                                                               current first-reusable-i)))
                                                       (or (not r)
                                                           (>= (+ (glyph-row-y r)
                                                                  (glyph-row-height r))
                                                               yb)
                                                           (not (glyph-row-enabled? r))
                                                           (not (= (glyph-row-minpos r)
                                                                   new-start)))))
                                                 (fail)
                                                 (let* ((first-reusable-row
                                                         (glyph-matrix-row-ref
                                                          current first-reusable-i))
                                                        (pt-row #f)
                                                        (first-row-to-display-i
                                                         (let loop ((i first-reusable-i))
                                                           (let ((r (and (< i nrows)
                                                                         (glyph-matrix-row-ref
                                                                          current i))))
                                                             (if (and r
                                                                      (< (+ (glyph-row-y r)
                                                                            (glyph-row-height r))
                                                                         yb))
                                                                 (begin
                                                                   (if (and (>= pt (glyph-row-minpos r))
                                                                            (or (< pt (glyph-row-maxpos r))
                                                                                (and (= pt (glyph-row-maxpos r))
                                                                                     (glyph-row-ends-at-zv? r)
                                                                                     (not pt-row))))
                                                                       (set! pt-row r))
                                                                   (loop (+ i 1)))
                                                                 i)))))
                                                   (if (or (>= first-row-to-display-i nrows)
                                                           (let ((r (glyph-matrix-row-ref
                                                                     current
                                                                     first-row-to-display-i)))
                                                             (or (not r)
                                                                 (>= (glyph-row-y r) yb))))
                                                       (fail)
                                                       (let* ((first-row-to-display
                                                               (glyph-matrix-row-ref
                                                                current
                                                                first-row-to-display-i))
                                                              (tab-px (- (window-box-top w) top))
                                                              (nrows-scrolled
                                                               (- first-reusable-i start-vpos))
                                                              (last-text-row #f))
                                                         (init-to-row-start it w first-row-to-display)
                                                         (set-it-vpos! it (- first-row-to-display-i
                                                                             nrows-scrolled))
                                                         (set-it-current-y!
                                                          it (+ (- (glyph-row-y first-row-to-display)
                                                                   (glyph-row-y first-reusable-row))
                                                                tab-px))
                                                         (if (not pt-row)
                                                             (set!window-cursor-vpos w -1)
                                                             #f)
                                                         ;; Display lines beginning
                                                         ;; with first_row_to_display
                                                         ;; in the desired matrix.
                                                         (let loop ()
                                                           (when (< (it-current-y it)
                                                                    (it-last-visible-y it))
                                                             (let* ((vpos (it-vpos it))
                                                                    (slot (glyph-matrix-row-ref
                                                                           desired vpos)))
                                                               (if (not slot)
                                                                   #t
                                                                   (begin
                                                                     (set-it-glyph-row! it slot)
                                                                     (set-glyph-row-reversed! slot #f)
                                                                     (let ((displays
                                                                            (display-line
                                                                             it (window-cursor-vpos w))))
                                                                       (%finish-displayed-row!
                                                                        w slot ed
                                                                        (window-box-left w))
                                                                       (when displays
                                                                         (set! last-text-row slot)))
                                                                     (loop))))))
                                                         ;; If point is in a reused
                                                         ;; row, adjust y and vpos.
                                                         (when pt-row
                                                           (set!window-cursor-vpos
                                                            w (- (window-cursor-vpos w)
                                                                 nrows-scrolled))
                                                           (set!window-cursor-y
                                                            w (- (window-cursor-y w)
                                                                 (- (glyph-row-y first-reusable-row)
                                                                    (glyph-row-y start-row)))))
                                                         (if (< (window-cursor-vpos w) 0)
                                                             (fail)
                                                             (let* ((run-current-y
                                                                     (glyph-row-y first-reusable-row))
                                                                    (run-desired-y (window-box-top w))
                                                                    (run-height
                                                                     (- (+ top (it-last-visible-y it))
                                                                        run-current-y))
                                                                    (dy (- run-current-y run-desired-y))
                                                                    (last-reused-text-row #f))
                                                               ;; Scroll the display.
                                                               (when (not (zero? run-height))
                                                                 (let ((run (%make-scroll-run
                                                                             0 run-current-y
                                                                             0 run-desired-y
                                                                             0 run-height)))
                                                                   (update-window-begin! display)
                                                                   (when (eq? %mouse-face-window w)
                                                                     (clear-mouse-face!))
                                                                   (let ((ok (%scroll-run-hook! w run)))
                                                                     (update-window-end! display)
                                                                     (unless ok (fail)))))
                                                               ;; Adjust Y positions of
                                                               ;; reused rows.
                                                               (let loop ((i first-reusable-i))
                                                                 (when (< i first-row-to-display-i)
                                                                   (let ((row (glyph-matrix-row-ref
                                                                               current i)))
                                                                     (set-glyph-row-y! row
                                                                                       (- (glyph-row-y row) dy))
                                                                     (set-glyph-row-visible-height!
                                                                      row (glyph-row-height row))
                                                                     (when (< (glyph-row-y row)
                                                                              (window-box-top w))
                                                                       (set-glyph-row-visible-height!
                                                                        row
                                                                        (- (glyph-row-visible-height row)
                                                                           (- (window-box-top w)
                                                                              (glyph-row-y row)))))
                                                                     (when (> (+ (glyph-row-y row)
                                                                                 (glyph-row-height row))
                                                                              yb)
                                                                       (set-glyph-row-visible-height!
                                                                        row
                                                                        (- (glyph-row-visible-height row)
                                                                           (- (+ (glyph-row-y row)
                                                                                 (glyph-row-height row))
                                                                              yb))))
                                                                     (when (glyph-row-fringe-bitmap-periodic? row)
                                                                       (set-glyph-row-redraw-fringe-bitmaps!
                                                                        row #t)))
                                                                   (loop (+ i 1))))
                                                               ;; Scroll the current matrix.
                                                               (rotate-matrix current start-vpos
                                                                              bottom-vpos
                                                                              (- nrows-scrolled))
                                                               ;; Disable rows not reused.
                                                               (let dloop ((i (- first-row-to-display-i
                                                                                 nrows-scrolled)))
                                                                 (when (< i bottom-vpos)
                                                                   (let ((r (glyph-matrix-row-ref
                                                                             current i)))
                                                                     (when r
                                                                       (set-glyph-row-enabled! r #f)))
                                                                   (dloop (+ i 1))))
                                                               ;; The cursor row may
                                                               ;; have moved.
                                                               (when pt-row
                                                                 (let loop ((i (window-cursor-vpos w)))
                                                                   (let* ((row (and (< i bottom-vpos)
                                                                                    (glyph-matrix-row-ref
                                                                                     current i))))
                                                                     (if (and row
                                                                              (>= pt (glyph-row-maxpos row))
                                                                              (not (glyph-row-ends-at-zv? row)))
                                                                         (begin
                                                                           (set!window-cursor-vpos
                                                                            w (+ (window-cursor-vpos w) 1))
                                                                           (set!window-cursor-y
                                                                            w (glyph-row-y row))
                                                                           (loop (+ i 1)))
                                                                         (when (and row (< i bottom-vpos))
                                                                           (if (not (set-cursor-from-row
                                                                                     w row current 0 0 0 0))
                                                                               (fail)
                                                                               #f))))))
                                                               ;; Adjust window end.
                                                               (if last-text-row
                                                                   (adjust-window-ends
                                                                    w last-text-row #f)
                                                                   (set!%window-end-vpos
                                                                    w (- (%window-end-vpos w)
                                                                         nrows-scrolled)))
                                                               (set!%window-end-valid? w #f)
                                                               (set-glyph-matrix-no-scrolling!
                                                                desired #t)
                                                               (return #t)))))))))
                                         (return #f)))))))))))))))

    (define (scrolling-window window)
      ;; GNU Emacs's `scrolling_window` (`dispnew.c:5277`): "Try to reuse
      ;; part of the current display of W by scrolling lines."
      ;;
      ;; Value: -1 if all rows were found equal, 0 if nothing was
      ;; scrolled, 1 if the display was scrolled. A host display whose
      ;; `scroll-window-bits!` answers #f partway through is the one
      ;; addition: the algorithm has not assigned the moved runs to the
      ;; current matrix yet when a copy fails, so the answer #f tells the
      ;; caller to draw every enabled row instead (the C's toolkit hook
      ;; cannot fail).
      ;;--------------------------------------------------------------
      (call/cc
       (lambda (return)
         (let* ((current (window-current-matrix window))
                (desired (window-desired-matrix window))
                (yb (+ (window-box-top window) (window-box-height window)))
                (nrows-c (glyph-matrix-nrows current))
                (nrows-d (glyph-matrix-nrows desired))
                (row-at (lambda (matrix i) (glyph-matrix-row-ref matrix i)))
                (enabled? (lambda (row)
                            (and row (glyph-row-enabled? row))))
                (row-bottom (lambda (row)
                              (+ (glyph-row-y row) (glyph-row-height row))))
                (row-match? (lambda (a b) (row-content-equal? a b #t)))
                (first-new #f)
                (first-old #f))
           ;; Skip over rows equal at the start (`dispnew.c:5290`).
           (let top ((i 0))
             (if (>= i nrows-c)
                 (begin (set! first-new i) (set! first-old i))
                 (let ((d (row-at desired i))
                       (c (row-at current i)))
                   (if (and c (glyph-row-stipple? c))
                       (return 0)
                       (if (and c d
                                (glyph-row-enabled? c)
                                (glyph-row-enabled? d)
                                (not (glyph-row-redraw-fringe-bitmaps? d))
                                (= (glyph-row-y c) (glyph-row-y d))
                                (<= (row-bottom c) yb)
                                (<= (row-bottom d) yb)
                                (row-match? c d))
                           (begin
                             (assign-row c d)
                             (set-glyph-row-enabled! d #f)
                             (top (+ i 1)))
                           (begin
                             (set! first-new i)
                             (set! first-old i)))))))
           ;; Give up if some rows in the desired matrix are not enabled.
           (unless (and (< first-new nrows-d)
                        (enabled? (row-at desired first-new)))
             (return -1))
           ;; If there is a stipple after the first change, give up as
           ;; well.
           (let scan ((i first-new))
             (when (< i nrows-c)
               (let ((c (row-at current i)))
                 (when (and c (glyph-row-stipple? c))
                   (return 0)))
               (scan (+ i 1))))
           ;; last_new: index + 1 of the desired row that reaches the
           ;; bottom boundary. Give up if a disabled row appears before
           ;; it (`dispnew.c:5342`).
           (let ((last-new
                  (let scan ((i (+ first-new 1)))
                    (cond
                     ((>= i nrows-d) i)
                     ((not (enabled? (row-at desired i)))
                      (return 0))
                     (else
                      (let* ((b (row-bottom (row-at desired i)))
                             (i2 (if (<= b yb) (+ i 1) i)))
                        (if (>= b yb) i2 (scan i2))))))))
             ;; last_old: the same boundary in the current matrix, not
             ;; looking at the enabled flag.
             (let ((last-old
                    (let scan ((i (+ first-old 1)))
                      (if (>= i nrows-c)
                          i
                          (let* ((c (row-at current i))
                                 (b (if c (row-bottom c) 0))
                                 (i2 (if (<= b yb) (+ i 1) i)))
                            (if (>= b yb) i2 (scan i2)))))))
               ;; Skip over rows equal at the bottom (`dispnew.c:5377`).
               (let bottom ((i last-new) (j last-old))
                 (if (and (> (- i 1) first-new)
                          (> (- j 1) first-old)
                          (let ((c (row-at current (- j 1)))
                                (d (row-at desired (- i 1))))
                            (and c d
                                 (glyph-row-enabled? c)
                                 (= (glyph-row-y c) (glyph-row-y d))
                                 (not (glyph-row-redraw-fringe-bitmaps? d))
                                 (row-match? d c))))
                     (bottom (- i 1) (- j 1))
                     (begin
                       (set! last-new i)
                       (set! last-old j))))
               ;; Nothing to do if all rows are equal.
               (when (= last-new first-new)
                 (return 0))
               (let* ((table-size
                       (max 1 (+ 1 (* 3 (+ nrows-c nrows-d)))))
                      (buckets (make-vector table-size '()))
                      (old-lines (make-vector nrows-c #f))
                      (new-lines (make-vector nrows-d #f))
                      (run-slots (make-vector (max 1 (+ nrows-c nrows-d)) #f))
                      (nruns 0))
                 (define (add-entry row)
                   (let* ((bucket (modulo (glyph-row-hash row) table-size))
                          (chain (vector-ref buckets bucket)))
                     (let find ((es chain))
                       (if (pair? es)
                           (if (row-match? (scroll-entry-row (car es)) row)
                               (car es)
                               (find (cdr es)))
                           (let ((e (%make-scroll-entry row 0 0 0)))
                             (vector-set! buckets bucket (cons e chain))
                             e)))))
                 (define (insert-run! run)
                   (let loop ((p 0))
                     (if (and (< p nruns)
                              (> (scroll-run-height
                                  (vector-ref run-slots p))
                                 (scroll-run-height run)))
                         (loop (+ p 1))
                         (begin
                           (let shift ((q nruns))
                             (when (> q p)
                               (vector-set! run-slots q
                                            (vector-ref run-slots (- q 1)))
                               (shift (- q 1))))
                           (vector-set! run-slots p run)
                           (set! nruns (+ nruns 1))))))
                 ;; Add rows from the current and desired matrix to the
                 ;; hash table (`dispnew.c:5470`).
                 (let loop ((i first-old))
                   (when (< i last-old)
                     (let ((c (row-at current i)))
                       (if (enabled? c)
                           (let ((e (add-entry c)))
                             (vector-set! old-lines i e)
                             (set-scroll-entry-old-uses!
                              e (+ (scroll-entry-old-uses e) 1)))
                           (vector-set! old-lines i #f)))
                     (loop (+ i 1))))
                 (let loop ((i first-new))
                   (when (< i last-new)
                     (let* ((d (row-at desired i))
                            (e (add-entry d)))
                       (set-scroll-entry-new-uses!
                        e (+ (scroll-entry-new-uses e) 1))
                       (set-scroll-entry-new-line-number! e i)
                       (vector-set! new-lines i e))
                     (loop (+ i 1))))
                 ;; Identify moves based on rows unique and equal in both
                 ;; matrices (`dispnew.c:5480`).
                 (let loop ((i first-old))
                   (cond
                    ((>= i last-old) #f)
                    ((let ((ol (vector-ref old-lines i)))
                       (and ol
                            (= (scroll-entry-old-uses ol) 1)
                            (= (scroll-entry-new-uses ol) 1)))
                     (let* ((ol (vector-ref old-lines i))
                            (new-line (scroll-entry-new-line-number ol))
                            (c (row-at current i))
                            (d (row-at desired new-line))
                            (run (%make-scroll-run
                                  i (glyph-row-y c)
                                  new-line (glyph-row-y d)
                                  1 (glyph-row-height c))))
                       ;; Extend backward.
                       (let back ((p (- i 1)) (q (- new-line 1)))
                         (when (and (> p first-old) (> q first-new)
                                    (eq? (vector-ref old-lines p)
                                         (vector-ref new-lines q)))
                           (let ((h (glyph-row-height (row-at current p))))
                             (set-scroll-run-current-vpos!
                              run (- (scroll-run-current-vpos run) 1))
                             (set-scroll-run-desired-vpos!
                              run (- (scroll-run-desired-vpos run) 1))
                             (set-scroll-run-nrows!
                              run (+ (scroll-run-nrows run) 1))
                             (set-scroll-run-height!
                              run (+ (scroll-run-height run) h))
                             (set-scroll-run-desired-y!
                              run (- (scroll-run-desired-y run) h))
                             (set-scroll-run-current-y!
                              run (- (scroll-run-current-y run) h)))
                           (back (- p 1) (- q 1))))
                       ;; Extend forward.
                       (let fwd ((p (+ i 1)) (q (+ new-line 1)))
                         (when (and (< p last-old) (< q last-new)
                                    (eq? (vector-ref old-lines p)
                                         (vector-ref new-lines q)))
                           (let ((h (glyph-row-height (row-at current p))))
                             (set-scroll-run-nrows!
                              run (+ (scroll-run-nrows run) 1))
                             (set-scroll-run-height!
                              run (+ (scroll-run-height run) h)))
                           (fwd (+ p 1) (+ q 1))))
                       (insert-run! run)
                       (loop (+ i (scroll-run-nrows run)))))
                    (else (loop (+ i 1)))))
                 ;; Do the moves largest-first, truncating or invalidating
                 ;; runs that overlap where a moved run was copied
                 ;; (`dispnew.c:5532`). The row assignments are collected
                 ;; and done after every copy succeeds, so a host display
                 ;; whose copy fails can fall back without corrupting the
                 ;; matrices.
                 (let ((active '())
                       (copy-ok? #t))
                   (let loop ((i 0))
                     (when (< i nruns)
                       (let ((r (vector-ref run-slots i)))
                         (when (> (scroll-run-nrows r) 0)
                           (set! active (cons r active))
                           (when copy-ok?
                             (when (not (= (scroll-run-current-y r)
                                           (scroll-run-desired-y r)))
                               (when (eq? %mouse-face-window window)
                                 (clear-mouse-face!))
                               (unless (%scroll-run-hook! window r)
                                 (set! copy-ok? #f)))
                             ;; Truncate runs that copy to where we copied
                             ;; to, and invalidate runs that copy from
                             ;; where we copied to.
                             (let jloop ((j (- nruns 1)))
                               (when (> j i)
                                 (let ((p (vector-ref run-slots j)))
                                   (when (> (scroll-run-nrows p) 0)
                                     (let ((truncated? #f))
                                       (when (and
                                              (< (scroll-run-desired-y p)
                                                 (+ (scroll-run-desired-y r)
                                                    (scroll-run-height r)))
                                              (> (+ (scroll-run-desired-y p)
                                                    (scroll-run-height p))
                                                 (scroll-run-desired-y r)))
                                         (if (< (scroll-run-desired-y p)
                                                (scroll-run-desired-y r))
                                             (begin
                                               (set-scroll-run-nrows!
                                                p (- (scroll-run-desired-vpos r)
                                                     (scroll-run-desired-vpos p)))
                                               (set-scroll-run-height!
                                                p (- (scroll-run-desired-y r)
                                                     (scroll-run-desired-y p)))
                                               (set! truncated? #t))
                                             (let ((nrows-copied
                                                    (- (+ (scroll-run-desired-vpos r)
                                                          (scroll-run-nrows r))
                                                       (scroll-run-desired-vpos p))))
                                               (if (<= (scroll-run-nrows p)
                                                       nrows-copied)
                                                   (set-scroll-run-nrows! p 0)
                                                   (let ((height-copied
                                                          (- (+ (scroll-run-desired-y r)
                                                                (scroll-run-height r))
                                                             (scroll-run-desired-y p))))
                                                     (set-scroll-run-current-vpos!
                                                      p (+ (scroll-run-current-vpos p)
                                                           nrows-copied))
                                                     (set-scroll-run-desired-vpos!
                                                      p (+ (scroll-run-desired-vpos p)
                                                           nrows-copied))
                                                     (set-scroll-run-nrows!
                                                      p (- (scroll-run-nrows p)
                                                           nrows-copied))
                                                     (set-scroll-run-current-y!
                                                      p (+ (scroll-run-current-y p)
                                                           height-copied))
                                                     (set-scroll-run-desired-y!
                                                      p (+ (scroll-run-desired-y p)
                                                           height-copied))
                                                     (set-scroll-run-height!
                                                      p (- (scroll-run-height p)
                                                           height-copied))
                                                     (set! truncated? #t))))))
                                       (when (and
                                              (not (= (scroll-run-current-y r)
                                                      (scroll-run-desired-y r)))
                                              (< (scroll-run-current-y p)
                                                 (+ (scroll-run-desired-y r)
                                                    (scroll-run-height r)))
                                              (> (+ (scroll-run-current-y p)
                                                    (scroll-run-height p))
                                                 (scroll-run-desired-y r)))
                                         (set-scroll-run-nrows! p 0))
                                       ;; Reorder runs by copied pixel lines
                                       ;; if truncated.
                                       (when (and truncated?
                                                  (> (scroll-run-nrows p) 0))
                                         (let ((k (- nruns 1)))
                                           (let find-k ()
                                             (let ((rk (vector-ref run-slots k)))
                                               (when (or (= 0 (scroll-run-nrows rk))
                                                         (< (scroll-run-height rk)
                                                            (scroll-run-height p)))
                                                 (set! k (- k 1))
                                                 (find-k))))
                                           (when (< j k)
                                             (let shift ((t j))
                                               (when (< t k)
                                                 (vector-set! run-slots t
                                                              (vector-ref run-slots (+ t 1)))
                                                 (shift (+ t 1)))))
                                           (vector-set! run-slots k p))))))
                                 (jloop (- j 1)))))))
                       (loop (+ i 1))))
                   (unless copy-ok?
                     (return #f))
                   ;; Assign matrix rows for the runs.
                   (for-each
                    (lambda (r)
                      (let ((dv (scroll-run-desired-vpos r))
                            (n (scroll-run-nrows r)))
                        (let loopj ((j 0))
                          (when (< j n)
                            (let* ((to (row-at current (+ dv j)))
                                   (from (row-at desired (+ dv j)))
                                   (to-overlapped-p
                                    (glyph-row-overlapped? to)))
                              (set-glyph-row-redraw-fringe-bitmaps!
                               from (glyph-row-fringe-bitmap-periodic? from))
                              (assign-row to from)
                              (set-glyph-row-enabled! from #f)
                              (set-glyph-row-overlapped! to to-overlapped-p))
                            (loopj (+ j 1))))))
                    (reverse active)))
                 (return (if (> nruns 0) 1 0)))))))))

    (define (%clear-row-tail! window row from-x to-x)
      ;; `clear_end_of_line` from FROM-X to TO-X (frame pixels) on ROW.
      ;;--------------------------------------------------------------
      (when (> to-x from-x)
        (clear-end-of-line-row! (current-display) window 0 (glyph-row-y row)
                                from-x (- to-x from-x)
                                (face->attribute 'default)
                                (cons (glyph-row-ascent row)
                                      (- (glyph-row-height row)
                                         (glyph-row-ascent row))))))

    (define (update-text-area window current desired vpos)
      ;; GNU Emacs's `update_text_area` (`dispnew.c:4739`): update the
      ;; text area of one row, answering `(values CHANGED PARTIAL)`.
      ;; The geometry-differs arm writes the whole desired row and clears
      ;; to the window's edge; the other arm skips glyphs both rows share
      ;; and writes the changed stretches, resynchronising where the rows
      ;; agree again (`dispnew.c:4817`-`:4960`). The C's output cursor is
      ;; the X variable here (rows carry frame pixel x).
      ;;--------------------------------------------------------------
      (let* ((display (current-display))
             (cur-vec (glyph-row-glyphs current))
             (cur-used (glyph-row-used current))
             (des-vec (glyph-row-glyphs desired))
             (des-used (glyph-row-used desired))
             (limit (+ (window-box-left window) (window-box-width window))))
        (if (or (not (glyph-row-enabled? current))
                (not (= (glyph-row-y desired) (glyph-row-y current)))
                (not (= (glyph-row-ascent desired)
                        (glyph-row-ascent current)))
                (not (= (glyph-row-phys-ascent desired)
                        (glyph-row-phys-ascent current)))
                (not (= (glyph-row-phys-height desired)
                        (glyph-row-phys-height current)))
                (not (= (glyph-row-visible-height desired)
                        (glyph-row-visible-height current)))
                (glyph-row-overlapped? current)
                (and (glyph-row-mouse-face? current)
                     (not (and (glyph-row-mode-line? current)
                               (> vpos (if (and (glyph-matrix-tab-line? current)
                                                (glyph-matrix-header-line? current))
                                           1 0)))))
                (not (= (glyph-row-x desired) (glyph-row-x current))))
            (let* ((x (glyph-row-x desired))
                   (end (+ x (%row-glyph-width des-vec des-used))))
              (when (> des-used 0)
                (write-glyphs! display window desired 'text x
                               des-vec des-used))
              (%clear-row-tail! window desired end limit)
              (values #t #f))
            ;; Same geometry: skip equal glyphs and write only changes.
            (let ((desired-stop des-used)
                  (i 0)
                  (x (glyph-row-x desired))
                  (partial? #f)
                  (changed? #f)
                  (broke? #f))
              ;; If the desired row extends its face to the text area end,
              ;; and the current row does not do so at the same position,
              ;; write at least one glyph so the extension takes place.
              (when (and (glyph-row-fill-line? desired)
                         (or (< desired-stop cur-used)
                             (and (= desired-stop cur-used)
                                  (not (glyph-row-fill-line? current)))))
                (set! desired-stop (- desired-stop 1)))
              (let ((stop (min cur-used desired-stop)))
                (let outer ()
                  (unless broke?
                    (when (< i stop)
                      ;; Skip glyphs that both rows have in common.
                      (let skip ()
                        (when (and (< i stop)
                                   (glyph-equal? (vector-ref des-vec i)
                                                 (vector-ref cur-vec i)))
                          (set! x (+ x (glyph-pixel-width
                                        (vector-ref des-vec i))))
                          (set! i (+ i 1))
                          (set! partial? #t)
                          (skip)))
                      ;; Look for a resync point or write a changed run.
                      (when (< i des-used)
                        (let* ((start-x x)
                               (start-hpos i)
                               (current-x x))
                          (let resync ((skip-first? #f))
                            (when (and (< i stop)
                                       (or skip-first?
                                           (not (glyph-equal?
                                                 (vector-ref des-vec i)
                                                 (vector-ref cur-vec i))))
                                       (= x current-x))
                              (set! x (+ x (glyph-pixel-width
                                            (vector-ref des-vec i))))
                              (set! current-x
                                    (+ current-x
                                       (glyph-pixel-width
                                        (vector-ref cur-vec i))))
                              (set! i (+ i 1))
                              (resync #f)))
                          (if (or (= i start-hpos) (not (= x current-x)))
                              ;; No resync: write the rest and stop.
                              (begin
                                (set! i start-hpos)
                                (set! x start-x)
                                (set! broke? #t))
                              (begin
                                (write-glyphs! display window desired 'text
                                               start-x des-vec
                                               (- i start-hpos) start-hpos)
                                (set! changed? #t)
                                (set! partial? #t)))))
                      (outer)))))
              (when (= i 0) (set! partial? #f))
              ;; Write the rest.
              (when (< i des-used)
                (write-glyphs! display window desired 'text x
                               des-vec (- des-used i) i)
                (set! changed? #t))
              ;; Maybe clear to end of line.
              (let* ((des-end (+ (glyph-row-x desired)
                                 (%row-glyph-width des-vec des-used)))
                     (des-width (glyph-row-pixel-width desired))
                     (cur-width (glyph-row-pixel-width current)))
                (cond
                 ((glyph-row-fill-line? desired)
                  ;; Extending face: the fill already covers the tail.
                  #t)
                 ((glyph-row-fill-line? current)
                  (%clear-row-tail! window desired des-end limit)
                  (set! changed? #t))
                 ((< des-width cur-width)
                  (let* ((cur-end (+ (glyph-row-x current)
                                     (%row-glyph-width cur-vec cur-used)))
                         ;; The C sets xlim to -1 (clear to the window's
                         ;; edge) when the cursor was at the end of the
                         ;; old row; this renderer erases the cursor
                         ;; before the update, so the conservative
                         ;; current-row end is used (named departure).
                         (to cur-end))
                    (%clear-row-tail! window desired des-end to)
                    (set! changed? #t))))
              (values changed? partial?))))))

    (define (%make-current-row! current desired)
      ;; GNU Emacs's `make_current` (`dispnew.c:2798`): `assign_row` and
      ;; mark the current row enabled, keeping the current row's
      ;; `mouse_face_p` (the desired row does not know it).
      ;;--------------------------------------------------------------
      (let ((mouse-face? (glyph-row-mouse-face? current)))
        (assign-row current desired)
        (set-glyph-row-enabled! current #t)
        (set-glyph-row-mouse-face! current mouse-face?)))

    (define (update-window-line window current desired vpos)
      ;; GNU Emacs's `update_window_line` (`dispnew.c:5000`): update one
      ;; row's margins and text, redraw its fringes/special glyphs when
      ;; the row changed, then make the desired row current. Answers
      ;; whether the display changed.
      ;;--------------------------------------------------------------
      (let* ((current-row (glyph-matrix-row-ref current vpos))
             (desired-row (glyph-matrix-row-ref desired vpos))
             (changed? #f)
             (partial? #f))
        (when (and current-row desired-row)
          (when (or (glyph-row-mode-line? desired-row)
                    (> (glyph-row-visible-height desired-row) 0))
            ;; Left and right margin areas (`update_marginal_area`).
            (unless (glyph-row-full-width? desired-row)
              (when (or (> (%window-left-margin-cols window) 0)
                        (> (%window-right-margin-cols window) 0))
                (set! changed? #t)
                (draw-row-margins! window desired-row)))
            ;; Update the text area.
            (let-values (((ta-changed ta-partial)
                          (update-text-area window current-row desired-row
                                            vpos)))
              (set! changed? (or changed? ta-changed))
              (set! partial? ta-partial))
            ;; `after_update_window_line_hook` and our special glyphs /
            ;; fringes. The C's condition and the old row diff agree on
            ;; every row whose geometry or flags moved; a row whose
            ;; text changed also needs its markers repainted.
            (when (or changed?
                      (not (row-equal? current-row desired-row)))
              (%draw-row-decorations! window desired-row)))
          ;; Update current row from desired row.
          (let ((was-stipple (glyph-row-stipple? current-row)))
            (%make-current-row! current-row desired-row)
            (when (and partial? was-stipple)
              (set-glyph-row-stipple! current-row #t))))
        changed?))

    (define (update-window! window)
      ;; GNU Emacs's `update_window` (`dispnew.c:4400`): update the rows
      ;; of one window from its desired matrix to its current matrix.
      ;;
      ;; The C order is kept: try `scrolling_window` to copy rows that
      ;; only moved vertically, update every remaining enabled desired
      ;; row through `update_window_line` (which calls
      ;; `update_text_area`, skips unchanged glyphs and makes the row
      ;; current), mark the invisible rows below the bottom invalid, and
      ;; finish. This tree clears the uncovered band below the laid-out
      ;; rows (the frame's own clear in the C); its top is read before
      ;; the scroll disables the reused desired rows, and it is painted
      ;; after the copies so the clear cannot erase a run's source.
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
          ;; wrong face.
          (with-current-buffer (window-buffer window)
            (let* ((display (current-display))
                   (uncovered-top (%uncovered-window-top window desired))
                   (has-enabled?
                    (let loop ((i 0))
                      (cond ((>= i (glyph-matrix-nrows desired)) #f)
                            ((let ((d (glyph-matrix-row-ref desired i)))
                               (and d (glyph-row-enabled? d))) #t)
                            (else (loop (+ i 1))))))
                   ;; `scrolling_window` runs for a window-system frame
                   ;; with an enabled row and scrolling not suppressed.
                   ;; The terminal's update path does not scroll.
                   (scrolled (if (and has-enabled?
                                      (window-system-display? display)
                                      (not (glyph-matrix-no-scrolling? desired)))
                                 (scrolling-window window)
                                 0)))
              (blank-uncovered-window-area! window desired uncovered-top)
              (cond
               ((eq? scrolled #f)
                ;; A host copy failed partway: draw every enabled row
                ;; so the surface is whole whatever pixels the failed
                ;; copies touched.
                (let ((n (min (glyph-matrix-height current)
                              (glyph-matrix-height desired))))
                  (let loop ((i 0))
                    (when (< i n)
                      (let ((d (glyph-matrix-row-ref desired i))
                            (c (glyph-matrix-row-ref current i)))
                        (when (and d c (glyph-row-enabled? d))
                          (draw-glyph-row! window d)
                          (%make-current-row! c d)))
                      (loop (+ i 1))))))
               ((and (integer? scrolled) (< scrolled 0))
                ;; All rows were found equal; `scrolling_window` already
                ;; assigned them to the current matrix (`goto set_cursor`
                ;; in the C skips the row loop and the invalidation).
                #f)
               (else
                (let ((n (min (glyph-matrix-height current)
                              (glyph-matrix-height desired))))
                  (let loop ((i 0))
                    (when (< i n)
                      (let ((d (glyph-matrix-row-ref desired i)))
                        (when (and d (glyph-row-enabled? d))
                          (update-window-line window current desired i)))
                      (loop (+ i 1)))))))
              ;; **Rows below the last visible one are no longer on the
              ;; screen**, whatever the current matrix claimed - the C's
              ;; `update_window` invalidation for variable line heights.
              ;; The all-equal answer skips the row loop and this step,
              ;; as the C's `goto set_cursor` does.
              (unless (and (integer? scrolled) (< scrolled 0))
                (mark-invisible-current-rows! window current desired))))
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
              (let* ((ch (string-ref text k))
                     (ch-str (string ch))
                     (w (max 1 (face-text-width display attrs ch-str))))
                (if (> (+ col w) width)
                    #f
                    (begin
                      (vector-set! vec i
                                   (%new-char-glyph 0 #f (char->integer ch)
                                                    token w))
                      (set! i (+ i 1))
                      (set! col (+ col w))
                      (loop (+ k 1))))))))
        (let fill ((j i))
          (when (< j width)
            (vector-set! vec j
                         (%new-char-glyph
                          0 #f 32 token
                          (max 1 (face-text-width display attrs " "))))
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

    (define (%row-glyph-width glyphs n . rest)
      ;; Sum of glyph pixel widths for N glyphs starting at START (the
      ;; C's pointer walk over a row's glyph array).
      ;;--------------------------------------------------------------
      (let ((start (if (pair? rest) (car rest) 0))
            (end (+ (if (pair? rest) (car rest) 0) n)))
        (let loop ((i start) (w 0))
          (if (>= i end)
              w
              (loop (+ i 1) (+ w (glyph-pixel-width (vector-ref glyphs i))))))))

    (define (%draw-row-decorations! window row)
      ;; The row's non-text painting: the left hscroll `$`, the right
      ;; continuation/truncation marker when there is no right fringe
      ;; (`produce_special_glyphs` / `display_line`), and the fringe
      ;; gutters. `write-glyphs!` has just painted the text area.
      ;;--------------------------------------------------------------
      (let* ((glyphs (glyph-row-glyphs row))
             (n (glyph-row-used row))
             (x0 (glyph-row-x row))
             (display (current-display))
             (box-left (window-box-left window))
             (limit (+ box-left (window-box-width window)))
             (end (+ x0 (%row-glyph-width glyphs n)))
             (truncation-glyph-width
              (max 1 (face-text-width display (default-face-attrs) "$")))
             (continuation-glyph-width
              (max 1 (face-text-width display (default-face-attrs) "\\"))))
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
          (let ((token (face->attribute 'default)))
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
        ;; The left-truncation `$`, the right `\'/$` markers and the
        ;; gutters, shared with `update-window-line`'s partial update.
        (%draw-row-decorations! window row)))

    (define (clear-end-of-line-row! display window index y x width token . args)
      ;; Blank [X, X+WIDTH) - in display units - of the row at pixel Y:
      ;; GNU Emacs's `clear_end_of_line (w, row, area, x)`, whose backend
      ;; takes the row's y from `row` and the width from `window_box_width
      ;; (w, area)`. This tree's callers have the y and the width
      ;; already, so the row is synthesised with the frame's metrics, as
      ;; `write-run!` does.
      ;;--------------------------------------------------------------
      (when (> width 0)
        (let* ((metrics (if (pair? args) (car args) (face-metrics display #f)))
               (metrics metrics))
          (clear-end-of-line! display window
                              (make-glyph-row (vector) 0 x y width
                                              (car metrics)
                                              (+ (car metrics) (cdr metrics))
                                              x x #f)
                              'text x width token))))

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

    (define (write-run! display glyphs y x token)
      ;; Draw GLYPHS - a list, one per cell - at pixel Y, cell column X,
      ;; in TOKEN's face. A *one-run* `write-glyphs!`: the adapter for the
      ;; places that draw a fragment the redisplay made rather than a row
      ;; it built (an overlay string, a special glyph, a mode-line
      ;; segment, the echo area).
      ;;
      ;; **It builds the row the interface asks for.** `write_glyphs`
      ;; takes `(w, row, string, area, len)`, and a backend reads the
      ;; position from the row and the face from each *glyph*
      ;; (`glyph->face_id`), so a fragment has to arrive that way: the
      ;; vector is made with TOKEN on every glyph, and the row is given
      ;; the y and x the caller had.
      ;;--------------------------------------------------------------
      ;; **One glyph per CELL.** The interface asks for `(w, row,
      ;; string, area, len)` where each glyph is one cell, and a caller
      ;; that passes a whole *run* as a single element - the mode line and
      ;; the echo area do, one string for a stretch of text - has to have
      ;; it split, or `write-glyphs!` advances the cursor by one column
      ;; for a thirty-character run and every later run in the row is
      ;; addressed from where that drift left it. Measured, the mode line
      ;; read `-UU-:--- *p32.txt  &  -- L1 C0`.
      (let* ((cells (let loop ((rest glyphs) (acc '()))
                      (cond ((null? rest) (reverse acc))
                            ((string? (car rest))
                             (loop (cdr rest)
                                   (append (reverse
                                            (map char->integer
                                                 (string->list (car rest))))
                                           acc)))
                            ((char? (car rest))
                             (loop (cdr rest)
                                   (cons (char->integer (car rest)) acc)))
                            (else (loop (cdr rest) (cons (car rest) acc))))))
             (n (length cells))
             (unit (car (display-cell-size display)))
             (vec (if (= n 0)
                      (vector)
                      (list->vector
                       (map (lambda (code)
                              (%new-char-glyph 0 #f code token unit))
                            cells)))))
        (when (> n 0)
          ;; **The fragment's row carries the frame's metrics.** The
          ;; baseline a run is drawn on and the height its background
          ;; fills come from the row (GNU Emacs's `compute_line_metrics`
          ;; writes `row->ascent`/`row->height` before the row is drawn),
          ;; and a fragment - a mode-line segment, an overlay string, a
          ;; special glyph - has not been through that walk. It is one
          ;; line of the frame's font, so the frame's own measurements
          ;; are the row's; without them the backend would get a height
          ;; of one pixel and no ascent at all.
          (let ((metrics (face-metrics display #f)))
            (write-glyphs! display #f
                           (make-glyph-row vec n (* x unit) y (max 1 n)
                                           (car metrics)
                                           (+ (car metrics) (cdr metrics))
                                           (* x unit) (* x unit) #f)
                           'text (* x unit) vec n)))))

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
      (let ((copy (substring str start end)))
        (add-text-properties-from-list copy
                                       (text-property-list str start end #f)
                                       (- start))
        copy))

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

    (define (draw-mode-line! line base row-y x0 . rest)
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
      (let* ((mouse (and (pair? rest) (car rest)))
             (m-beg (and mouse (car mouse)))
             (m-end (and mouse (cadr mouse)))
             (m-value (and mouse (caddr mouse)))
             (len (string-length line))
             (runs
              (let loop ((i 0) (acc '()))
                (if (>= i len)
                    (reverse acc)
                    (let* ((face (get-text-property i 'face line))
                           (j (let find ((k (+ i 1)))
                                (if (or (>= k len)
                                        (not (eq? (get-text-property
                                                   k 'face line)
                                                  face)))
                                    k
                                    (find (+ k 1))))))
                      (loop j (cons (list i j face) acc))))))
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
             ;; The token and the box of each piece, once: the same
             ;; work either side of a hover boundary, and the box of the
             ;; *next* piece is what closes the previous one.
             (prepared
              (map (lambda (seg)
                     (let* ((face (caddr seg))
                            (lit? (cadddr seg))
                            (attrs
                             (merge-face-vectors
                              (if lit?
                                  (merge-face-ref m-value (if face face '()))
                                  (if face (merge-face-ref face '()) '()))
                              (merge-face-ref base '())))
                            (box (let ((v (attribute-value attrs ':box)))
                                   (and (not (eq? v *undefined-face-attribute*))
                                        v)))
                            (token (if lit?
                                       (face->attribute
                                        (merge-face-ref m-value
                                                        (if face face '()))
                                        base)
                                       (if face
                                           (face->attribute face base)
                                           (face->attribute base base)))))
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
              (write-run! (current-display)
                          (list (mode-line-substring line i j))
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
            (set!window-last-begv window (buffer-begv buffer))
            (set!window-last-zv window (buffer-zv buffer))
            ;; `BUF_UNCHANGED_MODIFIED`, `BUF_OVERLAY_UNCHANGED_MODIFIED`,
            ;; `BUF_BEG_UNCHANGED` and `BUF_END_UNCHANGED` (`xdisp.c:18328`):
            ;; this redisplay has seen the current text.
            (let ((text (text-editor-text buffer)))
              (set!buffer-text-unchanged-modified
               text (buffer-text-modiff text))
              (set!buffer-text-overlay-unchanged-modified
               text (buffer-text-overlay-modiff text))
              (set!buffer-text-beg-unchanged
               text (- (buffer-text-gpt text) (buffer-text-base text)))
              (set!buffer-text-end-unchanged
               text (- (buffer-text-z text) (buffer-text-gpt text)))))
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
             (line (mode-line-pad
                    (mode-line-truncate
                     ;; `display_mode_lines` (`xdisp.c:29099`) rebinds
                     ;; `selected_window` to WINDOW for the format and
                     ;; keeps the real one in `old_selected_window`.
                     (parameterize ((*old-selected-window* (selected-window))
                                    (*selected-window-override* window))
                       (mode-line-string window))
                     width)
                    width))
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
                     ;; row.
                     (equal-including-properties (window-last-mode-line window)
                                                 record))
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
            (let ((selected (*current-frame*)))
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
                     (*redisplay-in-progress* #t))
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
                                 (marker-position (%window-start mini))))))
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
                              (mark-window-display-accurate-1 w #t))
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
      ;; Every glyph carries the buffer position it came from in its
      ;; `charpos`, so a click lands on that position whether the glyph is
      ;; an ordinary character or one character of an expanded display or
      ;; overlay string.
      ;;--------------------------------------------------------------
      (let ((row (%window-row-at-pixel-y window y)))
        (if (not row)
            ;; No matrix (first display): fall back to the window's start,
            ;; which is the only position known to be there.
            (window-start window)
            (let* ((start (display-pos-pos (glyph-row-start row)))
                   (end (display-pos-pos (glyph-row-end row)))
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
                      (let ((cp (glyph-charpos (vector-ref glyphs i))))
                        (if (and (integer? cp) (> cp 0))
                            cp
                            (+ start i))))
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

    ;; The two seams `textprop.scm`'s `get-char-property-and-overlay`
    ;; uses for a window OBJECT: `w->contents` and
    ;; `overlay_matches_window`.
    (*window-object-buffer-function*
     (lambda (object)
       (and (window-type? object) (window-buffer object))))
    (*overlay-matches-window-function*
     (lambda (window overlay)
       (overlay-applies-to-window? overlay window)))

    (*easy-mmode-make-entry-visible-function*
     easy-mmode--make-entry-visible)
    ))
