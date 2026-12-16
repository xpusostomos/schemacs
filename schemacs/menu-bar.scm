(define-library (schemacs menu-bar)
  ;; This library mirrors GNU Emacs's `lisp/menu-bar.el' - the bars
  ;; themselves: the `[menu-bar]' keymap every active map contributes to,
  ;; the standard menus, and the commands they are made of.
  ;;
  ;; **What is here is what this tree can back.** `menu-bar.el' is three
  ;; thousand lines and most of its items name commands this editor does
  ;; not have yet; an item that names one would be a menu entry that
  ;; signals when clicked. Each omission is listed below with the thing
  ;; it is waiting for, which is the accounting `AGENTS.md` asks for, and
  ;; the entries that are here are the C's own - same keys in the same
  ;; order, same labels, same `:help` strings - so that adding one later
  ;; is a line, not a rewrite.
  ;;
  ;; **All six menus are here**: File, Edit, Options, Buffers, Tools and
  ;; Help, in `menu-bar.el`'s own definition and display orders. What
  ;; each leaves out is listed; the omission is always a command this
  ;; tree does not have, never an item left for later.
  ;;
  ;;   File: "Print" is the two `lpr.el` entries; the four PostScript
  ;;     ones (ps-print), Undelete Frame (frame.c's deleted-frame ring),
  ;;     New Frame on Monitor/Display Server and Recover Crashed Session
  ;;     (auto-save) are not here.
  ;;
  ;;   Edit: "Go To" is Goto Line, Goto Beginning and Goto End - the
  ;;     xref and tags items are not ported - and "Fill" is here.
  ;;     Bookmarks, the nonincremental Search submenu, "Paste from Kill
  ;;     Menu" (needs a menu built from a list at click time) and
  ;;     "Clear" (`delete-active-region') are not.
  ;;
  ;;   Options: the Customize submenu (`menu-bar-custom-menu', the whole
  ;;     of Emacs's list - the options, faces, groups, the changed/saved
  ;;     scans and the theme chooser), the Show/Hide submenu carrying the
  ;;     toggles this tree has (Tool Bar/Tab Bar/Menu Bar, Tooltips,
  ;;     Scroll Bar, Fringe, Window Tab Line, Size/Line/Column
  ;;     indication), the Line Wrapping submenu its three commands, the
  ;;     Multilingual Environment the coding-system commands. Save
  ;;     Options (no custom-file writer), Packages, the font panel, the
  ;;     debugger toggles (no `debug-on-error`), CUA, uniquify,
  ;;     save-place/desktop, Battery/Time, Speedbar/Outlines, line
  ;;     numbers and Window Divider are not.
  ;;
  ;;   Tools: Compile, Compile Project, the Project submenu, the Shell
  ;;     Commands submenu and the three Ediff menus (Compare, Merge,
  ;;     Apply Patch - `ediff-hook.scm`, which carries the items whose
  ;;     commands this tree has); grep, gdb, spell and vc are not
  ;;     ported.
  ;;
  ;;   Help: the Describe submenu (buffer modes, key, command,
  ;;     function, variable, face, bindings, coding system). The manuals,
  ;;     tutorials, apropos and bug reporting need Info, mail and
  ;;     apropos, which are not ported.
  ;;
  ;; `menu-bar-mode` and `menu-bar-lines` are here: the mode sets the
  ;; frame parameter on every frame, and a frame with no parameter shows
  ;; the bar (`%frame-menu-bar-lines`).
  ;;--------------------------------------------------------------

  (import
    ;; `define-custom' - the C variables `cus-start.el' makes
    ;; customizable (see the declaration below).
    (only (schemacs custom) define-custom)
    (scheme base)
    (scheme eval)
    (only (guile) current-module catch throw)
    ;; The key sequence a binding is written with, and the map it is
    ;; written into.
    (only (schemacs keymap)
          make-sparse-keymap define-key %keymap-lookup *default-keymap*
          keymap-bindings %set!keymap-order! keymap-type? map-keymap)
    ;; `substitute-key-definition` builds `tty-menu-navigation-map`, and
    ;; `event-end` is `popup-menu-normalize-position`'s.
    (only (schemacs subr)
          substitute-key-definition event-end posn-x-y posn-window
          ;; `menu-bar-separator` is `subr.el:7700`'s defconst; it is
          ;; imported and re-exported here for the callers that have
          ;; always found it in this library.
          menu-bar-separator)
    ;; `menu-bar-open` asks which kind of display the frame is on, which
    ;; is what decides whether the toolkit opens the bar.
    (only (schemacs dispnew) window-system-display?)
    ;; `popup-menu` is where a menu selection becomes a command.
    (only (schemacs command)
          run-command command-record-of command-record-named
          command-interactive-spec command-type?)
    ;; The Buffers menu rebuilds its keymap in place, so the clearing is
    ;; here: `hash-clear!` is Guile's, and the order list is the keymap's
    ;; own export.
    ;; `syntax-case` and `datum->syntax` build `menu-bar-make-mm-toggle`'s
    ;; quoted item with the *caller's* symbol, as `easy-mmode`'s macros do.
    (only (guile) caddr datum->syntax format filter hash-clear! sort
          syntax syntax->datum syntax-case)
    ;; the debug guard's report, and `display` (not `(scheme base)`'s)
    (only (scheme write) display)
    (only (schemacs character) kbd)
    ;; The Ediff menus (`ediff-hook.el`, preloaded by Emacs's
    ;; `loadup.el`); `menu-bar.el`'s Tools menu points at them
    ;; (`menu-bar.el:1899'-`:1905').
    (only (schemacs vc ediff-hook)
          menu-bar-ediff-menu menu-bar-ediff-merge-menu
          menu-bar-epatch-menu menu-bar-ediff-misc-menu)
    ;; `menu-bar-final-items` is `keyboard.c`'s variable, which
    ;; `menu-bar.el` sets (`:46`).
    (only (schemacs keyboard)
          *menu-bar-final-items* abort-recursive-edit key-binding
          lookup-keymaps)
    (only (schemacs core seq) seq-position)
    ;; `last-command-event` is `keyboard.c`'s variable by the C's file
    ;; list, and `command.scm`'s by this tree's import graph (the command
    ;; loop sets it, and the loop's library is above both).
    (only (schemacs command) *last-command-event* define-command)
    ;; The Edit menu's commands.
    (only (schemacs simple)
          kill-region kill-ring-save yank undo undo-redo mark-whole-buffer
          ;; The line-wrapping commands' bodies.
          visual-line-mode toggle-truncate-lines
          ;; The undo state its `:enable` expressions read: Emacs's
          ;; `undo--last-change-was-undo-p`, `last-command` and the kill
          ;; ring's `or` arm.
          undo--last-change-was-undo-p *last-command* *kill-ring*
          ;; The commands `tty-menu-navigation-map` substitutes for: the
          ;; map takes *their* keys and re-binds them to the `tty-menu-*`
          ;; symbols `term.c` interprets.
          keyboard-quit next-line previous-line insert-newline
          right-char left-char)
    (only (schemacs cmds) forward-char backward-char)
    (only (schemacs isearch) isearch-forward isearch-backward
          isearch-forward-regexp isearch-backward-regexp
          isearch-forward-word isearch-forward-symbol
          isearch-update-ring search-ring regexp-search-ring
          ;; The nonincremental searches run `isearch-search-fun-default`
          ;; with `search-default-mode` as the mode, exactly as the C's
          ;; two `let`s do.
          search-default-mode isearch-search-fun-default
          isearch-regexp isearch-regexp-function
          ;; The Default Search Options submenu's modes.
          word-search-regexp isearch-symbol-regexp)
    ;; The Search submenu's four nonincremental searches.
    (only (schemacs search) search-forward search-backward
          re-search-forward re-search-backward)
    (only (schemacs replace)
          query-replace query-replace-regexp replace-string)
    ;; "Execute Command" is callint.c's prompt, and the prompt is the
    ;; minibuffer's.
    (only (schemacs minibuffer) execute-extended-command)
    ;; The File menu's commands. `kill-buffer` is the *command* (the
    ;; mechanism is `%kill-buffer`), which is what a menu item runs.
    (only (schemacs files)
          find-file find-file-read-args find-file-existing
          insert-file save-buffer write-file revert-buffer
          kill-buffer save-buffers-kill-terminal)
    (only (schemacs window)
          split-window-below split-window-right delete-other-windows
          switch-to-buffer next-buffer previous-buffer)
    ;; "List All Buffers" is `buff-menu.el`'s, which `menu-bar.el` names.
    (only (schemacs buff-menu) list-buffers)
    (only (schemacs fileio) file-name-directory-part)
    (only (schemacs frame) make-frame-command delete-frame
          ;; `posnp`'s windowp test - subr.el's function, placed below
          ;; because windowp lives in `frame.scm`.
          window-type?
          *echo-area-buffer*
          ;; `tty-menu-open-use-tmm` is this file's in Emacs; it lives in
          ;; `frame.scm` so that `display-popup-menus-p` can read it, and
          ;; is re-exported below.
          *tty-menu-open-use-tmm*)
    ;; `popup-menu`'s "we were given a map for the menu-bar item" lookup
    ;; reads the buffer's own map too.
    (only (schemacs buffer) buffer-local-keymap)
    ;; The menu itself - `x-popup-menu` (`menu.c:1433`).
    (only (schemacs menu) x-popup-menu)
    ;; The Project menu and the project entries in File/Edit/Tools/Buffers
    ;; (`menu-bar.el:230`, `:366`, `:420`, `:1788`, `:1810`, `:1931`,
    ;; `:2458`). Every item holds its command *symbol*, as Emacs's data
    ;; does, so this library needs no import from project.el; project.scm
    ;; imports `menu-bar-project-item` back for the mode-line map. Importing
    ;; project here would close the cycle project -> shell -> bookmark ->
    ;; menu-bar.
    (only (schemacs dired) dired dired-from-menubar)
    ;; The predicates the `:enable` expressions read. They are evaluated
    ;; by `menu-item-eval-property` when the bar is built, in the
    ;; editor's own environment - so they are the *functions* this tree
    ;; spells Emacs's variables with: `mark-active` is `(mark-active)`,
    ;; and `buffer-read-only` is `(buffer-read-only? (current-buffer))`.
    (only (schemacs buffer)
          buffer-list buffer-local-value buffer-name current-buffer
          buffer-read-only? buffer-modified-p buffer-file-name
          ;; The line-wrapping wrappers write `word-wrap` and read
          ;; `truncate-lines` through the buffer's slots - `simple.el`'s
          ;; `setq` of the C variables.
          set-buffer-local-value! buffer-truncate-lines
          ;; Emacs's `buffer-undo-list`, which the Undo and Redo items'
          ;; `:enable` expressions read.
          text-editor-undo-list
          ;; `toggle-case-fold-search` toggles buffer.c's
          ;; `case-fold-search`.
          *case-fold-search*)
    ;; The Paste item asks whether anything owns the clipboard -
    ;; `select.el`'s question, over the display's own answer.
    (only (schemacs select) gui-backend-selection-exists-p)
    ;; The menu lists frames as well as buffers, which is what
    ;; `frame-or-buffer-changed-p` compares.
    (only (schemacs frame) frame-list frame-name
          ;; `menu-bar-frame-for-menubar` and its three callers: the
          ;; frame whose bar is being built, its live/visible test and
          ;; its selected window's minibuffer test.
          frame-type? frame-parameter frame-selected-window frame-visible-p
          window-minibuffer-p)
    ;; The hook that rebuilds the Buffers menu, `xdisp.c`'s, and the
    ;; frame the bar is being built for.
    (only (schemacs xdisp)
          *menu-bar-update-hook* *menu-updating-frame*
          menu-item-width posn-at-x-y redisplay-frames!
          ;; The toggle commands' `(force-mode-line-update t)`
          ;; (`menu-bar.el:757`), which redraws the tick.
          force-mode-line-update)
    ;; The debugger toggles' variables - `eval.c`'s DEFVARs, `cus-start.el`'s
    ;; custom entries.
    (only (schemacs eval) debug-on-error debug-on-quit)
    ;; `menu-bar-mode` sets the parameter on every frame, and rewrites
    ;; `default-frame-alist` when it is there.
    (only (schemacs frame)
          *frame-list* set-frame-parameter *default-frame-alist*
          selected-frame frame-live-p mouse-position %frame-menu-bar-lines
          frame-output
          frame-menu-bar-items frame-menu-bar-items-used)
    (only (schemacs command)
          current-prefix-arg called-interactively? uarg->integer)
    (only (schemacs subr) assq-delete-all)
    (only (schemacs marker) marker-position)
    ;; "Menu Bar mode disabled ..." - `message` is `editfns.c`'s.
    (only (schemacs editfns) message)
    ;; The Show/Hide entries set their variables the way Customize does,
    ;; which is the only route that runs a `define-custom`'s `:set`.
    (only (schemacs cus-edit) customize-set-variable
          customize-mark-to-save custom-save-all)
    (only (schemacs symbol-props) get)
    ;; "Multilingual Environment" is `mule-cmds.el`'s menu.
    (only (schemacs international mule-cmds) mule-menu-keymap)
    ;; The two seams `mouse.scm` leaves for this library: the popup a
    ;; mode-line menu is shown with, and the Edit menu the major-mode
    ;; menu falls back to. Imported here - and not `menu-bar` there -
    ;; because `menu-bar` imports `isearch` -> `help-fns` -> `help` ->
    ;; `mouse`, so the dependency runs this way only.
    (only (schemacs mouse)
          *popup-menu-function* *menu-bar-edit-menu*))

  (export
   menu-bar-separator
   menu-bar-custom-menu
   menu-bar-file-menu menu-bar-edit-menu menu-bar-print-menu
   menu-bar-goto-menu menu-bar-options-menu menu-bar-tools-menu
   menu-bar-project-menu menu-bar-project-item
   menu-bar-help-menu menu-bar-describe-menu
   menu-bar-line-wrapping-menu menu-bar-showhide-menu
   menu-bar-showhide-scroll-bar-menu menu-bar-showhide-fringe-menu
   menu-bar-showhide-tool-bar-menu menu-bar-shell-commands-menu
   ;; The small predicates and the Show/Hide commands
   ;; (`menu-bar.el:1000-1460`, `:2204-2235`).
   menu-bar-frame-for-menubar menu-bar-positive-p
   menu-bar-menu-frame-live-and-visible-p menu-bar-non-minibuffer-window-p
   toggle-menu-bar-mode-from-frame
   menu-bar--visual-line-mode-enable menu-bar--toggle-truncate-long-lines
   menu-bar--wrap-long-lines-window-edge
   menu-bar-no-scroll-bar menu-bar-left-scroll-bar menu-bar-right-scroll-bar
   menu-bar-showhide-fringe-menu-customize-disable
   menu-bar-showhide-fringe-menu-customize-left
   menu-bar-showhide-fringe-menu-customize-right
   menu-bar-showhide-fringe-menu-customize-reset
   menu-bar-set-tool-bar-position
   menu-bar-showhide-tool-bar-menu-customize-disable
   menu-bar-showhide-tool-bar-menu-customize-enable-left
   menu-bar-showhide-tool-bar-menu-customize-enable-right
   menu-bar-showhide-tool-bar-menu-customize-enable-top
   menu-bar-showhide-tool-bar-menu-customize-enable-bottom
   menu-find-file-existing
   menu-bar-i-search-menu menu-bar-replace-menu menu-bar-search-menu
   ;; The Options menu's Default Search Options submenu and the commands
   ;; its items run (`menu-bar.el:1484`).
   menu-bar-search-options-menu
   menu-bar-search-literal menu-bar-search-regexp
   menu-bar-search-words menu-bar-search-symbols
   toggle-case-fold-search
   ;; The debugger toggles (`menu-bar.el:1578`-`:1587`).
   toggle-debug-on-error toggle-debug-on-quit menu-bar-options-save
   menu-bar-last-search-type
   nonincremental-search-forward nonincremental-search-backward
   nonincremental-re-search-forward nonincremental-re-search-backward
   nonincremental-repeat-search-forward nonincremental-repeat-search-backward
   kill-this-buffer kill-this-buffer-enabled-p
   delete-frame-enabled-p
   *menu-bar-close-window*
   menu-bar-mode *menu-bar-mode*
   ;; The Buffers menu and what it is built from.
   global-buffers-menu-map menu-bar-update-buffers
   frame-or-buffer-changed-p
   *buffers-menu-max-size* *buffers-menu-buffer-name-length*
   *buffers-menu-show-directories* *buffers-menu-show-status*
   ;; The terminal's menu machinery - `menu-bar.el:2690-3060`.
   *menu-bar-open-function*
   *tty-menu-open-use-tmm* *tty-menu--initial-menu-x*
   tty-menu-navigation-map *tty-menu-navigation-map*
   menu-bar-menu-at-x-y popup-menu popup-menu-normalize-position
   menu-bar-keymap menu-bar-item-at-x *tmm-menubar-function*
   menu-bar-open menu-bar-define-mouse-key)

  (begin

    ;;----------------------------------------------------------------
    ;; The bar's own keymap - `menu-bar.el:38-46`
    ;;----------------------------------------------------------------

    ;; "Don't clobber an existing menu-bar keymap, to preserve any menu-bar
    ;; key definitions made in loaddefs.el."
    (unless (%keymap-lookup *default-keymap* 'menu-bar)
      (define-key *default-keymap* (kbd "<menu-bar>")
                  (make-sparse-keymap "menu-bar")))

    ;; "Force Help item to come last, after the major mode's own items."
    ;; `menu-bar-keymap` is where this is applied (`seq-position` over
    ;; the list), which is how the bar reads File Edit Options Buffers
    ;; Tools Help although Help is defined last and `define-key` prepends.
    (set! *menu-bar-final-items* '(help-menu))


    (define-custom *menu-bar-close-window* #f
      "Whether or not to close the current window from the menu bar.
If non-nil, selecting Close from the File menu or clicking Close
in the tool bar will close the current window where possible."
      :type 'boolean :group 'menu :version "30.1")
    ;; ^ GNU Emacs's `menu-bar-close-window' (`menu-bar.el:83'), a
    ;; defcustom: "Whether or not to close the current window from the
    ;; menu bar." A parameter, because `kill-this-buffer` reads it. Its
    ;; Customize declaration is not carried yet - `define-custom` would
    ;; put it in a group, and the groups are not ported.

    ;;----------------------------------------------------------------
    ;; `kill-this-buffer` - `menu-bar.el`'s own command
    ;;----------------------------------------------------------------

    (define (delete-frame-enabled-p)
      ;; GNU Emacs's `delete-frame-enabled-p` (`menu-bar.el:2296`):
      ;; "Return non-nil if `delete-frame` should be enabled in the menu
      ;; bar." It counts the *visible* frames and wants more than one, so
      ;; the sole frame's Delete Frame item is greyed out rather than
      ;; signalling "Attempt to delete the sole visible or iconified
      ;; frame" when clicked.
      ;;
      ;; `frame-visible-p` answers true for every live frame here -
      ;; nothing iconifies - so the count is the list's length.
      ;;--------------------------------------------------------------
      (> (length (*frame-list*)) 1))

    (define (kill-this-buffer-enabled-p)
      ;; GNU Emacs's `kill-this-buffer-enabled-p`: enabled when there is a
      ;; buffer that may be killed, or when `menu-bar-close-window` says a
      ;; window may go.
      ;;
      ;; The C's first limb counts non-hidden buffers; the tree has no
      ;; hidden buffers (nothing here makes one), so "there is at least
      ;; one buffer" is the same test.
      ;;--------------------------------------------------------------
      (and (pair? (buffer-list))
           #t))

    (define-command (kill-this-buffer)
      "Kill the current buffer.
When called in the minibuffer, get out of the minibuffer
using `abort-recursive-edit'.

This command can be invoked only from a menu or a tool bar.  If you want
to invoke a similar command with `M-x', use `kill-current-buffer'."
      (interactive)
      ;; **The C's guard, ported as far as this tree's events go.** The
      ;; item's key is the symbol `kill-buffer`, and a menu selection
      ;; leaves that symbol as `last-command-event` - so a call from the
      ;; menu is told from a call typed at M-x by exactly the test Emacs
      ;; makes. The mouse and tool-bar limbs are not carried: this tree
      ;; has no tool bar, and the mouse test is for a click on a toolbar
      ;; icon.
      ;;--------------------------------------------------------------
      (let ((lce (*last-command-event*)))
        (if (eq? (if (pair? lce) (car lce) lce) 'kill-buffer)
            (if (*echo-area-buffer*)
                (abort-recursive-edit)
                (kill-buffer (current-buffer)))
            (error "This command must be called from a menu or a tool bar"))))

    ;;----------------------------------------------------------------
    ;; `menu-bar-make-mm-toggle` - `menu-bar.el:715`
    ;;----------------------------------------------------------------

    (define-syntax menu-bar-make-mm-toggle
      ;; GNU Emacs's `menu-bar-make-mm-toggle` (`menu-bar.el:715`): "Make a
      ;; menu-item for a global minor mode toggle. FNAME is the minor mode's
      ;; name (variable and function). DOC is the text to use for the menu
      ;; entry. HELP is the text to use for the tooltip. PROPS are
      ;; additional properties."
      ;;
      ;; The macro builds a *quoted* menu item: FNAME is the command symbol,
      ;; and the `:button` expression is `(and (default-boundp 'FNAME)
      ;; (default-value 'FNAME))`, which `parse_menu_item` evaluates when
      ;; the bar is built. The symbol has to come from the call site's
      ;; identifier (`syntax->datum`), not from a template - a template's
      ;; `fname` would be the *procedure* of that name, which is always
      ;; true and would tick every toggle on.
      ;;
      ;; **The tree's `default-boundp`/`default-value` pair is exact for a
      ;; `define-minor-mode` `:global` mode**: the macro stores the mode's
      ;; state with `set-default` (`easy-mmode.scm`), so both answer. A
      ;; hand-written mode whose state is a parameter (`blink-cursor-mode`,
      ;; `scroll-bar-mode`) is written out by hand instead.
      ;;--------------------------------------------------------------
      (lambda (stx)
        (define (item fname doc help props)
          (let ((sym (syntax->datum fname)))
            (list 'quote
                  (append (list 'menu-item (syntax->datum doc) sym)
                          props
                          (list ':help (syntax->datum help)
                                ':button
                                (list ':toggle 'and
                                      (list 'default-boundp (list 'quote sym))
                                      (list 'default-value
                                            (list 'quote sym))))))))
        (syntax-case stx ()
          ((_ fname doc help)
           (datum->syntax stx (item #'fname #'doc #'help '())))
          ((_ fname doc help (prop ...))
           (datum->syntax stx
                          (item #'fname #'doc #'help
                                (syntax->datum #'(prop ...))))))))

    ;;----------------------------------------------------------------
    ;; The small predicates `menu-bar.el` defines - `:1139`-`:1150`
    ;;----------------------------------------------------------------

    (define (menu-bar-frame-for-menubar)
      "Return the frame suitable for updating the menu bar."
      ;; `menu-bar.el:1139`. `menu-updating-frame` is `xdisp.c`'s variable,
      ;; set to the frame whose bar is being built; here it is the
      ;; parameter `*menu-updating-frame*`, bound by the redisplay and by
      ;; the Gtk front end around the item build.
      (or (and (frame-type? (*menu-updating-frame*)) (*menu-updating-frame*))
          (selected-frame)))

    (define (menu-bar-positive-p val)
      "Return non-nil if VAL is a positive number."
      ;; `menu-bar.el:1145`.
      (and (number? val) (> val 0)))

    (define (menu-bar-menu-frame-live-and-visible-p)
      "Return non-nil if the menu frame is alive and visible."
      ;; `menu-bar.el:2211`. This tree iconifies nothing, so
      ;; `frame-visible-p` is true for every live frame; the test is still
      ;; the C's two questions.
      (let ((menu-frame (menu-bar-frame-for-menubar)))
        (and (frame-live-p menu-frame)
             (frame-visible-p menu-frame))))

    (define (menu-bar-non-minibuffer-window-p)
      "Return non-nil if the menu frame's selected window is no minibuffer window."
      ;; `menu-bar.el:2222`.
      (let ((menu-frame (menu-bar-frame-for-menubar)))
        (and (frame-live-p menu-frame)
             (not (window-minibuffer-p (frame-selected-window menu-frame))))))

    ;;----------------------------------------------------------------
    ;; `toggle-menu-bar-mode-from-frame` - `menu-bar.el:2663`
    ;;----------------------------------------------------------------

    (define-command (toggle-menu-bar-mode-from-frame . args)
      "Toggle display of the menu bar.
See `menu-bar-mode' for more information."
      ;; GNU Emacs's `toggle-menu-bar-mode-from-frame`
      ;; (`menu-bar.el:2663`): the Show/Hide menu's Menu Bar item, so the
      ;; toggle reflects the *current frame's* `menu-bar-lines`.
      (interactive (list (or (current-prefix-arg) 'toggle)))
      (let ((arg (if (pair? args) (car args) #f)))
        (if (eq? arg 'toggle)
            (menu-bar-mode
             (if (menu-bar-positive-p
                  (frame-parameter (menu-bar-frame-for-menubar)
                                   'menu-bar-lines))
                 0 1))
            (menu-bar-mode arg))))

    ;;----------------------------------------------------------------
    ;; The line-wrapping helpers - `menu-bar.el:1420`-`:1450`
    ;;----------------------------------------------------------------

    (define-command (menu-bar--visual-line-mode-enable)
      "Enable visual line mode."
      ;; `menu-bar.el:1420`. `visual-line-mode` is a Lisp-1 command here,
      ;; so its value is the buffer slot, as `define-minor-mode`'s own
      ;; body reads it.
      (interactive)
      (unless (buffer-local-value (current-buffer) 'visual-line-mode #f)
        (visual-line-mode 1))
      (message "Visual-Line mode enabled"))

    (define-command (menu-bar--toggle-truncate-long-lines)
      "Toggle long lines mode."
      ;; `menu-bar.el:1427`.
      (interactive)
      (when (buffer-local-value (current-buffer) 'visual-line-mode #f)
        (visual-line-mode -1))
      (set-buffer-local-value! (current-buffer) 'word-wrap #f)
      (toggle-truncate-lines 1))

    (define-command (menu-bar--wrap-long-lines-window-edge)
      "Wrap long lines at window edge."
      ;; `menu-bar.el:1434`.
      (interactive)
      (when (buffer-local-value (current-buffer) 'visual-line-mode #f)
        (visual-line-mode -1))
      (set-buffer-local-value! (current-buffer) 'word-wrap #f)
      (if (buffer-truncate-lines (current-buffer))
          (toggle-truncate-lines -1)))

    ;;----------------------------------------------------------------
    ;; The Print menu - `menu-bar.el:33`
    ;;----------------------------------------------------------------

    (define menu-bar-print-menu
      ;; GNU Emacs's `menu-bar-print-menu` (`menu-bar.el:33`), less the
      ;; four PostScript entries: `ps-print` is not ported.
      (let ((menu (make-sparse-keymap "Print")))
        (define-key menu (kbd "<print-region>")
          '(menu-item "Print Region" print-region
                      :enable (mark-active)
                      :help "Print region between mark and current position"))
        (define-key menu (kbd "<print-buffer>")
          '(menu-item "Print Buffer" print-buffer
                      :enable (menu-bar-menu-frame-live-and-visible-p)
                      :help "Print current buffer with page headings"))
        menu))

    ;;----------------------------------------------------------------
    ;; The Go To menu - `menu-bar.el:437`
    ;;----------------------------------------------------------------

    (define menu-bar-goto-menu
      ;; GNU Emacs's `menu-bar-goto-menu` (`menu-bar.el:437`), less the
      ;; xref and tags entries (no xref, and `visit-tags-table` is
      ;; `etags`'s) and "Goto Buffer Position..." (`goto-char` is not a
      ;; command here).
      (let ((menu (make-sparse-keymap "Go To")))
        ;; The C's definition order (`:475-485`), and so its display
        ;; order reversed: Goto Line..., Goto Beginning, Goto End.
        (define-key menu (kbd "<end-of-buf>")
          '(menu-item "Goto End of Buffer" end-of-buffer))
        (define-key menu (kbd "<beg-of-buf>")
          '(menu-item "Goto Beginning of Buffer" beginning-of-buffer))
        (define-key menu (kbd "<go-to-line>")
          '(menu-item "Goto Line..." goto-line
                      :help "Read a line number and go to that line"))
        menu))

    ;;----------------------------------------------------------------
    ;; Scroll Bar / Fringe / Tool Bar show/hide - `menu-bar.el:1000`-`:1289`
    ;;----------------------------------------------------------------

    (define-command (menu-bar-no-scroll-bar)
      "Turn off scroll bars."
      ;; `menu-bar.el:1096`. The variable's `:set` (scroll-bar.scm's
      ;; `define-custom`) is what `customize-set-variable` reaches.
      (interactive)
      (customize-set-variable 'scroll-bar-mode #f))

    (define-command (menu-bar-left-scroll-bar)
      "Display scroll bars on the left of each window."
      ;; `menu-bar.el:1104`.
      (interactive)
      (customize-set-variable 'scroll-bar-mode 'left))

    (define-command (menu-bar-right-scroll-bar)
      "Display scroll bars on the right of each window."
      ;; `menu-bar.el:1098`.
      (interactive)
      (customize-set-variable 'scroll-bar-mode 'right))

    (define menu-bar-showhide-scroll-bar-menu
      ;; GNU Emacs's `menu-bar-showhide-scroll-bar-menu`
      ;; (`menu-bar.el:1106`), less "Horizontal": there is no
      ;; horizontal scroll bar here.
      (let ((menu (make-sparse-keymap "Scroll Bar")))
        ;; The C's definition order (`:1120-1133`), and so its display
        ;; order reversed: None, On the Left, On the Right.
        (define-key menu (kbd "<right>")
          '(menu-item "On the Right" menu-bar-right-scroll-bar
                      :help "Scroll bar on the right side"
                      :visible (display-graphic-p)
                      :button (:radio and (*scroll-bar-mode*)
                                      (eq (frame-parameter #f
                                                           'vertical-scroll-bars)
                                          'right))))
        (define-key menu (kbd "<left>")
          '(menu-item "On the Left" menu-bar-left-scroll-bar
                      :help "Scroll bar on the left side"
                      :visible (display-graphic-p)
                      :button (:radio and (*scroll-bar-mode*)
                                      (eq (frame-parameter #f
                                                           'vertical-scroll-bars)
                                          'left))))
        (define-key menu (kbd "<none>")
          '(menu-item "No Vertical Scroll Bar" menu-bar-no-scroll-bar
                      :help "Turn off vertical scroll bar"
                      :visible (display-graphic-p)
                      :button (:radio eq (*scroll-bar-mode*) #f)))
        menu))

    (define-command (menu-bar-showhide-fringe-menu-customize-disable)
      "Do not display window fringes."
      ;; `menu-bar.el:1037`.
      (interactive)
      (customize-set-variable 'fringe-mode 0))

    (define-command (menu-bar-showhide-fringe-menu-customize-left)
      "Display fringes only on the left of each window."
      ;; `menu-bar.el:1031`. The tree's nil in a fringe style is `#f`
      ;; (`fringe.scm`'s style table), not the symbol `nil`.
      (interactive)
      (customize-set-variable 'fringe-mode '(#f . 0)))

    (define-command (menu-bar-showhide-fringe-menu-customize-right)
      "Display fringes only on the right of each window."
      ;; `menu-bar.el:1025`.
      (interactive)
      (customize-set-variable 'fringe-mode '(0 . #f)))

    (define-command (menu-bar-showhide-fringe-menu-customize-reset)
      "Reset the fringe mode: display fringes on both sides of a window."
      ;; `menu-bar.el:1020`.
      (interactive)
      (customize-set-variable 'fringe-mode #f))

    (define menu-bar-showhide-fringe-menu
      ;; GNU Emacs's `menu-bar-showhide-fringe-menu`
      ;; (`menu-bar.el:1043`), less "Customize Fringe" (`customize-variable`
      ;; needs the Customize UI), the "Buffer Boundaries" submenu and
      ;; "Empty Line Indicators" - the first needs `toggle-indicate-empty-lines`
      ;; and the redisplay's boundary indicators, which are not ported.
      (let ((menu (make-sparse-keymap "Fringe")))
        ;; The C's definition order (`:1068-1082`), and so its display
        ;; order reversed: None, On the Left, On the Right, Default.
        (define-key menu (kbd "<default>")
          '(menu-item "Default" menu-bar-showhide-fringe-menu-customize-reset
                      :help "Default width fringe on both left and right side"
                      :visible (display-graphic-p)
                      :button (:radio eq (fringe-mode-value) #f)))
        (define-key menu (kbd "<right>")
          '(menu-item "On the Right" menu-bar-showhide-fringe-menu-customize-right
                      :help "Fringe only on the right side"
                      :visible (display-graphic-p)
                      :button (:radio equal (fringe-mode-value) '(0 . #f))))
        (define-key menu (kbd "<left>")
          '(menu-item "On the Left" menu-bar-showhide-fringe-menu-customize-left
                      :help "Fringe only on the left side"
                      :visible (display-graphic-p)
                      :button (:radio equal (fringe-mode-value) '(#f . 0))))
        (define-key menu (kbd "<none>")
          '(menu-item "None" menu-bar-showhide-fringe-menu-customize-disable
                      :help "Turn off fringe"
                      :visible (display-graphic-p)
                      :button (:radio eq (fringe-mode-value) 0)))
        menu))

    (define (menu-bar-set-tool-bar-position position)
      ;; `menu-bar.el:1150`.
      (customize-set-variable 'tool-bar-mode #t)
      (customize-set-variable 'tool-bar-position position))

    (define-command (menu-bar-showhide-tool-bar-menu-customize-disable)
      "Do not display tool bars."
      ;; `menu-bar.el:1153`.
      (interactive)
      (customize-set-variable 'tool-bar-mode #f))

    (define-command (menu-bar-showhide-tool-bar-menu-customize-enable-left)
      "Display tool bars on the left side."
      ;; `menu-bar.el:1157`.
      (interactive)
      (menu-bar-set-tool-bar-position 'left))

    (define-command (menu-bar-showhide-tool-bar-menu-customize-enable-right)
      "Display tool bars on the right side."
      ;; `menu-bar.el:1161`.
      (interactive)
      (menu-bar-set-tool-bar-position 'right))

    (define-command (menu-bar-showhide-tool-bar-menu-customize-enable-top)
      "Display tool bars on the top side."
      ;; `menu-bar.el:1165`.
      (interactive)
      (menu-bar-set-tool-bar-position 'top))

    (define-command (menu-bar-showhide-tool-bar-menu-customize-enable-bottom)
      "Display tool bars on the bottom side."
      ;; `menu-bar.el:1169`.
      (interactive)
      (menu-bar-set-tool-bar-position 'bottom))

    (define menu-bar-showhide-tool-bar-menu
      ;; GNU Emacs's `menu-bar-showhide-tool-bar-menu`
      ;; (`menu-bar.el:1175`), the `move-toolbar` branch. The radio test
      ;; reads this tree's `tool-bar-mode-variable`, since `tool-bar-mode`
      ;; is the command; `tool-bar-position` is a define-custom
      ;; (`*tool-bar-position*`) whose frame parameter the setter maintains.
      (let ((menu (make-sparse-keymap "Tool Bar")))
        (define-key menu (kbd "<showhide-tool-bar-left>")
          '(menu-item "On the Left"
                      menu-bar-showhide-tool-bar-menu-customize-enable-left
                      :help "Tool bar at the left side"
                      :visible (display-graphic-p)
                      :button (:radio and (tool-bar-mode-variable)
                                      (eq (frame-parameter
                                           (menu-bar-frame-for-menubar)
                                           'tool-bar-position)
                                          'left))))
        (define-key menu (kbd "<showhide-tool-bar-right>")
          '(menu-item "On the Right"
                      menu-bar-showhide-tool-bar-menu-customize-enable-right
                      :help "Tool bar at the right side"
                      :visible (display-graphic-p)
                      :button (:radio and (tool-bar-mode-variable)
                                      (eq (frame-parameter
                                           (menu-bar-frame-for-menubar)
                                           'tool-bar-position)
                                          'right))))
        (define-key menu (kbd "<showhide-tool-bar-bottom>")
          '(menu-item "On the Bottom"
                      menu-bar-showhide-tool-bar-menu-customize-enable-bottom
                      :help "Tool bar at the bottom"
                      :visible (display-graphic-p)
                      :button (:radio and (tool-bar-mode-variable)
                                      (eq (frame-parameter
                                           (menu-bar-frame-for-menubar)
                                           'tool-bar-position)
                                          'bottom))))
        (define-key menu (kbd "<showhide-tool-bar-top>")
          '(menu-item "On the Top"
                      menu-bar-showhide-tool-bar-menu-customize-enable-top
                      :help "Tool bar at the top"
                      :visible (display-graphic-p)
                      :button (:radio and (tool-bar-mode-variable)
                                      (eq (frame-parameter
                                           (menu-bar-frame-for-menubar)
                                           'tool-bar-position)
                                          'top))))
        (define-key menu (kbd "<showhide-tool-bar-none>")
          '(menu-item "None"
                      menu-bar-showhide-tool-bar-menu-customize-disable
                      :help "Turn tool bar off"
                      :visible (display-graphic-p)
                      :button (:radio eq (tool-bar-mode-variable) #f)))
        menu))

    ;;----------------------------------------------------------------
    ;; The Show/Hide menu - `menu-bar.el:1303`
    ;;----------------------------------------------------------------

    (define menu-bar-showhide-menu
      ;; GNU Emacs's `menu-bar-showhide-menu` (`menu-bar.el:1303`), less
      ;; the display-line-numbers submenu, Battery, Time, Speedbar,
      ;; Outlines, Window Divider and Context Menus - see the header.
      (let ((menu (make-sparse-keymap "Show/Hide")))
        ;; The C's definition order (`menu-bar.el:1305-1399`), and so its
        ;; display order reversed: Tool Bar, Tab Bar, Menu Bar, Tooltips,
        ;; Scroll Bar, Fringe, Window Tab Line, --, Size Indication,
        ;; Line Numbers, Column Numbers.
        (define-key menu (kbd "<column-number-mode>")
          (menu-bar-make-mm-toggle column-number-mode
                                   "Column Numbers in Mode Line"
                                   "Show the current column number in the mode line"))
        (define-key menu (kbd "<line-number-mode>")
          (menu-bar-make-mm-toggle line-number-mode
                                   "Line Numbers in Mode Line"
                                   "Show the current line number in the mode line"))
        (define-key menu (kbd "<size-indication-mode>")
          (menu-bar-make-mm-toggle size-indication-mode
                                   "Size Indication"
                                   "Show the size of the buffer in the mode line"))
        (define-key menu (kbd "<linecolumn-separator>") menu-bar-separator)
        (define-key menu (kbd "<showhide-tab-line-mode>")
          '(menu-item "Window Tab Line" global-tab-line-mode
                      :help "Turn window-local tab-lines on/off"
                      :visible (command-record-named "global-tab-line-mode")
                      :button (:toggle . (default-value
                                          'global-tab-line-mode))))
        (define-key menu (kbd "<showhide-fringe>")
          `(menu-item "Fringe" ,menu-bar-showhide-fringe-menu
                      :visible (display-graphic-p)))
        (define-key menu (kbd "<showhide-scroll-bar>")
          `(menu-item "Scroll Bar" ,menu-bar-showhide-scroll-bar-menu
                      :visible (display-graphic-p)))
        (define-key menu (kbd "<showhide-tooltip-mode>")
          '(menu-item "Tooltips" tooltip-mode
                      :help "Turn tooltips on/off"
                      :visible (and (display-graphic-p) (procedure? x-show-tip))
                      :button (:toggle and (default-boundp 'tooltip-mode)
                                      (default-value 'tooltip-mode))))
        (define-key menu (kbd "<menu-bar-mode>")
          '(menu-item "Menu Bar" toggle-menu-bar-mode-from-frame
                      :help "Turn menu bar on/off"
                      :button (:toggle menu-bar-positive-p
                                       (frame-parameter
                                        (menu-bar-frame-for-menubar)
                                        'menu-bar-lines))))
        (define-key menu (kbd "<showhide-tab-bar>")
          '(menu-item "Tab Bar" toggle-tab-bar-mode-from-frame
                      :help "Turn tab bar on/off"
                      :button (:toggle menu-bar-positive-p
                                       (frame-parameter
                                        (menu-bar-frame-for-menubar)
                                        'tab-bar-lines))))
        (define-key menu (kbd "<showhide-tool-bar>")
          `(menu-item "Tool Bar" ,menu-bar-showhide-tool-bar-menu
                      :visible (display-graphic-p)))
        menu))

    ;;----------------------------------------------------------------
    ;; The Options menu - `menu-bar.el:1529`
    ;;----------------------------------------------------------------

    (define menu-bar-line-wrapping-menu
      ;; GNU Emacs's `menu-bar-line-wrapping-menu`
      ;; (`menu-bar.el:1452`), less "Visual Wrap Prefix mode"
      ;; (`visual-wrap-prefix-mode` is not ported). `truncate-lines` and
      ;; `word-wrap` are read and written through this tree's buffer-local
      ;; accessors; `truncated-partial-width-window-p` is `window.scm`'s.
      (let ((menu (make-sparse-keymap "Line Wrapping")))
        (define-key menu (kbd "<word-wrap>")
          '(menu-item "Word Wrap (Visual Line mode)"
                      menu-bar--visual-line-mode-enable
                      :help "Wrap long lines at word boundaries"
                      :button (:radio and
                                      (not (buffer-truncate-lines
                                            (current-buffer)))
                                      (not (truncated-partial-width-window-p))
                                      (buffer-word-wrap (current-buffer)))
                      :visible (menu-bar-menu-frame-live-and-visible-p)))
        (define-key menu (kbd "<truncate>")
          '(menu-item "Truncate Long Lines"
                      menu-bar--toggle-truncate-long-lines
                      :help "Truncate long lines at window edge"
                      :button (:radio or (buffer-truncate-lines
                                          (current-buffer))
                                      (truncated-partial-width-window-p))
                      :visible (menu-bar-menu-frame-live-and-visible-p)
                      :enable (not (truncated-partial-width-window-p))))
        (define-key menu (kbd "<window-wrap>")
          '(menu-item "Wrap at Window Edge"
                      menu-bar--wrap-long-lines-window-edge
                      :help "Wrap long lines at window edge"
                      :button (:radio and
                                      (not (buffer-truncate-lines
                                            (current-buffer)))
                                      (not (truncated-partial-width-window-p))
                                      (not (buffer-word-wrap
                                            (current-buffer))))
                      :visible (menu-bar-menu-frame-live-and-visible-p)
                      :enable (not (truncated-partial-width-window-p))))
        menu))

    ;; GNU Emacs's `menu-bar-search-options-menu` (`menu-bar.el:1484`)
    ;; and the commands its items run. **The mode-setting items are named
    ;; commands here where Emacs writes anonymous lambdas**: a Scheme menu
    ;; item holds a command, not a form. The other difference is
    ;; "Fold Characters", which is not carried - `char-fold.el` is not
    ;; ported.
    ;;
    ;; The `:button` forms are evaluated when the bar is built, in the
    ;; ambient user module (`schemacs/imports.scm`), which is why they
    ;; call the `search-default-mode` *parameter* and name the two
    ;; functions from `imports.scm`.
    ;;--------------------------------------------------------------

    (define-command (menu-bar-search-literal)
      "Enable literal search."
      (interactive)
      (search-default-mode #f)
      (message "Literal search enabled"))

    (define-command (menu-bar-search-regexp)
      "Enable regular-expression search."
      (interactive)
      (search-default-mode #t)
      (message "Regular-expression search enabled"))

    (define-command (menu-bar-search-words)
      "Enable whole-word search."
      (interactive)
      (search-default-mode word-search-regexp)
      (message "Whole word search enabled"))

    (define-command (menu-bar-search-symbols)
      "Enable whole-symbol search."
      (interactive)
      (search-default-mode isearch-symbol-regexp)
      (message "Whole symbol search enabled"))

    (define-command (toggle-case-fold-search . rest)
      "Toggle whether to ignore letter-case in search commands.
In an interactive call, record this option as a candidate for saving
by \"Save Options\" in Custom buffers."
      (interactive (list (current-prefix-arg)))
      (let ((new (not (*case-fold-search*))))
        (*case-fold-search* new)
        (message "Case-Insensitive Search %s"
                 (if new "enabled globally" "disabled globally"))))

    (define menu-bar-search-options-menu
      (let ((menu (make-sparse-keymap "Search Options")))
        (define-key menu (kbd "<isearch-symbol-regexp>")
          '(menu-item "Whole Symbols" menu-bar-search-symbols
                      :help "Enable whole symbol search"
                      :button (:radio . (eq? (search-default-mode)
                                             isearch-symbol-regexp))))
        (define-key menu (kbd "<word-search-regexp>")
          '(menu-item "Whole Words" menu-bar-search-words
                      :help "Enable whole word search"
                      :button (:radio . (eq? (search-default-mode)
                                             word-search-regexp))))
        (define-key menu (kbd "<regexp-search>")
          '(menu-item "Regular Expression" menu-bar-search-regexp
                      :help "Enable regular-expression search"
                      :button (:radio . (eq? (search-default-mode) #t))))
        (define-key menu (kbd "<regular-search>")
          '(menu-item "Literal Search" menu-bar-search-literal
                      :help "Disable special search modes"
                      :button (:radio . (not (search-default-mode)))))
        (define-key menu (kbd "<custom-separator>") menu-bar-separator)
        (define-key menu (kbd "<case-fold-search>")
          '(menu-item "Ignore Case" toggle-case-fold-search
                      :help "Ignore letter-case in search commands"
                      :button (:toggle . (*case-fold-search*))))
        menu))

    ;; GNU Emacs's `menu-bar-make-toggle-command` (`menu-bar.el:738`)
    ;; makes these two as a side effect of defining the Options menu
    ;; (`:1578`-`:1587`). The macro sets its variable through
    ;; `set-default`, and a `define-custom` parameter is not reachable
    ;; that way here, so the two generated commands are written out.
    ;; What the macro also generates - `customize-mark-as-set` when
    ;; called interactively - is not carried: that function is not
    ;; ported (`easy-mmode.scm` names the same gap).
    ;;--------------------------------------------------------------

    (define-command (toggle-debug-on-quit . rest)
      "Toggle whether to enter Lisp debugger when C-g is pressed.
In an interactive call, record this option as a candidate for saving
by \"Save Options\" in Custom buffers."
      (interactive (list (current-prefix-arg)))
      (let* ((value (debug-on-quit))
             (off (or (not value) (null? value))))
        (debug-on-quit (if off #t #f))
        (message "Debug on Quit %s"
                 (if off "enabled globally" "disabled globally"))
        (force-mode-line-update #t)))

    (define-command (toggle-debug-on-error . rest)
      "Toggle whether to enter Lisp debugger when an error is signaled.
In an interactive call, record this option as a candidate for saving
by \"Save Options\" in Custom buffers."
      (interactive (list (current-prefix-arg)))
      ;; The C's setter is `(not (default-value variable))`: a list value
      ;; - "enter for these conditions" - toggles to nil, not to t.
      (let* ((value (debug-on-error))
             (off (or (not value) (null? value))))
        (debug-on-error (if off #t #f))
        (message "Debug on Error %s"
                 (if off "enabled globally" "disabled globally"))
        (force-mode-line-update #t)))

    (define menu-bar-custom-menu
      ;; GNU Emacs's `menu-bar-custom-menu` (`menu-bar.el:670`) - "The
      ;; Options menu items" - whole. Every command it names is
      ;; `cus-edit.el`'s and is ported (the theme chooser is
      ;; `cus-theme.el`'s); the items hold command symbols, which the
      ;; keymap's lookup resolves through the command table.
      ;;--------------------------------------------------------------
      (let ((menu (make-sparse-keymap "Customize")))
        (define-key menu (kbd "<customize-apropos-faces>")
          '(menu-item "Faces Matching..." customize-apropos-faces
                      :help "Browse faces matching a regexp or word list"))
        (define-key menu (kbd "<customize-apropos-options>")
          '(menu-item "Options Matching..." customize-apropos-options
                      :help "Browse options matching a regexp or word list"))
        (define-key menu (kbd "<customize-apropos>")
          '(menu-item "All Settings Matching..." customize-apropos
                      :help "Browse customizable settings matching a regexp or word list"))
        (define-key menu (kbd "<separator-1>") menu-bar-separator)
        (define-key menu (kbd "<customize-group>")
          '(menu-item "Specific Group..." customize-group
                      :help "Customize settings of specific group"))
        (define-key menu (kbd "<customize-face>")
          '(menu-item "Specific Face..." customize-face
                      :help "Customize attributes of specific face"))
        (define-key menu (kbd "<customize-option>")
          '(menu-item "Specific Option..." customize-option
                      :help "Customize value of specific option"))
        (define-key menu (kbd "<separator-2>") menu-bar-separator)
        (define-key menu (kbd "<customize-changed>")
          '(menu-item "New Options..." customize-changed
                      :help "Options and faces added or changed in recent Emacs versions"))
        (define-key menu (kbd "<customize-saved>")
          '(menu-item "Saved Options" customize-saved
                      :help "Customize previously saved options"))
        (define-key menu (kbd "<separator-3>") menu-bar-separator)
        (define-key menu (kbd "<customize-browse>")
          '(menu-item "Browse Customization Groups" customize-browse
                      :help "Tree-like browser of all the groups of customizable options"))
        (define-key menu (kbd "<customize>")
          '(menu-item "Top-level Emacs Customization Group" customize
                      :help "Top-level groups of customizable options, and their descriptions"))
        (define-key menu (kbd "<customize-themes>")
          '(menu-item "Custom Themes" customize-themes
                      :help "Choose a pre-defined customization theme"))
        menu))

    (define-command (menu-bar-options-save)
      "Save current values of Options menu items using Custom."
      ;; GNU Emacs's `menu-bar-options-save' (`menu-bar.el:796`).
      ;;
      ;; **Two of the C's list are not here**, each because its variable
      ;; has no representation this function can read: `cua-mode`,
      ;; `display-time-mode`, `display-battery-mode`,
      ;; `desktop-save-mode`, `window-divider-mode`, `save-place-mode`,
      ;; `uniquify-buffer-name-style`, `font-use-system-font`,
      ;; `current-language-environment` and `default-input-method` are
      ;; packages this tree has not ported. `blink-cursor-mode` IS here:
      ;; its command is hand-written (`frame.scm`), but it is declared
      ;; with `custom-declare-variable` as a `define-minor-mode`'s
      ;; `defcustom` would be, so `customize-mark-to-save` can read and
      ;; save it. The remaining order is the C's.
      ;;--------------------------------------------------------------
      (interactive '())
      (let ((need-save #f))
        ;; "These are set with menu-bar-make-mm-toggle, which does not
        ;; put on a customized-value property."
        (for-each
         (lambda (elt)
           (when (customize-mark-to-save elt)
             (set! need-save #t)))
         '(line-number-mode column-number-mode size-indication-mode
           show-paren-mode transient-mark-mode blink-cursor-mode
           menu-bar-mode tab-bar-mode tool-bar-mode))
        ;; "These are set with customize-set-variable."
        (for-each
         (lambda (elt)
           (when (and (get elt 'customized-value)
                      (customize-mark-to-save elt))
             (set! need-save #t)))
         '(scroll-bar-mode debug-on-quit debug-on-error
           tooltip-mode fringe-mode
           indicate-empty-lines indicate-buffer-boundaries
           case-fold-search text-mode-hook tool-bar-position))
        ;; "Save if we changed anything."
        (when need-save
          (custom-save-all))))

    (define menu-bar-options-menu
      ;; GNU Emacs's `menu-bar-options-menu` (`menu-bar.el:1529`), less
      ;; Packages, the font entries, desktop/save-place/uniquify and
      ;; CUA - see the header. The definition order is the C's, so the
      ;; reversed display order is the C's too.
      (let ((menu (make-sparse-keymap "Options")))
        ;; Emacs defines `[customize]` first, so with the prepending
        ;; keymaps it is displayed last, below its separator.
        (define-key menu (kbd "<customize>")
          `(menu-item "Customize Emacs" ,menu-bar-custom-menu))
        (define-key menu (kbd "<save>")
          '(menu-item "Save Options" menu-bar-options-save
                      :help "Save options set from the menu above"))
        (define-key menu (kbd "<custom-separator>") menu-bar-separator)
        (define-key menu (kbd "<showhide>")
          `(menu-item "Show/Hide" ,menu-bar-showhide-menu))
        (define-key menu (kbd "<showhide-separator>") menu-bar-separator)
        (define-key menu (kbd "<mule>")
          `(menu-item "Multilingual Environment" ,mule-menu-keymap))
        (define-key menu (kbd "<mule-separator>") menu-bar-separator)
        (define-key menu (kbd "<debug-on-quit>")
          '(menu-item "Enter Debugger on Quit/C-g" toggle-debug-on-quit
                      :help "Enter Lisp debugger when C-g is pressed"
                      :button (:toggle . (debug-on-quit))))
        (define-key menu (kbd "<debug-on-error>")
          ;; `(and (default-boundp 'debug-on-error)
          ;; (default-value 'debug-on-error))` is Emacs's tick; a
          ;; `define-custom` parameter is read by calling it, and a
          ;; `nil` value here can also be the empty list, which is true
          ;; in Scheme and unticked in Emacs.
          '(menu-item "Enter Debugger on Error" toggle-debug-on-error
                      :help "Enter Lisp debugger when an error is signaled"
                      :button (:toggle . (let ((value (debug-on-error)))
                                           (and value (not (null? value)))))))
        (define-key menu (kbd "<debugger-separator>") menu-bar-separator)
        (define-key menu (kbd "<blink-cursor-mode>")
          ;; `blink-cursor-mode` is this tree's hand-written command over
          ;; the parameter `*blink-cursor-mode*` (`frame.scm`), so the
          ;; toggle reads the parameter; `menu-bar-make-mm-toggle`'s
          ;; `default-boundp` pair would answer "off" for ever.
          '(menu-item "Blink Cursor" blink-cursor-mode
                      :help "Whether the cursor blinks (Blink Cursor mode)"
                      :button (:toggle . (*blink-cursor-mode*))))
        (define-key menu (kbd "<cursor-separator>") menu-bar-separator)
        (define-key menu (kbd "<search-options>")
          `(menu-item "Default Search Options"
                      ,menu-bar-search-options-menu))
        (define-key menu (kbd "<line-wrapping>")
          `(menu-item "Line Wrapping in This Buffer"
                      ,menu-bar-line-wrapping-menu))
        (define-key menu (kbd "<highlight-separator>") menu-bar-separator)
        (define-key menu (kbd "<highlight-paren-mode>")
          (menu-bar-make-mm-toggle
           show-paren-mode
           "Highlight Matching Parentheses"
           "Highlight matching/mismatched parentheses at cursor (Show Paren mode)"))
        (define-key menu (kbd "<transient-mark-mode>")
          ;; `transient-mark-mode` is a `define-minor-mode` over the
          ;; buffer-local reader `transient-mark-mode-value`; the C's
          ;; `:enable (not cua-mode)` is true here (no CUA).
          '(menu-item "Highlight Active Region" transient-mark-mode
                      :help "Make text in active region stand out in color (Transient Mark mode)"
                      :enable #t
                      :button (:toggle . (transient-mark-mode-value))))
        menu))


    ;;----------------------------------------------------------------
    ;; The Shell Commands and Tools menus - `menu-bar.el:1785`, `:1677`
    ;;----------------------------------------------------------------

    (define menu-bar-shell-commands-menu
      ;; GNU Emacs's `menu-bar-shell-commands-menu` (`menu-bar.el:1785`),
      ;; less "Run Shell" (the `shell` command is not ported).
      (let ((menu (make-sparse-keymap "Shell Commands")))
        ;; The C's definition order (`menu-bar.el:1787-1806`), and so its
        ;; display order reversed: Shell Command..., Shell Command on
        ;; Region..., Async Shell Command..., Run Shell In Project.
        (define-key menu (kbd "<project-interactive-shell>")
          '(menu-item "Run Shell In Project" project-shell
                      :help "Run a subshell interactively, in the current project's root directory"))
        (define-key menu (kbd "<async-shell-command>")
          '(menu-item "Async Shell Command..." async-shell-command
                      :help "Invoke a shell command asynchronously in background"))
        (define-key menu (kbd "<shell-on-region>")
          '(menu-item "Shell Command on Region..." shell-command-on-region
                      :enable (mark-active)
                      :help "Pass marked region to a shell command"))
        (define-key menu (kbd "<shell>")
          '(menu-item "Shell Command..." shell-command
                      :help "Invoke a shell command and catch its output"))
        menu))

    (define menu-bar-project-menu
      ;; GNU Emacs's `menu-bar-project-menu` (`menu-bar.el:1810`).
      (let ((menu (make-sparse-keymap "Project")))
        (define-key menu (kbd "<project-execute-extended-command>")
          '(menu-item "Execute Extended Command..." project-execute-extended-command
                      :help "Execute an extended command in project root directory"))
        (define-key menu (kbd "<project-query-replace-regexp>")
          '(menu-item "Query Replace Regexp..." project-query-replace-regexp
                      :help "Interactively replace a regexp in files belonging to current project"))
        (define-key menu (kbd "<project-or-external-find-regexp>")
          '(menu-item "Find Regexp Including External Roots..." project-or-external-find-regexp
                      :help "Search for a regexp in files belonging to current project or external files"))
        (define-key menu (kbd "<project-find-regexp>")
          '(menu-item "Find Regexp..." project-find-regexp
                      :help "Search for a regexp in files belonging to current project"))
        (define-key menu (kbd "<separator-project-search>") menu-bar-separator)
        (define-key menu (kbd "<project-kill-buffers>")
          '(menu-item "Kill Buffers..." project-kill-buffers
                      :help "Kill the buffers belonging to the current project"))
        (define-key menu (kbd "<project-list-buffers>")
          '(menu-item "List Buffers" project-list-buffers
                      :help "Pop up a window listing all Emacs buffers belonging to current project"))
        (define-key menu (kbd "<project-switch-to-buffer>")
          '(menu-item "Switch To Buffer..." project-switch-to-buffer
                      :help "Prompt for a buffer belonging to current project, and switch to it"))
        (define-key menu (kbd "<separator-project-buffers>") menu-bar-separator)
        (define-key menu (kbd "<project-async-shell-command>")
          '(menu-item "Async Shell Command..." project-async-shell-command
                      :help "Invoke a shell command in project root asynchronously in background"))
        (define-key menu (kbd "<project-shell-command>")
          '(menu-item "Shell Command..." project-shell-command
                      :help "Invoke a shell command in project root and catch its output"))
        (define-key menu (kbd "<project-eshell>")
          '(menu-item "Run Eshell" project-eshell
                      :help "Run eshell for the current project"))
        (define-key menu (kbd "<project-shell>")
          '(menu-item "Run Shell" project-shell
                      :help "Run a subshell interactively, in the current project's root directory"))
        (define-key menu (kbd "<project-compile>")
          '(menu-item "Compile..." project-compile
                      :help "Invoke compiler or Make for current project, view errors"))
        (define-key menu (kbd "<separator-project-programs>") menu-bar-separator)
        (define-key menu (kbd "<project-switch-project>")
          '(menu-item "Switch Project..." project-switch-project
                      :help "Switch to another project and then run a command"))
        (define-key menu (kbd "<project-customize-dirlocals>")
          '(menu-item "Customize Directory Local Variables" project-customize-dirlocals
                      :help "Customize current project Directory Local Variables."))
        (define-key menu (kbd "<project-vc-dir>")
          '(menu-item "VC Dir" project-vc-dir
                      :help "Show the VC status of the project repository"))
        (define-key menu (kbd "<project-dired>")
          '(menu-item "Open Project Root" project-dired
                      :help "Read the root directory of the current project, to operate on its files"))
        (define-key menu (kbd "<project-find-dir>")
          '(menu-item "Open Directory..." project-find-dir
                      :help "Open existing directory that belongs to current project"))
        (define-key menu (kbd "<project-or-external-find-file>")
          '(menu-item "Open File Including External Roots..." project-or-external-find-file
                      :help "Open existing file that belongs to current project or its external roots"))
        (define-key menu (kbd "<project-open-file>")
          '(menu-item "Open File..." project-find-file
                      :help "Open an existing file that belongs to current project"))
        menu))

    (define menu-bar-project-item
      (list 'menu-item "Project" menu-bar-project-menu))
    ;; Emacs's `menu-bar.el:1836` is a `(defvar ... `(menu-item "Project"
    ;; ,menu-bar-project-menu))`; the list is the same data, and
    ;; `parse_menu_item` evaluates its `:filter`/`:enable` slots here.
    ;; The mode-line binding is made in project.scm, which imports this
    ;; name (Emacs preloads menu-bar, so there it is bound at load).

    (define menu-bar-tools-menu
      ;; GNU Emacs's `menu-bar-tools-menu` (`menu-bar.el:1677`), less the
      ;; grep, gdb, spell, ediff, vc, mail, calendar and games entries -
      ;; see the header.
      (let ((menu (make-sparse-keymap "Tools")))
        ;; The Ediff group - `menu-bar.el:1900'-`:1904`, in the C's
        ;; definition order (`define-key` prepends, so the display
        ;; order is Compare, Merge, Apply Patch, separator).
        (define-key menu (kbd "<separator-compare>") menu-bar-separator)
        (define-key menu (kbd "<epatch>")
          `(menu-item "Apply Patch" ,menu-bar-epatch-menu))
        (define-key menu (kbd "<ediff-merge>")
          `(menu-item "Merge" ,menu-bar-ediff-merge-menu))
        (define-key menu (kbd "<compare>")
          `(menu-item "Compare (Ediff)" ,menu-bar-ediff-menu))
        (define-key menu (kbd "<project>")
          menu-bar-project-item)
        (define-key menu (kbd "<project-compile>")
          '(menu-item "Compile Project..." project-compile
                      :help "Invoke compiler or Make for current project, view errors"))
        (define-key menu (kbd "<compile>")
          '(menu-item "Compile..." compile
                      :help "Invoke compiler or Make in current buffer's directory, view errors"))
        (define-key menu (kbd "<shell-commands>")
          `(menu-item "Shell Commands" ,menu-bar-shell-commands-menu))
        menu))

    ;;----------------------------------------------------------------
    ;; The Describe and Help menus - `menu-bar.el:1959`, `:2126`
    ;;----------------------------------------------------------------

    (define menu-bar-describe-menu
      ;; GNU Emacs's `menu-bar-describe-menu` (`menu-bar.el:1959`), less
      ;; the Mule status/input-method/language-environment entries, the
      ;; display-table, package, shortdoc and lossage entries - see the
      ;; header.
      (let ((menu (make-sparse-keymap "Describe")))
        ;; The C's definition order (`menu-bar.el:1961-2014`), and so its
        ;; display order reversed: Describe Buffer Modes, Describe Key...,
        ;; Describe Command..., Describe Function..., Describe Variable...,
        ;; Describe Face..., List Key Bindings, --, Describe Coding
        ;; System...
        (define-key menu (kbd "<describe-coding-system>")
          '(menu-item "Describe Coding System..." describe-coding-system))
        (define-key menu (kbd "<separator-desc-mule>") menu-bar-separator)
        (define-key menu (kbd "<list-keybindings>")
          '(menu-item "List Key Bindings" describe-bindings
                      :help "Display all current key bindings (keyboard shortcuts)"))
        (define-key menu (kbd "<describe-face>")
          '(menu-item "Describe Face..." describe-face
                      :help "Display the properties of a face"))
        (define-key menu (kbd "<describe-variable>")
          '(menu-item "Describe Variable..." describe-variable
                      :help "Display documentation of variable/option"))
        (define-key menu (kbd "<describe-function>")
          '(menu-item "Describe Function..." describe-function
                      :help "Display documentation of function/command"))
        (define-key menu (kbd "<describe-command>")
          '(menu-item "Describe Command..." describe-command
                      :help "Display documentation of command"))
        (define-key menu (kbd "<describe-key-1>")
          '(menu-item "Describe Key or Mouse Operation..." describe-key
                      :help "Display documentation of command bound to a key, a click, or a menu-item"))
        (define-key menu (kbd "<describe-mode>")
          '(menu-item "Describe Buffer Modes" describe-mode
                      :help "Describe this buffer's major and minor mode"))
        menu))

    (define menu-bar-help-menu
      ;; GNU Emacs's `menu-bar-help-menu` (`menu-bar.el:2126`), less the
      ;; manual/tutorial/FAQ/bug-report entries (Info and mail are not
      ;; ported) and "Search Documentation" (apropos is not ported).
      (let ((menu (make-sparse-keymap "Help")))
        (define-key menu (kbd "<describe>")
          `(menu-item "Describe" ,menu-bar-describe-menu))
        menu))

    ;;----------------------------------------------------------------
    ;; The File menu
    ;;----------------------------------------------------------------

    (define menu-bar-file-menu
      ;; GNU Emacs's `menu-bar-file-menu` (`menu-bar.el:90`), less the
      ;; entries this tree has no commands for - see the header. The
      ;; definition order is the C's, which is why the menu reads
      ;; backwards: `define-key` prepends, so the last item defined is
      ;; the first shown.
      ;;--------------------------------------------------------------
      (let ((menu (make-sparse-keymap "File")))

        (define-key menu (kbd "<exit-emacs>")
          '(menu-item "Quit" save-buffers-kill-terminal
                      :help "Save unsaved buffers, then exit"))

        (define-key menu (kbd "<separator-exit>") menu-bar-separator)

        ;; "Print" (`menu-bar.el:103`), then the tab entries
        ;; (`:107-113`) in the C's definition order, which puts Print
        ;; last in the display.
        (define-key menu (kbd "<print>")
          `(menu-item "Print" ,menu-bar-print-menu))

        (define-key menu (kbd "<separator-print>") menu-bar-separator)

        (define-key menu (kbd "<close-tab>")
          '(menu-item "Close Tab" tab-close
                      :visible (command-record-named "tab-close")
                      :help "Close currently selected tab"))

        (define-key menu (kbd "<make-tab>")
          '(menu-item "New Tab" tab-new
                      :visible (command-record-named "tab-new")
                      :help "Open a new tab"))

        (define-key menu (kbd "<separator-tab>") menu-bar-separator)

        (define-key menu (kbd "<delete-this-frame>")
          '(menu-item "Delete Frame" delete-frame
                      :visible #t
                      :enable (delete-frame-enabled-p)
                      :help "Delete currently selected frame"))

        (define-key menu (kbd "<make-frame>")
          '(menu-item "New Frame" make-frame-command
                      :visible #t
                      :help "Open a new frame"))

        (define-key menu (kbd "<separator-frame>") menu-bar-separator)

        (define-key menu (kbd "<one-window>")
          '(menu-item "Remove Other Windows" delete-other-windows
                      :enable #t
                      :help "Make selected window fill whole frame"))

        (define-key menu (kbd "<new-window-on-right>")
          '(menu-item "New Window on Right" split-window-right
                      :help "Make new window on right of selected one"))

        (define-key menu (kbd "<new-window-below>")
          '(menu-item "New Window Below" split-window-below
                      :help "Make new window below selected one"))

        (define-key menu (kbd "<separator-window>") menu-bar-separator)

        ;; "Revert Buffer": Emacs's `:enable` is a disjunction over
        ;; `revert-buffer-function`, the visited file's modtime and its
        ;; writeability. The last of those is the one that matters for a
        ;; buffer that visits a file and has not been modified; the
        ;; others need `verify-visited-file-modtime`, which is not
        ;; ported. Enabled for every buffer, as Emacs enables it for a
        ;; buffer whose `revert-buffer-function` is not the default.
        (define-key menu (kbd "<revert-buffer>")
          '(menu-item "Revert Buffer" revert-buffer
                      :enable #t
                      :help "Re-read current buffer from its file"))

        (define-key menu (kbd "<write-file>")
          '(menu-item "Save As..." write-file
                      :help "Write current buffer to another file"))

        (define-key menu (kbd "<save-buffer>")
          '(menu-item "Save" save-buffer
                      :enable (and (buffer-modified-p (current-buffer))
                                   (buffer-file-name (current-buffer)))
                      :help "Save current buffer to its file"))

        (define-key menu (kbd "<separator-save>") menu-bar-separator)

        (define-key menu (kbd "<kill-buffer>")
          '(menu-item "Close" kill-this-buffer
                      :enable (kill-this-buffer-enabled-p)
                      :help "Discard (kill) current buffer"))

        (define-key menu (kbd "<insert-file>")
          '(menu-item "Insert File..." insert-file
                      :help "Insert another file into current buffer"))

        (define-key menu (kbd "<project-dired>")
          '(menu-item "Open Project Directory" project-dired
                      :enable (menu-bar-non-minibuffer-window-p)
                      :help "Read the root directory of the current project, to operate on its files"))

        ;; "Open Directory..." binds `dired-from-menubar` in the C
        ;; (`menu-bar.el:235`), a command of its own so that a remapping
        ;; of `dired` cannot make a menu click do the wrong thing.
        (define-key menu (kbd "<open-directory>")
          '(menu-item "Open Directory..." dired-from-menubar
                      :help "Read a directory, to operate on its files"))

        (define-key menu (kbd "<project-open-file>")
          '(menu-item "Open File In Project..." project-find-file
                      :enable (menu-bar-non-minibuffer-window-p)
                      :help "Read existing file that belongs to current project into an Emacs buffer"))

        ;; "Open File..." binds `menu-find-file-existing`
        ;; (`menu-bar.el:243`), which reads a name that must name an
        ;; existing file and visits it; the command is defined below the
        ;; menu, as it is in the C.
        (define-key menu (kbd "<open-file>")
          '(menu-item "Open File..." menu-find-file-existing
                      :help "Read an existing file into an Emacs buffer"))

        (define-key menu (kbd "<new-file>")
          '(menu-item "Visit New File..." find-file
                      :help "Specify a new file's name, to edit the file"))

        menu))

    (define-command (menu-find-file-existing)
      ;; GNU Emacs's `menu-find-file-existing` (`menu-bar.el:253`):
      ;; "Edit the existing file FILENAME." - the File menu's "Open
      ;; File..." and the tool bar's Open button, kept apart from
      ;; `find-file` so that a remapping of `find-file` cannot change
      ;; what a menu click does.
      ;;
      ;; **MUSTMATCH is always true here**: the C asks
      ;; `x-uses-old-gtk-dialog`, an obsolete flag that is nil unless a
      ;; pre-3.10 Gtk dialog is in use, and this tree has no such
      ;; dialog. The untaken branch is kept so the shape is the C's.
      ;;--------------------------------------------------------------
      "Edit the existing file FILENAME."
      (interactive)
      (let* ((mustmatch #t)
             (filename (car (find-file-read-args "Find file: " mustmatch))))
        (if mustmatch
            (find-file-existing filename)
            (find-file filename))))

    ;;----------------------------------------------------------------
    ;; The Edit menu's sub-menus
    ;;----------------------------------------------------------------

    (define menu-bar-i-search-menu
      ;; GNU Emacs's `menu-bar-i-search-menu` (`menu-bar.el:331`), in the
      ;; C's source order - which is the display order backwards, since
      ;; `define-key` prepends. Less `isearch-forward-symbol-at-point`:
      ;; it needs `find-tag-default-bounds` (`etags.el`), which is not
      ;; ported, and M-n's `isearch-yank-symbol-or-char` is what the
      ;; search's own keys reach instead.
      ;;--------------------------------------------------------------
      (let ((menu (make-sparse-keymap "Incremental Search")))
        (define-key menu (kbd "<isearch-forward-symbol>")
          '(menu-item "Forward Symbol..." isearch-forward-symbol
                      :help "Search forward for a symbol as you type it"))
        (define-key menu (kbd "<isearch-forward-word>")
          '(menu-item "Forward Word..." isearch-forward-word
                      :help "Search forward for a word as you type it"))
        (define-key menu (kbd "<isearch-backward-regexp>")
          '(menu-item "Backward Regexp..." isearch-backward-regexp
                      :help "Search backwards for a regular expression as you type it"))
        (define-key menu (kbd "<isearch-forward-regexp>")
          '(menu-item "Forward Regexp..." isearch-forward-regexp
                      :help "Search forward for a regular expression as you type it"))
        (define-key menu (kbd "<isearch-backward>")
          '(menu-item "Backward String..." isearch-backward
                      :help "Search backwards for a string as you type it"))
        (define-key menu (kbd "<isearch-forward>")
          '(menu-item "Forward String..." isearch-forward
                      :help "Search forward for a string as you type it"))
        menu))

    (define menu-bar-replace-menu
      ;; GNU Emacs's `menu-bar-replace-menu` (`menu-bar.el:410`), less
      ;; the tag and project replacements (`tags-query-replace`,
      ;; `project-query-replace-regexp`) and `fileloop-continue`.
      ;;--------------------------------------------------------------
      (let ((menu (make-sparse-keymap "Replace")))
        (define-key menu (kbd "<project-replace>")
          '(menu-item "Replace in Project Files..." project-query-replace-regexp
                      :help "Interactively replace a regexp in files belonging to current project"))
        (define-key menu (kbd "<separator-replace-tags>") menu-bar-separator)
        (define-key menu (kbd "<query-replace-regexp>")
          '(menu-item "Replace Regexp..." query-replace-regexp
                      :enable (not (buffer-read-only? (current-buffer)))
                      :help "Replace regular expression interactively, ask about each occurrence"))
        (define-key menu (kbd "<query-replace>")
          '(menu-item "Replace String..." query-replace
                      :enable (not (buffer-read-only? (current-buffer)))
                      :help "Replace string interactively, ask about each occurrence"))
        menu))

    ;;----------------------------------------------------------------
    ;; The Edit menu's Search sub-menu - `menu-bar.el:265-406`
    ;;----------------------------------------------------------------
    ;;
    ;; Emacs's nonincremental searches: read a string or regexp and
    ;; search for it once, recording it on the same rings `C-s` uses so
    ;; that Repeat Forward or `C-s C-s` finds it again. The commands are
    ;; `menu-bar.el`'s own (they are menu-only; no key is bound to them),
    ;; and so is `menu-bar-last-search-type`.

    (define menu-bar-last-search-type #f)
    ;; ^ GNU Emacs's `menu-bar-last-search-type` (`menu-bar.el:265`):
    ;; "Type of last non-incremental search command called from the
    ;; menu." A plain variable, as the C's is; `'string` or `'regexp`.

    (define-command (nonincremental-search-forward . rest)
      "Read a string and search for it nonincrementally."
      (interactive "sSearch for string: ")
      (let ((string (if (pair? rest) (car rest) #f))
            (backward (if (and (pair? rest) (pair? (cdr rest)))
                          (cadr rest)
                          #f)))
        (set! menu-bar-last-search-type 'string)
        ;; "Ideally, this whole command would be equivalent to `C-s
        ;; RET`." The C `let`-binds `isearch-forward`,
        ;; `isearch-regexp-function` (to `search-default-mode`) and
        ;; `isearch-regexp` nil, then calls
        ;; `isearch-search-fun-default`; since the search's two mode
        ;; variables are plain globals here (Emacs `defvar`s them too),
        ;; they are set and put back around the call instead of
        ;; `let`-bound - the same extent, since nothing else runs in it.
        (let ((direction (if backward 'backward 'forward))
              (old-regexp isearch-regexp)
              (old-function isearch-regexp-function))
          (dynamic-wind
           (lambda ()
             (set! isearch-regexp #f)
             (set! isearch-regexp-function (search-default-mode)))
           (lambda ()
             (let ((search (isearch-search-fun-default direction #f)))
               (if (or (not string) (equal? string ""))
                   (search (car search-ring))
                   (begin
                     (isearch-update-ring string #f)
                     (search string)))))
           (lambda ()
             (set! isearch-regexp old-regexp)
             (set! isearch-regexp-function old-function))))))

    (define-command (nonincremental-search-backward string)
      "Read a string and search backward for it nonincrementally."
      (interactive "sSearch backwards for string: ")
      (nonincremental-search-forward string 'backward))

    (define-command (nonincremental-re-search-forward string)
      "Read a regular expression and search for it nonincrementally."
      (interactive "sSearch for regexp: ")
      (set! menu-bar-last-search-type 'regexp)
      (if (equal? string "")
          (re-search-forward (car regexp-search-ring))
          (begin
            (isearch-update-ring string #t)
            (re-search-forward string))))

    (define-command (nonincremental-re-search-backward string)
      "Read a regular expression and search backward for it nonincrementally."
      (interactive "sSearch for regexp: ")
      (set! menu-bar-last-search-type 'regexp)
      (if (equal? string "")
          (re-search-backward (car regexp-search-ring))
          (begin
            (isearch-update-ring string #t)
            (re-search-backward string))))

    (define-command (nonincremental-repeat-search-forward)
      "Search forward for the previous search string or regexp."
      (interactive)
      (cond
       ((and (eq? menu-bar-last-search-type 'string) (pair? search-ring))
        (nonincremental-search-forward ""))
       ((and (eq? menu-bar-last-search-type 'regexp)
             (pair? regexp-search-ring))
        (re-search-forward (car regexp-search-ring)))
       (else
        (error "No previous search"))))

    (define-command (nonincremental-repeat-search-backward)
      "Search backward for the previous search string or regexp."
      (interactive)
      (cond
       ((and (eq? menu-bar-last-search-type 'string) (pair? search-ring))
        (nonincremental-search-backward ""))
       ((and (eq? menu-bar-last-search-type 'regexp)
             (pair? regexp-search-ring))
        (re-search-backward (car regexp-search-ring)))
       (else
        (error "No previous search"))))

    (define menu-bar-search-menu
      ;; GNU Emacs's `menu-bar-search-menu` (`menu-bar.el:356`), less the
      ;; tags and project entries (`tags-search`, `fileloop-continue`,
      ;; `project-find-regexp`) - `etags`, `xref` and `project.el` are
      ;; not ported. The definition order is the C's, so the display
      ;; order comes out Emacs's: String Forward..., String Backwards...,
      ;; Regexp Forward..., Regexp Backwards..., --, Repeat Forward,
      ;; Repeat Backwards.
      ;;--------------------------------------------------------------
      (let ((menu (make-sparse-keymap "Search")))
        (define-key menu (kbd "<project-search>")
          '(menu-item "Search in Project Files..." project-find-regexp
                      :help "Search for a regexp in files belonging to current project"))
        (define-key menu (kbd "<separator-tag-search>") menu-bar-separator)
        (define-key menu (kbd "<repeat-search-back>")
          '(menu-item "Repeat Backwards"
                      nonincremental-repeat-search-backward
                      :enable (or (and (eq? menu-bar-last-search-type 'string)
                                       (pair? search-ring))
                                  (and (eq? menu-bar-last-search-type 'regexp)
                                       (pair? regexp-search-ring)))
                      :help "Repeat last search backwards"))
        (define-key menu (kbd "<repeat-search-fwd>")
          '(menu-item "Repeat Forward"
                      nonincremental-repeat-search-forward
                      :enable (or (and (eq? menu-bar-last-search-type 'string)
                                       (pair? search-ring))
                                  (and (eq? menu-bar-last-search-type 'regexp)
                                       (pair? regexp-search-ring)))
                      :help "Repeat last search forward"))
        (define-key menu (kbd "<separator-repeat-search>")
          menu-bar-separator)
        (define-key menu (kbd "<re-search-backward>")
          '(menu-item "Regexp Backwards..."
                      nonincremental-re-search-backward
                      :help "Search backwards for a regular expression"))
        (define-key menu (kbd "<re-search-forward>")
          '(menu-item "Regexp Forward..."
                      nonincremental-re-search-forward
                      :help "Search forward for a regular expression"))
        (define-key menu (kbd "<search-backward>")
          '(menu-item "String Backwards..."
                      nonincremental-search-backward
                      :help "Search backwards for a string"))
        (define-key menu (kbd "<search-forward>")
          '(menu-item "String Forward..." nonincremental-search-forward
                      :help "Search forward for a string"))
        menu))

    ;;----------------------------------------------------------------
    ;; The Edit menu
    ;;----------------------------------------------------------------

    (define menu-bar-edit-menu
      ;; GNU Emacs's `menu-bar-edit-menu` (`menu-bar.el:497`), less
      ;; Bookmarks and Clear (and with the `:keys` properties dropped,
      ;; because they are functions that return a `\\[command]`
      ;; description, and `help-echo-substitute-command-keys` is the
      ;; identity here - `keyboard.scm` says why).
      ;;
      ;; The C's `:enable` tests are kept where this tree spells them
      ;; with the same meaning: `mark-active` is `(mark-active)`,
      ;; `buffer-read-only` is `(buffer-read-only? (current-buffer))`.
      ;;--------------------------------------------------------------
      (let ((menu (make-sparse-keymap "Edit")))

        (define-key menu (kbd "<execute-extended-command>")
          '(menu-item "Execute Command" execute-extended-command
                      :enable #t
                      :help "Read a command name, its arguments, then call it."))

        ;; "Fill" (`menu-bar.el:509`).
        (define-key menu (kbd "<fill>")
          '(menu-item "Fill" fill-region
                      :enable (and (mark-active)
                                   (not (buffer-read-only?
                                         (current-buffer))))
                      :help "Fill text in region to fit between left and right margin"))

        ;; "Go To" (`menu-bar.el:522`).
        (define-key menu (kbd "<goto>")
          `(menu-item "Go To" ,menu-bar-goto-menu))

        (define-key menu (kbd "<replace>")
          `(menu-item "Replace" ,menu-bar-replace-menu))

        (define-key menu (kbd "<i-search>")
          `(menu-item "Incremental Search" ,menu-bar-i-search-menu))

        (define-key menu (kbd "<search>")
          `(menu-item "Search" ,menu-bar-search-menu))

        (define-key menu (kbd "<separator-search>") menu-bar-separator)

        (define-key menu (kbd "<mark-whole-buffer>")
          '(menu-item "Select All" mark-whole-buffer
                      :help "Mark the whole buffer for a subsequent cut/copy"))

        (define-key menu (kbd "<paste>")
          '(menu-item "Paste" yank
                      :enable (and (not (buffer-read-only? (current-buffer)))
                                   (or (gui-backend-selection-exists-p 'CLIPBOARD)
                                       ;; Elisp's `kill-ring' is nil when
                                       ;; the ring is empty; the ring
                                       ;; here is `()' and would be true.
                                       (pair? (*kill-ring*))))
                      :help "Paste (yank) text most recently cut/copied"))

        (define-key menu (kbd "<copy>")
          '(menu-item "Copy" kill-ring-save
                      :enable (mark-active)
                      :help "Copy text in region between mark and current position"))

        (define-key menu (kbd "<cut>")
          '(menu-item "Cut" kill-region
                      :enable (and (mark-active)
                                   (not (buffer-read-only? (current-buffer))))
                      :help "Cut (kill) text in region between mark and current position"))

        (define-key menu (kbd "<undo-redo>")
          '(menu-item "Redo" undo-redo
                      :enable (and (not (buffer-read-only? (current-buffer)))
                                   (undo--last-change-was-undo-p
                                    (text-editor-undo-list (current-buffer))))
                      :help "Redo last undone edits"))

        (define-key menu (kbd "<undo>")
          '(menu-item "Undo" undo
                      ;; `(and (not buffer-read-only) (not (eq t
                      ;; buffer-undo-list)) (if (eq last-command 'undo)
                      ;; (listp pending-undo-list) (consp
                      ;; buffer-undo-list)))' - `#t' is this tree's
                      ;; spelling of the `t' sentinel, and `listp' is
                      ;; `list?' over a pending run that ends at `#t'.
                      :enable (and (not (buffer-read-only? (current-buffer)))
                                   (not (eq? #t (text-editor-undo-list
                                                 (current-buffer))))
                                   (if (eq? (*last-command*) undo)
                                       (list? (*pending-undo-list*))
                                       (pair? (text-editor-undo-list
                                               (current-buffer)))))
                      :help "Undo last edits"))

        menu))

    ;;----------------------------------------------------------------
    ;; The Buffers menu - `menu-bar.el:2353-2570`
    ;;----------------------------------------------------------------
    ;;
    ;; The one menu that rebuilds itself while the editor runs: its
    ;; entries are the live buffers, most recently used first, and it is
    ;; rebuilt by `menu-bar-update-hook` (which the gtk front end runs
    ;; before it recomputes the bar) whenever the buffer or frame state
    ;; has changed.
    ;;
    ;; **What is not here**: the "Frames" sub-menu, which needs frame
    ;; parameters (and `raise-frame`) to name and select a frame.

    (define-custom *buffers-menu-max-size* 15
      "Maximum number of entries which may appear on the Buffers menu.
If this is a number, only that many most-recently-selected
buffers are shown.
If this is nil, all buffers are shown."
      :type '(choice natnum (const :tag "All" nil)) :group 'menu :version "30.1")
    ;; ^ GNU Emacs's `buffers-menu-max-size` (`menu-bar.el:2357`):
    ;; "Maximum number of entries which may appear on the Buffers menu."
    ;; A number or nil for all.

    (define-custom *buffers-menu-buffer-name-length* 30
      "Maximum length of the buffer name on the Buffers menu.
If this is a number, then buffer names are truncated to this length.
If this is nil, then buffer names are shown in full.
A large number or nil makes the menu too wide."
      :type '(choice integer (const :tag "Full length" nil)) :group 'menu)
    ;; ^ GNU Emacs's `buffers-menu-buffer-name-length` (`:2367`): "Maximum
    ;; length of the buffer name on the Buffers menu." A number or nil.

    (define-custom *buffers-menu-show-directories* 'unless-uniquify
      "If non-nil, show directories in the Buffers menu for buffers that have them.
The special value `unless-uniquify' means that directories will be shown
unless `uniquify-buffer-name-style' is non-nil (in which case, buffer
names should include enough of a buffer's directory to distinguish it
from other buffers).

Setting this variable directly does not take effect until next time the
Buffers menu is regenerated."
      :type '(choice (const :tag "Never" nil) (const :tag "Unless uniquify is enabled" unless-uniquify) (const :tag "Always" t)) :group 'menu)
    ;; ^ GNU Emacs's `buffers-menu-show-directories` (`:2376`): whether a
    ;; buffer's directory is shown. `unless-uniquify` means "show it
    ;; unless `uniquify-buffer-name-style` is set" - and that variable is
    ;; not ported, so the answer is always "show it", which is what the C
    ;; answers when the variable is unbound (`(boundp ...)` is nil).

    (define-custom *buffers-menu-show-status* #t
      "If non-nil, show modified/read-only status of buffers in the Buffers menu.
Setting this variable directly does not take effect until next time the
Buffers menu is regenerated."
      :type 'boolean :group 'menu)
    ;; ^ GNU Emacs's `buffers-menu-show-status` (`:2394`): "show
    ;; modified/read-only status of buffers in the Buffers menu".

    (define *menu-bar-select-buffer-function* (make-parameter switch-to-buffer))
    ;; ^ GNU Emacs's `menu-bar-select-buffer-function` (`:2476`): "Function
    ;; to select the buffer chosen from the `Buffers` menu-bar menu."
    ;; A parameter holding the procedure, where the C holds the symbol.

    (define *frame-and-buffer-state* (make-parameter #f))
    ;; ^ The C's `frame_and_buffer_state` (`dispnew.c:7030`), the state
    ;; `frame-or-buffer-changed-p` compares and updates.

    (define (frame-or-buffer-changed-p)
      ;; GNU Emacs's `frame-or-buffer-changed-p` (`dispnew.c:7048'):
      ;; "Return non-nil if the frame and buffer state appears to have
      ;; changed. ... This allows a fast check to see whether buffer
      ;; menus might need to be recomputed."
      ;;
      ;; **Placement is a departure**: the C lives in `dispnew.c`, and
      ;; `dispnew.scm` here is the display interface - a leaf that cannot
      ;; see a buffer. The only caller in this tree is the Buffers menu,
      ;; so it lives beside it, as `locate-file-internal` lives in
      ;; `fileio.scm`.
      ;;
      ;; The C keeps the state in one flat vector of frames, buffers and
      ;; their flags, ending with a `lambda`; a list of the same facts
      ;; compares the same way, and `equal?` on the record objects is
      ;; identity, which is what the C's `BASE_EQ` asks.
      ;;--------------------------------------------------------------
      (let* ((frames (map (lambda (f) (list 'frame f (frame-name f)))
                          (frame-list)))
             (buffers (filter (lambda (b)
                                ;; `FOR_EACH_LIVE_BUFFER' walks the
                                ;; buffer alist, which holds a buffer only
                                ;; while it has a name (`BUFFER_LIVE_P').
                                ;; A dead buffer can still be visible to
                                ;; this list for the instant around a
                                ;; kill, and `buffer-name' then answers
                                ;; #f - the C never sees it, and the
                                ;; `string-ref' here crashed the editor
                                ;; while a transient's menu buffer was
                                ;; being killed.
                                (let ((name (buffer-name b)))
                                  (and (string? name)
                                       (not (char=? (string-ref name 0)
                                                    #\space)))))
                              (buffer-list)))
             (state (append
                     frames
                     (map (lambda (b)
                            (list 'buffer b
                                  (buffer-local-value b 'buffer-read-only #f)
                                  (buffer-modified-p b)))
                          buffers))))
        (if (%same-state? state (*frame-and-buffer-state*))
            #f
            (begin (*frame-and-buffer-state* state) #t))))

    (define (%same-state? a b)
      ;; The C's comparison, element for element - `BASE_EQ` on the frame
      ;; and buffer objects, `EQ` on what hangs off them.
      ;;
      ;; **It has to be shallow, and this is the whole reason it is
      ;; written out.** A frame record holds its windows and each window
      ;; holds its frame, so `equal?` on two *different* frames walks a
      ;; cycle until the stack runs out - measured: creating a second
      ;; frame raised "Stack overflow" the first time the state held a
      ;; frame the old one did not. With one frame the two states are
      ;; `eq?` and `equal?` answers at once, which is why it did not show
      ;; until there were two.
      ;;--------------------------------------------------------------
      (define (entry-equal? x y)
        (cond
         ((and (pair? x) (eq? 'frame (list-ref x 0)))
          (and (eq? (list-ref x 1) (list-ref y 1))
               (equal? (list-ref x 2) (list-ref y 2))))
         ((and (pair? x) (eq? 'buffer (list-ref x 0)))
          (and (eq? (list-ref x 1) (list-ref y 1))
               (equal? (list-ref x 2) (list-ref y 2))
               (equal? (list-ref x 3) (list-ref y 3))))
         (else #f)))
      (cond ((and (null? a) (null? b)) #t)
            ;; #f is the C's nil, "no state recorded yet" - always
            ;; "changed", which is what makes the first call build.
            ((or (not (pair? a)) (not (pair? b))) #f)
            ((not (entry-equal? (car a) (car b))) #f)
            (else (%same-state? (cdr a) (cdr b)))))

    (define (menu-bar-update-buffers-1 elt)
      ;; GNU Emacs's `menu-bar-update-buffers-1` (`menu-bar.el:2426`):
      ;; one buffer's line - its display name, and with
      ;; `buffers-menu-show-status` its `*`/`%` flags and its directory.
      ;;--------------------------------------------------------------
      (let* ((buf (car elt))
             (name (cdr elt))
             (file (and (if (eq? (*buffers-menu-show-directories*) 'unless-uniquify)
                            #t
                            (*buffers-menu-show-directories*))
                        (or (buffer-file-name buf)
                            (buffer-local-value buf 'list-buffers-directory #f)))))
        (when file
          ;; `file-name-directory` answers nil for a bare name; this
          ;; tree's `file-name-directory-part` answers "" - so the
          ;; "no directory" answer is spelled out here.
          (let ((dir (file-name-directory-part file)))
            (set! file (if (string=? dir "") #f dir))))
        (when (and file (> (string-length file) 20))
          (set! file (string-append "..."
                                    (substring file (- (string-length file) 17)
                                               (string-length file)))))
        (cons (if (*buffers-menu-show-status*)
                  (let ((mod (if (buffer-modified-p buf) "*" ""))
                        (ro (if (buffer-local-value buf 'buffer-read-only #f)
                                "%" "")))
                    (if file
                        (format #f "~a  ~a~a  --  ~a" name mod ro file)
                        (format #f "~a  ~a~a" name mod ro)))
                  (if file
                      (format #f "~a  --  ~a" name file)
                      name))
              buf)))

    (define *menu-bar-buffer-commands* (make-parameter '()))
    ;; ^ The one selection command per buffer - see `menu-bar-buffer-vector`.

    (define (menu-bar-buffer-vector alist)
      ;; GNU Emacs's `menu-bar-buffer-vector` (`menu-bar.el:2478`): "Turn
      ;; ((name . buffer) ...) into a menu."
      ;;
      ;; The C makes a *vector* of `(NAME . COMMAND)` pairs - the command
      ;; being a closure that selects the buffer - and the keymap reads
      ;; the vector by event. This tree's keymap is an alist of events, so
      ;; the same pairs are hung off the events 0..n-1, which is exactly
      ;; what a keymap vector is.
      ;;--------------------------------------------------------------
      ;; **The selection command is made once per buffer, not once per
      ;; rebuild.** Emacs makes a fresh closure each time because its
      ;; rebuild runs only when the redisplay is told something changed;
      ;; this tree compares the *built* array to decide - and a vector
      ;; holding a fresh closure every time never compares equal, so the
      ;; bar was rebuilt on every redisplay and each rebuild laid its
      ;; widgets out again. The layout's `size-allocate` came back
      ;; through the front end, which redispatched, which rebuilt: a
      ;; stack overflow the moment a second frame gave the display two
      ;; readers' worth of flushes. The closure depends on the buffer
      ;; alone, so a table keyed by the buffer makes the two builds
      ;; compare equal and the rebuild happen when something really
      ;; changed.
      ;;--------------------------------------------------------------
      (let ((vec (make-vector (length alist) #f))
            (i (length alist)))
        (for-each
         (lambda (pair)
           (set! i (- i 1))
           (let* ((buf (cdr pair))
                  (cached (assq buf (*menu-bar-buffer-commands*))))
             (unless cached
               (set! cached
                     (cons buf (lambda ()
                                 ((*menu-bar-select-buffer-function*) buf))))
               (*menu-bar-buffer-commands* (cons cached (*menu-bar-buffer-commands*))))
             (vector-set! vec i (cons (car pair) (cdr cached)))))
         alist)
        vec))

    (define menu-bar-buffers-menu-command-entries
      ;; GNU Emacs's `menu-bar-buffers-menu-command-entries`
      ;; (`menu-bar.el:2441`), including the two project entries
      ;; (`project-switch-to-buffer`, `project-list-buffers`).
      ;;
      ;; Each entry is `(KEY menu-item NAME COMMAND ...)`, which
      ;; `menu-bar-update-buffers` splits into a binding.
      ;;--------------------------------------------------------------
      (list '(command-separator "--")
            (list 'next-buffer
                  'menu-item
                  "Next Buffer"
                  'next-buffer
                  ':help "Switch to the \"next\" buffer in a cyclic order")
            (list 'previous-buffer
                  'menu-item
                  "Previous Buffer"
                  'previous-buffer
                  ':help "Switch to the \"previous\" buffer in a cyclic order")
            (list 'select-named-buffer
                  'menu-item
                  "Select Named Buffer..."
                  'switch-to-buffer
                  ':help "Prompt for a buffer name, and select that buffer in the current window")
            (list 'list-all-buffers
                  'menu-item
                  "List All Buffers"
                  'list-buffers
                  ':help "Pop up a window listing all Emacs buffers")
            (list 'select-buffer-in-project
                  'menu-item
                  "Select Buffer In Project..."
                  'project-switch-to-buffer
                  ':help "Prompt for a buffer belonging to current project, and switch to it")
            (list 'list-buffers-in-project
                  'menu-item
                  "List Buffers In Project..."
                  'project-list-buffers
                  ':help "Pop up a window listing all Emacs buffers belonging to current project")))

    (define global-buffers-menu-map
      ;; GNU Emacs's `global-buffers-menu-map` (`menu-bar.el:50`), "just
      ;; to show what this looks like. It gets modified in place when
      ;; `menu-bar-update-buffers` is called."
      ;;--------------------------------------------------------------
      (make-sparse-keymap "Buffers"))

    (define (menu-bar-update-buffers . force)
      ;; GNU Emacs's `menu-bar-update-buffers` (`menu-bar.el:2496`):
      ;; rebuild the Buffers menu from the live buffers.
      ;;
      ;; The C tests `(lookup-key (current-global-map) [menu-bar buffer])`
      ;; first - "If user discards the Buffers item, play along" - and
      ;; then `frame-or-buffer-changed-p`, or FORCE. The map is rebuilt in
      ;; place, because the `[menu-bar buffer]` binding holds this object.
      ;;--------------------------------------------------------------
      (when (and (%keymap-lookup *default-keymap* (kbd "<menu-bar> <buffer>"))
                 (or (and (pair? force) (car force))
                     (frame-or-buffer-changed-p)))
        (let* ((buffers (buffer-list))
               (limit (and (exact-integer? (*buffers-menu-max-size*))
                           (> (*buffers-menu-max-size*) 1)
                           (*buffers-menu-max-size*)))
               (i 0)
               (alist '()))
          ;; "Put into each element of buffer-list the name for actual
          ;; display, perhaps truncated in the middle."
          (let loop ((rest buffers))
            (when (pair? rest)
              (let* ((buf (car rest))
                     (name (buffer-name buf)))
                (unless (char=? #\space (string-ref name 0))
                  (set! alist
                        (cons (menu-bar-update-buffers-1
                               (cons buf
                                     (if (and (exact-integer?
                                               (*buffers-menu-buffer-name-length*))
                                              (> (string-length name)
                                                 (*buffers-menu-buffer-name-length*)))
                                         (string-append
                                          (substring name 0
                                                     (quotient (*buffers-menu-buffer-name-length*) 2))
                                          "..."
                                          (substring name
                                                     (- (string-length name)
                                                        (quotient (*buffers-menu-buffer-name-length*) 2))
                                                     (string-length name)))
                                         name)))
                              alist))
                  ;; `set!` answers the unspecified value where Emacs's
                  ;; `setq` answers the new one, so the count is taken
                  ;; first and compared from a `let`.
                  (let ((next (+ i 1)))
                    (set! i next)
                    (if (eql? limit next)
                        (set! rest '())
                        (loop (cdr rest))))))))
          (let ((vec (menu-bar-buffer-vector alist)))
            ;; Clear what the last build left, then install the buffer
            ;; entries from the last event down so the keymap's order -
            ;; which prepends - comes out 0, 1, 2, ..., which is the
            ;; display order (`menu-bar-buffer-vector` put the most
            ;; recently used at 0).
            (hash-clear! (keymap-bindings global-buffers-menu-map))
            (%set!keymap-order! global-buffers-menu-map '())
            ;; **Defined from the last display slot backwards**, because
            ;; `define-key` prepends and the keymap's order *is* its
            ;; display order. Emacs's map is a vector followed by an
            ;; alist and shows them in that order; here the two are one
            ;; alist, so the command entries - which show last - are
            ;; defined first, and the buffer entries after them, highest
            ;; index first.
            (for-each (lambda (entry)
                        (define-key global-buffers-menu-map (car entry)
                                    (cdr entry)))
                      (reverse menu-bar-buffers-menu-command-entries))
            (let loop ((n (- (vector-length vec) 1)))
              (when (>= n 0)
                (define-key global-buffers-menu-map n (vector-ref vec n))
                (loop (- n 1))))))))

    (define (eql? a b)
      ;; Emacs's `eql`, which `menu-bar-update-buffers` uses to stop at
      ;; the limit and which the tuple of numbers makes the same as `=`.
      ;;--------------------------------------------------------------
      (and a b (= a b)))

    ;;----------------------------------------------------------------
    ;; `menu-bar-mode` - `menu-bar.el:2627`
    ;;----------------------------------------------------------------

    (define-custom *menu-bar-mode* #t
      "Non-nil if Menu-Bar mode is enabled.\nSee the command ‘menu-bar-mode’ for a description of this minor mode.\nSetting this variable directly does not take effect;\neither customize it (see the info node ‘Easy Customization’)\nor call the function ‘menu-bar-mode’."
      :type 'boolean
      :group 'frames)
    ;; ^ GNU Emacs's `menu-bar-mode` (`menu-bar.el:2635`): the global
    ;; minor mode's variable, `:init-value t`.

    (define-command (menu-bar-mode arg)
      "Toggle display of a menu bar on each frame (Menu Bar mode).

This command applies to all frames that exist and frames to be
created in the future."
      ;; **A plain command, where the C is a `define-minor-mode`.**
      ;; `:global` is one of the keywords this tree's `define-minor-mode`
      ;; does not carry (`easy-mmode.scm` says why: there is no global
      ;; mode machinery), so the macro would generate a buffer-local mode
      ;; for a switch that is about every frame. The C's body is what is
      ;; here, and its interactive form - "toggle" with no prefix - is
      ;; what `define-minor-mode` would have passed.
      ;;--------------------------------------------------------------
      (interactive (list (or (current-prefix-arg) 'toggle)))
      ;; **`define-minor-mode`'s own rule** (`easy-mmode.el:367`):
      ;;
      ;;   (cond ((eq arg 'toggle) (not ,getter))
      ;;         (t (not (and (numberp arg) (< arg 1)))))
      ;;
      ;; so a prefix of 1 or more enables, and 0 or a negative one
      ;; disables - `C-0` is not "on". Measured on Emacs 31.1: 1 -> t,
      ;; 2 -> t, 0 -> nil, -1 -> nil.
      (let ((value (if (eq? arg 'toggle)
                       (not (*menu-bar-mode*))
                       (not (and (number? arg) (< arg 1))))))
        (*menu-bar-mode* value)
        ;; "Turn the menu-bars on all frames on or off."
        (let ((val (if value 1 0)))
          (for-each (lambda (frame)
                      (set-frame-parameter frame 'menu-bar-lines val))
                    (*frame-list*))
          ;; "If the user has given `default-frame-alist` a
          ;; `menu-bar-lines` parameter, replace it."
          (if (assq 'menu-bar-lines (*default-frame-alist*))
              (*default-frame-alist*
               (cons (cons 'menu-bar-lines val)
                     (assq-delete-all 'menu-bar-lines
                                      (*default-frame-alist*))))))
        ;; "Make the message appear when Emacs is idle" - the C defers it
        ;; through `run-with-idle-timer` so the minor mode's own message
        ;; does not overwrite it. There is no minor mode message here, so
        ;; it is said at once.
        (when (and (not value) (called-interactively? menu-bar-mode))
          (message "Menu Bar mode disabled.  Use \\[menu-bar-mode] to make the menu bar appear."))
        value))

    ;;----------------------------------------------------------------
    ;; The entries the bar is given - `menu-bar.el:2204-2217`
    ;;----------------------------------------------------------------

    ;; "We used to `(define-key global-map [menu-bar buffer] ...)` but that
    ;; did not do the right thing when the entry had been moved (e.g. to a
    ;; parent keymap)." The C binds `[menu-bar ITEM]` to `(cons NAME MAP)`
    ;; - a string and the menu's keymap - which is the old-format menu
    ;; item `parse_menu_item` reads for the bar's name and
    ;; `access_keymap` unwraps for the key sequence beneath it.
    ;; **In `menu-bar.el`'s own definition order**: it binds tools, then
    ;; buffer, options, edit, file and help-menu, and `define-key`
    ;; prepends. `menu-bar-final-items` (`(help-menu)`) then moves the
    ;; Help menu to the end of the display, which is why the bar reads
    ;; File Edit Options Buffers Tools Help.
    ;;
    ;; `[menu-bar buffer]` holds the *map*, which `menu-bar-update-buffers`
    ;; rebuilds in place - so this binding is made once.
    (define-key *default-keymap* (kbd "<menu-bar> <tools>")
                (cons "Tools" menu-bar-tools-menu))
    (define-key *default-keymap* (kbd "<menu-bar> <buffer>")
                (cons "Buffers" global-buffers-menu-map))
    (define-key *default-keymap* (kbd "<menu-bar> <options>")
                (cons "Options" menu-bar-options-menu))
    (define-key *default-keymap* (kbd "<menu-bar> <edit>")
                (cons "Edit" menu-bar-edit-menu))
    (define-key *default-keymap* (kbd "<menu-bar> <file>")
                (cons "File" menu-bar-file-menu))
    (define-key *default-keymap* (kbd "<menu-bar> <help-menu>")
                (cons "Help" menu-bar-help-menu))
    ;; The hook that rebuilds it, where `menu-bar.el` puts it.
    ;;
    ;; **The parameter is *called*, not `set!`** - `set!` would replace
    ;; the parameter object with a list, and the front end's
    ;; `(*menu-bar-update-hook*)` would then apply a list.
    (*menu-bar-update-hook*
     (cons menu-bar-update-buffers (*menu-bar-update-hook*)))
    (menu-bar-update-buffers #t)


    ;;----------------------------------------------------------------
    ;; The terminal's menu bar - `menu-bar.el:2813-3060`
    ;;----------------------------------------------------------------
    ;;
    ;; A terminal has no toolkit, so its menu bar is a row of text and
    ;; its menus are drawn by `term.c`. What is here is the Lisp half:
    ;; the navigation map `tty_menu_activate` reads commands through,
    ;; `popup-menu` (which is what every menu-bar item runs), and
    ;; `menu-bar-open`, which is F10.
    ;;--------------------------------------------------------------

    (define *menu-bar-open-function* (make-parameter #f))
    ;; ^ The window system's `menu-bar-open`, as a seam: GNU Emacs's
    ;; `menu-bar-open` dispatches on `(framep frame)` to `x-menu-bar-open`,
    ;; `pgtk-menu-bar-open`, `w32-menu-bar-open` and so on, and each of
    ;; those lives with its own terminal. A toolkit's front end is a
    ;; different library here (`ui/gtk'), so it installs its own - the
    ;; same shape as `*frame-creation-function*`.

    ;; **`tty-menu-open-use-tmm` is `frame.scm`'s definition**, imported
    ;; above and re-exported: `display-popup-menus-p` reads it, and that
    ;; is below this library. Defining it here as well made a duplicate
    ;; binding - and the generated `imports.scm` excepted the name twice,
    ;; which `except` refuses.
    ;;
    ;; "If non-nil, \\[menu-bar-open] on a TTY will invoke `tmm-menubar'.
    ;; If nil, it will drop down the menu corresponding to the first
    ;; (leftmost) menu-bar item." **`tmm-menubar` is not ported**, so with
    ;; this set the command says so rather than opening nothing.

    (define *tty-menu--initial-menu-x* 1)
    ;; ^ GNU Emacs's `tty-menu--initial-menu-x` (`menu-bar.el:2824`): "X
    ;; coordinate of the first menu-bar menu dropped by F10."

    (define (menu-bar-define-mouse-key map key def)
      ;; GNU Emacs's `menu-bar-define-mouse-key` (`menu-bar.el:2990`):
      ;; "Like `define-key', but add all possible prefixes for the
      ;; mouse."
      ;;
      ;; **Only the bare key here.** The C's extra prefixes are the
      ;; window areas a TTY can report a mouse position in - `tab-line`,
      ;; `header-line`, `menu-bar`, `mode-line`, ... - and binding an
      ;; area-prefixed sequence would mean a key beginning with an area
      ;; symbol, which the lookup descends into only when the area's own
      ;; binding is a keymap. No terminal mouse report is ported, so the
      ;; prefixed spellings could not be reached anyway.
      ;;--------------------------------------------------------------
      (define-key map (vector key) def))

    (define (tty-menu-navigation-map)
      ;; GNU Emacs's `tty-menu-navigation-map` (`menu-bar.el:3008`): the
      ;; keymap `tty_menu_activate` reads its commands through.
      ;;
      ;; **This is `substitute-key-definition`'s one use in the tree.**
      ;; The map does not bind keys of its own; it takes whatever the
      ;; user's global map has bound to `next-line`, `keyboard-quit` and
      ;; the rest and re-binds those *same keys* to the `tty-menu-*`
      ;; symbols `term.c` interprets. So a user who remaps `next-line`
      ;; navigates menus with their own key without a second table to
      ;; keep in step.
      ;;
      ;; "The tty-menu-* are just symbols interpreted by term.c, they are
      ;; not real commands" - and `read-menu-command` answers the binding
      ;; without running it.
      ;;--------------------------------------------------------------
      (let ((map (make-sparse-keymap)))
        (for-each
         (lambda (bind)
           (substitute-key-definition (car bind) (cdr bind)
                                      map *default-keymap* #()))
         ;; The C's list, with this tree's command *procedures* where it
         ;; names symbols - the global map holds the procedures.
         ;; `menu-bar-open` maps to `tty-menu-exit` as it does there,
         ;; which is what makes F10 while a menu is up put it down again.
         (list (cons keyboard-quit 'tty-menu-exit)
               ;; `keyboard-escape-quit` is not ported; a symbol can
               ;; never `eq?` a map's procedure, so this entry is the
               ;; no-op it is in Emacs for a user with no binding for it.
               (cons 'keyboard-escape-quit 'tty-menu-exit)
               (cons forward-char 'tty-menu-next-menu)
               (cons backward-char 'tty-menu-prev-menu)
               ;; **The arrow keys' commands**, which are what move
               ;; between menus: `[right]` is `right-char` and `[left]`
               ;; is `left-char` in `bindings.el:1412-1415`, so these two
               ;; substitutions are what give the arrows their meaning
               ;; inside a menu.
               (cons right-char 'tty-menu-next-menu)
               (cons left-char 'tty-menu-prev-menu)
               (cons next-line 'tty-menu-next-item)
               (cons previous-line 'tty-menu-prev-item)
               (cons insert-newline 'tty-menu-select)
               ;; `newline-and-indent` (C-j) is `simple.el`'s and needs
               ;; `indent-according-to-mode`, which is not ported; a
               ;; symbol cannot `eq?` a procedure, so the entry does
               ;; nothing rather than being wrong.
               (cons 'newline-and-indent 'tty-menu-select)
               (cons menu-bar-open 'tty-menu-exit)))
        ;; "The bindings of menu-bar items are so that clicking on the
        ;; menu bar when a menu is already shown pops down that menu."
        (define-key map (vector 'menu-bar 't) 'tty-menu-exit)
        ;; The select keys, by their events: `[?\C-r]`, `[?\C-j]`,
        ;; `[return]` and `[linefeed]`. RET and C-m are one event (13),
        ;; LF is 10, and C-r is 18.
        (for-each (lambda (key) (define-key map (vector key) 'tty-menu-select))
                  (list 18 13 10))
        ;; The wheel and the buttons: a terminal with no mouse never
        ;; makes them, and a terminal that one day reports a mouse needs
        ;; them - so they are bound as the C binds them.
        (for-each (lambda (key)
                    (menu-bar-define-mouse-key map key 'tty-menu-select))
                  '(mouse-1 drag-mouse-1 mouse-2 drag-mouse-2
                    mouse-3 drag-mouse-3))
        (menu-bar-define-mouse-key map 'wheel-down 'tty-menu-next-item)
        (menu-bar-define-mouse-key map 'wheel-up 'tty-menu-prev-item)
        (menu-bar-define-mouse-key map 'wheel-left 'tty-menu-prev-menu)
        (menu-bar-define-mouse-key map 'wheel-right 'tty-menu-next-menu)
        ;; "The following 6 bindings are for those whose text-mode mouse
        ;; lack the wheel."
        (for-each (lambda (key)
                    (menu-bar-define-mouse-key map key 'tty-menu-next-item))
                  '(S-mouse-1 S-drag-mouse-1))
        (for-each (lambda (key)
                    (menu-bar-define-mouse-key map key 'tty-menu-prev-item))
                  '(S-mouse-2 S-drag-mouse-2 S-mouse-3 S-drag-mouse-3))
        ;; "The down-mouse events must be bound to `tty-menu-ignore`, so
        ;; that only releasing the mouse button pops up the menu."
        (for-each (lambda (key)
                    (menu-bar-define-mouse-key map key 'tty-menu-ignore))
                  '(down-mouse-1 down-mouse-2 down-mouse-3
                    C-down-mouse-1 C-down-mouse-2 C-down-mouse-3
                    mouse-movement))
        map))

    (define (menu-bar-menu-at-x-y x y frame)
      ;; GNU Emacs's `menu-bar-menu-at-x-y` (`menu.c:1049`): "Return the
      ;; menu-bar menu on FRAME at pixel coordinates X, Y."
      ;;
      ;; **The positions it reads are the ones `display_menu_bar` wrote**
      ;; into `FRAME_MENU_BAR_ITEMS` as it drew the row
      ;; (`xdisp.c:27843`) - which is why the redisplay fills them in and
      ;; this reads them back.
      ;;--------------------------------------------------------------
      (let ((frame (or frame (selected-frame))))
        (if (not (frame-live-p frame))
            #f
            (let ((items (frame-menu-bar-items frame))
                  (used (frame-menu-bar-items-used frame)))
              (if (or (not items) (< y 0) (>= y (%frame-menu-bar-lines frame)))
                  #f
                  ;; "This loop assumes a single menu-bar line".
                  (let loop ((i 0))
                    (if (>= i used)
                        #f
                        (let ((name (vector-ref items (+ i 1)))
                              (pos (vector-ref items (+ i 3))))
                          (if (not name)
                              #f
                              (if (and (<= pos x)
                                       ;; "We use <= so the blank between
                                       ;; 2 items on a TTY is considered
                                       ;; part of the previous item."
                                       (<= x (+ pos
                                                (menu-item-width name))))
                                  (vector-ref items i)
                                  (loop (+ i 4))))))))))))

    (define (menu-bar-keymap . args)
      ;; GNU Emacs's `menu-bar-keymap` (`menu-bar.el:2899`): "Return the
      ;; current menu-bar keymap. The ordering of the return value
      ;; respects `menu-bar-final-items'."
      ;;
      ;; The C's `(lookup-key (menu-bar-current-active-maps) [menu-bar])`
      ;; is the first active map whose `[menu-bar]' is a keymap - Emacs's
      ;; `lookup-key` over a list of maps - and `lookup-keymaps` is this
      ;; tree's `menu-bar-current-active-maps`.
      ;;
      ;; **The map is built with `define-key` rather than written as a
      ;; `(keymap ...)` list**, because a keymap here is a record.
      ;; `define-key` prepends, so the items are defined back to front:
      ;; the final items first, in their reverse order, then the rest
      ;; reversed - which puts the list Emacs builds in the same order.
      ;;--------------------------------------------------------------
      (let ((menu-bar '())
            (menu-end '())
            (source (and (pair? args) (car args))))
        (let loop ((maps (if source (list source) (lookup-keymaps))))
          (unless (null? maps)
            (let ((def (%keymap-lookup (car maps) 'menu-bar)))
              (cond ((keymap-type? def)
                     (map-keymap
                      (lambda (key binding)
                        (let ((pos (seq-position *menu-bar-final-items* key)))
                          (if pos
                              (set! menu-end (cons (cons pos (cons key binding))
                                                   menu-end))
                              (set! menu-bar (cons (cons key binding)
                                                   menu-bar)))))
                      def))
                    (else (loop (cdr maps)))))))
        (let ((map (make-sparse-keymap)))
          ;; ENTRY is `(POS KEY . BINDING)`: the key is the *car of the
          ;; cdr*, and the keymap the cddr. With no Help menu bound this
          ;; loop never ran and `(vector (cdr entry))` - a vector holding
          ;; the whole `(KEY "Help" . MAP)` list - was never noticed; the
          ;; Help menu is bound now, and `define-key` refused the list as
          ;; a key ("Two bases given in one event").
          (for-each (lambda (entry)
                      (define-key map (vector (car (cdr entry))) (cddr entry)))
                    (sort menu-end (lambda (a b) (> (car a) (car b)))))
          (for-each (lambda (entry)
                      (define-key map (vector (car entry)) (cdr entry)))
                    menu-bar)
          map)))

    (define *tmm-menubar-function* (make-parameter #f))
    ;; ^ `tmm-menubar` is `tmm.el`'s; this library cannot import tmm
    ;; because tmm imports this one for `menu-bar-keymap`. The seam is
    ;; installed by tmm.scm as it loads, the pattern `menu-bar-open`'s
    ;; other dispatch uses.
    (define (menu-bar-item-at-x x-position)
      "Return a cons of the form (KEY . X) for a menu item.
The returned X is the left X coordinate for that menu item.

X-POSITION is the X coordinate being queried.  If nothing is clicked on,
returns nil."
      ;; GNU Emacs's `menu-bar-item-at-x` (`menu-bar.el:2932`).
      ;;--------------------------------------------------------------
      (let ((column 0)
            (menu-bar (menu-bar-keymap))
            (prev-key #f)
            (prev-column 0)
            (keys-seen '())
            (found #f))
        (catch 'done
          (lambda ()
            (map-keymap
             (lambda (key binding)
               (unless (memq key keys-seen)
                 (set! keys-seen (cons key keys-seen))
                 (when (> column x-position)
                   (set! found #t)
                   (throw 'done #f))
                 (set! prev-key key)
                 (let ((name #f))
                   (cond
                    ((and (pair? binding) (string? (car binding)))
                     (set! name (car binding)))
                    ((and (pair? binding) (eq? (car binding) 'menu-item))
                     (let* ((rest (cddr binding))
                            (props (if (pair? rest) (cdr rest) '()))
                            (vis-cell
                             (let loop ((p props))
                               (cond ((not (pair? p)) #f)
                                     ((eq? (car p) ':visible)
                                      (and (pair? (cdr p)) (list (cadr p))))
                                     (else (loop (cddr p)))))))
                       (when (if vis-cell
                                 (let ((visible (car vis-cell)))
                                   (or (not visible) (null? visible)
                                       (eval visible (current-module))))
                                 #t)
                         (set! name (car (cdr binding)))))))
                   (when name
                     (set! prev-column column)
                     (set! column (+ column (string-length name) 1))))))
             menu-bar)
            ;; Check the last menu item.
            (when (> column x-position)
              (set! found #t)))
          (lambda (key value) value))
        (if found
            (cons prev-key prev-column)
            #f)))

    (define (posnp obj)
      ;; GNU Emacs's `posnp` (`subr.el:1981`): "Return non-nil if OBJ
      ;; appears to be a valid `posn' object specifying a window. ...
      ;; If OBJ is a valid `posn' object, but specifies a frame rather
      ;; than a window, return nil."
      ;;
      ;; **The frame exclusion is load-bearing here**, and the C's own
      ;; FIXME admits the function is wrong in general: a tab-bar
      ;; click's posn names the frame, so `popup-menu-normalize-
      ;; position` below must leave it alone - `x_popup_menu_1`
      ;; recognizes that posn's `tab-bar' part (`menu.c:1135') to place
      ;; the menu at the mouse.
      ;;
      ;; **Placement**: `subr.el` is this function's file, but its
      ;; `windowp` test is `(schemacs window)`'s, which is above
      ;; `subr.scm` - the same named departure `key-valid-p`'s is.
      ;;--------------------------------------------------------------
      (and (window-type? (and (pair? obj) (car obj)))
           (let* ((rest (and (pair? obj) (cdr obj)))
                  (area (and (pair? rest) (car rest))))
             (and (not (pair? area))
                  (let* ((rest2 (and (pair? rest) (cdr rest)))
                         (xy (and (pair? rest2) (car rest2))))
                    (and (integer? (and (pair? xy) (car xy)))
                         (integer? (and (pair? rest2)
                                        (pair? (cdr rest2))
                                        (cadr rest2)))))))))

    (define (popup-menu-normalize-position position)
      ;; GNU Emacs's `popup-menu-normalize-position` (`menu-bar.el:2788`):
      ;; "Convert the POSITION to the form which `popup-menu' expects
      ;; internally. POSITION can be an event, a posn- value, a value
      ;; having the form ((XOFFSET YOFFSET) WINDOW), or nil."
      ;;
      ;; **The posn branch was missing**, and it is the one a tab-line
      ;; click needs: without it a posn fell through to `x-popup-menu`
      ;; as if it were an event. A *frame* posn - the tab bar's - is
      ;; deliberately not normalized (`posnp` answers nil for it); the
      ;; C's tab-bar arm takes it instead.
      ;;--------------------------------------------------------------
      (cond
       ;; nil -> mouse cursor position
       ((not position)
        (let ((mp (mouse-position)))
          (list (list (cadr mp) (cddr mp)) (car mp))))
       ;; Value returned from `event-end` or `posn-at-point`.
       ((posnp position)
        (let ((xy (posn-x-y position)))
          (list (list (car xy) (cdr xy)) (posn-window position))))
       ;; `touchscreen-begin' or `touchscreen-end' event.
       ((memq (and (pair? position) (car position))
              '(touchscreen-begin touchscreen-end))
        position)
       ;; Event.
       ((and (pair? position) (symbol? (car position)))
        (popup-menu-normalize-position (event-end position)))
       ;; Some other value.
       (else position)))

    (define (popup-menu menu . rest)
      ;; GNU Emacs's `popup-menu` (`menu-bar.el:2682`): "Popup MENU and
      ;; call the selected option."
      ;;
      ;; **The three optional arguments are a rest parameter**, this
      ;; tree's spelling of Elisp's `&optional position prefix
      ;; from-menu-bar` (a command's interactive expression supplies a
      ;; fixed parameter's value, but this one is called from Lisp too).
      ;; It used to take all four as *required* parameters, and the
      ;; mode-line menus - whose seam calls `(popup-menu menu event)` -
      ;; raised "Wrong number of arguments" on every press.
      ;;
      ;; **This is what a menu-bar item binds**, so it is where a click
      ;; on the bar becomes a command: `x-popup-menu` shows the menu and
      ;; answers the item's key sequence, the sequence is looked up in
      ;; the map, and the command it names is called. A sequence whose
      ;; binding is itself a keymap means a deeper menu, and the loop
      ;; shows that one next - which is how a nested submenu works on a
      ;; TTY, `tty_menu_show` drawing one menu at a time.
      ;;--------------------------------------------------------------
      (let ((position (and (pair? rest) (car rest)))
            (prefix (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (from-menu-bar (and (pair? rest)
                                (pair? (cdr rest))
                                (pair? (cddr rest))
                                (caddr rest))))
      (let ((map menu)
            (frame (selected-frame))
            (event #f)
            (cmd #f))
        (if from-menu-bar
            (let* ((xy (posn-x-y position))
                   (menu-symbol (menu-bar-menu-at-x-y (car xy) (cdr xy)
                                                      frame)))
              (set! position (list menu-symbol
                                   (list frame '(menu-bar) xy 0))))
            (set! position (popup-menu-normalize-position position)))
        (let loop ()
          (when map
            (set! event (x-popup-menu position map))
            (when event
              (set! cmd
                    (cond
                     ;; A menu-bar next/previous: the answer is the
                     ;; coordinates of the item to drop instead.
                     ((and from-menu-bar
                           (pair? event)
                           (number? (car event))
                           (number? (cdr event)))
                      (let ((menu-symbol (menu-bar-menu-at-x-y
                                          (car event) (cdr event) frame)))
                        (set! position
                              (list menu-symbol
                                    (list frame '(menu-bar) event 0)))
                        (key-binding (vector 'menu-bar menu-symbol))))
                     ;; "We were given a list of keymaps. Search them all
                     ;; in sequence until a first binding is found."
                     ((and (not (keymap-type? map)) (pair? map))
                      (let ((mouse-click (list->vector event)))
                        (let search ((rest map))
                          (if (null? rest)
                              #f
                              (or (%keymap-lookup (car rest) mouse-click)
                                  (search (cdr rest)))))))
                     (else
                      ;; "We were given a single keymap."
                      (%keymap-lookup map (list->vector event)))))
              ;; "Clear out echoing, which perhaps shows a prefix arg."
              (message "")
              ;; "Maybe try again but with the submap."
              (set! map (and (keymap-type? cmd) cmd))
              ;; "Maybe try again but with the submap" - and with the same
              ;; POSITION: the C keeps it as it was, which for a menu-bar
              ;; menu is the constructed `(MENU-SYMBOL (FRAME (menu-bar)
              ;; XY 0))`. Normalising it again here was wrong twice over:
              ;; it turned the menu's own position into an event and then
              ;; into a posn whose car is a frame, which `x-popup-menu`
              ;; refused.
              (if map (loop) #f))))
        ;; "If the user did not cancel by refusing to select, and if the
        ;; result is a command, run it."
        ;; "If the user did not cancel by refusing to select, and if the
        ;; result is a command, run it" (`menu-bar.el:2770`).
        ;;
        ;; **A plain procedure is a command here, and Emacs's buffer
        ;; menu is why.** Its entries are anonymous closures - one per
        ;; buffer, `(lambda () (interactive) (switch-to-buffer ...))' in
        ;; the C (`menu-bar-buffer-vector`), and in this tree a closure
        ;; over the buffer with no command record of its own. The
        ;; `dispatch-action` path runs such a procedure directly for the
        ;; same reason; this one did not, so every Buffers entry did
        ;; nothing when clicked from a terminal menu.
        (unless map
          (when cmd
            (parameterize ((current-prefix-arg prefix)
                           (*last-command-event*
                            ;; `(last EVENT)`, which is `(srfi 1)`'s;
                            ;; the last *event* of the sequence, and a
                            ;; menu's answer is never empty here.
                            (and (pair? event) (car (reverse event)))))
              (cond
               ((command-type? cmd)
                (if (command-interactive-spec cmd)
                    (run-command cmd prefix)
                    (run-command cmd)))
               ((symbol? cmd)
                (let ((record (command-record-named cmd)))
                  (when record
                    (if (command-interactive-spec record)
                        (run-command record prefix)
                        (run-command record)))))
               ((procedure? cmd)
                (let ((record (command-record-of cmd)))
                  (if record
                      (if (command-interactive-spec record)
                          (run-command record prefix)
                          (run-command record))
                      ;; A closure with no command record takes no
                      ;; arguments - it is the tree's `(lambda ()
                      ;; (interactive) ...)`
                      (cmd))))))))
        #f)))

    (define-command (menu-bar-open . rest)
      "Start key navigation of the menu bar in FRAME.
Optional argument INITIAL-X gives the X coordinate of the first TTY
menu-bar menu to be dropped down."
      ;; **Both arguments are optional**, as Emacs's `(&optional frame
      ;; initial-x)` is: `(menu-bar-open)` from Lisp is an ordinary call,
      ;; and a fixed two-argument definition made it "Wrong number of
      ;; arguments". The interactive form still supplies both.
      (interactive (list #f (uarg->integer 1 (current-prefix-arg))))
      ;; GNU Emacs's `menu-bar-open` (`menu-bar.el:2829`). On a terminal
      ;; with a menu bar it drops the menu at INITIAL-X, "one situation
      ;; where this is important is when this function is invoked by name
      ;; via M-x, in which case the menu bar includes the Minibuf menu
      ;; item" - so the bar is brought up to date before it is read.
      ;;
      ;; **The dispatch is Emacs's `(eq type 'pgtk) (pgtk-menu-bar-open
      ;; frame)' and `(eq type 'x) (x-menu-bar-open frame)'**
      ;; (`menu-bar.el:2859-2866`): a window system's bar belongs to the
      ;; toolkit, so its own library opens it. `*menu-bar-open-function*`
      ;; is what it installs.
      ;;
      ;; **`tmm-menubar` is `tmm.el`'s command**, its own library;
      ;; tmm.scm installs `*tmm-menubar-function*` as it loads.
      ;;--------------------------------------------------------------
      (let* ((frame (if (pair? rest) (car rest) #f))
             (initial-x (if (and (pair? rest) (pair? (cdr rest)))
                            (cadr rest)
                            1))
             (frame (or frame (selected-frame)))
             (display (and frame (frame-output frame))))
        (cond
         ((and display (window-system-display? display)
               (*menu-bar-open-function*))
          ((*menu-bar-open-function*) frame))
         ((or (*tty-menu-open-use-tmm*)
              (not (> (%frame-menu-bar-lines frame) 0)))
          ;; `tmm-menubar` is `tmm.el`'s command; tmm.scm installs the
          ;; seam at load (it imports this library for `menu-bar-keymap`,
          ;; so the import cannot go the other way).
          (let ((f (*tmm-menubar-function*)))
            (if f (f) (error "tmm-menubar is not loaded"))))
         (else
          (redisplay-frames!)
          (let* ((x (max initial-x *tty-menu--initial-menu-x*))
                 (menu (menu-bar-menu-at-x-y x 0 frame)))
            (popup-menu
             (or (key-binding (vector 'menu-bar menu))
                 (let ((local (buffer-local-keymap (current-buffer))))
                   (and local
                        (%keymap-lookup local (vector 'menu-bar menu)))))
             (posn-at-x-y x 0 frame)
             #f
             #t))))))

    ;; "F10 drops down the menu corresponding to the first (leftmost)
    ;; menu-bar item" (`menu-bar.el:2866`).
    (define-key *default-keymap* (kbd "<f10>") menu-bar-open)

    (define *tty-menu-navigation-map* (make-parameter
                                       (tty-menu-navigation-map)))
    ;; ^ GNU Emacs's `tty-menu-navigation-map` (`menu-bar.el:3008`), as
    ;; the value `tty_menu_activate` binds `overriding-terminal-local-map`
    ;; to for as long as a menu is up (`term.c:4160`,
    ;; `specbind (Qoverriding_terminal_local_map, Fsymbol_value
    ;; (Qtty_menu_navigation_map))`).
    ;;
    ;; **Built here, after the F10 binding**, because the map is made by
    ;; *copying* keys the global map has bound, and F10's own binding is
    ;; one of the keys it copies: built before that line, F10 inside a
    ;; menu would not pop it down.

    ;; `mouse.el`'s mode-line menus are shown by `popup-menu` and fall
    ;; back to `menu-bar-edit-menu` - both defined above, both above the
    ;; library that needs them. `mouse.scm` reads them through parameters
    ;; (the seam rule); this installs them.
    (*popup-menu-function* popup-menu)
    (*menu-bar-edit-menu* menu-bar-edit-menu)))
