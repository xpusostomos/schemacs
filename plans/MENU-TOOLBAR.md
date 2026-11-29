# Menus and tool bars in Emacs — an inventory

Where Emacs's tool-bar maps and menu maps live, and what each one is for.
Most map names say where they apply; the notes call out the ones that do
not.

The names below were extracted mechanically from the GITE source tree
(`/home/chris/GITE/emacs/lisp`, Emacs 32.0.50 master) with:

    grep -E '\(def(var|-keymap|-const)\)? +[A-Za-z0-9-]*-tool-bar-map'
    grep -E '\(easy-menu-define +[^ ]+ +[^ ]+'
    grep -oE '\[menu-bar [A-Za-z0-9?*_-]+\]'

The installed Emacs here is 31.1, so a few names may differ slightly
from that binary; where this document says "in Emacs" it means the GITE
source.

---

## 1. The mechanisms

### Tool bar

* **One tool bar per frame.** On a Gtk frame it is a real `GtkToolbar`
  (`xg_create_tool_bar`, `gtkutil.c`); on a non-Gtk GUI build the
  redisplay draws a glyph row; a terminal has none in a Gtk build
  (`emacs -nw` has none either). There is no second widget for search.
* **What it shows is buffer-local.** The bar's items come from the
  buffer's `tool-bar-map` (`tool-bar.el:78`). A mode replaces it with
  `setq-local tool-bar-map MODE-tool-bar-map`; the "main" bar is the
  default map filled by `tool-bar-setup`. The isearch bar is the same
  frame bar showing `isearch-tool-bar-map` while a search is active.
* **The optional second row** is `secondary-tool-bar-map`
  (`tool-bar.el:86`), displayed below (or above) the main row. Its one
  user is `modifier-bar-mode` (`tool-bar.el:534`): Ctrl/Shift/Meta/Alt/
  Super/Hyper buttons for keyboards that lack those keys.
* **Per-window bars** are `window-tool-bar-mode`
  (`window-tool-bar.el:430`). It does not use the frame's bar at all:
  it puts a tool bar into each window's **tab-line row**, drawing the
  buffer's `tool-bar-map` there, and turns itself on in isearch.

### Menu bar

* **One menu bar per frame**, the same split as the tool bar (Gtk
  widget, non-Gtk glyph row, or a text row on a terminal, where
  `tmm-menubar`/the tty menu is the interactive fallback).
* **The global menus** are defined in `menu-bar.el` (`File`, `Edit`,
  `Options`, `Buffers`, `Tools`, `Help`). `menu-bar-final-items`
  (`:46`) puts Help last.
* **Modes add menus to their own keymap** under `[menu-bar NAME]`
  (directly, or with `easy-menu-define`, which does the same). The
  frame rebuilds its bar from the current buffer's active maps, so a
  mode's menu appears only while that mode's buffer is current; several
  modes may add their own submenu to a standard menu (the `Immediate`
  entry in the File menu, for example).
* **Context menus are not the frame menu bar.** They are `popup-menu`/
  `x-popup-menu` calls with a menu keymap built for the click (tab bar,
  tab line, Occur, Smerge, …), or a text/mouse property carrying a
  keymap (Gnus MIME buttons, mode-line items).

---

## 2. Tool-bar maps

| Map | File | Where it applies |
|---|---|---|
| `tool-bar-map` | tool-bar.el | The default bar, every buffer without its own. `tool-bar-setup` fills it. |
| `secondary-tool-bar-map` | tool-bar.el | Second row; only `modifier-bar-mode` sets it (modifier keys for small keyboards). |
| `isearch-tool-bar-map` | isearch.el | The bar while isearch is active (Repeat forward/backward, Abort, Finish, Undo, Replace, Show hits, Help). |
| `help-mode-tool-bar-map` | help-mode.el | `*Help*` buffers (back/forward need the xref stack). |
| `info-tool-bar-map` | info.el | Info buffers. |
| `doc-view-tool-bar-map` | doc-view.el | DocView buffers (PDF/DVI/… pages). |
| `custom-tool-bar-map` | cus-edit.el | Customize buffers (`Custom-mode`). |
| `custom-dirlocals-tool-bar-map` | cus-edit.el | The Customize-based `.dir-locals.el` editor. |
| `package-menu--tool-bar-map` | emacs-lisp/package.el | The `*Packages*` buffer (`package-menu-mode`). |
| `rmail-tool-bar-map` | mail/rmail.el | **Rmail** buffers (the message view; the summary is a separate mode). |
| `mh-folder-tool-bar-map` | mh-e/mh-e.el | MH-E folder buffer (message list). |
| `mh-folder-seq-tool-bar-map` | mh-e/mh-e.el | MH-E folder while a sequence is shown. |
| `mh-letter-tool-bar-map` | mh-e/mh-e.el | MH-E draft composition (`mh-letter-mode`). |
| `mh-show-tool-bar-map` | mh-e/mh-e.el | MH-E message display. |
| `mh-show-seq-tool-bar-map` | mh-e/mh-e.el | MH-E message display with a sequence. |
| `message-tool-bar-map` | gnus/message.el | **Message mode — composing mail/news** (`C-x m`, Gnus reply/followup/post). It is the editor side, not the reader. |
| `gnus-group-tool-bar-map` | gnus/gnus-group.el | Gnus **Group** buffer. |
| `gnus-summary-tool-bar-map` | gnus/gnus-sum.el | Gnus **Summary** buffer (article list). |
| `dictionary-tool-bar-map` | net/dictionary.el | Dictionary lookup buffers. |
| `eww-tool-bar-map` | net/eww.el | EWW web buffers. |
| `newsticker--plainview-tool-bar-map` | net/newst-plainview.el | Newsticker's plain view. |
| `newsticker-treeview-tool-bar-map` | net/newst-treeview.el | Newsticker's tree view. |
| `mpc-tool-bar-map` | mpc.el | MPC (MPD music player) buffers. |
| `compilation-mode-tool-bar-map` | progmodes/compile.el | `*compilation*` buffers. |
| `grep-mode-tool-bar-map` | progmodes/grep.el | `*grep*` buffers (grep/lgrep/rgrep). |
| `gud-tool-bar-map` | progmodes/gud.el | GUD debugger source buffers. |
| `artist-tool-bar-map` | textmodes/artist.el | Artist drawing buffers. |
| `log-edit-tool-bar-map` | vc/log-edit.el | `*VC-log*` commit-message buffers. |
| `vc-dir-tool-bar-map` | vc/vc-dir.el | `*vc-dir*` buffers. |
| `xwidget-webkit-tool-bar-map` | xwidget.el | xwidget-webkit buffers. |

