(define-library (schemacs dired)
  ;; This library mirrors GNU Emacs's `lisp/dired.el': the Dired mode -
  ;; the listing's line reader, the commands that move in it, mark in it
  ;; and read file names out of it.
  ;;
  ;; The *file primitives* it is built on are `src/dired.c''s and live in
  ;; `(schemacs diredc)' beside this library: Emacs has both
  ;; `src/dired.c' and `lisp/dired.el', which would want the same file
  ;; name here, and the elisp half keeps the plain one, as
  ;; `minibuffer.sld' keeps it against `minibuf.sld'. The listing itself
  ;; is `(schemacs ls-lisp)' through `insert-directory'.
  ;;
  ;; **`dired-move-to-filename' is exact when our own listing put the
  ;; text there.** Emacs tries the `dired-filename' text property first
  ;; and falls back to `directory-listing-before-filename-regexp' - a
  ;; regexp that has to recognize ISO, western, east-asian and
  ;; comma-separated dates in any locale. `ls-lisp-classify-file'
  ;; propertizes the name before it appends the type indicator, `concat'
  ;; carries the property into the line, `insert' grafts it into the
  ;; buffer, so the first arm is taken and the regexp is the fallback it
  ;; is meant to be. The regexp is ported and measured to agree with
  ;; Emacs on every line shape a listing has, so the fallback is real.
  ;;
  ;; **The subdirectory machinery is in (2026-11-30)**: dired-aux's
  ;; insertion/tree/hide commands (`dired-maybe-insert-subdir` through
  ;; `dired-hide-all`), and dired.el's half that they stand on -
  ;; `dired--hide`/`-unhide`, `dired-subdir-hidden-p`,
  ;; `dired-subdir-min`, `dired-get-subdir-max`,
  ;; `dired-remember-hidden`/`dired-insert-old-subdirs` (so a revert
  ;; puts inserted subdirectories back), the `-b`-switch and
  ;; literal-newline warning machinery, and the four seams dired-aux
  ;; installs as it loads. `dired-mark`'s subdir-headerline branch is
  ;; therefore reachable now.
  ;;
  ;; **What `dired-aux.el` carries here**, so the menus' accounts can
  ;; be read against it: the shell commands and their guess tables, the
  ;; chmod/chgrp/chown/touch family, the relist/add-entry machinery,
  ;; copy/rename/symlink/hardlink and their regexp variants,
  ;; create-directory/create-empty-file, upcase/downcase, the whole
  ;; subdirectory machinery, print, compress, `dired-show-file-type`,
  ;; `dired-clean-directory` (Mark Old Backups), `dired-do-open` and the
  ;; search/replace cluster (the fileloop searches/replaces and the xref
  ;; directory searches, less the multi-isearch commands).
  ;; `dired-copy-filename-as-kill` (`w`) and the dir-locals call
  ;; (`hack-dir-local-variables-non-file-buffer`) are `dired.el`'s.
  ;;
  ;; Not ported yet, and named rather than faked:
  ;;
  ;;   * **the rest of `dired-aux.el`**: byte-compile/load (there is no
  ;;     byte compiler here), the multi-isearch commands (`M-s a`, which
  ;;     wait on multi-isearch) and the diff family (`dired-diff`,
  ;;     `dired-backup-diff`, `dired-compare-directories`, which wait on
  ;;     diff.el and a diff-mode). The menus carry what is still missing
  ;;     item by item, in the comments beside each `easy-menu-define`.
  ;;   * **`dired-save-positions`** (the cursor/window position saving
  ;;     across a revert) and `dired-tree-lessp`'s callers outside
  ;;     insertion.
  ;;   * **wdired**, **`dired-x`**, **`desktop`**, the font-lock
  ;;     keywords and `dired-click-to-select-mode' - each of which is a
  ;;     feature with its own file in Emacs.
  ;; **Ported with the menus (2026-11-30)**: `dired-mark`'s region
  ;; branch (`dired-mark-region`, `region-active-p'), the mark family
  ;; (`dired-toggle-marks`, the regexp and characteristic mark/flag
  ;; commands, `dired-change-marks`, `dired-unmark-all-files' and its
  ;; wraps, the next/previous-marked motions) and
  ;; `dired-hide-details-mode` with the `dired-hide-details-*` invisible
  ;; properties. `dired--hidden-p`'s guard in
  ;; `dired-move-to-end-of-filename` is the C's; the hide-details values
  ;; are different `invisible` symbols, so the two never confuse each
  ;; other.
  ;;
  ;; And the *filesystem* half of the listing: `dired--insert-disk-space'
  ;; IS ported, so the `total N' line ls-lisp writes is deleted, as Emacs
  ;; 31 deletes it - `dired-free-space' defaults to `first' (dired.el:224)
  ;; which that function reads as "remove the line and put the free space
  ;; on the header's colon". `file-system-info' (fileio.c) is ported over
  ;; Guile's FFI, since Guile has no `statvfs' of its own; measured
  ;; against `emacs -Q --batch' and `df -B1', which agree on
  ;; `(15619129344 15577452544 15577452544)' for `/tmp'.
  ;;
  ;; The free space itself is a `display' TEXT PROPERTY on the header's
  ;; colon - `": (15 GiB available)"' over the one character - and the
  ;; renderer draws it: `xdisp.sld' reads the property the way the C's
  ;; `handle_display_prop' does, so the `total' line goes and the free
  ;; space appears on the header, as Emacs 31 shows it.

  (import
    (only (schemacs custom) custom-initialize-default custom-set-default
          define-custom)
    (only (schemacs core easymenu) easy-menu-define)
    ;; the warning `dired-insert-subdir' pops for a file name holding a
    ;; literal newline (`dired--display-filename-with-newline-warning')
    (only (schemacs core warnings) display-warning)
    (only (schemacs button) buttonize)
    (scheme base)
    (scheme char)
    ;; `read' is Guile's, and wants a port where Emacs's takes a
    ;; string - see `dired-get-filename'. `delq' is `dired-buffers-for-dir'
    ;; and `dired-unadvertise' dropping a killed buffer from the registry,
    ;; as the C's `delq' does.
    (only (guile) caddr cadddr cdddr cddddr delq open-input-string read)
    ;; The file primitives this is built on, and their library.
    (only (schemacs diredc) directory-files file-attributes
          file-attribute-size *completion-ignored-extensions*)
    (only (schemacs callproc) call-process)
    (only (schemacs subr) ensure-list with-temp-buffer)
    (only (schemacs fileio)
          directory-file-name expand-file-name file-directory-p
          file-exists-p file-executable-p file-name-absolute-p
          file-name-as-directory
          file-name-directory file-name-nondirectory
          file-name-directory-part file-name-nondirectory-part
          file-readable-p find-file-name-handler)
    (only (schemacs files)
          abbreviate-file-name create-file-buffer get-free-disk-space
          find-file-noselect
          ;; `dired-revert` applies the directory's `.dir-locals.scm` to
          ;; the listing, as `(dired.el:2274)` does.
          hack-dir-local-variables-non-file-buffer
          ;; the two backup-name predicates `dired-flag-auto-save-files`
          ;; and `dired-flag-backup-files` filter with.
          auto-save-file-name-p backup-file-name-p
          ;; `dired-number-of-marked-files` prints the total through the
          ;; user's byte-count formatter (`files.el:1740`); the content
          ;; search reads either a visiting buffer or a temp one
          ;; (`dired.el:4859`), and the regexp default asks for the name
          ;; extension (`file-name-extension`, with its PERIOD argument).
          *byte-count-to-string-function* *insert-directory-program*
          executable-find
          get-file-buffer insert-file-contents file-name-extension
          *delete-by-moving-to-trash*
          *directory-files-no-dot-files-regexp*
          *find-directory-functions*
          ;; `dired--find-file' binds it so that a command works on a
          ;; directory whatever the user's `find-file-run-dired' - the
          ;; C's `(let ((find-file-run-dired t)) ...)'.
          *find-file-run-dired*
          delete-directory delete-file
          directory-listing-before-filename-regexp files--name-absolute-system-p
          find-file find-alternate-file find-file-other-window insert-directory
          ;; `file-truename' is files.el's, and the symlink keywords below
          ;; need it. Its absence was silent: the check is wrapped in the
          ;; `guard' that stands for Elisp's `ignore-errors', so an
          ;; unbound `file-truename' made every symlink look broken -
          ;; `(not (and #f ...))' is true - and the whole listing came out
          ;; in `dired-broken-symlink' with nothing saying why. A missing
          ;; import hid behind a handler meant for a *file* error.
          file-truename file-relative-name
          read-file-name read-directory-name next-read-file-uses-dialog-p
          revert-buffer)
    ;; `indent-rigidly' is indent.el's, and is what gives a dired buffer
    ;; its two-column indent
    (only (schemacs indent) indent-rigidly)
    ;; The buffer, and the buffer-locals Dired keeps on it - including
    ;; `default-directory', which `dired-noselect' reads before this
    ;; library's own `dired-directory' exists, and
    ;; `revert-buffer-function', which `dired-mode' sets to `dired-revert'.
    (only (schemacs buffer)
          *case-fold-search* buffer-list buffer-local-value buffer-modified-p
          call-with-buffer-local
          buffer-name current-buffer default-directory erase-buffer
          get-buffer get-buffer-create kill-all-local-variables major-mode
          restore-buffer-modified-p set!buffer-default-directory
          set!major-mode set-buffer
          *inhibit-read-only*
          set!mode-name set-buffer-local-value! set-buffer-modified-p
          use-local-map with-current-buffer set!buffer-read-only bufferp
          buffer-file-name text-editor-undo-list set!text-editor-undo-list)
    (only (schemacs editfns)
          bobp bolp buffer-substring buffer-substring-no-properties char-after
          char-before delete-region eobp eolp forward-line format
          format-message goto-char
          insert insert-char
          insert-buffer-substring
          line-beginning-position line-end-position message
          point point-marker point-max point-min preceding-char pos-bol
          region-beginning region-end save-excursion subst-char-in-region
          widen)
    (only (schemacs search)
          looking-at looking-at-p match-beginning match-end match-string
          re-search-backward re-search-forward regexp-quote replace-match
          save-match-data search-forward string-match string-match-p)
    ;; `put` - `fns.c`'s symbol property - for `dired-mode`'s
    ;; `mode-class` (below), and what a mode's own properties live in.
    (only (schemacs symbol-props) put)
    (only (schemacs textprop)
          add-text-properties get-char-property get-text-property
          invisible-p next-single-property-change put-text-property
          remove-list-of-text-properties remove-text-properties
          set-text-properties text-property-any)
    (only (schemacs simple)
          *last-command* add-to-invisibility-spec beginning-of-line
          combine-change-calls delete-char
          end-of-line forward-char keyboard-quit kill-append kill-new
          kill-region line-move region-active-p
          remove-from-invisibility-spec special-mode-map string-empty-p)
    ;; `char-to-string' is what `dired-build-subdir-alist' rebuilds an
    ;; escaped subdirectory name with (`dired.el:3896').
    (only (schemacs character) char-to-string)
    ;; the page walk `dired-log''s page header needs
    (only (schemacs pages) backward-page)
    ;; the date that header is headed with
    (only (schemacs timefns) current-time-string)
    ;; `read-answer' is `map-ynp.el''s, which is what `dired-delete-file'
    ;; asks before it deletes a directory with anything in it
    (only (schemacs core map-ynp) read-answer)
    (only (schemacs keymap) define-key set-keymap-parent
          *default-keymap*)
    (only (schemacs command) called-interactively? current-prefix-arg
          define-command prefix-numeric-value quit-condition? uarg->integer)
    
    ;; the markers, from marker.c's own library
    (only (schemacs marker) copy-marker marker-position markerp set-marker)
    ;; `dired-align-file` skips fields and measures columns; its revert
    ;; deletes backwards with `delete-char`.
    (only (schemacs syntax) skip-chars-forward)
    (only (schemacs cmds) delete-char)
    ;; `/=' is data.c's (Emacs's `(/= x y)'), the position test
    ;; `dired-align-file` makes; `eq` on the positions is `eqv?` here.
    (only (schemacs data) /=)
    ;; the three mark faces are dired.el's own `defface's
    (only (schemacs faces) defface)
    ;; the mark keywords are run by font-lock, which `dired-mode' turns on
    (only (schemacs font-lock) font-lock-defaults
          set!font-lock-defaults!)
    (only (schemacs core regexp-opt) regexp-opt)
    (only (schemacs font-core) font-lock-mode)
    (only (schemacs indentc) indent-tabs-mode current-column
          move-to-column)
    (prefix (schemacs keymap) km:)
    (only (schemacs window)
          display-buffer display-buffer-below-selected pop-to-buffer-same-window
          pop-to-buffer
          quit-restore-window quit-window
          switch-to-buffer-other-window
          window-live-p
          with-current-buffer-window with-selected-window)
    ;; the switches prompt, which the C reads with `read-string'; the
    ;; deletion confirmation is `yes-or-no-p', and the marked-file window
    ;; is filled by `completion--insert-strings'
    (only (schemacs minibuffer)
          completion--insert-strings make<history> read-from-minibuffer
          ;; `dired-query` is dired-aux.el's but lives below both this
          ;; library and dired-aux - see its definition in minibuffer.scm.
          dired-query
          yes-or-no-p)
    (only (schemacs frame) *current-frame* *post-command-hook* window-list)
    (only (schemacs subr) add-hook kbd remove remove-hook run-hooks
          run-mode-hooks split-string string-split string-replace user-error
          with-silent-modifications with-temp-buffer)
    ;; `read-char-event` is Emacs's `read-char`, which `dired-change-marks'
    ;; reads its two marks with.
    (only (schemacs keyboard) read-char-event)
    ;; `concat` is `fns.c`'s, and the regexp prompts build with it as the
    ;; C does (`(concat (if current-prefix-arg "Unmark" "Mark") ...)`).
    ;; `length>`/`mapc`/`string-lessp` are the `dired--filename-with-
    ;; newline-p` and `dired-build-subdir-alist` primitives.
    (only (schemacs fns) concat identity length> length= mapc mapcar mapconcat nreverse
          string-lessp)
    ;; `dired-change-marks` refuses a mark character the terminal cannot
    ;; display.
    (only (schemacs international mule) char-displayable-p)
    ;; `read-regexp` is replace.el's, which Emacs autoloads for these
    ;; commands; here it is an import.
    (only (schemacs replace) read-regexp)
    ;; `dired-view-file` is `(view-file file)` (`dired.el:3246`).
    (only (schemacs view) view-file)
    ;; `derived-mode-p` is what `dired-hide-details-mode` and
    ;; `dired-filename-update-invisibility-spec` ask about the buffer's
    ;; mode.
    (only (schemacs core derived) derived-mode-p)
    ;; the macro that makes `dired-hide-details-mode`
    (only (schemacs core easy-mmode) define-minor-mode)
    ;; `dired-hide-details-update-invisibility-spec`'s four `funcall`s.
    (only (schemacs eval) funcall)
    )

  (export
   *dired-buffers*
   *dired-initial-position-hook*
   *dired-subdir-alist*
   dired
   dired-from-menubar
   dired-advertise
   dired-alist-add-1
   dired-build-subdir-alist
   dired-buffers
   dired-buffers-for-dir
   dired-clear-alist
   dired-find-buffer-nocreate
   dired-goto-file
   dired-goto-file-1
   dired-goto-next-file
   dired-goto-next-nontrivial-file
   dired-in-this-tree-p
   dired-initial-position
   dired-internal-noselect
   dired-mark-remembered
   dired-normalize-subdir
   dired-noselect
   dired-read-dir-and-switches
   dired-readin
   dired-readin-insert
   dired-remember-marks
   dired-revert
   dired-sort-other
   dired-sort-set-mode-line
   dired-file-name-at-point
   dired-sort-by-name-regexp
   dired-sort-by-date-regexp
   dired-ls-sorting-switches
   *dired-check-symlinks*
   *dired-switches-in-mode-line*
   *dired-sort-inhibit*
   dired-flagged-face
   dired-mark-face
   dired-marked-face
   dired-delete-entry
   dired-font-lock-keywords
   dired-delete-file
   dired-do-flagged-delete
   dired-fun-in-all-buffers
   dired-get-marked-files
   dired-copy-filename-as-kill
   dired-internal-do-deletions
   dired-log
   dired-log-summary
   dired-map-over-marks
   dired-mark-pop-up
   dired-mark-prompt
   dired-remove-entry
   dired-why
   *dired-clean-confirm-killing-deleted-buffers*
   *dired-clean-up-buffers-too*
   *dired-deletion-confirmer*
   *dired-log-buffer*
   *dired-no-confirm*
   *dired-recursive-deletes*
   dired-subdir-alist
   dired-subdir-regexp
   dired-unadvertise
   set!dired-buffers!
   set!dired-subdir-alist!
   *dired-actual-switches*
   *dired-after-readin-hook*
   *dired-before-readin-hook*
   *dired-del-marker*
   *dired-directory*
   *dired-listing-switches*
   *dired-ls-F-marks-symlinks*
   *dired-marker-char*
   *dired-mode-hook*
   *dired-trivial-filenames*
   dired--hidden-p
   dired-actual-switches
   dired-between-files
   dired-directory
   dired-filename-property
   dired-flag-file-deletion
   dired-get-filename
   dired-insert-directory
   dired--insert-disk-space
   *dired-free-space*
   dired-insert-set-properties
   dired-mark
   dired-marker-regexp
   dired-mode
   dired-mode-map
   dired-move-to-end-of-filename
   dired-move-to-filename
   dired-next-line
   dired-next-dirline
   dired-prev-dirline
   dired-up-directory
   dired-jump dired-jump-other-window
   dired-other-window
   dired-find-file-other-window
   dired-find-alternate-file
   dired-get-file-for-visit
   *dired-movement-style*
   *dired-kill-when-opening-new-dired-buffer*
   dired-next-subdir
   dired-subdir-index
   dired-subdir-max
   dired-previous-line
   dired-repeat-over-lines
   set!dired-actual-switches!
   set!dired-directory!
   dired-unmark
   ;; the mark family ported with the menus (2026-11-30)
   dired-mark-if dired-plural-s dired-file-marker
   dired-mark--region-use-p dired-mark--region-beginning dired-mark--region-end
   *dired-mark-region* *dired-always-read-filesystem*
   dired-re-exe dired-regexp-history
   dired-next-marked-file dired-prev-marked-file dired-toggle-marks
   dired-mark-files-regexp dired-number-of-marked-files
   dired-mark-files-containing-regexp dired-flag-files-regexp
   dired-mark-symlinks dired-mark-directories dired-mark-executables
   dired-mark-files-in-region
   dired-flag-auto-save-files dired-flag-garbage-files
   *dired-garbage-files-regexp* dired-flag-backup-files
   dired-change-marks dired-unmark-all-marks dired-unmark-all-files
   dired-unmark-backward
   dired-display-file dired-view-file *dired-goto-subdir-function*
   *dired-kill-subdir-function* *dired-project-root-function*
   dired-clean-up-after-deletion
   dired-get-subdir dired-do-delete dired-post-do-command
   dired-uncache
   ;; the hide-details mode, its options and its helpers
   dired-hide-details-mode dired-hide-details-mode-variable
   dired-hide-details-update-invisibility-spec
   dired-filename-update-invisibility-spec
   *dired-hide-details-hide-symlink-targets*
   *dired-hide-details-hide-information-lines*
   *dired-hide-details-hide-absolute-location*
   *dired-hide-details-preserved-columns*
   ;; the dired-aux tranche's helpers (2026-11-30)
   dired-re-dir
   dired-current-directory dired-make-absolute dired-make-relative
   dired-string-replace-match
   dired-switches-alist set!dired-switches-alist! dired-subdir-switches
   dired-keep-marker-rename dired-keep-marker-copy dired-keep-marker-hardlink
   dired-keep-marker-symlink dired-keep-marker-relsymlink
   dired-dwim-target dired-copy-preserve-time dired-copy-dereference
   dired-recursive-copies
   dired-chown-program dired-touch-program
   dired-guess-shell-case-fold-search dired-guess-shell-alist-user
   dired-guess-shell-gnutar dired-guess-shell-gzip-quiet
   dired-guess-shell-znew-switches
   ;; the subdirectory machinery's dired.el half (2026-11-30)
   dired-use-ls-dired dired-auto-toggle-b-switch dired--set-auto-toggle-b-switch
   dired-switches-escape-p dired-switches-recursive-p dired--check-use-ls-dired
   dired--find-hidden-pos dired--hide dired--unhide
   dired-unhide-subdir dired-subdir-hidden-p dired-subdir-min
   dired-get-subdir-max dired-remember-hidden dired-insert-old-subdirs
   dired-buffer-more-recently-used-p dired--filename-with-newline-p
   dired--remove-b-switch dired--toggle-b-switch
   dired--display-filename-with-newline-warning
   *dired-insert-subdir-function* *dired-hide-subdir-function*
   *dired-prev-subdir-function*
   )

  (begin

    ;;----------------------------------------------------------------
    ;; The options
    ;;------------------------------------------------------------------

    (define-custom *dired-listing-switches* "-al"
      "Switches passed to `ls' for Dired.  MUST contain the `l' option.
May contain all other options that don't contradict `-l';
may contain even `F', `b', `i' and `s'.  See also the variable
`dired-ls-F-marks-symlinks' concerning the `F' switch.

If you have files with names with embedded newline characters, adding
`b' to the switches will allow Dired to handle those files better.

Options that include embedded whitespace must be quoted
like this: \"--option=value with spaces\"; you can use
`combine-and-quote-strings' to produce the correct quoting of
each option.

On systems such as MS-DOS and MS-Windows, which use `ls' emulation in Lisp,
some of the `ls' switches are not supported; see the doc string of
`insert-directory' in `ls-lisp.el' for more details.

For remote Dired buffers, this option supports connection-local values."
      :type 'string :group 'dired)
    ;; ^ GNU Emacs's `dired-listing-switches' (dired.el:63): "Switches
    ;; passed to `ls' for Dired. MUST contain `l' for proper operation."

    (define-custom dired-subdir-switches #f
      "If non-nil, switches passed to `ls' for inserting subdirectories.
If nil, `dired-listing-switches' is used."
      :group 'dired
      :type '(choice (const :tag "Use dired-listing-switches" nil)
                     (string :tag "Switches")))
    ;; ^ GNU Emacs's `dired-subdir-switches' (dired.el:85), read by
    ;; `dired-do-redisplay`'s subdir arm (`dired-aux.el:2019`).

    (define-custom dired-keep-marker-rename #t
      "Controls marking of renamed files.
If t, files keep their previous marks when they are renamed.
If a character, renamed files (whether previously marked or not)
are afterward marked with that character.
This option affects only files renamed by `dired-do-rename' and
`dired-do-rename-regexp'.  See `wdired-keep-marker-rename'
if you want to do the same for files renamed in WDired mode."
      :type '(choice (const :tag "Keep" t)
                     (character :tag "Mark" :value ?R))
      :group 'dired-mark)
    ;; ^ GNU Emacs's `dired-keep-marker-rename' (dired.el:182). The
    ;; character is a Scheme character here (`#\R`), where Emacs's is the
    ;; integer `?R`; `dired-create-files` accepts either.

    (define-custom dired-keep-marker-copy #\C
      "Controls marking of copied files.
If t, copied files are marked if and as the corresponding original files were.
If a character, copied files are unconditionally marked with that character."
      :type '(choice (const :tag "Keep" t)
                     (character :tag "Mark"))
      :group 'dired-mark)
    ;; ^ GNU Emacs's `dired-keep-marker-copy' (dired.el:195).

    (define-custom dired-keep-marker-hardlink #\H
      "Controls marking of newly made hard links.
If t, they are marked if and as the files linked to were marked.
If a character, new links are unconditionally marked with that character."
      :type '(choice (const :tag "Keep" t)
                     (character :tag "Mark"))
      :group 'dired-mark)
    ;; ^ GNU Emacs's `dired-keep-marker-hardlink' (dired.el:203).

    (define-custom dired-keep-marker-symlink #\Y
      "Controls marking of newly made symbolic links.
If t, they are marked if and as the files linked to were marked.
If a character, new links are unconditionally marked with that character."
      :type '(choice (const :tag "Keep" t)
                     (character :tag "Mark"))
      :group 'dired-mark)
    ;; ^ GNU Emacs's `dired-keep-marker-symlink' (dired.el:211).

    (define dired-keep-marker-relsymlink #\S)
    ;; ^ GNU Emacs's `dired-keep-marker-relsymlink' (dired.el:219) is a
    ;; `defvar`, not a defcustom - so it is a plain variable, read by the
    ;; commands that use it.

    (define-custom dired-dwim-target #f
      "If non-nil, Dired tries to guess a default target directory.
This means: if there is a Dired buffer displayed in some window,
use its current directory, instead of this Dired buffer's
current directory.

You can customize it to prefer either the next window with a Dired buffer,
or the most recently used window with a Dired buffer, or to use any other
function.  When the value is a function, it will be called with no
arguments and is expected to return a list of directories which will
be used as defaults (i.e. default target and \"future history\")
\(though, `dired-dwim-target-defaults' might modify it a bit).
The value t prefers the next windows on the same frame.

The target is used in the prompt for file copy, rename etc."
      :type '(choice
              (const :tag "No guess" nil)
              (function-item :tag "Prefer next windows on the same frame"
                             dired-dwim-target-next)
              (function-item :tag "Prefer next windows on visible frames"
                             dired-dwim-target-next-visible)
              (function-item :tag "Prefer most recently used windows"
                             dired-dwim-target-recent)
              (function :tag "Custom function")
              (other :tag "Try to guess" t))
      :group 'dired)
    ;; ^ GNU Emacs's `dired-dwim-target' (dired.el:241). `dired-aux`
    ;; reads it (and the two `dired-dwim-target-*` functions it names are
    ;; that library's).

    (define-custom dired-copy-preserve-time #t
      "If non-nil, Dired preserves the last-modified time in a file copy.
\(This works on only some systems.)"
      :type 'boolean
      :group 'dired)
    ;; ^ GNU Emacs's `dired-copy-preserve-time' (dired.el:306).

    (define-custom dired-copy-dereference #f
      "If non-nil, Dired dereferences symlinks when copying them.
This is similar to the \"-L\" option for the \"cp\" shell command."
      :type 'boolean
      :group 'dired)
    ;; ^ GNU Emacs's `dired-copy-dereference' (dired.el:312).

    (define-custom dired-recursive-copies 'top
      "Whether Dired copies directories recursively.
If nil, never copy recursively.
`always' means to copy recursively without asking.
`top' means to ask for each directory at top level.
Any other value means to ask for each directory."
      :type '(choice :tag "Copy directories"
                     (const :tag "No recursive copies" nil)
                     (const :tag "Ask for each directory" t)
                     (const :tag "Ask for each top directory only" top)
                     (const :tag "Copy directories without asking" always))
      :group 'dired)
    ;; ^ GNU Emacs's `dired-recursive-copies' (dired.el:5293, in the
    ;; drag-and-drop section); placed here with the other copy options.


    (define-custom dired-guess-shell-case-fold-search #t
      "If non-nil, `dired-guess-shell-alist-default' and
`dired-guess-shell-alist-user' are matched case-insensitively."
      :group 'dired-guess
      :type 'boolean
      :version "29.1")
    ;; ^ GNU Emacs's `dired-guess-shell-case-fold-search' (dired.el:444).

    (define-custom dired-guess-shell-alist-user '()
      "User-defined alist of rules for suggested commands.
These rules take precedence over the predefined rules in the variables
`dired-guess-shell-alist-default' and `dired-guess-shell-alist-optional'
\(to which they are prepended).

Each element of this list looks like

    (REGEXP COMMAND...)

COMMAND will be used if REGEXP matches the file to be processed.
If several files are to be processed, REGEXP has to match all the
files.

Each COMMAND can either be a string or a Lisp expression that evaluates
to a string.  If this expression needs to consult the name of the file for
which the shell commands are being requested, it can access that file name
as the variable `file'.

**In this tree a non-string COMMAND is a procedure of FILE** - Scheme
has no `eval` of Elisp forms - and the alist therefore holds a thunk of
the file name where Emacs holds a quoted form.

The variable `dired-guess-shell-case-fold-search' controls whether
REGEXP is matched case-sensitively."
      :group 'dired-guess
      :type '(alist :key-type regexp :value-type (repeat sexp))
      :version "29.1")
    ;; ^ GNU Emacs's `dired-guess-shell-alist-user' (dired.el:451). The
    ;; default is `()` and a user sets it with `setq`; here it is set by
    ;; calling the parameter (the tree's convention).

    (define-custom dired-guess-shell-gnutar
      (let loop ((exes '("tar" "gtar")))
        (if (null? exes)
            #f
            (if (guard (e (#t #f))
                  (with-temp-buffer
                    (call-process (car exes) #f #t #f "--version")
                    (goto-char (point-max))
                    (re-search-backward "GNU tar" #f #t)))
                (car exes)
                (loop (cdr exes)))))
      "If non-nil, name of GNU tar executable.
\\(E.g., \"tar\" or \"gtar\"\\).  The `z' switch will be used with it for
compressed or gzip'ed tar files.  If you don't have GNU tar, set this
to nil: a pipe using `zcat' or `gunzip -c' will be used."
      :group 'dired-guess
      :type '(choice (const :tag "Not GNU tar" nil)
                     (string :tag "Command name"))
      :version "29.1")
    ;; ^ GNU Emacs's `dired-guess-shell-gnutar' (dired.el:480), whose
    ;; default runs `tar --version' and searches the output - the same
    ;; computation, with `ignore-errors' spelled as a `guard` (it is not
    ;; ported).

    (define-custom dired-guess-shell-gzip-quiet #t
      "Non-nil says pass -q to gzip overriding verbose GZIP environment."
      :group 'dired-guess
      :type 'boolean
      :version "29.1")

    (define-custom dired-guess-shell-znew-switches #f
      "If non-nil, then string of switches passed to `znew', example: \"-K\"."
      :group 'dired-guess
      :type '(choice (const :tag "None" nil)
                     (string :tag "Switches"))
      :version "29.1")

    (define *dired-marker-char* (make-parameter #\*))
    ;; ^ "In Dired, the current mark character. This is what the
    ;; do-commands look for, and what the mark-commands store." The C
    ;; binds it (`(let ((dired-marker-char ?\s)) ...)') to unmark with a
    ;; space, which is a `parameterize' here.

    (define *dired-del-marker* (make-parameter #\D))
    ;; ^ "Character used to flag files for deletion."

    (define-custom *dired-trivial-filenames* "\\`\\.\\.?\\'\\|\\`\\.?#"
      "Regexp of files to skip when finding first file of a directory.
A value of nil means move to the subdir line.
A value of t means move to first file."
      :type '(choice (const :tag "Move to subdir" nil) (const :tag "Move to first" t) regexp) :group 'dired)
    ;; ^ "Regexp of files to skip when looking for the first file to
    ;; move to. If it appears at the beginning of a file name, that file
    ;; is not reached by `dired-next-line'."

    (define *dired-directory* (make-parameter #f))
    (define *dired-actual-switches* (make-parameter #f))
    ;; ^ The two buffer-locals `dired-directory' and
    ;; `dired-actual-switches'. Emacs makes them buffer-local, and the
    ;; accessors below are `buffer-local-value' on the current buffer -
    ;; which is the same shape `(schemacs buffer)' uses for
    ;; `default-directory'.

    (define (dired-directory)
      (buffer-local-value (current-buffer) '*dired-directory*
                           (*dired-directory*)))

    (define (set!dired-directory! value)
      (set-buffer-local-value! (current-buffer) '*dired-directory* value))

    (define (dired-actual-switches)
      (buffer-local-value (current-buffer) '*dired-actual-switches*
                           (*dired-actual-switches*)))

    (define (set!dired-actual-switches! value)
      (set-buffer-local-value! (current-buffer) '*dired-actual-switches* value))

    (define-custom *dired-mode-hook* '()
      "Run at the very end of `dired-mode'."
      :type 'hook :group 'dired)
    (define-custom *dired-before-readin-hook* '()
      "This hook is run before a Dired buffer is read in (created or reverted)."
      :type 'hook :group 'dired)
    (define-custom *dired-after-readin-hook* '()
      "Hook run after each time a file or directory is read by Dired.
After each listing of a file or directory, this hook is run
with the buffer narrowed to the listing."
      :type 'hook :group 'dired)
    ;; ^ "This hook is run before [after] reading a new directory into a
    ;; Dired buffer. It may be used to change `dired-actual-switches'."

    (define dired-filename-property 'dired-filename)
    ;; ^ The property `ls-lisp-classify-file' puts on the name, and the
    ;; one `dired-move-to-filename' looks for.

    ;;----------------------------------------------------------------
    ;; The regexps
    ;;------------------------------------------------------------------

    ;; "These regexps must be tested at beginning-of-line, but are also
    ;; used to search for next matches, so neither omitting `^' nor
    ;; replacing `^' by `\n' (to make it slightly faster) will work."

    (define dired-re-inode-size
      "[0-9 \t]*[.,0-9]*[BkKMGTPEZYRQ]?[ \t]*")
    ;; ^ "Regexp for optional initial inode and file size as made by
    ;; `ls -i -s'."

    (define dired-re-mark "^[^ \n]")
    ;; ^ "Regexp matching a marked line. Important: the match ends just
    ;; after the marker."

    (define dired-re-maybe-mark "^. ")

    (define dired-re-dir
      ;; "The [^:] part after `d' and `l' is to avoid confusion with the
      ;; DOS/Windows-style drive letters in directory names, like in
      ;; `d:/foo'."
      (string-append dired-re-maybe-mark dired-re-inode-size "d[^:]"))

    (define dired-re-sym
      (string-append dired-re-maybe-mark dired-re-inode-size "l[^:]"))

    (define dired-re-special
      (string-append dired-re-maybe-mark dired-re-inode-size "[bcsp][^:]"))

    (define dired-re-exe
      ;; GNU Emacs's `dired-re-exe' (dired.el:621): "match ls permission
      ;; string of an executable file". Emacs builds it with `mapconcat'
      ;; over the three permission strings below, each prefixed with
      ;; `dired-re-maybe-mark' and `dired-re-inode-size'; the concatenation
      ;; is written out because the shape of the answer is the same and
      ;; this is load-time data.
      (let ((prefix (string-append dired-re-maybe-mark dired-re-inode-size)))
        (string-append prefix "-[-r][-w][xs][-r][-w].[-r][-w].\\|"
                       prefix "-[-r][-w].[-r][-w][xs][-r][-w].\\|"
                       prefix "-[-r][-w].[-r][-w].[-r][-w][xst]")))

    (define dired-re-perms "[-bcdlps][-r][-w].[-r][-w].[-r][-w].")
    ;; ^ "Regular expression to match the permission flags in `ls -l'."

    (define dired-re-dot "^.* \\.\\.?/?$")
    ;; ^ "Regexp matching a line whose file name is `.' or `..'."

    (define dired-permission-flags-regexp
      "\\([^ ]\\)[-r][-w]\\([^ ]\\)[-r][-w]\\([^ ]\\)[-r][-w]\\([^ ]\\)")
    ;; ^ The same, as `dired-move-to-end-of-filename' uses it: "Restrict
    ;; perm bits to be non-blank, otherwise this matches one char too
    ;; early (looking backward)".

    (define-custom *dired-ls-F-marks-symlinks* #f
      "Informs Dired about how `ls -lF' marks symbolic links.
Set this to t if `ls' (or whatever program is specified by
`insert-directory-program') with `-lF' marks the symbolic link
itself with a trailing @ (usually the case under Ultrix and macOS).

Example: if `ln -s foo bar; ls -F bar' gives `bar -> foo', set it to
nil (the default), if it gives `bar@ -> foo', set it to t.

Dired checks if there is really a @ appended.  Thus, if you have a
marking `ls' program on one host and a non-marking on another host, and
don't care about symbolic links which really end in a @, you can
always set this variable to t."
      :type 'boolean :group 'dired-mark)
    ;; ^ GNU Emacs's `dired-ls-F-marks-symlinks' (dired.el:157): "Informs
    ;; Dired about how `ls -lF' marks symbolic links. Set this to t if
    ;; `ls' ... with `-lF' marks the symbolic link itself with a trailing
    ;; @", which is the Ultrix/macOS behaviour. Nil, the default, as in
    ;; Emacs, which is what `ln -s foo bar; ls -F bar' gives as
    ;; `bar -> foo'.

    (define-custom dired-chown-program
      (cond ((executable-find "chown") "chown")
            ((file-executable-p "/usr/sbin/chown") "/usr/sbin/chown")
            ((file-executable-p "/etc/chown") "/etc/chown")
            (else "chown"))
      "Name of chown command (usually `chown')."
      :group 'dired :type 'file)
    ;; ^ GNU Emacs's `dired-chown-program' (dired.el:113). Emacs has it
    ;; earlier in the file, among the program options; it sits here with
    ;; the other listing options because this port's option block follows
    ;; the file's own order only as far as it is ported.

    (define-custom dired-use-ls-dired 'unspecified
      "Non-nil means Dired should pass the \"--dired\" option to \"ls\".
If nil, don't pass \"--dired\" to \"ls\".
The special value of `unspecified' means to check whether
`insert-directory-program' supports the \"--dired\" option, and save
the result in this variable.
This is performed the first time `dired-insert-directory'
invokes `insert-directory-program'.

Note that if you set this option to nil, either through choice or
because your \"ls\" program does not support \"--dired\", Dired
will fail to parse some \"unusual\" file names, e.g. those with leading
spaces.  You might want to install ls from GNU Coreutils, which does
support this option.  Alternatively, you might want to use Emacs's
own emulation of \"ls\", by using:
  (setq ls-lisp-use-insert-directory-program nil)
  (require \\='ls-lisp)
This is used by default on MS Windows, which does not have an \"ls\" program.
Note that `ls-lisp' does not support as many options as GNU ls, though.
For more details, see Info node `(emacs)ls in Lisp'."
      :group 'dired
      :type '(choice (const :tag
                            "Use --dired only if `ls' supports it" unspecified)
                     (const :tag "Do not use --dired" nil)
                     (other :tag "Always use --dired" t)))
    ;; ^ GNU Emacs's `dired-use-ls-dired' (dired.el:122). **Nothing here
    ;; reads it yet**: `files.scm`'s `insert-directory` always takes the
    ;; `ls-lisp` arm (its external-`ls` arm is a named gap), so the
    ;; variable is carried for the day that arm is ported;
    ;; `dired--check-use-ls-dired` is what the newline machinery asks
    ;; instead, exactly as the C's comment says it must.

    (define-custom dired-touch-program "touch"
      "Name of touch command (usually `touch')."
      :group 'dired :type 'file)
    ;; ^ GNU Emacs's `dired-touch-program' (dired.el:139).
    ;; `dired-chmod-program` and its `make-obsolete-variable`
    ;; (`dired.el:134`) are not carried: nothing reads it, and
    ;; `make-obsolete-variable` is not ported.

    (define-custom *dired-hide-details-hide-symlink-targets* #t
      "Non-nil means `dired-hide-details-mode' hides symbolic link targets."
      :type 'boolean :version "24.4" :group 'dired)
    ;; ^ GNU Emacs's `dired-hide-details-hide-symlink-targets'
    ;; (dired.el:378).

    (define-custom *dired-hide-details-hide-information-lines* #t
      "Non-nil means `dired-hide-details-mode' hides all but header and file lines."
      :type 'boolean :version "24.4" :group 'dired)
    ;; ^ GNU Emacs's `dired-hide-details-hide-information-lines'
    ;; (dired.el:384).

    (define-custom *dired-hide-details-hide-absolute-location* #f
      "Non-nil means `dired-hide-details-mode' hides directory absolute location."
      :type 'boolean :version "31.1" :group 'dired)
    ;; ^ GNU Emacs's `dired-hide-details-hide-absolute-location'
    ;; (dired.el:390).

    (define-custom *dired-always-read-filesystem* #f
      "Non-nil means revert buffers visiting files before searching them.
By default,  commands like `dired-mark-files-containing-regexp' will
search any buffers visiting the marked files without reverting them,
even if they were changed on disk.  When this option is non-nil, such
buffers are always reverted in a temporary buffer before searching
them: the search is performed on the temporary buffer, the original
buffer visiting the file is not modified."
      :type 'boolean :version "26.1" :group 'dired)
    ;; ^ GNU Emacs's `dired-always-read-filesystem' (dired.el:396).

    (define-custom *dired-mark-region* 'file
      "Defines what commands that mark files do with the active region.

When nil, marking commands don't operate on all files in the
active region.  They process their prefix arguments as usual.

When the value of this option is non-nil, then all Dired commands
that mark or unmark files will operate on all files in the region
if the region is active in Transient Mark mode.

When `file', the region marking is based on the file name.
This means don't mark the file if the end of the region is
before the file name displayed on the Dired line, so the file name
is visually outside the region.  This behavior is consistent with
marking files without the region using the key \\`m' that advances
point to the next line after marking the file.  Thus the number
of keys used to mark files is the same as the number of keys
used to select the region, for example \\`M-2 m' marks 2 files, and
\\`C-SPC M-2 n m' marks 2 files, and \\`M-2 S-<down> m' marks 2 files.

When `line', the region marking is based on Dired lines,
so include the file into marking if the end of the region
is anywhere on its Dired line, except the beginning of the line."
      :type '(choice
              (const :tag "Don't mark files in active region" nil)
              (const :tag "Exclude file name outside of region" file)
              (const :tag "Include the file at region end line" line))
      :group 'dired :version "28.1")
    ;; ^ GNU Emacs's `dired-mark-region' (dired.el:408).

    (define-custom *dired-hide-details-preserved-columns* '()
      "List of columns which are not hidden in `dired-hide-details-mode'."
      :type '(repeat integer) :group 'dired :version "30.1")
    ;; ^ GNU Emacs's `dired-hide-details-preserved-columns'
    ;; (dired.el:532).

    (define (dired--set-auto-toggle-b-switch symbol value)
      ;; GNU Emacs's `dired--set-auto-toggle-b-switch' (dired.el:4125):
      ;; "The :set function for user option
      ;; `dired-auto-toggle-b-switch'."
      ;;
      ;; **Placed before the defcustom, which Emacs has far earlier in
      ;; the file** (`dired.el:553'): a Scheme `define-custom' evaluates
      ;; its keyword values when the form runs, so `:set' must already
      ;; be bound - the ordering rule a `define-key' follows too.
      ;;--------------------------------------------------------------
      (custom-set-default symbol value)
      (when (dired--check-use-ls-dired)
        (if value
            (add-hook *post-command-hook* dired--toggle-b-switch #f #t)
            (remove-hook *post-command-hook* dired--toggle-b-switch #t))
        (for-each (lambda (b)
                    (with-current-buffer b (dired--toggle-b-switch)))
                  (buffer-list))))

    (define-custom dired-auto-toggle-b-switch #f
      "Whether to automatically add or remove the `b' switch.
If non-nil, the function `dired--toggle-b-switch' (which see) is added
to `post-command-hook' in Dired mode, unless the `ls' used by Dired does
not accept the `b' switch."
      :type 'boolean
      :group 'dired
      :initialize custom-initialize-default
      :set dired--set-auto-toggle-b-switch
      :version "31.1")
    ;; ^ GNU Emacs's `dired-auto-toggle-b-switch' (`dired.el:553'). The
    ;; `:initialize #'custom-initialize-default' is Emacs's and it does
    ;; *not* call the `:set' function at declaration time, so loading
    ;; this library does not run `ls'.

    (define (dired--find-hidden-pos start end)
      ;; GNU Emacs's `dired--find-hidden-pos' (dired.el:3467): the
      ;; position of the first character in START..END hidden by
      ;; `dired-hide-subdir' (the `invisible' value `dired'), or nil.
      ;;--------------------------------------------------------------
      (text-property-any start end 'invisible 'dired))

    (define (dired--hidden-p . rest)
      ;; GNU Emacs's `dired--hidden-p' (dired.el:3470): "the line is
      ;; hidden", which the hiding commands mark with `invisible'
      ;; `dired' on the text. `dired-hide-details-mode' hides with other
      ;; `invisible' values (`dired-hide-details-detail' and friends), so
      ;; this test does not see those - the C's `eq' to `dired' is what
      ;; keeps the two apart.
      ;;
      ;; **The `(- pos 1)' that used to be here was a departure**: it is
      ;; the old zero-based interval convention, and the property layer
      ;; is one-based now like the rest of the buffer. It made this
      ;; raise "Args out of range (0)" at point-min the first time a
      ;; command reached it (the mark predicates do).
      ;;--------------------------------------------------------------
      (let ((pos (if (and (pair? rest) (car rest)) (car rest) (point))))
        (eq? (get-char-property pos 'invisible) 'dired)))

    (define (dired-check-switches switches short . rest)
      ;; GNU Emacs's `dired-check-switches': "Return non-nil if the string
      ;; SWITCHES matches LONG or SHORT format."
      ;;--------------------------------------------------------------
      (let ((long (if (pair? rest) (car rest) #f)))
        (and (string? switches)
             (string-match (string-append
                            "\\(\\`\\| \\)-[[:alnum:]]*" short
                            (if long (string-append "\\|--" long "\\>") ""))
                           switches)
             #t)))

    (define (dired-switches-escape-p switches)
      ;; "Do not match things like `--block-size' that happen to contain
      ;; `b'."
      ;;--------------------------------------------------------------
      (dired-check-switches switches "b" "\\(quoting-style=\\)?escape"))

    (define (dired-switches-recursive-p switches)
      ;; GNU Emacs's `dired-switches-recursive-p' (dired.el:1796): "the
      ;; string SWITCHES contains -R or --recursive".
      ;;--------------------------------------------------------------
      (dired-check-switches switches "R" "recursive"))

    (define (dired--check-use-ls-dired)
      ;; GNU Emacs's `dired--check-use-ls-dired' (dired.el:1802):
      ;; "Return non-nil if `ls' supports the \"--dired\" switch."
      ;;
      ;; The C asks `insert-directory-program' itself, because
      ;; `dired-use-ls-dired' may have been set to t by a user whose
      ;; `ls' cannot do it - the comment at dired-insert-subdir's warning
      ;; says so.
      ;;--------------------------------------------------------------
      (= 0 (call-process (*insert-directory-program*) #f #f #f
                         "--dired" "-N")))

    ;;----------------------------------------------------------------
    ;; Reading a line: where the file name is
    ;;------------------------------------------------------------------

    (define (dired-marker-regexp)
      ;; GNU Emacs's `dired-marker-regexp': a line whose first character
      ;; is the current marker.
      ;;--------------------------------------------------------------
      (string-append "^" (regexp-quote (string (*dired-marker-char*)))))

    (define (dired-between-files)
      ;; GNU Emacs's `dired-between-files': "This used to be a regexp
      ;; match of the `total ...' line output by ls, which is slightly
      ;; faster, but that is not very robust; notably, it fails for
      ;; non-english locales."
      ;;--------------------------------------------------------------
      (save-excursion (not (dired-move-to-filename))))

    (define (dired-move-to-filename . rest)
      ;; GNU Emacs's `dired-move-to-filename' (dired.el:3502): "Move to
      ;; the beginning of the filename on the current line. Return the
      ;; position of the beginning of the filename, or nil if none found."
      ;;
      ;; "First try assuming `ls --dired' was used" - here the property
      ;; is written by `ls-lisp-classify-file' and `concat' rather than
      ;; by `--dired', but it is the same property and the same exact
      ;; answer. The regexp is the fallback, and `raise-error' is the
      ;; C's RAISE-ERROR.
      ;;--------------------------------------------------------------
      (let ((raise-error (and (pair? rest) (car rest)))
            (eol (if (and (pair? rest) (pair? (cdr rest))) (cadr rest)
                     (line-end-position))))
        (beginning-of-line)
        ;; The interval tree's positions are the buffer's own, which are
        ;; Emacs's - the C's `find_interval' subtracts `BUF_BEG' and BEG
        ;; is 1, the tree's origin here - so the `(- ... 1)'s that used
        ;; to be here were the tree's old zero-based numbering and moved
        ;; the name one character early.
        (let ((change (next-single-property-change (point)
                                                   dired-filename-property
                                                   #f eol)))
          (cond
           ((and change (< change eol))
            (goto-char change)
            (point))
           ((re-search-forward directory-listing-before-filename-regexp eol #t)
            (goto-char (match-end 0))
            (point))
           ((re-search-forward dired-permission-flags-regexp eol #t)
            ;; "Ha! There *is* a file. Our regexp-from-hell just failed
            ;; to find it."
            (if raise-error
                (error "Unrecognized line!  Check directory-listing-before-filename-regexp"))
            (beginning-of-line)
            #f)
           (raise-error (error "No file on this line"))
           (else #f)))))

    (define (dired-move-to-end-of-filename . rest)
      ;; GNU Emacs's `dired-move-to-end-of-filename' (dired.el:3530):
      ;; "Assumes point is at beginning of filename. On failure, signals
      ;; an error (with non-nil NO-ERROR just returns nil)."
      ;;
      ;; With the property, the end is one lookup. Without it the C
      ;; re-derives the file type from the mode string, guesses symlinks
      ;; by searching for ` -> ', and subtracts characters to undo
      ;; `-F''s marker - which is the cost the property is there to
      ;; avoid.
      ;;
      ;; The C's `if hidden' has its guard and its answer as *siblings*
      ;; in the `let', not inside the else: a hidden line moves point
      ;; nowhere and so reaches the `(error "File line is hidden...")'
      ;; arm. Putting them inside the else, which an earlier version of
      ;; this did, means a hidden line answers nil instead of signalling.
      ;;--------------------------------------------------------------
      (let ((no-error (and (pair? rest) (car rest))))
        (if (get-text-property (point) dired-filename-property)
            ;; no LIMIT, so "no further change" answers #f - the C's
            ;; `(or (next-single-property-change (point) 'dired-filename)
            ;; (1- (point-max)))', whose `1-' is Emacs's own and is kept
            (let ((change (next-single-property-change (point)
                                                       dired-filename-property)))
              (goto-char (or change (- (point-max) 1))))
            (let ((opoint (point))
                  (used-f (dired-check-switches (dired-actual-switches)
                                                "F" "classify"))
                  (eol (line-end-position))
                  (hidden (dired--hidden-p))
                  (file-type #f) (executable #f) (symlink #f))
              (if hidden
                  #f
                  (begin
                    ;; "Find out what kind of file this is" - the C's
                    ;; `save-excursion' wraps this part alone, so it is
                    ;; the movement below that moves point.
                    (save-excursion
                      (if (re-search-backward dired-permission-flags-regexp #f #t)
                          (begin
                            (set! file-type (char-after (match-beginning 1)))
                            (set! symlink (char=? file-type #\l))
                            (set! executable
                                  (and used-f
                                       (string-match "[xst]"
                                                     (string-append
                                                      (match-string 2)
                                                      (match-string 3)
                                                      (match-string 4))))))
                          (if (not no-error) (error "No file on this line"))))
                    ;; "Move point to end of name".
                    (if symlink
                        ;; The `" -> "` separates the link from its
                        ;; target, so its start is the end of the name.
                        ;; When there is none the C does not move point
                        ;; at all - the inner `if' has no else - and the
                        ;; `opoint' test below then answers nil.
                        ;; Answering `eol' here, which the port did,
                        ;; would quietly invent a name rather than fail.
                        (if (search-forward " -> " eol #t)
                            (begin
                              (forward-char -4)
                              (if (and used-f
                                       (*dired-ls-F-marks-symlinks*)
                                       (char=? (char-before) #\@))
                                  (forward-char -1)))
                            #f)
                        ;; "else not a symbolic link": the name runs to
                        ;; the end of the line, and only `-F''s
                        ;; one-character type marker is backed off.
                        ;;
                        ;; This `(goto-char eol)' is the line the port had
                        ;; dropped - it had put one in the *symlink*
                        ;; branch, where the C has none. Without it point
                        ;; never moved, so the test below answered nil for
                        ;; every ordinary file: `dired-get-filename'
                        ;; returned nil for a whole listing whenever the
                        ;; `dired-filename' property was absent.
                        (begin
                          (goto-char eol)
                          ;; "ls -lF marks dirs, sockets, fifos and
                          ;; executables with exactly one trailing
                          ;; character. (Executable bits on symlinks
                          ;; ain't mean a thing, even to ls, but we know
                          ;; it's not a symlink.)"
                          (if (and used-f
                                   (or (memv file-type (list #\d #\s #\p))
                                       executable))
                              (forward-char -1))))))
              (if (or no-error (not (eq? opoint (point))))
                  (if (eq? opoint (point)) #f (point))
                  (error "%s"
                         ;; the C wraps the hidden message in
                         ;; `substitute-command-keys', which is not
                         ;; ported, so the `\\[...]' stands as itself
                         (if hidden
                             "File line is hidden, type \\[dired-hide-subdir] to unhide"
                             "No file on this line")))))))
    (define (dired-unhide-subdir)
      ;; GNU Emacs's `dired-unhide-subdir' (dired.el:3263).
      ;;--------------------------------------------------------------
      (with-silent-modifications
        (dired--unhide (dired-subdir-min) (dired-subdir-max))))

    (define (dired-subdir-hidden-p dir)
      ;; GNU Emacs's `dired-subdir-hidden-p' (dired.el:3269): is the
      ;; subdirectory DIR's body hidden? `dired-goto-subdir` is
      ;; dired-aux's and arrives through the seam.
      ;;--------------------------------------------------------------
      (save-excursion
        (let ((goto (*dired-goto-subdir-function*)))
          (and goto (goto dir) (dired--hidden-p)))))

    (define (dired-subdir-min)
      ;; GNU Emacs's `dired-subdir-min' (dired.el:3274): "Point at
      ;; beginning of current subdir or error." The C's
      ;; `(dired-prev-subdir 0 t t)' is dired-aux's, through the seam.
      ;;--------------------------------------------------------------
      (save-excursion
        (let ((prev (*dired-prev-subdir-function*)))
          (if (not (and prev (prev 0 #t #t)))
              (error "Not in a subdir!")
              (point)))))

    (define (dired-get-filename . rest)
      ;; GNU Emacs's `dired-get-filename' (dired.el:3280): "In Dired,
      ;; return name of file mentioned on this line."
      ;;
      ;; LOCALP is `no-dir', `verbatim', t or nil, and
      ;; NO-ERROR-IF-NOT-FILEP treats `.' and `..' as regular names.
      ;;--------------------------------------------------------------
      (let* ((localp (if (pair? rest) (car rest) #f))
             (no-error-if-not-filep (and (pair? rest) (pair? (cdr rest))
                                         (cadr rest)))
             ;; The C's `(and dired-subdir-alist
             ;; (dired-subdir-hidden-p (dired-current-directory)))':
             ;; reading a name on a hidden line means unhiding the
             ;; subdir first (the characters are still there, but
             ;; `dired-move-to-filename' checks `dired--hidden-p') and
             ;; hiding it again afterwards.
             (hidden (and (pair? (dired-subdir-alist))
                          (dired-subdir-hidden-p (dired-current-directory))))
             (already-absolute #f)
             (p1 #f)
             (p2 #f)
             (file #f))
        (when hidden (dired-unhide-subdir))
        ;; The C is `(save-excursion (if (setq p1 (dired-move-to-filename
        ;; ...)) (setq p2 (dired-move-to-end-of-filename ...))))': the
        ;; two moves are how the name is *found*, and point is left where
        ;; the caller had it. Without the `save-excursion' - which this
        ;; did not have - every caller that asks on a line and then
        ;; carries on from point is moved to the end of the name:
        ;; `dired-remember-marks' then read its mark character from the
        ;; wrong place and `dired-remind-marks' loop never advanced.
        (save-excursion
          (set! p1 (dired-move-to-filename (not no-error-if-not-filep)))
          (if p1
              (set! p2 (dired-move-to-end-of-filename no-error-if-not-filep))))
        (when hidden
          ;; the C's `(dired-hide-subdir 1)' - dired-aux's, through the
          ;; seam, and called where the C calls it (which moves point to
          ;; the next subdir line, as `dired-hide-subdir' does).
          (let ((hide (*dired-hide-subdir-function*)))
            (and hide (hide 1))))
        (set! file (and p1 p2 (buffer-substring p1 p2)))
        (when file
          ;; "Get rid of the mouse-face property that file names have" -
          ;; the property is on the string `buffer-substring' answered
          ;; with, which is why that line exists in the C at all.
          ;; `string-length' and not `length': Emacs's `length' takes a
          ;; string and Guile's does not - it is the list length, and a
          ;; string is not a list.
          (set-text-properties 0 (string-length file) '() file)
          ;; "Unquote names quoted by ls or by dired-insert-directory.
          ;; This code was written using `read' to unquote."
          (let loop ()
            (if (string-match "\\([^\\]\\|\\`\\)\\(\"\\)" file)
                (begin
                  (set! file (replace-match "\\\"" #f #t file 1))
                  (loop))))
          ;; Emacs's `read' takes a *string*; Guile's takes a port, so
          ;; the string has to be wrapped in one.
          (set! file (read (open-input-string (string-append "\"" file "\"")))))
        ;; "Hence we don't need to worry about converting `\\' back to `\'"
        (set! already-absolute (and file (files--name-absolute-system-p file)))
        (cond
         ((not file) #f)
         ((eq? localp 'verbatim) file)
         ((and (not no-error-if-not-filep)
               (member file '("." "..")))
          (error "Cannot operate on `.' or `..'"))
         ((and (eq? localp 'no-dir) already-absolute)
          (file-name-nondirectory-part file))
         (already-absolute
          ;; the C wraps the name for a file name handler that is not
          ;; `safe-magic' - handlers are not ported, so the name stands
          file)
         ((eq? localp 'no-dir) file)
         ;; The C has this arm and the last one separately, differing only
         ;; in the same handler wrapping; and both *concatenate* rather
         ;; than expand. That is what keeps `.' and `..' as themselves:
         ;; `expand-file-name' would turn `.' into the directory and `..'
         ;; into its parent, and `dired-goto-next-nontrivial-file''s test
         ;; - which asks whether the name is `.' or `..' - then never
         ;; matches, so point stays on the `.' line.
         (else (string-append (dired-current-directory localp) file)))))

    (define (dired-repeat-over-lines arg function)
      ;; GNU Emacs's `dired-repeat-over-lines': "This version skips
      ;; non-file lines."
      ;;--------------------------------------------------------------
      (let ((pos (point-marker)))
        (beginning-of-line)
        (let loop ((arg arg))
          (when (and (> arg 0) (not (eobp)))
            (set! arg (- arg 1))
            (beginning-of-line)
            (let skip ((looping #t))
              (when (and looping (not (eobp)))
                (if (dired-between-files)
                    (begin (forward-line 1) (skip (not (eobp))))
                    (set! looping #f))))
            (save-excursion
              (forward-line 1)
              (set-marker pos (point)))
            (save-excursion (function))
            ;; "Advance to the next line - actually, to the line that
            ;; *was* next. (If FUNCTION inserted some new lines in
            ;; between, skip them.)"
            (goto-char (marker-position pos))
            (loop arg)))
        (let loop ((arg arg))
          (when (and (< arg 0) (not (bobp)))
            (set! arg (+ arg 1))
            (forward-line -1)
            (let skip ((looping #t))
              (when (and looping (not (bobp)))
                (if (dired-between-files)
                    (begin (forward-line -1) (skip (not (bobp))))
                    (set! looping #f))))
            (beginning-of-line)
            (save-excursion (function))
            (loop arg)))
        (set-marker pos #f)
        (dired-move-to-filename)))

    (define (dired-align-file beg end)
      "Align the fields of a file to the ones of surrounding lines.
BEG..END is the line where the file info is located."
      ;; GNU Emacs's `dired-align-file' (dired.el:1672). "Some versions
      ;; of ls try to adjust the size of each field so as to just hold
      ;; the largest element ... So when a single line is output, the
      ;; size of each field is just big enough for that one output. Thus
      ;; when dired refreshes one line, the alignment of this line w.r.t
      ;; the rest is messed up ... Since this is purely aesthetic, it is
      ;; of utmost importance that it doesn't mess up anything like
      ;; `dired-move-to-filename'. To this end, we limit ourselves to
      ;; adding spaces only, and to only add them at places where there
      ;; was already at least one space."
      ;;
      ;; **Markers do not do arithmetic in Scheme** (`(> file (point))'
      ;; is a type error where Elisp coerces), so the comparisons read
      ;; `marker-position' - the C's `file' and `other' are markers from
      ;; the `copy-marker' below on, and plain positions before it.
      ;;--------------------------------------------------------------
      (save-excursion
        (let ((file #f) (file-col #f) (other #f) (other-col #f))
          ;; "Check that there is indeed a file, and that there is another
          ;; adjacent file with which to align, and that additional spaces
          ;; are needed to align the filenames."
          (when
              (and
               (begin
                 (goto-char beg)
                 (set! file (dired-move-to-filename #f end))
                 file)
               (begin (set! file-col (current-column)) file-col)
               (begin
                 (set! other
                       (or (and (begin (goto-char beg)
                                       (= 0 (forward-line -1)))
                                (dired-move-to-filename))
                           (and (begin (goto-char beg)
                                       (= 0 (forward-line 1)))
                                (dired-move-to-filename))))
                 other)
               (begin (set! other-col (current-column)) other-col)
               (/= file other)
               ;; "Make sure there is some work left to do."
               (> other-col file-col))
            ;; "If we've only looked at the line above, check to see if
            ;; the line below exists as well and if so, align with the
            ;; shorter one."
            (when (and (< other file)
                       (begin (goto-char beg) (= 0 (forward-line 1)))
                       (dired-move-to-filename))
              (let ((alt-col (current-column)))
                (when (< alt-col other-col)
                  (set! other-col alt-col)
                  (set! other (point)))))
            ;; "Keep positions up-to-date when we insert stuff."
            (if (> other file) (set! other (copy-marker other)))
            (set! file (copy-marker file))
            ;; "Main loop."
            (goto-char beg)
            (skip-chars-forward " ")    ; "Skip to the first field."
            (let loop ()
              (when (and (> other-col file-col)
                         ;; "Don't touch anything just before (and after)
                         ;; the beginning of the filename."
                         (> (marker-position file) (point)))
                ;; "We're now just in front of a field, with a space
                ;; behind us."
                (let* ((curcol (current-column))
                       ;; "Nums are right-aligned."
                       (num-align (looking-at-p "[0-9]"))
                       ;; "Let's look at the other line, in the same
                       ;; column ... Let's find the distance to the
                       ;; alignment-point (either the beginning or the end
                       ;; of the next field, depending on whether this
                       ;; field is left or right aligned)."
                       (align-pt-offset
                        ;; "It is never TRT to realign the first column of
                        ;; file's data. But the code below does attempt to
                        ;; realign the first column if there's no whitespace
                        ;; before it, so we force it to let the first column
                        ;; alone."
                        (if (= curcol 0)
                            0
                            (save-excursion
                              (goto-char other)
                              (move-to-column curcol)
                              (if (looking-at
                                   (concat
                                    (if (eqv? (char-before) #\space)
                                        " *"
                                        "[^ ]* *")
                                    (if num-align "[0-9][^ ]*" "")))
                                  (- (match-end 0) (match-beginning 0))
                                  #f))))
                       ;; "Now, the number of spaces to insert is
                       ;; align-pt-offset minus the distance to the
                       ;; equivalent point on the current line."
                       (spaces
                        (if (not num-align)
                            align-pt-offset
                            (and align-pt-offset
                                 (save-excursion
                                   (skip-chars-forward "^ ")
                                   (- align-pt-offset
                                      (- (current-column) curcol)))))))
                  (if (and spaces (> spaces 0))
                      (begin
                        (set! file-col (+ spaces file-col))
                        (if (> file-col other-col)
                            (set! spaces (- spaces (- file-col other-col))))
                        (insert-char #\space spaces 'inherit)
                        ;; "Let's just make really sure we did not mess up."
                        (if (not (save-excursion
                                   (eqv? (dired-move-to-filename)
                                        (marker-position file))))
                            ;; "Damn! We messed up: let's revert the
                            ;; change."
                            (delete-char (- spaces)))))
                  ;; "Now skip to next field."
                  (skip-chars-forward "^ ")
                  (skip-chars-forward " ")
                  (loop))))
            (set-marker file #f)))))

    (define (dired-insert-directory dir switches . rest)
      ;; GNU Emacs's `dired-insert-directory' (dired.el:1806): "Insert a
      ;; directory listing of DIR, Dired style. If HDR is non-nil, insert
      ;; a header line with the directory name."
      ;;
      ;; The C's three arms are its two ways of *running* `ls' and the
      ;; one way of not running it. Only the last is here - this editor
      ;; lists with `ls-lisp' everywhere - and so are only the pieces of
      ;; the tail that follow from it. Named rather than faked:
      ;;
      ;;   * `--dired -N' and the `-d' the wildcard arm prepends: they
      ;;     are for `insert-directory-program'.
      ;;   * the quoting of `\' and `^M' the C does "unless ls quoted
      ;;     them for us". ls-lisp does not quote, so a name holding
      ;;     either comes through as itself; Emacs would show `\\' and
      ;;     `\015'. It needs `replace-match' carrying the match's own
      ;;     text properties, which is a piece of its own.
      ;;   * `dired--insert-disk-space', which runs `df'.
      ;;   * the wildcard line and `dired--make-directory-clickable'.
      ;;--------------------------------------------------------------
      (let ((opoint (point))
            (file-list (if (pair? rest) (car rest) #f))
            (wildcard (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (hdr (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                      (caddr rest))))
        ;; "If FILE-LIST is non-nil, list only those files" - the C's
        ;; `((or file-list dir-wildcard) ...)' arm, one
        ;; `insert-directory` per file. `dir-wildcard` is not carried:
        ;; it needs `insert-directory-wildcard-in-dir-p` and the
        ;; `insert-directory-program` arm (`ls` as a subprocess). The
        ;; C's "insert a space if the line does not start with one" is
        ;; what makes the line a Dired entry, and `dired-align-file`
        ;; pads the single-line fields out to the surrounding listing's
        ;; columns.
        (if file-list
            (for-each
             (lambda (f)
               (let ((beg (point)))
                 (insert-directory f switches #f #f)
                 (save-excursion
                   (goto-char beg)
                   (unless (looking-at-p " ")
                     (insert " ")))
                 ;; "Re-align fields, if necessary."
                 (dired-align-file beg (point))))
             file-list)
            (insert-directory dir switches wildcard (not wildcard)))
        ;; "If we used --dired and it worked, the lines are already
        ;; indented. Otherwise, indent them."
        (if (not (save-excursion (goto-char opoint) (looking-at-p "  ")))
            (call-with-buffer-local
             'indent-tabs-mode #f
             (lambda () (indent-rigidly opoint (point) 2))))
        ;; "Insert text at the beginning to standardize things."
        (let ((content-point opoint))
          (save-excursion
            (goto-char opoint)
            (when (and (or hdr wildcard)
                       (not (and (looking-at "^  \\(.*\\):$")
                                 (file-name-absolute-p (match-string 1)))))
              (let* ((dir-indent "  ")
                     (dir-name (directory-file-name
                                (file-name-directory-part dir))))
                (insert dir-indent dir-name ":\n"))
              (set! content-point (point))))
          (set! content-point (dired--insert-disk-space opoint dir))
          (dired-insert-set-properties content-point (point)))))

    (define-custom *dired-free-space* 'first
      "Whether and how to display the disk space usage info in Dired buffers.
If nil, don't display.
If `separate', display on a separate line, and include both the used
and the free disk space.
If `first', the default, display only the free disk space on the first
line, following the directory name."
      :type '(choice (const :tag "On separate line, display both used and free space" separate) (const :tag "On first line, after directory name, display only free space" first) (const :tag "Don't display disk space usage" nil)) :group 'dired :version "29.1")
    ;; ^ GNU Emacs's `dired-free-space' (dired.el:224), whose default is
    ;; `first': "Whether and how to display the disk space usage info in
    ;; Dired buffers. If nil, don't display. If `separate', display on a
    ;; separate line ... If `first', the default, display only the free
    ;; disk space on the first line, following the directory name."

    (define (dired--insert-disk-space beg file)
      ;; GNU Emacs's `dired--insert-disk-space' (dired.el:1960): "Try to
      ;; insert the amount of free space."
      ;;
      ;; With `dired-free-space' at its default `first', the C deletes the
      ;; `total' line the listing wrote and puts the free space on the
      ;; header's colon - as a `display' TEXT PROPERTY, which is how that
      ;; text replaces the colon rather than following it. `xdisp' draws
      ;; that property, so the line reads `  /tmp: (15 GiB available)' as
      ;; Emacs 31's does. The chain is measured: `(get-free-disk-space
      ;; "/tmp")' answers "15 GiB", Emacs's own answer for it.
      ;;--------------------------------------------------------------
      (save-excursion
        (goto-char beg)
        (if (not (re-search-forward "^ *\\(total\\)" #f #t))
            beg
            (begin
              (if (or (not (*dired-free-space*))
                      (eq? (*dired-free-space*) 'first))
                  ;; `delete-region' takes the buffer's own positions,
                  ;; which are Emacs's; the two `(- ... 1)'s that were
                  ;; here were the old zero-based conversion, and at
                  ;; `point-min' the first of them asked for position 0.
                  (delete-region (match-beginning 0)
                                 (line-beginning-position 2))
                  (replace-match "total used in directory" #f #f #f 1))
              (let ((available (get-free-disk-space file)))
                (if (not available)
                    beg
                    (cond
                     ((eq? (*dired-free-space*) 'separate)
                      (end-of-line)
                      (insert " available " available)
                      (beginning-of-line)
                      (point))
                     ((eq? (*dired-free-space*) 'first)
                      (goto-char beg)
                      ;; The C tests `(memq system-type '(windows-nt
                      ;; ms-dos))' to choose " *[A-Za-z]:/" over " */";
                      ;; this tree has no `system-type', and the second is
                      ;; the one every path here is.
                      (when (and (looking-at " */")
                                 (begin (end-of-line)
                                        (char=? (char-after (- (point) 1)) #\:)))
                        ;; the C's `(put-text-property (1- (point))
                        ;; (point) 'display ...)' - positions are the
                        ;; buffer's own, so the two `(- ... 1)'s that
                        ;; were here are gone
                        (put-text-property (- (point) 1) (point) 'display
                                           (string-append ": (" available
                                                          " available)")
                                           (current-buffer)))
                      (forward-line 1)
                      (point))
                     (else beg))))))))

    (define (dired-insert-set-properties beg end)
      ;; GNU Emacs's `dired-insert-set-properties' (dired.el:2087): "Add
      ;; various text properties to the lines in the region, from BEG to
      ;; END."
      ;;
      ;; The invisible properties the hide-details mode toggles *are*
      ;; carried now, with `dired-hide-details-preserved-columns'. The
      ;; C's `dired-filename-display-length' ellipsis overlays,
      ;; `dired-click-to-select-mode' keymap and `dired-mouse-drag-files'
      ;; keymap are not - those features (dired.el:2091, :2115-2137) are
      ;; not ported, so the name gets only the `dired-filename',
      ;; `mouse-face' and `help-echo' properties the rest of the tree
      ;; reads.
      ;;
      ;; Positions are the buffer's own - the C's `find_interval'
      ;; subtracts `BUF_BEG' (intervals.c:614) and BEG is 1 here.
      ;;--------------------------------------------------------------
      (save-excursion
        (goto-char beg)
        ;; The C's `(while (< (point) end) ...)'. Scheme has no `while',
        ;; and `while' is not one - it is Elisp's, and an unbound `while'
        ;; swallows the whole command into a key that does nothing.
        (let loop ()
         (when (< (point) end)
          (guard (e (#t #f))
            (if (not (dired-move-to-filename))
                (unless (or (looking-at-p "^$")
                            (looking-at-p dired-subdir-regexp))
                  ;; "put-text-property (line-beginning-position)
                  ;; (1+ (line-end-position)) 'invisible
                  ;; 'dired-hide-details-information".
                  (put-text-property (line-beginning-position)
                                     (+ 1 (line-end-position))
                                     'invisible 'dired-hide-details-information))
                (begin
                  ;; The detail block: from just after the mark column to
                  ;; the character before the name. The C gives the
                  ;; columns in `dired-hide-details-preserved-columns'
                  ;; back with `invisible' nil, walking the non-space runs.
                  (save-excursion
                    ;; The C's `(opoint (goto-char (1+ (pos-bol))))' -
                    ;; the `goto-char' is part of the binding, because
                    ;; the run walk below starts from the line's second
                    ;; character. Without the move the first search has
                    ;; its bound behind point ("Invalid search bound").
                    (let ((detail-end (- (point) 1))
                          (opoint (goto-char (+ 1 (pos-bol))))
                          (i 0))
                      (put-text-property opoint detail-end
                                         'invisible
                                         'dired-hide-details-detail)
                      (let loop2 ()
                        (when (re-search-forward "[^ ]+" detail-end #t)
                          (set! i (+ i 1))
                          (when (memv i (*dired-hide-details-preserved-columns*))
                            (put-text-property opoint (point) 'invisible #f))
                          (set! opoint (point))
                          (loop2)))))
                  ;; The name itself: `add-text-properties beg (1+ end)'
                  ;; with END the last character of the name.
                  (let ((name-beg (point))
                        (name-end (save-excursion
                                    (dired-move-to-end-of-filename)
                                    (- (point) 1))))
                    (add-text-properties
                     name-beg (+ 1 name-end)
                     (list dired-filename-property #t
                           'mouse-face 'highlight
                           'help-echo "mouse-2: visit this file in other window"))
                    ;; "put-text-property (+ end 5) (line-end-position)
                    ;; 'invisible 'dired-hide-details-link" - the five
                    ;; characters are the " -> " before a link's target.
                    (when (< (+ name-end 5) (line-end-position))
                      (put-text-property (+ name-end 5) (line-end-position)
                                         'invisible
                                         'dired-hide-details-link))))))
          (forward-line 1)
          (loop)))))

    ;;----------------------------------------------------------------
    ;; Moving
    ;;------------------------------------------------------------------

    (define (dired--trivial-next-line arg)
      ;; GNU Emacs's `dired--trivial-next-line' (`dired.el:2997'):
      ;; "Move down ARG lines, then position at filename." The two
      ;; variables the C `let`-binds are buffer-locals here, so the
      ;; dynamic binding is `call-with-buffer-local' - a `parameterize'
      ;; would bind the global default and leave a buffer-local value in
      ;; place.
      ;;--------------------------------------------------------------
      (call-with-buffer-local 'line-move-visual #f
        (lambda ()
          (call-with-buffer-local 'goal-column #f
            (lambda () (line-move arg #t)))))
      ;; "We never want to move point into an invisible line."
      (let loop ()
        (if (and (invisible-p (point))
                 (not (if (and arg (< arg 0)) (bobp) (eobp))))
            (begin (forward-char (if (and arg (< arg 0)) -1 1))
                   (loop))
            #f))
      (dired-move-to-filename))

    (define-command (dired-next-line arg)
      "Move down ARG lines, then position at filename.
The argument ARG (interactively, prefix argument) says how many lines
to move; the default is one line.

Whether to skip empty lines and how to move from last line
is controlled by `dired-movement-style'."
      ;; the C's `(interactive "^p" dired-mode)' - `^' is the
      ;; `handle-shift-selection' marker and `p' the numeric prefix
      (interactive (list (uarg->integer 1 (current-prefix-arg))))
      (if (*dired-movement-style*)
          (dired--move-to-next-line arg dired--trivial-next-line)
          (dired--trivial-next-line arg)))

    (define (dired--move-to-next-line arg jumpfun)
      ;; GNU Emacs's `dired--move-to-next-line' (`dired.el:3020'): the
      ;; walk that `dired-movement-style''s `cycle', `cycle-files',
      ;; `bounded' and `bounded-files' values drive. `(decf arg moving-down)'
      ;; is the C's, on one slot: the subtraction is written out because
      ;; the value of a `set!' is not the value the C reads back.
      ;;--------------------------------------------------------------
      (let ((wrapped #f)
            (old-arg arg)
            (old-position (begin (dired-move-to-filename) (point)))
            (moving-down (if (> arg 0) 1 -1)))
        (let loop ()
          (if (not (= arg 0))
              (begin
                (jumpfun moving-down)
                (if (= old-position (point))
                    (cond
                     ((memq (*dired-movement-style*) '(cycle cycle-files))
                      ;; "Argument not changing on the second wrap means
                      ;; infinite loop with no files found."
                      (if (and wrapped (eqv? old-arg arg))
                          (set! arg 0)
                          (goto-char (if (> moving-down 0)
                                         (point-min)
                                         (point-max))))
                      (set! wrapped #t))
                     ((*dired-movement-style*)
                      ;; Either `bounded' or anything else non-nil.
                      (let inner ()
                        (if (and (dired-between-files)
                                 (or (eq? (*dired-movement-style*) 'bounded-files)
                                     (not (dired-get-subdir)))
                                 (not (= arg 0)))
                            (begin
                              (jumpfun (- moving-down))
                              ;; "Point not moving means infinite loop."
                              (if (= old-position (point))
                                  (set! arg 0)
                                  (set! old-position (point)))
                              (inner))
                            #f))
                      ;; Encountered a boundary, so let's stop movement.
                      (set! arg (if (and (dired-between-files)
                                         (or (eq? (*dired-movement-style*)
                                                  'bounded-files)
                                             (not (dired-get-subdir))))
                                    0
                                    moving-down)))
                     (else #f)))
                (if (not (and (dired-between-files)
                              (or (memq (*dired-movement-style*)
                                        '(cycle-files bounded-files))
                                  (not (dired-get-subdir)))))
                    ;; Has moved to a non-empty line; this movement does
                    ;; make sense.
                    (set! arg (- arg moving-down)))
                (set! old-position (point))
                (loop))
              #f))))

    (define-command (dired-previous-line arg)
      "Move up ARG lines, then position at filename.
The argument ARG (interactively, prefix argument) says how many lines
to move; the default is one line.

Whether to skip empty lines and how to move from first line
is controlled by `dired-movement-style'."
      (interactive (list (uarg->integer 1 (current-prefix-arg))))
      ;; the C's `(dired-next-line (- (or arg 1)))'
      (dired-next-line (- (if arg arg 1))))

    ;;----------------------------------------------------------------
    ;; Marking
    ;;------------------------------------------------------------------

    (define (dired-mark--region-use-p)
      ;; GNU Emacs's `dired-mark--region-use-p' (dired.el:1095): "Whether
      ;; Dired marking commands should act on region."
      ;;--------------------------------------------------------------
      (and (*dired-mark-region*)
           (region-active-p)
           (> (region-end) (region-beginning))))

    (define (dired-mark--region-beginning)
      ;; GNU Emacs's `dired-mark--region-beginning' (dired.el:1101):
      ;; "Return the value of the region beginning aligned to Dired file
      ;; lines."
      ;;--------------------------------------------------------------
      (if (dired-mark--region-use-p)
          (save-excursion
            (goto-char (region-beginning))
            (line-beginning-position))
          (point-min)))

    (define (dired-mark--region-end)
      ;; GNU Emacs's `dired-mark--region-end' (dired.el:1109): "Return the
      ;; value of the region end aligned to Dired file lines."
      ;;--------------------------------------------------------------
      (if (dired-mark--region-use-p)
          (save-excursion
            (goto-char (region-end))
            (if (if (eq? (*dired-mark-region*) 'line)
                    (not (bolp))
                    (get-text-property (- (point) 1) 'dired-filename))
                (line-end-position)
                (line-beginning-position)))
          (point-max)))

    (define (dired-plural-s count)
      ;; GNU Emacs's `dired-plural-s' (dired.el:4455): the "s" a message
      ;; adds for anything but one.
      (if (= 1 count) "" "s"))

    (define (%dired-mark-if predicate msg)
      ;; The body of GNU Emacs's `dired-mark-if' (dired.el:918), with
      ;; PREDICATE as a thunk - the same rendering `dired-repeat-over-lines'
      ;; uses for the function it calls on each line. Emacs's macro binds
      ;; `dired-marker-char' dynamically in the callers; here that is a
      ;; `parameterize' around the call, so this procedure reads the
      ;; parameter once into MARKER and uses that throughout, as the
      ;; macro's expansion does.
      ;;--------------------------------------------------------------
      (parameterize ((*inhibit-read-only* #t))
        (let ((use-region-p (dired-mark--region-use-p))
              (beg (dired-mark--region-beginning))
              (end (dired-mark--region-end))
              (marker (*dired-marker-char*))
              (count 0))
          (save-excursion
            (when msg
              (message "%s %ss%s%s..."
                       (cond ((char=? marker #\space) "Unmarking")
                             ((char=? marker (*dired-del-marker*)) "Flagging")
                             (else "Marking"))
                       msg
                       (if (char=? marker (*dired-del-marker*))
                           " for deletion"
                           "")
                       (if use-region-p " in region" "")))
            (goto-char beg)
            (let loop ()
              (when (< (point) end)
                (when (predicate)
                  (unless (char=? (char-after) marker)
                    (delete-char 1)
                    (insert marker)
                    (set! count (+ count 1))))
                (forward-line 1)
                (loop)))
            (when msg
              (message "%s %s%s %s%s%s"
                       count msg (dired-plural-s count)
                       (if (char=? marker #\space) "un" "")
                       (if (char=? marker (*dired-del-marker*))
                           "flagged"
                           "marked")
                       (if use-region-p " in region" ""))))
          (and (> count 0) count))))

    (define-syntax dired-mark-if
      ;; GNU Emacs's `dired-mark-if' (dired.el:918) as a macro, so that a
      ;; caller writes PREDICATE where Emacs writes it - it is evaluated
      ;; with point at the beginning of each line, and may move point.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((dired-mark-if predicate msg)
         (%dired-mark-if (lambda () predicate) msg))))

    (define-command (dired-next-marked-file arg . rest)
      "Move to the ARGth next marked file.
ARG is the numeric prefix argument and defaults to 1.
If WRAP is non-nil, which happens interactively, wrap around
to the beginning of the buffer and search from there, if no
marked file is found after this line.
Optional argument OPOINT specifies the buffer position to
return to if no ARGth marked file is found; it defaults to
the position where this command was invoked."
      (interactive "p\np")
      ;; GNU Emacs's `dired-next-marked-file' (dired.el:4588). WRAP is
      ;; the second interactive `p' - a number when a key runs this, nil
      ;; as `(null wrap)' in the C means no wrap - and OPOINT the
      ;; optional third argument.
      ;;--------------------------------------------------------------
      (let ((wrap (and (pair? rest) (car rest)))
            (opoint (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (or opoint (set! opoint (point)))
        (if (if (> arg 0)
                (re-search-forward dired-re-mark #f #t arg)
                (begin
                  (beginning-of-line)
                  (re-search-backward dired-re-mark #f (- arg))))
            (dired-move-to-filename)
            (if wrap
                (begin
                  (message "(Wraparound for next marked file)")
                  (goto-char (if (> arg 0) (point-min) (point-max)))
                  (dired-next-marked-file arg #f opoint))
                (begin
                  (goto-char opoint)
                  (error "No next marked file"))))))

    (define-command (dired-prev-marked-file arg . rest)
      "Move to the ARGth previous marked file.
ARG is the numeric prefix argument and defaults to 1.
If WRAP is non-nil, which happens interactively, wrap around
to the end of the buffer and search backwards from there, if
no ARGth marked file is found before this line."
      (interactive "p\np")
      ;; GNU Emacs's `dired-prev-marked-file' (dired.el:4612).
      ;;--------------------------------------------------------------
      (dired-next-marked-file (- arg) (and (pair? rest) (car rest))))

    (define (dired-file-marker file)
      ;; GNU Emacs's `dired-file-marker' (dired.el:4621): "Return FILE's
      ;; marker, or nil if unmarked."
      ;;--------------------------------------------------------------
      (save-excursion
        (and (dired-goto-file file)
             (begin
               (beginning-of-line)
               (if (not (char=? #\space (char-after)))
                   (char-after)
                   #f)))))

    (define (dired-mark-files-in-region start end)
      ;; GNU Emacs's `dired-mark-files-in-region'.
      ;;--------------------------------------------------------------
      (parameterize ((*inhibit-read-only* #t))
        (if (> start end) (error "Start > End"))
        (goto-char start)                ; assumed at beginning of line
        (let loop ()
          (when (< (point) end)
            (let skip ((looping #t))
              (when (and looping (< (point) end))
                (if (dired-between-files)
                    (begin (forward-line 1) (skip (< (point) end)))
                    (set! looping #f))))
            (if (and (not (looking-at-p dired-re-dot))
                     (not (dired--hidden-p))
                     (dired-get-filename #f #t))
                (begin (delete-char 1) (insert (*dired-marker-char*))))
            (forward-line 1)
            (loop)))))

    (define-command (dired-mark arg interactive)
      "Mark the file at point in the Dired buffer.
If the region is active in Transient Mark mode, mark all files
in the region if `dired-mark-region' is non-nil.
Otherwise, with a prefix arg, mark files on the next ARG lines.

If on a subdir headerline, mark all its files except `.' and `..'.

Use \\[dired-unmark-all-files] to remove all marks
and \\[dired-unmark] on a subdir to remove the marks in
this subdir."
      (interactive (list (current-prefix-arg) #t))
      ;; GNU Emacs's `dired-mark' (dired.el:4647). Its second cond
      ;; branch - `(dired-get-subdir)' marking a whole subdirectory - is
      ;; left out: it calls `dired-mark-subdir-files', which is
      ;; dired-aux.el's and not yet ported. Nothing here can create an
      ;; inserted subdirectory either, so the branch is unreachable until
      ;; that work lands. The region branch and the plain line walk are
      ;; the C's.
      (cond
       ;; "Mark files in the active region."
       ((and interactive (*dired-mark-region*)
             (region-active-p)
             (> (region-end) (region-beginning)))
        (save-excursion
          (let ((beg (region-beginning))
                (end (region-end)))
            (dired-mark-files-in-region
             (begin (goto-char beg) (line-beginning-position))
             (begin
               (goto-char end)
               (if (if (eq? (*dired-mark-region*) 'line)
                       (not (bolp))
                       (get-text-property (- (point) 1) 'dired-filename))
                   (line-end-position)
                   (line-beginning-position)))))))
       ;; "Mark the current (or next ARG) files."
       (else
        (parameterize ((*inhibit-read-only* #t))
          (dired-repeat-over-lines
           ;; "The C's `(prefix-numeric-value arg)'" - the raw prefix is
           ;; what the interactive spec hands over (`(list
           ;; current-prefix-arg t)'), and the *number* is what the walk
           ;; needs. Passing the raw value straight through made `m',
           ;; `d' and `u' fail with "Wrong type argument in position 2:
           ;; #f" whenever no prefix was typed - which is every time -
           ;; because `(> #f 0)' is not a test the walk can make.
           (uarg->integer 1 arg)
           (lambda ()
             (if (or (not (looking-at-p dired-re-dot))
                     ;; "Don't skip symlinks to `.', `..', etc."
                     (save-excursion
                       (re-search-forward dired-permission-flags-regexp #f #t)
                       (char=? (char-after (match-beginning 1)) #\l))
                     (not (equal? (*dired-marker-char*) (*dired-del-marker*))))
                 (begin (delete-char 1)
                        (insert (*dired-marker-char*))))))))))

    (define-command (dired-unmark arg interactive)
      "Unmark the file at point in the Dired buffer."
      (interactive (list (current-prefix-arg) #t))
      (parameterize ((*dired-marker-char* #\space))
        (dired-mark arg interactive)))

    (define-command (dired-flag-file-deletion arg interactive)
      "In Dired, flag the current line's file for deletion."
      (interactive (list (current-prefix-arg) #t))
      (parameterize ((*dired-marker-char* (*dired-del-marker*)))
        (dired-mark arg interactive)))

    ;;----------------------------------------------------------------
    (define-command (dired-unmark-backward arg)
      "In Dired, move up lines and remove marks or deletion flags there.
Optional prefix ARG says how many lines to unmark/unflag; default
is one line.
If the region is active in Transient Mark mode, unmark all files
in the active region."
      (interactive (list (uarg->integer 1 (current-prefix-arg))))
      ;; GNU Emacs's `dired-unmark-backward' (dired.el:4719), whose
      ;; `(interactive "p")' this tree spells with `uarg->integer'.
      ;;--------------------------------------------------------------
      (dired-unmark (- arg) #t))

    (define-command (dired-toggle-marks)
      "Toggle marks: marked files become unmarked, and vice versa.
Flagged files (indicated with flags such as `C' and `D', not
with `*') are not affected, and `.' and `..' are never toggled.
As always, hidden subdirs are not affected.

In Transient Mark mode, if the mark is active, operate on the contents
of the region if `dired-mark-region' is non-nil.  Otherwise, operate
on the whole buffer."
      (interactive '())
      ;; GNU Emacs's `dired-toggle-marks' (dired.el:4728). The C's
      ;; `(apply #'subst-char-in-region (point) (1+ (point)) (if ...))'
      ;; passes FROM and TO as the two-element list; here they are the
      ;; two final arguments.
      ;;--------------------------------------------------------------
      (save-excursion
        (parameterize ((*inhibit-read-only* #t))
          (let ((beg (dired-mark--region-beginning))
                (end (dired-mark--region-end)))
            (goto-char beg)
            (let loop ()
              (when (< (point) end)
                (unless (or (dired-between-files)
                            (looking-at-p dired-re-dot))
                  (if (char=? #\space (char-after))
                      (subst-char-in-region (point) (+ 1 (point))
                                            #\space (*dired-marker-char*))
                      (subst-char-in-region (point) (+ 1 (point))
                                            (*dired-marker-char*) #\space)))
                (forward-line 1)
                (loop)))))))

    ;;----------------------------------------------------------------
    ;; Commands to mark or flag files based on their characteristics
    ;;------------------------------------------------------------------
    ;; `dired.el:4759-5038'.

    (define dired-regexp-history (make<history> '()))
    ;; ^ GNU Emacs's `dired-regexp-history' (dired.el:4759): "History
    ;; list of regular expressions used in Dired commands." A history
    ;; record here, as every history is, because that is what the prompt
    ;; adds its answer to.

    (define-command (dired-mark-files-regexp regexp . rest)
      "Mark all files matching REGEXP for use in later commands.
A prefix argument means to unmark them instead.
`.' and `..' are never marked.

If the region is active in Transient Mark mode, mark files
only in the active region if `dired-mark-region' is non-nil.

REGEXP is an Emacs regexp, not a shell wildcard.  Thus, use `\\.o$' for
object files--just `.o' will mark more than you might think."
      (interactive
       (list (read-regexp
              (concat (if (current-prefix-arg) "Unmark" "Mark")
                      " files (regexp): ")
              ;; "Add more suggestions into the default list" - the
              ;; current file's name and its extension. `read-regexp`
              ;; here takes one default rather than Emacs's default
              ;; *list*, so the first is what the prompt shows; the
              ;; list is still the shape Emacs builds.
              (cons #f
                    (list (dired-get-filename #t #t)
                          (let ((fn (dired-get-filename #f #t)))
                            (and fn
                                 (concat (regexp-quote
                                          (file-name-extension fn #t))
                                         "\\'")))))
              dired-regexp-history)
             (if (current-prefix-arg) #\space #f)))
      ;; GNU Emacs's `dired-mark-files-regexp' (dired.el:4767).
      ;;--------------------------------------------------------------
      (parameterize ((*dired-marker-char*
                      (or (and (pair? rest) (car rest))
                          (*dired-marker-char*))))
        (dired-mark-if
         (and (not (looking-at-p dired-re-dot))
              (not (eolp))              ; empty line
              (not (dired--hidden-p))
              (let ((fn (dired-get-filename #t #t)))
                (and fn (string-match-p regexp fn))))
         "matching file")))

    (define-command (dired-number-of-marked-files)
      "Display the number and total size of the marked files."
      (interactive '())
      ;; GNU Emacs's `dired-number-of-marked-files' (dired.el:4799). The
      ;; cl-loop over the files sums `file-attribute-size' of every
      ;; string entry; the `t' that DISTINGUISH-ONE-MARKED can put in
      ;; front is not a string and contributes nothing, as the C's
      ;; `when (stringp file)' does.
      ;;--------------------------------------------------------------
      (let* ((files (dired-get-marked-files #f #f #f #t))
             (nmarked
              (cond ((null? (cdr files)) 0)
                    ((and (= (length files) 2) (eq? (car files) #t)) 1)
                    (else (length files))))
             (size
              (let loop ((rest files) (sum 0))
                (cond ((null? rest) sum)
                      ((string? (car rest))
                       (loop (cdr rest)
                             (+ sum (file-attribute-size
                                     (file-attributes (car rest))))))
                      (else (loop (cdr rest) sum))))))
        (if (= nmarked 0)
            (message "No marked files")
            (message "%d marked file%s (%s total size)"
                     nmarked
                     (if (= nmarked 1) "" "s")
                     ((*byte-count-to-string-function*) size)))))

    (define-command (dired-mark-files-containing-regexp regexp . rest)
      "Mark all files with contents containing REGEXP for use in later commands.
A prefix argument means to unmark them instead.
`.' and `..' are never marked.

If the region is active in Transient Mark mode, mark files
only in the active region if `dired-mark-region' is non-nil.

Note that if a file is visited in an Emacs buffer, and
`dired-always-read-filesystem' is nil, this command will
look in the buffer without revisiting the file, so the results might
be inconsistent with the file on disk if its contents has changed
since it was last visited."
      (interactive
       (list (read-regexp
              (concat (if (current-prefix-arg) "Unmark" "Mark")
                      " files containing (regexp): ")
              #f dired-regexp-history)
             (if (current-prefix-arg) #\space #f)))
      ;; GNU Emacs's `dired-mark-files-containing-regexp'
      ;; (dired.el:4823). Its `when' has a value here - the predicate is
      ;; read - so it is an `if' with an explicit #f.
      ;;--------------------------------------------------------------
      (parameterize ((*dired-marker-char*
                      (or (and (pair? rest) (car rest))
                          (*dired-marker-char*))))
        (dired-mark-if
         (and (not (looking-at-p dired-re-dot))
              (not (eolp))              ; empty line
              (not (dired--hidden-p))
              (let ((fn (dired-get-filename #f #t)))
                (if (and fn (file-readable-p fn)
                         (not (file-directory-p fn)))
                    (let ((prebuf (get-file-buffer fn)))
                      (message "Checking %s" fn)
                      ;; "For now we do it inside emacs. Grep might be
                      ;; better if there are a lot of files."
                      (if (and prebuf (not (*dired-always-read-filesystem*)))
                          (with-current-buffer prebuf
                            (save-excursion
                              (goto-char (point-min))
                              (re-search-forward regexp #f #t)))
                          (with-temp-buffer
                            (insert-file-contents fn)
                            (goto-char (point-min))
                            (re-search-forward regexp #f #t))))
                    #f)))
         "matching file")))

    (define-command (dired-flag-files-regexp regexp)
      "In Dired, flag all files containing the specified REGEXP for deletion.
The match is against the non-directory part of the filename.  Use `^'
  and `$' to anchor matches.  Exclude subdirs by hiding them.
`.' and `..' are never flagged."
      (interactive
       (list (read-regexp "Flag for deletion (regexp): "
                          #f dired-regexp-history)))
      ;; GNU Emacs's `dired-flag-files-regexp' (dired.el:4865).
      ;;--------------------------------------------------------------
      (dired-mark-files-regexp regexp (*dired-del-marker*)))

    (define-command (dired-mark-symlinks unflag-p)
      "Mark all symbolic links.
With prefix argument, unmark or unflag all those files.
If the region is active in Transient Mark mode, mark files
only in the active region if `dired-mark-region' is non-nil."
      (interactive (list (current-prefix-arg)))
      ;; GNU Emacs's `dired-mark-symlinks' (dired.el:4875).
      ;;--------------------------------------------------------------
      (parameterize ((*dired-marker-char*
                      (if unflag-p #\space (*dired-marker-char*))))
        (dired-mark-if (looking-at-p dired-re-sym) "symbolic link")))

    (define-command (dired-mark-directories unflag-p)
      "Mark all directory file lines except `.' and `..'.
With prefix argument, unmark or unflag all those files.
If the region is active in Transient Mark mode, mark files
only in the active region if `dired-mark-region' is non-nil."
      (interactive (list (current-prefix-arg)))
      ;; GNU Emacs's `dired-mark-directories' (dired.el:4884).
      ;;--------------------------------------------------------------
      (parameterize ((*dired-marker-char*
                      (if unflag-p #\space (*dired-marker-char*))))
        (dired-mark-if (and (looking-at-p dired-re-dir)
                            (not (looking-at-p dired-re-dot)))
                       "directory file")))

    (define-command (dired-mark-executables unflag-p)
      "Mark all executable files.
With prefix argument, unmark or unflag all those files.
If the region is active in Transient Mark mode, mark files
only in the active region if `dired-mark-region' is non-nil."
      (interactive (list (current-prefix-arg)))
      ;; GNU Emacs's `dired-mark-executables' (dired.el:4895).
      ;;--------------------------------------------------------------
      (parameterize ((*dired-marker-char*
                      (if unflag-p #\space (*dired-marker-char*))))
        (dired-mark-if (looking-at-p dired-re-exe) "executable file")))

    (define-command (dired-flag-auto-save-files . rest)
      "Flag for deletion files whose names suggest they are auto save files.
A prefix argument says to unmark or unflag those files instead.
If the region is active in Transient Mark mode, flag files
only in the active region if `dired-mark-region' is non-nil."
      (interactive (list (current-prefix-arg)))
      ;; GNU Emacs's `dired-flag-auto-save-files' (dired.el:4907).
      ;;--------------------------------------------------------------
      (let ((unflag-p (and (pair? rest) (car rest))))
        (parameterize ((*dired-marker-char*
                        (if unflag-p #\space (*dired-del-marker*))))
          (dired-mark-if
           ;; "It is less than general to check for # here, but it's the
           ;; only way this runs fast enough."
           (and (save-excursion
                  (end-of-line)
                  ;; `preceding-char' is #f at the beginning of the
                  ;; buffer and 0 in Elisp; both are "not #" rather than
                  ;; a type error, so the test is guarded.
                  (let ((c (preceding-char)))
                    (or (and c (char=? c #\#))
                        ;; "Handle executables in case of -F option."
                        (and c
                             (char=? c #\*)
                             (begin
                               (forward-char -1)
                               (let ((c2 (preceding-char)))
                                 (and c2 (char=? c2 #\#))))))))
                (not (looking-at-p dired-re-dir))
                (let ((fn (dired-get-filename #t #t)))
                  (and fn
                       (auto-save-file-name-p
                        (file-name-nondirectory-part fn)))))
           "auto save file"))))

    (define-custom *dired-garbage-files-regexp*
      (concat (regexp-opt '(".log" ".toc" ".dvi" ".bak" ".orig" ".rej"
                           ".aux"))
              "\\'")
      "Regular expression to match \"garbage\" files for `dired-flag-garbage-files'."
      :type 'regexp :group 'dired)
    ;; ^ GNU Emacs's `dired-garbage-files-regexp' (dired.el:4934), whose
    ;; default is `regexp-opt' over these seven suffixes.

    (define-command (dired-flag-garbage-files)
      "Flag for deletion all files that match `dired-garbage-files-regexp'."
      (interactive '())
      ;; GNU Emacs's `dired-flag-garbage-files' (dired.el:4944).
      ;;--------------------------------------------------------------
      (dired-flag-files-regexp (*dired-garbage-files-regexp*)))

    (define-command (dired-flag-backup-files . rest)
      "Flag all backup files (names ending with `~') for deletion.
With prefix argument, unmark or unflag these files.
If the region is active in Transient Mark mode, flag files
only in the active region if `dired-mark-region' is non-nil."
      (interactive (list (current-prefix-arg)))
      ;; GNU Emacs's `dired-flag-backup-files' (dired.el:4949).
      ;;--------------------------------------------------------------
      (let ((unflag-p (and (pair? rest) (car rest))))
        (parameterize ((*dired-marker-char*
                        (if unflag-p #\space (*dired-del-marker*))))
          (dired-mark-if
           ;; "Don't call backup-file-name-p unless the last character
           ;; looks like it might be the end of a backup file name."
           (and (save-excursion
                  (end-of-line)
                  ;; "Handle executables in case of -F option." The
                  ;; `preceding-char' guard is for BOB, where Elisp's is
                  ;; 0 and this tree's is #f.
                  (let ((c (preceding-char)))
                    (when (and c (char=? c #\*))
                      (forward-char -1)))
                  (let ((c (preceding-char)))
                    (and c (char=? c #\~))))
                (not (looking-at-p dired-re-dir))
                (let ((fn (dired-get-filename #t #t)))
                  (and fn (backup-file-name-p fn))))
           "backup file"))))

    (define-command (dired-change-marks . rest)
      "Change all OLD marks to NEW marks.
OLD and NEW are both characters used to mark files."
      (interactive
       (let* ((old (begin (message "Change (old mark): ")
                          (let ((event (read-char-event)))
                            (and event (integer->char event)))))
              (new (begin (message "Change %c marks to (new mark): "
                                   (char->integer old))
                          (let ((event (read-char-event)))
                            (and event (integer->char event))))))
         (list old new)))
      ;; GNU Emacs's `dired-change-marks' (dired.el:4973). The C's
      ;; `(read-char)' with `cursor-in-echo-area' is this tree's
      ;; `read-char-event', which answers the event as an integer; the
      ;; characters are Scheme characters from here on.
      ;;--------------------------------------------------------------
      (let ((old (and (pair? rest) (car rest)))
            (new (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (for-each (lambda (c)
                    (if (or (not (char-displayable-p c))
                            (char=? c #\return))
                        (user-error "Invalid mark character: `%c'"
                                    (char->integer c))
                        #f))
                  (list new old))
        (let ((string (format "\n%c" (char->integer old))))
          (parameterize ((*inhibit-read-only* #t))
            (save-excursion
              (goto-char (point-min))
              (let loop ()
                (let ((found (search-forward string #f #t)))
                  (when found
                    (let ((start (match-beginning 0))
                          (end (match-end 0)))
                      (if (if (char=? old #\space)
                              (save-match-data
                                (dired-get-filename 'no-dir #t))
                              #t)
                          (subst-char-in-region start end old new)
                          #f))
                    (loop)))))))))

    ;; dired.el:5005 names `dired-unmark-all-files-query' as the query
    ;; state `dired-query' keeps across the loop. That is a dynamic
    ;; variable (`let`-bound by the command), so it is a parameter here.
    (define *dired-unmark-all-files-query* (make-parameter #f))

    (define-command (dired-unmark-all-marks)
      "Remove all marks from all files in the Dired buffer."
      (interactive '())
      ;; GNU Emacs's `dired-unmark-all-marks' (dired.el:5000).
      ;;--------------------------------------------------------------
      (dired-unmark-all-files #\return))

    (define-command (dired-unmark-all-files mark . rest)
      "Remove a specific mark (or any mark) from every file.
After this command, type the mark character to remove,
or type RET to remove all marks.
With prefix arg, query for each marked file.
Type \\[help-command] at that time for help."
      (interactive "cRemove marks (RET means all): \nP")
      ;; GNU Emacs's `dired-unmark-all-files' (dired.el:5008). MARK is
      ;; the `c' code's event - an integer - and ARG the raw prefix.
      ;; `dired-query' is `dired-aux.el''s, placed in `minibuffer.scm'
      ;; so that this library and dired-aux can both reach it (see that
      ;; definition); its SYM argument is a parameter here.
      ;;--------------------------------------------------------------
      (let* ((arg (and (pair? rest) (car rest)))
             (mark (if (integer? mark) (integer->char mark) mark)))
        (save-excursion
          (let* ((count 0)
                 (string (format "\n%c" (char->integer mark))))
            (parameterize ((*inhibit-read-only* #t)
                           (*case-fold-search* #f)
                           (*dired-unmark-all-files-query* #f))
              (goto-char (point-min))
              (let loop ()
                (when (if (char=? mark #\return)
                          (re-search-forward dired-re-mark #f #t)
                          (search-forward string #f #t))
                  (if (or (not arg)
                          (let ((file (dired-get-filename #t #t)))
                            (and file
                                 (dired-query
                                  *dired-unmark-all-files-query*
                                  "Unmark file `%s'? "
                                  file))))
                      (begin
                        (subst-char-in-region (- (point) 1) (point)
                                              (preceding-char) #\space)
                        (set! count (+ count 1)))
                      #f)
                  (loop)))
              (message (if (= count 1) "1 mark removed" "%d marks removed")
                       count))))))

    ;; The commands whose homes are `files.el' and `window.el'
    ;;------------------------------------------------------------------

    (define-custom *dired-movement-style* #f
      "Non-nil means point skips empty lines when moving in Dired buffers.
This affects only `dired-next-line', `dired-previous-line',
`dired-next-dirline', `dired-prev-dirline'.

Possible non-nil values:
 * `cycle':   when moving from the last/first visible line, cycle back
              to the first/last visible line.
 * `bounded': don't move up/down if the current line is the
              first/last visible line.
 * `cycle-files': like `cycle' but moves only over file lines.
 * `bounded-files': like `bounded' but moves only over file lines.
Any other non-nil value is treated as `bounded'."
      :type '(choice (const :tag "Move to any line" nil) (const :tag "Cycle through non-empty lines" cycle) (const :tag "Cycle through file lines" cycle-files) (const :tag "Stop on last/first non-empty line" bounded) (const :tag "Stop on last/first file line" bounded-files)) :group 'dired :version "30.1")
    ;; ^ GNU Emacs's `dired-movement-style' (dired.el:511), nil by
    ;; default: "Non-nil means point skips empty lines when moving in
    ;; Dired buffers."

    (define-custom *dired-kill-when-opening-new-dired-buffer* #t
      "If non-nil, kill the current buffer when selecting a new directory."
      :type 'boolean :group 'dired :version "28.1")
    ;; ^ GNU Emacs's `dired-kill-when-opening-new-dired-buffer', true by
    ;; default, which `dired--find-possibly-alternative-file' reads.

    (define (dired--trivial-next-dirline arg opoint)
      ;; GNU Emacs's `dired--trivial-next-dirline': "Goto ARGth next
      ;; directory file line."
      ;;--------------------------------------------------------------
      (let ((opoint (or opoint (point))))
        (if (if (> arg 0)
                (re-search-forward dired-re-dir #f #t arg)
                (begin (beginning-of-line)
                       (re-search-backward dired-re-dir #f #t (- arg))))
            ;; "user may type `i' or `f'"
            (dired-move-to-filename)
            (begin
              (goto-char opoint)
              (unless (*dired-movement-style*)
                (error "No more subdirectories"))))))

    (define-command (dired-next-dirline arg opoint)
      ;; GNU Emacs's `dired-next-dirline': "Goto ARGth next directory
      ;; file line. Whether to skip empty lines and how to move from last
      ;; line is controlled by `dired-movement-style'."
      ;;--------------------------------------------------------------
      "Goto ARGth next directory file line."
      (interactive (list (uarg->integer 1 (current-prefix-arg)) #f))
      (if (*dired-movement-style*)
          (dired--move-to-next-line arg dired--trivial-next-dirline)
          (dired--trivial-next-dirline arg opoint)))

    (define-command (dired-prev-dirline arg)
      ;; GNU Emacs's `dired-prev-dirline'.
      ;;--------------------------------------------------------------
      "Goto ARGth previous directory file line."
      (interactive (list (uarg->integer 1 (current-prefix-arg))))
      (dired-next-dirline (- arg) #f))

    (define (dired-get-file-for-visit)
      ;; GNU Emacs's `dired-get-file-for-visit': "Get the current line's
      ;; file name, with an error if file does not exist."
      ;;--------------------------------------------------------------
      (let ((file (dired-get-filename #f #t)))
        (if (file-exists-p file)
            file
            (error "File no longer exists; type `g' to update Dired buffer"))))

    (define (dired--find-file find-file-function file)
      ;; GNU Emacs's `dired--find-file': "Call FIND-FILE-FUNCTION on FILE,
      ;; but bind some relevant variables." The C binds
      ;; `find-file-run-dired' so that the command works on directories
      ;; whatever the user's setting; the two window-point variables it
      ;; also binds are `switch-to-buffer-preserve-window-point''s, which
      ;; this tree has not got.
      ;;--------------------------------------------------------------
      (parameterize ((*find-file-run-dired* #t))
        (find-file-function file)))

    (define-command (dired-find-file-other-window)
      ;; GNU Emacs's `dired-find-file-other-window': "In Dired, visit this
      ;; file or directory in another window."
      ;;--------------------------------------------------------------
      "In Dired, visit this file or directory in another window."
      (interactive)
      (dired--find-file find-file-other-window (dired-get-file-for-visit)))

    (define-command (dired-display-file)
      "In Dired, display this file or directory in another window."
      (interactive '())
      ;; GNU Emacs's `dired-display-file' (dired.el:3256).
      ;;--------------------------------------------------------------
      (display-buffer (find-file-noselect (dired-get-file-for-visit)) #t))

    (define *dired-goto-subdir-function* (make-parameter #f))
(define *dired-kill-subdir-function* (make-parameter #f))
    ;; ^ `dired-aux.el`'s `dired-goto-subdir` (`:3667`), which
    ;; `dired-view-file` calls (`dired.el:3243`), and which
    ;; `dired-subdir-hidden-p` and `dired-revert` need too. dired-aux is
    ;; above this library, so it arrives through a seam, as
    ;; `*kill-buffer*`'s siblings do; dired-aux installs it as it loads.
    ;; A buffer with no inserted subdirectory never needs it - the alist
    ;; has one entry, so the C's `(cdr dired-subdir-alist)` test is
    ;; false.

    (define *dired-insert-subdir-function* (make-parameter #f))
    ;; ^ `dired-aux.el`'s `dired-insert-subdir` (`:3385`).
    ;; `dired-insert-old-subdirs` is dired.el's and calls it when a
    ;; revert puts back the subdirectories that were inserted; dired-aux
    ;; installs it as it loads.

    (define *dired-hide-subdir-function* (make-parameter #f))
    ;; ^ `dired-aux.el`'s `dired-hide-subdir` (`:3762`).
    ;; `dired-get-filename` re-hides a subdirectory it unhid to read a
    ;; name, and `dired-revert` re-hides the ones that were hidden; both
    ;; are dired.el's, so the function arrives by seam.

    (define *dired-prev-subdir-function* (make-parameter #f))
    ;; ^ `dired-aux.el`'s `dired-prev-subdir` (`:3654`), which
    ;; `dired-subdir-min` calls with the C's `(dired-prev-subdir 0 t t)`.

    (define *dired-project-root-function* (make-parameter #f))
    ;; ^ The project root `dired-copy-filename-as-kill` asks for with a
    ;; prefix argument of 1 (`dired.el:3629`): Emacs calls
    ;; `(project-root (project-current t))`, and project.el is above this
    ;; library, so it arrives through a seam that project.scm installs as
    ;; it loads.

    (define-command (dired-view-file)
      "In Dired, examine a file in view mode, returning to Dired when done.
When file is a directory, show it in this buffer if it is inserted.
Otherwise, display it in another buffer."
      (interactive '())
      ;; GNU Emacs's `dired-view-file` (dired.el:3236). Its
      ;; `(or (and (cdr dired-subdir-alist) (dired-goto-subdir file))
      ;; (dired file))' is the C's: a directory that is inserted is
      ;; found in place, and anything else opens a Dired listing.
      ;;--------------------------------------------------------------
      (let ((file (dired-get-file-for-visit)))
        (if (file-directory-p file)
            (if (and (pair? (cdr (dired-subdir-alist)))
                     (let ((goto (*dired-goto-subdir-function*)))
                       (and goto (goto file))))
                #f
                (dired file))
            (view-file file))))

    (define-command (dired-find-alternate-file)
      ;; GNU Emacs's `dired-find-alternate-file': "In Dired, visit file or
      ;; directory on current line via `find-alternate-file'. This kills
      ;; the Dired buffer, then visits the current line's file or
      ;; directory."
      ;;--------------------------------------------------------------
      "In Dired, visit this file or directory, killing the Dired buffer."
      (interactive)
      (set-buffer-modified-p #f)
      (find-alternate-file (dired-get-file-for-visit)))

    (define (dired--find-possibly-alternative-file file)
      ;; GNU Emacs's `dired--find-possibly-alternative-file': "Find FILE,
      ;; but respect `dired-kill-when-opening-new-dired-buffer'."
      ;;--------------------------------------------------------------
      (if (and (*dired-kill-when-opening-new-dired-buffer*)
               (file-directory-p file)
               (< (length (window-list)) 2))
          (begin (set-buffer-modified-p #f)
                 (dired--find-file find-alternate-file file))
          (dired--find-file find-file file)))

    (define-command (dired-other-window dirname . switches-arg)
      ;; GNU Emacs's `dired-other-window': "`Edit' directory DIRNAME.
      ;; Like `dired' but select in another window."
      ;;
      ;; The C ends with `(dired--display-ls-error)', which reports an
      ;; `ls' whose stderr went somewhere - this tree lists with `ls-lisp'
      ;; and runs no `ls', so there is no such error to display.
      ;;--------------------------------------------------------------
      "Edit directory DIRNAME, selecting it in another window."
      (interactive (dired-read-dir-and-switches "in other window "))
      (let* ((switches (and (pair? switches-arg) (car switches-arg)))
             (buf (dired-noselect dirname switches)))
        (if buf
            (switch-to-buffer-other-window buf)
            (current-buffer))))

    (define-command (dired-up-directory other-window)
      ;; GNU Emacs's `dired-up-directory': "Run Dired on parent directory
      ;; of current directory. ... If OTHER-WINDOW (the optional prefix
      ;; arg), display the parent directory in another window."
      ;;
      ;; The C's second arm is `(dired-goto-subdir up)', which comes with
      ;; subdirectory insertion and is not ported; it is guarded there by
      ;; `(cdr dired-subdir-alist)', empty for every buffer this port
      ;; makes, so the arm is unreachable and says so.
      ;;--------------------------------------------------------------
      "Run Dired on parent directory of current directory."
      (interactive (list (current-prefix-arg)))
      (let* ((dir (dired-current-directory))
             (up (file-name-directory-part (directory-file-name dir))))
        (or (dired-goto-file (directory-file-name dir))
            (and (pair? (cdr (dired-subdir-alist)))
                 (error "dired-goto-subdir is not ported"))
            (begin
              (if other-window
                  ;; EMACS's `(dired-other-window up)' leaves SWITCHES
                  ;; optional; this tree spells an optional argument as a
                  ;; fixed one the interactive expression fills, so the
                  ;; call site has to say `#f' itself.
                  (dired-other-window up #f)
                  (dired--find-possibly-alternative-file up))
              (dired-goto-file dir)))))

    (define-command (dired-find-file)
      "In Dired, visit the file or directory named on this line."
      (interactive)
      (find-file (dired-get-filename)))

    ;;----------------------------------------------------------------
    ;; The dired buffers: the registry, and reading a directory in
    ;;------------------------------------------------------------------
    ;;
    ;; `dired-noselect' is the way in. `dired-internal-noselect' finds
    ;; the buffer or makes one, `dired-readin' fills it, and it is
    ;; registered in `dired-buffers' so that asking for a directory a
    ;; second time reuses the buffer Emacs's way.

    (define *dired-buffers* (make-parameter '()))
    ;; ^ GNU Emacs's `dired-buffers' (dired.el:1517): "Alist of expanded
    ;; directories and their associated Dired buffers." `dired-advertise'
    ;; enlarges it and `dired-buffers-for-dir' queries it; a killed buffer
    ;; found there is dropped, which is Emacs's own cleanup and the reason
    ;; it is an alist and not a list.

    (define (dired-buffers) (*dired-buffers*))
    (define (set!dired-buffers! value) (*dired-buffers* value))

    (define *dired-subdir-alist* (make-parameter '()))
    (define (dired-subdir-alist)
      (buffer-local-value (current-buffer) '*dired-subdir-alist*
                          (*dired-subdir-alist*)))
    (define (set!dired-subdir-alist! value)
      (set-buffer-local-value! (current-buffer) '*dired-subdir-alist* value))

    (define-custom *dired-initial-position-hook* '()
      "Hook used to position point in a new Dired listing display.
It is run by the function `dired-initial-position'."
      :type 'hook :group 'dired :version "24.4")
    ;; ^ GNU Emacs's `dired-initial-position-hook' (dired.el): "Hook run
    ;; by `dired-initial-position'."

    (define *dired-switches-alist* (make-parameter '()))
    (define (dired-switches-alist)
      ;; GNU Emacs's `dired-switches-alist' (dired.el:642): "Keeps track
      ;; of which switches to use for inserted subdirectories. This is an
      ;; alist of the form (SUBDIR . SWITCHES)."
      ;;--------------------------------------------------------------
      (buffer-local-value (current-buffer) '*dired-switches-alist*
                          (*dired-switches-alist*)))
    (define (set!dired-switches-alist! value)
      (set-buffer-local-value! (current-buffer) '*dired-switches-alist* value))


    (define dired-subdir-regexp "^. \\(.+\\)\\(:\\)\n")
    ;; ^ GNU Emacs's `dired-subdir-regexp' (dired.el:646): "Regexp
    ;; matching a maybe hidden subdirectory line in `ls -lR' output.
    ;; Subexpression 1 is the subdirectory proper, no trailing colon. The
    ;; match starts at the beginning of the line and ends after the end of
    ;; the line."
    ;;
    ;; What it matches in *this* port is the header line
    ;; `dired-insert-directory' writes - two spaces, the name, a colon,
    ;; a newline - so the top level directory of a plain listing is one of
    ;; its matches, and that is where dired's idea of "which directory
    ;; this buffer is showing" comes from.

    (define (dired-in-this-tree-p file dir)
      ;; GNU Emacs's `dired-in-this-tree-p' (dired.el:3756): "Is FILE part
      ;; of the directory tree starting at DIR?" The answer is a match
      ;; position or nil, as the C's `string-match-p' is - callers use it
      ;; as a boolean.
      ;;--------------------------------------------------------------
      (string-match-p (string-append "^" (regexp-quote dir)) file))

    (define (dired-normalize-subdir dir)
      ;; GNU Emacs's `dired-normalize-subdir' (dired.el:3764): "Prepend
      ;; default-directory to DIR if relative file name.
      ;; `dired-get-filename' must be able to make a valid file name from a
      ;; file and its directory DIR."
      ;;--------------------------------------------------------------
      (file-name-as-directory
       (if (file-name-absolute-p dir)
           dir
           (expand-file-name dir (default-directory)))))

    (define (dired-clear-alist)
      ;; GNU Emacs's `dired-clear-alist' (dired.el:3791): every marker in
      ;; the alist is unset, so a marker does not keep a dead buffer or a
      ;; stale position alive.
      ;;--------------------------------------------------------------
      (let loop ()
        (when (pair? (dired-subdir-alist))
          (set-marker (cdr (car (dired-subdir-alist))) #f)
          (set!dired-subdir-alist! (cdr (dired-subdir-alist)))
          (loop))))

    (define (dired-alist-add-1 dir new-marker)
      ;; GNU Emacs's `dired-alist-add-1' (dired.el:3918): "Add new DIR at
      ;; NEW-MARKER. Don't sort."
      ;;--------------------------------------------------------------
      (set!dired-subdir-alist!
       (cons (cons (dired-normalize-subdir dir) new-marker)
             (dired-subdir-alist))))

    (define-command (dired-build-subdir-alist . rest)
      "Build `dired-subdir-alist' by parsing the buffer.
Returns the new value of the alist.
If optional arg SWITCHES is non-nil, use its value
instead of `dired-actual-switches'."
      ;; GNU Emacs's `dired-build-subdir-alist' (dired.el:3827).
      ;;
      ;; The C binds `buffer-undo-list' to t around the body so the
      ;; heading rewrites below leave no undo entries; this tree has no
      ;; per-call undo suppression (`buffer-disable-undo' is per
      ;; buffer), so that binding is a named departure. What it does
      ;; carry: the heading is replaced with its expansion (a recursive
      ;; `ls -R' writes relative names), the absolute part is marked
      ;; `invisible' for `dired-hide-details-hide-absolute-location',
      ;; and a `-b' listing's `\n'/`\\' escapes are undone.
      ;;--------------------------------------------------------------
      (interactive)
      (let ((switches (or (and (pair? rest) (car rest))
                          (dired-actual-switches))))
        (dired-clear-alist)
        (save-excursion
          (let* ((count 0)
                 ;; "Regexp that describes the beginning of line of a
                 ;; file/directory entry (as opposed to a subdirectory
                 ;; heading), including the optional mark, inode, and
                 ;; size."
                 (file-entry-beg-re (string-append dired-re-maybe-mark
                                                   dired-re-inode-size
                                                   dired-re-perms))
                 ;; "Used to expand subdirectory names correctly in
                 ;; recursive ange-ftp listings." There is no ange-ftp
                 ;; here; the C's test is copied as it stands (a local
                 ;; directory whose name contains `:' takes the same arm
                 ;; in Emacs).
                 (R-ftp-base-dir-regex
                  (and (dired-switches-recursive-p switches)
                       (string-match "\\`/.*:\\(/.*\\)" (default-directory))
                       (string-append "\\`" (match-string 1 (default-directory)))))
                 (new-dir-name #f))
            (parameterize ((*inhibit-read-only* #t))
              (goto-char (point-min))
              (set!dired-subdir-alist! '())
              (let loop ()
                (when (re-search-forward dired-subdir-regexp #f #t)
                  ;; "Avoid taking a file name ending in a colon as a
                  ;; subdir name."
                  (unless (save-excursion
                            (goto-char (match-beginning 0))
                            (beginning-of-line)
                            (looking-at-p file-entry-beg-re))
                    (save-excursion
                      (goto-char (match-beginning 1))
                      (set! new-dir-name
                            (buffer-substring-no-properties (point)
                                                            (match-end 1)))
                      (set! new-dir-name
                            (save-match-data
                              (if (and R-ftp-base-dir-regex
                                       (not (string=? new-dir-name
                                                      (default-directory)))
                                       (string-match R-ftp-base-dir-regex
                                                     new-dir-name))
                                  (string-append
                                   (default-directory)
                                   (substring new-dir-name (match-end 0)))
                                  (expand-file-name new-dir-name))))
                      (delete-region (point) (match-end 1))
                      (let ((new-dir-name-pos (point))
                            (hideable-location
                             (and (*dired-hide-details-hide-absolute-location*)
                                  (not (string-empty-p
                                        (file-name-nondirectory
                                         new-dir-name))))))
                        (insert new-dir-name)
                        (when hideable-location
                          (let ((dirpart (file-name-directory new-dir-name)))
                            (put-text-property
                             new-dir-name-pos
                             (+ new-dir-name-pos
                                (if dirpart (string-length dirpart) 0))
                             'invisible
                             'dired-hide-details-absolute-location)))))
                    (set! count (+ count 1))
                    ;; "Undo any escaping of newlines and \ by
                    ;; dired-insert-directory. Convert \"n\" preceded by
                    ;; odd number of \ to newline, and \\ to \."
                    (when (and (dired-switches-escape-p switches)
                               (string-match-p "\\\\" new-dir-name))
                      (let loop2 ((chars (string->list new-dir-name))
                                  (temp #f)
                                  (res ""))
                        (if (null? chars)
                            (set! new-dir-name res)
                            (let ((char (car chars)))
                              (cond
                               ((char=? char #\\)
                                (if temp
                                    (loop2 (cdr chars) #f
                                           (string-append res "\\"))
                                    (loop2 (cdr chars) "\\" res)))
                               ((and temp (char=? char #\n))
                                (loop2 (cdr chars) #f
                                       (string-append res "\n")))
                               (else
                                (loop2 (cdr chars) #f
                                       (string-append res (if temp temp "")
                                                      (char-to-string char)))))))))
                    (dired-alist-add-1
                     new-dir-name
                     ;; "Place a sub directory boundary between lines."
                     (save-excursion
                       (goto-char (match-beginning 0))
                       (beginning-of-line)
                       (point-marker))))
                  (loop)))
              (if (and (> count 1)
                       (called-interactively? dired-build-subdir-alist))
                  (message "Buffer includes %d directories" count))
              ;; "We don't need to sort it because it is in buffer order
              ;; per constructionem. Return new alist."
              (dired-subdir-alist))))))

    (define-command (dired-copy-filename-as-kill . rest)
      "Copy names of marked (or next ARG) files into the kill ring.
If there are several names, they will be separated by a space,
and file names that have spaces or quote characters in them will
be quoted (with double quotes).  (When there's a single file, no
quoting is done.)

With a zero prefix arg, use the absolute file name of each marked file.
With a prefix value 1, use the names relative to the current project root.
With \\[universal-argument], use the file name relative to the Dired buffer's
`default-directory'.  (This still may contain slashes if in a subdirectory.)

If on a subdir headerline, use absolute subdirname instead;
prefix arg and marked files are ignored in this case.

You can then feed the file name(s) to other commands with \\[yank]."
      (interactive "P")
      ;; `dired.el:3604'.
      ;;
      ;; The prefix-1 arm asks `*dired-project-root-function*`, which
      ;; project.scm installs: Emacs calls `(project-root (project-current
      ;; t))` there. If project.scm has not been loaded, signal rather
      ;; than guess at a root.
      ;;
      ;; Emacs's `(or (ensure-list (dired-get-subdir)) ...)` cannot be
      ;; an `or` here: `(ensure-list nil)` is the empty list, which is
      ;; true in Scheme, so a non-subdir line would take the header
      ;; branch with no files at all.
      ;;--------------------------------------------------------------
      (let* ((arg (and (pair? rest) (car rest)))
             (files
              (let ((subdir (ensure-list (dired-get-subdir))))
                (if (pair? subdir)
                    subdir
                    (if arg
                        (cond ((eqv? arg 0)
                               (dired-get-marked-files))
                              ((eqv? arg 1)
                               (let ((root-fn (*dired-project-root-function*)))
                                 (if root-fn
                                     (let ((root (root-fn))
                                           (files (dired-get-marked-files)))
                                       (if root
                                           (mapcar (lambda (file)
                                                     (file-relative-name file root))
                                                   files)
                                           (error "Not in a project")))
                                     (error "project support is not loaded"))))
                              ((pair? arg)
                               (dired-get-marked-files #t))
                              (else
                               (dired-get-marked-files
                                'no-dir (prefix-numeric-value arg))))
                        (dired-get-marked-files 'no-dir)))))
             (string
              (if (length= files 1)
                  (car files)
                  (mapconcat (lambda (file)
                               (if (string-match-p "[ \"']" file)
                                   (format "%S" file)
                                   file))
                             files " "))))
        (unless (string=? string "")
          (if (eq? (*last-command*) kill-region)
              (kill-append string #f)
              (kill-new string))
          (message "%s" string))))

    (define (dired-buffers-for-dir dir . rest)
      ;; GNU Emacs's `dired-buffers-for-dir' (dired.el:3655): "Return a
      ;; list of buffers for DIR (top level or in-situ subdir). ... The
      ;; list is in reverse order of buffer creation, most recent last.
      ;; As a side effect, killed Dired buffers for DIR are removed from
      ;; `dired-buffers'."
      ;;
      ;; Not ported: the FILE argument's wildcard test, which is for a
      ;; buffer whose `dired-directory' is a wildcard pattern.
      ;;--------------------------------------------------------------
      (let ((dir (file-name-as-directory (expand-file-name dir))))
        (let loop ((rest (dired-buffers)) (result '()))
          (cond
           ((null? rest) result)
           (else
            (let ((elt (car rest)))
              (let ((buf (cdr elt)))
                (cond
                 ;; "Buffer is killed - clean up"
                 ((not (buffer-name buf))
                  (set!dired-buffers! (delq elt (dired-buffers)))
                  (loop (cdr rest) result))
                 ((dired-in-this-tree-p dir (car elt))
                  (with-current-buffer buf
                    (if (assoc dir (dired-subdir-alist))
                        (loop (cdr rest) (cons buf result))
                        (loop (cdr rest) result))))
                 (else (loop (cdr rest) result))))))))))

    (define (dired-advertise)
      ;; GNU Emacs's `dired-advertise' (dired.el:3735): "Advertise in
      ;; variable `dired-buffers' that we dired `default-directory'."
      ;;--------------------------------------------------------------
      (let ((expanded-default (expand-file-name (default-directory))))
        (if (memq (current-buffer) (dired-buffers-for-dir expanded-default))
            #f                          ; "we have already advertised ourselves"
            (set!dired-buffers!
             (cons (cons expanded-default (current-buffer))
                   (dired-buffers))))))

    (define (dired-unadvertise dir)
      ;; GNU Emacs's `dired-unadvertise' (dired.el:3745): "Remove DIR from
      ;; the buffer alist in variable `dired-buffers'. This has the effect
      ;; of removing any buffer whose main directory is DIR. It does not
      ;; affect buffers in which DIR is a subdir."
      ;;--------------------------------------------------------------
      (set!dired-buffers!
       (delq (assoc (expand-file-name dir) (dired-buffers))
             (dired-buffers))))

    (define (dired-find-buffer-nocreate dirname . rest)
      ;; GNU Emacs's `dired-find-buffer-nocreate' (dired.el:1526): "This
      ;; differs from `dired-buffers-for-dir' in that it does not consider
      ;; subdirs of default-directory and searches for the first match
      ;; only. Also, the major mode must be MODE."
      ;;
      ;; The C's first arm is `dired-x''s - `dired-find-subdir', which is
      ;; what looks in subdirectories - and that library is not ported, so
      ;; the arm taken is the other one.
      ;;--------------------------------------------------------------
      (let ((mode (if (and (pair? rest) (car rest)) (car rest) 'dired-mode))
            (dirname (expand-file-name dirname)))
        (let loop ((blist (dired-buffers)))
          (cond
           ((null? blist) #f)
           (else
            (let ((buf (cdr (car blist))))
              (if (not (buffer-name buf))
                  (loop (cdr blist))
                  (let ((found
                         (with-current-buffer buf
                           (if (and (eq? (major-mode) mode)
                                    (dired-directory)
                                    (equal? dirname
                                            (expand-file-name
                                             (if (pair? (dired-directory))
                                                 (car (dired-directory))
                                                 (dired-directory)))))
                               buf
                               #f))))
                    (if found found (loop (cdr blist)))))))))))

    (define (dired-noselect dir-or-list . rest)
      ;; GNU Emacs's `dired-noselect' (dired.el:1293): "Like `dired' but
      ;; return the Dired buffer as value, do not select it."
      ;;
      ;; "This loses the distinction between "/foo/*/" and "/foo/*" that
      ;; some shells make."
      ;;
      ;; Not ported: `find-file-visit-truename' (nil by default), which is
      ;; what would replace the name with its truename.
      ;;--------------------------------------------------------------
      (let* ((switches (and (pair? rest) (car rest)))
             (dir-or-list (or dir-or-list (default-directory)))
             (dirname (if (pair? dir-or-list) (car dir-or-list) dir-or-list))
             (initially-was-dirname
              (string=? (file-name-as-directory dirname) dirname))
             (dirname (abbreviate-file-name
                       (expand-file-name (directory-file-name dirname))))
             ;; "If the argument was syntactically a directory name not a
             ;; file name, or if it happens to name a file that is a
             ;; directory, convert it syntactically to a directory name.
             ;; The reason for checking initially-was-dirname and not just
             ;; file-directory-p is that file-directory-p is slow over
             ;; ftp."
             (dirname (if (or initially-was-dirname (file-directory-p dirname))
                          (file-name-as-directory dirname)
                          dirname))
             (dir-or-list (if (pair? dir-or-list)
                              (cons dirname (cdr dir-or-list))
                              dirname)))
        (dired-internal-noselect dir-or-list switches)))

    (define (dired-sort-other switches . rest)
      ;; GNU Emacs's `dired-sort-other' (dired.el:5246): "Specify new `ls'
      ;; SWITCHES for current Dired buffer. ... With optional second arg
      ;; NO-REVERT, don't refresh the listing afterwards."
      ;;
      ;; Not ported: `dired-sort-R-check', which saves and restores
      ;; `dired-subdir-alist' across the `-R' switch and so is the
      ;; subdirectory work.
      ;;--------------------------------------------------------------
      (let ((no-revert (and (pair? rest) (car rest))))
        (set!dired-actual-switches! switches)
        (dired-sort-set-mode-line)
        (if (not no-revert) (revert-buffer))))

    (define (dired-readin)
      ;; GNU Emacs's `dired-readin' (dired.el:1570): "Read in a new Dired
      ;; buffer. Differs from `dired-insert-subdir' in that it accepts
      ;; wildcards, erases the buffer, and builds the subdir-alist anew."
      ;;
      ;; "default-directory and dired-actual-switches must be buffer-local
      ;; and initialized by now" - `dired-internal-noselect' does that
      ;; before it calls this.
      ;;
      ;; Not ported: `file-name-coding-system' (no file-name coding system
      ;; here), `set-visited-file-modtime' (which belongs to the
      ;; auto-revert staleness `dired-buffer-stale-p' reports - not
      ;; ported) and `dired--make-directory-clickable'.
      ;;--------------------------------------------------------------
      (save-excursion
        ;; The C's first form: whatever restriction the old listing was
        ;; read under is undone before the new one is inserted.
        (widen)
        ;; "This hook which may want to modify `dired-actual-switches'
        ;; based on `dired-directory'"
        (run-hooks *dired-before-readin-hook*)
        ;; `(if (consp buffer-undo-list) (setq buffer-undo-list nil))' -
        ;; the old listing's undo records go before the new read.
        (when (pair? (text-editor-undo-list (current-buffer)))
          (set!text-editor-undo-list (current-buffer) '()))
        ;; "We used to bind `inhibit-modification-hooks' ... I used
        ;; `combine-change-calls' instead", so the whole read is one
        ;; change for the hooks and one undo group - and the C disables
        ;; undo *inside* the group, so the listing itself is not
        ;; undoable.
        (combine-change-calls
         (point-min) (point-max)
         (let ((ed (current-buffer))
               (saved (text-editor-undo-list (current-buffer))))
           (dynamic-wind
            (lambda () (set!text-editor-undo-list ed #t))
            (lambda ()
              (parameterize ((*inhibit-read-only* #t))
                (erase-buffer)
                (dired-readin-insert)))
            (lambda () (set!text-editor-undo-list ed saved))))
         (goto-char (point-min))
         ;; "Must first make alist buffer local and set it to nil because
         ;; dired-build-subdir-alist will call dired-clear-alist first"
         (set!dired-subdir-alist! '())
         (dired-build-subdir-alist))
        ;; "readin is simple and it is not affected by the user, so don't
        ;; treat it as a modification"
        (set-buffer-modified-p #f)
        ;; "The hook can successfully use dired functions (e.g.
        ;; dired-get-filename) as the subdir-alist has been built in
        ;; dired-readin."
        (run-hooks *dired-after-readin-hook*)
        ;; Now that the alist is built, the listing can be fontified -
        ;; see `dired-mode' for why it is this late. It is the same point
        ;; Emacs reaches, one deferred fontification later.
        (when (font-lock-defaults) (font-lock-mode #t))))

    (define (dired-readin-insert)
      ;; GNU Emacs's `dired-readin-insert' (dired.el:1626): "Insert
      ;; listing for the specified dir (and maybe file list) already in
      ;; `dired-directory', assuming a clean buffer."
      ;;
      ;; Not ported: `insert-directory-wildcard-in-dir-p', whose wildcard
      ;; test is the first half of the C's "inaccessible" condition, and
      ;; the `ls' error-file cleanup, which is for
      ;; `insert-directory-program' - ls-lisp leaves no such file.
      ;;--------------------------------------------------------------
      (let ((dir (if (pair? (dired-directory))
                     (car (dired-directory))
                     (dired-directory)))
            (file-list (and (pair? (dired-directory))
                            (cdr (dired-directory)))))
        (let ((dir (expand-file-name dir)))
          (cond
           ;; "If we are reading a whole single directory..."
           ((and (string=? "" (file-name-nondirectory-part dir))
                 (not file-list))
            (dired-insert-directory dir (dired-actual-switches) #f
                                    (not (file-directory-p dir)) #t))
           ((not (file-readable-p
                  (directory-file-name (file-name-directory-part dir))))
            (error "Directory %s inaccessible or nonexistent" dir))
           (else
            ;; "Else treat it as a wildcard spec unless we have an
            ;; explicit list of files."
            (dired-insert-directory dir (dired-actual-switches)
                                    file-list (not file-list) #t))))))

    (define (dired-string-replace-match regexp string newtext . rest)
      "Replace first match of REGEXP in STRING with NEWTEXT.
If it does not match, nil is returned instead of the new string.
Optional arg LITERAL means to take NEWTEXT literally.
Optional arg GLOBAL means to replace all matches."
      ;; `dired.el:3369'.
      ;;--------------------------------------------------------------
      (let ((literal (and (pair? rest) (car rest)))
            (global (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (if global
            (let loop ((start 0) (str string) (ret #f))
              (if (string-match regexp str start)
                  (let ((from-end (- (length str) (match-end 0))))
                    (let ((new (replace-match newtext #t literal str)))
                      (loop (- (length new) from-end) new new)))
                  ret))
            (if (not (string-match regexp string 0))
                #f
                (replace-match newtext #t literal string)))))

    (define (dired-make-absolute file . rest)
      ;; GNU Emacs's `dired-make-absolute` (`dired.el:3386`): "Convert
      ;; FILE (a file name relative to DIR) to an absolute file name."
      ;; The C concatenates rather than calling `expand-file-name`, so a
      ;; leading `./` survives and an empty DIR falls back to
      ;; `default-directory`.
      ;;--------------------------------------------------------------
      (concat (or (and (pair? rest) (car rest)) (default-directory)) file))

    (define (dired-make-relative file . rest)
      ;; GNU Emacs's `dired-make-relative' (dired.el:3395): "Convert FILE
      ;; (an absolute file name) to a name relative to DIR. If DIR is
      ;; omitted or nil, it defaults to `default-directory'. If FILE is
      ;; not in the directory tree of DIR, return FILE unchanged."
      ;;--------------------------------------------------------------
      (let* ((dir (if (and (pair? rest) (car rest))
                      (car rest)
                      (default-directory)))
             ;; "This case comes into play if default-directory is set to
             ;; use ~."
             (dir (if (string-match-p "\\(\\`\\|:\\)~" dir)
                      (expand-file-name dir)
                      dir)))
        (if (string-match (string-append "^" (regexp-quote dir)) file)
            (substring file (match-end 0))
            file)))

    (define (dired-current-directory . rest)
      ;; GNU Emacs's `dired-current-directory' (dired.el:4039): "Return
      ;; the name of the subdirectory to which this line belongs. This
      ;; returns a string with trailing slash, like `default-directory'.
      ;; Optional argument means return a file name relative to
      ;; `default-directory'."
      ;;--------------------------------------------------------------
      (let ((localp (and (pair? rest) (car rest)))
            (here (point))
            ;; `(pair? ...)' and not `(or ...)': the C's `(or
            ;; dired-subdir-alist (error ...))' raises for nil, and `'()'
            ;; is *true* here - so a buffer with no alist would fall
            ;; through and answer #f, which `string-append' then rejects
            ;; three frames away.
            (alist (if (pair? (dired-subdir-alist))
                       (dired-subdir-alist)
                       (error "No subdir-alist in %s" (buffer-name)))))
        (let loop ((rest alist) (dir #f))
          (if (null? rest)
              (if localp
                  (dired-make-relative dir (default-directory))
                  dir)
              (let ((elt (car rest)))
                (if (<= (marker-position (cdr elt)) here)
                    ;; "use `<=' (not `<') as subdir line is part of subdir"
                    (if localp
                        (dired-make-relative (car elt) (default-directory))
                        (car elt))
                    (loop (cdr rest) (car elt))))))))

    (define (dired-get-subdir)
      ;; GNU Emacs's `dired-get-subdir' (dired.el:3773): "Return the
      ;; subdir name on this line, or nil if not on a headerline." The C
      ;; looks the line up in the alist, whose entries are
      ;; `(DIRNAME . STARTMARKER)' - so a line is a headerline exactly
      ;; when its beginning is the directory's recorded marker.
      ;;--------------------------------------------------------------
      (save-excursion
        (let ((cur-dir (dired-current-directory)))
          (beginning-of-line)           ; alist stores b-o-l positions
          (let ((elt (assoc cur-dir (dired-subdir-alist))))
            (and elt
                 (let ((marker (cdr elt)))
                   (and (markerp marker)
                        (= 0 (- (point) (marker-position marker)))
                        cur-dir)))))))

    (define (dired-get-subdir-max elt)
      ;; GNU Emacs's `dired-get-subdir-max' (dired.el:3786).
      ;;--------------------------------------------------------------
      (save-excursion
        (goto-char (cdr elt))
        (dired-subdir-max)))

    (define (dired-subdir-index dir)
      ;; GNU Emacs's `dired-subdir-index' (dired.el:3796): "Return an
      ;; index into alist for use with nth for the sake of subdir moving
      ;; commands."
      ;;--------------------------------------------------------------
      (let loop ((alist (dired-subdir-alist)) (index 0))
        (cond ((null? alist) #f)
              ((string=? dir (car (car alist))) index)
              (else (loop (cdr alist) (+ index 1))))))

    (define-command (dired-next-subdir arg . rest)
      ;; GNU Emacs's `dired-next-subdir' (dired.el:3806): "Go to next
      ;; subdirectory, regardless of level. Use 0 arg to go to this
      ;; directory's header line. NO-SKIP prevents moving to end of
      ;; header line, returning whatever position was found in
      ;; dired-subdir-alist."
      ;;
      ;; This was named as "coming with subdirectory insertion" and left
      ;; unported; that was wrong. It is these lines, over
      ;; `dired-subdir-alist' and `dired-current-directory', both here
      ;; already, plus `dired-subdir-index' above.
      ;;
      ;; The C's two `&optional` args are the rest-parameter spelling
      ;; every optional here uses: dired-hide-subdir calls it with two.
      ;;--------------------------------------------------------------
      "Go to next subdirectory, regardless of level."
      (interactive (list (uarg->integer 1 (current-prefix-arg))))
      (let* ((no-error-if-not-found (and (pair? rest) (car rest)))
             (no-skip (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (this-dir (dired-current-directory))
             (index (- (dired-subdir-index this-dir) arg))
             ;; the C's `(cdr (nth index dired-subdir-alist))'; "nth with
             ;; negative arg does not return nil but the first element",
             ;; which is why the index is tested first
             (pos (if (>= index 0)
                      (let loop ((alist (dired-subdir-alist)) (n index))
                        (cond ((not (pair? alist)) #f)
                              ((= n 0) (cdr (car alist)))
                              (else (loop (cdr alist) (- n 1)))))
                      #f)))
        (if pos
            (begin (goto-char pos)
                   (or no-skip (end-of-line))
                   (point))
            (if no-error-if-not-found
                #f
                (error "%s directory" (if (> arg 0) "Last" "First"))))))

    (define (dired-subdir-max)
      ;; GNU Emacs's `dired-subdir-max' (dired.el:4065): "Subdirs start at
      ;; the beginning of their header lines and end just before the
      ;; beginning of the next header line (or end of buffer)."
      ;;
      ;; The C's second arm is `dired-next-subdir', which moves through
      ;;--------------------------------------------------------------
      (save-excursion
        (if (or (null? (cdr (dired-subdir-alist)))
                (not (dired-next-subdir 1 #t #t)))
            (point-max)
            (point))))

    (define (dired-buffer-more-recently-used-p buffer1 buffer2)
      ;; GNU Emacs's `dired-buffer-more-recently-used-p' (dired.el:4072):
      ;; "Return t if BUFFER1 is more recently used than BUFFER2.
      ;; Considers buffers closer to the car of `buffer-list' to be more
      ;; recent." "This should be a builtin" - the C's own comment.
      ;;--------------------------------------------------------------
      (and (not (equal? buffer1 buffer2))
           (memq buffer1 (buffer-list))
           (not (memq buffer1 (memq buffer2 (buffer-list))))))

    (define (dired--filename-with-newline-p)
      ;; GNU Emacs's `dired--filename-with-newline-p' (dired.el:4079):
      ;; "Check whether a file name in this Dired buffer has a newline.
      ;; Return non-nil if at least one file name in this Dired buffer
      ;; (including any Dired subdirectories in the buffer) contains a
      ;; newline character (regardless of whether Dired displays the
      ;; character as a literal newline or as \"\\n\")."
      ;;
      ;; The C's `dolist`/`throw` is a named let that stops at the first
      ;; subdirectory whose listing has one.
      ;;
      ;; **Its answer is Emacs's list, and the callers must test it the
      ;; Elisp way.** A directory with no newline file answers the
      ;; *empty list*, which is true in Scheme - testing it bare made
      ;; every Dired listing display the warning, and the appended
      ;; `*Warnings*' text then reached a renderer edge (see the
      ;; callers' `pair?' and DEPARTURES.md).
      ;;--------------------------------------------------------------
      (if (length> (dired-subdir-alist) 1)
          (let loop ((rest (dired-subdir-alist)) (res #f))
            (if (or res (null? rest))
                res
                (loop (cdr rest)
                      (directory-files (car (car rest)) #f "\n"))))
          (directory-files (default-directory) #f "\n")))

    (define (dired--remove-b-switch)
      ;; GNU Emacs's `dired--remove-b-switch' (dired.el:4094): "Remove
      ;; all variants of the `b' switch from `dired-actual-switches'.
      ;; This removes not only all occurrences of the short form `-b'
      ;; but also the long forms `--escape' and
      ;; `--quoting-style=escape'."
      ;;
      ;; The C's `(cl-pushnew s switches :test 'equal)` is the
      ;; membership test and the cons below: the macro's generalized
      ;; place has no counterpart here, its effect does.
      ;;--------------------------------------------------------------
      (let ((switches '()))
        (for-each
         (lambda (s)
           (when (string-match "\\`-[^-]" s)
             (set! s (remove #\b s)))
           (unless (or (string=? s "-")
                       (string-match "escape" s))
             (unless (member s switches)
               (set! switches (cons s switches)))))
         (string-split (dired-actual-switches)))
        (mapconcat identity (nreverse switches) " ")))

    (define (dired--toggle-b-switch)
      ;; GNU Emacs's `dired--toggle-b-switch' (dired.el:4109): "Add or
      ;; remove `b' switch and redisplay Dired buffer. When the current
      ;; Dired buffer has a file name containing a newline, add the `b'
      ;; switch to the actual switches if it isn't already among them;
      ;; otherwise remove the `b' switch unless it is in
      ;; `dired-listing-switches'. Then redisplay the Dired buffer. When
      ;; `dired-auto-toggle-b-switch' is non-nil, this function is
      ;; called from `post-command-hook' in Dired mode buffers."
      ;;--------------------------------------------------------------
      (when (eq? (major-mode) 'dired-mode)
        (if (and (pair? (dired--filename-with-newline-p))
                 (dired-auto-toggle-b-switch))
            (unless (dired-switches-escape-p (dired-actual-switches))
              (set!dired-actual-switches!
               (concat (dired-actual-switches) " -b"))
              (dired-revert))
            (unless (dired-switches-escape-p (*dired-listing-switches*))
              (when (dired-switches-escape-p (dired-actual-switches))
                (set!dired-actual-switches! (dired--remove-b-switch))
                (dired-revert))))))

    (define (dired--display-filename-with-newline-warning dir)
      ;; GNU Emacs's `dired--display-filename-with-newline-warning'
      ;; (dired.el:4138): "Display a warning if buffer DIR has a file
      ;; name with a newline."
      ;;
      ;; **Both buttons are the C's; the second is a signalling arm.**
      ;; The `here' button turns on `-b' for this Dired buffer and
      ;; reverts it, as Emacs's does. The Info button's target is
      ;; info.el's, which is not ported, so it says so. The
      ;; `*Warnings*' tail is carried now that the warnings buffer is.
      ;;--------------------------------------------------------------
      (let ((msg "Literal newline in file name.
This Dired buffer displays a file name containing a literal newline character.
Executing Dired operations on files displayed this way may fail and signal an
error.  To avoid this you can temporarily change the display for all Dired
buffers, so that newlines in file names appear as \"\\n\", by typing `M-:' and
entering `(setopt dired-auto-toggle-b-switch t)' in the minibuffer.  To change
the display only for this Dired buffer click or press RETURN `%s'.
See `%s' for other alternatives and more information."))
        (display-warning
         'dired
         (format-message
          msg
          (buttonize
           "here"
           (lambda (button)
             (pop-to-buffer dir)
             (when (pair? (dired--filename-with-newline-p))
               (unless (dired-switches-escape-p (dired-actual-switches))
                 (set!dired-actual-switches!
                  (concat (dired-actual-switches) " -b"))
                 (dired-revert))))
           #f "mouse-2: Change newline display")
          (buttonize
           "(emacs) Dired Enter"
           (lambda (button)
             (error "Info is not ported; cannot show `(emacs) Dired Enter'"))
           #f "mouse-2: Jump to Info node")))
        ;; "Display *Warnings* buffer with point at start of message
        ;; instead of at the end" (`dired.el:4159').
        (let ((warnings-buffer (get-buffer "*Warnings*")))
          (when warnings-buffer
            (with-current-buffer warnings-buffer
              (goto-char (point-min)))))))

    (define (dired-goto-next-file)
      ;; GNU Emacs's `dired-goto-next-file' (dired.el:3935): advance to the
      ;; next line that has a file on it.
      ;;
      ;; The C's bound is `(1- (dired-subdir-max))'.
      ;;--------------------------------------------------------------
      (let ((max (- (dired-subdir-max) 1)))
        ;; `while' is Elisp's, and Scheme has no `while' - one left in by
        ;; accident is an unbound variable, so the whole command becomes
        ;; a key that does nothing.
        (let loop ()
          (when (and (not (dired-move-to-filename)) (< (point) max))
            (forward-line 1)
            (loop)))))

    (define (dired-goto-next-nontrivial-file)
      ;; GNU Emacs's `dired-goto-next-nontrivial-file' (dired.el:3924):
      ;; "Position point on first nontrivial file after point."
      ;;--------------------------------------------------------------
      (dired-goto-next-file)            ; "so there is a file to compare with"
      (if (string? (*dired-trivial-filenames*))
          (let loop ()
            (when (and (not (eobp))
                       (string-match-p
                        (*dired-trivial-filenames*)
                        (file-name-nondirectory-part
                         (or (dired-get-filename #f #t) ""))))
              (forward-line 1)
              (dired-move-to-filename)
              (loop)))))

    (define (dired-initial-position dirname)
      ;; GNU Emacs's `dired-initial-position' (dired.el:4022): "Return
      ;; position of point in a new listing of DIRNAME. Point is assumed to
      ;; be at the beginning of a new subdir line. Runs the hook
      ;; `dired-initial-position-hook'."
      ;;
      ;; Not ported: the C's `(and (featurep 'dired-x) dired-find-subdir
      ;; (dired-goto-subdir dirname))', which is dired-x's.
      ;;--------------------------------------------------------------
      (end-of-line)
      (when (*dired-trivial-filenames*) (dired-goto-next-nontrivial-file))
      (run-hooks *dired-initial-position-hook*))

    (define (dired-internal-noselect dir-or-list . rest)
      ;; GNU Emacs's `dired-internal-noselect' (dired.el:1411).
      ;;
      ;; "If DIR-OR-LIST is a string and there is an existing dired buffer
      ;; for it, just leave buffer as it is (don't even call
      ;; `dired-revert'). This saves time especially for deep trees or
      ;; with ange-ftp. The user can type `g' easily, and it is more
      ;; consistent with find-file."
      ;;
      ;; Not ported: `dired-auto-revert-buffer' and the offer to revert a
      ;; directory that changed on disk (`dired-directory-changed-p'),
      ;; `dired--align-all-files', the literal-newline warning, and the
      ;; `ls'-error `unwind-protect' - each named where the C has it.
      ;;--------------------------------------------------------------
      (let* ((switches (and (pair? rest) (car rest)))
             (mode (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (old-buf (current-buffer))
             (dirname (if (pair? dir-or-list) (car dir-or-list) dir-or-list))
             (found (dired-find-buffer-nocreate dirname mode))
             (new-buffer-p (not found))
             (buffer (or found (create-file-buffer dirname))))
        (set-buffer buffer)
        (if (not new-buffer-p)
            ;; "existing buffer ..."
            (cond
             (switches
              ;; "... but new switches. file list may have changed ...
              ;; this calls dired-revert"
              (set!dired-directory! dir-or-list)
              (dired-sort-other switches))
             ;; "Always revert when `dir-or-list' is a cons."
             ((or (pair? dir-or-list) (pair? (dired-directory)))
              (set!dired-directory! dir-or-list)
              (revert-buffer))
             (else #f))
            ;; "Else a new buffer"
            (begin
              (set!buffer-default-directory buffer
                                             (file-name-directory-part dirname))
              (unless switches (set! switches (*dired-listing-switches*)))
              (if mode (mode) (dired-mode dir-or-list switches))
              ;; "default-directory and dired-actual-switches are set now
              ;; (buffer-local), so we can call dired-readin"
              (dired-readin)
              (goto-char (point-min))
              (dired-initial-position dirname)))
        ;; "Pop up a warning if the Dired listing displays a literal
        ;; newline and `ls' can take the `b' switch. We do this here in
        ;; order to get the warning not only when interactively invoking
        ;; `dired' on a directory, but also e.g. when passing the
        ;; directory name as a command line argument when starting Emacs
        ;; from the shell (but inserting subdirs does not call
        ;; `dired-internal-noselect' so we also have to run this test in
        ;; `dired-insert-subdir')."
        (unless (or (dired-auto-toggle-b-switch)
                    (dired-switches-escape-p (*dired-listing-switches*))
                    (dired-switches-escape-p (dired-actual-switches)))
          (when (and (pair? (dired--filename-with-newline-p))
                     ;; "Can't use `dired-use-ls-dired' because users
                     ;; could set it to `t' even though their `ls' does
                     ;; not support \"--dired\"."
                     (dired--check-use-ls-dired))
            (dired--display-filename-with-newline-warning buffer)))
        (set-buffer old-buf)
        buffer))

    (define (dired-read-dir-and-switches str)
      ;; GNU Emacs's `dired-read-dir-and-switches' (`dired.el:1124'):
      ;; "For use in interactive."
      ;;
      ;;   ;; If a dialog is used, call `read-directory-name' so the
      ;;   ;; dialog code knows we want directories.  Some dialogs
      ;;   ;; can only select directories or files when popped up,
      ;;   ;; not both.  If no dialog is used, call `read-file-name'
      ;;   ;; because the user may want completion of file names for
      ;;   ;; use in a wildcard pattern.
      ;;
      ;; This port used to always take the second arm, with a note
      ;; saying there was no dialog here. There is: the menu's and the
      ;; tool bar's Dired Open get `x-file-dialog`, and
      ;; `next-read-file-uses-dialog-p` is what tells the arms apart.
      ;; A typed `C-x d` is still the read-file-name arm, so wildcard
      ;; completion is unchanged.
      ;;--------------------------------------------------------------
      (reverse
       (list
        (if (current-prefix-arg)
            (read-from-minibuffer "Dired listing switches: "
                                  (*dired-listing-switches*))
            #f)
        (if (next-read-file-uses-dialog-p)
            (read-directory-name (string-append "Dired " str "(directory): ")
                                 #f (default-directory) #f)
            (read-file-name (string-append "Dired " str "(directory): ")
                            #f (default-directory) #f)))))

    (define-command (dired dirname . switches-arg)
      "\"Edit\" directory DIRNAME--delete, rename, print, etc. some files in it.
Optional second argument SWITCHES specifies the options to be used
when invoking `insert-directory-program', usually `ls', which produces
the listing of the directory files and their attributes.
Interactively, a prefix argument will cause the command to prompt
for SWITCHES."
      ;; "Cannot use (interactive \"D\") because of wildcards."
      (interactive (dired-read-dir-and-switches ""))
      ;; Emacs's `&optional switches' in the rest-parameter spelling the
      ;; tree uses: `(dired DIR)' is valid Emacs and must be valid here.
      (let* ((switches (and (pair? switches-arg) (car switches-arg)))
             (buf (dired-noselect dirname switches)))
        (if buf
            (pop-to-buffer-same-window buf)
            (current-buffer))))

    (define-command (dired-from-menubar dirname . switches-arg)
      ;; GNU Emacs's `dired-from-menubar` (`dired.el:1251`): "Edit an
      ;; existing directory." "This lets clicks on the menu bar invoke
      ;; Dired even if some feature remaps the Dired command to another
      ;; command that does not handle this situation correctly" - the
      ;; C's own comment - which is why the menu and the tool bar name
      ;; this command and not `dired`.
      ;;--------------------------------------------------------------
      "Edit an existing directory."
      (interactive (dired-read-dir-and-switches ""))
      (dired dirname (and (pair? switches-arg) (car switches-arg))))

    (define (dired-remember-marks beg end)
      ;; GNU Emacs's `dired-remember-marks' (dired.el:2364): "Return alist
      ;; of files and their marks, from BEG to END."
      ;;
      ;; "Must unhide to make this work": a hidden subdirectory's file
      ;; lines cannot be read while `dired--hidden-p' is true.
      ;;--------------------------------------------------------------
      (if (dired--find-hidden-pos (point-min) (point-max))
          (dired--unhide (point-min) (point-max)))
      (let ((alist '()))
        (save-excursion
          (goto-char beg)
          (let loop ()
            (when (re-search-forward dired-re-mark end #t)
              (let ((fil (dired-get-filename #f #t)))
                (when fil
                  (set! alist (cons (cons fil (preceding-char)) alist))))
              (loop))))
        alist))

    (define (dired-mark-remembered alist)
      ;; GNU Emacs's `dired-mark-remembered' (dired.el:2377): "Mark all
      ;; files remembered in ALIST. Each element of ALIST looks like (FILE
      ;; . MARKERCHAR)."
      ;;--------------------------------------------------------------
      (save-excursion
        ;; `while' is Elisp's; `for-each' is what this is here
        (for-each
         (lambda (elt)
           (let ((fil (car elt))
                 (chr (cdr elt)))
             (when (dired-goto-file fil)
               (beginning-of-line)
               (delete-char 1)
               (insert chr))))
         alist)))

    (define (dired-remember-hidden)
      ;; GNU Emacs's `dired-remember-hidden' (dired.el:2392): "Return a
      ;; list of names of subdirs currently hidden." The C's
      ;; `pcase-dolist` moves point to each recorded position; the walk
      ;; here does the same (it is called before the revert's own
      ;; position saving in Emacs, and the C makes no effort to restore
      ;; it).
      ;;--------------------------------------------------------------
      (let ((result '()))
        (for-each
         (lambda (pair)
           (goto-char (cdr pair))
           (end-of-line)
           (if (dired--hidden-p)
               (set! result (cons (car pair) result))))
         (dired-subdir-alist))
        result))

    (define (dired-insert-old-subdirs old-subdir-alist)
      ;; GNU Emacs's `dired-insert-old-subdirs' (dired.el:2402): "Try to
      ;; insert all subdirs that were displayed before. Do so according
      ;; to the former subdir alist OLD-SUBDIR-ALIST."
      ;;
      ;; A recursive buffer (`R' in the switches) already lists its
      ;; subdirectories, so there is nothing to insert. The C's
      ;; `condition-case` catches `error` and nothing else; the `guard`
      ;; re-raises a quit, which Emacs's would not catch either.
      ;; `dired-insert-subdir` is dired-aux's, through the seam.
      ;;--------------------------------------------------------------
      (if (string-match "R" (dired-actual-switches))
          #f
          (let ((insert (*dired-insert-subdir-function*)))
            (for-each
             (lambda (elt)
               (let ((dir (car elt)))
                 (guard (e ((quit-condition? e) (raise e))
                           (else #f))
                   (dired-uncache dir)
                   (if insert (insert dir)))))
             old-subdir-alist)
            #f)))

    (define (dired-goto-file-1 file full-name limit)
      ;; GNU Emacs's `dired-goto-file-1' (dired.el:3988): "Advance to the
      ;; Dired listing labeled by FILE; return its position. Return nil if
      ;; the listing is not found."
      ;;
      ;; "Filenames are preceded by SPC, this makes the search faster";
      ;; and the answer is checked, because "Match could have BASE just as
      ;; initial substring or in permission bits etc."
      ;;
      ;; Not ported: the `string-replace' of `\n' and `\t' for a `-b'
      ;; listing, since this port's listing never carries them - the `\'
      ;; doubling above it is unconditional in the C and is here too.
      ;;--------------------------------------------------------------
      ;; The `\x0d' is a carriage return - the *default* reader's escape,
      ;; two hex digits and nothing after them. It was written `"\x0d;"'
      ;; while the editor ran under `guile --r7rs', where the `;' is the
      ;; end of the escape; the default reader takes it as an ordinary
      ;; character, so the search string was `CR ;' and dired's `^M'
      ;; quoting stopped working.
      (let* ((str (string-replace "\x0d" "\\^m" file))
             (str (string-replace "\\" "\\\\" str))
             (search-string (string-append " " str)))
        (let loop ((found #f))
          (if (or found (not (search-forward search-string limit #t)))
              found
              (if (equal? full-name (dired-get-filename #f #t))
                  (dired-move-to-filename)
                  (begin (forward-line 1) (loop #f)))))))

    (define (dired-goto-file file)
      ;; GNU Emacs's `dired-goto-file' (dired.el:3940): "Go to line
      ;; describing file FILE in this Dired buffer. Return value of point
      ;; on success, else nil. FILE must be an absolute file name."
      ;;
      ;; Not ported: the C's `prog1 (push-mark)' in the interactive spec
      ;; and the `dired-mode' mode check; and its second search, for the
      ;; name relative to `default-directory', which is for buffers
      ;; `find-dired' made.
      ;;--------------------------------------------------------------
      (unless (file-name-absolute-p file)
        (error "File name `%s' is not absolute" file))
      (let* ((file (directory-file-name file)) ; "does no harm if not a directory"
             (dir (file-name-directory-part file))
             (found (or
                     ;; "First, look for a listing under the absolute name."
                     (save-excursion
                       (dired-goto-file-1 file file (point-max)))
                     ;; "Otherwise, look for it as a relative name, a base
                     ;; name only. The hair is to get the result of
                     ;; `dired-goto-subdir' without calling it if we don't
                     ;; have any subdirs."
                     (save-excursion
                       (when (if (string=? dir (expand-file-name
                                                (default-directory)))
                                 (goto-char (point-min))
                                 ;; the C's `(and (cdr dired-subdir-alist)
                                 ;; (dired-goto-subdir dir))' - the
                                 ;; subdirectory work
                                 #f)
                         (dired-goto-file-1 (file-name-nondirectory-part file)
                                            file (dired-subdir-max)))))))
        ;; "Return buffer position, if found" - and the C's `(if found
        ;; (goto-char found))' *moves point there*, which is what its
        ;; callers rely on: `dired-mark-remembered' asks for the file and
        ;; then does `(beginning-of-line) (delete-char 1) (insert chr)'
        ;; *at that point*. Answering the position without moving left
        ;; point where the caller had it, so a revert put every restored
        ;; mark on whatever line point happened to be on - which was the
        ;; header.
        (if found (goto-char found) #f)))

    (define (dired-revert . rest)
      ;; "Reread the Dired buffer.
      ;; Must also be called after `dired-actual-switches' have changed.
      ;; Should not fail even on completely garbaged buffers.
      ;; Preserves old cursor, marks/flags, hidden-p."
      ;;
      ;; "Dired sets `revert-buffer-function' to this function. The args
      ;; ARG and NOCONFIRM, passed from `revert-buffer', are ignored." It
      ;; is not a command: the C has no `interactive' spec, and `g' is
      ;; bound to `revert-buffer', which is what finds it here.
      ;;
      ;; Not ported: the saved cursor and window positions
      ;; (`dired-save-positions'/'dired-restore-positions') and
      ;; `dired--align-all-files' - each named where the C has it.
      ;; `hack-dir-local-variables-non-file-buffer` is carried, below.
      ;;--------------------------------------------------------------
      (widen)                           ; "just in case user narrowed"
      (let* ((modflag (buffer-modified-p))
             ;; "only after dired-remember-hidden since this unhides":
             ;; computing the hidden list first reads each header line
             ;; before `dired-remember-marks' takes the property off.
             (hidden-subdirs (dired-remember-hidden))
             (old-subdir-alist (cdr (reverse (dired-subdir-alist))))
             (mark-alist #f))
        (goto-char (point-min))
        (set! mark-alist
              (dired-remember-marks (point-min) (point-max)))
        ;; "treat top level dir extra (it may contain wildcards)"
        (if (not (pair? (dired-directory)))
            (dired-uncache (dired-directory))
            (begin
              (dired-uncache (car (dired-directory)))
              (for-each (lambda (dir)
                          (if (file-name-absolute-p dir)
                              (dired-uncache dir)))
                        (cdr (dired-directory)))))
        ;; "Run dired-after-readin-hook just once, below."
        (parameterize ((*dired-after-readin-hook* '()))
          (dired-readin)
          (dired-insert-old-subdirs old-subdir-alist))
        ;; The C binds `inhibit-read-only' to t around its whole body, and
        ;; `dired-mark-remembered' is what needs it: it puts each mark
        ;; back by deleting and inserting in the buffer, which is
        ;; read-only in dired-mode. `case-fold-search' is nil there too,
        ;; for the ls flags it compares.
        (parameterize ((*inhibit-read-only* #t)
                       (*case-fold-search* #f))
          (dired-mark-remembered mark-alist))
        ;; "... run the hook for the whole buffer, and only after markers
        ;; have been reinserted"
        (run-hooks *dired-after-readin-hook*)
        ;; "hide subdirs that were hidden"
        (save-excursion
          (for-each (lambda (dir)
                      (let ((goto (*dired-goto-subdir-function*))
                            (hide (*dired-hide-subdir-function*)))
                        (if (and goto (goto dir) hide)
                            (hide 1))))
                    hidden-subdirs))
        (unless modflag (restore-buffer-modified-p #f))
        ;; `(hack-dir-local-variables-non-file-buffer)' (`dired.el:2274').
        ;; It reads what the hooks above changed - the buffer's
        ;; `default-directory' and its major mode - which is why the C
        ;; calls it after the restore.
        (hack-dir-local-variables-non-file-buffer)
        ;; Emacs's `dired-revert' answers nil (`restore-buffer-modified-p'
        ;; is the C's last form and `set-buffer-modified-p' answers nil);
        ;; the unspecified value this tree's setters answer is true, and
        ;; a command's value is what a REPL caller sees.
        #f))

    ;;----------------------------------------------------------------
    ;; The mode
    ;;------------------------------------------------------------------

    (define (make-dired-mode-map)
      ;; GNU Emacs's `dired-mode-map' (dired.el:2424), "Local keymap for
      ;; Dired mode buffers", whose parent is `special-mode-map'.
      ;;
      ;; The subset bound here is the one whose commands are ported; the
      ;; rest of the C's map is listed in the library comment.
      ;;--------------------------------------------------------------
      (let ((map (km:keymap '*dired-mode-map*)))
        ;; the C's `:parent special-mode-map' in the map's own
        ;; `defvar-keymap' (dired.el:2427), which is where it belongs
        ;; because `dired-mode' is a plain function and not a derived mode
        (set-keymap-parent map special-mode-map)
        (define (bind! key command)
          (define-key map (kbd key) command))
        (bind! "n" dired-next-line)
        (bind! "SPC" dired-next-line)
        (bind! "p" dired-previous-line)
        (bind! ">" dired-next-dirline)
        (bind! "^" dired-up-directory)
        (bind! "j" dired-goto-file)
        (bind! "o" dired-find-file-other-window)
        (bind! "a" dired-find-alternate-file)
        (bind! "m" dired-mark)
        (bind! "u" dired-unmark)
        (bind! "d" dired-flag-file-deletion)
        (bind! "<" dired-prev-dirline)
        (bind! "g" revert-buffer)
        ;; dired-aux's commands (`dired.el:2442'-`:2514`), bound as
        ;; *symbols*: dired.scm cannot import dired-aux (dired-aux
        ;; imports this library), so each is resolved through
        ;; `%command-autoloads`, which loads the library on first use -
        ;; what Emacs's autoload objects do.
        (bind! "l" 'dired-do-redisplay)
        (bind! "M" 'dired-do-chmod)
        (bind! "G" 'dired-do-chgrp)
        (bind! "O" 'dired-do-chown)
        (bind! "T" 'dired-do-touch)
        ;; The copy/rename/symlink family (`dired.el:2439'-`:2455'), bound
        ;; as *symbols* like the attribute commands above: they live in
        ;; dired-aux, `%command-autoloads` names the library, and
        ;; `dispatch-action` loads it when the key first reaches it.
        (bind! "C" 'dired-do-copy)
        (bind! "R" 'dired-do-rename)
        (bind! "S" 'dired-do-symlink)
        (bind! "H" 'dired-do-hardlink)
        (bind! "Y" 'dired-do-relsymlink)
        (bind! "P" 'dired-do-print)
        (bind! "A" 'dired-do-find-regexp)
        (bind! "Q" 'dired-do-find-regexp-and-replace)
        (bind! "Z" 'dired-do-compress)
        (bind! "c" 'dired-do-compress-to)
        (bind! "w" dired-copy-filename-as-kill)
        (bind! "y" 'dired-show-file-type)
        (bind! "+" 'dired-create-directory)
        (bind! "." 'dired-clean-directory)
        (bind! "E" 'dired-do-open)
        (bind! "X" 'dired-do-shell-command)
        (bind! "!" 'dired-do-shell-command)
        (bind! "&" 'dired-do-async-shell-command)
        ;; The subdirectory machinery (`dired.el:2463'-`:2541'), dired-aux's
        ;; commands as symbols; `dired-next-subdir' is this library's own
        ;; and is held as its value.
        (bind! "C-M-d" 'dired-tree-down)
        (bind! "C-M-u" 'dired-tree-up)
        (bind! "C-M-n" dired-next-subdir)
        (bind! "C-M-p" 'dired-prev-subdir)
        (bind! "* s" 'dired-mark-subdir-files)
        (bind! "i" 'dired-maybe-insert-subdir)
        (bind! "M-G" 'dired-goto-subdir)
        (bind! "$" 'dired-hide-subdir)
        (bind! "M-$" 'dired-hide-all)
        ;; RET is the event `control-M' (13) and not `#\return': a
        ;; terminal sends byte 13, and Emacs's keymap has the same key,
        ;; where RET and C-m are one key.
        (bind! "C-m" dired-find-file)
        (bind! "f" dired-find-file)
        (bind! "e" dired-find-file)
        (bind! "q" quit-window)
        ;; dired.el:2443-2507, the commands added with the mark and
        ;; display family. `*' and `%' are prefix keys; `define-key'
        ;; makes the prefixes (`Fdefine_key''s `define_as_prefix').
        (bind! "#" dired-flag-auto-save-files)
        (bind! "~" dired-flag-backup-files)
        (bind! "M-DEL" dired-unmark-all-files)
        (bind! "M-{" dired-prev-marked-file)
        (bind! "M-}" dired-next-marked-file)
        (bind! "t" dired-toggle-marks)
        (bind! "v" dired-view-file)
        (bind! "C-o" dired-display-file)
        (bind! "DEL" dired-unmark-backward)
        (bind! "* *" dired-mark-executables)
        (bind! "* /" dired-mark-directories)
        (bind! "* @" dired-mark-symlinks)
        (bind! "* %" dired-mark-files-regexp)
        (bind! "* N" dired-number-of-marked-files)
        (bind! "* c" dired-change-marks)
        (bind! "* m" dired-mark)
        (bind! "* u" dired-unmark)
        (bind! "* ?" dired-unmark-all-files)
        (bind! "* !" dired-unmark-all-marks)
        (bind! "U" dired-unmark-all-marks)
        (bind! "* DEL" dired-unmark-backward)
        (bind! "* C-n" dired-next-marked-file)
        (bind! "* C-p" dired-prev-marked-file)
        (bind! "* t" dired-toggle-marks)
        (bind! "% d" dired-flag-files-regexp)
        (bind! "% g" dired-mark-files-containing-regexp)
        (bind! "% m" dired-mark-files-regexp)
        (bind! "% &" dired-flag-garbage-files)
        ;; The regexp copy/rename/link family and the case changes
        ;; (`dired.el:2475'-`:2485'); dired-aux's, bound as symbols.
        (bind! "% u" 'dired-upcase)
        (bind! "% l" 'dired-downcase)
        (bind! "% r" 'dired-do-rename-regexp)
        (bind! "% C" 'dired-do-copy-regexp)
        (bind! "% H" 'dired-do-hardlink-regexp)
        (bind! "% R" 'dired-do-rename-regexp)
        (bind! "% S" 'dired-do-symlink-regexp)
        (bind! "% Y" 'dired-do-relsymlink-regexp)
        map))

    (define dired-mode-map (make-dired-mode-map))

    ;; dired.el:1214 is `;;;###autoload (keymap-set ctl-x-map "d" #'dired)'.
    ;; It is the last thing in the file for the reason the other binding
    ;; libraries give: `define-key' holds the command's value, and Guile
    ;; resolves a binding when the form is evaluated.
    (define-key *default-keymap* (kbd "C-x d")
      dired)

    ;; `files.el''s `find-directory-functions' is `(cvs-dired-noselect
    ;; dired-noselect)' - it names this function, so visiting a directory
    ;; with `C-x C-f' runs Dired. A hook here is a list of *procedures*,
    ;; so files.el cannot name a function in the library that is built on
    ;; it: this library adds itself, once, at load. `cvs-dired-noselect'
    ;; is CVS's and is not ported.
    (*find-directory-functions* (list dired-noselect))

    (put 'dired-mode 'mode-class 'special)
    ;; ^ "Identify special modes" (`dired.el:2835`). `dired-mode` is
    ;; hand-written below (its `&optional dirname switches` signature is
    ;; not one `define-derived-mode` can give), so it cannot inherit the
    ;; property from `special-mode` the way the derived modes do; this is
    ;; the C's own line. `view-mode-enter` reads it to refuse View mode
    ;; in a Dired buffer.
    (define (dired-mode . rest)
      ;; GNU Emacs's `dired-mode' (dired.el:2840) is a plain function, not
      ;; a `define-derived-mode': its signature is `(&optional dirname
      ;; switches)' and `dired-internal-noselect' calls it with them for a
      ;; new buffer. Two more differences follow from that. The C's keymap
      ;; declares its parent on the map itself (`:parent special-mode-map',
      ;; dired.el:2427) rather than having the mode set it; and this tree's
      ;; `define-derived-mode' generates a function of no arguments, so the
      ;; shape had to be written out by hand.
      ;;
      ;; The C also sets things this tree has no counterpart for -
      ;; `mode-line-buffer-identification', `font-lock-defaults',
      ;; `desktop-save-buffer', `buffer-stale-function',
      ;; `buffer-auto-revert-by-notification', `page-delimiter',
      ;; `list-buffers-directory', `grep-read-files-function',
      ;; `dired-switches-alist', the invisibility spec, the `dnd' and
      ;; isearch/context-menu hooks, and `window-point-context-*'.
      ;; `hack-dir-local-variables-non-file-buffer` is called from
      ;; `dired-revert` here, which is what a fresh listing runs; the C
      ;; calls it from both places.
      ;;--------------------------------------------------------------
      "Mode for \"editing\" directory listings."
      (let ((dirname (and (pair? rest) (car rest)))
            (switches (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (kill-all-local-variables)
        (use-local-map dired-mode-map)
        ;; "default-directory is already set" - `dired-internal-noselect'
        ;; set it before calling this, and `dired-advertise' reads it.
        (dired-advertise)
        (set!major-mode 'dired-mode)
        (set!mode-name "Dired")
        (set!buffer-read-only (current-buffer) #t)
        ;; The C's `(add-to-invisibility-spec '(dired . t))',
        ;; `(dired-filename-update-invisibility-spec)', and then "Ignore
        ;; dired-hide-details-* value of invisible text property by
        ;; default": with the spec still `t', every `invisible' property
        ;; would hide, including the detail properties
        ;; `dired-insert-set-properties' writes whether or not the mode
        ;; is on. The `(dired . t)' entry is a cons here as it is in the
        ;; C - `(cdr tem)' non-nil makes it hide with an ellipsis.
        (add-to-invisibility-spec (cons 'dired #t))
        (dired-filename-update-invisibility-spec)
        (let ((spec (buffer-local-value (current-buffer)
                                        'buffer-invisibility-spec #t)))
          (when (eq? spec #t)
            (set-buffer-local-value! (current-buffer)
                                     'buffer-invisibility-spec
                                     (list #t))))
        ;; "Dired sets `revert-buffer-function' to this function" - which
        ;; is what makes `g' and any `revert-buffer' call read the
        ;; directory again rather than the file's text.
        (set-buffer-local-value! (current-buffer) 'revert-buffer-function
                                 dired-revert)
        (set!dired-directory! (or dirname (default-directory)))
        ;; "list-buffers uses this to display the dir being edited in this
        ;; buffer" (`dired.el:2912') - the File column of `C-x C-b' for a
        ;; buffer that visits no file. `list-buffers-directory' is
        ;; `menu-bar.el''s variable and this tree's buffer-local table
        ;; needs no definition of it, so the key is the symbol.
        (set-buffer-local-value!
         (current-buffer) 'list-buffers-directory
         ;; `(listp dired-directory)' in Emacs, which is also true of nil
         ;; and whose `(car nil)' is nil; `pair?' is the same test without
         ;; the nil case, which `expand-file-name' could not take.
         (expand-file-name (if (pair? (dired-directory))
                               (car (dired-directory))
                               (dired-directory))))
        (set!dired-actual-switches! (or switches (*dired-listing-switches*)))
        (set!dired-subdir-alist! '())
        ;; The C's last act is `(dired-sort-other dired-actual-switches t)':
        ;; the switches are already set, and `t' is NO-REVERT, so what
        ;; `dired-sort-other' would add - `dired-sort-R-check''s subdir
        ;; save and the mode line's "by date" - is what it does not.
        ;; `(hack-dir-local-variables-non-file-buffer)' (`dired.el:2944'):
        ;; "before sorting", which is why it is here.
        (hack-dir-local-variables-non-file-buffer)
        (dired-sort-other (dired-actual-switches) #t)
        ;; The C's `(setq-local font-lock-defaults
        ;; '(dired-font-lock-keywords t nil nil beginning-of-line))'
        ;; (dired.el:2919): KEYWORDS-ONLY is t, since a Dired buffer has
        ;; no comments or strings to fontify syntactically, and the
        ;; fifth element is the slot that used to hold
        ;; `font-lock-beginning-of-syntax-function' - which
        ;; `font-lock-set-defaults' skips when it is not a cons, and the
        ;; port of that reads neither.
        (set!font-lock-defaults!
         (list dired-font-lock-keywords #t #f #f 'beginning-of-line))
        ;; Emacs's `dired-mode' sets `font-lock-defaults' and stops
        ;; there - it does *not* turn Font Lock on: Global Font Lock does
        ;; that, off `after-change-major-mode-hook'. Turning it on here
        ;; was this port's invention, and it fontified during
        ;; `dired-readin' - before `dired-build-subdir-alist' had run -
        ;; which the symlink keywords cannot survive, because they ask
        ;; `dired-file-name-at-point' and that asks
        ;; `dired-current-directory', whose answer for an empty alist is
        ;; "No subdir-alist in %s". **That reason is gone now that
        ;; jit-lock is ported** (`jit-lock.scm`): a change only marks the
        ;; region and the fontification happens at display time, when the
        ;; alist is built. The late turn-on in `dired-readin` is kept
        ;; for now, and can move here the next time this function is
        ;; touched.
        ;; The C's `(when dired-auto-toggle-b-switch (add-hook
        ;; 'post-command-hook #'dired--toggle-b-switch nil t))'
        ;; (`dired.el:2952'): LOCAL t, so only a Dired buffer runs it.
        (when (dired-auto-toggle-b-switch)
          (add-hook *post-command-hook* dired--toggle-b-switch #f #t))
        (run-mode-hooks *dired-mode-hook*)))

    ;; GNU Emacs's `dired-hide-details-mode' (dired.el:3412), a
    ;; `define-minor-mode' there and here. The macro makes the variable,
    ;; the command and the hook; the body's second half in the C adds and
    ;; removes an entry on `wdired-mode-hook', which has no target
    ;; because wdired is not ported - a named gap, not a stub.
    (define-minor-mode dired-hide-details-mode
      "Toggle visibility of detailed information in current Dired buffer.
When this minor mode is enabled, details such as file ownership and
permissions are hidden from view.

See options: `dired-hide-details-hide-symlink-targets',
`dired-hide-details-hide-information-lines' and
`dired-hide-details-hide-absolute-location'."
      (unless (derived-mode-p '(dired-mode wdired-mode))
        (error "Not a Dired buffer"))
      (dired-hide-details-update-invisibility-spec))

    (define (dired-hide-details-update-invisibility-spec)
      ;; GNU Emacs's `dired-hide-details-update-invisibility-spec'
      ;; (dired.el:3433).
      ;;--------------------------------------------------------------
      (funcall (if (dired-hide-details-mode-variable)
                   add-to-invisibility-spec
                   remove-from-invisibility-spec)
               'dired-hide-details-detail)
      (funcall (if (and (dired-hide-details-mode-variable)
                        (*dired-hide-details-hide-information-lines*))
                   add-to-invisibility-spec
                   remove-from-invisibility-spec)
               'dired-hide-details-information)
      (funcall (if (and (dired-hide-details-mode-variable)
                        (*dired-hide-details-hide-absolute-location*))
                   add-to-invisibility-spec
                   remove-from-invisibility-spec)
               'dired-hide-details-absolute-location)
      (funcall (if (and (dired-hide-details-mode-variable)
                        (*dired-hide-details-hide-symlink-targets*)
                        (not (derived-mode-p '(wdired-mode))))
                   add-to-invisibility-spec
                   remove-from-invisibility-spec)
               'dired-hide-details-link))

    (define (dired-filename-update-invisibility-spec)
      "Update `buffer-invisibility-spec' for filenames.
Specifically, the filename invisibility spec is added in Dired
buffers and removed in WDired buffers."
      ;; GNU Emacs's `dired-filename-update-invisibility-spec'
      ;; (dired.el:3458). WDired is not ported, so the removed arm is
      ;; unreachable; the test is kept as the C's.
      (funcall (if (derived-mode-p '(dired-mode))
                   add-to-invisibility-spec
                   remove-from-invisibility-spec)
               (cons 'dired-filename-hide #t)))

    (define (dired--hide start end)
      ;; GNU Emacs's `dired--hide' (dired.el:3473).
      ;;
      ;; "The old code used selective-display which only works at a
      ;; line-granularity, so it used start and end positions that where
      ;; approximate (\"anywhere on the line is fine\")." The `invisible'
      ;; value is the symbol `dired' - `dired--hidden-p' compares `eq' to
      ;; it, and the hide-details values are different symbols.
      ;;--------------------------------------------------------------
      (save-excursion
        (put-text-property (begin (goto-char start) (line-end-position))
                           (begin (goto-char end) (line-end-position))
                           'invisible 'dired)))

    (define (dired--unhide start end)
      ;; GNU Emacs's `dired--unhide' (dired.el:3482): take the
      ;; `invisible' property back off, and put the file-line properties
      ;; back (they went with it).
      ;;--------------------------------------------------------------
      (save-excursion
        (parameterize ((*inhibit-read-only* #t))
          (remove-list-of-text-properties
           (begin (goto-char start) (line-end-position))
           (begin (goto-char end) (line-end-position))
           '(invisible))
          (dired-insert-set-properties start end))))

    ;;----------------------------------------------------------------
    ;; The menus - `dired.el:2577-2786'
    ;;----------------------------------------------------------------
    ;; The C's `easy-menu-define' forms, in the file's order, less the
    ;; items whose commands this tree does not have. Every kept item keeps
    ;; the C's label, position, `:help' string and callback. A menu whose
    ;; commands are *all* missing (`dired-mode-regexp-menu') is not
    ;; defined at all: an empty drop-down is only a dead key.
    ;;
    ;; The bar order comes out as Emacs's does, by `define-key''s
    ;; prepending: Operate, Mark, Regexp, Immediate, Subdir after the
    ;; global items. Emacs's own order in a Dired buffer is File Edit
    ;; Options Buffers Tools Operate Mark Regexp Immediate Subdir Help -
    ;; measured with `menu-bar-keymap'. Options and Tools are the global
    ;; menus' entries, not Dired's.
    ;;--------------------------------------------------------------
    (easy-menu-define dired-mode-subdir-menu dired-mode-map
      "Subdir menu for Dired mode."
      '("Subdir"
        #("Insert This Subdir" dired-maybe-insert-subdir
         :help "Insert contents of subdirectory"
         :enable (let ((f (dired-get-filename #f #t)))
                   (and f (file-directory-p f))))
        #("Next Dirline" dired-next-dirline
         :help "Move to previous directory-file line")
        #("Prev Dirline" dired-prev-dirline
         :help "Move to next directory-file line")
        #("Next Subdir" dired-next-subdir
         :help "Go to next subdirectory header line")
        #("Prev Subdir" dired-prev-subdir
         :help "Go to previous subdirectory header line")
        #("Up Directory" dired-up-directory
         :help "Edit the parent directory")
        #("Tree Up" dired-tree-up
         :help "Go to first subdirectory header up the tree")
        #("Tree Down" dired-tree-down
         :help "Go to first subdirectory header down the tree")
        #("Hide/UnHide Subdir" dired-hide-subdir
         :help "Hide or unhide current directory listing")
        #("Hide All" dired-hide-all
         :help "Hide all subdirectories, leave only header lines")))
    ;; ^ The C's whole `dired-mode-subdir-menu' (`dired.el:2577'); the
    ;; commands after `dired` are dired-aux's, bound as symbols. (The two
    ;; Dirline `:help' strings are the C's own; they are swapped there.)

    (easy-menu-define dired-mode-immediate-menu dired-mode-map
      "Immediate menu for Dired mode."
      '("Immediate"
        #("Create Empty file..." dired-create-empty-file
         :help "Create an empty file")
        #("Create Directory..." dired-create-directory
         :help "Create a directory")
        #("Find This File" dired-find-file
         :help "Edit file at cursor")
        #("Find in Other Window" dired-find-file-other-window
         :help "Edit file at cursor in other window")
        #("Display in Other Window" dired-display-file
         :help "Display file at cursor in other window")
        #("View This File" dired-view-file
         :help "Examine file at cursor in read-only mode")
        "---"
        #("#Marked Files" dired-number-of-marked-files
         :help "Display the number and size of the marked files")
        #("Refresh" revert-buffer
         :help "Update contents of shown directories")
        #("Hide Details" dired-hide-details-mode
         :help "Hide details in buffer"
         :style toggle
         :selected (dired-hide-details-mode-variable))
        #("Display Externally" dired-do-open
         :help "Display file in external viewer")))
    ;; ^ Less wdired, the diff and compare family, the
    ;; isearch-in-filenames pair and the image-dired commands: each
    ;; waits on a command or a feature this tree does not have
    ;; (wdired.el, the diff packages, isearch's filename mode and
    ;; image-dired.el). The two create commands are dired-aux.el's and
    ;; are reached as symbols, like the Operate menu's.
    ;;
    ;; **`:selected` names this tree's accessor, not the variable**: the
    ;; item's form is evaluated in the ambient module (the user's
    ;; environment for a menu), where `dired-hide-details-mode-variable`
    ;; is the generated buffer-local reader - a bare symbol would be an
    ;; unbound variable there.

    (easy-menu-define dired-mode-regexp-menu dired-mode-map
      "Regexp menu for Dired mode."
      '("Regexp"
        #("Mark Containing..." dired-mark-files-containing-regexp
         :help "Mark files whose contents matches regexp")
        #("Mark..." dired-mark-files-regexp
         :help "Mark files matching regexp for future operations")
        #("Flag..." dired-flag-files-regexp
         :help "Flag files matching regexp for deletion")
        #("Copy..." dired-do-copy-regexp
         :help "Copy marked files matching regexp")
        #("Rename..." dired-do-rename-regexp
         :help "Rename marked files matching regexp")
        #("Symlink..." dired-do-symlink-regexp
         :help "Make symbolic links for files matching regexp")
        #("Relative Symlink..." dired-do-relsymlink-regexp
         :help "Make relative symbolic links for files matching regexp")
        #("Hardlink..." dired-do-hardlink-regexp
         :help "Make hard links for files matching regexp")
        #("Upcase" dired-upcase
         :help "Rename marked files to upper-case name")
        #("Downcase" dired-downcase
         :help "Rename marked files to lower-case name")))
    ;; ^ Less the image-dired tag search. The seven commands are
    ;; dired-aux.el's, bound as symbols like the rest.

    (easy-menu-define dired-mode-mark-menu dired-mode-map
      "Mark menu for Dired mode."
      '("Mark"
        #("Toggle Marks" dired-toggle-marks
         :help "Mark unmarked files, unmark marked ones")
        #("Mark" dired-mark
         :help "Mark current line's file for future operations")
        #("Unmark" dired-unmark
         :help "Unmark or unflag current line's file")
        #("Flag" dired-flag-file-deletion
         :help "Flag current line's file for deletion")
        #("Flag Auto-save Files" dired-flag-auto-save-files
         :help "Flag auto-save files for deletion")
        #("Flag Backup Files" dired-flag-backup-files
         :help "Flag all backup files for deletion")
        #("Flag Garbage Files" dired-flag-garbage-files
         :help "Flag unneeded files for deletion")
        #("Mark Executables" dired-mark-executables
         :help "Mark all executable files")
        #("Mark Old Backups" dired-clean-directory
         :help "Flag old numbered backups for deletion")
        #("Mark Directories" dired-mark-directories
         :help "Mark all directories except `.' and `..'")
        #("Mark Symlinks" dired-mark-symlinks
         :help "Mark all symbolic links")
        #("Unmark All" dired-unmark-all-marks)
        #("Change Marks..." dired-change-marks
         :help "Replace marker with another character")
        #("Next Marked" dired-next-marked-file
         :help "Move to next marked file")
        #("Previous Marked" dired-prev-marked-file
         :help "Move to previous marked file")))
    ;; ^ "Mark Old Backups" is `dired-clean-directory`, dired-aux's,
    ;; bound here as a symbol. "Mark Symlinks" is `:visible (fboundp
    ;; 'make-symbolic-link)' in the C, and `make-symbolic-link' is now
    ;; ported, so the C's own rule shows it. The command
    ;; `dired-mark-symlinks' was already here and `* @' is bound.

    (easy-menu-define dired-mode-operate-menu dired-mode-map
      "Operate menu for Dired mode."
      '("Operate"
        #("Copy to..." dired-do-copy
         :help "Copy current file or all marked files")
        #("Rename to..." dired-do-rename
         :help "Rename current file or move marked files")
        ("Delete"
         #("Delete Flagged Files" dired-do-flagged-delete
          :help "Delete all files flagged for deletion (D)")
         #("Delete Marked (Not Flagged) Files" dired-do-delete
          :help "Delete current file or all marked files (excluding flagged files)"))
        #("Shell Command..." dired-do-shell-command
         :help "Run a shell command on current or marked files")
        #("Asynchronous Shell Command..." dired-do-async-shell-command
         :help "Run a shell command asynchronously on current or marked files")
        #("Symlink to..." dired-do-symlink
         :help "Make symbolic links for current or marked files")
        #("Relative Symlink to..." dired-do-relsymlink
         :help "Make relative symbolic links for current or marked files")
        #("Hardlink to..." dired-do-hardlink
         :help "Make hard links for current or marked files")
        #("Print..." dired-do-print
         :help "Ask for print command and print marked files")
        #("Compress" dired-do-compress
         :help "Compress/uncompress marked files")
        #("Change Timestamp..." dired-do-touch
         :help "Change timestamp of marked files")
        #("Change Mode..." dired-do-chmod
         :help "Change mode (attributes) of marked files")
        #("Change Group..." dired-do-chgrp
         :help "Change the group of marked files")
        #("Change Owner..." dired-do-chown
         :help "Change the owner of marked files")
        #("Search Files..." dired-do-find-regexp
         :help "Search marked files for matches of regexp")
        #("Query Replace in Files..." dired-do-find-regexp-and-replace
         :help "Replace regexp matches in marked files")))
    ;; ^ Less Byte-compile and Load and the two Isearch Files commands
    ;; (dired-aux.el's remaining commands, not ported), epa-dired and
    ;; the image-dired commands. Emacs's `:visible` on the
    ;; group/owner items is
    ;; `(not (memq system-type '(ms-dos windows-nt)))`; there is no
    ;; system-type here and this tree runs on GNU/Linux, so both are
    ;; always shown, which is Emacs's answer on the same machine.

    ;;----------------------------------------------------------------
    (define dired-ls-sorting-switches "SXU")
    ;; ^ GNU Emacs's `dired-ls-sorting-switches' (dired.el:5114): "String
    ;; of `ls' switches (single letters) except \"t\" that influence
    ;; sorting."

    (define *dired-sort-inhibit* (make-parameter #f))
    ;; ^ GNU Emacs's `dired-sort-inhibit'.

    (define dired-sort-by-date-regexp
      (string-append "\\(\\`\\| \\)-[^- ]*t"
                     ;; "`dired-ls-sorting-switches' after -t overrides -t."
                     "[^ " dired-ls-sorting-switches "]*"
                     "\\(\\(\\`\\| +\\)\\(--[^ ]+\\|-[^- t"
                     dired-ls-sorting-switches "]+\\|"
                     ;; "Allow quoted strings"
                     "\"[^\"]*\"\\)\\)* *$"))
    ;; ^ "Regexp recognized by Dired to set `by date' mode."

    (define dired-sort-by-name-regexp
      (string-append "\\`\\(\\(\\`\\| +\\)\\(--[^ ]+\\|"
                     "-[^- t" dired-ls-sorting-switches "]+[^- tSXU]+\\|"
                     ;; "Allow quoted strings"
                     "\"[^\"]*\"\\)\\)* *$"))
    ;; ^ "Regexp recognized by Dired to set `by name' mode."

    (define-custom *dired-switches-in-mode-line* #f
      "How to indicate `dired-actual-switches' in mode-line.
Possible values:
 * nil:      Indicate name-or-date sort order, if possible.
             Else show full switches.
 * `as-is':  Show full switches.
 * Integer:  Show only the first N chars of full switches.
 * Function: Pass `dired-actual-switches' as arg and show result."
      :type '(choice (const :tag "Indicate by name or date, else full" nil) (const :tag "Show full switches" as-is) (integer :tag "Show first N chars of switches" :value 10) (function :tag "Format with function" :value identity)) :group 'dired :version "28.1")
    ;; ^ GNU Emacs's `dired-switches-in-mode-line' (dired.el:5145), whose
    ;; default is nil: "Indicate name-or-date sort order, if possible.
    ;; Else show full switches." The `as-is', integer and function arms of
    ;; the C are read below; the value a user may set is theirs to set.

    (define (dired-sort-set-mode-line)
      ;; GNU Emacs's `dired-sort-set-mode-line' (dired.el:5161): "Set
      ;; mode-line according to option `dired-switches-in-mode-line'."
      ;;
      ;; `force-mode-line-update', which the C ends with, is not here and
      ;; is not needed: it marks the mode-line format for redisplay, and
      ;; this tree's renderer draws the mode line from `mode-name' every
      ;; time it draws the frame.
      ;;--------------------------------------------------------------
      (when (eq? (major-mode) 'dired-mode)
        (let ((switches (dired-actual-switches)))
          (set!mode-name
           (if (*dired-switches-in-mode-line*)
               (let ((value (*dired-switches-in-mode-line*)))
                 (cond ((integer? value)
                        (let* ((l1 (string-length switches))
                               (xs (substring switches
                                              0 (min l1 value)))
                               (l2 (string-length xs)))
                          (if (= l2 0)
                              xs
                              (string-append " " xs
                                             (if (< l2 l1) "…" "")))))
                       ((procedure? value)
                        (string-append " "
                                       (value switches)))
                       (else (string-append " " switches))))
               (cond ((string-match-p dired-sort-by-name-regexp switches)
                      "Dired by name")
                     ((string-match-p dired-sort-by-date-regexp switches)
                      "Dired by date")
                     (else (string-append "Dired " switches))))))))

    (define (dired-file-name-at-point)
      ;; GNU Emacs's `dired-file-name-at-point' (dired.el:1195): "Try to
      ;; get a file name at point in the current Dired buffer. ...
      ;; Note that it returns an abbreviated name that can't be used as
      ;; an argument to `dired-goto-file'."
      ;;--------------------------------------------------------------
      (let ((filename (dired-get-filename #f #t)))
        (when filename
          (if (file-directory-p filename)
              (file-name-as-directory (abbreviate-file-name filename))
              (abbreviate-file-name filename)))))

    (define-custom *dired-check-symlinks* #t
      "Whether symlinks are checked for validity.
Set it to nil for remote directories, which suffer from a slow connection."
      :type 'boolean :group 'dired :version "31.1")
    ;; ^ GNU Emacs's `dired-check-symlinks' (dired.el:769), whose default
    ;; is t: "Whether symlinks are checked for validity. Set it to nil for
    ;; remote directories, which suffer from a slow connection." The C
    ;; reads it through `connection-local-value'; with no TRAMP here a
    ;; connection-local value is the variable's, so the parameter is read
    ;; directly and that is named rather than faked.

    ;;----------------------------------------------------------------
    ;; The faces, and the font-lock keywords that name them
    ;;
    ;; GNU Emacs's `dired-mark''s own `defface's (dired.el:668-696) and
    ;; `dired-font-lock-keywords' (dired.el:776) - the *mark* keywords
    ;; only, for now.
    ;;
    ;; What is not ported of `dired-font-lock-keywords', named with what
    ;; each would need: the permission keywords (`dired-perm-write',
    ;; `dired-set-id', `dired-warning', and `dired-re-maybe-mark' +
    ;; `dired-re-inode-size'), the subdirectory keyword
    ;; (`dired-directory'), the two `completion-ignored-extensions'
    ;; keywords (which need `regexp-opt' and that variable, from
    ;; `files.el'), and the three symlink keywords (`dired-symlink',
    ;; `dired-broken-symlink', and the `file-truename',
    ;; `dired-file-name-at-point', `dired-check-symlinks' and
    ;; `connection-local-value' they call). Each is a keyword list plus
    ;; a face, and each wants its helper ported first - which is the
    ;; shape `dired-font-lock-keywords' is written in: the comment above
    ;; the marked-file keyword says why they are all MATCH-ANCHORED
    ;; ("the regexps don't identify the file name itself").
    ;;------------------------------------------------------------------

    ;; the `defvar's naming the faces, which the keyword list below
    ;; refers to. Emacs has these five; `dired-set-id',
    ;; `dired-broken-symlink', `dired-special' and `dired-ignored' have
    ;; none there, and the keywords name those by their bare symbol.
    (define dired-header-face 'dired-header)
    (define dired-warning-face 'dired-warning)
    (define dired-perm-write-face 'dired-perm-write)
    (define dired-directory-face 'dired-directory)
    (define dired-symlink-face 'dired-symlink)
    (define dired-ignored-face 'dired-ignored)

    (define dired-mark-face 'dired-mark)
    (define dired-marked-face 'dired-marked)
    (define dired-flagged-face 'dired-flagged)
    ;; ^ GNU Emacs's `dired-mark-face', `dired-marked-face' and
    ;; `dired-flagged-face' (dired.el:681, :688, :696), which are
    ;; `defvar's naming the faces - the names the keyword list below
    ;; refers to. Emacs also marks the `font-lock-*-face' variables
    ;; obsolete in favour of the bare symbol, so a keyword may name the
    ;; face either way; these are here because dired.el has them.

    (defface 'dired-mark '((#t :inherit font-lock-constant-face))
      "Face used for Dired marks.")

    (defface 'dired-marked '((#t :inherit warning))
      "Face used for marked files.")

    (defface 'dired-flagged '((#t :inherit error))
      "Face used for files flagged for deletion.")
    ;; ^ Emacs's three, specs and all (dired.el:676, :684, :692). Each
    ;; inherits a face that exists here: `warning' and `error' are
    ;; faces.sld's, and `font-lock-constant-face' is font-lock.sld's.

    (defface 'dired-header '((#t :inherit font-lock-type-face))
      "Face used for directory headers.")

    (defface 'dired-directory '((#t :inherit font-lock-function-name-face))
      "Face used for subdirectories.")

    (defface 'dired-symlink '((#t :inherit font-lock-keyword-face))
      "Face used for symbolic links.")

    (defface 'dired-broken-symlink
          '((((class color)) :foreground "yellow1" :background "red1" :weight bold)
            (#t :weight bold :slant italic :underline #t))
      "Face used for broken symbolic links.")

    (defface 'dired-special '((#t :inherit font-lock-variable-name-face))
      "Face used for sockets, pipes, block devices and char devices.")

    (defface 'dired-ignored '((#t :inherit shadow))
      "Face used for files suffixed with `completion-ignored-extensions'.")

    (defface 'dired-perm-write
          ;; "Inherit from font-lock-comment-delimiter-face since with
          ;; min-colors 8 font-lock-comment-face is not colored any
          ;; more" - the C's own comment.
          '((#t :inherit font-lock-comment-delimiter-face))
      "Face used to highlight permissions of group- and world-writable files.")

    (defface 'dired-set-id '((#t :inherit font-lock-warning-face))
      "Face used to highlight permissions of suid and guid files.")
    ;; ^ Emacs's (dired.el:668-760), specs and all. The two above have a
    ;; `((type w32 pc) :inherit default)' branch first, which is left
    ;; out: there is no w32 or PC display type in this tree's
    ;; `defface' conditions, and on one the face would be the default.

    (define (dired--ignored-regexp)
      ;; The C's `(regexp-opt completion-ignored-extensions)' with its shy
      ;; groups rewritten as plain ones.
      ;;
      ;; `regexp-opt' emits `\(?:' both for the group it is asked for and
      ;; for every group inside its alternation, and this tree's regexp
      ;; engine refuses that spelling outright - "Regexp escape this
      ;; engine does not implement", named in `search.sld'. The keyword
      ;; reads subexpression 0, the whole match, so a capturing group
      ;; answers the same; what shifts is the numbering of the groups
      ;; *inside* the alternation, which nothing here reads.
      ;;--------------------------------------------------------------
      (string-replace "\\(?:" "\\("
                      (regexp-opt (*completion-ignored-extensions*) #t)))

    (define dired-font-lock-keywords
      ;; GNU Emacs's `dired-font-lock-keywords' (dired.el:776), the mark
      ;; keywords. The regexps are built once, here, from the marker
      ;; characters as they stand - which is what the C's `list' does at
      ;; `defvar' time, so a user who moves `dired-marker-char' before
      ;; loading gets the regexp for their character, and one who moves
      ;; it after does not.
      ;;
      ;; The second and third are MATCH-ANCHORED: the anchor regexp
      ;; finds the marker character and `dired-move-to-filename' - the
      ;; pre-match form - moves point to the name and answers where it
      ;; landed, so the `.+''s face is the name and the rest of the line
      ;; after it.
      ;;--------------------------------------------------------------
      (list
       ;; "Dired marks."
       (list dired-re-mark (list 0 dired-mark-face))
       ;; "Marked files."
       (list (string-append "^[" (string (*dired-marker-char*)) "]")
             (list ".+" dired-move-to-filename #f
                   (list 0 dired-marked-face)))
       ;; "Flagged files."
       (list (string-append "^[" (string (*dired-del-marker*)) "]")
             (list ".+" dired-move-to-filename #f
                   (list 0 dired-flagged-face)))
       ;;
       ;; The permissions. Each of these colours ONE character - which
       ;; is why the permission field is only sometimes coloured, and
       ;; why an ordinary `rw-r--r--' never is: the group-writable `w'
       ;; (the sixth character), the world-writable `w' (the ninth), the
       ;; setuid `s' (the fourth) and the setgid `s'/`S' (the seventh).
       (list (string-append dired-re-maybe-mark dired-re-inode-size
                            "[-d]....\\(w\\)....")   ; group writable
             (list 1 dired-perm-write-face))
       (list (string-append dired-re-maybe-mark dired-re-inode-size
                            "[-d].......\\(w\\).")   ; world writable
             (list 1 dired-perm-write-face))
       (list (string-append dired-re-maybe-mark dired-re-inode-size
                            "[-d]..\\(s\\)......")   ; suid
             (list 1 'dired-set-id))
       (list (string-append dired-re-maybe-mark dired-re-inode-size
                            "[-d].....\\([sS]\\)...")  ; guid
             (list 1 'dired-set-id))
       ;;
       ;; "Subdirectories."
       (list dired-re-dir
             (list ".+" dired-move-to-filename #f
                   (list 0 dired-directory-face)))
       ;;
       ;;
       ;; "Files suffixed with `completion-ignored-extensions'."
       ;;
       ;; The C is an `(eval . ...)' element, building the regexp when the
       ;; keyword is first used; the list is built here at load time
       ;; instead, which is the same regexp. `regexp-opt' is
       ;; `regexp-opt.sld''s, and its output is identical to Emacs's for
       ;; every case tried, the docstring's own worked example among them.
       (list (string-append "\\(" (dired--ignored-regexp)
                            "\\|#\\|\\.#.+\\)$")
             (list ".+" dired-move-to-filename #f (list 0 dired-ignored-face)))
       ;;
       ;; "Files suffixed with `completion-ignored-extensions' plus a
       ;; character put in by -F."
       (list (string-append "\\(" (dired--ignored-regexp)
                            "\\|#\\|\\.#.+\\)[*=|]$")
             (list ".+"
                   (lambda ()
                     ;; "If the last character is not part of the
                     ;; filename, move back to the start of the filename
                     ;; so it can be fontified. Otherwise, leave point at
                     ;; the end of the line; that way, nothing is
                     ;; fontified."
                     (end-of-line)
                     (unless (get-text-property (- (point) 2) 'mouse-face
                                                (current-buffer))
                       (dired-move-to-filename)))
                   #f
                   (list 0 dired-ignored-face)))
       ;;
       ;; Everything below is Emacs's own list, in Emacs's order, which
       ;; matters: font-lock applies them in it.
       ;;
       ;; "Broken Symbolic link."
       (list dired-re-sym
             (list (lambda (end)
                     (when (*dired-check-symlinks*)
                       (let* ((file (dired-file-name-at-point))
                              (truename (guard (e (#t #f))
                                          (file-truename file))))
                         ;; "either not existent target or circular link"
                         (and (not (and truename (file-exists-p truename)))
                              (re-search-forward
                               "\\(.+\\) \\(->\\) ?\\(.+\\)"
                               end #t)))))
                   dired-move-to-filename
                   #f
                   (list 1 'dired-broken-symlink)
                   (list 2 dired-symlink-face)
                   (list 3 (list 'face 'dired-broken-symlink
                                 'dired-symlink-filename #t))))
       ;;
       ;; "Symbolic link to a directory."
       (list dired-re-sym
             (list (lambda (end)
                     (when (*dired-check-symlinks*)
                       (let ((file (dired-file-name-at-point)))
                         (let ((truename (and file
                                              (guard (e (#t #f))
                                                (file-truename file)))))
                           (and file truename
                                (file-directory-p truename)
                                (re-search-forward "\\(.+-> ?\\)\\(.+\\)"
                                                   end #t))))))
                   dired-move-to-filename
                   #f
                   (list 1 dired-symlink-face)
                   (list 2 (list 'face dired-directory-face
                                 'dired-symlink-filename #t))))
       ;;
       ;; "Symbolic link to a non-directory. Or no check at all."
       (list dired-re-sym
             (list (lambda (end)
                     (if (not (*dired-check-symlinks*))
                         (re-search-forward "\\(.+-> ?\\)\\(.+\\)"
                                            end #t)
                         (let ((file (dired-file-name-at-point)))
                           (when file
                             (let ((truename (guard (e (#t #f))
                                             (file-truename file))))
                               (and (or (not truename)
                                        (not (file-directory-p truename)))
                                    (re-search-forward
                                     "\\(.+-> ?\\)\\(.+\\)"
                                     end #t)))))))
                   dired-move-to-filename
                   #f
                   (list 1 dired-symlink-face)
                   (list 2 (list 'face 'default 'dired-symlink-filename #t))))
       ;;
       ;; "Sockets, pipes, block devices, char devices."
       (list dired-re-special
             (list ".+" dired-move-to-filename #f (list 0 'dired-special)))
       ;;
       ;; "Explicitly put the default face on file names ending in a
       ;; colon to avoid fontifying them as directory header."
       (list (string-append dired-re-maybe-mark dired-re-inode-size
                            dired-re-perms ".*:$")
             (list ".+" dired-move-to-filename #f (list 0 'default)))
       ;;
       ;; "Directory headers."
       (list dired-subdir-regexp (list 1 dired-header-face))))

    (define *dired-log-buffer* "*Dired log*")
    ;; ^ GNU Emacs's `dired-log-buffer' (dired.el:5043).
    (define-custom *dired-no-confirm* #f
      "Dired commands for which Dired should not popup list of affected files, or t.

If non-nil, Dired will not pop up the list of files to be affected by
some Dired commands, when asking for confirmation.  (Dired will still
ask for confirmation, just without showing the affected files.)

If the value is t, the list of affected files is never popped up.
The value can also be a list of command symbols: then the list of the
affected files will not be popped up only for the corresponding Dired
commands.  Recognized command symbols are `byte-compile', `chgrp',
`chmod', `chown', `compress', `copy', `delete', `hardlink', `load',
`move', `print', `shell', `symlink', `touch' and `uncompress'."
      :type '(choice (const :tag "Affected files never shown" t) (set (const byte-compile) (const chgrp) (const chmod) (const chown) (const compress) (const copy) (const delete) (const hardlink) (const load) (const move) (const print) (const shell) (const symlink) (const touch) (const uncompress))) :group 'dired)
    ;; ^ GNU Emacs's `dired-no-confirm' (dired.el:4485), whose default is
    ;; nil and which "can also be a list of command symbols" - `#f' or a
    ;; list here, since Elisp's nil is both.
    (define *dired-deletion-confirmer*
      (make-parameter (lambda (prompt) (yes-or-no-p prompt))))
    ;; ^ GNU Emacs's `dired-deletion-confirmer' (dired.el:4304), which is
    ;; "`yes-or-no-p'; or `y-or-n-p'?" as its comment says. Emacs holds
    ;; the *symbol* and calls it with the prompt; every variable of this
    ;; tree holds procedures rather than names, so the procedure is what
    ;; is held here. It is a one-argument closure rather than the
    ;; procedure itself only because the variable is a *parameter* whose
    ;; value the user may swap for `y-or-n-p' - the closure keeps the
    ;; swap's arity. (`yes-or-no-p' itself now takes one argument, as
    ;; Emacs's does; it used to take the frame as well, and the closure
    ;; was what covered that.)
    (define-custom *dired-recursive-deletes* 'top
      "Whether Dired deletes directories recursively.
If nil, Dired will not delete non-empty directories.
`always' means to delete non-empty directories recursively,
without asking.  This is dangerous!
`top' means to ask for each top-level directory specified by the
Dired deletion command, and delete its subdirectories without
asking.
Any other value means to ask for each directory."
      :type '(choice :tag "Delete non-empty directories" (const :tag "Yes" always) (const :tag "No--only delete empty directories" nil) (const :tag "Confirm for each directory" t) (const :tag "Confirm for each top directory only" top)) :group 'dired)
    ;; ^ GNU Emacs's `dired-recursive-deletes' (dired.el:4183), whose
    ;; default value is `top': "ask for each top directory only".
    (define-custom *dired-clean-up-buffers-too* #t
      "Non-nil means offer to kill buffers visiting files and dirs deleted in Dired."
      :type 'boolean :group 'dired)
    ;; ^ GNU Emacs's `dired-clean-up-buffers-too' (dired.el:4408).
    (define-custom *dired-clean-confirm-killing-deleted-buffers* #t
      "If nil, don't ask whether to kill buffers visiting deleted files."
      :type 'boolean :group 'dired :version "26.1")
    ;; ^ GNU Emacs's `dired-clean-confirm-killing-deleted-buffers'
    ;; (dired.el:4413).
    (define (%dired-over-marks-walk body arg distinguish-one-marked)
      ;; The walk itself, which `%dired-map-over-marks' is a `let' around.
      ;; Emacs expands `dired-map-over-marks' into the one expression
      ;; whose value is this; splitting it out is only so that the
      ;; closure over FOUND and RESULTS and the moving of point can each
      ;; be read.
      ;;--------------------------------------------------------------
      (let ((found #f)
            (results '()))
        (define (collect!)
          (set! results (cons (body) results)))
        (cond
         ((and arg (not (eq? arg 'marked)))
          (if (integer? arg)
              (begin
                (dired-repeat-over-lines arg collect!)
                (if (< arg 0) (reverse results) results))
              (list (body))))
         (else
          (let ((regexp (dired-marker-regexp)))
            (save-excursion
              (goto-char (point-min))
              (let ((next-position
                     (let ((found-at (re-search-forward regexp #f #t)))
                       (and found-at (point-marker)))))
                (set! found (and next-position #t))
                (let loop ()
                  (when next-position
                    (goto-char (marker-position next-position))
                    (collect!)
                    (goto-char (marker-position next-position))
                    (forward-line 1)
                    (set-marker next-position #f)
                    (set! next-position
                          (let ((found-at (re-search-forward regexp #f #t)))
                            (and found-at (point-marker))))
                    (loop)))))
            (if (and distinguish-one-marked (= 1 (length results)))
                (set! results (cons #t results)))
            (cond (found results)
                  ((eq? arg 'marked) '())
                  (else (list (body)))))))))

    (define (%dired-map-over-marks body arg show-progress
                                   distinguish-one-marked)
      ;; The expansion of GNU Emacs's `dired-map-over-marks'
      ;; (dired.el:969), with BODY as a thunk - the same rendering
      ;; `dired-repeat-over-lines' uses for the function it calls on each
      ;; line. "Eval BODY with point on each marked line. Return a list
      ;; of BODY's results."
      ;;
      ;; "No guarantee is made about the position on the marked line",
      ;; which is why the `prog1''s `dired-move-to-filename' runs on the
      ;; way out. `inhibit-auto-revert' and the `(sit-for 0)' that
      ;; SHOW-PROGRESS would ask for are not here: nothing in this tree
      ;; auto-reverts, and `sit-for' is not ported - every caller passes
      ;; nil for SHOW-PROGRESS, so nothing is lost by the second.
      ;;--------------------------------------------------------------
      (let ((result
             (parameterize ((*case-fold-search* #f)
                            (*inhibit-read-only* #t))
               (%dired-over-marks-walk body arg distinguish-one-marked))))
        ;; "save-excursion loses, again"
        (dired-move-to-filename)
        result))
    (define-syntax dired-map-over-marks
      ;; GNU Emacs's `dired-map-over-marks' as a macro, so that a caller
      ;; writes the body where Emacs writes it. ARG is "#f, an integer, or
      ;; the symbol `marked'"; SHOW-PROGRESS and DISTINGUISH-ONE-MARKED
      ;; are Emacs's optional third and fourth arguments.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((dired-map-over-marks body arg)
         (dired-map-over-marks body arg #f #f))
        ((dired-map-over-marks body arg show-progress)
         (dired-map-over-marks body arg show-progress #f))
        ((dired-map-over-marks body arg show-progress distinguish-one-marked)
         (%dired-map-over-marks (lambda () body) arg show-progress
                                distinguish-one-marked))))
    (define (dired-get-marked-files . rest)
      ;; GNU Emacs's `dired-get-marked-files' (dired.el:1051): "Return
      ;; the marked files' names as list of strings."
      ;;--------------------------------------------------------------
      (let* ((localp (if (pair? rest) (car rest) #f))
             (arg (if (and (pair? rest) (pair? (cdr rest))) (cadr rest) #f))
             (filter (if (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest)))
                         (caddr rest) #f))
             (distinguish-one-marked
              (if (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                       (pair? (cdddr rest)))
                  (cadddr rest) #f))
             (message-if-empty
              (if (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                       (pair? (cdddr rest)) (pair? (cddddr rest)))
                  (car (cddddr rest)) #f)))
        (let ((all-of-them
               (save-excursion
                 (delq #f (dired-map-over-marks
                           (dired-get-filename localp 'no-error-if-not-filep)
                           arg #f distinguish-one-marked)))))
          (if (equal? all-of-them '(#t)) (set! all-of-them '()))
          (let ((result
                 (if (not filter)
                     (if (and distinguish-one-marked (eq? (car all-of-them) #t))
                         all-of-them
                         (reverse all-of-them))
                     (let loop ((rest all-of-them) (acc '()))
                       (cond ((null? rest) (reverse acc))
                             ((filter (car rest)) (loop (cdr rest) (cons (car rest) acc)))
                             (else (loop (cdr rest) acc)))))))
            (when (and (null? result) message-if-empty)
              (error "%s" (if (string? message-if-empty)
                              message-if-empty
                              "No files specified")))
            result))))
    (define (dired-mark-prompt arg files)
      ;; GNU Emacs's `dired-mark-prompt' (dired.el:4458): "Return a string
      ;; suitable for use in a Dired prompt. ... The return value has a
      ;; form like \"foo.txt\", \"[next 3 files]\", or \"* [3 files]\"."
      ;;
      ;; Emacs's first line is `(if (eq (car files) t) (setq files (cdr
      ;; files)))' - a `t' standing in for one marked file - and `(car
      ;; nil)' is nil in Elisp, so an empty FILES falls through here.
      ;;--------------------------------------------------------------
      (let ((files (if (and (pair? files) (eq? (car files) #t))
                       (cdr files)
                       files)))
        (let ((count (length files)))
          (cond ((= count 1) (car files))
                ((integer? arg) (format "[next %d files]" arg))
                (else (format "%c [%d files]" (*dired-marker-char*) count))))))
    (define (dired-format-columns-of-files files)
      ;; GNU Emacs's `dired-format-columns-of-files' (dired.el:4535):
      ;; the marked names laid out in the columns `completion--insert-strings'
      ;; makes of them, in the current buffer.
      ;;--------------------------------------------------------------
      (let ((beg (point)))
        (completion--insert-strings (current-buffer) files)
        (put-text-property beg (point) 'mouse-face #f)))
    (define (dired-mark-pop-up buffer-or-name op-symbol files function . args)
      ;; GNU Emacs's `dired-mark-pop-up' (dired.el:4501): "Return
      ;; FUNCTION's result on ARGS after showing which files are marked."
      ;;
      ;; The window is not made when there is only one file, or when
      ;; `dired-no-confirm' says not to - which is when the confirmation
      ;; is simply asked. Otherwise the names go in a buffer shown below
      ;; the selected window, and FUNCTION runs with that window selected
      ;; and is taken down again afterwards. Two of the C's steps are
      ;; named rather than done: `display-buffer-mark-dedicated' (the
      ;; window dedicated softly to the display buffer, so that the
      ;; completions window cannot take it) is not modelled - window
      ;; dedication is not in this tree - and `tab-line-exclude' is a
      ;; tab-line variable there is no tab line to read.
      ;;--------------------------------------------------------------
      (if (or (eq? (*dired-no-confirm*) #t)
              (and (pair? (*dired-no-confirm*))
                   (memq op-symbol (*dired-no-confirm*)))
              (= 1 (length files)))
          (apply function args)
          (let ((buffer (get-buffer-create (or buffer-or-name " *Marked Files*"))))
            (with-current-buffer-window
             buffer
             display-buffer-below-selected
             (lambda (window value)
               (with-selected-window
                window
                ;; the C's `unwind-protect' is `dynamic-wind' here, as it
                ;; is everywhere else in this tree - Scheme has no
                ;; `unwind-protect', and an unbound one is a runtime error
                ;; the compiler only warns about.
                (dynamic-wind
                    (lambda () #f)
                    (lambda () (apply function args))
                    (lambda ()
                      (if (window-live-p window)
                          (quit-restore-window window 'kill)
                          #f)))))
             ;; "Handle (t FILE) just like (FILE), here."
             (dired-format-columns-of-files
              (if (and (pair? files) (eq? (car files) #t))
                  (cdr files)
                  files))
             (remove-text-properties (point-min) (point-max)
                                     '(mouse-face nil help-echo nil))
             #f))))
    (define (dired-log log . args)
      ;; GNU Emacs's `dired-log' (dired.el:5062): "Log a message or the
      ;; contents of a buffer. ... Usually the LOG string ends with a \\n.
      ;; End each bunch of errors with (dired-log t)."
      ;;--------------------------------------------------------------
      (let ((obuf (current-buffer)))
        (with-current-buffer (get-buffer-create *dired-log-buffer*)
          (goto-char (point-max))
          (parameterize ((*inhibit-read-only* #t))
            (cond
             ((string? log)
              (insert (if (pair? args) (apply format log args) log)))
             ((bufferp log)
              (insert-buffer-substring log))
             ((eq? log #t)
              ;; "insert the current time and buffer at the start of the
              ;; page, and \\f (formfeed) at the end"
              (save-excursion
                (backward-page 1)
                (unless (bolp) (insert "\n"))
                (insert (current-time-string)
                        (format "\tBuffer `%s'\n" (buffer-name obuf))))
              (goto-char (point-max))
              (insert "\f\n"))
             (else #f))))))
    (define (dired-log-summary string failures)
      ;; GNU Emacs's `dired-log-summary' (dired.el:5088): "State a summary
      ;; of a command's failures, in echo area and log buffer."
      ;;--------------------------------------------------------------
      ;; The C's callers pass nil for "no list of failures"
      ;; (`dired-do-chxxx` does); Elisp's `(length nil)` is 0, Scheme's
      ;; `(length #f)` is an error, so the empty list is spelled out.
      (let ((failures (if failures failures '())))
        (if (= 1 (length failures))
          (message "%s"
                   (with-current-buffer *dired-log-buffer*
                     (goto-char (point-max))
                     (backward-page 1)
                     (when (eolp) (forward-line 1))
                     (buffer-substring (point) (point-max))))
          (message (if (pair? failures)
                       "%s--type ? for details (%s)"
                       "%s--type ? for details")
                   string failures))
      ;; "Log a summary describing a bunch of errors."
      (dired-log (string-append "\n" string "\n"))
      (dired-log #t)))
    (define-command (dired-why)
      ;; GNU Emacs's `dired-why' (dired.el:5045): "Pop up a buffer with
      ;; error log output from Dired."
      "Pop up the Dired log of a failed command's errors."
      (interactive)
      (let ((buffer (get-buffer *dired-log-buffer*)))
        (when buffer
          (display-buffer buffer))))
    (define (dired-delete-file file recursive trash)
      ;; GNU Emacs's `dired-delete-file' (dired.el:4206): "Delete FILE or
      ;; directory (possibly recursively if optional RECURSIVE is true.)
      ;; RECURSIVE determines what to do with a non-empty directory. The
      ;; effect of its possible values is: nil -- do not delete.
      ;; `always' -- delete recursively without asking. `top' -- ask for
      ;; each directory at top level. Anything else -- ask for each
      ;; sub-directory."
      ;;
      ;; The C's `unless'/`pcase' pair is the `if'/`cond' here: `always'
      ;; is the one answer that asks nothing, and the `cond''s last arm
      ;; is the `pcase''s catch-all, which quits on an answer it does not
      ;; know. The C sets the *global* `dired-recursive-deletes' as well
      ;; as its local RECURSIVE on an `all' answer; a parameter is set by
      ;; calling it, which is what that line does.
      ;;--------------------------------------------------------------
      (if (not (eq? #t (car (file-attributes file))))
          (delete-file file trash)
          (let* ((empty-dir-p
                  (null? (directory-files
                          file #t *directory-files-no-dot-files-regexp*))))
            (let ((recursive
                   (if (and recursive (not empty-dir-p))
                       (if (eq? recursive 'always)
                           recursive
                           (let ((answer
                                  (read-answer
                                   (format "Recursively %s %s? "
                                           (if (and trash
                                                    (*delete-by-moving-to-trash*))
                                               "trash"
                                               "delete")
                                           (dired-make-relative file))
                                   '(("yes" ?y "delete recursively the current directory")
                                     ("no" ?n "skip to next")
                                     ("all" ?! "delete all remaining directories with no more questions")
                                     ("quit" ?q "exit")))))
                             (cond ((equal? answer "all")
                                    (*dired-recursive-deletes* recursive)
                                    'always)
                                   ((equal? answer "yes")
                                    (if (eq? recursive 'top) 'always recursive))
                                   ((equal? answer "no") #f)
                                   (else (keyboard-quit)))))
                       ;; "Empty dir or recursive is nil."
                       #f)))
              (delete-directory file recursive trash)))))
    (define (dired-fun-in-all-buffers directory file fun . args)
      ;; GNU Emacs's `dired-fun-in-all-buffers' (dired.el:4358): "In all
      ;; buffers Dired'ing DIRECTORY, run FUN with ARGS. ... If the buffer
      ;; has a wildcard pattern, check that it matches FILE."
      ;;--------------------------------------------------------------
      (let ((success-list '()))
        (for-each
         (lambda (buf)
           (with-current-buffer buf
             (when (apply fun args)
               (set! success-list (cons (buffer-name buf) success-list)))))
         (dired-buffers-for-dir directory file))
        success-list))
    (define (dired-remove-entry file)
      ;; GNU Emacs's `dired-remove-entry' (dired.el:4376): "Remove entry
      ;; FILE in the current Dired buffer. Note this doesn't delete FILE
      ;; in the file system."
      ;;
      ;; The two ends carried a `(- ... 1)' each until 2026-10-06, from
      ;; the note in `editfns.sld' that `delete-region' took engine
      ;; positions. It does not - it is one-based like everything else at
      ;; this layer - and the shift was benign only because the range
      ;; ends on a newline either way, so the line went and a newline
      ;; went with it whichever end was off by one.
      ;;--------------------------------------------------------------
      (save-excursion
        (when (dired-goto-file file)
          (parameterize ((*inhibit-read-only* #t))
            ;; Emacs's `(progn (beginning-of-line) (point))': the two
            ;; moves are the value, so this is a `begin'.
            (delete-region (begin (beginning-of-line) (point))
                           (line-beginning-position 2))))))
    (define (dired-clean-up-after-deletion fn)
      ;; GNU Emacs's `dired-clean-up-after-deletion' (dired.el:4417):
      ;; "Clean up after a deleted file or directory FN. Removes any
      ;; expanded subdirectory of deleted directory. If
      ;; `dired-clean-up-buffers-too' is non-nil, kill any buffers
      ;; visiting those files, prompting for confirmation."
      ;;
      ;; Both halves are named here rather than done, and both are
      ;; guarded in Emacs by something that is false in this tree: the
      ;; subdirectory half by `(cdr dired-subdir-alist)', which is empty
      ;; until subdirectory insertion exists here, and needs
      ;; `dired-goto-subdir' and `dired-kill-subdir' with it; the
      ;; buffer-killing half by `(featurep 'dired-x)', `dired-x' being a
      ;; feature with its own file in Emacs, and needing
      ;; `get-file-buffer'. So the answer Emacs gives in this
      ;; configuration - no subdirectories, no `dired-x' - is this.
      ;;--------------------------------------------------------------
      #f)
    (define (dired-delete-entry file)
      ;; GNU Emacs's `dired-delete-entry' (dired.el:4391): "Remove entry
      ;; FILE in the current Dired buffer. Like `dired-remove-entry'
      ;; followed by `dired-clean-up-after-deletion'."
      ;;--------------------------------------------------------------
      (dired-remove-entry file)
      (dired-clean-up-after-deletion file))
    (define (dired-internal-do-deletions l arg trash)
      ;; GNU Emacs's `dired-internal-do-deletions' (dired.el:4306).
      ;; L is an alist of files to delete with their buffer positions,
      ;; ARG is the prefix argument, and the file names are absolute.
      ;;--------------------------------------------------------------
      (let* ((files (map car l))
             (count (length l))
             (succ 0)
             ;; "Bind `dired-recursive-deletes' so that we can change it
             ;; locally according with the user answer within
             ;; `dired-delete-file'."
             (recursive (*dired-recursive-deletes*))
             (trashing (and trash (*delete-by-moving-to-trash*))))
        ;; "canonicalize file list for pop up"
        (set! files (map dired-make-relative files))
        (if (dired-mark-pop-up
             " *Deletions*" 'delete files (*dired-deletion-confirmer*)
             (format "%s %s "
                     (if trashing "Trash" "Delete")
                     (dired-mark-prompt arg files)))
            (save-excursion
              (let ((failures '()))
                (let loop ((rest l))
                  (when (pair? rest)
                    (let ((entry (car rest)))
                      (goto-char (marker-position (cdr entry)))
                      (dired-move-to-filename)
                      (parameterize ((*inhibit-read-only* #t))
                        (guard (err
                                (#t
                                 ;; "catch errors from failed deletions";
                                 ;; the C's other arm is `quit', which
                                 ;; cancels the whole command - a quit
                                 ;; here would be caught by this same
                                 ;; arm, and is not told apart.
                                 (dired-log "%s: %s\n" (car entry) err)
                                 (set! failures
                                       (cons (car entry) failures))))
                          (let ((fn (car entry)))
                            (dired-delete-file fn recursive trash)
                            ;; "if we get here, removing worked"
                            (set! succ (+ succ 1))
                            (dired-fun-in-all-buffers
                             (file-name-directory-part fn)
                             (file-name-nondirectory-part fn)
                             dired-delete-entry fn)
                            ;; "For when FN's directory name is different
                            ;; from the current buffer's dired-directory."
                            (dired-delete-entry fn))))
                      (loop (cdr rest)))))
                (if (null? failures)
                    #f
                    (dired-log-summary
                     (format "%d of %d deletion failed" (length failures) count)
                     failures))))
            (message "(No deletions performed)")))
      (dired-move-to-filename))
    (define-command (dired-do-flagged-delete nomessage)
      ;; GNU Emacs's `dired-do-flagged-delete' (dired.el:4248): "In Dired,
      ;; delete the files flagged for deletion. If NOMESSAGE is non-nil,
      ;; we don't display any message if there are no flagged files.
      ;; `dired-recursive-deletes' controls whether deletion of non-empty
      ;; directories is allowed."
      ;;
      ;; "NOMESSAGE is always nil in the interactive case", which is what
      ;; the `(interactive nil dired-mode)' the C has comes to.
      ;;--------------------------------------------------------------
      "Delete the files flagged for deletion."
      (interactive (list #f))
      (let ((markers '()))
        ;; The C's `let*' binding of `dired-marker-char' is a
        ;; `parameterize' here, and `regexp' is computed *inside* it:
        ;; Elisp's variable is dynamic, so a `let' there is seen by
        ;; `dired-marker-regexp'; a Scheme `let' would only shadow the
        ;; name in this body and `dired-marker-regexp' would go on
        ;; reading `*' from the parameter - which is why `x' found
        ;; nothing to delete.
        (parameterize ((*dired-marker-char* (*dired-del-marker*))
                       (*case-fold-search* #f))
          (let ((regexp (dired-marker-regexp)))
            (if (save-excursion
                  (goto-char (point-min))
                  (and (re-search-forward regexp #f #t) #t))
                (begin
                  (dired-internal-do-deletions
                   (reverse
                    (dired-map-over-marks
                     (cons (dired-get-filename)
                           (let ((m (point-marker)))
                             (set! markers (cons m markers))
                             m))
                     #f))
                   #f #t)
                  (for-each (lambda (m) (set-marker m #f)) markers))
                (if (not nomessage)
                    (message "(No deletions requested)")
                    #f))))))


    (define (dired-uncache dir)
      "Remove directory DIR from any directory cache."
      ;; GNU Emacs's `dired-uncache` (`dired.el:2415`): only the
      ;; file-name-handler arm; locally there is no directory cache in
      ;; this tree to drop.
      ;;--------------------------------------------------------------
      (let ((handler (find-file-name-handler dir 'dired-uncache)))
        (if handler
            (handler 'dired-uncache dir)
            #f)))

    (define (dired-post-do-command)
      "Disable `dired-click-to-select-mode' if enabled..
This is called after Dired finishes an operation on marked files, and it
disables `dired-click-to-select-mode' that is automatically enabled
by the \"hold\" touch-screen gestures."
      ;; GNU Emacs's `dired-post-do-command' (dired.el:4273).
      ;; `dired-click-to-select-mode' is not ported (it is a touch-screen
      ;; feature), so there is nothing for the C's `when' to disable.
      #f)

    (define-command (dired-do-delete . rest)
      "Delete all marked (or next ARG) files.
`dired-recursive-deletes' controls whether deletion of
non-empty directories is allowed.

When called from Lisp, if ARG is the symbol `marked', delete
only the marked files, or none if no files are marked."
      (interactive (list (current-prefix-arg)))
      ;; GNU Emacs's `dired-do-delete' (dired.el:4281).
      ;;--------------------------------------------------------------
      (let ((arg (and (pair? rest) (car rest)))
            (markers '()))
        (dired-internal-do-deletions
         (reverse
          ;; "this may move point if ARG is an integer"
          (dired-map-over-marks
           (cons (dired-get-filename)
                 (let ((m (point-marker)))
                   (set! markers (cons m markers))
                   m))
           arg))
         arg #t)
        (for-each (lambda (m) (set-marker m #f)) markers))
      (dired-post-do-command))

    (define-command (dired-jump . args)
      "Jump to Dired buffer corresponding to current buffer.
If in a buffer visiting a file, Dired that file's directory and
move to that file's line in the directory listing.

If the current buffer isn't visiting a file, Dired `default-directory'.

If in Dired already, pop up a level and goto old directory's line.
In case the proper Dired file line cannot be found, refresh the Dired
buffer and try again.

When OTHER-WINDOW is non-nil, jump to Dired buffer in other window.

When FILE-NAME is non-nil, jump to its line in Dired.
Interactively with prefix argument, read FILE-NAME."
      ;; GNU Emacs's `dired-jump` (`dired.el:5457`, late in the file; it
      ;; is here beside `dired-do-delete` because the two commands that
      ;; follow the C's - the archive and tar arms - wait on
      ;; archive-mode/tar-mode). The `archive-subfile-mode` and
      ;; `tar-subfile-mode` arms are not carried: neither package is
      ;; ported. `dired-omit-mode` (dired-x.el) is not ported either, so
      ;; the C's last resort -"Toggle omitting, if it is on, and try
      ;; again"- is the `#f` it is when omitting is off (a named gap).
      ;;--------------------------------------------------------------
      (interactive (list #f (and (current-prefix-arg)
                                 (read-file-name "Jump to Dired file: "))))
      (let* ((other-window (and (pair? args) (car args)))
             (file-name (and (pair? args) (pair? (cdr args)) (cadr args)))
             ;; "Expand file-name before `dired-goto-file' call:
             ;; `dired-goto-file' requires its argument to be an absolute
             ;; file name; the result of `read-file-name' could be
             ;; an abbreviated file name (Bug#24409)."
             (file (or (and file-name (expand-file-name file-name))
                       (buffer-file-name)))
             (dir (if file (file-name-directory file) (default-directory))))
        (if (and (eq? (major-mode) 'dired-mode) (not file-name))
            (let ((dir (dired-current-directory)))
              (dired-up-directory other-window)
              (unless (dired-goto-file dir)
                ;; refresh and try again
                (let ((insert (*dired-insert-subdir-function*)))
                  (when insert (insert (file-name-directory dir))))
                (dired-goto-file dir)))
            (begin
              (if other-window
                  (dired-other-window dir)
                  (dired dir))
              (when file
                (or (dired-goto-file file)
                    ;; refresh and try again
                    (begin
                      (let ((insert (*dired-insert-subdir-function*)))
                        (when insert (insert (file-name-directory file))))
                      (dired-goto-file file))))))))

    (define-command (dired-jump-other-window . args)
      "Like \\[dired-jump] (`dired-jump') but in other window.
If this command needs to split the current window, it by default obeys
the user options `split-height-threshold' and `split-width-threshold',
when it decides whether to split the window horizontally or vertically."
      ;; GNU Emacs's `dired-jump-other-window` (`dired.el:5513`).
      ;;--------------------------------------------------------------
      (interactive (list (and (current-prefix-arg)
                              (read-file-name "Jump to Dired file: "))))
      (dired-jump #t (if (pair? args) (car args) #f)))

    ;; `x' is `dired-do-flagged-delete', at `(kbd "x")' in dired.el's own
    ;; map (dired.el:2481), and `(' is `dired-hide-details-mode'
    ;; (dired.el:2519). They are bound here rather than in
    ;; `make-dired-mode-map' for the reason the C-x d binding above is at
    ;; the end of the file: `define-key' holds the command's value, and
    ;; the commands are defined further down. Without it `x' was undefined
    ;; and self-inserted into the read-only listing, which is what the
    ;; "Buffer is read-only" report was; the hide-details mode is defined
    ;; after the map for its place in Emacs's file order, so its binding
    ;; had to move here for the same reason.
    (define-key dired-mode-map (kbd "x") dired-do-flagged-delete)
    (define-key dired-mode-map (kbd "(") dired-hide-details-mode)

    (define (dired-clean-up-after-deletion fn)
      "Clean up after a deleted file or directory FN.
Removes any expanded subdirectory of deleted directory.
If `dired-clean-up-buffers-too' is non-nil,
kill any buffers visiting those files, prompting for
confirmation.  To disable the confirmation, see
`dired-clean-confirm-killing-deleted-buffers'."
      (save-excursion
        (when (and (pair? (cdr (dired-subdir-alist)))
                   (let ((goto (*dired-goto-subdir-function*)))
                     (and goto (goto fn))))
          (let ((kill (*dired-kill-subdir-function*)))
            (when kill (kill)))))
      ;; The `dired-x' arm is not carried: it is gated on
      ;; `(featurep 'dired-x)' in Emacs, and that package is not here -
      ;; the same condition answering the same way.
      )

    ))
