(define-library (schemacs external magit magit-diff)
  ;; This library mirrors Magit 4.7.2's `lisp/magit-diff.el'. It is
  ;; being ported in tranches; this one carries the options, the faces,
  ;; the buffer-local diff state, the transient prefix classes and
  ;; their methods, and the argument machinery (`magit-diff-arguments',
  ;; `magit-diff--get-value', `magit-diff--set-value') that
  ;; `magit-status' and `magit-log' read.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **Deferred to the next tranche**, each with what it waits for: the
  ;; section inserters and washers (they need diff-mode, smerge-mode,
  ;; image and which-func), the hunk refinement and highlighting, and
  ;; the visit commands. The two obsolete variable aliases at the top of
  ;; Emacs's file (`magit-diff-section-base-map') wait on the keymaps.
  ;; The prefixes' action keys name commands that arrive with the Setup
  ;; and Visit tranches; until then setting the menu up stops at the
  ;; first one, with Emacs's "Suffix command X is not defined or
  ;; autoloaded".
  ;;
  ;; **Names.** Hooks keep Emacs's unstarred name - they are what an
  ;; init file passes to `add-hook', and `magit-mode.scm''s own
  ;; `magit-mode-hook' is unstarred for the same reason - while every
  ;; other option is a starred parameter read by calling it
  ;; (`(*magit-diff-refine-hunk*)'). Two options share their Emacs name
  ;; with a function (`magit-diff-expansion-threshold' and
  ;; `magit-diff-paint-whitespace'); the *function* keeps the plain
  ;; name, as the Lisp-1 requires.
  ;;
  ;; **Defaults that name later functions.** Emacs's `defvar' stores
  ;; symbols; a `define-custom' evaluates STANDARD when the declaration
  ;; runs, so an option whose standard is a procedure defined below
  ;; (`magit-format-file-function', the two sections hooks, the
  ;; region-highlight hook list, `magit-revision-wash-message-hook',
  ;; `magit-revision-mode-hook''s two autoloaded modes) is declared
  ;; with a placeholder now and re-declared - with its real standard -
  ;; in the tranche that defines those functions. Named in
  ;; DEPARTURES.md.
  ;;
  ;; **`magit-diff--get-value` uses `cond-let`**, which is Emacs's own
  ;; macro here: the branch that reuses another buffer's arguments is a
  ;; *binding* clause, so a missing buffer must fall through to the
  ;; next clause. Written as a plain Scheme `cond` with
  ;; `(and buffer ...)` it would stop with #f instead.
  ;;
  ;; `get' has no default argument, so a recorded nil property and an
  ;; absent property are both false; Emacs's `plist-member' tells them
  ;; apart. Named in DEPARTURES.md.

  (import
    (scheme base)
    (rename (only (guile) format) (format %gformat))
    (only (schemacs editfns) format message)
    (only (schemacs external cond-let cond-let) cond-let cond-let*)
    (rename (schemacs external cond-let cond-let)
            (cond-let--if-let if-let)
            (cond-let--and-let and-let)
            (cond-let--and$ and$)
            (cond-let--when-let when-let)
            (cond-let--when-let* when-let*)
            (cond-let--while-let while-let))
    (schemacs external llama llama)
    (only (schemacs core cl-macs) cl-flet cl-defun cl-typep cl-assert)
    (only (schemacs core cl-lib) cl-pushnew)
    (only (schemacs core lisp) end-of-defun)
    (only (schemacs mouse) mouse-drag-region)
    (only (schemacs dired) dired-jump)
    (only (schemacs window) switch-to-buffer-other-window
          switch-to-buffer-other-frame pop-to-buffer-same-window
          display-buffer-same-window *display-buffer-overriding-action*
          with-selected-window window-hscroll)
    (only (schemacs indentc) current-column move-to-column)
    (only (schemacs frame) recenter selected-window)
    (only (schemacs command) with-local-quit)
    (only (schemacs core seq) seq-find)
    (only (schemacs core syntax-macros)
          while-e when-e cond-e dolist pop push prog1)
    (only (schemacs buffer)
          *buffer-list-update-hook*
          current-buffer buffer-local-value major-mode
          set-buffer-local-value! with-current-buffer
          local-variable-p remove-overlays buffer-file-name
          make-overlay overlay-put)
    (only (schemacs buffer)
          default-directory buffer-default-directory
          set!buffer-default-directory)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs faces) defface face-attribute face-background
          *window-system*)
    (only (schemacs intervals) get put)
    (only (schemacs data) atom stringp default-value)
    (only (schemacs character) *tab-width*)
    (only (schemacs fns) mapcar delete)
    (only (schemacs fns) line-number-at-pos)
    (only (schemacs subr) intern ignore-errors)
    (only (schemacs subr) with-temp-buffer)
    (only (schemacs command) define-command call-interactively
          current-prefix-arg)
    (only (schemacs files) save-buffer read-file-name
          find-file-noselect kill-buffer
          hack-dir-local-variables hack-local-variables-apply)
    (only (schemacs buffer) find-buffer-visiting)
    (only (schemacs diredc) file-attributes)
    (only (schemacs indentc) current-column)
    (only (schemacs simple) deactivate-mark)
    (only (schemacs core eieio) defclass cl-defmethod oref oset)
    (only (schemacs core pcase) pcase pcase-let pcase-let*)
    (only (schemacs core pcase) pcase-exhaustive)
    (only (schemacs core seq) seq-filter)
    (only (schemacs transient)
          transient-define-suffix transient--register-suffix! transient-suffix
          transient-current-command transient-args transient-values
          transient-save-values transient--history-push
          transient-init-value transient-prefix-value
          transient-set-value transient-save-value
          transient-define-argument transient-define-group
          transient-define-prefix transient-setup transient-read-number-N0
          transient-infix-read
          *transient--prefix*
          transient-prefix <transient-prefix>)
    (only (schemacs external magit magit-mode)
          magit-get-mode-buffer magit-refresh
          magit-prefix-use-buffer-arguments
          magit-direct-use-buffer-arguments
          magit-mode magit-mode-map magit-go-backward magit-go-forward
          register-magit-mode-function! register-magit-refresh-buffer!
          register-magit-setup-buffer!
          magit-hack-dir-local-variables magit-setup-buffer
          magit-setup-buffer-internal
          magit-repository-local-get magit-buffer-value
          magit-buffer-revision-oid set!magit-buffer-revision-oid
          magit--refresh-start-time magit-buffer-revision
          magit-status-setup-buffer *magit-display-buffer-noselect*)
    (only (schemacs core derived) derived-mode-p define-derived-mode)
    (only (schemacs eval) funcall run-hook-wrapped)
    (only (schemacs symbol-props) get)
    (only (schemacs keymap) defvar-keymap make-sparse-keymap
          set-keymap-parent)
    (only (schemacs simple) scroll-up-command scroll-down-command)
    (only (schemacs editfns)
          insert delete-line delete-region propertize point point-min point-max
          buffer-substring-no-properties buffer-substring pos-bol pos-eol
          goto-char point-marker forward-line eobp save-excursion
          save-restriction widen char-after char-before char-equal
          buffer-string)
    (only (schemacs marker) set-marker)
    (only (schemacs core subr-x) string-join)
    (only (schemacs core subr-x) and-let* thread-first)
    (only (schemacs core gv) incf decf)
    (only (schemacs core cl-seq) cl-find-if)
    (only (schemacs subr) replace-regexp-in-string last)
    (only (schemacs core seq) seq-some seq-remove)
    (only (schemacs core regexp-opt) regexp-opt)
    (only (schemacs timefns) float-time)
    (only (schemacs calendar time-date) time-since)
    (only (schemacs ansi-color) ansi-color-apply-on-region)
    (only (schemacs textprop) put-text-property)
    (only (schemacs cmds) delete-char forward-char end-of-line)
    (only (schemacs data) string-to-number number-to-string)
    (only (schemacs fileio) file-name-as-directory expand-file-name
          file-accessible-directory-p)
    (only (schemacs window) get-buffer-window)
    (only (schemacs frame) window-body-width selected-window)
    (only (schemacs buffer) call-with-buffer-local)
    (only (schemacs fileio) *write-region-inhibit-fsync*)
    (only (schemacs fns) %length concat nconc length= string-search
          string-equal mapcan mapc copy-sequence nreverse nth)
    (only (schemacs subr) delq run-hooks delete-dups)
    (only (schemacs callproc) call-process)
    (only (schemacs callproc) call-process-region)
    (only (schemacs minibuffer) read-from-minibuffer)
    (only (schemacs search) string-match-p looking-at re-search-forward
          search-forward replace-match string-match match-beginning match-end
          match-string-no-properties regexp-quote)
    (only (schemacs keyboard) sit-for)
    (only (schemacs subr) user-error string-prefix-p string-suffix-p
          apply-partially member-if any add-hook flatten-tree split-string
          butlast ignore car-safe cdr-safe string-trim-right
          run-hook-with-args)
    (only (schemacs simple) *this-command* *last-command* region-active-p
          beginning-of-visual-line end-of-visual-line)
    (only (schemacs editfns) region-beginning region-end)
    (only (guile) catch throw caddr)
    (only (schemacs external magit magit-base)
          magit-read-char-case magit-completing-read magit-completing-read-multiple
          magit-which-function
          magit-set-header-line-format magit-diff-section
          <magit-diff-section> magit-file-section-p magit-bind-match-strings
          <magit-hunk-section> magit-hunk-section-p magit--meta-hunk-p
          magit-delete-line magit-delete-match magit--eol-substring)
    (only (schemacs external magit magit-git)
          magit-file-relative-name magit-list-files magit-file-at-point
          magit-anything-staged-p magit-hash-range magit-git-wash
          magit--git-wash
          magit-git-global-arguments magit-decode-git-path magit-file-status
          magit-toplevel magit-git-version< magit-git-string
          magit-get magit-range-re magit-rev-head-p
          magit-split-range magit-rev-abbrev magit--abbrev-if-oid
          magit-ref-maybe-qualify *magit-current-blame-chunk-function*
          magit-anything-unmerged-p)
    (only (schemacs external magit magit-git)
          magit-git-insert magit-git-executable magit-with-toplevel
          magit-removed-files magit-branch-or-commit-at-point
          magit-commit-oid magit-read-range magit-read-branch-or-commit
          magit-merge-base magit-rev-parse magit-rev-verify
          magit--rev-dereference
          magit-get-current-branch
          magit-rev-format magit-rev-insert-format magit-format-ref-labels
          magit-annotated-tag-p magit-commit-parents magit-commit-p
          magit-list-related-branches magit-get-current-tag magit-get-next-tag
          magit-list-active-notes-refs magit-process-git magit-bare-repo-p
          magit-get-upstream-branch magit-anything-modified-p
          magit-file-at-point magit-convert-filename-for-git
          magit-object-type)
    (only (schemacs external magit magit-section)
          magit--register-section-jumper!
          magit--imenu-item-types set!magit--imenu-item-types
          magit-insert-section magit-insert-heading magit-insert-section-body
          magit-run-section-hook magit-register-section-hook!
          magit-menu-common-value magit-menu-item magit-wash-sequence
          magit-section-set-visibility-hook magit--propertize-face
          magit-region-values
          magit-section-case magit-section-match magit-section-value-if
          magit-section--refine magit-section-paint
          magit-region-highlight-hook
          magit--add-face-text-property magit--bol-position
          magit--eol-position magit-section--region-overlays
          set!magit-section--region-overlays
          magit-section-internal-region-p
          magit-region-sections magit-point
          magit-section-show magit-section-hide magit-section-hide-children
          magit-section-show-headings magit-section-show-children
          magit-section-hidden-body magit-section-ident
          magit-define-section-jumper %pos
          magit-section-parent-value magit-section-reveal magit-get-section
          magit-root-section magit-current-section magit-thing-at-point
          magit-section-movement-hook magit-section-set-window-start
          magit-section-siblings magit-section-goto
          magit-section-goto-successor--same
          magit-section-goto-successor--related)
    (only (schemacs font-lock) font-lock-ensure)
    (only (schemacs textmodes fill) fill-region *fill-column-override*)
    (only (schemacs external magit git-commit)
          git-commit-mode *git-commit-major-mode*))

  (export
   ;; Options and hooks (`magit-diff.el:115-638', `:769', `:896').
   magit-diff-mode-hook magit-diff-sections-hook
   *magit-diff-expansion-threshold*
   *magit-diff-highlight-hunk-body*
   magit-diff-highlight-hunk-region-functions
   *magit-diff-unmarked-lines-keep-foreground*
   *magit-diff-refine-hunk* *magit-diff-fontify-hunk*
   *magit-diff-refine-ignore-whitespace* *magit-diff-adjust-tab-width*
   *magit-diff-paint-whitespace* *magit-diff-paint-whitespace-lines*
   *magit-diff-highlight-trailing* *magit-diff-highlight-indentation*
   *magit-diff-hide-trailing-cr-characters*
   *magit-diff-extra-stat-arguments* *magit-format-file-function*
   *magit-diff-buffer-file-locked*
   magit-revision-mode-hook magit-revision-sections-hook
   magit-revision-wash-message-hook
   magit-highlight-squash-markers magit-highlight-bracket-keywords
   *magit-revision-headers-format* *magit-revision-insert-related-refs*
   *magit-revision-insert-related-refs-display-alist*
   *magit-revision-use-hash-sections* *magit-revision-show-gravatars*
   *magit-revision-fill-summary-line*
   *magit-revision-filter-files-on-follow*
   *magit-revision-use-dedicated-buffers*
   *magit-diff-visit-prefer-worktree* *magit-diff-visit-previous-blob*
   *magit-diff-specify-hunk-foreground* *magit-diff-use-indicator-faces*
   ;; The buffer-local state (`:979-990').
   magit-buffer-diff-range set!magit-buffer-diff-range
   magit-buffer-diff-range-oids set!magit-buffer-diff-range-oids
   magit-buffer-diff-type set!magit-buffer-diff-type
   magit-buffer-diff-typearg set!magit-buffer-diff-typearg
   magit-buffer-diff-args set!magit-buffer-diff-args
   magit-buffer-diff-files set!magit-buffer-diff-files
   magit-buffer-diff-files-suspended set!magit-buffer-diff-files-suspended
   ;; The prefix classes (`:993-1000').
   magit-diff-prefix <magit-diff-prefix>
   magit-diff-refresh-prefix <magit-diff-refresh-prefix>
   ;; The argument machinery (`:1030-1078').
   magit-diff-arguments magit-diff--get-value magit-diff--set-value
   *magit-status-use-buffer-arguments*
   ;; The infix commands (`:1149-1304').
   magit-read-files magit-read-similarity-index magit:--
   magit-diff-select-algorithm magit-diff-select-merges
   magit-diff-select-ignore-submodules
   magit-diff-select-color-moved-mode
   magit-diff-select-color-moved-ws-mode
   magit-diff-argument-predicate
   ;; The prefix commands (`:1076-1148').
   magit-diff-infix-arguments magit-diff magit-diff-refresh
   ;; Setup Commands (`:1304-1569'): the commands, the helpers they
   ;; share, and the seams into libraries above this one (the forge arm
   ;; is the only unported package among them).
   magit-diff-dwim magit-diff--dwim magit-diff--range-to-endpoints
   magit-diff--region-range magit-diff-read-range-or-commit
   magit-diff-range magit-diff-working-tree magit-diff-staged
   magit-diff-unstaged magit-diff-unmerged magit-diff-while-committing
   magit-diff-buffer-file magit-diff-paths
   magit-show-commit--arguments magit-show-commit
   magit-show-commit-removing-file
   magit-diff--locate-file-position magit-diff--goto-file-position
   magit-diff-visit--offset magit--diff-pair
   *magit-stash-show-function* *magit-merge-in-progress-p-function*
   *magit--merge-range-function* *magit-commit-message-buffer-function*
   *magit-commit-diff--show-function*
   *magit-forge-pullreq-range-function*
   ;; Setting Commands (`:1686-1841').
   magit-diff-switch-range-type magit-diff-flip-revs
   magit-diff-toggle-file-filter
   magit-diff-less-context magit-diff-more-context magit-diff-default-context
   magit-diff-set-context magit-diff-get-context magit-diff-context-p
   magit-diff-ignore-any-space-p
   magit-diff-toggle-refine-hunk magit-diff-toggle-fontify-hunk
   magit-diff-refine-hunk set!magit-diff-refine-hunk
   magit-diff-fontify-hunk set!magit-diff-fontify-hunk
   magit-diff-highlight-indentation set!magit-diff-highlight-indentation
   ;; Hunk Paint (`:3684-3919'): paint, whitespace, refinement and
   ;; syntax.
   magit-diff-tab-width magit-diff-paint-tab magit-diff-paint-whitespace
   magit-diff--tab-width-cache
   magit-diff-update-hunk-refinement magit-diff--update-hunk-syntax
   magit-diff--get-hunk-syntax magit-diff--get-hunk-text
   *smerge-refine-ignore-whitespace* *diff-refine-hunk-function*
   *diff-hunk-text-function* *diff-syntax-fontify-props-function*
   diff-hunk-header-re-unified
   ;; Hunk Region, Utilities and Diff Extract (`:3920-4140').
   magit-diff-hunk-region-beginning magit-diff-hunk-region-end
   magit-diff-update-hunk-region
   magit-diff-highlight-hunk-region-dim-outside
   magit-diff-highlight-hunk-region-using-face
   magit-diff-highlight-hunk-region-using-overlays
   magit-diff-highlight-hunk-region-using-underline
   magit-diff--make-hunk-overlay magit-diff--hunk-after-string
   magit-diff-inside-hunk-body-p magit-diff--combined-p
   magit-diff-file-header magit-diff-hunk-region-header
   magit-diff-hunk-region-patch *diff-fixup-modifs-function*
   ;; Revision Mode (`:3021-3081').
   magit-revision-mode-map magit-revision-mode
   magit-revision-setup-buffer magit-revision-refresh-buffer
   ;; Merge-Preview Mode (`:3403-3431').
   magit-merge-preview-mode-map magit-merge-preview-mode
   magit-merge-preview-mode-hook magit-merge-preview-setup-buffer
   magit-merge-preview-refresh-buffer
   ;; Hunk Section (`:3433-3485'), Revision Sections (`:3082-3403')
   ;; and Diff Sections (`:3486-3530'), placed at the library's end
   ;; (placement note in the sections themselves).
   magit-hunk-set-window-start
   magit-insert-revision-diff magit-insert-revision-tag
   magit-commit-message-section-map magit-insert-revision-message
   magit-insert-revision-notes magit-revision--wash-message
   magit-revision--wash-message-hashes magit-insert-revision-headers
   magit-revision-insert-related-refs-display-p
   magit--insert-related-refs magit-insert-revision-gravatars
   magit-insert-revision-gravatar magit-insert-revision-gravatar-cb
   magit-unstaged-section-map magit-jump-to-unstaged
   magit-insert-unstaged-changes magit-staged-section-map
   magit-jump-to-staged magit-insert-staged-changes
   ;; Diff Information (`:3532-3683').
   magit-diff-type magit-diff-scope magit-diff-use-hunk-region-p
   magit-diff--hunk-section magit-diff--file-section magit-diff--file
   magit-diff-on-removed-line-p
   ;; Visit Commands (`:1842-2370'), Internal and Modified.
   magit-diff-visit-file magit-diff-visit-file-other-window
   magit-diff-visit-file-other-frame
   magit-diff-visit-worktree-file magit-diff-visit-worktree-file-other-window
   magit-diff-visit-worktree-file-other-frame
   magit-diff-visit-file--internal magit-diff-visit-directory
   magit-diff-visit-file--setup magit-diff-visit-file--noselect
   magit-diff-visit--sides magit-diff-visit--position
   magit-diff-hunk-line magit-diff-hunk-column
   magit-diff--modified-defuns magit-diff--modified-defuns-1
   magit-diff--modified-lines
   *magit-find-file-noselect-function* *smerge-start-session-function*
   magit-diff-visit-file-hook
   ;; The scroll, section and jump commands (`:2197-2370').
   magit-diff-show-or-scroll-up magit-diff-show-or-scroll-down
   magit-diff-show-or-scroll magit-section-cycle-diffs
   magit-revision-jump magit-jump-to-revision-headers
   magit-jump-to-revision-message magit-jump-to-revision-notes
   magit-jump-to-revision-diffstat magit-jump-to-revision-diff
   magit-jump-to-diffstat-or-diff
   ;; Diff Mode (`:2370-2500').
   magit-diff-mode-map magit-diff-mode magit-diff-setup-buffer
   magit-diff-refresh-buffer
   ;; The diff sections' keymaps, Insert and Wash (`:2471-3020').
   magit-diff-section-map magit-file-section-map magit-hunk-section-map
   magit-diff--reset-non-color-moved magit-insert-diff magit--insert-diff
   magit-diff--maybe-add-stat-arguments
   magit-diff-use-window-width-as-stat-width
   magit-diff-wash-diffs-hook magit-format-file magit-format-file-default
   magit-format-file-all-the-icons magit-format-file-nerd-icons
   magit-diff-expansion-threshold magit-diff:--diff-algorithm
   magit-diff:-U magit-diff:-M magit-diff:-C
   ;; The wash functions (`:2595-3020'): `magit-diff-wash-diffs' is
   ;; called by magit-log's washer (`magit-log.el:1567'), and the rest
   ;; are exported for the suite's fixtures.
   magit-diff-wash-diffs magit-diff-wash-signature
   magit-diff-wash-diffstat magit-diff-wash-diff
   magit-diff-insert-file-section magit-diff-wash-submodule
   magit-diff-wash-hunk)

  (begin

    ;;----------------------------------------------------------------
    ;; A private helper - Magit's `!NILP'
    ;;----------------------------------------------------------------

    (define (%magit-nonnil value)
      ;; Emacs has one nil; this tree has two (#f and '()), and '() is
      ;; true in Scheme. `magit-base.scm' and `magit-section.scm' keep
      ;; the same private one-liner.
      (not (or (not value) (null? value))))

    ;;----------------------------------------------------------------
    ;; Groups - `magit-diff.el:115', `:392'.
    ;;----------------------------------------------------------------

    (defgroup magit-diff ()
      "Inspect and manipulate Git diffs."
      :link '(info-link "(magit)Diffing")
      :group 'magit-commands
      :group 'magit-modes)

    (defgroup magit-revision ()
      "Inspect and manipulate Git commits."
      :link '(info-link "(magit)Revision Buffer")
      :group 'magit-modes)

    ;;----------------------------------------------------------------
    ;; Options - `magit-diff.el:115-638'.
    ;;----------------------------------------------------------------

    (define-custom magit-diff-mode-hook '()
      "Hook run after entering Magit-Diff mode."
      :group 'magit-diff
      :type 'hook)

    (define-custom magit-diff-sections-hook '()
      ;; Emacs's standard is
      ;; `(magit-insert-diff magit-insert-xref-buttons)'; both are
      ;; defined below in this file, and a `define-custom' evaluates
      ;; STANDARD when the declaration runs, so the real standard is
      ;; installed with them (the header's note).
      "Hook run to insert sections into a `magit-diff-mode' buffer."
      :package-version '(magit . "2.3.0")
      :group 'magit-diff
      :type 'hook)

    (define-custom *magit-diff-expansion-threshold* 60
      "After how many seconds not to expand anymore diffs.

Except in status buffers, diffs usually start out fully expanded.
Because that can take a long time, all diffs that haven't been
fontified during a refresh before the threshold defined here are
instead displayed with their bodies collapsed.

Note that this can cause sections that were previously expanded
to be collapsed.  So you should not pick a very low value here.

The hook function `magit-diff-expansion-threshold' has to be a
member of `magit-section-set-visibility-hook' for this option
to have any effect."
      :package-version '(magit . "2.9.0")
      :group 'magit-diff
      :type 'float)

    (define-custom *magit-diff-highlight-hunk-body* #t
      "Whether to highlight bodies of selected hunk sections."
      :package-version '(magit . "2.1.0")
      :group 'magit-diff
      :type 'boolean)

    (define-custom magit-diff-highlight-hunk-region-functions '()
      ;; Emacs's standard names four functions defined below in this
      ;; file; installed with them (the header's note).
      "The functions used to highlight the hunk-internal region.

`magit-diff-highlight-hunk-region-dim-outside' overlays the outside
of the hunk internal selection with a face that causes the added and
removed lines to have the same background color as context lines.
This function should not be removed from the value of this option.

`magit-diff-highlight-hunk-region-using-overlays' and
`magit-diff-highlight-hunk-region-using-underline' emphasize the
region by placing delimiting horizontal lines before and after it.
The underline variant was implemented because Eli said that is
how we should do it.  However the overlay variant actually works
better.  Also see https://github.com/magit/magit/issues/2758.

Instead of, or in addition to, using delimiting horizontal lines,
to emphasize the boundaries, you may wish to emphasize the text
itself, using `magit-diff-highlight-hunk-region-using-face'.

In terminal frames it's not possible to draw lines as the overlay
and underline variants normally do, so there they fall back to
calling the face function instead."
      :package-version '(magit . "2.9.0")
      :set-after '(magit-diff-show-lines-boundaries)
      :group 'magit-diff
      :type 'hook
      :options (list 'magit-diff-highlight-hunk-region-dim-outside
                     'magit-diff-highlight-hunk-region-using-underline
                     'magit-diff-highlight-hunk-region-using-overlays
                     'magit-diff-highlight-hunk-region-using-face))

    (define-custom *magit-diff-unmarked-lines-keep-foreground* #t
      "Whether `magit-diff-highlight-hunk-region-dim-outside' preserves foreground.
When this is set to nil, then that function only adjusts the
foreground color but added and removed lines outside the region
keep their distinct foreground colors."
      :package-version '(magit . "2.9.0")
      :group 'magit-diff
      :type 'boolean)

    (define-custom *magit-diff-refine-hunk* #f
      "Whether to refine hunks to show word-granularity differences.

`nil'  Never show fine differences.
`all'  Show fine differences for all displayed diff hunks.
`t'    Refine each hunk once it becomes the current section.
       Keep the refinement when another section is selected.
       Refreshing the buffer removes all refinement.  This
       variant is only provided for performance reasons."
      :group 'magit-diff
      :local 'permanent-only
      :safe (lambda (x) (memq x '(#f #t all)))
      :type '(choice (const :tag "No refinement" nil)
                     (const :tag "Immediately refine all hunks" all)
                     (const :tag "Refine each hunk when moving to it" t)))

    ;; The buffer-local accessor pair: Emacs `setq-local's it
    ;; (`magit-diff.el:1814') and the hunk-paint code reads it in
    ;; whichever buffer it runs in; a `define-custom' parameter alone
    ;; has no per-buffer binding.
    (define (magit-diff-refine-hunk . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'magit-diff-refine-hunk
                            (*magit-diff-refine-hunk*))))
    (define (set!magit-diff-refine-hunk value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'magit-diff-refine-hunk value)))

    (define-custom *magit-diff-fontify-hunk* #f
      "Whether to apply syntax highlighting to diff hunks.

`nil'  Never fontify diff hunks.
`all'  Fontify all diff hunks.
`t'    Fontify each hunk once it becomes the current section.
       Keep the fontification when another section is selected.
       Refreshing the buffer removes all fontification.  This
       variant is only provided for performance reasons.

If this is enabled, then `magit-diff-specify-hunk-foreground' should
be disabled.  Also consider enabling `magit-diff-use-indicator-faces'.
Emacs has to be restarted, after changing the value of the former.

This is considered experimental and is disabled by default, because the
fontification is done synchronously, and that can lead to a noticeable
delay.  The plan is to make it asynchronous, probably with the help of
the new `futur' package, which itself still under heavy development."
      :package-version '(magit . "4.6.0")
      :group 'magit-diff
      :local 'permanent-only
      :safe (lambda (x) (memq x '(#f #t all)))
      :type '(choice (const :tag "No fontification" nil)
                     (const :tag "Immediately fontify all hunks" all)
                     (const :tag "Fontify each hunk when moving to it" t)))

    ;; The buffer-local accessor pair - `setq-local'ed by
    ;; `magit-diff-toggle-fontify-hunk', as its refinement twin is.
    (define (magit-diff-fontify-hunk . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'magit-diff-fontify-hunk
                            (*magit-diff-fontify-hunk*))))
    (define (set!magit-diff-fontify-hunk value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'magit-diff-fontify-hunk value)))

    (define-custom *magit-diff-refine-ignore-whitespace* #t
      ;; Emacs's standard is `smerge-refine-ignore-whitespace', whose
      ;; own default is t (`smerge-mode.el'); smerge-mode is not
      ;; ported, so the value is written out (measured on Emacs 31.1).
      "Whether to ignore whitespace changes in word-granularity differences."
      :package-version '(magit . "3.0.0")
      :set-after '(smerge-refine-ignore-whitespace)
      :group 'magit-diff
      :safe 'booleanp
      :type 'boolean)

    (define-custom *magit-diff-adjust-tab-width* #f
      "Whether to adjust the width of tabs in diffs.

Determining the correct width can be expensive if it requires
opening large and/or many files, so the widths are cached in
the variable `magit-diff--tab-width-cache'.  Set that to `nil'
to invalidate the cache.

`nil'     Never adjust tab width.  Use `tab-width's value from
          the Magit buffer itself instead.

`t'       If the corresponding file-visiting buffer exits, then
          use `tab-width's value from that buffer.  Doing this is
          cheap, so this value is used even if a corresponding
          cache entry exists.

`always'  If there is no such buffer, then temporarily visit the
          file to determine the value.

NUMBER    Like `always', but don't visit files larger than NUMBER
          bytes."
      :package-version '(magit . "2.12.0")
      :group 'magit-diff
      :type '(choice (const   :tag "Never" nil)
                     (const   :tag "If file-visiting buffer exists" t)
                     (integer :tag "If file isn't larger than N bytes")
                     (const   :tag "Always" always)))

    (define-custom *magit-diff-paint-whitespace* #t
      "Specify where to highlight whitespace errors.

`nil'          Never highlight whitespace errors.
`t'            Highlight whitespace errors everywhere.
`uncommitted'  Only highlight whitespace errors in diffs
               showing uncommitted changes.

For backward compatibility `status' is treated as a synonym
for `uncommitted'.

The option `magit-diff-paint-whitespace-lines' controls for
what lines (added/remove/context) errors are highlighted.

The options `magit-diff-highlight-trailing' and
`magit-diff-highlight-indentation' control what kind of
whitespace errors are highlighted."
      :group 'magit-diff
      :safe (lambda (x) (memq x '(#t #f uncommitted status)))
      :type '(choice (const :tag "In all diffs" t)
                     (const :tag "Only in uncommitted changes" uncommitted)
                     (const :tag "Never" nil)))

    (define-custom *magit-diff-paint-whitespace-lines* #t
      "Specify in what kind of lines to highlight whitespace errors.

`t'       Highlight only in added lines.
`both'    Highlight in added and removed lines.
`all'     Highlight in added, removed and context lines."
      :package-version '(magit . "3.0.0")
      :group 'magit-diff
      :safe (lambda (x) (memq x '(#t both all)))
      :type '(choice (const :tag "In added lines" t)
                     (const :tag "In added and removed lines" both)
                     (const :tag "In added, removed and context lines" all)))

    (define-custom *magit-diff-highlight-trailing* #t
      "Whether to highlight whitespace at the end of a line in diffs.
Used only when `magit-diff-paint-whitespace' is non-nil."
      :group 'magit-diff
      :safe 'booleanp
      :type 'boolean)

    (define-custom *magit-diff-highlight-indentation* #f
      "Highlight the \"wrong\" indentation style.
Used only when `magit-diff-paint-whitespace' is non-nil.

The value is an alist of the form ((REGEXP . INDENT)...).  The
path to the current repository is matched against each element
in reverse order.  Therefore if a REGEXP matches, then earlier
elements are not tried.

If the used INDENT is `tabs', highlight indentation with tabs.
If INDENT is an integer, highlight indentation with at least
that many spaces.  Otherwise, highlight neither."
      :group 'magit-diff
      :type `(alist :key-type (regexp :tag "Directory regexp")
                    :value-type (choice (const :tag "Tabs" tabs)
                                        (natnum :tag "Spaces" :value ,(*tab-width*))
                                        (const :tag "Neither" nil))))

    ;; The buffer-local accessor pair: `magit-diff-paint-whitespace'
    ;; `setq-local's it (`magit-diff.el:3781'), and `(default-value
    ;; 'magit-diff-highlight-indentation)' is the parameter itself.
    (define (magit-diff-highlight-indentation . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'magit-diff-highlight-indentation
                            (*magit-diff-highlight-indentation*))))
    (define (set!magit-diff-highlight-indentation value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'magit-diff-highlight-indentation value)))

    (define-custom *magit-diff-hide-trailing-cr-characters* #f
      ;; Emacs's standard is `(and (memq system-type '(ms-dos
      ;; windows-nt)) t)'; this platform is gnu/linux, and there is no
      ;; `system-type' here anyway.
      "Whether to hide ^M characters at the end of a line in diffs."
      :package-version '(magit . "2.6.0")
      :group 'magit-diff
      :type 'boolean)

    (define-custom *magit-diff-extra-stat-arguments* '()
      "Additional arguments to be used alongside \"--stat\".

A list of zero or more arguments or a function that takes no
argument and returns such a list.  These arguments are allowed
here: \"--stat-width\", \"--stat-name-width\", \"--stat-graph-width\"
and \"--compact-summary\".  See the git-diff(1) manpage."
      :package-version '(magit . "3.0.0")
      :group 'magit-diff
      :type `(radio (function-item magit-diff-use-window-width-as-stat-width)
                    function
                    (list string)
                    (const :tag "None" nil)))

    ;; File Diff (`:379-386').

    (define-custom *magit-diff-buffer-file-locked* #t
      "Whether `magit-diff-buffer-file' uses a dedicated buffer."
      :package-version '(magit . "2.7.0")
      :group 'magit-commands
      :group 'magit-diff
      :type 'boolean)

    ;; Revision Mode (`:388-598').

    (define-custom magit-revision-mode-hook '()
      ;; Emacs's standard is `(bug-reference-mode goto-address-mode)';
      ;; neither library is ported, and a `define-custom' evaluates
      ;; STANDARD when the declaration runs (the header's note).
      "Hook run after entering Magit-Revision mode."
      :group 'magit-revision
      :type 'hook
      :options '(bug-reference-mode goto-address-mode))

    (define-custom magit-revision-sections-hook '()
      ;; Emacs's standard names six inserters defined in this file and
      ;; in magit-log.el; installed with them (the header's note).
      "Hook run to insert sections into a `magit-revision-mode' buffer."
      :package-version '(magit . "2.3.0")
      :group 'magit-revision
      :type 'hook)

    ;; `magit-highlight-squash-markers' (`magit-diff.el:3219') and
    ;; `magit-highlight-bracket-keywords' (`:3225'), the summary
    ;; highlighters shared by the revision wash hook and magit-log's
    ;; `magit-log-wash-summary-hook'. Carried here, before the hook
    ;; whose standard names them: a `define-custom' evaluates STANDARD
    ;; when the declaration runs, so a function must exist first.
    (define (magit-highlight-squash-markers)
      "Highlight \"squash!\" and similar markers."
      (when (looking-at "\\(?:squash!\\|fixup!\\|amend!\\)")
        (magit--add-face-text-property (match-beginning 0) (match-end 0)
                                       'magit-keyword-squash)))

    (define (magit-highlight-bracket-keywords)
      "Highlight text between brackets."
      (while-e (re-search-forward "\\[[^][]*]" #f #t)
        (put-text-property (match-beginning 0)
                           (match-end 0)
                           'font-lock-face 'magit-keyword)))

    (define-custom magit-revision-wash-message-hook
      (list magit-highlight-squash-markers
            magit-highlight-bracket-keywords)
      "Functions used to highlight parts of a commit message.

These functions are called in order, in a buffer narrowed to the commit
message.  They should set text properties as they see fit, usually just
`font-lock-face'.  Before each function is called, point is at the
beginning of the narrowed region of the buffer.

See also the related `magit-log-wash-summary-hook'.  You likely want to
use the same functions for both hooks."
      :package-version '(magit . "4.3.0")
      :group 'magit-log
      :type 'hook
      :options (list magit-highlight-squash-markers
                     magit-highlight-bracket-keywords))

    (define-custom *magit-revision-headers-format*
      "Author:     %aN <%aE>
AuthorDate: %ad
Commit:     %cN <%cE>
CommitDate: %cd
"
      "Format string used to insert headers in revision buffers.

All headers in revision buffers are inserted by the section
inserter `magit-insert-revision-headers'.  Some of the headers
are created by calling \"git show --format=FORMAT\" where FORMAT
is the format specified here.  Other headers are hard coded or
subject to option `magit-revision-insert-related-refs'."
      :package-version '(magit . "2.3.0")
      :group 'magit-revision
      :type 'string)

    (define-custom *magit-revision-insert-related-refs* #t
      "Whether to show related branches in revision buffers.

`nil'   Don't show any related branches.
`t'     Show related local branches.
`all'   Show related local and remote branches.
`mixed' Show all containing branches and local merged branches.

See user option `magit-revision-insert-related-refs-display-alist'
to hide specific sets of related branches."
      :package-version '(magit . "2.1.0")
      :group 'magit-revision
      :type '(choice (const :tag "Do not" nil)
                     (const :tag "Local only" t)
                     (const :tag "All related" all)
                     (const :tag "All containing, local merged" mixed)))

    (define-custom *magit-revision-insert-related-refs-display-alist* '()
      "How `magit-insert-revision-headers' displays related branch types.

This is an alist, with recognised keys being the symbols
`parents', `merged', `contained', `follows', and `precedes';
and the supported values for each key being:

`nil'   Hide these related branches.
`t'     Show these related branches.

Keys which are not present in the alist have an implicit value `t'
\\(so the default alist value of `nil' means all related branch types
will be shown.)

The types to be shown are additionally subject to user option
`magit-revision-insert-related-refs'."
      :package-version '(magit . "3.3.1")
      :group 'magit-revision
      :type '(alist :key-type (symbol :tag "Type of related branch")
                    :value-type (boolean :tag "Display"))
      :options (mapcar (lambda (sym)
                         `(,sym (choice (const :tag "Hide" nil)
                                        (const :tag "Show" t))))
                       '(parents merged contained follows precedes)))

    (define-custom *magit-revision-use-hash-sections* 'quicker
      "Whether to turn hashes inside the commit message into sections.

If non-nil, then hashes inside the commit message are turned into
`commit' sections.  There is a trade off to be made between
performance and reliability:

- `slow' calls git for every word to be absolutely sure.
- `quick' skips words less than seven characters long.
- `quicker' additionally skips words that don't contain a number.
- `quickest' uses all words that are at least seven characters
  long and which contain at least one number as well as at least
  one letter.

If `nil', then no hashes are turned into sections, but you can
still visit the commit at point using \"RET\"."
      :package-version '(magit . "2.12.0")
      :group 'magit-revision
      :type '(choice (const :tag "Use sections, quickest" quickest)
                     (const :tag "Use sections, quicker" quicker)
                     (const :tag "Use sections, quick" quick)
                     (const :tag "Use sections, slow" slow)
                     (const :tag "Don't use sections" nil)))

    (define-custom *magit-revision-show-gravatars* #f
      "Whether to show gravatar images in revision buffers.

If `nil', then don't insert any gravatar images.  If `t', then
insert both images.  If `author' or `committer', then insert
only the respective image.

If you have customized the option `magit-revision-header-format'
and want to insert the images then you might also have to specify
where to do so.  In that case the value has to be a cons-cell of
two regular expressions.  The car specifies where to insert the
author's image.  The top half of the image is inserted right
after the matched text, the bottom half on the next line in the
same column.  The cdr specifies where to insert the committer's
image, accordingly.  Either the car or the cdr may be `nil'."
      :package-version '(magit . "2.3.0")
      :group 'magit-revision
      :type '(choice
              (const :tag "Don't show gravatars" nil)
              (const :tag "Show gravatars" t)
              (const :tag "Show author gravatar" author)
              (const :tag "Show committer gravatar" committer)
              (cons  :tag "Show gravatars using custom regexps"
                     (choice (const  :tag "No author image" nil)
                             (regexp :tag "Author regexp"    "^Author:     "))
                     (choice (const  :tag "No committer image" nil)
                             (regexp :tag "Committer regexp" "^Commit:     ")))))

    (define-custom *magit-revision-fill-summary-line* #f
      "Whether to fill excessively long summary lines.

If this is an integer, then the summary line is filled if it is
longer than either the limit specified here or `window-width'.

You may want to only set this locally in \".dir-locals-2.el\" for
repositories known to contain bad commit messages.

The body of the message is left alone because (a) most people who
write excessively long summary lines usually don't add a body and
\\(b) even people who have the decency to wrap their lines may have
a good reason to include a long line in the body sometimes."
      :package-version '(magit . "2.90.0")
      :group 'magit-revision
      :type '(choice (const   :tag "Don't fill" nil)
                     (integer :tag "Fill if longer than")))

    (define-custom *magit-revision-filter-files-on-follow* #f
      "Whether to honor file filter if log arguments include \"--follow\".

When a commit is displayed from a log buffer, the resulting revision
buffer usually shares the log's file arguments, restricting the diff to
those files.  However, there's a complication when the log arguments
include \"--follow\": if the log follows a file across a rename event,
keeping the file restriction would mean showing an empty diff in
revision buffers for commits before the rename event.

When this option is nil, the revision buffer ignores the log's filter
if the log arguments include \"--follow\".  If non-nil, the log's file filter
is always honored."
      :package-version '(magit . "3.0.0")
      :group 'magit-revision
      :type 'boolean)

    (define-custom *magit-revision-use-dedicated-buffers* #f
      "Whether `magit-show-commit' uses a dedicated buffer for each revision.

If this is nil, then each revision is initially displayed in the same
per-repository buffer.  You can then lock that buffer to the revision;
if you later display another revision, the locked buffer continues to
display the same revision as before and the new revision is displayed
in another buffer.

If this is t, then each revision is displayed in a dedicated buffer.
A revision buffer is only reused (i.e., raised), if it already displays
the requested revision.  If you enable this, you will quickly accumulate
revision buffers and will have to find a way to keep that under control.
`magit-{blame,log,status}-maybe-update-revision-buffer' also will stop
working, if this is enabled.  For these reasons it is recommended, that
you do not enable this."
      :package-version '(magit . "4.7.0")
      :group 'magit-revision
      :type 'boolean)

    ;; Visit Commands (`:600-637').

    (define-custom *magit-diff-visit-prefer-worktree* #f
      "Whether `magit-diff-visit-file' prefers visiting the worktree file.

By default `magit-diff-visit-file' does not do that.  Instead it
behaves for staged and unstaged changes as it does for committed
changes, by visiting a blob from the old/left or new/right side,
depending on whether point is on a removed line or not.

Setting this to nil, causes `magit-diff-visit-file' to always go to
the file in the worktree when invoked from anywhere within a staged
or unstaged change.

It is strongly recommended that instead of changing the value of
this option, you use the command `magit-diff-visit-worktree-file',
which was created for that very purpose.  See the description of
this option in the manual for an explanation."
      :package-version '(magit . "4.4.0")
      :group 'magit-diff
      :type 'boolean)

    (define-custom *magit-diff-visit-previous-blob* #t
      "Whether `magit-diff-visit-file' may visit the previous blob.

When this is t (the default) and point is on a removed line, then
`magit-diff-visit-file' visits the blob from the old/left commit,
which still has that line, instead of going to the new/right blob,
which removes that line.

Setting this to nil, causes `magit-diff-visit-file' to always go to
the new/right blob, even when point is on a removed line.  This is
very strongly discouraged.  Instead place the cursor anywhere else
within the hunk but on a removed line, if you want to visit the new
side.  That way you don't lose the ability to visit the old side."
      :package-version '(magit . "2.9.0")
      :group 'magit-diff
      :type 'boolean)

    ;;----------------------------------------------------------------
    ;; Faces - `magit-diff.el:639-977'.
    ;;----------------------------------------------------------------

    ;; Headings.

    (defface 'magit-diff-file-heading
      '((#t :extend #t :weight bold))
      "Face for diff file headings."
      ':group 'magit-faces)

    (defface 'magit-diff-file-heading-highlight
      '((#t :extend #t :inherit magit-section-highlight))
      "Face for current diff file headings."
      ':group 'magit-faces)

    (defface 'magit-diff-file-heading-selection
      '((((class color) (background light))
         :extend #t
         :inherit magit-diff-file-heading-highlight
         :foreground "salmon4")
        (((class color) (background dark))
         :extend #t
         :inherit magit-diff-file-heading-highlight
         :foreground "LightSalmon3"))
      "Face for selected diff file headings."
      ':group 'magit-faces)

    (defface 'magit-diff-hunk-heading
      '((((class color) (background light))
         :extend #t
         :background "grey90"
         :foreground "grey20")
        (((class color) (background dark))
         :extend #t
         :background "grey25"
         :foreground "grey95"))
      "Face for diff hunk headings."
      ':group 'magit-faces)

    (defface 'magit-diff-hunk-heading-highlight
      '((((class color) (background light))
         :extend #t
         :background "grey80"
         :foreground "grey20")
        (((class color) (background dark))
         :extend #t
         :background "grey35"
         :foreground "grey95"))
      "Face for current diff hunk headings."
      ':group 'magit-faces)

    (defface 'magit-diff-hunk-heading-selection
      '((((class color) (background light))
         :extend #t
         :inherit magit-diff-hunk-heading-highlight
         :foreground "salmon4")
        (((class color) (background dark))
         :extend #t
         :inherit magit-diff-hunk-heading-highlight
         :foreground "LightSalmon3"))
      "Face for selected diff hunk headings."
      ':group 'magit-faces)

    (defface 'magit-diff-conflict-heading
      '((#t :inherit magit-diff-hunk-heading))
      "Face for conflict markers."
      ':group 'magit-faces)

    (defface 'magit-diff-conflict-heading-highlight
      '((#t :inherit magit-diff-hunk-heading-highlight))
      "Face for conflict markers."
      ':group 'magit-faces)

    (defface 'magit-diff-revision-summary
      '((#t :inherit magit-diff-hunk-heading))
      "Face for commit message summaries."
      ':group 'magit-faces)

    (defface 'magit-diff-revision-summary-highlight
      '((#t :inherit magit-diff-hunk-heading-highlight))
      "Face for highlighted commit message summaries."
      ':group 'magit-faces)

    (defface 'magit-diff-lines-heading
      '((((class color) (background light))
         :extend #t
         :inherit magit-diff-hunk-heading-highlight
         :background "LightSalmon3")
        (((class color) (background dark))
         :extend #t
         :inherit magit-diff-hunk-heading-highlight
         :foreground "grey80"
         :background "salmon4"))
      "Face for diff hunk heading when lines are marked."
      ':group 'magit-faces)

    (defface 'magit-diff-our-heading
      '((((class color) (background light))
         :extend #t
         :background "#aa2222"
         :foreground "#ffdddd")
        (((class color) (background dark))
         :extend #t
         :background "#ffdddd"
         :foreground "#553333"))
      "Face for headings of our side in merge conflicts."
      ':group 'magit-faces)

    (defface 'magit-diff-base-heading
      '((((class color) (background light))
         :extend #t
         :background "#aaaa11"
         :foreground "#ffffcc")
        (((class color) (background dark))
         :extend #t
         :background "#ffffcc"
         :foreground "#555522"))
      "Face for headings of common base in merge conflicts."
      ':group 'magit-faces)

    (defface 'magit-diff-their-heading
      '((((class color) (background light))
         :extend #t
         :background "#22aa22"
         :foreground "#ddffdd")
        (((class color) (background dark))
         :extend #t
         :background "#ddffdd"
         :foreground "#335533"))
      "Face for headings of their side in merge conflicts."
      ':group 'magit-faces)

    ;; Lines.

    (define-custom *magit-diff-specify-hunk-foreground* #t
      "Whether to specify foreground colors for hunk faces.
Setting this only has an effect if done before Magit is loaded."
      :package-version '(magit . "4.6.0")
      :group 'magit-faces
      :type 'boolean)

    (defface 'magit-diff-context
      `((((class color) (background light))
         :extend #t
         ,@(if (*magit-diff-specify-hunk-foreground*)
               '(:foreground "grey50") '()))
        (((class color) (background  dark))
         :extend #t
         ,@(if (*magit-diff-specify-hunk-foreground*)
               '(:foreground "grey70") '())))
      "Face for lines in a diff that are unchanged."
      ':group 'magit-faces)

    (defface 'magit-diff-removed
      `((((class color) (background light))
         :extend #t
         :background "#ffdddd"
         ,@(if (*magit-diff-specify-hunk-foreground*)
               '(:foreground "#aa2222") '()))
        (((class color) (background dark))
         :extend #t
         :background "#553333"
         ,@(if (*magit-diff-specify-hunk-foreground*)
               '(:foreground "#ffdddd") '())))
      "Face for lines in a diff that have been removed."
      ':group 'magit-faces)

    (defface 'magit-diff-added
      `((((class color) (background light))
         :extend #t
         :background "#ddffdd"
         ,@(if (*magit-diff-specify-hunk-foreground*)
               '(:foreground "#22aa22") '()))
        (((class color) (background dark))
         :extend #t
         :background "#335533"
         ,@(if (*magit-diff-specify-hunk-foreground*)
               '(:foreground "#ddffdd") '())))
      "Face for lines in a diff that have been added."
      ':group 'magit-faces)

    (defface 'magit-diff-our
      '((#t :inherit magit-diff-removed))
      "Face for lines in a diff for our side in a conflict."
      ':group 'magit-faces)

    (defface 'magit-diff-base
      `((((class color) (background light))
         :extend #t
         :background "#ffffcc"
         ,@(if (*magit-diff-specify-hunk-foreground*)
               '(:foreground "#aaaa11") '()))
        (((class color) (background dark))
         :extend #t
         :background "#555522"
         ,@(if (*magit-diff-specify-hunk-foreground*)
               '(:foreground "#ffffcc") '())))
      "Face for lines in a diff for the base side in a conflict."
      ':group 'magit-faces)

    (defface 'magit-diff-their
      '((#t :inherit magit-diff-added))
      "Face for lines in a diff for their side in a conflict."
      ':group 'magit-faces)

    ;; Highlights.

    (defface 'magit-diff-context-highlight
      `((((class color) (background light))
         :extend #t
         :background "grey95"
         ,@(if (*magit-diff-specify-hunk-foreground*)
               '(:foreground "grey50") '()))
        (((class color) (background dark))
         :extend #t
         :background "grey20"
         ,@(if (*magit-diff-specify-hunk-foreground*)
               '(:foreground "grey70") '())))
      "Face for lines in the current context in a diff."
      ':group 'magit-faces)

    (defface 'magit-diff-removed-highlight
      `((((class color) (background light))
         :extend #t
         :background "#eecccc"
         ,@(if (*magit-diff-specify-hunk-foreground*)
               '(:foreground "#aa2222") '()))
        (((class color) (background dark))
         :extend #t
         :background "#663333"
         ,@(if (*magit-diff-specify-hunk-foreground*)
               '(:foreground "#eecccc") '())))
      "Face for lines in a diff that have been removed."
      ':group 'magit-faces)

    (defface 'magit-diff-added-highlight
      `((((class color) (background light))
         :extend #t
         :background "#cceecc"
         ,@(if (*magit-diff-specify-hunk-foreground*)
               '(:foreground "#22aa22") '()))
        (((class color) (background dark))
         :extend #t
         :background "#336633"
         ,@(if (*magit-diff-specify-hunk-foreground*)
               '(:foreground "#cceecc") '())))
      "Face for lines in a diff that have been added."
      ':group 'magit-faces)

    (defface 'magit-diff-our-highlight
      '((#t :inherit magit-diff-removed-highlight))
      "Face for lines in a diff for our side in a conflict."
      ':group 'magit-faces)

    (defface 'magit-diff-base-highlight
      `((((class color) (background light))
         :extend #t
         :background "#eeeebb"
         ,@(if (*magit-diff-specify-hunk-foreground*)
               '(:foreground "#aaaa11") '()))
        (((class color) (background dark))
         :extend #t
         :background "#666622"
         ,@(if (*magit-diff-specify-hunk-foreground*)
               '(:foreground "#eeeebb") '())))
      "Face for lines in a diff for the base side in a conflict."
      ':group 'magit-faces)

    (defface 'magit-diff-their-highlight
      '((#t :inherit magit-diff-added-highlight))
      "Face for lines in a diff for their side in a conflict."
      ':group 'magit-faces)

    ;; Indicators.

    (define-custom *magit-diff-use-indicator-faces* #f
      "Whether to use separate faces for diff side indicators.
If non-nil, use, for example, `magit-diff-removed-indicator' for the
plus sign at the beginning of a removed line.  If nil, use the same
face as for the rest of the line."
      :package-version '(magit . "4.6.0")
      :group 'magit-faces
      :type 'boolean)

    (defface 'magit-diff-removed-indicator
      '((((class color) (background light)) :foreground "#aa2222")
        (((class color) (background  dark)) :foreground "#eecccc"))
      "Face for indicators on lines in a diff that have been removed.
Only used if `magit-diff-use-indicator-faces' is non-nil."
      ':group 'magit-faces)

    (defface 'magit-diff-added-indicator
      '((((class color) (background light)) :foreground "#22aa22")
        (((class color) (background  dark)) :foreground "#cceecc"))
      "Face for indicators on lines in a diff that have been added.
Only used if `magit-diff-use-indicator-faces' is non-nil."
      ':group 'magit-faces)

    (defface 'magit-diff-our-indicator
      '((#t :inherit magit-diff-removed-indicator))
      "Face for indicators on lines in a diff for our side in a conflict.
Only used if `magit-diff-use-indicator-faces' is non-nil."
      ':group 'magit-faces)

    (defface 'magit-diff-base-indicator
      '((((class color) (background light)) :foreground "#aaaa11")
        (((class color) (background  dark)) :foreground "#ffffcc"))
      "Face for indicators on lines in a diff for base side in a conflict.
Only used if `magit-diff-use-indicator-faces' is non-nil."
      ':group 'magit-faces)

    (defface 'magit-diff-their-indicator
      '((#t :inherit magit-diff-added-indicator))
      "Face for indicators on lines in a diff for their side in a conflict.
Only used if `magit-diff-use-indicator-faces' is non-nil."
      ':group 'magit-faces)

    ;; Diffstats.

    (defface 'magit-diffstat-removed
      '((((class color) (background light)) :foreground "#aa2222")
        (((class color) (background  dark)) :foreground "#aa4444"))
      "Face for removal indicator in diffstat."
      ':group 'magit-faces)

    (defface 'magit-diffstat-added
      '((((class color) (background light)) :foreground "#22aa22")
        (((class color) (background  dark)) :foreground "#448844"))
      "Face for addition indicator in diffstat."
      ':group 'magit-faces)

    ;; Region.

    (defface 'magit-diff-lines-boundary
      '((#t :extend #t :inherit magit-diff-lines-heading))
      "Face for boundary of marked lines in diff hunk."
      ':group 'magit-faces)

    (defface 'magit-diff-hunk-region
      `((#t :inherit bold
            :extend ,(ignore-errors (face-attribute 'region ':extend))))
      "Face used by `magit-diff-highlight-hunk-region-using-face'.

This face is overlaid over text that uses other hunk faces,
and those normally set the foreground and background colors.
The `:foreground' and especially the `:background' properties
should be avoided here.  Setting the latter would cause the
loss of information.  Good properties to set here are `:weight'
and `:slant'."
      ':group 'magit-faces)

    ;; Whitespace.

    (defface 'magit-diff-whitespace-warning
      '((#t :inherit trailing-whitespace))
      "Face for highlighting whitespace errors added lines."
      ':group 'magit-faces)

    ;;----------------------------------------------------------------
    ;; Variables - `magit-diff.el:979-990'.
    ;;----------------------------------------------------------------

    (define (magit-buffer-diff-range)
      (buffer-local-value (current-buffer) 'magit-buffer-diff-range #f))
    (define (set!magit-buffer-diff-range value)
      (set-buffer-local-value! (current-buffer) 'magit-buffer-diff-range value))
    (define (magit-buffer-diff-range-oids)
      (buffer-local-value (current-buffer) 'magit-buffer-diff-range-oids #f))
    (define (set!magit-buffer-diff-range-oids value)
      (set-buffer-local-value! (current-buffer) 'magit-buffer-diff-range-oids value))
    (define (magit-buffer-diff-type)
      (buffer-local-value (current-buffer) 'magit-buffer-diff-type #f))
    (define (set!magit-buffer-diff-type value)
      (set-buffer-local-value! (current-buffer) 'magit-buffer-diff-type value))
    (define (magit-buffer-diff-typearg)
      (buffer-local-value (current-buffer) 'magit-buffer-diff-typearg #f))
    (define (set!magit-buffer-diff-typearg value)
      (set-buffer-local-value! (current-buffer) 'magit-buffer-diff-typearg value))
    (define (magit-buffer-diff-args)
      (buffer-local-value (current-buffer) 'magit-buffer-diff-args '()))
    (define (set!magit-buffer-diff-args value)
      (set-buffer-local-value! (current-buffer) 'magit-buffer-diff-args value))
    (define (magit-buffer-diff-files)
      ;; Emacs's `defvar-local` is nil; the default answers Emacs's nil
      ;; as `#f`, because callers test it as a boolean ("are files
      ;; filtered?") - `'()` would be true and pass every filter test.
      (buffer-local-value (current-buffer) 'magit-buffer-diff-files #f))
    (define (set!magit-buffer-diff-files value)
      (set-buffer-local-value! (current-buffer) 'magit-buffer-diff-files value))
    (define (magit-buffer-diff-files-suspended)
      (buffer-local-value (current-buffer) 'magit-buffer-diff-files-suspended #f))
    (define (set!magit-buffer-diff-files-suspended value)
      (set-buffer-local-value! (current-buffer) 'magit-buffer-diff-files-suspended value))
    ;; "Preserve when refreshing status buffer" - the `permanent-local'
    ;; property Emacs puts on `magit-buffer-diff-files-suspended'
    ;; (`:988'). `kill-all-local-variables` honours it.

    ;; `magit-status.el' declares this defcustom; that library is not
    ;; ported yet, so its default lives here until it is (a named
    ;; placement departure). Its docstring is the one in
    ;; `magit-status.el:222'.
    (define-custom *magit-status-use-buffer-arguments* 'selected
      "Whether `magit-status' reuses arguments when the buffer already exists.
Valid values are `always', `selected', `current' and `never'."
      :group 'magit-status :type 'symbol)

    ;;----------------------------------------------------------------
    ;; Arguments - `magit-diff.el:992-1074'.
    ;;----------------------------------------------------------------

    ;; Prefix Classes (`:993-1000').

    (defclass magit-diff-prefix (transient-prefix)
      ((history-key :initform 'magit-diff)
       (major-mode  :initform 'magit-diff-mode)))

    (defclass magit-diff-refresh-prefix (magit-diff-prefix)
      ((history-key :initform 'magit-diff)
       (major-mode  :initform #f)))

    ;; Prefix Methods (`:1003-1028').

    (cl-defmethod transient-prefix-value ((obj magit-diff-prefix))
      ;; The infix arguments are the atoms; the files follow a "--".
      (let* ((args (cl-call-next-method obj))
             ;; Emacs's `(cdr (assoc "--" args))' is nil when the list
             ;; has no "--"; Scheme's `cdr' refuses #f.
             (files (assoc "--" args)))
        (list (seq-filter atom args)
              (and files (cdr files)))))

    (cl-defmethod transient-init-value ((obj magit-diff-prefix))
      (pcase-let ((`(,args ,files)
                   (magit-diff--get-value 'magit-diff-mode 'prefix)))
        (let ((file (and (not (eq? transient-current-command 'magit-dispatch))
                         (magit-file-relative-name))))
          (when file (set! files (list file))))
        (oset obj value (if files `(("--" ,@files) ,@args) args))))

    (cl-defmethod transient-init-value ((obj magit-diff-refresh-prefix))
      (oset obj value (if (%magit-nonnil (magit-buffer-diff-files))
                          `(("--" ,@(magit-buffer-diff-files))
                            ,@(magit-buffer-diff-args))
                          (magit-buffer-diff-args))))

    (cl-defmethod transient-set-value ((obj magit-diff-prefix))
      (magit-diff--set-value obj))

    (cl-defmethod transient-save-value ((obj magit-diff-prefix))
      (magit-diff--set-value obj 'save))

    ;; Argument Access (`:1030-1074').

    (define (magit-diff-arguments . mode-arg)
      ;; GNU Emacs's `magit-diff-arguments': "Return the current diff
      ;; arguments."
      (let ((mode (if (pair? mode-arg) (car mode-arg) #f)))
        (if (memq transient-current-command '(magit-diff magit-diff-refresh))
            (transient-args transient-current-command)
            (magit-diff--get-value (or mode 'magit-diff-mode) 'direct))))

    (define (magit-diff--get-value mode . use-buffer-arg)
      ;; GNU Emacs's `magit-diff--get-value'. The branch that reuses
      ;; another buffer's arguments is a `cond-let` *binding* clause:
      ;; no buffer means the clause's test is nil, and the next clause
      ;; is tried - which a plain `cond' arm answering #f would not do.
      (let ((use-buffer-args (if (pair? use-buffer-arg) (car use-buffer-arg) #f)))
        (set! use-buffer-args
              (cond ((eq? use-buffer-args 'prefix)
                     (magit-prefix-use-buffer-arguments))
                    ((eq? use-buffer-args 'status)
                     (*magit-status-use-buffer-arguments*))
                    ((or (eq? use-buffer-args 'direct) (not use-buffer-args))
                     (magit-direct-use-buffer-arguments))
                    ((memq use-buffer-args '(always selected current never))
                     use-buffer-args)
                    (else use-buffer-args)))
        (cond-let
         ;; The current (status/diff) buffer already has the right mode.
         ((and (memq use-buffer-args '(always selected current))
               (eq? (major-mode) mode))
          (list (magit-buffer-diff-args) (magit-buffer-diff-files)))
         ;; Another buffer of MODE has the arguments; reuse them. The
         ;; first binding is Emacs's `[_ (memq ...)]' - a test-only
         ;; binding - so 'never and 'current never ask for a buffer.
         (#(_ (memq use-buffer-args '(always selected)))
          #(buffer (magit-get-mode-buffer mode #f
                                          (eq? use-buffer-args 'selected)))
          (list (buffer-local-value buffer 'magit-buffer-diff-args '())
                (buffer-local-value buffer 'magit-buffer-diff-files '())))
         ;; A command-specific current value was recorded on the mode
         ;; symbol. `get' has no default argument, so a recorded nil and
         ;; an absent property are both false here (a named departure).
         ((get mode 'magit-diff-current-arguments)
          (list (get mode 'magit-diff-current-arguments) #f))
         ;; A saved value in the transient values file.
         (#(elt (assq (intern (%gformat #f "magit-diff:~a" mode))
                      (or transient-values '())))
          (list (cdr elt) #f))
         ;; The default recorded on the mode symbol.
         (#t
          (list (get mode 'magit-diff-default-arguments) #f)))))

    (define (%set-transient-value! key value)
      ;; Emacs's `(setf (alist-get KEY transient-values) VALUE)': an
      ;; existing cell's cdr is replaced, a missing one is prepended.
      ;; `transient-values` is another library's plain variable, and a
      ;; `set!` of an imported binding writes the one binding Guile's
      ;; module system shares.
      (let ((cell (assq key (or transient-values '()))))
        (if cell
            (set-cdr! cell value)
            (set! transient-values
                  (cons (cons key value) (or transient-values '()))))))

    (define (magit-diff--set-value obj . save-arg)
      ;; GNU Emacs's `magit-diff--set-value' (`:1058').
      (let* ((save (and (pair? save-arg) (car save-arg)))
             (obj (oref obj prototype))
             (mode (or (oref obj major-mode) (major-mode)))
             (key (intern (%gformat #f "magit-diff:~a" mode))))
        (pcase-let ((`(,args ,files) (transient-args (oref obj command))))
          (put mode 'magit-diff-current-arguments args)
          (when save
            (%set-transient-value! key args)
            (transient-save-values))
          (transient--history-push obj)
          (set!magit-buffer-diff-args args)
          (set!magit-buffer-diff-files files)
          (magit-refresh))))

    ;;----------------------------------------------------------------
    ;; Commands - the prefix commands (`magit-diff.el:1076-1148').
    ;;----------------------------------------------------------------

    ;; The infix group both prefixes share. Its entries name commands
    ;; defined below (and, for the toggles and actions, commands that
    ;; arrive with later tranches); a layout stores symbols and resolves
    ;; them when the menu is set up, as Emacs does.
    (transient-define-group magit-diff-infix-arguments
      #("Limit arguments"
        (magit:--)
        (magit-diff:--ignore-submodules)
        ("-b" "Ignore whitespace changes" ("-b" "--ignore-space-change"))
        ("-w" "Ignore all whitespace"     ("-w" "--ignore-all-space"))
        ("-D" "Omit preimage for deletes" ("-D" "--irreversible-delete")
         :level 5))
      #("Context arguments"
        (magit-diff:-U)
        ("-W" "Show surrounding functions" ("-W" "--function-context")))
      #("Tune arguments"
        (magit-diff:--diff-algorithm)
        (magit-diff:--diff-merges)
        (magit-diff:-M)
        (magit-diff:-C               :level 5)
        ("-H" "Detect copies if source unmodified" "--find-copies-harder"
         :level 5)
        (magit-diff:-R               :level 5)
        (magit-diff:--color-moved    :level 5)
        (magit-diff:--color-moved-ws :level 5)
        (magit-diff:--no-ext-diff)
        (magit-diff:--stat)
        (magit-diff:--show-signature)))

    (transient-define-prefix magit-diff ()
      "Show changes between different versions."
      :man-page "git-diff"
      :class 'magit-diff-prefix
      'magit-diff-infix-arguments
      #("Actions"
        #(("d" "Dwim"          magit-diff-dwim)
          ("r" "Diff range"    magit-diff-range)
          ("p" "Diff paths"    magit-diff-paths))
        #(("u" "Diff unstaged" magit-diff-unstaged)
          ("s" "Diff staged"   magit-diff-staged)
          ("w" "Diff worktree" magit-diff-working-tree))
        #(("c" "Show commit"   magit-show-commit)
          ("t" "Show stash"    magit-stash-show))))

    (transient-define-prefix magit-diff-refresh ()
      "Change the arguments used for the diff(s) in the current buffer."
      :man-page "git-diff"
      :class 'magit-diff-refresh-prefix
      'magit-diff-infix-arguments
      #(#("Refresh"
          ("g" "buffer"                   magit-diff-refresh)
          ("s" "buffer and set defaults"  transient-set-and-exit)
          ("w" "buffer and save defaults" transient-save-and-exit))
        #("Toggle"
          ("t" "hunk refinement"          magit-diff-toggle-refine-hunk)
          ("T" "hunk fontification"       magit-diff-toggle-fontify-hunk)
          ("F" "file filter"              magit-diff-toggle-file-filter)
          ("b" "buffer lock"              magit-toggle-buffer-lock
           :if-mode (magit-diff-mode magit-revision-mode magit-stash-mode)))
        #(:if-mode magit-diff-mode
          :description "Do"
          ("r" "switch range type"        magit-diff-switch-range-type)
          ("f" "flip revisions"           magit-diff-flip-revs)))
      (interactive)
      (when (derived-mode-p 'magit-merge-preview-mode)
        (user-error "Cannot use ~a in ~a" (*this-command*) (major-mode)))
      ;; Elisp's `if' takes any number of else forms; the `begin' is
      ;; the C's else list.
      (if (not (eq? transient-current-command 'magit-diff-refresh))
          (transient-setup 'magit-diff-refresh)
          (begin
            (pcase-let ((`(,args ,files) (magit-diff-arguments)))
              (set!magit-buffer-diff-args args)
              (set!magit-buffer-diff-files files))
            (magit-refresh))))

    ;;----------------------------------------------------------------
    ;; Commands - the infix arguments (`magit-diff.el:1149-1304').
    ;;
    ;; **The reader functions come before the argument definitions.**
    ;; Emacs writes `:reader #'magit-read-files' inside the macro call,
    ;; which stores a *symbol* and resolves it at call time; the port's
    ;; `:reader' is the procedure, so it must exist when the macro form
    ;; runs. A placement departure (the tree's define-key rule).
    ;;----------------------------------------------------------------

    (define (magit-read-files prompt initial-input history . list-fn-arg)
      ;; `magit-diff.el:1162'. The read is `crm.el`'s
      ;; `completing-read-multiple`, through magit-base.
      (let ((list-fn (if (pair? list-fn-arg) (car list-fn-arg) #f)))
        (magit-completing-read-multiple prompt
                                        (funcall (or list-fn magit-list-files))
                                        #f #f
                                        (or initial-input (magit-file-at-point))
                                        history)))

    (define (magit-read-similarity-index prompt initial-input history)
      "Read a similarity index.  See \"--find-renames\" in git-diff(1) manpage."
      ;; Guile's `catch' handler receives `(KEY . THROWN-VALUES)'; the
      ;; C's `(throw 'valid input)' is the value thrown.
      (catch 'valid
        (lambda ()
          (let loop ()
            (let ((input (read-from-minibuffer prompt initial-input
                                               #f #f history)))
              (if (string-match-p "\\`[0-9]+%?\\'" input)
                  (throw 'valid input)
                  ;; Emacs's `progn' arm of the `if'.
                  (begin
                    (message "Please enter a percentage ending in %%, %s"
                             "or a fraction, omitting the implied leading \"0.\"")
                    (sit-for 1)
                    (loop))))))
        (lambda (key . args) (car args))))

    (define (magit-diff-select-algorithm . _ignore)
      (magit-read-char-case #f #t
        (#\u "[u]nspecified" #f)
        (#\d "[d]efault"     "default")
        (#\m "[m]inimal"     "minimal")
        (#\p "[p]atience"    "patience")
        (#\h "[h]istogram"   "histogram")))

    (define (magit-diff-select-merges . _ignore)
      (magit-read-char-case #f #t
        (#\u "[u]nspecified"    #f)
        (#\o "[o]ff"            "off")
        (#\f "[f]irst-parent"   "first-parent")
        (#\c "[c]ombined"       "combined")
        (#\d "[d]ense-combined" "dense-combined")))

    (define (magit-diff-select-ignore-submodules . _ignored)
      (magit-read-char-case "Ignore submodules " #t
        (#\n "[n]one"      "none")
        (#\u "[u]ntracked" "untracked")
        (#\d "[d]irty"     "dirty")
        (#\a "[a]ll"       "all")))

    (define (magit-diff-select-color-moved-mode . _ignore)
      (magit-read-char-case "Color moved " #t
        (#\d "[d]efault" "default")
        (#\p "[p]lain"   "plain")
        (#\b "[b]locks"  "blocks")
        (#\z "[z]ebra"   "zebra")
        (#\Z "[Z] dimmed-zebra" "dimmed-zebra")))

    (define (magit-diff-select-color-moved-ws-mode . _ignore)
      (magit-read-char-case "Ignore whitespace " #t
        (#\i "[i]ndentation"  "allow-indentation-change")
        (#\e "[e]nd of line"  "ignore-space-at-eol")
        (#\s "[s]pace change" "ignore-space-change")
        (#\a "[a]ll space"    "ignore-all-space")
        (#\n "[n]o"           "no")))

    (define (magit-diff-argument-predicate)
      (or (eq? (oref (*transient--prefix*) command) 'magit-diff)
          (derived-mode-p 'magit-diff-mode)))

    (transient-define-argument magit:-- ()
      :description "Limit to files"
      :class 'transient-files
      :key "--"
      :argument "--"
      :prompt "Limit to file,s: "
      :reader magit-read-files
      :multi-value #t)

    (transient-define-argument magit-diff:-U ()
      :description "Context lines"
      :class 'transient-option
      :argument "-U"
      :reader transient-read-number-N0)

    (transient-define-argument magit-diff:-M ()
      :description "Detect renames"
      :class 'transient-option
      :argument "-M"
      :allow-empty #t
      :reader magit-read-similarity-index)

    (transient-define-argument magit-diff:-C ()
      :description "Detect copies"
      :class 'transient-option
      :argument "-C"
      :allow-empty #t
      :reader magit-read-similarity-index)

    (transient-define-argument magit-diff:--diff-algorithm ()
      :description "Diff algorithm"
      :class 'transient-option
      :key "-A"
      :argument "--diff-algorithm="
      :reader magit-diff-select-algorithm
      :always-read #t)

    (transient-define-argument magit-diff:--diff-merges ()
      :description "Diff merges"
      :class 'transient-option
      :key "-X"
      :argument "--diff-merges="
      :reader magit-diff-select-merges
      :always-read #t)

    (transient-define-argument magit-diff:--ignore-submodules ()
      :description "Ignore submodules"
      :class 'transient-option
      :key "-i"
      :argument "--ignore-submodules="
      :reader magit-diff-select-ignore-submodules)

    (transient-define-argument magit-diff:--color-moved ()
      :description "Color moved lines"
      :class 'transient-option
      :key "-m"
      :argument "--color-moved="
      :reader magit-diff-select-color-moved-mode)

    (transient-define-argument magit-diff:--color-moved-ws ()
      :description "Whitespace treatment for --color-moved"
      :class 'transient-option
      :key "=w"
      :argument "--color-moved-ws="
      :reader magit-diff-select-color-moved-ws-mode)

    (transient-define-argument magit-diff:-R ()
      :description "Reverse sides"
      :class 'transient-switch
      :argument "-R"
      :if 'magit-diff-argument-predicate)

    (transient-define-argument magit-diff:--no-ext-diff ()
      :description "Disallow external diff drivers"
      :class 'transient-switch
      :argument "--no-ext-diff"
      :key "-x")

    (transient-define-argument magit-diff:--stat ()
      :description "Show stats"
      :class 'transient-switch
      :argument "--stat"
      :key "-s"
      :if 'magit-diff-argument-predicate)

    (transient-define-argument magit-diff:--show-signature ()
      :description "Show signature"
      :class 'transient-switch
      :argument "--show-signature"
      :key "=g"
      :if 'magit-diff-argument-predicate)

    ;;----------------------------------------------------------------
    ;; Setup Commands (`magit-diff.el:1304-1569').
    ;;
    ;; Six of these commands call functions that live in libraries
    ;; above this one (magit-stash, magit-merge, magit-commit). As
    ;; magit-git does with its own declares, the port carries them as
    ;; parameters whose defaults signal; magit-all installs them.
    ;; `forge--pullreq-range' (forge) is carried as a signalling arm in
    ;; the one clause that names it.
    ;;----------------------------------------------------------------

    (define *magit-stash-show-function* (make-parameter #f))
    (define *magit-merge-in-progress-p-function* (make-parameter #f))
    (define *magit--merge-range-function* (make-parameter #f))
    (define *magit-commit-message-buffer-function* (make-parameter #f))
    (define *magit-commit-diff--show-function* (make-parameter #f))
    (define *magit-forge-pullreq-range-function* (make-parameter #f))

    (define-command (magit-diff-dwim . rest-arg)
      "Show changes for the thing at point.

For example, if point is on a commit, show the changes introduced by
that commit.  Likewise if point is on the section titled \"Unstaged
changes\", then show those changes in a separate buffer.  Generally
speaking, compare the thing at point with the most logical, trivial
and (in *any* situation) at least potentially useful other thing it
could be compared to.

When the region selects commits, then compare the two commits at
either end.  There are different ways two commits can be compared.
In the buffer showing the diff, you can control how the comparison,
is done, using \"D r\" and \"D f\".

This function does not always show the changes that you might want to
view in any given situation.  You can think of the changes being
shown as the smallest common denominator.  There is no AI involved.
If this command never does what you want, then ignore it, and instead
use the commands that allow you to explicitly specify what you need."
      (interactive (magit-diff-arguments))
      (let ((args (if (pair? rest-arg) (car rest-arg) #f))
            (files (if (and (pair? rest-arg) (pair? (cdr rest-arg)))
                       (cadr rest-arg)
                       #f))
            (section (magit-current-section)))
        ;; `(let ((default-directory default-directory)) ...)': the
        ;; buffer-local is rebound so the `setq' below is temporary.
        (call-with-buffer-local
         'default-directory (default-directory)
         (lambda ()
           (cond
            ((magit-section-match 'module section)
             (set!buffer-default-directory (current-buffer)
              (expand-file-name
               (file-name-as-directory (oref section value))))
             (magit-diff-range (oref section range)))
            (else
             (when (magit-section-match 'module-commit section)
               (set! args #f)
               (set! files #f)
               (set!buffer-default-directory (current-buffer)
                (expand-file-name
                 (file-name-as-directory
                  (magit-section-parent-value section)))))
             (let ((dwim (magit-diff--dwim)))
               (cond
                ((eq? dwim 'unmerged) (magit-diff-unmerged args files))
                ((eq? dwim 'unstaged) (magit-diff-unstaged args files))
                ((eq? dwim 'staged)
                 (let ((file (magit-file-at-point)))
                   (if (and file
                            (let ((status (magit-file-status file)))
                              (and (pair? status)
                                   (equal? (cddr (car status)) '(68 85)))))
                       ;; File was deleted by us and modified by them.
                       ;; Show the latter.
                       (magit-diff-unmerged args (list file))
                       (magit-diff-staged #f args files))))
                ((and (pair? dwim) (eq? (car dwim) 'stash))
                 (let ((f (*magit-stash-show-function*)))
                   (if f
                       (f (cdr dwim) args)
                       (error "magit-stash-show: load `(schemacs external magit magit-all)' first"))))
                ((and (pair? dwim) (eq? (car dwim) 'commit))
                 (magit-diff-range (format "%s^..%s" (cdr dwim) (cdr dwim))
                                   args files))
                ((string? dwim) (magit-diff-range dwim args files))
                (else (call-interactively magit-diff-range))))))))))

    (define (magit-diff--dwim)
      "Return information for performing DWIM diff.

The information can be in three forms:
1. TYPE
   A symbol describing a type of diff where no additional information
   is needed to generate the diff.  One of `staged', `unstaged',
   `unmerged', and `undefined'.
2. (TYPE . VALUE)
   Like #1 but the diff requires additional information, which is
   given by VALUE.  Currently, this includes `commit' and `stash',
   where VALUE is the given commit or stash, respectively.
3. RANGE
   A string indicating a diff range.

If no DWIM context is found, nil is returned."
      (cond-let
        (#(commits (magit-region-values '(commit branch) #t))
         (deactivate-mark)
         (concat (car (last commits)) ".." (car commits)))
        ((derived-mode-p 'magit-stash-mode)
         (cons 'commit
               (magit-section-case
                 (commit (oref it value))
                 (file (thread-first it (oref parent) (oref value)))
                 (hunk (thread-first it (oref parent) (oref parent) (oref value))))))
        ((magit-buffer-revision)
         (cons 'commit (magit-buffer-revision)))
        ((derived-mode-p 'magit-diff-mode)
         (pcase-exhaustive (magit-buffer-diff-type)
           ('committed (magit-buffer-diff-range))
           ((or 'unstaged 'staged 'undefined) (magit-buffer-diff-type))))
        ((magit-section-case
           ([* unstaged] 'unstaged)
           ([* staged] 'staged)
           (unmerged 'unmerged)
           (unpushed (magit-diff--range-to-endpoints (oref it value)))
           (unpulled (magit-diff--range-to-endpoints (oref it value)))
           (branch
            (cond-let
              #(#(current (magit-get-current-branch))
                #(atpoint (oref it value)))
              ((not (equal? atpoint current))
               (format "%s...%s" (or current "HEAD") atpoint))
              (#(upstream (magit-get-upstream-branch))
               (format "%s...%s" upstream current))
              ((magit-anything-modified-p) current)
              ((cons 'commit current))))
           (commit (cons 'commit (oref it value)))
           ([file commit] (cons 'commit (oref (oref it parent) value)))
           ([hunk file commit]
            (cons 'commit (oref (oref (oref it parent) parent) value)))
           (stash (cons 'stash (oref it value)))
           (pullreq
            (let ((f (*magit-forge-pullreq-range-function*)))
              (if f
                  (f (oref it value) #t)
                  (error "forge--pullreq-range: (schemacs external forge) is not ported"))))))))

    (define (magit-diff--range-to-endpoints range)
      (cond ((string-match "\\.\\.\\." range)
             (replace-match ".." #f #f range))
            ((string-match "\\.\\." range)
             (replace-match "..." #f #f range))
            (else range)))

    (define (magit-diff--region-range . rest-arg)
      (let ((interactive (if (pair? rest-arg) (car rest-arg) #f))
            (mbase (if (and (pair? rest-arg) (pair? (cdr rest-arg)))
                       (cadr rest-arg)
                       #f)))
        (and-let* ((commits (magit-region-values '(commit branch) #t))
                   (revA (car (last commits)))
                   (revB (car commits)))
          (when interactive
            (deactivate-mark))
          (if mbase
              (let ((base (magit-merge-base revA revB)))
                (cond
                 ((string=? (magit-rev-parse revA) base)
                  (format "%s..%s" revA revB))
                 ((string=? (magit-rev-parse revB) base)
                  (format "%s..%s" revB revA))
                 (interactive
                  (let ((main (magit-completing-read "View changes along"
                                                     (list revA revB)
                                                     #f #t #f #f revB)))
                    (format "%s...%s"
                            (if (string=? main revB) revA revB) main)))
                 (else (format "%s...%s" revA revB))))
              (format "%s..%s" revA revB)))))

    (define (magit-diff-read-range-or-commit prompt . rest-arg)
      "Read range or revision with special diff range treatment.
If MBASE is non-nil, prompt for which rev to place at the end of
a \"revA...revB\" range.  Otherwise, always construct
\"revA..revB\" range."
      (let ((secondary-default (if (pair? rest-arg) (car rest-arg) #f))
            (mbase (if (and (pair? rest-arg) (pair? (cdr rest-arg)))
                       (cadr rest-arg)
                       #f)))
        (or (magit-diff--region-range #t mbase)
            (let ((dwim (magit-diff--dwim)))
              (magit-read-range
               prompt
               (or (cond ((and (pair? dwim) (eq? (car dwim) 'commit))
                          (format "%s^..%s" (cdr dwim) (cdr dwim)))
                         ((string? dwim) dwim)
                         (else #f))
                   secondary-default
                   (magit-get-current-branch)))))))

    (define-command (magit-diff-range rev-or-range . rest-arg)
      "Show differences between two commits.

REV-OR-RANGE should be a range or a single revision.  If it is a
revision, then show changes in the working tree relative to that
revision.  If it is a range, but one side is omitted, then show
changes relative to `HEAD'.

If the region is active, use the revisions on the first and last
line of the region as the two sides of the range.  With a prefix
argument, instead of diffing the revisions, choose a revision to
view changes along, starting at the common ancestor of both
revisions (i.e., use a \"...\" range)."
      (interactive
       (cons (magit-diff-read-range-or-commit "Diff for range" #f
                                              (current-prefix-arg))
             (magit-diff-arguments)))
      (magit-diff-setup-buffer rev-or-range #f
                               (if (pair? rest-arg) (car rest-arg) #f)
                               (if (and (pair? rest-arg) (pair? (cdr rest-arg)))
                                   (cadr rest-arg)
                                   #f)
                               'committed))

    (define-command (magit-diff-working-tree . rest-arg)
      "Show changes between the current working tree and the `HEAD' commit.
With a prefix argument show changes between the working tree and
a commit read from the minibuffer."
      (interactive
       (cons (and (current-prefix-arg)
                  (magit-read-branch-or-commit "Diff working tree and commit"))
             (magit-diff-arguments)))
      (magit-diff-setup-buffer (or (if (pair? rest-arg) (car rest-arg) #f)
                                   "HEAD")
                               #f
                               (if (and (pair? rest-arg) (pair? (cdr rest-arg)))
                                   (cadr rest-arg)
                                   #f)
                               (if (and (pair? rest-arg) (pair? (cdr rest-arg))
                                        (pair? (cddr rest-arg)))
                                   (caddr rest-arg)
                                   #f)
                               'committed))

    (define-command (magit-diff-staged . rest-arg)
      "Show changes between the index and the `HEAD' commit.
With a prefix argument show changes between the index and
a commit read from the minibuffer."
      (interactive
       (cons (and (current-prefix-arg)
                  (magit-read-branch-or-commit "Diff index and commit"))
             (magit-diff-arguments)))
      (magit-diff-setup-buffer (if (pair? rest-arg) (car rest-arg) #f)
                               "--cached"
                               (if (and (pair? rest-arg) (pair? (cdr rest-arg)))
                                   (cadr rest-arg)
                                   #f)
                               (if (and (pair? rest-arg) (pair? (cdr rest-arg))
                                        (pair? (cddr rest-arg)))
                                   (caddr rest-arg)
                                   #f)
                               'staged))

    (define-command (magit-diff-unstaged . rest-arg)
      "Show changes between the working tree and the index."
      (interactive (magit-diff-arguments))
      (magit-diff-setup-buffer #f #f
                               (if (pair? rest-arg) (car rest-arg) #f)
                               (if (and (pair? rest-arg) (pair? (cdr rest-arg)))
                                   (cadr rest-arg)
                                   #f)
                               'unstaged))

    (define-command (magit-diff-unmerged . rest-arg)
      "Show changes that are being merged."
      (interactive (magit-diff-arguments))
      (let ((f (*magit-merge-in-progress-p-function*)))
        (unless (and f (f))
          (if f
              (user-error "No merge is in progress")
              (error "magit-merge-in-progress-p: load `(schemacs external magit magit-all)' first"))))
      (let ((g (*magit--merge-range-function*)))
        (magit-diff-setup-buffer (if g
                                     (g)
                                     (error "magit--merge-range: load `(schemacs external magit magit-all)' first"))
                                 #f
                                 (if (pair? rest-arg) (car rest-arg) #f)
                                 (if (and (pair? rest-arg) (pair? (cdr rest-arg)))
                                     (cadr rest-arg)
                                     #f)
                                 'committed)))

    (define-command (magit-diff-while-committing)
      "While committing, show the changes that are about to be committed.
While amending, invoking the command again toggles between
showing just the new changes or all the changes that will
be committed."
      (interactive)
      (let ((f (*magit-commit-message-buffer-function*)))
        (unless (and f (f))
          (if f
              (user-error "No commit in progress")
              (error "magit-commit-message-buffer: load `(schemacs external magit magit-all)' first"))))
      (let ((g (*magit-commit-diff--show-function*)))
        (if g
            (g)
            (error "magit-commit-diff--show: load `(schemacs external magit magit-all)' first"))))

    (define-command (magit-diff-buffer-file . rest-arg)
      "Show diff for the blob or file visited in the current buffer.

Limit the diff to the file or blob.

When the buffer visits a blob, then show the respective commit.
When the buffer visits a file, then show the differences between
`HEAD' and the working tree, or the index with a prefix argument."
      (interactive (list (current-prefix-arg)))
      (let ((unstaged-only (if (pair? rest-arg) (car rest-arg) #f))
            (file (magit-file-relative-name)))
        (if file
            ;; Emacs's `if' takes several else forms; the `begin' is
            ;; its else list.
            (if (magit-buffer-revision)
                (magit-show-commit (magit-buffer-revision)
                                   (car (magit-show-commit--arguments))
                                   (list file))
                (begin
                  (save-buffer)
                  (let ((line (line-number-at-pos))
                        (col (current-column)))
                    (with-current-buffer
                        (magit-diff-setup-buffer
                         (and (not unstaged-only)
                              (or (magit-get-current-branch) "HEAD"))
                         #f
                         (car (magit-diff-arguments))
                         (list file)
                         'unstaged
                         (*magit-diff-buffer-file-locked*))
                      (magit-diff--goto-file-position file line col)))))
            (user-error "Buffer isn't visiting a file"))))

    (define-command (magit-diff-paths a b)
      "Show changes between any two files on disk."
      (interactive (list (read-file-name "First file: " #f #f #t)
                         (read-file-name "Second file: " #f #f #t)))
      (magit-diff-setup-buffer #f "--no-index" #f
                               (list (magit-convert-filename-for-git
                                      (expand-file-name a))
                                     (magit-convert-filename-for-git
                                      (expand-file-name b)))
                               'undefined))

    (define-command (magit-show-commit--arguments)
      (let ((diff-args (magit-diff-arguments 'magit-revision-mode)))
        (list (car diff-args)
              (if (derived-mode-p 'magit-log-mode)
                  (and (or (*magit-revision-filter-files-on-follow*)
                           (not (member "--follow"
                                        (buffer-local-value (current-buffer)
                                                            'magit-buffer-log-args
                                                            '()))))
                       (buffer-local-value (current-buffer)
                                           'magit-buffer-log-files
                                           #f))
                  (cadr diff-args)))))

    (define-command (magit-show-commit rev . rest-arg)
      "Visit the revision at point in another buffer.

If there is no revision at point, or with a prefix argument, prompt
for a revision.

By default the same per-repository revision buffer is reused for all
revision.  When you want to display multiple revisions at the same
time, you can lock a revision buffer to its value, which prevents it
from being reused to display another revision.

Alternatively, you can use a dedicated buffer for every revision.
To do so, enable `magit-revision-use-dedicated-buffers', but only
after readings its docstring, to make sure you are can live with
the trade-offs."
      (interactive
       (let* ((mcommit (magit-section-value-if 'module-commit))
              (atpoint (or mcommit
                           (magit-thing-at-point 'git-revision #t)
                           (magit-branch-or-commit-at-point)))
              (pargs (magit-show-commit--arguments)))
         (list (or (and (not (current-prefix-arg)) atpoint)
                   (magit-read-branch-or-commit "Show commit" atpoint))
               (car pargs)
               (cadr pargs)
               (and mcommit
                    (magit-section-parent-value (magit-current-section))))))
      (let ((args (if (pair? rest-arg) (car rest-arg) #f))
            (files (if (and (pair? rest-arg) (pair? (cdr rest-arg)))
                       (cadr rest-arg)
                       #f))
            (module (if (and (pair? rest-arg) (pair? (cdr rest-arg))
                             (pair? (cddr rest-arg)))
                        (caddr rest-arg)
                        #f))
            (file (magit-file-relative-name)))
        (let ((line (and file (line-number-at-pos))))
          (magit-with-toplevel
            (when module
              (set!buffer-default-directory (current-buffer)
               (expand-file-name (file-name-as-directory module))))
            (unless (magit-commit-oid rev #t)
              (user-error "~a cannot be dereferenced as a commit" rev))
            (when file
              (save-buffer))
            (let ((buf (magit-revision-setup-buffer rev args files)))
              (when file
                (let ((newline (magit-diff-visit--offset line file "-R" rev))
                      (col (current-column)))
                  (with-current-buffer buf
                    (magit-diff--goto-file-position file newline col)))))))))

    (define-command (magit-show-commit-removing-file file . rest-arg)
      "Show the commit that removed FILE."
      (interactive
       (let* ((files (magit-removed-files))
              (default (magit-file-relative-name))
              (default (and default (member default files) default)))
         (list (magit-completing-read "Show commit removing file: "
                                      files #f #f #f #f default)
               (car (magit-show-commit--arguments)))))
      (let ((rev (magit-with-toplevel
                   (magit-git-string "log" "--format=%H" "--diff-filter=D"
                                     "--full-history" "-n" "1" "--" file))))
        (if rev
            (magit-show-commit rev (if (pair? rest-arg) (car rest-arg) #f))
            (error "~a has not been removed" file))))

    (define (magit-diff--locate-file-position file line column . rest-arg)
      (and-let*
          ((parent0 (if (pair? rest-arg) (car rest-arg) #f))
           (parent (cond ((eq? parent0 'unstaged)
                          (magit-get-section '((unstaged) (status))))
                         ((eq? parent0 'staged)
                          (magit-get-section '((staged) (status))))
                         ((not parent0)
                          (and (magit-file-section-p
                                (car (oref (magit-root-section) children)))
                               (magit-root-section)))
                         (else parent0)))
           (diff (cl-find-if (lambda (x) (equal? (oref x value) file))
                             (oref parent children)))
           (hunks (oref diff children)))
        (let ((hunk #f) (pos #f) (found #f) (hs hunks))
          (while-e (and (pair? hs)
                        (begin (set! hunk (car hs)) (set! hs (cdr hs)) #t)
                        (not pos))
            (let ((range (oref hunk to-range)))
              (when range
                (let* ((beg (car range))
                       (len (cadr range))
                       (end (+ beg len)))
                  (cond
                   ((> beg line)
                    (set! pos (oref diff start)))
                   ((<= beg line end)
                    (save-excursion
                      (goto-char (oref hunk content))
                      (let ((l beg))
                        (while-e (or (< l line)
                                     (char=? (char-after) #\-))
                          (unless (char=? (char-after) #\-)
                            (incf l))
                          (forward-line)))
                      (set! found (if (char=? (char-after) #\+) 'line 'hunk))
                      (forward-char (+ 1 column))
                      (set! pos (point))))
                   ((null? hs)
                    (set! pos (oref hunk start))))))))
          (and pos (list pos (or found file))))))

    (define (magit-diff--goto-file-position file line column . rest-arg)
      (let ((pos (magit-diff--locate-file-position file line column
                                                    (if (pair? rest-arg)
                                                        (car rest-arg)
                                                        #f))))
        (when pos
          (goto-char (car pos))
          (magit-section-reveal (magit-current-section)))))

    ;; `magit-diff-visit--offset' (`:2074') and `magit--diff-pair'
    ;; (`:2103') are `;;; Commands' members too, but they stand after
    ;; the Setting and Visit sections; they are carried here because the
    ;; `magit-show-commit' above reads them, and a placement note
    ;; beats a forward reference that has nothing to resolve to yet.

    (define (magit-diff-visit--offset line file . args)
      (let ((offset 0))
        (with-temp-buffer
          (magit-with-toplevel
            (cond ((stringp file)
                   (magit-git-insert "diff" args "--" file))
                  ((magit-git-version< "2.50"))
                  (else
                   (apply magit--diff-pair (current-buffer) file))))
          (catch 'found
            (lambda ()
              (while-e (re-search-forward
                      "^@@ -\\([0-9]+\\),\\([0-9]+\\) \\+\\([0-9]+\\),\\([0-9]+\\) @@.*\n"
                      #f #t)
                (let ((from-beg (string-to-number (match-string-no-properties 1)))
                      (from-len (string-to-number (match-string-no-properties 2)))
                      (to-len (string-to-number (match-string-no-properties 4))))
                  (if (<= from-beg line)
                      (if (< (+ from-beg from-len) line)
                          (incf offset (- to-len from-len))
                          (let ((rest (- line from-beg)))
                            (while-e (> rest 0)
                              (cond ((char=? (char-after) #\space) (decf rest))
                                    ((char=? (char-after) #\-)
                                     (decf offset)
                                     (decf rest))
                                    ((char=? (char-after) #\+) (incf offset)))
                              (forward-line))))
                      (throw 'found #f)))))
            (lambda (key . args) (car args))))
        (+ line offset)))

    (define (magit--diff-pair buffer a b . rest-arg)
      (with-temp-buffer
        (insert (format ":100644 100644 %s %s M\0%s\0" a b
                        (or (if (pair? rest-arg) (car rest-arg) #f) "blob")))
        (call-process-region (point-min) (point-max)
                             (magit-git-executable) #f buffer #f
                             "diff-pairs" "-z")))

    ;;----------------------------------------------------------------
    ;; Setting Commands (`magit-diff.el:1686-1841').
    ;;----------------------------------------------------------------

    (define-command (magit-diff-switch-range-type)
      "Convert diff range type.

Change \"revA..revB\" to \"revA...revB\", or vice versa."
      (interactive)
      (cond-e
       ((and (%magit-nonnil (magit-buffer-diff-range))
             (derived-mode-p 'magit-diff-mode)
             (string-match magit-range-re (magit-buffer-diff-range)))
        (let ((range (magit-buffer-diff-range)))
          (set!magit-buffer-diff-range
           ;; `(replace-match NEW t t STRING 2)' - the range's two
           ;; dots or three, chosen by the second group.
           (replace-match
            (if (string-equal (match-string-no-properties 2 range) "..")
                "..."
                "..")
            #t #t range 2)))
        (magit-refresh))
       (else (user-error "No range to change"))))

    (define-command (magit-diff-flip-revs)
      "Swap revisions in diff range.

Change \"revA..revB\" to \"revB..revA\"."
      (interactive)
      (cond-e
       ((and (%magit-nonnil (magit-buffer-diff-range))
             (derived-mode-p 'magit-diff-mode)
             (string-match magit-range-re (magit-buffer-diff-range)))
        (let ((range (magit-buffer-diff-range)))
          (set!magit-buffer-diff-range
           (concat (match-string-no-properties 3 range)
                   (match-string-no-properties 2 range)
                   (match-string-no-properties 1 range))))
        (magit-refresh))
       (else (user-error "No range to swap"))))

    (define-command (magit-diff-toggle-file-filter)
      "Toggle the file restriction of the current buffer's diffs.
If the current buffer's mode is derived from `magit-log-mode',
toggle the file restriction in the repository's revision buffer
instead."
      (interactive)
      (cl-flet ((toggle ()
                  (if (or (%magit-nonnil (magit-buffer-diff-files))
                          (%magit-nonnil (magit-buffer-diff-files-suspended)))
                      ;; Emacs's `cl-rotatef' over the two variables.
                      ;; The tree's places are the two buffer-local
                      ;; accessor pairs, which `set!' cannot swap (a
                      ;; `set!' of an imported binding only shadows it
                      ;; in this module), so the parallel assignment
                      ;; is written out with a temporary each.
                      (let ((files (magit-buffer-diff-files))
                            (suspended (magit-buffer-diff-files-suspended)))
                        (set!magit-buffer-diff-files suspended)
                        (set!magit-buffer-diff-files-suspended files)
                        #f)
                      (set!magit-buffer-diff-files
                       (transient-infix-read 'magit:--)))
                  (magit-refresh)))
        (cond
         ((derived-mode-p 'magit-log-mode
                          'magit-cherry-mode
                          'magit-reflog-mode)
          (if-let ((buffer (magit-get-mode-buffer 'magit-revision-mode)))
                 (with-current-buffer buffer (toggle))
                 (message "No revision buffer")))
         ((local-variable-p 'magit-buffer-diff-files)
          (toggle))
         (else (user-error "Cannot toggle file filter in this buffer")))))

    (define-command (magit-diff-less-context count)
      "Decrease the context for diff hunks by COUNT lines."
      (interactive "p")
      (magit-diff-set-context (llama max 0 (- (or % 0) count))))

    (define-command (magit-diff-more-context count)
      "Increase the context for diff hunks by COUNT lines."
      (interactive "p")
      (magit-diff-set-context (llama + (or % 0) count)))

    (define-command (magit-diff-default-context)
      "Reset context for diff hunks to the default height."
      (interactive)
      (magit-diff-set-context ignore))

    (define (magit-diff-set-context fn)
      (when (derived-mode-p 'magit-merge-preview-mode)
        (user-error "Cannot use ~a in ~a" (*this-command*) (major-mode)))
      ;; Emacs's `if-let' with the `and' inside: the second binding's
      ;; test is `(and arg (match-str 1 arg))'.
      (let* ((context (magit-get "diff.context"))
             (def (if (%magit-nonnil context)
                      (string-to-number context)
                      3))
             (val (magit-buffer-diff-args))
             (arg (seq-find (llama string-match "^-U\\([0-9]+\\)?$" %)
                            val))
             (str (and arg (match-string-no-properties 1 arg)))
             (num (if (%magit-nonnil str)
                      (string-to-number str)
                      def))
             (val (delete arg val))
             (num (funcall fn num))
             (arg (and num (not (= num def)) (format "-U%d" num)))
             (val (if arg (cons arg val) val)))
        (set!magit-buffer-diff-args val))
      (magit-refresh))

    (define (magit-diff-get-context)
      (string-to-number
       (or (seq-some (llama and (string-match "\\`-U\\([0-9]+\\)?\\'" %)
                            (match-string-no-properties 1 %))
                     (magit-buffer-diff-args))
           (magit-get "diff.context")
           "3")))

    (define (magit-diff-context-p)
      (if-let ((arg (seq-find (llama string-match "^-U\\([0-9]+\\)$" %)
                              (magit-buffer-diff-args))))
             (not (string-equal arg "-U0"))
             #t))

    (define (magit-diff-ignore-any-space-p)
      (seq-some (llama member % (magit-buffer-diff-args))
                '("--ignore-cr-at-eol"
                  "--ignore-space-at-eol"
                  "--ignore-space-change" "-b"
                  "--ignore-all-space" "-w"
                  "--ignore-blank-space")))

    (define-command (magit-diff-toggle-refine-hunk . style-arg)
      "Turn hunk refinement on or off, or switch refinement method.

If hunk refinement is currently on, then turn off hunk refinement.
If hunk refinement is off, then turn on immediate hunk refinement.

With a prefix argument, an alternative refinement method comes into
play.  When using that method, mode hunks are not refined immediately,
instead each hunk is refined once it is selected, and then stays refined
until the next refresh of the buffer.  If hunk refinement is currently
on, then toggle between refining all hunks up front or only once they
are selected.  If hunk refinement is off, then turn on hunk refinement,
using the eventual refinement method.

Customize option `magit-diff-refine-hunk' to change the default method."
      (interactive "P")
      (let ((style (and (pair? style-arg) (car style-arg))))
        (set!magit-diff-refine-hunk
         (if style
             (if (eq? (magit-diff-refine-hunk) #t) 'all #t)
             (if (%magit-nonnil (magit-diff-refine-hunk)) #f 'all))))
      (magit-diff-update-hunk-refinement))

    (define-command (magit-diff-toggle-fontify-hunk . style-arg)
      "Turn hunk fontification on or off, or switch fontification method.

If hunk fontification is currently on, then turn off hunk fontification.
If hunk fontification is off, then turn on immediate hunk fontification.

With a prefix argument, an alternative fontification method comes into
play.  When using that method, mode hunks are not refined immediately,
instead each hunk is refined once it is selected, and then stays refined
until the next refresh of the buffer.  If hunk fontification is currently
on, then toggle between refining all hunks up front or only once they
are selected.  If hunk fontification is off, then turn on fontification,
using the eventual fontification method.

Customize option `magit-diff-fontify-hunk' to change the default method."
      (interactive "P")
      (let ((style (and (pair? style-arg) (car style-arg))))
        (set!magit-diff-fontify-hunk
         (if style
             (if (eq? (magit-diff-fontify-hunk) #t) 'all #t)
             (if (%magit-nonnil (magit-diff-fontify-hunk)) #f 'all))))
      (magit-diff--update-hunk-syntax))


    ;;----------------------------------------------------------------
    ;; Hunk Paint (`magit-diff.el:3684-3919').
    ;;
    ;; Carried here, before `;;; Diff Information' and the Visit
    ;; Commands, because the Setting Commands' two toggles call the
    ;; refinement and syntax updates. Emacs has the section after both,
    ;; and this tree's compiler resolves the whole module, so the
    ;; ordering is for a reader rather than for the compiler.
    ;;----------------------------------------------------------------

    ;;--------------------------------------------------------------
    ;; Paint - `magit-diff.el:3685-3766'.
    ;;--------------------------------------------------------------

    ;; The C's `magit-diff--tab-width-cache' (`:3731') is a defvar
    ;; `setf`-ed through `(alist-get FILE CACHE nil nil #'equal)'. There
    ;; is no `setf` here, so the same table is kept by hand: a keyed
    ;; cons is replaced in place or pushed.
    (define magit-diff--tab-width-cache '())
    (define (%magit-diff-tab-width-cache-set! file value)
      (let ((cell (assoc file magit-diff--tab-width-cache)))
        (if cell
            (set-cdr! cell value)
            (set! magit-diff--tab-width-cache
                  (cons (cons file value) magit-diff--tab-width-cache))))
      value)

    (define (magit-diff-tab-width file)
      (cond-let
        ((not (%magit-nonnil (*magit-diff-adjust-tab-width*)))
         (*tab-width*))
        #(#(file (expand-file-name file)))
        ((and$ (find-buffer-visiting file)
               (%magit-diff-tab-width-cache-set!
                file (buffer-local-value $ 'tab-width (*tab-width*)))))
        ((and$ (assoc file magit-diff--tab-width-cache)
               (or (cdr $) (*tab-width*))))
        ((or (eq? (*magit-diff-adjust-tab-width*) 'always)
             (and (number? (*magit-diff-adjust-tab-width*))
                  (>= (*magit-diff-adjust-tab-width*)
                      (nth 7 (file-attributes file)))))
         (let* ((buf (find-file-noselect file))
                (val (buffer-local-value buf 'tab-width (*tab-width*))))
           (kill-buffer buf)
           (%magit-diff-tab-width-cache-set! file val)))
        ;; The buffer is too large.  Don't check size again.
        (#t (%magit-diff-tab-width-cache-set! file #f) (*tab-width*))))

    (define (magit-diff-paint-tab merging width)
      (save-excursion
        (forward-char (if (%magit-nonnil merging) 2 1))
        (while-e (char=? (char-after) #\tab)
          (put-text-property (point) (+ (point) 1)
                             'display (list 'space ':width width))
          (forward-char))))

    (define (magit-diff-paint-whitespace merging line-type diff-type)
      (when (and (%magit-nonnil (*magit-diff-paint-whitespace*))
                 (or (not (memq (*magit-diff-paint-whitespace*)
                                '(uncommitted status)))
                     (memq diff-type '(staged unstaged)))
                 ;; `(cl-case line-type (added t) (removed ...)
                 ;; (context ...))'.
                 (cond ((eq? line-type 'added) #t)
                       ((eq? line-type 'removed)
                        (memq (*magit-diff-paint-whitespace-lines*)
                              '(all both)))
                       ((eq? line-type 'context)
                        (memq (*magit-diff-paint-whitespace-lines*) '(all)))))
        (let ((prefix (if (%magit-nonnil merging)
                          "^[-\\+ ]\\{2\\}"
                          "^[-\\+ ]"))
              (indent
               (if (local-variable-p 'magit-diff-highlight-indentation
                                     (current-buffer))
                   (magit-diff-highlight-indentation)
                   (set!magit-diff-highlight-indentation
                    (cdr-safe (seq-find
                          (llama string-match-p (car %) (default-directory))
                          ;; `(default-value
                          ;; 'magit-diff-highlight-indentation)' is the
                          ;; parameter itself here: an accessor pair's
                          ;; global value is the parameter. Its default is
                          ;; nil - `#f` here, and `nreverse` refuses it,
                          ;; where Elisp's `(nreverse nil)` is nil.
                          (let ((value (*magit-diff-highlight-indentation*)))
                            (nreverse (if (%magit-nonnil value) value '())))))))))
          (when (and (%magit-nonnil (*magit-diff-highlight-trailing*))
                     (looking-at (concat prefix ".*?\\([ \t]+\\)\\r?$")))
            (let ((ov (make-overlay (match-beginning 1) (match-end 1) #f #t)))
              (overlay-put ov 'font-lock-face 'magit-diff-whitespace-warning)
              (overlay-put ov 'priority 2)
              (overlay-put ov 'evaporate #t)))
          (when (or (and (eq? indent 'tabs)
                         (looking-at (concat prefix "\\( *\t[ \t]*\\)")))
                    (and (number? indent)
                         ;; Guile's `format` takes `~a`; the C's
                         ;; `(format "%s\\([ \t]* \\{%s,\\}[ \t]*\\)" ...)`
                         ;; is the Emacs format string unchanged - this
                         ;; file's `format` is `editfns`'s, Emacs's.
                         (looking-at (format "%s\\([ \t]* \\{%s,\\}[ \t]*\\)"
                                             prefix indent))))
            (let ((ov (make-overlay (match-beginning 1) (match-end 1) #f #t)))
              (overlay-put ov 'font-lock-face 'magit-diff-whitespace-warning)
              (overlay-put ov 'priority 2)
              (overlay-put ov 'evaporate #t))))))

    ;; Emacs's section opens with this method; here it follows the
    ;; helpers it calls.
    (cl-defmethod magit-section-paint ((section magit-hunk-section) highlight)
      (unless (%magit-nonnil (*magit-diff-highlight-hunk-body*))
        (set! highlight #f))
      (let ((end (oref section end))
            (merging (looking-at "@@@"))
            (diff-type (magit-diff-type))
            (sign-face-side #f)
            (line-face-side #f)
            (tab-width (magit-diff-tab-width
                        (magit-section-parent-value section))))
        (forward-line)
        (while-e (< (point) (%pos end))
          (let ((bol (point))
                (eol (pos-eol))
                (sign-face #f)
                (line-face #f))
            (when (and (%magit-nonnil (*magit-diff-hide-trailing-cr-characters*))
                       (char-equal #\return (char-before eol)))
              (put-text-property (- eol 1) eol 'invisible #t))
            (cond
             ((looking-at "^\\+\\+?\\([<=|>]\\)\\{7\\}")
              (let ((sign (match-string-no-properties 1)))
                (set! line-face
                      (cond ((equal? sign "<") 'magit-diff-our-heading)
                            ((equal? sign "|") 'magit-diff-base-heading)
                            ((equal? sign "=") 'magit-diff-their-heading)
                            ((equal? sign ">") 'magit-diff-their-heading)))
                (set! sign-face-side
                      (cond ((equal? sign "<") 'magit-diff-our-indicator)
                            ((equal? sign "|") 'magit-diff-base-indicator)
                            ((equal? sign "=") 'magit-diff-their-indicator)
                            ((equal? sign ">") #f)))
                ;; `(pcase (list (match-str 1) highlight) ...)'; the
                ;; `">"' rows answer nil either way.
                (set! line-face-side
                      (cond ((and (equal? sign "<")
                                  (not (%magit-nonnil highlight)))
                             'magit-diff-our)
                            ((and (equal? sign "<")
                                  (%magit-nonnil highlight))
                             'magit-diff-our-highlight)
                            ((and (equal? sign "|")
                                  (not (%magit-nonnil highlight)))
                             'magit-diff-base)
                            ((and (equal? sign "|")
                                  (%magit-nonnil highlight))
                             'magit-diff-base-highlight)
                            ((and (equal? sign "=")
                                  (not (%magit-nonnil highlight)))
                             'magit-diff-their)
                            ((and (equal? sign "=")
                                  (%magit-nonnil highlight))
                             'magit-diff-their-highlight)
                            (else #f)))))
             ((looking-at (if (%magit-nonnil merging)
                              "^\\(\\+\\| \\+\\)"
                              "^\\+"))
              (magit-diff-paint-tab merging tab-width)
              (magit-diff-paint-whitespace merging 'added diff-type)
              (cond ((%magit-nonnil line-face-side)
                     (set! sign-face sign-face-side)
                     (set! line-face line-face-side))
                    (else
                     (set! sign-face 'magit-diff-added-indicator)
                     (set! line-face (if (%magit-nonnil highlight)
                                         'magit-diff-added-highlight
                                         'magit-diff-added)))))
             ((looking-at (if (%magit-nonnil merging)
                              "^\\(-\\| -\\)"
                              "^-"))
              (magit-diff-paint-tab merging tab-width)
              (magit-diff-paint-whitespace merging 'removed diff-type)
              (set! sign-face 'magit-diff-removed-indicator)
              (set! line-face (if (%magit-nonnil highlight)
                                  'magit-diff-removed-highlight
                                  'magit-diff-removed)))
             (else
              (magit-diff-paint-tab merging tab-width)
              (magit-diff-paint-whitespace merging 'context diff-type)
              (set! line-face (if (%magit-nonnil highlight)
                                  'magit-diff-context-highlight
                                  'magit-diff-context))))
            (put-text-property bol (+ eol 1) 'font-lock-face line-face)
            (when (and (%magit-nonnil sign-face)
                       (%magit-nonnil (*magit-diff-use-indicator-faces*)))
              (magit--add-face-text-property
               bol (+ bol (if (%magit-nonnil merging) 2 1)) sign-face)))
          (forward-line)))
      (unless (magit--meta-hunk-p section)
        (when (eq? (magit-diff-fontify-hunk) 'all)
          (magit-diff--update-hunk-syntax section))
        (when (eq? (magit-diff-refine-hunk) 'all)
          (magit-diff-update-hunk-refinement section)))
      (oset section painted (if (%magit-nonnil highlight) 'highlight 'plain)))

    ;;--------------------------------------------------------------
    ;; Refinement and Syntax - `magit-diff.el:3835-3919'.
    ;;--------------------------------------------------------------

    ;; `smerge-mode.el''s defcustom (`:946'), whose home library is not
    ;; ported: `diff-mode.el''s `diff-refine-hunk' reads it, and the
    ;; refinement below binds it. A placement departure; it moves to
    ;; smerge-mode.scm when smerge lands.
    (define-custom *smerge-refine-ignore-whitespace* #t
      "If non-nil, `smerge-refine' should try to ignore change in whitespace."
      :type 'boolean
      :version "29.1"
      :group 'diff)

    ;; `diff-mode.el''s `diff-hunk-header-re-unified' (`:519'), a
    ;; placement departure: diff-mode is not ported, and magit-apply's
    ;; hunk-new-start adjustment reads it. It moves home when
    ;; diff-mode.scm lands.
    (define diff-hunk-header-re-unified
      "^@@ -\\([0-9]+\\)\\(?:,\\([0-9]+\\)\\)? \\+\\([0-9]+\\)\\(?:,\\([0-9]+\\)\\)? @@")

    ;; `diff-mode.el''s `diff-refine-hunk' - the command that computes a
    ;; hunk's word-level differences - and its `diff-hunk-text' and
    ;; `diff-syntax-fontify-props', which the syntax pass below uses.
    ;; diff-mode.el is not ported, so they arrive through seams; the port
    ;; installs them when it lands.
    (define *diff-refine-hunk-function* (make-parameter #f))
    (define *diff-hunk-text-function* (make-parameter #f))
    (define *diff-syntax-fontify-props-function* (make-parameter #f))

    (cl-defmethod magit-section--refine ((section magit-hunk-section))
      (unless (magit--meta-hunk-p section)
        (when (eq? (magit-diff-fontify-hunk) #t)
          (magit-diff--update-hunk-syntax section))
        (when (eq? (magit-diff-refine-hunk) #t)
          (magit-diff-update-hunk-refinement section))))

    (define (magit-diff-update-hunk-refinement . args)
      ;; Emacs's `pcase' over `(list magit-diff-refine-hunk (oref
      ;; section refined) (eq section (magit-current-section)))' is a
      ;; `cond' here, clause for clause: the two patterns are
      ;; `` `(all nil ,_)'' / `` `(t nil t)'' and the pair `` `(nil t
      ;; ,_)'' / `'(t t nil)''. Inside a backquote's list `t'/`nil' are
      ;; literal, so `all' and `t' are compared with `eq' and nil is a
      ;; nil test (two nils here).
      (let ((section (and (pair? args) (car args)))
            (allow-remove (and (pair? args) (pair? (cdr args)) (cadr args))))
        (if section
            (unless (oref section hidden)
              (let ((refine (magit-diff-refine-hunk))
                    (refined (oref section refined))
                    (current (eq? section (magit-current-section))))
                (cond
                 ((or (and (eq? refine 'all) (not (%magit-nonnil refined)))
                      (and (eq? refine #t) (not (%magit-nonnil refined))
                           current))
                  (oset section refined #t)
                  (save-excursion
                    (goto-char (oref section start))
                    ;; `diff-refine-hunk' does not handle combined
                    ;; diffs.
                    (unless (looking-at "@@@")
                      (parameterize
                          ((*smerge-refine-ignore-whitespace*
                            (*magit-diff-refine-ignore-whitespace*))
                           ;; Avoid fsyncing many small temp files.
                           (*write-region-inhibit-fsync* #t))
                        (let ((refine-hunk (*diff-refine-hunk-function*)))
                          (if refine-hunk
                              (refine-hunk)
                              (error "diff-refine-hunk: (schemacs vc diff-mode) is not ported")))))))
                 ((and allow-remove
                       (or (and (not (%magit-nonnil refine))
                                (%magit-nonnil refined))
                           (and (eq? refine #t) (%magit-nonnil refined)
                                (not current))))
                  (oset section refined #f)
                  (remove-overlays (oref section start)
                                   (oref section end)
                                   'diff-mode 'fine)))))
            (let update ((section (magit-root-section)))
              (if (magit-section-match 'hunk section)
                  (magit-diff-update-hunk-refinement section #t)
                  (dolist (child (oref section children))
                    (update child)))))))

    (define (magit-diff--update-hunk-syntax . hunk-arg)
      ;; `magit-diff.el:3875'. Walk the hunk's lines from CONTENT to
      ;; END; a `-' line takes the old side's face list, a `+' line the
      ;; new side's, a context line pops both; each `(BEG END FACE)'
      ;; makes an evaporating overlay with that face.
      (let ((hunk (and (pair? hunk-arg) (car hunk-arg))))
        (if hunk
            (let ((fontified (oref hunk fontified))
                  (content (oref hunk content))
                  (end (oref hunk end)))
              (unless (%magit-nonnil fontified)
                (oset hunk fontified #t)
                (save-excursion
                  (goto-char content)
                  (let* ((sides (magit-diff-visit--sides))
                         (old (apply magit-diff--get-hunk-syntax hunk 'old
                                     (car sides)))
                         (new (apply magit-diff--get-hunk-syntax hunk 'new
                                     (cadr sides))))
                    (while-e (< (point) (%pos end))
                      (let ((faces (cond ((char=? (char-after) #\-)
                                          (prog1 (car-safe old) (set! old (cdr-safe old))))
                                         ((char=? (char-after) #\+)
                                          (prog1 (car-safe new) (set! new (cdr-safe new))))
                                         ((char=? (char-after) #\space)
                                          (set! old (cdr-safe old))
                                          (set! new (cdr-safe new))
                                          #f)
                                         (else #f))))
                        ;; `pcase-dolist' over the faces `(BEG END FACE)'
                        ;; rows the line's character answered with.
                        (dolist (fe faces)
                          (let ((o (make-overlay (+ (point) 1 (car fe))
                                                 (+ (point) 1 (cadr fe))
                                                 #f #t)))
                            (overlay-put o 'evaporate #t)
                            (overlay-put o 'face (caddr fe)))))
                      (forward-line 1))))))
            (let update ((section (magit-root-section)))
              (if (magit-section-match 'hunk section)
                  (unless (magit--meta-hunk-p section)
                    (magit-diff--update-hunk-syntax section))
                  (dolist (child (oref section children))
                    (update child)))))))

    (define (magit-diff--get-hunk-syntax hunk side rev file)
      (let ((args (magit-diff--get-hunk-text hunk (eq? side 'old))))
        ;; `(unless (listp (car (cadr args))) ...)': a list (the
        ;; unmerged case, `TODO Support unmerged changes') stops here.
        (let ((car-of (car-safe (car-safe (cadr args)))))
          (unless (or (not car-of) (pair? car-of))
            (with-current-buffer (%magit-find-file-noselect rev file #t #t)
              (save-excursion
                (let ((f (*diff-syntax-fontify-props-function*)))
                  (if f
                      (apply f #f args)
                      (error "diff-syntax-fontify-props: (schemacs vc diff-mode) is not ported")))))))))

    (define (magit-diff--get-hunk-text hunk from)
      (let* ((start (oref hunk start))
             (end (oref hunk end))
             (range (if (%magit-nonnil from)
                        (oref hunk from-range)
                        (oref hunk to-range)))
             (line (car-safe range))
             (lines (car-safe (cdr-safe range))))
        ;; `(with-demoted-errors "Error getting hunk text: %S" ...)' -
        ;; a demoted error answers nil.
        (guard (e (else #f))
          (list (string-trim-right
                 (let ((f (*diff-hunk-text-function*)))
                   (if f
                       (f (buffer-substring-no-properties start end)
                          (not (%magit-nonnil from)) #f)
                       (error "diff-hunk-text: (schemacs vc diff-mode) is not ported"))))
                (list line lines)))))

    ;;----------------------------------------------------------------
    ;; Hunk Region (`magit-diff.el:3920-4000').
    ;;----------------------------------------------------------------

    (define (magit-diff-hunk-region-beginning)
      (magit--bol-position (region-beginning)))

    (define (magit-diff-hunk-region-end)
      (magit--eol-position (region-end)))

    (define (magit-diff-update-hunk-region section)
      "Highlight the hunk-internal region if any."
      (when (and (eq? (oref section type) 'hunk)
                 (eq? (magit-diff-scope section #t) 'region))
        (magit-diff--make-hunk-overlay
         (oref section start)
         (- (%pos (oref section content)) 1)
         'font-lock-face 'magit-diff-lines-heading
         'display (magit-diff-hunk-region-header section)
         'after-string (magit-diff--hunk-after-string 'magit-diff-lines-heading))
        (run-hook-with-args (magit-diff-highlight-hunk-region-functions)
                            section)
        #t))

    (define (magit-diff-highlight-hunk-region-dim-outside section)
      "Dim the parts of the hunk that are outside the hunk-internal region.
This is done by using the same foreground and background color
for added and removed lines as for context lines."
      (let* ((base (if (%magit-nonnil (*magit-diff-highlight-hunk-body*))
                       'magit-diff-context-highlight
                       'magit-diff-context))
             (face (if (%magit-nonnil (*magit-diff-unmarked-lines-keep-foreground*))
                       ;; The C's `` `(:extend t :background ,(face-attribute
                       ;; face :background))''.
                       (list ':extend #t ':background
                             (face-attribute base ':background))
                       base)))
        (magit-diff--make-hunk-overlay (oref section content)
                                       (magit-diff-hunk-region-beginning)
                                       'font-lock-face face
                                       'priority 2)
        (magit-diff--make-hunk-overlay (+ 1 (magit-diff-hunk-region-end))
                                       (oref section end)
                                       'font-lock-face face
                                       'priority 2)))

    (define (magit-diff-highlight-hunk-region-using-face _section)
      "Highlight the hunk-internal region by making it bold.
Or rather highlight using the face `magit-diff-hunk-region', though
changing only the `:weight' and/or `:slant' is recommended for that
face."
      (magit-diff--make-hunk-overlay (magit-diff-hunk-region-beginning)
                                     (+ 1 (magit-diff-hunk-region-end))
                                     'font-lock-face 'magit-diff-hunk-region))

    (define (magit-diff-highlight-hunk-region-using-overlays section)
      "Emphasize the hunk-internal region using delimiting horizontal lines.
This is implemented as single-pixel newlines places inside overlays."
      (if (*window-system*)
          (let ((beg (magit-diff-hunk-region-beginning))
                (end (magit-diff-hunk-region-end))
                (str (propertize
                      (concat (propertize " " 'display '(space :height (1)))
                              (propertize "\n" 'line-height #t))
                      'font-lock-face 'magit-diff-lines-boundary)))
            (magit-diff--make-hunk-overlay beg (+ beg 1) 'before-string str)
            (magit-diff--make-hunk-overlay end (+ end 1) 'after-string str))
          (magit-diff-highlight-hunk-region-using-face section)))

    (define (magit-diff-highlight-hunk-region-using-underline section)
      "Emphasize the hunk-internal region using delimiting horizontal lines.
This is implemented by overlining and underlining the first and
last (visual) lines of the region."
      (if (*window-system*)
          (let* ((beg (magit-diff-hunk-region-beginning))
                 (end (magit-diff-hunk-region-end))
                 (beg-eol (save-excursion (goto-char beg)
                                          (end-of-visual-line 1)
                                          (point)))
                 (end-bol (save-excursion (goto-char end)
                                          (beginning-of-visual-line 1)
                                          (point)))
                 (color (face-background 'magit-diff-lines-boundary #f #t)))
            ;; The C's `cl-flet' with a rest argument; a `cl-flet'
            ;; binding is a proper list here, so a `letrec'.
            (letrec ((ln (lambda (b e . face)
                           (magit-diff--make-hunk-overlay
                            b e 'font-lock-face face 'after-string
                            (magit-diff--hunk-after-string face)))))
              (if (= beg end-bol)
                  (ln beg beg-eol ':overline color ':underline color)
                  (begin
                    (ln beg beg-eol ':overline color)
                    (ln end-bol end ':underline color)))))
          (magit-diff-highlight-hunk-region-using-face section)))

    (define (magit-diff--make-hunk-overlay start end . args)
      (let ((ov (make-overlay start end #f #t)))
        (overlay-put ov 'evaporate #t)
        (while-e (pair? args)
          (overlay-put ov (pop args) (pop args)))
        (set!magit-section--region-overlays
         (cons ov (magit-section--region-overlays)))
        ov))

    (define (magit-diff--hunk-after-string face)
      (propertize " "
                  'font-lock-face face
                  'display (list 'space ':align-to
                                 (list '+ (cons 0 'right)
                                       (min (window-hscroll (selected-window))
                                            (- (pos-eol) (pos-bol)))))
                  ;; This prevents the cursor from being rendered at the
                  ;; edge of the window.
                  'cursor #t))

    ;; The standard is installed here, with the three functions defined
    ;; above; the early declaration answers `'()` until this point
    ;; because a `define-custom` evaluates STANDARD when it runs (the
    ;; file header's note). The docstring lives on that one declaration.
    (magit-diff-highlight-hunk-region-functions
     (list magit-diff-highlight-hunk-region-dim-outside
           magit-diff-highlight-hunk-region-using-overlays
           magit-diff-highlight-hunk-region-using-underline))

    ;;----------------------------------------------------------------
    ;; Utilities (`magit-diff.el:4002-4030').
    ;;----------------------------------------------------------------

    (define (magit-diff-inside-hunk-body-p)
      "Return t if point is inside the body of a hunk."
      (and-let* ((section (magit-current-section))
                 (_ (cl-typep section 'magit-hunk-section))
                 (content (oref section content)))
        (> (magit-point) (%pos content))))

    (define (magit-diff--combined-p section)
      (cl-assert (cl-typep section 'magit-file-section) #f)
      (string-match-p "\\`diff --\\(combined\\|cc\\)" (oref section value)))

    ;;----------------------------------------------------------------
    ;; Diff Extract (`magit-diff.el:4032-4140').
    ;;----------------------------------------------------------------

    ;; `diff-mode.el''s `diff-fixup-modifs', the third seam into that
    ;; library (with `diff-refine-hunk' and `diff-hunk-text').
    (define *diff-fixup-modifs-function* (make-parameter #f))

    (define (magit-diff-file-header section . no-rename-arg)
      (let ((no-rename (and (pair? no-rename-arg) (car no-rename-arg))))
        (when (magit-hunk-section-p section)
          (set! section (oref section parent)))
        (and (magit-file-section-p section)
             (let ((header (oref section header)))
               (if (or (not (%magit-nonnil no-rename))
                       (string-match-p "^--- /dev/null" header))
                   header
                   (replace-regexp-in-string "^--- \\(.+\\)"
                                             (oref section value)
                                             header #t #t 1))))))

    (define (magit-diff-hunk-region-header section)
      (let ((patch (magit-diff-hunk-region-patch section)))
        (string-match "\n" patch)
        (substring patch 0 (- (match-end 0) 1))))

    (define (magit-diff-hunk-region-patch section . args-arg)
      (let ((args (and (pair? args-arg) (car args-arg))))
        (let ((op (if (member "--reverse" (or args '())) "+" "-"))
              (sbeg (oref section start))
              (rbeg (magit-diff-hunk-region-beginning))
              (rend (region-end))
              (send (oref section end))
              (patch '()))
          (save-excursion
            (goto-char sbeg)
            (while-e (< (point) (%pos send))
              (looking-at "\\(.\\)\\([^\n]*\n\\)")
              (let ((m1 (match-string-no-properties 1)))
                (cond ((or (string-match-p "[@ ]" m1)
                           (and (>= (point) rbeg)
                                (<= (point) rend)))
                       (push (match-string-no-properties 0) patch))
                      ((equal? op m1)
                       (push (concat " " (match-string-no-properties 2)) patch))))
              (forward-line)))
          (let ((*buffer-list-update-hook* '())) ; #3759
            (with-temp-buffer
              (insert (string-join (reverse patch)))
              (let ((fixup (*diff-fixup-modifs-function*)))
                (if fixup
                    (fixup (point-min) (point-max))
                    (error "diff-fixup-modifs: (schemacs vc diff-mode) is not ported")))
              (set! patch (buffer-string))))
          patch)))

    ;;----------------------------------------------------------------
    ;; Diff Information (`magit-diff.el:3532-3683').
    ;;
    ;; Carried before the Visit Commands `:1842' that follow in
    ;; Emacs's file, because those call `magit-diff-scope' and
    ;; `magit-diff--file-section' and a Scheme library compiles in
    ;; order (a later definition is a forward reference). A named
    ;; ordering departure, like `;;; Hunk Paint''s.
    ;;----------------------------------------------------------------

    (define (magit-diff-type . section-arg)
      "Return the diff type of SECTION.

The returned type is one of the symbols `staged', `unstaged',
`committed', or `undefined'.  This type serves a similar purpose
as the general type common to all sections (which is stored in
the `type' slot of the corresponding `magit-section' struct) but
takes additional information into account.  When the SECTION
isn't related to diffs and the buffer containing it also isn't
a diff-only buffer, then return nil.

Currently the type can also be one of `tracked' and `untracked'
but these values are not handled explicitly everywhere they
should be and a possible fix could be to just return nil here.

The section has to be a `diff' or `hunk' section, or a section
whose children are of type `diff'.  If optional SECTION is nil,
return the diff type for the current section.  In buffers whose
major mode is `magit-diff-mode' SECTION is ignored and the type
is determined using other means.  In `magit-revision-mode'
buffers the type is always `committed'.

Do not confuse this with `magit-diff-scope' (which see)."
      (let ((section (or (and (pair? section-arg) (car section-arg))
                         (magit-current-section))))
        (when-e section
          (cond
           ((derived-mode-p 'magit-revision-mode 'magit-stash-mode)
            'committed)
           ((derived-mode-p 'magit-diff-mode)
            ;; Emacs's `(cond (magit-buffer-diff-type) ...)' answers the
            ;; *test's* value, which is the buffer's type; a Scheme test
            ;; can only yield the predicate's answer, so the value is
            ;; bound once and the clause answers it.
            (let ((diff-type (magit-buffer-diff-type)))
              (cond
               ((%magit-nonnil diff-type) diff-type)
               ((equal? (magit-buffer-diff-typearg) "--no-index")
                'undefined)
               ((not (%magit-nonnil (magit-buffer-diff-range)))
                'undefined)
               ((string-search "." (magit-buffer-diff-range))
                'committed)
               ((magit-rev-head-p (magit-buffer-diff-range))
                (if (equal? (magit-buffer-diff-typearg) "--cached")
                    'staged
                    'unstaged))
               ;; Emacs's `('committed)' clause: a quoted symbol as a
               ;; test is always true there; here it is the `else'.
               (else 'committed))))
           ((derived-mode-p 'magit-status-mode)
            (pcase (oref section type)
              ((and type (or 'staged 'unstaged 'tracked 'untracked))
               type)
              ((or 'file 'module)
               (let* ((parent (oref section parent))
                      (type (oref parent type)))
                 (if (memq type '(file module))
                     (magit-diff-type parent)
                     type)))
              ('hunk
               (thread-first section
                 (oref parent)
                 (oref parent)
                 (oref type)))))
           ((derived-mode-p 'magit-log-mode)
            (if (or (and (magit-section-match 'commit section)
                         (%magit-nonnil (oref section children)))
                    (magit-section-match #(* file commit) section))
                'committed
                'undefined))
           (else 'undefined)))))

    (cl-defun magit-diff-scope (&optional (section #f ssection) strict)
      "Return the diff scope of SECTION or the selected section(s).

A diff's \"scope\" describes what part of a diff is selected, it is
a symbol, one of `region', `hunk', `hunks', `file', `files', or
`list'.  Do not confuse this with the diff \"type\", as returned by
`magit-diff-type'.

If optional SECTION is non-nil, then return the scope of that,
ignoring the sections selected by the region.  Otherwise return
the scope of the current section, or if the region is active and
selects a valid group of diff related sections, the type of these
sections, i.e., `hunks' or `files'.  If SECTION, or if that is nil
the current section, is a `hunk' section; and the region region
starts and ends inside the body of a that section, then the type
is `region'.  If the region is empty after a mouse click, then
`hunk' is returned instead of `region'.

If optional STRICT is non-nil, then return nil if the diff type of
the section at point is `untracked' or the section at point is not
actually a `diff' but a `diffstat' section."
      (let ((siblings (and (not ssection) (magit-region-sections #f #t))))
        (set! section (or section (car-safe siblings) (magit-current-section)))
        (when-e (and section
                     (or (not strict)
                         (and (not (eq? (magit-diff-type section) 'untracked))
                              (not (eq? (and$ (oref section parent)
                                              (oref $ type))
                                        'diffstat)))))
          (pcase (list (oref section type)
                       (and (%magit-nonnil siblings) #t)
                       (magit-diff-use-hunk-region-p)
                       ssection)
            (`(hunk #f #t ,_)
             (if (magit-section-internal-region-p section) 'region 'hunk))
            ('(hunk #t #t #f) 'hunks)
            (`(hunk ,_ ,_ ,_) 'hunk)
            ('(file #t #t #f) 'files)
            (`(file ,_ ,_ ,_) 'file)
            ('(module #t #t #f) 'files)
            (`(module ,_ ,_ ,_) 'file)
            (`(,(or 'staged 'unstaged 'untracked) #f ,_ ,_) 'list)))))

    (define (magit-diff-use-hunk-region-p)
      (and (region-active-p)
           ;; TODO implement this from first principals
           ;; currently it's trial-and-error
           (not (and (or (eq? (*this-command*) mouse-drag-region)
                         (eq? (*last-command*) mouse-drag-region)
                         ;; Emacs's third test, `(byte-code-function-p
                         ;; last-command)': there are no byte-code
                         ;; function objects here and every command is a
                         ;; procedure, so the fact it stands for (a raw
                         ;; function rather than a name) has no
                         ;; counterpart - a named departure.
                         #f)
                     (eq? (region-end) (region-beginning))))))

    (define (magit-diff--hunk-section)
      (and-let* ((section (magit-current-section))
                 (scope (magit-diff-scope section)))
        ;; Currently the `hunk' type is also abused for file
        ;; mode changes, which we are not interested in here.
        (cl-flet ((first-hunk (file-section)
                    (seq-find (llama not (equal? (oref % value) '(chmod)))
                              (oref file-section children))))
          (pcase scope
            ('hunk section)
            ('file (first-hunk section))
            ('list (and$ (car-safe (oref section children))
                         (first-hunk $)))
            ('module #f)))))

    (define (magit-diff--file-section)
      (and-let* ((section (magit-current-section))
                 (scope (magit-diff-scope section)))
        (pcase scope
          ('hunk (oref section parent))
          ('file section)
          ('list (car-safe (oref section children)))
          ('module section))))

    (define (magit-diff--file)
      (and-let* ((file-section (magit-diff--file-section))
                 (file (or (and (magit-section-match 'hunk)
                                (magit-diff-on-removed-line-p)
                                (oref file-section source))
                           (oref file-section value))))
        (if (equal? (magit-buffer-diff-typearg) "--no-index")
            (concat "/" file)
            (expand-file-name file (magit-toplevel)))))

    (define (magit-diff-on-removed-line-p)
      ;; `magit-diff.el:4033' (`;;; Hunk Region''s), carried here because
      ;; `magit-diff--file' above and the Visit Commands read it.
      "Return t if point is on a removed line inside the body of a hunk.
If `magit-diff-visit-previous-blob' is nil, then always return nil."
      (let ((section (magit-current-section)))
        (and (%magit-nonnil (*magit-diff-visit-previous-blob*))
             (cl-typep section 'magit-hunk-section)
             (not (%magit-nonnil (oref section combined)))
             (char=? (char-after (pos-bol)) #\-))))

    ;; `magit-diff.el:2467': `magit-menu-common-value' for the diff
    ;; sections. `;;; Diff Information''s `magit-diff-scope' is what its
    ;; deferred form waited for.
    (cl-defmethod magit-menu-common-value ((_section magit-diff-section))
      (magit-diff-scope))

    ;;----------------------------------------------------------------
    ;; Visit Commands (`magit-diff.el:1842-2370').
    ;;----------------------------------------------------------------

    ;; magit-files.el's `magit-find-file-noselect', behind a seam: that
    ;; library is above this one and the visit commands are its first
    ;; callers. `%magit-find-file-noselect' is the call-site stand-in;
    ;; magit-files installs the parameter as it loads.
    (define *magit-find-file-noselect-function* (make-parameter #f))
    (define (%magit-find-file-noselect rev file . rest)
      (let ((f (*magit-find-file-noselect-function*)))
        (if f
            (apply f rev file rest)
            (error "magit-find-file-noselect: load `(schemacs external magit magit-all)' first"))))

    ;; smerge-mode.el's `smerge-start-session', behind a seam. It merely
    ;; starts the conflict-resolution minor mode in a visited unmerged
    ;; file; the file is displayed either way, so an unset seam says so
    ;; rather than failing the visit (a named departure - a signalling
    ;; stub would abort the rest of `magit-diff-visit-file--setup',
    ;; which still has the hook to run).
    (define *smerge-start-session-function* (make-parameter #f))

    ;; `magit-diff.el:769''s defcustom; Magit 4.7.2 uses it at `:1985'
    ;; but never defines it (Emacs's `run-hooks` treats an unbound hook
    ;; as empty), so it is an empty parameter here too.
    (define-custom magit-diff-visit-file-hook '()
      "Hook run after visiting a file from a diff."
      :group 'magit-diff
      :type 'hook)

    ;;--------------------------------------------------------------
    ;; Dwim Variants (`:1845-1893').
    ;;--------------------------------------------------------------

    (define-command (magit-diff-visit-file . other-window-arg)
      "From a diff, visit the appropriate version of the file at point.

Display the buffer in the selected window.  With a prefix argument,
OTHER-WINDOW, instead display the buffer in another window.

In the visited file or blob, go to the location corresponding to the
location in the diff.

If point is on an added or context line, visit the blob corresponding
to our side (i.e., the new/right side).  If point is on a removed line,
visit the blob corresponding to their side (i.e., the old/left side).

This applies to diffs of staged and unstaged changes as well.  For
staged changes the two sides are blobs from the index and the `HEAD'
commit.  For unstaged changes the two sides are the actual file in
the worktree and the blob from the index.

To visit the file in the worktree, regardless of what the current diff
is about, use \
\\<magit-diff-section-map>\
\\[magit-diff-visit-worktree-file] \
(`magit-diff-visit-worktree-file').

In the past \\`<return>' (this command) used to go to the file in the
worktree, if point is on an added or context line of a diff showing
staged changes.  Set `magit-diff-visit-prefer-worktree' to t to restore
that behavior, but note that doing so makes the behavior inconsistent
and you would give up on the ability to visit the index blob.  If you
already use \\[magit-diff-visit-worktree-file] to jump to the live \
file from committed changes,
it might be better to retrain muscle memory to do the same from staged
changes.

This command only works when point is inside a diff; elsewhere use
`magit-find-file'."
      (interactive "P")
      (let ((other-window (and (pair? other-window-arg) (car other-window-arg))))
        (magit-diff-visit-file--internal
         (and (%magit-nonnil (*magit-diff-visit-prefer-worktree*))
              (memq (magit-diff--dwim) '(staged unstaged)))
         (and (%magit-nonnil other-window) #t))))

    (define-command (magit-diff-visit-file-other-window)
      "From a diff visit a version of the file at point in another window.
Like `magit-diff-visit-file' but always display in another window."
      (interactive)
      (magit-diff-visit-file--internal
       (and (%magit-nonnil (*magit-diff-visit-prefer-worktree*))
            (memq (magit-diff--dwim) '(staged unstaged)))
       switch-to-buffer-other-window))

    (define-command (magit-diff-visit-file-other-frame)
      "From a diff visit a version of the file at point in another frame.
Like `magit-diff-visit-file' but always display in another frame."
      (interactive)
      (magit-diff-visit-file--internal
       (and (%magit-nonnil (*magit-diff-visit-prefer-worktree*))
            (memq (magit-diff--dwim) '(staged unstaged)))
       switch-to-buffer-other-frame))

    ;;--------------------------------------------------------------
    ;; Worktree Variants (`:1895-1937').
    ;;--------------------------------------------------------------

    (define-command (magit-diff-visit-worktree-file . other-window-arg)
      "From a diff visit the worktree version of the file at point.

Display the buffer in the selected window.  With a prefix argument,
OTHER-WINDOW, display the buffer in another window instead.

Visit the worktree version of the appropriate file.  The location
of point inside the diff determines which file is being visited.

Unlike `magit-diff-visit-file' always visits the \"real\" file in
the working tree, i.e., the \"current version\" of the file.

In the file-visiting buffer also go to the line that corresponds
to the line that point is on in the diff.  Lines that were added
or removed in the working tree, the index and other commits in
between are automatically accounted for."
      (interactive "P")
      (let ((other-window (and (pair? other-window-arg) (car other-window-arg))))
        (magit-diff-visit-file--internal #t (and (%magit-nonnil other-window) #t))))

    (define-command (magit-diff-visit-worktree-file-other-window)
      "From a diff visit the file at point in another window.
Like `magit-diff-visit-worktree-file' but display in another window."
      (interactive)
      (magit-diff-visit-file--internal #t switch-to-buffer-other-window))

    (define-command (magit-diff-visit-worktree-file-other-frame)
      "From a diff visit the file at point in another frame.
Like `magit-diff-visit-worktree-file' but display in another frame."
      (interactive)
      (magit-diff-visit-file--internal #t switch-to-buffer-other-frame))

    ;;--------------------------------------------------------------
    ;; Internal (`:1941-2060').
    ;;--------------------------------------------------------------

    (define (magit-diff-visit-file--internal force-worktree display)
      "From a diff visit the appropriate version of FILE.
If FORCE-WORKTREE is non-nil, then visit the worktree version of the
file, even if the diff is about a committed change.  DISPLAY controls
how the buffer is displayed.  If nil display in the same window, if
t display in another window, or if a function, use that to display."
      (let ((file (or (magit-diff--file)
                      (user-error "Cannot determine file to visit"))))
        (if (file-accessible-directory-p file)
            (magit-diff-visit-directory file display)
            (let* ((pair (magit-diff-visit-file--noselect force-worktree))
                   (buf (car pair))
                   (pos (cadr pair)))
              (cond ((not (%magit-nonnil display))
                     (pop-to-buffer-same-window buf))
                    ((eq? display #t)
                     (switch-to-buffer-other-window buf))
                    (else (funcall display buf)))
              (magit-diff-visit-file--setup buf pos)
              buf))))

    (define (magit-diff-visit-directory directory . other-window-arg)
      "Visit DIRECTORY in some window.
Display the buffer in the selected window unless OTHER-WINDOW is
non-nil.  If DIRECTORY is the top-level directory of the current
repository, then visit the containing directory using Dired and
in the Dired buffer put point on DIRECTORY.  Otherwise display
the Magit-Status buffer for DIRECTORY."
      (let ((other-window (and (pair? other-window-arg) (car other-window-arg))))
        (if (equal? (magit-toplevel directory)
                    (magit-toplevel))
            (dired-jump other-window (concat directory "/."))
            (parameterize
                ((*display-buffer-overriding-action*
                  (if (%magit-nonnil other-window)
                      '(#f (inhibit-same-window . #t))
                      '(display-buffer-same-window))))
              (magit-status-setup-buffer directory)))))

    (define (magit-diff-visit-file--setup buf pos)
      (with-selected-window (or (get-buffer-window buf) (selected-window))
        (with-current-buffer buf
          (when (%magit-nonnil pos)
            (unless (<= (point-min) pos (point-max))
              (widen))
            (goto-char pos))
          (when (and (buffer-file-name)
                     (magit-anything-unmerged-p (buffer-file-name)))
            (let ((start (*smerge-start-session-function*)))
              (if start
                  (start)
                  (message "smerge-start-session: load `(schemacs external magit magit-all)' first"))))
          (run-hooks magit-diff-visit-file-hook))))

    (define (magit-diff-visit-file--noselect . goto-file-arg)
      (let* ((goto-file (and (pair? goto-file-arg) (car goto-file-arg)))
             (sides (magit-diff-visit--sides))
             (old (car sides))
             (new (cadr sides))
             (goto-from (and (not (%magit-nonnil goto-file))
                             (magit-diff-on-removed-line-p)))
             (goto-file (or (%magit-nonnil goto-file)
                            (equal? (magit-buffer-diff-typearg) "--no-index")))
             (rev-file (if goto-from old new))
             (rev (car rev-file))
             (file (cadr rev-file))
             (buffer (%magit-find-file-noselect
                      (if goto-file "{worktree}" rev) file)))
        (list buffer
              (magit-diff-visit--position buffer rev file goto-from goto-file))))

    (define (magit-diff-visit--sides)
      (let* ((section (magit-diff--file-section))
             (source (oref section source))
             (value (oref section value))
             (old-file (or (%magit-nonnil source) value))
             (new-file value)
             (spec (magit-diff--dwim))
             (revs
              ;; Emacs's `pcase spec': string, `(commit|stash . REV)',
              ;; then the type symbols and nil. The C's `_` arm is the
              ;; `else'.
              (cond
               ((string? spec)
                (magit-split-range spec #t))
               ((and (pair? spec) (memq (car spec) '(commit stash)))
                (let ((rev (cdr spec)))
                  (cons (magit-rev-abbrev (concat rev "^"))
                        (magit--abbrev-if-oid rev))))
               ((eq? spec 'staged)
                (cons (magit-rev-abbrev "HEAD") "{index}"))
               ((eq? spec 'unstaged)
                (cons (if (magit-anything-staged-p #f old-file)
                          "{index}"
                          (magit-rev-abbrev "HEAD"))
                      "{worktree}"))
               ((not (%magit-nonnil spec))
                (cons "{worktree}" "{worktree}"))
               ((eq? spec 'unmerged)
                (cons "{worktree}" "{worktree}"))
               ((eq? spec 'undefined)
                (cons "{worktree}" "{worktree}"))
               (else
                (error "BUG: Unexpected diff type ~a" spec)))))
        (when (equal? (magit-buffer-diff-typearg) "--no-index")
          (set! old-file (concat "/" old-file))
          (set! new-file (concat "/" new-file)))
        (list (list (car revs) old-file)
              (list (cdr revs) new-file))))

    (define (magit-diff-visit--position buffer rev file goto-from goto-file)
      (and-let* ((hunk (magit-diff--hunk-section))
                 (line (magit-diff-hunk-line hunk goto-from))
                 (column (magit-diff-hunk-column hunk goto-from)))
        (with-current-buffer buffer
          (save-restriction
            (widen)
            (goto-char (point-min))
            ;; Emacs's `pcase rev': the `((guard (not goto-file)))' arm
            ;; first, then the two pseudo-revisions and the fallback.
            (forward-line
             (- (cond ((not (%magit-nonnil goto-file)) line)
                      ((equal? rev "{worktree}") line)
                      ((equal? rev "{index}")
                       (magit-diff-visit--offset line file))
                      (else (magit-diff-visit--offset line file rev)))
                1))
            (move-to-column column)
            (point)))))

    (define (magit-diff-hunk-line section goto-from)
      (save-excursion
        (goto-char (pos-bol))
        (let ((content (oref section content))
              (combined (oref section combined))
              (from-ranges (oref section from-ranges))
              (from-range (oref section from-range))
              (to-range (oref section to-range)))
          (when-e (or (%magit-nonnil from-range) (%magit-nonnil to-range))
            (when (< (point) (%pos content))
              (goto-char content)
              (re-search-forward "^[-+]"))
            (+ (car (if (%magit-nonnil goto-from) from-range to-range))
               (let ((prefix (if (%magit-nonnil combined)
                                 (%length from-ranges)
                                 1))
                     (target (point))
                     (offset 0))
                 (goto-char content)
                 (while-e (< (point) target)
                   (unless (string-search
                            (if (%magit-nonnil goto-from) "+" "-")
                            (buffer-substring (point) (+ (point) prefix)))
                     (incf offset))
                   (forward-line))
                 offset))))))

    (define (magit-diff-hunk-column section goto-from)
      (if (or (< (magit-point) (%pos (oref section content)))
              (and (not (%magit-nonnil goto-from))
                   (char=? (char-after (pos-bol)) #\-)))
          0
          (max 0 (- (+ (current-column) 2)
                    (%length (oref section value))))))

    ;;--------------------------------------------------------------
    ;; Modified (`:2120-2195').
    ;;--------------------------------------------------------------

    (define (magit-diff--modified-defuns)
      (let ((value '())
            (eof #f))
        (save-excursion
          (goto-char (point-min))
          (while-e (re-search-forward "^diff --git" #f #t)
            (save-excursion
              (set! eof (and (re-search-forward "^diff --git" #f #t)
                             (match-beginning 0))))
            (let ((-rev #f) (+rev #f))
              ;; `(while (progn (forward-line) (looking-at "^[a-z]")) ...)'.
              (let loop ()
                (forward-line)
                (when (looking-at "^[a-z]")
                  (when (looking-at "^index \\([^.]+\\)\\.\\.\\([^ ]+\\)")
                    (set! -rev (magit-rev-parse (match-string-no-properties 1)))
                    (set! +rev (magit-rev-parse (match-string-no-properties 2))))
                  (loop)))
              (let* ((-file (and (looking-at "^--- a/\\(.+\\)")
                                 (let ((f (match-string-no-properties 1)))
                                   (forward-line)
                                   f)))
                     (+file (and (looking-at "^\\+\\+\\+ b/\\(.+\\)")
                                 (let ((f (match-string-no-properties 1)))
                                   (forward-line)
                                   f)))
                     (lines (magit-diff--modified-lines eof))
                     (-lines (car lines))
                     (+lines (cadr lines))
                     (-defuns (and (%magit-nonnil -lines)
                                   (magit-diff--modified-defuns-1
                                    -rev -file -lines)))
                     (+defuns (and (%magit-nonnil +lines)
                                   (magit-diff--modified-defuns-1
                                    +rev +file +lines))))
                (cond
                 ((equal? -file +file)
                  (let ((all (nconc +defuns -defuns)))
                    (when-e (%magit-nonnil all)
                      (push (cons +file (delete-dups all)) value))))
                 (else
                  (when (%magit-nonnil -defuns)
                    (push (cons -file -defuns) value))
                  (when (%magit-nonnil +defuns)
                    (push (cons +file +defuns) value))))))))
        (nreverse value)))

    (define (magit-diff--modified-defuns-1 rev file lines)
      (with-current-buffer (%magit-find-file-noselect rev file #t #t)
        (save-excursion
          (save-restriction
            (widen)
            (let ((defuns '()))
              (while-let ((line (pop lines)))
                (goto-char (point-min))
                (forward-line line)
                (when-let ((def (magit-which-function)))
                  (cl-pushnew def defuns :test equal?)
                  ;; `(condition-case nil (end-of-defun) (:success
                  ;; (line-number-at-pos)) (error nil))'.
                  (when-let ((end (guard (e (else #f))
                                    (end-of-defun)
                                    (line-number-at-pos))))
                    (while-e (and (%magit-nonnil lines)
                                  (> end (car lines)))
                      (pop lines)))))
              (nreverse defuns))))))

    (define (magit-diff--modified-lines bound)
      (let ((-lines '())
            (+lines '()))
        (while-e (re-search-forward
                  "^@@ -\\([0-9]+\\),[^ ]+ \\+\\([0-9]+\\),[^ ]+ @@.*\n"
                  bound #t)
          (let ((-line (string-to-number (match-string-no-properties 1)))
                (+line (string-to-number (match-string-no-properties 2))))
            (while-e (and (not (eobp))
                          (memq (char-after) '(#\space #\- #\+)))
              (let ((c (char-after)))
                (cond ((char=? c #\space)
                       (set! -line (+ -line 1))
                       (set! +line (+ +line 1)))
                      ((char=? c #\-)
                       (set! -line (+ -line 1))
                       (push -line -lines))
                      ((char=? c #\+)
                       (set! +line (+ +line 1))
                       (push +line +lines))))
              (forward-line))))
        (list (nreverse -lines) (nreverse +lines))))

    ;;--------------------------------------------------------------
    ;; Scroll Commands (`:2197-2298').
    ;;--------------------------------------------------------------

    (define-command (magit-diff-show-or-scroll-up)
      "Update the commit or diff buffer for the thing at point.

Either show the commit or stash at point in the appropriate
buffer, or if that buffer is already being displayed in the
current frame and contains information about that commit or
stash, then instead scroll the buffer up.  If there is no
commit or stash at point, then prompt for a commit."
      (interactive)
      (magit-diff-show-or-scroll scroll-up-command))

    (define-command (magit-diff-show-or-scroll-down)
      "Update the commit or diff buffer for the thing at point.

Either show the commit or stash at point in the appropriate
buffer, or if that buffer is already being displayed in the
current frame and contains information about that commit or
stash, then instead scroll the buffer down.  If there is no
commit or stash at point, then prompt for a commit."
      (interactive)
      (magit-diff-show-or-scroll scroll-down-command))

    ;; `git-rebase-mode''s clause of the C's first `cond' is not
    ;; carried: git-rebase is ported but this library is below it, so
    ;; reaching `git-rebase-current-line' would need another seam.
    ;; `(bound-and-true-p magit-blame-mode)' is the buffer-local read,
    ;; and `(fboundp 'magit-current-blame-chunk)' is whether the seam is
    ;; installed (magit-blame is ported; magit-all installs it).
    (define (magit-diff-show-or-scroll fn)
      (let ((rev #f) (cmd #f) (buf #f))
        (cond
         ((and (%magit-nonnil (buffer-local-value (current-buffer)
                                                  'magit-blame-mode #f))
               (*magit-current-blame-chunk-function*))
          (set! rev (oref ((*magit-current-blame-chunk-function*)) orig-rev))
          (set! cmd magit-show-commit)
          (set! buf (magit-get-mode-buffer 'magit-revision-mode)))
         (else
          (magit-section-case
            (branch
             (set! rev (magit-ref-maybe-qualify (oref it value)))
             (set! cmd magit-show-commit)
             (set! buf (magit-get-mode-buffer 'magit-revision-mode)))
            (commit
             (set! rev (oref it value))
             (set! cmd magit-show-commit)
             (set! buf (magit-get-mode-buffer 'magit-revision-mode)))
            (tag
             (set! rev (magit-commit-oid (oref it value)))
             (set! cmd magit-show-commit)
             (set! buf (magit-get-mode-buffer 'magit-revision-mode)))
            (stash
             (set! rev (oref it value))
             (set! cmd %magit-stash-show)
             (set! buf (magit-get-mode-buffer 'magit-stash-mode))))))
        (cond-let*
          ;; `(not rev)': Emacs's nil test, and #f is this rev's only
          ;; "no revision".
          ((not rev)
           (call-interactively magit-show-commit))
          ;; A multi-binding clause: the clause is the list of binding
          ;; vectors followed by its body (`cond-let.el''s `(pair?
          ;; clause)' with a vector `car'), not a vector of them.
          (#(buf (%magit-nonnil buf))
           #(win (get-buffer-window buf))
           #(_ (equal? (buffer-local-value buf 'magit-buffer-revision #f) rev))
           #(_ (equal? (buffer-local-value buf 'magit-buffer-revision-oid #f)
                       (magit-rev-parse rev)))
           (with-selected-window win
             (guard (e (else
                        ;; Emacs's `(pcase-exhaustive fn ...)': the two
                        ;; primitives this tree's commands wrap.
                        (cond ((eq? fn scroll-up-command)
                               (goto-char (point-min)))
                              ((eq? fn scroll-down-command)
                               (goto-char (point-max))))))
               (fn))))
          (#(x #t))
          ((eq? cmd magit-show-commit)
           (apply magit-show-commit rev (magit-show-commit--arguments)))
          (#t (funcall cmd rev)))))

    ;; `magit-stash-show' is magit-stash.el's; the seam is the one the
    ;; Setup commands declare.
    (define (%magit-stash-show rev)
      (let ((f (*magit-stash-show-function*)))
        (if f
            (f rev #f)
            (error "magit-stash-show: load `(schemacs external magit magit-all)' first"))))

    ;;--------------------------------------------------------------
    ;; Section Commands (`:2300-2331').
    ;;--------------------------------------------------------------

    (define-command (magit-section-cycle-diffs)
      "Cycle visibility of diff-related sections in the current buffer."
      (interactive)
      (cond-let*
        #(#(sections
             (cond ((derived-mode-p 'magit-status-mode)
                    (mapcan (lambda (section)
                              (and section
                                   (begin
                                     (when (oref section hidden)
                                       (magit-section-show section))
                                     (copy-sequence (oref section children)))))
                            (list (magit-get-section '((staged) (status)))
                                  (magit-get-section '((unstaged) (status))))))
                   ((derived-mode-p 'magit-diff-mode)
                    (seq-filter magit-file-section-p
                                (oref (magit-root-section) children))))))
        ((not (%magit-nonnil sections)))
        ((seq-some (llama oref % hidden) sections)
         (dolist (s sections)
           (magit-section-show s)
           (magit-section-hide-children s)))
        #(#(children (mapcan (llama copy-sequence (oref % children)) sections)))
        ((and (seq-some (llama oref % hidden) children)
              (seq-some (llama oref % children) children))
         (mapc magit-section-show-headings sections))
        ((seq-some magit-section-hidden-body children)
         (mapc magit-section-show-children sections))
        (#t (mapc magit-section-hide sections))))

    ;;--------------------------------------------------------------
    ;; Jump Commands (`:2333-2370').
    ;;--------------------------------------------------------------

    (transient-define-prefix magit-revision-jump (&optional menu)
      "In a Magit-Revision buffer, jump to a section.
Show a menu to choose a section, unless point is on a file
heading, or with a prefix argument, in which case behave
like `magit-jump-to-diffstat-or-diff'."
      #("Jump to"
        ("h" magit-jump-to-revision-headers)
        ("m" magit-jump-to-revision-message)
        ("n" magit-jump-to-revision-notes)
        ("s" magit-jump-to-revision-diffstat)
        ("d" magit-jump-to-revision-diff))
      #("Jump using"
        ("j" "Imenu" imenu))
      (interactive (list (or (not (magit-section-match 'file))
                             (current-prefix-arg))))
      (if menu
          (transient-setup 'magit-revision-jump)
          (magit-jump-to-diffstat-or-diff)))

    ;; `magit-define-section-jumper`'s expansion is not hygienic across
    ;; libraries in this Guile: its template binds `expand`/`section`
    ;; with the template's context while cond-let's data round trip
    ;; re-emits them with the use site's, so the compiler reports them
    ;; unbound, and the helpers the template names (`%pos', `recenter',
    ;; `magit-section-show', ...) resolve in the using library. The three
    ;; jumpers are therefore written out with the C's body
    ;; (`magit-section.el:1372'), through one helper here; the macro
    ;; stays for magit-section's own tests, and DEPARTURES.md records it.
    (define (%magit-diff-section-jump type value heading expand)
      (let ((section (magit-get-section
                      (cons (cons type value)
                            (magit-section-ident (magit-root-section))))))
        (if section
            (begin
              ;; The C's `(%pos (oref section start))' coerces a marker
              ;; or integer; `goto-char' takes either.
              (goto-char (oref section start))
              (when expand
                (with-local-quit (magit-section-show section))
                (recenter 0)))
            (message "Section \"%s\" wasn't found" heading))))

    (define-command (magit-jump-to-revision-headers . args)
      "Jump to the section \"Headings\".
With a prefix argument also expand it."
      (interactive "P")
      (%magit-diff-section-jump 'headers #f "Headings"
                                (and (pair? args) (car args))))

    (define-command (magit-jump-to-revision-message . args)
      "Jump to the section \"Message\".
With a prefix argument also expand it."
      (interactive "P")
      (%magit-diff-section-jump 'commit-message #f "Message"
                                (and (pair? args) (car args))))

    (define-command (magit-jump-to-revision-notes . args)
      "Jump to the section \"Notes\".
With a prefix argument also expand it."
      (interactive "P")
      (%magit-diff-section-jump 'notes #f "Notes"
                                (and (pair? args) (car args))))

    (transient-define-suffix magit-jump-to-revision-diffstat (&optional expand)
      "Jump to the diffstat section of the revision."
      :description "Diffstat"
      :inapt-if-not (lambda ()
                      (cl-find-if (llama eq? (oref % type) 'diffstat)
                                  (oref (magit-root-section) children)))
      (interactive "P")
      (cond-let
        (#(section (magit-get-section
                    (append (magit-section-case
                              (file (list (cons 'file (oref it value))
                                          '(diffstat)))
                              (hunk (list (cons 'file (magit-section-parent-value it))
                                          '(diffstat)))
                              (t '((diffstat))))
                            (magit-section-ident (magit-root-section)))))
         (begin
           (goto-char (oref section start))
           (when expand
             (with-local-quit (magit-section-show section))
             (recenter 0))))
        (#t (message "No diff sections found"))))

    (transient-define-suffix magit-jump-to-revision-diff (&optional expand)
      "Jump to the first file's diff section of the revision."
      :description "Diff"
      :inapt-if-not (lambda ()
                      (cl-find-if (llama eq? (oref % type) 'file)
                                  (oref (magit-root-section) children)))
      (interactive "P")
      (cond-let
        (#(section (cl-find-if (llama eq? (oref % type) 'file)
                               (oref (magit-root-section) children)))
         (begin
           (goto-char (oref section start))
           (when expand
             (with-local-quit (magit-section-show section))
             (recenter 0))))
        (#t (message "No diff sections found"))))

    (define-command (magit-jump-to-diffstat-or-diff . expand-arg)
      "Jump to the diffstat or diff.
When point is on a file inside the diffstat section, then jump
to the respective diff section, otherwise jump to the diffstat
section or a child thereof."
      (interactive)
      (let ((expand (and (pair? expand-arg) (car expand-arg))))
        (cond-let
          (#(section (magit-get-section
                      (append (magit-section-case
                                (#(file diffstat)
                                 (list (cons 'file (oref it value))))
                                (file (list (cons 'file (oref it value))
                                            '(diffstat)))
                                (hunk (list (cons 'file (magit-section-parent-value it))
                                            '(diffstat)))
                                (t '((diffstat))))
                              (magit-section-ident (magit-root-section)))))
           (begin
             (goto-char (oref section start))
             (when expand
               (with-local-quit (magit-section-show section))
               (recenter 0))))
          (#t (user-error "No diffstat in this buffer")))))

    ;;----------------------------------------------------------------
    ;; Diff Mode (`magit-diff.el:2370-2500').
    ;;----------------------------------------------------------------

    (defvar-keymap magit-diff-mode-map
      :doc "Keymap for `magit-diff-mode'."
      :parent magit-mode-map
      "C-c C-d" #'magit-diff-while-committing
      "C-c C-b" #'magit-go-backward
      "C-c C-f" #'magit-go-forward
      ;; Emacs binds the C primitives `scroll-up'/`scroll-down'
      ;; (`scroll_command', window.c), which this tree does not carry;
      ;; the commands are what its keys do (the same named departure
      ;; help.scm records for the help screens).
      "SPC"     #'scroll-up-command
      "S-SPC"   #'scroll-down-command
      "DEL"     #'scroll-down-command
      "j"       #'magit-jump-to-diffstat-or-diff
      "<remap> <write-file>" #'magit-patch-save)

    (define-derived-mode (magit-diff-mode magit-mode "Magit Diff"
                                          magit-diff-mode-map
                                          magit-diff-mode-hook)
      "Mode for looking at a Git diff.

This mode is documented in info node `(magit)Diff Buffer'.

\\<magit-mode-map>\
Type \\[magit-refresh] to refresh the current buffer.
Type \\[magit-section-toggle] to expand or hide the section at point.
Type \\[magit-visit-thing] to visit the hunk or file at point.

Staging and applying changes is documented in info node
`(magit)Staging and Unstaging' and info node `(magit)Applying'.

\\<magit-hunk-section-map>Type \
\\[magit-apply] to apply the change at point, \
\\[magit-stage] to stage,
\\[magit-unstage] to unstage, \
\\[magit-discard] to discard, or \
\\[magit-reverse] to reverse it.

\\{magit-diff-mode-map}"
      :interactive #f
      :group 'magit-diff
      (magit-hack-dir-local-variables)
      (set!magit--imenu-item-types 'file))

    ;; A `:interactive #f' mode is not in the command table, so the
    ;; function `magit-setup-buffer' calls is registered by name.
    (register-magit-mode-function! 'magit-diff-mode magit-diff-mode)

    (put 'magit-diff-mode 'magit-diff-default-arguments
         '("--stat" "--no-ext-diff"))

    (define (magit-diff-setup-buffer range typearg args files . rest-arg)
      ;; GNU Emacs's `magit-diff-setup-buffer' (`:2424'): "&optional
      ;; TYPE LOCKED". `magit-setup-buffer' takes the mode symbol, the
      ;; bindings as `(VAR FORM)' pairs and the keywords after them.
      (magit-setup-buffer 'magit-diff-mode
        (if (and (pair? rest-arg) (pair? (cdr rest-arg)))
            (cadr rest-arg)
            #f)
        (magit-buffer-diff-range range)
        (magit-buffer-diff-typearg typearg)
        (magit-buffer-diff-type (if (pair? rest-arg) (car rest-arg) #f))
        (magit-buffer-diff-args args)
        (magit-buffer-diff-files files)
        (magit-buffer-diff-files-suspended #f)))

    (define (magit-diff-refresh-buffer)
      "Refresh the current `magit-diff-mode' buffer."
      (magit-set-header-line-format
       (if (equal? (magit-buffer-diff-typearg) "--no-index")
           (apply format "Differences between %s and %s"
                  (magit-buffer-diff-files))
           (concat
            (cond
             ((magit-buffer-diff-range)
              (cond-let
                ((string-match-p "\\(\\.\\.\\|\\^-\\)"
                                 (magit-buffer-diff-range))
                 (format "Changes in %s" (magit-buffer-diff-range)))
                #(#(msg "Changes from %s to %s")
                  #(end (if (equal? (magit-buffer-diff-typearg) "--cached")
                            "index"
                            "working tree")))
                ((member "-R" (or (magit-buffer-diff-args) (list)))
                 (format msg end (magit-buffer-diff-range)))
                ;; Emacs's last clause is the format call itself.
                ((format msg (magit-buffer-diff-range) end))))
             ((equal? (magit-buffer-diff-typearg) "--cached")
              "Staged changes")
             ((and (magit-repository-local-get 'this-commit-command)
                   (not (magit-anything-staged-p)))
              "Uncommitting changes")
             (else "Unstaged changes"))
            (pcase (%length (magit-buffer-diff-files))
              (0 #f)
              (1 (concat " in file " (car (magit-buffer-diff-files))))
              (_ (concat " in files "
                         (string-join (or (magit-buffer-diff-files) '()) ", ")))))))
      (set!magit-buffer-diff-range-oids
       (and (magit-buffer-diff-range)
            (magit-hash-range (magit-buffer-diff-range))))
      (magit-insert-section (diffbuf)
        (magit-run-section-hook 'magit-diff-sections-hook)))
    (register-magit-refresh-buffer! 'magit-diff-mode
                                    magit-diff-refresh-buffer)


    ;; The section hooks are run by symbol (`magit-run-section-hook'),
    ;; so the pair is registered, as magit-section's own hooks are.
    (magit-register-section-hook! 'magit-diff-sections-hook
                                  magit-diff-sections-hook)
    (magit-register-section-hook! 'magit-revision-sections-hook
                                  magit-revision-sections-hook)

    (cl-defmethod magit-buffer-value
        (&context (major-mode magit-diff-mode))
      (nconc (cond
              ((magit-buffer-diff-range)
               (delq #f (list (magit-buffer-diff-range)
                              (magit-buffer-diff-typearg))))
              ((equal? (magit-buffer-diff-typearg) "--cached")
               (list 'staged))
              ((list 'unstaged (magit-buffer-diff-typearg))))
             ;; `(and FILES ...)': the empty list is true here, so the
             ;; test is Emacs's nil test (a pair).
             (let ((files (magit-buffer-diff-files)))
               (and (pair? files) (cons "--" files)))))
    ;;----------------------------------------------------------------
    ;; The diff sections' keymaps (`magit-diff.el:2471-2535').
    ;;
    ;; The bindings name commands that arrive with later tranches
    ;; (magit-apply's stage/discard/reverse, the visit commands, the
    ;; add-log commands); a keymap stores symbols and resolves them at
    ;; keypress time, as Emacs's autoloads do.
    ;;----------------------------------------------------------------

    (defvar-keymap magit-diff-section-map
      :doc "Keymap for diff sections.
The classes `magit-file-section' and `magit-hunk-section' derive
from the abstract `magit-diff-section' class.  Accordingly this
keymap is the parent of their keymaps."
      "C-j"            #'magit-diff-visit-worktree-file
      "C-<return>"     #'magit-diff-visit-worktree-file
      "C-x 4 <return>" #'magit-diff-visit-file-other-window
      "C-x 5 <return>" #'magit-diff-visit-file-other-frame
      "&"              #'magit-do-async-shell-command
      "C"              #'magit-commit-add-log
      "C-x a"          #'magit-add-change-log-entry
      "C-x 4 a"        #'magit-add-change-log-entry-other-window
      "C-c C-t"        #'magit-diff-trace-definition
      "C-c C-e"        #'magit-diff-edit-hunk-commit
      "<remap> <magit-file-rename>"      #'magit-file-rename
      "<remap> <magit-file-untrack>"     #'magit-file-untrack
      "<remap> <magit-visit-thing>"      #'magit-diff-visit-file
      "<remap> <magit-revert-no-commit>" #'magit-reverse
      "<remap> <magit-delete-thing>"     #'magit-discard
      "<remap> <magit-unstage-files>"    #'magit-unstage
      "<remap> <magit-stage-files>"      #'magit-stage
      "<remap> <magit-cherry-apply>"     #'magit-apply
      "<8>" (magit-menu-item "Rename file" 'magit-file-rename
                             '(:enable (eq (magit-diff-scope) 'file)))
      "<7>" (magit-menu-item "Untrack %x" 'magit-file-untrack)
      "<6>" (magit-menu-item "Visit file" 'magit-diff-visit-file
                             '(:enable (memq (magit-diff-scope)
                                             '(file files))))
      "<5>" (magit-menu-item "Reverse %x" 'magit-reverse
                             '(:enable (not (memq (magit-diff-type)
                                                  '(untracked unstaged)))))
      "<4>" (magit-menu-item "Discard %x" 'magit-discard
                             '(:enable (not (memq (magit-diff-type)
                                                  '(committed undefined)))))
      "<3>" (magit-menu-item "Unstage %x" 'magit-unstage
                             '(:enable (eq (magit-diff-type) 'staged)))
      "<2>" (magit-menu-item "Stage %x" 'magit-stage
                             '(:enable (eq (magit-diff-type) 'unstaged)))
      "<1>" (magit-menu-item "Apply %x" 'magit-apply
                             '(:enable (not (memq (magit-diff-type)
                                                  '(unstaged staged))))))

    (defvar-keymap magit-file-section-map
      ;; Even though this derived map doesn't add any bindings by default,
      ;; it is quite possible that some users would want to add their own.
      :doc "Keymap for `file' sections."
      ;; Emacs names the parent `magit-diff-section-base-map', an
      ;; obsolete alias of `magit-diff-section-map' created at the top
      ;; of magit-diff.el; the alias is not carried and the map is used
      ;; directly (a named departure, same value).
      :parent magit-diff-section-map)

    ;; `magit-hunk-section-smerge-map' and the binding of it under
    ;; `smerge-command-prefix' (`:2519-2531') are deferred with
    ;; smerge-mode itself: Emacs builds that sub-map when
    ;; `smerge-command-prefix' is a valid key, and its commands are
    ;; magit-apply's. The hunk map below is everything else.
    ;; Keymap for `hunk' sections.
    (define magit-hunk-section-map
      (let ((map (make-sparse-keymap)))
        (set-keymap-parent map magit-diff-section-map)
        map))

    ;;----------------------------------------------------------------
    ;; Diff Wash (`magit-diff.el:2595-3020').
    ;;
    ;; The wash functions are placed before `;;; Diff Insert'', whose
    ;; `magit--insert-diff' names `magit-diff-wash-diffs': a Scheme
    ;; library's forward reference warns, where Emacs resolves the
    ;; function cell at call time. A named ordering departure.
    ;;----------------------------------------------------------------

    (define magit-diff-wash-diffs-hook (make-parameter '()))
    ;; ^ `magit-diff-wash-diffs-hook` (`:2629`). **Magit 4.7.2 never
    ;; defines it** - the one reference is the `run-hooks` below, and
    ;; Emacs's `run-hooks` treats an unbound hook as empty. A parameter
    ;; is the tree's spelling of "a hook a user may add to".

    (define magit-diff-conflict-headline-re
      (concat "^"
              (regexp-opt
               ;; Defined in merge-tree.c in this order.
               '("merged"
                 "added in remote"
                 "added in both"
                 "added in local"
                 "removed in both"
                 "changed in both"
                 "removed in local"
                 "removed in remote"))))

    (define magit-diff-headline-re
      (concat "^\\(@@@?\\|diff\\|Submodule\\|"
              "\\* Unmerged path\\|"
              (substring magit-diff-conflict-headline-re 1)
              "\\)"))

    (define magit-diff-statline-re
      (concat "^ ?"
              "\\(.*\\)"     ; file
              "\\( +| +\\)"  ; separator
              "\\([0-9]+\\|Bin\\(?: +[0-9]+ -> [0-9]+ bytes\\)?$\\) ?"
              "\\(\\+*\\)"   ; add
              "\\(-*\\)$"))  ; del

    (define %magit-log-heading-re
      ;; magit-log.el's `magit-log-heading-re' (`:1340'), which
      ;; `magit-diff-wash-diff' scans for to stop at a log heading.
      ;; magit-log is above this library, so the constant is declared
      ;; here (a placement departure). The delimiter is a literal form
      ;; feed, as Magit's is - "Use a form feed instead of a null byte
      ;; as the delimiter because using the latter interferes with the
      ;; graph prefix when ++header is used."
      (let ((ff (string (integer->char 12))))
        (concat "^"
                "\\(?4:[-_/|\\*o<>. ]*\\)" ff
                "\\(?1:[0-9a-fA-F]+\\)?" ff
                "\\(?3:[^" ff "\n]+\\)?" ff
                "\\(?7:[BGUXYREN]\\)?" ff
                "\\(?5:[^" ff "\n]*\\)" ff
                "\\(?6:[^" ff "\n]*\\)" ff
                "\\(?12:[^" ff "\n]+\\)?" ff
                "\\(?2:.*\\)$")))

    (define (magit-diff-wash-diffs args . limit-arg)
      (run-hooks magit-diff-wash-diffs-hook)
      (when (member "--show-signature" args)
        (magit-diff-wash-signature (magit-buffer-revision-oid)))
      (when (any (lambda (a) (string-prefix-p "--color-moved" a)) args)
        (ansi-color-apply-on-region (point-min) (point-max)))
      (when (member "--stat" args)
        (magit-diff-wash-diffstat))
      (let ((limit (and (pair? limit-arg) (car limit-arg))))
        (when (re-search-forward magit-diff-headline-re limit #t)
          (goto-char (pos-bol))
          (magit-wash-sequence (lambda () (magit-diff-wash-diff args)))
          (insert "\n"))))

    (define (magit-diff-wash-signature object)
      (cond
       ((looking-at "^No signature")
        (delete-line))
       ((looking-at "^gpg: ")
        (let ((title #f) (end #f))
          (save-excursion
            (while-e (looking-at "^\\(gpg: \\|Primary key fingerprint: \\|     Subkey fingerprint: \\)")
              (cond
               ((looking-at "^gpg: Good signature from")
                (set! title (magit--propertize-face (magit--eol-substring)
                                                    'magit-signature-good)))
               ((looking-at "^gpg: Can't check signature")
                (set! title (magit--propertize-face (magit--eol-substring)
                                                    '(italic bold)))))
              (forward-line))
            (set! end (point-marker)))
          (magit-insert-section (signature object title)
            (when title
              (magit-insert-heading title))
            (goto-char end)
            (set-marker end #f)
            (insert "\n"))))))

    (define (magit-diff-wash-diffstat)
      (let ((heading #f) (beg (point)))
        (when (re-search-forward "^ ?\\([0-9]+ +files? change[^\n]*\n\\)" #f #t)
          (set! heading (match-string-no-properties 1))
          (magit-delete-match)
          (goto-char beg)
          (magit-insert-section (diffstat)
            (magit-insert-heading
             (propertize heading 'font-lock-face 'magit-diff-file-heading))
            (let ((files '()))
              (while-e (looking-at "^[-0-9]+\t[-0-9]+\t\\(.+\\)$")
                (set! files
                      (cons (magit-decode-git-path
                             (cond-let
                               #(#(file (match-string-no-properties 1)))
                               ((string-match "{.* => \\(.*\\)}" file)
                                (replace-match
                                 (match-string-no-properties 1 file)
                                 #f #f file))
                               ((string-match " => " file)
                                (substring file (match-end 0)))
                               (file)))
                            files))
                (magit-delete-line))
              (set! files (reverse files))
              (while-e (looking-at magit-diff-statline-re)
                (magit-bind-match-strings (file sep cnt add del) #f
                  (magit-delete-line)
                  (when (string-match " +$" file)
                    (set! sep (concat (match-string-no-properties 0 file) sep))
                    (set! file (substring file 0 (match-beginning 0))))
                  (let ((le (%length file)) (ld #f))
                    (set! file (magit-decode-git-path file))
                    (set! ld (%length file))
                    (when (> le ld)
                      (set! sep (concat (make-string (- le ld) #\space) sep))))
                  (magit-insert-section (file (car files))
                    (set! files (cdr files))
                    (insert (magit-format-file 'stat file 'magit-filename))
                    (insert sep cnt " ")
                    (when add
                      (insert (propertize add 'font-lock-face
                                          'magit-diffstat-added)))
                    (when del
                      (insert (propertize del 'font-lock-face
                                          'magit-diffstat-removed)))
                    (insert "\n")))))
            (if (looking-at "^$") (forward-line) (insert "\n"))))))

    (define (magit-diff-wash-diff args)
      ;; `cond-e': Emacs's `cond' has no else arm and answers nil, which
      ;; is how `magit-wash-sequence' learns there is nothing left to
      ;; wash; the Scheme `cond' would answer the unspecified value.
      (cond-e
       ((looking-at "^Submodule")
        (magit-diff-wash-submodule))
       ((looking-at "^\\* Unmerged path \\(.*\\)")
        (let ((file (magit-decode-git-path
                     (match-string-no-properties 1))))
          (magit-delete-line)
          (unless (and (derived-mode-p 'magit-status-mode)
                       (not (member "--cached" args)))
            (magit-insert-section (file file)
              (insert (propertize
                       (format "unmerged   %s%s" file
                               ;; `magit-file-status` stores Emacs's
                               ;; integer character codes.
                               (let ((codes (let ((status (magit-file-status file)))
                                              (and (pair? status)
                                                   (cddr (car status))))))
                                 (cond ((equal? codes (list 68 68)) " (both deleted)")
                                       ((equal? codes (list 68 85)) " (deleted by us)")
                                       ((equal? codes (list 85 68)) " (deleted by them)")
                                       ((equal? codes (list 65 65)) " (both added)")
                                       ((equal? codes (list 65 85)) " (added by us)")
                                       ((equal? codes (list 85 65)) " (added by them)")
                                       ((equal? codes (list 85 85)) "")
                                       (else ""))))
                       'font-lock-face 'magit-diff-file-heading))
              (insert "\n"))))
        #t)
       ((looking-at magit-diff-conflict-headline-re)
        (let ((long-status (match-string-no-properties 0))
              (status "BUG")
              (file #f) (orig #f) (base #f))
          (cond ((equal? long-status "merged")
                 (set! status long-status)
                 (set! long-status #f))
                (else
                 (set! status
                       (cond ((equal? long-status "added in remote") "new file")
                             ((equal? long-status "added in both") "new file")
                             ((equal? long-status "added in local") "new file")
                             ((equal? long-status "removed in both") "removed")
                             ((equal? long-status "changed in both") "changed")
                             ((equal? long-status "removed in local") "removed")
                             ((equal? long-status "removed in remote") "removed")
                             (else (error "BUG: unknown conflict headline ~s"
                                          long-status))))))
          (magit-delete-line)
          (while-e (looking-at
                  "^  \\([^ ]+\\) +[0-9]\\{6\\} \\([a-z0-9]\\{40,\\}\\) \\(.+\\)$")
            (let ((side (match-string-no-properties 1))
                  (name (match-string-no-properties 3)))
              (cond ((equal? side "result") (set! file name))
                    ((equal? side "our")    (set! orig name))
                    ((equal? side "their")  (set! file name))
                    ((equal? side "base")   (set! base name))))
            (magit-delete-line))
          (when orig (set! orig (magit-decode-git-path orig)))
          (when file (set! file (magit-decode-git-path file)))
          (magit-diff-insert-file-section
           (or file base) orig status #f #f #f #f long-status)))
       ;; The files on this line may be ambiguous due to whitespace.
       ;; That's okay. We can get their names from subsequent headers.
       ((looking-at "^diff --\
\\(?:\\(?1:git\\) \\(?:\\(?2:.+?\\) \\2\\)?\
\\|\\(?:cc\\|combined\\) \\(?3:.+\\)\\)")
        (let ((status (cond ((equal? (match-string-no-properties 1) "git")
                             "modified")
                            ((derived-mode-p 'magit-revision-mode) "resolved")
                            (else "unmerged")))
              (orig #f)
              (file (or (match-string-no-properties 2)
                        (match-string-no-properties 3)))
              (header (list (buffer-substring-no-properties
                             (pos-bol) (+ 1 (pos-eol)))))
              (modes #f)
              (rename #f)
              (binary #f)
              (beg (point)))
          (forward-line)
          (while-e (not (or (eobp)
                          (looking-at magit-diff-headline-re)
                          (looking-at %magit-log-heading-re)))
            (cond
             ((looking-at "old mode \\(?:[^\n]+\\)\nnew mode \\(?:[^\n]+\\)\n")
              (set! modes (match-string-no-properties 0)))
             ((looking-at "deleted file .+\n")
              (set! status "deleted"))
             ((looking-at "new file .+\n")
              (set! status "new file"))
             ((looking-at "rename from \\(.+\\)\nrename to \\(.+\\)\n")
              (set! rename (match-string-no-properties 0))
              (set! orig (match-string-no-properties 1))
              (set! file (match-string-no-properties 2))
              (set! status "renamed"))
             ((looking-at "copy from \\(.+\\)\ncopy to \\(.+\\)\n")
              (set! orig (match-string-no-properties 1))
              (set! file (match-string-no-properties 2))
              (set! status "copied"))
             ((looking-at "similarity index .+\n"))
             ((looking-at "dissimilarity index .+\n"))
             ((looking-at "index .+\n"))
             ((looking-at "--- \\(.+?\\)\t?\n")
              (unless (equal? (match-string-no-properties 1) "/dev/null")
                (set! orig (match-string-no-properties 1))))
             ((looking-at "\\+\\+\\+ \\(.+?\\)\t?\n")
              (unless (equal? (match-string-no-properties 1) "/dev/null")
                (set! file (match-string-no-properties 1))))
             ((looking-at "Binary files .+ and .+ differ\n")
              (set! binary #t))
             ((looking-at "Binary files differ\n")
              (set! binary #t))
             ;; TODO Use all combined diff extended headers.
             ((looking-at "mode .+\n"))
             (else
              (error "BUG: Unknown extended header: ~s" (magit--eol-substring))))
            ;; These headers are treated as some sort of special hunk.
            (unless (or (string-prefix-p "old mode" (match-string-no-properties 0))
                        (string-prefix-p "rename" (match-string-no-properties 0)))
              (set! header (cons (match-string-no-properties 0) header)))
            (goto-char (match-end 0)))
          (delete-region beg (point))
          (when orig
            (set! orig (magit-decode-git-path orig)))
          (set! file (magit-decode-git-path file))
          (set! header (reverse header))
          ;; KLUDGE Before v2.54, "git log" ignored "--no-prefix"
          ;; when "-L" is used.
          (when (and (magit-git-version< "2.54")
                     (derived-mode-p 'magit-log-mode)
                     (seq-some (lambda (a) (string-prefix-p "-L" a))
                               (buffer-local-value (current-buffer)
                                                   'magit-buffer-log-args
                                                   '())))
            (when orig
              (set! orig (substring orig 2)))
            (set! file (substring file 2))
            (set! header
                  (list (save-excursion
                          (string-match "diff [^ ]+" (car header))
                          (format "%s %s %s\n"
                                  (match-string-no-properties 0 (car header))
                                  (or orig file)
                                  (or file orig)))
                        (format "--- %s\n" (or orig "/dev/null"))
                        (format "+++ %s\n" (or file "/dev/null")))))
          (set! header (string-join header))
          (magit-diff-insert-file-section
           file orig status modes rename header binary #f)))))

    (define (magit-diff-insert-file-section
             file orig status modes rename header binary long-status)
      (magit-insert-section
          ( file file
            (or (equal? status "deleted")
                (derived-mode-p 'magit-status-mode))
            ':source (and (not (equal? orig file)) orig)
            ':header header
            ':binary binary)
        (magit-insert-heading
         (magit-format-file 'diff file 'magit-diff-file-heading status
                            (and (not (equal? orig file)) orig))
         ;; Emacs's `cond' has no else arm and answers nil; in
         ;; Scheme that is the *unspecified* value, which `concat'
         ;; refuses - so the arm is explicit.
         (cond ((and binary long-status)
                (format " (%s, binary)" long-status))
               ((or binary long-status)
                (format " (%s)" (if binary "binary" long-status)))
               (else #f))
         "\n")
        (when modes
          (magit-insert-section (hunk '(chmod))
            (magit-insert-heading (magit--propertize-face modes 'default))))
        (when rename
          (magit-insert-section (hunk '(rename))
            (magit-insert-heading (magit--propertize-face rename 'default))))
        (magit-wash-sequence magit-diff-wash-hunk)))

    (define (magit-format-file kind file face . rest)
      (funcall (*magit-format-file-function*)
               kind file face
               (and (pair? rest) (car rest))
               (and (pair? rest) (pair? (cdr rest)) (cadr rest))))

    (define (magit-format-file-default _kind file face . rest)
      "Show only the Git status and the filename."
      (let ((status (and (pair? rest) (car rest)))
            (orig (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (propertize (concat (and status (format "%-11s" status))
                            (if orig (format "%s -> %s" orig file) file))
                    'font-lock-face face)))

    ;; The icon formatters need `cl-letf` of a `(symbol-function ...)`
    ;; place, which this tree's cl-letf does not carry, so both signal
    ;; the gap by name rather than half working.
    (define (magit-format-file-all-the-icons kind file face . rest)
      "Show the status, filename and icon (using the `all-the-icons' package).
Not carried: `cl-letf` of a `(symbol-function ...)` place."
      (error "magit-format-file-all-the-icons: `all-the-icons' is not ported"))

    (define (magit-format-file-nerd-icons kind file face . rest)
      "Show the status, filename and icon (using the `nerd-icons' package).
Not carried: `cl-letf` of a `(symbol-function ...)` place."
      (error "magit-format-file-nerd-icons: `nerd-icons' is not ported"))

    ;; Re-declared with its real standard now that the function exists
    ;; (the placeholder above was declared with a signalling thunk).
    (define-custom *magit-format-file-function* magit-format-file-default
      "Function used to format lines representing a file.

This function is used for file headings in diffs, in diffstats and for
lists of files (such as the untracked files).  Depending on the caller,
it receives either three or five arguments; the signature has to be
\\(kind file face &optional status orig).  KIND is one of `diff',
`module', `stat' and `list'."
      :package-version '(magit . "4.3.1")
      :group 'magit-diff
      :type `(radio (function-item magit-format-file-default)
                    (function-item magit-format-file-all-the-icons)
                    (function-item magit-format-file-nerd-icons)
                    function))

    (define (magit-diff-wash-submodule)
      ;; See `show_submodule_summary' in submodule.c and "this" commit.
      (when (looking-at "^Submodule \\([^ ]+\\)")
        (let ((module (match-string-no-properties 1))
              (untracked #f) (modified #f))
          (when (looking-at "^Submodule [^ ]+ contains untracked content$")
            (magit-delete-line)
            (set! untracked #t))
          (when (looking-at "^Submodule [^ ]+ contains modified content$")
            (magit-delete-line)
            (set! modified #t))
          (cond
           ((and (looking-at "^Submodule \\([^ ]+\\) \\([^ :]+\\)\\( (rewind)\\)?:$")
                 (equal? (match-string-no-properties 1) module))
            (let ((range (match-string-no-properties 2))
                  (rewind (match-string-no-properties 3)))
              (magit-delete-line)
              (while-e (looking-at "^  \\([<>]\\) \\(.*\\)$")
                (magit-delete-line))
              (when rewind
                (set! range (replace-regexp-in-string
                             "[^.]\\(\\.\\.\\)[^.]" "..." range #t #t 1)))
              (magit-insert-section (module module #t)
                (magit-insert-heading
                 (magit-format-file 'module module 'magit-diff-file-heading
                                    "modified")
                 " ("
                 (cond (rewind "rewind")
                       ((string-search "..." range) "non-ff")
                       (else "new commits"))
                 (and (or modified untracked)
                      (concat ", "
                              (and modified "modified")
                              (and modified untracked " and ")
                              (and untracked "untracked")
                              " content"))
                 ")")
                (magit-insert-section-body
                  (let ((dir (file-name-as-directory
                              (expand-file-name module (magit-toplevel)))))
                    (call-with-buffer-local 'default-directory dir
                      (lambda ()
                      ;; The module's log is inserted as plain text:
                      ;; calling magit-log's washer needs a seam, since
                      ;; magit-log is above this library (a named
                      ;; departure).
                      (magit-git-wash (lambda (_args)
                                        (insert (magit-git-string "log"
                                                                  "--oneline"
                                                                  "--left-right"
                                                                  range))
                                        #t)
                                      "log" "--oneline" "--left-right" range)
                      (delete-char -1))))))))
           ((and (looking-at "^Submodule \\([^ ]+\\) \\([^ ]+\\) (\\([^)]+\\))$")
                 (equal? (match-string-no-properties 1) module))
            (let ((msg (match-string-no-properties 3)))
              (magit-delete-line)
              (magit-insert-section (module module)
                (magit-insert-heading
                 (magit-format-file 'module module 'magit-diff-file-heading
                                    "submodule")
                 " (" msg ")"))))
           (else
            (magit-insert-section (module module)
              (magit-insert-heading
               (magit-format-file 'module module 'magit-diff-file-heading
                                  "modified")
               " ("
               (and modified "modified")
               (and modified untracked " and ")
               (and untracked "untracked")
               " content)")))))))

    (define (magit-diff-wash-hunk)
      ;; `when-e': Emacs's `when' answers nil when the test fails, and
      ;; `magit-wash-sequence' reads this function's value - the plain
      ;; Scheme `when' answers the *unspecified* value, which is true,
      ;; and the sequence then spins at the line it could not wash.
      (when-e (looking-at "^@\\{2,\\} \\(.+?\\) @\\{2,\\}\\(?: \\(.*\\)\\)?")
        (let* ((ranges (map (lambda (str)
                              (let ((range (map string->number
                                                (split-string
                                                 (substring str 1) ","))))
                                ;; A single line is +1 rather than +1,1.
                                (if (length= range 1)
                                    (nconc range (list 1))
                                    range)))
                            (split-string (match-string-no-properties 1))))
               (about (match-string-no-properties 2))
               (combined (length= ranges 3))
               (value (cons about ranges))
               (beg (point)))
          (magit-insert-section
              ( hunk value #f
                ':combined combined
                ':from-range (if combined (butlast ranges) (car ranges))
                ':to-range (car (last ranges))
                ':about about)
            (forward-line)
            (put-text-property beg (point) 'font-lock-face
                               'magit-diff-hunk-heading)
            (magit-insert-heading)
            (while-e (not (or (eobp) (looking-at "^[^-+ \\]")))
              (forward-line)))
          ;; Emacs's `t' is the last form of the `when's body, so the
          ;; function answers nil when the hunk regexp does not match;
          ;; outside the `when' it would answer true for ever and
          ;; `magit-wash-sequence' would spin.
          #t)))

    (define (magit-diff-expansion-threshold section)
      "Keep new diff sections collapsed if washing takes too long."
      (and (magit-file-section-p section)
           (> (float-time (time-since (magit--refresh-start-time)))
              (*magit-diff-expansion-threshold*))
           'hide))

    (add-hook magit-section-set-visibility-hook
              magit-diff-expansion-threshold)

    ;;----------------------------------------------------------------
    ;; Diff Insert (`magit-diff.el:2535-2593').
    ;;----------------------------------------------------------------

    (define magit-diff--reset-non-color-moved
      '("-c" "color.diff.context=normal"
        "-c" "color.diff.plain=normal" ; historical synonym for context
        "-c" "color.diff.meta=normal"
        "-c" "color.diff.frag=normal"
        "-c" "color.diff.func=normal"
        "-c" "color.diff.old=normal"
        "-c" "color.diff.new=normal"
        "-c" "color.diff.commit=normal"
        "-c" "color.diff.whitespace=normal"))
    ;; "git-range-diff" does not support "--color-moved", so we don't
    ;; need to reset contextDimmed, oldDimmed, newDimmed, contextBold,
    ;; oldBold, and newBold.

    (define (magit-insert-diff)
      "Insert the diff into this `magit-diff-mode' buffer."
      ;; The buffer's argument and file lists are Emacs's nil where
      ;; nothing set them, and Guile's `member' raises on #f where
      ;; Emacs's answers nil; the accessors answer this tree's #f.
      (let ((args (or (magit-buffer-diff-args) '()))
            (files (or (magit-buffer-diff-files) '())))
        (magit--insert-diff #t
          "diff" (magit-buffer-diff-range) "-p" "--no-prefix"
          (and (member "--stat" args) "--numstat")
          (magit-buffer-diff-typearg)
          args "--"
          files)))

    (define (magit--insert-diff keep-error . args)
      ;; GNU Emacs's `magit--insert-diff' (`:2552'). The C's
      ;; `pcase-let' binds the flattened argument list and rebinds
      ;; `magit-git-global-arguments'; the latter is a parameter here,
      ;; and the color-moved arm narrows it once more.
      (let* ((flat (flatten-tree args))
             (cmd (car flat))
             (args (cdr flat)))
        (parameterize ((magit-git-global-arguments
                        (seq-remove (lambda (a)
                                      (equal? a "--literal-pathspecs"))
                                    (magit-git-global-arguments))))
          (let ((args (if (or (equal? cmd "merge-tree")
                              (seq-some (lambda (a)
                                          (string-prefix-p "-C" a))
                                        args))
                          args
                          ;; "We need to generate diffs with
                          ;; `--ita-visible-in-index' so that
                          ;; `magit-stage' can work with intent-to-add
                          ;; files (#4026); when `-C' is used, adding it
                          ;; renders the former ineffective (#5629)."
                          (cons "--ita-visible-in-index" args))))
            (set! args (magit-diff--maybe-add-stat-arguments args))
            (let ((wash (lambda ()
                          (magit--git-wash
                           magit-diff-wash-diffs
                           (if (member "--no-index" args)
                               'wash-anyway
                               (or keep-error #t))
                           cmd args))))
              (if (any (lambda (a) (string-prefix-p "--color-moved" a)) args)
                  (parameterize ((magit-git-global-arguments
                                  (append magit-diff--reset-non-color-moved
                                          (magit-git-global-arguments))))
                    (wash))
                  (wash)))))))

    (define (magit-diff--maybe-add-stat-arguments args)
      (set! args (or args '()))
      (if (member "--stat" args)
          (append (let ((extra (*magit-diff-extra-stat-arguments*)))
                    (if (procedure? extra) (extra) extra))
                  args)
          args))

    (define (magit-diff-use-window-width-as-stat-width)
      "Use the `window-width' as the value of \"--stat-width\"."
      (let ((window (get-buffer-window (current-buffer) 'visible)))
        (and window
             ;; `window-width` the DEFUN is a window's body width; in
             ;; this tree the accessor of that name is the record's
             ;; slot, so `window-body-width` is the C's answer.
             (list (format "--stat-width=%d" (window-body-width window))))))

    ;;----------------------------------------------------------------
    ;; Revision Mode (`magit-diff.el:3021-3081').
    ;;----------------------------------------------------------------

    (defvar-keymap magit-revision-mode-map
      :doc "Keymap for `magit-revision-mode'."
      :parent magit-diff-mode-map
      "j" #'magit-revision-jump)

    (define-derived-mode (magit-revision-mode magit-diff-mode "Magit Rev"
                                              magit-revision-mode-map
                                              magit-revision-mode-hook)
      "Mode for looking at a Git commit.

This mode is documented in info node `(magit)Revision Buffer'.

\\<magit-mode-map>\
Type \\[magit-refresh] to refresh the current buffer.
Type \\[magit-section-toggle] to expand or hide the section at point.
Type \\[magit-visit-thing] to visit the hunk or file at point.

Staging and applying changes is documented in info node
`(magit)Staging and Unstaging' and info node `(magit)Applying'.

\\<magit-hunk-section-map>Type \
\\[magit-apply] to apply the change at point, \
\\[magit-stage] to stage,
\\[magit-unstage] to unstage, \
\\[magit-discard] to discard, or \
\\[magit-reverse] to reverse it.

\\{magit-revision-mode-map}"
      :interactive #f
      :group 'magit-revision
      (magit-hack-dir-local-variables))

    (register-magit-mode-function! 'magit-revision-mode magit-revision-mode)

    (put 'magit-revision-mode 'magit-diff-default-arguments
         '("--stat" "--no-ext-diff"))

    (define (magit-revision-setup-buffer rev args files)
      (magit-setup-buffer 'magit-revision-mode
        (*magit-revision-use-dedicated-buffers*)
        (magit-buffer-revision rev)
        (magit-buffer-diff-range (format "%s^..%s" rev rev))
        (magit-buffer-diff-type 'committed)
        (magit-buffer-diff-args args)
        (magit-buffer-diff-files files)
        (magit-buffer-diff-files-suspended #f)))

    (define (magit-revision-refresh-buffer)
      (set!magit-buffer-revision-oid
       (magit-commit-oid (magit-buffer-revision)))
      (let ((files (magit-buffer-diff-files)))
        (magit-set-header-line-format
         (concat (magit-object-type (magit-buffer-revision))
                 " " (magit-buffer-revision)
                 (cond ((or (not (pair? files)) (null? files)) "")
                       ((null? (cdr files))
                        (concat " limited to file " (car files)))
                       (else
                        (concat " limited to files "
                                (string-join files ", ")))))))
      (magit-insert-section (commitbuf)
        (magit-run-section-hook 'magit-revision-sections-hook)))
    ;; The `intern'/`fboundp' pair the C's `magit--refresh-buffer-function'
    ;; uses is this tree's registry.
    (register-magit-refresh-buffer! 'magit-revision-mode
                                    magit-revision-refresh-buffer)


    (cl-defmethod magit-buffer-value
        (&context (major-mode magit-revision-mode))
      (cons (magit-buffer-revision) (magit-buffer-diff-files)))

    ;; `magit-menu-common-value ((_section magit-diff-section))`
    ;; (`:2467') is deferred: its body is `(magit-diff-scope)', which
    ;; `;;; Diff Information' (`:3595') defines - port it with that
    ;; section, together with the `magit-diff-section-map' family.

    ;;----------------------------------------------------------------
    ;; Merge-Preview Mode (`magit-diff.el:3403')
    ;;
    ;; **Placement**: Emacs's `;;; Revision Message' and
    ;; `;;; Revision Headers' sections (`:3149-3402') are above; this
    ;; section keeps its ported placement after the Hunk-Paint block
    ;; rather than in Emacs's relative order (a placement departure).
    ;;----------------------------------------------------------------

    ;; Emacs's `define-derived-mode' invents `magit-merge-preview-mode-hook';
    ;; this tree's macro takes the name from the caller, so it is declared
    ;; here (a parameter, like every mode hook).
    (define magit-merge-preview-mode-hook (make-parameter '()))

    (defvar-keymap magit-merge-preview-mode-map
      :doc "Keymap for `magit-merge-preview-mode'."
      :parent magit-diff-mode-map)

    (define-derived-mode (magit-merge-preview-mode magit-diff-mode
                                                   "Magit Merge"
                                                   magit-merge-preview-mode-map
                                                   magit-merge-preview-mode-hook)
      "Mode for previewing a merge."
      :interactive #f
      :group 'magit-diff
      (magit-hack-dir-local-variables))

    (put 'magit-merge-preview-mode 'magit-diff-default-arguments
         '("--no-ext-diff"))

    (register-magit-mode-function! 'magit-merge-preview-mode
                                   magit-merge-preview-mode)

    (define (magit-merge-preview-setup-buffer rev)
      (magit-setup-buffer 'magit-merge-preview-mode
        #f
        (magit-buffer-revision rev)
        (magit-buffer-diff-range (format "%s^..%s" rev rev))))

    (define (magit-merge-preview-refresh-buffer)
      (let* ((branch (magit-get-current-branch))
             (head (or branch (magit-rev-verify "HEAD"))))
        (magit-set-header-line-format
         (format "Preview merge of %s into %s"
                 (magit-buffer-revision)
                 (or branch "HEAD")))
        (magit-insert-section (diffbuf)
          (magit--insert-diff #t
                              "merge-tree"
                              (magit-merge-base head
                                                (magit-buffer-revision))
                              head
                              (magit-buffer-revision)))))

    (cl-defmethod magit-buffer-value
        (&context (major-mode magit-merge-preview-mode))
      (magit-buffer-revision))
    ;;------------------------------------------------------------
    ;; Hunk Section (`magit-diff.el:3433-3485').
    ;;------------------------------------------------------------

    (define (magit-hunk-set-window-start section)
      "When SECTION is a `hunk', ensure that its beginning is visible.
It the SECTION has a different type, then do nothing."
      (when (magit-hunk-section-p section)
        (magit-section-set-window-start section)))

    (add-hook magit-section-movement-hook magit-hunk-set-window-start)

    (cl-defmethod magit-section-get-relative-position ((_section magit-hunk-section))
      (nconc (cl-call-next-method)
             (and (region-active-p)
                  (begin
                    (goto-char (pos-bol))
                    (when (looking-at "^[-+]") (forward-line))
                    (while-e (looking-at "^[ @]") (forward-line))
                    (let ((beg (magit-point)))
                      (list (cond
                              ((looking-at "^[-+]")
                               (forward-line)
                               (while-e (looking-at "^[-+]") (forward-line))
                               (while-e (looking-at "^ ") (forward-line))
                               (forward-line -1)
                               (regexp-quote (buffer-substring-no-properties
                                              beg (pos-eol))))
                              (else #f))))))))

    (cl-defmethod magit-section-goto-successor ((section magit-hunk-section)
                                                line char &optional arg)
      (let ()
        (or (magit-section-goto-successor--same section line char)
            (and-let ((parent (magit-get-section
                               (magit-section-ident (oref section parent)))))
              (let* ((children (oref parent children))
                     (siblings (magit-section-siblings section 'prev))
                     (previous (nth (length siblings) children)))
                (if (not arg)
                    (when-let ((sibling (or previous (car (last children)))))
                      (magit-section-goto sibling)
                      #t)
                    (begin
                      (when previous
                        (magit-section-goto previous))
                      (if (and (string? arg)
                               (re-search-forward arg (oref parent end) #t))
                          (goto-char (match-beginning 0))
                          (begin
                            (goto-char (oref (car (last children)) end))
                            (forward-line -1)
                            (while-e (looking-at "^ ") (forward-line -1))
                            (while-e (looking-at "^[-+]") (forward-line -1))
                            (forward-line)))))))
            (magit-section-goto-successor--related section))))

    ;;------------------------------------------------------------
    ;; Revision Sections (`magit-diff.el:3082-3403').
    ;;------------------------------------------------------------

    (define (magit-insert-revision-diff)
      "Insert the diff into this `magit-revision-mode' buffer."
      (magit--insert-diff #t
        "show" "-p" "--format=" "--no-prefix"
        (and (member "--stat" (magit-buffer-diff-args)) "--numstat")
        (magit-buffer-diff-args)
        (magit--rev-dereference (magit-buffer-revision))
        "--" (magit-buffer-diff-files)))

    (define (magit-insert-revision-tag)
      "Insert tag message and headers into a revision buffer.
This function only inserts anything when `magit-show-commit' is
called with a tag as argument, when that is called with a commit
or a ref which is not a branch, then it inserts nothing."
      (when (magit-annotated-tag-p (magit-buffer-revision))
        (magit-insert-section (taginfo)
          (let ((beg (point)))
            ;; "git verify-tag -v" would output what we need, but the gpg
            ;; output is send to stderr and we have no control over the
            ;; order in which stdout and stderr are inserted, which would
            ;; make parsing hard.  We are forced to use "git cat-file tag"
            ;; instead, which inserts the signature instead of verifying
            ;; it.  We remove that later and then insert the verification
            ;; output using "git verify-tag" (without the "-v").
            (magit-git-insert "cat-file" "tag" (magit-buffer-revision))
            (goto-char beg)
            (forward-line 3)
            (delete-region beg (point)))
          (looking-at "^tagger \\([^<]+\\) <\\([^>]+\\)")
          (let ((heading (format "Tagger: %s <%s>"
                                 (match-string-no-properties 1)
                                 (match-string-no-properties 2))))
            (magit-delete-line)
            (magit-insert-heading
             (propertize heading 'font-lock-face
                         'magit-section-secondary-heading)))
          (forward-line)
          (magit-insert-section
              (message #f #f
                ':heading-highlight-face 'magit-diff-revision-summary-highlight)
            (let ((beg (point)))
              (forward-line)
              (magit--add-face-text-property
               beg (point) 'magit-diff-revision-summary))
            (magit-insert-heading)
            (if (re-search-forward "-----BEGIN PGP SIGNATURE-----" #f #t)
                (goto-char (match-beginning 0))
                (goto-char (point-max)))
            (insert "\n"))
          (cond ((re-search-forward "-----BEGIN PGP SIGNATURE-----" #f #t)
                 (let ((beg (match-beginning 0)))
                   (re-search-forward "-----END PGP SIGNATURE-----\n")
                   (delete-region beg (point)))
                 (save-excursion
                   (magit-process-git #t "verify-tag" (magit-buffer-revision)))
                 (magit-diff-wash-signature (magit-buffer-revision)))
                (else (goto-char (point-max))))
          (insert "\n"))))

    (defvar-keymap magit-commit-message-section-map
      :doc "Keymap for `commit-message' sections."
      "<remap> <magit-visit-thing>" 'magit-show-commit
      "<1>" (magit-menu-item "Visit %t" 'magit-show-commit
                             '(:enable (magit-thing-at-point 'git-revision #t))))

    (define (magit-insert-revision-message)
      "Insert the commit message into a revision buffer."
      (magit-insert-section
          (commit-message #f #f
            ':heading-highlight-face 'magit-diff-revision-summary-highlight)
        (cond-let*
          (#(rev (magit-buffer-revision))
           #(msg (with-temp-buffer
                   (save-excursion (magit-rev-insert-format "%B" rev))
                   (magit-revision--wash-message)))
           (save-excursion (insert msg))
           (magit-revision--wash-message-hashes)
           (save-excursion
             (magit--add-face-text-property (point)
                                            (begin (forward-line) (point))
                                            'magit-diff-revision-summary
                                            #t #f #t)
             (magit-insert-heading))
           (goto-char (point-max)))
          ((insert "(no message)\n")))))

    (define (magit-insert-revision-notes)
      "Insert commit notes into a revision buffer."
      (let ((default (or (magit-get "core.notesRef") "refs/notes/commits")))
        (dolist (ref (magit-list-active-notes-refs))
          (when-let* ((rev (magit-buffer-revision))
                      (msg (with-temp-buffer
                             (save-excursion
                               (magit-git-insert "-c"
                                                 (concat "core.notesRef=" ref)
                                                 "notes" "show" rev))
                             (magit-revision--wash-message))))
            (magit-insert-section
                (notes ref (not (equal? ref default))
                  ':heading-highlight-face 'magit-diff-hunk-heading-highlight)
              (save-excursion (insert msg))
              (magit-revision--wash-message-hashes)
              (save-excursion
                (end-of-line)
                (insert (format " (%s)"
                                (propertize (if (string-prefix-p "refs/notes/" ref)
                                                (substring ref 11)
                                                ref)
                                            'font-lock-face 'magit-refname))))
              (magit--add-face-text-property (point)
                                             (begin (forward-line) (point))
                                             'magit-diff-revision-summary
                                             #t #f #t)
              (magit-insert-heading)
              (goto-char (point-max))
              (insert "\n"))))))

    (define (magit-revision--wash-message)
      (call-with-buffer-local
       'major-mode 'git-commit-mode
       (lambda ()
         (hack-dir-local-variables)
         (hack-local-variables-apply)))
      (unless (memv (*git-commit-major-mode*) (list #f 'text-mode))
        (funcall (*git-commit-major-mode*))
        (font-lock-ensure))
      (if (> (point-max) (point-min))
          (begin
            (save-excursion
              (while-e (search-forward "\r\n" #f #t) ; Remove trailing CRs.
                (delete-region (match-beginning 0)
                               (+ (match-beginning 0) 1))))
            (when (*magit-revision-fill-summary-line*)
              (parameterize
                  ((*fill-column-override*
                    (min (*magit-revision-fill-summary-line*)
                         (window-body-width (or (get-buffer-window #f #t)
                                                (selected-window))))))
                (fill-region (point) (pos-eol))))
            (run-hook-wrapped magit-revision-wash-message-hook
                              (lambda (fn)
                                (prog1 #f
                                  (save-excursion (funcall fn)))))
            (buffer-string))
          #f))

    (define (magit-revision--wash-message-hashes)
      (when (*magit-revision-use-hash-sections*)
        (save-excursion
          ;; Start after beg to prevent a (commit text) section from
          ;; starting at the same point as the (commit-message)
          ;; section.
          (while-e (not (eobp))
            (re-search-forward "\\_<" #f 'move)
            (let ((beg (point)))
              (re-search-forward "\\_>" #f #t)
              (when (> (point) beg)
                (let ((text (buffer-substring-no-properties beg (point))))
                  (when (pcase (*magit-revision-use-hash-sections*)
                          ('quickest ; false negatives and positives
                           (and (>= (%length text) 7)
                                (string-match-p "[0-9]" text)
                                (string-match-p "[a-z]" text)))
                          ('quicker  ; false negatives (number-less hashes)
                           (and (>= (%length text) 7)
                                (string-match-p "[0-9]" text)
                                (magit-commit-p text)))
                          ('quick    ; false negatives (short hashes)
                           (and (>= (%length text) 7)
                                (magit-commit-p text)))
                          ('slow
                           (magit-commit-p text)))
                    (put-text-property beg (point)
                                       'font-lock-face 'magit-hash)
                    (let ((end (point)))
                      (goto-char beg)
                      (magit-insert-section (commit text)
                        (goto-char end)))))))))))

    (define (magit-insert-revision-headers)
      "Insert headers about the commit into a revision buffer."
      (magit-insert-section (headers)
        (magit-insert-heading #f
          (and$ (magit-rev-format "%D" (magit-buffer-revision) "--decorate=full")
                (concat (magit-format-ref-labels $) " "))
          (propertize
           (magit-rev-parse (magit--rev-dereference (magit-buffer-revision)))
           'font-lock-face 'magit-hash))
        (let ((beg (point)))
          (magit-rev-insert-format (*magit-revision-headers-format*)
                                   (magit-buffer-revision))
          (magit-insert-revision-gravatars (magit-buffer-revision) beg))
        (when (*magit-revision-insert-related-refs*)
          (when (magit-revision-insert-related-refs-display-p 'parents)
            (dolist (parent (magit-commit-parents (magit-buffer-revision)))
              (magit-insert-section (commit parent)
                (let ((line (magit-rev-format "%h %s" parent)))
                  (string-match "^\\([^ ]+\\) \\(.*\\)" line)
                  (magit-bind-match-strings (hash msg) line
                    (insert "Parent:     ")
                    (insert (propertize hash 'font-lock-face 'magit-hash))
                    (insert " " msg "\n"))))))
          (when (magit-revision-insert-related-refs-display-p 'merged)
            (magit--insert-related-refs
             (magit-buffer-revision) "--merged" "Merged"
             (eq? (*magit-revision-insert-related-refs*) 'all)))
          (when (magit-revision-insert-related-refs-display-p 'contained)
            (magit--insert-related-refs
             (magit-buffer-revision) "--contains" "Contained"
             (memq (*magit-revision-insert-related-refs*) '(all mixed))))
          (when-let ((_ (magit-revision-insert-related-refs-display-p 'follows))
                     (follows (magit-get-current-tag (magit-buffer-revision) #t)))
            (let ((tag (car follows))
                  (cnt (cadr follows)))
              (magit-insert-section (tag tag)
                (insert
                 (format "Follows:    %s (%s)\n"
                         (propertize tag 'font-lock-face 'magit-tag)
                         (propertize (number-to-string cnt)
                                     'font-lock-face 'magit-branch-local))))))
          (when-let ((_ (magit-revision-insert-related-refs-display-p 'precedes))
                     (precedes (magit-get-next-tag (magit-buffer-revision) #t)))
            (let ((tag (car precedes))
                  (cnt (cadr precedes)))
              (magit-insert-section (tag tag)
                (insert (format "Precedes:   %s (%s)\n"
                                (propertize tag 'font-lock-face 'magit-tag)
                                (propertize (number-to-string cnt)
                                            'font-lock-face 'magit-tag))))))
          (insert "\n"))))

    (define (magit-revision-insert-related-refs-display-p sym)
      "Whether to display related branches of type SYM.
Refer to user option `magit-revision-insert-related-refs-display-alist'."
      (if-let ((elt (assq sym (*magit-revision-insert-related-refs-display-alist*))))
          (cdr elt)
          #t))

    (define (magit--insert-related-refs rev arg title remote)
      (when-let ((refs (magit-list-related-branches arg rev (and remote "-a"))))
        (magit-insert-section (related-refs)
          (insert title ":" (make-string (- 10 (%length title)) #\space))
          (dolist (branch refs)
            (if (<= (+ (current-column) 1 (%length branch))
                    (window-body-width (selected-window)))
                (insert " ")
                (insert "\n" (make-string 12 #\space)))
            (insert (propertize branch 'font-lock-face
                                (if (string-prefix-p "remotes/" branch)
                                    'magit-branch-remote
                                    'magit-branch-local))))
          (insert "\n"))))

    ;; The gravatar inserters signal: `gravatar' is not ported, and the
    ;; option is nil by default. The C bodies are `magit-diff.el:3340'
    ;; (`magit-insert-revision-gravatars') and `:3371' (`-gravatar'); the
    ;; callback uses `image-property' `setf' places, which this tree's
    ;; cl-letf does not carry either.
    (define (magit-insert-revision-gravatars rev beg)
      "Insert gravatars for the author and committer of REV.
`gravatar' is not ported."
      (when (and (*magit-revision-show-gravatars*)
                 (*window-system*))
        (error "Gravatars are not ported: `gravatar' is unavailable")))

    (define (magit-insert-revision-gravatar beg rev email regexp)
      (error "Gravatars are not ported: `gravatar' is unavailable"))

    (define (magit-insert-revision-gravatar-cb image size rev marker align-to column)
      (error "Gravatars are not ported: `gravatar' is unavailable"))

    ;;------------------------------------------------------------
    ;; Diff Sections (`magit-diff.el:3486-3530').
    ;;------------------------------------------------------------

    (defvar-keymap magit-unstaged-section-map
      :doc "Keymap for the `unstaged' section."
      "<remap> <magit-visit-thing>" 'magit-diff-unstaged
      "<remap> <magit-stage-files>" 'magit-stage
      "<remap> <magit-delete-thing>" 'magit-discard
      "<3>" (magit-menu-item "Discard all" 'magit-discard)
      "<2>" (magit-menu-item "Stage all" 'magit-stage)
      "<1>" (magit-menu-item "Visit diff" 'magit-diff-unstaged))

    (define-command (magit-jump-to-unstaged . args)
      "Jump to the section \"Unstaged changes\".
With a prefix argument also expand it."
      (interactive "P")
      (%magit-diff-section-jump 'unstaged #f "Unstaged changes"
                                (and (pair? args) (car args))))

    (define (magit-insert-unstaged-changes)
      "Insert section showing unstaged changes."
      (magit-insert-section (unstaged)
        (magit-insert-heading #t "Unstaged changes")
        (magit--insert-diff #f
          "diff" (magit-buffer-diff-args) "--no-prefix"
          "--" (magit-buffer-diff-files))))

    (defvar-keymap magit-staged-section-map
      :doc "Keymap for the `staged' section."
      "<remap> <magit-revert-no-commit>" 'magit-reverse
      "<remap> <magit-delete-thing>" 'magit-discard
      "<remap> <magit-unstage-files>" 'magit-unstage
      "<remap> <magit-visit-thing>" 'magit-diff-staged
      "<4>" (magit-menu-item "Reverse all" 'magit-reverse)
      "<3>" (magit-menu-item "Discard all" 'magit-discard)
      "<2>" (magit-menu-item "Unstage all" 'magit-unstage)
      "<1>" (magit-menu-item "Visit diff" 'magit-diff-staged))

    (define-command (magit-jump-to-staged . args)
      "Jump to the section \"Staged changes\".
With a prefix argument also expand it."
      (interactive "P")
      (%magit-diff-section-jump 'staged #f "Staged changes"
                                (and (pair? args) (car args))))

    (define (magit-insert-staged-changes)
      "Insert section showing staged changes."
      ;; Avoid listing all files as deleted when visiting a bare repo.
      (unless (magit-bare-repo-p)
        (magit-insert-section (staged)
          (magit-insert-heading #t "Staged changes")
          (magit--insert-diff #f
            "diff" "--cached" (magit-buffer-diff-args) "--no-prefix"
            "--" (magit-buffer-diff-files)))))

  
    ;; `magit-bookmark' restores a buffer by asking each mode's
    ;; `MODE-setup-buffer' (`register-magit-setup-buffer!`'s registry,
    ;; this tree's stand-in for Emacs's `intern' of the name).
    (register-magit-setup-buffer! 'magit-diff-mode magit-diff-setup-buffer)
    (register-magit-setup-buffer! 'magit-revision-mode
                                  magit-revision-setup-buffer)
    (register-magit-setup-buffer! 'magit-merge-preview-mode
                                  magit-merge-preview-setup-buffer)

    ;; The section hooks' real standards. The declarations above leave
    ;; them empty because `define-custom' evaluates STANDARD when it
    ;; runs; Emacs's standards name inserters defined later in this
    ;; file, so they are installed here. `magit-insert-xref-buttons'
    ;; is not carried (xref is not ported) and is left out, as are the
    ;; six revision inserters' neighbours' dependencies.
    (magit-diff-sections-hook (list magit-insert-diff))
    (magit-revision-sections-hook
     (list magit-insert-revision-tag
           magit-insert-revision-headers
           magit-insert-revision-message
           magit-insert-revision-notes
           magit-insert-revision-diff))

    ;; The transient half of the five revision-sections jumpers and the
    ;; two changes jumpers (`magit-diff.el:2307-2313', `:3497-3519'):
    ;; the bodies are written out above.
    (magit--register-section-jumper!
     magit-jump-to-revision-headers "Headings" 'headers #f
     magit-insert-revision-headers)
    (magit--register-section-jumper!
     magit-jump-to-revision-message "Message" 'commit-message #f
     magit-insert-revision-message)
    (magit--register-section-jumper!
     magit-jump-to-revision-notes "Notes" 'notes #f
     magit-insert-revision-notes)
    (magit--register-section-jumper!
     magit-jump-to-unstaged "Unstaged changes" 'unstaged #f
     magit-insert-unstaged-changes)
    (magit--register-section-jumper!
     magit-jump-to-staged "Staged changes" 'staged #f
     magit-insert-staged-changes)
    ;; `magit-jump-to-revision-diffstat' and `-diff' are
    ;; `transient-define-suffix' forms above (`magit-diff.el:2316',
    ;; `:2335'), so their description and `:inapt-if-not' are already
    ;; registered by the macro. `magit-jump-to-diffstat-or-diff' is a
    ;; plain command in Emacs (`magit-diff.el:2349') - the diff mode's
    ;; `j' - and gets no suffix metadata.

    ;; `magit-region-highlight-hook`'s standard is
    ;; `(magit-diff-update-hunk-region)` (`magit-mode.el:278'). The
    ;; option is declared in magit-section, which cannot name this
    ;; library's function, so the value is installed here - unless a
    ;; user's saved value already chose one (`saved-value` is the
    ;; symbol property `custom-set-variables` writes).
    (unless (get 'magit-region-highlight-hook 'saved-value)
      (magit-region-highlight-hook
       (list magit-diff-update-hunk-region)))

  ))