(The Buffer Menu, Occur, Dired, Help and the other mode buffers listed
in §4 have *menus* but no tool-bar map of their own unless a row above
names one; they show the default bar. The MH-E maps are assembled by
`mh-tool-bar.el` from its `mh-tool-bar-*-buttons` options.)

Also relevant: `window-tool-bar-mode` is not a map — it renders each
window's existing `tool-bar-map` into the tab line, so every map above
(and any mode map) shows per window when that mode is on.

---

## 3. The global menu-bar menus (`menu-bar.el`)

| Menu | Map | Contents / notes |
|---|---|---|
| File | `menu-bar-file-menu` | New/Open/Insert/Close/Save/Print, plus the shared `Immediate` submenu that modes fill. |
| Edit | `menu-bar-edit-menu` | Undo, Cut/Copy/Paste, Search, Replace, Go To, Select All, text properties, bookmarks, `Immediate` from modes. |
| Options | `menu-bar-options-menu` | Customize, Show/Hide (see below), line wrapping, search options, mule, highlight, etc. |
| Buffers | built dynamically | `global-buffers-menu-map` (`:50`) plus `menu-bar-update-buffers`; the live buffer list, so no static map. |
| Tools | `menu-bar-tools-menu` | Games, encryption/decryption, shell commands, project, VC, etc. |
| Help | `menu-bar-help-menu` | Describe, search documentation, manuals, etc. `menu-bar-final-items` keeps it last. |

Submenus defined in the same file: `menu-bar-print-menu`,
`menu-bar-search-menu`, `menu-bar-i-search-menu`,
`menu-bar-replace-menu`, `menu-bar-goto-menu`, `menu-bar-custom-menu`,
`menu-bar-showhide-menu` (and its fringe/scroll-bar/tool-bar/
window-divider/line-numbers children), `menu-bar-line-wrapping-menu`,
`menu-bar-search-options-menu`, `menu-bar-games-menu`,
`menu-bar-encryption-decryption-menu`,
`menu-bar-shell-commands-menu`, `menu-bar-project-menu`,
`menu-bar-describe-menu`, `menu-bar-search-documentation-menu`,
`menu-bar-manuals-menu`, `yank-menu` ("Select Yank" — the killed-text
ring menu). The Options→Show/Hide minor modes menu is built from
`minor-mode-list` at update time, not a static map.

Terminal-only maps in the same file: `tty-menu-navigation-map`
(`:3000`), the `[menu-bar t]`/`[menu-bar minibuf]` maps for tty menu
interaction and the minibuffer's menu keys, and
`menu-bar-current-active-maps`.

---

## 4. Mode menu maps (`easy-menu-define`)

There are 215 distinct named mode menus in the source (plus the ones
cedet generates at run time). A map name is normally the
mode/buffer it belongs to; the grouped list follows, with notes where it
is not obvious. The file is the map's home.

### 4.1 Buffers, files and help

