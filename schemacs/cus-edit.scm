(define-library (schemacs cus-edit)
  ;; GNU Emacs's `lisp/cus-edit.el': the Customize buffers and the
  ;; widgets they are built from. It is being ported in Emacs's file
  ;; order; this header says where the port has reached and what each
  ;; not-yet-ported piece waits on.
  ;;
  ;; **Landed**, in `cus-edit.el`'s order:
  ;;
  ;;   * The customization groups (`defgroup` data, `:159`-`:425`), the
  ;;     Custom mode keymaps (`:426`-`:465`), the utilities
  ;;     (`custom-split-regexp-maybe`, `custom-variable-prompt`,
  ;;     `custom-menu-filter`, `:466`-`:522`), unlispify (`:523`-`:591`),
  ;;     guess (`:592`-`:654`) and sorting (`:655`-`:734`).
  ;;   * The Custom mode commands (`Custom-set`/`-save`/`-reset-*`,
  ;;     `custom-command-apply`, `:735`-`:977`).
  ;;   * The Buffer section (`:1726`-`:1988`): `custom-get-fresh-buffer`,
  ;;     `custom-buffer-create`, `custom-buffer-create-internal` and the
  ;;     buffer options; the Tree Browser (`:1989`-`:2087`); the basic
  ;;     widget tweaks and `custom-manual` (`:2088`-`:2119`); the
  ;;     `custom-magic` widget and its faces (`:2120`-`:2363`); the
  ;;     `custom` widget (`:2364`-`:2637`) and the `custom-comment`
  ;;     widget (`:2638`-`:2723`).
  ;;   * The `custom-variable` widget and the `custom-visibility` widget
  ;;     (`:2724`-`:3546`), with the widget-method registration block
  ;;     that lets `widget-apply` find their symbols.
  ;;   * Custom mode itself (`Custom-no-edit`, `Custom-newline`,
  ;;     `Custom-goto-parent`, `custom--initialize-widget-variables`,
  ;;     `custom--revert-buffer`, `Custom-mode`, `:5456`-`:5607`), except
  ;;     its tool bar.
  ;;   * The option commands (`customize-option`,
  ;;     `customize-option-other-window` and their `customize-variable`
  ;;     aliases, `:1329`-`:1395`). **`M-x customize-option` works**: it
  ;;     builds the buffer, shows the option's state, and C-c C-c /
  ;;     Custom-set applies an edit.
  ;;   * The `customize-set-variable`/`customize-save-variable`/
  ;;     `custom-quote` helpers that callers outside Customize use.
  ;;
  ;; **Still to come**: `custom-set-default`'s `custom-local-buffer`
  ;; arm, which needs a per-buffer binding for a user option - the
  ;; accessor-pair variables have one, a plain parameter does not.
  ;; `customize-mode`'s completion reads the command table, this tree's
  ;; obarray of named commands, because every mode is one. The
  ;; directory-local section at the end (`customize-dirlocals`,
  ;; `:6018` onward) is in: it stands on `(schemacs files-x)` and the
  ;; `.dir-locals.scm` subsystem of `(schemacs files)`.
  ;; The face commands (`customize-face`, `customize-face-other-window`),
  ;; the changed/unsaved/saved/rogue and apropos commands
  ;; (`:1393`-`:1720`), the `custom-face`, `hook` and `fringe-bitmap`
  ;; widgets (`:3547`-`:4556`), `customize`, `customize-group` and
  ;; `customize-browse` (`:1256`-`:1324`, `:1989`-`:2087`,
  ;; `:4574`-`:5022`) and the custom-file reader and writer
  ;; (`:5024`-`:5340`) are in.
  ;;
  ;; **The host seams this port introduced**, all named where defined:
  ;;
  ;;   * `%custom-form-value` - Emacs evaluates the `:visible` forms in
  ;;     `custom-commands` and the conditional menu items; a quoted form
  ;;     cannot be `eval`ed out of a Scheme library without the caller's
  ;;     module, so those forms are thunks.
  ;;   * `custom-group-names` (`custom.scm`) - the groups declared so
  ;;     far, standing in for `mapatoms` (`custom-add-parent-links`).
  ;;   * `*custom-file-function*` - `custom-file`, the function, which
  ;;     sits under the option of the same name in Emacs's Lisp-2 and
  ;;     cannot here; `custom-file-name` installs itself into it.
  ;;   * `warnings.scm`'s `*customize-save-variable-function*` - the
  ;;     autoload seam `warnings-suppress` calls through this library's
  ;;     `customize-save-variable`; without it the two libraries would
  ;;     form a cycle (the widget library loads `warnings`).
  ;;   * `wid-edit.scm`'s `%widget-function` resolves a *command* symbol
  ;;     through the command table, as Emacs's `funcall` resolves it
  ;;     through the obarray; that is what makes `:action Custom-set` and
  ;;     the menu items work.
  ;;   * `*tool-bar-local-item-from-menu-function*` - the Custom tool
  ;;     bar's item builder, installed by `(schemacs tool-bar)` as it
  ;;     loads. Emacs has no seam (an autoload), but tool-bar imports
  ;;     menu-bar and menu-bar imports this library, so the import
  ;;     cannot be written.
  ;;
  ;; **`user-init-file` and `init-file-had-error` are `(schemacs
  ;; dispnew)`'s**, moved down from `startup.scm` because `custom-file`
  ;; reads them and `startup` reaches this library through `menu-bar`
  ;; (so this library cannot import it). `startup` imports and
  ;; re-exports `*user-init-file*`, so its readers are unchanged.
  ;; **`custom-file` is a placement departure**: Emacs's `ldefs-boot.el`
  ;; predefines the option before `cus-edit.el` reaches its own
  ;; `defcustom`, and the load-time menu forms below read it. It is
  ;; declared near the top of this file for that reason. Its *function*
  ;; is `custom-file-name` here, because a Lisp-1 cannot hold the option
  ;; and the function of the same name.
  ;;
  ;; **Not carried**: `custom-load-symbol` (there is no
  ;; `custom-autoload`, so the declaring library has been loaded by the
  ;; time anything names the variable), `custom-unloaded-symbol-p`'s
  ;; `featurep`/`load-history` probes (same reason), and the Info manual
  ;; links (`info.el` is not ported; the link renders and following it
  ;; says so).

  (import
    (scheme base)
    (scheme eval)
    (only (scheme char) char-whitespace?)
    (only (guile) sort caddr current-module read)
    ;; `file-position` is this Guile's name for the port position (there
    ;; is no `port-position' binding in its `(guile)' or `(ice-9 ports)'
    ;; modules - measured); it answers the consumed count after a `read'
    ;; on a string port, which is what `custom-save-delete' needs.
    (only (ice-9 ports) file-position)
    (only (schemacs intervals) get put)
    (only (schemacs data) set-default keywordp default-boundp default-value)
    (only (schemacs chartab) char-table?)
    ;; `user-init-file` and `init-file-had-error` are `startup.el`'s, but
    ;; they live in `dispnew.scm` because this library reads them and
    ;; sits below `startup` (which reaches here through `menu-bar`).
    (only (schemacs dispnew) *user-init-file* init-file-had-error)
    (only (schemacs theme) custom-push-theme custom-theme-recalc-variable
          custom-available-themes load-theme custom-check-theme)
    (only (schemacs cus-face) custom-face-attributes-get custom-face-attributes)
    (only (schemacs custom) defgroup define-custom custom-add-to-group
          custom-variable-p custom-variable-names custom-group-names
          custom-group-of-mode
          custom-set-default custom-load-symbol
          custom--getter custom--setter
          custom--bound? custom--standard-value custom--standard-value-p
          custom-variable-theme-value custom-fix-face-spec
          custom-local-setter %custom-variable-name
          *custom-local-buffer* *custom-set-local-function*)
    (only (schemacs keymap) make-sparse-keymap copy-keymap
          set-keymap-parent define-key %keymap-remove-binding!)
    (only (schemacs character) kbd)
    (only (schemacs widget) define-widget)
    (only (schemacs wid-edit) widget-keymap widget-field-keymap
          widget-put widget-get widget-type widget-apply widget-choose
          widget-forward widget-value widget-value-set
          widget-create-child-and-convert widget-children-value-delete
          widget-register-function! %widget-function widget-create
          widget-insert widget-setup widget-default-create
          widget-default-notify widget-convert widget-at
          widget-add-documentation-string-button widget-apply
          widget-apply-action *widget-edit-functions* widget-specify-sample
          widget-docstring widget-default-delete widget-setup
          widget-default-notify widget-group-match %widget-functionp
          widget-menu-max-size
          widget-checklist-match widget-checklist-match-find
          widget-checklist-add-item
          widget-push-button-prefix widget-push-button-suffix
          widget-link-prefix widget-link-suffix widget-mouse-face
          widget-documentation-face widget-button-face
          widget-button-pressed-face widget-button-click-moves-point
          widget-group-value-create widget-field-activate
          *widget-forward-hook*)
    (only (schemacs help-fns) variable-at-point read-face-name face-at-point
          ensure-empty-lines *customize-package-emacs-version-alist-function*)
    (only (schemacs core icons)
          icon-complete-spec icon-documentation icon-spec-keywords
          icon-spec-values iconp)
    (only (schemacs minibuffer) format-prompt completing-read read-from-minibuffer
          *enable-recursive-minibuffers* yes-or-no-p)
    (only (schemacs minibuf) *completion-ignore-case*)
    (only (schemacs files) y-or-n-p kill-buffer
          find-file-noselect set-visited-file-name save-buffer file-truename
          write-file expand-file-name file-exists-p dir-locals-file
          file-name-directory-part)
    ;; the directory-local specification editor's readers and writers
    (only (schemacs files-x) add-dir-local-variable
          delete-dir-local-variable)
    (only (schemacs buffer) get-buffer-create with-current-buffer
          current-buffer erase-buffer overlays-in get-buffer *kill-buffer-hook*
          overlay-start overlay-get overlay-lists delete-overlay
          kill-all-local-variables buffer-local-value buffer-name
          set-buffer-local-value! use-local-map *inhibit-read-only*
          buffer-file-name set-buffer-modified-p major-mode
          find-buffer-visiting make-overlay overlay-put local-variable-p
          delete-all-overlays)
    (only (schemacs editfns) message propertize buffer-string format
          format-message insert-char goto-char point-min point point-max
          delete-region insert preceding-char save-excursion forward-line
          point-marker eobp line-beginning-position line-end-position bolp
          following-char buffer-substring-no-properties save-restriction widen)
    (only (schemacs print) princ prin1-to-string)
    (only (schemacs search) search-forward search-backward re-search-forward
          replace-match string-match-p match-string string-match match-end
          looking-back)
    ;; the pattern half of `apropos.el` - `customize-apropos` and the
    ;; Search button in every Custom buffer read it.
    (only (schemacs apropos) apropos-parse-pattern apropos-read-pattern
          apropos-regexp)
    (only (schemacs simple) capitalize-region buffer-disable-undo buffer-enable-undo
          count-lines atomic-change-group newline-and-indent)
    ;; The custom-file writer lays a long value out the way Emacs does,
    ;; with `indent-pp-sexp` (`cus-edit.el:5270`).
    (only (schemacs core pp) pp-to-string indent-pp-sexp)
    (only (schemacs doc) documentation-property)
    (only (schemacs fns) copy-sequence nreverse string-lessp
          symbol-name nth concat plist-get string-search mapcar mapcan %length)
    (only (schemacs subr) define-key-after intern split-string run-hooks
          user-error ignore-errors with-temp-buffer ignore car-safe add-hook
          delay-mode-hooks remq delete-dups ensure-list run-mode-hooks)
    (only (schemacs core seq) seq-some seq-remove)
    ;; The Custom buffers' own menu (`Custom-mode-menu'), built from
    ;; `custom-commands'. The tool bar's builder arrives through a seam -
    ;; `(schemacs tool-bar)` imports `menu-bar`, and `menu-bar` imports
    ;; this library, so importing tool-bar here would be a cycle.
    (schemacs core easymenu)
    (only (schemacs command) call-interactively define-command define-alias
          current-prefix-arg)
    (only (schemacs core rmc) read-multiple-choice)
    (only (schemacs core warnings) warn *customize-save-variable-function*)
    (only (schemacs core byte-run) make-obsolete)
    (only (schemacs core timer) run-with-idle-timer)
    (only (schemacs xdisp) force-mode-line-update)
    (only (schemacs indentc) current-column move-to-column indent-to)
    (only (schemacs frame) selected-window selected-frame %window-hscroll)
    (only (schemacs marker) marker-position copy-marker)
    (only (schemacs insdel) *inhibit-modification-hooks*)
    (only (schemacs fringe) fringe-bitmap-p *fringe-bitmaps*)
    ;; `substitute-command-keys` is `help.el`'s, for the group tags and
    ;; docs which may contain `\\[command]` (`cus-edit.el:4681`).
    (only (schemacs help) substitute-command-keys)
    (only (schemacs core syntax-macros) prog1)
    (only (schemacs core derived) define-derived-mode derived-mode-add-parents)
    (only (schemacs textprop) put-text-property get-char-property)
    (only (schemacs faces) defface face-valid-attribute-values
          face-list facep face-defface-spec face-attr-construct
          face-spec-match-p face-spec-set face-documentation
          face-spec-choose face-spec-set-match-display)
    (only (schemacs tabify) untabify)
    (only (schemacs casefiddle) downcase)
    (only (schemacs window) quit-window pop-to-buffer-same-window
          switch-to-buffer switch-to-buffer-other-window)
    ;; `custom-save-all` switches the custom file's buffer to
    ;; `emacs-lisp-mode` (`cus-edit.el:5112`), as Emacs's does.
    (only (schemacs progmodes elisp-mode) emacs-lisp-mode))

  (export customize-set-variable customize-save-variable custom-quote
          setopt setopt--set setopt-local setopt--set-local
          setopt-local-type-mismatch
          customize-toggle-option toggle-option
          customize-mark-to-save customize-mark-as-set custom-note-var-changed
          copy-theme-options custom-unlispify-tag-names
          ;; icons
          custom-icon custom-icon-extended-menu customize-icon
          custom-icon-mark-to-save custom-icon-reset-saved
          custom-icon-state-set-and-redraw custom-icon-reset-standard
          custom-icon-mark-to-reset-standard custom-icon-value-create
          custom-icon-action custom-toggle-hide-icon custom-icon-set
          custom-icon-save custom-icon-state-set custom-icon-state
          custom-theme-set-icons custom-set-icons custom-save-icons
          custom-icon-names
          *custom-file-function* *custom-save-all-function*
          ;; groups, keymaps and the buffer's own variables
          custom-mode-map custom-mode-link-map custom-field-keymap
          custom-commands custom-command-buttons set!custom-command-buttons
          custom-options set!custom-options
          custom-tool-bar-map *tool-bar-local-item-from-menu-function*
          ;; The Customize menu (`cus-edit.el`'s "Menu support").
          *custom-menu-nesting* Custom-mode-menu custom-menu-create
          customize-menu-create custom-face-menu-create
          custom-variable-menu-create custom-group-menu-create
          custom-reset-menu custom-reset-extended-menu
          *custom-reset-standard-variables-list*
          *custom-reset-standard-faces-list*
          ;; The directory-local editor (`cus-edit.el:6018`-`:6317`).
          customize-dirlocals Custom-dirlocals-mode Custom-dirlocals-mode-map
          Custom-dirlocals-mode-hook Custom-dirlocals-save
          Custom-dirlocals-revert-buffer Custom-dirlocals-menu
          custom-dirlocals-commands custom-dirlocals-tool-bar-map
          custom-dirlocals-widget set!custom-dirlocals-widget
          custom-dirlocals-file-widget set!custom-dirlocals-file-widget
          custom-dirlocals-get-options custom-dirlocals-validate
          custom-dirlocals-symbol-action custom-dirlocals-change-file
          custom-dynamic-cons-value-create custom-dirlocals--set-widget-vars
          ;; utilities, unlispify, guess, sorting
          custom-split-regexp-maybe custom-variable-prompt
          *custom-actioned-widget* custom-menu-filter custom--editable-field-p
          *custom-prefix-list* custom-unlispify-menu-entry
          custom-unlispify-tag-name custom-prefix-add
          custom-guess-type custom-sort-items
          ;; Custom mode commands
          Custom-help Custom-set Custom-save Custom-goto-first-choice
          custom-reset Custom-reset-current Custom-reset-saved
          Custom-reset-standard custom-command-apply
          custom-reset-standard-save-and-update
          custom--saving-possible-p %custom-form-value
          custom-file
          ;; the custom-file reader and writer
          custom-file-name custom-save-all custom-save-delete
          custom-save-variables custom-save-faces
          customize-save-customized
          ;; buffer, tree browser and magic
          custom-buffer-style custom-buffer-done-kill custom-buffer-indent
          custom-get-fresh-buffer custom-buffer-create
          custom-buffer-create-other-window custom-reset-button-menu
          custom-buffer-verbose-help Custom-buffer-done custom-button
          custom-button-mouse custom-button-pressed custom-search-field
          custom-raised-buttons custom--invocation-options
          custom-buffer-create-internal customize-browse
          custom-browse-alist custom-browse-insert-prefix
          custom-magic-alist custom-magic-show custom-magic-show-hidden
          custom-magic-show-button custom-magic-reset
          widget-magic-mouse-down-action custom-magic-value-create
          ;; the custom widget
          custom-notify custom-redraw custom-redraw-magic custom-show
          custom-load-widget custom-unloaded-symbol-p
          custom-unloaded-widget-p custom-toggle-hide custom-toggle-parent
          custom-add-see-also custom-add-parent-links custom-convert-widget
          ;; the comment widget
          custom-comment-create custom-comment-hide custom-comment-show
          custom-comment-invisible-p custom-comment-preserve
          ;; the custom-variable and visibility widgets
          custom-variable-default-form custom-variable-documentation
          custom-variable-type custom-variable-value-create
          custom-toggle-hide-all-widgets custom-toggle-hide-variable
          custom-tag-action custom-tag-mouse-down-action
          custom-variable-state custom-variable-modified-p
          custom-variable-state-set custom-variable-standard-value
          custom-variable-current-value custom-variable-menu
          custom-variable-extended-menu custom-variable-action
          custom-variable-edit custom-variable-edit-lisp
          custom-variable-set custom-variable-mark-to-save
          custom-variable-state-set-and-redraw custom-variable-save
          custom-variable-reset-saved custom-variable-mark-to-reset-standard
          custom-variable-reset-standard custom-variable-backup-value
          custom-variable-reset-backup *custom--hidden-state*
          ;; Custom mode and the option commands
          Custom-no-edit Custom-newline Custom-goto-parent Custom-mode-hook
          custom-state-buffer-message custom--initialize-widget-variables
          custom--revert-buffer Custom-mode customize-option
          customize-variable customize-option-other-window
          customize-variable-other-window %custom-indirect-variable
          custom-group-link-action
          ;; the Customize commands and the custom-group widget
          customize customize-read-group customize-group
          customize-group-other-window customize-mode custom-group-tag-faces
          custom-group-doc-align-col custom-group-members
          custom-group-value-create custom-group-action custom-group-set
          custom-group-mark-to-save custom-group-state-set-and-redraw
          custom-group-save custom-group-reset-current
          custom-group-reset-saved custom-group-reset-standard
          custom-group-mark-to-reset-standard custom-group-state-update
          custom-group-menu custom-group-extended-menu
          custom--filter-obsolete-variables
          ;; the changed/unsaved/saved/rogue and apropos commands
          customize-changed customize-unsaved customize-customized
          customize-rogue customize-saved
          customize-apropos customize-apropos-options
          customize-apropos-faces customize-apropos-groups
          customize-version-lessp customize-package-emacs-version
          custom-unsaved-options customize-changed-options-previous-release
          customize-package-emacs-version-alist
          set!customize-package-emacs-version-alist
          ;; the face commands and widget
          customize-face customize-face-other-window
          custom-face-default-form custom-face-documentation
          custom-face-state custom-face-state-set custom-face-get-current-spec
          custom-face-get-current-spec-unfiltered custom-face-widget-to-spec
          custom-face-value-create custom-face-action custom-face-set
          custom-face-mark-to-save custom-face-state-set-and-redraw
          custom-face-save custom-face-reset-saved
          custom-face-standard-value custom-face-mark-to-reset-standard
          custom-face-reset-standard custom-face-extended-menu
          custom-face-edit-selected custom-face-edit-all
          custom-face-edit-lisp custom-toggle-hide-face
          custom-pre-filter-face-spec custom-post-filter-face-spec)

  (begin

    ;;----------------------------------------------------------------
    ;; Customization Groups, keymaps, utilities and sorting
    ;; (`cus-edit.el:159'-`:733')
    ;;----------------------------------------------------------------

    (put '*custom-declare-variable-hook* 'custom-type 'hook)
    (put '*custom-declare-variable-hook* 'standard-value
         (list (lambda () '())))
    ;; ^ Emacs's `custom-declare-variable-hook' (called
    ;; `custom-define-hook' until 2026). A parameter in
    ;; `(schemacs custom)`, so the *starred* symbol is what Customize
    ;; groups and shows - the convention every option follows.
    (custom-add-to-group 'customize '*custom-declare-variable-hook*
                         'custom-variable)

    ;; **Placement departure.** Emacs's `ldefs-boot.el` predefines
    ;; `custom-file` (`defvar custom-file nil`) long before `cus-edit.el`
    ;; reaches its own `defcustom` at `:5027`, and the menu and button
    ;; forms below read the variable. This tree has no loaddefs, so the
    ;; option is declared here, ahead of its Emacs position, so that
    ;; those load-time forms find it bound. Its function is
    ;; `custom-file-name` here, because a Lisp-1 cannot hold the option
    ;; and the function of the same name; see the function's definition.
    (define-custom custom-file #f
      "File used for storing customization information.
The default is nil, which means to use your init file
as specified by `user-init-file'.  If the value is not nil,
it should be an absolute file name.

You can set this option through Custom, if you carefully read the
last paragraph below.  However, usually it is simpler to write
something like the following in your init file:

(setq custom-file \"~/.config/emacs-custom.el\")
(load custom-file)

Note that both lines are necessary: the first line tells Custom to
save all customizations in this file, but does not load it.

When you change this variable outside Custom, look in the
previous custom file (usually your init file) for the
forms `(custom-set-variables ...)'  and `(custom-set-faces ...)',
and copy them (whichever ones you find) to the new custom file.
This will preserve your existing customizations.

If you save this option using Custom, Custom will write all
currently saved customizations, including the new one for this
option itself, into the file you specify, overwriting any
`custom-set-variables' and `custom-set-faces' forms already
present in that file.  It will not delete any customizations from
the old custom file.  You should do that manually if that is what you
want.  You also have to put something like (load \"CUSTOM-FILE\")
in your init file, where CUSTOM-FILE is the actual name of the
file.  Otherwise, Emacs will not load the file when it starts up,
and hence will not set `custom-file' to that file either."
      :type '(choice (const :tag "Your Emacs init file" #f)
                     (file :format "%t:%v%d"
                           :doc
                           "Please read entire docstring below before setting this through Custom.
Click on \"More\" (or position point there and press RETURN)
if only the first line of the docstring is shown."))
      :group 'customize)

    (define *custom-file-function* #f)
    ;; ^ GNU Emacs's `custom-file`, the *function* (`cus-edit.el:5068'):
    ;; "Return the file name for saving customizations." The seam exists
    ;; because the option and the function share a name in Emacs's Lisp-2
    ;; and cannot here; the function is `custom-file-name` and installs
    ;; itself into this variable at the end of its own section.

    ;; `user-init-file` and `init-file-had-error` are `(schemacs
    ;; dispnew)`'s parameters/variables, imported above: they were
    ;; `startup.scm`'s, and could not stay there because `startup` reaches
    ;; this library through `menu-bar` and this one has to read them.

    (defgroup emacs ()
      "Customization of the One True Editor."
      :link '(custom-manual "(emacs)Top"))

    (defgroup editing () "Basic text editing facilities." :group 'emacs)
    (defgroup convenience () "Convenience features for faster editing." :group 'emacs)
    (defgroup files () "Support for editing files." :group 'emacs)
    (defgroup text () "Support for editing text files." :group 'emacs)
    (defgroup data () "Support for editing binary data files." :group 'emacs)
    (defgroup abbrev ()
      "Abbreviation handling, typing shortcuts, macros."
      :tag "Abbreviations" :group 'convenience)
    (defgroup matching () "Various sorts of searching and matching." :group 'editing)
    (defgroup emulations ()
      "Emulations of other editors."
      :link '(custom-manual "(emacs)Emulation") :group 'editing)
    (defgroup external () "Interfacing to external utilities." :group 'emacs)
    (defgroup comm ()
      "Communications, networking, and remote access to files."
      :tag "Communication" :group 'emacs)
    (defgroup processes ()
      "Process, subshell, compilation, and job control support."
      :group 'external)
    (defgroup programming () "Support for programming in other languages." :group 'emacs)
    (defgroup languages () "Modes for editing programming languages." :group 'programming)
    (defgroup lisp ()
      "Lisp support, including Emacs Lisp."
      :link '(custom-group-link :tag "Font Lock Faces group" font-lock-faces)
      :group 'languages :group 'development)
    (defgroup c ()
      "Support for the C language and related languages."
      :link '(custom-group-link :tag "Font Lock Faces group" font-lock-faces)
      :link '(custom-manual "(ccmode)")
      :group 'languages)
    (defgroup tools () "Programming tools." :group 'programming)
    (defgroup applications () "Applications written in Emacs." :group 'emacs)
    (defgroup calendar () "Calendar and time management support." :group 'applications)
    (defgroup mail () "Modes for electronic-mail handling." :group 'applications)
    (defgroup news ()
      "Reading and posting to newsgroups."
      :link '(custom-manual "(gnus)") :group 'applications)
    (defgroup games () "Games, jokes and amusements." :group 'applications)
    (defgroup development () "Support for further development of Emacs." :group 'emacs)
    (defgroup docs () "Support for Emacs documentation." :group 'development)
    (defgroup extensions () "Emacs Lisp language extensions." :group 'development)
    (defgroup internal ()
      "Code for Emacs internals, build process, defaults." :group 'development)
    (defgroup maint ()
      "Maintenance aids for the Emacs development group."
      :tag "Maintenance" :group 'development)
    (defgroup environment () "Fitting Emacs with its environment." :group 'emacs)
    (defgroup system-interface () "Interaction with the host system." :group 'environment)
    (defgroup hardware ()
      "Support for interfacing with miscellaneous hardware." :group 'environment)
    (defgroup terminals () "Support for terminal types." :group 'environment)
    (defgroup unix ()
      "Interfaces, assistants, and emulators for UNIX features." :group 'environment)
    (defgroup i18n ()
      "Internationalization and alternate character-set support."
      :link '(custom-manual "(emacs)International")
      :group 'environment :group 'editing)
    (defgroup x () "The X Window system." :group 'environment)
    (defgroup frames () "Support for Emacs frames and window systems." :group 'environment)
    (defgroup tex ()
      "Code related to the TeX formatter."
      :link '(custom-group-link :tag "Font Lock Faces group" font-lock-faces)
      :group 'text)
    (defgroup faces () "Support for multiple fonts." :group 'emacs)
    (defgroup help () "Support for Emacs help systems." :group 'emacs)
    (defgroup multimedia ()
      "Non-textual support, specifically images and sound." :group 'emacs)
    (defgroup local () "Code local to your site." :group 'emacs)
    (defgroup customize ((widgets custom-group))
      "Customization of the Customization support."
      :prefix "custom-" :group 'help)
    (defgroup custom-faces ()
      "Faces used by customize."
      :group 'customize :group 'faces)
    (defgroup custom-browse ()
      "Control customize browser."
      :prefix "custom-" :group 'customize)
    (defgroup custom-buffer ()
      "Control customize buffers."
      :prefix "custom-" :group 'customize)
    (defgroup custom-menu ()
      "Control customize menus."
      :prefix "custom-" :group 'customize)
    (defgroup alloc ()
      "Storage allocation and gc for GNU Emacs Lisp interpreter."
      :tag "Storage Allocation" :group 'internal)
    (defgroup undo ()
      "Undoing changes in buffers."
      :link '(custom-manual "(emacs)Undo") :group 'editing)
    (defgroup mode-line () "Contents of the mode line." :group 'environment)
    (defgroup editing-basics () "Most basic editing facilities." :group 'editing)
    (defgroup display () "How characters are displayed in buffers." :group 'environment)
    (defgroup execute () "Executing external commands." :group 'processes)
    (defgroup installation () "The Emacs installation." :group 'environment)
    (defgroup dired () "Directory editing." :group 'environment)
    (defgroup limits () "Internal Emacs limits." :group 'internal)
    (defgroup debug () "Debugging Emacs itself." :group 'development)
    (defgroup keyboard () "Input from the keyboard." :group 'environment)
    (defgroup menu () "Input from the menus." :group 'environment)
    (defgroup auto-save () "Preventing accidental loss of data." :group 'files)
    (defgroup processes-basics ()
      "Basic stuff dealing with processes." :group 'processes)
    (defgroup mule () "MULE Emacs internationalization." :group 'i18n)
    (defgroup windows ()
      "Windows within a frame."
      :link '(custom-manual "(emacs)Windows") :group 'environment)

    ;;----------------------------------------------------------------
    ;; Custom mode keymaps
    ;;----------------------------------------------------------------
    ;;
    ;; **Every binding is the command's symbol**, as Emacs's
    ;; `defvar-keymap' writes it (a `#'FOO' is the symbol FOO). The tree's
    ;; dispatch resolves a symbol through the command table, so a map can
    ;; be made before the commands it names - which is what Emacs's order
    ;; here does.
    ;;
    ;; Emacs's `:full t' says the map is a full keymap, so that a
    ;; character it does not bind is not looked up in a parent; this
    ;; tree's keymap record has no such flag, and `special-mode' buffers
    ;; suppress self-insertion with the remap below (the same two
    ;; mechanisms Emacs has).

    (define custom-mode-map
      (let ((map (make-sparse-keymap)))
        (set-keymap-parent map widget-keymap)
        (define-key map (vector 'remap 'self-insert-command) 'Custom-no-edit)
        (define-key map (kbd "RET") 'Custom-newline)
        (define-key map (kbd "SPC") 'scroll-up-command)
        (define-key map (kbd "S-SPC") 'scroll-down-command)
        (define-key map (kbd "DEL") 'scroll-down-command)
        (define-key map (kbd "C-c C-c") 'Custom-set)
        (define-key map (kbd "C-x C-s") 'Custom-save)
        (define-key map (kbd "C-c C-k") 'Custom-reset-standard)
        (define-key map (kbd "C-c C-i") 'Custom-goto-first-choice)
        (define-key map (kbd "q") 'Custom-buffer-done)
        (define-key map (kbd "u") 'Custom-goto-parent)
        (define-key map (kbd "n") 'widget-forward)
        (define-key map (kbd "p") 'widget-backward)
        (define-key map (kbd "H") 'custom-toggle-hide-all-widgets)
        map))

    (define custom-mode-link-map
      (let ((map (copy-keymap custom-mode-map)))
        ;; Emacs's `(define-key map [down-mouse-2] nil)' makes the copy's
        ;; own down-mouse-2 undefined so the parent's definition is what
        ;; is reached; a binding stored as nil is "not bound here" in a
        ;; keymap lookup, so the copy's entry is removed.
        (%keymap-remove-binding! map
                                 (vector-ref (kbd "<down-mouse-2>") 0))
        (set-keymap-parent map custom-mode-map)
        (define-key map (kbd "<down-mouse-1>") 'mouse-drag-region)
        (define-key map (kbd "<mouse-2>") 'widget-move-and-invoke)
        map))

    (define custom-field-keymap
      (let ((map (copy-keymap widget-field-keymap)))
        (define-key map (kbd "C-c C-c") 'Custom-set)
        (define-key map (kbd "C-x C-s") 'Custom-save)
        map))

    ;; "FIXME: Doesn't this affect all `editable-field's ever?" - yes, as
    ;; in Emacs: the class's ARGS plist gets the keymap, and every
    ;; descendant that does not name its own sees it.
    (widget-put (get 'editable-field 'widget-type) ':keymap custom-field-keymap)

    ;;----------------------------------------------------------------
    ;; Utilities
    ;;----------------------------------------------------------------

    (define (custom-split-regexp-maybe regexp)
      ;; GNU Emacs's `custom-split-regexp-maybe`: "If REGEXP is a string,
      ;; split it to a list at `\\|'. ... If REGEXP is not a string,
      ;; return it unchanged."
      ;;--------------------------------------------------------------
      (if (string? regexp)
          (split-string regexp "\\\\|")
          regexp))

    (define (custom-variable-prompt)
      ;; GNU Emacs's `custom-variable-prompt': "Prompt for a custom
      ;; variable, defaulting to the variable at point. Return a list
      ;; suitable for use in `interactive'."
      ;;
      ;; The completion collection is the registry `define-custom'
      ;; fills (`custom-variable-names'), where Emacs uses its one
      ;; obarray with `custom-variable-p' as the predicate.
      ;;--------------------------------------------------------------
      (let* ((v (variable-at-point))
             (default (and (symbol? v) (custom-variable-p v) (symbol-name v)))
             (val (parameterize ((*enable-recursive-minibuffers* #t))
                    (completing-read (format-prompt "Customize variable" default)
                                     custom-variable-names
                                     (lambda (sym) (custom-variable-p sym))
                                     #t #f #f default))))
        (list (if (equal? val "")
                  (if (symbol? v) v #f)
                  (intern val)))))

    (define *custom-actioned-widget* (make-parameter #f))
    ;; ^ GNU Emacs's `custom-actioned-widget' (`cus-edit.el:491'). A
    ;; parameter because `custom-variable-action' (and its face and group
    ;; siblings) `let`-bind it around `widget-choose', and the menu's
    ;; :enable forms read it several frames down.

    (define (custom-menu-filter menu widget)
      ;; GNU Emacs's `custom-menu-filter`: "Convert MENU to the form used
      ;; by `widget-choose'. ..."
      ;;--------------------------------------------------------------
      (let ((result '()))
        (for-each
         (lambda (current)
           (let ((name (nth 0 current))
                 (action (nth 1 current))
                 (filter (and (pair? (cddr current)) (caddr current))))
             (if (or (not filter) (filter widget))
                 (set! result (cons (cons name action) result))
                 (set! result (cons name result)))))
         menu)
        (nreverse result)))

    (define (custom--editable-field-p widget)
      ;; GNU Emacs's `custom--editable-field-p`: "Non-nil if WIDGET is an
      ;; editable-field widget, or inherits from it."
      ;;--------------------------------------------------------------
      (let loop ((type (widget-type widget)))
        (cond ((not type) #f)
              ((eq? type 'editable-field) type)
              (else (loop (widget-type (get type 'widget-type)))))))

    ;;----------------------------------------------------------------
    ;; Unlispify
    ;;----------------------------------------------------------------

    (define *custom-prefix-list* (make-parameter '()))
    ;; ^ GNU Emacs's `custom-prefix-list': "List of prefixes that should
    ;; be ignored by `custom-unlispify'." A **parameter**: only
    ;; `custom-menu-create' (and the two group value-creators, which the
    ;; C spells with a `let*' binding of the same name) `let`-bind it
    ;; around the children it builds.

    (define-custom custom-unlispify-menu-entries #t
      "Display menu entries as words instead of symbols if non-nil."
      :group 'custom-menu
      :type 'boolean)

    (define-custom custom-unlispify-remove-prefixes #f
      "Non-nil means remove group prefixes from option names in buffer.
Discarding prefixes often leads to confusing names for options
and faces in Customize buffers, so do not set this to a non-nil
value unless you are sure you know what it does."
      :group 'custom-menu
      :group 'custom-buffer
      :type 'boolean)

    (define (custom-unlispify-menu-entry symbol . rest)
      ;; GNU Emacs's `custom-unlispify-menu-entry`: "Convert SYMBOL into
      ;; a menu entry."
      ;;--------------------------------------------------------------
      (let ((no-suffix (if (pair? rest) (car rest) #f)))
        (cond ((not (custom-unlispify-menu-entries))
               (symbol-name symbol))
              ((get symbol 'custom-tag)
               (if no-suffix
                   (get symbol 'custom-tag)
                   (concat (get symbol 'custom-tag) "...")))
              (else
               (with-current-buffer (get-buffer-create " *Custom-Work*")
                 (erase-buffer)
                 (princ symbol (current-buffer))
                 (goto-char (point-min))
                 (if (custom-unlispify-remove-prefixes)
                     (let loop ((prefixes (*custom-prefix-list*)))
                       (when (pair? prefixes)
                         (let ((prefix (car prefixes)))
                           (if (search-forward prefix
                                               (+ (point) (string-length prefix))
                                               #t)
                               (delete-region (point-min) (point))
                               (loop (cdr prefixes)))))))
                 (goto-char (point-min))
                 ;; Translate characters commonly used as delimiters
                 ;; between words in symbols into space; e.g.
                 ;; foo:bar-zot/thing.
                 (let loop ()
                   (when (re-search-forward "[-:/]+" #f #t)
                     (replace-match " ")
                     (loop)))
                 (capitalize-region (point-min) (point-max))
                 (unless no-suffix
                   (goto-char (point-max))
                   (insert "..."))
                 (propertize (buffer-string) 'custom-data symbol))))))

    (define-custom custom-unlispify-tag-names #t
      "Display tag names as words instead of symbols if non-nil."
      :group 'custom-buffer
      :type 'boolean)

    (define (custom-unlispify-tag-name symbol)
      ;; GNU Emacs's `custom-unlispify-tag-name`: "Convert SYMBOL into a
      ;; menu entry."
      ;;--------------------------------------------------------------
      (parameterize ((custom-unlispify-menu-entries
                      (custom-unlispify-tag-names)))
        (custom-unlispify-menu-entry symbol #t)))

    (define (custom-prefix-add symbol prefixes)
      ;; GNU Emacs's `custom-prefix-add`: "Add SYMBOL to list of ignored
      ;; PREFIXES."
      ;;--------------------------------------------------------------
      (cons (or (get symbol 'custom-prefix)
                (concat (symbol-name symbol) "-"))
            prefixes))

    ;;----------------------------------------------------------------
    ;; Guess
    ;;----------------------------------------------------------------

    (define-custom custom-guess-name-alist
      '(("-p\\'" boolean)
        ("-flag\\'" boolean)
        ("-hook\\'" hook)
        ("-face\\'" face)
        ("-file\\'" file)
        ("-function\\'" function)
        ("-functions\\'" (repeat function))
        ("-list\\'" (repeat sexp))
        ("-alist\\'" (alist :key-type sexp :value-type sexp)))
      "Alist of (MATCH TYPE).

MATCH should be a regexp matching the name of a symbol, and TYPE should
be a widget suitable for editing the value of that symbol.  The TYPE
of the first entry where MATCH matches the name of the symbol will be
used.

This is used for guessing the type of variables not declared with
customize."
      :type '(repeat (group (regexp :tag "Match") (sexp :tag "Type")))
      :group 'custom-buffer)

    (define-custom custom-guess-doc-alist
      '(("\\`\\*?Non-nil " boolean))
      "Alist of (MATCH TYPE).

MATCH should be a regexp matching a documentation string, and TYPE
should be a widget suitable for editing the value of a variable with
that documentation string.  The TYPE of the first entry where MATCH
matches the name of the symbol will be used.

This is used for guessing the type of variables not declared with
customize."
      :type '(repeat (group (regexp :tag "Match") (sexp :tag "Type")))
      :group 'custom-buffer)

    (define (custom-guess-type symbol)
      ;; GNU Emacs's `custom-guess-type`: "Guess a widget suitable for
      ;; editing the value of SYMBOL. This is done by matching SYMBOL
      ;; with `custom-guess-name-alist' and if that fails, the doc
      ;; string with `custom-guess-doc-alist'."
      ;;--------------------------------------------------------------
      (let ((name (symbol-name symbol))
            (found #f))
        (let loop ((names (custom-guess-name-alist)))
          (when (pair? names)
            (let ((current (car names)))
              (when (string-match-p (nth 0 current) name)
                (set! found (nth 1 current)))
              (unless found (loop (cdr names))))))
        (unless found
          (let ((doc (documentation-property symbol 'variable-documentation #t)))
            (when doc
              (let loop ((docs (custom-guess-doc-alist)))
                (when (pair? docs)
                  (let ((current (car docs)))
                    (when (string-match-p (nth 0 current) doc)
                      (set! found (nth 1 current)))
                    (unless found (loop (cdr docs)))))))))
        found))

    ;;----------------------------------------------------------------
    ;; Sorting
    ;;----------------------------------------------------------------

    (define-custom custom-browse-sort-alphabetically #f
      "If non-nil, sort customization group alphabetically in `custom-browse'."
      :type 'boolean :group 'custom-browse)

    (define-custom custom-browse-order-groups #f
      "If non-nil, order group members within each customization group.
If `first', order groups before non-groups.
If `last', order groups after non-groups."
      :type '(choice (const first) (const last) (const :tag "none" #f))
      :group 'custom-browse)

    (define-custom custom-browse-only-groups #f
      "If non-nil, show group members only within each customization group."
      :type 'boolean :group 'custom-browse)

    (define-custom custom-buffer-sort-alphabetically #t
      "Whether to sort customization groups alphabetically in Custom buffer."
      :type 'boolean :group 'custom-buffer :version "24.1")

    (define-custom custom-buffer-order-groups 'last
      "If non-nil, order group members within each customization group.
If `first', order groups before non-groups.
If `last', order groups after non-groups."
      :type '(choice (const first) (const last) (const :tag "none" #f))
      :group 'custom-buffer)

    (define-custom custom-menu-sort-alphabetically #f
      "If non-nil, sort each customization group alphabetically in menus."
      :type 'boolean :group 'custom-menu)

    (define-custom custom-menu-order-groups 'first
      "If non-nil, order group members within each customization group.
If `first', order groups before non-groups.
If `last', order groups after non-groups."
      :type '(choice (const first) (const last) (const :tag "none" #f))
      :group 'custom-menu)

    (define (custom-sort-items items sort-alphabetically order-groups)
      ;; GNU Emacs's `custom-sort-items': "Return a sorted copy of ITEMS.
      ;; ITEMS should be a list of `custom-group' properties."
      ;;--------------------------------------------------------------
      (sort (copy-sequence items)
            (lambda (a b)
              (let ((typea (nth 1 a)) (typeb (nth 1 b))
                    (namea (symbol-name (nth 0 a)))
                    (nameb (symbol-name (nth 0 b))))
                (cond ((not order-groups)
                       (if sort-alphabetically
                           (string-lessp namea nameb)
                           #f))
                      ((eq? typea 'custom-group)
                       (if (eq? typeb 'custom-group)
                           (if sort-alphabetically
                               (string-lessp namea nameb)
                               #f)
                           (eq? order-groups 'first)))
                      ((eq? typeb 'custom-group)
                       (eq? order-groups 'last))
                      (else
                       (if sort-alphabetically
                           (string-lessp namea nameb)
                           #f)))))))


    ;;----------------------------------------------------------------
    ;; Custom Mode Commands (`cus-edit.el:735'-`:977')
    ;;----------------------------------------------------------------

    (define custom-commands
      ;; GNU Emacs's `custom-commands'. VISIBLE is a form in Emacs and a
      ;; thunk here; ENABLE is data either way. See `%custom-form-value'.
      (list (list " Apply " 'Custom-set #t
                  "Apply settings (for the current session only)."
                  "index" "Apply" '(modified))
            (list " Apply and Save " 'Custom-save
                  (lambda () (custom--saving-possible-p))
                  "Apply settings and save for future sessions."
                  "save" "Save" '(modified set changed rogue))
            (list " Undo Edits " 'Custom-reset-current #t
                  "Restore customization buffer to reflect existing settings."
                  "refresh" "Undo" '(modified))
            (list " Reset Customizations " 'Custom-reset-saved #t
                  "Undo any settings applied only for the current session."
                  "undo" "Reset" '(modified set changed rogue))
            (list " Erase Customizations " 'Custom-reset-standard
                  (lambda () (custom--saving-possible-p))
                  "Un-customize settings in this and future sessions."
                  "delete" "Uncustomize"
                  '(modified set changed rogue saved))
            (list " Toggle hiding all values " 'custom-toggle-hide-all-widgets #t
                  "Toggle hiding all values." "hide" "Hide" #t)
            (list " Help for Customize " 'Custom-help #t
                  "Get help for using Customize." "help" "Help" #t)
            (list " Exit " 'Custom-buffer-done #t
                  "Exit Customize." "exit" "Exit" #t)))

    (define (custom--saving-possible-p)
      ;; Emacs's `(or custom-file user-init-file)': can this session save
      ;; customizations at all? Both are variables Emacs tests with
      ;; `!NILP`, so the empty list is false here too.
      ;;--------------------------------------------------------------
      (or (and (custom-file) (not (null? (custom-file))))
          (and (*user-init-file*) (not (null? (*user-init-file*))))))

    (define (%custom-form-value value)
      ;; Emacs evaluates the `:visible' forms of `custom-commands' with
      ;; `eval'. A Scheme library cannot read an expression that was
      ;; quoted as data, so a form is carried as a thunk and called -
      ;; the tree's convention for data-driving menu machinery (the
      ;; same shape `menu-item-eval-property' uses).
      ;;--------------------------------------------------------------
      (if (procedure? value) (value) value))

    (define (custom-command-buttons)
      ;; GNU Emacs's `custom-command-buttons', a `defvar-local'.
      ;;--------------------------------------------------------------
      (buffer-local-value (current-buffer) 'custom-command-buttons))

    (define (set!custom-command-buttons value)
      (set-buffer-local-value! (current-buffer) 'custom-command-buttons value))

    (define-command (Custom-help)
      "Read the node on Easy Customization in the Emacs manual."
      (interactive '())
      ;; GNU Emacs's body is `(info "(emacs)Easy Customization")'.
      ;; **Info is not ported**, so the button cannot open the manual;
      ;; the message names the node instead of failing silently.
      (message "Info is not ported; read the Emacs manual node `Easy Customization'"))

    (define custom-reset-menu #f)
    ;; ^ GNU Emacs's `custom-reset-menu', kept for backward
    ;; compatibility; `custom-reset-extended-menu' is what is used.

    (define custom-reset-extended-menu
      ;; GNU Emacs's `custom-reset-extended-menu' (`cus-edit.el:798').
      ;; **The `:enable' slots are call forms, evaluated by the menu
      ;; machinery when the menu is built** - Emacs's backquote puts a
      ;; `(seq-some (lambda ...) custom-options)' expression there. The
      ;; first port used a thunk procedure, which `menu-item-eval-property'
      ;; evals to itself (a procedure is truthy), so these items were
      ;; enabled for ever and the thunk never ran. `custom-options' is
      ;; the accessor here, so the form calls it.
      ;;--------------------------------------------------------------
      (let ((map (make-sparse-keymap)))
        (define-key-after map (vector 'Custom-reset-current)
          `(menu-item "Undo Edits in Customization Buffer"
                      Custom-reset-current
                      :enable (seq-some (lambda (option)
                                          (eq? (widget-get option ':custom-state)
                                               'modified))
                                        (custom-options))))
        (define-key-after map (vector 'Custom-reset-saved)
          ;; FIXME: This should be "Revert This Session's Customizations"
          ;; but the apostrophe causes problems:
          ;; <https://lists.gnu.org/archive/html/emacs-devel/2026-09/msg00467.html>
          `(menu-item "Revert Customizations of This Session"
                      Custom-reset-saved
                      :enable (seq-some (lambda (option)
                                          (memq (widget-get option ':custom-state)
                                                '(modified set changed rogue)))
                                        (custom-options))))
        (when (custom--saving-possible-p)
          (define-key-after map (vector 'Custom-reset-standard)
            `(menu-item "Erase Customizations" Custom-reset-standard
                        :enable (seq-some
                                 (lambda (option)
                                   (memq (widget-get option ':custom-state)
                                         '(modified set changed rogue saved)))
                                 (custom-options)))))
        map))

    (define (custom-options)
      ;; GNU Emacs's `custom-options' (`cus-edit.el:827'): "Customization
      ;; widgets in the current buffer." Emacs `defvar's it and
      ;; `Custom-mode' calls `(make-local-variable 'custom-options)`, so
      ;; only that buffer's options are ever read; the slot is the
      ;; buffer's here, not a process variable (which made two Custom
      ;; buffers share one list).
      ;;--------------------------------------------------------------
      (buffer-local-value (current-buffer) 'custom-options '()))

    (define (set!custom-options value)
      (set-buffer-local-value! (current-buffer) 'custom-options value))

    (define (custom-command-apply fun query . rest)
      ;; GNU Emacs's `custom-command-apply': "Call function FUN on all
      ;; widgets in `custom-options'. ..."
      ;;--------------------------------------------------------------
      (let ((strong-query (and (pair? rest) (car rest))))
        (if (or (and (= 1 (length (custom-options)))
                     (memq (widget-type (car (custom-options)))
                           '(custom-variable custom-face)))
                ((if strong-query yes-or-no-p y-or-n-p) query))
            (begin (for-each fun (custom-options)) #t)
            (begin (message "Aborted") #f))))

    (define-command (Custom-set . ignore)
      "Set the current value of all edited settings in the buffer."
      (interactive '())
      (custom-command-apply
       (lambda (child)
         (when (eq? (widget-get child ':custom-state) 'modified)
           (widget-apply child ':custom-set)))
       "Set all values according to this buffer? "))

    (define-command (Custom-save . ignore)
      "Set all edited settings, then save all settings that have been set.
If a setting was edited and set before, this saves it.  If a
setting was merely edited before, this sets it then saves it."
      (interactive '())
      (let ((edited-widgets '()))
        (when (custom-command-apply
               (lambda (child)
                 (when (memq (widget-get child ':custom-state)
                             '(modified set changed rogue))
                   (set! edited-widgets (cons child edited-widgets))
                   (widget-apply child ':custom-mark-to-save)))
               "Save all settings in this buffer? " #t)
          ;; Save changes to buffer.
          (custom-save-all)
          ;; Redraw and recalculate the state when necessary.
          (for-each
           (lambda (widget)
             (widget-apply widget ':custom-state-set-and-redraw))
           edited-widgets))))

    (define-command (Custom-goto-first-choice)
      "Move point to the first choice button in a menu.
If no such button can be found, move to the first menu item."
      (interactive '())
      ;; Emacs's `(catch 'done ...)': the first button whose :action is
      ;; `custom-toggle-hide-variable' wins, and one whose value is
      ;; non-nil is stepped past with `widget-forward'.
      (call/cc
       (lambda (done)
         (for-each
          (lambda (ov)
            (let ((button (overlay-get ov 'button)))
              (when (eq? (plist-get (cdr button) ':action)
                         'custom-toggle-hide-variable)
                (goto-char (overlay-start ov))
                (when (plist-get (cdr button) ':value)
                  (widget-forward 1))
                (done #t))))
          (sort (overlays-in (point-min) (point-max))
                (lambda (a b) (< (overlay-start a) (overlay-start b)))))
         #f)))

    (define (custom-reset widget . rest)
      "Select item from reset menu."
      (let ((event (and (pair? rest) (car rest))))
        (let* ((*completion-ignore-case* #t)
               (answer (widget-choose "Reset settings"
                                      (or custom-reset-menu
                                          custom-reset-extended-menu)
                                      event)))
          (when answer
            (call-interactively answer)))))

    (define-command (Custom-reset-current . ignore)
      "Reset all edited settings in the buffer to show their current values."
      (interactive '())
      (custom-command-apply
       (lambda (widget)
         (if (memq (widget-get widget ':custom-state) '(modified changed))
             (widget-apply widget ':custom-reset-current)))
       "Reset all settings' buffer text to show current values? "))

    (define-command (Custom-reset-saved . ignore)
      "Reset all edited or set settings in the buffer to their saved value.
This also shows the saved values in the buffer."
      (interactive '())
      (custom-command-apply
       (lambda (widget)
         (if (memq (widget-get widget ':custom-state)
                   '(modified set changed rogue))
             (widget-apply widget ':custom-reset-saved)))
       "Reset all settings (current values and buffer text) to saved values? "))

    ;; The next two variables are bound to '(t) by
    ;; `Custom-reset-standard' and `custom-group-reset-standard'; see
    ;; Emacs's comment above them.
    (define *custom-reset-standard-variables-list* (make-parameter #f))
    (define *custom-reset-standard-faces-list* (make-parameter #f))

    (define (custom-reset-standard-save-and-update)
      "Save settings and redraw after erasing customizations."
      (when (or (and (*custom-reset-standard-variables-list*)
                     (not (equal? (*custom-reset-standard-variables-list*) '(t))))
                (and (*custom-reset-standard-faces-list*)
                     (not (equal? (*custom-reset-standard-faces-list*) '(t)))))
        ;; Save settings to file.
        (custom-save-all)
        ;; Set state of and redraw variables.
        (for-each
         (lambda (widget)
           (unless (eq? widget #t)
             (widget-put widget ':custom-state 'unknown)
             (custom-redraw widget)))
         (or (*custom-reset-standard-variables-list*) '()))
        ;; Set state of and redraw faces.
        (for-each
         (lambda (widget)
           (unless (eq? widget #t)
             (let* ((symbol (widget-value widget))
                    (child (car (widget-get widget ':children)))
                    (comment-widget (widget-get widget ':comment-widget)))
               (put symbol 'face-comment #f)
               (widget-value-set
                child
                (custom-pre-filter-face-spec
                 (list (list #t (custom-face-attributes-get symbol #f)))))
               ;; This call manages the comment visibility
               (widget-value-set comment-widget "")
               (custom-face-state-set widget)
               (custom-redraw-magic widget))))
         (or (*custom-reset-standard-faces-list*) '()))))

    (define-command (Custom-reset-standard . ignore)
      "Erase all customizations (either current or saved) in current buffer.
The immediate result is to restore them to their standard values.
This operation eliminates any saved values for the group members,
making them as if they had never been customized at all."
      (interactive '())
      ;; Bind these temporarily.
      (parameterize ((*custom-reset-standard-variables-list* '(t))
                     (*custom-reset-standard-faces-list* '(t)))
        (if (custom-command-apply
             (lambda (widget)
               (and (or (not (widget-get widget ':custom-standard-value))
                        (widget-apply widget ':custom-standard-value))
                    (memq (widget-get widget ':custom-state)
                          '(modified set changed saved rogue))
                    (widget-apply widget ':custom-mark-to-reset-standard)))
             "The settings will revert to their default values, in this
and future sessions.  Really erase customizations? " #t)
            (custom-reset-standard-save-and-update))))


    ;;----------------------------------------------------------------
    ;; Buffer (`cus-edit.el:1726'-`:1988')
    ;;----------------------------------------------------------------

    (define-custom custom-buffer-style 'links
      "Control the presentation style for customization buffers.
The value should be a symbol, one of:
`brackets': groups nest within each other with big horizontal brackets.
`links': groups have links to subgroups.
`tree': display groups as trees."
      :type '(radio (const brackets)
                    (const links)
                    (const tree))
      :group 'custom-buffer)

    (define-custom custom-buffer-done-kill #f
      "Non-nil means exiting a Custom buffer should kill it."
      :type 'boolean
      :version "22.1"
      :group 'custom-buffer)

    (define-custom custom-buffer-indent 3
      "Number of spaces to indent nested groups."
      :type 'integer
      :group 'custom-buffer)

    (define (custom-get-fresh-buffer name)
      "Get a fresh new buffer with name NAME.
If the buffer already exist, clean it up to be like new.
Beware: it's not quite like new.  Good enough for custom, but maybe
not for everybody."
      ;; To be more complete, we should also kill all permanent-local
      ;; variables, but it's not needed for custom.
      (let ((buf (get-buffer name)))
        (when (and buf (buffer-local-value buf 'buffer-file-name))
          ;; This will check if the file is not saved.
          (kill-buffer buf)
          (set! buf #f))
        (if (not buf)
            (get-buffer-create name)
            (with-current-buffer buf
              (kill-all-local-variables)
              (run-hooks *kill-buffer-hook*)
              ;; Delete overlays before erasing the buffer so the
              ;; overlay hooks don't get run spuriously when we erase
              ;; the buffer.
              (let ((ols (overlay-lists)))
                (for-each delete-overlay (append (car ols) (cdr ols))))
              (erase-buffer)
              buf))))

    (define-command (custom-buffer-create options . rest)
      "Create a buffer containing OPTIONS.
Optional NAME is the name of the buffer.
OPTIONS should be an alist of the form ((SYMBOL WIDGET)...), where
SYMBOL is a customization option, and WIDGET is a widget for editing
that option.
DESCRIPTION is unused."
      (interactive (list (custom-variable-prompt)))
      (let ((name (and (pair? rest) (car rest))))
        (pop-to-buffer-same-window
         (custom-get-fresh-buffer (or name "*Customization*")))
        (custom-buffer-create-internal options)
        ;; Notify the command buttons, to correctly enable/disable them.
        (for-each (lambda (btn) (widget-apply btn ':notify))
                  (or (custom-command-buttons) '()))))

    (define-command (custom-buffer-create-other-window options . rest)
      "Create a buffer containing OPTIONS, and display it in another window.
The result includes selecting that window.
Optional NAME is the name of the buffer.
OPTIONS should be an alist of the form ((SYMBOL WIDGET)...), where
SYMBOL is a customization option, and WIDGET is a widget for editing
that option.
DESCRIPTION is unused."
      (interactive (list (custom-variable-prompt)))
      (let ((name (or (and (pair? rest) (car rest)) "*Customization*")))
        (switch-to-buffer-other-window (custom-get-fresh-buffer name))
        (custom-buffer-create-internal options)))

    (define-custom custom-reset-button-menu #t
      "If non-nil, only show a single reset button in customize buffers.
This button will have a menu with all three reset operations."
      :type 'boolean
      :group 'custom-buffer
      :version "24.3")

    (define-custom custom-buffer-verbose-help #t
      "If non-nil, include explanatory text in the customization buffer."
      :type 'boolean
      :group 'custom-buffer)

    (define-command (Custom-buffer-done . ignore)
      "Exit current Custom buffer according to `custom-buffer-done-kill'."
      (interactive '())
      (quit-window (custom-buffer-done-kill)))

    (define custom-button #f)
    ;; ^ GNU Emacs's `custom-button`: "Face used for buttons in
    ;; customization buffers." A defvar, set by `custom-raised-buttons'
    ;; below.

    (define custom-button-mouse #f)
    ;; ^ GNU Emacs's `custom-button-mouse`: "Mouse face used for buttons
    ;; in customization buffers."

    (define custom-button-pressed #f)
    ;; ^ GNU Emacs's `custom-button-pressed`: "Face used for pressed
    ;; buttons in customization buffers."

    (define-custom custom-search-field #t
      "If non-nil, show a search field in Custom buffers."
      :type 'boolean
      :version "24.1"
      :group 'custom-buffer)

    (define-custom custom-raised-buttons
      ;; GNU Emacs's default: "If non-nil, indicate active buttons in a
      ;; raised-button style. Otherwise use brackets." The expression is
      ;; Emacs's - `(not (equal (face-valid-attribute-values :box)
      ;; '(("unspecified" . unspecified))))` - and it asks whether the
      ;; display has a box to raise a button with.
      (not (equal? (face-valid-attribute-values ':box)
                   (list (cons "unspecified" 'unspecified))))
      "If non-nil, indicate active buttons in a raised-button style.
Otherwise use brackets."
      :type 'boolean
      :version "21.1"
      :group 'custom-buffer
      :set (lambda (variable value)
             (custom-set-default variable value)
             (set! custom-button
                   (if value 'custom-button 'custom-button-unraised))
             (set! custom-button-mouse
                   (if value 'custom-button-mouse 'highlight))
             (set! custom-button-pressed
                   (if value
                       'custom-button-pressed
                       'custom-button-pressed-unraised))))

    (define custom--invocation-options #f)

    (define (custom-buffer-create-internal options . rest)
      (Custom-mode)
      (set! custom--invocation-options options)
      (let ((init-file (or (custom-file) (custom--saving-possible-p))))
        ;; Insert verbose help at the top of the custom buffer.
        (when (custom-buffer-verbose-help)
          (unless init-file
            (widget-insert
             (format-message
              "Custom settings cannot be saved; maybe you started Emacs with `-q'.\n")))
          (widget-insert "For help using this buffer, see ")
          (widget-create 'custom-manual
                         ':tag "Easy Customization"
                         "(emacs)Easy Customization")
          (widget-insert " in the ")
          (widget-create 'custom-manual
                         ':tag "Emacs manual"
                         ':help-echo "Read the Emacs manual."
                         "(emacs)Top")
          (widget-insert "."))
        (widget-insert "\n")

        ;; Insert the search field.
        (when (custom-search-field)
          (widget-insert "\n")
          (let* ((echo "Search for custom items.
You can enter one or more words separated by spaces,
or a regular expression.")
                 (search-widget
                  (widget-create
                   'editable-field
                   ':size 40 ':help-echo echo
                   ':action (lambda (widget . ignore)
                              (let ((value (widget-value widget)))
                                (if (string=? value "")
                                    (message "Empty search field")
                                    (customize-apropos (split-string value))))))))
            (widget-insert " ")
            (widget-create-child-and-convert
             search-widget 'push-button
             ':tag " Search "
             ':help-echo echo ':action
             (lambda (widget . ignore)
               (widget-apply (widget-get widget ':parent) ':action)))
            (widget-insert "\n")))

        ;; The custom command buttons are also in the toolbar, so for a
        ;; time they were not inserted in the buffer if the toolbar was
        ;; in use. But it can be a little confusing for the buffer layout
        ;; to change according to whether or nor the toolbar is on, not
        ;; to mention that a custom buffer can in theory be created in a
        ;; frame with a toolbar, then later viewed in one without.
        ;; So now the buttons are always inserted in the buffer.
        ;; (Bug#1326)
        (if (custom-buffer-verbose-help)
            (widget-insert "
Operate on all settings in this buffer:\n"))
        (let ((button (lambda (tag action visible help icon label active)
                        (widget-insert " ")
                        (if (%custom-form-value visible)
                            (set!custom-command-buttons
                             (cons (widget-create
                                    'push-button ':tag tag
                                    ':help-echo help ':action action
                                    ':notify
                                    (lambda (widget)
                                      (when (pair? active)
                                        (if (seq-some
                                             (lambda (widget)
                                               (memq
                                                (widget-get widget ':custom-state)
                                                active))
                                             (custom-options))
                                            (widget-apply widget ':activate)
                                            (widget-apply widget ':deactivate)))))
                                   (or (custom-command-buttons) '()))))))
              (commands custom-commands))
            (define (pop-command!)
              (let ((command (car commands)))
                (set! commands (cdr commands))
                command))
          (if (custom-reset-button-menu)
              (begin
                (widget-create 'push-button
                               ':tag " Revert... "
                               ':help-echo "Show a menu with reset operations."
                               ':mouse-down-action 'ignore
                               ':action 'custom-reset)
                (apply button (pop-command!))   ; Apply
                (apply button (pop-command!)))  ; Apply and Save
              (begin
                (apply button (pop-command!))   ; Apply
                (apply button (pop-command!))   ; Apply and Save
                (widget-insert "\n")
                (apply button (pop-command!))   ; Undo
                (apply button (pop-command!))   ; Reset
                (apply button (pop-command!))   ; Erase
                (widget-insert "  ")
                (pop-command!)                  ; Help (omitted)
                (apply button (pop-command!))))) ; Exit
        (widget-insert "\n\n"))

        ;; Now populate the custom buffer.
        (message "Creating customization items...")
        (buffer-disable-undo)
        (set!custom-options
              (if (= (length options) 1)
                  (mapcar (lambda (entry)
                            (widget-create (nth 1 entry)
                                           ':documentation-shown #t
                                           ':custom-state 'unknown
                                           ':tag (custom-unlispify-tag-name
                                                 (nth 0 entry))
                                           ':value (nth 0 entry)))
                          options)
                  (let ((count 0)
                        (length (length options)))
                    (mapcar (lambda (entry)
                              ;; Emacs's `prog2': the progress message is
                              ;; printed, the widget created, the rest
                              ;; done - and the **widget** is the
                              ;; answer. The port used `prog1', so
                              ;; `custom-options' held the message
                              ;; strings and `custom-magic-reset' below
                              ;; never saw a widget in a multi-item
                              ;; buffer (measured: an eight-string
                              ;; `custom-options' for `customize-rogue').
                              (let ((widget
                                     (begin
                                       (message "Creating customization items ...%2d%%"
                                                (floor (/ (* 100.0 count) length)))
                                       (widget-create (nth 1 entry)
                                                      ':tag (custom-unlispify-tag-name
                                                            (nth 0 entry))
                                                      ':value (nth 0 entry)))))
                                (set! count (+ count 1))
                                (unless (eq? (preceding-char) #\newline)
                                  (widget-insert "\n"))
                                (widget-insert "\n")
                                widget))
                            options))))
        (unless (eq? (preceding-char) #\newline)
          (widget-insert "\n"))
        (message "Creating customization items ...done")
        (unless (eq? (custom-buffer-style) 'tree)
          (for-each (lambda (option) (custom-magic-reset option))
                    (custom-options)))
        (message "Creating customization setup...")
        (widget-setup)
        (buffer-enable-undo)
        (goto-char (point-min))
        (message "Creating customization setup...done"))

    ;;----------------------------------------------------------------
    ;; The Tree Browser (`cus-edit.el:1989'-`:2087')
    ;;----------------------------------------------------------------

    (define-command (customize-browse . rest)
      "Create a tree browser for the customize hierarchy."
      (interactive '())
      (let ((group (or (and (pair? rest) (car rest)) 'emacs)))
        (let ((name "*Customize Browser*"))
          (pop-to-buffer-same-window (custom-get-fresh-buffer name)))
        (Custom-mode)
        (widget-insert (format "\
%s buttons; type RET or click mouse-1
on a button to invoke its action.
Invoke [+] to expand a group, and [-] to collapse an expanded group.\n"
                               (if (custom-raised-buttons)
                                   "Raised text indicates"
                                   "Square brackets indicate")))
        (if (custom-browse-only-groups)
            (widget-insert "\
Invoke the [Group] button below to edit that item in another window.\n\n")
            (begin
              (widget-insert "Invoke the ")
              (widget-create 'item
                             ':format "%t"
                             ':tag "[Group]"
                             ':tag-glyph "folder")
              (widget-insert ", ")
              (widget-create 'item
                             ':format "%t"
                             ':tag "[Face]"
                             ':tag-glyph "face")
              (widget-insert ", and ")
              (widget-create 'item
                             ':format "%t"
                             ':tag "[Option]"
                             ':tag-glyph "option")
              (widget-insert " buttons below to edit that
item in another window.\n\n")))
        (parameterize ((custom-buffer-style 'tree))
          (widget-create 'custom-group
                         ':custom-last #t
                         ':custom-state 'unknown
                         ':tag (custom-unlispify-tag-name group)
                         ':value group))
        (widget-setup)
        (goto-char (point-min))))

    (define-widget 'custom-browse-visibility 'item
      "Control visibility of items in the customize tree browser."
      ':format "%[[%t]%]"
      ':action 'custom-browse-visibility-action)

    (define (custom-browse-visibility-action widget . ignore)
      (parameterize ((custom-buffer-style 'tree))
        (custom-toggle-parent widget)))

    (define-widget 'custom-browse-group-tag 'custom-group-link
      "Show parent in other window when activated."
      ':tag "Group"
      ':tag-glyph "folder"
      ':action 'custom-browse-group-tag-action)

    (define (custom-browse-group-tag-action widget . ignore)
      (let ((parent (widget-get widget ':parent)))
        (customize-group-other-window (widget-value parent))))

    (define-widget 'custom-browse-variable-tag 'custom-group-link
      "Show parent in other window when activated."
      ':tag "Option"
      ':tag-glyph "option"
      ':action 'custom-browse-variable-tag-action)

    (define (custom-browse-variable-tag-action widget . ignore)
      (let ((parent (widget-get widget ':parent)))
        (customize-variable-other-window (widget-value parent))))

    (define-widget 'custom-browse-face-tag 'custom-group-link
      "Show parent in other window when activated."
      ':tag "Face"
      ':tag-glyph "face"
      ':action 'custom-browse-face-tag-action)

    (define (custom-browse-face-tag-action widget . ignore)
      (let ((parent (widget-get widget ':parent)))
        (customize-face-other-window (widget-value parent))))

    (define custom-browse-alist '(("   " "space")
                                  (" | " "vertical")
                                  ("-\\ " "top")
                                  (" |-" "middle")
                                  (" `-" "bottom")))

    (make-obsolete 'custom-browse-insert-prefix 'insert "27.1")

    (define (custom-browse-insert-prefix prefix)
      "Insert PREFIX."
      (insert prefix))

    ;;----------------------------------------------------------------
    ;; Modification of Basic Widgets (`cus-edit.el:2088'-`:2119')
    ;;----------------------------------------------------------------

    ;; We add extra properties to the basic widgets needed here. This is
    ;; fine, as long as we are careful to stay within our own namespace.
    ;;
    ;; We want simple widgets to be displayed by default, but complex
    ;; widgets to be hidden.

    ;; This widget type is obsolete as of Emacs 24.1.
    (widget-put (get 'item 'widget-type) ':custom-show #t)
    (widget-put (get 'editable-field 'widget-type)
                ':custom-show (lambda (widget value)
                                (let ((printed (pp-to-string value)))
                                  (cond ((string-search "\n" printed) #f)
                                        ((> (%length printed) 40) #f)
                                        (else #t)))))
    (widget-put (get 'menu-choice 'widget-type) ':custom-show #t)

    ;;----------------------------------------------------------------
    ;; The `custom-manual' Widget (`cus-edit.el:2108'-`:2119')
    ;;----------------------------------------------------------------

    (define-widget 'custom-manual 'info-link
      "Link to the manual entry for this customization option."
      ':help-echo "Read the manual entry for this option."
      ':keymap custom-mode-link-map
      ':follow-link 'mouse-face
      ':button-face 'custom-link
      ':mouse-face 'highlight
      ':pressed-face 'highlight
      ':tag "Manual")

    ;;----------------------------------------------------------------
    ;; The `custom-magic' Widget (`cus-edit.el:2120'-`:2363')
    ;;----------------------------------------------------------------

    (defgroup custom-magic-faces ()
      "Faces used by the magic button."
      :group 'custom-faces
      :group 'custom-buffer)

    (defface 'custom-invalid '((((class color))
                                :foreground "yellow1" :background "red1")
                               (#t :weight bold :slant italic :underline #t))
      "Face used when the customize item is invalid."
      ':group 'custom-magic-faces)

    (defface 'custom-rogue '((((class color))
                              :foreground "pink" :background "black")
                             (#t :underline #t))
      "Face used when the customize item is not defined for customization."
      ':group 'custom-magic-faces)

    (defface 'custom-modified '((((min-colors 88) (class color))
                                 :foreground "white" :background "blue1")
                                (((class color))
                                 :foreground "white" :background "blue")
                                (#t :slant italic))
      "Face used when the customize item has been modified."
      ':group 'custom-magic-faces)

    (defface 'custom-set '((((min-colors 88) (class color))
                            :foreground "blue1" :background "white")
                           (((class color))
                            :foreground "blue" :background "white")
                           (#t :slant italic))
      "Face used when the customize item has been set."
      ':group 'custom-magic-faces)

    (defface 'custom-changed '((((min-colors 88) (class color))
                                :foreground "white" :background "blue1")
                               (((class color))
                                :foreground "white" :background "blue")
                               (#t :slant italic))
      "Face used when the customize item has been changed."
      ':group 'custom-magic-faces)

    (defface 'custom-themed '((((min-colors 88) (class color))
                               :foreground "white" :background "blue1")
                              (((class color))
                               :foreground "white" :background "blue")
                              (#t :slant italic))
      "Face used when the customize item has been set by a theme."
      ':group 'custom-magic-faces)

    (defface 'custom-saved '((#t :underline #t))
      "Face used when the customize item has been saved."
      ':group 'custom-magic-faces)

    (define custom-magic-alist
      ;; GNU Emacs's `custom-magic-alist' and its long docstring; the
      ;; text is a comment here, as a define has no docstring slot.
      ;;
      ;;   "Alist of customize option states. ... The list should be
      ;;    sorted most significant first." (See `cus-edit.el:2174'.)
      '((#f "#" underline "\
UNINITIALIZED, you should not see this.")
        (unknown "?" italic "\
UNKNOWN, you should not see this.")
        (hidden "-" default "\
HIDDEN, invoke \"Show\" in the previous line to show." "\
group now hidden, invoke \"Show\", above, to show contents.")
        (invalid "x" custom-invalid "\
INVALID, the displayed value cannot be set.")
        (modified "*" custom-modified "\
EDITED, shown value does not take effect until you set or save it." "\
something in this group has been edited but not set.")
        (set "+" custom-set "\
SET for current session only." "\
something in this group has been set but not saved.")
        (changed ":" custom-changed "\
CHANGED outside Customize." "\
something in this group has been changed outside customize.")
        (saved "!" custom-saved "\
SAVED and set." "\
something in this group has been set and saved.")
        (themed "o" custom-themed "\
THEMED." "\
visible group members are set by enabled themes.")
        (rogue "@" custom-rogue "\
NO CUSTOMIZATION DATA; not intended to be customized." "\
something in this group is not prepared for customization.")
        (standard " " #f "\
STANDARD." "\
visible group members are all at standard values.")))

    (define-custom custom-magic-show 'long
      "If non-nil, show textual description of the state.
If `long', show a full-line description, not just one word."
      :type '(choice (const :tag "no" #f)
                     (const long)
                     (other :tag "short" short))
      :group 'custom-buffer)

    (define-custom custom-magic-show-hidden '(option face)
      "Control whether the State button is shown for hidden items.
The value should be a list with the custom categories where the State
button should be visible.  Possible categories are `group', `option',
and `face'."
      :type '(set (const group) (const option) (const face))
      :group 'custom-buffer)

    (define-custom custom-magic-show-button #f
      "Show a \"magic\" button indicating the state of each customization option."
      :type 'boolean
      :group 'custom-buffer)

    (define-widget 'custom-magic 'default
      "Show and manipulate state for a customization option."
      ':format "%v"
      ':action 'widget-parent-action
      ':notify 'ignore
      ':value-get 'ignore
      ':value-create 'custom-magic-value-create
      ':value-delete 'widget-children-value-delete)

    (define (widget-magic-mouse-down-action widget . rest)
      ;; Non-nil unless hidden.
      (not (eq? (widget-get (widget-get (widget-get widget ':parent) ':parent)
                            ':custom-state)
                'hidden)))

    (define (custom-magic-value-create widget)
      "Create compact status report for WIDGET."
      (let* ((parent (widget-get widget ':parent))
             (state (widget-get parent ':custom-state))
             (hidden (eq? state 'hidden))
             (entry (assq state custom-magic-alist))
             (magic (nth 1 entry))
             (face (nth 2 entry))
             (category (widget-get parent ':custom-category))
             (text (or (and (eq? category 'group)
                            (nth 4 entry))
                       (nth 3 entry)))
             (form (widget-get parent ':custom-form))
             (children '()))
        (unless (eq? state 'hidden)
          (let loop ()
            (when (string-match "\\`\\(.*\\)%c\\(.*\\)\\'" text)
              (set! text (concat (match-string 1 text)
                                 (symbol-name category)
                                 (match-string 2 text)))
              (loop)))
          (when (and (custom-magic-show)
                     (or (not hidden)
                         (memq category (custom-magic-show-hidden))))
            (insert "   ")
            (when (and (eq? category 'group)
                       (not (and (eq? (custom-buffer-style) 'links)
                                 (> (widget-get parent ':custom-level) 1))))
              (insert-char #\space (* (custom-buffer-indent)
                                      (widget-get parent ':custom-level))))
            (set! children
                  (cons (widget-create-child-and-convert
                         widget 'choice-item
                         ':help-echo "Change the state of this item."
                         ':format (if hidden "%t" "%[%t%]")
                         ':button-prefix 'widget-push-button-prefix
                         ':button-suffix 'widget-push-button-suffix
                         ':mouse-down-action 'widget-magic-mouse-down-action
                         ':tag " State ")
                        children))
            (insert ": ")
            (let ((start (point)))
              (if (eq? (custom-magic-show) 'long)
                  (insert text)
                  (insert (symbol-name state)))
              (cond ((eq? form 'lisp)
                     (insert " (lisp)"))
                    ((eq? form 'mismatch)
                     (insert " (mismatch)")))
              (put-text-property start (point) 'face 'custom-state))
            (insert "\n"))
          (when (and (eq? category 'group)
                     (not (and (eq? (custom-buffer-style) 'links)
                               (> (widget-get parent ':custom-level) 1))))
            (insert-char #\space (* (custom-buffer-indent)
                                    (widget-get parent ':custom-level))))
          (when (custom-magic-show-button)
            (when (custom-magic-show)
              (let ((indent (widget-get parent ':indent)))
                (when indent
                  (insert-char #\space indent))))
            (set! children
                  (cons (widget-create-child-and-convert
                         widget 'choice-item
                         ':mouse-down-action 'widget-magic-mouse-down-action
                         ':button-face face
                         ':button-prefix ""
                         ':button-suffix ""
                         ':help-echo "Change the state."
                         ':format (if hidden "%t" "%[%t%]")
                         ':tag (if (memq form '(lisp mismatch))
                                   (concat "(" magic ")")
                                   (concat "[" magic "]")))
                        children))
            (insert " "))
          (widget-put widget ':children children))))

    (define (custom-magic-reset widget . rest)
      "Redraw the :custom-magic property of WIDGET."
      (let ((magic (widget-get widget ':custom-magic)))
        (when magic
          (with-current-buffer (or (and (pair? rest) (car rest)) (current-buffer))
            (widget-value-set magic (widget-value magic))))))


    ;;----------------------------------------------------------------
    ;; The `custom' Widget (`cus-edit.el:2364'-`:2637')
    ;;----------------------------------------------------------------

    (defface 'custom-button
      '((((type x w32 ns haiku pgtk android) (class color)
          (min-colors 88))        ; Like default mode line
         :box (:line-width 2 :style released-button)
         :background "lightgrey" :foreground "black")
        (((type x w32 ns haiku pgtk android))
         :box (:line-width 2 :style released-button)
         :background "white" :foreground "black"))
      "Face for custom buffer buttons if `custom-raised-buttons' is non-nil."
      ':version "30.1"
      ':group 'custom-faces)

    (defface 'custom-button-mouse
      '((((type x w32 ns haiku pgtk android) (class color)
          (min-colors 88))
         :box (:line-width 2 :style released-button)
         :background "grey90" :foreground "black")
        (((type x w32 ns haiku pgtk android))
         :box (:line-width 2 :style released-button)
         ;; Either light gray or a stipple pattern.
         :background "gray20" :foreground "black")
        (#t
         ;; This is for text terminals that support mouse, like GPM mouse
         ;; or the MS-DOS terminal: inverse-video makes the button stand
         ;; out on mouse-over.
         :inverse-video #t))
      "Mouse face for custom buffer buttons if `custom-raised-buttons' is non-nil."
      ':version "30.1"
      ':group 'custom-faces)

    (defface 'custom-button-unraised
      '((#t :inherit underline))
      "Face for custom buffer buttons if `custom-raised-buttons' is nil."
      ':version "22.1"
      ':group 'custom-faces)

    (set! custom-button
          (if (custom-raised-buttons) 'custom-button 'custom-button-unraised))

    (set! custom-button-mouse
          (if (custom-raised-buttons) 'custom-button-mouse 'highlight))

    (defface 'custom-button-pressed
      '((((type x w32 ns haiku pgtk android) (class color grayscale))
         :box (:line-width 2 :style pressed-button)
         :background "lightgrey" :foreground "black")
        (((type x w32 ns haiku pgtk android))
         :box (:line-width 2 :style pressed-button)
         ;; Either light gray or a stipple pattern.
         :background "gray20" :foreground "black")
        (#t :inverse-video #t))
      "Face for pressed custom buttons if `custom-raised-buttons' is non-nil."
      ':version "30.1"
      ':group 'custom-faces)

    (defface 'custom-button-pressed-unraised
      '((default :inherit custom-button-unraised)
        (((class color) (background light)) :foreground "magenta4")
        (((class color) (background dark)) :foreground "violet"))
      "Face for pressed custom buttons if `custom-raised-buttons' is nil."
      ':version "22.1"
      ':group 'custom-faces)

    (set! custom-button-pressed
          (if (custom-raised-buttons)
              'custom-button-pressed
              'custom-button-pressed-unraised))

    (defface 'custom-documentation '((#t))
      "Face used for documentation strings in customization buffers."
      ':group 'custom-faces)

    (defface 'custom-state '((((class color) (background dark))
                              :foreground "lime green")
                             (((class color) (background light))
                              :foreground "dark green"))
      "Face used for State descriptions in the customize buffer."
      ':group 'custom-faces)

    (defface 'custom-link '((#t :inherit link))
      "Face for links in customization buffers."
      ':version "22.1"
      ':group 'custom-faces)

    (define-widget 'custom 'default
      "Customize a user option."
      ':format "%v"
      ':convert-widget 'custom-convert-widget
      ':notify 'custom-notify
      ':custom-prefix ""
      ':custom-level 1
      ':custom-state 'hidden
      ':documentation-property 'widget-subclass-responsibility
      ':value-create 'widget-subclass-responsibility
      ':value-delete 'widget-children-value-delete
      ':value-get 'widget-value-value-get
      ':validate 'widget-children-validate
      ':match (lambda (widget value) (symbol? value)))

    (define (custom-convert-widget widget)
      "Initialize :value and :tag from :args in WIDGET."
      (let ((args (widget-get widget ':args)))
        (when args
          (widget-put widget ':value (widget-apply widget
                                                   ':value-to-internal (car args)))
          (widget-put widget ':tag (custom-unlispify-tag-name (car args)))
          (widget-put widget ':args #f)))
      widget)

    (define (custom-notify widget . args)
      "Keep track of changes."
      (let ((state (widget-get widget ':custom-state)))
        (unless (eq? state 'modified)
          (unless (or (not state) (null? state)
                      (memq state '(unknown hidden)))
            (widget-put widget ':custom-state 'modified)
            ;; Tell our buttons and the tool bar that we changed the widget's state.
            (force-mode-line-update)
            (for-each (lambda (btn) (widget-apply btn ':notify))
                      (or (custom-command-buttons) '())))
          ;; Update the status text (usually from "STANDARD" to "EDITED
          ;; bla bla" in the buffer after the command has run. Otherwise
          ;; commands like `M-u' (that work on a region in the buffer)
          ;; will upcase the wrong part of the buffer, since more text has
          ;; been inserted before point.
          (run-with-idle-timer 0.0 #f custom-magic-reset widget (current-buffer))
          (apply widget-default-notify widget args))))

    (define (custom-redraw widget)
      "Redraw WIDGET with current settings."
      (let ((line (count-lines (point-min) (point)))
            (column (current-column))
            (pos (point))
            (from (marker-position (widget-get widget ':from)))
            (to (marker-position (widget-get widget ':to))))
        (save-excursion
          (custom-comment-preserve widget)
          (widget-value-set widget (widget-value widget))
          (custom-redraw-magic widget))
        (when (and (>= pos from) (<= pos to))
          (guard (e (else #f))
            (goto-char (point-min))
            (forward-line (if (> column 0) (- line 1) line))
            (move-to-column column)))))

    (define (custom-redraw-magic widget)
      "Redraw WIDGET state with current settings."
      (let loop ((widget widget))
        (when widget
          (let ((magic (widget-get widget ':custom-magic)))
            (cond (magic
                   (widget-value-set magic (widget-value magic))
                   (let ((group (widget-get widget ':group)))
                     (when group
                       (custom-group-state-update group))
                     (loop group)))
                  (else #f)))))
      (widget-setup)
      (force-mode-line-update)
      (for-each (lambda (btn) (widget-apply btn ':notify))
                (or (custom-command-buttons) '())))

    (define (custom-show widget value)
      "Non-nil if WIDGET should be shown with VALUE by default."
      (make-obsolete 'custom-show
                     "this widget type is no longer supported." "24.1")
      (let ((show (widget-get widget ':custom-show)))
        (if (procedure? show)
            (show widget value)
            show)))

    (define (custom-load-widget widget)
      "Load all dependencies for WIDGET."
      ;; Emacs calls `custom-load-symbol', which loads the libraries a
      ;; `custom-autoload' records. This tree has neither `custom-autoload'
      ;; nor `custom-load-symbol`; a variable is declared by a library
      ;; that has necessarily been loaded by the time it is shown. The
      ;; call is kept for the shape Emacs's callers expect.
      (widget-value widget)
      #f)

    (define (custom-unloaded-symbol-p symbol)
      "Return non-nil if the dependencies of SYMBOL have not yet been loaded."
      ;; Emacs asks `featurep` and `load-history`; there is no
      ;; `custom-autoload` here (see `custom-load-widget`), so nothing is
      ;; ever left unloaded.
      #f)

    (define (custom-unloaded-widget-p widget)
      "Return non-nil if the dependencies of WIDGET have not yet been loaded."
      (custom-unloaded-symbol-p (widget-value widget)))

    (define (custom-toggle-hide widget)
      "Toggle visibility of WIDGET."
      (custom-load-widget widget)
      (let ((state (widget-get widget ':custom-state)))
        (cond ((memq state '(invalid modified set))
               (error "There are unsaved changes"))
              ((eq? state 'hidden)
               (widget-put widget ':custom-state 'unknown))
              (else
               (widget-put widget ':documentation-shown #f)
               (widget-put widget ':custom-state 'hidden)))
        (custom-redraw widget)
        (widget-setup)))

    (define (custom-toggle-parent widget . ignore)
      "Toggle visibility of parent of WIDGET."
      (custom-toggle-hide (widget-get widget ':parent)))

    (define (custom-add-see-also widget . rest)
      "Add `See also ...' to WIDGET if there are any links.
Insert PREFIX first if non-nil."
      (let* ((prefix (and (pair? rest) (car rest)))
             (symbol (widget-get widget ':value))
             (links (or (get symbol 'custom-links) '()))
             (many (> (length links) 2))
             (buttons (or (widget-get widget ':buttons) '()))
             (indent (widget-get widget ':indent)))
        (when (pair? links)
          (when indent
            (insert-char #\space indent))
          (when prefix
            (insert prefix))
          (insert "See also ")
          (let loop ((links links))
            (when (pair? links)
              (set! buttons
                    (cons (widget-create-child-and-convert
                           widget (car links)
                           ':button-face 'custom-link
                           ':mouse-face 'highlight
                           ':pressed-face 'highlight)
                          (or buttons '())))
              (let ((rest (cdr links)))
                (cond ((not (pair? rest))
                       (insert ".\n"))
                      ((not (pair? (cdr rest)))
                       (if many
                           (insert ", and ")
                           (insert " and ")))
                      (else
                       (insert ", ")))
                (loop rest))))
          (widget-put widget ':buttons buttons))))

    (define (custom-add-parent-links widget . rest)
      "Add \"Parent groups: ...\" to WIDGET if the group has parents.
The value is non-nil if any parents were found.
If INITIAL-STRING is non-nil, use that rather than \"Parent groups:\"."
      (let ((initial-string (and (pair? rest) (car rest)))
            (name (widget-value widget))
            (type (widget-type widget))
            (buttons (or (widget-get widget ':buttons) '()))
            (start (point))
            (parents #f))
        (insert (or initial-string "Groups:"))
        ;; Emacs's `mapatoms` finds the parents by sweeping the obarray;
        ;; this tree keeps the declared groups in `custom-group-names`.
        (for-each
         (lambda (symbol)
           (when (member (list name type) (or (get symbol 'custom-group) '()))
             (insert " ")
             (set! buttons
                   (cons (widget-create-child-and-convert
                          widget 'custom-group-link
                          ':tag (custom-unlispify-tag-name symbol)
                          symbol)
                         (or buttons '())))
             (set! parents (cons symbol parents))))
         custom-group-names)
        (if parents
            (insert "\n")
            (delete-region start (point)))
        (widget-put widget ':buttons buttons)
        parents))


    ;;----------------------------------------------------------------
    ;; The `custom-comment' Widget (`cus-edit.el:2638'-`:2723')
    ;;----------------------------------------------------------------

    ;; like the editable field
    (defface 'custom-comment '((((type tty))
                                :background "yellow3"
                                :foreground "black")
                               (((class grayscale color)
                                 (background light))
                                :background "gray85")
                               (((class grayscale color)
                                 (background dark))
                                :background "dim gray")
                               (#t
                                :slant italic))
      "Face used for comments on variables or faces."
      ':version "21.1"
      ':group 'custom-faces)

    ;; like font-lock-comment-face
    (defface 'custom-comment-tag
      '((((class color) (background dark)) :foreground "gray80")
        (((class color) (background light)) :foreground "blue4")
        (((class grayscale) (background light))
         :foreground "DimGray" :weight bold :slant italic)
        (((class grayscale) (background dark))
         :foreground "LightGray" :weight bold :slant italic)
        (#t :weight bold))
      "Face used for the comment tag on variables or faces."
      ':group 'custom-faces)

    (define-widget 'custom-comment 'string
      "User comment."
      ':tag "Comment"
      ':help-echo "Edit a comment here."
      ':sample-face 'custom-comment-tag
      ':value-face 'custom-comment
      ':shown #f
      ':create 'custom-comment-create)

    (define (custom-comment-create widget)
      (let* ((null-comment (equal? "" (widget-value widget))))
        (if (or (widget-get (widget-get widget ':parent) ':comment-shown)
                (not null-comment))
            (begin
              (widget-default-create widget)
              (widget-put (widget-get widget ':parent) ':comment-shown #t))
            ;; `widget-default-delete' expects markers in these slots --
            ;; maybe it shouldn't.
            (begin
              (widget-put widget ':from (point-marker))
              (widget-put widget ':to (point-marker))))))

    (define (custom-comment-hide widget)
      (widget-put (widget-get widget ':parent) ':comment-shown #f))

    ;; Those functions are for the menu. WIDGET is NOT the comment widget.
    ;; It's the global custom one
    (define (custom-comment-show widget)
      "Show the comment editable field that belongs to WIDGET."
      (let ((child (car (widget-get widget ':children)))
            ;; Just to be safe, we will restore this value after redrawing.
            (old-shown-value (widget-get widget ':shown-value)))
        (widget-put widget ':comment-shown #t)
        ;; Save the changes made by the user before redrawing, to avoid
        ;; losing customizations in progress. (Bug#5358)
        (if (eq? (widget-type widget) 'custom-face)
            (if (eq? (widget-type child) 'custom-face-edit)
                (widget-put widget ':shown-value
                            (list (list #t (widget-value child))))
                (widget-put widget ':shown-value (widget-value child)))
            (widget-put widget ':shown-value (list (widget-value child))))
        (custom-redraw widget)
        (widget-put widget ':shown-value old-shown-value)
        (widget-setup)))

    (define (custom-comment-invisible-p widget)
      (let ((val (widget-value (widget-get widget ':comment-widget))))
        (and (equal? "" val)
             (not (widget-get widget ':comment-shown)))))

    ;; This is useful when we want to redraw a widget, but we want to
    ;; preserve edits made by the user in the comment widget. (See
    ;; Bug#64649)
    (define (custom-comment-preserve widget)
      "Preserve the comment that belongs to WIDGET."
      (when (widget-get widget ':comment-shown)
        (let ((comment-widget (widget-get widget ':comment-widget)))
          (widget-put comment-widget ':value (widget-value comment-widget)))))


    ;;----------------------------------------------------------------
    ;; The `custom-variable' Widget (`cus-edit.el:2724'-`:3529')
    ;;----------------------------------------------------------------

    (defface 'custom-variable-obsolete
      '((((class color) (background dark))
         :foreground "light blue")
        (((min-colors 88) (class color) (background light))
         :foreground "blue1")
        (((class color) (background light))
         :foreground "blue")
        (#t :slant italic))
      "Face used for obsolete variables."
      ':version "27.1"
      ':group 'custom-faces)

    (defface 'custom-variable-tag
      '((((class color) (background dark))
         :foreground "light blue" :weight bold)
        (((min-colors 88) (class color) (background light))
         :foreground "blue1" :weight bold)
        (((class color) (background light))
         :foreground "blue" :weight bold)
        (#t :weight bold))
      "Face used for unpushable variable tags."
      ':group 'custom-faces)

    (defface 'custom-variable-button '((#t :underline #t :weight bold))
      "Face used for pushable variable tags."
      ':group 'custom-faces)

    (define-custom custom-variable-default-form 'edit
      "Default form of displaying variable values."
      :type '(choice (const edit)
                     (const lisp))
      :group 'custom-buffer
      :version "20.3")

    ;; **The three accesses below stand in for Emacs's symbol functions.**
    ;; A customizable variable here is a parameter whose reader and
    ;; writer are recorded on the symbol (`custom-reader'/`custom-writer'),
    ;; so `default-value' - data.scm's table for plain Scheme variables -
    ;; is only the fallback, and `(eval FORM)' of a stored expression is
    ;; `%custom-eval'.

    (define (%custom-default-boundp symbol)
      ;; Emacs's `(default-boundp symbol)', for both a customizable
      ;; parameter and an ordinary variable.
      (or (custom--bound? symbol) (default-boundp symbol) #f))

    (define (%custom-variable-get symbol)
      ;; Emacs's `(funcall (or (get symbol 'custom-get) #'default-value)
      ;; symbol)'.
      (let ((get (get symbol 'custom-get)))
        (cond (get (get symbol))
              ((custom--bound? symbol) ((custom--getter symbol) symbol))
              ((default-boundp symbol) (default-value symbol))
              (else
               (error "Symbol's value as variable is void: ~a" symbol)))))

    (define (%custom-variable-set symbol value)
      ;; Emacs's `(funcall (or (get symbol 'custom-set) #'set-default)
      ;; symbol value)'.
      (let ((set (get symbol 'custom-set)))
        (cond (set (set symbol value))
              ((get symbol 'custom-writer) ((custom--setter symbol) symbol value))
              (else (set-default symbol value)))))

    (define (%custom-eval form)
      ;; Emacs's `(eval FORM)' over a stored value expression: a thunk
      ;; here (the standard value is kept as one), or a Scheme form,
      ;; evaluated in this library's module - a `(quote VALUE)' needs no
      ;; other.
      (if (procedure? form)
          (form)
          (eval form (current-module))))

    (define (custom-variable-documentation variable)
      "Return documentation of VARIABLE for use in Custom buffer.
Normally just return the docstring.  But if VARIABLE automatically
becomes buffer local when set, append a message to that effect.
Also append any obsolescence information."
      (format "%s%s%s"
              (with-temp-buffer
                (insert
                 (or (documentation-property variable 'variable-documentation #t)
                     ""))
                (untabify (point-min) (point-max))
                (buffer-string))
              ;; **Not carried**: Emacs's `local-variable-if-set-p`
              ;; clause and the "becomes buffer-local" note, because
              ;; this tree has no `local-variable-if-set-p`; the note is
              ;; cosmetic and the option still sets the default.
              ""
              ;; This duplicates some code from describe-variable.
              ;; TODO extract to separate utility function?
              (let* ((obsolete (get variable 'byte-obsolete-variable))
                     (use (car-safe obsolete)))
                (if obsolete
                    (concat "\n
This variable is obsolete"
                            (if (nth 2 obsolete)
                                (format " since %s" (nth 2 obsolete)))
                            (cond ((string? use) (concat ";\n" use))
                                  (use (format-message ";\nuse `%s' instead."
                                                       (car obsolete)))
                                  (else ".")))
                    ""))))

    (define-widget 'custom-variable 'custom
      "A widget for displaying a Custom variable.
The following properties have special meanings for this widget:

:hidden-states should be a list of widget states for which the
  widget's initial contents are to be hidden.

:custom-form should be a symbol describing how to display and
  edit the variable---either `edit' (using edit widgets),
  `lisp' (as a Lisp sexp), or `mismatch' (should not happen);
  if nil, use the return value of `custom-variable-default-form'.

:shown-value, if non-nil, should be a list whose `car' is the
  variable value to display in place of the current value.

:custom-style describes the widget interface style; nil is the
  default style, while `simple' means a simpler interface that
  inhibits the magic custom-state widget."
      ':format "%v"
      ':help-echo "Set or reset this variable."
      ':documentation-property 'custom-variable-documentation
      ':custom-category 'option
      ':custom-state #f
      ':custom-menu 'custom-variable-menu-create
      ':custom-form #f
      ':value-create 'custom-variable-value-create
      ':action 'custom-variable-action
      ':hidden-states '(standard)
      ':custom-set 'custom-variable-set
      ':custom-mark-to-save 'custom-variable-mark-to-save
      ':custom-reset-current 'custom-redraw
      ':custom-reset-saved 'custom-variable-reset-saved
      ':custom-reset-standard 'custom-variable-reset-standard
      ':custom-mark-to-reset-standard 'custom-variable-mark-to-reset-standard
      ':custom-standard-value 'custom-variable-standard-value
      ':custom-state-set-and-redraw 'custom-variable-state-set-and-redraw)

    (define (custom-variable-type symbol)
      "Return a widget suitable for editing the value of SYMBOL.
If SYMBOL has a `custom-type' property, use that.
Otherwise, try matching SYMBOL against `custom-guess-name-alist' and
try matching its doc string against `custom-guess-doc-alist'."
      (let* ((type (or (get symbol 'custom-type)
                       (and (not (get symbol 'standard-value))
                            (custom-guess-type symbol))
                       'sexp))
             (options (get symbol 'custom-options))
             (tmp (if (list? type)
                      (copy-sequence type)
                      (list type))))
        (when options
          ;; This used to use widget-put, but with strict plists that
          ;; fails when type is an even-length list, eg (repeat
          ;; character). Passing our result through widget-convert makes
          ;; it a valid widget.
          (set-cdr! tmp (append (list ':options options) (cdr tmp))))
        tmp))

    (define (custom-variable-value-create widget)
      "Here is where you edit the variable's value."
      (custom-load-widget widget)
      (unless (widget-get widget ':custom-form)
        (widget-put widget ':custom-form (custom-variable-default-form)))
      (let* ((buttons (or (widget-get widget ':buttons) '()))
             (children (widget-get widget ':children))
             (form (widget-get widget ':custom-form))
             (symbol (widget-get widget ':value))
             (tag (widget-get widget ':tag))
             (type (custom-variable-type symbol))
             (conv (widget-convert type))
             (prefix (widget-get widget ':custom-prefix))
             (last (widget-get widget ':custom-last))
             (style (widget-get widget ':custom-style))
             (value (let ((shown-value (widget-get widget ':shown-value)))
                      (cond (shown-value
                             (car shown-value))
                            ((%custom-default-boundp symbol)
                             (%custom-variable-get symbol))
                            (else (widget-get conv ':value)))))
             (state (or (widget-get widget ':custom-state)
                        (if (memq (custom-variable-state symbol value)
                                  (widget-get widget ':hidden-states))
                            'hidden)))
             (obsolete (get symbol 'byte-obsolete-variable)))

        ;; If we don't know the state, see if we need to edit it in lisp form.
        (unless state
          (make-obsolete 'custom-show
                         "this widget type is no longer supported." "24.1")
          (set! state (if (custom-show type value) 'unknown 'hidden)))
        (when (eq? state 'unknown)
          (unless (widget-apply conv ':match value)
            (set! form 'mismatch)))
        ;; Now we can create the child widget.
        (cond ((eq? (custom-buffer-style) 'tree)
               (insert prefix (if last " `--- " " |--- "))
               (set! buttons
                     (cons (widget-create-child-and-convert
                            widget 'custom-browse-variable-tag)
                           (or buttons '())))
               (insert " " tag "\n")
               (widget-put widget ':buttons buttons))
              ((eq? state 'hidden)
               ;; Indicate hidden value.
               (set! buttons
                     (cons (widget-create-child-and-convert
                            widget 'custom-visibility
                            ':help-echo "Show the value of this option."
                            ':on-glyph "down"
                            ':on "Hide"
                            ':off-glyph "right"
                            ':off "Show Value"
                            ':action 'custom-toggle-hide-variable
                            #f)
                           (or buttons '())))
               (insert " ")
               (set! buttons
                     (cons (widget-create-child-and-convert
                            widget 'item
                            ':format "%{%t%} "
                            ':sample-face (if obsolete
                                              'custom-variable-obsolete
                                              'custom-variable-tag)
                            ':tag tag
                            ':parent widget)
                           buttons)))
              ((memq form '(lisp mismatch))
               (set! buttons
                     (cons (widget-create-child-and-convert
                            widget 'custom-visibility
                            ':help-echo "Hide the value of this option."
                            ':on "Hide"
                            ':off "Show"
                            ':on-glyph "down"
                            ':off-glyph "right"
                            ':action 'custom-toggle-hide-variable
                            #t)
                           (or buttons '())))
               (insert " ")
               ;; This used to try presenting the saved value or the
               ;; standard value, but it seems more intuitive to present
               ;; the current value (Bug#7600).
               (let* ((value (cond ((%custom-default-boundp symbol)
                                    (custom-quote (%custom-variable-get symbol)))
                                   (else
                                    (custom-quote (widget-get conv ':value))))))
                 (insert (symbol-name symbol) ": ")
                 (set! children
                       (cons (widget-create-child-and-convert
                              widget 'sexp
                              ':button-face 'custom-variable-button-face
                              ':format "%v"
                              ':tag (symbol-name symbol)
                              ':parent widget
                              ':value value)
                             (or children '())))))
              (else
               ;; Edit mode.
               (set! buttons
                     (cons (widget-create-child-and-convert
                            widget 'custom-visibility
                            ':help-echo "Hide or show this option."
                            ':on "Hide"
                            ':off "Show"
                            ':on-glyph "down"
                            ':off-glyph "right"
                            ':action 'custom-toggle-hide-variable
                            #t)
                           (or buttons '())))
               (insert " ")
               (let* ((format (widget-get type ':format))
                      (tag-format #f))
                 ;; We used to drop the widget tag when creating TYPE,
                 ;; passing everything after the colon (including
                 ;; whitespace characters after it) as the :format for
                 ;; TYPE. We don't drop the tag anymore, but we should
                 ;; keep an immediate whitespace character, if present,
                 ;; and it's easier to do it here.
                 (unless (string-match ":\\s-?" format)
                   (error "Bad format"))
                 (set! tag-format (substring format 0 (match-end 0)))
                 (set! buttons
                       (cons (widget-create-child-and-convert
                              widget 'item
                              ':format tag-format
                              ':action 'custom-tag-action
                              ':help-echo "Change value of this option."
                              ':mouse-down-action 'custom-tag-mouse-down-action
                              ':button-face 'custom-variable-button
                              ':sample-face (if obsolete
                                                'custom-variable-obsolete
                                                'custom-variable-tag)
                              ':tag tag)
                             buttons))
                 (set! children
                       (cons (widget-create-child-and-convert
                              widget type
                              ':value value)
                             (or children '()))))))
        (unless (eq? (custom-buffer-style) 'tree)
          (unless (eq? (preceding-char) #\newline)
            (widget-insert "\n"))
          ;; Create the magic button.
          (unless (eq? style 'simple)
            (let ((magic (widget-create-child-and-convert
                          widget 'custom-magic #f)))
              (widget-put widget ':custom-magic magic)
              (set! buttons (cons magic (or buttons '())))))
          (widget-put widget ':buttons buttons)
          ;; Insert documentation.
          (widget-put widget ':documentation-indent 3)
          (unless (and (eq? style 'simple)
                       (eq? state 'hidden))
            (widget-add-documentation-string-button
             widget ':visibility-widget 'custom-visibility))

          ;; The comment field
          (unless (eq? state 'hidden)
            (let ((comment-widget
                   (widget-create-child-and-convert
                    widget 'custom-comment
                    ':parent widget
                    ':value (or
                             (and
                              (widget-get widget ':comment-shown)
                              (widget-value (widget-get widget ':comment-widget)))
                             (get symbol 'variable-comment)
                             ""))))
              (widget-put widget ':comment-widget comment-widget)
              ;; Don't push it !!! Custom assumes that the first child is
              ;; the value one.
              (set! children (append children (list comment-widget)))))
          ;; Update the rest of the properties.
          (widget-put widget ':custom-form form)
          (widget-put widget ':children children)
          ;; Now update the state.
          (if (eq? state 'hidden)
              (widget-put widget ':custom-state state)
              (custom-variable-state-set widget))
          ;; See also.
          (unless (eq? state 'hidden)
            (when (eq? (widget-get widget ':custom-level) 1)
              (custom-add-parent-links widget))
            (custom-add-see-also widget)))))

    (define *custom--hidden-state* (make-parameter #f))
    ;; ^ GNU Emacs's `custom--hidden-state' (`defvar-local`); a
    ;; parameter because `custom-toggle-hide-all-widgets' rebinds it
    ;; with `let` and `custom-toggle-hide-variable` reads it through the
    ;; buffer. (A buffer-local slot behind the parameter would be the
    ;; truest; see the departure note in DEPARTURES.md.)

    (define-command (custom-toggle-hide-all-widgets)
      "Hide or show details of all customizable settings in a Custom buffer.
This command is for use in a Custom buffer that shows many
customizable settings, like \"*Customize Group*\" or \"*Customize Faces*\".
It toggles the display of each of the customizable settings in the buffer
between the expanded view, where the values of the settings and the value
menus to change them are visible; and the concise view, where only the
minimal details are shown, usually the name, the doc string and little
else."
      (interactive '())
      (save-excursion
        (goto-char (point-min))
        ;; Surely there's a better way to find all the "top level" widgets
        ;; in a buffer, but I couldn't find it.
        (let loop ()
          (unless (eobp)
            (let* ((widget (widget-at (point)))
                   (parent (and widget (widget-get widget ':parent)))
                   (state (and parent (widget-get parent ':custom-state))))
              (when state
                (when (eq? state 'changed)
                  (set! state 'standard))
                (when (and (eq? (widget-type widget) 'custom-visibility)
                           (eq? state (*custom--hidden-state*)))
                  (custom-toggle-parent widget))))
            (forward-line 1)
            (loop))))
      (*custom--hidden-state*
       (if (eq? (*custom--hidden-state*) 'hidden) 'standard 'hidden))
      (if (eq? (*custom--hidden-state*) 'hidden)
          (message "All variables hidden")
          (message "All variables shown")))

    (define (custom-toggle-hide-variable visibility-widget . ignore)
      "Toggle the visibility of a `custom-variable' parent widget.
By default, this signals an error if the parent has unsaved
changes.  If the parent has a `simple' :custom-style property,
the present value is saved to its :shown-value property instead."
      (let ((widget (widget-get visibility-widget ':parent)))
        (unless (eq? (widget-type widget) 'custom-variable)
          (error "Invalid widget type"))
        (custom-load-widget widget)
        (let ((state (widget-get widget ':custom-state)))
          (if (eq? state 'hidden)
              (widget-put widget ':custom-state 'unknown)
              ;; In normal interface, widget can't be hidden if modified.
              (begin
                (when (memq state '(invalid modified set))
                  (if (eq? (widget-get widget ':custom-style) 'simple)
                      (widget-put widget ':shown-value
                                  (list (widget-value
                                         (car-safe
                                          (widget-get widget ':children)))))
                      (message "Note: There are unsaved changes")))
                (widget-put widget ':documentation-shown #f)
                (widget-put widget ':custom-state 'hidden)))
          (custom-redraw widget)
          (widget-setup))))

    (define (custom-tag-action widget . args)
      "Pass :action to first child of WIDGET's parent."
      (apply widget-apply
             (car (widget-get (widget-get widget ':parent) ':children))
             ':action args))

    (define (custom-tag-mouse-down-action widget . args)
      "Pass :mouse-down-action to first child of WIDGET's parent."
      (apply widget-apply
             (car (widget-get (widget-get widget ':parent) ':children))
             ':mouse-down-action args))

    (define (custom-variable-state symbol val)
      "Return the state of SYMBOL if its value is VAL.
If SYMBOL has a non-nil `custom-get' property, it overrides VAL.
Possible return values are `standard', `saved', `set', `themed',
`changed', and `rogue'."
      (let* ((value (if (%custom-default-boundp symbol)
                        (%custom-variable-get symbol)
                        val))
             (comment (get symbol 'variable-comment)))
        (cond
         ((let ((tmp (get symbol 'customized-value))
                (temp (get symbol 'customized-variable-comment)))
            (and (or tmp temp)
                 (if (guard (e (else #f))
                       (and (equal? value (%custom-eval (car-safe tmp)))
                            (equal? comment temp)))
                     (if (custom--standard-value-p symbol value)
                         'standard
                         'set)
                     'changed))))
         ((let ((tmp (get symbol 'theme-value))
                (temp (get symbol 'saved-variable-comment)))
            (and (or tmp temp)
                 (if (guard (e (else #f))
                       (and (equal? comment temp)
                            (equal? value
                                    (%custom-eval
                                     (car-safe (custom-variable-theme-value symbol))))))
                     (cond
                      ((eq? (car-safe (car tmp)) 'user) 'saved)
                      ((eq? (car-safe (car tmp)) 'changed)
                       (if (guard (e (else #f))
                             (and (or (not comment) (null? comment))
                                  (equal? value (custom--standard-value symbol))))
                           ;; The value was originally set outside
                           ;; custom, but it was set to the standard
                           ;; value (probably an autoloaded defcustom).
                           'standard
                           'changed))
                      (else 'themed))
                     'changed))))
         ((get symbol 'standard-value)
          (if (guard (e (else #f))
                (and (equal? value (custom--standard-value symbol))
                     (or (not comment) (null? comment))))
              'standard
              'changed))
         (else 'rogue))))

    (define (custom-variable-modified-p-raw widget)
      ;; The body of Emacs's `custom-variable-modified-p', split out so
      ;; its `catch 'get-error' is a `call/cc' here.
      (let* ((form (widget-get widget ':custom-form))
             (symbol (widget-get widget ':value))
             (value-widget (car (widget-get widget ':children)))
             ;; Round-trip the value, for the sake of widgets that accept
             ;; values of different types (e.g., the obsolete
             ;; key-sequence widget which takes either strings or
             ;; vectors. (Bug#76156)
             (value
              (widget-apply value-widget ':value-to-external
                            (widget-apply value-widget ':value-to-internal
                                          (if (%custom-default-boundp symbol)
                                              (%custom-variable-get symbol)
                                              (%custom-variable-get symbol)))))
             (orig-value (widget-value (car (widget-get widget ':children)))))
        (not (equal? (if (memq form '(lisp mismatch))
                         ;; Mimic `custom-variable-value-create'.
                         (custom-quote value)
                         value)
                     orig-value))))

    (define (custom-variable-modified-p widget)
      "Non-nil if the variable value of WIDGET has been modified.
WIDGET should be a custom-variable widget, whose first child is the widget
that holds the value.
Modified means that the widget that holds the value has been edited by the user
in a customize buffer.
To check for other states, call `custom-variable-state'."
      (guard (e (else #t))
        (custom-variable-modified-p-raw widget)))

    (define (custom-variable-state-set widget . rest)
      "Set the state of WIDGET to STATE.
If STATE is nil, the new state is computed by `custom-variable-modified-p' if
WIDGET has been edited in the Custom buffer, or by `custom-variable-state'
otherwise."
      (let ((state (and (pair? rest) (car rest))))
        (widget-put widget ':custom-state
                    (or state
                        (and (custom-variable-modified-p widget) 'modified)
                        (custom-variable-state
                         (widget-value widget)
                         (widget-value
                          (car (widget-get widget ':children))))))))

    (define (custom-variable-standard-value widget)
      (get (widget-value widget) 'standard-value))

    (define (custom-variable-current-value widget)
      "Return the current value of the variable edited by WIDGET.

WIDGET should be a custom-variable widget."
      (let* ((symbol (widget-value widget))
             (type (custom-variable-type symbol))
             (conv (widget-convert type)))
        (if (%custom-default-boundp symbol)
            (%custom-variable-get symbol)
            (widget-get conv ':value))))

    (define custom-variable-menu #f)
    ;; ^ GNU Emacs's `custom-variable-menu', kept for backward
    ;; compatibility; `custom-variable-extended-menu' is used.

    (define custom-variable-extended-menu
      (let ((map (make-sparse-keymap)))
        (define-key-after map (vector 'custom-variable-set)
          (list 'menu-item "Set for Current Session" 'custom-variable-set
                ':enable (lambda ()
                           (eq? (widget-get (*custom-actioned-widget*) ':custom-state)
                                'modified))))
        ;; Conditionally add items that depend on having loaded the
        ;; custom-file, rather than giving it a :visible form, because we
        ;; used to conditionally add this item when using simplified menus.
        (when (custom--saving-possible-p)
          (define-key-after map (vector 'custom-variable-save)
            (list 'menu-item "Save for Future Sessions" 'custom-variable-save
                  ':enable (lambda ()
                             (memq (widget-get (*custom-actioned-widget*) ':custom-state)
                                   '(modified set changed rogue))))))
        (define-key-after map (vector 'custom-redraw)
          (list 'menu-item "Undo Edits" 'custom-redraw
                ':enable (lambda ()
                           (memq (widget-get (*custom-actioned-widget*) ':custom-state)
                                 '(modified changed)))))
        (define-key-after map (vector 'custom-variable-reset-saved)
          (list 'menu-item "Revert This Session's Customization"
                'custom-variable-reset-saved
                ':enable (lambda ()
                           (memq (widget-get (*custom-actioned-widget*) ':custom-state)
                                 '(modified set changed rogue)))))
        (when (custom--saving-possible-p)
          (define-key-after map (vector 'custom-variable-reset-standard)
            (list 'menu-item "Erase Customization" 'custom-variable-reset-standard
                  ':enable (lambda ()
                             (memq (widget-get (*custom-actioned-widget*) ':custom-state)
                                   '(modified set changed saved rogue))))))
        (define-key-after map (vector 'custom-variable-reset-backup)
          (list 'menu-item "Set to Backup Value" 'custom-variable-reset-backup
                ':enable (lambda ()
                           (get (widget-value (*custom-actioned-widget*))
                                'backup-value))))
        (define-key-after map (vector 'sep0)
          (list 'menu-item "---"))
        (define-key-after map (vector 'custom-comment-show)
          (list 'menu-item "Add Comment" 'custom-comment-show
                ':enable (lambda ()
                           (custom-comment-invisible-p (*custom-actioned-widget*)))))
        (define-key-after map (vector 'sep1)
          (list 'menu-item "---"))
        (define-key-after map (vector 'custom-variable-edit)
          (list 'menu-item "Show Current Value" 'custom-variable-edit
                ':button (cons ':radio
                               (lambda ()
                                 (eq? (widget-get (*custom-actioned-widget*)
                                                  ':custom-form)
                                      'edit)))))
        (define-key-after map (vector 'custom-variable-edit-lisp)
          (list 'menu-item "Show Saved Lisp Expression" 'custom-variable-edit-lisp
                ':button (cons ':radio
                               (lambda ()
                                 (eq? (widget-get (*custom-actioned-widget*)
                                                  ':custom-form)
                                      'lisp)))))
        map))

    (define (custom-variable-action widget . rest)
      "Show the menu for `custom-variable' WIDGET.
Optional EVENT is the location for the menu."
      (let ((event (and (pair? rest) (car rest))))
        (if (eq? (widget-get widget ':custom-state) 'hidden)
            (custom-toggle-hide widget)
            (begin
              (unless (eq? (widget-get widget ':custom-state) 'modified)
                (custom-variable-state-set widget))
              (custom-redraw-magic widget)
              (parameterize ((*completion-ignore-case* #t)
                             (*custom-actioned-widget* widget))
                (let ((answer (widget-choose
                               (concat "Operation on "
                                       (custom-unlispify-tag-name
                                        (widget-get widget ':value)))
                               ;; Get rid of checks like this one if we
                               ;; ever remove the simplified menus.
                               (if custom-variable-menu
                                   (custom-menu-filter custom-variable-menu
                                                       widget)
                                   custom-variable-extended-menu)
                               event)))
                  (if answer
                      ((%widget-function answer) widget))))))))

    (define (custom-variable-edit widget)
      "Edit value of WIDGET."
      (widget-put widget ':custom-state 'unknown)
      (widget-put widget ':custom-form 'edit)
      (custom-redraw widget))

    (define (custom-variable-edit-lisp widget)
      "Edit the Lisp representation of the value of WIDGET."
      (widget-put widget ':custom-state 'unknown)
      (widget-put widget ':custom-form 'lisp)
      (custom-redraw widget))

    (define (custom-variable-set widget)
      "Set the current value for the variable being edited by WIDGET."
      (let* ((form (widget-get widget ':custom-form))
             (state (widget-get widget ':custom-state))
             (child (car (widget-get widget ':children)))
             (symbol (widget-value widget))
             (comment-widget (widget-get widget ':comment-widget))
             (comment (widget-value comment-widget))
             (val #f))
        (cond ((eq? state 'hidden)
               (user-error "Cannot set hidden variable"))
              ((begin (set! val (widget-apply child ':validate)) val)
               (goto-char (widget-get val ':from))
               (error "~a" (widget-get val ':error)))
              ((memq form '(lisp mismatch))
               (when (equal? comment "")
                 (set! comment #f)
                 ;; Make the comment invisible by hand if it's empty
                 (custom-comment-hide comment-widget))
               (set! val (widget-value child))
               (unless (equal? (%custom-eval val)
                               (custom-variable-current-value widget))
                 (custom-variable-backup-value widget))
               (custom-push-theme 'theme-value symbol 'user
                                  'set (custom-quote val))
               (%custom-variable-set symbol (%custom-eval val))
               (put symbol 'customized-value (list val))
               (put symbol 'variable-comment comment)
               (put symbol 'customized-variable-comment comment))
              (else
               (when (equal? comment "")
                 (set! comment #f)
                 ;; Make the comment invisible by hand if it's empty
                 (custom-comment-hide comment-widget))
               (set! val (widget-value child))
               (unless (equal? val (custom-variable-current-value widget))
                 (custom-variable-backup-value widget))
               (custom-push-theme 'theme-value symbol 'user
                                  'set (custom-quote val))
               (%custom-variable-set symbol val)
               (put symbol 'customized-value (list (custom-quote val)))
               (put symbol 'variable-comment comment)
               (put symbol 'customized-variable-comment comment)))
        (custom-variable-state-set widget)
        (custom-redraw-magic widget)))

    (define (custom-variable-mark-to-save widget)
      "Set value and mark for saving the variable edited by WIDGET."
      (let* ((form (widget-get widget ':custom-form))
             (state (widget-get widget ':custom-state))
             (child (car (widget-get widget ':children)))
             (symbol (widget-value widget))
             (comment-widget (widget-get widget ':comment-widget))
             (comment (widget-value comment-widget))
             (val #f))
        (cond ((eq? state 'hidden)
               (user-error "Cannot set hidden variable"))
              ((begin (set! val (widget-apply child ':validate)) val)
               (goto-char (widget-get val ':from))
               (error "Saving ~a: ~a" symbol (widget-get val ':error)))
              ((memq form '(lisp mismatch))
               (when (equal? comment "")
                 (set! comment #f)
                 ;; Make the comment invisible by hand if it's empty
                 (custom-comment-hide comment-widget))
               (put symbol 'saved-value (list (widget-value child)))
               (custom-push-theme 'theme-value symbol 'user
                                  'set (custom-quote (widget-value child)))
               (%custom-variable-set symbol (%custom-eval (widget-value child)))
               (put symbol 'variable-comment comment)
               (put symbol 'saved-variable-comment comment))
              (else
               (when (equal? comment "")
                 (set! comment #f)
                 ;; Make the comment invisible by hand if it's empty
                 (custom-comment-hide comment-widget))
               (put symbol 'saved-value
                    (list (custom-quote (widget-value child))))
               (custom-push-theme 'theme-value symbol 'user
                                  'set (custom-quote (widget-value child)))
               (%custom-variable-set symbol (widget-value child))
               (put symbol 'variable-comment comment)
               (put symbol 'saved-variable-comment comment)))
        (put symbol 'customized-value #f)
        (put symbol 'customized-variable-comment #f)))

    (define (custom-variable-state-set-and-redraw widget)
      "Set state of variable widget WIDGET and redraw with current settings."
      (custom-variable-state-set widget)
      (custom-redraw-magic widget))

    (define (custom-variable-save widget)
      "Save value of variable edited by widget WIDGET."
      (custom-variable-mark-to-save widget)
      (custom-save-all)
      (custom-variable-state-set-and-redraw widget))

    (define (custom-variable-reset-saved widget)
      "Restore the value of the variable being edited by WIDGET.
If there is a saved value, restore it; otherwise reset to the
uncustomized (themed or standard) value.

Update the widget to show that value.  The value that was current
before this operation becomes the backup value."
      (let* ((symbol (widget-value widget))
             (saved-value (get symbol 'saved-value))
             (comment (get symbol 'saved-variable-comment))
             (old-value (custom-variable-current-value widget))
             (value #f))
        (if (not (or saved-value comment))
            (begin
              (set! value (custom--standard-value symbol))
              ;; If there is no saved value, remove the setting.
              (custom-push-theme 'theme-value symbol 'user 'reset)
              ;; And reset this property too.
              (put symbol 'variable-comment #f))
            (begin
              (set! value (%custom-eval (car-safe saved-value)))
              (custom-push-theme 'theme-value symbol 'user 'set (car-safe saved-value))
              (put symbol 'variable-comment comment)))
        (unless (equal? value old-value)
          (custom-variable-backup-value widget))
        (ignore-errors
          (%custom-variable-set symbol value))
        (put symbol 'customized-value #f)
        (put symbol 'customized-variable-comment #f)
        (widget-put widget ':custom-state 'unknown)
        ;; This call will possibly make the comment invisible
        (custom-redraw widget)))

    (define (custom-variable-mark-to-reset-standard widget)
      "Mark to restore standard setting for the variable edited by widget WIDGET.
If `custom-reset-standard-variables-list' is nil, save, reset and
redraw the widget immediately."
      (let ((symbol (widget-value widget)))
        (if (get symbol 'standard-value)
            (unless (custom--standard-value-p
                     symbol (custom-variable-current-value widget))
              (custom-variable-backup-value widget))
            (user-error "No standard setting known for ~s" symbol))
        (put symbol 'variable-comment #f)
        (put symbol 'customized-value #f)
        (put symbol 'customized-variable-comment #f)
        (custom-push-theme 'theme-value symbol 'user 'reset)
        (custom-theme-recalc-variable symbol)
        (if (and (*custom-reset-standard-variables-list*)
                 (or (get symbol 'saved-value)
                     (get symbol 'saved-variable-comment)))
            (begin
              (put symbol 'saved-value #f)
              (put symbol 'saved-variable-comment #f)
              ;; Append this to `custom-reset-standard-variables-list'
              ;; to have `custom-reset-standard-save-and-update' save
              ;; setting to the file, update the widget's state, and
              ;; redraw it.
              (*custom-reset-standard-variables-list*
               (cons widget (*custom-reset-standard-variables-list*))))
            (begin
              (when (or (get symbol 'saved-value)
                        (get symbol 'saved-variable-comment))
                (put symbol 'saved-value #f)
                (put symbol 'saved-variable-comment #f)
                (custom-save-all))
              (widget-put widget ':custom-state 'unknown)
              ;; This call will possibly make the comment invisible
              (custom-redraw widget)))))

    (define (custom-variable-reset-standard widget)
      "Restore standard setting for the variable edited by WIDGET.
This operation eliminates any saved setting for the variable,
restoring it to the state of a variable that has never been customized.
The value that was current before this operation
becomes the backup value, so you can get it again."
      (parameterize ((*custom-reset-standard-variables-list* #f))
        (custom-variable-mark-to-reset-standard widget)))

    (define (custom-variable-backup-value widget)
      "Back up the current value for WIDGET's variable.
The backup value is kept in the car of the `backup-value' property."
      (let ((symbol (widget-value widget))
            (value (custom-variable-current-value widget)))
        (put symbol 'backup-value (list value))))

    (define (custom-variable-reset-backup widget)
      "Restore the backup value for the variable being edited by WIDGET.
The value that was current before this operation
becomes the backup value, so you can use this operation repeatedly
to switch between two values."
      (let* ((symbol (widget-value widget))
             (value (get symbol 'backup-value))
             (comment-widget (widget-get widget ':comment-widget))
             (comment (widget-value comment-widget)))
        (if value
            (begin
              (custom-variable-backup-value widget)
              (custom-push-theme 'theme-value symbol 'user 'set value)
              (ignore-errors (%custom-variable-set symbol (car value))))
            (user-error "No backup value for ~a" symbol))
        (put symbol 'customized-value (list (custom-quote (car value))))
        (put symbol 'variable-comment comment)
        (put symbol 'customized-variable-comment comment)
        (custom-variable-state-set widget)
        ;; This call will possibly make the comment invisible
        (custom-redraw widget)))

    ;;----------------------------------------------------------------
    ;; The `custom-visibility' Widget (`cus-edit.el:3530'-`:3547')
    ;;----------------------------------------------------------------

    (define-widget 'custom-visibility 'visibility
      "Show or hide a documentation string."
      ':button-face 'custom-visibility
      ':pressed-face 'custom-visibility
      ':mouse-face 'highlight
      ':on-glyph #f
      ':off-glyph #f)

    (defface 'custom-visibility
      '((#t :height 0.8 :inherit link))
      "Face for the `custom-visibility' widget."
      ':version "23.1"
      ':group 'custom-faces)


    ;;----------------------------------------------------------------
    ;; The Custom Mode (`cus-edit.el:5456'-`:5607')
    ;;----------------------------------------------------------------

    (define-command (Custom-no-edit . rest)
      "Invoke button at POS, or refuse to allow editing of Custom buffer."
      (interactive "@d")
      (error "You can't edit this part of the Custom buffer"))

    (define-command (Custom-newline pos . rest)
      "Invoke button at POS, or refuse to allow editing of Custom buffer.

To see what function the widget will call, use the
`widget-describe' command."
      (interactive "@d")
      (let ((button (or (get-char-property pos 'button)
                        ;; Maybe we are just past a button, and it's
                        ;; quite handy to action it as well. (Bug#72341)
                        (get-char-property (- pos 1) 'button))))
        (or button
            ;; If there is no button at point, then use the one at the
            ;; start of the line, if it is a custom-group-link
            ;; (bug#2298).
            (let ((line-button (get-char-property (line-beginning-position)
                                                  'button)))
              (set! button (and line-button
                                (or (eq? (widget-type line-button)
                                         'custom-group-link)
                                    #f)))))
        (if button
            (widget-apply-action button (and (pair? rest) (car rest)))
            (error "You can't edit this part of the Custom buffer"))))

    (define-command (Custom-goto-parent)
      "Go to the parent group listed at the top of this buffer.
If several parents are listed, go to the first of them."
      (interactive '())
      (save-excursion
        (goto-char (point-min))
        (if (search-forward "\nParent groups: " #f #t)
            (let* ((button (get-char-property (point) 'button))
                   (parent (downcase (widget-get button ':tag))))
              (customize-group parent)))))

    (define-custom Custom-mode-hook '()
      "Hook called when entering Custom mode."
      :type 'hook
      :group 'custom-buffer)

    (define (custom-state-buffer-message widget)
      (if (eq? (widget-get (widget-get widget ':parent) ':custom-state)
               'modified)
          (message "To install your edits, invoke [State] and choose the Set operation")))

    (define (custom--initialize-widget-variables)
      ;; **A named departure**: Emacs `setq-local`s these six widget
      ;; faces and prefixes so a Custom buffer draws different widgets
      ;; from every other buffer. This tree's widget faces are plain
      ;; globals (wid-edit's `defvar`s), so setting them here changes
      ;; them for the whole process. They are set to the same values
      ;; Emacs's buffer-local values hold, and the widget library is
      ;; used almost entirely from Custom buffers.
      (set! widget-documentation-face 'custom-documentation)
      (set! widget-button-face custom-button)
      (set! widget-button-pressed-face custom-button-pressed)
      ;; A parameter, so it is set by calling it - `set!` would
      ;; replace the procedure with the face symbol.
      (widget-mouse-face custom-button-mouse)
      ;; We need this because of the "More" button on docstrings.
      ;; Otherwise clicking on "More" can push point offscreen, which
      ;; causes the window to recenter on point, which pushes the
      ;; newly-revealed docstring offscreen; which is annoying. -- cyd.
      (set! widget-button-click-moves-point #t)
      ;; When possible, use relief for buttons, not bracketing. This
      ;; test may not be optimal.
      (when (custom-raised-buttons)
        (widget-push-button-prefix "")
        (widget-push-button-suffix "")
        (widget-link-prefix "")
        (widget-link-suffix "")))

    (define (custom--revert-buffer ignore-auto noconfirm)
      (unless custom--invocation-options
        (error "Insufficient data to revert"))
      (custom-buffer-create custom--invocation-options
                            (buffer-name)))

    ;;----------------------------------------------------------------
    ;; The Customize Menu (`cus-edit.el:5330'-`:5448')
    ;;----------------------------------------------------------------
    ;;
    ;; The menu the Custom buffers carry on their menu bar, and the
    ;; `:custom-menu' methods `custom-menu-create' builds submenus with.
    ;; Two spellings differ from the C and are the tree's conventions:
    ;; an item whose command Emacs writes as an *expression*
    ;; (`(customize-group ',symbol)') holds a procedure here, which is
    ;; what the menu machinery invokes; and a `:filter' value is a
    ;; procedure, because `easy-menu-create-menu' calls it.

    (define-custom *custom-menu-nesting* 2
      "Maximum nesting in custom menus."
      :type 'integer
      :group 'custom-menu)

    (define (custom-face-menu-create widget symbol)
      "Ignoring WIDGET, create a menu entry for customization face SYMBOL."
      (vector (custom-unlispify-menu-entry symbol)
              (lambda () (customize-face symbol))
              #t))

    (define (custom-variable-menu-create widget symbol)
      "Ignoring WIDGET, create a menu entry for customization variable SYMBOL."
      (let ((type (ensure-list (get symbol 'custom-type))))
        (if (and type (widget-get type ':custom-menu))
            (widget-apply type ':custom-menu symbol)
            (vector (custom-unlispify-menu-entry symbol)
                    (lambda () (customize-variable symbol))
                    #t))))

    ;; Add checkboxes to boolean variable entries. The item's
    ;; `:selected' is a *form* evaluated by the menu machinery (Emacs
    ;; puts the variable's symbol there, which is the option's own
    ;; name); a user option here is an accessor, so the form reads one
    ;; through `custom--getter'.
    (widget-put (get 'boolean 'widget-type)
                ':custom-menu
                (lambda (widget symbol)
                  (vector (custom-unlispify-menu-entry symbol)
                          (lambda () (customize-variable symbol))
                          ':style 'toggle
                          ':selected
                          (list (list 'custom--getter (list 'quote symbol))
                                (list 'quote symbol)))))

    (define (custom-group-menu-create widget symbol)
      "Ignoring WIDGET, create a menu entry for customization group SYMBOL."
      (list (custom-unlispify-menu-entry symbol #t)
            ':filter
            (lambda args
              (let ((menu (custom-menu-create symbol)))
                (if (pair? menu) (cdr menu) menu)))))

    ;; The `:custom-menu' properties of the `custom-variable',
    ;; `custom-face' and `custom-group' widgets hold these as *symbols*
    ;; (Emacs's obarray funcalls them); a Scheme symbol is not callable,
    ;; so each is registered with the widget library, as cus-edit's
    ;; other method symbols are.
    (widget-register-function! 'custom-face-menu-create
                               custom-face-menu-create)
    (widget-register-function! 'custom-variable-menu-create
                               custom-variable-menu-create)
    (widget-register-function! 'custom-group-menu-create
                               custom-group-menu-create)

    (define (custom-menu-create symbol)
      "Create menu for customization group SYMBOL.
The menu is in a format applicable to `easy-menu-define'."
      (let* ((item (vector (custom-unlispify-menu-entry symbol)
                           (lambda () (customize-group symbol))
                           #t)))
        (if (and (>= (*custom-menu-nesting*) 0)
                 ;; **`custom-load-symbol` is not carried**: there is no
                 ;; `custom-autoload` registry here, so an option in a
                 ;; library that has not loaded is not in the group's
                 ;; member list yet. A named departure, as the library
                 ;; header says.
                 (< (length (or (get symbol 'custom-group) '()))
                    (widget-menu-max-size)))
            (let* ((*custom-prefix-list*
                    (custom-prefix-add symbol (*custom-prefix-list*)))
                   (members (custom-sort-items
                             (or (get symbol 'custom-group) '())
                             (custom-menu-sort-alphabetically)
                             (custom-menu-order-groups))))
              (append
               (list (custom-unlispify-menu-entry symbol #t) item "--")
               (mapcar (lambda (entry)
                         (widget-apply
                          (if (pair? (nth 1 entry))
                              (nth 1 entry)
                              (list (nth 1 entry)))
                          ':custom-menu (nth 0 entry)))
                       members)))
            item)))

    (define (customize-menu-create symbol . rest)
      "Return a customize menu for customization group SYMBOL.
If optional NAME is given, use that as the name of the menu.
Otherwise the menu will be named `Customize'.
The format is suitable for use with `easy-menu-define'."
      (let ((name (or (and (pair? rest) (car rest)) "Customize")))
        (list name
              ':filter
              (lambda args
                (let ((menu (custom-menu-create symbol)))
                  (if (pair? menu) (cdr menu) menu))))))

    (easy-menu-define
      Custom-mode-menu (list custom-mode-map custom-field-keymap)
      "Menu used in customization buffers."
      (append
       (list "Custom" (customize-menu-create 'customize))
       (mapcar (lambda (arg)
                 (let ((tag (nth 0 arg))
                       (command (nth 1 arg))
                       (visible (nth 2 arg))
                       (help (nth 3 arg))
                       (active (nth 6 arg)))
                   (vector tag command
                           ':visible (%custom-form-value visible)
                           ':active
                           ;; Emacs's `(or (eq t ',active) (seq-some
                           ;; (lambda ...) custom-options))'. The menu
                           ;; machinery evals this when the menu is
                           ;; built; `custom-options' is an accessor, so
                           ;; the form calls it.
                           (list 'or
                                 (list 'eq? #t (list 'quote active))
                                 (list 'seq-some
                                       (list 'lambda '(widget)
                                             (list 'memq
                                                   (list 'widget-get 'widget
                                                         ':custom-state)
                                                   (list 'quote active)))
                                       (list 'custom-options)))
                           ':help help)))
               custom-commands)))

    ;;----------------------------------------------------------------
    ;; Toolbar support (`cus-edit.el:5448'-`:5462')
    ;;----------------------------------------------------------------

    (define custom-tool-bar-map #f)
    ;; ^ GNU Emacs's `custom-tool-bar-map': "Keymap for toolbar in
    ;; Custom mode." Built lazily by `Custom-mode' from `custom-commands'
    ;; (Emacs's reason: a map built at load time would have the wrong
    ;; answer for `display-graphic-p' when compiled).

    (define *tool-bar-local-item-from-menu-function* (make-parameter #f))
    ;; ^ The seam to `tool-bar.el`'s `tool-bar-local-item-from-menu`,
    ;; installed by `(schemacs tool-bar)` as it loads. **Emacs needs no
    ;; seam**: `cus-edit.el` is loaded before `tool-bar.el` and the
    ;; obarray holds the function by the time a Custom buffer is made.
    ;; Here tool-bar imports menu-bar and menu-bar imports this library,
    ;; so the import cannot be written; the seam is the tree's spelling
    ;; of the same late binding. Unset (a process with no tool bar
    ;; library) means no Custom tool bar, which is what a terminal
    ;; frame shows anyway.

    (define-derived-mode (Custom-mode #f "Custom" custom-mode-map
                                      Custom-mode-hook)
      "Major mode for editing customization buffers.

The following commands are available:

\\<widget-keymap>\
Move to next button, link or editable field.      \\[widget-forward]
Move to previous button, link or editable field.  \\[widget-backward]
\\<custom-field-keymap>\
Complete content of editable text field.   \\[widget-complete]
\\<custom-mode-map>\
Invoke button under the mouse pointer.     \\[widget-button-click]
Invoke button under point.                 \\[widget-button-press]
Set all options from current text.         \\[Custom-set]
Make values in current text permanent.     \\[Custom-save]
Make text match actual option values.      \\[Custom-reset-current]
Reset options to permanent settings.       \\[Custom-reset-saved]
Erase customizations; set options
  and buffer text to the standard values.  \\[Custom-reset-standard]

Entry to this mode calls the value of `Custom-mode-hook'
if that value is non-nil."
      (use-local-map custom-mode-map)
      ;; Emacs's `(when (not (boundp 'tool-bar-map)) (setq tool-bar-map
      ;; (make-sparse-keymap)))` has no counterpart: `tool-bar-map` is a
      ;; plain definition here and is always bound.
      ;; The bar is built lazily from `custom-commands' (Custom's own
      ;; comment: a map built at load time would answer
      ;; `display-graphic-p' wrongly when compiled). The item builder is
      ;; the seam `tool-bar.scm` installs.
      (let ((make-item (*tool-bar-local-item-from-menu-function*)))
        (when make-item
          (set-buffer-local-value!
           (current-buffer) 'tool-bar-map
           (or custom-tool-bar-map
               (let ((map (make-sparse-keymap)))
                 (for-each
                  (lambda (arg)
                    (make-item (nth 1 arg) (nth 4 arg) map custom-mode-map
                               ':label (nth 5 arg)))
                  custom-commands)
                 (set! custom-tool-bar-map map)
                 map)))))
      (set-buffer-local-value! (current-buffer) 'custom--invocation-options #f)
      ;; Emacs's `setq-local custom--hidden-state 'hidden`. The value is
      ;; a parameter here, so this sets the process-wide value; see the
      ;; departure note in `custom--initialize-widget-variables`.
      (*custom--hidden-state* 'hidden)
      (set-buffer-local-value! (current-buffer) 'revert-buffer-function
                               custom--revert-buffer)
      ;; Emacs's `(make-local-variable 'custom-options)`: the slot exists
      ;; from the mode onward, so two Custom buffers keep their own.
      (unless (local-variable-p 'custom-options (current-buffer))
        (set!custom-options (custom-options)))
      ;; Emacs's `(make-local-variable 'custom-local-buffer)` is not
      ;; carried: `custom-set-default`'s local arm is unported because a
      ;; user option here has no per-buffer binding for it to set - see
      ;; that function's note.
      (custom--initialize-widget-variables)
      (add-hook *widget-edit-functions* custom-state-buffer-message #f #t))

    (put 'Custom-mode 'mode-class 'special)

    ;;----------------------------------------------------------------
    ;; The Customize Commands for options (`cus-edit.el:1256'-`:1395')
    ;;----------------------------------------------------------------
    ;;
    ;; The group and face commands wait on the `custom-group' and
    ;; `custom-face' widgets; the option commands need only
    ;; `custom-variable', so they are carried here.

    (define (%custom-indirect-variable symbol)
      ;; Emacs's `(indirect-variable symbol)'. `defvaralias` is not
      ;; ported (there are no variable aliases in this tree), so every
      ;; symbol is its own variable.
      symbol)

    (define-command (customize-option symbol)
      "Customize SYMBOL, which must be a user option."
      (interactive (custom-variable-prompt))
      (unless symbol
        (error "No variable specified"))
      (let ((basevar (%custom-indirect-variable symbol)))
        (custom-buffer-create (list (list basevar 'custom-variable))
                              (format "*Customize Option: %s*"
                                      (custom-unlispify-tag-name basevar)))
        (unless (eq? symbol basevar)
          (message "`~a' is an alias for `~a'" symbol basevar))))

    (define-alias customize-variable customize-option)

    (define-command (customize-option-other-window symbol)
      "Customize SYMBOL, which must be a user option.
Show the buffer in another window, but don't select it."
      (interactive (custom-variable-prompt))
      (unless symbol
        (error "No variable specified"))
      (let ((basevar (%custom-indirect-variable symbol)))
        (custom-buffer-create-other-window
         (list (list basevar 'custom-variable))
         (format "*Customize Option: %s*" (custom-unlispify-tag-name basevar)))
        (unless (eq? symbol basevar)
          (message "`~a' is an alias for `~a'" symbol basevar))))

    (define-alias customize-variable-other-window
      customize-option-other-window)


    (define (custom-quote sexp)
      "Quote SEXP iff it is not self quoting."
      ;; `cus-edit.el:1293'.  The self-quoting test is the C's list of
      ;; types; a Scheme *procedure* is not one of them, so a procedure
      ;; value is quoted like any other non-self-quoting object - which
      ;; is Emacs's answer for a compiled function value too.
      ;;--------------------------------------------------------------
      (if (or (eq? sexp #t)
              (eq? sexp #f)
              (keywordp sexp)
              (and (pair? sexp) (eq? (car sexp) 'lambda))
              (string? sexp)
              (number? sexp)
              (vector? sexp)
              (char? sexp)
              (char-table? sexp))
          sexp
          (list 'quote sexp)))

    (define (customize-set-variable variable value . rest)
      "Set the default for VARIABLE to VALUE, and return VALUE.
VALUE is a Lisp object.

If VARIABLE has a `custom-set' property, that is used for setting
VARIABLE, otherwise `set-default' is used."
      ;; `cus-edit.el:1046'.
      ;;
      ;; The `:set' functions this tree keeps are two-argument
      ;; procedures taking (SYMBOL VALUE) - the same call the
      ;; `custom-initialize-*' functions make - and `set-default'
      ;; (`data.c`) has that shape too.
      ;;--------------------------------------------------------------
      (let ((comment (and (pair? rest) (car rest))))
        ;; `custom-load-symbol`: no `custom-autoload` here; see the
        ;; library header.
        (custom-push-theme 'theme-value variable 'user 'set
                           (custom-quote value))
        ((or (get variable 'custom-set)
             (get variable 'custom-writer)
             set-default)
         variable value)
        (put variable 'customized-value (list (custom-quote value)))
        ;; Emacs's `(string= comment "")' is nil for a nil COMMENT;
        ;; Scheme's `string=?' would signal, so the type test is explicit.
        (cond ((and (string? comment) (string=? comment ""))
               (put variable 'variable-comment #f)
               (put variable 'customized-variable-comment #f))
              (comment
               (put variable 'variable-comment comment)
               (put variable 'customized-variable-comment comment)))
        value))

    ;;----------------------------------------------------------------
    ;; `setopt` and the other session setters - `cus-edit.el:1076-1170'
    ;;
    ;; These sit after `customize-set-variable` although the C's
    ;; `cus-edit.el` puts them before it (the file's own order is
    ;; customize-set-variable, setopt, setopt-local, customize-save-
    ;; variable, customize-toggle-option); the tree keeps the setters
    ;; together, as the section comment says.
    ;;----------------------------------------------------------------

    (define (%custom-default-value symbol)
      ;; Emacs's `(funcall (or (get symbol 'custom-get)
      ;; #'default-value) symbol)`. A `define-custom` variable's value is
      ;; its parameter's, read through the recorded reader; a plain
      ;; symbol's is `data.c`'s default value.
      ;;--------------------------------------------------------------
      (let ((getter (or (get symbol 'custom-get) (get symbol 'custom-reader))))
        (if getter (getter symbol) (default-value symbol))))

    (define (%custom-set-default-value symbol value)
      ;; Emacs's `(funcall (or (get symbol 'custom-set) #'set-default)
      ;; symbol value)`, with the parameter writer in place of the plain
      ;; setter for a `define-custom` variable. Answers VALUE: a
      ;; parameter's setter answers its OLD value here, and `setopt`'s
      ;; contract is to return the value it set.
      ;;--------------------------------------------------------------
      (let ((setter (or (get symbol 'custom-set) (get symbol 'custom-writer))))
        (if setter
            (setter symbol value)
            (set-default symbol value))
        value))

    (define (setopt--set variable value)
      ;; GNU Emacs's `setopt--set' (`cus-edit.el:1102`): set VARIABLE to
      ;; VALUE for this session, warning if the type does not match.
      ;;
      ;; "If `custom-declare-variable' has not run yet.  Postpone the
      ;; check." - the C pushes to `custom-check-values'; nothing here
      ;; later reads that list, as the declaration runs during load.
      ;;--------------------------------------------------------------
      (let ((symbol (%custom-variable-name variable)))
        ;; "Load the library that declares it, if it has not run yet."
        ;; (`cus-edit.el:1063' and `:1161' are the two `custom-load-symbol`
        ;; calls this mirrors.)
        (custom-load-symbol symbol)
        (let ((type (get symbol 'custom-type)))
          (cond ((not (or type (get symbol 'standard-value)))
                 (put symbol 'custom-check-values
                      (cons value (or (get symbol 'custom-check-values) '()))))
                ((not (widget-apply (widget-convert type) ':match value))
                 (warn "Value does not match %S's type `%S': %S"
                       symbol type value))))
        (%custom-set-default-value symbol value)))

    (define-syntax setopt
      ;; "Set VARIABLE/VALUE pairs, and return the final VALUE. This is
      ;; like `setq', but is meant for user options instead of plain
      ;; variables. This means that `setopt' will execute any
      ;; `custom-set' form associated with VARIABLE." The type warning
      ;; is `setopt--set`'s. A macro's docstring has no reader here, so
      ;; the C's text is this comment.
      (syntax-rules ()
        ((_) #f)
        ((_ variable value)
         (setopt--set 'variable value))
        ((_ variable value rest ...)
         (begin
           (setopt--set 'variable value)
           (setopt rest ...)))))

    (define-custom setopt-local-type-mismatch #f
      "Behavior of `setopt-local` if value's type doesn't match its definition.
If nil, emit a warning, but accept the mismatched value.
If the symbol `accept', ignore type mismatch warning and assign the value.
If the symbol `discard', ignore warning and discard the mismatched value.
If any other non-nil value, prompt whether to accept or discard the value.
Note: Accepting mismatched values may result in unexpected behavior."
      :type '(choice (const :tag "Emit a warning and accept the type value" nil)
                     (const :tag "Prompt to accept or discard the value" t)
                     (const :tag "Ignore the warning and accept the value" accept)
                     (const :tag "Ignore the warning and discard the value" discard))
      :version "32.1"
      :safe symbol?
      :group 'customize)

    (define (setopt--set-local variable value)
      ;; GNU Emacs's `setopt--set-local' (`cus-edit.el:1146`): "Set a
      ;; buffer local VARIABLE to VALUE. Consult
      ;; `setopt-local-type-mismatch'."
      ;;
      ;; **The local writer is the tree's accessor pair**, found by
      ;; `custom-local-setter`; see that function for why an option that
      ;; is only a parameter cannot be set per buffer. Emacs's setter
      ;; call with a `'buffer-local` argument is not made: the setters
      ;; this tree records are two-argument procedures, and calling one
      ;; with an extra argument would change nothing but produce an
      ;; error.
      ;;--------------------------------------------------------------
      (let* ((symbol (%custom-variable-name variable))
             (type (get symbol 'custom-type))
             (accept #t))
        (custom-load-symbol symbol)
        (when type
          (unless (widget-apply (widget-convert type) ':match value)
            (let ((msg (format "Value does not match %S's type `%S': %S"
                               symbol type value)))
              (cond ((eq? (setopt-local-type-mismatch) 'accept) #f)
                    ((eq? (setopt-local-type-mismatch) 'discard)
                     (set! accept #f))
                    ((setopt-local-type-mismatch)
                     (set! accept
                           (eqv? #\a
                                 (car (read-multiple-choice
                                       msg
                                       '((#\a "accept" "Accept")
                                         (#\d "discard" "Discard")))))))
                    (else (warn "~a" msg))))))
        (when accept
          (let ((local (custom-local-setter symbol)))
            (if local
                (local value)
                (begin
                  (warn "The setter of %S lacks support for setopt-local"
                        symbol)
                  (error "Buffer-local customization is not supported for ~a"
                         symbol)))))
        value))

    (define-syntax setopt-local
      ;; "Set buffer local VARIABLE/VALUE pairs ... Unlike `setopt',
      ;; `setopt-local' does not affect a user option's global value."
      ;; See `setopt` for why the docstring is a comment.
      (syntax-rules ()
        ((_) #f)
        ((_ variable value)
         (setopt--set-local 'variable value))
        ((_ variable value rest ...)
         (begin
           (setopt--set-local 'variable value)
           (setopt-local rest ...)))))

    (define-command (customize-toggle-option symbol)
      "Toggle the value of boolean option SYMBOL for this session."
      ;; `cus-edit.el:1342`.
      ;;
      ;; Emacs collects the boolean options with `mapatoms`; this tree
      ;; walks `custom-variable-names`. `symbol-at-point`'s simple arm is
      ;; `variable-at-point` with ANY-SYMBOL, so a name at point is
      ;; offered even when it is not customizable.
      ;;--------------------------------------------------------------
      (interactive
       (let ((default (variable-at-point #t)))
         (list (string->symbol
                (completing-read
                 "Toggle boolean option: "
                 (let loop ((rest custom-variable-names) (out '()))
                   (cond ((null? rest) (reverse out))
                         ((and (symbol? (car rest))
                               (eq? (get (%custom-variable-name (car rest))
                                         'custom-type)
                                    'boolean))
                          (loop (cdr rest) (cons (car rest) out)))
                         (else (loop (cdr rest) out))))
                 #f #f #f #f
                 (and (symbol? default) (symbol->string default)))))))
      (let* ((symbol (%custom-variable-name symbol))
             (setter (get symbol 'custom-set))
             (getter (or (get symbol 'custom-get)
                         (get symbol 'custom-reader)))
             (value (if getter
                        (getter symbol)
                        (if (default-boundp symbol)
                            (default-value symbol)
                            (error "`%s' is not bound" symbol))))
             (type (get symbol 'custom-type)))
        (cond ((eq? type 'boolean) #f)
              ((and (not type)
                    (yes-or-no-p
                     (format "`%s' doesn't have a type, and has the value %S.  Proceed to toggle?"
                             symbol value)))
               #f)
              ((yes-or-no-p
                (format "`%s' is of type %s, and has the value %S.  Proceed to toggle?"
                        symbol type value))
               #f)
              (else (error "Abort toggling of option `%s'" symbol)))
        (let* ((new (not (or (not value) (null? value))))
               (result (%custom-set-default-value symbol new)))
          (message "%s user options `%s'."
                   (if (or setter result) "Enabled" "Disabled")
                   symbol))))

    (define-alias toggle-option customize-toggle-option)

    (define (customize-mark-to-save symbol)
      ;; GNU Emacs's `customize-mark-to-save' (`custom.el:797`): "Mark
      ;; SYMBOL for later saving."
      ;;
      ;; **A placement departure**: `custom.el`'s function, here because
      ;; it needs `custom-quote`, which this library owns. The getter is
      ;; the tree\'s `%custom-default-value` - Emacs reads `default-value`
      ;; (a `define-custom` option is a parameter here) - and the
      ;; standard value is compared through `custom--standard-value-p`,
      ;; which answers nil for a variable with no `standard-value`.
      ;;--------------------------------------------------------------
      (let ((symbol (%custom-variable-name symbol)))
        ;; The C's first statement, before the value is read: an
        ;; autoloaded option must exist before its default can be.
        (custom-load-symbol symbol)
        (let* ((getter (or (get symbol 'custom-get)
                           (get symbol 'custom-reader)))
               (value (if getter (getter symbol) (default-value symbol)))
               (saved (get symbol 'saved-value))
               (comment (get symbol 'customized-variable-comment)))
          ;; Emacs's `(put symbol 'saved-value (unless ... (list ...)))':
          ;; `unless` here answers the *unspecified* value when the test
          ;; holds, which is true and not nil, so the property would
          ;; look set for ever and `customize-mark-to-save` would keep
          ;; answering "changed". Written out with the nil branch.
          (put symbol 'saved-value
               (if (custom--standard-value-p symbol value)
                   #f
                   (list (custom-quote value))))
          (put symbol 'customized-value #f)
          (when comment
            (put symbol 'saved-variable-comment comment))
          (not (equal? saved (get symbol 'saved-value))))))

    (define (customize-mark-as-set symbol)
      ;; GNU Emacs's `customize-mark-as-set' (`custom.el:823`): "Mark
      ;; current value of SYMBOL as being set from customize."
      ;;--------------------------------------------------------------
      (let ((symbol (%custom-variable-name symbol)))
        (custom-load-symbol symbol)
        (let* ((getter (or (get symbol 'custom-get)
                           (get symbol 'custom-reader)))
               (value (if getter (getter symbol) (default-value symbol)))
               (customized (get symbol 'customized-value))
               (old (or (get symbol 'saved-value)
                        (get symbol 'standard-value))))
          (if (not (and old
                        (equal? value (ignore-errors (%custom-eval (car old))))))
              (begin
                (put symbol 'customized-value (list (custom-quote value)))
                (custom-push-theme 'theme-value symbol 'user 'set
                                   (custom-quote value)))
              (begin
                (custom-push-theme 'theme-value symbol 'user
                                   (if (get symbol 'saved-value) 'set 'reset)
                                   (custom-quote value))
                (put symbol 'customized-value #f)))
          (not (equal? customized (get symbol 'customized-value))))))

    (define (custom-note-var-changed variable)
      "Inform Custom that VARIABLE has been set (changed).
VARIABLE is a symbol that names a user option.
The result is that the change is treated as having been made through Custom."
      ;; GNU Emacs's `custom-note-var-changed' (`custom.el:708`); placed
      ;; here for `custom-quote`, as `customize-mark-to-save` is.
      ;;--------------------------------------------------------------
      (let* ((symbol (%custom-variable-name variable))
             (getter (or (get symbol 'custom-get)
                         (get symbol 'custom-reader)))
             (value (if getter (getter symbol) (default-value symbol))))
        (put symbol 'customized-value (list (custom-quote value)))))

    ;; The `custom-local-buffer` seam: `custom-set-default`'s local arm
    ;; needs a buffer and the local writer, both here (`with-current-
    ;; buffer` is this library's, via `buffer.scm`).
    (*custom-set-local-function*
     (lambda (variable value)
       (if (*custom-local-buffer*)
           (with-current-buffer (*custom-local-buffer*)
             (let ((setter (custom-local-setter variable)))
               (if setter
                   (setter value)
                   (error "Buffer-local customization is not supported for ~a"
                          variable))))
           #f)))

    ;; `*custom-file-function*` is defined near the top of the file, where
    ;; the load-time menu forms that read it can find it (a placement
    ;; departure; see the comment there).

    (define *custom-save-all-function* #f)
    ;; ^ GNU Emacs's `custom-save-all` (`cus-edit.el:5084`). Installed
    ;; with the custom-file writer.

    (define (customize-save-variable variable value . rest)
      "Set the default for VARIABLE to VALUE, and save it for future sessions.
Return VALUE.

If VARIABLE has a `custom-set' property, that is used for setting
VARIABLE, otherwise `set-default' is used.

If VARIABLE has a `variable-interactive' property, that is used as if
it were the arg to `interactive' (which see) to interactively read the value.

If VARIABLE has a `custom-type' property, it must be a widget and the
`:prompt-value' property of that widget will be used for reading the value.

If given a prefix (or a COMMENT argument), also prompt for a comment."
      ;; `cus-edit.el:1197'. **Without a custom-file writer the value is
      ;; saved for this session only** - see the library header; the
      ;; `saved-value' is still recorded, which is what the
      ;; `custom-initialize-*' functions read.
      ;;--------------------------------------------------------------
      (let ((comment (and (pair? rest) (car rest))))
        ;; The interactive spec is not carried (the header), so the
        ;; `custom-prompt-variable' half has no caller.
        ((or (get variable 'custom-set)
             (get variable 'custom-writer)
             set-default)
         variable value)
        (put variable 'saved-value (list (custom-quote value)))
        (custom-push-theme 'theme-value variable 'user 'set
                           (custom-quote value))
        (cond ((and (string? comment) (string=? comment ""))
               (put variable 'variable-comment #f)
               (put variable 'saved-variable-comment #f))
              (comment
               (put variable 'variable-comment comment)
               (put variable 'saved-variable-comment comment)))
        (put variable 'customized-value #f)
        (put variable 'customized-variable-comment #f)
        (if (custom-file-name #t)
            (custom-save-all)
            (begin
              (message "Setting `%s' temporarily since \"emacs -q\" would overwrite customizations"
                       variable)
              ;; Emacs's `(set variable value)' - the plain setter, not
              ;; the `custom-set' property, which the first line of this
              ;; function has already run.
              (if (custom--bound? variable)
                  ((custom--setter variable) variable value)
                  (set-default variable value))))
        value))

    ;;----------------------------------------------------------------
    ;; The changed/unsaved/saved/rogue and apropos commands
    ;; (`cus-edit.el:1393'-`:1720')
    ;;----------------------------------------------------------------
    ;;
    ;; **The obarray is the registries.** Emacs `mapatoms` here is a
    ;; walk of `custom-variable-names`, `face-list` and
    ;; `custom-group-names` - the three lists this tree keeps in its
    ;; place (see `custom.scm`'s registry comments). An obarray has one
    ;; entry per symbol while the three lists can name the same symbol
    ;; twice, so each walk dedups first; and every one of these commands
    ;; sorts its findings before display, so the differing enumeration
    ;; order is not visible.
    ;;
    ;; **`custom-versions-load-alist` and `custom-load-symbol` are not
    ;; carried**: Emacs uses them to load the libraries whose `:version`
    ;; data lives in a generated `cus-load.el`; this tree has no
    ;; loaddefs and every option's `:version` is on the symbol by the
    ;; time its library has loaded, which is the state this scan reads.
    ;; The scan itself is Emacs's.

    (define customize-changed-options-previous-release "31.1")
    ;; ^ GITE's source (`cus-edit.el:1393'), a `defvar', not a
    ;; defcustom - the installed 31.1 binary says "30.2", and the source
    ;; is this tree's reference (AGENTS.md). It is a plain variable, as
    ;; there; a package `setq`s it, and the self-assignment keeps the
    ;; compiler from folding that write away.
    (set! customize-changed-options-previous-release
          customize-changed-options-previous-release)

    (define customize-package-emacs-version-alist '())
    ;; ^ `cus-edit.el:1398', a `defvar` whose default is nil (measured
    ;; on the installed 31.1 too). A package updates it.
    (set! customize-package-emacs-version-alist
          customize-package-emacs-version-alist)

    (define (set!customize-package-emacs-version-alist value)
      ;; The setter other libraries need for Emacs's
      ;; `(add-to-list 'customize-package-emacs-version-alist ...)':
      ;; this tree has no `symbol-value`, so a cross-library write to a
      ;; plain variable goes through its setter.
      (set! customize-package-emacs-version-alist value))

    (define (customize-version-lessp version1 version2)
      ;; GNU Emacs's `customize-version-lessp' (`cus-edit.el:1523'):
      ;; compare two version strings by major then minor number. Emacs's
      ;; own comment: "Why are the versions strings, and given that they
      ;; are, why aren't they converted to numbers and compared as such
      ;; here? -- fx"
      ;;--------------------------------------------------------------
      ;; In case someone made a mistake and left out the quotes in the
      ;; `:version' value.
      (when (number? version2)
        (set! version2 (prin1-to-string version2)))
      (string-match "\\([0-9]+\\)\\(\\.\\([0-9]+\\)\\)?" version1)
      (let ((major1 (read (open-input-string
                            (or (match-string 1 version1) "0"))))
            (minor1 (read (open-input-string
                            (or (match-string 3 version1) "0")))))
        (string-match "\\([0-9]+\\)\\(\\.\\([0-9]+\\)\\)?" version2)
        (let ((major2 (read (open-input-string
                              (or (match-string 1 version2) "0"))))
              (minor2 (read (open-input-string
                              (or (match-string 3 version2) "0")))))
          (or (< major1 major2)
              (and (= major1 major2)
                   (< minor1 minor2))))))

    (define (customize-package-emacs-version symbol package-version)
      ;; GNU Emacs's `customize-package-emacs-version' (`cus-edit.el:1493'):
      ;; "Return the Emacs version in which SYMBOL's meaning last
      ;; changed." Emacs uses `message' rather than `error' "since we
      ;; want users to be able to see the rest of the symbols even if a
      ;; package author has botched things up".
      ;;--------------------------------------------------------------
      (let ((package-versions
             (and (or (null? package-version) (pair? package-version))
                  (assq (car package-version)
                        customize-package-emacs-version-alist))))
        (cond
         ((not (or (null? package-version) (pair? package-version)))
          (message "Invalid package-version value for %s" symbol)
          #f)
         (package-versions
          (let ((emacs-version
                 (assoc (cdr package-version) package-versions)))
            (unless emacs-version
              (message "%s version %s not found in %s" symbol
                       (cdr package-version)
                       "customize-package-emacs-version-alist"))
            (and emacs-version (cdr emacs-version))))
         (else
          (message "Package %s version %s lists no corresponding Emacs version"
                   (car package-version) (cdr package-version))
          #f))))

    (define-command (customize-changed . rest)
      "Customize all settings whose meanings have changed in Emacs itself.
This includes new user options and faces, and new customization
groups, as well as older options and faces whose meanings or
default values have changed since the previous major Emacs
release.

With argument SINCE-VERSION (a string), customize all settings
that were added or redefined since that version."
      (interactive
       (list
        (read-from-minibuffer
         (format-prompt "Customize options changed, since version"
                        customize-changed-options-previous-release))))
      (let ((since-version (and (pair? rest) (car rest))))
        (if (equal? since-version "")
            (set! since-version #f)
            (unless (guard (e (#t #f))
                      (number? (read (open-input-string since-version))))
              ;; Emacs's `(signal 'wrong-type-argument (list 'numberp
              ;; SINCE-VERSION))'.
              (error "Wrong type argument: numberp, ~s" since-version)))
        (unless since-version
          (set! since-version customize-changed-options-previous-release))
        ;; Emacs loads `custom-versions-load-alist' here; see the header
        ;; of this section for why the scan below is enough.
        (let ((found '()))
          (for-each
           (lambda (symbol)
             (let* ((package-version (get symbol 'custom-package-version))
                    (version (or (and package-version
                                      (customize-package-emacs-version
                                       symbol package-version))
                                 (get symbol 'custom-version))))
               (when version
                 (when (customize-version-lessp since-version version)
                   (when (or (get symbol 'custom-group)
                             (get symbol 'group-documentation))
                     (set! found (cons (list symbol 'custom-group) found)))
                   (when (custom-variable-p symbol)
                     (set! found (cons (list symbol 'custom-variable) found)))
                   (when (facep symbol)
                     (set! found (cons (list symbol 'custom-face) found)))))))
           (delete-dups (append custom-variable-names
                                (face-list)
                                custom-group-names)))
          (if (pair? found)
              (custom-buffer-create
               (custom--filter-obsolete-variables
                (custom-sort-items found #t 'first))
               "*Customize Changed Options*")
              (user-error "No user option defaults have been changed since Emacs ~a"
                          since-version)))))

    (define (custom-unsaved-options)
      ;; GNU Emacs's `custom-unsaved-options' (`cus-edit.el:1586'):
      ;; "List of options and faces set in this session but not saved.
      ;; Each entry is of the form (SYMBOL TYPE), where TYPE is one of
      ;; the symbols `custom-face' or `custom-variable'."
      ;;--------------------------------------------------------------
      (let ((found '()))
        (for-each
         (lambda (symbol)
           (when (or (%custom-nonnil (get symbol 'customized-face))
                     (%custom-nonnil (get symbol 'customized-face-comment)))
             (set! found (cons (list symbol 'custom-face) found)))
           (when (or (%custom-nonnil (get symbol 'customized-value))
                     (%custom-nonnil (get symbol 'customized-variable-comment)))
             (set! found (cons (list symbol 'custom-variable) found))))
         (delete-dups (append (face-list) custom-variable-names)))
        found))

    (define-command (customize-unsaved)
      "Customize all options and faces set in this session but not saved."
      (interactive '())
      (let ((found (custom-unsaved-options)))
        (if (null? found)
            (error "No user options are set but unsaved")
            (custom-buffer-create (custom-sort-items found #t #f)
                                  "*Customize Unsaved*"))))

    (define-alias customize-customized customize-unsaved)
    ;; ^ GNU Emacs's `(defalias 'customize-customized 'customize-unsaved)'.

    (define-command (customize-rogue)
      "Customize all user variables modified outside customize."
      (interactive '())
      (let ((found '()))
        (for-each
         (lambda (symbol)
           (let ((cval (or (get symbol 'customized-value)
                           (get symbol 'saved-value)
                           (get symbol 'standard-value))))
             (when (and (%custom-nonnil cval) ; Declared with defcustom.
                        (%custom-default-boundp symbol) ; Has a value.
                        ;; Which does not match customize.
                        (not (equal? (%custom-eval (car cval))
                                     (%custom-variable-get symbol))))
               (set! found (cons (list symbol 'custom-variable) found)))))
         custom-variable-names)
        (if (null? found)
            (user-error "No rogue user options")
            (custom-buffer-create (custom-sort-items found #t #f)
                                  "*Customize Rogue*"))))

    (define-command (customize-saved)
      "Customize all saved options and faces."
      (interactive '())
      (let ((found '()))
        (for-each
         (lambda (symbol)
           (when (or (%custom-nonnil (get symbol 'saved-face))
                     (%custom-nonnil (get symbol 'saved-face-comment)))
             (set! found (cons (list symbol 'custom-face) found))))
         (face-list))
        (for-each
         (lambda (symbol)
           (when (or (%custom-nonnil (get symbol 'saved-value))
                     (%custom-nonnil (get symbol 'saved-variable-comment)))
             (set! found (cons (list symbol 'custom-variable) found))))
         custom-variable-names)
        (if (null? found)
            (user-error "No saved user options")
            (custom-buffer-create (custom-sort-items found #t #f)
                                  "*Customize Saved*"))))

    (define-command (customize-apropos pattern . rest)
      "Customize loaded options, faces and groups matching PATTERN.
PATTERN can be a word, a list of words (separated by spaces),
or a regexp (using some regexp special characters).  If it is a word,
search for matches for that word as a substring.  If it is a list of
words, search for matches for any two (or more) of those words.

If TYPE is `options', include only options.
If TYPE is `faces', include only faces.
If TYPE is `groups', include only groups."
      (interactive (list (apropos-read-pattern "symbol") #f))
      (let ((type (and (pair? rest) (car rest)))
            (faces (face-list))
            (found '()))
        (when (or (not type) (null? type))
          (set! type #f))
        (unless (or (not type) (memq type '(options faces groups)))
          (error "Invalid setting type ~a" (symbol-name type)))
        ;; "Sets apropos-regexp by side-effect: Yuck!"
        (apropos-parse-pattern pattern)
        (let ((want-groups (or (not type) (eq? type 'groups)))
              (want-faces (or (not type) (eq? type 'faces)))
              (want-options (or (not type) (eq? type 'options))))
          (for-each
           (lambda (symbol)
             (when (string-match-p apropos-regexp (symbol-name symbol))
               (when (and want-groups (get symbol 'custom-group))
                 (set! found (cons (list symbol 'custom-group) found)))
               (when (and want-faces (memq symbol faces))
                 (set! found (cons (list symbol 'custom-face) found)))
               (when (and want-options (custom-variable-p symbol))
                 (set! found (cons (list symbol 'custom-variable) found)))))
           (delete-dups (append custom-group-names
                                faces
                                custom-variable-names))))
        (unless (pair? found)
          (error "No customizable ~a matching ~a"
                 (if (not type)
                     "group, face, or option"
                     (symbol-name type))
                 pattern))
        (custom-buffer-create
         (custom--filter-obsolete-variables
          (custom-sort-items found #t (custom-buffer-order-groups)))
         "*Customize Apropos*")))

    (define-command (customize-apropos-options regexp . rest)
      "Customize all loaded customizable options matching REGEXP."
      (interactive (list (apropos-read-pattern "options")))
      (customize-apropos regexp 'options))

    (define-command (customize-apropos-faces regexp . rest)
      "Customize all loaded faces matching REGEXP."
      (interactive (list (apropos-read-pattern "faces")))
      (customize-apropos regexp 'faces))

    (define-command (customize-apropos-groups regexp . rest)
      "Customize all loaded groups matching REGEXP."
      (interactive (list (apropos-read-pattern "groups")))
      (customize-apropos regexp 'groups))

    ;;----------------------------------------------------------------
    ;; The face commands (`cus-edit.el:1542'-`:1585')
    ;;----------------------------------------------------------------

    (define-command (customize-face face . rest)
      "Customize FACE, which should be a face name or nil.
If FACE is nil, customize all faces.  If FACE is actually a
face-alias, customize the face it is aliased to.

If OTHER-WINDOW is non-nil, display in another window.

Interactively, when point is on text which has a face specified,
suggest to customize that face, if it's customizable."
      (interactive
       (list (read-face-name "Customize face"
                             (or (face-at-point #t #t) "all faces")
                             #t)))
      (let ((other-window (and (pair? rest) (car rest))))
        (if (or (not face) (null? face) (equal? face ""))
            (set! face (face-list)))
        (if (and (pair? face) (not (pair? (cdr face))))
            (set! face (car face)))
        (let ((display-fun (if other-window
                               custom-buffer-create-other-window
                               custom-buffer-create)))
          (if (pair? face)
              (display-fun
               (custom-sort-items
                (map (lambda (s) (list s 'custom-face)) face)
                #t #f)
               "*Customize Faces*")
              ;; If FACE is actually an alias, customize the face it is
              ;; aliased to.
              (begin
                (if (get face 'face-alias)
                    (set! face (get face 'face-alias)))
                (unless (facep face)
                  (user-error "Invalid face ~s" face))
                (display-fun
                 (list (list face 'custom-face))
                 (format "*Customize Face: %s*"
                         (custom-unlispify-tag-name face))))))))

    (define-command (customize-face-other-window face)
      "Show customization buffer for face FACE in other window.
If FACE is actually a face-alias, customize the face it is aliased to.

Interactively, when point is on text which has a face specified,
suggest to customize that face, if it's customizable."
      (interactive
       (list (read-face-name "Customize face"
                             (or (face-at-point #t #t) "all faces")
                             #t)))
      (customize-face face #t))

    ;;----------------------------------------------------------------
    ;; The `custom-face-edit' and `custom-display' Widgets
    ;; (`cus-edit.el:3571'-`:3809')
    ;;----------------------------------------------------------------

    (define-widget 'custom-face-edit 'checklist
      "Widget for editing face attributes.
The following properties have special meanings for this widget:

:value is a plist of face attributes.

:default-face-attributes, if non-nil, is a plist of defaults for
face attributes (as specified by a `default' defface entry)."
      ':format "%v"
      ':extra-offset 3
      ':button-args '(:help-echo "Control whether this attribute has any effect.")
      ':value-to-internal 'custom-face-edit-fix-value
      ':match (lambda (widget value)
                (widget-checklist-match
                 widget (custom-face-edit-fix-value widget value)))
      ':value-create 'custom-face-edit-value-create
      ':convert-widget 'custom-face-edit-convert-widget
      ':args (map (lambda (att)
                    (list 'group ':inline #t
                          ':format "%v"
                          ':sibling-args
                          (widget-get (nth 1 att) ':sibling-args)
                          (list 'const ':format "" ':value (nth 0 att))
                          (nth 1 att)))
                  custom-face-attributes))

    (define (%custom-listp x)
      ;; Elisp's `listp`: a cons or nil. This tree's nil is `#f` as well
      ;; as `'()`, so both are accepted.
      (or (not x) (null? x) (pair? x)))

    (define (custom-face-edit-value-create widget)
      (let* ((alist (widget-checklist-match-find
                     widget (widget-get widget ':value)))
             (args (widget-get widget ':args))
             (show-all (widget-get widget ':show-all-attributes))
             (buttons (or (widget-get widget ':buttons) '()))
             (defaults (widget-checklist-match-find
                        widget
                        (widget-get widget ':default-face-attributes)))
             (entry #f))
        (unless (looking-back "^ *" (line-beginning-position))
          (insert "\n"))
        (insert-char #\space (widget-get widget ':extra-offset))
        (if (or alist defaults show-all)
            (for-each
             (lambda (prop)
               (set! entry (or (and (%custom-listp alist) (assq prop alist))
                               (and (%custom-listp defaults)
                                    (assq prop defaults))))
               ;; An attribute with neither a value nor a default is
               ;; simply not shown (Emacs's `(if (or entry show-all) ...)'
               ;; has no else arm); the placeholder below appears only
               ;; when there is nothing at all to show.
               (if (or entry show-all)
                   (widget-checklist-add-item widget prop entry)))
             args)
            (begin
              (insert (propertize "-- Empty face --" 'face 'shadow))
              (insert "\n")))
        (let ((indent (widget-get widget ':indent)))
          (if indent (insert-char #\space indent)))
        (set! buttons
              (cons (widget-create-child-and-convert
                     widget 'visibility
                     ':help-echo "Show or hide all face attributes."
                     ':button-face 'custom-visibility
                     ':pressed-face 'custom-visibility
                     ':mouse-face 'highlight
                     ':on "Hide Unused Attributes"
                     ':off "Show All Attributes"
                     ':on-glyph #f ':off-glyph #f
                     ':always-active #t
                     ':action 'custom-face-edit-value-visibility-action
                     show-all)
                    buttons))
        (insert "\n")
        (widget-put widget ':buttons buttons)
        (widget-put widget ':children
                    (nreverse (or (widget-get widget ':children) '())))))

    (define (custom-face-edit-value-visibility-action widget . ignore)
      ;; Toggle hiding of face attributes.
      (let ((parent (widget-get widget ':parent)))
        (widget-put parent ':show-all-attributes
                    (not (widget-get parent ':show-all-attributes)))
        (custom-redraw parent)))

    (define (custom-face-edit-fix-value widget value)
      "Ignoring WIDGET, convert :bold and :italic in VALUE to new form.
Also change :reverse-video to :inverse-video."
      (custom-fix-face-spec value))

    (define (custom-face-edit-convert-widget widget)
      "Convert :args as widget types in WIDGET."
      (widget-put
       widget
       ':args (map (lambda (arg)
                     (widget-convert arg
                                     ':deactivate 'custom-face-edit-deactivate
                                     ':activate 'custom-face-edit-activate
                                     ':delete 'custom-face-edit-delete))
                   (widget-get widget ':args)))
      widget)

    ;; `widget-convert` below runs the `:convert-widget` method *now*, so
    ;; it has to be in the registry before the converted object is made
    ;; (the rest are registered at the end of the section).
    (widget-register-function! 'custom-face-edit-convert-widget
                               custom-face-edit-convert-widget)

    ;; Emacs has a *variable* `custom-face-edit` next to the widget type;
    ;; a Lisp-1 cannot, so the converted object carries `-widget`.
    (define %custom-face-edit-widget (widget-convert 'custom-face-edit))

    (define (custom-face-edit-deactivate widget)
      "Make face widget WIDGET inactive for user modifications."
      (unless (widget-get widget ':inactive)
        (let ((tag (custom-face-edit-attribute-tag widget))
              (from (copy-marker (widget-get widget ':from)))
              (value (widget-value widget)))
          (parameterize ((*inhibit-read-only* #t)
                         (*inhibit-modification-hooks* #t))
            (save-excursion
              (goto-char from)
              (widget-default-delete widget)
              (insert tag ": " (propertize "--" 'face 'shadow) "\n")
              (widget-put widget ':inactive
                          (cons value
                                (cons from
                                      (- (point)
                                         (marker-position from))))))))))

    (define (custom-face-edit-activate widget)
      "Make face widget WIDGET active for user modifications."
      (let ((inactive (widget-get widget ':inactive)))
        (parameterize ((*inhibit-read-only* #t)
                       (*inhibit-modification-hooks* #t))
          (when (pair? inactive)
            (save-excursion
              (goto-char (car (cdr inactive)))
              (delete-region (point)
                             (+ (point) (cdr (cdr inactive))))
              (widget-put widget ':inactive #f)
              (widget-apply widget ':create)
              (widget-value-set widget (car inactive))
              (widget-setup))))))

    (define (custom-face-edit-delete widget)
      "Remove WIDGET from the buffer."
      (let ((inactive (widget-get widget ':inactive)))
        (parameterize ((*inhibit-read-only* #t)
                       (*inhibit-modification-hooks* #t))
          (if (not inactive)
              ;; Widget is alive, we don't have to do anything special
              (widget-default-delete widget)
              ;; WIDGET is already deleted because we did so to
              ;; deactivate it; now just get rid of the label we put in
              ;; its place.
              (begin
                (delete-region (car (cdr inactive))
                               (+ (car (cdr inactive))
                                  (cdr (cdr inactive))))
                (widget-put widget ':inactive #f))))))

    (define (custom-face-edit-attribute-tag widget)
      "Return the first :tag property in WIDGET or one of its children."
      (let ((tag (widget-get widget ':tag)))
        (if (and tag (not (equal? tag "")))
            tag
            (let loop ((children (widget-get widget ':children)) (tag #f))
              (if (or tag (not (pair? children)))
                  tag
                  (loop (cdr children)
                        (custom-face-edit-attribute-tag (car children))))))))

    ;; The `custom-display' Widget.

    (define-widget 'custom-display 'menu-choice
      "Select a display type."
      ':tag "Display"
      ':value #t
      ':help-echo "Specify frames where the face attributes should be used."
      ':args
      '((const :tag "all" t)
        (const :tag "defaults" default)
        (checklist
         :tag "specific display"
         :offset 0
         :extra-offset 9
         :args ((group :sibling-args (:help-echo "\
Only match the specified window systems.")
                         (const :format "Type: " type)
                         (checklist :inline t
                                    :offset 0
                                    (const :format "Graphic "
                                           :sibling-args (:help-echo "\
Any graphics-capable display")
                                           graphic)
                                    (const :format "X "
                                           :sibling-args (:help-echo "\
The X11 Window System.")
                                           x)
                                    (const :format "W32 "
                                           :sibling-args (:help-echo "\
MS Windows.")
                                           w32)
                                    (const :format "NS "
                                           :sibling-args (:help-echo "\
GNUstep or Macintosh OS Cocoa interface.")
                                           ns)
                                    (const :format "PGTK "
                                           :sibling-args (:help-echo "\
Pure-GTK interface.")
                                           pgtk)
                                    (const :format "Haiku "
                                           :sibling-args (:help-echo "\
Haiku interface.")
                                           haiku)
                                    (const :format "Android "
                                           :sibling-args (:help-echo "\
Android interface.")
                                           android)
                                    (const :format "DOS "
                                           :sibling-args (:help-echo "\
Plain MS-DOS.")
                                           pc)
                                    (const :format "TTY%n"
                                           :sibling-args (:help-echo "\
Plain text terminals.")
                                           tty)))
                 (group :sibling-args (:help-echo "\
Only match the frames with the specified color support.")
                        (const :format "Class: " class)
                        (checklist :inline t
                                   :offset 0
                                   (const :format "Color "
                                          :sibling-args (:help-echo "\
Match color frames.")
                                          color)
                                   (const :format "Grayscale "
                                          :sibling-args (:help-echo "\
Match grayscale frames.")
                                          grayscale)
                                   (const :format "Monochrome%n"
                                          :sibling-args (:help-echo "\
Match frames with no color support.")
                                          mono)))
                 (group :sibling-args (:help-echo "\
The minimum number of colors the frame should support.")
                        (const :format "" min-colors)
                        (integer :tag "Minimum number of colors"))
                 (group :sibling-args (:help-echo "\
Only match frames with the specified intensity.")
                        (const :format "\
Background brightness: "
                               background)
                        (checklist :inline t
                                   :offset 0
                                   (const :format "Light "
                                          :sibling-args (:help-echo "\
Match frames with light backgrounds.")
                                          light)
                                   (const :format "Dark\n"
                                          :sibling-args (:help-echo "\
Match frames with dark backgrounds.")
                                          dark)))
                 (group :sibling-args (:help-echo "\
Only match frames that support the specified face attributes.")
                        (const :format "Supports attributes:" supports)
                        (custom-face-edit :inline t :format "%n%v"))))))

    ;;----------------------------------------------------------------
    ;; The `custom-face' Widget (`cus-edit.el:3811'-`:4451')
    ;;----------------------------------------------------------------

    (defface 'custom-face-tag
      '((#t :inherit custom-variable-tag))
      "Face used for face tags."
      ':group 'custom-faces)

    (define-custom custom-face-default-form 'selected
      "Default form of displaying face definition."
      :type '(choice (const all)
                     (const selected)
                     (const lisp))
      :group 'custom-buffer
      :version "20.3")

    (define (custom-face-documentation face)
      "Return documentation of FACE for use in Custom buffer."
      (let ((alias (get face 'face-alias))
            (obsolete (get face 'obsolete-face)))
        (concat (or (face-documentation face) "")
                (if (and alias obsolete)
                    (format "\nThis face is obsolete%s; use `%s' instead.\n"
                            (if (string? obsolete)
                                (format " since %s" obsolete)
                                "")
                            alias)
                    ""))))

    (define-widget 'custom-face 'custom
      "Widget for customizing a face.
The following properties have special meanings for this widget:

:value is the face name (a symbol).

:custom-form should be a symbol describing how to display and
  edit the face attributes---either `selected' (attributes for
  selected display only), `all' (all attributes), `lisp' (as a
  Lisp sexp), or `mismatch' (should not happen); if nil, use
  the return value of `custom-face-default-form'.

:custom-style describes the widget interface style; nil is the
  default style, while `simple' means a simpler interface that
  inhibits the magic custom-state widget.

:sample-indent, if non-nil, is the number of columns to which to
  indent the face sample (an integer).

:shown-value, if non-nil, is the face spec to display as the value
  of the widget, instead of the current face spec."
      ':sample-face 'custom-face-tag
      ':help-echo "Set or reset this face."
      ':documentation-property 'custom-face-documentation
      ':value-create 'custom-face-value-create
      ':action 'custom-face-action
      ':custom-category 'face
      ':custom-form #f
      ':custom-set 'custom-face-set
      ':custom-mark-to-save 'custom-face-mark-to-save
      ':custom-reset-current 'custom-redraw
      ':custom-reset-saved 'custom-face-reset-saved
      ':custom-reset-standard 'custom-face-reset-standard
      ':custom-mark-to-reset-standard 'custom-face-mark-to-reset-standard
      ':custom-standard-value 'custom-face-standard-value
      ':custom-state-set-and-redraw 'custom-face-state-set-and-redraw
      ':custom-menu 'custom-face-menu-create)

    (define-widget 'custom-face-all 'editable-list
      "An editable list of display specifications and attributes."
      ':entry-format "%i %d %v"
      ':insert-button-args '(:help-echo "Insert new display specification here.")
      ':append-button-args '(:help-echo "Append new display specification here.")
      ':delete-button-args '(:help-echo "Delete this display specification.")
      ':args '((group :format "%v" custom-display custom-face-edit)))

    ;; The same Lisp-1 split as `custom-face-edit`: the converted object
    ;; is `%custom-face-all-widget`.
    (define %custom-face-all-widget (widget-convert 'custom-face-all))

    (define (custom-filter-face-spec spec filter-index . rest)
      "Return a canonicalized version of SPEC.
FILTER-INDEX is the index in the entry for each attribute in
`custom-face-attributes' at which the appropriate filter function can be
found, and DEFAULT-FILTER is the filter to apply for attributes that
don't specify one."
      (let ((default-filter (and (pair? rest) (car rest))))
        (map (lambda (entry)
               ;; Filter a single face-spec entry
               (let* ((tests (car entry))
                      (unfiltered-attrs
                       ;; Handle both old- and new-style attribute syntax
                       (if (%custom-listp (car (cdr entry)))
                           (car (cdr entry))
                           (cdr entry)))
                      (filtered-attrs '()))
                 ;; Filter each face attribute
                 (let loop ((attrs unfiltered-attrs))
                   (when (pair? attrs)
                     (let* ((attr (car attrs))
                            (pre-filtered-value (and (pair? (cdr attrs))
                                                     (cadr attrs)))
                            (filter
                             (or (let ((a (assq attr custom-face-attributes)))
                                   (and a (nth filter-index a)))
                                 default-filter))
                            (filtered-value
                             (if filter
                                 (filter pre-filtered-value)
                                 pre-filtered-value)))
                       (set! filtered-attrs
                             (cons filtered-value filtered-attrs))
                       (set! filtered-attrs
                             (cons attr filtered-attrs))
                       (loop (cddr attrs)))))
                 (list tests filtered-attrs)))
             spec)))

    (define (custom-pre-filter-face-spec spec)
      "Return SPEC changed as necessary for editing by the face customization widget.
SPEC must be a full face spec."
      (custom-filter-face-spec spec 2))

    (define (custom-post-filter-face-spec spec)
      "Return the customized SPEC in a form suitable for setting the face."
      (custom-filter-face-spec spec 3))

    (define (custom-face-widget-to-spec widget)
      "Return a face spec corresponding to WIDGET.
WIDGET should be a `custom-face' widget."
      (unless (eq? (widget-type widget) 'custom-face)
        (error "Invalid widget"))
      (let ((child (car (or (widget-get widget ':children) '()))))
        (custom-post-filter-face-spec
         (if (eq? (widget-type child) 'custom-face-edit)
             (list (list 't (widget-value child)))
             (widget-value child)))))

    (define (custom-face-get-current-spec-unfiltered face)
      "Return the current spec for face FACE, without filtering it."
      (let* ((spec (or (get face 'customized-face)
                       (get face 'saved-face)
                       (face-defface-spec face)
                       ;; Attempt to construct it.
                       (list (list 't (custom-face-attributes-get
                                       face (selected-frame)))))))
        ;; If the user has changed this face in some other way,
        ;; edit it as the user has specified it.
        (if (not (face-spec-match-p face spec (selected-frame)))
            (set! spec (list (list 't (face-attr-construct face)))))
        spec))

    (define (custom-face-get-current-spec face)
      "Return the current spec for FACE, filtering it."
      (custom-pre-filter-face-spec (custom-face-get-current-spec-unfiltered face)))

    (define (custom-toggle-hide-face visibility-widget . ignore)
      "Toggle the visibility of a `custom-face' parent widget.
By default, this signals an error if the parent has unsaved
changes.  If the parent has a `simple' :custom-style property,
the present value is saved to its :shown-value property instead."
      (let ((widget (widget-get visibility-widget ':parent)))
        (unless (eq? (widget-type widget) 'custom-face)
          (error "Invalid widget type"))
        (custom-load-widget widget)
        (let ((state (widget-get widget ':custom-state)))
          (if (eq? state 'hidden)
              (widget-put widget ':custom-state 'unknown)
              ;; In normal interface, widget can't be hidden if modified.
              (begin
                (when (memq state '(invalid modified set))
                  (if (eq? (widget-get widget ':custom-style) 'simple)
                      (widget-put widget ':shown-value
                                  (custom-face-widget-to-spec widget))
                      (error "There are unsaved changes")))
                (widget-put widget ':documentation-shown #f)
                (widget-put widget ':custom-state 'hidden)))
          (custom-redraw widget)
          (widget-setup))))

    (define (%custom-find-face-definition face)
      ;; GNU Emacs's `find-face-definition' is `find-func.el`'s and is
      ;; not ported; the link says so instead of failing.
      (message "Finding a face definition is not ported (find-func.el): %s"
               face))

    (define (custom-face-value-create widget)
      "Create a list of the display specifications for WIDGET."
      (let* ((buttons (or (widget-get widget ':buttons) '()))
             (symbol (widget-get widget ':value))
             (tag (or (widget-get widget ':tag)
                      (prin1-to-string symbol)))
             (hiddenp (eq? (widget-get widget ':custom-state) 'hidden))
             (style (widget-get widget ':custom-style))
             (children '()))
        (if (eq? (custom-buffer-style) 'tree)
            ;; Draw a tree-style `custom-face' widget
            (begin
              (insert (or (widget-get widget ':custom-prefix) "")
                      (if (widget-get widget ':custom-last)
                          " `--- "
                          " |--- "))
              (set! buttons
                    (cons (widget-create-child-and-convert
                           widget 'custom-browse-face-tag)
                          buttons))
              (insert " " tag "\n")
              (widget-put widget ':buttons buttons))
            ;; Draw an ordinary `custom-face' widget
            (begin
              ;; Visibility indicator.
              (set! buttons
                    (cons (widget-create-child-and-convert
                           widget 'custom-visibility
                           ':help-echo "Hide or show this face."
                           ':on "Hide" ':off "Show"
                           ':on-glyph "down" ':off-glyph "right"
                           ':action 'custom-toggle-hide-face
                           (not hiddenp))
                          buttons))
              ;; Face name (tag).
              (insert " ")
              (set! buttons
                    (cons (widget-create-child-and-convert
                           widget 'face-link
                           ':button-face 'link
                           ':tag tag
                           ':action (lambda args
                                      (%custom-find-face-definition symbol)))
                          buttons))
              (insert
               (cond ((eq? (custom-buffer-style) 'face) " ")
                     ((string-match-p "face\\'" tag) ":")
                     (else " face: ")))
              ;; Face sample.
              (let ((sample-indent (widget-get widget ':sample-indent)))
                (and sample-indent
                     (<= (current-column) sample-indent)
                     (indent-to sample-indent)))
              (set! buttons
                    (cons (widget-create-child-and-convert
                           widget 'item
                           ':format "[%{%t%}]"
                           ':sample-face
                           (let ((spec (widget-get widget ':shown-value)))
                             (if spec (face-spec-choose spec) symbol))
                           ':tag "sample")
                          buttons))
              (insert "\n")
              ;; Magic.
              (unless (eq? (widget-get widget ':custom-style) 'simple)
                (let ((magic (widget-create-child-and-convert
                              widget 'custom-magic #f)))
                  (widget-put widget ':custom-magic magic)
                  (set! buttons (cons magic buttons))))
              ;; Update buttons.
              (widget-put widget ':buttons buttons)
              ;; Insert documentation.
              (unless (and hiddenp (eq? style 'simple))
                (widget-put widget ':documentation-indent 3)
                (widget-add-documentation-string-button
                 widget ':visibility-widget 'custom-visibility)
                ;; The comment field
                (unless hiddenp
                  (let ((comment-widget
                         (widget-create-child-and-convert
                          widget 'custom-comment
                          ':parent widget
                          ':value (or
                                   (and
                                    (widget-get widget ':comment-shown)
                                    (widget-value (widget-get widget ':comment-widget)))
                                   (get symbol 'face-comment)
                                   ""))))
                    (widget-put widget ':comment-widget comment-widget)
                    (set! children (cons comment-widget children)))))
              ;; Editor.
              (unless (eq? (preceding-char) #\newline)
                (insert "\n"))
              (unless hiddenp
                (custom-load-widget widget)
                (unless (widget-get widget ':custom-form)
                  (widget-put widget ':custom-form (custom-face-default-form)))
                (let* ((shown-value (widget-get widget ':shown-value))
                       (spec (or shown-value
                                 (custom-face-get-current-spec symbol)))
                       (form (widget-get widget ':custom-form))
                       (indent (widget-get widget ':indent))
                       (face-alist spec)
                       (face-entry #f)
                       (spec-default #f)
                       (spec-match #f)
                       (editor #f))
                  ;; Find a display in SPEC matching the selected display.
                  ;; This will use the usual face customization interface.
                  (when (eq? (car-safe (car-safe face-alist)) 'default)
                    (set! spec-default (car face-alist))
                    (set! face-alist (cdr face-alist)))
                  (let loop ((rest face-alist))
                    (when (and (pair? rest) (%custom-listp rest) (not spec-match))
                      (set! face-entry (car rest))
                      (when (and (%custom-listp face-entry)
                                 (face-spec-set-match-display
                                  (car face-entry))
                                 (widget-apply %custom-face-edit-widget
                                               ':match
                                               (car-safe (cdr face-entry))))
                        (set! spec-match face-entry))
                      (loop (cdr rest))))
                  ;; Insert the appropriate editing widget.
                  (set! editor
                        (cond
                         ((and (eq? form 'selected)
                               (or spec-match spec-default))
                          (when indent (insert-char #\space indent))
                          (widget-create-child-and-convert
                           widget 'custom-face-edit
                           ':value (and spec-match
                                        (car-safe (cdr spec-match)))
                           ':default-face-attributes
                           (and spec-default
                                (car-safe (cdr spec-default)))))
                         ((and (not (eq? form 'lisp))
                               (widget-apply %custom-face-all-widget
                                             ':match spec))
                          (widget-create-child-and-convert
                           widget 'custom-face-all ':value spec))
                         (else
                          (when indent
                            (insert-char #\space indent))
                          (widget-create-child-and-convert
                           widget 'sexp ':value spec))))
                  (set! children (cons editor children))
                  (widget-put widget ':children children)
                  (custom-face-state-set widget (not shown-value))))))))

    (define custom-face-menu #f)
    ;; ^ GNU Emacs's `custom-face-menu` (`cus-edit.el:4136`), the
    ;; backward-compatibility menu.

    (define custom-face-extended-menu
      (let ((map (make-sparse-keymap)))
        (define-key-after map (vector 'custom-face-set)
          (list 'menu-item "Set for Current Session" 'custom-face-set))
        (when (or (custom-file) (*user-init-file*))
          (define-key-after map (vector 'custom-face-save)
            (list 'menu-item "Save for Future Sessions" 'custom-face-save)))
        (define-key-after map (vector 'custom-redraw)
          (list 'menu-item "Undo Edits" 'custom-redraw
                ':enable
                (lambda ()
                  (memq (widget-get (*custom-actioned-widget*) ':custom-state)
                        '(modified changed)))))
        (define-key-after map (vector 'custom-face-reset-saved)
          (list 'menu-item "Revert This Session's Customization"
                'custom-face-reset-saved
                ':enable
                (lambda ()
                  (memq (widget-get (*custom-actioned-widget*) ':custom-state)
                        '(modified set changed)))))
        (when (or (custom-file) (*user-init-file*))
          (define-key-after map (vector 'custom-face-reset-standard)
            (list 'menu-item "Erase Customization" 'custom-face-reset-standard
                  ':enable
                  (lambda ()
                    (face-defface-spec
                    (widget-value (*custom-actioned-widget*)))))))
        (define-key-after map (vector 'sep0)
          (list 'menu-item "---"))
        (define-key-after map (vector 'custom-comment-show)
          (list 'menu-item "Add Comment" 'custom-comment-show
                ':enable
                (lambda ()
                  (custom-comment-invisible-p (*custom-actioned-widget*)))))
        (define-key-after map (vector 'sep1)
          (list 'menu-item "---"))
        (define-key-after map (vector 'custom-face-edit-selected)
          (list 'menu-item "For Current Display" 'custom-face-edit-selected
                ':button
                (cons ':radio
                      (lambda ()
                        (eq? (widget-get (*custom-actioned-widget*)
                                         ':custom-form)
                             'selected)))))
        (define-key-after map (vector 'custom-face-edit-all)
          (list 'menu-item "For All Kinds of Displays" 'custom-face-edit-all
                ':button
                (cons ':radio
                      (lambda ()
                        (eq? (widget-get (*custom-actioned-widget*)
                                         ':custom-form)
                             'all)))))
        (define-key-after map (vector 'custom-face-edit-lisp)
          (list 'menu-item "Show Lisp Expression" 'custom-face-edit-lisp
                ':button
                (cons ':radio
                      (lambda ()
                        (eq? (widget-get (*custom-actioned-widget*)
                                         ':custom-form)
                             'lisp)))))
        map))

    (define (custom-face-edit-selected widget)
      "Edit selected attributes of the value of WIDGET."
      (widget-put widget ':custom-state 'unknown)
      (widget-put widget ':custom-form 'selected)
      (custom-redraw widget))

    (define (custom-face-edit-all widget)
      "Edit all attributes of the value of WIDGET."
      (widget-put widget ':custom-state 'unknown)
      (widget-put widget ':custom-form 'all)
      (custom-redraw widget))

    (define (custom-face-edit-lisp widget)
      "Edit the Lisp representation of the value of WIDGET."
      (widget-put widget ':custom-state 'unknown)
      (widget-put widget ':custom-form 'lisp)
      (custom-redraw widget))

    (define (custom-face-state face)
      "Return the current state of the face FACE.
This is one of `set', `saved', `changed', `themed', or `rogue'."
      (let* ((comment (get face 'face-comment))
             (theme-face (get face 'theme-face))
             (state
              ;; **Every one of Emacs's nil tests here is `%custom-nonnil'**:
              ;; a face's property is *cleared* to `'()` by
              ;; `custom-push-theme''s reset branch (its `(delq setting
              ;; old)' answers the empty list), and an empty list is true
              ;; in Scheme. Written as the Elisp, a face reset to its
              ;; standard came out `themed' for ever.
              (cond
               ((or (%custom-nonnil (get face 'customized-face))
                    (%custom-nonnil (get face 'customized-face-comment)))
                (if (equal? (get face 'customized-face-comment) comment)
                    'set
                    'changed))
               ((or (%custom-nonnil (get face 'saved-face))
                    (%custom-nonnil (get face 'saved-face-comment)))
                (cond ((not (equal? (get face 'saved-face-comment) comment))
                       'changed)
                      ((eq? 'user (car-safe (car-safe theme-face)))
                       'saved)
                      ((eq? 'changed (car-safe (car-safe theme-face)))
                       'changed)
                      (else 'themed)))
               ((%custom-nonnil (face-defface-spec face))
                (cond ((%custom-nonnil comment) 'changed)
                      ((%custom-nonnil theme-face) 'themed)
                      (else 'standard)))
               (else 'rogue))))
        ;; If the user called set-face-attribute to change the default
        ;; for new frames, this face is "set outside of Customize".
        (if (and (not (eq? state 'rogue))
                 (get face 'face-modified))
            'changed
            state)))

    (define (custom-face-state-set widget . rest)
      "Set the state of WIDGET, a custom-face widget.
If the user edited the widget, set the state to modified.  If not, the new
state is one of the return values of `custom-face-state'.
Optional argument NO-FILTER means to check against an unfiltered spec."
      (let ((no-filter (and (pair? rest) (car rest)))
            (face (widget-value widget)))
        (widget-put widget ':custom-state
                    (if (face-spec-match-p
                         face
                         (if no-filter
                             (custom-face-get-current-spec-unfiltered face)
                             (custom-face-widget-to-spec widget)))
                        (custom-face-state face)
                        'modified))))

    (define (custom-face-action widget . rest)
      "Show the menu for `custom-face' WIDGET.
Optional EVENT is the location for the menu."
      (let ((event (and (pair? rest) (car rest))))
        (if (eq? (widget-get widget ':custom-state) 'hidden)
            (custom-toggle-hide widget)
            (parameterize ((*completion-ignore-case* #t)
                           (*custom-actioned-widget* widget))
              (let* ((symbol (widget-get widget ':value))
                     (answer (widget-choose
                              (concat "Operation on "
                                      (custom-unlispify-tag-name symbol))
                              (if custom-face-menu
                                  (custom-menu-filter custom-face-menu widget)
                                  custom-face-extended-menu)
                              event)))
                (if answer
                    ((%widget-function answer) widget)))))))

    (define (custom-face-set widget)
      "Make the face attributes in WIDGET take effect."
      (let* ((symbol (widget-value widget))
             (value (custom-face-widget-to-spec widget))
             (comment-widget (widget-get widget ':comment-widget))
             (comment (and comment-widget (widget-value comment-widget))))
        (when (equal? comment "")
          (set! comment #f)
          ;; Make the comment invisible by hand if it's empty
          (custom-comment-hide comment-widget))
        ;; When modifying the default face, we need to save the standard
        ;; or themed attrs, in case the user asks to revert to them.
        (when (and (eq? symbol 'default)
                   (not (get symbol 'custom-face-default-attrs))
                   (memq (custom-face-state symbol) '(standard themed)))
          (put symbol 'custom-face-default-attrs
               (custom-face-get-current-spec symbol)))
        (custom-push-theme 'theme-face symbol 'user 'set value)
        (face-spec-set symbol value 'customized-face)
        (put symbol 'face-comment comment)
        (put symbol 'customized-face-comment comment)
        (custom-face-state-set widget)
        (custom-redraw-magic widget)))

    (define (custom-face-mark-to-save widget)
      "Mark for saving the face edited by WIDGET."
      (let* ((symbol (widget-value widget))
             (value (custom-face-widget-to-spec widget))
             (comment-widget (widget-get widget ':comment-widget))
             (comment (and comment-widget (widget-value comment-widget)))
             (standard (eq? (widget-get widget ':custom-state) 'standard)))
        (when (equal? comment "")
          (set! comment #f)
          ;; Make the comment invisible by hand if it's empty
          (custom-comment-hide comment-widget))
        ;; See the comments in `custom-face-set'.
        (when (and (eq? symbol 'default)
                   (not (get symbol 'custom-face-default-attrs))
                   (memq (custom-face-state symbol) '(standard themed)))
          (put symbol 'custom-face-default-attrs
               (custom-face-get-current-spec symbol)))
        (custom-push-theme 'theme-face symbol 'user 'set value)
        (face-spec-set symbol value (if standard 'reset 'saved-face))
        (put symbol 'face-comment comment)
        (put symbol 'customized-face-comment #f)
        (put symbol 'saved-face-comment comment)))

    (define (custom-face-state-set-and-redraw widget)
      "Set state of face widget WIDGET and redraw with current settings."
      (custom-face-state-set widget)
      (custom-redraw-magic widget))

    (define (custom-face-save widget)
      "Save the face edited by WIDGET."
      (let ((form (widget-get widget ':custom-form))
            (symbol (widget-value widget)))
        ;; See the comments in `custom-face-set'.
        (when (and (eq? symbol 'default)
                   (not (get symbol 'custom-face-default-attrs))
                   (memq (custom-face-state symbol) '(standard themed)))
          (put symbol 'custom-face-default-attrs
               (custom-face-get-current-spec symbol)))
        (if (memq form '(all lisp))
            (custom-face-mark-to-save widget)
            ;; The user is working on only a selected terminal type;
            ;; make sure we save the entire spec to `custom-file'.
            (let ((child (car (or (widget-get widget ':children) '()))))
              (if (eq? (widget-type child) 'custom-face-edit)
                  (widget-put widget ':shown-value
                              (list (list 't (widget-value child))))
                  (widget-put widget ':shown-value (widget-value child)))
              (custom-face-edit-all widget)
              (widget-put widget ':shown-value #f) ; Reset it after we used it.
              (custom-face-mark-to-save widget)
              (if (eq? form 'selected)
                  (custom-face-edit-selected widget)
                  ;; `form' is edit or mismatch; can't happen.
                  (widget-put widget ':custom-form form))))
        (custom-save-all)
        (custom-face-state-set-and-redraw widget)))

    (define (custom-face-reset-saved widget)
      "Restore WIDGET to the face's default attributes.
If there is a saved face, restore it; otherwise reset to the
uncustomized (themed or standard) face."
      (let* ((face (widget-value widget))
             (child (car (or (widget-get widget ':children) '())))
             (saved-face (get face 'saved-face))
             (comment (get face 'saved-face-comment))
             (comment-widget (widget-get widget ':comment-widget)))
        ;; If resetting the default face and there isn't a saved value,
        ;; push a fake user setting, so that reverting to the default
        ;; attributes works.
        (custom-push-theme 'theme-face face 'user
                           (if (or saved-face (eq? face 'default))
                               'set
                               'reset)
                           (or saved-face
                               ;; If this is t, then MODE is 'reset, and
                               ;; `custom-push-theme' ignores this argument.
                               (not (eq? face 'default))
                               (get face 'custom-face-default-attrs)))
        (face-spec-set face saved-face 'saved-face)
        (when (and (not saved-face) (eq? face 'default))
          ;; Remove the fake user setting.
          (custom-push-theme 'theme-face face 'user 'reset))
        (put face 'face-comment comment)
        (put face 'customized-face-comment #f)
        (widget-value-set child saved-face)
        ;; This call manages the comment visibility
        (widget-value-set comment-widget (or comment ""))
        (custom-face-state-set widget)
        (custom-redraw widget)))

    (define (custom-face-standard-value widget)
      (face-defface-spec (widget-value widget)))

    (define (custom-face-mark-to-reset-standard widget)
      "Restore widget WIDGET to the face's standard attribute values.
If `custom-reset-standard-faces-list' is nil, save, reset and
redraw the widget immediately."
      (let* ((symbol (widget-value widget))
             (child (car (or (widget-get widget ':children) '())))
             (value (face-defface-spec symbol))
             (comment-widget (widget-get widget ':comment-widget)))
        (unless value
          (user-error "No standard setting for this face"))
        ;; If erasing customizations for the default face, push a fake
        ;; user setting, so that reverting to the default attributes works.
        (custom-push-theme 'theme-face symbol 'user
                           (if (eq? symbol 'default) 'set 'reset)
                           (or (not (eq? symbol 'default))
                               (get symbol 'custom-face-default-attrs)))
        (face-spec-set symbol value 'reset)
        ;; Remove the fake user setting.
        (custom-push-theme 'theme-face symbol 'user 'reset)
        (put symbol 'face-comment #f)
        (put symbol 'customized-face-comment #f)
        (if (and (*custom-reset-standard-faces-list*)
                 (or (get symbol 'saved-face)
                     (get symbol 'saved-face-comment)))
            ;; Do this later.
            (begin
              (put symbol 'saved-face #f)
              (put symbol 'saved-face-comment #f)
              ;; Append this to `custom-reset-standard-faces-list' and
              ;; have `custom-reset-standard-save-and-update' save the
              ;; setting to the file, update the state and redraw.
              (*custom-reset-standard-faces-list*
               (cons widget (*custom-reset-standard-faces-list*))))
            (begin
              (when (or (get symbol 'saved-face)
                        (get symbol 'saved-face-comment))
                (put symbol 'saved-face #f)
                (put symbol 'saved-face-comment #f)
                (custom-save-all))
              (widget-value-set child
                                (custom-pre-filter-face-spec
                                 (list (list 't (custom-face-attributes-get
                                                 symbol #f)))))
              ;; This call manages the comment visibility
              (widget-value-set comment-widget "")
              (custom-face-state-set widget)
              (custom-redraw-magic widget)))))

    (define (custom-face-reset-standard widget)
      "Restore WIDGET to the face's standard attribute values.
This operation eliminates any saved attributes for the face,
restoring it to the state of a face that has never been customized."
      (parameterize ((*custom-reset-standard-faces-list* '()))
        (custom-face-mark-to-reset-standard widget)))

    ;;----------------------------------------------------------------
    ;; The `face', `hook' and `fringe-bitmap' Widgets
    ;; (`cus-edit.el:4453'-`:4555')
    ;;----------------------------------------------------------------
    ;;
    ;; **Departures**: `find-face-definition' (`find-func.el`) is not
    ;; ported, so the face link's action messages instead of jumping;
    ;; and the `:completions` tables are the face and fringe-bitmap names
    ;; captured at load time, where Emacs filters the live obarray.

    (define widget-face-prompt-value-history '())

    (define-widget 'face 'symbol
      "A Lisp face name (with sample)."
      ':format "%{%t%}: %f (%{sample%}) %v"
      ':tag "Face"
      ':value 'default
      ':sample-face-get 'widget-face-sample-face-get
      ':notify 'widget-face-notify
      ':match (lambda (widget value) (facep value))
      ':completions (map symbol->string (face-list))
      ':prompt-match 'facep
      ':prompt-history 'widget-face-prompt-value-history
      ':format-handler 'cus--face-link
      ':validate (lambda (widget)
                   (unless (facep (widget-value widget))
                     (widget-put widget
                                 ':error (format "Invalid face: %s"
                                                 (widget-value widget)))
                     widget)))

    (define (cus--face-link widget format)
      (widget-create-child-and-convert
       widget 'face-link
       ':button-face 'link
       ':tag "link"
       ':action (lambda args
                  (customize-face (widget-value widget)))))

    (define (widget-face-sample-face-get widget)
      (let ((value (widget-value widget)))
        (if (facep value)
            value
            'default)))

    (define (widget-face-notify widget child . rest)
      "Update the sample, and notify the parent."
      (let ((event (and (pair? rest) (car rest))))
        (overlay-put (widget-get widget ':sample-overlay)
                     'face (widget-apply widget ':sample-face-get))
        (widget-default-notify widget child event)))

    (define-widget 'hook 'list
      "An Emacs Lisp hook."
      ':value-to-internal (lambda (widget value)
                            (if (and value (symbol? value))
                                (list value)
                                value))
      ':match (lambda (widget value)
                (or (symbol? value)
                    (widget-group-match widget value)))
      ;; Avoid adding undefined functions to the hook, especially for
      ;; things like `find-file-hook' or even more basic ones, to avoid
      ;; chaos. A "function" here is a procedure this tree can resolve.
      ':set (lambda (symbol value)
              (for-each
               (lambda (elt)
                 (when (%widget-functionp elt)
                   (add-hook symbol (%widget-function elt))))
               value))
      ':convert-widget 'custom-hook-convert-widget
      ':tag "Hook")

    (define (custom-hook-convert-widget widget)
      ;; Handle `:options'.
      (let* ((options (widget-get widget ':options))
             (other '(editable-list :inline t
                                    :entry-format "%i %d%v"
                                    (function :format " %v")))
             (args (if options
                       (list (append (list 'checklist ':inline #t)
                                     (map (lambda (entry)
                                            (list 'function-item entry))
                                          options))
                             other)
                       (list other))))
        (widget-put widget ':args args)
        widget))

    (define widget-fringe-bitmap-prompt-value-history '())

    (define-widget 'fringe-bitmap 'symbol
      "A Lisp fringe bitmap name."
      ':format "%v"
      ':tag "Fringe bitmap"
      ':match (lambda (widget value)
                (fringe-bitmap-p value))
      ':completions (map symbol->string *fringe-bitmaps*)
      ':prompt-match 'fringe-bitmap-p
      ':prompt-history 'widget-fringe-bitmap-prompt-value-history
      ':validate (lambda (widget)
                   (unless (fringe-bitmap-p (widget-value widget))
                     (widget-put widget
                                 ':error (format "Invalid fringe bitmap: %s"
                                                 (widget-value widget)))
                     widget)))

    ;; The face widgets' methods and actions, registered after their
    ;; definitions. A symbol in a widget property is resolved through this
    ;; registry by `%widget-function`; `custom-face-documentation` in
    ;; particular is a *function-valued* `:documentation-property`, and
    ;; an unregistered one would be read as a symbol property.
    (widget-register-function! 'custom-face-edit-value-create
                               custom-face-edit-value-create)
    (widget-register-function! 'custom-face-edit-fix-value
                               custom-face-edit-fix-value)
    (widget-register-function! 'custom-face-edit-convert-widget
                               custom-face-edit-convert-widget)
    (widget-register-function! 'custom-face-edit-deactivate
                               custom-face-edit-deactivate)
    (widget-register-function! 'custom-face-edit-activate
                               custom-face-edit-activate)
    (widget-register-function! 'custom-face-edit-delete
                               custom-face-edit-delete)
    (widget-register-function! 'custom-face-edit-value-visibility-action
                               custom-face-edit-value-visibility-action)
    (widget-register-function! 'custom-face-value-create
                               custom-face-value-create)
    (widget-register-function! 'custom-face-documentation
                               custom-face-documentation)
    (widget-register-function! 'custom-face-state-set custom-face-state-set)
    (widget-register-function! 'custom-face-state-set-and-redraw
                               custom-face-state-set-and-redraw)
    (widget-register-function! 'custom-face-action custom-face-action)
    (widget-register-function! 'custom-face-set custom-face-set)
    (widget-register-function! 'custom-face-mark-to-save
                               custom-face-mark-to-save)
    (widget-register-function! 'custom-face-save custom-face-save)
    (widget-register-function! 'custom-face-reset-saved
                               custom-face-reset-saved)
    (widget-register-function! 'custom-face-standard-value
                               custom-face-standard-value)
    (widget-register-function! 'custom-face-mark-to-reset-standard
                               custom-face-mark-to-reset-standard)
    (widget-register-function! 'custom-face-reset-standard
                               custom-face-reset-standard)
    (widget-register-function! 'custom-face-edit-selected
                               custom-face-edit-selected)
    (widget-register-function! 'custom-face-edit-all custom-face-edit-all)
    (widget-register-function! 'custom-face-edit-lisp custom-face-edit-lisp)
    (widget-register-function! 'custom-toggle-hide-face
                               custom-toggle-hide-face)
    (widget-register-function! 'widget-face-sample-face-get
                               widget-face-sample-face-get)
    (widget-register-function! 'widget-face-notify widget-face-notify)
    (widget-register-function! 'cus--face-link cus--face-link)
    (widget-register-function! 'custom-hook-convert-widget
                               custom-hook-convert-widget)
    (widget-register-function! 'facep facep)
    (widget-register-function! 'fringe-bitmap-p fringe-bitmap-p)

    ;;----------------------------------------------------------------
    ;; The `custom-group-link' Widget (`cus-edit.el:4557'-`:4571')
    ;;----------------------------------------------------------------
    ;;
    ;; It is defined here, ahead of its Emacs position after the
    ;; `custom-face' widget, because `custom-add-parent-links` (the
    ;; `custom` widget, `:2637`) creates one whenever a variable belongs
    ;; to a group with parents. The `custom-group` widget it links to is
    ;; still to be ported.

    (define-widget 'custom-group-link 'link
      "Show parent in other window when activated."
      ':button-face 'custom-link
      ':mouse-face 'highlight
      ':pressed-face 'highlight
      ':help-echo "Create customization buffer for this group."
      ':keymap custom-mode-link-map
      ':follow-link 'mouse-face
      ':action 'custom-group-link-action)

    (define (custom-group-link-action widget . ignore)
      (customize-group (widget-value widget)))


    ;;----------------------------------------------------------------
    ;; Widget method and action symbols
    ;;----------------------------------------------------------------
    ;;
    ;; Emacs finds these through its function obarray; this tree's
    ;; `widget-apply` resolves a symbol through `*widget-functions*`, so
    ;; every method or action named as a symbol in a widget type or menu
    ;; is registered as the library loads - the pattern `wid-edit.scm`
    ;; uses for its own methods.
    (widget-register-function! 'custom-convert-widget custom-convert-widget)
    (widget-register-function! 'custom-notify custom-notify)
    (widget-register-function! 'custom-redraw custom-redraw)
    (widget-register-function! 'custom-redraw-magic custom-redraw-magic)
    (widget-register-function! 'custom-toggle-hide-variable
                               custom-toggle-hide-variable)
    (widget-register-function! 'custom-magic-value-create
                               custom-magic-value-create)
    (widget-register-function! 'widget-magic-mouse-down-action
                               widget-magic-mouse-down-action)
    (widget-register-function! 'custom-comment-create custom-comment-create)
    (widget-register-function! 'custom-comment-show custom-comment-show)
    (widget-register-function! 'custom-variable-documentation
                               custom-variable-documentation)
    (widget-register-function! 'custom-variable-value-create
                               custom-variable-value-create)
    (widget-register-function! 'custom-variable-action custom-variable-action)
    (widget-register-function! 'custom-variable-edit custom-variable-edit)
    (widget-register-function! 'custom-variable-edit-lisp
                               custom-variable-edit-lisp)
    (widget-register-function! 'custom-variable-set custom-variable-set)
    (widget-register-function! 'custom-variable-save custom-variable-save)
    (widget-register-function! 'custom-variable-mark-to-save
                               custom-variable-mark-to-save)
    (widget-register-function! 'custom-variable-reset-saved
                               custom-variable-reset-saved)
    (widget-register-function! 'custom-variable-mark-to-reset-standard
                               custom-variable-mark-to-reset-standard)
    (widget-register-function! 'custom-variable-reset-standard
                               custom-variable-reset-standard)
    (widget-register-function! 'custom-variable-reset-backup
                               custom-variable-reset-backup)
    (widget-register-function! 'custom-variable-standard-value
                               custom-variable-standard-value)
    (widget-register-function! 'custom-variable-state-set-and-redraw
                               custom-variable-state-set-and-redraw)
    (widget-register-function! 'custom-tag-action custom-tag-action)
    (widget-register-function! 'custom-tag-mouse-down-action
                               custom-tag-mouse-down-action)
    (widget-register-function! 'custom-browse-visibility-action
                               custom-browse-visibility-action)
    (widget-register-function! 'custom-browse-group-tag-action
                               custom-browse-group-tag-action)
    (widget-register-function! 'custom-browse-variable-tag-action
                               custom-browse-variable-tag-action)
    (widget-register-function! 'custom-browse-face-tag-action
                               custom-browse-face-tag-action)
    (widget-register-function! 'custom-group-link-action
                               custom-group-link-action)
    ;; The `custom-group' widget's methods (`cus-edit.el:4605'-`:5022')
    ;; are registered at the end of the group section, after their
    ;; definitions - the same rule `define-key` follows.
    (widget-register-function! 'custom-toggle-parent custom-toggle-parent)
    (widget-register-function! 'ignore ignore)

    ;; `warnings-suppress` calls the save step through this seam, the way
    ;; Emacs's autoload would supply it; see `(schemacs core warnings)`.
    (set! *customize-save-variable-function* customize-save-variable)

    ;;----------------------------------------------------------------
    ;; The `custom-group' Widget (`cus-edit.el:4574'-`:5022')
    ;;----------------------------------------------------------------
    ;;
    ;; **Placement note**: Emacs's `customize`, `customize-read-group` and
    ;; `customize-group` are at `:1256'-`:1324', before the `custom-variable`
    ;; widget; here they sit beside the group widget they create, because
    ;; they read `custom-group-names` and the widget's state functions,
    ;; which are defined in this section. The *file* is still cus-edit's.

    (define-custom custom-group-tag-faces '()
      "Face used for group tags.
The first member is used for level 1 groups, the second for level 2,
and so forth.  The remaining group tags are shown with `custom-group-tag'."
      :type '(repeat face)
      :group 'custom-faces)

    (defface 'custom-group-tag-1
      '((default :weight bold :height 1.2 :inherit variable-pitch)
        (((class color) (background dark)) :foreground "pink")
        (((min-colors 88) (class color) (background light)) :foreground "red1")
        (((class color) (background light)) :foreground "red"))
      "Face for group tags."
      ':group 'custom-faces)

    (defface 'custom-group-tag
      '((default :weight bold :height 1.2 :inherit variable-pitch)
        (((class color) (background dark)) :foreground "light blue")
        (((min-colors 88) (class color) (background light)) :foreground "blue1")
        (((class color) (background light)) :foreground "blue")
        (#t :weight bold))
      "Face for low level group tags."
      ':group 'custom-faces)

    (defface 'custom-group-subtitle
      '((#t :weight bold))
      "Face for the \"Subgroups:\" subtitle in Custom buffers."
      ':group 'custom-faces)

    (define custom-group-doc-align-col 20)
    ;; ^ GNU Emacs's `custom-group-doc-align-col` (`cus-edit.el:4603').

    (define-widget 'custom-group 'custom
      "Customize group."
      ':format "%v"
      ':sample-face-get 'custom-group-sample-face-get
      ':documentation-property 'group-documentation
      ':help-echo "Set or reset all members of this group."
      ':value-create 'custom-group-value-create
      ':action 'custom-group-action
      ':custom-category 'group
      ':custom-set 'custom-group-set
      ':custom-mark-to-save 'custom-group-mark-to-save
      ':custom-reset-current 'custom-group-reset-current
      ':custom-reset-saved 'custom-group-reset-saved
      ':custom-reset-standard 'custom-group-reset-standard
      ':custom-mark-to-reset-standard 'custom-group-mark-to-reset-standard
      ':custom-state-set-and-redraw 'custom-group-state-set-and-redraw
      ':custom-menu 'custom-group-menu-create)

    (define (custom-group-sample-face-get widget)
      ;; Use :sample-face.
      (or (nth (- (widget-get widget ':custom-level) 1)
               (custom-group-tag-faces))
          'custom-group-tag))

    (define-widget 'custom-group-visibility 'visibility
      "An indicator and manipulator for hidden group contents."
      ':create 'custom-group-visibility-create)

    (define (custom-group-visibility-create widget)
      (let ((visible (widget-value widget)))
        (if visible
            (insert "--------")))
      (widget-default-create widget))

    (define (custom--filter-obsolete-variables items)
      "Filter obsolete variables from ITEMS."
      (seq-remove (lambda (item)
                    (and (eq? (nth 1 item) 'custom-variable)
                         (get (nth 0 item) 'byte-obsolete-variable)))
                  items))

    (define (custom-group-members symbol groups-only)
      "Return SYMBOL's custom group members.
If GROUPS-ONLY is non-nil, return only those members that are groups."
      (if (not groups-only)
          (get symbol 'custom-group)
          (let ((members '()))
            (for-each (lambda (entry)
                        (when (eq? (nth 1 entry) 'custom-group)
                          (set! members (cons entry members))))
                      (get symbol 'custom-group))
            (nreverse members))))

    (define (custom-group--draw-horizontal-line)
      "Draw a horizontal line at point.
This works for both graphical and text displays."
      (let ((p (point)))
        (insert "\n")
        (put-text-property p (+ p 1) 'face '(:underline #t))
        (overlay-put
         (make-overlay p (+ p 1))
         'before-string
         (propertize "\n" 'face '(:underline #t)
                     'display
                     (list 'space ':align-to
                           (list '+
                                 (cons 0 'right)
                                 (min (%window-hscroll (selected-window))
                                      (- (line-end-position)
                                         (line-beginning-position)))))))))

    (define custom-group-menu #f)
    ;; ^ GNU Emacs's `custom-group-menu` (`cus-edit.el:4893'): the
    ;; backward-compatibility menu, nil by default.

    (define-command (customize)
      "Select a customization buffer which you can use to set user options.
User options are structured into \"groups\".
Initially the top-level group `Emacs' and its immediate subgroups
are shown; the contents of those subgroups are initially hidden."
      (interactive '())
      (customize-group 'emacs))

    (define (customize-read-group)
      (parameterize ((*completion-ignore-case* #t))
        (completing-read (format-prompt "Customize group" "emacs")
                         (map symbol->string (or custom-group-names '()))
                         (lambda (symbol) #t)
                         #t #f #f)))

    (define-command (customize-group group . rest)
      "Customize GROUP, which must be a customization group.
If OTHER-WINDOW is non-nil, display in another window."
      (interactive (list (customize-read-group) (current-prefix-arg)))
      (let ((other-window (and (pair? rest) (car rest)))
            (group (cond ((string? group)
                          (if (string=? "" group) 'emacs (intern group)))
                         ((null? group) 'emacs)
                         (else group))))
        (let ((name (format "*Customize Group: %s*"
                            (custom-unlispify-tag-name group))))
          (cond
           ((not (get-buffer name))
            ((if other-window
                 custom-buffer-create-other-window
                 custom-buffer-create)
             (list (list group 'custom-group))
             name
             (concat " for group "
                     (custom-unlispify-tag-name group))))
           (other-window
            (switch-to-buffer-other-window name))
           (else
            (pop-to-buffer-same-window name))))))

    (define-command (customize-group-other-window group)
      "Customize GROUP, which must be a customization group, in another window."
      (interactive (list (customize-read-group)))
      (customize-group group #t))

    (define-command (customize-mode mode)
      "Customize options related to a major or minor mode.
By default the current major mode is used.  With a prefix
argument or if the current major mode has no known group, prompt
for the MODE to customize."
      (interactive
       (list
        (let ((group (custom-group-of-mode (major-mode))))
          (if (and group (not (current-prefix-arg)))
              (major-mode)
              ;; Emacs completes MODE over `obarray' with a `-mode'
              ;; suffix test; the command table is this tree's obarray of
              ;; named commands, and every mode is one.
              (intern
               (completing-read
                (format-prompt "Mode" (and group (major-mode)))
                (delete-dups (map car (*command-table*)))
                (lambda (s)
                  (let ((sym (cond ((symbol? s) s)
                                   ((string? s) (intern s))
                                   (else #f))))
                    (and sym
                         (string-match "-mode\\'" (symbol-name sym))
                         (custom-group-of-mode sym))))
                #t #f #f
                (if group (symbol-name (major-mode)))))))))
      (customize-group (custom-group-of-mode mode)))

    (define (custom-group-value-create widget)
      "Insert a customize group for WIDGET in the current buffer."
      (unless (eq? (widget-get widget ':custom-state) 'hidden)
        (custom-load-widget widget))
      (let* ((state (widget-get widget ':custom-state))
             (level (widget-get widget ':custom-level))
             (prefix (widget-get widget ':custom-prefix))
             (buttons (or (widget-get widget ':buttons) '()))
             (tag (substitute-command-keys (widget-get widget ':tag)))
             (symbol (widget-value widget))
             (members (custom-group-members
                       symbol
                       (and (eq? (custom-buffer-style) 'tree)
                            (custom-browse-only-groups))))
             (doc (substitute-command-keys (widget-docstring widget))))
        (cond ((and (eq? (custom-buffer-style) 'tree)
                    (eq? state 'hidden)
                    (or members (custom-unloaded-widget-p widget)))
               (insert prefix)
               (set! buttons
                     (cons (widget-create-child-and-convert
                            widget 'custom-browse-visibility
                            ':tag "+")
                           buttons))
               (insert "-- ")
               (set! buttons
                     (cons (widget-create-child-and-convert
                            widget 'custom-browse-group-tag)
                           buttons))
               (insert " " tag "\n")
               (widget-put widget ':buttons buttons))
              ((and (eq? (custom-buffer-style) 'tree)
                    (zero? (length members)))
               (insert prefix "[ ]-- ")
               (set! buttons
                     (cons (widget-create-child-and-convert
                            widget 'custom-browse-group-tag)
                           buttons))
               (insert " " tag "\n")
               (widget-put widget ':buttons buttons))
              ((eq? (custom-buffer-style) 'tree)
               (insert prefix)
               (if (zero? (length members))
                   (begin
                     (insert prefix "[ ]-- ")
                     (set! buttons
                           (cons (widget-create-child-and-convert
                                  widget 'custom-browse-group-tag)
                                 buttons))
                     (insert " " tag "\n")
                     (widget-put widget ':buttons buttons))
                   (begin
                     (set! buttons
                           (cons (widget-create-child-and-convert
                                  widget 'custom-browse-visibility
                                  ':tag "-")
                                 buttons))
                     (insert "-\\ ")
                     (set! buttons
                           (cons (widget-create-child-and-convert
                                  widget 'custom-browse-group-tag)
                                 buttons))
                     (insert " " tag "\n")
                     (widget-put widget ':buttons buttons)
                     (message "Creating group...")
                     (let* ((members (custom-sort-items
                                      members
                                      ;; Never sort the top-level custom group.
                                      (unless (eq? symbol 'emacs)
                                        (custom-browse-sort-alphabetically))
                                      (custom-browse-order-groups)))
                            (prefixes (widget-get widget ':custom-prefixes)))
                       (parameterize ((*custom-prefix-list*
                                       (custom-prefix-add symbol prefixes)))
                         (let* ((extra-prefix (if (widget-get widget ':custom-last)
                                                  "   "
                                                  " | "))
                                (prefix (concat prefix extra-prefix))
                                (children '()))
                           (for-each
                            (lambda (entry)
                              (set! children
                                    (cons (widget-create-child-and-convert
                                           widget (nth 1 entry)
                                           ':group widget
                                           ':tag (custom-unlispify-tag-name
                                                  (nth 0 entry))
                                           ':custom-prefixes *custom-prefix-list*
                                           ':custom-level (+ level 1)
                                           ':custom-last #f
                                           ':value (nth 0 entry)
                                           ':custom-prefix prefix)
                                          children)))
                            members)
                           (widget-put widget ':children (reverse children)))))
                     (message "Creating group...done"))))
              ;; Nested style.
              ((eq? state 'hidden)
               ;; Create level indicator.
               ;; Create tag.
               (if (eq? (custom-buffer-style) 'links)
                   (set! buttons
                         (cons (widget-create-child-and-convert
                                widget 'custom-group-link
                                ':tag tag
                                symbol)
                               buttons))
                   (begin
                     (insert-char #\space (* (custom-buffer-indent) (- level 1)))
                     (insert "-- ")
                     (set! buttons
                           (cons (widget-create-child-and-convert
                                  widget 'custom-group-visibility
                                  ':help-echo "Show members of this group."
                                  ':action 'custom-toggle-parent
                                  (not (eq? state 'hidden)))
                                 buttons))))
               (if (>= (current-column) custom-group-doc-align-col)
                   (insert "  "))
               ;; Create magic button.
               (let ((magic (widget-create-child-and-convert
                             widget 'custom-magic #f)))
                 (widget-put widget ':custom-magic magic)
                 (set! buttons (cons magic buttons)))
               ;; Update buttons.
               (widget-put widget ':buttons buttons)
               ;; Insert documentation.
               (when (eq? (custom-buffer-style) 'links)
                 (widget-put widget ':documentation-indent
                             custom-group-doc-align-col))
               (widget-add-documentation-string-button
                widget ':visibility-widget 'custom-visibility))
              (else ;; Visible.
               (custom-group--draw-horizontal-line)
               ;; Add parent groups references above the group.
               (when (eq? level 1)
                 (if (custom-add-parent-links widget "Parent groups:")
                     (insert "\n")))
               (insert-char #\space (* (custom-buffer-indent) (- level 1)))
               ;; Create tag.
               (let ((start (point)))
                 (insert tag " group: ")
                 (widget-specify-sample widget start (point)))
               (cond
                ((not doc)
                 (insert " Group definition missing. "))
                ((< (%length doc) 50)
                 (insert doc)))
               ;; Create visibility indicator.
               (unless (eq? (custom-buffer-style) 'links)
                 (insert "--------")
                 (set! buttons
                       (cons (widget-create-child-and-convert
                              widget 'visibility
                              ':help-echo "Hide members of this group."
                              ':action 'custom-toggle-parent
                              (not (eq? state 'hidden)))
                             buttons))
                 (insert " "))
               (insert "\n")
               ;; Create magic button.
               (let ((magic (widget-create-child-and-convert
                             widget 'custom-magic
                             ':indent 0
                             #f)))
                 (widget-put widget ':custom-magic magic)
                 (set! buttons (cons magic buttons)))
               ;; Update buttons.
               (widget-put widget ':buttons buttons)
               ;; Insert documentation.
               (when (and doc (>= (%length doc) 50))
                 (widget-add-documentation-string-button
                  widget ':visibility-widget 'custom-visibility))
               (custom-add-see-also
                widget
                (make-string (* (custom-buffer-indent) level) #\space))
               ;; Members.
               (message "Creating group...")
               (let* ((members
                       (custom--filter-obsolete-variables
                        (custom-sort-items
                         members
                         ;; Never sort the top-level custom group.
                         (unless (eq? symbol 'emacs)
                           (custom-buffer-sort-alphabetically))
                         (custom-buffer-order-groups))))
                      (prefixes (widget-get widget ':custom-prefixes)))
                 (parameterize ((*custom-prefix-list*
                                 (custom-prefix-add symbol prefixes)))
                  (let* ((have-subtitle (and (not (eq? symbol 'emacs))
                                             (eq? (custom-buffer-order-groups)
                                                  'last)))
                         (prev-type #f)
                         (children '()))
                 ;; `dolist-with-progress-reporter' is not ported; the
                 ;; two `message' calls around the walk are the
                 ;; visible part of it that this buffer needs.
                 (for-each
                  (lambda (entry)
                    (unless (eq? prev-type 'custom-group)
                      (widget-insert "\n"))
                    (let ((sym (nth 0 entry))
                          (type (nth 1 entry)))
                      (when (and have-subtitle (eq? type 'custom-group))
                        (set! have-subtitle #f)
                        (widget-insert
                         (propertize "Subgroups:\n"
                                     'face 'custom-group-subtitle)))
                      (set! prev-type type)
                      (set! children
                            (cons (widget-create-child-and-convert
                                   widget type
                                   ':group widget
                                   ':tag (custom-unlispify-tag-name sym)
                                   ':custom-prefixes *custom-prefix-list*
                                   ':custom-level (+ level 1)
                                   ':value sym)
                                  children))
                      (unless (eq? (preceding-char) #\newline)
                        (widget-insert "\n"))))
                  members)
                 (set! children (nreverse children))
                 (for-each custom-magic-reset children)
                 (widget-put widget ':children children)
                 (custom-group-state-update widget))))
               ;; End line
               (insert "\n")
               (custom-group--draw-horizontal-line)))))

    (define (custom-group-action widget . rest)
      "Show the menu for `custom-group' WIDGET.
Optional EVENT is the location for the menu."
      (let ((event (and (pair? rest) (car rest))))
        (if (eq? (widget-get widget ':custom-state) 'hidden)
            (custom-toggle-hide widget)
            (parameterize ((*completion-ignore-case* #t)
                           (*custom-actioned-widget* widget))
              (let ((answer (widget-choose
                             (concat "Operation on "
                                     (custom-unlispify-tag-name
                                      (widget-get widget ':value)))
                             (if custom-group-menu
                                 (custom-menu-filter custom-group-menu widget)
                                 custom-group-extended-menu)
                             event)))
                (if answer
                    ((%widget-function answer) widget)))))))

    (define (custom-group-set widget)
      "Set changes in all modified group members."
      (for-each (lambda (child)
                  (when (eq? (widget-get child ':custom-state) 'modified)
                    (widget-apply child ':custom-set)))
                (widget-get widget ':children)))

    (define (custom-group-mark-to-save widget)
      "Mark all modified group members for saving."
      (for-each (lambda (child)
                  (when (memq (widget-get child ':custom-state)
                              '(modified set))
                    (widget-apply child ':custom-mark-to-save)))
                (widget-get widget ':children)))

    (define (custom-group-state-set-and-redraw widget)
      "Set state of group widget WIDGET and redraw with current settings."
      (for-each (lambda (child)
                  (when (memq (widget-get child ':custom-state)
                              '(modified set))
                    (widget-apply child ':custom-state-set-and-redraw)))
                (widget-get widget ':children)))

    (define (custom-group-save widget)
      "Save all modified group members."
      (custom-group-mark-to-save widget)
      (custom-save-all)
      (custom-group-state-set-and-redraw widget))

    (define (custom-group-reset-current widget)
      "Reset all modified group members."
      (for-each (lambda (child)
                  (when (eq? (widget-get child ':custom-state) 'modified)
                    (widget-apply child ':custom-reset-current)))
                (widget-get widget ':children)))

    (define (custom-group-reset-saved widget)
      "Reset all modified or set group members."
      (for-each (lambda (child)
                  (when (memq (widget-get child ':custom-state)
                              '(modified set))
                    (widget-apply child ':custom-reset-saved)))
                (widget-get widget ':children)))

    (define (custom-group-reset-standard widget)
      "Reset all modified, set, or saved group members."
      (parameterize ((*custom-reset-standard-variables-list* '(#t))
                     (*custom-reset-standard-faces-list* '(#t)))
        (custom-group-mark-to-reset-standard widget)
        (custom-reset-standard-save-and-update)))

    (define (custom-group-mark-to-reset-standard widget)
      "Mark to reset all modified, set, or saved group members."
      (for-each (lambda (child)
                  (when (memq (widget-get child ':custom-state)
                              '(modified set saved))
                    (widget-apply child ':custom-mark-to-reset-standard)))
                (widget-get widget ':children)))

    (define (custom-group-state-update widget)
      "Update magic."
      (unless (eq? (widget-get widget ':custom-state) 'hidden)
        (let* ((children (widget-get widget ':children))
               (states (mapcar (lambda (child)
                                 (widget-get child ':custom-state))
                               children))
               (magics custom-magic-alist)
               (found 'standard))
          (let loop ((rest magics))
            (when (pair? rest)
              (let ((magic (car (car rest))))
                (if (and (not (eq? magic 'hidden))
                         (memq magic states))
                    (set! found magic)
                    (loop (cdr rest))))))
          (widget-put widget ':custom-state found)))
      (custom-magic-reset widget))

    (define custom-group-extended-menu
      (let ((map (make-sparse-keymap)))
        (define-key-after map (vector 'custom-group-set)
          (list 'menu-item "Set for Current Session" 'custom-group-set
                ':enable
                (lambda ()
                  (eq? (widget-get (*custom-actioned-widget*) ':custom-state)
                       'modified))))
        ;; Conditionally add items that depend on having loaded the
        ;; custom-file, as `custom-variable-extended-menu` does.
        (when (or (custom-file) (*user-init-file*))
          (define-key-after map (vector 'custom-group-save)
            (list 'menu-item "Save for Future Sessions" 'custom-group-save
                  ':enable
                  (lambda ()
                    (memq (widget-get (*custom-actioned-widget*)
                                      ':custom-state)
                          '(modified set))))))
        (define-key-after map (vector 'custom-group-reset-current)
          (list 'menu-item "Undo Edits" 'custom-group-reset-current
                ':enable
                (lambda ()
                  (eq? (widget-get (*custom-actioned-widget*) ':custom-state)
                       'modified))))
        (define-key-after map (vector 'custom-group-reset-saved)
          (list 'menu-item "Revert This Session's Customizations"
                'custom-group-reset-saved
                ':enable
                (lambda ()
                  (memq (widget-get (*custom-actioned-widget*)
                                    ':custom-state)
                        '(modified set)))))
        (when (or (custom-file) (*user-init-file*))
          (define-key-after map (vector 'custom-group-reset-standard)
            (list 'menu-item "Erase Customization" 'custom-group-reset-standard
                  ':enable
                  (lambda ()
                    (memq (widget-get (*custom-actioned-widget*)
                                      ':custom-state)
                          '(modified set saved))))))
        map))

    ;; The `custom-group' widget's methods, registered after their
    ;; definitions (a symbol in a widget property is resolved through
    ;; this registry by `%widget-function`).
    (widget-register-function! 'custom-group-value-create
                               custom-group-value-create)
    (widget-register-function! 'custom-group-sample-face-get
                               custom-group-sample-face-get)
    (widget-register-function! 'custom-group-visibility-create
                               custom-group-visibility-create)
    (widget-register-function! 'custom-group-action custom-group-action)
    (widget-register-function! 'custom-group-set custom-group-set)
    (widget-register-function! 'custom-group-mark-to-save
                               custom-group-mark-to-save)
    (widget-register-function! 'custom-group-save custom-group-save)
    (widget-register-function! 'custom-group-reset-current
                               custom-group-reset-current)
    (widget-register-function! 'custom-group-reset-saved
                               custom-group-reset-saved)
    (widget-register-function! 'custom-group-reset-standard
                               custom-group-reset-standard)
    (widget-register-function! 'custom-group-mark-to-reset-standard
                               custom-group-mark-to-reset-standard)
    (widget-register-function! 'custom-group-state-set-and-redraw
                               custom-group-state-set-and-redraw)

    ;;----------------------------------------------------------------
    ;; Reading and writing the custom file (`cus-edit.el:5024'-`:5340')
    ;;----------------------------------------------------------------
    ;;
    ;; **Departures in this section**, each where it is used:
    ;;   * `file-chase-links' is `file-truename' (this tree has the
    ;;     latter; both land on the same file).
    ;;   * The variable sweep is `custom-variable-names' and the face
    ;;     sweep is `face-list', where Emacs uses `mapatoms'.
    ;;   * `print-escape-control-characters' is not carried, so the
    ;;     binding it has in `custom-save-all' is absent.
    ;;   * `custom-save-icons' is not carried - this tree has no icons
    ;;     customization - and `file-precious-flag', which `save-buffer'
    ;;     here does not read, is not bound.
    ;;   * `custom-save-delete' reads with the Scheme reader (that is the
    ;;     reader this tree has); a form it cannot read stops the scan
    ;;     where Emacs's `end-of-file' would, leaving later forms alone.
    ;;   * `find-file-visit-truename' is not carried; a *new* buffer is
    ;;     not switched to the truename before saving, which is what that
    ;;     Emacs binding arranges. An old buffer's name is restored.

    (define (%custom-null x)
      ;; Elisp's `(null x)' when the tree has two nils.
      (or (not x) (null? x)))

    (define (%custom-nonnil x)
      ;; Elisp's truth test for a value that may be the empty list.
      (and x (not (null? x))))

    (define (custom-file-name . rest)
      "Return the file name for saving customizations."
      (let ((no-error (and (pair? rest) (car rest))))
        (if (or (%custom-null (*user-init-file*))
                (and (%custom-null (custom-file)) init-file-had-error))
            ;; Started with -q, i.e. the file containing Custom settings
            ;; hasn't been read. Saving settings there won't make much
            ;; sense.
            (if no-error
                #f
                (user-error "Saving settings from \"emacs -q\" would overwrite existing customizations"))
            (file-truename (or (custom-file) (*user-init-file*))))))

    (set! *custom-file-function* custom-file-name)

    (define (custom-save-all)
      "Save all customizations in `custom-file'."
      (when (and (%custom-null (custom-file)) init-file-had-error)
        (error "Cannot save customizations; init file was not fully loaded"))
      (let* ((filename (custom-file-name))
             (old-buffer (find-buffer-visiting filename))
             (old-buffer-name #f))
        (with-current-buffer (or old-buffer
                                 (delay-mode-hooks
                                  (lambda () (find-file-noselect filename))))
          ;; We'll save using file-precious-flag, so avoid destroying
          ;; symlinks. (If we're not already visiting the buffer, this
          ;; is handled by find-file-visit-truename; neither is carried
          ;; here.)
          (when old-buffer
            (set! old-buffer-name (buffer-file-name))
            (set-visited-file-name (file-truename filename)))
          (unless (eq? (major-mode) 'emacs-lisp-mode)
            (delay-mode-hooks (lambda () (emacs-lisp-mode))))
          (parameterize ((*inhibit-read-only* #t))
            ;; Insert lexical cookie, but only if the buffer is empty.
            (save-restriction
              (widen)
              (atomic-change-group
               (when (= (point-min) (point-max))
                 (save-excursion
                   (goto-char (point-min))
                   (insert ";;; -*- lexical-binding: t -*-\n")))
               (custom-save-variables)
               (custom-save-faces)
               (custom-save-icons))))
          (save-buffer)
          (if old-buffer
              (begin
                (set-visited-file-name old-buffer-name)
                (set-buffer-modified-p #f))
              (kill-buffer (current-buffer))))))

    (set! *custom-save-all-function* custom-save-all)

    (define-command (copy-theme-options theme)
      "Copy settings from THEME into the user theme."
      ;; GNU Emacs's `copy-theme-options' (`custom.el:1829`).
      ;;
      ;; **A placement departure**: `custom.el`'s command, here because
      ;; it calls `customize-save-variable` and `load-theme` - this
      ;; library imports the theme machinery and is the only place both
      ;; are reachable without a cycle.
      ;;--------------------------------------------------------------
      (interactive
       (list (string->symbol
              (completing-read "Copy from theme: "
                               (custom-available-themes) #f #t))))
      (load-theme theme #f #t)
      (when (null? (or (get theme 'theme-settings) '()))
        (message "Theme `%s' has no user options" theme))
      (for-each
       (lambda (setting)
         (let ((prop (nth 0 setting))
               (var (nth 1 setting))
               (th (nth 2 setting))
               (val (nth 3 setting)))
           (when (and (eq? prop 'theme-value) (eq? th theme))
             ;; "If the proposed value is already the current value, then
             ;; we ignore the value from the theme and don't overwrite
             ;; any comments. Otherwise we check if the current value is
             ;; the default value, and if not we prompt the user if they
             ;; are OK with overwriting their previous configuration."
             (let* ((sym (%custom-variable-name var))
                    (current (%custom-default-value sym))
                    (value (%custom-eval val)))
               (when (and (not (equal? value current))
                          (or (custom--standard-value-p sym current)
                              (yes-or-no-p
                               (format "You have customized `%s' to %S, overwrite with %S?"
                                       sym current value))))
                 (customize-save-variable
                  sym value
                  (format "Copied from %s by `copy-theme-options'" theme)))))))
       (or (get theme 'theme-settings) '())))

    (define-command (customize-save-customized)
      "Save all user options which have been set in this session."
      (interactive '())
      ;; GNU Emacs's `customize-save-customized` (`cus-edit.el:5139`).
      ;; Emacs walks one obarray; this tree walks its two registries, and
      ;; they are disjoint - a name is a variable or a face, never both.
      ;;--------------------------------------------------------------
      (for-each
       (lambda (symbol)
         (let ((face (get symbol 'customized-face))
               (value (get symbol 'customized-value))
               (face-comment (get symbol 'customized-face-comment))
               (variable-comment (get symbol 'customized-variable-comment)))
           (when (%custom-nonnil face)
             (put symbol 'saved-face face)
             (custom-push-theme 'theme-face symbol 'user 'set value)
             (put symbol 'customized-face #f))
           (when (%custom-nonnil value)
             (put symbol 'saved-value value)
             (custom-push-theme 'theme-value symbol 'user 'set value)
             (put symbol 'customized-value #f))
           (when (%custom-nonnil variable-comment)
             (put symbol 'saved-variable-comment variable-comment)
             (put symbol 'customized-variable-comment #f))
           (when (%custom-nonnil face-comment)
             (put symbol 'saved-face-comment face-comment)
             (put symbol 'customized-face-comment #f))))
       (append custom-variable-names (face-list)))
      ;; We really should update all custom buffers here.
      (custom-save-all))

    ;; Editing the custom file contents in a buffer.

    (define (%custom-datum-start s)
      ;; The index of the first character of the next datum in S, skipping
      ;; whitespace and the two comment forms a Scheme file uses (`;' to
      ;; the end of the line, and nested `#| ... |#' blocks). Emacs's
      ;; `forward-comment' does this in `custom-save-delete'; the Scheme
      ;; reader skips comments invisibly, so the position has to be found
      ;; here or the deletion takes the comments in front of the form as
      ;; well - measured: the `;;; -*- lexical-binding: t -*-' cookie
      ;; went with the first `(custom-set-variables ...)'.
      ;;--------------------------------------------------------------
      (let loop ((i 0))
        (cond
         ((>= i (string-length s)) i)
         ((char-whitespace? (string-ref s i)) (loop (+ i 1)))
         ((char=? (string-ref s i) #\;)
          (let skip ((j (+ i 1)))
            (cond ((>= j (string-length s)) j)
                  ((char=? (string-ref s j) #\newline) (loop (+ j 1)))
                  (else (skip (+ j 1))))))
         ((and (< (+ i 1) (string-length s))
               (char=? (string-ref s i) #\#)
               (char=? (string-ref s (+ i 1)) #\|))
          (let skip ((j (+ i 2)) (depth 1))
            (cond ((>= j (string-length s)) j)
                  ((and (< (+ j 1) (string-length s))
                        (char=? (string-ref s j) #\#)
                        (char=? (string-ref s (+ j 1)) #\|))
                   (skip (+ j 2) (+ depth 1)))
                  ((and (< (+ j 1) (string-length s))
                        (char=? (string-ref s j) #\|)
                        (char=? (string-ref s (+ j 1)) #\#))
                   (if (= depth 1)
                       (loop (+ j 2))
                       (skip (+ j 2) (- depth 1))))
                  (else (skip (+ j 1) depth)))))
         (else i))))

    (define (custom-save-delete symbol)
      "Delete all calls to SYMBOL from the contents of the current buffer.
Leave point at the old location of the first such call,
or (if there were none) at the end of the buffer.

This function does not save the buffer."
      (goto-char (point-min))
      (let ((first #f)
            (done #f))
        (let loop ()
          (unless done
            (let* ((raw-start (point))
                   (rest (buffer-substring-no-properties raw-start (point-max)))
                   (skip (%custom-datum-start rest))
                   (start (+ raw-start skip))
                   (port (open-input-string rest))
                   (sexp #f)
                   (consumed 0))
              (guard (e (else (set! done #t)))
                (set! sexp (read port))
                (set! consumed (file-position port)))
              (unless done
                (if (eof-object? sexp)
                    (set! done #t)
                    (begin
                      (goto-char (+ raw-start consumed))
                      (when (and (pair? sexp) (eq? (car sexp) symbol))
                        (delete-region start (point))
                        (unless first
                          (set! first (point)))))))
              (loop))))
        (if first
            (goto-char first)
            ;; Move in front of local variables, otherwise long Custom
            ;; entries would make them ineffective.
            (let ((pos (point-max)))
              (save-excursion
                (goto-char (point-max))
                (search-backward "\n\f"
                                 (max (- (point-max) 3000) (point-min))
                                 'move)
                (when (search-forward "Local Variables:" #f #t)
                  (set! pos (line-beginning-position))))
              (goto-char pos)))))

    (define (custom-save-variables)
      "Save all customized variables in `custom-file'."
      (save-excursion
        (custom-save-delete 'custom-set-variables)
        (let ((saved-list '()))
          ;; First create a sorted list of saved variables.
          (for-each
           (lambda (symbol)
             (let ((spec (car-safe (get symbol 'theme-value))))
               (when (and (get symbol 'saved-value)
                          ;; ignore theme values
                          (or (%custom-null spec)
                              (and (pair? spec) (eq? 'user (car spec)))))
                 (set! saved-list (cons symbol saved-list)))))
           custom-variable-names)
          (set! saved-list
                (sort saved-list
                      (lambda (a b) (string-lessp (symbol-name a)
                                                  (symbol-name b)))))
          (unless (bolp)
            (insert "\n"))
          (insert "(custom-set-variables
 ;; custom-set-variables was added by Custom.
 ;; If you edit it by hand, you could mess it up, so be careful.
 ;; Your init file should contain only one such instance.
 ;; If there is more than one, they won't work right.\n")
          (for-each
           (lambda (symbol)
             (let* ((spec (car-safe (get symbol 'theme-value)))
                    (value (get symbol 'saved-value))
                    (requests (get symbol 'custom-requests))
                    (now (and (not (custom-variable-p symbol))
                              (or (%custom-default-boundp symbol)
                                  (eq? (get symbol 'force-value) 'rogue))))
                    (comment (get symbol 'saved-variable-comment)))
               ;; Is there anything customized about this variable?
               (when (or (and spec (eq? (car spec) 'user))
                         (%custom-nonnil comment)
                         (and (%custom-null spec) (get symbol 'saved-value)))
                 ;; Output an element for this variable.
                 ;; It has the form (SYMBOL VALUE-FORM NOW REQUESTS COMMENT).
                 (unless (bolp)
                   (insert "\n"))
                 (insert " '(")
                 (insert (prin1-to-string symbol))
                 (insert " ")
                 ;; "Output an element for this variable. ... VALUE-FORM
                 ;; is an expression to return the customized value"
                 ;; (`cus-edit.el:5245'-`:5271'): a value whose printed
                 ;; form is 60 characters or more starts on a new line
                 ;; and is re-indented by `indent-pp-sexp'.
                 (let ((val (prin1-to-string (car value))))
                   (if (< (%length val) 60)
                       (insert val)
                       (begin
                         (newline-and-indent)
                         (let ((beginning-of-val (point)))
                           (insert val)
                           (save-excursion
                             (goto-char beginning-of-val)
                             (indent-pp-sexp 1))))))
                 (when (or now (%custom-nonnil requests) (%custom-nonnil comment))
                   (insert " ")
                   (insert (prin1-to-string now))
                   (when (or (%custom-nonnil requests) (%custom-nonnil comment))
                     (insert " ")
                     (insert (prin1-to-string requests))
                     (when (%custom-nonnil comment)
                       (insert " ")
                       (insert (prin1-to-string comment)))))
                 (insert ")"))))
           saved-list)
          (if (bolp)
              (insert " "))
          (insert ")")
          (unless (eq? (following-char) #\newline)
            (insert "\n")))))

    (define (custom-save-faces)
      "Save all customized faces in `custom-file'."
      (save-excursion
        (custom-save-delete 'custom-reset-faces) ;FIXME: Never written!?
        (custom-save-delete 'custom-set-faces)
        (let ((saved-list '()))
          ;; First create a sorted list of saved faces.
          (for-each
           (lambda (symbol)
             (let ((spec (car-safe (get symbol 'theme-face))))
               (when (and (get symbol 'saved-face)
                          (and (pair? spec) (eq? 'user (car spec))))
                 (set! saved-list (cons symbol saved-list)))))
           (face-list))
          (set! saved-list
                (sort saved-list
                      (lambda (a b) (string-lessp (symbol-name a)
                                                  (symbol-name b)))))
          ;; The default face must be first, since it affects the others.
          (when (memq 'default saved-list)
            (set! saved-list
                  (cons 'default (remq 'default saved-list))))
          (unless (bolp)
            (insert "\n"))
          (insert "(custom-set-faces
 ;; custom-set-faces was added by Custom.
 ;; If you edit it by hand, you could mess it up, so be careful.
 ;; Your init file should contain only one such instance.
 ;; If there is more than one, they won't work right.\n")
          (for-each
           (lambda (symbol)
             (let* ((spec (car-safe (get symbol 'theme-face)))
                    (value (get symbol 'saved-face))
                    (now (not (or (get symbol 'face-defface-spec)
                                  (and (not (facep symbol))
                                       (not (get symbol 'force-face))))))
                    (comment (get symbol 'saved-face-comment)))
               (when (or (and spec (eq? (car spec) 'user))
                         (%custom-nonnil comment)
                         (and (%custom-null spec) (get symbol 'saved-face)))
                 ;; Don't print default face here.
                 (unless (bolp)
                   (insert "\n"))
                 (insert " '(")
                 (insert (prin1-to-string symbol))
                 (insert " ")
                 (insert (prin1-to-string value))
                 (when (or now (%custom-nonnil comment))
                   (insert " ")
                   (insert (prin1-to-string now))
                   (when (%custom-nonnil comment)
                     (insert " ")
                     (insert (prin1-to-string comment))))
                 (insert ")"))))
           saved-list)
          (if (bolp)
              (insert " "))
          (insert ")")
          (unless (eq? (following-char) #\newline)
            (insert "\n")))))

    ;;----------------------------------------------------------------
    ;; Icons (`cus-edit.el:5589'-`:6016'')
    ;;
    ;; The Customize editor for `define-icon` specifications. A method
    ;; property holds the *symbol* of a function, as every `custom-*'
    ;; widget here does; the registrations are at the end of the file,
    ;; after the definitions.
    ;;----------------------------------------------------------------

    (define-widget 'custom-icon 'custom
      "A widget for displaying an icon.
The following properties have special meanings for this widget:

:hidden-states should be a list of widget states for which the
  widget's initial contents are to be hidden.

:shown-value, if non-nil, should be a list whose `car' is the
  variable value to display in place of the current value.

:custom-style describes the widget interface style; nil is the
  default style, while `simple' means a simpler interface that
  inhibits the magic custom-state widget."
      ':format "%v"
      ':help-echo "Alter or reset this icon."
      ':documentation-property icon-documentation
      ':custom-category 'option
      ':custom-state #f
      ':custom-form #f
      ':value-create 'custom-icon-value-create
      ':hidden-states '(standard)
      ':action 'custom-icon-action
      ':custom-set 'custom-icon-set
      ':custom-mark-to-save 'custom-icon-mark-to-save
      ':custom-reset-current 'custom-redraw
      ':custom-reset-saved 'custom-icon-reset-saved
      ':custom-state-set-and-redraw 'custom-icon-state-set-and-redraw
      ':custom-reset-standard 'custom-icon-reset-standard
      ':custom-mark-to-reset-standard 'custom-icon-mark-to-reset-standard)

    (define (custom-icon-mark-to-save widget)
      "Mark user customization for icon edited by WIDGET to be saved later."
      (let* ((icon (widget-value widget))
             (value (custom--icons-widget-value
                     (car (widget-get widget ':children)))))
        (custom-push-theme 'theme-icon icon 'user 'set value)))

    (define (custom-icon-reset-saved widget)
      "Restore icon customized by WIDGET to the icon's default attributes.

If there's a theme value for the icon, resets to that.  Otherwise, resets to
its standard value."
      (let ((icon (widget-value widget)))
        (custom-push-theme 'theme-icon icon 'user 'reset)
        (custom-icon-state-set widget)
        (custom-redraw widget)))

    (define (custom-icon-state-set-and-redraw widget)
      "Set state of icon widget WIDGET and redraw it with up-to-date settings."
      (custom-icon-state-set widget)
      (custom-redraw-magic widget))

    (define (custom-icon-reset-standard widget)
      "Reset icon edited by WIDGET to its standard value."
      (let* ((icon (widget-value widget))
             (themes (get icon 'theme-icon)))
        (for-each
         (lambda (theme)
           (custom-push-theme 'theme-icon icon (car theme) 'reset))
         (or themes '()))
        (custom-save-all))
      (widget-put widget ':custom-state 'unknown)
      (custom-redraw widget))

    (define (custom-icon-mark-to-reset-standard widget)
      "Reset icon edited by WIDGET to its standard value."
      ;; "Don't mark for now, there aren't that many icons."
      (custom-icon-reset-standard widget))

    (define custom-icon-extended-menu
      ;; GNU Emacs's `custom-icon-extended-menu' (`cus-edit.el:5657').
      ;; The `:enable' forms are thunks, as the other extended menus'
      ;; are, and `custom--saving-possible-p` is the tree's reading of
      ;; the C's `(or custom-file init-file-user)'.
      ;;--------------------------------------------------------------
      (let ((map (make-sparse-keymap)))
        (define-key-after map (vector 'custom-icon-set)
          (list 'menu-item "Set for Current Session" 'custom-icon-set
                ':enable (lambda ()
                           (eq? (widget-get (*custom-actioned-widget*)
                                            ':custom-state)
                                'modified))))
        (when (custom--saving-possible-p)
          (define-key-after map (vector 'custom-icon-save)
            (list 'menu-item "Save for Future Sessions" 'custom-icon-save
                  ':enable
                  (lambda ()
                    (memq (widget-get (*custom-actioned-widget*)
                                      ':custom-state)
                          '(modified set changed))))))
        (define-key-after map (vector 'custom-redraw)
          (list 'menu-item "Undo Edits" 'custom-redraw
                ':enable
                (lambda ()
                  (memq (widget-get (*custom-actioned-widget*)
                                    ':custom-state)
                        '(modified changed)))))
        (define-key-after map (vector 'custom-icon-reset-saved)
          (list 'menu-item "Revert This Session's Customization"
                'custom-icon-reset-saved
                ':enable
                (lambda ()
                  (memq (widget-get (*custom-actioned-widget*)
                                    ':custom-state)
                        '(modified set changed rogue)))))
        (when (custom--saving-possible-p)
          (define-key-after map (vector 'custom-icon-reset-standard)
            (list 'menu-item "Erase Customization"
                  'custom-icon-reset-standard
                  ':enable
                  (lambda ()
                    (memq (widget-get (*custom-actioned-widget*)
                                      ':custom-state)
                          '(modified set changed saved rogue))))))
        map))

    (define custom-icon--images-sub-type
      '(list :format "%{%t%}:\n%v\n"
             :tag "Images"
             (const :tag "" image)
             (repeat :tag "Values"
                     (string :tag "Image filename"))
             (plist :tag "Image attributes")))

    (define custom-icon--emojis-sub-type
      '(list :format "%{%t%}:\n%v\n"
             :tag "Colorful Emojis"
             (const :tag "" emoji)
             (repeat :tag "Values"
                     (string :tag "Emoji text"))
             (plist :tag "Emoji text properties")))

    (define custom-icon--symbols-sub-type
      '(list :format "%{%t%}:\n%v\n"
             :tag "Monochrome Symbols"
             (const :tag "" symbol)
             (repeat :tag "Values"
                     (string :tag "Symbol text"))
             (plist :tag "Symbol text properties")))

    (define custom-icon--texts-sub-type
      '(list :format "%{%t%}:\n%v\n"
             :tag "Texts Only"
             (const :tag "" text)
             (repeat :tag "Values"
                     (string :tag "Text"))
             (plist :tag "Text properties")))

    (define custom-icon--type
      (list 'repeat
            ':format (concat "%{%t%}"
                             (propertize ":" 'display "")
                             "\n\n%v%i\n")
            ':tag "Icon elements:
- Only the first occurrence of a same element counts.
- Missing elements will take their default value.
- At least one element should be provided with a valid value."
            (list 'choice ':void custom-icon--texts-sub-type
                  ':extra-offset -3
                  custom-icon--images-sub-type
                  custom-icon--emojis-sub-type
                  custom-icon--symbols-sub-type
                  custom-icon--texts-sub-type)))

    (define (custom-icon-value-create widget)
      "Here is where you edit the icon's specification."
      (custom-load-widget widget)
      (unless (widget-get widget ':custom-form)
        (widget-put widget ':custom-form (custom-variable-default-form)))
      (let* ((buttons (or (widget-get widget ':buttons) '()))
             (children (widget-get widget ':children))
             (form (widget-get widget ':custom-form))
             (symbol (widget-get widget ':value))
             (tag (widget-get widget ':tag))
             (type custom-icon--type)
             (prefix (widget-get widget ':custom-prefix))
             (last (widget-get widget ':custom-last))
             (style (widget-get widget ':custom-style))
             (value (let ((shown-value (widget-get widget ':shown-value)))
                      (if shown-value
                          (car shown-value)
                          (icon-complete-spec symbol #f #t))))
             (state (or (widget-get widget ':custom-state)
                        (if (memq (custom-icon-state symbol value)
                                  (widget-get widget ':hidden-states))
                            'hidden
                            #f))))
        ;; "Transform the spec into something that agrees with the type."
        (set! value
              (mapcar
               (lambda (elem)
                 (list (car elem)
                       (icon-spec-values elem)
                       (icon-spec-keywords elem)))
               value))
        (cond ((eq? (custom-buffer-style) 'tree)
               (insert prefix (if last " `--- " " |--- "))
               (set! buttons
                     (cons (widget-create-child-and-convert
                            widget 'custom-browse-variable-tag)
                           buttons))
               (insert " " tag "\n")
               (widget-put widget ':buttons buttons))
              ((eq? state 'hidden)
               ;; "Indicate hidden value."
               (set! buttons
                     (cons (widget-create-child-and-convert
                            widget 'custom-visibility
                            ':help-echo "Show the value of this option."
                            ':on-glyph "down"
                            ':on "Hide"
                            ':off-glyph "right"
                            ':off "Show Value"
                            ':action 'custom-toggle-hide-icon
                            #f)
                           buttons))
               (insert " ")
               (set! buttons
                     (cons (widget-create-child-and-convert
                            widget 'item
                            ':format "%{%t%} "
                            ':sample-face 'custom-variable-tag
                            ':tag tag
                            ':parent widget)
                           buttons)))
              (else
               ;; "Edit mode."
               (set! buttons
                     (cons (widget-create-child-and-convert
                            widget 'custom-visibility
                            ':help-echo "Hide or show this option."
                            ':on "Hide"
                            ':off "Show"
                            ':on-glyph "down"
                            ':off-glyph "right"
                            ':action 'custom-toggle-hide-icon
                            #t)
                           buttons))
               (insert " ")
               (let* ((format (widget-get type ':format))
                      (tag-format #f))
                 (unless (string-match ":\\s-?" format)
                   (error "Bad format"))
                 (set! tag-format (substring format 0 (match-end 0)))
                 (set! buttons
                       (cons (widget-create-child-and-convert
                              widget 'item
                              ':format tag-format
                              ':action 'custom-tag-action
                              ':help-echo "Change specs of this face."
                              ':mouse-down-action 'custom-tag-mouse-down-action
                              ':button-face 'custom-variable-button
                              ':sample-face 'custom-variable-tag
                              ':tag tag)
                             buttons))
                 (set! children
                       (cons (widget-create-child-and-convert
                              widget type ':value value)
                             (or children '()))))))
        (unless (eq? (custom-buffer-style) 'tree)
          (unless (eqv? (preceding-char) #\newline)
            (widget-insert "\n"))
          ;; "Create the magic button."
          (unless (eq? style 'simple)
            (let ((magic (widget-create-child-and-convert
                          widget 'custom-magic #f)))
              (widget-put widget ':custom-magic magic)
              (set! buttons (cons magic buttons))))
          (widget-put widget ':buttons buttons)
          ;; "Insert documentation."
          (widget-put widget ':documentation-indent 3)
          (unless (and (eq? style 'simple) (eq? state 'hidden))
            (widget-add-documentation-string-button
             widget ':visibility-widget 'custom-visibility))
          ;; "Update the rest of the properties."
          (widget-put widget ':custom-form form)
          (widget-put widget ':children children)
          ;; "Now update the state."
          (if (eq? state 'hidden)
              (widget-put widget ':custom-state state)
              (custom-icon-state-set widget))
          ;; "See also."
          (unless (eq? state 'hidden)
            (when (eq? (widget-get widget ':custom-level) 1)
              (custom-add-parent-links widget))
            (custom-add-see-also widget)))))

    (define (custom-icon-action widget . rest)
      "Show the menu for `custom-icon' WIDGET.
Optional EVENT is the location for the menu."
      (let ((event (and (pair? rest) (car rest))))
        (if (eq? (widget-get widget ':custom-state) 'hidden)
            (custom-toggle-hide widget)
            (begin
              (unless (eq? (widget-get widget ':custom-state) 'modified)
                (custom-icon-state-set widget))
              (custom-redraw-magic widget)
              (parameterize ((*completion-ignore-case* #t)
                             (*custom-actioned-widget* widget))
                (let ((answer (widget-choose
                               (concat "Operation on "
                                       (custom-unlispify-tag-name
                                        (widget-get widget ':value)))
                               custom-icon-extended-menu
                               event)))
                  (when answer
                    ((%widget-function answer) widget))))))))

    (define (custom-toggle-hide-icon visibility-widget . ignore)
      "Toggle the visibility of a `custom-icon' parent widget.
By default, this signals an error if the parent has unsaved
changes."
      (let ((widget (widget-get visibility-widget ':parent)))
        (unless (eq? (widget-type widget) 'custom-icon)
          (error "Invalid widget type"))
        (custom-load-widget widget)
        (let ((state (widget-get widget ':custom-state)))
          (if (eq? state 'hidden)
              (widget-put widget ':custom-state 'unknown)
              (begin
                ;; "In normal interface, widget can't be hidden if
                ;; modified."
                (when (memq state '(invalid modified set))
                  (error "There are unsaved changes"))
                (widget-put widget ':custom-state 'hidden)))
          (custom-redraw widget)
          (widget-setup))))

    (define (custom--icons-widget-value widget)
      ;; "Transform back to the real format."
      (mapcar
       (lambda (elem)
         (cons (nth 0 elem)
               (append (nth 1 elem) (nth 2 elem))))
       (widget-value widget)))

    (define (custom-icon-set widget)
      "Set the current spec for the icon being edited by WIDGET."
      (let* ((state (widget-get widget ':custom-state))
             (child (car (widget-get widget ':children)))
             (symbol (widget-value widget))
             (val #f))
        (when (eq? state 'hidden)
          (user-error "Cannot update hidden icon"))
        (set! val (custom--icons-widget-value child))
        ;; The C's commented-out backup call is kept as a comment there;
        ;; the widget has no backup slot here either.
        (custom-push-theme 'theme-icon symbol 'user 'set val)
        (custom-redraw widget)))

    (define (custom-icon-save widget)
      "Save value of icon edited by widget WIDGET."
      (custom-set-icons (cons (widget-value widget)
                              (list
                               (custom--icons-widget-value
                                (car (widget-get widget ':children))))))
      (custom-save-all)
      (custom-icon-state-set widget)
      (custom-redraw-magic widget))

    (define (custom-icon-names)
      ;; The icon names Emacs finds with `mapatoms' and `iconp': this
      ;; tree records every `define-icon` as a `custom-icon` member of
      ;; its group (`icons--register`), so the group tree is the
      ;; registry - the same standing-in for the obarray that
      ;; `custom-variable-names` does.
      ;;--------------------------------------------------------------
      (let loop ((groups custom-group-names) (out '()))
        (if (null? groups)
            (reverse out)
            (let members ((rest (or (get (car groups) 'custom-group) '()))
                          (out out))
              (cond
               ((null? rest)
                (loop (cdr groups) out))
               ((and (pair? (car rest))
                     (pair? (cdr (car rest)))
                     (eq? (cadr (car rest)) 'custom-icon)
                     (symbol? (car (car rest)))
                     (not (memq (car (car rest)) out)))
                (members (cdr rest) (cons (car (car rest)) out)))
               (else (members (cdr rest) out)))))))

    (define-command (customize-icon icon)
      "Customize ICON."
      ;; `cus-edit.el:5930`. The completion is over the icon names
      ;; `custom-icon-names` finds; `symbol-at-point`'s simple arm is
      ;; `variable-at-point` with ANY-SYMBOL.
      ;;--------------------------------------------------------------
      (interactive
       (let* ((v (variable-at-point #t))
              (default (and (symbol? v) (iconp v) (symbol-name v)))
              (val (completing-read (format-prompt "Customize icon" default)
                                    (custom-icon-names)
                                    iconp #t #f #f default)))
         (list (if (string=? val "")
                   (if (symbol? v) v #f)
                   (string->symbol val)))))
      (unless icon
        (error "No icon specified"))
      (custom-buffer-create (list (list icon 'custom-icon))
                            (format "*Customize Icon: %s*"
                                    (custom-unlispify-tag-name icon))))

    (define (custom-icon-state-set widget . rest)
      "Set the state of WIDGET to STATE."
      (let ((value (custom--icons-widget-value
                    (car (widget-get widget ':children)))))
        (widget-put
         widget ':custom-state
         (or (and (pair? rest) (car rest))
             (custom-icon-state (widget-value widget) value)))))

    (define (custom-icon-state symbol value)
      "Return the state of customize icon SYMBOL for VALUE.
Possible return values are `standard', `saved', `set', `themed',
and `changed'."
      (cond
       ((equal? (icon-complete-spec symbol #t #t) value)
        'standard)
       ((equal? (icon-complete-spec symbol #f #t) value)
        (let ((theme-icon (get symbol 'theme-icon)))
          (if (and (pair? theme-icon) (pair? (car theme-icon))
                   (eq? (car (car theme-icon)) 'user))
              'set
              'themed)))
       (else 'changed)))

    (define (custom-theme-set-icons theme . specs)
      "Apply a list of icon specs associated with THEME.
THEME should be a symbol, and SPECS are icon name/spec pairs.
See `define-icon' for details."
      (custom-check-theme theme)
      (for-each
       (lambda (spec)
         (custom-push-theme 'theme-icon (nth 0 spec) theme 'set (nth 1 spec)))
       specs))

    (define (custom-set-icons . args)
      "Install user customizations of icon specs specified in ARGS.
These settings are registered as theme `user'.
The arguments should each be a list of the form:

  (SYMBOL EXP)

This stores EXP (without evaluating it) as the saved spec for SYMBOL."
      (apply custom-theme-set-icons 'user args))

    (define (custom-save-icons)
      "Save all customized icons in `custom-file'."
      (let ((values '()))
        (for-each
         (lambda (symbol)
           (let ((value (car-safe (get symbol 'theme-icon))))
             (when (and (pair? value) (eq? (car value) 'user))
               (set! values (cons (list symbol (cadr value)) values)))))
         (custom-icon-names))
        (save-excursion
          (custom-save-delete 'custom-set-icons)
          (when (pair? values)
            (ensure-empty-lines)
            (insert "(custom-set-icons
 ;; custom-set-icons was added by Custom.
 ;; If you edit it by hand, you could mess it up, so be careful.
 ;; Your init file should contain only one such instance.
 ;; If there is more than one, they won't work right.\n")
            (for-each
             (lambda (value)
               (unless (bolp)
                 (insert "\n"))
               (insert "  '")
               (insert (prin1-to-string value)))
             (sort values
                   (lambda (s1 s2)
                     (string<? (symbol-name (car s1))
                               (symbol-name (car s2))))))
            (insert ")\n")))))

    ;;----------------------------------------------------------------
    ;; Directory Local Variables (`cus-edit.el:6018'-`:6317'')
    ;;
    ;; The Custom-like editor for a `.dir-locals.scm'. It stands on
    ;; `(schemacs files-x)' for reading and writing the file, and on the
    ;; widget library for the specification editor. The two buffer-local
    ;; variables are accessor pairs, as every `defvar-local` is here.
    ;; The file is Scheme data (see `(schemacs files)`), so the read
    ;; below is Scheme's reader with no `nil'/`t' translation.
    ;;----------------------------------------------------------------

    (define (custom-dirlocals-widget . buffer)
      ;; `cus-edit.el:6025`, "Widget that holds the dir-locals
      ;; customizations."
      ;;--------------------------------------------------------------
      (buffer-local-value (or (and (pair? buffer) (car buffer))
                              (current-buffer))
                          'custom-dirlocals-widget #f))
    (define (set!custom-dirlocals-widget value . buffer)
      (set-buffer-local-value!
       (or (and (pair? buffer) (car buffer)) (current-buffer))
       'custom-dirlocals-widget value))

    (define (custom-dirlocals-file-widget . buffer)
      ;; `cus-edit.el:6028`, "Widget that holds the name of the
      ;; dir-locals file being customized."
      ;;--------------------------------------------------------------
      (buffer-local-value (or (and (pair? buffer) (car buffer))
                              (current-buffer))
                          'custom-dirlocals-file-widget #f))
    (define (set!custom-dirlocals-file-widget value . buffer)
      (set-buffer-local-value!
       (or (and (pair? buffer) (car buffer)) (current-buffer))
       'custom-dirlocals-file-widget value))

    (define Custom-dirlocals-mode-map
      ;; `cus-edit.el:6033`, `(defvar-keymap Custom-dirlocals-mode-map
      ;; :doc ... :full t :parent widget-keymap ...)`. The commands are
      ;; *symbols*, as in Emacs's map: the command table resolves them
      ;; at keypress, so they may name commands defined below (the same
      ;; spelling `custom-mode-map` uses).
      ;;--------------------------------------------------------------
      (let ((map (make-sparse-keymap)))
        (set-keymap-parent map widget-keymap)
        (define-key map (kbd "SPC") 'scroll-up-command)
        (define-key map (kbd "S-SPC") 'scroll-down-command)
        (define-key map (kbd "DEL") 'scroll-down-command)
        (define-key map (kbd "C-x C-s") 'Custom-dirlocals-save)
        (define-key map (kbd "q") 'Custom-buffer-done)
        (define-key map (kbd "n") 'widget-forward)
        (define-key map (kbd "p") 'widget-backward)
        map))

    (define custom-dirlocals-field-map
      ;; `cus-edit.el:6045`: "Keymap for the editable fields in the
      ;; \"*Customize Dirlocals*\" buffer ."
      ;;--------------------------------------------------------------
      (let ((map (copy-keymap custom-field-keymap)))
        (define-key map (kbd "C-x C-s") 'Custom-dirlocals-save)
        (define-key map (kbd "RET") widget-field-activate)
        map))

    (define custom-dirlocals-commands
      ;; `cus-edit.el:6052`: "Alist of specifications for Customize menu
      ;; items, tool bar icons and buttons." The same seven-element
      ;; shape as `custom-commands'.
      ;;--------------------------------------------------------------
      (list
       (list " Save Settings " 'Custom-dirlocals-save #t
             "Save Settings to the dir-locals file." "save" "Save" #t)
       (list " Undo Edits " 'Custom-dirlocals-revert-buffer #t
             "Revert buffer, undoing any editions."
             "refresh" "Undo" #t)
       (list " Help for Customize " 'Custom-help #t
             "Get help for using Customize."
             "help" "Help" #t)
       (list " Exit " 'Custom-buffer-done #t
             "Exit Customize." "exit" "Exit" #t)))

    (easy-menu-define
      Custom-dirlocals-menu (list Custom-dirlocals-mode-map
                                  custom-dirlocals-field-map)
      "Menu used in dirlocals customization buffers."
      (append
       (list "Custom" (customize-menu-create 'customize))
       (mapcar (lambda (arg)
                 (let ((tag (nth 0 arg))
                       (command (nth 1 arg))
                       (visible (nth 2 arg))
                       (help (nth 3 arg))
                       (active (nth 6 arg)))
                   (vector tag command
                           ':visible (%custom-form-value visible)
                           ':active (list 'eq? #t (list 'quote active))
                           ':help help)))
               custom-dirlocals-commands)))

    (define custom-dirlocals-tool-bar-map #f)
    ;; ^ `cus-edit.el:6081`: "Keymap for the toolbar in \"*Customize
    ;; Dirlocals*\" buffer."

    (define-widget 'custom-dirlocals-key 'menu-choice
      "Menu to choose between possible keys in a dir-locals file.

Possible values are nil, a symbol (standing for a major mode) or a directory
name."
      ':tag "Specification"
      ':value #f
      ':help-echo "Select a key for the dir-locals specification."
      ':args '((const :tag "All modes" #f)
               (symbol :tag "Major mode" fundamental-mode)
               (directory :tag "Subdirectory")))

    (define-widget 'custom-dynamic-cons 'cons
      "A cons widget that changes its 2nd type based on the 1st type."
      ':value-create 'custom-dynamic-cons-value-create)

    (define (custom-dynamic-cons-value-create widget)
      ;; GNU Emacs's `custom-dynamic-cons-value-create'
      ;; (`cus-edit.el:6088'): "Select an appropriate 2nd type for the
      ;; cons WIDGET and create WIDGET."
      ;;
      ;; The widget's `:args` is a *list of specs* and the C rewrites its
      ;; second element in place; Scheme's `(set-car! (cdr args) ...)`
      ;; is the same `(setf (nth 1 args) ...)`.
      ;;--------------------------------------------------------------
      (let* ((args (widget-get widget ':args))
             (value (widget-get widget ':value))
             (val (car value)))
        (cond
         ((eq? val 'mode)
          (set-car! (cdr args)
                    (list 'symbol ':keymap custom-dirlocals-field-map
                          ':tag "Minor mode")))
         ((eq? val 'unibyte) (set-car! (cdr args) '(boolean)))
         ((eq? val 'subdirs) (set-car! (cdr args) '(boolean)))
         ((custom-variable-p val)
          (let ((w (widget-convert (custom-variable-type val))))
            (when (custom--editable-field-p w)
              (widget-put w ':keymap custom-dirlocals-field-map))
            (set-car! (cdr args) w)))
         (else (set-car! (cdr args)
                         (list 'sexp ':keymap custom-dirlocals-field-map))))
        (widget-put (car args) ':keymap custom-dirlocals-field-map)
        (widget-group-value-create widget)))

    (define (custom-dirlocals-maybe-update-cons)
      ;; GNU Emacs's `custom-dirlocals-maybe-update-cons'
      ;; (`cus-edit.el:6128`): "If focusing out from the first widget in
      ;; a cons widget, update its value."
      ;;--------------------------------------------------------------
      (let ((w (widget-at)))
        (when (and w (widget-get w ':custom-dirlocals-symbol))
          (widget-value-set (widget-get w ':parent)
                            (cons (widget-value w) ""))
          (widget-setup))))

    (define-widget 'custom-dirlocals 'editable-list
      "An editable list to edit settings in a dir-locals file."
      ':entry-format "%i %d %v"
      ':insert-button-args '(:help-echo "Insert new specification here.")
      ':append-button-args '(:help-echo "Append new specification here.")
      ':delete-button-args '(:help-echo "Delete this specification.")
      ':args '((group :format "%v"
                      custom-dirlocals-key
                      (repeat
                       :tag "Settings"
                       :inline t
                       (custom-dynamic-cons
                        :tag "Setting"
                        (symbol :action custom-dirlocals-symbol-action
                                :custom-dirlocals-symbol #t)
                        ;; Will change according to the option being
                        ;; customized.
                        (sexp :tag "Value"))))))

    (define (custom-dirlocals-symbol-action widget . ignore)
      ;; GNU Emacs's `custom-dirlocals-symbol-action' (`:6154`):
      ;; "Action for the symbol WIDGET. Sets the value of its parent, a
      ;; cons widget, in order to create an appropriate widget to edit
      ;; the value of WIDGET. Moves point into the widget that holds the
      ;; value."
      ;;--------------------------------------------------------------
      (set! widget (or widget (widget-at)))
      (widget-value-set (widget-get widget ':parent)
                        (cons (widget-value widget) ""))
      (widget-setup)
      (widget-forward 1))

    (define (custom-dirlocals-change-file widget . ignore)
      ;; GNU Emacs's `custom-dirlocals-change-file' (`:6167`): "Switch
      ;; to a buffer to customize the dir-locals file in WIDGET."
      ;;--------------------------------------------------------------
      (customize-dirlocals (expand-file-name (widget-value widget))))

    (define (custom-dirlocals--set-widget-vars)
      ;; GNU Emacs's `custom-dirlocals--set-widget-vars' (`:6171`):
      ;; "Set local variables for the Widget library."
      ;;--------------------------------------------------------------
      (custom--initialize-widget-variables)
      (add-hook *widget-forward-hook* custom-dirlocals-maybe-update-cons
                #f #t))

    (define Custom-dirlocals-mode-hook (make-parameter '()))
    ;; ^ the `define-derived-mode` hook the call below names; Emacs's
    ;; macro defines it, this one is handed it.

    (define-derived-mode (Custom-dirlocals-mode #f "Custom dirlocals"
                                                Custom-dirlocals-mode-map
                                                Custom-dirlocals-mode-hook)
      "Major mode for customizing Directory Local Variables in current directory."
      (custom-dirlocals--set-widget-vars)
      ;; The C's `(setq-local text-conversion-style 'action)` and
      ;; `touch-screen-keyboard-function`: neither variable exists here
      ;; (no text conversion and no touch input in either front end).
      (set-buffer-local-value! (current-buffer) 'revert-buffer-function
                               Custom-dirlocals-revert-buffer)
      ;; `(setq-local tool-bar-map (or custom-dirlocals-tool-bar-map
      ;; (let ((map ...)) ...)))` - the bar is built lazily from
      ;; `custom-dirlocals-commands', through the seam `tool-bar.scm`
      ;; installs (the import cycle: tool-bar imports cus-edit).
      (let ((make-item (*tool-bar-local-item-from-menu-function*)))
        (when make-item
          (set-buffer-local-value!
           (current-buffer) 'tool-bar-map
           (or custom-dirlocals-tool-bar-map
               (let ((map (make-sparse-keymap)))
                 (for-each
                  (lambda (arg)
                    (make-item (nth 1 arg) (nth 4 arg) map
                               Custom-dirlocals-mode-map
                               ':label (nth 5 arg)))
                  custom-dirlocals-commands)
                 (set! custom-dirlocals-tool-bar-map map))))))
      (run-mode-hooks Custom-mode-hook))

    ;; "As discussed in bug#77228, deriving from `Custom-mode' would
    ;; include all the settings that are not necessary for
    ;; `customize-dirlocals' and that can break it."
    (derived-mode-add-parents 'Custom-dirlocals-mode '(Custom-mode))

    (define-syntax custom-dirlocals-with-buffer
      ;; GNU Emacs's `custom-dirlocals-with-buffer' (`:6198`): "Arrange
      ;; to execute BODY in a \"*Customize Dirlocals*\" buffer."
      ;;
      ;; "We don't use `custom-buffer-create' because the settings here
      ;; don't go into the `custom-file'." The C's `remove-overlays'
      ;; with no arguments deletes every overlay in the buffer, which is
      ;; `delete-all-overlays` here.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ body ...)
         (begin
           (switch-to-buffer "*Customize Dirlocals*")
           (parameterize ((*inhibit-read-only* #t))
             (erase-buffer))
           (delete-all-overlays (current-buffer))
           (Custom-dirlocals-mode)
           body ...
           (widget-setup)))))

    (define (custom-dirlocals-get-options)
      ;; GNU Emacs's `custom-dirlocals-get-options' (`:6204`): "Return
      ;; all options inside a custom-dirlocals widget."
      ;;--------------------------------------------------------------
      (let* ((groups (widget-get (custom-dirlocals-widget) ':children))
             (repeats (mapcar (lambda (group)
                                (nth 1 (widget-get group ':children)))
                              groups)))
        (mapcan (lambda (repeat)
                  (mapcar (lambda (w)
                            (nth 1 (widget-get w ':children)))
                          (widget-get repeat ':children)))
                repeats)))

    (define (custom-dirlocals-validate)
      ;; GNU Emacs's `custom-dirlocals-validate' (`:6214`): "Non-nil if
      ;; all customization options validate. If at least an option
      ;; doesn't validate, signals an error and moves point to the
      ;; widget with the invalid value."
      ;;--------------------------------------------------------------
      (for-each
       (lambda (opt)
         (let ((w (widget-apply opt ':validate)))
           (when w
             (goto-char (widget-get w ':from))
             ;; Emacs's `(error "%s" ...)` formats; `error` here is
             ;; Guile's `~a`.
             (error "~a" (widget-get w ':error)))))
       (custom-dirlocals-get-options))
      #t)

    (define-command (Custom-dirlocals-revert-buffer . ignore)
      ;; GNU Emacs's `Custom-dirlocals-revert-buffer' (`:6224`): "Revert
      ;; the buffer for Directory Local Variables customization."
      ;;--------------------------------------------------------------
      (interactive '())
      (customize-dirlocals (widget-get (custom-dirlocals-file-widget)
                                       ':value)))

    (define-command (Custom-dirlocals-save . ignore)
      ;; GNU Emacs's `Custom-dirlocals-save' (`:6231`): "Save the
      ;; settings to the dir-locals file being customized."
      ;;
      ;; The C edits the visited `.dir-locals.scm` buffer through
      ;; `add-dir-local-variable`/`delete-dir-local-variable` - which
      ;; leave it current and modified - then writes it and kills it "to
      ;; come back to our own buffer".
      ;;--------------------------------------------------------------
      (interactive '())
      (when (custom-dirlocals-validate)
        (let* ((file (widget-value (custom-dirlocals-file-widget)))
               (old (widget-get (custom-dirlocals-widget) ':value))
               (dirlocals (widget-value (custom-dirlocals-widget))))
          (for-each
           (lambda (spec)
             (let ((mode (car spec))
                   (settings (cdr spec)))
               (for-each
                (lambda (setting)
                  (delete-dir-local-variable mode (car setting) file))
                settings)))
           old)
          (for-each
           (lambda (spec)
             (let ((mode (car spec))
                   (settings (cdr spec)))
               (for-each
                (lambda (setting)
                  (when (memq (car setting) '(mode eval))
                    (delete-dir-local-variable mode (car setting) file))
                  (add-dir-local-variable mode (car setting) (cdr setting)
                                          file))
                (reverse settings))))
           dirlocals))
        ;; "Write the dir-locals file and kill its buffer, to come back
        ;; to our own buffer."
        (write-file (expand-file-name (buffer-file-name)) #f)
        (kill-buffer)))

    (define-command (customize-dirlocals . rest)
      ;; GNU Emacs's `customize-dirlocals' (`:6254'): "Customize
      ;; Directory Local Variables in the current directory. With
      ;; optional argument FILENAME non-nil, customize the
      ;; `.dir-locals.scm' file that FILENAME specifies."
      ;;--------------------------------------------------------------
      (interactive '())
      (let* ((filename (and (pair? rest) (car rest)))
             (file (or filename (expand-file-name dir-locals-file)))
             (dirlocals
              (when (file-exists-p file)
                (with-current-buffer (find-file-noselect file)
                  (goto-char (point-min))
                  (prog1
                      ;; `(condition-case _ (read (current-buffer))
                      ;; (end-of-file nil))`: this tree's reader answers
                      ;; the eof object instead of signalling, so that
                      ;; is the nil.
                      (let* ((datum (read (open-input-string
                                           (buffer-substring-no-properties
                                            (point) (point-max))))))
                        (if (eof-object? datum) #f datum))
                    (kill-buffer))))))
        (custom-dirlocals-with-buffer
         (widget-insert
          "This buffer is for customizing the Directory Local Variables in:\n")
         (set!custom-dirlocals-file-widget
          (widget-create (list 'file ':action custom-dirlocals-change-file
                               file)))
         (widget-insert
          (substitute-command-keys
           "\nTo select another file, edit the above field and hit RET.\n\nAfter you enter a user option name under the symbol field,\nbe sure to press \\`RET' or \\`TAB', so that the field that holds the\nvalue changes to an appropriate field for the option.\n\nType \\`C-x C-s' when you've finished editing it, to save the\nsettings to the file."))
         (widget-insert "\n\n\n")
         (widget-create 'push-button ':tag " Revert "
                        ':action Custom-dirlocals-revert-buffer)
         (widget-insert " ")
         (widget-create 'push-button ':tag " Save Settings "
                        ':action Custom-dirlocals-save)
         (widget-insert "\n\n")
         (set!custom-dirlocals-widget
          (widget-create 'custom-dirlocals ':value dirlocals))
         (set-buffer-local-value! (current-buffer) 'default-directory
                                  (file-name-directory-part file))
         (goto-char (point-min)))))

    ;; `widget-apply` resolves a method named by a symbol through its
    ;; registry; the two method names above are plain functions.
    (widget-register-function! 'custom-dynamic-cons-value-create
                               custom-dynamic-cons-value-create)
    ;; The icon widget's methods (`cus-edit.el:5589'-`:6016').
    (widget-register-function! 'custom-icon-value-create
                               custom-icon-value-create)
    (widget-register-function! 'custom-icon-action custom-icon-action)
    (widget-register-function! 'custom-icon-set custom-icon-set)
    (widget-register-function! 'custom-icon-mark-to-save
                               custom-icon-mark-to-save)
    (widget-register-function! 'custom-icon-reset-saved
                               custom-icon-reset-saved)
    (widget-register-function! 'custom-icon-state-set-and-redraw
                               custom-icon-state-set-and-redraw)
    (widget-register-function! 'custom-icon-reset-standard
                               custom-icon-reset-standard)
    (widget-register-function! 'custom-icon-mark-to-reset-standard
                               custom-icon-mark-to-reset-standard)
    (widget-register-function! 'custom-toggle-hide-icon
                               custom-toggle-hide-icon)

    ;; `describe-variable-custom-version-info` reads the package alist
    ;; through this seam, because that library is below this one - see
    ;; the parameter's note there.
    (*customize-package-emacs-version-alist-function*
     (lambda () customize-package-emacs-version-alist))

    ))
