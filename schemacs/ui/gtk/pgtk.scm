(define-library (schemacs ui gtk pgtk)
  ;; This library mirrors the role of GNU Emacs's `src/pgtkterm.c': the
  ;; GTK display. `term.sld' is the text terminal's implementation of
  ;; `(schemacs dispnew)''s interface; this is the windowed one -
  ;; same generics, a different surface behind them, and nothing in the
  ;; editor changed to accommodate it. That is the point of the split.
  ;;
  ;; Two things about guile-gi shape this file, both measured rather than
  ;; guessed (GTK-PLAN.md records the experiments):
  ;;
  ;;   * The typelib surface is loaded into THIS module with
  ;;     `typelib->module', and only `<pgtk-display>' and
  ;;     `with-gtk-display' are exported. An R7RS `export' of the
  ;;     typelib's own names fails outright, so the names must stay
  ;;     private; that suits us anyway, since importing them wholesale
  ;;     shadows core bindings (it shadowed `begin').
  ;;   * `push-duplicate-handler!' must be called before any typelib
  ;;     generic is used. Without it every such call fails with a
  ;;     misleading "Too few \"in\" arguments" error.
  ;;
  ;; Drawing is done with guile-cairo, not guile-gi: guile-gi binds no
  ;; cairo primitives (no `move_to', `fill' or `paint'), while guile-cairo
  ;; has them all. The frame is drawn into an image surface we own; when
  ;; Gtk asks the drawing area for a repaint we paint that surface into
  ;; the context it hands us, wrapped as a guile-cairo context.
  ;;
  ;; Positions are pixels, and a character is one pixel - the same
  ;; degenerate case a text terminal is (`term.sld''s `column-width' is
  ;; 1). The editor's redisplay therefore works in cells as it always
  ;; has, and this file multiplies by a font metric to find the pixel.
  ;;
  ;; See GTK-PLAN.md for the plan this library is a step of.

  (import
    (scheme base)
    (scheme char)
    ;; the `:box` parser reads a four-element result
    (only (scheme cxr) caddr cadddr)
    ;; The clipboard comes through Gtk's own C functions, which
    ;; guile-gi does not bind (see the selections section at the end).
    ;; The pointer procedures are `(system foreign)''s; `dynamic-link'
    ;; and `dynamic-func' are core bindings, which an R7RS library
    ;; reaches through `(guile)' - as `frame.sld''s SIGTSTP does.
    (only (system foreign) pointer->procedure procedure->pointer string->pointer
          pointer->string pointer->bytevector bytevector->pointer
          null-pointer? make-pointer pointer-address int void double
          unsigned-int uint32 make-c-struct parse-c-struct %null-pointer)
    ;; Native accessors for the FFI out-parameter scratch buffer the GDK
    ;; event getters write into (see `pgtk-gdk-event-get-state`).
    (only (rnrs bytevectors) bytevector-u32-native-ref
          bytevector-ieee-double-native-ref)
    (only (guile) dynamic-link dynamic-func assq-ref filter
          u32vector->list current-error-port simple-format exit logand
          make-hash-table hash-ref hash-set! hash-clear!)
    ;; `alist-delete' removes one selection from the ownership record;
    ;; `iota' builds the element offsets the 16- and 32-bit selection
    ;; data rows are read at.
    (only (srfi srfi-1) alist-delete iota make-list)
    (only (guile) ash logand logior lognot inexact->exact round
          get-internal-real-time internal-time-units-per-second)
    ;; The tooltip's hide timer is an editor timer, as it is in Emacs's
    ;; Gtk build (`run-at-time` in `Fx_show_tip`, `pgtkfns.c:3319`).
    (only (schemacs core timer) run-at-time cancel-timer)
    (oop goops)
    ;; The drawing primitives, which guile-gi does not bind.
    (cairo)
    ;; guile-gi, with its own `equal?' excepted: importing it wholesale
    ;; would shadow `(scheme base)''s. `connect' stays - which `connect'
    ;; is bound here is measured, not guessed: the duplicate-binding
    ;; `merge-generics' handler (pushed below) merges `(gi)''s connect
    ;; with the typelib surface's at this import, and the merged one is
    ;; the only `connect' that survives a real `(connect <GtkWindow>
    ;; <signal> handler)' call - either half alone reads a null GObject
    ;; and the editor dies.
    (except (gi) equal?)
    (gi repository)
    (gi util)
    ;; The GTK surface, from the module that holds it: see pgtk-names.scm
    ;; for why it is not loaded here. `only' is required - the surface is
    ;; thousands of names and importing them wholesale shadows core
    ;; bindings.
    (only (schemacs ui gtk pgtk-names)
          init-check! <GtkWindow> <GtkDrawingArea>
          display:beep display:get-default
          widget:show-all widget:hide widget:destroy widget:queue-draw
          ;; a *child* widget has to select the events it wants -
          ;; see the button handlers below
          widget:add-events widget:get-window
          widget:can-focus widget:grab-focus widget:set-size-request
          widget:hexpand widget:vexpand window:resizable
          window:resize window:title
          ;; the pointer's own position, which `mouse-position' asks for -
          ;; Emacs's four calls in `pgtk_mouse_position' (`pgtkterm.c:3510')
          display:get-default-seat seat:get-pointer
          window:get-device-position window:get-display
          ;; The mouse pointer's *shape* - `define_frame_cursor`
          ;; (`pgtkterm.c:2853`) is `gdk_window_set_cursor` over the
          ;; edit widget, and the cursors themselves are made with
          ;; `gdk_cursor_new_for_display` (`pgtkfns.c:1573`).
          display:get-default <GdkCursorType> cursor:new-for-display
          window:set-cursor
          container:add
          connect set-prgname set-program-class idle-add
          ;; The main loop the read waits in. Gtk drives it; see
          ;; `pgtk-wait!'.
          main-loop:new main-loop:run main-loop:quit
          ;; Running Gtk's own main loop, which is what stage 2 of the
          ;; front-end work is: the loop is Gtk's, not ours.
          main main-quit
          widget:get-allocated-width
          widget:get-allocated-height widget:get-preferred-width
          keyval-to-unicode
          ;;----------------------------------------------------------------
          ;; The menu bar's widgets - gtkutil.c's `create_menus',
          ;; `make_menu_item` and `make_widget_for_menu_item`.
          ;;
          ;; **Every one of these proxies is held for the display's whole
          ;; life** (`pgtk-hold-widget!'). A guile-gi proxy owns its
          ;; GObject through a toggle reference, so a proxy that is
          ;; collected destroys the widget even though Gtk's container
          ;; holds it - measured: a menu bar that survived one GC built
          ;; and then died with "instance with invalid (NULL) class
          ;; pointer" the moment the collector ran. Emacs has no proxy and
          ;; so no such rule.
          ;;----------------------------------------------------------------
          <GtkBox> <GtkMenuBar> <GtkMenu> <GtkMenuItem> <GtkCheckMenuItem>
          <GtkRadioMenuItem> <GtkSeparatorMenuItem> <GtkLabel>
          <GtkViewport>
          ;; The overlay that lets a scroll bar sit above the drawing
          ;; area, and the scroll bar's own widgets - `gtkutil.c`'s
          ;; `xg_create_scroll_bar`/`xg_finish_scroll_bar_creation`.
          <GtkOverlay> overlay:add-overlay
          widget:set-margin-start widget:set-margin-top
          <GtkScrollbar> <GtkAdjustment> adjustment:new
          range:set-adjustment range:get-adjustment
          range:get-value range:set-value
          adjustment:get-upper adjustment:get-page-size
          adjustment:get-step-increment adjustment:set-page-size
          adjustment:set-step-increment adjustment:set-page-increment
          ;; The file chooser - `gtkutil.c`'s `xg_get_file_with_chooser`
          ;; and `xg_dialog_run`. `GtkFileChooserDialog` has no
          ;; constructor function in the typelib (its C constructor is
          ;; variadic), so it is made with `make` and given its action
          ;; and buttons afterwards - which is what those functions do.
          <GtkCheckButton> <GtkFileChooserDialog> <GtkFileChooserAction>
          check-button:new-with-label toggle-button:set-active
          toggle-button:get-active? label:new
          dialog:add-button dialog:response
          file-chooser:set-action file-chooser:set-local-only
          file-chooser:set-current-folder? file-chooser:set-filename?
          file-chooser:set-current-name file-chooser:get-filename
          file-chooser:set-show-hidden file-chooser:get-show-hidden?
          file-chooser:set-extra-widget
          window:set-title window:set-transient-for window:set-modal
          window:set-destroy-with-parent widget:show
          ;; GSettings, for the desktop's `toolbar-style`
          ;; (`xsettings.c:227`, `:1115`): the schema check first, as
          ;; Emacs's `xg_settings_key_valid_p` does, so a machine without
          ;; the GNOME schemas never reaches `g_settings_new` (which
          ;; aborts on a missing schema).
          settings:new settings:get-string
          settings-schema-source:get-default settings-schema-source:lookup
          settings-schema:get-key
          widget:get-style-context style-context:add-class
          style-context:add-provider
          style-context:add-provider-for-screen
          css-provider:new
          css-provider:load-from-data?
          <GtkOrientation> <GtkAlign>
          box:pack-start box:set-homogeneous
          menu-shell:append menu-item:set-label menu-item:set-submenu
          bin:get-child
          check-menu-item:set-active check-menu-item:active
          radio-menu-item:join-group
          container:remove container:get-children
          label:set-text widget:set-sensitive widget:set-tooltip-text
          ;; The tooltip: `qttip_cb`'s custom label and the query that
          ;; makes Gtk show it now rather than on its own next hover
          ;; query - `xg_show_tooltip` relies on Gtk's own schedule,
          ;; which may already have run before Emacs decided.
          label:set-line-wrap label:set-xalign
          widget:set-has-tooltip widget:trigger-tooltip-query
          tooltip:set-custom
          widget:set-halign widget:set-valign orientable:set-orientation
          ;;----------------------------------------------------------------
          ;; The tool bar's widgets - gtkutil.c's `xg_create_tool_bar`
          ;; (`:5524`) and `xg_make_tool_item` (`:5600`). The bar is
          ;; GTK's own `GtkToolbar`, as it is in Emacs's Gtk build; the
          ;; icons are `GtkImage`s loaded from the same XPM files the
          ;; rest of the port uses.
          ;;----------------------------------------------------------------
          <GtkToolbar> <GtkToolItem> <GtkSeparatorToolItem> <GtkImage>
          <GtkButton> <GtkEventBox> <GtkToolbarStyle> <GtkReliefStyle>
          ;; `find_icon_from_name` (`gtkutil.c:5962`): the icon-theme
          ;; names `x-gtk-map-stock` answers, asked of the toolbar's
          ;; screen's theme.
          icon-theme:has-icon? icon-theme:get-for-screen widget:get-screen
          toolbar:get-icon-size image:new-from-icon-name
          toolbar:insert toolbar:set-style
          tool-item:set-homogeneous box:reorder-child
          button:set-relief widget:set-focus-on-click
          image:set-from-file widget:set-name)
    ;; `symbol->enum`, for the box's orientation; `(gi types)`'
    ;; (pgtk-names holds the typelib itself).
    (only (gi types) symbol->enum)
    ;; The display interface this implements.
    (only (schemacs dispnew)
          menu-show
          <display> *mouse-event-keys* clear-frame-area! clear-end-of-line!
          draw-fringe! fill-frame-remainder!
          fringe-draw-x fringe-draw-y fringe-draw-wd fringe-draw-h
          fringe-draw-bits fringe-draw-bitmap-width fringe-draw-row-offset
          fringe-draw-clear-x fringe-draw-clear-y
          fringe-draw-clear-w fringe-draw-clear-h
          fringe-draw-token fringe-draw-overlay?
          ensure-surface! column-width
          current-display
          delete-frame-display!
          display-cell-size
          display-color-cells display-font-families
          display-set-size!
          ;; `set_frame_offset_hook` and the monitor-attributes hook, as
          ;; display methods - imported here for the same reason the
          ;; pointer queries below are: a `define-method` on a name that
          ;; is not imported makes a fresh generic in this module and
          ;; the real one keeps its default.
          display-set-frame-position display-monitor-attributes
          face-metrics face-text-width face-box smallest-font-height
          draw-box! draw-window-cursor! erase-window-cursor! flush-display!
          key-event->key
          display-mouse-position get-selection line-height read-input-event
          display-ring-bell
          ;; **The pointer queries.** `display-mouse-position` is imported
          ;; right here; these two were *not*, and the `define-method`s
          ;; below therefore made fresh generics in this module while the
          ;; ones `frame.scm` calls kept only the default `#f` - so
          ;; `mouse-absolute-pixel-position` answered `(0 . 0)` for ever
          ;; and `mouse-drag-line` never resized anything. `define-method`
          ;; hides the missing-import class: it silently creates the
          ;; binding, so neither the compiler nor the loader says a word.
          display-mouse-absolute-pixel-position display-set-mouse-pixel-position
          ;; `raise-frame`. The same sweep found this one: its method was
          ;; a private generic too, so `raise-frame` on a Gtk frame was a
          ;; no-op.
          display-raise-frame
          ;; `x-show-tip`/`x-hide-tip`'s display half - GNU Emacs's
          ;; `xg_show_tooltip`/`xg_hide_tooltip` (`gtkutil.c:997`, the
          ;; HAVE_PGTK arm).
          display-show-tip display-hide-tip
          ;; the file chooser the menu's Open and the tool bar's Open
          ;; button reach through `read-file-name`
          x-file-dialog
          realize-face resume-display! screen-size
          clear-realized-face-cache!
          selection-exists? selection-owner?
          display-define-frame-cursor
          display-draw-vertical-border
          display-default-scroll-bar-width
          display-set-window-scroll-bar display-redeem-scroll-bars
          set-selection! suspend-display! update-window-begin!
          glyphs->text update-window-end! scroll-window-bits! write-glyphs!
          draw-glyph-string
          ;; the terminal hooks and the row the Emacs-shaped
          ;; `write-glyphs!` takes (`define-generic`d beside it)
          cursor-to! raw-cursor-to! clear-to-end! clear-frame!
          window-system-display?
          update-begin! update-end! set-terminal-modes! reset-terminal-modes!
          ;; **Whether the menu bar has to be recomputed at all.** GNU
          ;; Emacs's `set_frame_menubar` is reached from `redisplay_window`
          ;; only when `update_mode_line` says so (`xdisp.c:21522`), and
          ;; the hooks and the `menu_items` parse below are its expensive
          ;; half - and they were running on every redisplay, 2.6 ms of
          ;; `flush-display!`'s 7.1 ms per keystroke. See the guard below.
          ;; on every redisplay. Both flags are `xdisp.c`'s and live in
          ;; dispnew for the reason its note gives.
          windows-or-buffers-changed? update-mode-lines?
          underline-line-scaling-flag)
    ;; A glyph and a glyph row, which `write-glyphs!` now reads: the
    ;; pixel y is the row's, and each glyph carries its own face.
    (only (schemacs glyph)
          %glyph-char glyph-char->string glyph-face-id glyph-pixel-width glyph-row-y
          glyph-ascent glyph-descent
          glyph-left-box-line? glyph-right-box-line?
          glyph-row-ascent glyph-row-height glyph-row-glyphs-areas
          glyph-row-full-width?
          glyph-area-left-margin glyph-area-right-margin
          glyph-string-row glyph-string-w glyph-string-area glyph-string-x
          glyph-string-y glyph-string-ybase glyph-string-height
          glyph-string-width glyph-string-background-width glyph-string-face
          glyph-string-hl glyph-string-extends-to-end-of-line?
          glyph-string-nchars glyph-string-char2b
          glyph-string-prev glyph-string-next
          glyph-type glyph-type-char glyph-type-stretch
          glyph-string-glyph-range
          draw-mouse-face)
    ;; The Lisp half of a *read* of a selection this process owns:
    ;; `pgtk-get-local-selection' looks the requested target up in
    ;; `selection-converter-alist' - the C's `Vselection_converter_alist'
    ;; - and calls the handler it finds. See `select.sld'.
    (only (schemacs select)
          *selection-converter-alist*)
    ;; `decode-coding-string' turns the bytes a foreign selection arrived
    ;; as into the tree's code points; that is the half of
    ;; `gui-get-selection' that decodes a `foreign-selection' string, done
    ;; here because this is where the bytes are.
    (only (schemacs coding) decode-coding-string)
    ;; `x_new_font`'s resize: the frame keeps its rows and columns at the
    ;; new font unless `frame-inhibit-implied-resize' says otherwise.
    (only (schemacs frame) adjust-frame-size! *frame-list* frame-width
          frame-height frame-output frame-set-background-mode
          frame-selected-window window-buffer
          ;; `menu-bar-mode` turns the bar off by setting this on every
          ;; frame, and `set_frame_menubar` acts on it.
          frame-parameter
          ;; The tool bar's parsed items, which `update_frame_tool_bar`
          ;; reads - `f->tool_bar_items` and `f->n_tool_bar_items`.
          frame-tool-bar-items frame-tool-bar-items-used
          %frame-tool-bar-lines
          ;; `write-glyphs!` and `clear-end-of-line!` clip to the window's
          ;; body rectangle - the C's guarantee that a row never paints
          ;; outside its window (`build_frame_matrix` and
          ;; `fill_glyph_string` both work from the window's own box).
          window-body-left window-body-width window-left window-width
          window-pixel-left window-pixel-width
          window-box-left window-box-width window-box-top window-box-height
          %window-left-margin-cols %window-right-margin-cols
          ;; ...and vertically to the text area: a row taller than the
          ;; frame's cell (the per-face fonts this backend does not draw
          ;; yet, but which `xdisp.c` lays out) stops at the mode line
          ;; rather than painting over it or the window below.
          window-body-top window-top window-height window-minibuffer-p
          ;; the cursor's window is remembered for the erase, and may
          ;; have been deleted by the time the next redisplay asks for it
          window-live-p)
    ;; Opening a display initializes faces against it, as `term.sld''s
    ;; `with-terminal' does.
    (only (schemacs faces)
          *display-color-cells* *display-type* *frame-background-mode*
          *window-system* face-attribute face-list face-spec-recalc
          set-face-attribute *undefined-face-attribute*)
    (only (schemacs xfaces)
          attribute-value face-attributes-empty merge-face-ref)
    ;; reading a *window's* buffer, not the current one - see
    ;; `pgtk-ensure-font!`
    (only (schemacs buffer) with-current-buffer)
    ;; The file dialog's own two questions of the file system - "does
    ;; this name a directory" and "is it absolute" - which the C asks
    ;; through `Ffile_directory_p` and `Fexpand_file_name`
    ;; (`gtkutil.c:2712-2722`).
    (only (schemacs fileio)
          expand-file-name file-directory-p file-name-nondirectory-part)
    ;; the window being edited, which a prompt takes the selection from
    (only (schemacs minibuffer) minibuffer-selected-window)
    ;; How many cells a character takes - a CJK ideograph is one character
    ;; and two cells, so a run is not `string-length' wide.
    (only (schemacs disp-table) char-display-width)
    ;; The event model, in `character.sld': the modifier bits a decoder
    ;; ORs into an event, the two C functions that fold a keysym into its
    ;; event - `make_ctrl_char' and `apply_modifiers' - and
    ;; `lispy_function_keys', which names a key that is not a character.
    (only (schemacs character)
          apply-modifiers event-basic-type char-ctl char-hyper char-meta char-shift
          char-super function-key-name make-ctrl-char)
    ;; A mouse event needs the *position* it happened at, which is the
    ;; redisplay's own walk - see `posn-at-x-y'.
    ;; The Gtk window-system Lisp: which icon-theme name each tool bar
    ;; image file stands for (`term/pgtk-win.el`, `x-win.el`).
    (only (schemacs ui gtk pgtk-win) x-gtk-map-stock)
    (only (schemacs xdisp) posn-at-x-y remember-mouse-glyph track-mouse
          note-mouse-highlight
          *redisplay-in-progress* *after-redisplay-hook*
          ;; The two hooks `set_frame_menubar` runs before it recomputes
          ;; the bar.
          *activate-menubar-hook* *menu-bar-update-hook*
          ;; `menu-updating-frame`, which `set_frame_menubar` sets before
          ;; it builds the items (`pgtkmenu.c:246`).
          *menu-updating-frame*
          ;; `Ftool_bar_get_system_style`, which decides whether a button
          ;; shows an image, a label or both (`update_frame_tool_bar`),
          ;; and the seam this front end fills with the desktop's own
          ;; `toolbar-style` setting (`xsettings.c`'s GSettings read).
          tool-bar-get-system-style *tool-bar-system-style-function*
          ;; A desktop setting change is a redisplay: `dynamic-setting.el`
          ;; answers a `tool-bar-style` change with
          ;; `(force-mode-line-update t)`.
          force-mode-line-update)
    ;; `run-hooks` is `subr.el`'s, and a hook is the list of procedures
    ;; it is handed.
    (only (schemacs subr) run-hooks)
    ;; A tool bar item's `:image` is an image object - `(image :type ...
    ;; :file ...)` - whose plist begins after the leading symbol
    ;; (`tool-bar-make-keymap-1`).
    (only (schemacs image) image-property)
    ;; The frame's focus, which the window tells us about: it decides
    ;; whether the cursor blinks and whether it is drawn hollow.
    (only (schemacs frame)
          *current-frame*
          ;; `pgtk-title-frame!' gives a window its frame's name as a
          ;; title, as Emacs's `x_window' does from `f->name'
          ;; (`gtkutil.c:1656-1663').
          frame-name frame-output
          ;; The input path finds an event's frame through the window it
          ;; arrived on, and selecting it is what makes typing in a second
          ;; window work - Emacs's `focus-in-event' ends in
          ;; `select-frame-set-input-focus' (`frame.el:1264').
          *frame-list* select-frame
          ;; The thumb's portion adjustment reads the window's frame and
          ;; its line count, as `xg_set_toolkit_scroll_bar_thumb` does
          ;; (`gtkutil.c:5008`).
          window-frame window-total-height scroll-bar-adjust-thumb-portion
          ;; The selection read's failure messages ("No selection: %s"),
          ;; which go through the frame the display belongs to.
          set!frame-message)
    ;; The development back door. `poll-repl!' is a no-op unless
    ;; `main-gtk.scm' was asked to open it; this loop is the only place a
    ;; windowed editor is ever idle, so it is where the REPL gets its turn.
    (only (scheme-utils repl server) poll-repl! repl-wake!)
    ;; **The command loop's two hooks into this display.** When the front
    ;; end's own loop is the one absorbing input, `*dispatch-event*' is
    ;; the procedure an event is handed to and `command-loop-ready?' says
    ;; whether it can take one now; both are #f/the-loop's when a read is
    ;; outstanding instead. See `Pgtk-ENQUEUE!`.
    (only (schemacs keyboard)
          *dispatch-event* *unread-command-events* command-loop-ready?
          *input-pending-p-function*
          ;; a mouse event's own value, for the hand-over path above
          *last-read-event*
          ;; the click-or-drag threshold, in pixels (`keyboard.c:14449`)
          double-click-fuzz
          ;; `read_key_sequence`'s record of what kind of event the last
          ;; one was: the drain below is this front end's stand-in for a
          ;; read, so it makes the same record the read makes.
          record-nonmenu-event!
          ;; What the bar shows: `menu_bar_items`' `[menu-bar]` walk,
          ;; and `menu_separator_name_p`, which the widget builder needs
          ;; to know a `"--"` item from a real one.
          menu-bar-items menu-separator-name?
          ;; The tool bar's item slots - the C's `TOOL_BAR_ITEM_*`
          ;; enum - which `pgtk-set-frame-toolbar!` reads a vector of.
          tool-bar-item-key tool-bar-item-enabled-p tool-bar-item-selected-p
          tool-bar-item-caption tool-bar-item-images tool-bar-item-binding
          tool-bar-item-type tool-bar-item-help tool-bar-item-rtl-image
          tool-bar-item-label tool-bar-item-vert-only tool-bar-item-nslots)
    ;; A menu that is cancelled signals quit, exactly as C-g does.
    (only (schemacs command) signal-quit)
    ;; `menu-bar-open`'s toolkit branch: `pgtk-menu-bar-open`
    ;; (`term/pgtk-win.el:339`) is installed through this seam.
    (only (schemacs menu-bar) *menu-bar-open-function*)
    ;; The platform-independent half of the menu: `menu_items`, the
    ;; `widget_value` tree, and the click's key sequence.
    (only (schemacs menu)
          menu-items menu-items-used menu-items-n-panes
          set!menu-items-n-panes!
          ;; The slot layout and the two flags the popup reads.
          menu-items-pane-name menu-items-pane-prefix menu-items-pane-length
          menu-items-item-name menu-items-item-enable menu-items-item-value
          menu-items-item-equiv-key menu-items-item-definition
          menu-items-item-type menu-items-item-selected menu-items-item-help
          menu-items-item-length
          ;; The C's `!NILP` for a raw enable/selected slot.
          %menu-flag-set?
          MENU-KEYMAPS MENU-FOR-CLICK
          init-menu-items finish-menu-items
          parse-single-submenu digest-single-submenu update-submenu-strings
          find-and-call-menu-selection
          make-widget-value widget-value?
          widget-value-name widget-value-key widget-value-contents
          widget-value-next widget-value-call-data widget-value-button-type
          widget-value-selected? widget-value-enabled? widget-value-help
          set!widget-value-name set!widget-value-contents set!widget-value-next
          set!widget-value-enabled! set!widget-value-button-type
          set!widget-value-selected! set!widget-value-key
          set!widget-value-call-data)
    ;; The bars' widget caches - the performance departure this front end
    ;; makes from `set_frame_menubar`'s rebuild-everything rule and
    ;; `update_frame_tool_bar`'s positional staleness test. Both are on
    ;; the shared core in `widget-cache.scm`. See "The menu bar" and
    ;; "The tool bar" below.
    (only (schemacs ui gtk menubar-cache)
          make-menubar-builder menubar-cache-apply
          menubar-entry-state menubar-entry-start
          menubar-state-children menubar-child-widgets)
    (only (schemacs ui gtk toolbar-cache)
          make-toolbar-builder toolbar-cache-apply toolbar-cache-current?)
    ;; A colour *name* means what `term/tty-colors.el' says it means.
    (only (schemacs term tty-colors) tty-color-standard-values))

  (export
   <pgtk-display>
   with-gtk-display
   pgtk-menu-bar-open
   ;; What opening a display does to the face machinery, so a test can do
   ;; it to a display with no window and then read what it draws - which
   ;; is how the *colour* of a face is checked without an eye on it.
   ;; `term.sld''s `initialize-display-faces!' is the same thing for a
   ;; terminal, and is private for the same reason: only opening a
   ;; display should call it.
   initialize-pgtk-faces!
   ;; The blocking read, exported for tests that drive it without a
   ;; window; nothing in the editor uses it by name.
   pgtk-read-event
   ;; The pointer's glyph filter, exported for the same reason: it is what
   ;; decides whether a motion report is a movement at all, and that is
   ;; worth a test of its own - see `note-mouse-movement'. Nothing in the
   ;; editor calls either by name.
   note-mouse-movement pgtk-mouse-moved
   ;; Call me back in MS milliseconds: how the timer module is told when
   ;; to come back once Gtk owns the loop.
   pgtk-arm-timer!
   ;; Running Gtk's own main loop, and leaving it, for the front end that
   ;; wants the loop to be Gtk's.
   ;; The loop, and the way out of it. `main-gtk' runs the one and hands
   ;; the other to the command loop as its `frame-quit-cont'.
   pgtk-main pgtk-main-quit
   pgtk-enqueue!
   ;; The queue itself, and the drain that dispatches it, for the test
   ;; that pins a queued key being delivered rather than stranded.
   pgtk-queue pgtk-drain-queue!
   ;; What an unchanged bar is compared against: which widget a
   ;; `menu_items' index was built as. Exported for the tests that pin
   ;; the rule without a window.
   pgtk-menubar-widgets pgtk-menubar-widget-at
   ;; The bar's and its menus' stylesheet, as the string the provider is
   ;; loaded from. Exported so a test can hold the rules' *shape* - the
   ;; child-combinator scoping is what keeps an open submenu's labels out
   ;; of its parent item's inversion (see `pgtk-menubar-css-text`).
   pgtk-menubar-css-text
   ;; The current frame written to a PNG: how a windowed editor is
   ;; checked without a pair of eyes on it.
   pgtk-write-screenshot!
   ;; The window, so a test can push a synthetic key at it.
   pgtk-window
   ;; Opening one window and titling it, for the frame backend.
   pgtk-open-window pgtk-title-frame!
   ;; The selection read's own pieces, exported for tests - the same
   ;; reason `pgtk-read-event' and `note-mouse-movement' are. **The local
   ;; half needs no window and no Gtk**: it is the display's own record of
   ;; what it asserted, the converter table in `select.sld', and the C's
   ;; decode, so a test can set the record and read it back without a
   ;; clipboard anywhere. Nothing in the editor calls these by name.
   pgtk-selections
   pgtk-get-local-selection pgtk-clean-local-selection-data
   pgtk-get-selection-internal selection-data-to-lisp-data
   ;; What one character cell measures, in pixels, as `(WIDTH . HEIGHT)'.
   ;; The number is the font's, so a test that samples a cell's pixels has
   ;; to ask rather than assume it - the cell changes when the `default'
   ;; face's height does.
   pgtk-cell-size
   ;; The popup's tree, exported for the same reason: it is a pure
   ;; function of `menu_items' and the flags - the pane-is-a-submenu rule,
   ;; the title's two separators, and the `call_data' index the selection
   ;; walk-back compares against - and all three are worth a test that
   ;; needs no window. Nothing in the editor calls it by name.
   pgtk-popup-build-tree
   )

  (begin

    ;;----------------------------------------------------------------
    ;; The typelib surface, privately
    ;;------------------------------------------------------------------


    ;; Before any generic above is called. Without these two, every
    ;; typelib generic misresolves and fails with "Too few \"in\"
    ;; arguments" - an error that reads like an arity bug and is not.
    (push-duplicate-handler! 'merge-generics)
    (push-duplicate-handler! 'shrug-equals)

    ;;----------------------------------------------------------------
    ;; The metrics of one character
    ;;
    ;; A cell is one pixel as far as the interface is concerned, but a
    ;; real font needs a real box to draw in, so the driver keeps the
    ;; cell's size in pixels and multiplies. The font is monospace, so
    ;; one advance serves every character.
    ;;
    ;; **The numbers are the font's, not this file's.** GNU Emacs's
    ;; `realize_default_face' (`xfaces.c:6062') opens the `default'
    ;; face's font and `x_new_font' (`xterm.c:27127') takes the frame's
    ;; measurements from the font that came back - `FRAME_COLUMN_WIDTH'
    ;; is the font's average width, `FRAME_LINE_HEIGHT' its height, and
    ;; the baseline sits at its ascent. That is what `pgtk-ensure-font!'
    ;; does below, and it is the whole of what
    ;; `global-text-scale-adjust' (`face-remap.sld') needs: the command
    ;; changes the `default' face's `:height', and the next redisplay
    ;; opens the font at the new size and measures it again.
    ;;
    ;; The values below are what a 15-pixel monospace font measures - the
    ;; numbers this file used to keep by hand - so that anything drawn
    ;; before the first realization still has a cell to draw in. They are
    ;; replaced before a frame is drawn.
    ;;
    ;; Two departures, and both are about *where* the metrics live:
    ;;
    ;;   * they are the process's, where Emacs keeps them on the frame
    ;;     (`FRAME_COLUMN_WIDTH'). Every display here is opened at the
    ;;     same resolution and the `default' face is global, so one set
    ;;     answers for all of them - until a frame wants a font of its
    ;;     own, which nothing here asks for yet;
    ;;   * the family is fixed to "monospace", where Emacs takes
    ;;     `:family' from the face. Opening a different family would also
    ;;     need `:foundry', `:weight' and `:slant' to be honoured, and
    ;;     those are font specs rather than measurements.
    ;;------------------------------------------------------------------

    (define *font-family* "monospace")
    (define *font-description* #f)
    ;; ^ The `PangoFontDescription' the layouts are set to, remade when
    ;; the size changes.
    (define *default-face-height* #f)
    ;; ^ The `:height' the current font was opened at, in tenths of a
    ;; point - the face attribute's own unit. This is what tells a
    ;; redisplay that the face has changed since the font was opened.
    (define *font-pixel-size* 15)
    (define *cell-width* 9)
    (define *cell-height* 18)
    (define *font-ascent* 13)
    ;; ^ The baseline's place in a cell, measured from the cell's top:
    ;; the font's ascent. 13 is what the `(- *cell-height* 5)' this file
    ;; used to compute at every baseline works out to for the 18-row
    ;; cell the constants above describe.
    (define *font-underline-thickness* 1)
    ;; ^ The frame font's underline thickness, from Pango's metrics -
    ;; `pgtk_draw_glyph_string`'s `font->underline_thickness` (`pgtkterm.c`),
    ;; which a face with no font of its own draws with.

    (define (cell-x x) (* x *cell-width*))
    (define (cell-y y) (* y *cell-height*))

    (define (pgtk-cell-size)
      ;; The cell the text is drawn in, as `(WIDTH . HEIGHT)' in pixels -
      ;; the two numbers the redisplay's coordinates are multiplied by.
      ;; Emacs keeps them on the frame (`FRAME_COLUMN_WIDTH' and
      ;; `FRAME_LINE_HEIGHT'); they are the process's here, which the
      ;; section above explains.
      ;;--------------------------------------------------------------
      (cons *cell-width* *cell-height*))

    ;;----------------------------------------------------------------
    ;; Text, through Pango
    ;;----------------------------------------------------------------
    ;;
    ;; **Cairo's own `cairo-show-text' does no font fallback, and this
    ;; editor's text needs it.** It draws with the one face
    ;; `cairo-select-font-face' chose - "monospace" - and a character that
    ;; face has no glyph for comes out as the *missing glyph box*.
    ;; Measured: `\U00010400' (Deseret) draws as a box through the toy API
    ;; and as the glyph through Pango, on this machine, with the same
    ;; bytes arriving in both cases. A terminal is unaffected, which is why
    ;; this is the GTK front end only: the terminal asks its own font stack
    ;; for the glyph, and `ncurses' draws the character correctly.
    ;;
    ;; Pango lays a run out glyph by glyph, asking every font that can
    ;; answer, which is exactly the fallback that is missing - and it is
    ;; what every toolkit widget and Emacs's own GTK front end do.
    ;;
    ;; **It is reached by FFI rather than through the `PangoCairo'
    ;; typelib, and that is a real limitation rather than a preference.**
    ;; `pango_cairo_create_layout' takes a `cairo_t *'; the typelib's
    ;; binding of it is a guile-gi generic that accepts only a context gi
    ;; itself made, and the context here is guile-cairo's - a different
    ;; Goops class wrapping the same pointer. Handing it over fails with
    ;; "No applicable method", and so does the raw pointer from
    ;; `cairo-context->pointer'. So the functions are called directly,
    ;; through the same `dynamic-func' the clipboard FFI below uses, and
    ;; the pointer bridge takes the `cairo_t *' across.
    ;;
    ;; `pango_layout_new' needs no cairo at all - only a font map - so the
    ;; layout is made once from the font map's default context and reused
    ;; for every run, which is also what keeps this off the per-character
    ;; path.

    (define pango-foreign-fn
      (lambda (lib name ret args)
        (pointer->procedure ret (dynamic-func name (dynamic-link lib)) args)))

    (define pango-font-map-default
      (pango-foreign-fn "libpangocairo-1.0.so.0" "pango_cairo_font_map_get_default"
                        '* '()))
    (define pango-font-map-create-context
      (pango-foreign-fn "libpango-1.0.so.0" "pango_font_map_create_context"
                        '* (list '*)))
    (define pango-layout-new
      (pango-foreign-fn "libpango-1.0.so.0" "pango_layout_new" '* (list '*)))
    (define pango-layout-set-text
      (pango-foreign-fn "libpango-1.0.so.0" "pango_layout_set_text"
                        void (list '* '* int)))
    (define pango-layout-set-font-description
      (pango-foreign-fn "libpango-1.0.so.0" "pango_layout_set_font_description"
                        void (list '* '*)))
    (define pango-font-description-from-string
      (pango-foreign-fn "libpango-1.0.so.0" "pango_font_description_from_string"
                        '* (list '*)))
    (define pango-font-description-set-absolute-size
      (pango-foreign-fn "libpango-1.0.so.0"
                        "pango_font_description_set_absolute_size"
                        void (list '* double)))
    (define pango-layout-get-baseline
      (pango-foreign-fn "libpango-1.0.so.0" "pango_layout_get_baseline"
                        int (list '*)))
    (define pango-cairo-update-layout
      (pango-foreign-fn "libpangocairo-1.0.so.0" "pango_cairo_update_layout"
                        void (list '* '*)))
    (define pango-cairo-show-layout
      (pango-foreign-fn "libpangocairo-1.0.so.0" "pango_cairo_show_layout"
                        void (list '* '*)))

    ;; The font's own measurements, which are what a cell is made of.
    ;; `pango_font_get_metrics' is a Pango font's metrics, and the three
    ;; numbers below are the ones Emacs's `x_new_font' reads off a
    ;; `struct font'.
    (define pango-context-load-font
      (pango-foreign-fn "libpango-1.0.so.0" "pango_context_load_font"
                        '* (list '* '*)))
    (define pango-font-get-metrics
      (pango-foreign-fn "libpango-1.0.so.0" "pango_font_get_metrics"
                        '* (list '* '*)))
    (define pango-font-metrics-get-ascent
      (pango-foreign-fn "libpango-1.0.so.0" "pango_font_metrics_get_ascent"
                        int (list '*)))
    (define pango-font-metrics-get-descent
      (pango-foreign-fn "libpango-1.0.so.0" "pango_font_metrics_get_descent"
                        int (list '*)))
    (define pango-font-metrics-get-height
      (pango-foreign-fn "libpango-1.0.so.0" "pango_font_metrics_get_height"
                        int (list '*)))
    (define pango-font-metrics-get-approximate-char-width
      (pango-foreign-fn "libpango-1.0.so.0"
                        "pango_font_metrics_get_approximate_char_width"
                        int (list '*)))
    ;; The underline's thickness in Pango units - `struct font`'s
    ;; `underline_thickness`, which `pgtk_draw_glyph_string` draws the
    ;; rule with.
    (define pango-font-metrics-get-underline-thickness
      (pango-foreign-fn "libpango-1.0.so.0"
                        "pango_font_metrics_get_underline_thickness"
                        int (list '*)))
    ;; The resolution Pango converts a point size at. Emacs does that
    ;; conversion itself with `POINT_TO_PIXEL' (`font.h:572') at
    ;; `FRAME_RES (f)'; here the number is the same one, asked of the font
    ;; map - and it is asked so that the conversion is the C's arithmetic
    ;; rather than a size handed to Pango in points and left to it.
    (define pango-font-map-get-resolution
      (pango-foreign-fn "libpangocairo-1.0.so.0"
                        "pango_cairo_font_map_get_resolution"
                        double (list '*)))
    ;; The three frees, because every size change opens a font and makes a
    ;; description: Emacs closes the old font when it realizes the face
    ;; again (`font_close_object'), and a `defcustom' the user can hold a
    ;; key down on must not leak one font per step.
    (define pango-font-description-free
      (pango-foreign-fn "libpango-1.0.so.0" "pango_font_description_free"
                        void (list '*)))
    (define pango-font-metrics-unref
      (pango-foreign-fn "libpango-1.0.so.0" "pango_font_metrics_unref"
                        void (list '*)))
    (define gobject-unref
      (pango-foreign-fn "libgobject-2.0.so.0" "g_object_unref"
                        void (list '*)))

    ;;----------------------------------------------------------------
    ;; Per-face fonts
    ;;
    ;; GNU Emacs gives every realized face its own font, and a glyph's
    ;; advance, ascent and descent come from that font. The functions
    ;; below are the Pango spelling of building one from a face's
    ;; attributes: `font_load_for_lface`'s job (`xfaces.c`), as far as
    ;; Pango can express it. `plans/PER-FACE-FONTS.md` is the plan; this
    ;; is stage 1, the measurement half.
    ;;
    ;; **A description is built with the setters, not from a string.** A
    ;; family name may contain spaces, which Pango's description-string
    ;; parser cannot tell from the style words that follow it; the
    ;; setters have no such ambiguity.
    ;;------------------------------------------------------------------

    (define pango-font-description-new
      (pango-foreign-fn "libpango-1.0.so.0" "pango_font_description_new"
                        '* (list)))
    (define pango-font-description-set-family
      (pango-foreign-fn "libpango-1.0.so.0" "pango_font_description_set_family"
                        void (list '* '*)))
    (define pango-font-description-set-weight
      (pango-foreign-fn "libpango-1.0.so.0" "pango_font_description_set_weight"
                        void (list '* int)))
    (define pango-font-description-set-style
      (pango-foreign-fn "libpango-1.0.so.0" "pango_font_description_set_style"
                        void (list '* int)))
    (define pango-font-description-set-stretch
      (pango-foreign-fn "libpango-1.0.so.0" "pango_font_description_set_stretch"
                        void (list '* int)))
    ;; The layout's logical extents, in PANGO units: what
    ;; `font->driver->text_extents' answers in pixels, and the width half
    ;; of `it->pixel_width`.
    (define pango-layout-get-size
      (pango-foreign-fn "libpango-1.0.so.0" "pango_layout_get_size"
                        void (list '* '* '*)))

    (define *pango-scale* 1024)
    ;; ^ `PANGO_SCALE': Pango counts in 1/1024 of a device unit, and
    ;; `pango_layout_get_baseline' answers in those.

    (define (pango-units->pixels units)
      ;; PANGO units as whole device pixels. `lround', which is what
      ;; `ftcrfont.c' rounds its own extents with.
      ;;--------------------------------------------------------------
      (inexact->exact (round (/ units *pango-scale*))))

    (define (point->pixel points dpi)
      ;; GNU Emacs's `POINT_TO_PIXEL' (`font.h:572'), which is where a
      ;; font spec's point size becomes the pixel size a font is opened
      ;; at: `(POINT * DPI / 72 + 0.5)', truncated.
      ;;--------------------------------------------------------------
      (inexact->exact (truncate (+ (/ (* points dpi) 72.0) 0.5))))

    (define (pixel->point pixels dpi)
      ;; GNU Emacs's `PIXEL_TO_POINT' (`font.h:579'): the point size
      ;; closest to a pixel size, which is how `set_lface_from_font'
      ;; gives the `default' face its `:height' when the face has none.
      ;; Multiply by ten at the call site for `:height''s tenths.
      ;;--------------------------------------------------------------
      (inexact->exact (truncate (+ (/ (* pixels 72.0) dpi) 0.5))))

    (define (pgtk-realize-font! pixels)
      ;; Open the font at PIXELS and take the cell's measurements from
      ;; it - Emacs's `realize_default_face' and `x_new_font' in one
      ;; place.
      ;;
      ;; The layout is given an *absolute* size in device units, which is
      ;; `pango_font_description_set_absolute_size''s own unit; see
      ;; `pgtk-ensure-layout!' for why it is not the description string.
      ;;--------------------------------------------------------------
      (let* ((context (pango-font-map-create-context (pango-font-map-default)))
             (fd (pango-font-description-from-string
                  (string->pointer *font-family*)))
             (was *font-description*))
        (pango-font-description-set-absolute-size fd (* pixels *pango-scale*))
        (let* ((font (pango-context-load-font context fd))
               (metrics (pango-font-get-metrics font (make-pointer 0))))
          (set! *font-pixel-size* pixels)
          (set! *font-ascent*
                (pango-units->pixels (pango-font-metrics-get-ascent metrics)))
          ;; **The line height is ascent plus descent**, which is the C's
          ;; own assignment: `FRAME_LINE_HEIGHT (f) = font_ascent +
          ;; font_descent' (`pgtkterm.c:897'), as `xterm.c:27144' and the
          ;; other window systems'. Pango's `get-height' is a different
          ;; number - it excludes part of the internal leading - and the
          ;; mismatch was a row a pixel taller than the cell: 20 against
          ;; 19 for this font, so the last text row of a window reached
          ;; into the mode line's row and its bottom half was painted
          ;; over - the truncated last line of the completions window.
          ;; `row-metrics' (`face-metrics' on this display) answers the
          ;; same ascent plus descent, which is why the two disagreed.
          (set! *cell-height*
                (max 1
                     (+ (pango-units->pixels
                         (pango-font-metrics-get-ascent metrics))
                        (pango-units->pixels
                         (pango-font-metrics-get-descent metrics)))))
          (set! *cell-width*
                (max 1 (pango-units->pixels
                        (pango-font-metrics-get-approximate-char-width metrics))))
          (set! *font-underline-thickness*
                (max 1 (pango-units->pixels
                        (pango-font-metrics-get-underline-thickness metrics))))
          ;; The measurements are taken, so the font and its metrics can
          ;; go; the *description* is what the layouts are given, so it is
          ;; kept - and the one it replaces is freed, every layout that
          ;; was given it having been dropped just below.
          (pango-font-metrics-unref metrics)
          (gobject-unref font)
          (set! *font-description* fd)
          (when was (pango-font-description-free was))
          ;; **A layout keeps the description it was given**, so one made
          ;; at the old size goes on drawing at the old size however the
          ;; face changes. Every display's is dropped and remade - the
          ;; same thing Emacs's `fonts_changed' forces.
          (for-each (lambda (d) (set! (pgtk-layout d) #f)) (*pgtk-displays*))
          ;; The realized faces were interned against the old default
          ;; size - a face's relative `:height` was resolved with it - so
          ;; they go with the font, as `clear_face_cache` does for a
          ;; frame whose font changed.
          (for-each clear-realized-face-cache! (*pgtk-displays*))
          ;; The per-face fonts were opened at the old default (a
          ;; relative `:height` scales against it), so their descriptions
          ;; and the widths measured with them go with it.
          (%reset-face-font-cache!))))

    (define (pgtk-ensure-font!)
      ;; The frame's measurements, from the `default' face's `:height'.
      ;;
      ;; This is `realize_default_face' + `x_new_font': the face says how
      ;; big the text is, in tenths of a point; the pixel size is that at
      ;; the display's resolution; and the cell is whatever the font that
      ;; comes back measures. A face with no height - a fresh one, or one
      ;; `face-spec-recalc' has just reset - takes the height of the font
      ;; already open, which is `set_lface_from_font`'s rule
      ;; (`xfaces.c:2221') and what keeps a reset from moving the text.
      ;;
      ;; Nothing is done when the face has not changed, so this costs a
      ;; face read per call - which is why it can be asked on the
      ;; redisplay's own path (`screen-size').
      ;;--------------------------------------------------------------
      (let* ((dpi (pango-font-map-get-resolution (pango-font-map-default)))
             ;; **The frame's `default' face, not the selected buffer's
             ;; remapped one.** A frame's font is `set_lface_from_font`'s
             ;; (`xfaces.c:2221'): the `default' face's own attributes,
             ;; opened once per frame. A buffer's `text-scale-mode' is a
             ;; relative `:height' in that buffer's
             ;; `face-remapping-alist', and Emacs realizes it into the
             ;; faces of that window's rows - it does not reopen the
             ;; frame's font. Merging the face through the selected
             ;; buffer here is what made one buffer's scale resize the
             ;; whole frame and switching away resize it back; the rows
             ;; get their own heights from `row-metrics' now, so the
             ;; frame's grid stays the frame's and a scaled buffer's
             ;; lines are taller inside it.
             ;;
             ;; A face with no height at all - a fresh one, or one
             ;; `face-spec-recalc' has just reset - takes the height of
             ;; the font already open, which is the rule below.
             (height (face-attribute 'default ':height)))
        ;; `unspecified' and nil are both "the face does not say": only a
        ;; number can be a height. A face with none takes the height of
        ;; the font already open, which is what `set_lface_from_font'
        ;; does for a face whose height is unspecified.
        ;;
        ;; **The merge can answer a *relative* height** - a flonum is a
        ;; scale factor, which is what `text-scale-mode` remaps with -
        ;; and `merge_face_heights` (`xfaces.c:2253') resolves it against
        ;; an absolute one: "relative X absolute => absolute". The
        ;; absolute here is the face's own `:height`, which is the last
        ;; size realized. A relative height is therefore a scale of the
        ;; *unscaled* face, not of the last scaled one - otherwise two
        ;; steps would compound into four.
        (let ((own (face-attribute 'default ':height)))
          (when (not (number? own))
            (set! own (pixel->point (* 10 *font-pixel-size*) dpi))
            (set-face-attribute 'default #f ':height own))
          (when (not (number? height))
            (set! height (pixel->point (* 10 *font-pixel-size*) dpi)))
          (when (inexact? height)
            (set! height (inexact->exact (round (* height own)))))
          (unless (eqv? height *default-face-height*)
            (pgtk-realize-font! (point->pixel (/ height 10.0) dpi))
            ;; **`x_new_font`'s last act** (`xterm.c:27145'): ask for the
            ;; frame to keep its rows and columns at the *new* font, unless
            ;; something has inhibited an implied resize:
            ;;
            ;;   adjust_frame_size (f, FRAME_COLS (f) * FRAME_COLUMN_WIDTH (f),
            ;;                      FRAME_LINES (f) * FRAME_LINE_HEIGHT (f),
            ;;                      3, false, Qfont);
            ;;
            ;; The widths are the new cell's, which is the whole point -
            ;; the request is the pixels the frame's current column and
            ;; row count need *now*. Multiplying by the old cell asked for
            ;; the frame's existing pixels, so the "keep the columns"
            ;; option could never grow it, and the row count drifted as
            ;; the two disagreed.
            (set! *default-face-height* height)
            (for-each
             (lambda (frame)
               (let ((d (frame-output frame)))
                 (when d
                   ;; `adjust_frame_size`'s `Qfont` case: inhibit 3, which
                   ;; resizes only if `frame_inhibit_resize` allows it.
                   (adjust-frame-size! frame
                                       (* (frame-width frame) *cell-width*)
                                       (* (frame-height frame) *cell-height*)
                                       3 #f 'font))))
             (*frame-list*))))))

    (define (pgtk-ensure-layout! d)
      ;; D's text layout, made once. It belongs to a font map and not to a
      ;; cairo context, so a resize - which remakes the surface and the
      ;; context - does not invalidate it. A *font* size change does:
      ;; `pgtk-realize-font!' drops the layout of every open display, and
      ;; this makes the next one with the description that replaced it.
      ;;--------------------------------------------------------------
      (or (pgtk-layout d)
          (let ((layout (pango-layout-new
                         (pango-font-map-create-context (pango-font-map-default)))))
            ;; The description is made by `pgtk-realize-font!', which sets
            ;; its size in *device* units. That is deliberate: Pango reads
            ;; a size in a description string as *points*, which at this
            ;; resolution is a quarter again as large - `monospace 15' drew
            ;; 20-pixel glyphs where `cairo-set-font-size cr 15' drew 15 -
            ;; and `set_absolute_size' is the device-unit spelling.
            (unless *font-description* (pgtk-ensure-font!))
            (pango-layout-set-font-description layout *font-description*)
            (set! (pgtk-layout d) layout)
            layout)))

    (define (pgtk-show-text! d text x baseline . description)
      ;; TEXT with its left edge at X and its *baseline* at BASELINE.
      ;;
      ;; DESCRIPTION, when given and not #f, is the `PangoFontDescription'
      ;; the run is drawn in - the face's own font (`realize-face-token`
      ;; interns it). Without one, the frame's font is set on the layout
      ;; first: the layout is shared by every run of the frame, so a run
      ;; that inherited the previous run's face font would draw in it.
      ;;
      ;; Pango places a layout by its top-left corner, so the move
      ;; subtracts the layout's own baseline - which is what makes this a
      ;; drop-in for `cairo-show-text', whose point is the baseline.
      ;;--------------------------------------------------------------
      (let* ((cr (pgtk-cr d))
             (cairo-t (cairo-context->pointer cr))
             (layout (pgtk-ensure-layout! d))
             (face-font (and (pair? description) (car description))))
        (unless *font-description* (pgtk-ensure-font!))
        (pango-layout-set-font-description layout
                                           (or face-font *font-description*))
        (pango-layout-set-text layout (string->pointer text "UTF-8") -1)
        (pango-cairo-update-layout cairo-t layout)
        (cairo-move-to cr x (- baseline (/ (pango-layout-get-baseline layout)
                                           *pango-scale*)))
        (pango-cairo-show-layout cairo-t layout)))

    (define (pgtk-show-text-run! d text x baseline description expected-width)
      ;; Draw a whole run as one Pango layout when its shaped advance equals
      ;; EXPECTED-WIDTH - the sum of the per-glyph advances the row was laid
      ;; out with. Monospace text (the ordinary case) matches exactly; if
      ;; shaping/kerning would move any glyph, answer #f so the caller draws
      ;; the run a glyph at a time as before. One layout per face run instead
      ;; of one per character is the difference between a redisplay that
      ;; spends most of its time in Pango and one that doesn't.  The layout
      ;; is shared and left with this run's text/description, like
      ;; `pgtk-show-text!`.
      ;;--------------------------------------------------------------
      (let* ((cr (pgtk-cr d))
             (cairo-t (cairo-context->pointer cr))
             (layout (pgtk-ensure-layout! d))
             (face-font (and (pair? description) (car description)))
             (width-ptr (make-c-struct (list int) (list 0)))
             (height-ptr (make-c-struct (list int) (list 0))))
        (unless *font-description* (pgtk-ensure-font!))
        (pango-layout-set-font-description layout
                                           (or face-font *font-description*))
        (pango-layout-set-text layout (string->pointer text "UTF-8") -1)
        (pango-layout-get-size layout width-ptr height-ptr)
        (if (not (= (pango-units->pixels
                     (car (parse-c-struct width-ptr (list int))))
                    expected-width))
            #f
            (begin
              (pango-cairo-update-layout cairo-t layout)
              (cairo-move-to cr x (- baseline (/ (pango-layout-get-baseline layout)
                                                 *pango-scale*)))
              (pango-cairo-show-layout cairo-t layout)
              #t))))

    ;;----------------------------------------------------------------
    ;; Faces
    ;;
    ;; `realize-face' answers a token the redisplay treats as opaque -
    ;; except that `xdisp.sld''s `extend-fill-token' compares it with
    ;; `eqv?` against the default token, so it must be an INTEGER and 0
    ;; must mean "no face".
    ;; Faces are therefore interned to ids here, and the id's
    ;; attributes are kept beside it.
    ;;------------------------------------------------------------------

    (define (%colour-name name)
      ;; A colour name as the standard table spells it: lower case, with
      ;; no spaces. X's own name matching is case-insensitive and ignores
      ;; spaces - "DarkOrange", "darkorange" and "dark orange" all name
      ;; one colour - and a GUI frame gets that from the X server, since
      ;; `xfaces.c' hands the name to `XParseColor'. There is no X here,
      ;; so the normalisation is done by hand.
      ;;--------------------------------------------------------------
      (list->string
       (filter (lambda (c) (not (char=? c #\space)))
               (string->list (string-downcase name)))))

    (define (colour->rgb value)
      ;; A face colour as three cairo components, or #f when the face
      ;; does not name one. VALUE is a pixel integer, a colour name, or
      ;; the unspecified marker.
      ;;
      ;; A name is looked up in `term/tty-colors.el''s table - the same
      ;; table a terminal uses - rather than parsed here, because that is
      ;; where this editor already says what a colour name means.
      ;; `tty-color-standard-values' and not `tty-color-values': the
      ;; latter gives the *terminal's* rendering of a colour, which maps
      ;; `gray' to the palette's white.
      ;;--------------------------------------------------------------
      (cond
       ((integer? value)
        (list (/ (logand (ash value -16) 255) 255.0)
              (/ (logand (ash value -8) 255) 255.0)
              (/ (logand value 255) 255.0)))
       ((string? value)
        ;; The name as written, then the name normalised - see
        ;; `%colour-name'. Without the second try EVERY face realized to
        ;; the plain token on GTK and none of them drew in colour: the
        ;; standard specs' `(min-colors 88)' and `(min-colors 16)'
        ;; branches name "Firebrick", "chocolate1", "DarkOrange" and
        ;; "dark cyan", while the table's entries are "firebrick",
        ;; "chocolate1", "darkorange" and "darkcyan". A terminal never
        ;; met the difference, because its 8-colour branch names
        ;; "yellow", "red" and "magenta", which are spelled the same
        ;; either way.
        (let ((rgb (or (tty-color-standard-values value)
                       (tty-color-standard-values (%colour-name value)))))
          (and (list? rgb)
               (= 3 (length rgb))
               (map (lambda (c) (/ c 65535.0)) rgb))))
       (else #f)))

    (define (box-spec box fg bg)
      ;; BOX parsed as `(COLOUR VWIDTH HWIDTH TYPE)`, or `#f` for no
      ;; box. TYPE is `simple`, `raised` or `sunken`.
      ;;
      ;; The defaults are `xfaces.c:6445`'s: a colour string is a
      ;; one-pixel simple box in that colour; a number is a simple box
      ;; in the face's foreground, `N` pixels wide vertically and
      ;; horizontally (`(abs n) . n`); a `(VWIDTH . HWIDTH)` cons is the
      ;; same with the two widths given; and the plist form starts as a
      ;; one-pixel simple box in the foreground and takes `:line-width`,
      ;; `:color` and `:style` from there. `flat-button` with no colour
      ;; uses the *background* instead, which is the C's one exception
      ;; (`xfaces.c:6528`).
      ;;--------------------------------------------------------------
      (define fg* (or fg (list 0.0 0.0 0.0)))
      (define bg* (or bg (list 1.0 1.0 1.0)))
      (cond
       ((not box) #f)
       ((eq? box #t) (list fg* 1 1 'simple))
       ((string? box) (list (or (colour->rgb box) fg*) 1 1 'simple))
       ((integer? box) (list fg* (abs box) box 'simple))
       ((and (pair? box) (integer? (car box)) (integer? (cdr box)))
        (list fg* (car box) (cdr box) 'simple))
       ((pair? box)
        (let ((colour #f) (explicit? #f) (flat? #f) (vwidth 1) (hwidth 1)
              (type 'simple))
          (let loop ((rest box))
            (when (pair? rest)
              (when (pair? (cdr rest))
                (let ((keyword (car rest)) (value (cadr rest)))
                  (cond
                   ((eq? keyword ':line-width)
                    (cond
                     ((integer? value)
                      (set! vwidth (abs value))
                      (set! hwidth value))
                     ((and (pair? value) (integer? (car value))
                           (integer? (cdr value)))
                      (set! vwidth (car value))
                      (set! hwidth (cdr value)))))
                   ((eq? keyword ':color)
                    (when (string? value)
                      (let ((rgb (colour->rgb value)))
                        (when rgb
                          (set! colour rgb)
                          (set! explicit? #t)))))
                   ((eq? keyword ':style)
                    (cond ((eq? value 'released-button)
                           (set! type 'raised))
                          ((eq? value 'pressed-button)
                           (set! type 'sunken))
                          ((eq? value 'flat-button)
                           (set! type 'simple)
                           (set! flat? #t)))))))
              (loop (cddr rest))))
          ;; A plain box defaults to the foreground; a 3D one and
          ;; `flat-button` default to the background (the manual's rule,
          ;; which is what the C's relief colours and its flat-button
          ;; branch amount to).
          (cond ((and (eq? type 'simple) explicit?)
                 (list colour vwidth hwidth type))
                ((and (eq? type 'simple) flat?)
                 (list bg* vwidth hwidth type))
                ((eq? type 'simple)
                 (list fg* vwidth hwidth type))
                ;; raised/sunken without a colour: shadows from the
                ;; face's background (`pgtk_setup_relief_colors`).
                ((not explicit?) (list bg* vwidth hwidth type))
                (else (list colour vwidth hwidth type)))))
       (else #f)))


    (define (%face-decoration-value attrs attribute)
      ;; A decoration attribute (`:overline`, `:strike-through`) as the
      ;; token stores it: #f for absent/nil, the colour string when one
      ;; was given, #t for the default foreground colour.
      ;;--------------------------------------------------------------
      (let ((v (attribute-value attrs attribute)))
        (cond ((eq? v *undefined-face-attribute*) #f)
              ((not v) #f)
              ((string? v) v)
              (else #t))))

    (define (rgb-lighten rgb)
      ;; Emacs makes the light relief with `x_alloc_lighter_color`'s
      ;; factor 1.2 (`pgtkterm.c:1848`). That function also works in
      ;; the display's colour depth and tries a delta; this frame's
      ;; colours are already floats, so the factor is applied to them.
      ;;--------------------------------------------------------------
      (map (lambda (v) (min 1.0 (* v 1.2))) rgb))

    (define (rgb-darken rgb)
      ;; The dark relief: factor 0.6 (`pgtkterm.c:1850`).
      ;;--------------------------------------------------------------
      (map (lambda (v) (* v 0.6)) rgb))

    (define (fill-box-rect! cr colour x y w h)
      (apply cairo-set-source-rgb cr colour)
      (cairo-rectangle cr x y w h)
      (cairo-fill cr))


    (define (realize-face-token attrs)
      ;; ATTRS interned to an integer id, 0 for the plain face.
      ;;
      ;; `:inverse-video' is what a terminal draws the mode line and the
      ;; search match with - there is no colour on a monochrome terminal,
      ;; only swapped ones - so it is honoured by swapping the pair here.
      ;; With neither colour set the pair is black on white, and
      ;; inverting that gives white on black.
      ;;
      ;; **The font is part of the key.** Emacs's `struct face` has a
      ;; font per realized face, and two sets of attributes that agree on
      ;; colours but not on `:family`/`:height`/`:weight` are two faces
      ;; there. The fifth component is `%face-font-key`'s request, or #f
      ;; when the face names no font at all - which is every face that
      ;; inherits the frame's, the common case.
      ;;--------------------------------------------------------------
      (if (not attrs)
          0
          (let* ((foreground (colour->rgb (attribute-value attrs ':foreground)))
                 (background (colour->rgb (attribute-value attrs ':background)))
                 (inverse (eq? #t (attribute-value attrs ':inverse-video)))
                 (bold (eq? #t (attribute-value attrs ':bold)))
                 ;; `:underline` is `t` *or a colour* - a theme may say
                 ;; `:underline "#3f8f8a"`, which is how omarchy's
                 ;; themes draw the Occur header - and Emacs's
                 ;; `s->face->underline` keeps the colour beside the
                 ;; flag (`underline_defaulted_p` says whether it was
                 ;; given). The token carries whatever the face says, and
                 ;; the drawing picks the ink from its type.
                 (underline (attribute-value attrs ':underline))
                 (overline (%face-decoration-value attrs ':overline))
                 (strike-through
                  (%face-decoration-value attrs ':strike-through))
                 (box-value
                  (let ((v (attribute-value attrs ':box)))
                    (if (eq? v *undefined-face-attribute*) #f v)))
                 (font-request (%face-font-key attrs))
                 ;; A request that *is* the frame's font - the `default'
                 ;; face's `:height' resolves to exactly it - costs no
                 ;; font and is not part of the key. Emacs's default face
                 ;; has a `struct font' too; the identity this keeps is
                 ;; that the frame's own appearance is token 0, which the
                 ;; redisplay's `extend-fill-token' depends on.
                 (font-key (if (and font-request
                                    (equal? font-request (%frame-font-key)))
                               #f
                               font-request))
                 (fg (if inverse (or background (list 1.0 1.0 1.0))
                         (or foreground (list 0.0 0.0 0.0))))
                 (bg (if inverse (or foreground (list 0.0 0.0 0.0))
                         background))
                 (box (box-spec box-value fg bg))
                 (key (list fg bg bold underline overline strike-through
                            box font-key)))
            (if (and (equal? fg (list 0.0 0.0 0.0))
                     (not bg) (not bold) (not underline)
                     (not overline) (not strike-through) (not box)
                     (not font-key))
                0
                (let ((found (assoc key (*face-table*))))
                  (if found
                      (cdr found)
                      (let ((id (+ 1 (length (*face-table*)))))
                        (*face-table* (append (*face-table*)
                                              (list (cons key id))))
                        id)))))))

    (define *face-table* (make-parameter '()))
    ;; ^ `((KEY . ID) ...)`, id 0 meaning the plain face.

    (define (face-entry token)
      ;; The interned attributes for TOKEN, or #f. TOKEN may be #f or 0,
      ;; which the redisplay uses to mean "the display's own appearance"
      ;; - it is not an id, so there is no entry for it.
      ;;--------------------------------------------------------------
      (and (integer? token)
           (let loop ((lst (*face-table*)))
             (cond ((null? lst) #f)
                   ((= (cdr (car lst)) token) (car lst))
                   (else (loop (cdr lst)))))))

    (define (face-token-part token n)
      ;; Component N of TOKEN's `(FOREGROUND BACKGROUND BOLD UNDERLINE
      ;; OVERLINE STRIKE-THROUGH BOX FONT-KEY)`.
      ;; The table holds `(KEY . ID)`, so the key is taken first.
      ;;--------------------------------------------------------------
      (let ((found (face-entry token)))
        (and found (list-ref (car found) n))))

    (define (face-token-foreground token) (face-token-part token 0))
    (define (face-token-background token) (face-token-part token 1))
    (define (face-token-overline token) (face-token-part token 4))
    (define (face-token-strike-through token) (face-token-part token 5))
    (define (face-token-box token) (face-token-part token 6))
    (define (face-token-font-key token) (face-token-part token 7))

    ;;----------------------------------------------------------------
    ;; Keys
    ;;
    ;; The rule is Emacs's `xg_widget_key_press_event_cb'
    ;; (gtkutil.c:6520): a keysym that `keyval_to_unicode' maps to a
    ;; character is a character event, and everything else - the cursor
    ;; keys, function keys, the keypad - is an event whose code is the
    ;; keysym, which `key-event->key' then names.
    ;;
    ;; The modifiers are `pgtk_gtk_to_emacs_modifiers' (pgtkterm.c:5157):
    ;; note that Mod1 is META, not alt.
    ;;------------------------------------------------------------------

    (define (modifier-bits state)
      ;; The Gdk modifier STATE as the C's modifier *bits* - GNU Emacs's
      ;; `pgtk_gtk_to_emacs_modifiers' (pgtkterm.c:5157), with `x_x_to_emacs_modifiers'
      ;; deciding which Gdk mask is which. The masks are Gdk's: SHIFT 1,
      ;; CONTROL 4, MOD1 8, SUPER 1<<26, HYPER 1<<27, META 1<<28. MOD1
      ;; means META here, as Emacs has it - not Alt; Gdk has no Alt.
      ;;
      ;; This is the whole of what the backend is for: it hands the rest
      ;; of Emacs a bitmask, and `make_lispy_event' (keyboard.c:3783)
      ;; turns that and the keysym into one event. There is no list of
      ;; modifier *symbols* in the C's path, and no "keymap path".
      ;;--------------------------------------------------------------
      (let ((bits (if (integer? state) state 0)))
        (define (set? mask) (not (= 0 (logand bits mask))))
        (logior (if (set? 1) char-shift 0)
                (if (set? 4) char-ctl 0)
                (if (or (set? (ash 1 28)) (set? 8)) char-meta 0)
                (if (set? (ash 1 26)) char-super 0)
                (if (set? (ash 1 27)) char-hyper 0))))

    (define (keysym-event state keysym)
      ;; The *key event* for one keysym and Gdk modifier state - GNU
      ;; Emacs's `make_lispy_event' for a window system, over what
      ;; `xg_widget_key_press_event_cb' (gtkutil.c) hands over.
      ;;
      ;; `keyboard.c':3783 is the arithmetic, and it is three steps: the
      ;; keysym is the event's character; a Control modifier *folds* that
      ;; character with `make_ctrl_char' - so `C-x' is 24, the event
      ;; `(kbd "C-x")' answers, and not a `ctrl' symbol beside a letter;
      ;; and meta, alt, hyper and super become the matching bits on the
      ;; event. Shift is not among them: the keysym carries the case.
      ;;
      ;; A key that is not a character - an arrow, a function key - is the
      ;; *symbol* Emacs reads there, with the modifiers in its name:
      ;; `M-up', `C-left'. That is `apply_modifiers', the C's own.
      ;;--------------------------------------------------------------
      (let* ((bits (modifier-bits state))
             ;; What `make_lispy_event' ORs in: everything but Control
             ;; (folded into the character below) and Shift (in the
             ;; keysym).
             (extra (logand bits (lognot (logior char-ctl char-shift)))))
        (define (character code)
          (if (zero? (logand bits char-ctl))
              (logior extra code)
              (logior extra (make-ctrl-char code))))
        (cond
         ;; "First deal with keysyms which have defined translations to
         ;; characters" (gtkutil.c): ASCII.
         ((and (>= keysym 32) (< keysym 128)) (character keysym))
         ;; keysyms directly mapped to Unicode characters
         ((and (>= keysym #x01000000) (<= keysym #x0110FFFF))
          (character (logand keysym #xFFFFFF)))
         (else
          ;; A key that is not a character: a name this editor's keymaps
          ;; have for the keysym, with the modifiers on it.
          (let ((name (function-key-name keysym)))
            (cond
             ;; A key that is not a character is the *symbol* Emacs reads
             ;; there, with the modifiers in its name - `M-up', `C-left'.
             ;; The names are `lispy_function_keys'' (`keyboard.c':5513'),
             ;; which is where `escape', `return' and the arrows come
             ;; from; what those then *mean* - Return is 13, Escape is 27
             ;; - is `function-key-map''s, one translation further on,
             ;; and not this backend's business.
             (name (apply-modifiers bits (string->symbol name)))
             (else
              (let ((unicode (keyval-to-unicode keysym)))
                (and unicode (> unicode 0) (character unicode))))))))))

    ;;----------------------------------------------------------------
    ;; The display
    ;;------------------------------------------------------------------

    (define-class <pgtk-display> (<display>)
      (window  #:init-value #f #:accessor pgtk-window)
      ;; The drawing area: the widget Gtk asks for a repaint, and the
      ;; widget whose allocation is the size the display draws at.
      (area    #:init-value #f #:accessor pgtk-area)
      ;; The box the window holds, with the menu bar above the drawing
      ;; area - GNU Emacs's `FRAME_GTK_OUTER_WIDGET` (`wtop') holding the
      ;; edit widget and the menu bar (`gtkutil.c:1670').
      (vbox    #:init-value #f #:accessor pgtk-vbox)
      ;; The container the drawing area and the scroll bars share - GNU
      ;; Emacs's `edit_widget` (`FRAME_GTK_WIDGET (f)`), a `GtkFixed`, of
      ;; which the scroll bar event boxes are `gtk_fixed_put` children.
      ;; A drawing area cannot have children here, so this is a
      ;; `GtkOverlay` with the area as its main child and each bar as an
      ;; overlay child; see `pgtk-open-window`.
      (overlay #:init-value #f #:accessor pgtk-overlay)
      ;; The menu bar and what it is built from, which is Emacs's
      ;; `f->output_data.pgtk->menubar_widget' beside
      ;; `f->menu_bar_vector' and `f->menu_bar_items_used':
      ;; `menubar-held' is every proxy the current bar was built from
      ;; (see `pgtk-hold-widget!`), and `menubar-vector'/`menubar-used'
      ;; are the snapshot a click's `call_data` is an index into.
      (menubar       #:init-value #f #:accessor pgtk-menubar)
      (menubar-held  #:init-value '() #:accessor pgtk-menubar-held)
      (menubar-vector #:init-value #f #:accessor pgtk-menubar-vector)
      (menubar-used  #:init-value 0 #:accessor pgtk-menubar-used)
      (menubar-height #:init-value 0 #:accessor pgtk-menubar-height)
      ;; The menu-item widget for each `menu_items' index (`call_data'),
      ;; rebuilt from the cache after every update. Emacs keeps the same
      ;; fact on the widgets themselves: `widget_value.call_data' is the
      ;; index, and the widget is reachable from the menu item.
      (menubar-widgets #:init-value '() #:accessor pgtk-menubar-widgets)
      ;; **The per-entry widget cache** (`menubar-cache.scm'): one entry
      ;; per menu-bar key, holding that submenu's built widgets, its
      ;; call-data boxes and the `menu_items' slice they were built from.
      ;; It is what lets an unchanged submenu keep its widgets, a
      ;; flag-only change be patched, and a changed submenu be
      ;; reconciled item by item. Emacs has no counterpart: its C
      ;; rebuilds every widget whenever the vector differs
      ;; (`xmenu.c:1082').
      (menubar-cache #:init-value '() #:accessor pgtk-menubar-cache)
      ;; Whether the bar is currently taken down. An empty bar is hidden
      ;; once and then left alone; see `pgtk-set-frame-menubar`.
      (menubar-hidden #:init-value #f #:accessor pgtk-menubar-hidden?)
      ;; **The bar's clipping wrapper** - the host compensation for
      ;; GtkMenuBar's allocation assertion, GNU Emacs's ordering having
      ;; been tried and being insufficient on a compositor that can force
      ;; a window below its own minimum (see `pgtk-open-window`).
      ;; GtkViewport gives its child `MAX (allocation, child minimum)`,
      ;; so a narrow window leaves the bar allocated its own width and
      ;; the viewport clips it - the pixels a direct child of the box
      ;; would show too - while a wide one stretches it to the frame.
      ;; Held here because a guile-gi proxy that is collected destroys
      ;; its widget (see `pgtk-hold-widget!`).
      (menubar-viewport #:init-value #f #:accessor pgtk-menubar-viewport)
      ;; **The bar's theme**: the CSS provider that colours it and its
      ;; submenus, and the `(FOREGROUND . BACKGROUND)' it was last given,
      ;; so it is re-loaded only when the mode line's colours change. See
      ;; `pgtk-theme-menubar!`.
      (menubar-css   #:init-value #f #:accessor pgtk-menubar-css)
      (menubar-theme #:init-value #f #:accessor pgtk-menubar-theme)
      ;; Whether the provider has been put on the display's screen.
      ;; **GTK 3 applies a provider added to one widget's style context
      ;; to that widget's own CSS node alone.** A rule written for the
      ;; tool bar then coloured the bar and never its buttons' labels,
      ;; which kept the GTK theme's white text; the provider goes on the
      ;; screen, where the rules' class scoping confines it to the bar,
      ;; its drop-downs and the tool bar.
      (menubar-screened #:init-value #f #:accessor pgtk-menubar-screened?)
      ;; The tool bar - `f->output_data.xp->toolbar_widget' and the
      ;; bookkeeping that stands beside it. The widget is made on the
      ;; first redisplay that has items and packed after the menu bar
      ;; (`xg_pack_tool_bar`, `gtkutil.c:5468`). `toolbar-cache` is the
      ;; per-button widget cache (`toolbar-cache.scm'): it says whether
      ;; the bar is current, patches an enabled flag where it can, and
      ;; keeps the buttons of a tool bar that is off the screen - the
      ;; main bar while isearch shows its own - so coming back costs no
      ;; widget work. `toolbar-held` is the proxies the buttons were made
      ;; from (see `pgtk-hold-widget!`), and `toolbar-height` is the
      ;; allocation the window was last grown by.
      (toolbar        #:init-value #f #:accessor pgtk-toolbar)
      (toolbar-held   #:init-value '() #:accessor pgtk-toolbar-held)
      (toolbar-cache  #:init-value #f #:accessor pgtk-toolbar-cache)
      (toolbar-height #:init-value 0 #:accessor pgtk-toolbar-height)
      (toolbar-hidden #:init-value #f #:accessor pgtk-toolbar-hidden?)
      (surface #:init-value #f #:accessor pgtk-surface)
      ;; ^ The image surface the frame is drawn into, and the size it was
      ;; made at. `ensure-surface!' must not remake it while it is already
      ;; the right shape: Emacs's equivalent is the frame's X window,
      ;; which is *resized* and never recreated.
      (surface-size #:init-value #f #:accessor pgtk-surface-size)
      ;; The integer scale factor the surface is drawn at - 2 on a HiDPI
      ;; output. The surface is `size x scale' *device* pixels, and every
      ;; coordinate the renderer hands its context is divided by this to
      ;; reach them; see `pgtk-ensure-surface!`.
      (scale   #:init-value 1  #:accessor pgtk-scale)
      (cr      #:init-value #f #:accessor pgtk-cr)
      (layout  #:init-value #f #:accessor pgtk-layout)
      ;; ^ The Pango layout the text is drawn through. It belongs to a
      ;; font map rather than to the surface, so it outlives a resize.
      ;; The grid, in character cells: what the redisplay thinks the
      ;; display is, and what `screen-size' answers.
      (columns #:init-value 80 #:accessor pgtk-columns)
      (rows    #:init-value 24 #:accessor pgtk-rows)
      ;; Where the last button press was, and the *position list* that
      ;; press was, both kept because a release afterwards is a different
      ;; event - `drag-mouse-1' - which carries the press's position
      ;; beside the release's. Emacs keeps the same two things in
      ;; `frame_relative_event_pos' and in the drag's start event.
      ;;
      ;; **The press's *pixel* coordinate, not its cell**: the click-or-
      ;; drag test is `double-click-fuzz' pixels of movement
      ;; (`keyboard.c:6668-6682'), and a cell is 9 by 20 of them - the
      ;; quantized comparison this replaces called a click a drag
      ;; whenever the pointer crossed a cell boundary.
      (press-pixel #:init-value #f #:accessor pgtk-press-pixel)
      (press-posn #:init-value #f #:accessor pgtk-press-posn)
      ;; Gtk smooth-scroll accumulation, `pgtkterm.c''s
      ;; `dpyinfo->scroll.acc_x'/`acc_y' (y_per_line and x_per_char are 1).
      (scroll-acc-x #:init-value 0.0 #:accessor pgtk-scroll-acc-x)
      (scroll-acc-y #:init-value 0.0 #:accessor pgtk-scroll-acc-y)
      ;; Input events the signal handler has collected.
      (queue   #:init-value '() #:accessor pgtk-queue)
      ;; The last allocation a redraw was asked for, so an unchanged one
      ;; does not ask again - which it otherwise does on every frame,
      ;; and redraws forever.
      (last-allocation #:init-value #f #:accessor pgtk-last-allocation)
      ;; The selections this display has asserted, as
      ;; `((SELECTION VALUE TIMESTAMP FRAME) ...)' - the C's
      ;; `selection_data' list. This is `pgtkselect.c''s
      ;; `LOCAL_SELECTION' (`:116') - the process's own bookkeeping of
      ;; what it owns, which is what `pgtk-selection-owner-p' answers
      ;; from, Gtk recording no owner for a plain `set_text', and what
      ;; `pgtk-get-local-selection' reads a value and a timestamp out of.
      (selections #:init-value '() #:accessor pgtk-selections)
      ;; The widget's allocation in PIXELS, as `size-allocate' last
      ;; reported it - GNU Emacs's `FRAME_PIXEL_WIDTH' and
      ;; `FRAME_PIXEL_HEIGHT'. Those are fields of `struct frame' which
      ;; its GTK backend refreshes from the configure event
      ;; (`pgtk_configure_event' into `x_set_window_size'), and redisplay
      ;; reads the field: it never asks the toolkit how big the window is.
      ;;
      ;; This slot was `drawn-size', set by nobody, guarding a comparison
      ;; in `pgtk-read-event' that therefore never fired. It is the same
      ;; question, asked usefully.
      (allocated-size #:init-value #f #:accessor pgtk-allocated-size)
      ;; Whether the pointer has left the glyph it was last reported on and
      ;; nothing has been made of it yet: GNU Emacs's `f->mouse_moved',
      ;; which its Gtk backend sets from the motion signal
      ;; (`note_mouse_movement') and its reader consumes to *make* a
      ;; `mouse-movement' event (`some_mouse_moved', `keyboard.c:1292').
      ;;
      ;; **A flag and not a queued event, and that is the whole mechanism.**
      ;; Gtk reports the pointer many times a second; one queued event per
      ;; report means one command per report, and a drag past the edge of a
      ;; window then scrolls a step per report instead of continuously. See
      ;; `note-mouse-movement'.
      ;;
      ;; Emacs keeps it on the *frame* and `some_mouse_moved' walks the
      ;; frames; a display here belongs to one frame, so it lives here and
      ;; the walk is over the displays.
      (mouse-moved #:init-value #f #:accessor pgtk-mouse-moved)
      ;; The glyph the pointer was last reported on, as `remember-mouse-glyph'
      ;; answers it - GNU Emacs's `dpyinfo->last_mouse_glyph' and
      ;; `last_mouse_glyph_frame'. #f before the first report.
      (last-mouse-glyph #:init-value #f #:accessor pgtk-last-mouse-glyph)
      ;; The GdkDisplay these cursors belong to, and the cursors
      ;; themselves, as `((KIND . CURSOR) ...)`. GNU Emacs keeps the
      ;; sixteen in `struct pgtk_output` (`text_cursor`,
      ;; `nontext_cursor`, ...) and makes them with
      ;; `gdk_cursor_new_for_display` when the frame is created
      ;; (`pgtkfns.c:1573-1586`). **The proxies are held here for the
      ;; display's life**, like every other GObject proxy in this file: a
      ;; collected proxy would release the cursor Gdk is still using.
      (gdk-display #:init-value #f #:accessor pgtk-gdk-display)
      (cursors #:init-value '() #:accessor pgtk-cursors)
      ;; `f->output_data.pgtk->current_cursor`: what the widget's cursor
      ;; currently is, so an unchanged shape costs nothing.
      (current-cursor #:init-value #f #:accessor pgtk-current-cursor)
      ;; The tooltip: the C's `tip_timer` and whether one is showing.
      ;; `pgtk_hide_tip` cancels the timer first (`pgtkfns.c:2963`) and
      ;; answers "was one open" from the widget, which has no such state
      ;; to read here, so it is kept beside it.
      (tip-timer #:init-value #f #:accessor pgtk-tip-timer)
      (tip-active? #:init-value #f #:accessor pgtk-tip-active?)
      ;; The custom label `qttip_cb` hands Gtk's tooltip object (one per
      ;; display, pinned with `g_object_ref`) and the text the next query
      ;; should show.
      (tip-label #:init-value #f #:accessor pgtk-tip-label)
      (tip-text #:init-value "" #:accessor pgtk-tip-text)
      ;; The scroll bars this display has made: `((WINDOW . BAR) ...)`,
      ;; where a BAR is a vector `#(WINDOW BOX WIDGET ADJUSTMENT
      ;; DRAGGING)`. GNU Emacs's `struct x_output` has no such table: its
      ;; scroll bars hang off each `struct window`
      ;; (`w->vertical_scroll_bar`), which is where they are made and
      ;; freed by `set_vertical_scroll_bar` and `redeem_scroll_bar`. A
      ;; window here is not a display object, so the display keeps the
      ;; table and `display-redeem-scroll-bars` frees the ones no window
      ;; used this redisplay.
      (scroll-bars #:init-value '() #:accessor pgtk-scroll-bars)
      ;; The proxies of every scroll bar widget ever made, for the
      ;; reason in `pgtk-hold-widget!`.
      (scrollbar-held #:init-value '() #:accessor pgtk-scrollbar-held)
      ;; `scroll_bar_width_for_theme` (`gtkutil.c:4460`) and
      ;; `min-slider-length`, cached because both are style queries and
      ;; one of them runs on every redisplay.
      (scrollbar-width #:init-value #f #:accessor pgtk-scrollbar-width)
      (scrollbar-min-slider #:init-value #f #:accessor pgtk-scrollbar-min-slider)
      ;; The CSS providers that colour the bars from the `scroll-bar'
      ;; face - GNU Emacs's `scrollbar_foreground_css_provider` and
      ;; `scrollbar_background_css_provider` (`pgtkfns.c:1326'), whose
      ;; rules are `scrollbar slider { background-color: #...; }' and
      ;; `scrollbar trough { ... }' (`:856', `:888'). Empty CSS means
      ;; "honour the Gtk theme", which is Emacs's answer when the face
      ;; names no colour.
      (scrollbar-fg-provider #:init-value #f #:accessor pgtk-scrollbar-fg-provider)
      (scrollbar-bg-provider #:init-value #f #:accessor pgtk-scrollbar-bg-provider)
      (scrollbar-theme #:init-value #f #:accessor pgtk-scrollbar-theme)
      ;; `window_being_scrolled` (`pgtkterm.c:3946`): the window whose
      ;; bar was last interacted with, so its `button-release-event`
      ;; tells `scroll-bar-toolkit-scroll` the interaction ended.
      (scrolled-window #:init-value #f #:accessor pgtk-scrolled-window))

    (define (pgtk-frame-for d)
      ;; The frame drawn on display D, or #f if none is. A window knows its
      ;; display and a frame knows its display (`frame-output'), so this is
      ;; the walk from one to the other - which is what tells an input
      ;; event which frame it belongs to.
      ;;--------------------------------------------------------------
      (let loop ((l (*frame-list*)))
        (cond ((null? l) #f)
              ((eq? (frame-output (car l)) d) (car l))
              (else (loop (cdr l))))))

    (define (%pgtk-next-queued d)
      ;; The first queued item across every open window, as
      ;; `(DISPLAY . ITEM)', or #f. D is looked at first so that *its*
      ;; deadline sentinel is honoured; a sentinel belonging to another
      ;; display is skipped, since it is that read's business and not this
      ;; one's.
      ;;--------------------------------------------------------------
      (let loop ((ds (cons d (*pgtk-displays*))))
        (cond
         ((null? ds) #f)
         (else
          (let* ((cur (car ds))
                 (q (pgtk-queue cur)))
            (cond
             ((not (pair? q)) (loop (cdr ds)))
             ((and (eq? (car q) 'pgtk-deadline) (not (eq? cur d)))
              (loop (cdr ds)))
             (else (cons cur (car q)))))))))

    (define *pgtk-loop* #f)
    ;; ^ The loop the *outermost* wait runs in, made once - a `GMainLoop'
    ;; may be run again after it has been quit, so the common case does
    ;; not need a new one each time. See `pgtk-wait!'.

    (define *pgtk-running* '())
    ;; ^ The loops a wait is inside right now, innermost first, so that a
    ;; signal handler arriving while a *command* is running does not quit
    ;; a loop that is not running - GLib treats that as an error.
    ;;
    ;; **A list and not a flag, because a wait can nest.** GLib asserts
    ;; that `g_main_loop_run' is not called on a loop that is already
    ;; running, so a wait entered from inside another - which is what a
    ;; reentrant read is, and what the command loop will be once Gtk owns
    ;; it - needs a loop of its own. Nothing nests today: the
    ;; minibuffer's read happens during dispatch, after the outer read has
    ;; returned. It is built for nesting now so that it does not have to
    ;; be rebuilt when that changes.

    ;; **Timers are armed with GLib FFI, not guile-gi.** guile-gi's
    ;; `timeout-add`/`source-remove?` cost ~3.5 ms a crossing, and the
    ;; timer module reschedules whenever the timer lists change - twice a
    ;; wheel notch (`mwheel-scroll` cancels and re-adds its click-inhibit
    ;; timer), and once per read with a deadline. `procedure->pointer`
    ;; gives a permanent Scheme callback (a foreign closure) and
    ;; `g_timeout_add_full` / `g_source_remove` are direct C calls
    ;; (~microseconds). The Scheme callback stays alive here, and the
    ;; timer fires on Gtk's main thread as before.
    ;;--------------------------------------------------------------
    (define pgtk-timer-glib (dynamic-link "libglib-2.0.so.0"))
    (define pgtk-g-timeout-add-full
      (pointer->procedure uint32
                          (dynamic-func "g_timeout_add_full" pgtk-timer-glib)
                          (list int uint32 '* '* '*)))
    (define pgtk-g-source-remove
      (pointer->procedure int
                          (dynamic-func "g_source_remove" pgtk-timer-glib)
                          (list uint32)))

    (define *timer-source* 0) ; the guint id of the pending source, or 0
    (define *timer-thunk* #f)

    (define %timer-ffi-callback
      ;; The GSourceFunc for the timer module's wake. Returning 0
      ;; (`G_SOURCE_REMOVE`) removes the source after one shot.
      ;;--------------------------------------------------------------
      (procedure->pointer int
                          (lambda (data)
                            (set! *timer-source* 0)
                            (let ((thunk *timer-thunk*))
                              (set! *timer-thunk* #f)
                              (when thunk (thunk)))
                            0)
                          (list '*)))

    (define (pgtk-arm-timer! ms thunk)
      ;; Call THUNK in MS milliseconds, from Gtk's main loop, or cancel an
      ;; arrangement already made when MS is #f.
      ;;
      ;; This is how the timer module is told when to come back
      ;; (`(schemacs core timer)''s `*timer-wake*') once Gtk owns the
      ;; main loop - with no read to arm there is otherwise nothing to
      ;; make an idle editor fire a timer.
      ;;--------------------------------------------------------------
      (unless (= *timer-source* 0)
        (pgtk-g-source-remove *timer-source*)
        (set! *timer-source* 0))
      (if ms
          (begin
            (set! *timer-thunk* thunk)
            (set! *timer-source*
                  (pgtk-g-timeout-add-full
                   0 (inexact->exact (max 1 ms))
                   %timer-ffi-callback %null-pointer %null-pointer)))
          (set! *timer-thunk* #f)))

    (define *read-deadline-source* 0)
    (define *read-deadline-action* #f)
    (define %read-deadline-ffi-callback
      ;; `pgtk-wait!`'s deadline as a GSourceFunc, one shot.
      ;;--------------------------------------------------------------
      (procedure->pointer int
                          (lambda (data)
                            (set! *read-deadline-source* 0)
                            (let ((action *read-deadline-action*))
                              (when action (action)))
                            0)
                          (list '*)))

    (define (pgtk-main-loop)
      ;; The loop the outermost wait runs in, made on first use. A
      ;; windowless display never asks for one.
      ;;--------------------------------------------------------------
      (or *pgtk-loop*
          (let ((ml (main-loop:new #f #f)))
            (set! *pgtk-loop* ml)
            ml)))

    (define *pgtk-skip* (list 'skip))
    ;; ^ What a read answers for an item that is not an event: a modifier
    ;; key press, which Gtk delivers and a terminal consumes. A unique
    ;; object so that no real answer can be mistaken for it.

    (define (pgtk-enqueue! d ev)
      ;; Deliver one input event from a signal handler to the editor.
      ;;
      ;; **This is the one place every event goes through** - a key, a
      ;; resize, a focus change, a map, a deadline - and it is also the
      ;; one place that has to decide *how* to deliver it, because there
      ;; are two ways and which one applies changes during the editor's
      ;; life:
      ;;
      ;; - **Gtk owns the loop and the editor is waiting for input**: put
      ;;   the event on the queue and drain the queue, which runs the
      ;;   waiting commands and returns, so control goes back to
      ;;   `gtk_main`. That is what makes the loop absorbing input Gtk's
      ;;   own.
      ;; - **A read is outstanding** - a minibuffer prompt, an isearch -
      ;;   or a command is still running: queue it and wake the read. A
      ;;   nested read is waiting for a key of its own and is the only
      ;;   thing that can consume it.
      ;;
      ;; Doing the decision here rather than in the seven signal handlers
      ;; means they need no policy of their own: each says what happened
      ;; and this says where it goes.
      ;;--------------------------------------------------------------
      (let ((dispatch (*dispatch-event*)))
        ;; **Not while a redisplay is running.** The drawing asks Gtk to
        ;; lay out, the layout fires `size-allocate`, and this would
        ;; dispatch the resize event - whose handler is `ignore` and whose
        ;; only effect is another redisplay - inside the redisplay that
        ;; caused it. The redisplay in progress reads the size it just
        ;; observed, so queueing the event loses nothing.
        (if (and dispatch
                 (command-loop-ready?)
                 (null? *pgtk-running*)
                 (not (*redisplay-in-progress*)))
            ;; **The event joins the queue and the queue is drained**, not
            ;; handed over on its own. A key that arrived while a command
            ;; or a redisplay was running was queued by the branch below,
            ;; and *nothing reads the queue at the outermost level* - the
            ;; front end's command loop has no read of its own - so it
            ;; would sit there until the next prompt or search consumed
            ;; it, late and out of order. That is why the `C-s` after a
            ;; search could do nothing: it arrived while the exit
            ;; redisplay was running, was queued, and was never
            ;; dispatched. Draining dispatches the oldest event first, as
            ;; Emacs's command loop reads `kbd_buffer` in order.
            (begin
              (set! (pgtk-queue d) (append (pgtk-queue d) (list ev)))
              (pgtk-drain-queue! d dispatch))
            (begin
              (set! (pgtk-queue d) (append (pgtk-queue d) (list ev)))
              ;; **Nothing may be left with no reader.** A key queued
              ;; here - a command running, or a redisplay - is collected
              ;; by one of two readers: the read that waits for the next
              ;; key (a prompt, an isearch), or the redisplay itself,
              ;; through `*after-redisplay-hook*` (see the drain below).
              ;; The cursor-blink timer repaints straight from a Gtk
              ;; source with no read anywhere, and a key pressed during
              ;; that repaint was queued and stranded until the next key
              ;; - the "first C-s after a search did nothing" case - so
              ;; the redisplay is the reader for it.
              (pgtk-wake!)))))

    (define *draining* #f)
    ;; ^ Whether `pgtk-drain-queue!` is already dispatching. The
    ;; after-redisplay hook can fire inside a dispatch (a command's own
    ;; redisplay), and dispatching a command from inside another
    ;; command's redisplay is what `*redisplay-in-progress*` exists to
    ;; stop; the outer drain loop picks up whatever the inner one would
    ;; have.

    (define (pgtk-drain-queue! d dispatch)
      ;; Dispatch the events waiting in the queues, oldest first.
      ;;
      ;; **Every event goes through the two decodes a read uses**:
      ;; `pgtk-item->event' is this display's own form of the event and
      ;; `key-event->key' is the *key event* the command loop speaks - the
      ;; pair `read-key-event` calls, and the reason it exists. Handing
      ;; `dispatch-key` the first without the second is what sent `-1` -
      ;; the resize code - to the keymap as if it were a key, which is not
      ;; a key and has no binding.
      ;;
      ;; **The event's own value goes with the key here too.** This path
      ;; never goes through `read-key-event`, so a mouse click handled here
      ;; arrived at the command as `(down-mouse-1 (FRAME))' - the shape for
      ;; a frame event - and `posn-set-point' then selected the window the
      ;; editor was already in: a click that did nothing at all, with no
      ;; error, because selecting the window you are in is not an error.
      ;; The read path and `dispatch-input-event' both set this; this one
      ;; did not.
      ;;
      ;; The loop stops when the queues are empty, or when a command has
      ;; left a read outstanding (`*pgtk-running*` non-empty): that read
      ;; is the thing waiting for the remaining events, and it is where
      ;; Emacs's `read_char` would be. `*pgtk-skip*` - a modifier key
      ;; press - and the deadline sentinel (`#f`) are dropped, as the read
      ;; drops them.
      ;;--------------------------------------------------------------
      (unless (or *draining* (> *pgtk-popup-depth* 0))
        (set! *draining* #t)
        (dynamic-wind
         (lambda () #t)
         (lambda ()
           (let loop ()
             ;; **A key put back on `*unread-command-events*` first.**
             ;; Emacs consumes that list at the start of every
             ;; `read_char`; this front end's top level does not read, so
             ;; a key the command loop handed back - an isearch's
             ;; `isearch-other-meta-char`, which exits and re-executes the
             ;; key - was never taken up at all and sat until the next
             ;; prompt. It is an *event* already, so it goes straight to
             ;; the dispatch.
             (let ((unread (*unread-command-events*)))
               (cond
                ;; **`pair?`, not the list itself**: an empty list is
                ;; true in Scheme, and `(car '())` is the error that
                ;; made the Gtk front end answer nothing at all.
                ((pair? unread)
                 (*unread-command-events* (cdr unread))
                 (let ((ev (car unread)))
                   (*last-read-event* ev)
                   (record-nonmenu-event! #f ev)
                   (dispatch ev))
                 (when (and (command-loop-ready?) (null? *pgtk-running*))
                   (loop)))
                (else
                 (let ((found (%pgtk-next-queued d)))
                   (when found
                     (let ((raw (pgtk-take-queued d found)))
                       (unless (eq? raw *pgtk-skip*)
                         (*last-read-event* raw)
                         (let ((event (and raw (key-event->key d raw))))
                           (when event
                             (record-nonmenu-event! raw event)
                             (dispatch event)))))
                     (when (and (command-loop-ready?) (null? *pgtk-running*))
                       (loop)))))))))
         (lambda () (set! *draining* #f)))))

    (define (pgtk-wake!)
      ;; Wake the read that is waiting, if one is. "A wake with nobody
      ;; waiting is not an error and does nothing", which is what makes it
      ;; safe to call from a signal handler that runs while a command is
      ;; executing.
      ;;
      ;; **It is its own function because two things need it**: the queue
      ;; path, and a pointer movement, which wakes a read the moment it
      ;; happens - the read is what makes the event out of it
      ;; (`pgtk-mouse-movement-event').
      ;;--------------------------------------------------------------
      (when (pair? *pgtk-running*)
        (main-loop:quit (car *pgtk-running*))))

    (define pgtk-move-notified '())
    ;; ^ The displays with a movement *notification* outstanding - the
    ;; port's stand-in for the C's poll: a glyph change with tracking on
    ;; queues one marker, and making the event consumes it. A plain list
    ;; rather than a record slot, so the display record's layout did not
    ;; have to change for it.

    (define (note-mouse-movement d x y)
      ;; GNU Emacs's `note_mouse_movement' (`pgtkterm.c:5892'), for one
      ;; motion report at frame cell X, Y - the C reads pixels and this
      ;; front end's coordinates are cells, as every `posn-at-x-y` call
      ;; in it is:
      ;;
      ;;   "We have received a mouse movement event ... If the mouse is
      ;;    over a different glyph than it was last time, tell the
      ;;    mainstream emacs code by setting mouse_moved. If not, ask for
      ;;    another motion event, so we can check again the next time it
      ;;    moves."
      ;;
      ;; **This filter is what makes a drag that has left the window keep
      ;; scrolling.** The scroll loop runs `mouse-scroll-delay' apart
      ;; "until new input arrives" (`mouse-scroll-subr'), so *any* event
      ;; ends it - and a mouse held past the edge of a window goes on
      ;; reporting its position many times a second. Emacs turns all of
      ;; those into no event at all, because they are inside the glyph the
      ;; pointer was already on; the loop therefore goes on scrolling, a
      ;; step every quarter second, which is the "scrolls half a page at a
      ;; time" a drag past the edge looks like. Queueing an event per
      ;; report - which is what this did - ends the loop on every one of
      ;; them, and the drag then scrolls a step per report and stops the
      ;; moment the pointer stops reporting.
      ;;
      ;; Emacs sets the flag for a motion whose window is not the frame's
      ;; edit widget without comparing glyphs (`pgtkterm.c:5908'). A Gtk
      ;; motion signal is delivered to the widget it belongs to, so there
      ;; is no such event here; the comparison below is the whole of it.
      ;;--------------------------------------------------------------
      (let* ((frame (or (pgtk-frame-for d) (*current-frame*)))
             (glyph (remember-mouse-glyph frame x y)))
        (if (equal? glyph (pgtk-last-mouse-glyph d))
            #f
            (begin
              (set! (pgtk-last-mouse-glyph d) glyph)
              ;; **The mouse face is noted here whether or not anything is
              ;; being tracked.** GNU Emacs's `note_mouse_movement` calls
              ;; `note_mouse_highlight` at exactly this point
              ;; (`pgtkterm.c:5945`), outside any `track_mouse` test - a
              ;; `mouse-face` run lights up on a plain move, which is why
              ;; hovering works in an editor that has never turned
              ;; mouse tracking on. `track_mouse` decides only whether a
              ;; *Lisp event* is made (`some_mouse_moved`,
              ;; `keyboard.c:1290`), which is the marker queued below.
              (note-mouse-highlight frame x y)
              ;; **`f->mouse_moved` is a level**, set on every report
              ;; that leaves the glyph whether or not anything is being
              ;; tracked - `note_mouse_movement` sets it unconditionally
              ;; (`pgtkterm.c:5910`) and it is `some_mouse_moved`
              ;; (`keyboard.c:1290`) that ignores it while `track_mouse`
              ;; is nil.
              (set! (pgtk-mouse-moved d) #t)
              (when (and track-mouse (not (memq d pgtk-move-notified)))
                ;; **One marker per movement, not one per report** - the
                ;; port's stand-in for the C's poll. A *notification* is
                ;; what has to be one per movement; the level above stays
                ;; set across a stretch with tracking off, which is why
                ;; it cannot be the one-shot. The notification is cleared
                ;; where the event is finally made
                ;; (`pgtk-mouse-movement-event'), as `pgtk_mouse_position`
                ;; clears the C's flag.
                (set! pgtk-move-notified (cons d pgtk-move-notified))
                ;; **The marker goes through `pgtk-enqueue!', and that is
                ;; this front end's departure from Emacs.** Emacs's
                ;; reader *polls* `some_mouse_moved' (`keyboard.c:4525')
                ;; each time it wants an event; here Gtk's loop delivers
                ;; every event instead - an idle editor has no read
                ;; outstanding at all - so the movement is *posted* the
                ;; way a key is, and the event is still made when that
                ;; item is delivered, from the pointer's position at that
                ;; moment.
                (pgtk-enqueue! d 'pgtk-mouse-moved))
              #t))))

    (define (pgtk-pointer-pixel d)
      ;; Where the pointer is, in this display's *pixels*, or #f -
      ;; `pgtk_mouse_position`'s own units, and what `posn-at-x-y` takes
      ;; now that glyph geometry is pixels.
      ;;--------------------------------------------------------------
      (%pgtk-pointer-pixels d))

    (define (pgtk-pointer-cell d)
      ;; Where the pointer is, in this display's own cells, or #f.
      ;;
      ;; **Asked of Gdk, every time** - GNU Emacs's `pgtk_mouse_position'
      ;; (`pgtkterm.c:3478'), whose calls these are:
      ;;
      ;;   win = gtk_widget_get_window (FRAME_GTK_WIDGET (f));
      ;;   seat = gdk_display_get_default_seat (dpyinfo->gdpy);
      ;;   device = gdk_seat_get_pointer (seat);
      ;;   win = gdk_window_get_device_position (win, device, &win_x,
      ;;                                        &win_y, &mask);
      ;;
      ;; **Answered as cells** for the callers that measure in cells;
      ;; `pgtk-pointer-pixel` is the same position unconverted.
      ;;
      ;; **The *edit widget*, not the toplevel.** `FRAME_GTK_WIDGET (f)'
      ;; is `FRAME_X_OUTPUT (f)->edit_widget' (`pgtkterm.h:484') - the
      ;; widget the frame's text is drawn in - and the drawing area is
      ;; this tree's edit widget. Asking the toplevel window instead was
      ;; what this did, and it is a different question with a different
      ;; answer.
      ;;
      ;; **Asked, not read off an event**: an event's coordinates are
      ;; relative to the window the pointer was over, and the pointer is
      ;; outside the window by definition whenever a drag is scrolling a
      ;; window's edge. It is also what makes one event enough however many
      ;; times the pointer was reported - see `note-mouse-movement'.
      ;;--------------------------------------------------------------
      (let ((pixels (%pgtk-pointer-pixels d)))
        (and pixels
             (cons (truncate (/ (car pixels) *cell-width*))
                   (truncate (/ (cdr pixels) *cell-height*))))))

    (define (%pgtk-pointer-pixels d)
      ;; The pointer query itself, in Gdk's own pixels: the edit widget's
      ;; window, its seat's pointer, and where that pointer is on it.
      ;;--------------------------------------------------------------
      (let ((area (pgtk-area d)))
        (if (not area)
            #f
            (let ((gdkwin (widget:get-window area)))
              (if (not gdkwin)
                  #f
                  (let* ((seat (display:get-default-seat
                                (window:get-display gdkwin)))
                         (device (seat:get-pointer seat)))
                    (let*-values (((_win x y _mask)
                                   (window:get-device-position gdkwin device)))
                      (cons (truncate x) (truncate y)))))))))

    (define (pgtk-mouse-movement-event d)
      ;; The `mouse-movement' event GNU Emacs's `make_lispy_movement'
      ;; (`keyboard.c:7309') makes of a pointer that has moved: the key and
      ;; a position list built from the *queried* position.
      ;;
      ;; It is called when the marker `note-mouse-movement' posted is
       ;; delivered - by a read, or straight from the signal handler when
       ;; Gtk's loop is the one delivering - and it asks the pointer where
       ;; it is *now*, so every report that arrived in the meantime is
       ;; answered by this one event.
       ;;
      ;; The flag is cleared here, as `pgtk_mouse_position' clears it for
      ;; every frame on the display (`pgtkterm.c:3497'): asking where the
      ;; pointer is *is* reporting the movement. It is cleared for every
      ;; display and not just D's, which is Emacs's shape - its frames on
      ;; one connection share the one display-info - and this tree's front
      ;; end has one Gdk display behind all of them.
      ;;--------------------------------------------------------------
      (let ((position (pgtk-pointer-pixel d)))
        (for-each (lambda (other)
                    (set! (pgtk-mouse-moved other) #f)
                    ;; the notification is consumed by making the event
                    (set! pgtk-move-notified
                          (filter (lambda (x) (not (eq? x other)))
                                  pgtk-move-notified)))
                  (cons d (*pgtk-displays*)))
        (and position
             (list 'mouse-movement
                   (posn-at-x-y (car position) (cdr position)
                                (or (pgtk-frame-for d) (*current-frame*)))))))

    (define modifier-keysyms
      ;; The keysyms of the modifier keys themselves. Pressing one is not
      ;; a key this editor can act on, and Emacs never sees one at all -
      ;; a terminal, and a window system, consume them. Gtk delivers
      ;; them, so they are dropped here; otherwise every shift press is
      ;; reported as "unhandled event: 65515" (`0xffeb', Shift_L), which
      ;; is what the compositor sends when the window takes focus.
      ;;--------------------------------------------------------------
      (list #xffe1 #xffe2   ; Shift_L, Shift_R
            #xffe3 #xffe4   ; Control_L, Control_R
            #xffe7 #xffe8   ; Meta_L, Meta_R
            #xffe9 #xffea   ; Alt_L, Alt_R
            #xffeb #xffec   ; Super_L, Super_R
            #xffed #xffee   ; Hyper_L, Hyper_R
            #xffe5 #xffe6   ; Caps_Lock, Shift_Lock
            #xff7f #xfe03)) ; Num_Lock, ISO_Level3_Shift

    ;;----------------------------------------------------------------
    ;; The Gdk event accessors through GDK's own C functions.
    ;;
    ;; **Every guile-gi crossing costs milliseconds.** A scroll event
    ;; used four of them (`event:get-state`, `-scroll-direction`,
    ;; `-coords`, `-scroll-deltas`) on every smooth delta the touchpad
    ;; sends, even when the delta is below one line and no event is
    ;; made; a wheel notch took tens of milliseconds before the command
    ;; ran. These are the same `gdk_event_get_*` functions
    ;; (`gdkevents.h`) called directly on the event's `value` pointer
    ;; (`<GBoxed>`'s slot - the `GdkEvent *`) into one reusable
    ;; scratch buffer, at FFI cost. Gtk delivers events on its main
    ;; thread one at a time, so one scratch is enough.
    ;;----------------------------------------------------------------
    (define pgtk-event-gdk-lib (dynamic-link "libgdk-3.so.0"))

    (define (pgtk-event-gdk-fn name ret args)
      (pointer->procedure ret (dynamic-func name pgtk-event-gdk-lib) args))

    (define pgtk-gdk-event-get-state
      (pgtk-event-gdk-fn "gdk_event_get_state" int (list '* '*)))
    (define pgtk-gdk-event-get-coords
      (pgtk-event-gdk-fn "gdk_event_get_coords" int (list '* '* '*)))
    (define pgtk-gdk-event-get-button
      (pgtk-event-gdk-fn "gdk_event_get_button" int (list '* '*)))
    (define pgtk-gdk-event-get-keyval
      (pgtk-event-gdk-fn "gdk_event_get_keyval" int (list '* '*)))
    (define pgtk-gdk-event-get-scroll-direction
      (pgtk-event-gdk-fn "gdk_event_get_scroll_direction" int (list '* '*)))
    (define pgtk-gdk-event-get-scroll-deltas
      (pgtk-event-gdk-fn "gdk_event_get_scroll_deltas" int (list '* '* '*)))

    (define %pgtk-event-scratch (make-bytevector 16 0))
    (define %pgtk-event-scratch-0 (bytevector->pointer %pgtk-event-scratch))
    (define %pgtk-event-scratch-8 (bytevector->pointer %pgtk-event-scratch 8))

    (define (pgtk-event-pointer e)
      (slot-ref e 'value))

    (define (pgtk-event-state e)
      (if (= 0 (pgtk-gdk-event-get-state (pgtk-event-pointer e)
                                         %pgtk-event-scratch-0))
          0
          (bytevector-u32-native-ref %pgtk-event-scratch 0)))

    (define (pgtk-event-keysym e)
      ;; The keysym of a Gdk key event.
      ;;--------------------------------------------------------------
      (if (= 0 (pgtk-gdk-event-get-keyval (pgtk-event-pointer e)
                                          %pgtk-event-scratch-0))
          0
          (bytevector-u32-native-ref %pgtk-event-scratch 0)))

    (define (pgtk-event-button e)
      ;; Which button a Gdk button event is: 1 left, 2 middle, 3
      ;; right.
      ;;--------------------------------------------------------------
      (if (= 0 (pgtk-gdk-event-get-button (pgtk-event-pointer e)
                                          %pgtk-event-scratch-0))
          0
          (bytevector-u32-native-ref %pgtk-event-scratch 0)))

    (define (pgtk-mouse-button-symbol kind button)
      ;; The event symbol a button N makes: GNU Emacs's
      ;; `make_lispy_event` calls `modify_event_symbol` with the
      ;; `down_modifier`/`drag_modifier` fold and builds
      ;; `down-mouse-N`, `mouse-N` or `drag-mouse-N` from the number
      ;; (`keyboard.c:6760`). A front end that spelled every press
      ;; `down-mouse-1` turned a right-click into a left one, which is
      ;; why the tab bar's `[tab-bar down-mouse-3]` could never fire
      ;; on this display.
      ;;--------------------------------------------------------------
      (string->symbol
       (string-append (cond ((eq? kind 'down) "down-")
                            ((eq? kind 'drag) "drag-")
                            (else ""))
                      "mouse-" (number->string button))))

    (define (pgtk-event-pixel e)
      ;; Where a Gtk button event happened, in the frame's *logical
      ;; pixels*, rounded to integers.
      ;;
      ;; `gdk_event_get_coords' returns a *boolean* and two out
      ;; parameters, so guile-gi answers three values - the same shape as
      ;; `event:get-keyval' above it, which the tree binds as
      ;; `((_ keysym) ...)'. Binding two here put the boolean in X and
      ;; the X coordinate in Y, and then `round' raised on a boolean
      ;; *inside the signal handler*, where Gtk swallows it: the symptom
      ;; was a click that did nothing at all, which is the thing this
      ;; whole path exists to fix.
      ;;
      ;; This is the coordinate the click-or-drag comparison uses, as
      ;; GNU Emacs's `event->x' does (`keyboard.c:6663').
      ;;--------------------------------------------------------------
      (if (= 0 (pgtk-gdk-event-get-coords (pgtk-event-pointer e)
                                          %pgtk-event-scratch-0
                                          %pgtk-event-scratch-8))
          (cons 0 0)
          (let ((x (bytevector-ieee-double-native-ref %pgtk-event-scratch 0))
                (y (bytevector-ieee-double-native-ref %pgtk-event-scratch 8)))
            (cons (inexact->exact (round x))
                  (inexact->exact (round y))))))

    (define (pgtk-event-cell e)
      ;; The same, as the CELL the frame's windows are measured in - what
      ;; `posn-at-x-y' and the row walk take. A cell is `*cell-width*' by
      ;; `*cell-height*' pixels.
      ;;--------------------------------------------------------------
      (let ((pixel (pgtk-event-pixel e)))
        (cons (quotient (car pixel) *cell-width*)
              (quotient (cdr pixel) *cell-height*))))

    (define (pgtk-mouse-event from e symbol . maybe-pixel)
      ;; A Gtk button event as the *mouse event* GNU Emacs makes of one:
      ;;
      ;;   (SYMBOL (WINDOW POS-OR-AREA (X . Y) TIMESTAMP))
      ;;
      ;; which is what `subr.sld''s `posn-' accessors walk and what
      ;; `(interactive "e")' hands to a command - `mouse-drag-region'
      ;; being the one bound to `down-mouse-1'.
      ;;
      ;; The frame comes first, as it does for a key: a click in a window
      ;; that is not the selected frame's selects that frame before the
      ;; command runs, which is Emacs's own order for a mouse event -
      ;; the frame is selected and *then* the window inside it.
      ;;--------------------------------------------------------------
      (let ((f (or (pgtk-frame-for from) (*current-frame*))))
        (when (and f (not (eq? f (*current-frame*))))
          (select-frame f))
        (list symbol (apply pgtk-posn-for from e maybe-pixel))))

    (define (pgtk-posn-for from e . maybe-pixel)
      ;; The *position list* a Gdk event makes:
      ;;
      ;;   (WINDOW AREA-OR-POS (X . Y) TIMESTAMP)
      ;;
      ;; which `subr.sld''s `posn-' accessors walk and `(interactive
      ;; "e")' hands to a command. A caller that already has the event's
      ;; pixel coordinate passes it to avoid asking Gdk again.
      ;;--------------------------------------------------------------
      (let* ((f (or (pgtk-frame-for from) (*current-frame*)))
             (pixel (or (and (pair? maybe-pixel) (car maybe-pixel))
                        (pgtk-event-pixel e))))
        (posn-at-x-y (car pixel) (cdr pixel) f)))

    (define (pgtk-event-scroll-direction e)
      ;; The discrete scroll direction, or #f for a smooth event.
      ;;--------------------------------------------------------------
      (if (= 0 (pgtk-gdk-event-get-scroll-direction
                (pgtk-event-pointer e) %pgtk-event-scratch-0))
          #f
          (bytevector-u32-native-ref %pgtk-event-scratch 0)))

    (define (pgtk-event-scroll-deltas e)
      ;; The smooth scroll deltas, or `#f 0.0 0.0'.
      ;;--------------------------------------------------------------
      (if (= 0 (pgtk-gdk-event-get-scroll-deltas
                (pgtk-event-pointer e)
                %pgtk-event-scratch-0 %pgtk-event-scratch-8))
          (values #f 0.0 0.0)
          (values #t
                  (bytevector-ieee-double-native-ref %pgtk-event-scratch 0)
                  (bytevector-ieee-double-native-ref %pgtk-event-scratch 8))))

    (define (pgtk-wheel-event d e)
      ;; A Gtk scroll event as GNU Emacs's wheel event
      ;; (`scroll_event', `pgtkterm.c:6252'; `make_lispy_event''s
      ;; WHEEL_EVENT, `keyboard.c:6776'): `(wheel-up POSN [COUNT
      ;; N-LINES])'. A discrete direction is one notch; a smooth delta -
      ;; what Wayland and a touchpad send - is accumulated and emitted
      ;; only when it reaches a whole line, which is Emacs's
      ;; `mwheel_coalesce_scroll_events' with `y_per_line' 1.
      ;;
      ;; The state and the position are read only when an event is
      ;; actually made: a smooth delta below one line is dropped here,
      ;; and computing its posn (a `posn-at-x-y` row walk) on every
      ;; touchpad report was pure waste.
      ;;--------------------------------------------------------------
      (define (emit base . extra)
        ;; Build `(SYMBOL POSN . EXTRA)` with this event's modifiers.
        (let ((bits (modifier-bits (pgtk-event-state e)))
              (posn (pgtk-posn-for d e)))
          (append (list (apply-modifiers bits base) posn) extra)))
      (let ((dir (pgtk-event-scroll-direction e)))
        (if dir
            (cond ((= dir 0) (emit 'wheel-up))
                  ((= dir 1) (emit 'wheel-down))
                  ((= dir 2) (emit 'wheel-left))
                  ((= dir 3) (emit 'wheel-right))
                  (else #f))
            (let*-values (((ok2 dx dy) (pgtk-event-scroll-deltas e)))
              (if (not ok2)
                  #f
                  (let* ((ax (+ (pgtk-scroll-acc-x d) dx))
                         (ay (+ (pgtk-scroll-acc-y d) dy)))
                    (cond
                     ((>= ay 1.0)
                      (let ((n (inexact->exact (truncate ay))))
                        (set! (pgtk-scroll-acc-y d) (- ay n))
                        (set! (pgtk-scroll-acc-x d) ax)
                        (emit 'wheel-down 1 n)))
                     ((<= ay -1.0)
                      (let ((n (inexact->exact (truncate (- ay)))))
                        (set! (pgtk-scroll-acc-y d) (+ ay n))
                        (set! (pgtk-scroll-acc-x d) ax)
                        (emit 'wheel-up 1 n)))
                     ((>= ax 1.0)
                      (let ((n (inexact->exact (truncate ax))))
                        (set! (pgtk-scroll-acc-x d) (- ax n))
                        (set! (pgtk-scroll-acc-y d) ay)
                        (emit 'wheel-left 1 n)))
                     ((<= ax -1.0)
                      (let ((n (inexact->exact (truncate (- ax)))))
                        (set! (pgtk-scroll-acc-x d) (+ ax n))
                        (set! (pgtk-scroll-acc-y d) ay)
                        (emit 'wheel-right 1 n)))
                     (else
                      (set! (pgtk-scroll-acc-x d) ax)
                      (set! (pgtk-scroll-acc-y d) ay)
                      #f))))))))

    (define (pgtk-key-item d e)
      ;; What a key press is queued as: the event *decoded now*, in the
      ;; signal handler, exactly as GNU Emacs makes the Lisp key event
      ;; the moment the platform event arrives (`kbd_buffer_store_event`,
      ;; `keyboard.c`).
      ;;
      ;; **A queued event outlives the signal emission.** The queue is
      ;; drained by a read (a prompt, an isearch) or by the redisplay
      ;; that follows whatever was running - not necessarily while the
      ;; Gdk event is alive - so what is queued is the integer the decode
      ;; produced, not the platform event. (This is not what broke
      ;; `C-s` on Gtk: that was `return` arriving as a symbol, see
      ;; `isearch-read-key`. It is the shape Emacs has, and it means the
      ;; queue's contents are plain values.)
      ;;
      ;; A modifier key press is `*pgtk-skip*`, as the read path has it.
      ;;
      ;; **The tag is `event-item` and the mouse handlers use it too**:
      ;; what they queue is `(pgtk-mouse-event ...)`, made in the signal
      ;; handler for exactly the same reason. Emacs keeps no distinction
      ;; either - `kbd_buffer_store_event` stores every event the same
      ;; way.
      ;;--------------------------------------------------------------
      (let ((raw (pgtk-item->event d e)))
        (if (eq? raw *pgtk-skip*)
            *pgtk-skip*
            (cons 'event-item raw))))

    (define (pgtk-encode-event e)
      ;; A GTK key press as the single INTEGER the interface carries: the
      ;; modifier state in the high bits and the keysym in the low ones.
      ;;
      ;; It has to be an integer because that is what `read-input-event'
      ;; may answer - a character or an integer - and a GTK key is
      ;; (modifiers, keysym), which neither a character nor a bare keysym
      ;; can hold. A terminal needs no such encoding because ncurses
      ;; folds the modifiers into the byte; its keypad codes are the same
      ;; idea (a terminal key that is not a character).
      ;;--------------------------------------------------------------
      ;; The state and keysym come straight from GDK's C getters (see
      ;; `pgtk-gdk-event-get-state'); the state is the modifier bitmask
      ;; itself, packed into the high bits for `pgtk-decode-event'.
      ;;--------------------------------------------------------------
      (let ((state (pgtk-event-state e))
            (keysym (pgtk-event-keysym e)))
        (+ keysym (ash state 32))))

    (define (pgtk-decode-event code)
      ;; The `(MODIFIER-STATE . KEYSYM)' a code encodes.
      ;;--------------------------------------------------------------
      (cons (ash code -32) (logand code #xFFFFFFFF)))

    (define *focus-in-code* -2)
    (define *focus-out-code* -4)
    ;; ^ What the window system's focus events are reported as: the same
    ;; device as `*resize-code*' and `*delete-frame-code*', and for the
    ;; same reason - `read-input-event' may answer only a character or an
    ;; integer, so an event that is neither a key nor a character has to
    ;; be a code the key decoder turns into a path. Emacs's are the keys
    ;; `(focus-in (FRAME))' and `(focus-out (FRAME))' (`keyboard.c:6281'),
    ;; bound to their handlers in `special-event-map'
    ;; (`keyboard.c:14620').

    (define *delete-frame-code* -3)
    ;; ^ What the window manager's request to close the frame is reported
    ;; as: `*resize-code*' again, for the same reason
    ;; and with the same shape - a key event the command loop can dispatch,
    ;; bound to a command in `files.sld' (`handle-delete-frame', which is
    ;; `frame.el''s). Gtk's `delete-event' asks whether it may destroy the
    ;; window, and this is the answer being "not yet": Emacs's
    ;; `delete_event' queues `DELETE_WINDOW_EVENT' and `return TRUE' for
    ;; exactly the same reason, the command loop then deciding whether to
    ;; save and exit or to keep the window.

    (define *resize-code* -1)
    ;; ^ What a resize is reported as. `read-input-event' may answer only a
    ;; character or an integer, and a resize is neither a key nor a
    ;; character - so, like a terminal's own `KEY_RESIZE', it is a code of
    ;; this display's that the key decoder turns into `(resize)'.

    (define %gtk-widget-get-scale-factor
      ;; `gtk_widget_get_scale_factor' (`gtkwidget.c'): the integer factor
      ;; the widget is drawn at - 2 on a HiDPI output, which is what
      ;; Emacs reads as `FRAME_SCALE_FACTOR` (`pgtkterm.c`).
      (let ((lib (dynamic-link "libgtk-3.so.0")))
        (pointer->procedure int
                            (dynamic-func "gtk_widget_get_scale_factor" lib)
                            (list '*))))

    (define (pgtk-display-scale d)
      ;; The scale factor this display draws at. A display with no widget
      ;; (one a test made) is 1.
      ;;
      ;; **Asked every redisplay**, like the font's own check: moving the
      ;; window between outputs of different scales changes it, and the
      ;; surface then has to be remade at the new size.
      ;;--------------------------------------------------------------
      (let ((area (pgtk-area d)))
        (if area
            (max 1 (%gtk-widget-get-scale-factor (pgtk-widget-pointer area)))
            1)))

    (define (pgtk-ensure-surface! d)
      ;; Make the drawing surface the size the WIDGET is, in pixels - not
      ;; the size of the grid. The grid is the allocation divided by a
      ;; cell, so it is always up to a cell smaller; the surface is what
      ;; is painted into the widget, so it is the larger of the two. A
      ;; surface is made when the display opens, and again after a resize,
      ;; because the old one is the wrong shape and would clip.
      ;;--------------------------------------------------------------
      (let* ((raw (or (pgtk-allocation d)
                      ;; No widget to ask - a display a test made. The
                      ;; size is the grid's at the *current* font, which
                      ;; is the same product `pgtk-open-window' has just
                      ;; worked out, taken again here so that a display
                      ;; whose font has changed since it was made is the
                      ;; right shape.
                      (cons (* (pgtk-columns d) *cell-width*)
                            (* (pgtk-rows d) *cell-height*))))
             ;; Exact integers, always: cairo answers an inexact surface
             ;; size with "invalid value (typically too big)", which
             ;; describes the number's type and not its magnitude, and
             ;; sends you hunting for a size that was never the problem.
             (size (cons (inexact->exact (round (car raw)))
                         (inexact->exact (round (cdr raw))))))
        ;; **A surface that is already the right shape is kept.**
        ;; Remaking it throws away every pixel the last redisplay drew,
        ;; and `ensure-surface!` runs at the top of every `render!` - so
        ;; with the row diff working (a row that did not change is not
        ;; drawn again) the frame came out blank one redisplay after it
        ;; was drawn: a file's text flashed and then vanished, and a
        ;; resize did the same again. Emacs's frame has one X window for
        ;; its whole life and *resizes* it; this is that.
        (let ((scale (pgtk-display-scale d)))
        (if (and (pgtk-surface d) (equal? (pgtk-surface-size d) size)
                 (= scale (pgtk-scale d)))
            #t
        (let* ((surface (cairo-image-surface-create
                         'argb32
                         (* scale (car size)) (* scale (cdr size))))
               (cr (cairo-create surface)))
          (set! (pgtk-surface d) surface)
          (set! (pgtk-surface-size d) size)
          (set! (pgtk-scale d) scale)
          (set! (pgtk-cr d) cr)
          ;; **Every coordinate the renderer uses is logical; the context
          ;; scales it to device pixels.** The surface is `size x scale'
          ;; device pixels, so a glyph drawn at a logical font size of 20
          ;; is rasterized at 2x on a HiDPI output and comes out sharp -
          ;; before this the surface was one device pixel per logical
          ;; pixel and Gtk/Cairo upscaled it, which is why the whole
          ;; editor looked blurry beside every other application.
          (cairo-scale cr scale scale)
          ;; **A new surface is filled with the frame's background.**
          ;; `cairo-image-surface-create` makes a *transparent* one, and
          ;; until now `clear-frame-area!` did this fill on every
          ;; redisplay. A redisplay that does not clear (`clear-garbaged-
          ;; frames!` on a GUI frame) would otherwise leave the whole
          ;; surface unpainted - measured: a frame rendered twice, the
          ;; second not clearing, came out with every pixel non-white,
          ;; the echo row included. Emacs's realize fills the frame
          ;; (`x_make_gc` sets the background and the first
          ;; `x_clear_area` paints it), and this is that fill, made
          ;; where the surface is.
          ;;------------------------------------------------------------
          (apply cairo-set-source-rgb
                 cr
                 (or (colour->rgb (face-attribute 'default ':background))
                     (list 1.0 1.0 1.0)))
          (cairo-paint cr))))))

    (define (pgtk-resize! d width height)
      ;; Take the window's new size in pixels as the grid's new size, and
      ;; tell the command loop, which re-tiles the frame and redraws.
      ;;--------------------------------------------------------------
      ;; Nothing is remembered about the *size*: `screen-size' and the
      ;; surface both ask the widget. This only asks the command loop to
      ;; draw again - and only when the allocation has actually changed,
      ;; since asking on every frame redraws forever.
      ;;--------------------------------------------------------------
      (let ((last (pgtk-last-allocation d)))
        (unless (and last (= (car last) width) (= (cdr last) height))
          (set! (pgtk-last-allocation d) (cons width height))
          (pgtk-enqueue! d 'resize))))

    (define (pgtk-allocation d)
      ;; What the widget is actually allocated, in pixels.
      ;;
      ;; **Remembered, not asked.** The answer is recorded by the
      ;; `size-allocate' signal - which is the *same* signal that is this
      ;; display's only notice that the window has been resized at all
      ;; (`pgtk-resize!'), so reading the size from it adds no staleness
      ;; that did not already exist: a resize nobody hears about is a
      ;; resize that never gets redrawn either.
      ;;
      ;; Asking each time cost **3.2 ms per property** - measured, 3.18
      ;; and 3.22 - and a redisplay asked twice (`pgtk-ensure-surface!'
      ;; and `screen-size'), so four property reads were about 13 ms of
      ;; the ~21 ms a keystroke's redisplay cost. Emacs reads a field.
      ;;
      ;; The widget is asked only when nothing has been recorded, which
      ;; is the display-without-a-window case a test makes: it has no
      ;; widget to send a signal, and used to fall back on its remembered
      ;; pixel size - which the `or' at each caller still does.
      ;;--------------------------------------------------------------
      (or (pgtk-allocated-size d)
          (let ((area (pgtk-area d)))
            (if area
                (let ((w (widget:get-allocated-width area))
                      (h (widget:get-allocated-height area)))
                  (if (and (> w 0) (> h 0))
                      (begin
                        (set! (pgtk-allocated-size d) (cons w h))
                        (cons w h))
                      #f))
                #f))))

    (define (pgtk-allocated-pixels d)
      ;; The frame's size in pixels - the widget's allocation, or the
      ;; grid's at the current font for a display with no widget (a test
      ;; display), the same fallback `pgtk-ensure-surface!` uses.
      ;;--------------------------------------------------------------
      (or (pgtk-allocation d)
          (cons (* (pgtk-columns d) *cell-width*)
                (* (pgtk-rows d) *cell-height*))))

    (define (pgtk-cells d)
      ;; The grid, from the allocation. Falls back to what is remembered
      ;; when there is no window yet, which is what a test sees.
      ;;--------------------------------------------------------------
      (let ((size (pgtk-allocation d)))
        (if size
            (cons (max 1 (quotient (car size) *cell-width*))
                  (max 1 (quotient (cdr size) *cell-height*)))
            (cons (pgtk-columns d) (pgtk-rows d)))))

    (define (pgtk-now-ms)
      (quotient (* 1000 (get-internal-real-time))
                internal-time-units-per-second))

    (define (pgtk-main-quit)
      ;; Leave that loop: GNU Emacs's `Fkill_emacs' ends in `exit', and on
      ;; Gtk the nearest honest thing is to stop the loop that is running
      ;; the process and let the caller return.
      ;;--------------------------------------------------------------
      (main-quit))

    (define (pgtk-main)
      ;; Run Gtk's own main loop. It returns when `pgtk-main-quit' stops
      ;; it, and until then it is the loop that absorbs the editor's
      ;; input: the editor leaves no loop of its own running, so every
      ;; event - a key the command loop turns into a command, and equally
      ;; anything else in the window - is dispatched by this one.
      ;;
      ;; There is no idle-callback trick here on purpose. An earlier
      ;; version started the editor from inside `gtk_main' and then let
      ;; its command loop run, with every read in a `GMainLoop' of the
      ;; tree's own nested inside. That put `gtk_main' on the stack and
      ;; then never let it iterate again, so it bought nothing.
      ;;--------------------------------------------------------------
      (main))

    (define (pgtk-item->event from item)
      ;; What ITEM means as an event: `*pgtk-skip*' for something that is
      ;; not one - a modifier key press, which Gtk delivers and a terminal
      ;; consumes - and #f for the deadline sentinel.
      ;;
      ;; Split out of `pgtk-take-queued' rather than inlined, because what
      ;; an item *means* is a different question from where it is kept,
      ;; and this is the half that knows about frames and key encoding.
      ;;--------------------------------------------------------------
      (cond
       ((eq? item *pgtk-skip*) *pgtk-skip*)
       ((eq? item 'pgtk-deadline) #f)
       ((eq? item 'resize) *resize-code*)
       ((eq? item 'focus-in) *focus-in-code*)
       ((eq? item 'focus-out) *focus-out-code*)
       ((eq? item 'delete-frame) *delete-frame-code*)
       ;; The pointer moved and nobody has been told yet: **this is where
       ;; the `mouse-movement' event is made** - GNU Emacs's
       ;; `make_lispy_movement' (`keyboard.c:7309') reaching it from
       ;; `kbd_buffer_get_event''s `some_mouse_moved' branch (`:4525').
       ;; Making it here and not in the signal handler is the whole
       ;; mechanism: whichever reports arrived before this one are
       ;; answered by the *queried* pointer position, so a hundred
       ;; twitches are one event, and a drag's scroll loop - which ends on
       ;; any input at all - is not ended by each of them.
       ((eq? item 'pgtk-mouse-moved) (pgtk-mouse-movement-event from))
       ;; A menu selection: one key of the sequence a clicked item
       ;; stands for (`pgtk-menu-selection!`). It is already a *key*, so
       ;; it is tagged rather than decoded - `key-event->key` answers it
       ;; as it stands, and nothing asks it for a keysym.
       ((and (pair? item)
             (memq (car item) '(menu-bar-event tool-bar-event))) item)
       ;; **An event decoded when it *arrived*** (see `pgtk-key-item`):
       ;; a key's integer, or a mouse event's `(SYMBOL POSN)` list. It is
       ;; a plain value that can outlive the Gdk event it came from - and
       ;; a queued mouse event *does* outlive it: a click made while a
       ;; nested read is outstanding is taken from this queue after the
       ;; signal handler has returned, when Gtk has freed its event.
       ;; Reading the coordinates then is a use-after-free with a silent
       ;; wrong position as its symptom; GNU Emacs makes the Lisp event
       ;; in `kbd_buffer_store_event` for the same reason.
       ((and (pair? item) (eq? (car item) 'event-item)) (cdr item))
       ((memv (pgtk-event-keysym item) modifier-keysyms) *pgtk-skip*)
       (else
          ;; A key from a window that is not the selected frame's selects
          ;; it first, so the command acts on the frame the user typed
          ;; in. `focus-in-event' has usually done this already; this is
          ;; the belt to its braces, and it is what makes the second
          ;; window work when the window manager gives no focus event.
          (let ((f (pgtk-frame-for from)))
            (when (and f (not (eq? f (*current-frame*))))
              (select-frame f)))
          (pgtk-encode-event item))))

    (define (pgtk-take-queued d found)
      ;; Take the front of the queue and answer what the read should
      ;; answer for it: the front is dropped either way.
      ;;--------------------------------------------------------------
      (let ((from (car found)) (item (cdr found)))
        (set! (pgtk-queue from) (cdr (pgtk-queue from)))
        (pgtk-item->event from item)))

    (define (pgtk-wait! d timeout)
      ;; Wait until something has been queued, or TIMEOUT milliseconds
      ;; have passed. A negative TIMEOUT waits for as long as it takes.
      ;;
      ;; **A Gtk loop, not a pump of our own.** The wait is one
      ;; `g_main_loop_run`, which blocks until `g_main_loop_quit` - and
      ;; `pgtk-enqueue!` is what quits it, so the loop runs exactly until
      ;; there is something to read. Gtk knows which descriptors to watch,
      ;; how to sleep on them and what else it has to do while nothing is
      ;; happening; driving its iteration by hand from Scheme made us
      ;; answer those questions instead, badly.
      ;;
      ;; It is *nested* in Gtk's own main loop - `gtk_main', which
      ;; `pgtk-main' runs and which is what dispatches the editor's keys
      ;; in the ordinary way (`PGTK-ENQUEUE!`) - and that nesting is the
      ;; one thing the editor's reentrancy cannot avoid and does not want
      ;; to: a read that happens while a command is running (a minibuffer
      ;; prompt, an isearch, a yes-or-no question) is a wait inside a
      ;; wait, and every one of them is still a Gtk loop.
      ;;
      ;; Measured, on a window that is up and nothing happening: this
      ;; idles at nothing, while driving the loop by hand cost ~28 ms of
      ;; CPU per wake-up - guile-gi crossings plus Gtk's own handling -
      ;; and the old read woke once per 100 ms for as long as the back
      ;; door was open.
      ;;
      ;; The loop is made once and run again each wait, which is allowed:
      ;; a `GMainLoop' is a flag around a context, and `quit' clears it.
      ;;
      ;; **The deadline is a GSource.** One is armed only when the caller
      ;; asked for a timeout, which `keyboard.sld' does for the next timer
      ;; that is due - and, on a front end that cannot be *woken* rather
      ;; than one that can, to give the development REPL a turn. Gtk sets
      ;; `SET-REPL-WAKE!', so for it the cap is gone and this fires only
      ;; for timers; a read with no deadline arms no source at all and
      ;; blocks until a key, so an idle editor wakes for nothing.
      ;;--------------------------------------------------------------
      ;; `let*' and not `let': `loop' asks whether this wait is nested,
      ;; and a `let' binding's init is evaluated in the *enclosing* scope,
      ;; where `nested?' does not exist yet.
      (let* ((source (and (>= timeout 0)
                         (begin
                           (set! *read-deadline-action*
                                 (lambda ()
                                   (poll-repl!)
                                   (pgtk-enqueue! d 'pgtk-deadline)))
                           (set! *read-deadline-source*
                                 (pgtk-g-timeout-add-full
                                  0 (inexact->exact (max 1 timeout))
                                  %read-deadline-ffi-callback
                                  %null-pointer %null-pointer)))))
            ;; The outermost wait of *ours* runs the remembered loop, so
            ;; that a keystroke does not pay for making one; a wait inside
            ;; another needs a loop of its own, because GLib will not run
            ;; one that is already running.
            (nested? (pair? *pgtk-running*))
            (loop (if nested? (main-loop:new #f #f) (pgtk-main-loop))))
        (dynamic-wind
         (lambda () (set! *pgtk-running* (cons loop *pgtk-running*)))
         (lambda () (main-loop:run loop))
         (lambda ()
           (set! *pgtk-running* (cdr *pgtk-running*))
           ;; **No `main-loop:unref` for the nested loop** - same rule as
           ;; the file dialog's: guile-gi owns the reference
           ;; `g_main_loop_new` returned and releases it when the proxy
           ;; is collected, so an explicit unref is a second one - the
           ;; `g_main_loop_unref: ref_count > 0` assertion and, once the
           ;; freed loop is reused, heap corruption. The unref that used
           ;; to stand here was this bug's first instance; it is only
           ;; reached by a read nested inside a command (an isearch's
           ;; key, a nested prompt), which is why it survived so long.
           (when source
             (set! *read-deadline-action* #f)
             (unless (= *read-deadline-source* 0)
               (pgtk-g-source-remove *read-deadline-source*)
               (set! *read-deadline-source* 0)))))))

    (define (pgtk-read-event d timeout)
      ;; Read one input event, TIMEOUT milliseconds allowed - a negative
      ;; TIMEOUT blocks. This is `read-input-event''s body: wait in Gtk's
      ;; main loop until the queue has something or the deadline passes.
      ;;
      ;; An event is `(MODIFIER-STATE . KEYSYM)'.
      ;;
      ;; A blocking read must never answer #f: `keyboard.sld' takes that
      ;; for the end of input and leaves the editor. Nor may it answer
      ;; anything for an item that is not a key, which is what
      ;; `*pgtk-skip*' keeps out of the answer.
      ;;
      ;; **Every window's queue, not just this one's.** With more than one
      ;; window open a keystroke arrives on the window that has the focus,
      ;; which need not be the display this read was called with
      ;; (`read-input-event' is given `(current-display)') - and draining
      ;; one queue meant the keys typed into a second window were never
      ;; read at all. Emacs has one queue per terminal with each event
      ;; tagged by frame; a queue per window scanned together is the same
      ;; thing here.
      ;;--------------------------------------------------------------
      (let ((deadline (and (>= timeout 0) (+ (pgtk-now-ms) timeout))))
        (let loop ()
          (let ((found (%pgtk-next-queued d)))
            (cond
             (found
              (let ((answer (pgtk-take-queued d found)))
                (if (eq? answer *pgtk-skip*) (loop) answer)))
             (else
              (let ((left (and deadline (- deadline (pgtk-now-ms)))))
                (if (and left (<= left 0))
                    ;; The deadline passed while nothing arrived.
                    #f
                    (begin
                      (pgtk-wait! d (if left (max 1 left) -1))
                      ;; Whatever woke it is on the queue now - or a
                      ;; source that is not ours was ready and the queue
                      ;; is still empty, in which case this waits again.
                      (loop))))))))))

    (define-method (read-input-event (d <pgtk-display>) timeout)
      (pgtk-read-event d timeout))

    (define-method (key-event->key (d <pgtk-display>) ev)
      ;; EV is the integer `read-input-event' answered; decode it into the
      ;; modifier state and keysym, and answer the *key event* GNU Emacs's
      ;; `make_lispy_event' would have - which is what `keysym-event'
      ;; builds. The four codes below are not keys at all: they are the
      ;; frame events the same decode carries, named as the keymaps name
      ;; them (`(kbd "<resize>")' and the three beside it).
      ;;--------------------------------------------------------------
      (cond
       ;; A mouse event needs no decoding: the display made it, in the
       ;; shape `subr.sld''s `posn-' accessors walk, and its *key* is the
       ;; symbol at its head.
       ;;
       ;; **The list is `dispnew.sld''s, and it was written out here
       ;; first** - which is how `drag-mouse-1' came to be missing from
       ;; it. A release after the pointer has moved is a `drag-mouse-1',
       ;; and while that name was absent this answered `#f' for it: the
       ;; read produced *nothing*, the release was thrown away, the
       ;; drag's transient map was never popped, and the pointer went on
       ;; moving the region after the button came up.
       ((and (pair? ev)
             (memq (event-basic-type ev) *mouse-event-keys*))
        (car ev))
       ;; A menu selection is one key of the sequence the item stands
       ;; for - the C's `MENU_BAR_EVENT`, whose `event->arg` is already
       ;; the key (`keyboard.c:7231`).
       ((and (pair? ev)
             (memq (car ev) '(menu-bar-event tool-bar-event)))
        (cdr ev))
       ((eqv? ev *resize-code*) 'resize)
       ((eqv? ev *focus-in-code*) 'focus-in)
       ((eqv? ev *focus-out-code*) 'focus-out)
       ((eqv? ev *delete-frame-code*) 'delete-frame)
       ((integer? ev)
        (let ((decoded (pgtk-decode-event ev)))
          (and decoded (keysym-event (car decoded) (cdr decoded)))))
       (else #f)))

    (define-method (screen-size (d <pgtk-display>))
      ;; In pixels, and a character is one pixel here, so this is the
      ;; grid in cells - asked of the window every time, so the redisplay
      ;; follows the window with no signal to keep in step.
      ;;
      ;; **The font is settled first**, because the grid is the window's
      ;; pixels divided by the size of a cell, and a cell is a fact about
      ;; the font. `sync-frame-size!' asks this before the frame is
      ;; tiled, so a `global-text-scale-adjust' takes effect in the same
      ;; redisplay that draws it rather than the one after.
      ;;--------------------------------------------------------------
      (pgtk-ensure-font!)
      (pgtk-allocated-pixels d))

    (define-method (display-mouse-position (d <pgtk-display>))
      ;; **The generic has to be imported, or this defines a new one.** A
      ;; `define-method' on a name that is not bound makes a *fresh*
      ;; generic in this module with only this method on it, and the
      ;; caller - `(schemacs frame)''s `mouse-position', through
      ;; dispnew's generic - then has none at all: "No applicable method
      ;; for #<generic> mouse-position (0>". It compiles cleanly too, and
      ;; the "possibly unbound variable" warning does not fire, because
      ;; `define-method' is allowed to create the binding.
      ;;
      ;; Where the pointer is, asked of Gdk - GNU Emacs's
      ;; `pgtk_mouse_position' (`pgtkterm.c:3478'), whose calls these are:
      ;;
      ;;   win = gtk_widget_get_window (FRAME_GTK_WIDGET (f));
      ;;   seat = gdk_display_get_default_seat (dpyinfo->gdpy);
      ;;   device = gdk_seat_get_pointer (seat);
      ;;   win = gdk_window_get_device_position (win, device, &win_x,
      ;;                                        &win_y, &mask);
      ;;
      ;; **Answered as cells**, like every other coordinate this display
      ;; hands out - `posn-at-x-y` takes cells and `column-width` is 1 -
      ;; so the Gdk pixels are divided here.
      ;;
      ;; **Asked, not read off an event**: an event's coordinates are
      ;; relative to the window the pointer was over, and the pointer is
      ;; outside the window by definition whenever a drag is scrolling a
      ;; window's edge.
      ;;--------------------------------------------------------------
      ;; **The *edit widget*, not the toplevel.** `FRAME_GTK_WIDGET (f)'
      ;; is `FRAME_X_OUTPUT (f)->edit_widget' (`pgtkterm.h:484') - the
      ;; widget the frame's text is drawn in - and the drawing area is
      ;; this tree's edit widget. Asking the toplevel window instead was
      ;; what this did, and it is a different question with a different
      ;; answer.
      ;;--------------------------------------------------------------
      (let ((area (pgtk-area d)))
        (if (not area)
            #f
            (let ((gdkwin (widget:get-window area)))
              (if (not gdkwin)
                  #f
                  (let* ((seat (display:get-default-seat
                                (window:get-display gdkwin)))
                         (device (seat:get-pointer seat)))
                    (let*-values (((_win x y _mask)
                                   (window:get-device-position gdkwin device)))
                      (cons (truncate (/ x *cell-width*))
                            (truncate (/ y *cell-height*))))))))))

    ;;----------------------------------------------------------------
    ;; The pointer functions `frame.c` reaches through its terminal hooks:
    ;; `mouse-absolute-pixel-position`, `set-mouse-position` and
    ;; `raise-frame`
    ;;----------------------------------------------------------------
    ;;
    ;; `xg_set_mouse_pixel_position`/`pgtk_mouse_absolute_pixel_position`
    ;; are `gtkutil.c`/`pgtkfns.c`'s; the Gdk calls are made through
    ;; `dynamic-func` the way the popup and selection code makes its.
    (define pgtk-pointer-lib (dynamic-link "libgdk-3.so.0"))

    (define (pgtk-pointer-fn name ret args)
      (pointer->procedure ret (dynamic-func name pgtk-pointer-lib) args))

    (define gdk-device-warp
      (pgtk-pointer-fn "gdk_device_warp" void (list '* '* int int)))
    (define gdk-display-get-default-screen
      (pgtk-pointer-fn "gdk_display_get_default_screen" '* (list '*)))
    (define gdk-window-get-origin
      (pgtk-pointer-fn "gdk_window_get_origin" int (list '* '* '*)))

    (define-method (display-mouse-absolute-pixel-position (d <pgtk-display>))
      ;; GNU Emacs's `pgtk-mouse-absolute-pixel-position`
      ;; (`pgtkfns.c:3518`) is `gdk_device_get_position`, in pixels.
      ;; This asks the position `display-mouse-position` asks - relative
      ;; to the edit widget - and scales the cells to pixels; a constant
      ;; offset from the C's answer, and `mouse-drag-line` only ever
      ;; subtracts two of them.
      ;;--------------------------------------------------------------
      (let ((cell (pgtk-pointer-cell d)))
        (and cell (cons (* (car cell) *cell-width*)
                        (* (cdr cell) *cell-height*)))))

    (define-method (display-set-mouse-pixel-position (d <pgtk-display>) frame x y)
      ;; `xg_set_mouse_pixel_position` (`gtkutil.c:5615`): "Warp the
      ;; mouse pointer to X/Y" - the frame's pixels, so the edit widget's
      ;; origin is added before Gdk is asked, which takes screen
      ;; coordinates.
      ;;--------------------------------------------------------------
      (let* ((area (pgtk-area d))
             (gdkwin (and area (widget:get-window area))))
        (if (not gdkwin)
            #f
            (let* ((disp (window:get-display gdkwin))
                   (seat (display:get-default-seat disp))
                   (device (seat:get-pointer seat))
                   (screen (gdk-display-get-default-screen
                            (pgtk-widget-pointer disp)))
                   (mem (make-c-struct (list int int) (list 0 0)))
                   (addr (pointer-address mem)))
              (gdk-window-get-origin (pgtk-widget-pointer gdkwin)
                                     (make-pointer addr)
                                     (make-pointer (+ addr 4)))
              (let ((origin (parse-c-struct mem (list int int))))
                (gdk-device-warp (pgtk-widget-pointer device) screen
                                 (+ (car origin) x)
                                 (+ (cdr origin) y)))
              #t))))

    (define gtk-window-present
      (pointer->procedure void (dynamic-func "gtk_window_present"
                                             (dynamic-link "libgtk-3.so.0"))
                          (list '*)))

    (define-method (display-raise-frame (d <pgtk-display>) frame)
      ;; `xg_raise_frame`/`pgtk`'s raise hook: "Bring the frame's window
      ;; to the front" - `gtk_window_present`, which also deiconifies.
      ;;--------------------------------------------------------------
      (let ((win (pgtk-window d)))
        (and win (gtk-window-present (pgtk-widget-pointer win)))))

    ;;----------------------------------------------------------------
    ;; The frame's position and its monitors
    ;;----------------------------------------------------------------
    ;;
    ;; `frame.c`'s `set_frame_offset_hook` is `pgtk_set_frame_offset`
    ;; (`gtk_window_move`), and `pgtkfns.c`'s monitor-attributes function
    ;; is GDK's monitor list. Both are called through `dynamic-func` the
    ;; way the pointer queries above are.
    (define gtk-frame-lib (dynamic-link "libgtk-3.so.0"))
    (define gtk-window-move
      (pointer->procedure void (dynamic-func "gtk_window_move" gtk-frame-lib)
                          (list '* int int)))

    (define-method (display-set-frame-position (d <pgtk-display>) x y)
      ;; `set-frame-position`'s hook: ask the window manager to put the
      ;; toplevel at (X, Y). A Wayland compositor may ignore it, exactly
      ;; as the C's `gtk_window_move` may be overruled; the numbers are
      ;; still stored, which is what `frame-position` answers.
      ;;--------------------------------------------------------------
      (let ((win (pgtk-window d)))
        (when win
          (gtk-window-move (pgtk-widget-pointer win) x y))
        #t))

    (define gdk-display-get-n-monitors
      (pgtk-pointer-fn "gdk_display_get_n_monitors" int (list '*)))
    (define gdk-display-get-monitor
      (pgtk-pointer-fn "gdk_display_get_monitor" '* (list '* int)))
    (define gdk-monitor-get-geometry
      (pgtk-pointer-fn "gdk_monitor_get_geometry" void (list '* '*)))
    (define gdk-monitor-get-workarea
      (pgtk-pointer-fn "gdk_monitor_get_workarea" void (list '* '*)))
    (define gdk-monitor-get-width-mm
      (pgtk-pointer-fn "gdk_monitor_get_width_mm" int (list '*)))
    (define gdk-monitor-get-height-mm
      (pgtk-pointer-fn "gdk_monitor_get_height_mm" int (list '*)))
    (define gdk-monitor-get-scale-factor
      (pgtk-pointer-fn "gdk_monitor_get_scale_factor" int (list '*)))
    (define gdk-monitor-get-model
      (pgtk-pointer-fn "gdk_monitor_get_model" '* (list '*)))

    (define (%gdk-monitor-rect getter monitor)
      ;; One `GdkRectangle` out-parameter: four `gint`s, written into a
      ;; 16-byte C struct and read back, as `gdk_monitor_get_geometry`
      ;; and `gdk_monitor_get_workarea` deliver them.
      ;;--------------------------------------------------------------
      (let ((rect (make-c-struct (list int int int int) (list 0 0 0 0))))
        (getter monitor rect)
        (parse-c-struct rect (list int int int int))))

    (define-method (display-monitor-attributes (d <pgtk-display>))
      ;; GNU Emacs's `pgtk-display-monitor-attributes-list`
      ;; (`pgtkfns.c:2417`): one alist per GDK monitor with its
      ;; `geometry`, `workarea`, `mm-size`, `scale-factor`, `name` and
      ;; `source` - what `display-monitor-attributes-list` (`frame.el`)
      ;; documents.
      ;;
      ;; **The coordinates are GDK's logical pixels, not multiplied by
      ;; the scale factor** as the C does: Emacs's frame pixels are
      ;; device pixels there, while this tree renders in logical
      ;; coordinates (the surface is `allocation x scale` and the
      ;; drawing context is scaled), so GDK's own coordinate space is
      ;; the one `frame-edges` and `frame-position` speak here.
      ;;--------------------------------------------------------------
      (let* ((area (pgtk-area d))
             (gdkwin (and area (widget:get-window area))))
        (if (not gdkwin)
            (next-method)
            (let* ((gdpy (pgtk-widget-pointer (window:get-display gdkwin)))
                   (n (gdk-display-get-n-monitors gdpy)))
              (let loop ((i 0) (acc '()))
                (if (>= i n)
                    (reverse acc)
                    (let* ((monitor (gdk-display-get-monitor gdpy i))
                           (model (gdk-monitor-get-model monitor))
                           (name (if (or (not model) (null-pointer? model))
                                     #f
                                     (pointer->string model))))
                      (loop (+ i 1)
                            (cons
                             (list
                              (cons 'geometry
                                    (%gdk-monitor-rect gdk-monitor-get-geometry
                                                       monitor))
                              (cons 'workarea
                                    (%gdk-monitor-rect gdk-monitor-get-workarea
                                                       monitor))
                              (cons 'mm-size
                                    (list (gdk-monitor-get-width-mm monitor)
                                          (gdk-monitor-get-height-mm monitor)))
                              (cons 'scale-factor
                                    (gdk-monitor-get-scale-factor monitor))
                              (cons 'name name)
                              (cons 'source "Gdk"))
                             acc)))))))))

    ;;----------------------------------------------------------------
    ;; The mouse pointer's shape
    ;;------------------------------------------------------------------
    ;; GNU Emacs's `define_frame_cursor` for pgtk (`pgtkterm.c:2853`):
    ;;
    ;;   if (!f->pointer_invisible
    ;;       && FRAME_X_OUTPUT (f)->current_cursor != cursor)
    ;;     gdk_window_set_cursor (gtk_widget_get_window (FRAME_GTK_WIDGET (f)),
    ;;                            cursor);
    ;;   FRAME_X_OUTPUT (f)->current_cursor = cursor;
    ;;
    ;; where `FRAME_GTK_WIDGET (f)` is the edit widget - here the drawing
    ;; area, which is the widget that draws the text, the mode line and
    ;; the tab line. The sixteen cursors are made per frame in
    ;; `pgtkfns.c:1573`; only the seven the area logic can choose are
    ;; made here.
    (define %pgtk-cursor-types
      '((text . xterm)
        (nontext . left-ptr)
        (hand . hand2)
        (hourglass . watch)
        (horizontal-drag . sb-h-double-arrow)
        (vertical-drag . sb-v-double-arrow)
        ;; `vertical_scroll_bar_cursor` (`pgtkterm.c:7245`), which is what
        ;; a `(pointer vdrag)` property asks for - the same glyph as a
        ;; vertical drag, under its own name.
        (scrollbar . sb-v-double-arrow)
        ;; `horizontal_scroll_bar_cursor` (`pgtkterm.c:7247`).
        (horizontal-scrollbar . sb-h-double-arrow)
        (modeline . xterm)))

    (define (pgtk-cursor d kind)
      ;; KIND's GdkCursor, made the first time it is asked for -
      ;; `INSTALL_CURSOR`'s `gdk_cursor_new_for_display`
      ;; (`pgtkfns.c:1573`), which Emacs runs when the widget exists.
      ;;--------------------------------------------------------------
      (or (assq-ref (pgtk-cursors d) kind)
          (let* ((type (assq-ref %pgtk-cursor-types kind))
                 (cursor (and type
                              (cursor:new-for-display
                               (or (pgtk-gdk-display d)
                                   (let ((g (display:get-default)))
                                     (set! (pgtk-gdk-display d) g)
                                     g))
                               (symbol->enum <GdkCursorType> type)))))
            (when cursor
              (set! (pgtk-cursors d)
                    (cons (cons kind cursor) (pgtk-cursors d))))
            cursor)))

    (define-method (display-draw-vertical-border (d <pgtk-display>)
                                                window x y0 y1)
      ;; `pgtk_draw_vertical_window_border` (`pgtkterm.c:3386`): "Draw a
      ;; vertical window border to the right of window W if W doesn't have
      ;; vertical scroll bars." One pixel wide, from Y0 to Y1, in the
      ;; `vertical-border` face's foreground - the C's
      ;; `cairo_rectangle (cr, x, y0, 1, y1 - y0)` and `cairo_fill`.
      ;;--------------------------------------------------------------
      (let ((cr (pgtk-cr d)))
        (when cr
          (apply cairo-set-source-rgb
                 cr (or (colour->rgb
                         (face-attribute 'vertical-border ':foreground
                                         (window-frame window)))
                        (colour->rgb
                         (face-attribute 'default ':foreground
                                         (window-frame window)))
                        (list 0.0 0.0 0.0)))
          (cairo-rectangle cr x y0 1 (max 1 (- y1 y0)))
          (cairo-fill cr))))

    (define-method (display-define-frame-cursor (d <pgtk-display>) frame cursor)
      (let ((area (pgtk-area d)))
        (when area
          (unless (eq? cursor (pgtk-current-cursor d))
            (let ((gdkwin (widget:get-window area)))
              (when gdkwin
                (let ((gdk-cursor (pgtk-cursor d cursor)))
                  (when gdk-cursor
                    (window:set-cursor gdkwin gdk-cursor))))))
          (set! (pgtk-current-cursor d) cursor))
        cursor))

    ;;----------------------------------------------------------------
    ;; Tooltips - `qttip_cb` and `xg_prepare_tooltip` (`gtkutil.c:837`)
    ;;----------------------------------------------------------------
    ;;
    ;; Emacs's plain Gtk build sets a *system* tooltip's text
    ;; (`gtk_widget_set_tooltip_text`, `gtkutil.c:997`) and lets Gtk draw
    ;; it. That is one call, but Gtk's default tooltip label wraps its
    ;; text, and a wrapped tooltip is sized by Gtk before the wrap is
    ;; measured - a multi-line help text then shows with its last line
    ;; cut off. Emacs met this long before: its non-PGTK Gtk path builds
    ;; its own label for exactly this reason -
    ;;
    ;;   "Change stupid Gtk+ default line wrapping."
    ;;   (gtk_label_set_line_wrap (GTK_LABEL (x->ttip_lbl), FALSE))
    ;;
    ;; - and hands it to the tooltip object with `gtk_tooltip_set_custom`
    ;; (`qttip_cb`, `:837`-`:882`; prepared in `xg_prepare_tooltip`,
    ;; `:890`). That is what this is: Gtk still owns the popup and its
    ;; placement - which is the only way a tooltip positions correctly on
    ;; Wayland, where a plain window cannot move itself - but the *text*
    ;; is our label, unwrapped and measured in full.
    ;;
    ;; **`gtk_widget_trigger_tooltip_query` is called after the text is
    ;; set**, which Emacs does not do. Gtk runs its own hover timer and
    ;; queries only while the pointer moves; Emacs decides at its 0.7s
    ;; delay, after the pointer has usually stopped, so without the
    ;; trigger the tooltip would wait for the next pixel of movement.

    (define (pgtk-cancel-tip-timer! d)
      (when (pgtk-tip-timer d)
        (cancel-timer (pgtk-tip-timer d))
        (set! (pgtk-tip-timer d) #f)))

    (define g-object-ref
      ;; `g_object_ref`, the same call Emacs makes on its tooltip label
      ;; (`qttip_cb`, `gtkutil.c:861`). **The label must outlive Gtk's
      ;; tooltip window.** Gtk parents the custom widget into that window
      ;; and drops its reference when the window goes; guile-gi's proxy
      ;; is not a strong reference of its own, so without this the label
      ;; is freed underneath the proxy and the next query raises
      ;; `gtk_label_set_text: assertion GTK_IS_LABEL (label) failed` -
      ;; measured, and it took the editor with it. guile-gi exposes no
      ;; ref, so the C call is made the way the Pango text already is.
      ;; One ref per display is never dropped, as Emacs never drops its
      ;; own.
      (pango-foreign-fn "libgobject-2.0.so.0" "g_object_ref" '* (list '*)))

    (define (pgtk-ensure-tip-label! d)
      ;; The label `qttip_cb` makes on the first tooltip: wrapping off
      ;; ("Change stupid Gtk+ default line wrapping"), left-aligned (Gtk
      ;; centres a multi-line label otherwise), pinned with a real
      ;; `g_object_ref`, and handed to Gtk's tooltip object with
      ;; `gtk_tooltip_set_custom` from the `query-tooltip` handler. Gtk
      ;; then sizes the popup from the label's preferred size, which is
      ;; why a multi-line help is not clipped.
      ;;
      ;; The handler is connected to the drawing area *and* the outer
      ;; window. Gtk emits `query-tooltip` on the widget under the
      ;; pointer, walking up the parent chain until one with
      ;; `has-tooltip` claims it: for text and the mode line that is the
      ;; area (the deepest widget), and for anything beside it - a
      ;; scroll bar in the overlay - the window.
      ;;--------------------------------------------------------------
      (or (pgtk-tip-label d)
          (let ((label (make <GtkLabel>)))
            (label:set-line-wrap label #f)
            (label:set-xalign label 0.0)
            (g-object-ref (pgtk-widget-pointer label))
            (set! (pgtk-tip-label d) label)
            (for-each
             (lambda (widget)
               (widget:set-has-tooltip widget #t)
               (connect widget (make <signal> #:name "query-tooltip")
                        (lambda (w x y keyboard-mode tooltip)
                          (label:set-text label (or (pgtk-tip-text d) ""))
                          (tooltip:set-custom tooltip label)
                          ;; #t: "the tooltip is ready, show it".
                          #t)))
             (filter (lambda (w) w)
                     (list (pgtk-area d) (pgtk-window d))))
            label)))

    (define-method (display-show-tip (d <pgtk-display>) frame string timeout)
      (let ((win (pgtk-window d)))
        (when win
          (pgtk-cancel-tip-timer! d)
          (pgtk-ensure-tip-label! d)
          (set! (pgtk-tip-text d) string)
          (widget:set-has-tooltip win #t)
          (when (pgtk-area d) (widget:set-has-tooltip (pgtk-area d) #t))
          (widget:trigger-tooltip-query win)
          (set! (pgtk-tip-active? d) #t)
          ;; "Let the tip disappear after timeout seconds."
          (set! (pgtk-tip-timer d)
                (run-at-time timeout #f
                             (lambda () (display-hide-tip d))))
          #t)))

    (define-method (display-hide-tip (d <pgtk-display>))
      (pgtk-cancel-tip-timer! d)
      (let ((win (pgtk-window d))
            (was-open? (pgtk-tip-active? d)))
        (when win
          (set! (pgtk-tip-text d) "")
          ;; No widget under the pointer claims a tooltip any more; a
          ;; query now is what makes Gtk take the open one down.
          (widget:set-has-tooltip win #f)
          (when (pgtk-area d) (widget:set-has-tooltip (pgtk-area d) #f))
          (widget:trigger-tooltip-query win))
        (set! (pgtk-tip-active? d) #f)
        was-open?))

    (define-method (column-width (d <pgtk-display>)) *cell-width*)
    (define-method (display-ring-bell (d <pgtk-display>))
      ;; GNU Emacs's `pgtk_ring_bell` (`pgtkterm.c:3933`): the toolkit's
      ;; own bell. `visible_bell`'s flash (`pgtk_flash`) is named in
      ;; DEPARTURES.md.
      ;;--------------------------------------------------------------
      (display:beep (display:get-default))
      #f)

    (define-method (line-height (d <pgtk-display>)) *cell-height*)

    ;;----------------------------------------------------------------
    ;; A face's font: the measurement interface
    ;;
    ;; GNU Emacs opens a font per realized face and reads a glyph's
    ;; advance, ascent and descent from it - `font_load_for_lface`
    ;; (`xfaces.c`) chooses it and `font->driver->text_extents` answers the
    ;; advance. Pango expresses the same request as family, weight, style,
    ;; stretch and an absolute size in device units; a *foundry* it cannot
    ;; express, so that attribute is ignored (the plan's stage 1 says so).
    ;;
    ;; **A description is built with the setters, not from a string.** A
    ;; family name may contain spaces, and Pango's description-string
    ;; parser cannot tell those from the style words that follow.
    ;;------------------------------------------------------------------

    (define *pango-weight-table*
      ;; Emacs's weight names as Pango's numeric weights. The two scales
      ;; differ (`normal' is 80 in Emacs's `font-weight-table', 400 in
      ;; Pango; `bold' 200 against 700), so the table is written out.
      '((thin . 100) (ultra-light . 200) (extra-light . 200)
        (light . 300) (semi-light . 300) (regular . 400) (normal . 400)
        (medium . 500) (semi-bold . 600) (bold . 700)
        (extra-bold . 800) (ultra-bold . 900) (black . 900)
        (heavy . 900)))

    (define *pango-style-table*
      ;; `PANGO_STYLE_NORMAL' is 0, `OBLIQUE' 1, `ITALIC' 2. Pango has no
      ;; reverse slants; `reverse-oblique'/`reverse-italic' map to the
      ;; forward ones, which is what a terminal does with them too.
      '((normal . 0) (oblique . 1) (italic . 2)
        (reverse-oblique . 1) (reverse-italic . 2)))

    (define *pango-stretch-table*
      ;; `PANGO_STRETCH_ULTRA_CONDENSED' is 0 ... `NORMAL' 4 ...
      ;; `ULTRA_EXPANDED' 8.
      '((ultra-condensed . 0) (extra-condensed . 1) (condensed . 2)
        (semi-condensed . 3) (normal . 4) (semi-expanded . 5)
        (expanded . 6) (extra-expanded . 7) (ultra-expanded . 8)))

    (define (%table-value table key default)
      (let ((entry (assq key table))) (if entry (cdr entry) default)))

    (define (%face-attr-value attrs attribute)
      ;; ATTRIBUTE's value in ATTRS, or #f when absent or nil. The
      ;; absent marker is a record, so `eq?' is Emacs's `UNSPECIFIEDP`.
      (let ((value (if attrs
                       (attribute-value attrs attribute)
                       *undefined-face-attribute*)))
        (if (or (eq? value *undefined-face-attribute*) (not value))
            #f
            value)))

    (define (%face-font-pixels attrs)
      ;; ATTRIBUTE `:height` as a pixel size: an integer is tenths of a
      ;; point (`POINT_TO_PIXEL`), a float is a scale of the frame's
      ;; absolute default, and no height at all is the frame's default -
      ;; `merge_face_heights`' three cases, with the frame's default as
      ;; the absolute a relative height resolves against.
      (let ((height (%face-attr-value attrs ':height)))
        (cond
         ((and (real? height) (inexact? height))
          (max 1 (inexact->exact (round (* height *font-pixel-size*)))))
         ((real? height)
          (max 1 (point->pixel
                  (/ height 10.0)
                  (pango-font-map-get-resolution (pango-font-map-default)))))
         (else *font-pixel-size*))))

    (define %face-font-key-cache-attrs (list 'none))
    (define %face-font-key-cache-value #f)

    (define (%compute-face-font-key attrs)
      (let ((family (%face-attr-value attrs ':family))
            (height (%face-attr-value attrs ':height))
            (weight (%face-attr-value attrs ':weight))
            (bold (%face-attr-value attrs ':bold))
            (slant (%face-attr-value attrs ':slant))
            (width (%face-attr-value attrs ':width)))
        (if (and (not family) (not height) (not weight) (not bold)
                 (not slant) (not width))
            #f
            (let* ((family (cond ((string? family) family)
                                 ((symbol? family) (symbol->string family))
                                 (else *font-family*)))
                   (weight (cond ((number? weight)
                                  (max 100 (min 900
                                                (inexact->exact
                                                 (round (+ 100 (* 4 weight)))))))
                                 ((and weight (not (eq? weight #t)))
                                  (%table-value *pango-weight-table* weight 400))
                                 (bold 700)
                                 (else 400)))
                   (style (%table-value *pango-style-table* slant 0))
                   (stretch (%table-value *pango-stretch-table* width 4)))
              (list family weight style stretch (%face-font-pixels attrs))))))

    (define (%face-font-key attrs)
      ;; ATTRS as the Pango request it names:
      ;; `(FAMILY WEIGHT STYLE STRETCH PIXELS)`, or #f when the face
      ;; names no font attribute at all.
      ;;
      ;; **#f is the frame's font**, and it is not the same thing as a
      ;; request that happens to equal the frame's today: a face that
      ;; says nothing about fonts must follow the frame when the frame's
      ;; font changes, and a cached request would pin it to the size it
      ;; was realized at. Emacs's realized face keeps a `struct font *`
      ;; and re-realizes when the frame's font changes; this is the
      ;; equivalent statement in the key.
      ;;
      ;; **Cached by the ATTRS object.** A row layout asks for the width
      ;; of every character in each face run; ATTRS is the same merged
      ;; plist object for the whole run, so the six attribute scans and
      ;; list allocation happen once per run rather than once per cell.
      ;;--------------------------------------------------------------
      (if (eq? attrs %face-font-key-cache-attrs)
          %face-font-key-cache-value
          (let ((key (%compute-face-font-key attrs)))
            (set! %face-font-key-cache-attrs attrs)
            (set! %face-font-key-cache-value key)
            key)))

    (define %frame-font-key-cache #f)

    (define (%frame-font-key)
      ;; The request `pgtk-realize-font!` opened the frame's font with.
      ;; Cached because `%face-text-width` asks for it on every glyph to
      ;; recognize the default face's identity token (0).
      (or %frame-font-key-cache
          (let ((key (list *font-family* 400 0 4 *font-pixel-size*)))
            (set! %frame-font-key-cache key)
            key)))

    (define *face-font-table* '())
    ;; ^ `((KEY . #(DESCRIPTION ASCENT DESCENT UNDERLINE-THICKNESS)) ...)`,
    ;; one entry per distinct font request. A redisplay asks for the same
    ;; faces on every row, and opening a font per row would be the most
    ;; expensive thing in a repaint.

    (define *face-font-context* #f)
    ;; ^ One Pango context for every per-face font: `pango_context_load_font`
    ;; needs one, and a context per face would be a GObject leak on a path
    ;; that runs once per distinct face.

    (define (%face-font-context)
      ;; `set!` answers the unspecified value, so it cannot stand in
      ;; value position - the first call would hand `load_font` nothing.
      (if *face-font-context*
          *face-font-context*
          (let ((context (pango-font-map-create-context
                          (pango-font-map-default))))
            (set! *face-font-context* context)
            context)))

    (define (%make-face-description key)
      (let ((description (pango-font-description-new)))
        (pango-font-description-set-family
         description (string->pointer (list-ref key 0)))
        (pango-font-description-set-weight description (list-ref key 1))
        (pango-font-description-set-style description (list-ref key 2))
        (pango-font-description-set-stretch description (list-ref key 3))
        (pango-font-description-set-absolute-size
         description (* (list-ref key 4) *pango-scale*))
        description))

    (define (%face-font-record key)
      (let ((found (assoc key *face-font-table*)))
        (if found
            (cdr found)
            (let* ((description (%make-face-description key))
                   (font (pango-context-load-font (%face-font-context)
                                                  description))
                   (metrics (pango-font-get-metrics font (make-pointer 0)))
                   (ascent (max 1 (pango-units->pixels
                                   (pango-font-metrics-get-ascent metrics))))
                   (descent (max 0 (pango-units->pixels
                                    (pango-font-metrics-get-descent metrics))))
                   (thickness
                    (max 1 (pango-units->pixels
                            (pango-font-metrics-get-underline-thickness
                             metrics))))
                   (record (vector description ascent descent thickness)))
              (pango-font-metrics-unref metrics)
              (gobject-unref font)
              (set! *face-font-table*
                    (cons (cons key record) *face-font-table*))
              record))))

    (define *face-text-width-cache* (make-hash-table))
    ;; ^ `(FONT-KEY . TEXT) -> WIDTH` for a face with its own font,
    ;; cleared when the frame's font changes. `TEXT` repeats constantly
    ;; across redisplays; measuring it in Pango every time would be the
    ;; per-character cost the plan's method note warns about.
    ;;
    ;; The frame's own font - the overwhelmingly common case, every
    ;; default-face glyph - has its own table keyed by TEXT alone. The
    ;; shared table's key would otherwise be a fresh `(TEXT . 'frame)`
    ;; pair and a pair hash on every glyph, which the profile showed as
    ;; a material share of `%face-text-width`'s self time.
    (define *frame-face-text-width-cache* (make-hash-table))

    (define *measure-layout* #f)
    ;; ^ One layout for measuring, separate from any display's drawing
    ;; layout: `face-text-width` must not leave its own font description
    ;; behind on a layout the next run would draw with.

    (define (%measure-layout)
      (if *measure-layout*
          *measure-layout*
          (let ((layout (pango-layout-new (%face-font-context))))
            (set! *measure-layout* layout)
            layout)))

    (define (%layout-width-pixels layout)
      (let ((width-ptr (make-c-struct (list int) (list 0)))
            (height-ptr (make-c-struct (list int) (list 0))))
        (pango-layout-get-size layout width-ptr height-ptr)
        (pango-units->pixels (car (parse-c-struct width-ptr (list int))))))

    (define (%face-text-width-measure key text)
      ;; KEY is the resolved font key, #f for the frame's font. Measure
      ;; TEXT in that font now (the cache missed).
      (let* ((layout (%measure-layout))
             (description
              (if key
                  (vector-ref (%face-font-record key) 0)
                  (begin
                    (unless *font-description* (pgtk-ensure-font!))
                    *font-description*))))
        (pango-layout-set-font-description layout description)
        (pango-layout-set-text layout
                               (string->pointer text "UTF-8") -1)
        (%layout-width-pixels layout)))

    (define (%face-text-width attrs text)
      (if (or (not (string? text)) (= 0 (string-length text)))
          0
          (let* ((request (if attrs (%face-font-key attrs) #f))
                 (key (if (and request (equal? request (%frame-font-key)))
                          #f
                          request)))
            (if (not key)
                (let ((found (hash-ref *frame-face-text-width-cache* text)))
                  (or found
                      (let ((width (%face-text-width-measure #f text)))
                        (hash-set! *frame-face-text-width-cache* text width)
                        width)))
                (let* ((cache-key (cons key text))
                       (found (hash-ref *face-text-width-cache* cache-key)))
                  (or found
                      (let ((width (%face-text-width-measure key text)))
                        (hash-set! *face-text-width-cache* cache-key width)
                        width)))))))

    (define (%reset-face-font-cache!)
      ;; The frame's font changed: every cached description was opened at
      ;; the old size (or against the old default, for a relative
      ;; `:height`), so both caches go. The measurement layout keeps no
      ;; state a caller can see - its description is set per measurement
      ;; - so it stays.
      (for-each (lambda (entry)
                  (pango-font-description-free (vector-ref (cdr entry) 0)))
                *face-font-table*)
      (set! *face-font-table* '())
      (set! %frame-font-key-cache #f)
      (set! %face-font-key-cache-attrs (list 'none))
      (set! %face-font-key-cache-value #f)
      (hash-clear! *face-text-width-cache*)
      (hash-clear! *frame-face-text-width-cache*))

    (define-method (face-metrics (d <pgtk-display>) face-attrs)
      ;; The ascent and descent of FACE-ATTRS in pixels - Emacs's
      ;; `struct face`'s font ascent and descent, which
      ;; `compute_line_metrics` accumulates into a row.
      ;;
      ;; A row with no glyphs of its own (`face-attrs` #f) is the frame's
      ;; default face, and so is a face that names no font of its own.
      ;; Anything else gets its own font.
      ;;--------------------------------------------------------------
      (let ((frame-metrics (cons (max 1 *font-ascent*)
                                 (max 0 (- *cell-height* *font-ascent*))))
            (request (and face-attrs (%face-font-key face-attrs))))
        (if (or (not request) (equal? request (%frame-font-key)))
            frame-metrics
            (let ((record (%face-font-record request)))
              (cons (vector-ref record 1) (vector-ref record 2))))))

    (define-method (smallest-font-height (d <pgtk-display>))
      ;; `FRAME_SMALLEST_FONT_HEIGHT`: the shortest font this display has
      ;; opened, kept down by every new one (`font.c:3013`). The glyph
      ;; matrix is sized by it, so a scaled-down buffer gets more rows
      ;; than the frame's own line count - which is how Emacs shows more
      ;; lines at a smaller font.
      ;;--------------------------------------------------------------
      (let loop ((rest *face-font-table*) (smallest *cell-height*))
        (if (null? rest)
            (max 1 smallest)
            (let* ((record (cdr (car rest)))
                   (height (max 1 (+ (vector-ref record 1)
                                     (vector-ref record 2)))))
              (loop (cdr rest) (min smallest height))))))

    (define-method (face-box (d <pgtk-display>) token)
      ;; The realized face's box fields, for the redisplay's metrics and
      ;; the glyph-string painter.
      ;;--------------------------------------------------------------
      (face-token-box token))

    (define-method (face-text-width (d <pgtk-display>) face-attrs text)
      ;; TEXT's advance in pixels in FACE-ATTRS - GNU Emacs's
      ;; `text_extents`. This is the per-face half of the row layout; the
      ;; renderer still counts cells until the plan's stage 4.
      ;;--------------------------------------------------------------
      (%face-text-width face-attrs text))

    (define (face-token-font-description token)
      ;; The `PangoFontDescription' TOKEN draws its glyphs in, or #f for
      ;; the frame's font - which is what a token with no font key, and
      ;; no token at all, mean. The frame's description is ensured here so
      ;; that the caller can hand this straight to `pgtk-show-text!'.
      ;;--------------------------------------------------------------
      (let ((key (face-token-font-key token)))
        (if (not key)
            (begin (unless *font-description* (pgtk-ensure-font!)) #f)
            (vector-ref (%face-font-record key) 0))))

    (define (face-token-font-ascent token)
      ;; TOKEN's font ascent in pixels: the top of its glyphs above the
      ;; baseline, `struct face`'s `font->ascent`. The frame's when the
      ;; token names no font.
      ;;--------------------------------------------------------------
      (let ((key (face-token-font-key token)))
        (if (not key)
            (max 1 *font-ascent*)
            (vector-ref (%face-font-record key) 1))))

    (define (face-token-font-descent token)
      ;; TOKEN's font descent in pixels: the baseline's distance to the
      ;; bottom of its glyphs, which is where the underline is placed
      ;; (`pgtk_draw_glyph_string` reads `font->descent`).
      ;;--------------------------------------------------------------
      (let ((key (face-token-font-key token)))
        (if (not key)
            (max 0 (- *cell-height* *font-ascent*))
            (vector-ref (%face-font-record key) 2))))

    (define (face-token-underline-thickness token)
      ;; TOKEN's font underline thickness in pixels.
      ;;--------------------------------------------------------------
      (let ((key (face-token-font-key token)))
        (if (not key)
            *font-underline-thickness*
            (vector-ref (%face-font-record key) 3))))

    (define-method (display-set-size! (d <pgtk-display>) width height)
      ;; Ask the window manager for WIDTH x HEIGHT pixels: GNU Emacs's
      ;; `set_window_size_hook' (`pgtk_set_window_size'), which
      ;; `adjust_frame_size' calls once it has decided the native size.
      ;; `window:resize' asks rather than insists - see
      ;; `pgtk-open-window' - so a compositor still gets the last word.
      ;;--------------------------------------------------------------
      (let ((win (pgtk-window d)))
        (when win (window:resize win width height))
        #t))

    (define-method (display-cell-size (d <pgtk-display>))
      ;; One cell in real pixels - `FRAME_COLUMN_WIDTH' and
      ;; `FRAME_LINE_HEIGHT', which `pgtk-ensure-font!' takes from the
      ;; font. The redisplay counts in cells (`column-width' is 1); this
      ;; is the size of one.
      ;;--------------------------------------------------------------
      (pgtk-cell-size))

    ;;----------------------------------------------------------------
    ;; The font families this display can draw with
    ;;------------------------------------------------------------------
    ;; GNU Emacs's `font-family-list` (`font.c:4442`) asks each font
    ;; driver of the frame for its families; Pango is this frame's
    ;; driver. **Through the FFI, not guile-gi**: `font-map:list-families`
    ;; exists but cannot marshal its out-array - measured, "unhandled
    ;; argument type 'pointer to CArray of type gpointer'" - so the C
    ;; call is made the way the Pango text already is.

    (define pango-font-map-list-families
      (pango-foreign-fn "libpango-1.0.so.0" "pango_font_map_list_families"
                        void (list '* '* '*)))
    (define pango-font-family-get-name
      (pango-foreign-fn "libpango-1.0.so.0" "pango_font_family_get_name"
                        '* (list '*)))
    (define %g-free-pointer
      (pointer->procedure void
                          (dynamic-func "g_free"
                                        (dynamic-link "libglib-2.0.so.0"))
                          (list '*)))

    (define-method (display-font-families (d <pgtk-display>))
      ;; The frame's families as a list of names, duplicates dropped -
      ;; the C's `Fmemq` test, keeping the first occurrence of each and
      ;; answering the list most-recently-seen first, as its `Fcons`
      ;; does.
      ;;--------------------------------------------------------------
      (let ((out-array (make-c-struct (list '*) (list %null-pointer)))
            (out-count (make-c-struct (list int) (list 0))))
        (pango-font-map-list-families (pango-font-map-default)
                                      out-array out-count)
        (let* ((array (car (parse-c-struct out-array (list '*))))
               (count (car (parse-c-struct out-count (list int)))))
          (if (or (= count 0) (null-pointer? array))
              '()
              (let ((ptrs (parse-c-struct array (make-list count '*))))
                (let loop ((rest ptrs) (acc '()))
                  (if (null? rest)
                      (begin (%g-free-pointer array) acc)
                      (let ((name
                             (pointer->string
                              (pango-font-family-get-name (car rest))
                              -1 "UTF-8")))
                        (loop (cdr rest)
                              (if (member name acc) acc (cons name acc)))))))))))

    (define-method (display-color-cells (d <pgtk-display>)) 16777216)

    (define-method (realize-face (d <pgtk-display>) face-attrs)
      (realize-face-token face-attrs))

    (define-method (ensure-surface! (d <pgtk-display>))
      ;; Make the drawing surface if it is not there. **This is
      ;; separate from `clear-frame-area!` because Emacs separates them**:
      ;; the surface is the frame's X window, made when the frame is
      ;; realized (`x_make_frame_visible` -> `x_wm_set_size_hint` and the
      ;; `x_create_bitmap` path), and `clear_frame_area` only fills it.
      ;; This tree used to make it inside `clear-frame-area!`, which was
      ;; harmless while every redisplay cleared - but a redisplay that
      ;; does not clear (a GUI frame with an unspoiled surface) then had
      ;; no surface to draw into at all.
      ;;--------------------------------------------------------------
      (pgtk-ensure-surface! d))

    (define-method (clear-frame-area! (d <pgtk-display>))
      ;; Fill the surface with the default face's background and start a
      ;; new frame: everything drawn from here overwrites it. The surface
      ;; is made here rather than at open, and remade after a resize,
      ;; because its size is the grid's.
      ;;
      ;; **The fill is the default face's background, and it used to be
      ;; hardcoded white.** Only the cells a glyph is written into are
      ;; painted by `write-glyphs!', so a themed `default' background -
      ;; `black', in a dark theme - left every cell with no glyph white,
      ;; and a theme changed the text and the mode line while the frame
      ;; stayed white: measured, `enable-theme' on this display left
      ;; `(face-attribute 'default ':background)' "black" and the screen
      ;; unchanged but for the mode line. Emacs's frame background is
      ;; the default face's (`x_fill_rectangle' over the frame with
      ;; `FRAME_BACKGROUND_PIXEL', which `realize_default_face' set from
      ;; the face).
      ;;--------------------------------------------------------------
      (pgtk-ensure-surface! d)
      (let ((cr (pgtk-cr d)))
        (when cr
          (apply cairo-set-source-rgb
                 cr
                 (or (colour->rgb (face-attribute 'default ':background))
                     (list 1.0 1.0 1.0)))
          (cairo-paint cr))))

    (define (pgtk-text-area-clip d window)
      ;; WINDOW's text area as `(X Y WIDTH HEIGHT)` in frame pixels, or
      ;; `#f` for a draw that is not a text row of a live window.
      ;;
      ;; GNU Emacs clips every glyph string to its window's box
      ;; (`get_glyph_string_clip_rects`): a row is as tall as the tallest
      ;; face's font, and `xdisp.c` lays out the row that crosses
      ;; `it.last_visible_y` rather than leaving it out - "the row is
      ;; built and clipped". This backend draws every row one cell high
      ;; today (per-face fonts are named in DEPARTURES), so the clip has
      ;; nothing to cut yet; it is the same guarantee as the horizontal
      ;; one, and becomes load-bearing the moment a row is taller than
      ;; its cell. A row's Y is already a frame pixel and the grid is
      ;; whole cells, so the area is `window-body-top` rows down to the
      ;; row above the mode line (`window_text_bottom_y`).
      ;;--------------------------------------------------------------
      (and window
           (window-live-p window)
           (list (window-box-left window)
                 (window-box-top window)
                 (window-box-width window)
                 (window-box-height window))))

    (define (with-pgtk-clip d clip thunk)
      ;; Run THUNK with cairo limited to CLIP, an `(X Y WIDTH HEIGHT)`
      ;; rectangle, when there is one.
      ;;--------------------------------------------------------------
      (let ((cr (pgtk-cr d)))
        (if (and cr clip)
            (begin
              (cairo-save cr)
              (apply cairo-rectangle cr clip)
              (cairo-clip cr)
              (thunk)
              (cairo-restore cr))
            (thunk))))

    (define-method (fill-frame-remainder! (d <pgtk-display>) frame . args)
      ;; The part of the allocation outside the frame's whole cells,
      ;; painted the frame's background. See the generic's note: Emacs
      ;; has no such band, and this renderer's cell grid can leave one.
      ;;
      ;; **Only the part no window reaches is filled.** COVERED-BOTTOM
      ;; and COVERED-RIGHT are the furthest pixel edges the frame's
      ;; windows reach; the minibuffer window's bottom is the
      ;; allocation's, so the bottom band is its last row's and filling
      ;; it would erase the bottom half of its line every time the row
      ;; diff then skips that row.
      ;;--------------------------------------------------------------
      (let* ((covered-bottom (if (pair? args) (car args) 0))
             (covered-right (if (and (pair? args) (pair? (cdr args)))
                                (cadr args)
                                0))
             (cr (pgtk-cr d)))
        (when cr
          (let* ((alloc (pgtk-allocated-pixels d))
                 (aw (car alloc))
                 (ah (cdr alloc))
                 (cell (pgtk-cell-size))
                 (width (* (frame-width frame) (car cell)))
                 (height (* (frame-height frame) (cdr cell)))
                 (right (max width covered-right))
                 (bottom (max height covered-bottom))
                 (colour (or (frame-background-colour frame)
                             (list 1.0 1.0 1.0))))
            (apply cairo-set-source-rgb cr colour)
            (when (> aw right)
              (cairo-rectangle cr right 0 (- aw right) ah)
              (cairo-fill cr))
            (when (> ah bottom)
              (cairo-rectangle cr 0 bottom (min width aw) (- ah bottom))
              (cairo-fill cr))))))

    (define-method (draw-fringe! (d <pgtk-display>) window row params)
      ;; One fringe bitmap of a text row: `fringe.c`'s
      ;; `draw_fringe_bitmap_1' and `pgtk_draw_fringe_bitmap'. The
      ;; gutter rectangle is repainted in the fringe face's background
      ;; and the bitmap's set pixels are drawn one device pixel each.
      ;; The bitmap's own width and height are its own - a user bitmap
      ;; may be 16 wide or 72 tall - and a periodic bitmap starts at
      ;; ROW-OFFSET into its source rows.
      ;;--------------------------------------------------------------
      (let ((cr (pgtk-cr d))
            (x (fringe-draw-x params))
            (y (fringe-draw-y params))
            (wd (fringe-draw-wd params))
            (h (fringe-draw-h params))
            (bits (fringe-draw-bits params))
            (bw (fringe-draw-bitmap-width params))
            (dh (fringe-draw-row-offset params))
            (cx (fringe-draw-clear-x params))
            (cy (fringe-draw-clear-y params))
            (cw (fringe-draw-clear-w params))
            (ch (fringe-draw-clear-h params))
            (token (fringe-draw-token params))
            (overlay (fringe-draw-overlay? params)))
        (when cr
          (with-pgtk-clip
           d #f
           (lambda ()
             (when (and (>= cx 0) (not overlay) (> cw 0) (> ch 0))
               (apply cairo-set-source-rgb
                      cr (or (face-token-background token)
                             (list 1.0 1.0 1.0)))
               (cairo-rectangle cr cx cy cw ch)
               (cairo-fill cr))
             (when (and bits (> wd 0) (> h 0))
               (apply cairo-set-source-rgb
                      cr (or (face-token-foreground token)
                             (list 0.0 0.0 0.0)))
               (let ((rows (vector-length bits))
                     (cols (min wd bw)))
                 (let row-loop ((r 0))
                   (when (and (< r h) (< (+ dh r) rows))
                     (let ((byte (vector-ref bits (+ dh r))))
                       (let col-loop ((b 0))
                         (when (< b cols)
                           (when (not (zero? (logand byte (ash 1 (- 7 b)))))
                             (cairo-rectangle cr (+ x b) (+ y r) 1 1)
                             (cairo-fill cr))
                           (col-loop (+ b 1)))))
                     (row-loop (+ r 1)))))))))))

    (define-method (clear-end-of-line! (d <pgtk-display>) window row area x
                                       width token)
      ;; Blank the cells [X, X+WIDTH) of row Y. A GUI fill already covers
      ;; the rectangle a run is drawn in, so this is what a *shorter* row
      ;; needs: the cells past its text still hold the previous frame's
      ;; glyphs. Same call as `write-glyphs!` makes for a run, without
      ;; any text - GNU Emacs's `gui_clear_end_of_line`
      ;; (`xdisp.c:34644`) fills from X to the window's right edge.
      ;;--------------------------------------------------------------
      (let* ((cr (pgtk-cr d))
             (y (glyph-row-y row))
             (unit *cell-width*)
             ;; **Clip to the window's body rectangle**, as
             ;; `write-glyphs!` does: the C's `gui_clear_end_of_line`
             ;; fills to the window's right edge and not past it. A
             ;; frame-matrix row has no window and is clipped to the
             ;; frame. X and WIDTH are in display units (pixels).
             ;; **A frame-matrix row is clipped to the frame's last
             ;; *pixel*, not to its last whole cell**: the last cell of a
             ;; row is stretched over the remainder (`fill_stretch_glyph`),
             ;; and a row wider than the grid - a window whose column
             ;; count rounds up, or a font change that moved the columns
             ;; without the pixels - has to be cut at the frame's edge.
             (right (if window
                        (cond
                         ((eq? area 'text)
                          (+ (window-box-left window)
                             (window-box-width window)))
                         ((eq? area 'left-margin)
                          (window-box-left window))
                         ((eq? area 'right-margin)
                          (+ (window-box-left window)
                             (window-box-width window)
                             (* unit (%window-right-margin-cols window))))
                         (else
                          (+ (window-box-left window)
                             (window-box-width window))))
                        (car (pgtk-allocated-pixels d))))
             (width (min width (- right x))))
        (when (and cr (> width 0))
          (with-pgtk-clip
           d
           (and (eq? area 'text) (pgtk-text-area-clip d window))
           (lambda ()
             (apply cairo-set-source-rgb
                    cr (or (face-token-background token)
                           (colour->rgb (face-attribute 'default ':background))
                           (list 1.0 1.0 1.0)))
             (let* ((grid (car (pgtk-cells d)))
                    (alloc (car (pgtk-allocated-pixels d)))
                    ;; The leftover pixels of the last cell take the row's
                    ;; face, as `fill_stretch_glyph` gives them to the last
                    ;; glyph - the same rule as `%pgtk-write-run`.
                    (rest (if (>= (+ x width) (* grid unit))
                              (- alloc (* unit grid))
                              0)))
               (cairo-rectangle cr x y
                                (+ width (max rest 0))
                                (max 1 (glyph-row-height row)))
               (cairo-fill cr)))))))

    (define-method (update-window-begin! (d <pgtk-display>)) #t)
    (define-method (update-window-end! (d <pgtk-display>)) #t)

    (define-method (scroll-window-bits! (d <pgtk-display>)
                                        x from-y to-y width height)
      ;; GNU Emacs's `pgtk_scroll_run` (`pgtkterm.c:3138`) and
      ;; `pgtk_copy_bits` (`:3103`), the toolkit half of
      ;; `scroll_run_hook`: copy a band of the surface through a
      ;; temporary similar surface so overlapping source and destination
      ;; are safe, then paint the destination with CAIRO_OPERATOR_SOURCE.
      ;; Coordinates are frame-relative logical pixels; the surface and
      ;; its context are device-scaled, so the copy cancels the scale and
      ;; works in device pixels, as `pgtk-present!` does.
      ;;--------------------------------------------------------------
      (let* ((surface (pgtk-surface d))
             (scale (max 1 (pgtk-scale d)))
             (sx (inexact->exact (round (* x scale))))
             (sfy (inexact->exact (round (* from-y scale))))
             (sty (inexact->exact (round (* to-y scale))))
             (sw (max 1 (inexact->exact (round (* width scale)))))
             (sh (max 1 (inexact->exact (round (* height scale))))))
        (and surface (> height 0) (> width 0)
             (let ((tmp (cairo-image-surface-create 'argb32 sw sh)))
               (let ((tcr (cairo-create tmp)))
                 (cairo-set-source-surface tcr surface (- sx) (- sfy))
                 (cairo-rectangle tcr 0 0 sw sh)
                 (cairo-clip tcr)
                 (cairo-paint tcr)
                 (cairo-destroy tcr))
               (let ((cr (pgtk-cr d)))
                 (cairo-save cr)
                 (cairo-scale cr (/ 1.0 scale) (/ 1.0 scale))
                 (cairo-set-source-surface cr tmp sx sty)
                 (cairo-set-operator cr 'source)
                 (cairo-rectangle cr sx sty sw sh)
                 (cairo-clip cr)
                 (cairo-paint cr)
                 (cairo-restore cr))
               (cairo-surface-destroy tmp)
               #t))))

    (define (text-cells text)
      ;; How many cells TEXT occupies in this editor's model: the sum of
      ;; its characters' widths.
      ;;
      ;; `char-display-width' and not `string-length', which is the whole
      ;; reason a run cannot simply be handed to cairo: a CJK ideograph is
      ;; one character and two cells, so a run drawn as one string - or a
      ;; background rectangle measured by its length - is one cell short
      ;; for each of them.
      ;;--------------------------------------------------------------
      (let loop ((i 0) (col 0))
        (if (>= i (string-length text))
            col
            (loop (+ i 1)
                  (+ col (char-display-width (string-ref text i) col))))))

    (define (%pgtk-write-run d glyphs y x token ascent height)
      ;; One run: the cells [X, X+width) of the row at pixel Y, all in
      ;; TOKEN's face. The body of the old `write-glyphs!`, which is now
      ;; `write-glyphs!`'s per-run step below - `fill_glyph_string`'s
      ;; split is the caller's.
      ;;
      ;; ASCENT and HEIGHT are the *row's*, from `compute_line_metrics`:
      ;; every run of a row sits on the row's baseline (its top plus the
      ;; row's ascent), whatever the run's own font is, and its
      ;; background fills the row's height.
      ;;--------------------------------------------------------------
      ;; Draw TEXT at cell (X, Y), a *cluster* at a time.
      ;;
      ;; The surface is ours, so the cell grid is exact and there is no
      ;; clipping to leave to anyone else - but the grid is made of cells
      ;; and a string is made of characters, and the two stop agreeing at
      ;; the first wide character. So each cluster is placed at its own
      ;; cell column, and the column advances by the character's width
      ;; rather than by one. This is what the terminal does for us: it
      ;; advances by the width it knows the character has.
      ;;
      ;; A cluster is a character plus the zero-width characters after it
      ;; - a letter and its combining accent - which are drawn together so
      ;; that the accent lands on the letter and not on an empty cell.
      ;;
      ;; **A written cell shows only what was written.** That is what a
      ;; terminal does - a cell holds one character and one set of
      ;; attributes, so writing replaces what was there - and every caller
      ;; of this assumes it. Painting instead of replacing is what made
      ;; the continuation glyph land *on top of* the last character of a
      ;; long line, which reads as a mangled letter rather than as the
      ;; marker; and the same would be true of anything else drawn over
      ;; text. So the run's cells are filled first, with the face's own
      ;; background or with the display's when the face names none.
      ;;--------------------------------------------------------------
      ;; Pango takes a string, as GNU Emacs's pgtk back end hands it one
      ;; built from a `struct glyph_string' - so the join is here, at the
      ;; boundary, and a run is one face.
      (let* ((cr (pgtk-cr d))
             ;; GLYPHS is `((STRING . WIDTH) ...)` in display units -
             ;; each glyph's advance in its face's font, as Emacs's
             ;; `glyph->pixel_width` is on a window system.
             (run-width (let loop ((ps glyphs) (w 0))
                          (if (null? ps) w
                              (loop (cdr ps) (+ w (cdar ps))))))
             (foreground (face-token-foreground token))
            (background (face-token-background token))
            ;; The run's own font: a description, or #f for the
            ;; frame's. The baseline is the row's, the underline's place
            ;; and thickness are the *font's* - `pgtk_draw_glyph_string`
            ;; reads `font->descent` and `font->underline_thickness`.
            (description (face-token-font-description token))
            (descent (face-token-font-descent token))
            (baseline (+ y ascent)))
        (when cr
          ;; The run's cells first: the face's own background, so that a
          ;; face which paints cells rather than glyphs - the mode line,
          ;; the region - is drawn, or the frame's, which is what the
          ;; frame was cleared to and so what a default cell shows.
          ;; **Y is already a pixel offset**, from the redisplay's own
          ;; row walk; only X is still a cell, because the horizontal
          ;; pitch is one per frame.
          ;; A run with no background of its own shows the *frame's* -
          ;; which is the default face's, `clear-frame-area!'s fill. The
          ;; hardcoded white this used to fall back to would punch white
          ;; holes in a themed frame wherever the face named no colour.
          (apply cairo-set-source-rgb
                 cr (or background
                        (colour->rgb (face-attribute 'default ':background))
                        (list 1.0 1.0 1.0)))
          (cairo-rectangle cr x y run-width height)
          (cairo-fill cr)
          ;; **The last cell of a row is stretched to the frame's pixel
          ;; edge**, which is what GNU Emacs does with the final glyph of
          ;; a row (`produce_stretch_glyph`/`fill_stretch_glyph`: the
          ;; row's last glyph takes the leftover pixels so the mode line,
          ;; the tab bar and the tab line reach the frame edge). The grid
          ;; is `floor (pixels / cell width)` cells, so without this a
          ;; strip narrower than one cell at the right keeps the frame's
          ;; background - visible wherever the row's face has its own.
          (let* ((grid (car (pgtk-cells d)))
                 (alloc (car (pgtk-allocated-pixels d)))
                 (rest (- alloc (* *cell-width* grid))))
            (when (and (> rest 0)
                       (= (+ x run-width) (* *cell-width* grid)))
              (cairo-rectangle cr (+ x run-width)
                               y rest height)
              (cairo-fill cr)))
          ;; An unspecified foreground is the *frame's* - the default
          ;; face's foreground, which is `FRAME_FOREGROUND_PIXEL` after
          ;; `realize_named_face` merged it in (`xfaces.c:6590`). Black
          ;; is right only for the frame that a dark theme replaces.
          (apply cairo-set-source-rgb
                 cr (or foreground
                        (colour->rgb (face-attribute 'default ':foreground))
                        (list 0.0 0.0 0.0)))
          ;; **One Pango layout per run when the advances agree.** The run
          ;; is already one face and the glyphs are adjacent; joining them
          ;; and measuring the shaped result against RUN-WIDTH keeps the
          ;; cell grid exact (proportional/kerning text falls back to the
          ;; per-glyph loop below). This is what made scrolling in a large
          ;; buffer spend its drawing time in one pango-layout call per
          ;; character.
          (let ((joined (apply string-append (map car glyphs))))
            (unless (and (> (string-length joined) 1)
                         (pgtk-show-text-run! d joined x baseline
                                              description run-width))
              (let loop ((ps glyphs) (px x))
                (when (pair? ps)
                  (pgtk-show-text! d (caar ps) px baseline description)
                  (loop (cdr ps) (+ px (cdar ps)))))))
          ;; **The underline**, drawn by the same helper the filled
          ;; cursor uses for the glyph under it.
          (%pgtk-draw-underline cr x y run-width ascent height descent
                                token foreground)
          (%pgtk-draw-overline cr x y run-width token foreground)
          (%pgtk-draw-strike-through cr x y run-width height baseline
                                     token foreground))))

    (define (%pgtk-draw-underline cr x y width ascent height descent token
                                  foreground . rest)
      ;; The face's underline over the run at (X, Y), WIDTH wide and
      ;; HEIGHT tall, whose text sits on Y + ASCENT in a font with
      ;; DESCENT. GNU Emacs's `pgtk_draw_glyph_string`
      ;; (`pgtkterm.c:2662'): a line at `(font->descent + 1) / 2` below
      ;; the baseline - rounded down, and at least
      ;; `underline_minimum_offset` (1) - one pixel thick, or
      ;; `font->underline_thickness` pixels when
      ;; `underline-line-scaling-flag` says to scale it, clamped to the
      ;; row by the C's two sanity checks. The descent is the *run's
      ;; font's*, so a scaled face underlines where its own glyphs end,
      ;; not where the frame's do.
      ;;
      ;; The ink is the face's `:underline` when that is a *colour* (a
      ;; theme's `:underline "#3f8f8a"`) and FOREGROUND when it is `t` -
      ;; the C's `underline_defaulted_p`/`underline_color`. Not carried:
      ;; the second line of a double underline, the wave, the
      ;; `(:style wave ...)` plist spelling, and
      ;; `x-use-underline-position-properties`' font-provided position.
      ;; **That last one cannot be Pango's metric**: Emacs's pgtk build
      ;; takes `font->underline_position` from FreeType
      ;; (`ftcrfont.c:289`), where it is the face's own, and Pango's
      ;; `pango_font_metrics_get_underline_position` answers 0 or -1 for
      ;; the fonts here - 0 would put the rule at the baseline, higher
      ;; than Emacs draws it. See DEPARTURES.md.
      ;;--------------------------------------------------------------
      (when (face-token-part token 3)
        (let* ((baseline (if (pair? rest) (car rest) (+ y ascent)))
               (raw-descent (max 0 descent))
               (position (max 1 (quotient (+ raw-descent 1) 2)))
               (position (if (<= (+ y height) (+ baseline position))
                             (max 0 (- (+ y height) 1 baseline))
                             position))
               (underline-thickness
                (if underline-line-scaling-flag
                    (face-token-underline-thickness token)
                    1))
               (thickness (if (< (+ y height)
                                (+ baseline position underline-thickness))
                              (- (+ y height) (+ baseline position))
                              underline-thickness)))
          (when (> thickness 0)
            (apply cairo-set-source-rgb
                   cr (or (and (string? (face-token-part token 3))
                               (colour->rgb (face-token-part token 3)))
                          foreground
                          (colour->rgb
                           (face-attribute 'default ':foreground))
                          (list 0.0 0.0 0.0)))
            (cairo-rectangle cr x (+ baseline position) width thickness)
            (cairo-fill cr)))))

    (define (%pgtk-draw-overline cr x y width token foreground)
      ;; GNU Emacs's `pgtk_draw_glyph_string` overline arm
      ;; (`pgtkterm.c:2755`): a one-pixel line at the string's top. The
      ;; `overline_line_scaling_flag` thickness is not carried; the
      ;; `overline-margin` extra ascent is applied in `produce_glyphs`.
      ;;--------------------------------------------------------------
      (let ((v (face-token-overline token)))
        (when v
          (apply cairo-set-source-rgb
                 cr (or (and (string? v) (colour->rgb v))
                        foreground
                        (colour->rgb
                         (face-attribute 'default ':foreground))
                        (list 0.0 0.0 0.0)))
          (cairo-rectangle cr x y width 1)
          (cairo-fill cr))))

    (define (%pgtk-draw-strike-through cr x y width height ybase token
                                       foreground . metrics)
      ;; GNU Emacs's strike-through arm (`pgtkterm.c:2769`): a
      ;; one-pixel line centred in the first glyph's ascent+descent.
      ;; METRICS, when given, are that glyph's ascent and descent; the
      ;; row's (ybase - y, height - ascent) are the fallback for a
      ;; synthesized fragment row.
      ;;--------------------------------------------------------------
      (let ((v (face-token-strike-through token)))
        (when v
          (let* ((ga (if (pair? metrics)
                         (car metrics)
                         (max 0 (- ybase y))))
                 (gd (if (and (pair? metrics) (pair? (cdr metrics)))
                         (cadr metrics)
                         (max 0 (- height ga))))
                 (glyph-y (- ybase ga))
                 (glyph-height (+ ga gd))
                 (dy (quotient (max 0 (- glyph-height 1)) 2)))
            (apply cairo-set-source-rgb
                   cr (or (and (string? v) (colour->rgb v))
                          foreground
                          (colour->rgb
                           (face-attribute 'default ':foreground))
                          (list 0.0 0.0 0.0)))
            (cairo-rectangle cr x (+ glyph-y dy) width 1)
            (cairo-fill cr)))))

    (define-method (write-glyphs! (d <pgtk-display>) window row area x
                                  glyphs len . rest)
      ;; Draw LEN glyphs of ROW, from cell column X - GNU Emacs's
      ;; `write_glyphs` (`dispextern.h`), whose `fill_glyph_string`
      ;; (`xdisp.c:31157`) does the same split this does:
      ;;
      ;;   while (glyph < last
      ;;          && glyph->type == CHAR_GLYPH
      ;;          && glyph->voffset == voffset
      ;;          && glyph->face_id == face_id ...)
      ;;
      ;; - a run is a maximal stretch of one face, and each run is drawn
      ;; once. **The split is here and not in the redisplay** because that
      ;; is where Emacs has it: a backend that can draw a mixed-face row
      ;; in one go (or must) is free to, and nothing above the interface
      ;; has an opinion.
      ;;
      ;; **The row carries the position.** `row->y` is the pixel y, which
      ;; is `it->current_y` after `display_line` laid the row out - a
      ;; pixel offset and not a screen row, since rows differ in height
      ;; once a buffer is scaled.
      ;;--------------------------------------------------------------
      (let* ((start (if (pair? rest) (car rest) 0))
             (end-all (+ start len))
             (y (glyph-row-y row))
             (row-ascent (glyph-row-ascent row))
             (row-height (glyph-row-height row))
             ;; A *fragment* row - a mode-line segment, an overlay string,
             ;; a special glyph - is synthesized rather than laid out, and
             ;; `write-run!` gives it the frame's metrics. One that still
             ;; arrives without any falls back here: a run cannot be
             ;; placed without a baseline.
             (frame-metrics (and (< row-height 2) (face-metrics d #f)))
             (ascent (if frame-metrics (car frame-metrics) row-ascent))
             (height (if frame-metrics
                         (+ (car frame-metrics) (cdr frame-metrics))
                         row-height))
             (x0 (+ x (if (eq? area 'text) 0 0)))
            ;; **The window's body rectangle is the clip**, which is the
            ;; C's own guarantee: `build_frame_matrix` never lets a row
            ;; exceed `FRAME_COLS`, and each window's glyph matrix is its
            ;; own box, so `fill_glyph_string` cannot paint into the
            ;; window beside it. This renderer builds rows directly and
            ;; has handed over a row wider than the window - a long line
            ;; whose slice was not cut to the window, or a `display`
            ;; string wider than the cells left on the row - and a width
            ;; system has nothing to stop the cairo run at the window's
            ;; edge. Measured on the user's report: a region on a long
            ;; truncated line kept painting across the window border.
            ;;
            ;; **WINDOW may be #f**: `update-window!` writes a *frame
            ;; matrix* row (the continuation marker at the frame's last
            ;; column) with no window, and that row is clipped to the
            ;; frame instead.
            ;; **X and the glyph widths are in display units now** -
            ;; pixels here, as Emacs's glyph `pixel_width` is on a window
            ;; system, and cells on a terminal. The window's rectangle is
            ;; in cells, so it is multiplied out.
            (unit *cell-width*)
            ;; the frame's last *pixel*, as `write-glyphs!` explains -
            ;; the remainder of its last cell belongs to the row
            (right (if window
                       (cond
                        ((eq? area 'text)
                         (+ (window-box-left window)
                            (window-box-width window)))
                        ((eq? area 'left-margin)
                         (window-box-left window))
                        ((eq? area 'right-margin)
                         (+ (window-box-left window)
                            (window-box-width window)
                            (* unit (%window-right-margin-cols window))))
                        (else
                         (* unit (+ (window-left window)
                                    (window-width window)))))
                       (car (pgtk-allocated-pixels d))))
            (clip (and (eq? area 'text) (pgtk-text-area-clip d window))))
        (with-pgtk-clip
         d clip
         (lambda ()
        (if (= len 0)
            (clear-end-of-line! d window row area (quotient x unit) 0 0)
            (let loop ((i start) (col x0))
              (when (and (< i end-all) (< col right))
                (let* ((g (vector-ref glyphs i))
                       (token (glyph-face-id g))
                       (end (let scan ((j (+ i 1)))
                              (if (and (< j end-all)
                                       (eqv? (glyph-face-id
                                              (vector-ref glyphs j))
                                             token))
                                  (scan (+ j 1))
                                  j)))
                       (room (- right col))
                       (parts (let build ((j i) (acc '()) (n 0))
                                (if (or (>= j end) (>= n room))
                                    (reverse acc)
                                    (let* ((gj (vector-ref glyphs j))
                                           (s (glyph-char->string (%glyph-char gj)))
                                           (w (glyph-pixel-width gj)))
                                      ;; a zero-width glyph - a combining
                                      ;; mark - joins the previous
                                      ;; cluster, so the accent is drawn
                                      ;; on its letter
                                      (if (and (= w 0) (pair? acc))
                                          (build (+ j 1)
                                                 (cons (cons (string-append
                                                              (caar acc) s)
                                                             (cdar acc))
                                                       (cdr acc))
                                                 n)
                                          (build (+ j 1)
                                                 (cons (cons s w) acc)
                                                 (+ n w)))))))
                       (cells (let sum ((j i) (n 0))
                                (if (or (>= j end) (>= n room))
                                    n
                                    (sum (+ j 1)
                                         (+ n (glyph-pixel-width
                                               (vector-ref glyphs j)))))))
                       (full (let sum ((j i) (n 0))
                               (if (>= j end)
                                   n
                                   (sum (+ j 1)
                                        (+ n (glyph-pixel-width
                                              (vector-ref glyphs j))))))))
                  (when (> cells 0)
                    (%pgtk-write-run d parts y col token ascent height))
                  ;; A run cut by the clip ends the window's row: what
                  ;; follows it is outside this window and must not be
                  ;; drawn there.
                  (if (and (> cells 0) (= cells full))
                      (loop end (+ col cells))
                      #t)))))))))

    (define-method (draw-glyph-string (d <pgtk-display>) s)
      ;; GNU Emacs's Gtk glyph-string painter (`pgtk_draw_glyph_string`,
      ;; `pgtkterm.c:2549`), reached from `draw_glyphs` through
      ;; `FRAME_RIF (f)->draw_glyph_string`.
      ;;
      ;; The string is one face and one run: `draw_glyphs` has already
      ;; split it, so this is the C's background, box, text, underline,
      ;; overline and strike-through sequence rather than the row
      ;; run-splitter (`write-glyphs!`) the first pass adapted. A stretch
      ;; glyph fills its background and draws no text, as
      ;; `pgtk_draw_stretch_glyph_string` does.
      ;;
      ;; Not carried here (named in DEPARTURES.md): cursor/mouse-face
      ;; foreground/background selection, stipple/alpha-background,
      ;; overhangs, images and compositions.
      ;;--------------------------------------------------------------
      (let* ((cr (pgtk-cr d))
             (row (glyph-string-row s))
             (window (glyph-string-w s))
             (area-num (glyph-string-area s))
             (area (cond ((= area-num glyph-area-left-margin) 'left-margin)
                         ((= area-num glyph-area-right-margin) 'right-margin)
                         (else 'text)))
             (x (glyph-string-x s))
             (y (glyph-string-y s))
             (ybase (glyph-string-ybase s))
             (width (glyph-string-width s))
             (bg-width (glyph-string-background-width s))
             (height (glyph-string-height s))
             (token (glyph-string-face s))
             (foreground (face-token-foreground token))
             (background (face-token-background token))
             (description (face-token-font-description token))
             (descent (face-token-font-descent token))
             (box (face-token-box token))
             (box-vwidth (if box (cadr box) 0))
             (range (glyph-string-glyph-range s))
             (first (car range))
             (vec (vector-ref (glyph-row-glyphs-areas row) area-num))
             (g0 (and (integer? first)
                      (>= first 0)
                      (< first (vector-length vec))
                      (vector-ref vec first)))
             (type (and g0 (glyph-type g0)))
             (nchars (glyph-string-nchars s))
             (last-index (if (and (integer? first) (> nchars 0))
                             (+ first (max 0 (- nchars 1)))
                             first))
             (last-glyph (if (and (integer? last-index)
                                  (>= last-index 0)
                                  (< last-index (vector-length vec)))
                             (vector-ref vec last-index)
                             g0))
             (hl (glyph-string-hl s))
             (prev (glyph-string-prev s))
             (next (glyph-string-next s))
             (left-p (or (and g0 (glyph-left-box-line? g0))
                         (and (= hl draw-mouse-face)
                              (or (not prev)
                                  (not (= (glyph-string-hl prev) hl))))))
             (right-p (or (and last-glyph
                               (glyph-right-box-line? last-glyph))
                          (and (= hl draw-mouse-face)
                               (or (not next)
                                   (not (= (glyph-string-hl next) hl))))))
             (unit *cell-width*)
             (right (if window
                        (cond
                         ((eq? area 'text)
                          (+ (window-box-left window)
                             (window-box-width window)))
                         ((eq? area 'left-margin)
                          (window-box-left window))
                         ((eq? area 'right-margin)
                          (+ (window-box-left window)
                             (window-box-width window)
                             (* unit (%window-right-margin-cols window))))
                         (else
                          (* unit (+ (window-left window)
                                     (window-width window)))))
                        (car (pgtk-allocated-pixels d))))
             (clip (and (eq? area 'text)
                        (pgtk-text-area-clip d window))))
        (when cr
          (with-pgtk-clip
           d clip
           (lambda ()
             ;; The cells this run owns: the face's background, or the
             ;; frame's, up to `background-width` and the window's edge.
             (let* ((fill-w (min (max 0 bg-width) (max 0 (- right x)))))
               (when (> fill-w 0)
                 (apply cairo-set-source-rgb
                        cr (or background
                               (colour->rgb
                                (face-attribute 'default ':background))
                               (list 1.0 1.0 1.0)))
                 (cairo-rectangle cr x y fill-w height)
                 (cairo-fill cr)
                 ;; The last grid cell's sub-cell remainder belongs to
                 ;; the row whose face reaches the frame's edge; the
                 ;; same host adaptation `%pgtk-write-run` makes.
                 (let* ((grid (car (pgtk-cells d)))
                        (alloc (car (pgtk-allocated-pixels d)))
                        (rest-px (- alloc (* *cell-width* grid))))
                   (when (and (> rest-px 0)
                              (= (+ x fill-w) (* *cell-width* grid)))
                     (cairo-rectangle cr (+ x fill-w) y rest-px height)
                     (cairo-fill cr)))))
             ;; `pgtk_draw_glyph_string_box` (`pgtkterm.c:2004`): the
             ;; box's rectangle covers the string's background width;
             ;; its vertical edges are where a box run begins and ends.
             (when box
               (let* ((full-width? (glyph-row-full-width? row))
                      (last-x (if (and full-width? window)
                                  (+ (window-pixel-left window)
                                     (window-pixel-width window))
                                  right))
                      (right-x
                       (if (and full-width?
                                (glyph-string-extends-to-end-of-line? s))
                           (- last-x 1)
                           (- (min last-x (+ x bg-width)) 1)))
                      (top-y y)
                      (bottom-y (+ y height -1))
                      (vwidth (abs box-vwidth))
                      (hwidth (abs (caddr box)))
                      (colour (car box))
                      (box-type (cadddr box))
                      (top-left-colour
                       (cond ((eq? box-type 'sunken) (rgb-darken colour))
                             ((eq? box-type 'raised) (rgb-lighten colour))
                             (else colour)))
                      (bottom-right-colour
                       (cond ((eq? box-type 'sunken) (rgb-lighten colour))
                             ((eq? box-type 'raised) (rgb-darken colour))
                             (else colour))))
                 (when (> hwidth 0)
                   (fill-box-rect! cr top-left-colour x top-y
                                   (+ 1 (- right-x x)) hwidth)
                   (fill-box-rect! cr bottom-right-colour x
                                   (+ 1 (- bottom-y hwidth))
                                   (+ 1 (- right-x x)) hwidth))
                 (when (and (> vwidth 0) left-p)
                   (fill-box-rect! cr top-left-colour x top-y
                                   vwidth (+ 1 (- bottom-y top-y))))
                 (when (and (> vwidth 0) right-p)
                   (fill-box-rect! cr bottom-right-colour
                                   (+ 1 (- right-x vwidth))
                                   top-y vwidth
                                   (+ 1 (- bottom-y top-y))))))
             (let* ((part-box (and box (max 0 box-vwidth)))
                    (text-x (+ x
                               (if (and part-box g0
                                        (glyph-left-box-line? g0))
                                   part-box
                                   0)))
                    (room (max 0 (- right x)))
                    (parts
                     (if (eq? type glyph-type-char)
                         (let* ((chars (glyph-string-char2b s))
                                (adjust (lambda (g)
                                          (if box
                                              (let ((w (glyph-pixel-width g)))
                                                (max 0
                                                     (- w
                                                        (if (glyph-left-box-line? g)
                                                            part-box
                                                            0)
                                                        (if (glyph-right-box-line? g)
                                                            part-box
                                                            0))))
                                              (glyph-pixel-width g)))))
                           (let build ((k 0) (acc '()) (n 0))
                             (if (or (>= k nchars) (>= n room))
                                 (reverse acc)
                                 (let* ((code (if (< k (vector-length chars))
                                                  (vector-ref chars k)
                                                  32))
                                        (g (if (and (integer? first)
                                                    (< (+ first k)
                                                       (vector-length vec)))
                                               (vector-ref vec (+ first k))
                                               g0))
                                        (w (adjust g))
                                        (str (glyph-char->string code)))
                                   ;; A zero-width glyph - a combining
                                   ;; mark - joins the previous cluster.
                                   (if (and (= w 0) (pair? acc))
                                       (build (+ k 1)
                                              (cons (cons (string-append
                                                           (caar acc) str)
                                                          (cdar acc))
                                                    (cdr acc))
                                              n)
                                       (build (+ k 1)
                                              (cons (cons str w) acc)
                                              (+ n w)))))))
                         '())))
               (if (eq? type glyph-type-stretch)
                   ;; `pgtk_draw_stretch_glyph_string`: the background is
                   ;; the whole glyph - there is no text to paint.
                   #t
                   (when (pair? parts)
                     (apply cairo-set-source-rgb
                            cr (or foreground
                                   (colour->rgb
                                    (face-attribute 'default ':foreground))
                                   (list 0.0 0.0 0.0)))
                     (let* ((run-w (let sum ((ps parts) (w 0))
                                     (if (null? ps) w
                                         (sum (cdr ps) (+ w (cdar ps))))))
                            (joined (apply string-append (map car parts))))
                       (unless (and (> (string-length joined) 1)
                                    (pgtk-show-text-run!
                                     d joined text-x ybase description run-w))
                         (let loop ((ps parts) (px text-x))
                           (when (pair? ps)
                             (pgtk-show-text! d (caar ps) px ybase
                                              description)
                             (loop (cdr ps) (+ px (cdar ps)))))))))
             ;; `pgtk_draw_glyph_string`'s underline, at the string's
             ;; own baseline (which `fill_glyph_string` moved by the
             ;; glyph's voffset).
             (%pgtk-draw-underline cr x y width (- ybase y) height
                                   descent token foreground ybase)
             (%pgtk-draw-overline cr x y width token foreground)
             (%pgtk-draw-strike-through
              cr x y width height ybase token foreground
              (if g0 (glyph-ascent g0) 0)
              (if g0 (glyph-descent g0) 0))))))))

    (define-method (cursor-to! (d <pgtk-display>) window vpos hpos)
      ;; A window system has no terminal cursor to move: the cursor is
      ;; *drawn*, by `draw-window-cursor!`, and `render!` does that after
      ;; the window loop. Emacs's `output_cursor_to` (`xdisp.c`) is the
      ;; same division for a frame with `FRAME_WINDOW_P`.
      ;;
      ;; It does not record where the cursor is either: this tree places
      ;; the cursor from `cursor-screen-position` at draw time, where
      ;; Emacs reads back `w->cursor` set by `display_and_set_cursor`.
      ;;--------------------------------------------------------------
      #t)

    (define-method (raw-cursor-to! (d <pgtk-display>) vpos hpos) #t)
    (define-method (window-system-display? (d <pgtk-display>)) #t)
    (define-method (clear-to-end! (d <pgtk-display>)) #t)
    (define-method (clear-frame! (d <pgtk-display>)) (clear-frame-area! d))
    (define-method (update-begin! (d <pgtk-display>)) #t)
    (define-method (update-end! (d <pgtk-display>)) #t)
    (define-method (set-terminal-modes! (d <pgtk-display>)) #t)
    (define-method (reset-terminal-modes! (d <pgtk-display>)) #t)

    ;;----------------------------------------------------------------
    ;; The `:box` face attribute
    ;;
    ;; GNU Emacs's `realize_x_face` (`xfaces.c:6445-6533`) turns the
    ;; face's `:box` value into a box type, a colour and two line
    ;; widths; `pgtk_draw_glyph_string_box` (`pgtkterm.c:2004`) then
    ;; draws it around the glyph string, and `pgtk_draw_box_rect`
    ;; (`:1960`) is the rectangle arithmetic below.
    ;;
    ;; A terminal has no box at all (`realize_tty_face` drops it), which
    ;; is why `term.sld` answers this generic with `#f`.
    ;;------------------------------------------------------------------

    (define (box-attributes box token)
      ;; BOX parsed for a face token as `(COLOUR VWIDTH HWIDTH TYPE)`, or
      ;; #f; the shared parser is `box-spec`, above `realize-face-token`,
      ;; so the realized token key carries the same normalized box.
      ;;--------------------------------------------------------------
      (box-spec box (face-token-foreground token)
                (face-token-background token)))

    (define-method (draw-box! (d <pgtk-display>) box token x y cells height
                              left? right?)
      ;; Draw BOX around the run at cell X, pixel Y: the four sides of
      ;; `pgtk_draw_box_rect`, with the two colours of
      ;; `pgtk_draw_relief_rect` (`pgtkterm.c:1994`) when the box is 3D.
      ;; The C's diagonal corner triangles are not drawn - overlapping
      ;; square corners give the same visible edges.
      ;;--------------------------------------------------------------
      (let ((cr (pgtk-cr d)))
        (when cr
          (let ((spec (box-attributes box token)))
            (when spec
              (let* ((colour (car spec))
                     (vwidth (max 1 (abs (cadr spec))))
                     (hwidth (max 1 (abs (caddr spec))))
                     (type (cadddr spec))
                     ;; **The vertical lines sit just *outside* the
                     ;; run's cells.** The C draws them at the glyph
                     ;; string's own edge columns, which is safe there
                     ;; because a glyph's ink lies inside its advance
                     ;; (`s->x + s->width - 1` is the right bearing, and
                     ;; the box is drawn *before* the text besides). This
                     ;; renderer lays the mode-line and tab strings out
                     ;; one *cell* per character, so a glyph's ink can
                     ;; reach the last pixel of its cell: drawing the
                     ;; border at that pixel - after the text, as this
                     ;; does - cut the first character's left edge and
                     ;; the last one's right edge. Out by the line width
                     ;; is the same visible box with no ink under it.
                     (left (- (cell-x x) vwidth))
                     (right (+ (cell-x x) (* *cell-width* cells)))
                     (top y)
                     (bottom (+ y height -1))
                     (top-left-colour
                      (if (eq? type 'sunken) (rgb-darken colour) colour))
                     (bottom-right-colour
                      (if (eq? type 'sunken) (rgb-lighten colour) colour)))
                (when (eq? type 'raised)
                  (set! top-left-colour (rgb-lighten colour))
                  (set! bottom-right-colour (rgb-darken colour)))
                ;; left, right, top, bottom - the C's order. `RIGHT` is
                ;; one past the run's last pixel, so the right line
                ;; starts there.
                (when left?
                  (fill-box-rect! cr top-left-colour left top vwidth height))
                (when right?
                  (fill-box-rect! cr bottom-right-colour
                                  right top vwidth height))
                (fill-box-rect! cr top-left-colour left top
                                (+ 1 (- right left)) hwidth)
                (fill-box-rect! cr bottom-right-colour left
                                (+ 1 (- bottom hwidth))
                                (+ 1 (- right left)) hwidth)))))))

    (define (frame-background-colour frame)
      ;; The frame's background, as cairo components: `FRAME_BACKGROUND_PIXEL`
      ;; is the `default' face's `:background', and a frame with no default
      ;; face to ask is white, which is the C's `WHITE_PIX_DEFAULT'.
      ;;--------------------------------------------------------------
      (or (and frame (colour->rgb (face-attribute 'default ':background frame)))
          (list 1.0 1.0 1.0)))

    (define (cursor-box-colour frame)
      ;; The colour the cursor is filled or outlined with - GNU Emacs's
      ;; `cursor_pixel' (`x_set_cursor_color', `xfns.c:1481`).
      ;;
      ;; **It is the `cursor' face's `:background`**, which is what a
      ;; theme sets: black on a light frame, white on a dark one, and
      ;; whatever a theme names in between. Emacs reaches it through the
      ;; `cursor-color` frame parameter (`xfaces.c` turns a change of the
      ;; face's background into that parameter and `x_set_cursor_color`
      ;; turns the parameter back into the pixel); this tree has no frame
      ;; parameters to wait for the end of a redisplay in, so the face is
      ;; read where the pixel is used.
      ;;
      ;; The C's two adjustments are kept: a cursor the colour of the
      ;; frame's own background is replaced by the mouse pointer's colour
      ;; (`x->mouse_pixel`), so a cursor can never be invisible, and a
      ;; missing answer falls back the same way.
      ;;
      ;; **What it used to be was black, always**, on the reasoning that
      ;; black is Emacs's default - true of a light frame, and the reason
      ;; every dark theme drew a cursor nobody could see.
      ;;--------------------------------------------------------------
      (let* ((bg (frame-background-colour frame))
             (pixel (or (and frame
                             (colour->rgb (face-attribute 'cursor ':background
                                                          frame)))
                        (list 0.0 0.0 0.0))))
        (if (equal? pixel bg)
            (let ((mouse (and frame
                              (colour->rgb (face-attribute 'mouse ':background
                                                           frame)))))
              (if (and mouse (not (equal? mouse bg))) mouse bg))
            pixel)))

    (define (cursor-ink-colour token frame)
      ;; The colour the glyph *under* the cursor is redrawn in. Emacs
      ;; draws a filled-box cursor by redrawing the glyph - "so that the
      ;; text inside the cursor stays visible" - with the face's own
      ;; background as the ink (`x_set_cursor_gc' sets `xgcv.foreground =
      ;; s->face->background'), or, for the default face, with the
      ;; frame's background (`x_set_cursor_color`'s
      ;; `cursor_foreground_pixel', which is `FRAME_BACKGROUND_PIXEL'
      ;; unless `x-cursor-fore-pixel' names another).
      ;;
      ;; **The fallback was white, not the frame's background**, so a
      ;; themed dark frame redrew the glyph under the cursor in white
      ;; whatever the theme's background was.
      ;;--------------------------------------------------------------
      (or (face-token-background token) (frame-background-colour frame)))

    (define-method (draw-window-cursor! (d <pgtk-display>) window row column
                                        width height ascent type cursor-width
                                        text token)
      ;; The cursor at frame pixel (COLUMN, ROW), in the shape TYPE.
      ;;
      ;; **The geometry is the glyph's and the row's**, as GNU Emacs's
      ;; `display_and_set_cursor` sets it (`xdisp.c:35379`): WIDTH is
      ;; `w->phys_cursor_width` - the advance of the glyph under the
      ;; cursor, as `draw_phys_cursor_glyph` leaves it - and HEIGHT and
      ;; ASCENT are the glyph *row*'s, from `compute_line_metrics`.
      ;; Frame-cell sizes here are what made the cursor stay frame-sized
      ;; while `text-scale-mode` resized the text: absurdly small at a
      ;; big scale, absurdly big at a small one.
      ;;
      ;; A *filled box* is not a black rectangle painted over the text:
      ;; Emacs fills the box and then redraws the glyph in the ink colour
      ;; (`draw_phys_cursor_glyph` with `DRAW_CURSOR`), so the character
      ;; stays readable - and in the glyph's *own* font, so a scaled
      ;; character is drawn at its scaled size.
      ;;
      ;; **CURSOR-WIDTH is the type's own measurement** -
      ;; `get_window_cursor_type`'s `*width` out-parameter: a bar's
      ;; thickness, an hbar's height. Emacs clamps both to the glyph's
      ;; advance (`pgtkterm.c`).
      ;;--------------------------------------------------------------
      (let ((cr (pgtk-cr d))
            (text (if (integer? text)
                      (glyph-char->string text)
                      text)))
        (when cr
          (with-pgtk-clip
           d (pgtk-text-area-clip d window)
           (lambda ()
             (let ((left column)
                   (top row)
                   (box-w (max 1 width))
                   (box-h (max 1 height))
                   (frame (pgtk-frame-for d)))
               (case type
                 ((no-cursor) #t)
                 ((filled-box-cursor)
                  ;; `pgtk_set_cursor_gc` (`pgtkterm.c:1256`): the ink is
                  ;; the face's own background, so the glyph reads inside
                  ;; the cursor - and "If the glyph would be invisible,
                  ;; try a different foreground": the face's foreground,
                  ;; then the frame's, before ink and box can coincide.
                  (let* ((box (cursor-box-colour frame))
                         (ink (cursor-ink-colour token frame))
                         (ink (if (equal? ink box)
                                  (or (face-token-foreground token)
                                      (colour->rgb
                                       (face-attribute 'default ':foreground))
                                      (list 0.0 0.0 0.0))
                                  ink)))
                    (apply cairo-set-source-rgb cr box)
                    (cairo-rectangle cr left top box-w box-h)
                    (cairo-fill cr)
                    ;; the glyph again, in the ink colour, so it is
                    ;; visible; its baseline is the row's. Emacs's
                    ;; `draw_phys_cursor_glyph` draws the whole glyph
                    ;; string under `DRAW_CURSOR`, decorations too, so an
                    ;; underlined face stays underlined inside the cursor.
                    (apply cairo-set-source-rgb cr ink)
                    (pgtk-show-text! d text left (+ top ascent)
                                     (face-token-font-description token))
                    (%pgtk-draw-underline
                     cr left top box-w ascent box-h
                     (face-token-font-descent token) token ink)))
                 ((hollow-box-cursor)
                  ;; `get_phys_cursor_geometry` (`xdisp.c:34984`): the
                  ;; glyph's advance is the width; the box is as tall as
                  ;; the *glyph's own* ascent + descent, raised to the
                  ;; frame's line height and clipped to the row - and it
                  ;; rises above the row's top when the glyph's ascent is
                  ;; taller than the row's. (Emacs skips that lift at
                  ;; `ZV`; the case it is there for is a line-number
                  ;; glyph, and this renderer has none.)
                  ;;
                  ;; The two adjustments at the end are the C's "If y is
                  ;; below window bottom, ensure that we still see a
                  ;; cursor", against the text area's own edges.
                  (let* ((glyph-ascent (face-token-font-ascent token))
                         (glyph-descent (face-token-font-descent token))
                         (lift (max 0 (- glyph-ascent ascent)))
                         ;; the C's `ascent`: the row's, or the glyph's
                         ;; when that is taller
                         (glyph-top (max ascent glyph-ascent))
                         (h0 (min *cell-height* box-h))
                         (y (- top lift))
                         (box-top (window-box-top window))
                         (box-bottom (+ box-top (window-box-height window)))
                         (h0 (min h0 (+ glyph-top glyph-descent)))
                         (y0 (- box-bottom h0))
                         (h (min box-h
                                 (max (min *cell-height* box-h)
                                      (+ glyph-top glyph-descent)))))
                    (when (< y box-top)
                      (set! h (max (+ (- h (- box-top y)) 1) h0))
                      (set! y (- box-top 1)))
                    (when (> y y0)
                      (set! h (+ h (- y y0)))
                      (set! y y0))
                    (apply cairo-set-source-rgb cr (cursor-box-colour frame))
                    (cairo-set-line-width cr 1)
                    (cairo-rectangle cr (+ left 0.5) (+ y 0.5)
                                     (- box-w 1) (max 0 (- h 1)))
                    (cairo-stroke cr)))
                 ((bar-cursor)
                  (apply cairo-set-source-rgb cr (cursor-box-colour frame))
                  (cairo-rectangle cr left top
                                   (max 1 (min box-w cursor-width))
                                   box-h)
                  (cairo-fill cr))
                 ((hbar-cursor)
                  ;; the bar sits at the foot of the row, as Emacs's does
                  (let ((bar (max 1 (min box-h cursor-width))))
                    (apply cairo-set-source-rgb cr (cursor-box-colour frame))
                    (cairo-rectangle cr left (- (+ top box-h) bar)
                                     (max 0 (- box-w 1)) bar)
                    (cairo-fill cr)))
                 (else #t))))))))

    (define-method (erase-window-cursor! (d <pgtk-display>) window row column
                                         width height ascent text token)
      ;; Put the glyph at the old cursor position back: GNU Emacs's
      ;; `erase_phys_cursor`'s last act, `draw_phys_cursor_glyph (w,
      ;; cursor_row, hl)` - the glyph drawn back in its own face, at its
      ;; own width and on the row's baseline. A box or bar cursor is
      ;; painted over the row, so the character under it is in the
      ;; surface again only if this puts it there: the row the cursor
      ;; sits on is usually one the diff did not select.
      ;;--------------------------------------------------------------
      (let ((cr (pgtk-cr d))
            (text (if (integer? text)
                      (glyph-char->string text)
                      text)))
        (when cr
          (with-pgtk-clip
           d (pgtk-text-area-clip d window)
           (lambda ()
             ;; One run of one glyph, drawn by the same code that drew
             ;; the row: the face's background, the glyph in its own
             ;; font, and its underline.
             (%pgtk-write-run d (list (cons text (max 1 width)))
                              row column token ascent height))))))

    (define (pgtk-present! d gtk-cr)
      ;; Paint what we have drawn into the context Gtk handed us. This is
      ;; where the picture is put on the screen, at the moment Gtk asks
      ;; for it, so there is no snapshot waiting to go stale and nothing
      ;; for Gtk to scale - it is our pixels, at their own size, drawn by
      ;; us.
      ;;
      ;; The context is Gtk's, wrapped by guile-gi; guile-cairo cannot use
      ;; another library's wrapper, so the pointer is read out of it and
      ;; wrapped again as a guile-cairo context.
      ;;--------------------------------------------------------------
      (let ((surface (pgtk-surface d))
            (cr (cairo-pointer->context (slot-ref gtk-cr 'value))))
        (when surface
          ;; **Device pixels, one to one.** Gtk's context maps a user unit
          ;; to `scale' device pixels (that is what a HiDPI output is);
          ;; the surface is already device-sized, so dividing the context
          ;; back out blits it without a second scaling - the one that
          ;; made the text blurry.
          (cairo-save cr)
          (cairo-scale cr (/ 1.0 (pgtk-scale d)) (/ 1.0 (pgtk-scale d)))
          (cairo-set-source-surface cr surface 0 0)
          (cairo-paint cr)
          (cairo-restore cr))))

    (define-method (flush-display! (d <pgtk-display>))
      ;; What has been drawn becomes visible when Gtk next asks us to
      ;; paint: there is no buffer to hand over any more.
      ;;
      ;; **The menu bar is rebuilt here**, which is where GNU Emacs's
      ;; `redisplay_window` reaches `set_frame_menubar` from
      ;; (`xdisp.c:14489`): once per redisplay, after the frame's text,
      ;; because the bar is part of what the frame shows and the hook
      ;; that changes it runs during the same redisplay.
      ;;--------------------------------------------------------------
      (pgtk-set-frame-menubar d)
      ;; **The tool bar and the scroll bars' colours only when a mode
      ;; line was redone**, which is where GNU Emacs calls them from:
      ;; `redisplay_window` reaches `update_frame_tool_bar` inside
      ;; `if (update_mode_line && EQ (FRAME_SELECTED_WINDOW (f),
      ;; window))` (`xdisp.c:21526`, `:21565`). A point move that leaves
      ;; the mode line alone does not touch either. Running them on every
      ;; redisplay cost 51 ms (the tool bar) and 9.6 ms (the scroll bars'
      ;; two face lookups) per keystroke - the two face reads and the
      ;; style question cross into the toolkit's face realization, and
      ;; that was what made an ordinary click feel like seconds again.
      ;; A theme change or a `tool-bar-mode`/`scroll-bar-mode` toggle
      ;; sets one of these two flags (`set-face-attribute` and the frame
      ;; parameter setters do), so the colours still follow.
      (when (or (windows-or-buffers-changed?) (update-mode-lines?))
        (pgtk-set-frame-toolbar d)
        (pgtk-theme-scroll-bars! d))
      (let ((area (pgtk-area d)))
        (when area (gtk-widget-queue-draw (pgtk-widget-pointer area)))))

    (define (pgtk-write-screenshot! d path)
      ;; Write what the display is showing to PATH as a PNG.
      ;;--------------------------------------------------------------
      (let ((surface (pgtk-surface d)))
        (when surface
          (cairo-surface-flush surface)
          (cairo-surface-write-to-png surface path))))

    (define-method (suspend-display! (d <pgtk-display>))
      ;; There is no SIGTSTP meaning for a window; hiding it is the
      ;; nearest thing, and leaves the editor able to be stopped.
      ;;--------------------------------------------------------------
      (let ((w (pgtk-window d)))
        (when w (widget:hide w))))

    (define-method (resume-display! (d <pgtk-display>))
      (let ((w (pgtk-window d)))
        (when w (widget:show-all w))))

    ;;----------------------------------------------------------------
    ;; Opening the display
    ;;------------------------------------------------------------------

    (define (initialize-pgtk-faces! d)
      ;; Tell the face machinery what this display can draw, then
      ;; recompute the specs against it, as `with-terminal' does.
      ;;
      ;; Each of the four is the frame parameter GNU Emacs's pgtk backend
      ;; sets, and each is a *separate* question - a face spec tests them
      ;; in different conjuncts, so getting one wrong silently picks a
      ;; branch written for another kind of display:
      ;;
      ;;   * `window-system' is `pgtk' - `pgtk_create_frame' sets it, as
      ;;     `xfns.c' sets `x'. It is what a spec's `(type tty)' branch is
      ;;     tested against, so leaving it #f makes every tty branch match
      ;;     on a graphical frame: `header-line' then comes out underlined
      ;;     and not inverse-video, which is a terminal's answer.
      ;;   * `display-type' is `color', which is what `pgtkfns.c:2781'
      ;;     sets explicitly - NOT the window system's name. It is what a
      ;;     `(class color)' branch is tested against, so setting it to
      ;;     `pgtk' makes every colour branch fail and drops the region to
      ;;     the spec's last-resort `(#t :background "gray")' instead of
      ;;     `lightgoldenrod2'.
      ;;   * `display-color-cells' is the display's own answer.
      ;;   * `frame-background-mode' is the frame's own answer, computed
      ;;     by `frame-set-background-mode' from the default face's
      ;;     background - which at initialization is the stock white -
      ;;     and is what a `(background dark)' branch is tested against.
      ;;     It used to be hardcoded `light', which is why a themed
      ;;     black frame read every light branch and `Find file:' drew
      ;;     `medium blue' on black.
      ;;--------------------------------------------------------------
      (*window-system* 'pgtk)
      (*display-color-cells* (display-color-cells d))
      (*display-type* 'color)
      (for-each face-spec-recalc (face-list))
      ;; **The mode is computed and the faces recalculated in one
      ;; place**, which is `x_create_frame''s `(frame-set-background-
      ;; mode frame t)' after its own face initialization
      ;; (`xfaces.c:2243' via `face-set-after-frame-default'). The
      ;; hardcode this replaces was an initialization of the parameter
      ;; and a recalculation of nothing.
      (frame-set-background-mode #f)
      ;; The `default' face has just been reset, which takes its
      ;; `:height' with it - so the font is opened again from what is
      ;; left, exactly as `face-set-after-frame-default' ends by
      ;; realizing the default face. It has to come after the reset:
      ;; before it, the recalculation would throw the height away.
      (pgtk-ensure-font!))

    (define *pgtk-displays* (make-parameter '()))
    ;; ^ The windows this process has open, newest first. Emacs keeps the
    ;; same information on its terminal - `tty->top_frame' and the frame
    ;; list; here it is the *backend* that knows a window exists, and the
    ;; input path needs it to find which frame an event belongs to. A
    ;; frame points at its display through `frame-output', which is the
    ;; direction redisplay uses; this is the other one.

    ;;----------------------------------------------------------------
    ;; The menu bar's theme
    ;;----------------------------------------------------------------
    ;;
    ;; **This is a deliberate departure from GNU Emacs.** Emacs's `menu`
    ;; face is "the font and colors of the menu bar and popup menus", but
    ;; its `(type x-toolkit)` branch is *empty* (`faces.el:3035`) - a GTK
    ;; frame's menus take the toolkit theme and no face colours them at
    ;; all. What is wanted here instead is the mode line's own colours, so
    ;; the bar and its submenus read as part of the editor rather than as
    ;; part of the desktop.
    ;;
    ;; The colours come from the `mode-line` face - the *active* window's,
    ;; which is the one the selected window draws - and they are applied
    ;; with a CSS provider carrying two class-scoped rules, so nothing
    ;; outside the bar is affected.

    (define *menubar-css-priority*
      ;; `GTK_STYLE_PROVIDER_PRIORITY_APPLICATION` (`gtkstyleprovider.h`):
      ;; above the theme's settings and below the user's own.
      600)

    (define (rgb->css rgb)
      ;; `(R G B)' in cairo's 0..1 as `#rrggbb', or #f.
      ;;--------------------------------------------------------------
      (and rgb
           (apply string-append
                  "#"
                  (map (lambda (c)
                         (let ((n (inexact->exact (round (* c 255)))))
                           (string-append (if (< n 16) "0" "")
                                          (number->string n 16))))
                       rgb))))

    (define (colour->css value)
      ;; A face attribute value as `#rrggbb`, or #f when it names no
      ;; colour - `colour->rgb` does the lookup, this only spells it.
      ;;--------------------------------------------------------------
      (rgb->css (colour->rgb value)))

    (define (pgtk-menubar-theme-colours frame)
      ;; `(FOREGROUND . BACKGROUND)' for the bar, from the `mode-line`
      ;; face of the frame's *active* window.
      ;;
      ;; A face that names no colour falls back the way the mode line
      ;; itself does: the default face's foreground and the frame's
      ;; background (`frame-background-colour`, which is the `default`
      ;; face's own `:background`).
      ;;--------------------------------------------------------------
      (cons (or (colour->css (face-attribute 'mode-line ':foreground frame))
                (colour->css (face-attribute 'default ':foreground frame))
                "#000000")
            (or (colour->css (face-attribute 'mode-line ':background frame))
                (rgb->css (frame-background-colour frame))
                "#ffffff")))

    (define (pgtk-menubar-css-text fg bg)
      ;; The bar's and its menus' rules. A `:hover`/`:selected` inverts
      ;; the pair, which is the mode line's own emphasis seen the way
      ;; Emacs's `menu` face says a menu is emphasised on a tty -
      ;; `:inverse-video t` - and keeps a hovered item distinguishable
      ;; without inventing a third colour.
      ;;
      ;; **The selectors are descendant selectors, not child ones.** A
      ;; theme may put an intermediate CSS node between `menu` and its
      ;; `menuitem`s (GtkMenu scrolls its items through a box when the
      ;; menu is taller than the screen), and a `>` rule then paints
      ;; only the menu itself: the background is ours and the text keeps
      ;; the theme's colour - white on a dark GTK theme, over a light
      ;; `mode-line` grey, which is unreadable.
      ;;
      ;; **Every rule that sets `background-color' also clears
      ;; `background-image', and the drop-down menu's own node was the
      ;; one place missing it.** A theme's `menu { background-image:
      ;; linear-gradient(...) }' paints *over* our background-color, so
      ;; a light Emacs theme drew a light bar (its image cleared) around
      ;; drop-downs still painted by the GTK theme's dark gradient, with
      ;; our dark ink on top - the "menus are invisible" report.
      ;; `gtk_style_context_get_background_color' cannot show this: it
      ;; reports the colour, not the image that covers it.
      ;;
      ;; **The bar's own labels are marked with the `schemacs-bar-label'
      ;; class** and coloured by a rule scoped to it, while the menus'
      ;; labels use the combined rule below. They are the same `fg'
      ;; value, so the drop-downs read exactly like the bar - but the
      ;; scoping matters: see the comment on the class rule.
      ;;--------------------------------------------------------------
      (string-append
       "menubar.schemacs-menubar { background-color: " bg ";"
       " background-image: none; color: " fg "; border: none; }\n"
       "menubar.schemacs-menubar menuitem { background-color: " bg ";"
       " background-image: none; color: " fg "; border: none; }\n"
       "menu.schemacs-menu label,"
       " menu.schemacs-menu accelerator { color: " fg "; }\n"
       ;; **The bar's own label carries `schemacs-bar-label', and the
       ;; rules below are scoped to that class rather than to `label'.**
       ;; GTK matches CSS ancestors through the *widget* tree, and a
       ;; menubar item's submenu is its child widget: a rule like
       ;; `menubar.schemacs-menubar menuitem:selected label' therefore
       ;; matches every label inside the open drop-down too (the menu is
       ;; a descendant of the selected bar item). With its higher
       ;; specificity it beat the menu's own label rule and painted the
       ;; whole drop-down in the background colour - the "invisible
       ;; menus" report. The class exists only on the top-level items'
       ;; labels, so only they are affected.
       "menubar.schemacs-menubar menuitem .schemacs-bar-label {"
       " color: " fg "; }\n"
       "menubar.schemacs-menubar menuitem:hover,"
       " menubar.schemacs-menubar menuitem:selected {"
       " background-color: " fg "; color: " bg "; }\n"
       "menubar.schemacs-menubar menuitem:hover .schemacs-bar-label,"
       " menubar.schemacs-menubar menuitem:selected .schemacs-bar-label {"
       " color: " bg "; }\n"
       "menu.schemacs-menu { background-color: " bg ";"
       " background-image: none; border-color: " fg
       "; color: " fg "; }\n"
       "menu.schemacs-menu viewport,"
       " menu.schemacs-menu box { background-color: transparent;"
       " background-image: none; }\n"
       "menu.schemacs-menu menuitem { background-color: " bg ";"
       " background-image: none; color: " fg "; }\n"
       "menu.schemacs-menu menuitem:hover,"
       " menu.schemacs-menu menuitem:selected {"
       " background-color: " fg "; color: " bg "; }\n"
       ;; **The inverted ink is for the hovered item's OWN labels, and
       ;; the child combinator is what says so.** A submenu is a child
       ;; widget of the item that opens it, so the descendant form
       ;; (`menuitem:selected label') also matched every label inside
       ;; the open submenu: opening Edit -> Search painted Search's own
       ;; items `bg' on `bg' - invisible until the pointer moved onto
       ;; one, whose hover background is `fg'. That was the "sub-sub
       ;; menus are invisible" report, and it is the same leak as the
       ;; bar's, one level down. `>' matches the item's direct label
       ;; (the `set-label' spelling) or its box's labels (the
       ;; `make_widget_for_menu_item' spelling) and nothing deeper.
       ;;
       ;; **GTK 3.24's parser accepts the child combinator**, though an
       ;; earlier note here claimed it did not. Measured on this build:
       ;; these selectors load with no parse error, and a two-level
       ;; control with a selected parent item shows the parent's label
       ;; in `bg' and the nested labels still `fg'; the descendant form
       ;; paints the nested labels `bg' as well.
       "menu.schemacs-menu menuitem:hover > label,"
       " menu.schemacs-menu menuitem:selected > label,"
       " menu.schemacs-menu menuitem:hover > accelerator,"
       " menu.schemacs-menu menuitem:selected > accelerator,"
       " menu.schemacs-menu menuitem:hover > box > label,"
       " menu.schemacs-menu menuitem:selected > box > label {"
       " color: " bg "; }\n"
       "menu.schemacs-menu separator { background-color: " fg "; }\n"
       ;; **The tool bar**, which is a toolkit widget the redisplay
       ;; never touches (`pgtk-ensure-toolbar!` adds the class and this
       ;; provider). Same pair as the mode line, so the bar reads as one
       ;; band with the menu bar and the mode line; a hover inverts it
       ;; exactly as a menu item's does.
       "toolbar.schemacs-toolbar { background-color: " bg ";"
       " background-image: none; color: " fg "; border: none;"
       " box-shadow: none; }\n"
       "toolbar.schemacs-toolbar button { background-color: transparent;"
       " background-image: none; color: " fg "; border: none;"
       " box-shadow: none; text-shadow: none; }\n"
       "toolbar.schemacs-toolbar button label { color: " fg "; }\n"
       "toolbar.schemacs-toolbar button:hover { background-color: " fg
       "; color: " bg "; }\n"
       "toolbar.schemacs-toolbar button:hover label { color: " bg "; }\n"
       "toolbar.schemacs-toolbar separator { background-color: " fg "; }\n"))

    (define (pgtk-menubar-provider d)
      ;; The display's CSS provider, made the first time it is needed.
      ;;--------------------------------------------------------------
      (or (pgtk-menubar-css d)
          (let ((provider (css-provider:new)))
            (set! (pgtk-menubar-css d) provider)
            provider)))

    (define (pgtk-menubar-ensure-screen! d)
      ;; Put the style provider on the display's screen, once.
      ;;
      ;; **`gtk_style_context_add_provider' styles one widget's own CSS
      ;; node, not its subtree** (measured: a `font-size` rule on the tool
      ;; bar left every button's label untouched; the same provider
      ;; attached to one label did scale that label). A *screen* provider
      ;; reaches every widget, and because every rule is scoped by one of
      ;; our classes - `menubar.schemacs-menubar', `menu.schemacs-menu',
      ;; `toolbar.schemacs-toolbar' - nothing outside those three is
      ;; affected. It also follows a popup menu, which is a toplevel
      ;; window of its own.
      ;;--------------------------------------------------------------
      (unless (pgtk-menubar-screened? d)
        (let ((win (pgtk-window d)))
          (when win
            (style-context:add-provider-for-screen
             (widget:get-screen win)
             (pgtk-menubar-provider d)
             *menubar-css-priority*)
            (set! (pgtk-menubar-screened? d) #t)))))

    (define (pgtk-style-menu-widget! d w bar?)
      ;; Give W the class the rules are written against. The provider
      ;; that carries them is the screen's (`pgtk-menubar-ensure-screen!').
      ;;--------------------------------------------------------------
      (pgtk-menubar-ensure-screen! d)
      (style-context:add-class (widget:get-style-context w)
                               (if bar? "schemacs-menubar" "schemacs-menu")))

    (define (pgtk-theme-menubar! d)
      ;; Load the bar's colours, if they have changed since the last
      ;; redisplay. Cheap when they have not: two face lookups and an
      ;; `equal?`.
      ;;--------------------------------------------------------------
      (let ((frame (pgtk-frame-for d)))
        (when frame
          (let ((colours (pgtk-menubar-theme-colours frame)))
            (unless (equal? colours (pgtk-menubar-theme d))
              (set! (pgtk-menubar-theme d) colours)
              ;; **Two arguments, and the data is a *bytevector*.**
              ;; guile-gi maps `gtk_css_provider_load_from_data`'s
              ;; `(const gchar *data, gssize length)` to one bytevector
              ;; argument - a string is refused with "Wrong type
              ;; (expecting bytevector)" - and takes the length from it.
              (css-provider:load-from-data? (pgtk-menubar-provider d)
                                            (string->utf8
                                             (pgtk-menubar-css-text
                                              (car colours) (cdr colours))))))
          (pgtk-menubar-ensure-screen! d))))

    (define (pgtk-open-window columns rows)
      ;; Make one GTK window with a drawing area and wire its signals, and
      ;; answer the display that draws into it. The counterpart of one
      ;; `x_window (f)', which is what Emacs's `frame-creation-function'
      ;; method for pgtk ends up calling per frame.
      ;;
      ;; **The widgets are the frame's**, as Emacs's are -
      ;; `FRAME_GTK_OUTER_WIDGET (f) = wtop' and `FRAME_GTK_WIDGET (f) =
      ;; wfixed' (`gtkutil.c:1670') are fields of the frame, not of a
      ;; terminal - so FRAME is an argument here and not ambient state.
      ;; The display returned becomes that frame's `frame-output' and
      ;; nothing else's.
      ;;
      ;; **Every handler closes over its OWN `d', and that is the point of
      ;; the function.** While there was only `with-gtk-display' the
      ;; handlers could close over the one display and nothing could tell
      ;; them apart; with two windows each must queue into and repaint its
      ;; own.
      ;;
      ;; The title is set separately, by `pgtk-title-frame!', because it
      ;; is the *frame's* name and the frame is made after its display is
      ;; (a frame's `output' is a constructor argument here). Emacs gets
      ;; the other order - `make_frame' names the frame, then `x_window
      ;; (f)' titles the window from it (`gtkutil.c:1656-1663') - and this
      ;; arrives at the same place one call later.
      ;;--------------------------------------------------------------
      (let* ((d-first (make <pgtk-display>))
             (width 0)
             (height 0)
             (win (make <GtkWindow>))
             (vbox (make <GtkBox>))
             (bar (make <GtkMenuBar>))
             (bar-viewport (make <GtkViewport>))
             ;; **The edit widget's parent is a container the scroll bars
             ;; can be children of.** GNU Emacs's frame is
             ;; `GtkWindow > GtkBox > GtkFixed` (`gtkutil.c:1670`), and a
             ;; scroll bar is `gtk_fixed_put` as a *sibling above* the
             ;; surface the text is drawn on (`xg_finish_scroll_bar_creation`,
             ;; `:4596`). A GtkDrawingArea cannot have children, so the
             ;; container here is a `GtkOverlay`: the drawing area is its
             ;; main child - allocated the whole widget, which is what the
             ;; fixed's own GdkWindow is in Emacs - and each scroll bar an
             ;; overlay child positioned by margins. Same stacking, a
             ;; different Gtk container (named departure).
             (overlay (make <GtkOverlay>))
             (area (make <GtkDrawingArea>))
             (d d-first))
        (set! (pgtk-window d) win)
        (set! (pgtk-vbox d) vbox)
        (set! (pgtk-overlay d) overlay)
        (set! (pgtk-menubar d) bar)
        (set! (pgtk-menubar-viewport d) bar-viewport)
        ;; The two providers the scroll bars' colours come from
        ;; (`pgtkfns.c:1326`). They are made once per frame and loaded
        ;; again when the `scroll-bar` face changes; until then they are
        ;; empty, which leaves the bars to the Gtk theme.
        (set! (pgtk-scrollbar-fg-provider d) (css-provider:new))
        (set! (pgtk-scrollbar-bg-provider d) (css-provider:new))
        ;; The bar's theme is the mode line's colours; this is the class
        ;; its CSS is written against (`pgtk-theme-menubar!` loads it).
        (pgtk-style-menu-widget! d bar #t)
        (set! (pgtk-area d) area)
        ;; **The window is as wide as the *text* plus the scroll bars**,
        ;; which is `x_window`'s `FRAME_TEXT_COLS_TO_PIXEL_WIDTH`
        ;; (`frame.h:1745`): `cols * column_width +
        ;; FRAME_SCROLL_BAR_AREA_WIDTH`. A frame asked for 80 columns is
        ;; 82 grid columns with a 2-column bar, so the text stays 80 wide
        ;; - and the parameter handler takes the 2 columns back if the
        ;; user's init file turns the bars off. The area must exist
        ;; before the theme can be asked (see
        ;; `display-default-scroll-bar-width`).
        (set! columns (+ columns (pgtk-default-scroll-bar-cols d)))
        (set! width (* columns *cell-width*))
        (set! height (* rows *cell-height*))
        (set! (pgtk-columns d) columns)
        (set! (pgtk-rows d) rows)
        ;; **The menu bar is above the drawing area, as Gtk wants it** -
        ;; GNU Emacs's `xg_create_frame_widgets` puts the menu bar and the
        ;; edit widget in a vertical box inside the toplevel
        ;; (`gtkutil.c:1800`), and `FRAME_GTK_WIDGET` is the edit widget
        ;; alone. The bar's size request is `1 x -1` for the reason the C
        ;; gives: a width of 1 keeps an empty bar from forcing a small
        ;; frame wider, and -1 takes its natural height.
        ;;
        ;; **The bar goes in a viewport, and that is not cosmetic.**
        ;; GtkMenuBar's allocate (`gtkmenubar.c:547`, 3.24.52) computes
        ;; the sum of its items' minimum widths and calls
        ;; `gtk_distribute_natural_allocation` with
        ;; `allocation->width - sum`; below zero that function
        ;; `g_return_if_fail`s, which is the
        ;; `Gtk-CRITICAL ... extra_space >= 0` that aborts the editor
        ;; under `G_DEBUG=fatal-criticals`. A window narrower than the
        ;; menus reaches that state whenever the compositor forces the
        ;; size - a Hyprland tile is the measured case - because Gtk
        ;; cannot refuse a compositor's configure.
        ;;
        ;; It is not a departure of ours that GNU Emacs hides: Emacs 31.1
        ;; itself aborts with the identical message for a 20-column frame
        ;; showing Dired, measured under `G_DEBUG=fatal-criticals`.
        ;; Emacs's `EmacsMenuBar` (`gtkutil.c:86-184`) only overrides the
        ;; preferred *minimum width* to 0 so that a long bar cannot enlarge
        ;; a small frame; the allocate above is still GtkMenuBar's. But
        ;; Emacs does clip the menus past the frame edge, and so does this:
        ;; a GtkViewport gives its child `MAX (allocation, child minimum)`
        ;; - measured: a viewport allocated 248 pixels gives a 500-pixel
        ;; bar 500 pixels and clips it - so the bar is never allocated
        ;; less than its own items, and what the user sees is the same
        ;; clipped row Emacs draws.
        ;;
        ;; The price is named in DEPARTURES.md: the viewport's own minimum
        ;; is the bar's, so the frame's Gtk minimum width includes the
        ;; menus; Emacs's zero-minimum bar lets a *respectful* compositor
        ;; shrink the frame further. A compositor that forces it anyway
        ;; gets the clipped bar here and the critical in Emacs.
        (orientable:set-orientation vbox
                                   (symbol->enum <GtkOrientation> 'vertical))
        (widget:set-size-request bar 1 -1)
        (container:add bar-viewport bar)
        (box:pack-start vbox bar-viewport #f #f 0)
        ;; The overlay fills the box, and the drawing area is its main
        ;; child - the equivalent of Emacs's `wfixed` filling the box.
        (box:pack-start vbox overlay #t #t 0)
        (container:add overlay area)
        ;; Keys arrive here and go on the queue the read drains. The
        ;; event is queued raw and decoded by the read. A toplevel window
        ;; receives key events without being told to ask for them;
        ;; setting an event mask on one crashes GTK.
        ;; A key is *queued* and the read that is waiting for it is woken
        ;; (`pgtk-enqueue!'). It is not dispatched from here even though
        ;; Gtk now owns the loop: the editor's command loop is the thing
        ;; that runs commands, it is reentrant, and it is *inside* a read
        ;; at every moment it could act - including the outermost one,
        ;; which nests in `gtk_main' like every other wait. Queuing is
        ;; what GNU Emacs's `read_char' finds when it looks at the
        ;; keyboard, and a key that arrives while a command is running is
        ;; simply waiting for the next read.
        (connect win (make <signal> #:name "key-press-event")
                 (lambda (w e)
                   (pgtk-enqueue! d (pgtk-key-item d e))
                   #t))
        ;; **The press and the release, on the drawing area.** A click
        ;; lands on the widget that draws, and that area IS the frame's
        ;; grid: its top-left corner is cell (0, 0), so an event's own
        ;; coordinates are the frame's. Both buttons are queued *tagged*,
        ;; because a Gdk button event must not be asked for a keysym -
        ;; `pgtk-item->event' tells the two apart by the tag.
        ;;
        ;; The press is what `mouse.el' binds: `[down-mouse-1]' starts a
        ;; drag, and the release is what ends one. A click is a drag of
        ;; no distance, which is why the release is queued at all.
        ;; **A child widget has to ask for the events; a toplevel must
        ;; not.** Gtk hands a button press to the widget under the
        ;; pointer only if that widget's window *selected* it, and this
        ;; area selected nothing - so the press went to the toplevel,
        ;; whose handler is the key one and knows nothing about buttons.
        ;; **The masks are 256 and 512, from Gdk's own enum** -
        ;; `GDK_BUTTON_PRESS_MASK = 1 << 8' and `GDK_BUTTON_RELEASE_MASK
        ;; = 1 << 9' (`gdktypes.h:436'). `1 << 2' and `1 << 3', which
        ;; stood here first, are `GDK_POINTER_MOTION_MASK' and its hint -
        ;; so the area asked for *motion* and the press went to whatever
        ;; else was listening, which is why a click did nothing at all
        ;; and, worse, why nothing at all was the symptom: no handler
        ;; ran, so there was no error to see. (The warning about setting
        ;; an event mask two hundred lines above is about the
        ;; *toplevel*, where it crashes Gtk.)
        ;; 768 is press|release; 4 more is `GDK_POINTER_MOTION_MASK'
        ;; (`1 << 2'), which the drag needs to see the pointer move
        ;; with the button held.
        ;; 772 is press|release|motion; scroll and smooth-scroll are
        ;; `GDK_SCROLL_MASK' (1 << 21) and `GDK_SMOOTH_SCROLL_MASK'
        ;; (1 << 23, `gdktypes.h:449-451').
        (widget:add-events area (+ 772 (ash 1 21) (ash 1 23)))
        (connect area (make <signal> #:name "scroll-event")
                 (lambda (w e)
                   ;; The wheel: one event per notch, or per accumulated
                   ;; line of a smooth delta. `pgtk-wheel-event` answers
                   ;; #f while a smooth delta has not reached a line.
                   (let ((ev (pgtk-wheel-event d e)))
                     (when ev
                       (pgtk-enqueue! d (cons 'event-item ev)))
                     #t)))
        (connect area (make <signal> #:name "button-press-event")
                 (lambda (w e)
                   ;; The press's own position is kept, not just queued:
                   ;; the release is a *different event* when the pointer
                   ;; has moved, and that event carries both positions.
                   ;;
                   ;; **The event is made here, in the handler, and not
                   ;; when the queue is drained.** A queued event outlives
                   ;; the Gdk event it came from - that is `pgtk-key-item`'s
                   ;; own note - and a mouse item built at drain time would
                   ;; read coordinates from a freed event.
                   (let ((pixel (pgtk-event-pixel e)))
                     (set! (pgtk-press-pixel d) pixel)
                     (set! (pgtk-press-posn d) (pgtk-posn-for d e pixel))
                     (pgtk-enqueue! d (cons 'event-item
                                            (pgtk-mouse-event
                                             d e
                                             (pgtk-mouse-button-symbol
                                              'down (pgtk-event-button e))
                                             pixel))))
                   #t))
        (connect area (make <signal> #:name "button-release-event")
                 (lambda (w e)
                   ;; **Click or drag is the C's pixel test** - GNU
                   ;; Emacs's `keyboard.c:6668-6682': the release is a
                   ;; click when it is within `double-click-fuzz' pixels
                   ;; of the press in BOTH axes, strictly, and the fuzz is
                   ;; positive; otherwise it is a drag. The comparison
                   ;; here used to be cell equality, which called a click
                   ;; a drag whenever the pointer crossed a cell boundary
                   ;; - two pixels of jitter near one - and a drag never
                   ;; follows a link, so an ordinary mouse-1 click could
                   ;; do nothing at all.
                   ;;
                   ;; A release after the pointer moved is GNU Emacs's
                   ;; `drag-mouse-1', which `mouse.el:3783' binds to
                   ;; `mouse-set-region'. The position list carries the
                   ;; press's position *and* the release's, which is what
                   ;; `event-end' reads the second of.
                   ;; **"If we did not see a down before this up, ignore
                   ;; the up"** (`keyboard.c:6649'), and the stored press
                   ;; is *consumed* by the event that reads it
                   ;; (`:6592': `start_pos = *start_pos_ptr;
                   ;; *start_pos_ptr = Qnil') - a release without a press
                   ;; is dropped, which is what an up belonging to a menu
                   ;; selection is.
                   ;;
                   ;; One press is kept, not one per button (Emacs's
                   ;; `button_down_location` is indexed by button);
                   ;; nothing here holds two buttons down at once.
                   (let ((press (pgtk-press-pixel d))
                         (press-posn (pgtk-press-posn d)))
                     (set! (pgtk-press-pixel d) #f)
                     (set! (pgtk-press-posn d) #f)
                     (when press
                       (let* ((release (pgtk-event-pixel e))
                              (fuzz double-click-fuzz)
                              (xdiff (- (car release) (car press)))
                              (ydiff (- (cdr release) (cdr press)))
                              (moved? (not (and (> fuzz 0)
                                                (< (- fuzz) xdiff fuzz)
                                                (< (- fuzz) ydiff fuzz)))))
                         (pgtk-enqueue!
                          d
                          (cons 'event-item
                                (if moved?
                                    (list (pgtk-mouse-button-symbol
                                           'drag (pgtk-event-button e))
                                          press-posn
                                          (pgtk-posn-for d e release))
                                    (pgtk-mouse-event
                                     d e
                                     (pgtk-mouse-button-symbol
                                      'click (pgtk-event-button e))
                                     release))))))
                     #t)))
        ;; The pointer moving: GNU Emacs's `motion_notify_event'
        ;; (`pgtkterm.c:5943'). **It does not make a `mouse-movement'
        ;; event.** It asks `note_mouse_movement' whether the pointer has
        ;; left the glyph it was on, and if it has, records that it moved;
        ;; the event is made once, when that marker is delivered
        ;; (`pgtk-mouse-movement-event'), from the pointer's position at
        ;; that moment. A queued
        ;; event per Gtk report is what made a drag past the edge of the
        ;; window scroll a step per report and stop when the pointer
        ;; stopped: the scroll loop ends on any input at all.
        (connect area (make <signal> #:name "motion-notify-event")
                 (lambda (w e)
                   ;; **Every report is noticed.** What is gated on
                   ;; Emacs's `track-mouse` is the *Lisp event*, not the
                   ;; noticing: `note_mouse_movement` runs on every motion
                   ;; (`pgtkterm.c:5892`) and is what lights a
                   ;; `mouse-face` run under the pointer, while
                   ;; `some_mouse_moved` (`keyboard.c:1290`) answers
                   ;; nothing for a `mouse-movement` event unless the
                   ;; gesture asked for one.
                   (let ((pixel (pgtk-event-pixel e)))
                     (note-mouse-movement d (car pixel) (cdr pixel)))
                   #t))
        ;; The pointer has gone: GNU Emacs's `note_mouse_highlight
        ;; (frame, -1, -1)` (`pgtkterm.c:5945`), which clears the mouse
        ;; face of whatever window had it.
        (connect area (make <signal> #:name "leave-notify-event")
                 (lambda (w e)
                   (note-mouse-highlight
                    (or (pgtk-frame-for d) (*current-frame*)) -1 -1)
                   #t))
        ;; A size is REQUESTED, not set as a default. `set-default-size'
        ;; pins the window: Gtk then never accepts the size a compositor
        ;; tiles it to, and the compositor - handed a window it cannot
        ;; resize - scales the buffer instead, which is what stretched
        ;; text was. `window:resize' asks, so the window still starts a
        ;; sensible shape but follows whatever it is given.
        (set! (window:resizable win) #t)
        (window:resize win width height)
        ;; The allocation is read here and *kept*, because this is where
        ;; the size is known for free: `widget:get-allocated-*' costs
        ;; 3.2 ms apiece, and asking during redisplay asked again on
        ;; every frame for an answer that changes only when this signal
        ;; fires. `pgtk-allocation' answers from what is recorded here.
        ;;
        ;; **The drawing area's, not the window's.** The window now holds
        ;; a box with the menu bar above this area, so the window is
        ;; taller than the grid by the bar. What the display draws at,
        ;; and what `screen-size' counts cells in, is the area's
        ;; allocation - `FRAME_PIXEL_HEIGHT` in Emacs is the window's,
        ;; with the menu bar's rows subtracted (`frame.c`), and the
        ;; subtraction is what the box does instead.
        (connect area (make <signal> #:name "size-allocate")
                 (lambda (w rect)
                   (let ((aw (widget:get-allocated-width w))
                         (ah (widget:get-allocated-height w)))
                     (set! (pgtk-allocated-size d) (cons aw ah))
                     (pgtk-resize! d aw ah)
                     (pgtk-grow-by-menubar! d))
                   #t))
        ;; Draw again once the window has actually been mapped and
        ;; allocated: the first frame is drawn before that, and if the
        ;; window ends up a different size the editor should draw it
        ;; again at the size it really is.
        (connect win (make <signal> #:name "map-event")
                 (lambda (w e)
                   (pgtk-enqueue! d 'resize)
                   #f))
        ;; The window's focus, which the editor asks about twice: a
        ;; blinking cursor only blinks while the frame is focused - GNU
        ;; Emacs's `blink-cursor--should-blink' wants "any focused
        ;; non-TTY frame" - and an unfocused frame's cursor is drawn
        ;; hollow, as `get_window_cursor_type' does for a frame that is
        ;; not the display's highlight frame. Gtk reports both; nothing
        ;; else has to be asked.
        ;; A focus event can arrive while the window is being destroyed -
        ;; the teardown takes the focus away - and by then there is no
        ;; frame to show a cursor in. Nothing to do, and doing it anyway
        ;; is what took the editor down with a `struct-vtable' error on
        ;; `#f'.
        ;; The window system's focus events, which Emacs delivers as the
        ;; keys `(focus-in (FRAME))' and `(focus-out (FRAME))'
        ;; (`keyboard.c:6281') - and whose handlers are
        ;; `handle-focus-in'/`handle-focus-out' in `special-event-map'
        ;; (`keyboard.c:14620'). They are dispatched like any key, so a
        ;; user can rebind them, which is why they are not special-cased
        ;; here.
        (connect win (make <signal> #:name "focus-in-event")
                 (lambda (w e)
                   ;; **Select the frame this window draws**, which is what
                   ;; makes typing in a second window work: Gtk delivers
                   ;; `focus-in-event' before the keys addressed to the
                   ;; newly focused widget, so the command that follows
                   ;; acts on the right frame. Emacs does the same thing -
                   ;; its `focus-in-event' ends in
                   ;; `select-frame-set-input-focus' (`frame.el:1264').
                   (let ((f (pgtk-frame-for d)))
                     (when f (select-frame f)))
                   (when (*current-frame*) (pgtk-enqueue! d 'focus-in))
                   #f))
        ;; The window manager's request to close the frame - the X
        ;; client message `WM_DELETE_WINDOW', which Gtk delivers as
        ;; `delete-event'. Emacs's `delete_event' queues the event and
        ;; returns TRUE, so Gtk does not destroy the window: whether to
        ;; save and exit is the command loop's decision, not the
        ;; compositor's. Not answering this is what left a process with
        ;; no window running when the frame was closed.
        (connect win (make <signal> #:name "delete-event")
                 (lambda (w e)
                   (pgtk-enqueue! d 'delete-frame)
                   ;; TRUE: Gtk must not destroy the window
                   #t))
        (connect win (make <signal> #:name "focus-out-event")
                 (lambda (w e)
                   (when (*current-frame*) (pgtk-enqueue! d 'focus-out))
                   #f))
        ;; The area must not dictate the window's size: a window's
        ;; minimum size comes from its child, so a size request as large
        ;; as the window would pin it there. A one-cell request plus
        ;; expand lets the window be any size and gives the drawing area
        ;; the whole of it.
        ;;--------------------------------------------------------------
        (widget:set-size-request area 1 1)
        (set! (widget:hexpand area) #t)
        (set! (widget:vexpand area) #t)
        ;; Every repaint Gtk asks for is answered by painting our own
        ;; drawing into the context it gives us, at its size.
        (connect area (make <signal> #:name "draw")
                 (lambda (w cr) (pgtk-present! d cr) #t))
        ;; The toplevel holds the box, and the box holds the bar and the
        ;; area - `xg_create_frame_widgets`' arrangement.
        (container:add win vbox)
        ;; Key events go to the focused widget. A drawing area does not
        ;; take focus, so the window itself must - otherwise a keystroke
        ;; has nowhere to be delivered and the editor silently never
        ;; hears from the keyboard.
        (set! (widget:can-focus win) #t)
        (widget:show-all win)
        (widget:grab-focus win)
        ;; **The edit widget starts with the text cursor**, which is what
        ;; Emacs's frame records as `current_cursor` when it is made. The
        ;; first movement over the mode line changes it; without this the
        ;; pointer is Gtk's stock arrow over text until that happens.
        (display-define-frame-cursor d #f 'text)
        (*pgtk-displays* (cons d (*pgtk-displays*)))
        d))

    ;;----------------------------------------------------------------
    ;; The menu bar - gtkutil.c's widget builders over menu.c's tree
    ;;----------------------------------------------------------------
    ;;
    ;; GNU Emacs builds the bar in three steps that this keeps apart the
    ;; same way: `set_frame_menubar` fills `menu_items` from
    ;; `menu_bar_items` and digests it into a `widget_value` tree
    ;; (`menu.c`, all of it in `(schemacs menu)`), `create_menus`
    ;; turns that tree into Gtk widgets (`gtkutil.c:3405`), and
    ;; `menubar_selection_callback` turns a click back into a key
    ;; sequence (`menu.c`'s `find_and_call_menu_selection`).

    (define (pgtk-hold-widget! d w)
      ;; Keep W's proxy alive for as long as the display lives.
      ;;
      ;; **This is not tidiness; without it the bar dies at the next
      ;; GC.** A guile-gi proxy owns its GObject through a toggle
      ;; reference, so when the proxy is collected the object goes with
      ;; it *even though Gtk's container holds it* - measured under
      ;; broadway: a bar that built and activated correctly lost its
      ;; widgets to `instance with invalid (NULL) class pointer` at the
      ;; first forced collection. Emacs has no proxy, so it has no such
      ;; rule; the nearest thing here is to hold them, exactly as
      ;; `pgtk-window`/`pgtk-area` are held (and for the same reason).
      ;;
      ;; A rebuild builds *new* widgets and leaves the old ones held, so
      ;; a proxy is never released while an object is alive.
      ;;--------------------------------------------------------------
      (set! (pgtk-menubar-held d) (cons w (pgtk-menubar-held d)))
      w)

    ;;----------------------------------------------------------------
    ;; Menu widget setters through FFI
    ;;
    ;; A menu bar of a few hundred items is built with thousands of
    ;; small calls. Through guile-gi each one is a generic call that
    ;; measures about 3 ms; measured under broadway, the Magit status
    ;; buffer's added menu took 8 seconds to build, and the editor's
    ;; first bar about as long. The C functions take the widget pointer
    ;; `pgtk-widget-pointer` already hands out, so they are called
    ;; directly - the same move `gtk_widget_queue_draw`, pango and the
    ;; clipboard code already make.
    ;;----------------------------------------------------------------
    (define %gtk-menu-lib (dynamic-link "libgtk-3.so.0"))
    (define (pgtk-gtk-ffi name ret args)
      (pointer->procedure ret (dynamic-func name %gtk-menu-lib) args))
    (define %gtk-menu-item-set-label
      (pgtk-gtk-ffi "gtk_menu_item_set_label" void (list '* '*)))
    (define %gtk-label-set-text
      (pgtk-gtk-ffi "gtk_label_set_text" void (list '* '*)))
    (define %gtk-widget-set-sensitive
      (pgtk-gtk-ffi "gtk_widget_set_sensitive" void (list '* int)))
    (define %gtk-widget-set-tooltip-text
      (pgtk-gtk-ffi "gtk_widget_set_tooltip_text" void (list '* '*)))
    (define %gtk-menu-item-set-submenu
      (pgtk-gtk-ffi "gtk_menu_item_set_submenu" void (list '* '*)))
    (define %gtk-menu-shell-append
      (pgtk-gtk-ffi "gtk_menu_shell_append" void (list '* '*)))
    (define %gtk-container-add
      (pgtk-gtk-ffi "gtk_container_add" void (list '* '*)))
    (define %gtk-box-set-homogeneous
      (pgtk-gtk-ffi "gtk_box_set_homogeneous" void (list '* int)))
    (define %gtk-box-pack-start
      (pgtk-gtk-ffi "gtk_box_pack_start" void (list '* '* int int unsigned-int)))
    (define %gtk-widget-set-halign
      (pgtk-gtk-ffi "gtk_widget_set_halign" void (list '* int)))
    (define %gtk-widget-set-valign
      (pgtk-gtk-ffi "gtk_widget_set_valign" void (list '* int)))
    (define %gtk-check-menu-item-set-active
      (pgtk-gtk-ffi "gtk_check_menu_item_set_active" void (list '* int)))
    (define %gtk-radio-menu-item-join-group
      (pgtk-gtk-ffi "gtk_radio_menu_item_join_group" void (list '* '*)))

    (define (pgtk-menu-ptr w) (pgtk-widget-pointer w))
    (define (pgtk-menu-align value)
      (cond ((integer? value) value)
            (else (slot-ref value 'value))))
    (define (pgtk-menu-flag value) (if value 1 0))
    (define (pgtk-menu-text text) (string->pointer text "UTF-8"))

    (define (pgtk-widget-for-menu-item d label key)
      ;; gtkutil.c's `make_widget_for_menu_item` (`:3222`): a horizontal
      ;; box with the label and, right-aligned, the key's description.
      ;;--------------------------------------------------------------
      (let ((wbox (pgtk-hold-widget! d (make <GtkBox>)))
            (wlbl (pgtk-hold-widget! d (make <GtkLabel>)))
            (wkey (pgtk-hold-widget! d (make <GtkLabel>))))
        (%gtk-box-set-homogeneous (pgtk-menu-ptr wbox) 0)
        (%gtk-label-set-text (pgtk-menu-ptr wlbl) (pgtk-menu-text label))
        (%gtk-label-set-text (pgtk-menu-ptr wkey) (pgtk-menu-text key))
        (%gtk-widget-set-halign (pgtk-menu-ptr wlbl) 1)
        (%gtk-widget-set-valign (pgtk-menu-ptr wlbl) 3)
        (%gtk-widget-set-halign (pgtk-menu-ptr wkey) 1)
        (%gtk-widget-set-valign (pgtk-menu-ptr wkey) 3)
        (%gtk-box-pack-start (pgtk-menu-ptr wbox) (pgtk-menu-ptr wlbl) 1 1 0)
        (%gtk-box-pack-start (pgtk-menu-ptr wbox) (pgtk-menu-ptr wkey) 0 0 0)
        wbox))

    (define (pgtk-make-menu-item d label key item group)
      ;; gtkutil.c's `make_menu_item` (`:3256`): the widget for one item,
      ;; without its submenu. Answers `(WIDGET . GROUP)`, GROUP being the
      ;; radio item a following radio joins or `#f`.
      ;;--------------------------------------------------------------
      (let* ((wtoadd (and key (pgtk-widget-for-menu-item d label key)))
             (type (widget-value-button-type item))
             (w (cond
                 ((eq? type 'toggle)
                  (let ((w (pgtk-hold-widget! d (make <GtkCheckMenuItem>))))
                    (unless wtoadd (%gtk-menu-item-set-label (pgtk-menu-ptr w) (pgtk-menu-text label)))
                    (%gtk-check-menu-item-set-active (pgtk-menu-ptr w)
                                                       (pgtk-menu-flag (widget-value-selected? item)))
                    w))
                 ((eq? type 'radio)
                  (let ((w (pgtk-hold-widget! d (make <GtkRadioMenuItem>))))
                    (unless wtoadd (%gtk-menu-item-set-label (pgtk-menu-ptr w) (pgtk-menu-text label)))
                    ;; `gtk_radio_menu_item_new (group)` - joining a group
                    ;; that already has a first item is the same call.
                    (when group (%gtk-radio-menu-item-join-group (pgtk-menu-ptr w) (pgtk-menu-ptr group)))
                    (when (widget-value-selected? item)
                      (%gtk-check-menu-item-set-active (pgtk-menu-ptr w) 1))
                    w))
                 (else
                  (let ((w (pgtk-hold-widget! d (make <GtkMenuItem>))))
                    (unless wtoadd (%gtk-menu-item-set-label (pgtk-menu-ptr w) (pgtk-menu-text label)))
                    w)))))
        (when wtoadd (%gtk-container-add (pgtk-menu-ptr w) (pgtk-menu-ptr wtoadd)))
        (unless (widget-value-enabled? item)
          (%gtk-widget-set-sensitive (pgtk-menu-ptr w) 0))
        (when (widget-value-help item)
          (%gtk-widget-set-tooltip-text (pgtk-menu-ptr w)
                                        (pgtk-menu-text (widget-value-help item))))
        (cons w (if (eq? type 'radio) (or group w) #f))))

    (define *menubar-widget-sink* (make-parameter #f))
    ;; ^ Collects `(ABSOLUTE-INDEX . WIDGET)' for every menu item a build
    ;; creates inside the item being built - the menu cache's per-item
    ;; widget map (`menubar-cache.scm`). Emacs has no such table:
    ;; `widget_value.call_data` is the index there and the widget it
    ;; belongs to is the menu item itself.
    ;;
    ;; A popup's menu (`x-popup-menu`) leaves it #f, so its widgets are
    ;; not recorded as if they were the bar's.

    (define *menubar-box-sink* (make-parameter #f))
    ;; ^ Collects the call-data *box* of every item a build creates. The
    ;; cache moves a reused item's boxes when an insertion shifts its
    ;; `menu_items' index - Emacs instead rebuilds the widget with the
    ;; new index - so the activate callback must read the index from the
    ;; box, never capture the number.

    (define (pgtk-create-one-menuitem d item select-proc group)
      ;; gtkutil.c's `xg_create_one_menuitem` (`:3317`): the widget, its
      ;; tooltip, and the activate signal for a command.
      ;;--------------------------------------------------------------
      (let* ((label (or (widget-value-name item) " "))
             (key (and (string? (widget-value-key item))
                       (widget-value-key item)))
             (made (pgtk-make-menu-item d label key item group))
             (w (car made))
             (type (widget-value-button-type item))
             ;; The item's `call_data' lives in a box the cache can move:
             ;; it is the `menu_items' index (`digest_single_submenu'),
             ;; and that index changes when an earlier item is inserted.
             (box (and (integer? (widget-value-call-data item))
                       (cons (widget-value-call-data item) #f))))
        (let ((sink (*menubar-widget-sink*)))
          (when (and sink box)
            (sink (car box) w)))
        (when (and (*menubar-box-sink*) box)
          ((*menubar-box-sink*) box))
        ;; A submenu item has no command of its own; only a final item
        ;; does, which is the C's `item->call_data && !item->contents`.
        (when (and select-proc box (not (widget-value-contents item)))
          (connect w (make <signal> #:name "activate")
                   (lambda (widget)
                     ;; **A radio's deactivation emits this signal too**,
                     ;; which is `menubar_selection_callback`'s own guard
                     ;; (`xmenu.c:808`): without it the item being left
                     ;; would run its command as well.
                     (when (or (not (eq? type 'radio))
                               (check-menu-item:active widget))
                       (select-proc (car box)))
                     #f)))
        (cons w (cdr made))))

    (define (pgtk-create-menus data d select-proc topmenu menu-bar-p)
      ;; gtkutil.c's `create_menus` (`:3405`): one menu shell for DATA,
      ;; recursing into every item that has contents. TOPMENU is an
      ;; existing shell to append to, or `#f` to make one.
      ;;--------------------------------------------------------------
      (let ((wmenu (or topmenu
                       (pgtk-hold-widget! d (if menu-bar-p
                                                (make <GtkMenuBar>)
                                                (make <GtkMenu>))))))
        ;; A *submenu* takes the bar's colours too; the bar itself got its
        ;; class when the window was made (`pgtk-open-window`).
        (unless (or topmenu menu-bar-p)
          (pgtk-style-menu-widget! d wmenu #f))
        (let loop ((item data) (group #f))
          (cond
           ((not item) wmenu)
           ((menu-separator-name? (widget-value-name item))
            (%gtk-menu-shell-append (pgtk-menu-ptr wmenu)
                                    (pgtk-menu-ptr
                                     (pgtk-hold-widget!
                                      d (make <GtkSeparatorMenuItem>))))
            (loop (widget-value-next item) #f))
           (else
            (let* ((made (pgtk-create-one-menuitem d item select-proc group))
                   (w (car made)))
              ;; "Create a possibly empty submenu for menu bar items,
              ;; since some themes don't highlight items correctly
              ;; without it" - the C's own note.
              (when (or (widget-value-contents item) menu-bar-p)
                (%gtk-menu-item-set-submenu
                 (pgtk-menu-ptr w)
                 (pgtk-menu-ptr (pgtk-create-menus (widget-value-contents item)
                                                   d select-proc #f #f))))
              (%gtk-menu-shell-append (pgtk-menu-ptr wmenu) (pgtk-menu-ptr w))
              (loop (widget-value-next item) (cdr made))))))))


    ;;----------------------------------------------------------------
    ;; The tool bar - gtkutil.c's `update_frame_tool_bar` (`:5843`)
    ;;----------------------------------------------------------------
    ;;
    ;; GNU Emacs's Gtk build has a real `GtkToolbar` (`xg_create_tool_bar`,
    ;; `:5524`), and this is the same arrangement: an ordinary widget
    ;; packed into the frame's box after the menu bar, filled from
    ;; `f->tool_bar_items` - the vector `update_tool_bar` (`xdisp.c`,
    ;; `update-tool-bar`) fills from `tool-bar-items` (`keyboard.c`) and
    ;; `tool-bar-map` (`tool-bar.el`). Nothing of it is drawn by the
    ;; redisplay; the terminal front end has no tool bar at all, as
    ;; `emacs -nw` has none in a Gtk build.

    (define (pgtk-hold-toolbar-widget! d w)
      ;; `pgtk-hold-widget!`'s rule, for the tool bar's proxies - and one
      ;; thing more.
      ;;
      ;; **A guile-gi proxy is not a strong reference to its GObject.**
      ;; While a widget is in Gtk's container the container's reference
      ;; keeps it alive; a button that leaves the bar - the main bar's
      ;; buttons while isearch shows its own - has no reference left and
      ;; is destroyed underneath the live proxy, which then passes
      ;; `GTK_IS_TOOL_ITEM`'s assertion only by accident and fails
      ;; `gtk_toolbar_insert` (measured: the cached button's class reads
      ;; fine in Scheme and every C call on it is a Gtk-CRITICAL). The
      ;; tooltip label hit this first and is pinned with `g_object_ref`
      ;; (`gtkutil.c:861'); a pooled button needs the same. One ref per
      ;; widget is never dropped: the pool is the bar's, and the display
      ;; outlives it.
      ;;--------------------------------------------------------------
      (when w
        (g-object-ref (slot-ref w 'value)))
      (set! (pgtk-toolbar-held d) (cons w (pgtk-toolbar-held d)))
      w)

    (define (pgtk-tool-bar-selection! d key)
      ;; gtkutil.c's `xg_tool_bar_callback` (`:5344`): the clicked
      ;; button's item key becomes a key *sequence* - the C's
      ;; `TOOL_BAR_EVENT`, which `make_lispy_event` turns into
      ;; `(KEY (FRAME tool-bar))` and `read_key_sequence` expands into
      ;; the fake prefix `tool-bar` followed by the event. Emacs puts one
      ;; event in the keyboard buffer; this front end has no
      ;; `read_key_sequence` of its own here, so the two keys are queued
      ;; separately, exactly as a fast typist's chord arrives.
      ;;
      ;; **The modifiers are not carried**: the C stores the button
      ;; press's Shift/Control state and applies it to the key. Nothing
      ;; here reads them.
      ;;--------------------------------------------------------------
      (pgtk-enqueue! d (cons 'tool-bar-event 'tool-bar))
      (pgtk-enqueue! d (cons 'tool-bar-event key)))

    (define (pgtk-toolbar-icon-size tb)
      ;; `gtk_toolbar_get_icon_size` (`GTK_ICON_SIZE_LARGE_TOOLBAR` by
      ;; default). guile-gi answers the enum as a wrapper whose `value`
      ;; slot is the integer the `GtkImage` constructor wants.
      ;;--------------------------------------------------------------
      (let ((size (toolbar:get-icon-size tb)))
        (if (integer? size) size (slot-ref size 'value))))

    (define (pgtk-theme-icon-name tb names)
      ;; `find_icon_from_name`'s search (`gtkutil.c:5962`) without making
      ;; the image: a name beginning `n:` is a themed icon name, and any
      ;; other name is tried as one too (Gtk3 has no stock items left, so
      ;; `gtk_icon_theme_has_icon` is the only test). Answers the first
      ;; name the theme has, or #f.
      ;;
      ;; **The name, not the widget**, because `update_frame_tool_bar`
      ;; decides whether a button is stale from the icon's *name*
      ;; (`xg_tool_item_stale_p`), so the search and the `GtkImage` are
      ;; two steps here as they are there.
      ;;--------------------------------------------------------------
      (let* ((theme (icon-theme:get-for-screen (widget:get-screen tb)))
             (names (if (string? names) (list names) names)))
        (let loop ((rest names))
          (cond
           ((null? rest) #f)
           ((not (string? (car rest))) (loop (cdr rest)))
           (else
            (let* ((raw (car rest))
                   (named? (and (> (string-length raw) 2)
                                (char=? (string-ref raw 0) #\n)
                                (char=? (string-ref raw 1) #\:)))
                   (icon (if named? (substring raw 2) raw)))
              (if (icon-theme:has-icon? theme icon)
                  icon
                  (loop (cdr rest)))))))))

    (define (pgtk-icon-from-theme d tb names)
      ;; The themed `GtkImage` for the first name the theme has, or #f so
      ;; the caller falls back to the XPM Emacs ships. The first name the
      ;; theme has is the button's image because that is what real Emacs
      ;; draws (see `pgtk-toolbar-image-spec`); this is the widget half.
      ;;--------------------------------------------------------------
      (let ((icon (pgtk-theme-icon-name tb names)))
        (and icon
             (pgtk-hold-toolbar-widget!
              d (image:new-from-icon-name icon (pgtk-toolbar-icon-size tb))))))

    (define (pgtk-toolbar-image-descriptor tb image)
      ;; The theme-resolved form of one *chosen* tool-bar image - the
      ;; `gtkutil.c:5904` order: the desktop icon first, the XPM file as
      ;; the fallback. Which of an item's four images is chosen is
      ;; `toolbar-item-image-choice`'s (`toolbar-cache.scm`), because it
      ;; is part of what makes two builds the same button; this turns the
      ;; choice into the descriptor the widget builder uses.
      ;;--------------------------------------------------------------
      (let ((file (and (pair? image) (image-property image ':file))))
        (and file
             (or (let ((icon (pgtk-theme-icon-name tb (x-gtk-map-stock file))))
                   (and icon (cons 'icon icon)))
                 (cons 'file file)))))

    (define (pgtk-toolbar-image-widget d tb descriptor)
      ;; The `GtkImage' for a descriptor - `gtk_image_new_from_icon_name'
      ;; or the XPM read by GdkPixbuf, as `update_frame_tool_bar` makes
      ;; it (`gtkutil.c:6062`). Every proxy is held for the display's
      ;; life; see `pgtk-hold-toolbar-widget!`.
      ;;--------------------------------------------------------------
      (case (car descriptor)
        ((icon)
         (pgtk-hold-toolbar-widget!
          d (image:new-from-icon-name (cdr descriptor)
                                      (pgtk-toolbar-icon-size tb))))
        ((file)
         (let ((w (pgtk-hold-toolbar-widget! d (make <GtkImage>))))
           (guard (e (else #f))
             (image:set-from-file w (cdr descriptor))
             w)))))

    ;;----------------------------------------------------------------
    ;; The desktop's tool bar style - `xsettings.c`'s GSettings half
    ;;
    ;; Emacs's `tool-bar-get-system-style` asks the toolkit build what
    ;; the desktop's `toolbar-style` is, and that answer is what puts a
    ;; text label beside the icons: a GNOME-style desktop usually sets
    ;; `both-horiz`. `xsettings.c` reads it through GSettings, schema
    ;; `org.gnome.desktop.interface` (`:227`), key `toolbar-style`
    ;; (`:228`), mapping "both" -> `both`, "both-horiz" -> `both-horiz`,
    ;; "icons" -> `image`, "text" -> `text` (`map_tool_bar_style`,
    ;; `:150`).
    ;;----------------------------------------------------------------

    (define *pgtk-gsettings* #f)
    ;; ^ Emacs's single `gsettings_client` (`xsettings.c:239`), made on
    ;; first use and kept. Reading it on every redisplay would cross
    ;; guile-gi for a setting that changes about never.

    (define (pgtk-settings-schema-has-key? schema-id key)
      ;; Emacs's `xg_settings_key_valid_p` (`xsettings.c:242`): the
      ;; schema exists and holds the key. `g_settings_new` *aborts* on a
      ;; schema that is not installed, so this check is what keeps the
      ;; read safe on a machine with no GNOME schemas.
      ;;--------------------------------------------------------------
      (guard (e (else #f))
        (let* ((source (settings-schema-source:get-default))
               (schema (settings-schema-source:lookup source schema-id #t)))
          (and schema (settings-schema:get-key schema key) #t))))

    (define (%map-tool-bar-style value)
      ;; `map_tool_bar_style` (`xsettings.c:150`): the desktop's four
      ;; strings to Emacs's style symbols; anything else is nil, which
      ;; lets `tool-bar-get-system-style` fall back to `image`.
      ;;--------------------------------------------------------------
      (cond ((equal? value "both") 'both)
            ((equal? value "both-horiz") 'both-horiz)
            ((equal? value "icons") 'image)
            ((equal? value "text") 'text)
            (else #f)))

    (define %pgtk-tool-bar-style #f)
    ;; ^ Emacs's `current_tool_bar_style` (`xsettings.c:1005`): the
    ;; desktop's answer, read once and kept.
    ;;
    ;; **Cached, because reading it crosses guile-gi** (~3.5 ms on this
    ;; machine, the cost `pgtk-set-frame-menubar`'s note measured) and
    ;; the bar is rebuilt on every keystroke that forces the mode line -
    ;; which a search does on every key. Emacs caches it for the same
    ;; reason and refreshes it from its settings listener
    ;; (`store_tool_bar_style_changed`, `xsettings.c:176`), which is
    ;; what the `changed` handler below is.
    (define %pgtk-tool-bar-style-known? #f)

    (define (%pgtk-refresh-tool-bar-style!)
      ;; Read the desktop's `toolbar-style` into the cache. The one
      ;; place that pays the crossing: the first question, and a desktop
      ;; that changed its mind.
      ;;--------------------------------------------------------------
      (set! %pgtk-tool-bar-style-known? #t)
      (set! %pgtk-tool-bar-style
            (and *pgtk-gsettings*
                 (%map-tool-bar-style
                  (guard (e (else #f))
                    (settings:get-string *pgtk-gsettings* "toolbar-style"))))))

    (define (pgtk-tool-bar-system-style)
      ;; This front end's answer to `tool-bar-get-system-style`: the
      ;; desktop's `toolbar-style`, or #f when there is no such schema
      ;; or key (which is Emacs's nil `current_tool_bar_style`).
      ;;--------------------------------------------------------------
      (unless %pgtk-tool-bar-style-known?
        (when (and (not *pgtk-gsettings*)
                   (pgtk-settings-schema-has-key? "org.gnome.desktop.interface"
                                                  "toolbar-style"))
          (set! *pgtk-gsettings*
                (settings:new "org.gnome.desktop.interface"))
          ;; `store_tool_bar_style_changed` has consumers: the style
          ;; changes live, and `dynamic-setting.el:85` answers a
          ;; `tool-bar-style` change with `(force-mode-line-update t)`.
          (connect *pgtk-gsettings* (make <signal> #:name "changed")
                   (lambda (settings key)
                     (when (equal? key "toolbar-style")
                       (%pgtk-refresh-tool-bar-style!)
                       (force-mode-line-update #t))
                     #f)))
        (%pgtk-refresh-tool-bar-style!))
      %pgtk-tool-bar-style)

    (*tool-bar-system-style-function* pgtk-tool-bar-system-style)

    (define (pgtk-make-tool-item d key help image label horiz text-image)
      ;; gtkutil.c's `xg_make_tool_item` (`:5600`): a `GtkToolItem`
      ;; holding an event box - "here so we can have tooltips on
      ;; disabled items" - a relief-less button, and a box with the
      ;; image and the label. The click's callback carries the item's
      ;; key, which is the C's `client_data` index answered by the same
      ;; item in `f->tool_bar_items`.
      ;;
      ;; **The box follows the style**: horizontal for `both-horiz` and
      ;; `text-image-horiz`, vertical otherwise, and `text-image-horiz`
      ;; puts the image *after* the label (`gtk_box_new (horiz ?
      ;; HORIZONTAL : VERTICAL, 0)` and the two `wimage` packs). The
      ;; image and label expand and fill, as the C's
      ;; `gtk_box_pack_start (..., TRUE, TRUE, 0)` does.
      ;;--------------------------------------------------------------
      (let* ((ti (pgtk-hold-toolbar-widget! d (make <GtkToolItem>)))
             (wevent (pgtk-hold-toolbar-widget! d (make <GtkEventBox>)))
             (wb (pgtk-hold-toolbar-widget! d (make <GtkButton>)))
             (vb (pgtk-hold-toolbar-widget! d (make <GtkBox>)))
             (wl (and label (> (string-length label) 0)
                      (pgtk-hold-toolbar-widget! d (make <GtkLabel>)))))
        (orientable:set-orientation
         vb (symbol->enum <GtkOrientation>
                          (if horiz 'horizontal 'vertical)))
        (box:set-homogeneous vb #f)
        (button:set-relief wb (symbol->enum <GtkReliefStyle> 'none))
        (widget:set-focus-on-click wb #f)
        (when (and image (not text-image))
          (box:pack-start vb image #t #t 0))
        (when wl
          (label:set-text wl label)
          (box:pack-start vb wl #t #t 0))
        (when (and image text-image)
          (box:pack-start vb image #t #t 0))
        (container:add wb vb)
        (container:add wevent wb)
        (container:add ti wevent)
        (tool-item:set-homogeneous ti #f)
        (when help (widget:set-tooltip-text wevent help))
        (connect wb (make <signal> #:name "clicked")
                 (lambda (widget)
                   (pgtk-tool-bar-selection! d key)
                   #f))
        ;; The label widget is answered as well because `xg_tool_item_stale_p`
        ;; sets a changed label's text on the existing widget rather than
        ;; recreating the button (`gtkutil.c:6170`).
        (list ti wb wl)))

    (define (pgtk-ensure-toolbar! d)
      ;; `xg_create_tool_bar` (`gtkutil.c:5524`) and `xg_pack_tool_bar`
      ;; (`:5468`): make the bar once and pack it where
      ;; `tool-bar-position` says - after the menu bar for `top`, last
      ;; for `bottom`.
      ;;
      ;; **`left` and `right` are not carried.** Emacs packs them into an
      ;; inner horizontal box (`x->hbox_widget`) that this front end's
      ;; window does not have; they fall back to the top, and the
      ;; departure is named here and in DEPARTURES.md.
      ;;--------------------------------------------------------------
      (or (pgtk-toolbar d)
          (let* ((frame (pgtk-frame-for d))
                 (pos (or (and frame (frame-parameter frame 'tool-bar-position))
                          'top))
                 (tb (pgtk-hold-toolbar-widget! d (make <GtkToolbar>)))
                 (vbox (pgtk-vbox d)))
            (widget:set-name tb "emacs-toolbar")
            (toolbar:set-style tb (symbol->enum <GtkToolbarStyle> 'icons))
            ;; The class the CSS rules are written against, and the
            ;; provider that carries them - added to the toolbar's own
            ;; context as the menus' is (`pgtk-style-menu-widget!`), so a
            ;; reload of the provider repaints it.
            (pgtk-menubar-ensure-screen! d)
            (style-context:add-class (widget:get-style-context tb)
                                     "schemacs-toolbar")
            (box:pack-start vbox tb #f #f 0)
            (when (not (eq? pos 'bottom))
              (box:reorder-child vbox tb 1))
            ;; gtkutil.c's `tb_size_cb` (`:5508`): "When tool bar is
            ;; created it has one preferred size. But when size is
            ;; allocated between widgets, it may get another. So we must
            ;; update size hints if tool bar size changes." The callback
            ;; is what keeps `adjust_frame_size` in step; it is also why
            ;; nothing has to ask the toolbar its height on every
            ;; redisplay, which measured at ~9.5 ms a call.
            (connect tb (make <signal> #:name "size-allocate")
                     (lambda (w rect)
                       (pgtk-grow-by-toolbar! d)
                       #t))
            (set! (pgtk-toolbar d) tb)
            (set! (pgtk-toolbar-hidden? d) #t)
            tb)))

    (define (pgtk-hide-toolbar! d)
      ;; `free_frame_tool_bar`'s visible half (`gtkutil.c:6206`): take
      ;; the bar out of the layout. Emacs destroys and repacks the
      ;; widget; hiding it does the same to the frame's rows and keeps
      ;; the object for the next `tool-bar-mode 1`.
      ;;--------------------------------------------------------------
      (let ((tb (pgtk-toolbar d)))
        (when (and tb (not (pgtk-toolbar-hidden? d)))
          (set! (pgtk-toolbar-hidden? d) #t)
          (set! (pgtk-toolbar-height d) 0)
          (widget:hide tb))))

    (define (pgtk-same-widget-list? a b)
      ;; Whether two lists of widget proxies wrap the same GObjects, in
      ;; the same order.
      ;;
      ;; **`eq?` cannot answer it.** `container:get-children` builds a
      ;; *fresh proxy* for every child on every call - measured: two
      ;; calls, thirteen buttons, `eq?` false for all thirteen - so a
      ;; bar that already shows exactly these widgets looked different
      ;; every time, and every apply removed and re-inserted all of
      ;; them: 13 `container:remove` + 13 `toolbar:insert` crossings, a
      ;; click's whole menu-bar-and-tool-bar refill, measured at ~0.6 s.
      ;; The proxies' `value` slots are the pointers guile-gi hands the
      ;; C functions, and those are the same object's address.
      ;;--------------------------------------------------------------
      (and (= (length a) (length b))
           (let loop ((a a) (b b))
             (or (null? a)
                 (and (= (pointer-address (slot-ref (car a) 'value))
                         (pointer-address (slot-ref (car b) 'value)))
                      (loop (cdr a) (cdr b)))))))

    (define (pgtk-toolbar-set-children! tb widgets)
      ;; Put WIDGETS in the toolbar, in order - the `set-children' half of
      ;; `(schemacs ui gtk toolbar-cache)`'s builder. A bar that already
      ;; shows exactly these widgets costs one `get-children' and nothing
      ;; else, which is what an enabled flag patched in place comes back
      ;; with. Otherwise every old child is taken out (a `GtkToolItem`
      ;; cannot be inserted while it is still parented) and the new list
      ;; appended in order.
      ;;
      ;; **A reused button needs no index.** Its click closure carries
      ;; the item's key (`pgtk-make-tool-item`), where the C stores the
      ;; item's index in `f->tool_bar_items` as the callback's
      ;; `client_data` (`gtkutil.c:6130`) - so the C must rebuild a
      ;; button whose item moved, and this cache need not.
      ;;--------------------------------------------------------------
      (let ((current (container:get-children tb)))
        (unless (pgtk-same-widget-list? current widgets)
          (for-each (lambda (w) (container:remove tb w)) current)
          (for-each (lambda (w) (toolbar:insert tb w -1)) widgets))))

    (define (pgtk-toolbar-builder d tb)
      ;; The Gtk half of `toolbar-cache.scm`'s builder interface - the
      ;; procedures its reconciliation calls. A descriptor's payload is
      ;; `(KEY TYPE CHOSEN-IMAGE LABEL HELP HORIZ TEXT-IMAGE ENABLED)`,
      ;; the values `update_frame_tool_bar` reads from the vector.
      ;;--------------------------------------------------------------
      (make-toolbar-builder
       ;; make-item: (WIDGET BUTTON LABEL)
       (lambda (data)
         (let ((key (list-ref data 0))
               (type (list-ref data 1))
               (chosen (list-ref data 2))
               (label (list-ref data 3))
               (help (list-ref data 4))
               (horiz (list-ref data 5))
               (text-image (list-ref data 6))
               (enabled (list-ref data 7)))
           (if (eq? type #t)
               (let ((ti (pgtk-hold-toolbar-widget!
                          d (make <GtkSeparatorToolItem>))))
                 (list ti #f #f))
               (let* ((descriptor (and chosen
                                       (pgtk-toolbar-image-descriptor tb chosen)))
                      (image (and descriptor
                                  (pgtk-toolbar-image-widget d tb descriptor)))
                      (made (pgtk-make-tool-item d key help image label
                                                 horiz text-image))
                      (ti (list-ref made 0))
                      (wb (list-ref made 1))
                      (wl (list-ref made 2)))
                 (widget:set-sensitive wb (if enabled #t #f))
                 (list ti wb wl)))))
       ;; set-enabled
       (lambda (button value) (widget:set-sensitive button (if value #t #f)))
       ;; set-children
       (lambda (bar widgets) (pgtk-toolbar-set-children! bar widgets))))

    (define (pgtk-grow-by-toolbar! d)
      ;; `adjust_frame_size (f, -1, -1, 2, false, Qtool_bar_lines)`
      ;; (`gtkutil.c:6228`): the widget's height is added to the window's
      ;; so the text grid keeps its rows - once per change of the bar's
      ;; own height, so the resize it causes cannot ask again.
      ;;--------------------------------------------------------------
      (let ((tb (pgtk-toolbar d))
            (win (pgtk-window d)))
        (when (and tb win (not (pgtk-toolbar-hidden? d)))
          (let ((h (widget:get-allocated-height tb)))
            (when (and h (>= h 0) (not (= h (pgtk-toolbar-height d))))
              (set! (pgtk-toolbar-height d) h)
              (let ((alloc (pgtk-allocation d)))
                (when alloc
                  (window:resize win (car alloc) (+ (cdr alloc) h)))))))))

    (define (pgtk-set-frame-toolbar d)
      ;; GNU Emacs's `update_frame_tool_bar` (`gtkutil.c:5843`): make the
      ;; bar from `f->tool_bar_items`, bring it up to date when that
      ;; vector - or the desktop's style - has changed, take it down when
      ;; there is nothing to show or `tool-bar-lines` is 0.
      ;;
      ;; **`tool-bar-lines` is read before the comparison**, as
      ;; `pgtk_set_tool_bar_lines` reads it: turning the bar off sets the
      ;; parameter on every frame, and that does not go through the
      ;; item vector.
      ;;
      ;; The update itself is `toolbar-cache.scm`'s, the same core the
      ;; menu bar's cache uses: an unchanged vector costs one `equal?`,
      ;; an enabled flag moving patches the buttons that are there, and
      ;; anything else reconciles item by item - a tool bar that has
      ;; been off the screen (isearch's, or the main one while isearch
      ;; was showing) comes back from the cache's pool with its widgets
      ;; already built.
      ;;--------------------------------------------------------------
      (let ((frame (pgtk-frame-for d)))
        (when (and frame (pgtk-vbox d))
          ;; The bar shares the menu bar's `mode-line` colours - the
          ;; same provider and the same reload-on-change check, run here
          ;; too because the menu bar can be off while the tool bar is
          ;; on (`menu-bar-mode -1`).
          (pgtk-theme-menubar! d)
          (let ((lines (%frame-tool-bar-lines frame)))
            (if (or (= lines 0)
                    (= 0 (frame-tool-bar-items-used frame)))
                (pgtk-hide-toolbar! d)
                (let* ((tb (pgtk-ensure-toolbar! d))
                       (items (frame-tool-bar-items frame))
                       (style (tool-bar-get-system-style))
                       (cache (pgtk-toolbar-cache d)))
                  ;; `tbinfo->last_tool_bar`'s comparison
                  ;; (`gtkutil.c:5919`): unchanged items and an unchanged
                  ;; **style**. "Are we up to date?" tests `Fequal
                  ;; (tbinfo->style, style)` beside the item vector, and
                  ;; that is why a desktop that changes its
                  ;; `toolbar-style` live gets rebuilt buttons: the
                  ;; labels and the box orientation are decided at fill
                  ;; time, not in the vector.
                  (if (toolbar-cache-current? cache style items)
                      ;; Current. A bar that was taken down is shown
                      ;; again as it stands - its buttons are still its
                      ;; children.
                      (when (pgtk-toolbar-hidden? d)
                        (set! (pgtk-toolbar-hidden? d) #f)
                        (widget:show-all tb)
                        (pgtk-grow-by-toolbar! d))
                      (let ((cache* (toolbar-cache-apply
                                     cache style items tb
                                     (pgtk-toolbar-builder d tb))))
                        (set! (pgtk-toolbar-cache d) cache*)
                        (set! (pgtk-toolbar-hidden? d) #f)
                        (widget:show-all tb)
                        ;; The C's `if (xg_update_tool_bar_sizes (f))
                        ;; adjust_frame_size (...)` at the end of
                        ;; `update_frame_tool_bar`. It runs here, when the
                        ;; bar was (re)built or shown - not on every
                        ;; redisplay; `tb_size_cb` above catches the later
                        ;; allocation changes.
                        (pgtk-grow-by-toolbar! d)))))))))

    ;;----------------------------------------------------------------
    ;; Popup menus - `pgtk_menu_show` (`pgtkmenu.c:588`)
    ;;----------------------------------------------------------------
    ;;
    ;; The other half of the menu machinery: a menu that is not part of
    ;; the bar - `x-popup-menu` from Lisp, `popup-menu`, a major mode's
    ;; context menu. Emacs builds a `widget_value` tree from
    ;; `menu_items`, turns it into a `GtkMenu`, pops it up at the given
    ;; place, and runs its own little event loop until an item is
    ;; activated or the menu is dismissed. The answer is the selected
    ;; item's *index* in `menu_items`, which is then walked back to the
    ;; entry - the key sequence, for a keymap menu - that `popup-menu`
    ;; looks up and runs.
    ;;--------------------------------------------------------------

    (define *pgtk-popup-selection* (make-parameter #f))
    (define *pgtk-popup-active* (make-parameter #f))

    (define *pgtk-popup-depth* 0)
    ;; ^ How many of *our* popup menus are up, counted like GNU Emacs's
    ;; `popup_activated_flag` (`pgtkmenu.c:100`, `popup_widget_loop`).
    ;; **A queued key must not be dispatched while it is non-zero.**
    ;; Selecting an item enqueues the key events the item stands for
    ;; (`pgtk-menu-selection!`); the command loop's reader is the thing
    ;; that runs them, and Emacs's reader cannot run while
    ;; `popup_widget_loop` is pumping Gtk. Here the after-redisplay drain
    ;; *can* - the cursor-blink timer repaints inside that loop - and
    ;; running an item's command there rebuilt the menu bar while Gtk was
    ;; still unmapping the menu that was popped from it: "Tried to unmap
    ;; the parent of a popup". The drain asks this counter.
    ;; ^ `pgtkmenu.c`'s `menu_item_selection` and `popup_activated_flag`
    ;; (`:70`, `:74`). Parameters because that is this tree's spelling of
    ;; the C's statics.

    ;; `create_and_show_popup_menu`'s anchor gravity, `GDK_GRAVITY_NORTH_WEST`
    ;; (`gdktypes.h:703`): the rectangle's upper-left corner is where the
    ;; menu's upper-left corner goes.
    (define GDK-GRAVITY-NORTH-WEST 1)

    ;; `gtk_main_iteration` and the popup functions are called through
    ;; `dynamic-func`, the same way the selections at the end of this
    ;; file are: guile-gi's own `menu:popup-at-*` generics take a
    ;; `GdkRectangle` it made, and the rectangle here is a C struct.
    (define gtk-popup-lib (dynamic-link "libgtk-3.so.0"))

    (define (pgtk-popup-fn name ret args)
      (pointer->procedure ret (dynamic-func name gtk-popup-lib) args))

    (define gtk-main-iteration
      (pgtk-popup-fn "gtk_main_iteration" int '()))
    ;; `gtk_events_pending` is what `menubar_selection_callback` spins on
    ;; (`xmenu.c:820`) to push Gtk's buffered menu teardown out before the
    ;; selection becomes a key.
    (define gtk-events-pending
      (pgtk-popup-fn "gtk_events_pending" int '()))
    (define gtk-menu-popup-at-pointer
      (pgtk-popup-fn "gtk_menu_popup_at_pointer" void (list '* '*)))
    (define gtk-menu-popup-at-rect
      (pgtk-popup-fn "gtk_menu_popup_at_rect" void
                     (list '* '* '* int int '*)))
    (define gtk-widget-get-mapped
      (pgtk-popup-fn "gtk_widget_get_mapped" int (list '*)))
    (define gtk-widget-get-window
      (pgtk-popup-fn "gtk_widget_get_window" '* (list '*)))
    (define gtk-widget-destroy
      (pgtk-popup-fn "gtk_widget_destroy" void (list '*)))
    ;; **`widget:queue-draw` through the C function instead of the
    ;; binding.** It is the last call of every redisplay (`flush-display!`)
    ;; and guile-gi's route to it costs 3.6 ms per call on this machine -
    ;; measured in a live window, against 0.0003 ms for the C function
    ;; itself - so a keystroke paid 3.6 ms to ask for one repaint. Nothing
    ;; about the call is a marshalling problem: it takes the widget and
    ;; returns void, and the pointer `pgtk-widget-pointer' hands over is
    ;; the same one guile-gi's proxy holds. See `pgtk-set-frame-menubar`
    ;; for the other half of that keystroke.
    (define gtk-widget-queue-draw
      (pgtk-popup-fn "gtk_widget_queue_draw" void (list '*)))

    (define (pgtk-widget-pointer w)
      ;; guile-gi's proxy for a GObject is a `<GFundamental>`, whose
      ;; `value` slot is the pointer the C functions take - the same slot
      ;; `(gi oop)`'s own `type-peek-object` reads. Nothing else in
      ;; guile-gi hands it out, which is why this is here.
      ;;--------------------------------------------------------------
      (slot-ref w 'value))

    (define (pgtk-popup-build-tree flags title)
      ;; `pgtk_menu_show`'s tree loop (`pgtkmenu.c:616-771`): "Create a
      ;; tree of widget_value objects representing the panes and their
      ;; items."
      ;;
      ;; It is `digest_single_submenu` (`menu.c:619`) with the popup's
      ;; own rules: a pane becomes a submenu only when it has a name and
      ;; the menu is *not* a keymap menu, and the title is prepended with
      ;; two separators beneath it.
      ;;--------------------------------------------------------------
      (let* ((items (menu-items))
             (used (menu-items-used))
             (root (make-widget-value "menu" #f #t #f))
             (save-wv #f)
             (prev-wv #f)
             (first-pane #t)
             (submenu-stack '()))
        (set!widget-value-button-type root 'none)
        (let loop ((i 0))
          (when (< i used)
            (let ((slot (vector-ref items i)))
              (cond
               ;; A submenu opens.
               ((not slot)
                (set! submenu-stack (cons save-wv submenu-stack))
                (set! save-wv prev-wv)
                (set! prev-wv #f)
                (set! first-pane #t)
                (loop (+ i 1)))
               ;; A submenu closes.
               ((eq? slot 'lambda)
                (set! prev-wv save-wv)
                (set! save-wv (car submenu-stack))
                (set! submenu-stack (cdr submenu-stack))
                (set! first-pane #f)
                (loop (+ i 1)))
               ;; A pane inside a submenu is skipped.
               ((and (eq? slot #t) (pair? submenu-stack))
                (loop (+ i menu-items-pane-length)))
               ;; "Ignore a nil in the item list. It's meaningful only
               ;; for dialog boxes."
               ((eq? slot 'quote)
                (loop (+ i 1)))
               ;; A new pane.
               ((eq? slot #t)
                (let* ((pane-name (vector-ref items (+ i menu-items-pane-name)))
                       (pane-string (or pane-name "")))
                  ;; "If there is just one top-level pane, put all its
                  ;; items directly under the top-level menu."
                  (when (= 1 (menu-items-n-panes))
                    (set! pane-string ""))
                  ;; "If the pane has a meaningful name, make the pane a
                  ;; top-level menu item with its items as a submenu
                  ;; beneath it."
                  (if (and (eqv? 0 (logand flags MENU-KEYMAPS))
                           (not (string=? pane-string "")))
                      (let ((wv (make-widget-value pane-string #f #t #f)))
                        (if save-wv
                            (set!widget-value-next save-wv wv)
                            (set!widget-value-contents root wv))
                        (set!widget-value-button-type wv 'none)
                        (set! save-wv wv)
                        (set! prev-wv #f))
                      (when first-pane
                        (set! save-wv root)
                        (set! prev-wv #f)))
                  (set! first-pane #f)
                  (loop (+ i menu-items-pane-length))))
               ;; An item within the current pane.
               (else
                (let* ((item-name (vector-ref items (+ i menu-items-item-name)))
                       (enable (vector-ref items (+ i menu-items-item-enable)))
                       (descrip (vector-ref items
                                            (+ i menu-items-item-equiv-key)))
                       (def (vector-ref items (+ i menu-items-item-definition)))
                       (type (vector-ref items (+ i menu-items-item-type)))
                       (selected (vector-ref items
                                             (+ i menu-items-item-selected)))
                       (help (vector-ref items (+ i menu-items-item-help)))
                       (wv (make-widget-value item-name #f (%menu-flag-set? enable)
                                              (and (string? help) help))))
                  (if prev-wv
                      (set!widget-value-next prev-wv wv)
                      (when save-wv (set!widget-value-contents save-wv wv)))
                  (when (string? descrip)
                    (set!widget-value-key wv descrip))
                  ;; "If this item has a null value, make the call_data
                  ;; null so that it won't display a box when the mouse
                  ;; is on it."
                  (when def
                    (set!widget-value-call-data wv i))
                  (set!widget-value-button-type
                   wv (cond ((not type) 'none)
                            ((eq? type ':toggle) 'toggle)
                            ((eq? type ':radio) 'radio)
                            (else (error "bad button type" type))))
                  (set!widget-value-selected! wv (%menu-flag-set? selected))
                  (set! prev-wv wv)
                  (loop (+ i menu-items-item-length))))))))
        ;; "Deal with the title, if it is non-nil."
        (when title
          (let ((sep1 (make-widget-value "--" #f #f #f))
                (sep2 (make-widget-value "--" #f #f #f))
                ;; **The title is insensitive.** The C's
                ;; `make_widget_value (title, NULL, true, Qnil)`
                ;; (`pgtkmenu.c:759`) makes it *enabled*, but it gets no
                ;; activate handler (`xg_create_one_menuitem` connects
                ;; one only for `item->call_data`): a click on it closes
                ;; the menu with no selection, which `pgtk_menu_show`
                ;; turns into a Cancel - `Quit` in the echo area - and a
                ;; real Emacs on this desktop draws the title greyed and
                ;; does not let it be chosen. Insensitive is that
                ;; behaviour on this toolkit.
                (wv-title (make-widget-value title #f #f #f)))
            (set!widget-value-next sep2 (widget-value-contents root))
            (set!widget-value-next sep1 sep2)
            (set!widget-value-button-type wv-title 'none)
            (set!widget-value-next wv-title sep1)
            (set!widget-value-contents root wv-title)))
        root))

    (define (pgtk-popup-deactivate . _)
      ;; `popup_deactivate_callback` (`pgtkmenu.c:105`): the menu was
      ;; dismissed - Escape, a click elsewhere - so the loop ends with no
      ;; selection.
      ;;--------------------------------------------------------------
      (*pgtk-popup-active* #f))

    (define (pgtk-popup-selected call-data)
      ;; `popup_selection_callback` (`pgtkmenu.c:117`): "Treat the
      ;; pointer as an integer. There's no problem as long as pointers
      ;; have enough bits to hold small integers."
      ;;--------------------------------------------------------------
      (*pgtk-popup-selection* call-data)
      (*pgtk-popup-active* #f))

    (define (pgtk-create-and-show-popup-menu d tree x y for-click)
      ;; `create_and_show_popup_menu` (`pgtkmenu.c:528`): build the menu,
      ;; show it at (X, Y) - or at the pointer when it was a click - and
      ;; "process events that apply to the menu" until it pops down.
      ;;
      ;; **The walk starts at the root's *contents*.** `create_and_show_
      ;; popup_menu` hands the root `widget_value` to `xg_create_widget`,
      ;; whose menu branch is `create_menus (val->contents, ...)`
      ;; (`gtkutil.c:3575`): the root is the menu itself - its name is
      ;; only the widget's name - and its children are the first level of
      ;; items. Passing the root made it an item, so every popup opened
      ;; on a single entry named "menu" with the real menu inside it.
      ;;--------------------------------------------------------------
      (let ((menu (pgtk-create-menus (widget-value-contents tree)
                                     d pgtk-popup-selected #f #f)))
        ;; The C's `record_unwind_protect_ptr (pop_down_menu, menu)': the
        ;; menu is destroyed however the loop ends, and the depth is
        ;; released with it - after the *destroy*, so that nothing the
        ;; destroy causes can run a queued command in the middle of it.
        (dynamic-wind
          (lambda () (set! *pgtk-popup-depth* (+ *pgtk-popup-depth* 1)))
          (lambda ()
            (widget:show-all menu)
            ;; "The menu is canceled if it is unmapped" - the same
            ;; `popup_deactivate_callback` the C connects through
            ;; `xg_create_widget`.
            (connect menu (make <signal> #:name "deactivate")
                     (lambda (widget) (pgtk-popup-deactivate) #f))
            (let ((mp (pgtk-widget-pointer menu)))
              (if for-click
                  (gtk-menu-popup-at-pointer mp %null-pointer)
                  ;; `gtk_menu_popup_at_rect (menu, window, &rect,
                  ;; NORTH_WEST, NORTH_WEST, last_click_event)` - a
                  ;; one-cell rectangle at (X, Y), which is where Emacs
                  ;; puts it too.
                  (let ((rect (make-c-struct (list int int int int)
                                             (list x y 1 1))))
                    (gtk-menu-popup-at-rect
                     mp
                     (gtk-widget-get-window (pgtk-widget-pointer (pgtk-area d)))
                     rect GDK-GRAVITY-NORTH-WEST GDK-GRAVITY-NORTH-WEST
                     %null-pointer)))
              (when (= 1 (gtk-widget-get-mapped mp))
                (*pgtk-popup-active* #t)
                ;; `popup_widget_loop` (`pgtkmenu.c:613`): "Process events
                ;; in the Gtk event loop until done." This is a *nested*
                ;; turn of the same loop the editor already runs inside
                ;; (`gtk_main`), which is what Emacs does here as well.
                (let loop ()
                  (when (*pgtk-popup-active*)
                    (gtk-main-iteration)
                    (loop))))
              #f))
          (lambda ()
            ;; `pop_down_menu`: the widget and its subtree go however the
            ;; loop ends - Emacs's `record_unwind_protect_ptr`, which is
            ;; why this is the after thunk and not the body's tail.
            (gtk-widget-destroy (pgtk-widget-pointer menu))
            ;; "Must reset this manually because the button release event
            ;; is not passed to Emacs event loop." - and then let the
            ;; waiting reader (or the next redisplay) have whatever the
            ;; menu put on the queue, now that the widget is gone.
            (set! *pgtk-popup-depth* (- *pgtk-popup-depth* 1))
            (pgtk-wake!)))))

    (define (pgtk-menu-show d frame x y flags title)
      ;; `pgtk_menu_show` (`pgtkmenu.c:588`): build, show, and answer the
      ;; chosen item's entry.
      ;;--------------------------------------------------------------
      (if (<= (menu-items-used) menu-items-pane-length)
          (error "Empty menu")
          (let ((items (menu-items))
                (used (menu-items-used)))
            (*pgtk-popup-selection* #f)
            (pgtk-create-and-show-popup-menu
             d (pgtk-popup-build-tree flags title) x y
             (not (eqv? 0 (logand flags MENU-FOR-CLICK))))
            (let ((selection (*pgtk-popup-selection*)))
              (cond
               ((not selection)
                ;; "Make Cancel equivalent to C-g" - unless the menu was
                ;; clicked open, which is `MENU_FOR_CLICK`.
                (unless (not (eqv? 0 (logand flags MENU-FOR-CLICK)))
                  (signal-quit))
                #f)
               (else
                ;; "Find the selected item, and its pane, to return the
                ;; proper value."
                (let ((prefix #f)
                      (entry #f)
                      (subprefix-stack (make-vector (max used 1) #f))
                      (submenu-depth 0))
                  (let loop ((i 0))
                    (if (>= i used)
                        #f
                        (let ((slot (vector-ref items i)))
                          (cond
                           ((not slot)
                            (vector-set! subprefix-stack submenu-depth prefix)
                            (set! submenu-depth (+ submenu-depth 1))
                            (set! prefix entry)
                            (loop (+ i 1)))
                           ((eq? slot 'lambda)
                            (set! submenu-depth (- submenu-depth 1))
                            (set! prefix
                                  (vector-ref subprefix-stack submenu-depth))
                            (loop (+ i 1)))
                           ((eq? slot #t)
                            (set! prefix
                                  (vector-ref items
                                              (+ i menu-items-pane-prefix)))
                            (loop (+ i menu-items-pane-length)))
                           ((eq? slot 'quote)
                            (loop (+ i 1)))
                           (else
                            (set! entry
                                  (vector-ref items
                                              (+ i menu-items-item-value)))
                            (if (not (= selection i))
                                (loop (+ i menu-items-item-length))
                                (if (eqv? 0 (logand flags MENU-KEYMAPS))
                                    entry
                                    ;; `entry = list1 (entry)`, then the
                                    ;; prefix, then the submenu prefixes
                                    ;; from the deepest up.
                                    (let ((e (list entry)))
                                      (when prefix
                                        (set! e (cons prefix e)))
                                      (let down ((j (- submenu-depth 1)))
                                        (when (>= j 0)
                                          (let ((p (vector-ref
                                                    subprefix-stack j)))
                                            (when p
                                              (set! e (cons p e))))
                                          (down (- j 1))))
                                      e)))))))))))))))

    (define-method (menu-show (d <pgtk-display>) frame x y flags title)
      ;; GNU Emacs's `terminal->menu_show_hook` for a Gtk frame:
      ;; `pgtk_menu_show` (`pgtkmenu.c:588`).
      ;;
      ;; **X and Y arrive in pixels, as `x_popup_menu_1` computes
      ;; them** (`menu.c:1260`: the posn's pixel offsets plus the
      ;; window's pixel edges), and `gtk_menu_popup_at_rect` places its
      ;; rectangle in pixels on the frame's GdkWindow. **No conversion
      ;; here.** This used `cell-x`/`cell-y` when the renderer's posns
      ;; were cells; since `posn-at-x-y` was made pixel-based they are
      ;; pixels, and multiplying by the cell size again put a mode-line
      ;; menu a factor of `FRAME_COLUMN_WIDTH` too far right and a
      ;; factor of `FRAME_LINE_HEIGHT` too low.
      ;;--------------------------------------------------------------
      (pgtk-menu-show d frame x y flags title))

    (define (pgtk-menu-selection! d call-data)
      ;; xmenu.c's `menubar_selection_callback` (`:794`): the clicked
      ;; item's `call_data` is its index in the snapshot the bar was
      ;; built from, and what the command loop needs is the key sequence
      ;; it stands for.
      ;;
      ;; **Each key goes through `pgtk-enqueue!`, like a keystroke.**
      ;; The first is a *prefix* (`menu-bar`) and the rest are the keys
      ;; beneath it, so they must reach the command loop's modal lookup
      ;; one at a time, in order - which is exactly what a fast typist's
      ;; `C-x C-f' does. Emacs puts the same events in the keyboard
      ;; buffer; this front end has two ways in and `pgtk-enqueue!` is
      ;; the one that picks between them.
      ;;--------------------------------------------------------------
      ;; **Gtk's buffered menu teardown goes out first.**
      ;; `menubar_selection_callback` (`xmenu.c:819`): "When a menu is
      ;; popped down, X generates a focus event ... Since GTK buffers
      ;; events, we force it out here before the menu selection event."
      ;; Without it the key was queued while the menu widget was still
      ;; mapped, and the command it ran could rebuild the menu bar - the
      ;; parent of the popup - underneath Gtk's own unmap.
      (let spin ()
        (unless (= 0 (gtk-events-pending))
          (gtk-main-iteration)
          (spin)))
      (let ((vector (pgtk-menubar-vector d)))
        (when vector
          (find-and-call-menu-selection
           vector (pgtk-menubar-used d) call-data
           (lambda (key)
             (pgtk-enqueue! d (cons 'menu-bar-event key)))))))

    (define (pgtk-grow-by-menubar! d)
      ;; Keep the *grid* the same when the bar appears.
      ;;
      ;; GNU Emacs's `adjust_frame_size (f, -1, -1, 2, false,
      ;; Qmenu_bar_lines)` (`xmenu.c:1342`) grows the frame by the menu
      ;; bar's height instead of letting the edit area give the rows up,
      ;; which is why a menu bar never costs a line of text there. The
      ;; box gives them up by default, so this asks the window for the
      ;; height back - once per change of the bar's own height, so that
      ;; the resize it causes cannot ask again.
      ;;--------------------------------------------------------------
      (let ((bar (pgtk-menubar d))
            (win (pgtk-window d)))
        (when (and bar win)
          (let ((h (widget:get-allocated-height bar)))
            (when (and h (>= h 0) (not (= h (pgtk-menubar-height d))))
              (set! (pgtk-menubar-height d) h)
              (let ((alloc (pgtk-allocation d)))
                (when alloc
                  (window:resize win (car alloc) (+ (cdr alloc) h)))))))))

    ;;----------------------------------------------------------------
    ;; The file dialogs - `gtkutil.c`'s `xg_get_file_name` (`:2804`)
    ;; with the two helpers under it, and `pgtkfns.c`'s `x-file-dialog`
    ;; (`:3625`).
    ;;
    ;; **The dialog is a `GtkFileChooserDialog` and the wait around it
    ;; is a nested Gtk main loop** - Emacs's `xg_dialog_run`
    ;; (`gtkutil.c:2513`): "We don't use gtk_dialog_run because we want
    ;; to process emacs timers." The timers here are already Gtk
    ;; timeout sources (`pgtk-arm-timer!`), so any running Gtk loop
    ;; runs them; the loop is still made and quit by the dialog's
    ;; "response" signal, because that is the C's shape.
    ;;----------------------------------------------------------------

    (define x-gtk-show-hidden-files #f)
    ;; ^ GNU Emacs's `x-gtk-show-hidden-files` (`pgtkfns.c:3891`): "If
    ;; non-nil, the GTK file chooser will by default show hidden files.
    ;; Note that this is just the default, there is a toggle button on
    ;; the file chooser to show or not show hidden files on a case by
    ;; case basis." A plain variable: Emacs never `let`-binds it, so it
    ;; is only read and `setq`-ed, and the self-assignment is the mark
    ;; the compiler needs to stop folding it - as `keyboard.scm`'s
    ;; `*enable-disabled-menus-and-buttons*` explains.
    (set! x-gtk-show-hidden-files x-gtk-show-hidden-files)

    (define x-gtk-file-dialog-help-text #t)
    ;; ^ GNU Emacs's `x-gtk-file-dialog-help-text` (`pgtkfns.c:3895`):
    ;; "If non-nil, the GTK file chooser will show additional help text.
    ;; If more space for files in the file chooser dialog is wanted, set
    ;; this to nil to turn the additional text off."
    (set! x-gtk-file-dialog-help-text x-gtk-file-dialog-help-text)

    (define %file-dialog-message
      ;; The C's message label (`gtkutil.c:2685-2693`). Its "Type C-l to
      ;; display a file name text entry box" line is added only when
      ;; `gtk_check_version (2, 10, 0)` is non-NULL - i.e. only on Gtk
      ;; older than 2.10, which no build here has.
      "\nIf you don't like this file selector, use the corresponding\nkey binding or customize use-file-dialog to turn it off.")

    (define (pgtk-toggle-dialog-visibility! dlg)
      ;; `xg_toggle_visibility_cb` (`gtkutil.c:2581`): "Callback called
      ;; when the \"Show hidden files\" toggle is pressed." The state is
      ;; read back from the dialog itself and inverted, exactly as the
      ;; C's `g_object_get`/`g_object_set` pair does.
      ;;--------------------------------------------------------------
      (let ((visible (file-chooser:get-show-hidden? dlg)))
        (file-chooser:set-show-hidden dlg (not visible))))

    (define (pgtk-build-file-dialog d prompt dir default-filename
                                    mustmatch only-dir)
      ;; `xg_get_file_with_chooser` (`gtkutil.c:2632`): build the chooser
      ;; and answer it. The *wait* is `pgtk-get-file-name`'s, as in the
      ;; C.
      ;;
      ;; **The action is what chooses the kind of dialog**: an existing
      ;; file is OPEN, a directory is SELECT_FOLDER, and anything else -
      ;; a name that need not exist, which is how a new file is made -
      ;; is SAVE, with an OK button rather than an Open one.
      ;;--------------------------------------------------------------
      (let* ((action (cond (only-dir 'select-folder)
                           (mustmatch 'open)
                           (else 'save)))
             (ok-label (if (or mustmatch only-dir) "Open" "OK"))
             ;; **Every proxy here is held for the display's life** -
             ;; `pgtk-hold-widget!`'s rule, and the dialog is where
             ;; disobeying it crashed: three open/cancel cycles
             ;; destroyed three dialogs, and when their four widget
             ;; proxies (dialog, box, toggle, label) were collected the
             ;; finalizer unref'd objects that no longer existed -
             ;; `g_object_unref: assertion 'G_IS_OBJECT (object)'
             ;; failed`, four times at one instant, then a core dump.
             ;; The menu bar holds its own proxies for the same reason;
             ;; the cost is that a dialog's four proxies stay in the
             ;; display's list after it is closed.
             (dlg (pgtk-hold-widget! d (make <GtkFileChooserDialog>))))
        (window:set-title dlg prompt)
        (file-chooser:set-action dlg
                                 (symbol->enum <GtkFileChooserAction> action))
        (file-chooser:set-local-only dlg #t)
        (dialog:add-button dlg "Cancel" -6)      ; GTK_RESPONSE_CANCEL
        (dialog:add-button dlg ok-label -5)      ; GTK_RESPONSE_OK
        ;; "Show hidden files." - the extra widget. The C adds the
        ;; toggle and, when `x-gtk-file-dialog-help-text` is set, the
        ;; message label under it.
        (let ((wbox (pgtk-hold-widget! d (make <GtkBox>)))
              (wtoggle (pgtk-hold-widget!
                        d (check-button:new-with-label
                           "Show hidden files."))))
          (box:set-homogeneous wbox #f)
          (file-chooser:set-show-hidden dlg x-gtk-show-hidden-files)
          (toggle-button:set-active wtoggle x-gtk-show-hidden-files)
          (connect wtoggle (make <signal> #:name "clicked")
                   (lambda (w)
                     (pgtk-toggle-dialog-visibility! dlg)
                     #f))
          (box:pack-start wbox wtoggle #f #f 0)
          (when x-gtk-file-dialog-help-text
            (let ((wmessage (pgtk-hold-widget!
                             d (label:new %file-dialog-message))))
              (box:pack-start wbox wmessage #f #f 0)
              (widget:show wmessage)))
          (widget:show wtoggle)
          (widget:show wbox)
          (file-chooser:set-extra-widget dlg wbox))
        ;; Where the chooser starts: "File chooser does not understand
        ;; ~/... in the file name. It must be an absolute name starting
        ;; with /." - the C's expand - then the folder when the name is
        ;; one, else the file itself, and for SAVE the name in the name
        ;; field too.
        (let* ((cdef (or default-filename dir))
               (absolute? (and (> (string-length cdef) 0)
                               (eqv? #\/ (string-ref cdef 0))))
               (file (if absolute? cdef (expand-file-name cdef))))
          (if (file-directory-p file)
              (file-chooser:set-current-folder? dlg file)
              (begin
                (file-chooser:set-filename? dlg file)
                (when (eq? action 'save)
                  (file-chooser:set-current-name
                   dlg (file-name-nondirectory-part file))))))
        ;; `gtk_widget_set_name (w, "emacs-filedialog")` (`:2823`).
        (widget:set-name dlg "emacs-filedialog")
        dlg))

    (define (pgtk-get-file-name d prompt dir default-filename mustmatch only-dir)
      ;; `xg_get_file_name` (`gtkutil.c:2804`) with `xg_dialog_run`
      ;; (`:2513`) folded in: show the chooser modally over the selected
      ;; frame and answer the chosen file name, or #f when nothing was
      ;; chosen.
      ;;
      ;; `xg_dialog_run` sets the dialog transient for the frame, makes
      ;; it modal, connects "delete-event" to `gtk_true` ("Don't destroy
      ;; the widget if closed by the window manager close button") and
      ;; runs a loop of its own until the response arrives. The widget
      ;; is destroyed here afterwards, which is the C's `pop_down_dialog`
      ;; in `x-file-dialog`'s unwind.
      ;;--------------------------------------------------------------
      (let ((dlg (pgtk-build-file-dialog d prompt dir default-filename
                                        mustmatch only-dir)))
        (window:set-transient-for dlg (pgtk-window d))
        (window:set-destroy-with-parent dlg #t)
        (window:set-modal dlg #t)
        (let ((loop (main-loop:new #f #f))
              (response -6))                     ; GTK_RESPONSE_CANCEL
          (connect dlg (make <signal> #:name "response")
                   (lambda (widget resp)
                     (set! response (if (integer? resp)
                                        resp
                                        (slot-ref resp 'value)))
                     (main-loop:quit loop)
                     #f))
          (connect dlg (make <signal> #:name "delete-event")
                   (lambda (w e) #t))
          (widget:show dlg)
          (main-loop:run loop)
          ;; **The loop is not unref'd here.** `g_main_loop_new` hands
          ;; guile-gi a reference it owns and releases when the proxy is
          ;; collected; calling `g_main_loop_unref` ourselves dropped
          ;; that reference early, and the finalizer's own unref then
          ;; ran on freed memory. Measured on a live editor opening and
          ;; closing the chooser: `g_main_loop_unref: assertion
          ;; 'g_atomic_int_get (&loop->ref_count) > 0' failed` on every
          ;; second dialog, and after a few cycles a SIGSEGV inside
          ;; `g_malloc` while the *next* dialog's template was being
          ;; built - the freed loop had corrupted the heap. Emacs's
          ;; `xg_dialog_run` unrefs its own loop because the C owns it;
          ;; here the proxy does, so the release is guile-gi's.
          (let ((picked (and (= response -5)
                             (file-chooser:get-filename dlg))))
            (widget:destroy dlg)
            picked))))

    (define-method (x-file-dialog (d <pgtk-display>) prompt dir
                                  default-filename mustmatch only-dir)
      ;; GNU Emacs's `x-file-dialog` for the Gtk backend
      ;; (`pgtkfns.c:3625`): run the chooser, and "Make \"Cancel\"
      ;; equivalent to C-g" - the C runs `quit ()` when nothing was
      ;; chosen, which here is the same quit a C-g raises.
      ;;
      ;; Named departures: `pgtk_menu_set_in_use` (the C's guard
      ;; against using a menu from inside a menu entry; the
      ;; `popup_activated` check above is the half that matters) and
      ;; `inhibit_redisplay` (this front end does not redisplay from
      ;; inside a nested loop) are not carried.
      ;;--------------------------------------------------------------
      (when (*pgtk-popup-active*)
        (error "Trying to use a menu from within a menu-entry"))
      (let ((picked (pgtk-get-file-name d prompt dir default-filename
                                        mustmatch only-dir)))
        (if (not picked)
            (signal-quit)
            picked)))

    (define (pgtk-menu-bar-open frame)
      ;; GNU Emacs's `pgtk-menu-bar-open` (`term/pgtk-win.el:339`) in its
      ;; "the bar is showing" branch: `(accelerate-menu frame)`, which is
      ;; `x_menu_bar_open_internal` (`xmenu.c:579`) -
      ;;
      ;;   set_frame_menubar (f, true);
      ;;   children = gtk_container_get_children (GTK_CONTAINER (menubar));
      ;;   g_signal_emit_by_name (children->data, "activate_item");
      ;;
      ;; "Start key navigation of the menu bar in FRAME. This initially
      ;; opens the first menu bar item and you can then navigate with the
      ;; arrow keys, select a menu entry with the return key or cancel
      ;; with the escape key."
      ;;
      ;; **The toolkit takes over from the signal**: GTK's own menu shell
      ;; reads the arrows, Return and Escape from here, which is why
      ;; there is nothing else to do. The bar is rebuilt first for the
      ;; reason `set_frame_menubar (f, true)` gives: the items have to be
      ;; current before the first one is opened.
      ;;--------------------------------------------------------------
      (let ((d (and frame (frame-output frame))))
        (when d
          (pgtk-set-frame-menubar d)
          (let ((bar (pgtk-menubar d)))
            (when bar
              (let ((children (container:get-children bar)))
                (when (pair? children)
                  ;; A `<signal>` is applicable: `(gi oop)`'s
                  ;; `initialize` sets its procedure to `%emit` with the
                  ;; signal fixed, so this is `g_signal_emit_by_name`.
                  ((make <signal> #:name "activate-item") (car children))
                  #t)))))))

    (define (pgtk-menubar-builder d)
      ;; The Gtk half of `menubar-cache.scm`'s builder interface - the
      ;; procedures its reconciliation calls. Each item made here records
      ;; its widget by `call_data' and its call-data *box*, which is what
      ;; lets a reused widget answer an index that has moved.
      ;;--------------------------------------------------------------
      (let ((select-proc (lambda (call-data)
                           (pgtk-menu-selection! d call-data))))
        (make-menubar-builder
         ;; make-top: the bar's item, without a submenu. Its label is the
         ;; one widget the `schemacs-bar-label' class is put on - it is
         ;; the GTK-created label child of the item (`set-label'), and
         ;; the class is what keeps the bar's label rules off the
         ;; drop-down's labels (which are descendants of this item in
         ;; the widget tree).
         (lambda (name item)
           (let ((w (car (pgtk-make-menu-item d name #f item #f))))
             (let ((child (bin:get-child w)))
               (when child
                 (style-context:add-class
                  (widget:get-style-context child) "schemacs-bar-label")))
             w))
         ;; make-item: (WIDGET GROUP BOXES WIDGETS)
         (lambda (wv start group)
           (let ((boxes '()) (widgets '()))
             (parameterize ((*menubar-box-sink*
                             (lambda (box) (set! boxes (cons box boxes))))
                            (*menubar-widget-sink*
                             (lambda (i w)
                               (set! widgets (cons (cons i w) widgets)))))
               (let* ((separator? (menu-separator-name? (widget-value-name wv)))
                      (made
                       (if separator?
                           ;; A separator ends a radio group, as
                           ;; `create_menus`' own loop does.
                           (cons (pgtk-hold-widget! d
                                                    (make <GtkSeparatorMenuItem>))
                                 #f)
                           (pgtk-create-one-menuitem d wv select-proc group))))
                 ;; A child that has a submenu of its own - the Edit
                 ;; menu's Search entries - gets it here, exactly as
                 ;; `create_menus` sets one for every item with contents.
                 ;; The cache always rebuilds such a child (its identity
                 ;; is only its name), so no stale subtree can hide here.
                 (unless separator?
                   (when (widget-value-contents wv)
                     (menu-item:set-submenu
                      (car made)
                      (pgtk-create-menus (widget-value-contents wv) d
                                         select-proc #f #f))))
                 (list (car made) (cdr made)
                       (reverse boxes) (reverse widgets))))))
         ;; make-menu
         (lambda ()
           (let ((menu (pgtk-hold-widget! d (make <GtkMenu>))))
             (pgtk-style-menu-widget! d menu #f)
             menu))
         ;; set-children
         (lambda (menu widgets)
           (for-each (lambda (w) (container:remove menu w))
                     (container:get-children menu))
           (for-each (lambda (w) (menu-shell:append menu w)) widgets))
         ;; set-submenu
         (lambda (item menu) (menu-item:set-submenu item menu))
         ;; show-menu
         (lambda (menu) (widget:show-all menu))
         ;; set-enabled / set-selected
         (lambda (widget value)
           (widget:set-sensitive widget (if value #t #f)))
         (lambda (widget value)
           (when (is-a? widget <GtkCheckMenuItem>)
             (check-menu-item:set-active widget (if value #t #f))))
         ;; bar-set-children
         (lambda (bar widgets)
           (let ((current (container:get-children bar)))
             (unless (pgtk-same-widget-list? current widgets)
               (for-each (lambda (w) (container:remove bar w)) current)
               (for-each (lambda (w) (menu-shell:append bar w))
                         widgets)))))))

    (define (pgtk-menubar-widget-table cache)
      ;; `(ABSOLUTE-INDEX . WIDGET)' for every item in the bar, from the
      ;; cache's per-entry *relative* maps - which is why a start move
      ;; costs no widget work at all.
      ;;--------------------------------------------------------------
      (let loop ((entries cache) (acc '()))
        (if (null? entries)
            acc
            (let* ((entry (car entries))
                   (state (menubar-entry-state entry))
                   (start (menubar-entry-start entry)))
              (loop
               (cdr entries)
               (let child-loop ((children (menubar-state-children state))
                                (acc acc))
                 (if (null? children)
                     acc
                     (child-loop
                      (cdr children)
                      (let map-loop
                          ((cells (menubar-child-widgets (car children)))
                           (acc acc))
                        (if (null? cells)
                            acc
                            (map-loop
                             (cdr cells)
                             (cons (cons (+ start (car (car cells)))
                                         (cdr (car cells)))
                                   acc))))))))))))

    (define (pgtk-menubar-apply! d items submenus vector)
      ;; Build each bar entry's `widget_value' tree exactly as
      ;; `set_frame_menubar` does - the digest, the name from the
      ;; `menu-bar-items` quad, the Lisp strings moved into `name`/`key`
      ;; - and hand the per-entry specs to the cache. The cache decides
      ;; which entries need widgets at all; see `menubar-cache.scm`.
      ;;--------------------------------------------------------------
      (let* ((bar (pgtk-menubar d))
             (builder (pgtk-menubar-builder d))
             (specs
              (let loop ((quads items) (subs submenus) (acc '()))
                (if (or (null? quads) (null? subs))
                    (reverse acc)
                    (let* ((quad (car quads))
                           (sub (car subs))
                           (start (list-ref sub 0))
                           (end (list-ref sub 1))
                           (n (list-ref sub 2))
                           (top (list-ref sub 3))
                           (name (list-ref quad 1)))
                      ;; The digest reads the pane count, and the C sets
                      ;; it per submenu before each call.
                      (set!menu-items-n-panes! n)
                      (let ((wv (digest-single-submenu start end top)))
                        (set!widget-value-enabled! wv #t)
                        (set!widget-value-button-type wv 'none)
                        (set!widget-value-name wv name)
                        (update-submenu-strings (widget-value-contents wv))
                        (loop (cdr quads) (cdr subs)
                              (cons (list (list-ref quad 0) name start wv
                                          (vector-copy (menu-items) start end))
                                    acc)))))))
             (cache (menubar-cache-apply (pgtk-menubar-cache d) bar specs
                                         vector builder)))
        (set! (pgtk-menubar-cache d) cache)
        (set! (pgtk-menubar-vector d) vector)
        (set! (pgtk-menubar-used d) (vector-length vector))
        (set! (pgtk-menubar-widgets d) (pgtk-menubar-widget-table cache))
        (set! (pgtk-menubar-hidden? d) #f)
        (widget:show-all bar)
        cache))

    (define (pgtk-hide-menubar! d)
      ;; Take the bar down, once: remove its widgets and hide it.
      ;;
      ;; Used by both the empty-bar case and `menu-bar-lines` 0. Doing it
      ;; once matters: `container:get-children` and `widget:hide` are two
      ;; guile-gi crossings, measured at ~6 ms together, and running them
      ;; on every redisplay is a keystroke's worth of lag for a bar that
      ;; is not even showing.
      ;;--------------------------------------------------------------
      (let ((bar (pgtk-menubar d)))
        (unless (pgtk-menubar-hidden? d)
          (set! (pgtk-menubar-hidden? d) #t)
          (set! (pgtk-menubar-vector d) #f)
          (set! (pgtk-menubar-used d) 0)
          (set! (pgtk-menubar-widgets d) '())
          ;; The cache goes too: when the bar comes back every widget is
          ;; built again, from an empty cache (`menubar-cache.scm`).
          (set! (pgtk-menubar-cache d) '())
          (for-each (lambda (w) (container:remove bar w))
                    (container:get-children bar))
          (widget:hide bar))))

    (define (pgtk-menubar-widget-at d index)
      ;; The widget built for the `menu_items' entry whose base index is
      ;; INDEX, or #f when the bar's widgets are not from this array.
      ;;--------------------------------------------------------------
      (let ((cell (assv index (pgtk-menubar-widgets d))))
        (and cell (cdr cell))))

    (define (pgtk-set-frame-menubar d)
      ;; GNU Emacs's `set_frame_menubar (f, false)` (`xmenu.c:970`): build
      ;; `menu_items` from `menu-bar-items`, and rebuild the widgets only
      ;; when the built array differs from the one they were made from.
      ;;
      ;; **The comparison is on the built array, not on the item list.**
      ;; That is Emacs's own rule - an `memcmp` over `menu_items` and a
      ;; length check (`xmenu.c:1082`) - and the difference matters: a
      ;; keymap's *contents* can change while `menu-bar-items` answers the
      ;; same objects, so comparing the list would leave a binding added
      ;; to an existing menu invisible. The array has a slot per item
      ;; pushed, so an added or removed binding changes it.
      ;;
      ;; `redisplay_window` decides *whether* to do the work at all from
      ;; `windows_or_buffers_changed` and `update_mode_lines`
      ;; (`xdisp.c:14443`). **That guard exists here now** -
      ;; `update-mode-lines?` is Emacs's `update_mode_lines` and
      ;; `windows-or-buffers-changed?` its `windows_or_buffers_changed`
      ;; - and the comment above it is corrected by it: comparing
      ;; afterwards gives the same *answer*, but only after the parse.
      ;; Emacs reaches this function only for a window whose
      ;; `update_mode_line` is set (`xdisp.c:21522`,
      ;; "When we reach a frame's selected window, redo the frame's menu
      ;; bar"), so a `C-n` never does it.
      ;;--------------------------------------------------------------
      (let ((bar (pgtk-menubar d)))
        (when bar
          ;; **`menu-bar-lines` turns the bar off**, which is what
          ;; `menu-bar-mode` sets on every frame
          ;; (`(set-frame-parameter frame 'menu-bar-lines val)`). The C's `x_set_menu_bar_lines` hides
          ;; the widget and leaves the display to redraw; this takes the
          ;; bar down once and forgets the built items, so turning it
          ;; back on rebuilds from scratch. The parameter is read before
          ;; the guard below because it is cheap and because turning the
          ;; bar off does not go through the redisplay flags.
          (let ((frame (pgtk-frame-for d)))
            (if (and frame (eqv? 0 (frame-parameter frame 'menu-bar-lines)))
                ;; Off: take it down and stop - the hooks and the rebuild
                ;; below would put it straight back.
                (pgtk-hide-menubar! d)
                ;; **Nothing that can change the bar is known to have
                ;; happened.** Two states count as already correct: the
                ;; bar has been built and its widgets are installed, or
                ;; there are no items and the bar is down. A bar that has
                ;; never been built (vector #f and not hidden) falls
                ;; through to the work below, which is what makes the
                ;; first redisplay draw it.
                (if (and (or (pgtk-menubar-hidden? d)
                             (pgtk-menubar-vector d))
                         (not (or (windows-or-buffers-changed?)
                                  (update-mode-lines?))))
                    #f
                (begin
          ;; **The bar is themed with the mode line's colours, until they
          ;; stop changing** - a theme is loaded by a command, and this is
          ;; the only place the bar is looked at. See "The menu bar's
          ;; theme" above. It is inside the guard because a theme load
          ;; sets `windows-or-buffers-changed?` (`set-face-attribute`
          ;; does), and that is exactly when the colours can differ.
          (pgtk-theme-menubar! d)
          ;; **The two hooks, as `set_frame_menubar` runs them**
          ;; (`xmenu.c:994-1000`): the Lucid hook first, which lets a
          ;; package set the bar wholesale, then `menu-bar-update-hook`,
          ;; where a menu that rebuilds itself registers. They run
          ;; before the items are read, and they run on every redisplay
          ;; because this tree has no `windows_or_buffers_changed` to
          ;; decide with; a hook that is expensive is a hook that should
          ;; be guarded by its own cheap test.
          (run-hooks (*activate-menubar-hook*))
          (run-hooks (*menu-bar-update-hook*))
          (let ((items (parameterize ((*menu-updating-frame* (pgtk-frame-for d)))
                         (menu-bar-items))))
            (cond
             ((null? items)
              ;; **An empty bar is taken down once, not rebuilt.** The C
              ;; rebuilds it (`i != 0` in its guard) because its rebuild
              ;; is a few Lisp calls; here it is `container:get-children`
              ;; and `widget:hide`, two guile-gi crossings measured at
              ;; ~6 ms together - 6 ms *per redisplay*, which is a
              ;; keystroke's worth of lag for a bar that is not even
              ;; showing. Nothing can change a bar with no items except
              ;; items arriving, and the non-empty branch below is what
              ;; notices those.
              (pgtk-hide-menubar! d))
             (else
              (set! (pgtk-menubar-hidden? d) #f)
              (let ((submenus '()))
            (init-menu-items)
            (for-each
             (lambda (quad)
               (let ((start (menu-items-used)))
                 ;; The C's `menu_items_n_panes = 0` before every
                 ;; submenu: the count is per menu bar item, and a
                 ;; running total would give the second item's digest the
                 ;; first one's panes.
                 (set!menu-items-n-panes! 0)
                 (let ((top (parse-single-submenu
                             (list-ref quad 0) (list-ref quad 1)
                             (list-ref quad 2)))
                       (n (menu-items-n-panes)))
                   (set! submenus (cons (list start (menu-items-used) n top)
                                        submenus)))))
             items)
            (finish-menu-items)
            (let ((vector (vector-copy (menu-items) 0 (menu-items-used)))
                  (old (pgtk-menubar-vector d)))
              ;; The C's guard: unchanged, and not empty, means no work.
              (unless (and old
                           (> (vector-length vector) 0)
                           (equal? vector old))
                ;; The cache decides per bar entry: an unchanged
                ;; submenu keeps its widgets, a flags-only change is
                ;; patched, and only a changed submenu is reconciled -
                ;; item by item, so even inside it the widgets that did
                ;; not change are reused. See `menubar-cache.scm`.
                (pgtk-menubar-apply! d items (reverse submenus) vector))))))))))))))

    (define (pgtk-title-frame! frame)
      ;; Give FRAME's window the frame's name as its title. GNU Emacs's
      ;; `x_window' sets the title from `f->title', else `f->name'
      ;; (`gtkutil.c:1656-1663'), and a frame's name is `F1', `F2', ... -
      ;; so two windows are tellable apart in the window manager, which is
      ;; how you see which one `C-x 5 o' selected. The editor titled its
      ;; one window with nothing at all before this.
      ;;
      ;; Called by whatever has *both* the frame and its window to hand:
      ;; the display is made first here (it is a constructor argument of
      ;; the frame), so the title cannot be set at open time.
      ;;--------------------------------------------------------------
      (let ((d (and frame (frame-output frame))))
        (when (and d (pgtk-window d) (frame-name frame))
          (set! (window:title (pgtk-window d)) (frame-name frame)))
        d))

    (define *pgtk-destroyed-displays* '())
    ;; ^ The displays whose windows `pgtk-close-window!' has destroyed,
    ;; held so that the Guile proxies of the widgets inside them outlive
    ;; the destruction. Their heavy resources - the cairo surface, the
    ;; context and the Pango layout - are dropped before the display is
    ;; parked here, so what is held is the display's own record and the two
    ;; widget objects.
    ;;
    ;; **This is guile-gi's ownership rule, measured rather than assumed.**
    ;; A widget's proxy holds a *toggle reference* to its GObject: the
    ;; object lives exactly as long as the proxy does. When the proxy is
    ;; collected, guile-gi drops that reference - and then its ordinary
    ;; finalizer calls `g_object_unref' on the object it has just released,
    ;; which is a double release. GLib reports it as
    ;;
    ;;     GLib-GObject-CRITICAL: g_object_unref: assertion
    ;;     'G_IS_OBJECT (object)' failed
    ;;
    ;; twice per closed window (the window and the drawing area inside it).
    ;; It is *guarded*, so it corrupts nothing - `g_object_unref' checks
    ;; and returns - but it is two CRITICAL lines on stderr for a perfectly
    ;; ordinary action, and it is a release of memory this process no longer
    ;; owns.
    ;;
    ;; Measured on a live editor, forcing `gc' after each step. These four
    ;; rows are why it is the whole *display* that is parked and not just
    ;; the window:
    ;;
    ;;   close a window, hold nothing                      -> 2 CRITICALs
    ;;   the same from `delete-frame', holding the
    ;;     window's proxy but not the display              -> 2 CRITICALs
    ;;   hold the display across the close                 -> 0
    ;;   **drop the big slots, then park it - this code**  -> 0
    ;;
    ;; Both proxies have to stay alive; the drawing area's does not follow
    ;; the window's. Parking the display costs its own record and the two
    ;; widget objects per frame closed - the heavy resources, the pixel
    ;; buffer above all (`columns x rows x 4' bytes), are dropped first and
    ;; so are not parked, and a human closes frames one at a time.
    ;;
    ;; Nothing here is masking a crash, which is worth knowing before
    ;; reading the hold that way: a destroyed widget is a *valid* object.
    ;; `(widget:visible win)' answers #f afterwards, a second
    ;; `(widget:destroy win)' passes `GTK_IS_WIDGET' without complaint, and
    ;; neither warns. The GObject outlives the destruction; it is only its
    ;; *release* that is wrong, and only in guile-gi's hands.
    ;;
    ;; **No Emacs code is being departed from here.** `pgtk_destroy_window`
    ;; and `tty_free_frame_resources` do the same destruction; what has no
    ;; counterpart is guile-gi's proxy, because Emacs has no proxy - the C
    ;; holds and releases its own references. This is the same category as
    ;; the AT-SPI and duplicate-`make' warnings AGENTS.md records, with the
    ;; difference that a cheap hold removes it rather than documenting it.

    (define (pgtk-close-window! d)
      ;; Destroy a window `pgtk-open-window' made, and forget it. Emacs's
      ;; counterpart is the teardown `x_free_frame_resources' does.
      ;;
      ;; The display is parked *before* the destroy, so that the widgets'
      ;; proxies are alive already when the objects change state - see
      ;; `*pgtk-destroyed-displays*'. The big slots go first, so that
      ;; parking the display does not park the frame's pixel buffer with
      ;; it.
      ;;--------------------------------------------------------------
      (let ((win (pgtk-window d)))
        (set! (pgtk-surface d) #f)
        (set! (pgtk-cr d) #f)
        (set! (pgtk-layout d) #f)
        (set! (pgtk-last-allocation d) #f)
        (set! *pgtk-destroyed-displays* (cons d *pgtk-destroyed-displays*))
        (when win (widget:destroy win)))
      (*pgtk-displays*
       (let loop ((l (*pgtk-displays*)) (acc '()))
         (cond ((null? l) (reverse acc))
               ((eq? (car l) d) (loop (cdr l) acc))
               (else (loop (cdr l) (cons (car l) acc))))))
      d)

    (define-method (delete-frame-display! (d <pgtk-display>))
      ;; The display's `terminal->delete_frame_hook`: a frame on this
      ;; display has been deleted, so its window goes away.
      ;;
      ;; This is `pgtk_destroy_window` (`pgtkterm.c:600`), whose whole
      ;; visible effect is the `gtk_widget_destroy (FRAME_WIDGET (f))` in
      ;; `pgtk_free_frame_resources` (`:445`). One display here is one
      ;; frame's window, so destroying the display is destroying the
      ;; frame's surface - and `pgtk-close-window!` drops it from
      ;; `*pgtk-displays*` as well, so a read stops looking at it.
      ;;
      ;; **The window is destroyed exactly once.** The window manager's
      ;; close request reaches `delete_event` first, and that handler
      ;; returns TRUE precisely so that Gtk does *not* destroy the widget
      ;; (`pgtk-open-window`): the command loop is asked instead, and
      ;; `handle-delete-frame` is what turns that request into a
      ;; `delete-frame` call, which arrives here. So both routes end in
      ;; this one destroy, and neither double-destroys.
      ;;--------------------------------------------------------------
      (pgtk-close-window! d))

    ;;----------------------------------------------------------------
    ;; Scroll bars - gtkutil.c's xg_create_scroll_bar and pgtkterm.c's
    ;; callbacks
    ;;------------------------------------------------------------------
    ;;
    ;; GNU Emacs gives each window a `GtkScrollbar` inside a
    ;; `GtkEventBox`, `gtk_fixed_put` as a child of the frame's edit
    ;; widget (`xg_finish_scroll_bar_creation`, `gtkutil.c:4596`), and
    ;; moves and resizes it per redisplay
    ;; (`xg_update_scrollbar_pos`, `:4780`, called from
    ;; `pgtk_set_vertical_scroll_bar`). The bar's own signals -
    ;; `change-value` and `button-release-event` - send a
    ;; `VERTICAL_SCROLL_BAR_CLICK_EVENT` (`xg_scroll_callback`,
    ;; `pgtkterm.c:4028`) that `scroll-bar.el`'s
    ;; `scroll-bar-toolkit-scroll` handles.
    ;;
    ;; Here the container is the display's `GtkOverlay` (see
    ;; `pgtk-open-window`): an overlay child is stacked above the main
    ;; child and positioned by margins, which is the fixed's stacking and
    ;; positioning in Gtk's terms.

    (define %bar-window 0)
    (define %bar-box 1)
    (define %bar-widget 2)
    (define %bar-adjustment 3)
    (define %bar-dragging 4)
    ;; **The last values that reached the widget** - `(x y width height)`,
    ;; or the symbol `hidden`, and `(size value step)`. Emacs's setter
    ;; reads them back from the `GtkAdjustment` each time; here each such
    ;; read is a guile-gi crossing (~3.5 ms), four of them every redisplay
    ;; for every window, which is where an ordinary click's lag comes
    ;; from. The observable result is Emacs's: a value only crosses the
    ;; toolkit when it changes. `-1` in `%bar-dragging` is the C's "not
    ;; dragging", and a drag skips this path exactly as the C's does.
    (define %bar-geom 5)
    (define %bar-thumb 6)
    ;; ^ `struct scroll_bar`'s `window`, `x_window`'s widget, `top`/
    ;; `left`/`width`/`height` (kept in the vector's own layout by the
    ;; overlay's margins) and `dragging` (-1 when not dragging).

    ;; `XG_SB_MIN`, `XG_SB_MAX`, `XG_SB_RANGE` (`gtkutil.h:38-40`).
    (define %sb-min 1)
    (define %sb-max 10000000)
    (define %sb-range (- %sb-max %sb-min))

    (define %gtk-widget-style-get
      ;; `gtk_widget_style_get (GtkWidget *, const gchar *, ...)`: a
      ;; variadic C function called with the fixed shape both of this
      ;; file's uses have - one property name and one out-parameter,
      ;; then NULL. guile-gi does not bind it; `dynamic-func` does.
      (pointer->procedure void
                          (dynamic-func "gtk_widget_style_get"
                                        (dynamic-link "libgtk-3.so.0"))
                          (list '* '* '* '*)))

    (define pgtk-gtk-range-set-value
      ;; `gtk_range_set_value (GtkRange *, gdouble)` through the FFI.
      ;; guile-gi's `range:set-value` crossed its generic and cost ~10 ms
      ;; a call during a scroll (statprof: 45% of a wheel notch's
      ;; redisplay): the thumb changes value every time the window
      ;; scrolls, so it ran on every wheel event.
      ;;--------------------------------------------------------------
      (pointer->procedure void
                          (dynamic-func "gtk_range_set_value"
                                        (dynamic-link "libgtk-3.so.0"))
                          (list '* double)))

    (define (pgtk-widget-style-int widget name)
      ;; One integer style property of WIDGET: the
      ;; `gtk_widget_style_get` call `update_theme_scrollbar_width`
      ;; makes (`gtkutil.c:4460`).
      ;;--------------------------------------------------------------
      (let ((mem (make-c-struct (list int) (list 0))))
        (%gtk-widget-style-get (pgtk-widget-pointer widget)
                               (string->pointer name)
                               (make-pointer (pointer-address mem))
                               %null-pointer)
        (car (parse-c-struct mem (list int)))))

    (define (pgtk-hold-scrollbar-widget! d w)
      ;; The scroll bar proxy rule, in its own list: a guile-gi proxy
      ;; owns its GObject, and one that is collected while Gtk still
      ;; holds the widget destroys it. See `pgtk-hold-widget!`.
      ;;--------------------------------------------------------------
      (set! (pgtk-scrollbar-held d) (cons w (pgtk-scrollbar-held d)))
      w)

    (define (pgtk-scrollbar-style-widget d)
      ;; A detached GtkScrollbar to ask the theme about, exactly as
      ;; `update_theme_scrollbar_width`/`update_theme_scrollbar_height`
      ;; make one, read and destroy. Its proxy is held because a
      ;; destroyed widget's proxy must not be collected either (the
      ;; dialog lesson).
      ;;--------------------------------------------------------------
      (let* ((adj (adjustment:new %sb-min %sb-min %sb-max 0.1 0.1 0.1))
             (w (make <GtkScrollbar>)))
        (orientable:set-orientation w
                                   (symbol->enum <GtkOrientation> 'vertical))
        (range:set-adjustment w adj)
        (pgtk-hold-scrollbar-widget! d w)
        w))

    (define-method (display-default-scroll-bar-width (d <pgtk-display>))
      ;; `xg_get_default_scrollbar_width` (`gtkutil.c:4504`), which Gtk's
      ;; `update_theme_scrollbar_width` computes from the theme's
      ;; `slider-width` and `trough-border`. In the frame's own pixels -
      ;; logical pixels here, as every coordinate this front end hands
      ;; Gtk is.
      ;;--------------------------------------------------------------
      ;; **A display with no widget has no theme to ask.** The suites
      ;; build a `<pgtk-display>` with no GtkWindow behind it (the way
      ;; `<test-display>` stands in for a terminal); creating a
      ;; GtkScrollbar there is creating a widget with no display at all,
      ;; which Gtk aborts on. Answer 0 - a zero-width bar - so such a
      ;; display shows none and its geometry is the plain cell grid.
      (if (not (pgtk-area d))
          (if (pgtk-scrollbar-width d) (pgtk-scrollbar-width d) 0)
          (or (pgtk-scrollbar-width d)
              (let ((w (pgtk-scrollbar-style-widget d)))
                (let ((width (+ (pgtk-widget-style-int w "slider-width")
                                (* 2 (pgtk-widget-style-int w "trough-border")))))
                  (widget:destroy w)
                  (set! (pgtk-scrollbar-width d) (max 1 width))
                  (max 1 width))))))

    (define (pgtk-default-scroll-bar-cols d)
      ;; `FRAME_CONFIG_SCROLL_BAR_COLS` for a frame being made: the
      ;; theme's width in columns, rounded up. `x_window` adds it to the
      ;; text columns when it sizes the window
      ;; (`FRAME_TEXT_COLS_TO_PIXEL_WIDTH`, `frame.h:1745`).
      ;;--------------------------------------------------------------
      (let ((unit (max 1 *cell-width*)))
        (quotient (+ (display-default-scroll-bar-width d) unit -1) unit)))

    (define (pgtk-theme-min-slider d)
      ;; GtkScrollbar's `min-slider-length` style property, which
      ;; `xg_update_scrollbar_pos` uses to hide a bar too short to draw
      ;; (`gtkutil.c:4810`: "No room. Hide scroll bar as some themes
      ;; output a warning if the height is less than the min size").
      ;;--------------------------------------------------------------
      (or (pgtk-scrollbar-min-slider d)
          (let ((w (pgtk-scrollbar-style-widget d)))
            (let ((msl (pgtk-widget-style-int w "min-slider-length")))
              (widget:destroy w)
              (set! (pgtk-scrollbar-min-slider d) (max 1 msl))
              (max 1 msl)))))

    (define (%pgtk-bar-for d window)
      (let ((pair (assq window (pgtk-scroll-bars d))))
        (and pair (cdr pair))))

    (define (pgtk-scroll-bar-event d window portion whole part)
      ;; `pgtk_send_scroll_bar_event` (`pgtkterm.c:3948`): the position
      ;; list a toolkit scroll bar click makes,
      ;;
      ;;   (WINDOW vertical-scroll-bar (PORTION . WHOLE) TIME PART)
      ;;
      ;; whose `nth 2` is what `scroll-bar-scale` reads and whose
      ;; `nth 4` is the part symbol. The head is `mouse-1`, which is
      ;; what `[vertical-scroll-bar mouse-1]` is bound to.
      ;;--------------------------------------------------------------
      (let ((frame (window-frame window)))
        (when (and frame (not (eq? frame (*current-frame*))))
          (select-frame frame)))
      (pgtk-enqueue!
       d
       (cons 'event-item
             (list 'mouse-1
                   (list window 'vertical-scroll-bar (cons portion whole)
                         0 part))))
      (set! (pgtk-scrolled-window d) window))

    (define pgtk-ignore-scrollbar #f)
    ;; ^ `xg_ignore_gtk_scrollbar` (`gtkutil.c:4420`): set while the
    ;; thumb setter writes the adjustment, so the write is not read back
    ;; as a user scroll. A plain variable, as the C's is - a callback can
    ;; run while this one is bound.

    (define (pgtk-scroll-callback d bar scroll value)
      ;; Gtk's `change-value` signal - `xg_scroll_callback`
      ;; (`pgtkterm.c:4028`). SCROLL is a `GtkScrollType`; the four
      ;; directions and the thumb jump map to the part symbols
      ;; `scroll-bar-toolkit-scroll` reads.
      ;;--------------------------------------------------------------
      (unless pgtk-ignore-scrollbar
        (let* ((type (if (or (symbol? scroll) (integer? scroll))
                         scroll
                         (slot-ref scroll 'value)))
               (adj (vector-ref bar %bar-adjustment))
               (whole (inexact->exact
                       (round (- (adjustment:get-upper adj)
                                 (adjustment:get-page-size adj)))))
               (portion (inexact->exact (round value)))
               (part (case type
                       ;; GTK_SCROLL_JUMP: the thumb was dragged.
                       ((1) 'handle)
                       ;; GTK_SCROLL_STEP_BACKWARD/FORWARD.
                       ((2) 'up)
                       ((3) 'down)
                       ;; GTK_SCROLL_PAGE_BACKWARD/FORWARD.
                       ((4) 'above-handle)
                       ((5) 'below-handle)
                       (else #f))))
          (when part
            (if (eq? part 'handle)
                (begin
                  (set! portion (min portion whole))
                  (vector-set! bar %bar-dragging portion))
                (vector-set! bar %bar-dragging -1))
            (pgtk-scroll-bar-event d (vector-ref bar %bar-window)
                                   portion whole part)))))

    (define (pgtk-scroll-end-callback d bar)
      ;; The bar's `button-release-event` - `xg_end_scroll_callback`
      ;; (`pgtkterm.c:4095`): the drag is over, and the window being
      ;; scrolled is told so.
      ;;--------------------------------------------------------------
      (vector-set! bar %bar-dragging -1)
      (let ((window (pgtk-scrolled-window d)))
        (when window
          (pgtk-scroll-bar-event d window 0 0 'end-scroll)
          (set! (pgtk-scrolled-window d) #f))))

    (define (pgtk-theme-scroll-bars! d)
      ;; Keep the two providers in step with the `scroll-bar' face, as
      ;; `xg_set_scroll_bar_foreground`/`_background` do when the face's
      ;; colours change (`xfaces.c:3807`: "Changing the colors of
      ;; `scroll-bar' sets frame parameters `scroll-bar-foreground' and
      ;; `scroll-bar-background'"). They are read with the face
      ;; machinery's answer for the frame, which is the C's parameter
      ;; path one hop shorter - this tree has no frame parameter for
      ;; them.
      ;;--------------------------------------------------------------
      (let ((frame (pgtk-frame-for d)))
        (when (and frame (pgtk-scrollbar-fg-provider d))
          (let ((colours
                 (cons (colour->css (face-attribute 'scroll-bar ':foreground
                                                    frame))
                       (colour->css (face-attribute 'scroll-bar ':background
                                                    frame)))))
            (unless (equal? colours (pgtk-scrollbar-theme d))
              (set! (pgtk-scrollbar-theme d) colours)
              (css-provider:load-from-data?
               (pgtk-scrollbar-fg-provider d)
               (string->utf8
                (if (car colours)
                    (string-append "scrollbar slider { background-color: "
                                   (car colours) "; }\n")
                    "")))
              (css-provider:load-from-data?
               (pgtk-scrollbar-bg-provider d)
               (string->utf8
                (if (cdr colours)
                    (string-append "scrollbar trough { background-color: "
                                   (cdr colours) "; }\n")
                    ""))))))))

    (define (pgtk-make-scroll-bar d window)
      ;; `xg_create_scroll_bar` (`gtkutil.c:4697`) over
      ;; `xg_finish_scroll_bar_creation` (`:4596`): the adjustment, the
      ;; scrollbar, the event box that gives it a window of its own, the
      ;; signals, and the bar's place in the overlay.
      ;;--------------------------------------------------------------
      (let* ((adj (adjustment:new %sb-min %sb-min %sb-max 0.1 0.1 0.1))
             (widget (make <GtkScrollbar>))
             (box (make <GtkEventBox>))
             (bar (vector window box widget adj -1 #f #f))
             (overlay (pgtk-overlay d)))
        (widget:set-name widget "verticalScrollBar")
        (orientable:set-orientation widget
                                   (symbol->enum <GtkOrientation> 'vertical))
        (range:set-adjustment widget adj)
        ;; `xg_finish_scroll_bar_creation` adds the foreground and
        ;; background providers to the scroll bar's own style context
        ;; (`gtkutil.c:4669`), so the `scroll-bar` face's colours reach
        ;; this widget and nothing else.
        (when (pgtk-scrollbar-fg-provider d)
          (let ((ctx (widget:get-style-context widget)))
            (style-context:add-provider ctx (pgtk-scrollbar-fg-provider d)
                                        *menubar-css-priority*)
            (style-context:add-provider ctx (pgtk-scrollbar-bg-provider d)
                                        *menubar-css-priority*)))
        (container:add box widget)
        (overlay:add-overlay overlay box)
        (widget:set-halign box (symbol->enum <GtkAlign> 'start))
        (widget:set-valign box (symbol->enum <GtkAlign> 'start))
        (connect widget (make <signal> #:name "change-value")
                 (lambda (w scroll value)
                   (pgtk-scroll-callback d bar scroll value)
                   #f))
        (connect widget (make <signal> #:name "button-release-event")
                 (lambda (w e)
                   (pgtk-scroll-end-callback d bar)
                   #f))
        (widget:show-all box)
        ;; "Set the cursor to an arrow" (`gtkutil.c:4620`).
        (let ((gdkwin (widget:get-window box)))
          (when gdkwin
            (let ((cursor (pgtk-cursor d 'nontext)))
              (when cursor (window:set-cursor gdkwin cursor)))))
        (pgtk-hold-scrollbar-widget! d box)
        (pgtk-hold-scrollbar-widget! d widget)
        bar))

    (define (pgtk-update-scroll-bar-pos d bar x y width height)
      ;; `xg_update_scrollbar_pos` (`gtkutil.c:4780`): move and resize the
      ;; bar, and hide it when there is no room. The overlay positions an
      ;; overlay child by its margins, so a move is two margin writes.
      ;;--------------------------------------------------------------
      (let ((box (vector-ref bar %bar-box))
            (widget (vector-ref bar %bar-widget))
            (last (vector-ref bar %bar-geom)))
        (if (or (<= width 0) (<= height 0)
                (< height (pgtk-theme-min-slider d)))
            (unless (eq? last 'hidden)
              (vector-set! bar %bar-geom 'hidden)
              (widget:hide box))
            (let ((geom (list x y width height)))
              (unless (equal? geom last)
                (vector-set! bar %bar-geom geom)
                (widget:set-margin-start box x)
                (widget:set-margin-top box y)
                (widget:set-size-request widget width height)
                (widget:show-all box)
                ;; Gtk does not redraw until the main loop is re-entered.
                (let ((area (pgtk-area d)))
                  (when area
                    (gtk-widget-queue-draw
                     (pgtk-widget-pointer area)))))))))

    (define (pgtk-set-scroll-bar-thumb d bar portion position whole)
      ;; `xg_set_toolkit_scroll_bar_thumb` (`gtkutil.c:4991`): "We are
      ;; currently displaying PORTION out of a whole WHOLE, and our
      ;; position POSITION."
      ;;--------------------------------------------------------------
      ;; "If wscroll && bar->dragging == -1" (`gtkutil.c:5000`): the thumb
      ;; follows the pointer while it is being dragged, so the setter
      ;; stays out of the way then.
      (when (= (vector-ref bar %bar-dragging) -1)
        (let* ((widget (vector-ref bar %bar-widget))
               (adj (vector-ref bar %bar-adjustment))
               (frame (window-frame (vector-ref bar %bar-window))))
          (when (and scroll-bar-adjust-thumb-portion frame)
            ;; "Use 30 chars per line rather than the real portion value
            ;; ... this makes the thumb less likely to resize."
            (set! portion (* (window-total-height (vector-ref bar %bar-window))
                             30))
            (set! whole (+ whole portion)))
          (let* ((top (if (<= whole 0) 0.0 (/ position whole)))
                 (shown (if (<= whole 0) 1.0 (/ portion whole)))
                 (size (max 1 (min %sb-range (inexact->exact (round (* shown %sb-range))))))
                 (value (max %sb-min
                             (min (- %sb-max size)
                                  (inexact->exact (round (* top %sb-range))))))
                 (new-step (quotient size (max 1 (if frame (frame-height frame) 24))))
                 ;; The values the widget already has, from what we last
                 ;; put there - the C reads them back from the adjustment
                 ;; and the range, two crossings each.
                 (last (vector-ref bar %bar-thumb))
                 (old-size (if last (car last) -1))
                 (old-value (if last (cadr last) 0))
                 (old-step (if last (caddr last) -1))
                 (changed #f))
            (unless (and last (= old-size size) (= old-value value)
                         (= old-step new-step))
              (let ((sets-size-and-step
                     (and (not (= old-size size))
                          (not (= old-step new-step)))))
                (when sets-size-and-step
                  (adjustment:set-page-size adj size)
                  (adjustment:set-step-increment adj new-step)
                  (adjustment:set-page-increment adj (- size (quotient size 20)))
                  (set! changed #t))
                (when (or changed (not (= old-value value)))
                  (set! pgtk-ignore-scrollbar #t)
                  (unless (= old-value value)
                    (pgtk-gtk-range-set-value
                     (pgtk-widget-pointer widget) (inexact value)))
                  (set! pgtk-ignore-scrollbar #f))
                ;; **The store is what the widget now holds, not what was
                ;; computed.** The C's nested conditions mean a size change
                ;; whose step did not change leaves the adjustment's page
                ;; size alone; recording SIZE there would make the next
                ;; redisplay skip a set the widget still needs.
                (vector-set! bar %bar-thumb
                             (list (if sets-size-and-step size old-size)
                                   value
                                   (if sets-size-and-step new-step old-step)))))))))

    (define-method (display-set-window-scroll-bar (d <pgtk-display>) window side
                                                  x y width height
                                                  portion position whole)
      ;; `pgtk_set_vertical_scroll_bar` (`pgtkterm.c:4238`): create the
      ;; widget if the window has none, move it, and set the thumb.
      ;;--------------------------------------------------------------
      (let ((bar (%pgtk-bar-for d window)))
        (cond
         ((or (not side) (<= width 0))
          (when bar
            (widget:hide (vector-ref bar %bar-box)))
          #f)
         (else
          (unless bar
            (set! bar (pgtk-make-scroll-bar d window))
            (set! (pgtk-scroll-bars d)
                  (cons (cons window bar) (pgtk-scroll-bars d))))
          ;; **A right-hand bar is flush with the frame's pixel edge.**
          ;; GNU Emacs puts it at `WINDOW_SCROLL_BAR_AREA_X (w) =
          ;; WINDOW_BOX_RIGHT_EDGE_X` - the text box's *pixel* right edge
          ;; - and gives it its configured pixel width
          ;; (`pgtk_set_vertical_scroll_bar`, `pgtkterm.c:4248`), so its
          ;; right edge is the window's pixel right edge whatever the
          ;; columns divide into. The renderer hands over a column
          ;; edge; when that edge is the frame's rightmost cell and the
          ;; frame's pixels do not divide into cells exactly, the bar
          ;; would otherwise stop several pixels short and leave the
          ;; frame background showing to its right. The leftover pixels
          ;; go to the text box's right edge instead - Emacs's right
          ;; fringe, which this tree does not have - which is why the
          ;; bar moves right by them and the gap is between the text and
          ;; the bar, not beyond it.
          (let* ((grid (* *cell-width* (car (pgtk-cells d))))
                 (alloc (car (pgtk-allocated-pixels d)))
                 (rest (if (and (eq? side 'right)
                                (> alloc grid)
                                (= (+ x width) grid))
                           (- alloc grid)
                           0)))
            (pgtk-update-scroll-bar-pos d bar (+ x rest) y width height))
          (pgtk-set-scroll-bar-thumb d bar portion position whole)
          #t))))

    (define-method (display-redeem-scroll-bars (d <pgtk-display>) windows)
      ;; The C's `redeem_scroll_bar`/`judge_scroll_bars_hook` pair: a bar
      ;; whose window no longer exists is destroyed.
      ;;--------------------------------------------------------------
      (let loop ((rest (pgtk-scroll-bars d)) (keep '()))
        (cond
         ((null? rest) (set! (pgtk-scroll-bars d) keep))
         ((memq (caar rest) windows)
          (loop (cdr rest) (cons (car rest) keep)))
         (else
          (let ((bar (cdar rest)))
            (when (pgtk-overlay d)
              (widget:destroy (vector-ref bar %bar-box))))
          (loop (cdr rest) keep)))))

    (define (with-gtk-display thunk)
      ;; Open the editor's GTK window, make it the editor's display, run
      ;; THUNK, and take it down afterwards. The counterpart of
      ;; `with-terminal'.
      ;;--------------------------------------------------------------
      ;; The name the window manager knows this window by. On Wayland the
      ;; app-id comes from the program name, which would otherwise be
      ;; `guile' - so a compositor rule cannot name this editor. Setting
      ;; both before Gtk is initialised is what makes it `schemacs'.
      ;;--------------------------------------------------------------
      (set-prgname "schemacs")
      (set-program-class "schemacs")
      ;; **Gtk needs a display, and `init-check!' answers #f when it cannot
      ;; open one.** That answer used to be thrown away, so a run with no
      ;; display went on to make a `<GtkWindow>' with no screen behind it:
      ;; Gtk logged three `GTK_IS_STYLE_PROVIDER_PRIVATE' assertions, then
      ;; dereferenced the NULL it had been handed, and the editor died
      ;; with a segmentation fault instead of saying what was wrong.
      ;;
      ;; Emacs dies in the same place for the same reason - `gtk_init'
      ;; (`pgtkterm.c:7133') exits the process when there is no display -
      ;; but it says so first. This says so in this tree's own words, as
      ;; `check-cairo!' does for its missing primitive.
      (unless (init-check!)
        (simple-format (current-error-port)
                       "~a: cannot open a display for the Gtk window.~%"
                       "schemacs")
        (simple-format (current-error-port)
                       "~%  Gtk needs a display: a Wayland compositor (`WAYLAND_DISPLAY')~%")
        (simple-format (current-error-port)
                       "  or an X server (`DISPLAY'). An `ssh' login has neither unless~%")
        (simple-format (current-error-port)
                       "  it forwards one.~%~%")
        (simple-format (current-error-port)
                       "  `~a' with no `-w' is a terminal editor and needs no display~%"
                       "schemacs")
        (simple-format (current-error-port)
                       "  at all.~%")
        (exit 1))
      ;; **The back door can be woken here, so nothing has to poll for
      ;; it.** The shared module's `repl-wake' is how a front end says
      ;; it can be told that the REPL has work; Gtk says it with an idle
      ;; callback, which the main loop runs out of the very
      ;; `g_main_loop_run' the read is blocked in. `keyboard.sld' asks
      ;; whether a wake exists and only shortens its waits when none does
      ;; - which is where this editor's idle CPU went (see
      ;; `pgtk-wait!': with the back door open the wait was capped at
      ;; 100 ms and every one of those turns cost ~13 ms of guile-gi
      ;; crossings).
      ;;
      ;; **It is a global and not a parameter**, because the server's
      ;; reader thread - which is what calls the wake - is made by
      ;; `start-repl!' before this front end exists, and a fluid's value
      ;; is captured per thread when the thread is made. As a parameter
      ;; this read `#f' in every server thread for ever, so nothing ever
      ;; woke the editor and only a keystroke let a queued expression
      ;; run. See `(scheme-utils repl server)''s `repl-wake!'.
      ;;
      ;; The wake is handed a thunk to run on the thread that owns the
      ;; program's state; this front end runs `poll-repl!' instead, which is the
      ;; same thing with the "no door open" guard on it. The parameter is named
      ;; and ignored: the arity is the contract.
      (repl-wake! (lambda (drain)
                    (idle-add 0 (lambda (data) (poll-repl!) #f) #f)))
      ;; **The font is settled before the window is made**, because the
      ;; window's pixel size is the number of rows and columns times a
      ;; cell, and a cell is the font's. Opening the window first sized it
      ;; from whatever metrics the module was born with (18-pixel rows)
      ;; and then realized the font (20) - so a window asked for 24 rows
      ;; held 21. Emacs has the same order for the same reason: the font
      ;; is loaded when the frame is created, and `x_window' sizes itself
      ;; from `FRAME_COLS' × `FRAME_COLUMN_WIDTH'.
      (pgtk-ensure-font!)
      ;; **This front end's `menu-bar-open`.** GNU Emacs's `menu-bar-open`
      ;; asks the *frame's type* which toolkit function to call
      ;; (`menu-bar.el:2859`); here the front end installs its own before
      ;; any key can be read, the same way it installs its frame creator
      ;; and its REPL wake.
      (*menu-bar-open-function* pgtk-menu-bar-open)
      (let ((d (pgtk-open-window 80 24)))
        (current-display d)
        ;; How `input-pending-p` asks this front end: the events the
        ;; signal handlers have queued and no read has taken. Emacs asks
        ;; `kbd_buffer`, which those handlers feed; this queue is the
        ;; same place one level up.
        (*input-pending-p-function*
         (lambda () (pair? (pgtk-queue d))))
        (initialize-pgtk-faces! d)
        ;; **The input queue's second reader.** A key that arrives while
        ;; a redisplay is running is queued, and this front end's
        ;; outermost loop has no read to collect it; the redisplay
        ;; dispatches whatever arrived as soon as it has finished
        ;; (`*after-redisplay-hook*`, which `redisplay-frames!` runs).
        ;; Without it a key pressed during the cursor-blink repaint - or
        ;; during the redisplay after a command - sat in the queue until
        ;; the next key. (The `C-s`-for-ever bug was not this: it was
        ;; Return arriving as a symbol; see `isearch-read-key`.)
        (parameterize ((*after-redisplay-hook*
                       (lambda ()
                         (let ((dispatch (*dispatch-event*)))
                           (when (and dispatch (null? *pgtk-running*))
                             (pgtk-drain-queue! (current-display)
                                                dispatch))))))
        (dynamic-wind
         (lambda () #t)
         thunk
         (lambda ()
           (pgtk-close-window! d)
           ;; Clear the editor's display only when this was the last
           ;; window: with a second one open the editor still has one.
           (unless (pair? (*pgtk-displays*)) (current-display #f)))))))

    ;;----------------------------------------------------------------
    ;; The selections
    ;;
    ;; `pgtk-win.el''s four `gui-backend-*' methods, which are the C
    ;; DEFUNs of `pgtkselect.c'; `select.sld''s `gui-backend-*' reach
    ;; them through `dispnew''s selection generics, whose dispatch is
    ;; the display. A text terminal gets the default methods, which
    ;; answer #f - a terminal has no selections, and so an `emacs -nw'
    ;; kill and yank stay inside the kill ring. This display answers
    ;; with Gtk's clipboard.
    ;;
    ;; Gtk's clipboard and not the raw `gdk_selection_owner_set'
    ;; protocol `pgtkselect.c' speaks, because the clipboard *is* that
    ;; protocol as the toolkit abstracts it, and every other GTK
    ;; program talks to it through GtkClipboard. What is kept of the C
    ;; is the bookkeeping: the `selections' slot above is
    ;; `LOCAL_SELECTION' (`pgtkselect.c:116'), which
    ;; `pgtk-selection-owner-p' answers from.
    ;;
    ;; The C functions come through Guile's own FFI rather than
    ;; guile-gi, which binds no `clipboard:get': `gtk_clipboard_get''s
    ;; GdkAtom parameter carries no GType, and guile-gi skips functions
    ;; whose arguments it cannot map.
    ;;
    ;; The four generics MUST be imported from `dispnew' or the
    ;; `define-method's below make *new* generics of their own: the
    ;; dispatch through `select.sld' still resolves to `dispnew''s,
    ;; whose default methods answer #f, and the clipboard silently
    ;; receives nothing - which is what M-w did, and what this bug was.
    ;;------------------------------------------------------------------

    (define gtk-selection-lib (dynamic-link "libgtk-3.so.0"))
    (define gdk-selection-lib (dynamic-link "libgdk-3.so.0"))
    ;; `g_free' - GtkClipboard's text comes out as a `gchar *' that the
    ;; caller owns (its documentation: "free the returned value"), and
    ;; only GLib knows how. `libgobject-2.0' exports it.
    (define gobject-selection-lib (dynamic-link "libgobject-2.0.so.0"))

    (define (selection-foreign-fn lib name ret args)
      (pointer->procedure ret (dynamic-func name lib) args))

    (define gdk-atom-intern
      (selection-foreign-fn gdk-selection-lib "gdk_atom_intern" '* (list '* int)))
    ;; `gdk_selection_owner_get_for_display' - the owner of a selection,
    ;; or NULL. **It does not wait**, which is the point: a menu's
    ;; `:enable` form asks this on every rebuild, and the GtkClipboard
    ;; question below it (`gtk_clipboard_wait_...`) asks the owner and
    ;; waits for its answer. Emacs's `pgtk-selection-exists-p`
    ;; (`pgtkselect.c:1779`) asks GDK exactly this question.
    (define gdk-selection-owner-get-for-display
      (selection-foreign-fn gdk-selection-lib
                            "gdk_selection_owner_get_for_display"
                            '* (list '* '*)))
    ;; `gdk_window_get_display' - the display a `GdkWindow *' is on.
    ;; `gtk_widget_get_window` (this file's FFI one) answers a raw
    ;; pointer, so the display has to be asked for with C functions too.
    (define gdk-window-get-display
      (selection-foreign-fn gdk-selection-lib "gdk_window_get_display"
                            '* (list '*)))
    ;; GDK's other direction: an atom's *name*, which is the only way to
    ;; tell one from another across the FFI. `gdk_atom_intern' interns by
    ;; name, so the atom `GDK_SELECTION_TYPE_ATOM' *is* the atom for the
    ;; string "ATOM" - `gdk_atom_intern_static_string ("ATOM")' - which is
    ;; why every comparison below is by name and none needs the C's
    ;; constants. The answer is a `gchar *' that the caller frees.
    (define gdk-atom-name
      (selection-foreign-fn gdk-selection-lib "gdk_atom_name" '* (list '*)))
    (define gtk-clipboard-get
      (selection-foreign-fn gtk-selection-lib "gtk_clipboard_get" '* (list '*)))
    (define gtk-clipboard-set-text
      (selection-foreign-fn gtk-selection-lib "gtk_clipboard_set_text"
                            void (list '* '* int)))
    (define gtk-clipboard-clear
      (selection-foreign-fn gtk-selection-lib "gtk_clipboard_clear"
                            void (list '*)))
    (define gtk-clipboard-wait-is-text-available?
      (selection-foreign-fn gtk-selection-lib "gtk_clipboard_wait_is_text_available"
                            int (list '*)))
    ;; `gtk_clipboard_wait_for_text' is Gtk's convenience for the one
    ;; target `UTF8_STRING' and **it is what `get-selection' used to call
    ;; whatever it was asked for** - so a TARGETS request, an ATOM
    ;; request, a LENGTH request all came back as the clipboard's text,
    ;; and that is the departure the port below removes. It is gone
    ;; rather than kept for the text targets, because the general read
    ;; answers those too, and by the coding system the target names rather
    ;; than by Gtk's guess.
    ;;
    ;; (Its one trap, recorded because it cost an afternoon: a NULL
    ;; pointer comes back through the FFI as a *true* pointer object, so
    ;; an empty clipboard has to be asked about with `null-pointer?' and
    ;; not with `(if text ...)'.)
    ;;
    ;; **The read that takes a *target*.** `gtk_clipboard_wait_for_contents'
    ;; converts the selection to the target atom asked
    ;; for and answers a `GtkSelectionData *' (transfer full) holding the
    ;; *bytes*, which is what `pgtk_get_window_property_as_lisp_data'
    ;; reads in the C - there via `gdk_selection_property_get' after a
    ;; `GDK_SELECTION_NOTIFY'. Gtk does the waiting inside the same nested
    ;; main loop the read already runs in, so the C's
    ;; `wait_reading_process_output' + atimer + timeout machinery is
    ;; Gtk's and is not ported: what the C does with the property once it
    ;; has it is what is below.
    (define gtk-clipboard-wait-for-contents
      (selection-foreign-fn gtk-selection-lib "gtk_clipboard_wait_for_contents"
                            '* (list '* '*)))
    ;; The four accessors of what came back. `GtkSelectionData' is the C's
    ;; `(data, length, data_type, format, target)' quintuple - the same
    ;; five things `pgtk_get_window_property' fills in - and its `data' is
    ;; the `unsigned char *' the property held.
    (define gtk-selection-data-get-data
      (selection-foreign-fn gtk-selection-lib "gtk_selection_data_get_data"
                            '* (list '*)))
    (define gtk-selection-data-get-length
      (selection-foreign-fn gtk-selection-lib "gtk_selection_data_get_length"
                            int (list '*)))
    (define gtk-selection-data-get-data-type
      (selection-foreign-fn gtk-selection-lib "gtk_selection_data_get_data_type"
                            '* (list '*)))
    (define gtk-selection-data-get-format
      (selection-foreign-fn gtk-selection-lib "gtk_selection_data_get_format"
                            int (list '*)))
    (define gtk-selection-data-free
      (selection-foreign-fn gtk-selection-lib "gtk_selection_data_free"
                            void (list '*)))
    (define gtk-get-current-event-time
      (selection-foreign-fn gtk-selection-lib "gtk_get_current_event_time"
                            unsigned-int '()))
    (define g-free
      (selection-foreign-fn gobject-selection-lib "g_free" void (list '*)))

    (define (selection-atom selection)
      ;; A selection symbol - `PRIMARY', `SECONDARY', `CLIPBOARD' - as a
      ;; GdkAtom. GDK expects these literal upper-case names, as
      ;; `pgtk-own-selection-internal''s docstring says: "(Those are
      ;; literal upper-case symbol names, since that's what GDK
      ;; expects.)"
      ;;
      ;; This is `symbol_to_gdk_atom' (`pgtkselect.c:119') as far as this
      ;; tree needs it. The C's three special cases -
      ;; `GDK_SELECTION_PRIMARY'/`_SECONDARY'/`_CLIPBOARD' - are the atoms
      ;; for the strings "PRIMARY"/"SECONDARY"/"CLIPBOARD"
      ;; (`gdk_atom_intern_static_string'), so interning the name is the
      ;; same atom; and the C's nil case (GDK_NONE) is not reached,
      ;; because `target-type' is checked to be a symbol before it gets
      ;; here and a selection is always one of the three.
      ;;--------------------------------------------------------------
      (gdk-atom-intern (string->pointer (symbol->string selection) "UTF-8") 0))

    (define (atom-name-string atom)
      ;; `gdk_atom_to_symbol' (`pgtkselect.c:138')'s first half: the
      ;; atom's name as a Scheme string, or #f for GDK_NONE and for an
      ;; atom that has none. The returned `gchar *' is ours to free.
      ;;--------------------------------------------------------------
      (and atom
           (not (null-pointer? atom))
           (let ((p (gdk-atom-name atom)))
             (and p
                  (not (null-pointer? p))
                  (let ((s (pointer->string p -1 "UTF-8")))
                    (g-free p)
                    s)))))

    (define (gdk-atom-to-symbol atom)
      ;; `gdk_atom_to_symbol' (`pgtkselect.c:138'): `(intern (gdk_atom_name
      ;; atom))' - a *symbol*, which is what a 32-bit ATOM selection data
      ;; row decodes to.
      ;;--------------------------------------------------------------
      (let ((name (atom-name-string atom)))
        (and name (string->symbol name))))

    (define *selection-clipboards* (make-parameter '()))
    ;; ^ `((SELECTION . <clipboard-pointer>) ...)'. `gtk_clipboard_get'
    ;; answers the same object for the same atom, so this is a cache,
    ;; not the ownership - that is the display's `selections' slot.

    (define (selection-clipboard selection)
      (or (assq-ref (*selection-clipboards*) selection)
          (let ((clip (gtk-clipboard-get (selection-atom selection))))
            (*selection-clipboards*
             (cons (cons selection clip) (*selection-clipboards*)))
            clip)))

    ;;----------------------------------------------------------------
    ;; Reading our own selection - `pgtk_get_local_selection'
    ;;----------------------------------------------------------------

    (define (local-selection d selection)
      ;; `LOCAL_SELECTION' (`pgtkselect.c:116'): the process's own record
      ;; of what it has asserted for SELECTION, as
      ;;
      ;;     (SELECTION VALUE TIMESTAMP FRAME)
      ;;
      ;; - the C's four-element `selection_data' list, `assq''d in the
      ;; terminal's `Vselection_alist'. This is the display's `selections'
      ;; slot, and it is **not** a question to GDK: Emacs answers a read
      ;; of its own selection out of here rather than round-tripping
      ;; through the server, which is what makes `(gui-get-selection
      ;; 'CLIPBOARD 'TARGETS)' answer with the target vector instead of
      ;; the text.
      ;;--------------------------------------------------------------
      (assq selection (pgtk-selections d)))

    (define (pgtk-get-local-selection d selection target-type local-request)
      ;; GNU Emacs's `pgtk_get_local_selection' (`pgtkselect.c:236'):
      ;; "Return the value of SELECTION for TARGET-TYPE, or nil if we do
      ;; not own SELECTION."
      ;;
      ;; LOCAL-REQUEST is the C's flag: true when the request came from
      ;; this process (`pgtk-get-selection-internal') and false when we
      ;; are answering another program's. It is passed straight to the
      ;; converter, where it decides whether TYPE is nil or the target -
      ;; and a nil TYPE is what makes the conversion free
      ;; (`xselect--encode-string' answers the string as it stands).
      ;; Every call here is local: the foreign-request path is Gtk's,
      ;; which answers with the text it was given rather than with the
      ;; converters. That is a departure and it is named on
      ;; `set-selection!'.
      ;;
      ;; Four things of the C's, in its order:
      ;;
      ;;   1. **TIMESTAMP is a special case** and never reaches the
      ;;      converter table - its answer is the timestamp in the local
      ;;      entry, the third element.
      ;;   2. `CHECK_SYMBOL (target_type)' - a target is a symbol, and
      ;;      that check is also what the table's `eq?' lookup needs.
      ;;   3. **A string value's text properties are consulted first**:
      ;;      `(get-text-property 0 target_type tem)', so a string can
      ;;      carry an alternative value for one target. There are no
      ;;      text properties on a selection string here - the value is
      ;;      whatever `gui-set-selection' was handed - so this arm
      ;;      answers nil and is written as the `#f' it is.
      ;;   4. the handler is called, and then the value it answered is
      ;;      **checked for transmissibility** - string, vector, symbol,
      ;;      integer, nil, or a `cons_to_signed' pair - and an error
      ;;      says so when it is none of those.
      ;;--------------------------------------------------------------
      (let ((local (local-selection d selection)))
        (if (not local)
            #f
            (if (eq? target-type 'TIMESTAMP)
                (list-ref local 2)
                (let ((handler (assq-ref (*selection-converter-alist*)
                                         target-type)))
                  ;; CHECK_SYMBOL: `target-type''s symbolness is what the
                  ;; `eq?' lookup above has already required.
                  (unless (symbol? target-type)
                    (error "Wrong type argument: symbolp"
                           target-type))
                  (let ((value (if handler
                                   (handler selection
                                            (if local-request #f target-type)
                                            (list-ref local 1))
                                   #f)))
                    (pgtk-clean-local-selection-data
                     (pgtk-check-local-selection-value handler value))))))))

    (define (pgtk-check-local-selection-value handler value)
      ;; The C's "Make sure this value is of a type that we could
      ;; transmit to another client" (`pgtkselect.c:284'): a string, a
      ;; vector, a symbol, an integer, nil, or the `(HIGH . LOW)' pair
      ;; `CONS_TO_INTEGER' takes. Anything else is "Invalid data returned
      ;; by selection-conversion function", naming the handler and the
      ;; value.
      ;;--------------------------------------------------------------
      (let* ((check (if (and (pair? value) (symbol? (car value)))
                        (cdr value)
                        value))
             (ok? (or (string? check)
                      (vector? check)
                      (symbol? check)
                      (integer? check)
                      (not value)
                      ;; `cons_to_signed'/`cons_to_unsigned''s shape: a
                      ;; cons whose car is an integer and whose cdr is one
                      ;; or a one-element list of one.
                      (and (pair? check)
                           (integer? (car check))
                           (or (integer? (cdr check))
                               (and (pair? (cdr check))
                                    (integer? (car (cdr check)))
                                    (null? (cdr (cdr check)))))))))
        (if ok?
            value
            (error (string-append "Invalid data returned by "
                                  "selection-conversion function: "
                                  (if handler "a handler" "no handler"))))))

    (define (pgtk-clean-local-selection-data obj)
      ;; GNU Emacs's `clean_local_selection_data' (`pgtkselect.c:1547'):
      ;; the `(HIGH . LOW)' pair a number was carried as becomes the
      ;; number again, and a one-element vector becomes its element - so
      ;; `xselect-convert-to-identity''s `(vector value)' comes back as
      ;; VALUE and a LENGTH conversion comes back as a number.
      ;;
      ;; The first clause of the C's is `(cons_to_signed obj 16)' - the
      ;; pair written out as `(a b)' rather than `(a . b)'.
      ;;--------------------------------------------------------------
      (let ((obj (if (and (pair? obj)
                          (integer? (car obj))
                          (pair? (cdr obj))
                          (integer? (car (cdr obj)))
                          (null? (cdr (cdr obj))))
                     (cons (car obj) (car (cdr obj)))
                     obj)))
        (cond
         ((and (pair? obj) (integer? (car obj)) (integer? (cdr obj)))
          (cond ((= 0 (car obj)) (cdr obj))
                ((= -1 (car obj)) (- (cdr obj)))
                (else obj)))
         ((vector? obj)
          (if (= 1 (vector-length obj))
              (pgtk-clean-local-selection-data (vector-ref obj 0))
              (list->vector
               (map pgtk-clean-local-selection-data (vector->list obj)))))
         (else obj))))

    ;;----------------------------------------------------------------
    ;; Reading a foreign selection's data
    ;;----------------------------------------------------------------

    (define (selection-data-size-for-format format)
      ;; `pgtk_size_for_format' (`pgtkselect.c:1082').
      ;;--------------------------------------------------------------
      (cond ((= format 8) 1)
            ((= format 16) 2)
            ((= format 32) 4)
            (else #f)))

    (define (selection-data-to-lisp-data bytes size type-name format)
      ;; GNU Emacs's `selection_data_to_lisp_data' (`pgtkselect.c:1266')
      ;; - the table its own comment lays out:
      ;;
      ;;   Type   Format  Size   Lisp Type
      ;;   ----   ------  ----   ---------
      ;;   *      8       *      String
      ;;   ATOM   32      1      Symbol
      ;;   ATOM   32      > 1    Vector of Symbols
      ;;   *      16      1      Integer
      ;;   *      16      > 1    Vector of Integers
      ;;   *      32      1      Integer
      ;;   *      32      > 1    Vector of the above
      ;;
      ;; BYTES is the data as a bytevector and SIZE its length in bytes,
      ;; TYPE-NAME the data type's atom name ("STRING", "ATOM", ...) and
      ;; FORMAT 8, 16 or 32.
      ;;
      ;; **One departure, and it is the tree's data model rather than
      ;; this function's**: the C's 8-bit answer is a *unibyte string*
      ;; that select.el then decodes by data type
      ;; (`gui-get-selection', with the `foreign-selection' property
      ;; recording which). Guile has no unibyte string, so the bytes are
      ;; decoded to the tree's code points here and rendered as a string -
      ;; which is the same decode at the same point in the pipeline, one
      ;; function earlier. A byte no charset can read becomes U+FFFD, the
      ;; substitution the renderer already makes.
      ;;
      ;; The 16- and 32-bit cases read the elements out of BYTES with the
      ;; endianness the protocol fixed (little on every display this
      ;; tree runs on; the C reads a native `short'/`int', and so does
      ;; this) and answer the integer, or the vector of them.
      ;;
      ;; The pair form - a single 32-bit value as `(HIGH . LOW)' - is the
      ;; C's `format 32, size sizeof(int)' case, which answers a plain
      ;; integer; the pair appears only on the way *out*
      ;; (`clean_local_selection_data').
      ;;--------------------------------------------------------------
      (cond
       ;; "NULL" is the C's `QNULL' - a conversion that happened and has
       ;; no value, which is `xselect-convert-to-delete' and
       ;; `-to-save-targets'.
       ((and type-name (string=? type-name "NULL")) #f)
       ((= format 8)
        (selection-bytes->string bytes))
       ((and (= format 32)
             (or (and type-name (string=? type-name "ATOM"))
                 (and type-name (string=? type-name "ATOM_PAIR"))))
        (let ((atoms
               (map (lambda (off)
                      (gdk-atom-to-symbol (u32-at bytes off)))
                    (iota (quotient size 4)))))
          (if (= size 4)
              (car atoms)
              (list->vector atoms))))
       ((and (= format 32) (= size 4))
        (let ((n (u32-at bytes 0)))
          (if (and type-name (string=? type-name "INTEGER"))
              (if (>= n #x80000000) (- n #x100000000) n)
              n)))
       ((and (= format 16) (= size 2))
        (let ((n (u16-at bytes 0)))
          (if (and type-name (string=? type-name "INTEGER"))
              (if (>= n #x8000) (- n #x10000) n)
              n)))
       ((= format 16)
        (list->vector
         (map (lambda (off)
                (let ((n (u16-at bytes off)))
                  (if (and type-name (string=? type-name "INTEGER"))
                      (if (>= n #x8000) (- n #x10000) n)
                      n)))
              (map (lambda (i) (* i 2)) (iota (quotient size 2))))))
       (else
        (list->vector
         (map (lambda (off)
                (let ((n (u32-at bytes off)))
                  (if (and type-name (string=? type-name "INTEGER"))
                      (if (>= n #x80000000) (- n #x100000000) n)
                      n)))
              (map (lambda (i) (* i 4)) (iota (quotient size 4))))))))

    (define (u16-at bytes off)
      (let ((b (lambda (i) (bytevector-u8-ref bytes (+ off i)))))
        (+ (b 0) (* 256 (b 1)))))

    (define (u32-at bytes off)
      (let ((b (lambda (i) (bytevector-u8-ref bytes (+ off i)))))
        (+ (b 0) (* 256 (b 1)) (* 65536 (b 2)) (* 16777216 (b 3)))))

    (define (selection-bytes->string bytes)
      ;; The C's `(make_unibyte_string (char *) data, size)' and then
      ;; select.el's decode by data type (`gui-get-selection',
      ;; `select.el:391'). The coding system is chosen from the data
      ;; type, which is the same list:
      ;;
      ;;   UTF8_STRING                 utf-8
      ;;   text/plain;charset=utf-8    utf-8
      ;;   COMPOUND_TEXT               compound-text-with-extensions
      ;;   C_STRING                    nil - the bytes as they are
      ;;   STRING                      iso-8859-1
      ;;   anything else               `selection-coding-system' if set,
      ;;                               else a guess, else nothing
      ;;
      ;; Only the two the tree carries are ever reached from a foreign
      ;; selection here: the tree has no compound-text and no `text/`
      ;; guessing. A byte no charset can read comes back as an
      ;; eight-bit code point, which cannot be a Scheme character, so it
      ;; is rendered U+FFFD - `coding.sld''s deviation #4.
      ;;--------------------------------------------------------------
      (let ((decoded (decode-coding-string bytes 'utf-8)))
        (list->string
         (map (lambda (cp)
                (if (< cp #x110000) (integer->char cp) #\xfffd))
              (u32vector->list decoded)))))

    ;;----------------------------------------------------------------
    ;; `pgtk-get-selection-internal', the DEFUN
    ;;----------------------------------------------------------------

    (define *pgtk-selection-alias-alist* (make-parameter '()))
    ;; ^ `Vpgtk_selection_alias_alist': `((ALIAS . REAL) ...)', empty by
    ;; default and settable from Lisp - Emacs's exits so that a program
    ;; can say "when I ask for X, ask for Y instead". Ported because
    ;; `pgtk_get_selection_internal' consults it first; nothing here sets
    ;; it.

    (define (pgtk-get-selection-internal d selection target-type
                                         time-stamp terminal)
      ;; GNU Emacs's `pgtk-get-selection-internal' (`pgtkselect.c:1606'):
      ;;
      ;;     (pgtk-get-selection-internal SELECTION-SYMBOL TARGET-TYPE
      ;;                                  &optional TIME-STAMP TERMINAL)
      ;;
      ;; "Request the selection value from the owner. If we are the
      ;; owner, simply return our selection value. If we are not the
      ;; owner, this will block until all of the data has arrived."
      ;;
      ;; TIME-STAMP and TERMINAL are accepted and unused: the timestamp
      ;; belongs to the `gdk_selection_convert' the C makes and Gtk does
      ;; not take one, and this display *is* the terminal the parameter
      ;; names.
      ;;
      ;; The order is the C's - the alias, then the local read, then the
      ;; foreign one - and the TARGETS vector rule at the end is
      ;; bug#72254's: "A window property holding just one item is
      ;; indistinguishable from an array of one element", so a TARGETS
      ;; answer is always a vector, even when Gtk reports one target.
      ;;--------------------------------------------------------------
      (unless (symbol? selection)
        (error "Wrong type argument: symbolp" selection))
      (unless (symbol? target-type)
        (error "Wrong type argument: symbolp" target-type))
      (if (eq? target-type 'MULTIPLE)
          (error "Retrieving MULTIPLE selections is currently unimplemented")
          (let* ((alias (assq selection (*pgtk-selection-alias-alist*)))
                 (selection (if alias
                                (begin
                                  (unless (symbol? (cdr alias))
                                    (error "Wrong type argument: symbolp"
                                           (cdr alias)))
                                  (cdr alias))
                                selection))
                 (val (pgtk-get-local-selection d selection target-type #t)))
            (if val
                (let ((val (if (and (pair? val) (symbol? (car val)))
                               (let ((v (cdr val)))
                                 (if (and (pair? v) (null? (cdr v)))
                                     (car v)
                                     v))
                               val)))
                  (pgtk-clean-local-selection-data val))
                (let ((v (pgtk-get-foreign-selection d selection target-type
                                                     time-stamp)))
                  (if (and (eq? target-type 'TARGETS)
                           (or (not v) (symbol? v)))
                      (if v (vector v) (vector))
                      v))))))

    (define (pgtk-get-foreign-selection d selection target-type time-stamp)
      ;; GNU Emacs's `pgtk_get_foreign_selection' (`pgtkselect.c:1012')
      ;; and `pgtk_get_window_property_as_lisp_data' (`:1185'), which is
      ;; what `gtk_clipboard_wait_for_contents' + the accessors + the
      ;; decode below are: the C issues `gdk_selection_convert' with the
      ;; TARGET atom, waits for `GDK_SELECTION_NOTIFY', reads the property
      ;; off the requestor window and converts it. Gtk does the first
      ;; three inside the clipboard call and the last is
      ;; `selection-data-to-lisp-data'.
      ;;
      ;; The two messages on failure are the C's, when there is no data:
      ;;
      ;;   "Selection owner couldn't convert: %s"  - someone owns the
      ;;       selection but would not convert to this target;
      ;;   "No selection: %s"                      - nobody owns it.
      ;;
      ;; The C tells them apart with
      ;; `gdk_selection_owner_get_for_display'; GtkClipboard's answer to
      ;; the same question is whether the clipboard offers *any* target,
      ;; which is what `gtk_clipboard_wait_for_targets' asks. Both answer
      ;; nil and say which it was, which is the C's contract.
      ;;
      ;; The C also puts a one-second "Selection owner didn't respond"
      ;; message on an atimer while it waits and times out after
      ;; `pgtk-selection-timeout'. Gtk's wait runs the same main loop and
      ;; hosts the timeout itself, so neither is ported - named, not
      ;; forgotten.
      ;;--------------------------------------------------------------
      (and (pgtk-window d)
           (let ((clip (selection-clipboard selection))
                 (target (selection-atom target-type)))
             (let ((sd (gtk-clipboard-wait-for-contents clip target)))
               (if (or (not sd) (null-pointer? sd))
                   (begin
                     (selection-no-data-message d selection target-type)
                     #f)
                   (let* ((size (gtk-selection-data-get-length sd))
                          (format (gtk-selection-data-get-format sd))
                          (type-name (atom-name-string
                                      (gtk-selection-data-get-data-type sd)))
                          (bytes (if (> size 0)
                                     (pointer->bytevector
                                      (gtk-selection-data-get-data sd)
                                      size 0 'vu8)
                                     (bytevector))))
                     (gtk-selection-data-free sd)
                     (and (>= size 0)
                          (selection-data-to-lisp-data bytes size type-name
                                                       format))))))))

    (define (selection-no-data-message d selection target-type)
      ;; The C's `(if (for_multiple) ... (if (gdk_selection_owner_get_for_display
      ;; ...) "Selection owner couldn't convert" "No selection"))'
      ;; (`pgtkselect.c:1205-1224'). The message goes through the frame
      ;; the display belongs to, as every message in this tree does.
      ;;--------------------------------------------------------------
      (let ((frame (pgtk-frame-for d)))
        (and frame
             (set!frame-message
              frame
              (if (selection-exists? d selection)
                  (string-append "Selection owner couldn't convert: "
                                 (symbol->string target-type))
                  (string-append "No selection: "
                                 (symbol->string selection)))))))

    (define-method (get-selection (d <pgtk-display>) selection target-type)
      ;; Read SELECTION off the display. This is `pgtk-get-selection-internal'
      ;; - the C's DEFUN, called here with no TIMESTAMP and no TERMINAL,
      ;; which is how `gui-get-selection' calls it.
      ;;
      ;; **`TIMESTAMP' is no longer answered #f.** It is the C's special
      ;; case inside `pgtk_get_local_selection': when we own the
      ;; selection its answer is the timestamp recorded with it, and when
      ;; we do not own it there is no local value and the foreign read is
      ;; asked - which is the C's behaviour too, and Gtk answers it from
      ;; the selection's own time.
      ;;--------------------------------------------------------------
      (pgtk-get-selection-internal d selection target-type #f #f))

    (define-method (set-selection! (d <pgtk-display>) selection value)
      ;; Assert SELECTION holding VALUE, or - VALUE #f - disown it,
      ;; which is "there is no such selection". This is
      ;; `pgtk-own-selection-internal' and
      ;; `pgtk-disown-selection-internal' through Gtk:
      ;; `gtk_clipboard_set_text' takes the ownership and sets the
      ;; text, `gtk_clipboard_clear' gives it up - and disowning, as the
      ;; C's, does nothing when we do not own the selection.
      ;;
      ;; VALUE is typically a string. The other simple values
      ;; `gui-set-selection' admits - a symbol, an integer - convert at
      ;; *request* time in the C (`selection-converter-alist', where a
      ;; symbol becomes its name for `STRING'); here the conversion
      ;; happens at assert time, which is the same text a reader gets.
      ;;
      ;; **The local record is the C's four-element list** -
      ;; `(SELECTION VALUE TIMESTAMP FRAME)' (`pgtk_own_selection',
      ;; `pgtkselect.c:151-160', writing `list4 (selection_name,
      ;; selection_value, INT_TO_INTEGER (timestamp), frame)') - because
      ;; that is what `pgtk_get_local_selection' reads back: element 1 is
      ;; the value a converter is called with and element 2 is what a
      ;; `TIMESTAMP' request answers. It used to be a `(SELECTION .
      ;; VALUE)' pair, which had no timestamp to answer with.
      ;;
      ;; The timestamp is `gtk_get_current_event_time''s, with the C's
      ;; fallback when there is no current event (that value is
      ;; GDK_CURRENT_TIME, 0): `dpyinfo->last_user_time'. **That field is
      ;; not ported** - it is refreshed from every input event, and its
      ;; only reader is this timestamp, which nothing in this tree asks
      ;; back (select.el reads a TIMESTAMP only when `window-system' is
      ;; `x', and this front end's is `pgtk'). So the fallback is 0, and
      ;; the full C expression is written out with the missing half
      ;; named rather than left to look like an oversight.
      ;;--------------------------------------------------------------
      (if value
          (let ((text (cond ((string? value) value)
                            ((symbol? value) (symbol->string value))
                            ((integer? value) (number->string value))
                            (else value)))
                (stamp (gtk-get-current-event-time)))
            (gtk-clipboard-set-text (selection-clipboard selection)
                                    (string->pointer text "UTF-8") -1)
            (set! (pgtk-selections d)
                  (cons (list selection value stamp (*current-frame*))
                        (alist-delete selection (pgtk-selections d)))))
          ;; Don't disown the selection when we're not the owner - the
          ;; C's early return, which answers nil.
          (when (assq selection (pgtk-selections d))
            (gtk-clipboard-clear (selection-clipboard selection))
            (set! (pgtk-selections d)
                  (alist-delete selection (pgtk-selections d))))))

    (define-method (selection-owner? (d <pgtk-display>) selection)
      ;; Whether this process owns SELECTION -
      ;; `pgtk-selection-owner-p', which answers from
      ;; `LOCAL_SELECTION': the process's own record of what it has
      ;; asserted, not a question to GDK.
      ;;--------------------------------------------------------------
      (and (pgtk-window d)
           (and (assq selection (pgtk-selections d)) #t)))

    (define-method (selection-exists? (d <pgtk-display>) selection)
      ;; Whether SELECTION has an owner at all, whoever owns it - GNU
      ;; Emacs's `pgtk-selection-exists-p` (`pgtkselect.c:1747`): the
      ;; process's own record first (`LOCAL_SELECTION`), then GDK's
      ;; `gdk_selection_owner_get_for_display`.
      ;;
      ;; **It must not wait.** Emacs asks this from a menu item's
      ;; `:enable` form, which is evaluated whenever the menu bar or tool
      ;; bar is rebuilt - and an ordinary text editor's bar has a Paste
      ;; button. The GtkClipboard question this replaced
      ;; (`gtk_clipboard_wait_is_text_available`) asks the owner and
      ;; blocks for the answer, which puts another program's response
      ;; time inside this editor's redisplay. GDK's owner query is a
      ;; property of the display and answers at once.
      ;;--------------------------------------------------------------
      (and (pgtk-window d)
           (or (and (assq selection (pgtk-selections d)) #t)
               (let ((owner (gdk-selection-owner-get-for-display
                             (pgtk-display-pointer d)
                             (selection-atom selection))))
                 (and owner (not (null-pointer? owner)) #t)))))

    (define (pgtk-display-pointer d)
      ;; The `GdkDisplay *' of D's window, for the C functions the
      ;; typelib does not surface. `gtk_widget_get_window` and
      ;; `gdk_window_get_display` are both FFI calls here, so what comes
      ;; back is a raw pointer the whole way - the GdkWindow the widget
      ;; holds is not a gi proxy in this tree.
      ;;--------------------------------------------------------------
      (let ((gdkwin (gtk-widget-get-window (pgtk-widget-pointer (pgtk-window d)))))
        (and gdkwin
             (not (null-pointer? gdkwin))
             (let ((display (gdk-window-get-display gdkwin)))
               (and display (not (null-pointer? display)) display)))))

    ))