| Menus | Home | Notes |
|---|---|---|
| `Buffer-menu-mode-menu` | buff-menu.el | The `C-x C-b` buffer list. |
| `help-mode-menu` | help-mode.el | `*Help*`; back/forward come from the xref stack. |
| `occur-menu-map` | replace.el | Occur list; installed as `[menu-bar occur]` in `occur-mode-map` (`:1634`, `:1687`). |
| `ibuffer-mode-mark-menu`, `ibuffer-mode-view-menu`, `ibuffer-mode-operate-menu`, `ibuffer-mode-groups-popup` | ibuffer.el | Ibuffer; `groups-popup` is the Filter Groups popup inside its menu. |
| `bookmark-menu` | bookmark.el | `*Bookmark List*` (`bookmark-bmenu-mode`). |
| `proced-menu` | proced.el | Proced process list. |
| `epa-key-list-mode-menu` | epa.el | EPA key list. |
| `edebug-menu` | emacs-lisp/edebug.el | Edebug's source buffer while instrumented. |
| `ert-results-mode-menu` | emacs-lisp/ert.el | ERT results buffer. |
| `reb-mode-menu` | emacs-lisp/re-builder.el | re-builder. |
| `package-menu-mode-menu` | emacs-lisp/package.el | `*Packages*`. |
| `widget-browse-mode-menu`, `widget-browse-mode-customize-menu` | wid-browse.el | Widget browser and its Customize view. |
| `Custom-mode-menu`, `Custom-dirlocals-menu` | cus-edit.el | Customize buffers and the dir-locals editor. |
| `ses-menu`, `ses-header-line-menu` | ses.el | SES spreadsheet; the header-line menu is a mouse-3 popup on the header row. |
| `table-global-menu-map`, `table-cell-menu-map` | textmodes/table.el | `table-global` is the Tools→Table menu while `table.el` is active; `table-cell` is the cell popup. |
| `calc-menu` | calc/calc-menu.el | Calc. |
| `calculator-menu` | calculator.el | Calculator. |
| `hexl-menu` | hexl.el | Hexl (hex editor) buffers. |
| `artist-menu-map` | textmodes/artist.el | Artist. |
| `doc-view-menu`, `doc-view-minor-mode-menu` | doc-view.el | DocView, and DocView's minor mode in other buffers. |
| `image-mode-menu` | image-mode.el | Image mode. |
| `dired-mode-subdir-menu`, `-immediate-menu`, `-regexp-menu`, `-mark-menu`, `-operate-menu` | dired.el | Dired: Subdir/Immediate/Regexp/Mark/Operate top-level menus (Immediate is the File menu's shared Immediate). |
| `tar-mode-immediate-menu`, `-mark-menu`, `-operate-menu` | tar-mode.el | Tar mode, same pattern. |
| `wdired-mode-menu` | wdired.el | Writable Dired. |
| `speedbar-menu-map` | speedbar.el | Speedbar buffer. |
| `term-terminal-menu`, `term-signals-menu`, `term-pager-menu` | term.el | Term buffer; `term-pager-menu` belongs to the pager break map, not the terminal itself. |
| `kmacro-menu-mode-map` (a mode, not easy-menu) | kmacro.el | The keyboard-macro list (`kmacro-menu`). |

### 4.2 VC

`log-edit-menu` (log-edit.el, `*VC-log*` commit message),
`log-view-mode-menu` (log-view.el), `diff-mode-menu` (diff-mode.el),
`vc-annotate-mode-menu` (vc-annotate.el), `cvs-menu` (pcvs.el, PCL-CVS),
`cvs-status-menu` (cvs-status.el),
`change-log-mode-menu` (vc/add-log.el, ChangeLog),
`smerge-mode-menu` (smerge-mode.el, conflict markers),
`smerge-context-menu` (same file — **mouse-3 popup on a conflict**, with
"More..." opening the full Smerge menu).

### 4.3 Mail and news

* **Message** (composing): `message-mode-menu`, `message-mode-field-menu`
  (both gnus/message.el, `message-mode-map`). Message mode is the
  *composition* buffer for mail and news — `C-x m`, Gnus reply/followup/
  post. The field menu is the second top-level menu; its entries are
  useful when point is in the header fields (To/Cc/Subject…).
  `mml-menu` (gnus/mml.el) belongs to MML mode inside a message, for
  MIME parts/attachments.
* **MH-E**: `mh-folder-sequence-menu`, `mh-folder-message-menu`,
  `mh-folder-folder-menu` (folder/message list);
  `mh-show-message-menu`, `mh-show-sequence-menu`, `mh-show-folder-menu`
  (message display); `mh-letter-menu` and `mh-identity-menu`
  (draft composition and its identity selector); `mh-pick-menu`
  (search/pick buffer).
* **Gnus**: `gnus-group-reading-menu`, `gnus-group-group-menu`,
  `gnus-group-misc-menu` (Group buffer);
  `gnus-summary-article-menu`, `gnus-summary-thread-menu`,
  `gnus-summary-post-menu`, `gnus-summary-kill-menu`,
  `gnus-summary-misc-menu` (Summary); `gnus-article-article-menu`,
  `gnus-article-treatment-menu`, `gnus-article-commands-menu`
  (Article buffer — treatment/commands are the MIME/display ones);
  `gnus-article-edit-mode-field-menu` (editing an article's headers in
  the article-edit buffer); `gnus-server-server-menu`,
  `gnus-server-connections-menu` (Server buffer);
  `gnus-agent-group-menu`, `gnus-agent-summary-menu`,
  `gnus-agent-server-menu` (the same buffers with the Agent on —
  offline queue); `gnus-browse-menu`, `gnus-category-menu`,
  `gnus-draft-menu`, `gnus-edit-form-menu`, `gnus-mailing-list-menu`,
  `gnus-pick-menu`, `gnus-score-menu`, `gnus-topic-menu`,
  `gnus-tree-menu`, `gnus-binary-menu`.
* **Button popups** (keymaps on button text, so mouse-3 on the button):
  `gnus-mime-button-menu`, `gnus-mime-security-button-menu`,
  `gnus-url-button-menu` (MIME parts, security sign/encrypt parts, URLs)
  — these are in the Article buffer, not menus in the menu bar.
* **Rmail**: its menu is hand-built (`[menu-bar mail/classify/delete/
  move/summary]` in rmail.el and rmailsum.el), not easy-menu; the tool
  bar map is `rmail-tool-bar-map`.

### 4.4 Org

`org-org-menu`, `org-tbl-menu` (org.el, Org buffers);
`org-agenda-menu` (org-agenda.el, `*Org Agenda*`);
`org-columns-menu` (org-colview.el, column view);
`org-table-fedit-menu` (org-table.el, table formula editor);
`orgtbl-mode-menu` (org-table.el, Orgtbl minor mode in other buffers).

### 4.5 Cedet / Semantic / Srecode / EDE / Ebrowse

Cedet: `semantic-decoration-on-include-menu`,
`-on-fileless-include-menu`, `-on-unknown-include-menu`,
`-on-unparsed-include-menu` (semantic includes);
`semantic-stickyfunc-popup-menu`, `semantic-highlight-func-popup-menu`,
`semantic-idle-breadcrumbs-popup-menu` (header-line popups for those
modes); `semantic-symref-list-menu` (symref results);
`srecode-minor-menu` (Srecode minor mode); `ede-dired-menu` (EDE in
Dired); ebrowse's `ebrowse-tree-buffer-object-menu`, `-class-object-
menu`, `ebrowse-member-buffer-object-menu`, `-class-name-object-menu`,
`-name-object-menu` (the Ebrowse tree/member buffers).
`cedet/semantic/grammar.el` and `srecode/mode.el` generate menus
programmatically.

### 4.6 Language modes (each in its mode buffer)

`antlr-mode-menu`, `asm-mode-menu`, `bat-menu`, `c-c-menu`, `c-c++-menu`,
`c-objc-menu`, `c-java-menu`, `c-idl-menu`, `c-pike-menu`, `c-awk-menu`
(CC Mode; `c-awk-menu` is the AWK one), `c-ts-mode-menu`, `cperl-menu`,
`csharp-mode-menu`, `dcl-mode-menu`, `f90-menu`, `fortran-menu`,
`icon-mode-menu`, `m4-mode-menu`, `makefile-mode-menu`, `meta-mode-menu`,
`octave-mode-menu`, `lua-mode-menu`, `lua-ts-mode-menu`,
`php-ts-mode-menu`, `markdown-ts-mode-menu`, `mhtml-ts-mode-menu`,
`python-menu` (Python and its tree-sitter mode via
`python-base-mode-map`), `ruby-mode-menu`, `sh-mode-menu`,
`simula-mode-menu`, `sql-mode-menu`, `sql-interactive-mode-menu`,
`tcl-mode-menu`, `vera-mode-menu`, `verilog-menu`, `verilog-stmt-menu`,
`vhdl-mode-menu` (two definitions, one per part), `vhdl-sources-menu`,
`prolog-edit-menu-insert-move`, `prolog-edit-menu-runtime`,
`prolog-inferior-menu-all`, `prolog-menu-help`, `ps-mode-main`.
Lisp-family: `lisp-mode-menu`, `emacs-lisp-mode-menu`,
`lisp-interaction-mode-menu`, `scheme-mode-menu`,
`inferior-lisp-menu`, `ielm-menu` (IELM REPL).

### 4.7 Text modes

`bibtex-edit-menu`, `conf-mode-menu`, `dns-mode-menu`,
`emacs-news-mode-menu`, `emacs-news-view-mode-menu` (the NEWS reader),
`html-mode-menu`, `sgml-mode-menu`, `nroff-mode-menu`,
`texinfo-mode-menu`, `text-mode-menu`, `rng-nxml-menu` (nXML's
Relax NG menu), and TeX's hand-built `[menu-bar tex]` menus in
tex-mode.el.

### 4.8 Notes, outliners, misc

`allout-mode-exposure-menu`, `-editing-menu`, `-navigation-menu`,
`-misc-menu` (Allout); `hs-minor-mode-menu` (Hideshow);
`hide-ifdef-mode-menu`; `hi-lock-menu` (installed under the Edit menu);
`flymake-menu`; `eglot-menu`, `eglot-server-menu`;
`erc-menu`; `eudc-emacs-menu`, `eudc-hotlist-emacs-menu`
(the `eudc-bob` popups are in §6); `sieve-mode-menu`,
`sieve-manage-mode-menu`;
`dictionary-mode-menu`, `dictionary-mode-map-menu`;
`mpc-mode-menu`; `finder-mode-menu`; `pr-temp-menu` (printing
package); `bookmark-menu` (above); games: `5x5-mode-menu`,
`bubbles-menu`, `snake-mode-menu`, `snake-null-menu`,
`tetris-mode-menu`, `tetris-null-menu`.
`checkdoc` has an unnamed inline menu in `checkdoc-minor-mode-map`;
`calendar/calendar.el` has four unnamed ones; the complete list of
files with unnamed `easy-menu-define nil` menus is:
calendar/calendar.el, dired.el, emacs-lisp/checkdoc.el, help-mode.el,
image.el, info.el, keymap.el, mail/rmail-spam-filter.el, net/eww.el,
term.el, xwidget.el.

---

## 5. Hand-built `[menu-bar NAME]` menus

Some libraries build their menus with `define-key` instead of
`easy-menu-define`. The top-level names they define, by file:

* **Modes' own top-level menus**: Dired `immediate`/`mark`/`operate`,
  Tar `immediate`/`mark`/`operate`, Arc `immediate`/`mark`/`operate`,
  Woman `immediate` (all file operations on the entry at point);
  Compilation `compilation`; Occur `occur`; Help `help-mode`;
  Info `info`; Image `image`; EWW `eww`; Newsticker `Newsticker`;
  Rmail's `mail`/`classify`/`delete`/`move`/`summary` (Rmail buffer)
  and the same five from rmailsum for the summary; Sendmail's
  `mail`/`headers` (composition); Comint's `completion`/`inout`/
  `signals` (the *Comint* menu additions in shell/comint buffers);
  Shell's `completion`; Scheme's `scheme` (cmuscheme); GDB's
  `breakpoints`; Ediff's `ediff-meta-mode`; Emerge's `merge`/
  `move`/`emerge-options`; VC-Dir's `vc-dir-mode`; Forms' `forms`;
  Org's `headings`/`hide`/`show`; So-long's `so-long`; Term's
  `terminal`.
* **Entries that add to a standard menu**: `calendar` adds `edit` and
  `search`; Gnus-util adds `edit`; Ibuffer adds `edit`; Dired/Woman/
  Arc add `immediate`; Imenu adds `index` (also F90 and Fortran add to
  `index`); Locate adds `Dired` and `subdir`; mh-letter adds `mail`;
  MSB adds `buffer` (the right-click buffer menu); `cedet-menu` is
  added by EDE and Semantic.
* **System/tty maps**: `menu-bar.el`'s `buffer`/`edit`/`file`/
  `help-menu`/`minibuf`/`mouse-1`/`options`/`t`/`tools`; the NS port's
  `help-menu`/`hide-app`/`quit`/`services` entries in ns-win.el.

These names are top-level menu entries too: while the defining mode is
current, each appears as its own menu in the frame's menu bar (or as a
submenu of the menu its key path names).

---

## 6. Popup, context, mouse and other menu maps

| Map / command | File | Where it appears |
|---|---|---|
| `occur-menu-map` | replace.el | Occur mode's menu; also reachable from the list's mode. |
| `smerge-context-menu` | vc/smerge-mode.el | Mouse-3 on a conflict marker. |
| `table-cell-menu-map` | textmodes/table.el | `x-popup-menu` on a table cell. |
| `cal-menu-context-mouse-menu`, `cal-menu-global-mouse-menu` | calendar/cal-menu.el | Mouse menus in the calendar (on a date / globally). |
| `ses-header-line-menu` | ses.el | `[header-line down-mouse-3]` in SES. |
| `ibuffer-mode-groups-popup` | ibuffer.el | Filter Groups popup in Ibuffer. |
| `gnus-mime-button-menu`, `gnus-mime-security-button-menu`, `gnus-url-button-menu` | gnus/gnus-art.el | Keymap text properties on MIME/URL/security buttons; mouse-3 in the Article buffer. |
| `semantic-stickyfunc-popup-menu`, `semantic-highlight-func-popup-menu`, `semantic-idle-breadcrumbs-popup-menu` | cedet/semantic | Popups in the header line / breadcrumbs. |
| `eudc-bob-generic-menu`, `-image-menu`, `-sound-menu` | net/eudc-bob.el | Popups on EUDC directory photo/sound buttons. |
| `facemenu-face-menu`, `facemenu-foreground-menu`, `facemenu-background-menu`, `facemenu-special-menu`, `facemenu-justification-menu`, `facemenu-indentation-menu`, `facemenu-menu` | facemenu.el | The Text Properties menu in the Edit menu (and its submenus). |
| `mouse-appearance-menu-map` | mouse.el | The mouse appearance/text-size menu (`mouse-appearance-menu`). |
| `context-menu-mode-map`, `context-menu-map`, `context-menu-functions` | mouse.el | `context-menu-mode`: a **context menu built at click time** from per-mode functions, not one static map. |
| `mouse-buffer-menu-mode-groups` | mouse.el | Data for the mouse buffer menu (C-down-mouse-1), not a keymap; the menu itself is built dynamically. |
| `msb--choose-file-menu-list` etc. | msb.el | MSB's buffer menus (mouse / `msb-menu`). |
| `yank-menu` | menu-bar.el | "Select Yank" popup of the kill ring. |
| `ffap-menu-text-plist` / `ffap-menu` | ffap.el | The find-file-at-point menu. |
| `recentf-menu-filter-commands`, `recentf-menu-items-for-commands` | recentf.el | The Recentf menu under File. |
| `filesets-menu-cache` etc. | filesets.el | Filesets menus. |
| `follow-active-menu`, `follow-inactive-menu` | follow.el | Follow-mode's minor-mode menu entries. |
| `kmacro-menu-mode-map` | kmacro.el | The keyboard macro list mode (a buffer mode, not a popup). |
| `tty-menu-navigation-map` | menu-bar.el | Keyboard navigation of a tty menu. |
| `mode-line-mode-menu`, `mode-line-major-mode-keymap`, `mode-line-column-line-number-mode-map` | bindings.el | Mouse menus on the mode line (minor modes, major-mode menu, line/column toggles). |
| tab bar / tab line context menus | tab-bar.el, tab-line.el | Built at click time by `tab-bar-mouse-context-menu` / `tab-line-context-menu`; not static maps. |
| `menu-bar-keymap`, `menu-bar-current-active-maps` | menu-bar.el | Builds/read the bar's map; used by the Menu button and `tmm-menubar`. |

---

## 7. Where schemacs stands

Ported and working:

* **Tool bar**: the frame bar (`tool-bar.el`), the default map and the
  isearch map. The Gtk implementation is a real `GtkToolbar`
  (`pgtk.scm`), the terminal has none — Emacs's split.
* **Menu bar**: `menu-bar.el`'s machinery (`menu-bar-final-items`), the
  File/Edit/Buffers menus, the dynamic Buffers menu,
  `easy-menu-define`, the mode line's menus (major mode, minor modes,
  line/column), and the tab bar/tab line's right-click menus.
* **Mode menus**: CC Mode's six language menus (`c-c-menu`, `c-c++-
  menu`, `c-objc-menu`, `c-java-menu`, `c-idl-menu`, `c-pike-menu`) are
  the only `easy-menu-define` menus ported so far. Each other mode's
  menu arrives with its library: the Buffer Menu's, Help's, Occur's,
  Dired's `Immediate`/`Mark`/`Operate`, the VC buffers', and so on are
  named as gaps in their libraries' headers.

Not ported, in the order the owning libraries matter:

* `window-tool-bar-mode` and `modifier-bar-mode`/
  `secondary-tool-bar-map` (both are redisplay features, not maps).
* `context-menu-mode` and the context-menu functions.
* `tmm-menubar` and the tty-menu navigation maps.
* The maps of libraries not yet ported at all (Info, EWW, Gnus, MH-E,
  Org, VC's log/diff buffers, DocView, Calc, …): each arrives with its
  library, as `isearch-tool-bar-map` already has.
* `facemenu`, `msb`, `recentf`, `ffap`, `filesets`, `follow`: same
  rule — they are menu maps of packages this tree has not ported.

The porting rule is the one the tree already follows: when a library
lands, port its `easy-menu-define`/`[menu-bar …]` definitions verbatim
and its `*-tool-bar-map`, set the buffer-local map in the mode body,
and name anything left out in the library's header and DEPARTURES.md.

---

## Appendix: every named `easy-menu-define` (215)

* `5x5-mode-menu` — play/5x5.el
* `Buffer-menu-mode-menu` — buff-menu.el
* `Custom-dirlocals-menu` — cus-edit.el
* `Custom-mode-menu` — cus-edit.el
* `Info-mode-menu` — info.el
* `allout-mode-editing-menu` — allout.el
* `allout-mode-exposure-menu` — allout.el
* `allout-mode-misc-menu` — allout.el
* `allout-mode-navigation-menu` — allout.el
* `antlr-mode-menu` — progmodes/antlr-mode.el
* `artist-menu-map` — textmodes/artist.el
* `asm-mode-menu` — progmodes/asm-mode.el
* `bat-menu` — progmodes/bat-mode.el
* `bibtex-edit-menu` — textmodes/bibtex.el
* `bookmark-menu` — bookmark.el
* `bubbles-menu` — play/bubbles.el
* `c-awk-menu` — progmodes/cc-mode.el
* `c-c++-menu` — progmodes/cc-mode.el
* `c-c-menu` — progmodes/cc-mode.el
* `c-idl-menu` — progmodes/cc-mode.el
* `c-java-menu` — progmodes/cc-mode.el
* `c-objc-menu` — progmodes/cc-mode.el
* `c-pike-menu` — progmodes/cc-mode.el
* `c-ts-mode-menu` — progmodes/c-ts-mode.el
* `cal-menu-context-mouse-menu` — calendar/cal-menu.el
* `cal-menu-global-mouse-menu` — calendar/cal-menu.el
* `calc-menu` — calc/calc-menu.el
* `calculator-menu` — calculator.el
* `change-log-mode-menu` — vc/add-log.el
* `conf-mode-menu` — textmodes/conf-mode.el
* `cperl-menu` — progmodes/cperl-mode.el
* `csharp-mode-menu` — progmodes/csharp-mode.el
* `cvs-menu` — vc/pcvs.el
* `cvs-status-menu` — vc/cvs-status.el
* `dcl-mode-menu` — progmodes/dcl-mode.el
* `dictionary-mode-map-menu` — net/dictionary.el
* `dictionary-mode-menu` — net/dictionary.el
* `diff-mode-menu` — vc/diff-mode.el
* `dired-mode-immediate-menu` — dired.el
* `dired-mode-mark-menu` — dired.el
* `dired-mode-operate-menu` — dired.el
* `dired-mode-regexp-menu` — dired.el
* `dired-mode-subdir-menu` — dired.el
* `dns-mode-menu` — textmodes/dns-mode.el
* `doc-view-menu` — doc-view.el
* `doc-view-minor-mode-menu` — doc-view.el
* `ebrowse-member-buffer-object-menu` — progmodes/ebrowse.el
* `ebrowse-member-class-name-object-menu` — progmodes/ebrowse.el
* `ebrowse-member-name-object-menu` — progmodes/ebrowse.el
* `ebrowse-tree-buffer-class-object-menu` — progmodes/ebrowse.el
* `ebrowse-tree-buffer-object-menu` — progmodes/ebrowse.el
* `ede-dired-menu` — cedet/ede/dired.el
* `edebug-menu` — emacs-lisp/edebug.el
* `eglot-menu` — progmodes/eglot.el
* `eglot-server-menu` — progmodes/eglot.el
* `emacs-lisp-mode-menu` — progmodes/elisp-mode.el
* `emacs-news-mode-menu` — textmodes/emacs-news-mode.el
* `emacs-news-view-mode-menu` — textmodes/emacs-news-mode.el
* `epa-key-list-mode-menu` — epa.el
* `erc-menu` — erc/erc-menu.el
* `ert-results-mode-menu` — emacs-lisp/ert.el
* `eudc-bob-generic-menu` — net/eudc-bob.el
* `eudc-bob-image-menu` — net/eudc-bob.el
* `eudc-bob-sound-menu` — net/eudc-bob.el
* `eudc-emacs-menu` — net/eudc.el
* `eudc-hotlist-emacs-menu` — net/eudc-hotlist.el
* `f90-menu` — progmodes/f90.el
* `finder-mode-menu` — finder.el
* `flymake-menu` — progmodes/flymake.el
* `fortran-menu` — progmodes/fortran.el
* `gnus-agent-group-menu` — gnus/gnus-agent.el
* `gnus-agent-server-menu` — gnus/gnus-agent.el
* `gnus-agent-summary-menu` — gnus/gnus-agent.el
* `gnus-article-article-menu` — gnus/gnus-art.el
* `gnus-article-commands-menu` — gnus/gnus-sum.el
* `gnus-article-edit-mode-field-menu` — gnus/gnus-art.el
* `gnus-article-treatment-menu` — gnus/gnus-art.el
* `gnus-binary-menu` — gnus/gnus-salt.el
* `gnus-browse-menu` — gnus/gnus-srvr.el
* `gnus-category-menu` — gnus/gnus-agent.el
* `gnus-draft-menu` — gnus/gnus-draft.el
* `gnus-edit-form-menu` — gnus/gnus-eform.el
* `gnus-group-group-menu` — gnus/gnus-group.el
* `gnus-group-misc-menu` — gnus/gnus-group.el
* `gnus-group-reading-menu` — gnus/gnus-group.el
* `gnus-mailing-list-menu` — gnus/gnus-ml.el
* `gnus-mime-button-menu` — gnus/gnus-art.el
* `gnus-mime-security-button-menu` — gnus/gnus-art.el
* `gnus-pick-menu` — gnus/gnus-salt.el
* `gnus-score-menu` — gnus/score-mode.el
* `gnus-server-connections-menu` — gnus/gnus-srvr.el
* `gnus-server-server-menu` — gnus/gnus-srvr.el
* `gnus-summary-article-menu` — gnus/gnus-sum.el
* `gnus-summary-kill-menu` — gnus/gnus-sum.el
* `gnus-summary-misc-menu` — gnus/gnus-sum.el
* `gnus-summary-post-menu` — gnus/gnus-sum.el
* `gnus-summary-thread-menu` — gnus/gnus-sum.el
* `gnus-topic-menu` — gnus/gnus-topic.el
* `gnus-tree-menu` — gnus/gnus-salt.el
* `gnus-url-button-menu` — gnus/gnus-art.el
* `grep-menu-map` — progmodes/grep.el
* `gud-menu-map` — progmodes/gud.el
* `help-mode-menu` — help-mode.el
* `hexl-menu` — hexl.el
* `hi-lock-menu` — hi-lock.el
* `hide-ifdef-mode-menu` — progmodes/hideif.el
* `hs-minor-mode-menu` — progmodes/hideshow.el
* `html-mode-menu` — textmodes/sgml-mode.el
* `ibuffer-mode-groups-popup` — ibuffer.el
* `ibuffer-mode-mark-menu` — ibuffer.el
* `ibuffer-mode-operate-menu` — ibuffer.el
* `ibuffer-mode-view-menu` — ibuffer.el
* `icon-mode-menu` — progmodes/icon.el
* `ielm-menu` — ielm.el
* `image-mode-menu` — image-mode.el
* `inferior-lisp-menu` — progmodes/inf-lisp.el
* `isearch-menu-bar-map` — isearch.el
* `lisp-interaction-mode-menu` — progmodes/elisp-mode.el
* `lisp-mode-menu` — emacs-lisp/lisp-mode.el
* `log-edit-menu` — vc/log-edit.el
* `log-view-mode-menu` — vc/log-view.el
* `lua-mode-menu` — progmodes/lua-mode.el
* `lua-ts-mode-menu` — progmodes/lua-ts-mode.el
* `m4-mode-menu` — progmodes/m4-mode.el
* `makefile-mode-menu` — progmodes/make-mode.el
* `markdown-ts-mode-menu` — textmodes/markdown-ts-mode.el
* `message-mode-field-menu` — gnus/message.el
* `message-mode-menu` — gnus/message.el
* `meta-mode-menu` — progmodes/meta-mode.el
* `mh-folder-folder-menu` — mh-e/mh-folder.el
* `mh-folder-message-menu` — mh-e/mh-folder.el
* `mh-folder-sequence-menu` — mh-e/mh-folder.el
* `mh-identity-menu` — mh-e/mh-identity.el
* `mh-letter-menu` — mh-e/mh-letter.el
* `mh-pick-menu` — mh-e/mh-search.el
* `mh-show-folder-menu` — mh-e/mh-show.el
* `mh-show-message-menu` — mh-e/mh-show.el
* `mh-show-sequence-menu` — mh-e/mh-show.el
* `mhtml-ts-mode-menu` — textmodes/mhtml-ts-mode.el
* `mml-menu` — gnus/mml.el
* `mpc-mode-menu` — mpc.el
* `nroff-mode-menu` — textmodes/nroff-mode.el
* `occur-menu-map` — replace.el
* `octave-mode-menu` — progmodes/octave.el
* `org-agenda-menu` — org/org-agenda.el
* `org-columns-menu` — org/org-colview.el
* `org-org-menu` — org/org.el
* `org-table-fedit-menu` — org/org-table.el
* `org-tbl-menu` — org/org.el
* `orgtbl-mode-menu` — org/org-table.el
* `package-menu-mode-menu` — emacs-lisp/package.el
* `php-ts-mode-menu` — progmodes/php-ts-mode.el
* `pr-temp-menu` — printing.el
* `proced-menu` — proced.el
* `prolog-edit-menu-insert-move` — progmodes/prolog.el
* `prolog-edit-menu-runtime` — progmodes/prolog.el
* `prolog-inferior-menu-all` — progmodes/prolog.el
* `prolog-menu-help` — progmodes/prolog.el
* `ps-mode-main` — progmodes/ps-mode.el
* `python-menu` — progmodes/python.el
* `reb-mode-menu` — emacs-lisp/re-builder.el
* `reftex-index-menu` — textmodes/reftex-index.el
* `reftex-index-phrases-menu` — textmodes/reftex-index.el
* `reftex-mode-menu` — textmodes/reftex.el
* `reftex-toc-menu` — textmodes/reftex-toc.el
* `rng-nxml-menu` — nxml/rng-nxml.el
* `ruby-mode-menu` — progmodes/ruby-mode.el
* `scheme-mode-menu` — progmodes/scheme.el
* `semantic-decoration-on-fileless-include-menu` — cedet/semantic/decorate/include.el
* `semantic-decoration-on-include-menu` — cedet/semantic/decorate/include.el
* `semantic-decoration-on-unknown-include-menu` — cedet/semantic/decorate/include.el
* `semantic-decoration-on-unparsed-include-menu` — cedet/semantic/decorate/include.el
* `semantic-highlight-func-popup-menu` — cedet/semantic/util-modes.el
* `semantic-idle-breadcrumbs-popup-menu` — cedet/semantic/idle.el
* `semantic-stickyfunc-popup-menu` — cedet/semantic/util-modes.el
* `semantic-symref-list-menu` — cedet/semantic/symref/list.el
* `ses-header-line-menu` — ses.el
* `ses-menu` — ses.el
* `sgml-mode-menu` — textmodes/sgml-mode.el
* `sh-mode-menu` — progmodes/sh-script.el
* `sieve-manage-mode-menu` — net/sieve.el
* `sieve-mode-menu` — net/sieve-mode.el
* `simula-mode-menu` — progmodes/simula.el
* `smerge-context-menu` — vc/smerge-mode.el
* `smerge-mode-menu` — vc/smerge-mode.el
* `snake-mode-menu` — play/snake.el
* `snake-null-menu` — play/snake.el
* `speedbar-menu-map` — speedbar.el
* `sql-interactive-mode-menu` — progmodes/sql.el
* `sql-mode-menu` — progmodes/sql.el
* `srecode-minor-menu` — cedet/srecode/mode.el
* `table-cell-menu-map` — textmodes/table.el
* `table-global-menu-map` — textmodes/table.el
* `tar-mode-immediate-menu` — tar-mode.el
* `tar-mode-mark-menu` — tar-mode.el
* `tar-mode-operate-menu` — tar-mode.el
* `tcl-mode-menu` — progmodes/tcl.el
* `term-pager-menu` — term.el
* `term-signals-menu` — term.el
* `term-terminal-menu` — term.el
* `tetris-mode-menu` — play/tetris.el
* `tetris-null-menu` — play/tetris.el
* `texinfo-mode-menu` — textmodes/texinfo.el
* `text-mode-menu` — textmodes/text-mode.el
* `todo-menu` — calendar/todo-mode.el
* `vc-annotate-mode-menu` — vc/vc-annotate.el
* `vera-mode-menu` — progmodes/vera-mode.el
* `verilog-menu` — progmodes/verilog-mode.el
* `verilog-stmt-menu` — progmodes/verilog-mode.el
* `vhdl-mode-menu` — progmodes/vhdl-mode.el
* `vhdl-sources-menu` — progmodes/vhdl-mode.el
* `wdired-mode-menu` — wdired.el
* `widget-browse-mode-customize-menu` — wid-browse.el
* `widget-browse-mode-menu` — wid-browse.el
* `woman-menu` — woman.el
