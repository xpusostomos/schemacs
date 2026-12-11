(define-library (schemacs external magit magit-mode)
  ;; GNU Magit's `lisp/magit-mode.el' (Magit 4.7.2), ported in the file's
  ;; order: the abstract major mode `magit-mode' most other Magit modes
  ;; derive from, and the machinery that creates and refreshes its
  ;; buffers.
  ;;
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **What a reader has to know before comparing it to the C.**
  ;;
  ;;   * A `defcustom' keeps its bare Emacs name and is a parameter, read
  ;;     by calling it. A `defvar' that Magit `let'-binds is a starred
  ;;     parameter; one only read and `setq`-ed is a plain variable.
  ;;     `define-magit-local' below is the tree's `defvar-local': an
  ;;     accessor over a buffer slot and its `set!NAME` writer.
  ;;   * Hooks are parameters; `add-hook` takes the parameter object.
  ;;     `run-hooks` dereferences a parameter, which is why the option
  ;;     holds the procedure rather than Emacs's symbol.
  ;;   * `defun` -> `define`, `defun` with an `(interactive ...)` ->
  ;;     `define-command`.
  ;;   * The file's read-symbol-shorthands block is the import renames
  ;;     magit-base and magit-section already carry: `and$', `cond-let',
  ;;     `and-let*', `and-let', `if-let*', `if-let', `when-let*',
  ;;     `when-let', `while-let*', `while-let'. llama's `##' cannot be
  ;;     read by Guile and becomes `(llama ...)' where it occurs; the one
  ;;     use here (`(##apply #'set-local %)') is a `lambda`.
  ;;
  ;; **Two Lisp-2 collisions, handled as the tree handles them.**
  ;; `magit-buffer-file-name' is both a buffer-local variable and a
  ;; function in Emacs. `(schemacs external magit magit-git)' already
  ;; defines the *function* under that name (over the seam this library
  ;; installs), so the variable's accessor pair here is
  ;; `magit-buffer-file-name-value` / `set!magit-buffer-file-name-value`
  ;; and the implementation is `magit--buffer-file-name`.
  ;; `magit-buffer-revision' is likewise both; the accessor pair keeps the
  ;; name and the function is `magit--buffer-revision`.
  ;;
  ;; **`magit--refresh-buffer-function`.** Emacs computes a symbol name
  ;; with `intern` and asks `functionp`; there is no obarray here. The
  ;; port keeps a registry (`register-magit-refresh-buffer!`) that the
  ;; mode libraries fill as they are ported, keyed by the major-mode
  ;; symbol, and the answer keeps Emacs's shape (a thunk that erases the
  ;; buffer and runs the mode's refresh function inside
  ;; `save-excursion`).
  ;;
  ;; **Named gaps**, each for something this tree does not have:
  ;;
  ;;   * `info' - `magit-info' signals, naming the missing package.
  ;;   * `elp' - `magit-profile-refresh-buffer' and
  ;;     `magit-toggle-profiling' signal, naming it.
  ;;   * `hi-lock' - the mode sets the buffer slot `hi-lock-mode' and
  ;;     `hi-lock-use-overlays', as Emacs does, and the refresh calls
  ;;     `hi-lock-revert-buffer-rehighlight' through
  ;;     `*hi-lock-revert-buffer-rehighlight-function*` (empty until
  ;;     hi-lock is ported).
  ;;   * `bookmark.el` - the mode sets `bookmark-make-record-function'
  ;;     to the symbol `magit--make-bookmark', which magit-section.scm
  ;;     names as its bookmark gap.
  ;;   * `isearch-filter-predicate` is set buffer-locally to
  ;;     `magit-section--open-temporarily`; this tree's isearch does not
  ;;     consult it (a named departure), so nothing reads it yet.
  ;;   * `magit-wip' - `*magit-wip-mode*`, `*magit-wip-get-ref*` and
  ;;     `*magit-wip-commit-worktree*` are seams, installed by
  ;;     magit-wip.scm as it loads.
  ;;   * `magit--blob-cache-zap` is a seam (`*magit--blob-cache-zap*`),
  ;;     a no-op until magit-files.scm is ported.
  ;;   * `server.el` is not needed by this file; its two users are in
  ;;     magit-git.scm.
  ;;
  ;; **Placement departures**: the options whose standard is a procedure
  ;; defined later in the file are declared with an empty standard and
  ;; have it installed after the definition, because a Scheme parameter
  ;; needs its value when it is made where Elisp's `defvar` does not
  ;; (magit-section.scm's `magit-section-set-visibility-hook` precedent).
  ;; `magit-buffer-file-name` and `magit-buffer-revision` are the Lisp-2
  ;; collisions above. `magit-repository-local-delete`'s `(setf cache
  ;; ...)` rebinds the local variable and never updates the alist, which
  ;; is upstream's behaviour (Emacs's `setf` expands to `setq`), and is
  ;; copied rather than "fixed".
  ;;------------------------------------------------------------

  (import
    (scheme base)
    (only (guile) gensym syntax syntax-case syntax->datum datum->syntax quasisyntax unsyntax unsyntax-splicing
          make-hash-table hashq-set! hashq-ref)
    ;; The external condition renames: the same list magit-base and
    ;; magit-section carry, from this file's read-symbol-shorthands.
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$)
            (cond-let--thread$ thread$)
            (cond-let--when$ when$)
            (cond-let--and-let* and-let*)
            (cond-let--and-let and-let)
            (cond-let--if-let* if-let*)
            (cond-let--if-let if-let)
            (cond-let--when-let* when-let*)
            (cond-let--when-let when-let)
            (cond-let--while-let* while-let*)
            (cond-let--while-let while-let))
    (only (schemacs external cond-let cond-let) cond-let)
    (schemacs external llama llama)
    (only (schemacs external magit magit-base)
          magit-hook-custom-get)
    (only (schemacs external magit magit-git)
          magit-toplevel magit--toplevel-safe magit-file-tracked-p
          magit-rev-parse-safe magit-inside-worktree-p magit-with-toplevel
          magit--host-git-version-cache magit-githook-directory
          magit-buffer-file-name
          *magit--refresh-cache*
          *magit-get-mode-buffer-function*
          *magit-buffer-file-name-function*)
    (only (schemacs external magit magit)
          magit-header-line)
    (only (schemacs external magit magit-section)
          magit-section-mode magit-section-mode-map
          magit-root-section magit-current-section magit-section-at
          magit-section-get-relative-position magit-section-goto-successor
          magit-section-goto-successor--same magit-section-equal
          magit-section-show magit-section-update-highlight
          magit-section-visibility-cache
          magit-section--refreshed-buffers
          magit-section-highlight-overlays magit-section-selection-overlays
          magit-section-highlighted-sections magit-section-focused-sections
          magit-section-pre-command-section
          magit-section-cache-visibility
          magit--imenu-create-index magit--imenu-goto-function
          magit--make-bookmark
          magit--bol-position magit-insert-section
          magit-section--open-temporarily magit-section-movement-hook)
    (only (schemacs symbol-props) put)
    (only (schemacs keymap) keymap define-key set-keymap-parent)
    (only (schemacs transient) transient-current-command)
    (only (schemacs net browse-url) browse-url)
    (only (schemacs core benchmark) benchmark-elapse)
    (only (schemacs buffer)
          current-buffer buffer-name buffer-file-name buffer-base-buffer
          set!buffer-file-name buffer-live-p set-buffer with-current-buffer
          get-buffer get-buffer-create generate-new-buffer
          generate-new-buffer-name rename-buffer buffer-list
          buffer-local-value set-buffer-local-value! local-variable-p
          call-with-buffer-local *inhibit-read-only* erase-buffer
          set-buffer-modified-p default-directory
          major-mode set!major-mode)
    (only (schemacs window)
          get-buffer-window get-buffer-window-list window-prev-buffers
          set-window-prev-buffers one-window-p quit-window delete-window
          delete-other-windows delete-other-windows-vertically
          display-buffer display-buffer-reuse-window display-buffer-same-window
          display-buffer-pop-up-window display-buffer-use-some-window
          display-buffer-below-selected with-selected-window
          current-window-configuration set-window-configuration
          window-configuration-frame split-window-sensibly switch-to-buffer)
    (only (schemacs frame)
          selected-frame select-frame select-frame-set-input-focus framep
          window-frame frame-list visible-frame-list window-buffer window-list
          window-parameter set-window-parameter window-dedicated-p
          set-window-buffer! set-window-point set-window-start window-start
          selected-window window-live-p select-window
          *pre-command-hook* *post-command-hook*)
    (only (schemacs command)
          define-command prefix-numeric-value call-interactively
          current-prefix-arg)
    (only (schemacs keyboard) this-command-keys key-binding)
    (only (schemacs editfns)
          point goto-char save-excursion message current-message
          pos-bol buffer-size insert region-beginning region-end format)
    (only (schemacs simple) deactivate-mark region-active-p)
    (only (schemacs files)
          abbreviate-file-name file-name-parent-directory file-exists-p
          file-writable-p expand-file-name file-relative-name
          hack-dir-local-variables-non-file-buffer save-some-buffers
          *save-some-buffers-action-alist* save-buffer revert-buffer
          kill-buffer
          *ignored-local-variables*)
    (only (schemacs fileio)
          directory-file-name file-name-nondirectory file-name-directory)
    (only (schemacs xdisp) file-remote-p)
    (only (schemacs uniquify)
          uniquify-rationalize-file-buffer-names
          uniquify-list-buffers-directory-modes
          set!uniquify-list-buffers-directory-modes uniquify-buffer-name-style)
    (only (schemacs help)
          help-xref-stack set!help-xref-stack
          help-xref-forward-stack set!help-xref-forward-stack
          help-xref-stack-item set!help-xref-stack-item)
    (only (schemacs help-mode)
          help-xref-go-back help-xref-go-forward
          help-back-label help-forward-label)
    (only (schemacs button) define-button-type insert-text-button)
    (only (schemacs core easymenu) easy-menu-define)
    (only (schemacs face-remap) face-remap-add-relative)
    (only (schemacs custom) define-custom)
    (only (schemacs eval) defvaralias run-hook-wrapped funcall)
    (only (schemacs command)
          command-name command-record-named command-record-of
          command-procedure)

    (only (schemacs core byte-run)
          make-obsolete-variable define-obsolete-variable-alias)
    (only (schemacs core cl-macs) cl-defun cl-flet*)
    (only (schemacs core cl-lib) cl-pushnew)
    (only (schemacs core cl-seq) cl-delete)
    (only (schemacs core eieio) cl-defgeneric)
    (only (schemacs core seq) seq-filter seq-some seq-find)
    (only (schemacs core syntax-macros) dolist)
    (only (schemacs core pcase) pcase-dolist)
    (only (schemacs core derived) define-derived-mode derived-mode-p)
    (only (schemacs thingatpt) thing-at-point)
    (only (schemacs timefns) current-time float-time)
    (only (schemacs calendar time-date) time-since)
    (only (schemacs format-spec) format-spec)
    (only (schemacs subr)
          user-error run-hooks add-hook remove-hook ensure-list
          set-local purecopy kbd ignore-errors nthcdr with-temp-buffer
          assoc-delete-all)
    (only (schemacs fns)
          %substring mapcan nth line-number-at-pos identity nreverse)
    (only (schemacs data) keywordp))

  (export
    ;; Options
    magit-mode-hook magit-setup-buffer-hook magit-pre-refresh-hook
    *magit-set-buffer-margins-function*
    magit-post-refresh-hook magit-display-buffer-function
    magit-pre-display-buffer-hook magit-post-display-buffer-hook
    magit-generate-buffer-name-function magit-buffer-name-format
    magit-uniquify-buffer-names magit-bury-buffer-function
    magit-prefix-use-buffer-arguments magit-direct-use-buffer-arguments
    magit-region-highlight-hook magit-create-buffer-hook
    magit-post-create-buffer-hook magit-refresh-buffer-hook
    magit-refresh-status-buffer magit-refresh-verbose
    *magit-save-repository-buffers*
    ;; Keymap and menu
    magit-mode magit-mode-map magit-mode-menu
    ;; Commands
    magit-delete-thing magit-visit-thing magit-edit-thing magit-browse-thing
    magit-copy-thing magit-info magit-revert-buffer
    magit-refresh magit-refresh-all magit-refresh-buffer
    magit-save-repository-buffers magit-mode-bury-buffer
    magit-mode-quit-window magit-restore-window-configuration
    magit-toggle-buffer-lock magit-go-backward magit-go-forward
    magit-zap-caches magit-toggle-verbose-refresh
    magit-profile-refresh-buffer magit-toggle-profiling
    ;; Setup and display
    magit-setup-buffer magit-setup-buffer-internal
    magit-status-setup-buffer *magit-status-setup-buffer-function*
    *magit-mode-functions* register-magit-mode-function!
    *magit-setup-buffer-functions* register-magit-setup-buffer!
    magit-display-buffer magit-display-buffer-traditional
    magit-display-buffer-same-window-except-diff-v1
    magit-display-buffer-fullframe-status-v1
    magit-display-buffer-fullframe-status-topleft-v1
    magit-display-buffer-fullcolumn-most-v1
    magit-maybe-set-dedicated magit-generate-new-buffer
    magit-generate-buffer-name-default-function
    magit-hack-dir-local-variables
    ;; Buffer lookup and the local variables
    magit-mode-get-buffers magit-get-mode-buffer
    magit-buffer-revision set!magit-buffer-revision magit--buffer-revision
    magit-buffer-revision-oid set!magit-buffer-revision-oid
    magit-buffer-blob-oid set!magit-buffer-blob-oid
    magit--refresh-start-time
    magit-buffer-file-name-value set!magit-buffer-file-name-value
    magit--buffer-file-name magit-buffer-value magit-previous-section
    magit--default-directory magit-buffer-locked-p
    magit-buffer-arguments magit-buffer-upstream
    ;; Refresh machinery
    *magit-inhibit-refresh* magit-unwind-refresh-hook
    register-magit-refresh-buffer!
    magit--refresh-buffer-function magit--refresh-buffer-get-positions
    magit--refresh-buffer-set-positions
    ;; Saving, window configuration, history, repository-local cache
    magit-pre-command-hook magit-after-save-refresh-buffers
    magit-after-save-refresh-status magit-maybe-save-repository-buffers
    magit-save-repository-buffers-predicate
    magit-save-window-configuration magit-previous-window-configuration
    magit-insert-xref-buttons magit-xref-insert-button magit-xref-setup
    magit-xref-restore
    magit-repository-local-cache magit-repository-local-repository
    magit-repository-local-set
    magit-repository-local-exists-p magit-repository-local-get
    magit-repository-local-delete
    magit-preserve-section-visibility-cache
    magit-restore-section-visibility-cache
    magit-run-hook-with-benchmark magit-file-region-line-numbers
    ;; Seams for libraries that are not ported yet
    *magit-display-buffer-noselect* *magit-inhibit-save-previous-winconf*
    *magit--disable-save-buffers* *magit-wip-mode*
    *magit-wip-get-ref* *magit-wip-commit-worktree*
    *magit--blob-cache-zap* *hi-lock-revert-buffer-rehighlight-function*
    *magit--wip-inhibit-autosave*)

  (begin

    (define (%non-nil? x)
      ;; Emacs's `!NILP': false and the empty list are both nil here.
      (and x (not (null? x)) #t))

    (define-syntax define-magit-mode-local
      ;; The tree's `defvar-local' - index, magit-section.scm's
      ;; `define-magit-local`, repeated here because a library's macro
      ;; cannot be exported and this file needs the same scope.
      (lambda (stx)
        (syntax-case stx ()
          ((_ name default)
           (let* ((n (syntax->datum #'name))
                  (setter (datum->syntax
                           stx
                           (string->symbol
                            (string-append "set!" (symbol->string n)))))
                  (key (datum->syntax stx (list 'quote n))))
             (quasisyntax
              (begin
                (define (#,(syntax name))
                  (buffer-local-value (current-buffer) #,key #,(syntax default)))
                (define (#,setter value)
                  (set-buffer-local-value! (current-buffer) #,key value)))))))))

    ;;----------------------------------------------------------------
    ;; Options - `:73'
    ;;----------------------------------------------------------------

    (define-custom magit-mode-hook '()
      "Hook run when entering a mode derived from Magit mode."
      :type 'hook
      :options (list 'bug-reference-mode)
      :group 'magit-modes)

    (define-custom magit-setup-buffer-hook '()
      "Hook run by `magit-setup-buffer'.

This is run right after displaying the buffer and right before
generating or updating its content.  `magit-mode-hook' and other,
more specific, `magit-mode-*-hook's on the other hand are run
right before displaying the buffer.  Usually one of these hooks
should be used instead of this one."
      :type 'hook
      :options (list 'magit-maybe-save-repository-buffers
                     'magit-set-buffer-margins)
      :group 'magit-modes)
    ;; ^ **The standard is installed once the two functions exist**, at
    ;; the end of "Saving File-Visiting Buffers" and in magit-margin.scm
    ;; when that library is ported (see the header's placement note).

    (define-custom magit-pre-refresh-hook '()
      "Hook run before refreshing in `magit-refresh'.

This hook, or `magit-post-refresh-hook', should be used
for functions that are not tied to a particular buffer.

To run a function with a particular buffer current, use
`magit-refresh-buffer-hook' and use `derived-mode-p'
inside your function."
      :type 'hook
      :options (list 'magit-maybe-save-repository-buffers)
      :group 'magit-refresh)

    (define-custom magit-post-refresh-hook '()
      "Hook run after refreshing in `magit-refresh'.

This hook, or `magit-pre-refresh-hook', should be used
for functions that are not tied to a particular buffer.

To run a function with a particular buffer current, use
`magit-refresh-buffer-hook' and use `derived-mode-p'
inside your function."
      :type 'hook
      :options '(magit-auto-revert-buffers
                 magit-run-post-commit-hook
                 magit-run-post-stage-hook
                 magit-run-post-unstage-hook)
      :group 'magit-refresh)
    ;; ^ The C's standard is those four autoloaded symbols. Their
    ;; libraries (`magit-autorevert.el', `magit-commit.el') are not
    ;; ported and this tree's hooks hold procedures, so the standard is
    ;; empty until each library installs its own entry.

    (define-custom magit-display-buffer-function #f
      "The function used to display a Magit buffer.

All Magit buffers (buffers whose major-modes derive from
`magit-mode') are displayed using `magit-display-buffer',
which in turn uses the function specified here."
      :type 'function
      :group 'magit-buffers)
    ;; ^ Standard installed after `magit-display-buffer-traditional`.

    (define-custom magit-pre-display-buffer-hook '()
      "Hook run by `magit-display-buffer' before displaying the buffer."
      :type 'hook
      :get magit-hook-custom-get
      :options (list 'magit-save-window-configuration)
      :group 'magit-buffers)

    (define-custom magit-post-display-buffer-hook '()
      "Hook run by `magit-display-buffer' after displaying the buffer."
      :type 'hook
      :get magit-hook-custom-get
      :options (list 'magit-maybe-set-dedicated)
      :group 'magit-buffers)

    (define-custom magit-generate-buffer-name-function #f
      "The function used to generate the name for a Magit buffer."
      :type 'function
      :group 'magit-buffers)
    ;; ^ Standard installed after its default function.

    (define-custom magit-buffer-name-format "%x%M%v: %t%x"
      "The format string used to name Magit buffers.

The following %-sequences are supported:

`%m' The name of the major-mode, but with the `-mode' suffix
     removed.

`%M' Like \"%m\" but abbreviate `magit-status-mode' as `magit'.

`%v' The value the buffer is locked to, in parentheses, or an
     empty string if the buffer is not locked to a value.

`%V' Like \"%v\", but the string is prefixed with a space, unless
     it is an empty string.

`%t' The top-level directory of the working tree of the
     repository, or if `magit-uniquify-buffer-names' is non-nil
     an abbreviation of that.

`%x' If `magit-uniquify-buffer-names' is nil \"*\", otherwise the
     empty string.  Due to limitations of the `uniquify' package,
     buffer names must end with the path."
      :type 'string
      :group 'magit-buffers)

    (define-custom magit-uniquify-buffer-names #t
      "Whether to uniquify the names of Magit buffers."
      :type 'boolean
      :group 'magit-buffers)

    (define-custom magit-bury-buffer-function #f
      "The function used to bury or kill the current Magit buffer."
      :type 'function
      :group 'magit-buffers)
    ;; ^ Standard installed after `magit-mode-quit-window`.

    (define-custom magit-prefix-use-buffer-arguments 'selected
      "Whether certain prefix commands reuse arguments active in relevant buffer.

This affects the transient prefix commands `magit-diff',
`magit-log' and `magit-show-refs'.

Valid values are:
`always': Always use the set of arguments that is currently
  active in the respective buffer, provided that buffer exists
  of course.
`selected': Use the set of arguments from the respective
  buffer, but only if it is displayed in a window of the current
  frame.  This is the default.
`current': Use the set of arguments from the respective buffer,
  but only if it is the current buffer.
`never': Never use the set of arguments from the respective
  buffer."
      :type '(choice (const :tag "Always use args from buffer" always)
                     (const :tag "Use args from buffer if displayed in frame" selected)
                     (const :tag "Use args from buffer if it is current" current)
                     (const :tag "Never use args from buffer" never))
      :group 'magit-buffers)

    (define-custom magit-direct-use-buffer-arguments 'selected
      "Whether certain commands reuse arguments active in relevant buffer.

This affects certain commands such as `magit-show-commit' that
are suffixes of the diff or log transient prefix commands, but
only if they are invoked directly, i.e., *not* as a suffix.

The values are the same as for `magit-prefix-use-buffer-arguments'."
      :type '(choice (const :tag "Always use args from buffer" always)
                     (const :tag "Use args from buffer if displayed in frame" selected)
                     (const :tag "Use args from buffer if it is current" current)
                     (const :tag "Never use args from buffer" never))
      :group 'magit-buffers)

    (define-custom magit-region-highlight-hook '()
      "Functions used to highlight the region.

Each function is run with the current section as only argument
until one of them returns non-nil.  If all functions return nil,
then fall back to regular region highlighting."
      :type 'hook
      :options (list 'magit-diff-update-hunk-region)
      :group 'magit-refresh)
    ;; ^ `magit-diff-update-hunk-region` is `magit-diff.el`'s and is
    ;; not ported; the standard is empty until it is.

    (define-custom magit-create-buffer-hook '()
      "Normal hook run while creating a new `magit-mode' buffer.
Runs before the buffer is populated with sections.  Also see
`magit-post-create-buffer-hook'."
      :type 'hook
      :group 'magit-refresh)

    (define-custom magit-post-create-buffer-hook '()
      "Normal hook run after creating a new `magit-mode' buffer.
Runs after the buffer is populated with sections for the first
time.  Also see `magit-create-buffer-hook' (which runs earlier)
and `magit-refresh-buffer-hook' (which runs on every refresh)."
      :type 'hook
      :group 'magit-refresh)

    (define-custom magit-refresh-buffer-hook '()
      "Normal hook for `magit-refresh-buffer' to run after refreshing."
      :type 'hook
      :group 'magit-refresh)

    (define-custom magit-refresh-status-buffer #t
      "Whether the status buffer is refreshed after running git.

When this is non-nil, then the status buffer is automatically
refreshed after running git for side-effects, in addition to the
current Magit buffer, which is always refreshed automatically.

Only set this to nil after exhausting all other options to
improve performance."
      :type 'boolean
      :group 'magit-refresh)

    (define-custom magit-refresh-verbose #f
      "Whether to revert Magit buffers verbosely."
      :type 'boolean
      :group 'magit-refresh)

    (define-custom *magit-save-repository-buffers* #t
      "Whether to save file-visiting buffers when appropriate.

If non-nil, then all modified file-visiting buffers belonging
to the current repository may be saved before running Magit
commands and before creating or refreshing Magit buffers.
If `dontask', then this is done without user intervention, for
any other non-nil value the user has to confirm each save.

The default is t to avoid surprises, but `dontask' is the
recommended value."
      :type '(choice (const :tag "Never" nil)
                     (const :tag "Ask" t)
                     (const :tag "Save without asking" dontask))
      :group 'magit-essentials)

    ;;----------------------------------------------------------------
    ;; Key Bindings - `:351'
    ;;----------------------------------------------------------------

    (define magit-mode-map (keymap '*magit-mode-map*))
    ;; ^ `defvar-keymap magit-mode-map` (`:352'): "Parent keymap for all
    ;; keymaps of modes derived from `magit-mode'." The bindings are
    ;; command *symbols*, as Emacs stores them; a command this tree has
    ;; not ported stays an undefined key until its library lands, which
    ;; is what Emacs's autoloads make of it.
    (set-keymap-parent magit-mode-map magit-section-mode-map)

    (for-each
     (lambda (binding)
       (define-key magit-mode-map (kbd (car binding)) (cdr binding)))
     '(("C-<return>" . magit-visit-thing)
       ("RET" . magit-visit-thing)
       ("M-TAB" . magit-dired-jump)
       ("M-<tab>" . magit-section-cycle-diffs)
       ("SPC" . magit-diff-show-or-scroll-up)
       ("S-SPC" . magit-diff-show-or-scroll-down)
       ("DEL" . magit-diff-show-or-scroll-down)
       ("+" . magit-diff-more-context)
       ("-" . magit-diff-less-context)
       ("0" . magit-diff-default-context)
       ("a" . magit-cherry-apply)
       ("A" . magit-cherry-pick)
       ("b" . magit-branch)
       ("B" . magit-bisect)
       ("c" . magit-commit)
       ("C" . magit-clone)
       ("d" . magit-diff)
       ("D" . magit-diff-refresh)
       ("e" . magit-ediff-dwim)
       ("E" . magit-ediff)
       ("f" . magit-fetch)
       ("F" . magit-pull)
       ("g" . magit-refresh)
       ("G" . magit-refresh-all)
       ("h" . magit-dispatch)
       ("?" . magit-dispatch)
       ("H" . magit-describe-section)
       ("i" . magit-gitignore)
       ("I" . magit-init)
       ("j" . magit-status-quick)
       ("J" . magit-display-repository-buffer)
       ("k" . magit-delete-thing)
       ("K" . magit-file-untrack)
       ("l" . magit-log)
       ("L" . magit-log-refresh)
       ("m" . magit-merge)
       ("M" . magit-remote)
       ("o" . magit-submodule)
       ("O" . magit-subtree)
       ("P" . magit-push)
       ("q" . magit-mode-bury-buffer)
       ("Q" . magit-git-command)
       (":" . magit-git-command)
       ("r" . magit-rebase)
       ("R" . magit-file-rename)
       ("s" . magit-stage-files)
       ("S" . magit-stage-modified)
       ("t" . magit-tag)
       ("T" . magit-notes)
       ("u" . magit-unstage-files)
       ("U" . magit-unstage-all)
       ("v" . magit-revert-no-commit)
       ("V" . magit-revert)
       ("w" . magit-am)
       ("W" . magit-patch)
       ("x" . magit-reset-quickly)
       ("X" . magit-reset)
       ("y" . magit-show-refs)
       ("Y" . magit-cherry)
       ("z" . magit-stash)
       ("Z" . magit-worktree)
       ("%" . magit-worktree)
       ("$" . magit-process-buffer)
       ("!" . magit-run)
       (">" . magit-sparse-checkout)
       ("C-c C-c" . magit-dispatch)
       ("C-c C-r" . magit-next-reference)
       ("C-c C-e" . magit-edit-thing)
       ("C-c C-o" . magit-browse-thing)
       ("C-c C-w" . magit-copy-thing)
       ("C-w" . magit-copy-section-value)
       ("M-w" . magit-copy-buffer-revision)))

    ;; The four `<remap>` keys. A remap key is the vector `[remap
    ;; COMMAND]`, the same spelling `suppress-keymap` uses.
    (define-key magit-mode-map (vector 'remap 'mouse-set-point)
                'magit-mouse-set-point)
    (define-key magit-mode-map (vector 'remap 'back-to-indentation)
                'magit-back-to-indentation)
    (define-key magit-mode-map (vector 'remap 'previous-line)
                'magit-previous-line)
    (define-key magit-mode-map (vector 'remap 'next-line)
                'magit-next-line)
    (define-key magit-mode-map (vector 'remap 'evil-previous-line)
                'evil-previous-visual-line)
    (define-key magit-mode-map (vector 'remap 'evil-next-line)
                'evil-next-visual-line)

    (define-command (magit-delete-thing)
      "This is a placeholder command, which signals an error if called.
Where applicable, other keymaps remap this command to another,
which actually deletes the thing at point."
      (interactive)
      (user-error "There is no thing at point that could be deleted"))

    (define-command (magit-visit-thing)
      "This is a placeholder command, which may signal an error if called.
Where applicable, other keymaps remap this command to another,
which actually visits the thing at point."
      (interactive)
      (cond-let
        ((eq? transient-current-command 'magit-dispatch)
         (call-interactively (key-binding (this-command-keys))))
        (#(url (thing-at-point 'url #t))
         (browse-url url))
        ((user-error "There is no thing at point that could be visited"))))

    (define-command (magit-edit-thing)
      "This is a placeholder command, which may signal an error if called.
Where applicable, other keymaps remap this command to another,
which actually lets you edit the thing at point, likely in another
buffer."
      (interactive)
      (if (eq? transient-current-command 'magit-dispatch)
          (call-interactively (key-binding (this-command-keys)))
          (user-error "There is no thing at point that could be edited")))

    (define-command (magit-browse-thing)
      "This is a placeholder command, which may signal an error if called.
Where applicable, other keymaps remap this command to another,
which actually visits thing at point using `browse-url'."
      (interactive)
      (let ((url (thing-at-point 'url #t)))
        (if url
            (browse-url url)
            (user-error "There is no thing at point that could be browsed"))))

    (define-command (magit-copy-thing)
      "This is a placeholder command, which signals an error if called.
Where applicable, other keymaps remap this command to another,
which actually copies some representation of the thing at point
to the kill ring."
      (interactive)
      (user-error "There is no thing at point that we know how to copy"))

    (define-command (magit-info)
      "Visit the Magit manual."
      (interactive)
      ;; `(info "magit")` in Emacs. `info.el` is not ported, so the
      ;; command says so rather than opening nothing.
      (user-error "The Magit manual needs Info, which is not ported"))

    (easy-menu-define magit-mode-menu magit-mode-map
      "Magit menu."
      ;; Similar to `magit-dispatch' but exclude the commands that are
      ;; available from context menus or submenus. The items whose
      ;; commands this tree has not ported are still listed, as Emacs
      ;; lists them through autoloads; a click on one signals until its
      ;; library lands.
      '("Magit"
        "---" "Inspect"
        #("     Bisect..." magit-bisect #t)
        #("     Cherries..." magit-cherry #t)
        #("     Diff..." magit-diff #t)
        #("     Ediff..." magit-ediff #t)
        #("     Log..." magit-log #t)
        #("     References..." magit-show-refs #t)
        "---" "Manipulate"
        #("     Commit..." magit-commit #t)
        #("     Stash..." magit-stash #t)
        #("     Tag..." magit-tag #t)
        "---"
        #("     Branch..." magit-branch #t)
        #("     Remote..." magit-remote #t)
        "---"
        #("     Merge..." magit-merge #t)
        #("     Rebase..." magit-rebase #t)
        "---" "Transfer"
        #("     Fetch..." magit-fetch #t)
        #("     Pull..." magit-pull #t)
        #("     Push..." magit-push #t)
        "---" "Setup"
        #("     Clone..." magit-clone #t)
        #("     Ignore..." magit-gitignore #t)
        #("     Init..." magit-init #t)
        "---"
        ("Advanced"
         #("Run..." magit-run #t)
         "---"
         #("Apply patches..." magit-am #t)
         #("Format patches..." magit-patch #t)
         "---"
         #("Note..." magit-notes #t)
         "---"
         #("Submodule..." magit-submodule #t)
         #("Subtree..." magit-subtree #t)
         #("Worktree..." magit-worktree #t))
        "---"
        #("Show command dispatcher..." magit-dispatch #t)
        #("Show manual" magit-info #t)
        #("Show another buffer" magit-display-repository-buffer #t)
        "---"
        ("Change buffer arguments"
         #("Diff arguments" magit-diff-refresh #t)
         #("Log arguments" magit-log-refresh #t))
        #("Refresh buffer" magit-refresh #t)
        #("Bury buffer" magit-mode-bury-buffer #t)))

    ;;----------------------------------------------------------------
    ;; Mode - `:583'
    ;;----------------------------------------------------------------

    (define-derived-mode (magit-mode magit-section-mode "Magit"
                        magit-mode-map magit-mode-hook)
      "Parent major mode from which Magit major modes inherit.

Magit is documented in info node `(magit)'."
      :interactive #f
      :group 'magit
      (magit-hack-dir-local-variables)
      (face-remap-add-relative 'header-line 'magit-header-line)
      (set-buffer-local-value! (current-buffer) 'mode-line-process
                               (magit-repository-local-get 'mode-line-process))
      (set-buffer-local-value! (current-buffer) 'revert-buffer-function
                               magit-revert-buffer)
      (set-buffer-local-value! (current-buffer)
                               'bookmark-make-record-function
                               magit--make-bookmark)
      ;; ^ The procedure, not Emacs's symbol: a symbol has no function
      ;; cell here (`bookmark-make-record` funcalls the slot's value).
      (set-buffer-local-value! (current-buffer) 'imenu-create-index-function
                               magit--imenu-create-index)
      (set-buffer-local-value! (current-buffer) 'imenu-default-goto-function
                               magit--imenu-goto-function)
      (set-buffer-local-value! (current-buffer) 'isearch-filter-predicate
                               magit-section--open-temporarily)
      (set-buffer-local-value! (current-buffer) 'hi-lock-use-overlays #t))

    (define (magit-hack-dir-local-variables)
      "Like `hack-dir-local-variables-non-file-buffer' but ignore some variables."
      (parameterize
          ((*ignored-local-variables*
            (cons 'show-trailing-whitespace (*ignored-local-variables*))))
        (hack-dir-local-variables-non-file-buffer)))

    ;;----------------------------------------------------------------
    ;; Local Variables - `:618'
    ;;----------------------------------------------------------------

    (defvaralias 'magit-buffer-refname 'magit-buffer-revision)
    (define-magit-mode-local magit-buffer-revision #f)
    (define-magit-mode-local magit-buffer-revision-oid #f)
    (define-magit-mode-local magit-buffer-blob-oid #f)
    (define-magit-mode-local magit-buffer-file-name-value #f)
    (put 'magit-buffer-revision 'permanent-local #t)
    (put 'magit-buffer-revision-oid 'permanent-local #t)
    (put 'magit-buffer-blob-oid 'permanent-local #t)
    (put 'magit-buffer-file-name-value 'permanent-local #t)
    ;; ^ The variable Emacs spells `magit-buffer-file-name` is the
    ;; accessor `magit-buffer-file-name-value` here; the function of the
    ;; Emacs name lives in magit-git.scm, which cannot also export a
    ;; variable (see the header).

    (define-magit-mode-local magit-buffer-arguments #f)
    (make-obsolete-variable
     'magit-buffer-arguments
     "use a mode- or package-specific `magit-buffer-{*}-args' instead"
     "magit 4.6.0")
    (define-magit-mode-local magit-buffer-upstream #f)
    (make-obsolete-variable
     'magit-buffer-upstream
     "use a mode- or package-specific `magit-buffer-{*}-upstream' instead"
     "magit 4.6.0")
    (define-obsolete-variable-alias 'magit-buffer-range-hashed
      'magit-buffer-diff-range-oids "magit 4.6.0")
    (define-obsolete-variable-alias 'magit-buffer-revisions
      'magit-buffer-log-revisions "magit 4.6.0")
    (define-obsolete-variable-alias 'magit-buffer-revision-hash
      'magit-buffer-revision-oid "magit 4.6.0")
    (define-obsolete-variable-alias 'magit-buffer-typearg
      'magit-buffer-diff-typearg "magit 4.6.0")

    (define (magit--buffer-file-name)
      "Return `magit-buffer-file-name' or if that is nil `buffer-file-name'.
In an indirect buffer get the value for its base buffer."
      ;; Emacs: `(or magit-buffer-file-name
      ;;            (buffer-file-name (buffer-base-buffer)))`. The
      ;; variable is this library's accessor; the function name belongs
      ;; to magit-git.scm's seam, which this definition is installed on.
      (or (magit-buffer-file-name-value)
          (buffer-file-name (buffer-base-buffer))))

    (define (magit--buffer-revision)
      "Return `magit-buffer-revision' or if that is nil \"{worktree}\".
If not visiting a blob or file, or the file isn't being tracked,
return nil.  If visiting a blob but `magit-buffer-revision' is nil,
return nil."
      (or (magit-buffer-revision)
          (and (buffer-file-name)
               (magit-file-tracked-p (buffer-file-name))
               "{worktree}")))

    (cl-defgeneric magit-buffer-value ()
      "Return the value of the current buffer.
The \"value\" identifies what is being displayed in the buffer.
The buffer's major-mode should derive from `magit-section-mode'."
      #f)

    (define-magit-mode-local magit-previous-section #f)
    (put 'magit-previous-section 'permanent-local #t)

    ;;----------------------------------------------------------------
    ;; Setup Buffer - `:647'
    ;;----------------------------------------------------------------

    (define *magit-mode-functions* (make-hash-table))
    (define (register-magit-mode-function! mode function)
      ;; mode symbol -> its mode function. Emacs's `(funcall mode)` reads
      ;; the function through the obarray, including for a mode defined
      ;; with `:interactive nil' (which this tree does not register as a
      ;; command); a mode library registers its own function here.
      (hashq-set! *magit-mode-functions* mode function))

    (define *magit-setup-buffer-functions* (make-hash-table))
    (define (register-magit-setup-buffer! mode function)
      ;; mode symbol -> its `MODE-setup-buffer' function, the tree's
      ;; stand-in for Emacs's `intern' of the computed name (there is no
      ;; obarray here). `magit-bookmark' calls it when restoring a
      ;; bookmark; each mode library registers its own as it loads.
      (hashq-set! *magit-setup-buffer-functions* mode function))

    (define-syntax magit-setup-buffer
      ;; "(mode &optional locked &key buffer directory
      ;; initial-section select-section &rest bindings)", Emacs's macro
      ;; at `:649'. The keyword arguments are kept as the data the
      ;; callee's `&key' reads; each binding `(VAR FORM)' becomes
      ;; `(list 'VAR FORM)` so `magit-setup-buffer-internal` can apply it
      ;; with `set-local`, as the C does through `(list ',var ,form)`.
      ;;
      ;; **A procedural macro, and the datum is rebuilt with the call
      ;; site's context.** `syntax-rules` cannot say "any number of
      ;; keyword/value pairs, then the bindings", so the arguments are
      ;; taken as data (`syntax->datum`) and the expansion is
      ;; `(datum->syntax stx ...)` - every name in it, generated and
      ;; caller-written, resolves where the macro was used, which is
      ;; where Emacs's macro leaves them too. The keywords are emitted
      ;; as quoted data because Guile's reader makes `:key` an ordinary
      ;; symbol that does not self-evaluate.
      ;;--------------------------------------------------------------
      (lambda (stx)
        (let* ((datum (syntax->datum stx))
               (mode (list-ref datum 1))
               (locked (list-ref datum 2))
               (rest (cddr (cdr datum))))
          (let loop ((items rest) (bindings '()) (kwargs '()))
            (cond ((null? items)
                   (let ((binding-forms
                          (map (lambda (b)
                                 (list 'list (list 'quote (car b)) (cadr b)))
                               (reverse bindings)))
                         (kw-forms
                          (apply append
                                 (map (lambda (pair)
                                        (list (list 'quote (car pair))
                                              (cdr pair)))
                                      (reverse kwargs)))))
                     (datum->syntax
                      stx
                      (append
                       (list 'magit-setup-buffer-internal mode locked
                             (cons 'list binding-forms))
                       kw-forms))))
                  ((keywordp (car items))
                   (loop (cddr items) bindings
                         (cons (cons (car items) (cadr items)) kwargs)))
                  (else
                   (loop (cdr items) (cons (car items) bindings) kwargs)))))))

    (cl-defun magit-setup-buffer-internal
        (mode locked bindings &key buffer directory initial-section
                                  select-section)
      ;; **MODE is a mode symbol** - Emacs's callers pass `#'mode', a
      ;; function designator that evaluates to the symbol, and the
      ;; buffer lookups need the symbol. `funcall mode` is Emacs
      ;; reading through the obarray; here the mode function is the
      ;; symbol's command, so it is resolved (a procedure is also
      ;; accepted, its symbol recovered through the command record).
      (let* ((mode-symbol
              (if (symbol? mode)
                  mode
                  (string->symbol (command-name (command-record-of mode)))))
             (mode-func
              (if (symbol? mode)
                  (or (hashq-ref *magit-mode-functions* mode)
                      (let ((command (command-record-named
                                      (symbol->string mode))))
                        (and command (command-procedure command)))
                      (error "No function for mode ~a" mode))
                  mode))
             (mode mode-symbol)
             (value (and locked
                         (with-temp-buffer
                           (for-each
                            (lambda (b) (set-local (car b) (cadr b)))
                            bindings)
                           (set!major-mode (current-buffer) mode)
                           (magit-buffer-value))))
             (buffer (if buffer
                         (get-buffer-create buffer)
                         (magit-get-mode-buffer mode value)))
             (section (and buffer (magit-current-section)))
             (created (not buffer)))
        (unless buffer
          (set! buffer (magit-generate-new-buffer mode value)))
        (with-current-buffer buffer
          (set!magit-previous-section section)
          (when directory
            (set-buffer-local-value! (current-buffer) 'default-directory
                                     directory))
          (funcall mode-func)
          (magit-xref-setup magit-setup-buffer-internal bindings)
          (for-each (lambda (b) (set-local (car b) (cadr b))) bindings)
          (when created
            (run-hooks magit-create-buffer-hook)))
        (magit-display-buffer buffer)
        (with-current-buffer buffer
          (run-hooks magit-setup-buffer-hook)
          (magit-refresh-buffer created
                                ':initial-section initial-section
                                ':select-section select-section)
          (when created
            (run-hooks magit-post-create-buffer-hook)))
        buffer))

    ;; `magit-status.el''s `magit-status-setup-buffer' and the seam it is
    ;; wired through. magit-status.scm is not ported, and this library is
    ;; the lowest place both magit-diff.scm and magit-repos.scm can
    ;; reach it, so it lives here until that file lands - a placement
    ;; departure (magit-repos.scm's header said the same while it kept
    ;; its own copy).
    (define *magit-status-setup-buffer-function* (make-parameter #f))
    (define (magit-status-setup-buffer directory)
      (if (*magit-status-setup-buffer-function*)
          ((*magit-status-setup-buffer-function*) directory)
          (user-error "magit-status: load `(schemacs external magit magit-all)' first")))

    ;;----------------------------------------------------------------
    ;; Display Buffer - `:700'
    ;;----------------------------------------------------------------

    (define *magit-display-buffer-noselect* (make-parameter #f))
    ;; ^ `defvar magit-display-buffer-noselect` (`:704'): "If non-nil,
    ;; then `magit-display-buffer' doesn't call `select-window'."
    ;; Magit's other libraries `let`-bind it, so it is a parameter.

    (define (magit-display-buffer buffer . display-function-arg)
      "Display BUFFER in some window and maybe select it.

If optional DISPLAY-FUNCTION is non-nil, then use that to display
the buffer.  Otherwise use `magit-display-buffer-function', which
is the normal case.

Then, unless `magit-display-buffer-noselect' is non-nil, select
the window which was used to display the buffer.

Also run the hooks `magit-pre-display-buffer-hook'
and `magit-post-display-buffer-hook'."
      (let ((display-function (and (pair? display-function-arg)
                                   (car display-function-arg))))
        (with-current-buffer buffer
          (run-hooks magit-pre-display-buffer-hook))
        (let ((window (funcall (or display-function
                                   (magit-display-buffer-function))
                               buffer)))
          (unless (*magit-display-buffer-noselect*)
            (let ((old-frame (selected-frame))
                  (new-frame (window-frame window)))
              (select-window window)
              (unless (eq? old-frame new-frame)
                (select-frame-set-input-focus new-frame)))))
        (with-current-buffer buffer
          (run-hooks magit-post-display-buffer-hook))))

    (define (magit-display-buffer-traditional buffer)
      "Display BUFFER the way this has traditionally been done."
      (display-buffer
       buffer (if (and (derived-mode-p 'magit-mode)
                       (not (memq (with-current-buffer buffer (major-mode))
                                  '(magit-process-mode
                                    magit-revision-mode
                                    magit-diff-mode
                                    magit-stash-mode
                                    magit-status-mode))))
                  '(display-buffer-same-window)
                  #f)))

    (define (magit-display-buffer-same-window-except-diff-v1 buffer)
      "Display BUFFER in the selected window except for some modes.
If a buffer's `major-mode' derives from `magit-diff-mode' or
`magit-process-mode', display it in another window.  Display all
other buffers in the selected window."
      (display-buffer
       buffer (if (with-current-buffer buffer
                    (derived-mode-p 'magit-diff-mode 'magit-process-mode))
                  '(nil (inhibit-same-window . #t))
                  '(display-buffer-same-window))))

    (define (magit--display-buffer-fullframe buffer alist)
      (let ((window (or (display-buffer-reuse-window buffer alist)
                        (display-buffer-same-window buffer alist)
                        (display-buffer-pop-up-window buffer alist)
                        (display-buffer-use-some-window buffer alist))))
        (when window
          (delete-other-windows window)
          window)))

    (define (magit-display-buffer-fullframe-status-v1 buffer)
      "Display BUFFER, filling entire frame if BUFFER is a status buffer.
Otherwise, behave like `magit-display-buffer-traditional'."
      (if (eq? (with-current-buffer buffer (major-mode)) 'magit-status-mode)
          (display-buffer buffer '(magit--display-buffer-fullframe))
          (magit-display-buffer-traditional buffer)))

    (define (magit--display-buffer-topleft buffer alist)
      (or (display-buffer-reuse-window buffer alist)
          (let ((window2 (display-buffer-pop-up-window buffer alist)))
            (when window2
              (let ((window1 (get-buffer-window))
                    (buffer1 (current-buffer))
                    (buffer2 (window-buffer window2))
                    (w2-quit-restore (window-parameter window2 'quit-restore)))
                (set-window-buffer! window1 buffer2)
                (set-window-buffer! window2 buffer1)
                (select-window window2)
                ;; Swap some window state that `magit-mode-quit-window' and
                ;; `quit-restore-window' inspect.
                (set-window-prev-buffers window2
                                         (cdr (window-prev-buffers window1)))
                (set-window-prev-buffers window1 '())
                (set-window-parameter window2 'magit-dedicated
                                      (window-parameter window1 'magit-dedicated))
                (set-window-parameter window1 'magit-dedicated #t)
                (set-window-parameter window1 'quit-restore
                                      (list 'window 'window
                                            (nth 2 w2-quit-restore)
                                            (nth 3 w2-quit-restore)))
                (set-window-parameter window2 'quit-restore #f)
                window1)))))

    (define (magit-display-buffer-fullframe-status-topleft-v1 buffer)
      "Display BUFFER, filling entire frame if BUFFER is a status buffer.
When BUFFER derives from `magit-diff-mode' or
`magit-process-mode', try to display BUFFER to the top or left of
the current buffer rather than to the bottom or right, as
`magit-display-buffer-fullframe-status-v1' would.  Whether the
split is made vertically or horizontally is determined by
`split-window-preferred-function'."
      (display-buffer
       buffer
       (cond ((eq? (with-current-buffer buffer (major-mode))
                   'magit-status-mode)
              '(magit--display-buffer-fullframe))
             ((with-current-buffer buffer
                (derived-mode-p 'magit-diff-mode 'magit-process-mode))
              '(magit--display-buffer-topleft))
             (else '(display-buffer-same-window)))))

    (define (magit--display-buffer-fullcolumn buffer alist)
      (let ((window (or (display-buffer-reuse-window buffer alist)
                        (display-buffer-same-window buffer alist)
                        (display-buffer-below-selected buffer alist))))
        (when window
          (delete-other-windows-vertically window)
          window)))

    (define (magit-display-buffer-fullcolumn-most-v1 buffer)
      "Display BUFFER using the full column except in some cases.
For most cases where BUFFER's `major-mode' derives from
`magit-mode', display it in the selected window and grow that
window to the full height of the frame, deleting other windows in
that column as necessary.  However, display BUFFER in another
window if 1) BUFFER's mode derives from `magit-process-mode', or
2) BUFFER's mode derives from `magit-diff-mode', provided that
the mode of the current buffer derives from `magit-log-mode' or
`magit-cherry-mode'."
      (display-buffer
       buffer
       (cond ((and (or (buffer-local-value (current-buffer)
                                           'git-commit-mode #f)
                       (derived-mode-p 'magit-log-mode
                                       'magit-cherry-mode
                                       'magit-reflog-mode))
                   (with-current-buffer buffer
                     (derived-mode-p 'magit-diff-mode)))
              #f)
             ((with-current-buffer buffer
                (derived-mode-p 'magit-process-mode))
              #f)
             (else '(magit--display-buffer-fullcolumn)))))

    (define (magit-maybe-set-dedicated)
      "Mark the selected window as dedicated if appropriate.

If a new window was created to display the buffer, then remember
that fact.  That information is used by `magit-mode-quit-window',
to determine whether the window should be deleted when its last
Magit buffer is buried."
      (let ((window (get-buffer-window (current-buffer))))
        (when (and (window-live-p window)
                   (not (window-prev-buffers window)))
          (set-window-parameter window 'magit-dedicated #t))))

    ;; The options whose standards are these procedures, installed where
    ;; the C's `#' reader needs nothing defined (see the header).
    (magit-display-buffer-function magit-display-buffer-traditional)
    (magit-post-display-buffer-hook (list magit-maybe-set-dedicated))

    ;;----------------------------------------------------------------
    ;; Get Buffer - `:859'
    ;;----------------------------------------------------------------

    (define-magit-mode-local magit--default-directory #f)
    ;; ^ `defvar-local magit--default-directory` (`:859'): "Value of
    ;; `default-directory' when buffer is generated."
    (put 'magit--default-directory 'permanent-local #t)

    (define (magit-mode-get-buffers)
      (let ((topdir (magit-toplevel)))
        (seq-filter (lambda (buffer)
                      (with-current-buffer buffer
                        (and (derived-mode-p 'magit-mode)
                             (equal? (magit--default-directory) topdir))))
                    (buffer-list))))

    (define-magit-mode-local magit-buffer-locked-p #f)
    (put 'magit-buffer-locked-p 'permanent-local #t)

    (define (magit-get-mode-buffer mode . rest)
      "Return buffer belonging to the current repository whose major-mode is MODE.

If no such buffer exists then return nil.  Multiple buffers with
the same major-mode may exist for a repository but only one can
exist that hasn't been locked to its value.  Return that buffer
\(or nil if there is no such buffer) unless VALUE is non-nil, in
which case return the buffer that has been locked to that value.

If FRAME is nil or omitted, then consider all buffers.  Otherwise
  only consider buffers that are displayed in some live window
  on some frame.
If `all', then consider all buffers on all frames.
If `visible', then only consider buffers on all visible frames.
If `selected' or t, then only consider buffers on the selected
  frame.
If a frame, then only consider buffers on that frame."
      (let* ((value (and (pair? rest) (car rest)))
             (frame (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (topdir (magit--toplevel-safe))
             (b (lambda (buffer)
                  (with-current-buffer buffer
                    (and (eq? (major-mode) mode)
                         (equal? (magit--default-directory) topdir)
                         (if value
                             (and (magit-buffer-locked-p)
                                  (equal? (magit-buffer-value) value))
                             (not (magit-buffer-locked-p)))
                         buffer))))
             (w (lambda (window) (b (window-buffer window))))
             (f (lambda (fr)
                  (seq-some w (window-list fr 'no-minibuf)))))
        (cond ((not frame) (seq-some b (buffer-list)))
              ((eq? frame 'all) (seq-some f (frame-list)))
              ((eq? frame 'visible) (seq-some f (visible-frame-list)))
              ((or (eq? frame 'selected) (eq? frame #t))
               (seq-some w (window-list (selected-frame))))
              ((framep frame) (seq-some w (window-list frame))))))

    (define (magit-generate-new-buffer mode . rest)
      (let ((value (and (pair? rest) (car rest)))
            (directory (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (call-with-buffer-local
         'default-directory
         (or directory (magit--toplevel-safe))
         (lambda ()
           (let* ((name (funcall (magit-generate-buffer-name-function)
                                 mode value))
                  (buffer (generate-new-buffer name)))
             (with-current-buffer buffer
               (set!magit--default-directory (default-directory))
               (set!magit-buffer-locked-p (and value #t))
               (magit-restore-section-visibility-cache mode))
             (magit--maybe-uniquify-buffer-names buffer name mode)
             buffer)))))

    (define (magit-generate-buffer-name-default-function mode . rest)
      "Generate buffer name for a MODE buffer in the current repository.
The returned name is based on `magit-buffer-name-format' and
takes `magit-uniquify-buffer-names' and VALUE, if non-nil, into
account."
      (let* ((value (and (pair? rest) (car rest)))
             (m (%substring (symbol->string mode) 0 -5))
             (v (and value (format "%s" (ensure-list value))))
             (n (if (magit-uniquify-buffer-names)
                    (file-name-nondirectory
                     (directory-file-name (default-directory)))
                    (abbreviate-file-name (default-directory)))))
        (format-spec
         (magit-buffer-name-format)
         (list (cons #\m m)
               (cons #\M (if (eq? mode 'magit-status-mode) "magit" m))
               (cons #\v (or v ""))
               (cons #\V (if v (string-append " " v) ""))
               (cons #\t n)
               (cons #\x (if (magit-uniquify-buffer-names) "" "*"))))))

    (define (magit--maybe-uniquify-buffer-names buffer name mode)
      (when (magit-uniquify-buffer-names)
        (unless (memq mode (uniquify-list-buffers-directory-modes))
          (set!uniquify-list-buffers-directory-modes
           (cons mode (uniquify-list-buffers-directory-modes))))
        (with-current-buffer buffer
          (set-buffer-local-value! (current-buffer) 'list-buffers-directory
                                   (abbreviate-file-name
                                    (default-directory))))
        (parameterize
            ((uniquify-buffer-name-style
              (let ((style (uniquify-buffer-name-style)))
                (if (memq style '(#f forward))
                    'post-forward-angle-brackets
                    style))))
          (uniquify-rationalize-file-buffer-names
           name (file-name-parent-directory (default-directory)) buffer))))

    (magit-generate-buffer-name-function
     magit-generate-buffer-name-default-function)

    ;;----------------------------------------------------------------
    ;; Buffer Lock - `:964'
    ;;----------------------------------------------------------------

    (define-command (magit-toggle-buffer-lock)
      "Lock the current buffer to its value or unlock it.

Locking a buffer to its value prevents it from being reused to
display another value.  The name of a locked buffer contains its
value, which allows telling it apart from other locked buffers
and the unlocked buffer.

Not all Magit buffers can be locked to their values, for example
it wouldn't make sense to lock a status buffer.

There can only be a single unlocked buffer using a certain
major-mode per repository.  So when a buffer is being unlocked
and another unlocked buffer already exists for that mode and
repository, then the former buffer is instead deleted and the
latter is displayed in its place."
      (interactive)
      (cond-let
        ((magit-buffer-locked-p)
         (if-let ((unlocked (magit-get-mode-buffer (major-mode))))
           (let ((locked (current-buffer)))
             (switch-to-buffer unlocked #f #t)
             (kill-buffer locked))
           (set!magit-buffer-locked-p #f)
           (let ((name (funcall (magit-generate-buffer-name-function)
                                (major-mode)))
                 (buffer (current-buffer))
                 (mode (major-mode)))
             (rename-buffer (generate-new-buffer-name name))
             (with-temp-buffer
               (magit--maybe-uniquify-buffer-names buffer name mode)))))
        (#(value (magit-buffer-value))
         (if-let ((locked (magit-get-mode-buffer (major-mode) value)))
           (let ((unlocked (current-buffer)))
             (switch-to-buffer locked #f #t)
             (kill-buffer unlocked))
           (set!magit-buffer-locked-p #t)
           (let ((name (funcall (magit-generate-buffer-name-function)
                                (major-mode) value))
                 (buffer (current-buffer))
                 (mode (major-mode)))
             (rename-buffer (generate-new-buffer-name name))
             (with-temp-buffer
               (magit--maybe-uniquify-buffer-names buffer name mode)))))
        ((user-error "Buffer has no value it could be locked to"))))

    ;;----------------------------------------------------------------
    ;; Bury Buffer - `:1013'
    ;;----------------------------------------------------------------

    (define-command (magit-mode-bury-buffer kill-buffer-arg)
      "Bury or kill the current buffer.

Use `magit-bury-buffer-function' to bury the buffer when called
without a prefix argument or to kill it when called with a single
prefix argument.

With two prefix arguments, always kill the current and all other
Magit buffers, associated with this repository."
      (interactive (list (current-prefix-arg)))
      (if (>= (prefix-numeric-value kill-buffer-arg) 16)
          (for-each (lambda (b) (kill-buffer b)) (magit-mode-get-buffers))
          (funcall (magit-bury-buffer-function) kill-buffer-arg)))

    (define (magit-mode-quit-window kill-buffer-arg)
      "Quit the selected window and bury its buffer.

This behaves similar to `quit-window', but when the window
was originally created to display a Magit buffer and the
current buffer is the last remaining Magit buffer that was
ever displayed in the selected window, then delete that
window."
      (if (or (one-window-p)
              (seq-find (lambda (entry)
                          (let ((buffer (car entry)))
                            (and (not (eq? buffer (current-buffer)))
                                 (buffer-live-p buffer)
                                 (or (not (window-parameter
                                           (selected-window)
                                           'magit-dedicated))
                                     (with-current-buffer buffer
                                       (derived-mode-p 'magit-mode
                                                       'magit-process-mode))))))
                        (window-prev-buffers (selected-window))))
          (quit-window kill-buffer-arg)
          (let ((window (selected-window)))
            (quit-window kill-buffer-arg)
            (when (window-live-p window)
              (delete-window window)))))

    (magit-bury-buffer-function magit-mode-quit-window)

    ;;----------------------------------------------------------------
    ;; Refresh Buffers - `:1050'
    ;;----------------------------------------------------------------

    (define *magit-inhibit-refresh* (make-parameter #f))
    ;; ^ `defvar magit-inhibit-refresh` (`:1052'), a parameter because
    ;; `magit-apply.el`, `magit-branch.el` and `magit-process.el`
    ;; `let`-bind it.

    (define magit-unwind-refresh-hook (make-parameter '()))
    ;; ^ `magit-unwind-refresh-hook` is `magit-process.el`'s defvar. That
    ;; library is not ported and `magit-refresh` reads the hook, so the
    ;; parameter lives here beside the refresh machinery (a placement
    ;; departure, like magit-git.scm's process pieces).

    (define-command (magit-refresh)
      "Refresh some buffers belonging to the current repository.

Refresh the current buffer if its major mode derives from
`magit-mode', and refresh the corresponding status buffer.

Run hooks `magit-pre-refresh-hook', `magit-post-refresh-hook'
and `magit-unwind-refresh-hook'."
      (interactive)
      (unless (*magit-inhibit-refresh*)
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (let ((start (current-time)))
              (parameterize ((*magit--refresh-cache*
                              (or (*magit--refresh-cache*)
                                  (list (cons 0 0)))))
                (when (magit-refresh-verbose)
                  (message "Refreshing magit..."))
                (magit-run-hook-with-benchmark magit-pre-refresh-hook)
                (cond ((derived-mode-p 'magit-mode)
                       (magit-refresh-buffer))
                      ((derived-mode-p 'tabulated-list-mode)
                       (revert-buffer)))
                (let ((buffer (and (magit-refresh-status-buffer)
                                   (not (derived-mode-p 'magit-status-mode))
                                   (magit-get-mode-buffer 'magit-status-mode))))
                  (when buffer
                    (with-current-buffer buffer
                      (magit-refresh-buffer))))
                (magit-run-hook-with-benchmark magit-post-refresh-hook)
                (when (magit-refresh-verbose)
                  (let* ((c (car (car (*magit--refresh-cache*))))
                         (a (+ c (cdr (car (*magit--refresh-cache*))))))
                    (message "Refreshing magit...done (%.3fs, cached %s/%s (%.0f%%))"
                             (float-time (time-since start))
                             c a (* (/ c (* a 1.0)) 100)))))))
          (lambda () (run-hooks magit-unwind-refresh-hook)))))
    (define-command (magit-refresh-all)
      "Refresh all buffers belonging to the current repository.

Refresh all Magit buffers belonging to the current repository,
and revert buffers that visit files located inside the current
repository.

Run hooks `magit-pre-refresh-hook' and `magit-post-refresh-hook'."
      (interactive)
      (magit-run-hook-with-benchmark magit-pre-refresh-hook)
      (dolist (buffer (magit-mode-get-buffers))
        (with-current-buffer buffer (magit-refresh-buffer)))
      (magit-run-hook-with-benchmark magit-post-refresh-hook))

    (define-magit-mode-local magit--refresh-start-time #f)

    (cl-defun %magit-refresh-buffer (&optional created
                                              &key initial-section
                                              select-section)
      "Refresh the current Magit buffer.
The arguments are for internal use."
      (let ((refresh (magit--refresh-buffer-function)))
        (when refresh
          (call-with-buffer-local
           'magit--refreshing-buffer-p #t
           (lambda ()
             (set!magit--refresh-start-time (current-time))
             (parameterize ((*magit--refresh-cache*
                             (or (*magit--refresh-cache*)
                                 (list (cons 0 0)))))
               (let ((action (if created "Creating" "Refreshing")))
                 (when (magit-refresh-verbose)
                   (message "%s buffer `%s'..." action (buffer-name)))
                 (cond
                  (created
                   (funcall refresh)
                   (cond ((and select-section (funcall select-section)))
                         (initial-section (funcall initial-section))))
                  (else
                   (deactivate-mark)
                   (set-buffer-local-value! (current-buffer) 'magit-section-pre-command-section #f)
                   (set-buffer-local-value! (current-buffer) 'magit-section-highlight-overlays '())
                   (set-buffer-local-value! (current-buffer) 'magit-section-selection-overlays '())
                   (set-buffer-local-value! (current-buffer) 'magit-section-highlighted-sections '())
                   (set-buffer-local-value! (current-buffer) 'magit-section-focused-sections #f)
                   (let ((positions (magit--refresh-buffer-get-positions)))
                     (funcall refresh)
                     (cond ((and select-section (funcall select-section)))
                           ((magit--refresh-buffer-set-positions positions))))))
                 (call-with-buffer-local
                  'magit-section-cache-visibility #f
                  (lambda () (magit-section-show (magit-root-section))))
                 (run-hooks magit-refresh-buffer-hook)
                 (magit-section-update-highlight)
                 (let ((hl (buffer-local-value (current-buffer) 'hi-lock-mode #f)))
                   (when hl
                     (let ((fn (and
                                (*hi-lock-revert-buffer-rehighlight-function*)
                                ((*hi-lock-revert-buffer-rehighlight-function*)))))
                       (when fn (funcall fn)))))
                 (set-buffer-modified-p #f)
                 (set! magit-section--refreshed-buffers
                       (cons (current-buffer) magit-section--refreshed-buffers))
                 (when (magit-refresh-verbose)
                   (message "%s buffer `%s'...done (%.3fs)" action
                            (buffer-name)
                            (float-time
                             (time-since (magit--refresh-start-time))))))))))))

    (define-command (magit-refresh-buffer . args)
      "Refresh the current Magit buffer.
The arguments are for internal use."
      (interactive)
      (apply %magit-refresh-buffer args))

    (define %magit-refresh-buffer-functions (make-hash-table 16))
    ;; ^ The `intern`/`fboundp` pair the C's
    ;; `magit--refresh-buffer-function` uses, as a registry: a
    ;; major-mode symbol to its `MODE-refresh-buffer` procedure. Mode
    ;; libraries call `register-magit-refresh-buffer!` as they load.

    (define (register-magit-refresh-buffer! mode function)
      (hashq-set! %magit-refresh-buffer-functions mode function))

    (define (magit--refresh-buffer-function)
      (let ((fn (hashq-ref %magit-refresh-buffer-functions (major-mode))))
        (and fn
             (lambda ()
               (parameterize ((*inhibit-read-only* #t))
                 (erase-buffer)
                 (save-excursion (funcall fn)))))))

    (define (magit--refresh-buffer-get-positions)
      (or (let ((buffer (current-buffer)))
            (mapcan
             (lambda (window)
               (with-selected-window window
                 (with-current-buffer buffer
                   (let ((section (magit-section-at)))
                     (and section
                          ;; Emacs's backquote is `` `((,window ,section
                          ;; ,@...)) `` - a one-element list holding the
                          ;; row - because `mapcan' concatenates what the
                          ;; function returns; a bare row would flatten
                          ;; into one list of every row's fields.
                          (list
                           (append (list window section)
                                   (magit-section-get-relative-position section)
                                   (let ((ws (and (window-start window)
                                                  (magit-section-at
                                                   (window-start window)))))
                                     (if ws
                                         (list ws
                                               (car (magit-section-get-relative-position ws))
                                               (window-start window))
                                         '())))))))))
             ;; For hunks we run `magit-section-movement-hook' (once for
             ;; each window displaying the buffer).  The selected window
             ;; comes first in this list, but we want to process it last.
             (nreverse (get-buffer-window-list buffer #f #t))))
          (let ((section (magit-section-at)))
            (and section
                 (list (cons #f
                             (cons section
                                   (magit-section-get-relative-position section))))))))

    (define (%magit-row-ref row n)
      ;; `(nth N ROW)` with Emacs's nil past the end. A position row is
      ;; seven elements when the window branch made it and four when the
      ;; fallback did, so the absent tail reads nil.
      (let loop ((rest row) (i n))
        (cond ((<= i 0) (if (pair? rest) (car rest) #f))
              ((pair? rest) (loop (cdr rest) (- i 1)))
              (else #f))))

    (define (magit--refresh-buffer-set-positions positions)
      (for-each
       (lambda (row)
         (let ((window (%magit-row-ref row 0))
               (section (%magit-row-ref row 1))
               (line (%magit-row-ref row 2))
               (char (%magit-row-ref row 3))
               (ws-section (%magit-row-ref row 4))
               (ws-line (%magit-row-ref row 5))
               (window-start (%magit-row-ref row 6)))
           (if window
               (with-selected-window window
                 (magit-section-goto-successor section line char)
                 (cond-let
                   ((derived-mode-p 'magit-log-mode))
                   ((or (not window-start)
                        (> window-start (point))))
                   ((magit-section-equal ws-section
                                         (magit-section-at window-start))
                    (set-window-start window window-start #t))
                   (#(pos (save-excursion
                           (and (magit-section-goto-successor--same
                                 ws-section ws-line 0)
                                (point))))
                    (set-window-start window pos #t))))
               ;; We must make sure this does not call `set-window-start',
               ;; which the HUNK METHOD does by calling `magit-section-goto'
               ;; because that runs the `magit-section-goto-successor-hook'
               ;; and thus `magit-hunk-set-window-start'.  The window does
               ;; not display this buffer, so the window start would be set
               ;; for the wrong buffer.
               (parameterize ((magit-section-movement-hook '()))
                 (magit-section-goto-successor section line char)
                 ;; To store the point value for the selected window, it
                 ;; isn't enough for it to be current, the window has to
                 ;; "display" it.  The effect of `goto-char', used by the
                 ;; above function, is not preserved, and using just
                 ;; `set-window-point' would affect the wrong buffer.
                 (unless (eq? (window-dedicated-p) #t)
                   (let ((restore (window-buffer (selected-window))))
                     (dynamic-wind
                       (lambda () #f)
                       (lambda ()
                         (set-window-buffer! (selected-window) (current-buffer))
                         (set-window-point (selected-window) (point)))
                       (lambda ()
                         (set-window-buffer! (selected-window) restore)))))))))
       positions))

    (define (magit-revert-buffer ignore-auto noconfirm)
      "Wrapper around `magit-refresh-buffer' suitable as `revert-buffer-function'."
      (magit-refresh-buffer))

    (define-command (magit-profile-refresh-buffer)
      "Profile refreshing the current Magit buffer."
      (interactive)
      (user-error "Profiling needs elp, which is not ported"))

    (define-command (magit-toggle-profiling)
      "Start profiling Magit, or if in progress, stop and display the results."
      (interactive)
      (user-error "Profiling needs elp, which is not ported"))

    ;;----------------------------------------------------------------
    ;; Save File-Visiting Buffers - `:1236'
    ;;----------------------------------------------------------------

    (define *magit--disable-save-buffers* (make-parameter #f))

    (define (magit-pre-command-hook)
      (*magit--disable-save-buffers* #f))

    (add-hook *pre-command-hook* magit-pre-command-hook)

    (define magit-after-save-refresh-buffers '())

    (define (magit-after-save-refresh-buffers)
      (unless (*magit-inhibit-refresh*)
        (dolist (buffer magit-after-save-refresh-buffers)
          (when (buffer-live-p buffer)
            (with-current-buffer buffer
              (magit-refresh-buffer))))
        (set! magit-after-save-refresh-buffers '())
        (remove-hook *post-command-hook* magit-after-save-refresh-buffers)))

    (define (magit-after-save-refresh-status)
      "Refresh the status buffer of the current repository.

This function is intended to be added to `after-save-hook'.

If the status buffer does not exist or the file being visited in
the current buffer isn't inside the working tree of a repository,
then do nothing.

Note that refreshing a Magit buffer is done by re-creating its
contents from scratch, which can be slow in large repositories.
If you are not satisfied with Magit's performance, then you
should obviously not add this function to that hook."
      (unless (*magit-inhibit-refresh*)
        (when (magit-inside-worktree-p #t)
          (let ((buf (ignore-errors
                       (magit-get-mode-buffer 'magit-status-mode))))
            (when buf
              (unless (memq buf magit-after-save-refresh-buffers)
                (set! magit-after-save-refresh-buffers
                      (cons buf magit-after-save-refresh-buffers)))
              (add-hook *post-command-hook*
                        magit-after-save-refresh-buffers))))))

    (define (magit-maybe-save-repository-buffers)
      "Maybe save file-visiting buffers belonging to the current repository.
Do so if `magit-save-repository-buffers' is non-nil.  You should
not remove this from any hooks, instead set that variable to nil
if you so desire."
      (when (and (*magit-save-repository-buffers*)
                 (not (*magit--disable-save-buffers*)))
        (*magit--disable-save-buffers* #t)
        (let ((msg (current-message)))
          (magit-save-repository-buffers
           (eq? (*magit-save-repository-buffers*) 'dontask))
          (when (and msg
                     (current-message)
                     (not (equal? msg (current-message))))
            (message "%s" msg)))))

    (define-magit-mode-local magit-inhibit-refresh-save #f)

    (define (magit-save-repository-buffers-predicate topdir)
      "Predicate for `magit-save-repository-buffers'.

This function is called for each buffer that might need saving with
one argument, the working tree of the respective repository.  If it
returns non-nil, the current buffer is saved."
      (let ((remote (file-remote-p (default-directory)))
            (topdirs '()))
        (and (buffer-file-name)
             ;; If the current file is modified and resides inside
             ;; a repository, and a let-binding is in effect, which
             ;; places us in another repository, then this binding
             ;; is needed to prevent that file from being saved.
             (call-with-buffer-local
              'default-directory
              (file-name-directory (buffer-file-name))
              (lambda ()
                (and
                 ;; Check whether the repository still exists.
                 (file-exists-p (default-directory))
                 ;; Check whether refreshing is disabled.
                 (not (magit-inhibit-refresh-save))
                 ;; Check whether the visited file is either on the
                 ;; same remote as the repository, or both are on
                 ;; the local system.
                 (equal? (file-remote-p (buffer-file-name)) remote)
                 ;; Delayed checks that are more expensive for remote
                 ;; repositories, due to the required network access.
                 ;;
                 ;; Check whether the file is inside the repository.
                 (equal? (or (cdr (assoc (default-directory) topdirs))
                             (let ((top (magit-rev-parse-safe
                                         "--show-toplevel")))
                               (set! topdirs
                                     (cons (cons (default-directory) top)
                                           topdirs))
                               top))
                         topdir)
                 ;; Check whether the file is actually writable.
                 (file-writable-p (buffer-file-name))))))))
    ;; ^ `default-directory` is bound with `let` in the C. Here it is a
    ;; buffer-local slot, so the binding is `call-with-buffer-local`
    ;; around the body - a Scheme `let` could not change what git sees.

    (define *magit-wip-mode* (make-parameter #f))
    ;; ^ `magit-wip-mode` is `magit-wip.el`'s; the accessor is
    ;; installed by that library as it loads.

    (define *magit-wip-get-ref* (make-parameter #f))
    (define *magit-wip-commit-worktree* (make-parameter #f))
    ;; ^ The two `magit-wip.el` functions `magit-save-repository-buffers`
    ;; calls; magit-wip.scm installs the procedures as it loads, as the
    ;; seams in magit-git.scm are installed.

    (define *magit--wip-inhibit-autosave*
      (make-parameter #f))
    ;; ^ `magit-wip.el`'s variable, which `magit-save-repository-buffers`
    ;; `let`-binds; see the note at the top of this section.

    (define-command (magit-save-repository-buffers . save-arg)
      "Save file-visiting buffers belonging to the current repository.
    After any buffer where `buffer-save-without-query' is non-nil
    is saved without asking, the user is asked about each modified
    buffer, which visits a file in the current repository.  Optional
    argument (the prefix) non-nil means save all with no questions."
      (interactive (list (current-prefix-arg)))
      (let ((arg (and (pair? save-arg) (car save-arg)))
            (topdir (magit-rev-parse-safe "--show-toplevel")))
        (when topdir
          (parameterize
              ((*save-some-buffers-action-alist*
                (append
                 (list
                  (list (vector-ref (kbd "Y") 0)
                        (lambda (buffer)
                          (with-current-buffer buffer
                            (set-buffer-local-value! (current-buffer)
                                                     'buffer-save-without-query #t)
                            (save-buffer)))
                        "to save the current buffer and remember choice")
                  (list (vector-ref (kbd "N") 0)
                        (lambda (buffer)
                          (with-current-buffer buffer
                            (set-buffer-local-value! (current-buffer)
                                                     'magit-inhibit-refresh-save #t)))
                        "to skip the current buffer and remember choice"))
                 (*save-some-buffers-action-alist*)))
               (*magit--wip-inhibit-autosave* #t))
            (let ((saved '()))
              (dynamic-wind
                (lambda () #f)
                (lambda ()
                  (save-some-buffers
                   arg
                   (lambda ()
                     (and (funcall magit-save-repository-buffers-predicate topdir)
                          (begin
                            (when (*magit-wip-mode*)
                              (set! saved
                                    (cons (expand-file-name (buffer-file-name))
                                          saved)))
                            #t)))))
                (lambda ()
                  (when (pair? saved)
                    (call-with-buffer-local
                     'default-directory topdir
                     (lambda ()
                       (if (*magit-wip-commit-worktree*)
                           (if (cdr saved)
                               (funcall (*magit-wip-commit-worktree*)
                                        (funcall (*magit-wip-get-ref*))
                                        saved
                                        (format "autosave %s files after save"
                                                (length saved)))
                               (funcall (*magit-wip-commit-worktree*)
                                        (funcall (*magit-wip-get-ref*))
                                        saved
                                        (format "autosave %s after save"
                                                (file-relative-name (car saved)))))
                           (error "magit-wip: load `(schemacs external magit magit-all)' first"))))))))))))
    (define *magit--blob-cache-zap* (make-parameter (lambda () #f)))
    ;; ^ `magit-files.el`'s `magit--blob-cache-zap`, a no-op until that
    ;; library is ported.

    (define *hi-lock-revert-buffer-rehighlight-function*
      (make-parameter #f))
    ;; ^ `hi-lock.el`'s function. It answers a thunk to run after the
    ;; refresh, or nil; the refresh above calls the thunk when the
    ;; buffer's `hi-lock-mode` slot is on.

    ;;----------------------------------------------------------------
    ;; Restore Window Configuration - `:1320'
    ;;----------------------------------------------------------------

    (define *magit-inhibit-save-previous-winconf* (make-parameter #f))
    ;; ^ `defvar magit-inhibit-save-previous-winconf` (`:1322').
    ;; `magit-commit.el` binds it to `unset` and others bind it, so it is
    ;; a parameter.

    (define-magit-mode-local magit-previous-window-configuration #f)
    (put 'magit-previous-window-configuration 'permanent-local #t)

    (define (magit-save-window-configuration)
      "Save the current window configuration.

Later, when the buffer is buried, it may be restored by
`magit-restore-window-configuration'."
      (cond
       ((*magit-inhibit-save-previous-winconf*)
        (when (eq? (*magit-inhibit-save-previous-winconf*) 'unset)
          (set!magit-previous-window-configuration #f)))
       ((not (get-buffer-window (current-buffer) (selected-frame)))
        (set!magit-previous-window-configuration
         (current-window-configuration)))))

    (magit-pre-display-buffer-hook (list magit-save-window-configuration))

    (define (magit-restore-window-configuration . kill-buffer-arg)
      "Bury or kill the current buffer and restore previous window configuration."
      (let ((kill-buffer (and (pair? kill-buffer-arg) (car kill-buffer-arg))))
        (let ((winconf (magit-previous-window-configuration))
              (buffer (current-buffer))
              (frame (selected-frame)))
          (quit-window kill-buffer (selected-window))
          (when (and winconf
                     (equal? frame (window-configuration-frame winconf)))
            (set-window-configuration winconf)
            (when (buffer-live-p buffer)
              (with-current-buffer buffer
                (set!magit-previous-window-configuration #f)))
            (set-buffer (with-selected-window (selected-window)
                          (current-buffer)))))))

    ;;----------------------------------------------------------------
    ;; Buffer History - `:1385'
    ;;----------------------------------------------------------------

    (define-command (magit-go-backward)
      "Move backward in current buffer's history."
      (interactive)
      (if (help-xref-stack)
          (help-xref-go-back (current-buffer))
          (user-error "No previous entry in buffer's history")))

    (define-command (magit-go-forward)
      "Move forward in current buffer's history."
      (interactive)
      (if (help-xref-forward-stack)
          (help-xref-go-forward (current-buffer))
          (user-error "No next entry in buffer's history")))

    (define (magit-insert-xref-buttons)
      "Insert xref buttons."
      (when (and (not (magit-buffer-locked-p))
                 (or (help-xref-stack) (help-xref-forward-stack)))
        (when (help-xref-stack)
          (magit-xref-insert-button help-back-label 'magit-xref-backward))
        (when (help-xref-forward-stack)
          (when (help-xref-stack)
            (insert " "))
          (magit-xref-insert-button help-forward-label 'magit-xref-forward))))

    (define (magit-xref-insert-button label type)
      (magit-insert-section (button label)
        (insert-text-button label 'type type
                            'help-args (list (current-buffer)))))

    (define-button-type 'magit-xref-backward
      'supertype 'help-back
      'mouse-face 'magit-section-highlight
      'help-echo (purecopy "mouse-2, RET: go back to previous history entry"))

    (define-button-type 'magit-xref-forward
      'supertype 'help-forward
      'mouse-face 'magit-section-highlight
      'help-echo (purecopy "mouse-2, RET: go back to next history entry"))

    (define magit-xref-modes
      '(magit-log-mode
        magit-reflog-mode
        magit-diff-mode
        magit-revision-mode))
    ;; ^ "List of modes for which to insert navigation buttons." (Emacs's
    ;; `defvar` docstring; a Scheme variable has none.)

    (define (magit-xref-setup fn args)
      (when (memq (major-mode) magit-xref-modes)
        (when (help-xref-stack-item)
          (set!help-xref-stack
           (cons (cons (point) (help-xref-stack-item))
                 (help-xref-stack)))
          (set!help-xref-forward-stack #f))
        (let ((tail (nthcdr 30 (help-xref-stack))))
          (when (pair? tail) (set-cdr! tail '())))
        (set!help-xref-stack-item
              (list 'magit-xref-restore fn (default-directory) args))))

    (define (magit-xref-restore fn dir args)
      (set-buffer-local-value! (current-buffer) 'default-directory dir)
      (funcall fn (major-mode) #f args))

    ;;----------------------------------------------------------------
    ;; Repository-Local Cache - `:1461'
    ;;----------------------------------------------------------------

    (define magit-repository-local-cache '())
    ;; ^ `defvar magit-repository-local-cache` (`:1463'): "Alist mapping
    ;; `magit-toplevel' paths to alists of key/value pairs."

    (define (magit-repository-local-repository)
      "Return the key for the current repository."
      (or (magit--default-directory)
          (magit-toplevel)))

    (define (magit-repository-local-set key value . repository-arg)
      "Set the repository-local VALUE for KEY.

Unless specified, REPOSITORY is the current buffer's repository.

If REPOSITORY is nil (meaning there is no current repository),
then the value is not cached, and we return nil."
      (let* ((repository (and (pair? repository-arg) (car repository-arg)))
             (repokey (or repository (magit-repository-local-repository)))
             (cache (assoc repokey magit-repository-local-cache)))
        ;; Don't cache values for a nil REPOSITORY, as the 'set' and 'get'
        ;; calls for some KEY may happen in unrelated contexts.
        (when repokey
          (if cache
              (let ((keyvalue (assoc key (cdr cache))))
                (if keyvalue
                    ;; Update pre-existing value for key.
                    (set-cdr! keyvalue value)
                    ;; No such key in repository-local cache.
                    (set-cdr! cache (cons (cons key value) (cdr cache)))))
              ;; No cache for this repository.
              (set! magit-repository-local-cache
                    (cons (cons repokey (list (cons key value)))
                          magit-repository-local-cache))))))

    (define (magit-repository-local-exists-p key . repository-arg)
      "Non-nil when a repository-local value exists for KEY.

Return a (KEY . VALUE) cons cell.

The KEY is matched using `equal'.

Unless specified, REPOSITORY is the current buffer's repository."
      (let ((cache (assoc (or (and (pair? repository-arg) (car repository-arg))
                              (magit-repository-local-repository))
                          magit-repository-local-cache)))
        (and cache (assoc key (cdr cache)))))

    (define (magit-repository-local-get key . rest)
      "Return the repository-local value for KEY.

Return DEFAULT if no value for KEY exists.

The KEY is matched using `equal'.

Unless specified, REPOSITORY is the current buffer's repository."
      (let ((default (and (pair? rest) (car rest)))
            (repository (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (let ((keyvalue (magit-repository-local-exists-p key repository)))
          (if keyvalue (cdr keyvalue) default))))

    (define (magit-repository-local-delete key . repository-arg)
      "Delete the repository-local value for KEY.

Unless specified, REPOSITORY is the current buffer's repository.
If REPOSITORY is `all', then delete the value for KEY for all
repositories."
      (let ((repository (and (pair? repository-arg) (car repository-arg))))
        (cond
         ((eq? repository 'all)
          (dolist (cache magit-repository-local-cache)
            (set! cache (assoc-delete-all key cache))))
         (else
          (let ((cache (assoc (or repository
                                  (magit-repository-local-repository))
                              magit-repository-local-cache)))
            (when cache
              (set! cache (assoc-delete-all key cache))))))))
    ;; ^ **The `set!` is the C's `setf cache`, and it works because
    ;; `assoc-delete-all` is destructive**: Emacs's walk unlinks each
    ;; match with `setcdr`, so the alist the cache holds is changed even
    ;; though the local variable is only rebound.

    (define-syntax magit--with-repository-local-cache
      ;; `(key &rest body)`. The value is cached per repository and body
      ;; runs only on a miss. Built as data with the call site's context,
      ;; like `magit-setup-buffer` above; the fresh name keeps the body's
      ;; own bindings out of the way.
      (lambda (stx)
        (let* ((datum (syntax->datum stx))
               (key (list-ref datum 1))
               (body (cddr datum))
               (k (gensym "k")))
          (datum->syntax
           stx
           `(let ((,k ,key))
              (let ((kv (magit-repository-local-exists-p ,k)))
                (if kv
                    (cdr kv)
                    (let ((v (begin ,@body)))
                      (magit-repository-local-set ,k v)
                      v))))))))

    (define (magit-preserve-section-visibility-cache)
      (when (derived-mode-p 'magit-status-mode 'magit-refs-mode)
        (magit-repository-local-set
         (cons (major-mode) 'magit-section-visibility-cache)
         (magit-section-visibility-cache))))

    (define (magit-restore-section-visibility-cache mode)
      (set-buffer-local-value! (current-buffer) 'magit-section-visibility-cache
       (magit-repository-local-get
        (cons mode 'magit-section-visibility-cache))))

    (define-command (magit-zap-caches all)
      "Zap caches for the current repository.

Remove the repository's entry from `magit-repository-local-cache',
remove the host's entry from `magit--host-git-version-cache', set
`magit-section-visibility-cache' to nil for all Magit buffers of
the repository, and empty the `magit--blob-cache'.

With a prefix argument or if optional ALL is non-nil, discard the
mentioned caches completely."
      (interactive (list (current-prefix-arg)))
      (funcall (*magit--blob-cache-zap*))
      (if all
          (begin
            (set! magit-repository-local-cache '())
            (set! magit--host-git-version-cache '())
            (set! magit-githook-directory #f)
            (dolist (buffer (buffer-list))
              (with-current-buffer buffer
                (when (derived-mode-p 'magit-mode)
                  (set-buffer-local-value! (current-buffer) 'magit-section-visibility-cache '())))))
          (begin
            (magit-with-toplevel
             (set! magit-repository-local-cache
                   (cl-delete (default-directory)
                              magit-repository-local-cache
                              ':key car ':test equal?))
             (set! magit--host-git-version-cache
                   (cl-delete (file-remote-p (default-directory))
                              magit--host-git-version-cache
                              ':key car ':test equal?)))
            (dolist (buffer (magit-mode-get-buffers))
              (with-current-buffer buffer
                (set-buffer-local-value! (current-buffer) 'magit-section-visibility-cache '()))))))

    ;;----------------------------------------------------------------
    ;; Utilities - `:1609'
    ;;----------------------------------------------------------------

    (define-command (magit-toggle-verbose-refresh)
      "Toggle whether Magit refreshes buffers verbosely.
Enabling this helps figuring out which sections are bottlenecks.
The additional output can be found in the *Messages* buffer."
      (interactive)
      (magit-refresh-verbose (not (magit-refresh-verbose)))
      (message "%s verbose refreshing"
               (if (magit-refresh-verbose) "Enabled" "Disabled")))

    (define (magit-run-hook-with-benchmark hook)
      (cond
       ((not hook) #f)
       ((magit-refresh-verbose)
        (message "Running %s..." hook)
        (message "Running %s...done (%.3fs)" hook
                 (benchmark-elapse
                  (run-hook-wrapped
                   hook
                   (lambda (fn)
                     (message "  %-50s %f" fn
                              (benchmark-elapse (funcall fn))))))))
       (else (run-hooks hook))))

    (define (magit-file-region-line-numbers)
      "Return the bounds of the region as line numbers.
The returned value has the form (BEGINNING-LINE END-LINE).  If
the region ends at the beginning of a line, do not include that
line.  Avoid including the line after the end of the file."
      (and (magit-buffer-file-name)
           (region-active-p)
           (not (= (region-beginning) (region-end) (+ (buffer-size) 1)))
           (let ((beg (region-beginning))
                 (end (min (region-end) (buffer-size))))
             (list (line-number-at-pos beg #t)
                   (line-number-at-pos
                    (if (= (magit--bol-position end) end)
                        (max beg (- end 1))
                        end)
                    #t)))))

    ;;----------------------------------------------------------------
    ;; The seams this library fills
    ;;----------------------------------------------------------------

    (*magit-get-mode-buffer-function* magit-get-mode-buffer)
    (*magit-buffer-file-name-function* magit--buffer-file-name)
    ;; ^ magit-git.scm declares both and signals until the library that
    ;; owns the function loads; this is that library.

    ;; `magit-wip.el`'s three seams are installed by that library as it
    ;; loads (the parameters above are its place), which is the same
    ;; shape as magit-git.scm's process seams.

    ;; `magit-unwind-refresh-hook` is `magit-process.el`'s; defined
    ;; beside the other refresh hooks above because this file's
    ;; `magit-refresh` reads it and magit-process.scm is not ported.

    ;; The standard of `magit-setup-buffer-hook` names this function and
    ;; `magit-margin.el`'s `magit-set-buffer-margins`. magit-margin.scm
    ;; is above this library, so the second is a seam it installs as it
    ;; loads; until it does, the entry does nothing.
    (define *magit-set-buffer-margins-function* (make-parameter #f))
    (define (%magit-set-buffer-margins-seam)
      (when (*magit-set-buffer-margins-function*)
        ((*magit-set-buffer-margins-function*))))
    (magit-setup-buffer-hook
     (list magit-maybe-save-repository-buffers %magit-set-buffer-margins-seam))
    (magit-pre-refresh-hook (list magit-maybe-save-repository-buffers))
    )
)
