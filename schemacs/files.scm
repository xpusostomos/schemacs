(define-library (schemacs files)
  ;; This library mirrors GNU Emacs's `files.el` - the file-visiting
  ;; layer: which file a buffer is visiting, how a file's line-break
  ;; convention is decoded on visit and encoded on save, whether a file
  ;; can be written, and the commands that visit and save.
  ;;
  ;; All of it is here now. The file I/O half came first, as a leaf: the
  ;; line-break protocol (Emacs's coding system, `coding.c'), the
  ;; write-protection test (`file-writable-p'), and `switch-to-buffer'.
  ;; The rest waited for `(schemacs minibuffer)', because every
  ;; command here prompts - `read-file-name' is what `find-file' and
  ;; `save-buffer' ask with, and the final-newline rule asks whether to add
  ;; one. `kill-buffer-command' is not really files.el's (it is the buffer
  ;; layer's), but it came here with the others because it asks too.
  ;;
  ;; See LAYOUT-PLAN.txt for the rule this library is a step of.

  (import
 (only (schemacs undo) text-editor-undo-disable! text-editor-undo-enable!)
    (scheme base)
    (only (scheme read) read)
    (only (guile) port-column umask lognot cdddr cadddr throw while)
    (scheme char)
    ;; Reading and writing the file itself, and the `display' that writes
    ;; the buffer back line by line. Neither is in `(scheme base)', and a
    ;; missing one reports as an unbound variable the first time a file is
    ;; visited or saved - which is how `call-with-input-file' was found.
    ;;
    ;; `delete-file' is EXCEPTED: `(scheme file)' exports a one-argument
    ;; one, Emacs's `delete-file' (defined below, files.el's) takes the
    ;; TRASH argument as well, and an imported binding of the same name
    ;; wins over the definition - so the two-argument call came apart
    ;; with "Wrong number of arguments to #<procedure delete-file (_)>"
    ;; the first time Dired deleted anything.
    (except (scheme file) delete-file)
    (only (rnrs io ports) get-bytevector-all put-bytevector)
    ;; The coding system layer, which is where reading and writing
    ;; a file stopped going through the default port encoding.
    (only (schemacs coding)
          coding-setup-port! coding-read-char coding-write-char
          detect-eol bytes-have-null? adjust-coding-eol-type
          detect-coding-bytes find-operation-coding-system
          coding-system-bom
          decode-eol encode-eol *last-coding-system-used*
          encode-coding-string
          *coding-system-for-read* *coding-system-for-write*
          decode-coding-bytes)
    (only (schemacs international mule) set-auto-coding)
    
    (only (schemacs frame)
          *current-frame* delete-frame
          frame-editor frame-list frame-live-p frame-quit-cont
          frame-selected-window window-minibuffer-p
          window-body-height selected-window
          ;; `next-read-file-uses-dialog-p` asks the selected frame's
          ;; display whether it is a window system, which is the C's
          ;; `window_system_available (SELECTED_FRAME ())`.
          frame-output selected-frame
          set!frame-message)
    ;; **`last-nonmenu-event` is `keyboard.c`'s and set by the read** -
    ;; it is how `next-read-file-uses-dialog-p` tells a menu's or the
    ;; tool bar's command from a typed key. `last-input-event` (the
    ;; raw event of the read) is this tree's `*last-read-event*`.
    (only (schemacs keyboard)
          *last-nonmenu-event* *last-read-event*
          abort-recursive-edit exit-recursive-edit recursion-depth)
    ;; `use-dialog-box` and `use-file-dialog` are `fns.c`'s switches;
    ;; `use-dialog-box-override` is `subr.el`'s. `mapconcat` and
    ;; `identity` are `fns.c`'s too, and `save-some-buffers` reads both.
    (only (schemacs data) string-to-number listp stringp)
    (only (schemacs fns) *use-dialog-box* use-file-dialog line-number-at-pos nthcdr nth
          mapconcat identity mapcar nconc concat delete sort nreverse
          secure-hash-algorithms)
    ;; `funcall` is `eval.c`'s; `save-some-buffers` calls it over
    ;; `save-some-buffers-functions`. `run-hook-wrapped` runs
    ;; `hack-dir-local-get-variables-functions` (`files.el:5116`).
    (only (schemacs eval) funcall run-hook-wrapped)
    ;; `dir-locals-collect-variables` asks whether the buffer's major
    ;; mode derives from a dir-locals key (`derived-mode-p`).
    (only (schemacs core derived) derived-mode-p derived-mode-all-parents)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs core syntax-macros) dolist)
    ;; The dir-locals list machinery: `seq-filter`/`seq-take` pick the
    ;; readable files, `seq-some` answers `dir-locals-file-p`, and
    ;; `seq-difference` is `hack-dir-local-variables`' seen-list.
    (only (schemacs core seq)
          seq-filter seq-take seq-some seq-difference)
    ;; A dir-locals cache entry is valid while the file's modification
    ;; time still matches (`files.el:4962`).
    (only (schemacs timefns) time-less-p time-equal-p format-time-string)
    ;; `hack-dir-local-variables` warns that `coding` cannot be a
    ;; dir-local (`files.el:5186`).
    (only (schemacs core warnings) display-warning)
    ;; The display hole the graphical chooser is reached through; its
    ;; Gtk method is `(schemacs ui gtk pgtk)`'s.
    (only (schemacs dispnew) x-file-dialog window-system-display?
          noninteractive)
    ;; `file-remote-p` is `files.el`'s and lives in `(schemacs editor
    ;; xdisp)` for the mode line's `%@`; a graphical chooser cannot read
    ;; a remote name, which is why `read-file-name` falls back to the
    ;; minibuffer for one.
    (only (schemacs xdisp) file-remote-p force-mode-line-update)
    ;; The commands here install their own keys, as files.el does.
    ;; `define-custom` for the exit and save options below -
    ;; `kill-emacs-query-functions', `confirm-kill-emacs' and the rest
    ;; are `defcustom`s in files.el, and `custom.scm' imports nothing
    ;; that could come back here.
    (only (schemacs custom) define-custom)
    (only (schemacs command)
          current-prefix-arg uarg->integer define-command called-interactively?
          quit-condition?
          ;; `dir-locals-collect-variables` re-raises a quit its guard
          ;; would otherwise demote.
          ;; `save-some-buffers-action-alist`'s `C-f` answer sets
          ;; `quit-flag`, as the C's lambda does.
          *quit-flag*
          *interactive-read-file-name-function*
          *interactive-read-directory-name-function*
          ;; a mode named in an alist is a *symbol*, and the command table
          ;; is where a name resolves to the procedure Emacs's function
          ;; cell would hold
          command-record-named command-value-of)
    ;; `switch-to-buffer' is `window.el''s, and not this file's: it shows a
    ;; buffer in the selected window, which is a window operation.
    ;; `find-file-other-window' shows one in the OTHER window.
    (only (schemacs window)
          pop-to-buffer pop-to-buffer-same-window display-buffer
          save-window-excursion quit-window
          ;; `set-buffer-major-mode`'s one caller in this tree, installed
          ;; at the bottom of this file.
          *set-buffer-major-mode-function*
          one-window-p delete-other-windows
          switch-to-buffer switch-to-buffer-other-window
          switch-to-buffer-other-frame)
    ;; The file-name table is a *function* table, so it answers
    ;; `try-completion' and `all-completions' itself - `minibuf.c''s.
    (only (schemacs minibuf) all-completions try-completion test-completion)
    ;; `insert-file', `revert-buffer' and the rest edit the buffer: the
    ;; position primitives are editfns.c's, and the read-only check is
    ;; `buffer.c`'s - it lives in `buffer.scm', because `insdel.c`'s
    ;; `prepare_to_modify_buffer_1` is its main caller and `insdel.scm`
    ;; is below `editfns.scm`.
    (only (schemacs editfns)
          goto-char insert message point point-min point-max save-excursion
          line-end-position buffer-substring
          ;; `hack-local-variables` reads and writes the block and the
          ;; -*- line.
          buffer-substring-no-properties delete-region forward-line
          line-beginning-position insert-buffer-substring eobp bolp eolp
          user-uid group-gid
          ;; `hack-dir-local-variables` and `dir-locals-read-from-dir`
          ;; demote their errors to messages (`subr.el`'s macro, placed
          ;; in `editfns.scm` - see its note).
          with-demoted-errors)
    (only (schemacs buffer) barf-if-buffer-read-only
          ;; `FETCH_CHAR` (`buffer.h`) - the raw read of a named
          ;; buffer. It has no Lisp name, and it was the engine's
          ;; until 2026-10-13.
          buffer-name bury-buffer generate-new-buffer %kill-buffer mode-name
          make-indirect-buffer
          fetch-char with-current-buffer
 set-point set!text-editor-file-name text-editor-buffer-name text-editor-file-name buffer-pt buffer-beg buffer-z buffer-modified-p buffer-read-only? set-buffer-modified-p set!buffer-read-only)
    ;; `use-hard-newlines`' prompt: paragraphs defines the seam and this
    ;; library installs it (this library is above the text modes).
    (only (schemacs textmodes paragraphs) *y-or-n-p-function*)
    (only (schemacs simple) *buffer-quit-function* *last-command*
          deactivate-mark push-mark read-only-mode region-active-p)
    ;; `string-prefix-p' is `subr.el''s and now lives in
    ;; `(schemacs subr)', which is below this library.
    (only (schemacs callproc)
          *temporary-file-directory-function*)
    (only (schemacs subr)
          kbd user-error signal assq-delete-all assoc-delete-all add-to-list delq
          ;; `make-backup-file-name-1`'s absolute-backup-directory arm is
          ;; `subst-char-in-string` and `string-replace` (`subr.el`).
          subst-char-in-string string-replace replace-regexp-in-string
          run-hook-with-args-until-success run-hook-with-args-until-failure
          run-hooks string-suffix-p assoc-default *delay-mode-hooks*
          *user-emacs-directory* ignore-errors apply-partially
          *change-major-mode-after-body-hook* *after-change-major-mode-hook*
          ;; `with-temp-file` below is built on the temp-buffer macro.
          with-temp-buffer
          *use-dialog-box-override* booleanp
          ;; The dialog branch of `read-file-name` adds the chosen name
          ;; to `file-name-history` with it, as Emacs's
          ;; `(add-to-history 'file-name-history ...)` does.
          add-to-history
          string-prefix-p split-string ctl-x-4-map
          ;; The dir-locals machinery: `car-safe`/`cdr-safe` are the C's
          ;; car/cdr of nil, `error-message-string` renders a caught
          ;; condition for the message, and `ignore-errors` is the
          ;; reporter around loading a mode whose safety properties are
          ;; not there yet.
          car-safe cdr-safe error-message-string ignore-errors condition-case
          ;; The window-system event's own accessors, which
          ;; `handle-delete-frame` reads the frame out of
          ;; (`subr.el`'s, as Emacs's does).
          event-start posn-window)
    ;; The code-point door: a decoded file is a list or `u32vector` of
    ;; code points, which no Scheme string can hold, and
    ;; `insert-from-string` (`insdel.c:981`) is what takes one - the
    ;; same function `insert` reaches from the string side.
    (only (schemacs insdel) insert-from-string signal-after-change
          *inhibit-modification-hooks*)
    ;; `skip-chars-forward'/`-backward' are `syntax.c''s, and the -*- tag
    ;; scan walks with them.
    (only (schemacs syntax) skip-chars-forward skip-chars-backward)
    ;; `forward-char' is `cmds.c''s MOVE_POINT command, which `set-auto-mode-1'
    ;; steps back three characters with.
    (only (schemacs cmds) forward-char beginning-of-line end-of-line)
    ;; `downcase' is casefiddle.c''s string case function
    (only (schemacs casefiddle) downcase)
    (only (schemacs buffer)
          *case-fold-search*
          current-buffer default-directory erase-buffer
          ;; file-local variables are buffer slots; the *Local Variables*
          ;; prompt's buffer and its cursor are the buffer library's.
          buffer-local-value set-buffer-local-value! local-variable-p
          get-buffer-create set!buffer-cursor-type validate-region
          ;; the buffer's text, which the save path reads code points out
          ;; of - `buffer-text-to-code-points' below is the walk
          text-editor-text)
    ;; A buffer here can hold a *byte character*, which a Scheme string
    ;; cannot, so the save path takes the code points rather than a
    ;; string. That walk is the storage class's; it was
    ;; `text-editor-to-code-points' in the engine until 2026-10-13.
    (only (schemacs buffer-text) buffer-text-to-code-points)
    ;; The file primitives that were here and have moved to the library
    ;; that mirrors the C file they are really from, `fileio.c':
    ;; `expand-file-name' with the two name helpers and its path
    ;; segments, the two predicates, and `directory-name-p'. This
    ;; library is `files.el' and is built *on* them.
    (only (schemacs filelock)
          *create-lockfiles* create-lockfiles set!create-lockfiles
          lock-file unlock-file lock-buffer unlock-buffer file-locked-p
          buffer-file-truename
          *make-lock-file-name-function* *get-truename-buffer-function*
          *buffer-file-truename-function*
          *ask-user-about-lock-function*
          *ask-user-about-supersession-threat-function*
          *userlock--handle-unlock-error-function*)
    (only (schemacs fileio)
          *file-name-handler-alist*
          delete-directory-internal delete-file-internal
          directory-file-name directory-name-p expand-file-name
          file-directory-p file-exists-p file-name-absolute-p
          file-name-as-directory
          file-name-case-insensitive-p
          verify-visited-file-modtime set-visited-file-modtime
          file-name-directory-part file-name-nondirectory-part
          file-name-directory file-name-nondirectory
          make-directory-internal make-temp-file-internal make-temp-name
          copy-file make-symbolic-link
          file-modes set-file-modes set-file-times file-newer-than-file-p
          file-name-concat rename-file
          ;; `file-already-exists` is the condition `move-file-to-trash`
          ;; catches to uniquify a name, as the C's `condition-case` does.
          <file-already-exists> make-file-already-exists
          file-already-exists? file-already-exists-message
          file-already-exists-filename file-already-exists-error
          file-acl set-file-acl file-selinux-context
          set-file-selinux-context
          %stat-mtime
          file-accessible-directory-p set-default-file-modes
          ;; `dir-locals--all-files' keeps only readable regular files.
          file-readable-p file-regular-p
          file-executable-p file-symlink-p file-system-info file-writable-p
          find-file-name-handler
          ;; `read-file-name' runs the typed name through it before
          ;; expanding - see the note there.
          substitute-in-file-name
          ;; `cd' resolves its argument through this
          locate-file-internal
          ;; The visited file's modification time. A visit records it
          ;; (`insert-file-contents') and a save records it again
          ;; (`save-buffer'), and between those two moments it is what
          ;; says whether the file has moved under the buffer.
          set-visited-file-modtime)
    ;; `parse-colon-path' runs the whole search path through it before
    ;; splitting it - `files.el:946'
    (only (schemacs env) substitute-env-vars)
    ;; `directory-files' and `file-attributes' are `dired.c''s, and
    ;; `delete-directory''s recursive half reads both.
    (only (schemacs diredc) directory-files file-attributes
          file-attribute-modification-time file-name-all-completions)
    ;; the truename walk, the home directory, and the last-dot search
    ;; `file-name-sans-extension' does
    (only (guile) canonicalize-path getenv resolve-module string-rindex list-head
          catch EEXIST list->u32vector %load-path)
    ;; `file-name-sans-versions' matches a regexp, as the C's does
    ;; `regexp-quote' and the match-data accessors are what
    ;; `abbreviate-file-name`'s regexp and its `match-beginning 1' need.
    (only (schemacs search)
          match-beginning match-end match-string regexp-quote string-match
          string-match-p search-forward search-backward re-search-forward
          looking-at looking-back save-match-data
          ;; `file-chase-links` folds `//` in a link's target.
          replace-match)
    ;; `get' and `put' are `fns.c`'s - symbol properties, which is where
    ;; `abbreviate-file-name`'s cache records the home directory it was
    ;; built for. They live in `intervals.sld` for now (see the note
    ;; there); the property is on the *symbol*, which is what Emacs's
    ;; `(put 'abbreviated-home-dir 'home ...)' is too.
    (only (schemacs intervals) get put)
    ;; Buffers by name, and killing one: `buffer.c'. `BUFFER-FILE-NAME' and
    ;; the buffer-local store are what `save-buffer' writes and what the
    ;; visited file's line-break convention is kept in.
    ;; `buffer.c''s `kill-buffer' is imported apart, as `%kill-buffer',
    ;; because the command below keeps Emacs's name `kill-buffer' for the
    ;; interactive entry. (In Emacs the two are one function; here the
    ;; mechanism - which asks `kill-buffer-query-functions' and leaves the
    ;; buffer list - is in `(schemacs buffer)', and the command,
    ;; which needs the minibuffer's question, is here.)
    (only (schemacs buffer)
                  *current-buffer*
                  buffer-modified-p
                  buffer-name
                  bufferp
                  get-buffer
                  *kill-buffer-query-functions*
                  buffer-default-directory
                  buffer-file-name
                  buffer-list
                  buffer-name
                  rename-buffer
                  find-buffer-visiting
                  set-buffer-modified-p set!%buffer-modtime set!%buffer-modtime-size
                  buffer-local-value
                  current-buffer
                  kill-all-local-variables
                  major-mode
                  generate-new-buffer
                  generate-new-buffer-name
                  get-buffer-create
                  %kill-buffer
                  record-buffer!
                  set!buffer-default-directory
                  set!buffer-file-name
                  set-buffer-local-value!
                  with-current-buffer)
    (only (schemacs keymap)
          define-key
          *default-keymap*
          *special-event-map*)
    ;; Every command here prompts.
    ;; `save-buffers-kill-emacs` asks about the active processes
    ;; (`process.c`'s list and the exit flag).
    (only (schemacs process)
          process-list process-status process-query-on-exit-flag *exec-path*)
    (only (schemacs minibuffer)
          read-char-choice
          *insert-default-directory*
          read-buffer
          *minibuffer-completing-file-name*
          completing-read
          ;; The file-name completion table is `minibuffer.el`'s - it
          ;; used to be a local `file-name-completion-table` here, which
          ;; is not an Emacs name; this is the same table the Custom file
          ;; widget uses.
          completion-file-name-table completion-table-with-context
          format-prompt make<history>
          confirm-nonexistent-file-or-buffer
          file-name-history
          ;; The history record the dialog branch adds to with
          ;; `add-to-history`, where `completing-read` adds to it for
          ;; the minibuffer branch.
          history-entries set!history-entries
          list-ref-or
          read-char-from-minibuffer minibuffer-depth
          yes-or-no-p)
    ;; **`read-multiple-choice'** is `rmc.el''s, and it is what
    ;; `kill-buffer--possibly-save' asks with - Emacs 31's modified-
    ;; buffer question, in place of the `yes-or-no-p' this used. It is
    ;; `(schemacs rmc)', beside `(schemacs core map-ynp)' at the top of the
    ;; tree, both mirroring a file under `lisp/emacs-lisp/'.
    (only (schemacs core rmc) read-multiple-choice)
    ;; `locate-file-completion-table` builds its suffix regexp with
    ;; `regexp-opt`.
    (only (schemacs core regexp-opt) regexp-opt)
    ;; `use-short-answers' is `map-ynp.el''s, and it is one of the two
    ;; variables `kill-buffer--possibly-save' reads to decide whether the
    ;; answer to its question is a word or a key. `use-dialog-box-p' is
    ;; defined below, and answers false.
    (only (schemacs core map-ynp) *use-short-answers* map-y-or-n-p)
    ;; `occur-rename-buffer` calls `rename-uniquely` where Emacs does, but
    ;; `replace.scm` cannot import this library: it loads `(schemacs
    ;; map-ynp)`, `map-ynp` imports `*query-replace-map*` from `replace`,
    ;; and an import back would close the cycle. The call arrives through
    ;; this seam, which is installed where the command is defined below.
    (only (schemacs replace) *rename-uniquely-function*)
    ;; `create-file-buffer` reads uniquify's options and calls its advice
    ;; directly, as `files.el:2323` does.  uniquify.scm is above this
    ;; library in the import graph (it renames buffers) but does not
    ;; import files.scm, so there is no cycle.
    (only (schemacs uniquify)
          uniquify-trailing-separator-flag uniquify-separator
          uniquify-buffer-name-style uniquify--create-file-buffer-advice)
    ;; For deciding whether a file can be written, which is what makes a
    ;; visited file read-only (GNU Emacs's `file-writable-p', plus the
    ;; permission bits it also consults); and the directory reading and
    ;; name splitting `read-file-name' completes with.
    (only (guile)
          access? format stat stat:mode W_OK X_OK logand logior
          closedir opendir readdir stat:type
          string-index string-prefix? string-rindex
          catch
          ;; `write-region`'s MUSTBENEW `excl` arm opens with O_EXCL; the
          ;; flags are Guile's own constants and `fdopen` gives the port
          ;; the same binary write the ordinary arm uses.
          open-fdes fdopen O_WRONLY O_CREAT O_EXCL O_TRUNC strerror)
    ;; `file-size-human-readable''s arithmetic
    (only (guile) caddr exact->inexact floor)
    ;; `format' here is Guile's (destination first); the C's `format' is
    ;; editfns.c's, so it is imported under a prefix of its own.
    (prefix (only (schemacs editfns) format) ef:)
    ;; The two files.el functions `ls-lisp' needs, handed over below.
    (only (schemacs ls-lisp)
          install-ls-lisp-files! ls-lisp--insert-directory
          *ls-lisp-support-shell-wildcards*))

  (export
   get-file-buffer
   *byte-count-to-string-function*
   file-size-human-readable
   file-size-human-readable-iec
   get-free-disk-space
   *delete-by-moving-to-trash*
   *remote-file-name-inhibit-delete-by-moving-to-trash*
   *remote-file-name-access-timeout*
   *directory-files-no-dot-files-regexp*
   *trash-directory* trash--hexify-table directory-empty-p
   move-file-to-trash
   delete-directory
   delete-file
   make-empty-file
   *require-final-newline*
   *mode-require-final-newline*
   require-final-newline
   buffer-ends-with-newline?
   default-directory
   default-buffer-file-coding-system
   buffer-file-coding-system
   set!buffer-file-coding-system
   buffer-file-read-only
   set!buffer-file-read-only
   coding-system-for-file
   write-file-code-points
   write-region
   files--message
   find-alternate-file
   clone-indirect-buffer
   clone-indirect-buffer-other-window
   find-file-other-window
   find-file-other-frame
   find-file-read-only
   find-file-read-args find-file-existing
   insert-file
   ;; `fileio.c''s primitive that `insert-file' and `revert-buffer' rest
   ;; on, and what the startup screen reads its text with - a file that is
   ;; *not* visited, so the buffer's file name stays nil.
   insert-file-contents insert-file-contents-literally
   not-modified
   pwd
   *save-silently*
   *revert-buffer-in-progress*
   revert-buffer
   revert-buffer--default
   buffer-stale--default-function *buffer-stale-function*
   buffer-stale-function set!buffer-stale-function
   buffer-auto-revert-by-notification
   set!buffer-auto-revert-by-notification
   abbreviate-file-name
   *directory-abbrev-alist*
   *abbreviated-home-dir*
   directory-abbrev-apply directory-abbrev-make-regexp
   directory-listing-before-filename-regexp
   file-name-base
   file-name-split file-name-parent-directory
   find-file-visit-truename find-file-wildcards
   file-name-extension
   file-name-sans-extension
   file-name-sans-versions
   file-ownership-preserved-p
   ;; the backup machinery, symbolic modes and directory copying
   version-control dired-kept-versions kept-old-versions kept-new-versions
   make-backup-files backup-inhibited *find-file-not-found-functions*
   backup-directory-alist copy-directory-create-symlink
   make-backup-file-name-function make-backup-file-name
   make-backup-file-name--default-function make-backup-file-name-1
   *backup-extract-version-start* backup-extract-version
   find-backup-file-name file-newest-backup file-backup-file-names
   file-equal-p file-in-directory-p copy-directory
  *large-file-warning-threshold* abort-if-file-too-large
  *file-precious-flag*
   directory-files-no-dot-files-regexp
   file-modes-char-to-who file-modes-char-to-right
   file-modes-rights-to-number default-file-modes
   file-modes-symbolic-to-number
   user-emacs-directory-warning with-file-modes
   convert-standard-filename locate-user-emacs-file
   backup-file-name-p auto-save-file-name-p
   *auto-save-default* *auto-save-file-name-transforms*
   make-auto-save-file-name files--transform-file-name
   *lock-file-name-transforms* *remote-file-name-inhibit-locks*
   lock-file-mode make-lock-file-name get-truename-buffer
   buffer-file-truename file-extended-attributes set-file-extended-attributes
   file-size-human-readable
   insert-directory
   files--use-insert-directory-program-p
   *insert-directory-program*
   *ls-lisp-use-insert-directory-program*
   insert-directory-wildcard-in-dir-p
   file-attribute-file-identifier
   wildcard-to-regexp file-local-name file-local-copy file-expand-wildcards
   file-name-quote file-name-quoted-p file-name-unquote
   minibuffer--double-dollars minibuffer-maybe-quote-filename
   file-name-version-regexp
   file-relative-name revert-without-query
   *remote-file-name-inhibit-cache*
   file-truename
   directory-path?
   ensure-final-newline-on-save!
   ensure-final-newline-on-visit
   ;; Choosing the major mode (files.el:3040-3910)
   set-auto-mode set-auto-mode-0 set-auto-mode-1
   ;; File-local variables (files.el:3870-4500)
   hack-local-variables hack-local-variables--find-variables
   hack-local-variables-prop-line hack-local-variables-apply
   hack-local-variables-filter hack-one-local-variable
   hack-local-variables-confirm
   file-local-variables-alist set!file-local-variables-alist
   dir-local-variables-alist set!dir-local-variables-alist
   *before-hack-local-variables-hook* *hack-local-variables-hook*
   *enable-local-eval* *safe-local-variable-values*
   *ignored-local-variable-values* *safe-local-eval-forms*
   *safe-local-variable-directories* *ignored-local-variables*
   safe-local-variable-p risky-local-variable-p
   hack-local-variable-regexp
   ;; Directory-local variables (files.el:4700-5215)
   dir-locals-class-alist dir-locals-directory-cache
   dir-locals-set-class-variables dir-locals-set-directory-class
   dir-locals-get-class-variables dir-locals-collect-variables
   dir-locals-collect-mode-variables dir-locals--load-mode-if-needed
   dir-locals-file dir-locals--file-names dir-locals-file-p
   dir-locals--all-files dir-locals--base-file dir-locals-find-file
   dir-locals--get-sort-score dir-locals--sort-variables
   dir-locals-read-from-dir hack-dir-local-variables
   hack-dir-local-variables-non-file-buffer
   hack-dir-local--get-variables hack-dir-local-get-variables-functions
   *enable-dir-local-variables* *enable-remote-dir-locals*
   *safe-local-variable-directories*
   ;; **This tree's seam**: Emacs's files-x.el `setq`s
   ;; `dir-locals-directory-cache` directly; a variable defined in this
   ;; library cannot be `set!` from another one, so the caller asks this
   ;; helper instead (see its definition).
   dir-locals--forget-directory-cache
   ;; `file-chase-links` and its splicing helper, which the cache check
   ;; reads a `.dir-locals.scm`'s mtime through.
   file-chase-links files--splice-dirname-file
   set-auto-mode--apply-alist set-auto-mode--from-matching-alist-entry
   normal-mode set-buffer-major-mode
   *auto-mode-alist* *magic-mode-alist* *magic-fallback-mode-alist*
   *interpreter-mode-alist* *auto-mode-case-fold*
   *auto-mode-interpreter-regexp* *file-auto-mode-skip*
   *magic-mode-regexp-match-limit*
   *enable-local-variables* *local-enable-local-variables*
   *inhibit-local-variables-regexps* *inhibit-local-variables-suffixes*
   *inhibit-local-variables-ignore-case* inhibit-local-variables-p
   *major-mode-remap-alist* *major-mode-remap-defaults* major-mode-remap
   %mode-function
   *initial-major-mode*
   make-temp-file make-nearby-temp-file temporary-file-directory
   locate-dominating-file locate-dominating-stop-dir-regexp
   *temporary-file-directory* *small-temporary-file-directory*
   *mounted-file-systems*
   expand-file-name
directory-name-p
   file-exists-p
   file-writable-p
   file-name-directory-part
   file-name-nondirectory-part
   file-write-protected?
   files--buffers-needing-to-be-saved
   find-file
   create-file-buffer
   *find-directory-functions*
   *find-file-run-dired*
   files--name-absolute-system-p
   find-file-noselect
   kill-buffer kill-current-buffer
   note-file-read-only!
   read-directory-name
   read-file-name
   ;; `fileio.c`'s DEFUN, placed here because the variable and the two
   ;; switches it reads are all *above* `(schemacs fileio)` -
   ;; see the definition's note.
   next-read-file-uses-dialog-p
   ;; `cd' (files.el:920), with `cd-absolute', `cd-path', the
   ;; `parse-colon-path' that fills it, and the `locate-file' the
   ;; command resolves through
   cd  cd-absolute  cd-path  set!cd-path  parse-colon-path  locate-file
   locate-library locate-file-completion-table read-library-name
   get-load-suffixes find-library-suffixes
   *load-path* *load-suffixes* *load-file-rep-suffixes*
   *find-library-source-path* find-function--read-history-library
   *thing-at-point-function*
   ;; files.el's executable search, which reads `exec-path`
   executable-find exec-path *exec-suffixes*
   ;; files.el's directory creation and subr.el's temp-file macro
   make-directory with-temp-file
save-buffer
   *before-save-hook* *after-save-hook* *write-file-functions* null-device
   *find-file-hook* *after-set-visited-file-name-hook*
   *before-revert-hook* *after-revert-hook*
   *revert-buffer-restore-functions* revert-buffer-restore-read-only
   set-visited-file-name
   write-file clear-visited-file-modtime
   rename-uniquely
   save-buffers-kill-terminal
   save-buffers-kill-emacs
   keyboard-escape-quit
   handle-delete-frame
   save-some-buffers save-some-buffers-root file-name-history--add
   directory-files-recursively files--recursively
   *save-some-buffers-root-project-function* *file-name-at-point-functions*
   find-alternate-file-dont-kill-client
   *save-some-buffers-action-alist*
   save-some-buffers-functions
   *save-some-buffers-default-predicate*
   *save-some-buffers--switch-window-callback*
   *kill-emacs-hook*
   *kill-emacs-query-functions*
   *confirm-kill-emacs*
   *confirm-kill-processes*
   y-or-n-p
   )

  (begin

    (define default-buffer-file-coding-system 'utf-8-unix)
    ;; ^ GNU Emacs's `buffer-file-coding-system' in a buffer that visits no
    ;; file, measured on Emacs 31.1 rather than assumed: `(default-value
    ;; 'buffer-file-coding-system)' answers `utf-8-unix'. Emacs used to
    ;; answer `undecided' here and chooses UTF-8 outright now, and the
    ;; behaviour is the same either way for us - there is no statistical
    ;; detector, so `undecided' could only resolve to `utf-8'.

    (define (buffer-file-coding-system buffer)
      ;; The coding system BUFFER's file was read with, so that saving
      ;; writes the bytes back the way it found them: GNU Emacs's
      ;; `buffer-file-coding-system', the buffer-local variable its
      ;; `after-find-file' sets from what the file turned out to be.
      ;;
      ;; **It is a coding system, not a line-break convention.** Emacs's
      ;; value is `utf-8-unix' or `iso-latin-1-dos' - the *charset* and
      ;; the *end of line* in one name - and the eol half is only half of
      ;; it. This used to hold the eol-type alone (in the engine's
      ;; `line-break-*' vocabulary), which is why every file was read as
      ;; UTF-8 whatever it was.
      ;;
      ;; It is buffer-local, and not a slot on the frame, because one
      ;; frame shows buffers visiting files with different conventions and
      ;; each must save in its own.
      ;;--------------------------------------------------------------
      (buffer-local-value buffer 'buffer-file-coding-system
                          default-buffer-file-coding-system))

    (define (set!buffer-file-coding-system buffer coding)
      ;; Record the coding system BUFFER's file was read with: the
      ;; `make-local-variable' half of what Emacs's `after-find-file' does
      ;; with `buffer-file-coding-system'.
      ;;--------------------------------------------------------------
      (set-buffer-local-value! buffer 'buffer-file-coding-system coding))

    (define (buffer-file-read-only buffer)
      ;; Non-nil means BUFFER's visited file is read-only: GNU Emacs's
      ;; `buffer-file-read-only', which `set-visited-file-name' and
      ;; `set-visited-file-modtime' maintain from the file's permissions
      ;; (files.el:2378, :4869).  Eshell's redirection to a string target
      ;; asks it before it clears `buffer-read-only' to write.
      (buffer-local-value buffer 'buffer-file-read-only #f))

    (define (set!buffer-file-read-only buffer value)
      (set-buffer-local-value! buffer 'buffer-file-read-only value))

    (define (coding-system-for-file path bytes)
      ;; The coding system to read PATH's BYTES with: what they declare
      ;; (`set-auto-coding'), or the default - with the end of line
      ;; settled from the bytes themselves when the name does not settle
      ;; it.
      ;;
      ;; **The eol half is the piece that is easy to leave out.** Emacs
      ;; detects the convention only when the coding system has not named
      ;; one (the C's `(VECTORP (eol_type))' test, `coding.c:8933'), so a
      ;; file saying `-*- coding: utf-8 -*-' on a CRLF file is `utf-8-dos'
      ;; while the same file saying `utf-8-unix' keeps UNIX. Measured on
      ;; Emacs 31.1, both.
      ;;--------------------------------------------------------------
      (let* ((base (or (*coding-system-for-read*)
                       ;; `coding-system-for-read' is the outermost word
                       ;; on the subject - `insert-file-contents' checks it
                       ;; before the tag and before detection
                       ;; (`fileio.c:4317') - and it is what C-x RET c and
                       ;; C-x RET r set.
                       (set-auto-coding path bytes)
                       ;; Nothing declared, so the *statistical* detector
                       ;; is asked - GNU Emacs's `detect-coding-region',
                       ;; which `find-operation-coding-system' falls back
                       ;; to for a file. It answers #f for the C's
                       ;; `undecided', which is a file that is all 7-bit
                       ;; text and declares nothing: the default, as it
                       ;; was before there was a detector at all.
                       ;; **The by-name step comes next**, and it is
                       ;; Emacs's: `find-operation-coding-system' matches
                       ;; the file name against `file-coding-system-alist',
                       ;; whose catch-all entry is `("" undecided)'. That
                       ;; entry matches every name, which is what makes it
                       ;; mean "decide by detection" rather than "no
                       ;; coding system" - so an `undecided' answer falls
                       ;; through to the statistics below, exactly as it
                       ;; does in Emacs.
                       (let ((by-name (find-operation-coding-system
                                       'insert-file-contents path)))
                         (and by-name (car by-name)
                              (not (eq? (car by-name) 'undecided))
                              (car by-name)))
                       ;; and finally the statistics. Nothing declared and
                       ;; nothing detected means the file is all 7-bit
                       ;; text, whose answer is `undecided' - what Emacs
                       ;; answers for such a file and what its mode line
                       ;; shows as `-'.
                       (let ((detected (detect-coding-bytes bytes #t)))
                         (or (and detected (car detected)) 'undecided))))
             ;; The eol is detected only when the name has not settled it
             ;; (`adjust-coding-eol-type'), so a coding system the
             ;; *detector* chose arrives here already carrying one.
             (eol (if (bytes-have-null? bytes)
                      ;; "if the text contains NUL, it is binary" -
                      ;; `coding.c:8930' - so the line ends are not
                      ;; converted whatever they look like.
                      'unix
                      (detect-eol bytes))))
        (or (adjust-coding-eol-type base eol)
            base)))

    (define (%code-points->file-bytes points coding)
      ;; The encode half shared by `write-file-code-points' and
      ;; `write-region': the line ends first, then the codec, then the
      ;; bytes. The byte order mark comes from the coding system and is
      ;; written once, at the front (see `write-file-code-points').
      ;;--------------------------------------------------------------
      (call-with-port (open-output-bytevector)
        (lambda (port)
          (coding-setup-port! port coding)
          (let ((mark (coding-system-bom coding)))
            (when mark (put-bytevector port mark)))
          (for-each (lambda (c) (coding-write-char port c coding))
                    (encode-eol points coding))
          (get-output-bytevector port))))

    (define-command (write-region start end filename . rest)
      "Write current region into specified file.
When called from a program, requires three arguments:
START, END and FILENAME.  START and END are normally buffer positions
specifying the part of the buffer to write.
If START is nil, that means to use the entire buffer contents; END is
ignored.
If START is a string, then output that string to the file
instead of any buffer contents; END is ignored.

Optional fourth argument APPEND if non-nil means
  append to existing file contents (if any).
Optional fifth argument VISIT, if t or a string, means
  set the last-save-file-modtime of buffer to this file's modtime
  and mark buffer not modified.
If VISIT is t, the buffer is marked as visiting FILENAME.
If VISIT is a string, it is a second file name;
  the output goes to FILENAME, but the buffer is marked as visiting VISIT.
If VISIT is neither t nor nil nor a string, do not display the \"Wrote
file\" message.

This does code conversion according to the value of
`coding-system-for-write', `buffer-file-coding-system', or
`file-coding-system-alist', and sets the variable
`last-coding-system-used' to the coding system actually used.

**Not carried**, each named rather than faked: the annotation hooks
(`write-region-annotate-functions` and its post hook), file locking
(LOCKNAME), the numeric form of APPEND (\"seek to that offset\"), and
MUSTBENEW's confirmation arm - a non-nil value other than the symbol
`excl` asks about overwriting in Emacs and is ignored here; `excl`
itself is carried, for `make-empty-file`. Backups are
`basic-save-buffer`'s here, and the `Updated`/`Added to` wordings of
the message need the numeric APPEND."
      ;; GNU Emacs's `write-region' (`fileio.c:5479'). The optional
      ;; arguments arrive as REST: APPEND, VISIT, LOCKNAME, MUSTBENEW.
      ;;--------------------------------------------------------------
      (interactive "r\nFWrite region to file: \ni\ni\ni\np")
      (let* ((append (and (pair? rest) (car rest)))
             (visit (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (buffer (current-buffer))
             (filename (or filename (buffer-file-name buffer)))
             (visiting (or (eq? visit #t) (string? visit)))
             (visit-file (if (string? visit)
                             (expand-file-name visit)
                             (and filename (expand-file-name filename))))
             (lockname (let ((l (and (pair? rest) (pair? (cdr rest))
                                     (pair? (cddr rest)) (caddr rest))))
                         (if (or (not l) (null? l)) visit-file l)))
             (mustbenew (and (pair? rest) (pair? (cdr rest))
                             (pair? (cddr rest)) (pair? (cdddr rest))
                             (cadddr rest))))
        (unless filename
          (error "Wrong type argument: stringp, nil"))
        (let ((handler (or (find-file-name-handler
                            (expand-file-name filename) 'write-region)
                           (and (string? visit)
                                (find-file-name-handler visit-file
                                                        'write-region)))))
          (if handler
              (let ((result
                     (handler 'write-region start end
                              (expand-file-name filename) append visit
                              lockname mustbenew)))
                (when visiting
                  (set!buffer-file-name buffer visit-file)
                  (set-buffer-modified-p #f))
                result)
              (let* ((start (cond ((string? start) start)
                            (start start)
                            (else (point-min))))
               (points
                (if (string? start)
                    (map char->integer (string->list start))
                    (let* ((end (or end (point-max)))
                           (points (buffer-text-to-code-points
                                    (text-editor-text buffer))))
                      ;; `validate_region`'s check, which is the C's
                      ;; `validate_region` called at the door.
                      (validate-region start end)
                      (list-head (list-tail points (- start 1))
                                 (- end start)))))
               ;; `choose_write_coding_system` (`fileio.c:7046`):
               ;; `coding-system-for-write`, then the file's own entry in
               ;; `file-coding-system-alist`, then the buffer's variable.
               (by-name (find-operation-coding-system 'write-region filename))
               (coding (or (*coding-system-for-write*)
                           (and by-name
                                (not (eq? (car by-name) 'undecided))
                                (car by-name))
                           (buffer-file-coding-system buffer))))
          (let ((bytes (%code-points->file-bytes points coding)))
            (let* ((path (expand-file-name filename))
                   ;; MUSTBENEW is the fifth optional argument - the
                   ;; C's `(START END FILENAME &optional APPEND VISIT
                   ;; LOCKNAME MUSTBENEW)`.
                   (mustbenew
                    (and (pair? rest) (pair? (cdr rest))
                         (pair? (cdr (cdr rest)))
                         (pair? (cdr (cdr (cdr rest))))
                         (car (cdr (cdr (cdr rest))))))
                   (old (if append
                            (guard (e (#t #vu8()))
                              (call-with-port (open-input-file path #:encoding #f)
                                get-bytevector-all))
                            #vu8()))
                   (write-bytes
                    (lambda (port)
                      (put-bytevector port old)
                      (put-bytevector port bytes))))
              ;; The C's `excl` MUSTBENEW opens with O_EXCL, "in case
              ;; someone else has created the file in the meantime"
              ;; (`make-empty-file` is its caller). A system error is a
              ;; Guile *throw*, not a condition `guard` sees - the
              ;; `%system-error-errno` rule in `fileio.scm`.
              (if (eq? mustbenew 'excl)
                  (let ((opened
                         (catch 'system-error
                           (lambda ()
                             (cons #t (open-fdes
                                       path
                                       (logior O_WRONLY O_CREAT O_EXCL O_TRUNC)
                                       #o666)))
                           (lambda args
                             (cons #f (car (list-ref args 4)))))))
                    (if (car opened)
                        (call-with-port (fdopen (cdr opened) "w") write-bytes)
                        ;; `report_file_errno` (`fileio.c:290`): EEXIST is
                        ;; the `file-already-exists` condition, with the
                        ;; errno's own text - "File exists". The other
                        ;; errnos stay the one `error` this tree signals;
                        ;; `move-file-to-trash` is the caller that has to
                        ;; tell the two apart.
                        (if (= (cdr opened) EEXIST)
                            (signal 'file-already-exists
                                    (list "File exists" path))
                            (error "Opening output file: ~a, ~a"
                                   (strerror (cdr opened)) path))))
                  (call-with-port (open-output-file path #:encoding #f)
                                  write-bytes))))
          (*last-coding-system-used* coding)
          ;; The C sets the buffer's filename in the visit block below
          ;; and records `modtime` from the stat it made *of the file it
          ;; wrote* (`fileio.c:5736', `:5844') - not of the buffer's
          ;; visited file, which is what `set-visited-file-modtime`
          ;; stats. Recording it here is what `save-buffer` relies on;
          ;; `ediff-make-temp-file`'s write to a temp file used to raise
          ;; "Setting file modtime" because the buffer's own file did
          ;; not exist.
          (when visiting
            ;; The C sets `SAVE_MODIFF', `save_length` and the buffer's
            ;; filename directly - it does not run `set-visited-file-name`
            ;; (no renaming, no query).
            (set!buffer-file-name buffer visit-file)
            (set-buffer-modified-p #f))
          ;; "to avoid a 'file has changed on disk' warning on next
          ;; attempt to save" - the C's comment.
          (let ((mtime (%stat-mtime (expand-file-name filename))))
            (set!%buffer-modtime buffer (car mtime))
            (set!%buffer-modtime-size buffer (cdr mtime)))
          ;; "if VISIT is neither t nor nil nor a string ... do not
          ;; display the message". `quietly' is `(not (null visit))`.
          (unless visit
            (files--message "Wrote %s" filename))
          #f)))))

    (define (write-file-code-points path points coding)
      ;; The encode half: the line ends first, then the codec, then the
      ;; bytes to the file. The mirror of `read-file-code-points'.
      ;;
      ;; **The byte order mark is written here, once, at the front**, and
      ;; its bytes come from the coding system - Emacs's `:bom', applied by
      ;; `encode_coding'. The mark is not in the buffer (the read consumed
      ;; it), so without this a file that arrived with one left without it,
      ;; and a file that arrived little-endian left big-endian - the two
      ;; data losses `tools/coding-diff.py' found on its first run, its
      ;; `utf8-bom' case being 9 bytes in and 6 out.
      ;;
      ;; `put-bytevector' writes the mark *raw* into a port whose encoding
      ;; is already set, while the `write-char's after it are encoded -
      ;; the same mixing `coding-write-char' relies on for its byte
      ;; characters, in a run rather than one byte at a time.
      ;;--------------------------------------------------------------
      (let ((bytes (%code-points->file-bytes points coding)))
        (call-with-port (open-output-file path #:encoding #f)
          (lambda (port) (put-bytevector port bytes)))))

    (define-syntax with-temp-file
      ;; GNU Emacs's `with-temp-file` (`subr.el`): "Create a new buffer,
      ;; evaluate BODY there, and write the buffer to FILE.  The value
      ;; returned is the value of the last form in BODY."
      ;;
      ;; The write is Emacs's own call - `(write-region nil nil FILE nil
      ;; 0)` - now that `write-region` is here. VISIT 0 is a non-nil
      ;; value that is neither `t` nor a string: quietly, not visiting.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ file body ...)
         (let ((temp-file file)
               (temp-buffer (generate-new-buffer " *temp-file*")))
           (dynamic-wind
             (lambda () #t)
             (lambda ()
               (let ((value (with-current-buffer temp-buffer body ...)))
                 (with-current-buffer temp-buffer
                   (write-region #f #f (expand-file-name temp-file) #f 0))
                 value))
             (lambda ()
               (and (buffer-name temp-buffer)
                    (%kill-buffer temp-buffer))))))))

    (define (files--ensure-directory dir)
      ;; GNU Emacs's `files--ensure-directory' (`files.el:6771`): "Make
      ;; directory DIR if it is not already a directory.  Return non-nil
      ;; if DIR is already a directory."
      ;;--------------------------------------------------------------
      (catch 'system-error
        (lambda ()
          (make-directory-internal dir)
          #f)
        (lambda (key . args)
          (if (file-directory-p dir)
              #t
              (apply throw key args)))))

    (define (make-directory dir . args)
      ;; GNU Emacs's `make-directory` (`files.el:6780`): "Create the
      ;; directory DIR and optionally any nonexistent parent dirs.
      ;; Return non-nil if PARENTS is non-nil and DIR already exists as a
      ;; directory, and nil if DIR did not already exist but was created.
      ;; Signal an error if unsuccessful."
      ;;--------------------------------------------------------------
      (let ((parents (and (pair? args) (car args))))
        (set! dir (expand-file-name dir))
        (let ((handler (find-file-name-handler dir 'make-directory)))
          (if handler
              (funcall handler 'make-directory dir parents)
              (if (not parents)
                  (make-directory-internal dir)
                  (let ((dir (directory-file-name (expand-file-name dir)))
                        (already-dir #f)
                        (create-list '())
                        (parent #f))
                    (while (begin
                             (set! parent (directory-file-name
                                           (file-name-directory dir)))
                             (guard (e (#t (not (string=? dir parent))))
                               (set! already-dir
                                     (files--ensure-directory dir))
                               #f))
                      (set! create-list (cons dir create-list))
                      (set! dir parent))
                    (dolist (d create-list)
                      (set! already-dir (files--ensure-directory d)))
                    already-dir))))))

    (define (file-write-protected? path)
      ;; Whether PATH cannot be written. This is GNU Emacs's `(not
      ;; (file-writable-p path))', plus its rule that a file whose
      ;; permission bits carry no write bit is read-only even for the
      ;; superuser, who is otherwise allowed to write anything.
      ;;
      ;; A file that is not there yet is writable when its *directory*
      ;; is: `file-writable-p''s docstring is "can be written or
      ;; created", and its C asks the directory when the file itself
      ;; answers ENOENT. Without that the file that `C-x C-f' had just
      ;; been asked to create was visited read-only - the exact opposite
      ;; of what a file being created is for.
      ;;--------------------------------------------------------------
      (cond
       ((not (file-exists-p path))
        (let ((dir (file-name-directory-part path)))
          (not (access? (if (string=? dir "") (default-directory) dir)
                        (logior W_OK X_OK)))))
       (else
        (or (not (access? path W_OK))
            (zero? (logand (stat:mode (stat path)) #o222))))))

    (define (find-buffer-visiting path)
      ;; The buffer visiting PATH, or false: GNU Emacs's
      ;; `find-buffer-visiting'. It is `files.el''s rather than
      ;; `buffer.c''s - the answer is a buffer whose `buffer-file-name'
      ;; is this, which is a fact about visiting rather than about
      ;; buffers - so it walks the buffer list looking at each one's
      ;; file. Emacs compares truenames as well, so that a file and a
      ;; symlink to it are one buffer; nothing here makes symlinks yet.
      ;;--------------------------------------------------------------
      (let loop ((rest (buffer-list)))
        (cond ((null? rest) #f)
              ((equal? (text-editor-file-name (car rest)) path) (car rest))
              (else (loop (cdr rest))))))

    (define (get-file-buffer filename)
      ;; GNU Emacs's `get-file-buffer` (`buffer.c`'s `Fget_file_buffer`):
      ;; "Return the buffer visiting file FILENAME (a string). The
      ;; buffer's `buffer-file-name` must match exactly the expansion of
      ;; FILENAME. If there is no such live buffer, return nil."
      ;;
      ;; **A placement departure**: the DEFUN is `buffer.c`'s, but it
      ;; opens with `Fexpand_file_name`, which is `fileio.scm`'s and
      ;; above `buffer.scm` - the seam that also put
      ;; `locate-file-internal` here. `comint-check-source` is the
      ;; caller that wants it (a source-file command asks whether the
      ;; file is being visited and modified before loading it).
      ;;--------------------------------------------------------------
      (let ((filename (expand-file-name filename)))
        (let loop ((rest (buffer-list)))
          (cond ((null? rest) #f)
                ((and (text-editor-file-name (car rest))
                      (string=? (text-editor-file-name (car rest)) filename))
                 (car rest))
                (else (loop (cdr rest)))))))

    ;; The two file-visiting commands
    ;;
    ;; `find-file-command' and `save-buffer-command' are files.el's and
    ;; go to `(schemacs files)' with the minibuffer: they are the
    ;; only commands that prompt, and they are the only reason this
    ;; library still reaches into the file-name and final-newline code.
    ;; Everything else that used to sit under the `Commands' banner - the
    ;; editing commands, the kill ring and word motion, undo, the prefix
    ;; argument - is in `(schemacs simple)' now, which is GNU
    ;; Emacs's simple.el, and is imported below.
    ;;------------------------------------------------------------------

    (define (find-file-read-args prompt mustmatch)
      ;; GNU Emacs's `find-file-read-args` (`files.el:2016`): the list
      ;; is the file name and the literal `t`, which `find-file` reads as
      ;; its WILDCARDS flag; `find-file-existing`'s `nbutlast` drops it,
      ;; since that command refuses wildcards.
      ;;--------------------------------------------------------------
      (list (read-file-name prompt #f (default-directory) mustmatch) #t))

    (define-command (find-file path . wildcards-arg)
      ;; GNU Emacs's `find-file' (files.el), the command C-x C-f runs:
      ;; prompt for a file name and visit it, switching to the buffer,
      ;; exactly as Emacs's `(switch-to-buffer (find-file-noselect
      ;; filename))' is. That is why the visitor below is
      ;; `find-file-noselect' and this command `find-file' - the one is
      ;; a plain function, the other a command, as in Emacs.
      "Prompt for a file name and load it into the buffer."
      (interactive (find-file-read-args "Find file: " #f))
      ;; The C is
      ;;
      ;;   (let ((value (find-file-noselect filename nil nil wildcards)))
      ;;     (if (listp value)
      ;;         (mapcar #'pop-to-buffer-same-window (nreverse value))
      ;;       (pop-to-buffer-same-window value)))
      ;;
      ;; so the answer is what `pop-to-buffer-same-window' answers, which
      ;; is the *buffer* - and it is `pop-to-buffer-same-window', not
      ;; `switch-to-buffer'. The list arm is the wildcard case: each
      ;; matched file is visited and shown.
      ;;
      ;; There is no error guard, and the C's `find-file' has none: a name
      ;; that cannot be visited signals, and the command loop puts the
      ;; error in the echo area. The guard this used to have turned every
      ;; such failure into `"; find-file: error loading <name>"' - which
      ;; said nothing about the cause. A directory was being read as a file
      ;; underneath it and the message hid exactly the thing worth seeing;
      ;; the directory branch in `find-file-noselect' is what fixed that.
      ;;
      ;; The read-only note is not here either: the C says it from
      ;; `after-find-file', which is `find-file-noselect''s, and it is
      ;; there now.
      (let ((value (find-file-noselect
                    path #f #f
                    (and (pair? wildcards-arg) (car wildcards-arg)))))
        (if (list? value)
            (map (lambda (buffer) (pop-to-buffer-same-window buffer))
                 (reverse value))
            (pop-to-buffer-same-window value))))

    ;;----------------------------------------------------------------
    ;; The two commands that still need the minibuffer
    ;;
    ;; `save-buffers-kill-terminal' is files.el's (it offers to save,
    ;; then asks whether to exit anyway) and `kill-buffer-command' is
    ;; the buffer layer's; both ask a question, so both wait for
    ;; `editor/minibuffer.sld'. Everything else that used to sit under
    ;; the `Windows' banner is in `(schemacs window)' now.
    ;;------------------------------------------------------------------

    (define-command (find-file-existing filename)
      ;; GNU Emacs's `find-file-existing` (`files.el:2130`): "Edit the
      ;; existing file FILENAME. Like \\[find-file], but allow only a
      ;; file that exists, and do not allow file names with wildcards."
      ;;
      ;; The `called-interactively-p` test is load-bearing: the prompt
      ;; already refuses a name that does not exist, so this error is
      ;; for a *programmatic* call - and Emacs's message is the one
      ;; `find-file-noselect` would then give for it.
      ;;--------------------------------------------------------------
      "Edit the existing file FILENAME.
Like \\[find-file], but allow only a file that exists, and do not allow
file names with wildcards."
      (interactive (list (car (find-file-read-args "Find existing file: " #t))))
      (if (and (not (called-interactively? find-file-existing))
               (not (file-exists-p filename)))
          (error "~a does not exist" filename)
          (find-file filename)))

    (define-command (handle-delete-frame event)
      ;; GNU Emacs's `handle-delete-frame' (`frame.el:265'): the window
      ;; manager has asked to close FRAME. "If there is another visible
      ;; frame, delete this one; otherwise `save-buffers-kill-emacs'" -
      ;; the second of those being the logic Chris presumed, and it is
      ;; `save-buffers-kill-emacs' rather than a bare exit, which is why
      ;; Emacs asks about unsaved buffers before it goes. It is in this
      ;; library rather than `frame.sld' because the command it hands off
      ;; to is `save-buffers-kill-terminal', which is here.
      ;;
      ;; **It deletes the frame.** It used to answer the list of other
      ;; frames and stop there - Emacs's `(delete-frame frame t)` was
      ;; missing - so a window manager's close request did nothing at all:
      ;; the frame stayed in `frame-list`, its window stayed on the screen
      ;; (the display's `delete_event` returns TRUE, so Gtk does not
      ;; destroy it either), and only the *last* frame ever appeared to
      ;; work, because that branch exits the editor.
      ;;
      ;; Emacs's takes the EVENT as its argument - `(interactive "e")' -
      ;; and reads the frame out of it, `(posn-window (event-start
      ;; event))'. The event is `(delete-frame (FRAME))' - the shape
      ;; `make_lispy_event` builds (`keyboard.c:6235`) and
      ;; `keyboard.sld`'s `dispatch-special-event` builds too - so
      ;; `event-start` is the one-element position `(FRAME)` and
      ;; `posn-window` of it is the frame.
      ;;
      ;; The scan for another frame is Emacs's `dolist` and `catch`,
      ;; reduced by what this tree has: every frame is visible (there is
      ;; no iconification - the departure `delete-frame` names), no frame
      ;; is a child, and a frame has no parameters, so
      ;; `frame-visible-p`, `frame-parent` and `frame-parameter` all drop
      ;; out and what is left is "is there a frame that is not this one".
      ;;--------------------------------------------------------------
      "Handle the window manager's request to close the frame."
      (interactive "e")
      (let ((frame (posn-window (event-start event))))
        (if (let any ((frames (frame-list)))
              (and (pair? frames)
                   (or (not (eq? (car frames) frame))
                       (any (cdr frames)))))
            (delete-frame frame #t)
            (save-buffers-kill-terminal))))

    ;;----------------------------------------------------------------
    ;; Leaving the editor - files.el's `save-buffers-kill-emacs'
    ;;----------------------------------------------------------------

    (define *kill-emacs-hook* (make-parameter '()))
    ;; ^ GNU Emacs's `kill-emacs-hook' (`emacs.c`, a DEFVAR - not a
    ;; defcustom, so a plain parameter): "Normal hook run before exiting
    ;; Emacs.  ... In Emacs, the hook is run by `kill-emacs'." This tree
    ;; has no `kill-emacs` - the exit is the front end's quit
    ;; continuation (`frame-quit-cont`) - so `save-buffers-kill-emacs`
    ;; runs the hook immediately before that continuation. The other
    ;; ways out (the command loop reading end-of-input, a fatal error)
    ;; do not reach it yet; named in DEPARTURES.md. transient.el
    ;; registers its history saver here, which is why it exists.

    (define-custom *kill-emacs-query-functions* '()
      "Functions to call with no arguments to query about killing Emacs.
If any of these functions returns nil, killing Emacs is canceled.
`save-buffers-kill-emacs' calls these functions, but `kill-emacs',
the low level primitive, does not.  See also `kill-emacs-hook'."
      :type 'hook
      :group 'convenience)

    (define-custom *confirm-kill-emacs* #f
      "How to ask for confirmation when leaving Emacs.
If nil, the default, don't ask at all.  If the value is non-nil, it should
be a predicate function; for example `yes-or-no-p'."
      :type '(choice (const :tag "Ask with yes-or-no-p" yes-or-no-p)
                     (const :tag "Ask with y-or-n-p" y-or-n-p)
                     (const :tag "Don't confirm" nil)
                     (function :tag "Predicate function"))
      :group 'convenience)

    (define-custom *confirm-kill-processes* #t
      "Non-nil if Emacs should confirm killing processes on exit.
If this variable is nil, the value of
`process-query-on-exit-flag' is ignored.  Otherwise, if there are
processes with a non-nil `process-query-on-exit-flag', Emacs will
prompt the user before killing them."
      :type 'boolean
      :group 'convenience)

    (define-command (save-buffers-kill-emacs . args)
      ;; GNU Emacs's `save-buffers-kill-emacs' (`files.el:8666'):
      ;; "Offer to save each buffer, then kill this Emacs process. With
      ;; prefix ARG, silently save all file-visiting buffers without
      ;; asking."
      ;;
      ;; **"Kill this Emacs process" is the front end's quit**, which is
      ;; the continuation `frame-quit-cont` holds - `kill-emacs` itself
      ;; is the C's and has no counterpart here (its `kill-emacs-hook`
      ;; is not carried either; named in DEPARTURES.md).
      ;;
      ;; Not carried from the C, named where it would be: the
      ;; dialog-box arm (`x-popup-dialog` for "Unsaved Buffers"), and the
      ;; `*Process List*` window Emacs shows before it asks about active
      ;; processes - `list-processes` and `process-menu-mode` are not
      ;; ported, so the question is asked without the list on screen.
      ;;--------------------------------------------------------------
      "Offer to save each buffer, then kill this Emacs process.
With prefix ARG, silently save all file-visiting buffers without asking."
      (interactive (list (current-prefix-arg) #f))
      (let ((arg (and (pair? args) (car args)))
            (restart (and (pair? args) (pair? (cdr args)) (cadr args))))
      ;; Don't use save-some-buffers-default-predicate, because we want
      ;; to ask about all the buffers before killing Emacs.
      (when (or (files--buffers-needing-to-be-saved #t)
                (let need-save ((funcs save-some-buffers-functions))
                  (cond ((null? funcs) #f)
                        (((car funcs) 'query) #t)
                        (else (need-save (cdr funcs))))))
        (save-some-buffers arg #t))
      (let ((confirm (*confirm-kill-emacs*)))
        (when (and (or (not (let scan ((buffers (buffer-list)))
                              (and (pair? buffers)
                                   (let ((buffer (car buffers)))
                                     (or (and (buffer-file-name buffer)
                                              (buffer-modified-p buffer))
                                         (scan (cdr buffers)))))))
                       (begin
                         (set! confirm #f)
                         (yes-or-no-p "Modified buffers exist; exit anyway? ")))
                   ;; "If there are active processes where
                   ;; `process-query-on-exit-flag' returns non-nil and
                   ;; `confirm-kill-processes' is non-nil, asks whether
                   ;; processes should be killed" (`files.el:8702`-`:8729').
                   (or (not (*confirm-kill-processes*))
                       (let ((processes (process-list))
                             (active #f))
                         (for-each
                          (lambda (process)
                            (if (and (memq (process-status process)
                                           '(run stop open listen))
                                     (process-query-on-exit-flag process))
                                (set! active #t)))
                          processes)
                         (or (not active)
                             (begin
                               (set! confirm #f)
                               (yes-or-no-p
                                "Active processes exist; kill them and exit anyway? ")))))
                   (run-hook-with-args-until-failure
                    (*kill-emacs-query-functions*))
                   (or (not confirm)
                       (confirm (format #f "Really ~a Emacs? "
                                        (if restart "restart" "exit")))))
          ;; `kill-emacs-hook', where `kill-emacs` would run it.
          (run-hooks (*kill-emacs-hook*))
          ((frame-quit-cont (*current-frame*)) 'quit)))))

    (define-command (save-buffers-kill-terminal . args)
      ;; GNU Emacs's `save-buffers-kill-terminal' (`files.el:8737'):
      ;; "Offer to save each buffer, then kill the current connection. If
      ;; the current frame has no client, kill Emacs itself using
      ;; `save-buffers-kill-emacs'."
      ;;
      ;; A frame here is never a client frame (`server.el` is not
      ;; ported), so the first branch cannot be taken.
      ;;--------------------------------------------------------------
      "Offer to save each buffer, then kill this Emacs process (C-x C-c).
With prefix ARG, silently save all file-visiting buffers, then kill."
      (interactive (list (current-prefix-arg)))
      (save-buffers-kill-emacs (and (pair? args) (car args)) #f))

    (define (use-dialog-box-p)
      ;; GNU Emacs's `use-dialog-box-p' (`subr.el:4121'): "Return non-nil
      ;; if the current command should prompt the user via a dialog box."
      ;;
      ;;   (or use-dialog-box-override
      ;;       (and last-input-event                 ; not during startup
      ;;            (or (consp last-nonmenu-event)   ; invoked by a mouse event
      ;;                (and (null last-nonmenu-event)
      ;;                     (consp last-input-event))
      ;;                (and (featurep 'android) ...
      ;;                from--tty-menu-p)            ; invoked via TTY menu
      ;;            use-dialog-box))
      ;;
      ;; This used to answer `#f` unconditionally, on the note that there
      ;; were no popup menus here - true when it was written and false
      ;; since the menu bar and the tool bar landed. Each piece is now
      ;; real: `last-input-event` is `*last-read-event*` (the display's
      ;; own value for the last read), `last-nonmenu-event` is a cons for
      ;; a mouse or menu event (see `record-nonmenu-event!`), and the
      ;; Android arm does not exist. `from--tty-menu-p` is not carried
      ;; (a terminal menu's command is indistinguishable here; a terminal
      ;; has no dialogs to show anyway).
      ;;--------------------------------------------------------------
      (or (*use-dialog-box-override*)
          (and (*last-read-event*)
               (or (pair? (*last-nonmenu-event*))
                   (and (not (*last-nonmenu-event*))
                        (pair? (*last-read-event*))))
               (*use-dialog-box*))))

    (define (kill-buffer--possibly-save buffer)
      ;; GNU Emacs's `kill-buffer--possibly-save' (`simple.el:11568'):
      ;; "Ask the user to confirm killing of a modified BUFFER. If the
      ;; user confirms, optionally save BUFFER that is about to be
      ;; killed."
      ;;
      ;; **The question is `read-multiple-choice', and the answer is a
      ;; word, not a key.** Emacs 31 asks it with the LONG-FORM argument
      ;; set - `(and (not use-short-answers) (not (use-dialog-box-p)))',
      ;; both nil for a keyboard command on a terminal - so it is a
      ;; `completing-read' over "yes", "no" and "save and then kill":
      ;;
      ;;   Buffer rmc-test.txt modified; kill anyway? (yes/no/save and then kill)
      ;;
      ;; and a single `n' followed by RET is enough, the completion
      ;; filling it out to "no" (measured against Emacs 31.1). **This
      ;; replaced a `yes-or-no-p', which wanted the whole word** - so
      ;; `n' was refused, the prompt asked again, and on a scripted
      ;; display whose events had run out the ask looped forever.
      ;;
      ;; `save-buffer' takes no argument and acts on the current buffer
      ;; (it is `files.el''s, and that is what its own docstring says),
      ;; so the save is inside a `with-current-buffer' - which is what
      ;; Emacs's is too.
      ;;--------------------------------------------------------------
      (let ((response
             (cadr
              (read-multiple-choice
               (string-append "Buffer " (buffer-name buffer)
                              " modified; kill anyway?")
               ;; Emacs's own choices and their descriptions. The
               ;; descriptions are the help text, and go unsaid here for
               ;; the reason `(schemacs rmc)''s header gives.
               (list (list #\y "yes" "kill buffer without saving")
                     (list #\n "no" "exit without doing anything")
                     (list #\s "save and then kill" "save the buffer and then kill it"))
               #f                                   ; HELP-STRING
               #f                                   ; SHOW-HELP
               (and (not (*use-short-answers*))
                    (not (use-dialog-box-p)))))))
        (cond
         ((equal? response "no") #f)
         (else
          (unless (equal? response "yes")
            (with-current-buffer buffer (save-buffer)))
          #t))))

    (define-command (kill-buffer . rest)
      ;; C-x k runs this. GNU Emacs's `kill-buffer'.
      ;;
      ;; **The order is `Fkill_buffer''s** (`buffer.c:1938-1959'), and
      ;; it is two questions, not one:
      ;;
      ;;   1. `kill-buffer-query-functions', which any of may refuse the
      ;;      kill outright;
      ;;   2. then, and **only when the call is interactive**, the
      ;;      modified-buffer question - `kill-buffer--possibly-save'.
      ;;
      ;; The C guards the second with `INTERACTIVE', and that is why it
      ;; is here in the command rather than in `%kill-buffer': the other
      ;; callers of `%kill-buffer' - `find-alternate-file''s " **lose**"
      ;; and `kill-some-buffers' - kill buffers the user has already
      ;; decided about, and must not be asked again.
      ;;
      ;; Only a buffer that **visits a file** is asked about: the C's
      ;; `modified' is `!NILP (b->filename) && MODIFF > SAVE_MODIFF', so
      ;; `*Messages*' and a scratch buffer are killed without a word
      ;; however modified they are. What was here instead asked about any
      ;; modified buffer.
      ;;
      ;; Emacs offers to kill a modified buffer rather than to save it;
      ;; saving is offered on exit and by C-x C-s, and by the `s' of the
      ;; `read-multiple-choice' question.
      ;; **The interactive spec is Emacs's own** - `"bKill buffer: "'
      ;; (`buffer.c:1890'), whose `b' is "name of existing buffer"
      ;; (`callint.c:468'): the default is the current buffer and an
      ;; answer matching nothing is refused. The argument was missing
      ;; here, so the command could only ever kill the buffer it was
      ;; called from, and a name typed at it was ignored.
      "Kill the buffer specified by BUFFER-OR-NAME (bound to C-x k),
      asking first if it has unsaved changes. The argument is the buffer
      itself or its name (a string); a nil or omitted one means the
      current buffer."
      (interactive (list (read-buffer "Kill buffer: " (current-buffer) #t)))
      ;; `(kill-buffer &optional buffer-or-name)` (`buffer.c:1870`): the
      ;; argument is optional, and `Custom-dirlocals-save` is an Emacs
      ;; caller that passes none.
      (let* ((buffer-or-name (if (pair? rest) (car rest) (current-buffer)))
             (buffer (if (bufferp buffer-or-name)
                        buffer-or-name
                        (get-buffer buffer-or-name))))
        ;; Emacs's `nsberror' (`buffer.c:2159'): `(kill-buffer "nothing")'
        ;; signals "No buffer named nothing" rather than answering nil.
        (unless (bufferp buffer)
          (error "No buffer named ~a" buffer-or-name))
        (if (let loop ((rest (*kill-buffer-query-functions*)))
              (cond ((null? rest) #f)
                    ((not ((car rest))) #t)
                    (else (loop (cdr rest)))))
            #f
            (if (and (text-editor-file-name buffer)
                     (buffer-modified-p buffer)
                     (not (kill-buffer--possibly-save buffer)))
                #f
                ;; the query functions have had their say; `%kill-buffer'
                ;; must not ask them a second time.
                ;; **The answer is `t' or nil, as Emacs's is** (measured:
                ;; `(kill-buffer "zz")' is `t'), and nothing is said in
                ;; the echo area - also measured, `(current-message)' is
                ;; nil after one. The `"Killed <name>"' message that stood
                ;; here was this tree's own invention. The window has
                ;; already been given another buffer by `%kill-buffer'
                ;; itself.
                (and (parameterize ((*kill-buffer-query-functions* '()))
                       (%kill-buffer buffer))
                     #t)))))
    ;;----------------------------------------------------------------
    ;; `kill-current-buffer' and `keyboard-escape-quit'
    ;;----------------------------------------------------------------
    ;; **A placement departure**: both are `simple.el`'s
    ;; (`:6958`, `:9814`), and both need commands that sit above
    ;; `(schemacs simple)` - `kill-buffer` is this library's, and the
    ;; window and recursive-edit commands are window.scm's and
    ;; keyboard.scm's. Emacs's own file order cannot be kept across that
    ;; boundary, so they live here beside `kill-buffer`, which is what the
    ;; first one is about.

    (define-command (kill-current-buffer)
      "Kill the current buffer.
When called in the minibuffer, get out of the minibuffer
using `abort-recursive-edit'.

This is like `kill-this-buffer', but it doesn't have to be invoked
via the menu bar, and pays no attention to the menu-bar's frame."
      (interactive)
      (let ((frame (selected-frame)))
        (if (and (frame-live-p frame)
                 (not (window-minibuffer-p (frame-selected-window frame))))
            (kill-buffer (current-buffer))
            (abort-recursive-edit))))

    (define-command (keyboard-escape-quit)
      "Exit the current \"mode\" (in a generalized sense of the word).
This command can exit an interactive command such as `query-replace',
can clear out a prefix argument or a region,
can get out of the minibuffer or other recursive edit,
cancel the use of the current buffer (for special-purpose buffers),
or go back to just one window (by deleting all but the selected window)."
      (interactive)
      (cond ((eq? (*last-command*) 'mode-exited) #f)
            ((region-active-p) (deactivate-mark))
            ((> (minibuffer-depth) 0) (abort-recursive-edit))
            ((current-prefix-arg) #f)
            ((> (recursion-depth) 0) (exit-recursive-edit))
            ((*buffer-quit-function*) ((*buffer-quit-function*)))
            ((not (one-window-p #t)) (delete-other-windows))
            ((string-match "^ \\*" (buffer-name (current-buffer)))
             (bury-buffer))
            (else #f)))

    (define-key *default-keymap* (kbd "ESC ESC ESC") 'keyboard-escape-quit)

    ;;----------------------------------------------------------------
    ;; The two commands that still need the minibuffer, and the last
    ;; of files.el that does
    ;;
    ;; `save-answer-char->decision' and `save-some-buffers' ask about
    ;; saving, so they are files.el's and go to
    ;; `(schemacs files)' with the file-visiting commands,
    ;; which are parked above. Everything else that used to sit under
    ;; the `minibuffer' and `Completion' banners is in
    ;; `(schemacs minibuffer)' now.
    ;;------------------------------------------------------------------

    ;;----------------------------------------------------------------
    ;; Asking about unsaved buffers - files.el's `save-some-buffers'
    ;;----------------------------------------------------------------

    (define *save-some-buffers-action-alist*
      (make-parameter
       (list
       ;; `?\M-~': skip this buffer and mark it unmodified. Returning t
       ;; means "the object has been acted upon", so it is not asked
       ;; about again.
       (list (vector-ref (kbd "M-~") 0)
             (lambda (buf)
               (with-current-buffer buf
                 (set-buffer-modified-p #f))
               #t)
             "skip this buffer and mark it unmodified")
       ;; `?\C-r': view this buffer. Emacs's two arms are
       ;; `display-buffer` when recursive minibuffers are off (the
       ;; default) and a `view-mode-enter` plus `recursive-edit` when
       ;; they are on. `view-mode` and `enable-recursive-minibuffers`
       ;; are not ported, so the first arm is the one written, and
       ;; `other-window-scroll-buffer` (window.el, unported) is not set.
       ;; Return nil to ask about BUF again.
       (list (vector-ref (kbd "C-r") 0)
             (lambda (buf)
               (display-buffer buf)
               #f)
             "view this buffer")
       ;; `?\C-f': view this buffer and quit.
       (list (vector-ref (kbd "C-f") 0)
             (lambda (buf)
               ((*save-some-buffers--switch-window-callback*) buf)
               (*quit-flag* #t)
               ;; `setq` answers the value it set, which is what the C's
               ;; lambda returns; a parameter's setter answers the
               ;; unspecified value, so the t is spoken out loud.
               #t)
             "view this buffer and quit"))))
      ;; ^ GNU Emacs's `save-some-buffers-action-alist' (`files.el:6452'):
      ;; "ACTION-ALIST argument used in call to `map-y-or-n-p'."
      ;;
      ;; **Two entries are not carried**: `?\C-r`'s recursive arm (see
      ;; its lambda) and `?d`'s "view changes in this buffer", which
      ;; needs `diff-no-select` and therefore subprocesses. Both are
      ;; named, not faked: what a user sees is a prompt without `d`.

    (define-custom *save-some-buffers-default-predicate* #f
      "Default predicate for `save-some-buffers'.

This allows you to stop `save-some-buffers' from asking
about certain files that you'd usually rather not save.

This function is called (with no parameters) from the buffer to
be saved.  When the function's symbol has the property
`save-some-buffers-function', the higher-order function is supposed
to return a predicate used to check buffers."
      :type '(choice (const :tag "Default" nil)
                     (function :tag "Custom function"))
      :group 'auto-save)

    ;; `save-some-buffers-root' (files.el:6518) is not carried: it builds
    ;; its predicate from `project-current` and `file-in-directory-p`,
    ;; and neither is ported.

    (define (files--buffers-needing-to-be-saved pred)
      ;; GNU Emacs's `files--buffers-needing-to-be-saved': the modified
      ;; buffers worth asking about, in `buffer-list' order. What "worth"
      ;; means is the point of the function: a buffer counts only when it
      ;; is modified AND either visits a file or has said in advance that
      ;; it wants to be offered (`buffer-offer-save', which the mail and
      ;; log buffers set in Emacs). The minibuffer's own buffer and
      ;; `*Completions*' are modified a good deal of the time and visit
      ;; nothing, so they are never on the list - which is why a `C-x C-f'
      ;; that never reached a file does not make `C-x C-c' ask about them.
      ;;
      ;; PRED is Emacs's: `t' - what both callers here pass - gives the
      ;; whole list, and a procedure would keep only the buffers for
      ;; which it returns true.
      ;;
      ;; Not ported: `buffer-base-buffer' (there are no indirect buffers)
      ;; and `buffer-save-without-query' (no library here saves buffers
      ;; on its own before asking about them).
      ;;--------------------------------------------------------------
      (let loop ((buffers (buffer-list)) (kept '()))
        (if (null? buffers)
            (reverse kept)
            (let ((buffer (car buffers)))
              (loop (cdr buffers)
                    (if (and (buffer-modified-p buffer)
                             (or (buffer-file-name buffer)
                                 (let ((offer (buffer-local-value
                                               buffer 'buffer-offer-save #f)))
                                   (or (eq? offer 'always)
                                       (and pred offer
                                            (< 0 (- (buffer-z buffer) (buffer-beg buffer)))))))
                             (or (not (procedure? pred))
                                 (with-current-buffer buffer (pred))))
                        (cons buffer kept)
                        kept))))))

    (define save-some-buffers-functions '())
    (set! save-some-buffers-functions save-some-buffers-functions)
    ;; ^ GNU Emacs's `save-some-buffers-functions' (`files.el:6554'):
    ;; "Functions to be run by `save-some-buffers' after saving the
    ;; buffers. ... If the first argument is `query', then the function
    ;; should return non-nil if there is something to be saved". A plain
    ;; variable: Emacs `defvar`s it and libraries `add-hook` onto it,
    ;; nothing `let`-binds it.

    (define *save-some-buffers--switch-window-callback* (make-parameter #f))
    ;; ^ GNU Emacs's `save-some-buffers--switch-window-callback'
    ;; (`files.el:6450'): "what the `C-f' answer calls to name the buffer
    ;; it wants to end up in". Emacs `let`-binds it around the questions,
    ;; which is the tree's test for a parameter.

    (define (file-name-history--add file)
      ;; GNU Emacs's `file-name-history--add' (`files.el:2020'): "Add
      ;; FILE to `file-name-history'."
      (set!history-entries
       file-name-history
       (add-to-history (history-entries file-name-history)
                       (abbreviate-file-name file))))

    (define *save-some-buffers-root-project-function* (make-parameter #f))
    ;; ^ Seam for `save-some-buffers-root`'s `(project-current)` /
    ;; `(project-root ...)` pair. `project.scm` is above this library and
    ;; installs it as it loads; until then there is no project to find,
    ;; as `featurep 'project` is false in an Emacs that has not loaded
    ;; project.el.

    (define *file-name-at-point-functions* (make-parameter '()))
    ;; ^ GNU Emacs's `file-name-at-point-functions' (`files.el:593`, a
    ;; defcustom). Its default calls `ffap-guess-file-name-at-point`,
    ;; which is not ported; this tree's default is empty, and the hook
    ;; is a parameter because `grep-read-files` runs it through
    ;; `run-hook-with-args-until-success`.

    (define (save-some-buffers-root)
      ;; GNU Emacs's `save-some-buffers-root' (`files.el:6518`).
      (let ((root (or (let ((fn (*save-some-buffers-root-project-function*)))
                        (and fn (fn)))
                      (default-directory))))
        (lambda () (file-in-directory-p (default-directory) root))))
    (put 'save-some-buffers-root 'save-some-buffers-function #t)

    (define find-alternate-file-dont-kill-client #f)
    ;; ^ GNU Emacs's `find-alternate-file-dont-kill-client'
    ;; (`files.el:2226`): "If non-nil, `find-alternate-file' will not ask
    ;; to kill the current buffer." The `'dont-kill-client' value is
    ;; `server.el''s signal; this file's `find-alternate-file' reads it.

    (define-command (save-some-buffers arg pred)
      ;; GNU Emacs's `save-some-buffers' (`files.el:6569'): "Save some
      ;; modified file-visiting buffers. Asks user about each one. ...
      ;; This command first saves any buffers where
      ;; `buffer-save-without-query' is non-nil, without asking."
      ;;
      ;; Every question is `map-y-or-n-p`'s - so the prompt reads
      ;;
      ;;   Save file /tmp/x.txt? (`y', `n', `!', `.', `q', `M-~', `C-r' or `C-h')
      ;;
      ;; and the answers are `query-replace-map`'s plus the action alist's.
      ;;
      ;; `buffer-save-without-query' is a `defvar-local` in Emacs; this
      ;; tree's buffer-locals are a per-buffer table read with a
      ;; default, which is how it is read here. Nothing sets it yet.
      ;;--------------------------------------------------------------
      "Save some modified file-visiting buffers.  Asks user about each one.
You can answer \\`y' or \\`SPC' to save, \\`n' or \\`DEL' not to save,
\\`M-~' not to save and also mark the buffer as unmodified, \\`C-r'
to look at the buffer in question with `view-buffer' before
deciding, \\`!' to save the buffer and all remaining
buffers without any further querying, \\`.' to save only the
current buffer and skip the remaining ones and \\`q' or \\`RET' to exit
the function without saving any more buffers.  \\`C-h' displays a
help message describing these options.

This command first saves any buffers where `buffer-save-without-query' is
non-nil, without asking.

Optional argument ARG (interactively, prefix argument) non-nil means save
all with no questions.
Optional second argument PRED determines which buffers are considered:
If PRED is nil, all the file-visiting buffers are considered.
If PRED is t, then certain non-file buffers will also be considered.
If PRED is a function, it is called with no argument in each buffer and
should return non-nil if that buffer should be considered.
PRED defaults to the value of `save-some-buffers-default-predicate'."
      (interactive (list (current-prefix-arg) #f))
      (unless pred
        (set! pred
              ;; "Allow `pred' to be a function that returns a predicate
              ;; with lexical bindings in its original environment."
              (if (and (symbol? (*save-some-buffers-default-predicate*))
                       (get (*save-some-buffers-default-predicate*)
                            'save-some-buffers-function))
                  ((*save-some-buffers-default-predicate*))
                  (*save-some-buffers-default-predicate*))))
      (let* ((switched-buffer #f)
             (queried #f)
             (autosaved-buffers '())
             (files-done 0)
             (inhibit-message #f))
        (parameterize
            ((*save-some-buffers--switch-window-callback*
              (lambda (buffer) (set! switched-buffer buffer))))
          ;; The C's `unwind-protect` around the whole body is the
          ;; `dynamic-wind` below; the body itself is
          ;; `save-window-excursion`'s, which restores the frame's
          ;; window layout however the questions end.
          (dynamic-wind
            (lambda () #f)
            (lambda ()
              (save-window-excursion
                ;; First save any buffers that we're supposed to save
                ;; unconditionally.  That way the following code won't
                ;; ask about them.
                (for-each
                 (lambda (buffer)
                   (with-current-buffer buffer
                     (when (and (buffer-local-value
                                 buffer 'buffer-save-without-query #f)
                                (buffer-modified-p buffer))
                       (set! autosaved-buffers
                             (cons (buffer-name) autosaved-buffers))
                       (save-buffer))))
                 (buffer-list))
                ;; Ask about those buffers that merit it, and record
                ;; the number thus saved.
                (set! files-done
                      (map-y-or-n-p
                       (lambda (buffer)
                         (if arg
                             #t
                             (begin
                               (set! queried #t)
                               (if (buffer-file-name buffer)
                                   (if (or (string=?
                                            (buffer-name buffer)
                                            (file-name-nondirectory-part
                                             (buffer-file-name buffer)))
                                           (string-match
                                            (string-append
                                             "\\<"
                                             (regexp-quote
                                              (file-name-nondirectory-part
                                               (buffer-file-name buffer)))
                                             "<[^>]*>\\'")
                                            (buffer-name buffer)))
                                       ;; The buffer name is similar to
                                       ;; the file name.
                                       (format #f "Save file ~a? "
                                               (buffer-file-name buffer))
                                       ;; The buffer and file names are
                                       ;; dissimilar; display both.
                                       (format #f "Save file ~a (buffer ~a)? "
                                               (buffer-file-name buffer)
                                               (buffer-name buffer)))
                                   ;; No file name.
                                   (format #f "Save buffer ~a? "
                                           (buffer-name buffer))))))
                       (lambda (buffer)
                         (with-current-buffer buffer
                           (save-buffer)))
                       (files--buffers-needing-to-be-saved pred)
                       '("buffer" "buffers" "save")
                       (*save-some-buffers-action-alist*)
                       #f))
                ;; Allow other things to be saved at this time, like
                ;; abbrevs.
                (for-each
                 (lambda (func)
                   (set! inhibit-message
                         (or (funcall func #f arg) inhibit-message)))
                 save-some-buffers-functions)
                (or queried (> files-done 0) inhibit-message
                    (cond
                     ((null? autosaved-buffers)
                      (when (called-interactively? save-some-buffers)
                        (files--message "(No files need saving)")))
                     ((= (length autosaved-buffers) 1)
                      (files--message "(Saved ~a)" (car autosaved-buffers)))
                     (else
                      (files--message
                       "(Saved ~a files: ~a)" (length autosaved-buffers)
                       (mapconcat identity autosaved-buffers ", ")))))))
            (lambda ()
              (when switched-buffer
                (pop-to-buffer-same-window switched-buffer)))))))

    ;;----------------------------------------------------------------
    ;; File names
    ;;------------------------------------------------------------------

















    ;;----------------------------------------------------------------
    ;; Abbreviating a name, and the truename
    ;;------------------------------------------------------------------

    (define-custom *directory-abbrev-alist* '()
      "Alist of abbreviations for file directories.
A list of elements of the form (FROM . TO), each meaning to replace
a match for FROM with TO when a directory name matches FROM.  This
replacement is done when setting up the default directory of a
newly visited file buffer.

FROM is a regexp that is matched against directory names anchored at
the first character, so it should start with a \"\\\\\\=`\", or, if
directory names cannot have embedded newlines, with a \"^\".

FROM and TO should be equivalent names, which refer to the
same directory.  TO should be an absolute directory name.
Do not use `~' in the TO strings.

Use this feature when you have directories that you normally refer to
via absolute symbolic links.  Make TO the name of the link, and FROM
a regexp matching the name it is linked to."
      :type '(repeat (cons :format "%v" :value ("\\`" . "") (regexp :tag "From") (string :tag "To"))) :group 'abbrev)
    ;; ^ GNU Emacs's `directory-abbrev-alist' (files.el:43): "Alist of
    ;; abbreviations for file directories.
    ;;
    ;; A list of elements of the form (FROM . TO), each meaning to replace
    ;; a match for FROM with TO when a directory name matches FROM.  This
    ;; replacement is done when setting up the default directory of a
    ;; newly visited file buffer.
    ;;
    ;; FROM is a regexp that is matched against directory names anchored at
    ;; the first character, so it should start with a \"\\\\\\=`\", or, if
    ;; directory names cannot have embedded newlines, with a \"^\"."
    ;;
    ;; Nil by default, as in Emacs - the variable exists so a user can map
    ;; a symlinked path onto the name they normally use.

    (define *abbreviated-home-dir* (make-parameter #f))
    ;; ^ GNU Emacs's `abbreviated-home-dir' (files.el:2294): the home
    ;; directory as a regexp, cached by `abbreviate-file-name' so it is
    ;; not rebuilt on every call. It is set to `#f' to have it
    ;; recalculated, which is what Emacs's docstring tells a user who has
    ;; changed their home directory to do.
    ;;
    ;; **The other half of the cache is a symbol property**, and that is
    ;; Emacs's arrangement rather than a Scheme one: `(put
    ;; 'abbreviated-home-dir 'home ...)' records *which* home the regexp
    ;; was built for, so that a home directory that has changed since is
    ;; ignored rather than believed (a temporary change of HOME is the
    ;; case that cares). `get'/`put' are `fns.c''s and live in
    ;; `intervals.sld' here, which is where the text-property layer put
    ;; them; the property is on the *symbol*, exactly as in Emacs, so the
    ;; variable above and the property are two places as Emacs has two.

    (define (directory-abbrev-make-regexp directory)
      ;; GNU Emacs's `directory-abbrev-make-regexp' (files.el:71):
      ;; "Create a regexp to match DIRECTORY for `directory-abbrev-alist'."
      ;;
      ;; The group is the point of it: the regexp matches the whole
      ;; directory *and* the slash after it (or the end of the name), so
      ;; that `/usr/foobar' is not taken for the home directory `/usr/foo'
      ;; - the comment in the C's original. `match-beginning 1' is then
      ;; where the slash is, which is what `abbreviate-file-name' keeps.
      ;;--------------------------------------------------------------
      (string-append "\\`" (regexp-quote directory) "\\(/\\|\\'\\)"))

    (define (directory-abbrev-apply filename)
      ;; GNU Emacs's `directory-abbrev-apply' (files.el:87): "Apply the
      ;; abbreviations in `directory-abbrev-alist' to FILENAME. Note that
      ;; when calling this, you should set `case-fold-search' as
      ;; appropriate for the filesystem used for FILENAME."
      ;;
      ;; **Every matching element applies, in order**, and each replaces
      ;; from the end of what it matched - `(match-end 0)', not the length
      ;; of FROM - which is why FROM being a regexp and not a prefix
      ;; matters. This was a literal-prefix `string-prefix?' walk that
      ;; stopped at the first match, which is a different function: it
      ;; could not take a regexp at all, and Emacs's docstring says FROM
      ;; is one and should be anchored.
      ;;--------------------------------------------------------------
      (let loop ((rest (*directory-abbrev-alist*)) (name filename))
        (cond ((null? rest) name)
              ((not (and (pair? (car rest))
                         (string? (caar rest))
                         (string? (cdar rest))))
               (loop (cdr rest) name))
              ((string-match (caar rest) name)
               (loop (cdr rest)
                     (string-append (cdar rest)
                                    (substring name (match-end 0)
                                               (string-length name)))))
              (else (loop (cdr rest) name)))))

    (define (abbreviate-file-name filename)
      ;; GNU Emacs's `abbreviate-file-name' (files.el:2298): "Return a
      ;; version of FILENAME shortened using `directory-abbrev-alist'.
      ;; This also substitutes \"~\" for the user's home directory (unless
      ;; the home directory is a root directory)."
      ;;
      ;; The order is the C's and each step matters:
      ;;
      ;;   1. a file name handler, if one claims the name;
      ;;   2. the `directory-abbrev-alist' pass, which may rewrite the
      ;;      name before the home directory is looked for;
      ;;   3. the `~' substitution, against the *cached* regexp - built by
      ;;      abbreviating `(expand-file-name "~")' through this same
      ;;      function (with `*abbreviated-home-dir*' bound to an
      ;;      impossible regexp, so the recursion does not try to
      ;;      substitute `~' into the home directory itself), which is how
      ;;      an abbreviation covering the home directory is respected;
      ;;   4. and the guard that the home directory has not changed since
      ;;      that cache was made.
      ;;
      ;; `case-fold-search' is bound from
      ;; `file-name-case-insensitive-p' for the length of it: `string-match'
      ;; reads that variable, as the C's does, so on a filesystem that
      ;; does not distinguish case - `/HOME/chris' for `/home/chris' -
      ;; the substitution happens case-insensitively. On this platform
      ;; that function answers `#f' (`fileio.sld' says why), which is
      ;; Emacs's own answer for the same filesystem.
      ;;
      ;; `(aref filename 0)' is `(string-ref filename 0)' here, and the
      ;; MS-DOS drive-letter guard is not carried: `system-type' is not a
      ;; thing this tree has, and the branch it guards is about `C:/'.
      ;;--------------------------------------------------------------
      (let ((handler (find-file-name-handler filename 'abbreviate-file-name)))
        (if handler
            (handler 'abbreviate-file-name filename)
            (parameterize ((*case-fold-search*
                            (file-name-case-insensitive-p filename)))
              (let* ((name (directory-abbrev-apply filename))
                     (home (expand-file-name "~")))
                (unless (*abbreviated-home-dir*)
                  (put 'abbreviated-home-dir 'home home)
                  (*abbreviated-home-dir*
                   (directory-abbrev-make-regexp
                    (parameterize ((*abbreviated-home-dir* "\\`\\'."))
                      (abbreviate-file-name home)))))
                ;; **`mb1` is saved, as the C saves it.** Emacs's
                ;; `(setq mb1 (match-beginning 1))' is inside the `and'
                ;; and the body uses the *variable* - so a condition
                ;; further along that runs a search of its own (the
                ;; `expand-file-name "~"' below asks the filesystem, but
                ;; a port of this that asked something that searched
                ;; would) cannot move the answer out from under the
                ;; `substring'.
                (let ((mb1 #f))
                  (if (and (string-match (*abbreviated-home-dir*) name)
                           (set! mb1 (match-beginning 1))
                           ;; "If the homedir is just /, don't change it."
                           (not (and (= (match-end 0) 1)
                                     (char=? #\/ (string-ref name 0))))
                           (equal? (get 'abbreviated-home-dir 'home)
                                   (expand-file-name "~")))
                      (string-append "~" (substring name mb1
                                                    (string-length name)))
                      name)))))))

    (define (file-truename filename . rest)
      ;; GNU Emacs's `file-truename' (files.el): "Return the truename of
      ;; FILENAME. If FILENAME is not absolute, first expands it against
      ;; `default-directory'. The truename of a file name is found by
      ;; chasing symbolic links both at the level of the file and at the
      ;; level of the directories containing it, until no links are left
      ;; at any level."
      ;;
      ;; Guile's `canonicalize-path' is that walk - the C's `Ffile_truename'
      ;; is a `realpath' with the parts Emacs needs around it - and the
      ;; C's COUNTER and PREV-DIRS are for its own recursion, which
      ;; `realpath' does internally.
      ;;
      ;; **A name that does not exist still has a truename in Emacs**:
      ;; `file-truename' resolves the links of the directories it is in
      ;; and leaves the missing part alone. `canonicalize-path' raises for
      ;; the whole name instead, so the existing prefix is what is
      ;; canonicalized - the walk this does - and the missing tail is
      ;; appended as it was written. `custom-save-all' is the caller that
      ;; needs it: the custom file's first save is its first existence.
      ;;--------------------------------------------------------------
      (let* ((expanded (expand-file-name filename))
             (handler (find-file-name-handler expanded 'file-truename)))
        (if handler
            (handler 'file-truename expanded)
            (let loop ((candidate expanded)
                       (tail '()))
              (let ((real (catch 'system-error
                            (lambda () (canonicalize-path candidate))
                            (lambda args #f))))
                (if real
                    (apply string-append real (reverse tail))
                    (let ((dir (file-name-directory-part candidate))
                          (base (file-name-nondirectory-part candidate)))
                      (if (or (string=? dir "")
                              (string=? dir candidate))
                          expanded
                          (loop dir
                                (cons (string-append "/" base) tail))))))))))

    (define (file-chase-links filename . rest)
      ;; GNU Emacs's `file-chase-links' (`files.el:1710'): "Chase links
      ;; in FILENAME until a name that is not a link. Unlike
      ;; `file-truename', this does not check whether a parent directory
      ;; name is a symbolic link. If the optional argument LIMIT is a
      ;; number, it means chase no more than that many links and then
      ;; stop."
      ;;
      ;; The body is the C's, step for step: `file-symlink-p`'s answer
      ;; is the target, `//` is folded because in the context of a link
      ;; it does not mean what Emacs thinks, and a leading `../` is
      ;; handled by hand because it needs to work in the target of any
      ;; directory symlink. The C's `\\`\\.\\./` test is
      ;; `string-prefix-p`, which is the same question without the
      ;; match data; the `//+` fold keeps `string-match`, whose data
      ;; `replace-match` reads, inside the C's `save-match-data`.
      ;;--------------------------------------------------------------
      (let ((limit (and (pair? rest) (car rest)))
            (newname filename)
            (count 0))
        (let loop ()
          (let ((tem (and (or (not limit) (< count limit))
                          (file-symlink-p newname))))
            (when tem
              (save-match-data
                (when (and (not limit) (= count 100))
                  (error "Apparent cycle of symbolic links for ~a" filename))
                ;; "In the context of a link, `//' doesn't mean what Emacs
                ;; thinks."
                (let fold ()
                  (when (string-match "//+" tem)
                    (set! tem (replace-match "/" #f #f tem))
                    (fold)))
                ;; "Handle `..' by hand, since it needs to work in the
                ;; target of any directory symlink."
                (let dots ()
                  (when (string-prefix-p "../" tem)
                    (set! tem (substring tem 3))
                    (set! newname (expand-file-name newname))
                    ;; "Chase links in the default dir of the symlink."
                    (set! newname
                          (file-chase-links
                           (directory-file-name
                            (file-name-directory-part newname))))
                    ;; "Now find the parent of that dir."
                    (set! newname (file-name-directory-part newname))
                    (dots)))
                (set! newname (files--splice-dirname-file
                               (file-name-directory-part newname)
                               tem))
                (set! count (+ count 1)))
              (loop))))
        newname))

    (define (match-at-end regexp string)
      ;; The start of the leftmost match of REGEXP in STRING that *ends*
      ;; at the end of STRING - which is what Emacs means by writing
      ;; REGEXP with `\\'' after it. This tree's regexp engine has no
      ;; end-of-string anchor, so the anchor is applied here instead.
      ;;--------------------------------------------------------------
      (let loop ((start 0))
        (if (> start (string-length string))
            #f
            (let ((at (guard (e (#t #f)) (string-match regexp string start))))
              (cond ((not at) #f)
                    ((= (+ at (string-length (match-string 0 string)))
                        (string-length string))
                     at)
                    (else (loop (+ at 1))))))))

    (define file-name-version-regexp
      ;; GNU Emacs's `file-name-version-regexp' (files.el:5507): "Regular
      ;; expression matching the backup/version part of a file name."
      ;; Emacs spells its groups shy (`\\(?:'); those have no ERE
      ;; spelling, and a plain group means the same thing here.
      ;;--------------------------------------------------------------
      "\\(~\\|\\.~[-[:alnum:]:#@^._]+\\(~[[:digit:]]+\\)?~\\)")

    (define (file-name-sans-versions name . rest)
      ;; GNU Emacs's `file-name-sans-versions' (files.el:5514): "Return
      ;; file NAME sans backup versions or strings. ... If the optional
      ;; argument KEEP-BACKUP-VERSION is non-nil, we do not remove backup
      ;; version numbers, only true file version numbers."
      ;;--------------------------------------------------------------
      (let ((keep (and (pair? rest) (car rest))))
        (let ((handler (find-file-name-handler
                        name 'file-name-sans-versions)))
          (if handler
              (handler 'file-name-sans-versions name keep)
              (if keep
                  name
                  (let ((at (match-at-end file-name-version-regexp name)))
                    (if at (substring name 0 at) name)))))))

    (define (file-ownership-preserved-p file . rest)
      ;; GNU Emacs's `file-ownership-preserved-p` (`files.el:5598'):
      ;; "Return t if deleting FILE and rewriting it would preserve the
      ;; owner.  Return also t if FILE does not exist.  If GROUP is
      ;; non-nil, check whether the group would be preserved too."
      ;;--------------------------------------------------------------
      (let ((group (and (pair? rest) (car rest))))
        (let ((handler (find-file-name-handler
                        file 'file-ownership-preserved-p)))
          (if handler
              (handler 'file-ownership-preserved-p file group)
              (let ((attributes (file-attributes file 'integer)))
                ;; Return t if the file doesn't exist.
                (if (or (not attributes) (null? attributes))
                    #t
                    (and (or (= (nth 2 attributes) (user-uid))
                             ;; The Windows Administrator/544 arm is dead
                             ;; here: `system-type` is `gnu/linux` and the
                             ;; startup library that owns it imports this
                             ;; one.
                             #f)
                         (or (not group)
                             ;; BSD arm likewise dead on gnu/linux.
                             #f
                             (= (nth 3 attributes) (group-gid)))
                         (let ((parent (or (file-name-directory file) ".")))
                           (let ((parent-attributes
                                  (file-attributes parent 'integer)))
                             (and parent-attributes
                                  (or (= (nth 2 parent-attributes)
                                         (user-uid))
                                      (string-match
                                       "^...[^sS]"
                                       (nth 8 parent-attributes)))
                                  (or (not group)
                                      (= (nth 3 parent-attributes)
                                         (nth 3 attributes)))))))))))))
    (define (file-name-sans-extension filename)
      ;; GNU Emacs's `file-name-sans-extension' (files.el:5572): "Return
      ;; FILENAME sans final \"extension\" and any backup version strings.
      ;; The extension ... is the part that begins with the last `.',
      ;; except that a leading `.' of the file name, if there is one,
      ;; doesn't count."
      ;;--------------------------------------------------------------
      (let* ((file (file-name-sans-versions
                    (file-name-nondirectory-part filename)))
             (dot (string-rindex file #\.)))
        (if (and dot (> dot 0))
            (string-append (file-name-directory-part filename)
                           (substring file 0 dot))
            filename)))

    (define (file-name-extension filename . rest)
      ;; GNU Emacs's `file-name-extension' (`files.el:5659'): "Return
      ;; FILENAME's final \"extension\" sans any backup version strings.
      ;; The extension, in a file name, is the part that begins with the
      ;; last `.', except that a leading `.' of the file name, if there
      ;; is one, doesn't count. ... Return nil for extensionless file
      ;; names such as `foo'. Return the empty string for file names
      ;; such as `foo.' that end in a period."
      ;;
      ;; PERIOD includes the dot, and then an extensionless name answers
      ;; the empty string rather than nil.
      ;;--------------------------------------------------------------
      (let ((period (and (pair? rest) (car rest))))
        (save-match-data
          (let ((file (file-name-sans-versions
                       (file-name-nondirectory-part filename))))
            (if (and (string-match "\\.[^.]*\\'" file)
                     (not (eqv? 0 (match-beginning 0))))
                (substring file (+ (match-beginning 0) (if period 0 1)))
                (if period "" #f))))))

    (define (file-name-base . rest)
      ;; GNU Emacs's `file-name-base': "Return the base name of the
      ;; FILENAME: no directory, no extension."
      ;;
      ;; The C defaults FILENAME to the buffer's own file - the
      ;; DEPRECATED advertised-calling-convention Emacs keeps.
      ;;--------------------------------------------------------------
      (let ((filename (if (pair? rest)
                          (car rest)
                          (buffer-file-name (current-buffer)))))
        (file-name-sans-extension
         (file-name-nondirectory-part (or filename "")))))

    (define (file-name-split filename)
      ;; GNU Emacs's `file-name-split' (`files.el:5710'): "Return a list
      ;; of all the components of FILENAME. On most systems, this will
      ;; be true: (equal (string-join (file-name-split filename) \"/\")
      ;; filename)".
      ;;
      ;; The C's loop peels one component off at a time; `filename'
      ;; becomes nil once the root has been pushed, and Elisp's
      ;; `(length> nil 0)' is false, so the walk stops - written here as
      ;; the pair of conditions it is.
      ;;--------------------------------------------------------------
      (let ((components '()))
        ;; If this is a directory file name, then we have a null file
        ;; name at the end.
        (when (directory-name-p filename)
          (set! components (cons "" components))
          (set! filename (directory-file-name filename)))
        ;; Loop, chopping off components.
        (let loop ()
          (when (and filename (> (string-length filename) 0))
            (set! components (cons (file-name-nondirectory filename)
                                   components))
            (let ((dir (file-name-directory filename)))
              (set! filename (and dir (directory-file-name dir)))
              ;; If there's nothing left to peel off, we're at the root
              ;; and we can stop.
              (when (and dir (equal? dir filename))
                (set! components
                      (cons (if (string=? dir "")
                                ""
                                ;; On Windows, the first component might
                                ;; be "c:" or the like.
                                (substring dir 0 (- (string-length dir) 1)))
                            components))
                (set! filename #f)))
            (loop)))
        components))

    (define (file-name-parent-directory filename)
      ;; GNU Emacs's `file-name-parent-directory' (`files.el:5737'):
      ;; "Return the directory name of the parent directory of
      ;; FILENAME. If FILENAME is at the root of the filesystem, return
      ;; nil. If FILENAME is relative, it is interpreted to be relative
      ;; to `default-directory', and the result will also be relative."
      ;;--------------------------------------------------------------
      (let* ((expanded-filename (expand-file-name filename))
             (parent (file-name-directory
                      (directory-file-name expanded-filename))))
        (cond
         ;; filename is at top-level, therefore no parent.
         ((or (not parent)
              ;; `equal' is enough, we don't need to resolve symlinks
              ;; here with `file-equal-p', also for performance.
              (equal? parent expanded-filename))
          #f)
         ;; filename is relative, return relative parent.
         ((not (file-name-absolute-p filename))
          (file-relative-name parent))
         (else parent))))

    (define (files--recursively dir regexp . rest)
      ;; GNU Emacs's `files--recursively' (`files.el:1030`), the recursive
      ;; body of `directory-files-recursively`.
      (let* ((include-directories (and (pair? rest) (car rest)))
             (predicate (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (follow-symlinks (and (pair? rest) (pair? (cdr rest))
                                   (pair? (cddr rest)) (caddr rest)))
             (lessp (and (pair? rest) (pair? (cdr rest))
                         (pair? (cddr rest)) (pair? (cdddr rest))
                         (cadddr rest)))
             (result '())
             (files '())
             (predfn (and (not (booleanp predicate)) predicate))
             (comps (file-name-all-completions "" dir)))
        (for-each
         (lambda (file)
           (cond
            ((member file '("./" "../")) #f)
            ((directory-name-p file)
             (let* ((name (substring file 0 (- (string-length file) 1)))
                    (full-file (concat dir name))
                    (sub-files
                     (and (or follow-symlinks (not (file-symlink-p full-file)))
                          (or (not predfn) (predfn full-file))
                          (if (eq? predicate #t)
                              (guard (e (else #f))
                                (files--recursively
                                 (file-name-as-directory full-file) regexp
                                 include-directories predicate
                                 follow-symlinks lessp))
                              (files--recursively
                               (file-name-as-directory full-file) regexp
                               include-directories predicate
                               follow-symlinks lessp))))
                    (sub-dir (and include-directories
                                  (string-match-p regexp name)
                                  (list full-file))))
               (when (or sub-files sub-dir)
                 (set! result (nconc result (or sub-files '())
                                     (or sub-dir '()))))))
            ((string-match-p regexp file)
             (set! files (cons (concat dir file) files)))))
         (if (eq? lessp #t)
             comps
             (sort comps ':in-place #t ':lessp lessp
                   ':key (lambda (f)
                           (if (directory-name-p f)
                               (substring f 0 (- (string-length f) 1))
                               f)))))
        (nconc result (nreverse files))))

    (define (directory-files-recursively dir regexp . rest)
      ;; GNU Emacs's `directory-files-recursively' (`files.el:1098`).
      (let* ((include-directories (and (pair? rest) (car rest)))
             (predicate (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (follow-symlinks (and (pair? rest) (pair? (cdr rest))
                                   (pair? (cddr rest)) (caddr rest)))
             (lessp (and (pair? rest) (pair? (cdr rest))
                         (pair? (cddr rest)) (pair? (cdddr rest))
                         (cadddr rest)))
             (dir (if (directory-name-p dir)
                      dir
                      (file-name-as-directory dir)))
             (dir (if (file-name-absolute-p dir) dir (expand-file-name dir))))
        (files--recursively dir regexp include-directories predicate
                            follow-symlinks lessp)))

    (define (backup-file-name-p file)
      ;; GNU Emacs's `backup-file-name-p' (`files.el:5916'): "Return
      ;; non-nil if FILE is a backup file name (numeric or not). This is
      ;; a separate function so you can redefine it for customization.
      ;; You may need to redefine `file-name-sans-versions' as well."
      ;;--------------------------------------------------------------
      (string-match "~\\'" file))

    (define (auto-save-file-name-p filename)
      ;; GNU Emacs's `auto-save-file-name-p' (`files.el:7919'): "Return
      ;; non-nil if FILENAME can be yielded by
      ;; `make-auto-save-file-name'. FILENAME should lack slashes."
      ;;--------------------------------------------------------------
      (string-match "\\`#.*#\\'" filename))

(define (file-name-quoted-p name . rest)
  ;; GNU Emacs's `file-name-quoted-p' (`files.el:8939'), a defsubst:
  ;; "Whether NAME is quoted with prefix \"/:\". If NAME is a remote
  ;; file name and TOP is nil, check the local part of NAME." The
  ;; handler alist is not carried (there are no file name handlers),
  ;; so the TOP argument has nothing to switch off.
  (string-prefix-p "/:" (file-local-name name)))

(define (file-name-quote name . rest)
  ;; GNU Emacs's `file-name-quote' (`files.el:8946').
  (if (file-name-quoted-p name)
      name
      (concat (file-remote-p name) "/:" (file-local-name name))))

(define (file-name-unquote name . rest)
  ;; GNU Emacs's `file-name-unquote' (`files.el:8957').
  (let* ((localname (file-local-name name)))
    (when (file-name-quoted-p name)
      (set! localname
            (if (= (string-length localname) 2)
                "/"
                (substring localname 2))))
    (concat (file-remote-p name) localname)))

(define (minibuffer--double-dollars str)
  ;; GNU Emacs's `minibuffer--double-dollars' (`minibuffer.el:3615'):
  ;; "Reuse the actual \"$\" from the string to preserve any
  ;; text-property it might have, such as `face'."
  ;;--------------------------------------------------------------
  (replace-regexp-in-string "\\$" (lambda (dollar) (concat dollar dollar))
                            str))

(define (minibuffer-maybe-quote-filename filename)
  ;; GNU Emacs's `minibuffer-maybe-quote-filename' (`minibuffer.el:3621'):
  ;; "Protect FILENAME from `substitute-in-file-name', as needed. Useful
  ;; to give the user default values that won't be substituted."
  ;;
  ;; **A placement departure**: it is minibuffer.el's, but
  ;; `(schemacs minibuffer)` is below this library (which imports it) and
  ;; the function is built on `file-name-quote' and `file-local-name' -
  ;; both this file's. Its callers are here too: `read-file-name''s
  ;; prefill and its dialog history. The w32 arm of the C's regexp is
  ;; dropped; this tree has one system type and it is not Windows.
  ;;--------------------------------------------------------------
  (if (and (not (file-name-quoted-p filename))
           (file-name-absolute-p filename)
           (string-match-p "/~" (file-local-name filename)))
      (file-name-quote filename)
      (minibuffer--double-dollars filename)))

(define (file-local-copy file)
  ;; GNU Emacs's `file-local-copy' (`files.el:1568'): "Copy the file
  ;; FILE into a temporary file on this machine. Returns the name of the
  ;; local copy, or nil, if FILE is directly accessible." With no
  ;; file-name handler the answer is nil - the file is local already.
  ;------------------------------------------------------------
  (let ((handler (find-file-name-handler file 'file-local-copy)))
    (if handler (funcall handler 'file-local-copy file) #f)))

(define (file-local-name file)
  ;; GNU Emacs's `file-local-name' (`files.el:1559'): "Return the local
  ;; name component of FILE. ... This function removes from FILE the
  ;; specification of the remote host and the method of accessing the
  ;; host, leaving only the part that identifies FILE locally on the
  ;; remote system."
  ;------------------------------------------------------------
  (or (file-remote-p file 'localname) file))

(define (wildcard-to-regexp wildcard)
      ;; GNU Emacs's `wildcard-to-regexp' (files.el): "Given a shell file
      ;; name pattern WILDCARD, return an equivalent regexp. The
      ;; generated regexp will match a file name only if the file name
      ;; matches that wildcard according to shell rules. Only wildcards
      ;; known by `sh' are supported."
      ;;
      ;; The C's walk, kept in its shape: the leading run of non-special
      ;; characters is copied whole, then each special character is
      ;; translated - `*' to `[^\000]*', `?' to `[^\000]', a `[...]'
      ;; class to a regexp class with `!' spelled as `^' - and the
      ;; result is anchored at both ends.
      ;;
      ;; `\000' cannot occur in a file name, so `[^\000]' is "any
      ;; character". It is left spelled with the NUL in it, as the C
      ;; writes it, so that the text says what Emacs's says.
      ;;--------------------------------------------------------------
      (let* ((i (string-match "[[.*+\\^$?]" wildcard))
             (result (substring wildcard 0 (if i i (string-length wildcard))))
             (len (string-length wildcard)))
        (if (not i)
            (string-append "\\`" result "\\'")
            (begin
              ;; the C's `(while (< i len) ...)'
              (let loop ()
                (when (< i len)
                  (let ((ch (string-ref wildcard i)))
                    (set! result
                          (string-append
                           result
                           (cond
                            ((and (char=? ch #\[)
                                  (< (+ i 1) len)
                                  (char=? #\] (string-ref wildcard (+ i 1))))
                             "\\[")
                            ((char=? ch #\[)   ; [...] maps to a regexp class
                             (set! i (+ i 1))
                             (let* ((opener
                                     (cond
                                      ((char=? (string-ref wildcard i) #\!)
                                       ;; [!...] -> [^...]
                                       (set! i (+ i 1))
                                       (if (and (< i len)
                                                (char=? #\] (string-ref wildcard i)))
                                           (begin (set! i (+ i 1)) "[^]")
                                           "[^"))
                                      ((char=? (string-ref wildcard i) #\^)
                                       ;; "Found `[^'. Insert a `\0'
                                       ;; character (which cannot happen
                                       ;; in a filename) into the
                                       ;; character class, so that `^' is
                                       ;; not the first character after
                                       ;; `[', and thus non-special in a
                                       ;; regexp."
                                       (set! i (+ i 1))
                                       (string-append "[" (string #\nul) "^"))
                                      ((char=? (string-ref wildcard i) #\])
                                       ;; "I don't think `]' can appear
                                       ;; in a character class in a
                                       ;; wildcard, but let's be general
                                       ;; here."
                                       (set! i (+ i 1))
                                       "[]")
                                      (else "[")))
                                    ;; "copy everything up to next `]'"
                                    (j (let search ((k i))
                                         (cond ((>= k len) #f)
                                               ((char=? #\] (string-ref wildcard k)) k)
                                               (else (search (+ k 1))))))
                                    (body (substring wildcard i (if j j len))))
                               (set! i (if j (- j 1) (- len 1)))
                               (string-append opener body)))
                            ((char=? ch #\.) "\\.")
                            ((char=? ch #\*) (string-append "[^" (string #\nul) "]*"))
                            ((char=? ch #\+) "\\+")
                            ((char=? ch #\^) "\\^")
                            ((char=? ch #\$) "\\$")
                            ((char=? ch #\\) "\\\\")  ; probably cannot happen...
                            ((char=? ch #\?) (string-append "[^" (string #\nul) "]"))
                            (else (string ch))))))
                  (set! i (+ i 1))
                  (loop)))
              (string-append "\\`" result "\\'")))))

    ;; `file-size-human-readable' is defined once, further down this file
    ;; beside `file-size-human-readable-iec' and
    ;; `byte-count-to-string-function' - which is where its two callers
    ;; are. There was a second copy here, and it was *this* one that the
    ;; later definition shadowed: two definitions of one files.el
    ;; function is a departure the compiler catches as "shadows previous
    ;; definition", and only the live one was ever exercised.

    (define (file-expand-wildcards pattern . rest)
      ;; GNU Emacs's `file-expand-wildcards' (`files.el:8006'): "Expand
      ;; (a.k.a. \"glob\") file-name wildcard pattern PATTERN.  This
      ;; returns a list of file names that match PATTERN.  ... If PATTERN
      ;; is written as an absolute file name, the expansions in the
      ;; returned list are also absolute.  ... However, if FULL is
      ;; non-nil, they are absolute."
      ;;
      ;; FULL is the first optional argument and REGEXP the second, as in
      ;; the DEFUN.  The match is applied per sub-directory, so a match
      ;; cannot span a `/'; when DIRPART itself holds wildcards the
      ;; directories are expanded first and each one is then searched.
      ;;--------------------------------------------------------------
      (let ((full (and (pair? rest) (car rest)))
            (regexp (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (save-match-data
          (let* ((nondir (file-name-nondirectory-part pattern))
                 (dirpart (file-name-directory-part pattern))
                 ;; A list of all dirs that DIRPART specifies; more than
                 ;; one when it holds wildcards.
                 (dirs (if (and dirpart
                                (string-match "[[*?]" (file-local-name dirpart)))
                           (mapcar (lambda (dir) (file-name-as-directory dir))
                                   (file-expand-wildcards
                                    (directory-file-name dirpart) #f regexp))
                           (list dirpart)))
                 (contents '()))
            (for-each
             (lambda (dir)
               (when (or (not dir)       ; possible if DIRPART is not wild
                         (file-accessible-directory-p dir))
                 (if (string=? "" nondir)
                     ;; `nondir' is "" when the pattern ends in "/":
                     ;; basically "" refers to the directory itself,
                     ;; like ".", but it is not among the names
                     ;; `directory-files' returns.
                     (set! contents (cons (if dir dir nondir) contents))
                     (let ((this-dir-contents
                            ;; Filter out "." and ".."
                            (delq #f
                                  (mapcar
                                   (lambda (name)
                                     (if (string-match
                                          "\\`\\.\\.?\\'"
                                          (file-name-nondirectory-part name))
                                         #f
                                         name))
                                   (directory-files
                                    (if dir dir ".")
                                    full
                                    (if regexp
                                        ;; Matching each file name
                                        ;; element separately.
                                        (string-append "\\`" nondir "\\'")
                                        (wildcard-to-regexp nondir)))))))
                       (set! contents
                             (nconc
                              (if (and dir (not full))
                                  (mapcar (lambda (name) (concat dir name))
                                          this-dir-contents)
                                  this-dir-contents)
                              contents))))))
             (reverse dirs))
            contents))))

    (define-custom revert-without-query '()
      "Specify which files should be reverted without query.
The value is a list of regular expressions.
If the file name matches one of these regular expressions,
then `revert-buffer' reverts the file without querying
if the file has changed on disk and you have not edited the buffer."
      :type '(repeat regexp)
      :group 'find-file)

    (define-custom *remote-file-name-inhibit-cache* 10
      "Whether to use the remote file-name cache for read access.
When nil, never expire cached values (caution).
When t, never use the cache (safe, but may be slow).
A number means use cached values for that amount of seconds since caching."
      :group 'files
      :group 'tramp
      :version "24.1"
      :type '(choice
              (const :tag "Do not cache remote file attributes" #t)
              (const :tag "Cache remote file attributes" #f)
              (integer :tag "Cache remote file attributes with expiration"
                       :format "Cache expiry in seconds: %v"
                       :value 10)))

    (define (file-relative-name filename . rest)
      ;; GNU Emacs's `file-relative-name' (files.el): "Convert FILENAME to
      ;; be relative to DIRECTORY (default: `default-directory'). ...
      ;; This function returns a relative file name that is equivalent to
      ;; FILENAME when used with that default directory as the default."
      ;;
      ;; The walk is the C's: climb out of DIRECTORY one component at a
      ;; time with `..' until what is left of it is a prefix of
      ;; FILENAME, then add the rest of FILENAME on.
      ;;--------------------------------------------------------------
      (let* ((directory (file-name-as-directory
                         (expand-file-name (if (pair? rest)
                                               (car rest)
                                               (default-directory)))))
             (filename (expand-file-name filename)))
        (let loop ((directory directory) (ancestor "."))
          (cond
           ((or (string-prefix? directory filename)
                (string-prefix? (directory-file-name directory) filename))
            (if (string-prefix? directory filename)
                (let ((rest (substring filename (string-length directory))))
                  (if (and (string=? ancestor ".") (not (string=? rest "")))
                      rest
                      (string-append (file-name-as-directory ancestor) rest)))
                ancestor))
           (else
            (loop (file-name-directory-part
                   (substring directory 0 (- (string-length directory) 1)))
                  ;; the C: `(if (equal ancestor ".") ".." ...)' - from
                  ;; the first step the ancestor is `..', and each step
                  ;; after adds a level on
                  (if (string=? ancestor ".") ".." (string-append "../" ancestor))))))))

    (define (directory-path? path)
      ;; Whether PATH names a directory. `guard' for the same reason
      ;; `file-exists-p' uses it: a non-continuable exception cannot be
      ;; caught by a handler that returns.
      ;;--------------------------------------------------------------
      (guard (e (else #f))
        (eq? 'directory (stat:type (stat path)))))

    (define (next-read-file-uses-dialog-p)
      ;; GNU Emacs's `next-read-file-uses-dialog-p' (`fileio.c:6574'):
      ;; "Return t if a call to `read-file-name' will use a dialog. The
      ;; return value is only relevant for a call to `read-file-name'
      ;; that happens before any other event (mouse or keypress) is
      ;; handled."
      ;;
      ;;   if ((NILP (last_nonmenu_event) || CONSP (last_nonmenu_event))
      ;;       && use_dialog_box
      ;;       && use_file_dialog
      ;;       && window_system_available (SELECTED_FRAME ()))
      ;;     return Qt;
      ;;
      ;; **`CONSP (last_nonmenu_event)` is the whole trick**: a command
      ;; a keyboard chord invoked has the chord's key there (a plain
      ;; event, not a cons), and a command a mouse click or a menu
      ;; selection invoked has a cons - so a menu's File/Open gets the
      ;; graphical chooser while `C-x C-f` gets the minibuffer, which is
      ;; exactly what Emacs does. `nil` means "no event at all" (a call
      ;; from Lisp), which Emacs treats like a mouse event.
      ;;
      ;; `window_system_available` is `frame.h:1495`'s
      ;; `(f && FRAME_WINDOW_P (f))`, which is this tree's
      ;; `window-system-display?` of the selected frame's output.
      ;;
      ;; **Placement departure**: this is `fileio.c`'s DEFUN, but
      ;; `(schemacs fileio)` is below `keyboard.scm` (the
      ;; keyboard imports `simple`, which imports `fileio`) and below
      ;; `fns.scm` and `frame.scm`, so the variable and switches it
      ;; reads cannot be reached from there. It lives beside its only
      ;; caller, `read-file-name`, as `locate-file-internal` lives in
      ;; `fileio.scm` for the mirror of that reason.
      ;;--------------------------------------------------------------
      (and (or (not (*last-nonmenu-event*))
               (null? (*last-nonmenu-event*))
               (pair? (*last-nonmenu-event*)))
           (*use-dialog-box*)
           use-file-dialog
           (let ((frame (selected-frame)))
             (and frame (window-system-display? (frame-output frame))))))

    (define (read-file-name prompt . rest)
      ;; Read a file name in the minibuffer, completing as TAB is typed:
      ;; GNU Emacs's `read-file-name' (minibuffer.el:4001), with the
      ;; arguments its `read-file-name-default' (minibuffer.el:4071)
      ;; takes:
      ;;
      ;;   (read-file-name PROMPT &optional DIR DEFAULT-FILENAME
      ;;                   MUSTMATCH INITIAL PREDICATE)
      ;;
      ;; DIR is the directory relative names complete in, nil meaning
      ;; `default-directory'. DEFAULT-FILENAME is what RET answers when
      ;; the minibuffer is left holding exactly what was inserted; when
      ;; none is given it is the buffer's own file, or - when INITIAL is
      ;; given, which is the case that needs it - DIR with INITIAL after
      ;; it.
      ;;
      ;; INITIAL is what is put in the minibuffer after the directory,
      ;; and where point goes is the point of it: the directory is
      ;; inserted, INITIAL after it, and point is left at the length of
      ;; the directory. So `C-x C-v' fills in the file being visited and
      ;; puts point at the start of its *name*, which is Emacs's
      ;; behaviour and the whole reason INITIAL exists here.
      ;;
      ;; PREDICATE filters what may be completed and chosen: the
      ;; completion table applies it to each candidate (as
      ;; `completion-file-name-table` does), and `read-directory-name`
      ;; passes `file-directory-p` here. **It is also what tells the
      ;; dialog which chooser to show** - only a directory when it is
      ;; that function - which is Emacs's `(eq predicate
      ;; 'file-directory-p)` test, spelled with the procedure itself in
      ;; this Lisp-1.
      ;;
      ;; **A menu or tool bar command gets a graphical chooser; a typed
      ;; key gets the minibuffer.** That is `read-file-name-default`'s
      ;; branch (`minibuffer.el:4112`): the dialog is used when
      ;; `next-read-file-uses-dialog-p` says so, and not for a remote
      ;; name ("Graphical file dialogs can't handle remote files",
      ;; Bug#99). The dialog branch is Emacs's line for line, including
      ;; the `dialog-mustmatch` translation - `confirm' and
      ;; `confirm-after-completion` mean nil to a dialog, "otherwise it
      ;; is impossible to create new files using dialogs with the
      ;; default settings".
      ;;--------------------------------------------------------------
      ;; `completing-read', not `read-from-minibuffer': that is the point
      ;; of this function in Emacs - it is `completing-read' with a file
      ;; name table and a file name history, and everything else about it
      ;; (what RET does, what the candidates are) is that function's.
      ;;
      ;; MUSTMATCH is passed through to `completing-read' as Emacs passes
      ;; it. A name that does not exist is allowed when it is nil, which
      ;; is how a file is created; `confirm', which is what
      ;; `confirm-nonexistent-file-or-buffer' answers, asks first.
      ;;
      ;; `minibuffer-completing-file-name' is what tells
      ;; `completing-read' to layer the file-name keymap over the
      ;; completion map, and that map's whole job is to take SPC away
      ;; from `minibuffer-complete-word' - a file name may have a space
      ;; in it, and a space must insert one.
      ;;
      ;; The answer is put through `expand-file-name' against DIR. Emacs
      ;; says of its own return that "the return value is not
      ;; expanded---you must call `expand-file-name' yourself", and every
      ;; caller here wants the expanded name, so it is done here; with
      ;; `insert-default-directory' the minibuffer holds an absolute name
      ;; already and this changes nothing.
      ;;--------------------------------------------------------------
      (let* ((dir (let ((d (or (list-ref-or rest 0 #f) (default-directory))))
                    ;; Emacs's own two lines here: `(unless dir (setq dir (or
                    ;; default-directory "~/")))' - which the `or' above is -
                    ;; and `(unless (file-name-absolute-p dir) (setq dir
                    ;; (expand-file-name dir)))', which this is.
                    (if (file-name-absolute-p d) d (expand-file-name d))))
             (named-default
              ;; "If DEFAULT-FILENAME is a list of strings, the first
              ;; string is the default" - the docstring's own rule.
              ;; `dired-mark-read-file-name` passes `dired-dwim-target-defaults`'s
              ;; whole list here.
              (let ((d (list-ref-or rest 1 #f)))
                (if (pair? d) (car d) d)))
             (mustmatch (list-ref-or rest 2 #f))
             (initial (list-ref-or rest 3 #f))
             (predicate (list-ref-or rest 4 #f))
             (default-filename
              (or named-default
                  (cond ((not initial) (buffer-file-name (current-buffer)))
                        ((string=? "" initial) dir)
                        (else (expand-file-name initial dir)))))
             ;; **"If dir starts with user's homedir, change that to ~"**
             ;; (minibuffer.el:4085), and the same for the default. This is
             ;; where the `C-x C-f' prompt gets its `~': the directory is
             ;; put *in* the minibuffer here, so abbreviating it is what
             ;; the user sees, and `expand-file-name' below turns it back
             ;; into a path (it expands a leading `~').
             (dir (abbreviate-file-name dir))
             (default-filename (and default-filename
                                    (abbreviate-file-name default-filename)))
             ;; What is inserted, and where point is left in it: the
             ;; directory, then INITIAL, with point at the directory's
             ;; own length - Emacs's `insdef', whose cdr is that length
             ;; (minibuffer.el:4096).
             ;; `minibuffer-maybe-quote-filename` protects a name that
             ;; `substitute-in-file-name` would otherwise re-root - a
             ;; `$` becomes `$$`, and a `/~` gets the `/:` quote - and
             ;; the point position is the *quoted* directory's length,
             ;; as Emacs computes it.
             (insdef
              (cond ((and (*insert-default-directory*) (string? dir))
                     (if initial
                         (cons (minibuffer-maybe-quote-filename
                                (string-append dir initial))
                               (string-length
                                (minibuffer-maybe-quote-filename dir)))
                         (minibuffer-maybe-quote-filename dir)))
                    (initial (cons (minibuffer-maybe-quote-filename initial)
                                   0))
                    (else #f))))
        (let ((val
               (if (or (not (next-read-file-uses-dialog-p))
                       ;; "Graphical file dialogs can't handle remote
                       ;; files (Bug#99)."
                       (file-remote-p dir))
                   (parameterize ((*minibuffer-completing-file-name* #t))
                     (completing-read prompt completion-file-name-table
                                      (or predicate file-exists-p)
                                      ;; "User-supplied MUSTMATCH expects
                                      ;; an unquoted filename"
                                      ;; (`minibuffer.el:4106`).
                                      (if (procedure? mustmatch)
                                          (lambda (input)
                                            (mustmatch
                                             (substitute-in-file-name input)))
                                          mustmatch)
                                      insdef
                                      file-name-history
                                      default-filename))
                   ;; `read-file-name-default`'s dialog branch
                   ;; (`minibuffer.el:4148-4172`), line for line.
                   (let ((file (file-name-nondirectory-part dir))
                         (dialog-mustmatch
                          ;; "When using a dialog, revert to nil and
                          ;; non-nil interpretation of mustmatch. confirm
                          ;; options need to be interpreted as nil,
                          ;; otherwise it is impossible to create new
                          ;; files using dialogs with the default
                          ;; settings."
                          (not (memq mustmatch
                                     (list #f 'confirm
                                           'confirm-after-completion)))))
                     ;; "If DEFAULT-FILENAME not supplied and DIR
                     ;; contains a file name, split it."
                     (when (and (not default-filename)
                                (not (= 0 (string-length file))))
                       (set! default-filename file)
                       (set! dir (file-name-directory-part dir)))
                     (when default-filename
                       (set! default-filename
                             (expand-file-name
                              (if (pair? default-filename)
                                  (car default-filename)
                                  default-filename)
                              dir)))
                     (let ((picked
                            (x-file-dialog
                             (frame-output (selected-frame))
                             prompt dir default-filename
                             dialog-mustmatch
                             (eq? predicate file-directory-p))))
                       ;; `(setq add-to-history t)` in Emacs is the
                       ;; history write `completing-read` does for the
                       ;; other branch, and the entry is the *quoted*
                       ;; name (`minibuffer.el:4199`), which is what
                       ;; keeps a path holding `$` from being substituted
                       ;; the next time it is offered.
                       (when picked
                         (set!history-entries
                          file-name-history
                          (add-to-history
                           (history-entries file-name-history)
                           (minibuffer-maybe-quote-filename picked))))
                       picked)))))
          ;; "(unless val (error "No file name specified"))" - which
          ;; cannot happen in the dialog branch, because a cancelled
          ;; dialog signals quit inside `x-file-dialog` as the C's
          ;; `quit ()` does.
          (unless val (error "No file name specified"))
          ;; The answer goes through `substitute-in-file-name' *before*
          ;; it is expanded, which is what `read-file-name-default' does
          ;; at its exit (minibuffer.el:4192). That call is where a
          ;; typed name is re-rooted: `substitute-in-file-name' discards
          ;; everything up to a `//' (or a `/~', or a `$VAR' that
          ;; expands to an absolute name), so `C-x C-f /tmp//x' visits
          ;; `/x' - and `/tmp//x' is `/tmp/x' only to `expand-file-name',
          ;; which is what this used to give it to. Emacs runs the two in
          ;; this order for the whole file-name-reading path; leaving the
          ;; first out made every `//' in a typed name mean "a doubled
          ;; separator" instead of "the root".
          (expand-file-name (substitute-in-file-name val) dir))))

    ;;----------------------------------------------------------------
    ;; Final newlines
    ;;
    ;; GNU Emacs's `require-final-newline', and the rule it drives in
    ;; `basic-save-buffer-1' and `after-find-file': a buffer that does
    ;; not end in a line break is given one, on saving or on visiting,
    ;; when this says so. Emacs's own default value is nil, but
    ;; `mode-require-final-newline' is t and the file-visiting major
    ;; modes set the buffer's value from it, so what a file buffer
    ;; actually gets is t - which is why saving a file that lacked a
    ;; final line break adds one, in Emacs and here.
    ;;
    ;; t           add it when the buffer is saved
    ;; visit       add it when the file is visited
    ;; visit-save  add it at both times
    ;; any other   ask whether to add it, when saving
    ;; #f          never add one

    (define directory-listing-before-filename-regexp
      ;; GNU Emacs's `directory-listing-before-filename-regexp'
      ;; (files.el:8250): "Regular expression to match up to the file name
      ;; in a directory listing. The default value is designed to
      ;; recognize dates and times regardless of the language."
      ;;
      ;; The C builds it out of named pieces in one `let*', and the names
      ;; are kept. `HH:MM' is a legal Scheme identifier, `:' being a
      ;; special initial, so it stays as Emacs spells it.
      ;;
      ;; The `\0' and `\177' of `[^\0-\177]' are NUL and DEL. That range
      ;; cannot survive this tree's regexp translation, and what that
      ;; costs is measured in `(schemacs search)'s `%without-nul'
      ;; - nothing, on the line shapes a listing has.
      ;;
      ;; **They are built from the characters, not written as escapes,
      ;; because Guile's two readers do not agree about `\x..;' and one
      ;; of them is wrong silently.** Measured, same source text:
      ;;
      ;;              default reader        --r7rs
      ;;   "\x00;\x7f;"   (0 59 127 59)        (0 127)
      ;;   "\x0;\x7f;"    error, one digit     (0 127)
      ;;   "\x00-\x7f"    (0 45 127)           error, `;' required
      ;;
      ;; The default reader takes `\x00' as exactly two hex digits and
      ;; then treats the `;' as an ordinary character, so writing
      ;; `\x00;' there does not *fail* - it produces a different
      ;; character class, `[^' NUL `;' `-' DEL `;' `]', where `;' to DEL
      ;; has become a range. A tree that reads this file with the wrong
      ;; reader gets a subtly different `diary-date-forms' rather than an
      ;; error. `(integer->char 0)' is a value, not an escape, so no
      ;; reader has an opinion about it.
      ;;
      ;; This was the tree's second reason to need `--r7rs', after
      ;; `select.sld''s symbol - see the note there, and
      ;; `tools/syntax-check.scm', which re-execs itself with the flag
      ;; because of the pair.
      ;;--------------------------------------------------------------
      (let* ((nul (string (integer->char 0)))
             (del (string (integer->char 127)))
             (l (string-append "\\([A-Za-z]\\|[^" nul "-" del "]\\)"))
             (l-or-quote (string-append "\\([A-Za-z']\\|[^" nul "-" del "]\\)"))
             (month (string-append l-or-quote l-or-quote "+\\.?"))
             (s " ")
             (yyyy "[0-9][0-9][0-9][0-9]")
             (dd "[ 0-3][0-9]")
             (HH:MM "[ 0-2][0-9][:.][0-5][0-9]")
             (seconds "[0-6][0-9]\\([.,][0-9]+\\)?")
             (zone "[-+][0-2][0-9][0-5][0-9]")
             (iso-mm-dd "[01][0-9]-[0-3][0-9]")
             (iso-time (string-append HH:MM "\\(:" seconds
                                      "\\( ?" zone "\\)?\\)?"))
             (iso (string-append "\\(\\(" yyyy "-\\)?" iso-mm-dd "[ T]" iso-time
                                 "\\|" yyyy "-" iso-mm-dd "\\)"))
             (western (string-append "\\(" month s "+" dd "\\|" dd "\\.?"
                                     s month "\\)"
                                     s "+"
                                     "\\(" HH:MM "\\|" yyyy "\\)"))
             (western-comma (string-append month s "+" dd "," s "+" yyyy))
             (DD-MMM-YYYY (string-append dd "-" month "-" yyyy s HH:MM))
             ;; "Japanese MS-Windows ls-lisp has one-digit months, and
             ;; omits the Kanji characters after month and day-of-month.
             ;; On Mac OS X 10.3, the date format in East Asian locales is
             ;; day-of-month digits followed by month digits."
             (mm "[ 0-1]?[0-9]")
             (east-asian
              (string-append "\\(" mm l "?" s dd l "?" s "+"
                             "\\|" dd s mm s "+" "\\)"
                             "\\(" HH:MM "\\|" yyyy l "?" "\\)")))
        (string-append "\\([0-9][BkKMGTPEZYRQ]? " iso
                       "\\|.*[0-9][BkKMGTPEZYRQ]? "
                       "\\(" western "\\|" western-comma
                       "\\|" DD-MMM-YYYY "\\|" east-asian "\\)"
                       "\\) +")))

    (define (read-directory-name prompt . rest)
      ;; GNU Emacs's `read-directory-name' (files.el:884): "Read directory
      ;; name, prompting with PROMPT and completing in directory DIR. The
      ;; return value is not expanded - you must call `expand-file-name'
      ;; yourself."
      ;;
      ;; "It is `read-file-name' with `file-directory-p' as the completion
      ;; predicate and with DIR as the default" - the predicate is the
      ;; sixth argument, `read-file-name`'s (Emacs passes `#'file-directory-p`,
      ;; which is this tree's procedure of that name).
      ;;--------------------------------------------------------------
      (let* ((dir (or (list-ref-or rest 0 #f) (default-directory)))
             (default-dirname (list-ref-or rest 1 #f))
             (mustmatch (list-ref-or rest 2 #f))
             (initial (list-ref-or rest 3 #f)))
        (read-file-name prompt dir
                        (or default-dirname
                            (if initial
                                (expand-file-name initial dir)
                                dir))
                        mustmatch initial file-directory-p)))

    (define-custom *require-final-newline* #f
      "Whether to add a newline automatically at the end of the file.

A value of t means do this only when the file is about to be saved.
A value of `visit' means do this right after the file is visited.
A value of `visit-save' means do it at both of those times.
Any other non-nil value means ask user whether to add a newline, when saving.
A value of nil means don't add newlines.

Certain major modes set this locally to the value obtained
from `mode-require-final-newline'.

This variable is heeded only when visiting files (or saving
buffers into files they visit).  Writing data to the file system
with `write-region' and the like is not influenced by this variable."
      :type '(choice (const :tag "When visiting" visit) (const :tag "When saving" t) (const :tag "When visiting or saving" visit-save) (const :tag "Don't add newlines" nil) (other :tag "Ask each time" ask)) :group 'editing-basics)

    (define-custom *mode-require-final-newline* #t
      "Whether to add a newline at end of file, in certain major modes.
Those modes set `require-final-newline' to this value when you enable them.
They do so because they are often used for files that are supposed
to end in newlines, and the question is how to arrange that.

A value of t means do this only when the file is about to be saved.
A value of `visit' means do this right after the file is visited.
A value of `visit-save' means do it at both of those times.
Any other non-nil value means ask user whether to add a newline, when saving.

A value of nil means do not add newlines.  That is a risky choice in this
variable since this value is used for modes for files that ought to have
final newlines.  So if you set this to nil, you must explicitly check and
add a final newline, whenever you save a file that really needs one."
      :type '(choice (const :tag "When visiting" visit) (const :tag "When saving" t) (const :tag "When visiting or saving" visit-save) (const :tag "Don't add newlines" nil) (other :tag "Ask each time" ask)) :group 'editing-basics :version "22.1")
    ;; ^ GNU Emacs's `mode-require-final-newline' (files.el:3468): "Whether
    ;; to add a final newline when saving files, distinguished from
    ;; `require-final-newline'. The value is the same as for
    ;; `require-final-newline', except that t also means to check for the
    ;; final newline when visiting a file. ... The major mode of a buffer
    ;; sets `require-final-newline' from this." It lived in this
    ;; library's header note as a departure until the major modes landed:
    ;; `*require-final-newline*' was t here so that every buffer got the
    ;; final newline Emacs gives a *file-visiting* buffer, where Emacs's
    ;; own global value is nil and the mode copies this in.

    (define (require-final-newline)
      ;; GNU Emacs's `require-final-newline': a buffer-local variable, so
      ;; a mode that sets it affects its own buffers. Read the way
      ;; dired.sld reads its own.
      ;;--------------------------------------------------------------
      (buffer-local-value (current-buffer) 'require-final-newline
                          (*require-final-newline*)))

    (define (buffer-ends-with-newline? ed)
      ;; Whether the last character of the buffer is a line break. False
      ;; for an empty buffer, which Emacs treats as needing nothing.
      ;;--------------------------------------------------------------
      (let ((max (buffer-z ed)))
        (and (< (buffer-beg ed) max)
             (char=? (fetch-char ed (- max 1)) #\newline))))

    (define (add-line-break-at-end! ed)
      ;; Append a line break to the buffer, leaving the cursor where it
      ;; was, as Emacs wraps this insertion in a `save-excursion'. The
      ;; insert is the engine's own, so the undo list and any markers
      ;; follow it, exactly as they would for a line break typed at the
      ;; end.
      ;;--------------------------------------------------------------
      (with-current-buffer ed
        (save-excursion
          ;; `point-max', not the character count: positions are one-based
          ;; and `point-max' is one past the last character, which is where
          ;; a break appended to the buffer goes. The count is one short of
          ;; it, which put the break before the last character.
          (goto-char (point-max))
          (insert #\newline))))

    (define (y-or-n-p prompt)
      ;; GNU Emacs's `y-or-n-p': a question one key answers, unlike
      ;; `yes-or-no-p', which wants the whole word. Emacs reads the key
      ;; itself; here it is read as a line whose first character is the
      ;; answer, the same deviation `read-char-from-minibuffer' has, so
      ;; "y", "yes", "n" and "no" all answer it.
      ;;--------------------------------------------------------------
      (let ((answer (read-char-from-minibuffer
                     (string-append prompt " (y or n) "))))
        (cond
         ((memv answer (list #\y #\Y #\space)) #t)
         (else #f))))

    (define (ensure-final-newline-on-save! ed)
      ;; Emacs's save-time rule: give the buffer a final line break, when
      ;; the variable says to, before it is written out. The buffer is
      ;; left holding what the file will hold, as in Emacs, which inserts
      ;; the line break into the buffer itself.
      ;;--------------------------------------------------------------
      (when (and (not (buffer-read-only? ed))
                 (< 0 (- (buffer-z ed) (buffer-beg ed)))
                 (not (buffer-ends-with-newline? ed)))
        (let ((value (require-final-newline)))
          (when (cond
                 ((eq? value #t) #t)
                 ((eq? value 'visit-save) #t)
                 ((not value) #f)
                 (else
                  (y-or-n-p (string-append "Buffer "
                                           (or (text-editor-buffer-name ed)
                                               "*scratch*")
                                           " does not end in newline.  Add one? "))))
            (add-line-break-at-end! ed)))))

    (define (ensure-final-newline-on-visit write-protected?)
      ;; Emacs's visit-time rule, from the end of `after-find-file'
      ;; (files.el:2947):
      ;;
      ;;   (and (memq require-final-newline '(visit visit-save))
      ;;        (> (point-max) (point-min))
      ;;        (/= (char-after (1- (point-max))) ?\n)
      ;;        (not (and (eq selective-display t)
      ;;                  (= (char-after (1- (point-max))) ?\r)))
      ;;        (not buffer-read-only)
      ;;        (save-excursion (goto-char (point-max))
      ;;                        (ignore-errors (insert "\n"))))
      ;;
      ;; **It runs after the major mode**, in the buffer, because the
      ;; mode is what sets `require-final-newline' from
      ;; `mode-require-final-newline'. It used to answer a *list of code
      ;; points* for `find-file-noselect' to insert, before the mode was
      ;; set - which read the global value before any mode had spoken.
      ;;
      ;; A file that cannot be written is visited read-only, and Emacs
      ;; does not add anything to a read-only buffer.
      ;;--------------------------------------------------------------
      (when (and (memq (require-final-newline) '(visit visit-save))
                 (not (buffer-ends-with-newline? (current-buffer)))
                 (< (buffer-beg (current-buffer)) (buffer-z (current-buffer)))
                 (not write-protected?))
        (save-excursion (add-line-break-at-end! (current-buffer)))))

    (define (note-file-read-only! frame)
      ;; Say so when the buffer's *file* cannot be written, in GNU Emacs's
      ;; words: `after-find-file''s "Note: file is write protected"
      ;; (`files.el:2940'), which Emacs says of a file that is not
      ;; writable - the buffer's read-only flag is a *consequence* of that
      ;; in Emacs (`:2920'), never the test.
      ;;
      ;; **The test here was the flag**, and it showed the moment a
      ;; read-only buffer that visits nothing was current: the startup
      ;; screen is read-only and fileless, and the front end's call to
      ;; this said "file is write protected" about it. `file-write-
      ;; protected?' is Emacs's own test - and the one `find-file-noselect'
      ;; already used to set the flag in the first place.
      ;;--------------------------------------------------------------
      (let ((file (buffer-file-name (frame-editor frame))))
        (when (and file (file-write-protected? file))
          (set!frame-message frame "Note: file is write protected"))))

    (define-custom find-file-wildcards #t
      "Non-nil means file-visiting commands should handle wildcards.
For example, if you specify `*.c', that would visit all the files
whose names match the pattern."
      :group 'files
      :version "20.4"
      :type 'boolean)
    ;; ^ GNU Emacs's `find-file-wildcards' (`files.el:2452'). A user
    ;; option, so the bare name, read by calling it.

    (define-custom find-file-visit-truename #f
      "Non-nil means visiting a file uses its truename as the visited-file name.
That is, the buffer visiting the file has the truename as the
value of `buffer-file-name'.  The truename of a file is found by
chasing all links both at the file level and at the levels of the
containing directories."
      :type 'boolean
      :group 'find-file)
    ;; ^ GNU Emacs's `find-file-visit-truename' (`files.el:191'): "Non-nil
    ;; means visiting a file uses its truename as the visited-file name."
    ;; A user option, so the bare name; read by calling it. Emacs's
    ;; sibling option `find-file-existing-other-name' (which
    ;; `find-file-noselect' reads) is not carried - nothing has needed
    ;; it yet.

    (define-custom *find-file-run-dired* #t
      "Non-nil means allow `find-file' to visit directories.
To visit the directory, `find-file' runs `find-directory-functions'."
      :type 'boolean :group 'find-file)
    ;; ^ GNU Emacs's `find-file-run-dired' (files.el:579): "Non-nil means
    ;; allow `find-file' to visit directories. To visit the directory,
    ;; `find-file' runs `find-directory-functions'." T, as in Emacs.

    (define-custom *find-directory-functions* '()
      "List of functions to try in sequence to visit a directory.
Each function is called with the directory name as the sole argument
and should return either a buffer or nil."
      :type '(hook :options (cvs-dired-noselect dired-noselect)) :group 'find-file)
    ;; ^ GNU Emacs's `find-directory-functions' (files.el:585): "List of
    ;; functions to try in sequence to visit a directory. Each function is
    ;; called with the directory name as the sole argument and should
    ;; return either a buffer or nil."
    ;;
    ;; The C's value is `(cvs-dired-noselect dired-noselect)' - the two
    ;; functions *named*, because an Elisp hook is a list of symbols. A
    ;; hook here is a list of procedures, so it cannot name a function in
    ;; a library that is built on this one: the list starts empty and
    ;; `dired.sld' adds `dired-noselect' to it at load. `cvs-dired-noselect'
    ;; is CVS's, which is not ported.

    (define (files--name-absolute-system-p file)
      ;; GNU Emacs's `files--name-absolute-system-p' (files.el:1522):
      ;; "Return non-nil if FILE is an absolute name to the operating
      ;; system. This is like `file-name-absolute-p', except that it
      ;; returns nil for names beginning with `~'."
      ;;--------------------------------------------------------------
      (and (file-name-absolute-p file)
           (not (char=? (string-ref file 0) #\~))))

    (define (files--splice-dirname-file dirname file)
      ;; GNU Emacs's `files--splice-dirname-file' (files.el:1586):
      ;; "Splice DIRNAME to FILE like the operating system would. If
      ;; FILE is relative, return DIRNAME concatenated to FILE.
      ;; Otherwise return FILE, quoted as needed if DIRNAME and FILE
      ;; have different file name handlers."
      ;;
      ;; "This function differs from `expand-file-name` in that DIRNAME
      ;; must be a directory name and leading `~` and `/:` are not
      ;; special in FILE."
      ;;--------------------------------------------------------------
      (let ((unquoted (if (files--name-absolute-system-p file)
                          file
                          (concat dirname file))))
        (if (eq? (find-file-name-handler dirname 'file-symlink-p)
                 (find-file-name-handler unquoted 'file-symlink-p))
            unquoted
            ;; The C's `(let (file-name-handler-alist) (file-name-quote
            ;; unquoted))': quote without consulting a handler.
            (parameterize ((*file-name-handler-alist* '()))
              (file-name-quote unquoted)))))

    (define (create-file-buffer filename)
      ;; GNU Emacs's `create-file-buffer' (`files.el:2323'): "Create a
      ;; suitably named buffer for visiting FILENAME, and return it.
      ;; FILENAME (sans directory) is used unchanged if that name is free;
      ;; otherwise the buffer is renamed according to
      ;; `uniquify-buffer-name-style' to get an unused name.
      ;;
      ;; Emacs treats buffers whose names begin with a space as internal
      ;; buffers. To avoid confusion when visiting a file whose name
      ;; begins with a space, this function prepends a \"|\" to the final
      ;; result if necessary."
      ;;--------------------------------------------------------------
      (let* ((lastname (file-name-nondirectory
                        (directory-file-name filename)))
             (lastname (if (string=? lastname "") ; FILENAME is a root directory
                           filename
                           lastname))
             (lastname (cond
                        ((not (and (uniquify-trailing-separator-flag)
                                   (file-directory-p filename)))
                         lastname)
                        ((eq? (uniquify-buffer-name-style) 'forward)
                         (file-name-as-directory lastname))
                        ((eq? (uniquify-buffer-name-style) 'reverse)
                         (concat (or (uniquify-separator) "\\") lastname))
                        (else lastname)))
             (basename (if (string-prefix-p " " lastname)
                           (concat "|" lastname)
                           lastname))
             (buf (generate-new-buffer basename)))
        (uniquify--create-file-buffer-advice buf filename basename)
        buf))

    (define (find-file-noselect path . rest)
      "Read file FILENAME into a buffer and return the buffer.
If a buffer exists visiting FILENAME, return that one.
Optional fourth argument WILDCARDS non-nil means do wildcard processing
and visit all the matching files.  When wildcards are actually used and
expanded, return a list of buffers visiting the various files."
      ;; GNU Emacs's `find-file-noselect' (`files.el:2602'), its wildcard
      ;; arm. The name is made absolute first, as the C does.
      (let ((path (expand-file-name path)))
        (let ((wildcards (and (pair? rest)
                              (pair? (cdr rest))
                              (pair? (cddr rest))
                              (car (cddr rest)))))
          (if (and wildcards (find-file-wildcards)
                   (not (file-name-quoted-p path))
                   (string-match "[[*?]" path))
              (let ((files (guard (e (#t (list path)))
                            (file-expand-wildcards path #t))))
                (if (null? files)
                    (find-file-noselect path)
                    (map (lambda (file) (find-file-noselect file)) files)))
              (%find-file-noselect-1 path)))))

    (define (%find-file-noselect-1 path)
      ;; Open a file into a text editor buffer and answer with it, the way
      ;; GNU Emacs's `find-file-noselect' visits a file: the line-break
      ;; convention is detected (CRLF, CR or LF), every carriage return is
      ;; decoded away so the buffer holds only line-feed breaks, and the
      ;; convention is recorded on the buffer - `buffer-file-coding-system'
      ;; - so saving can encode the breaks back. A file that cannot be
      ;; written is visited read-only, as Emacs does.
      ;;
      ;; The convention is the buffer's and not the caller's, which is why
      ;; nothing but the buffer comes back: Emacs's `find-file-noselect'
      ;; answers with the buffer too, and its caller has no second value to
      ;; pass on.
      ;;
      ;; A name that is not there yet is *not* an error: it is how a file
      ;; is created. Emacs visits an empty buffer for it, calls it
      ;; `buffer-file-name' so that saving writes it there, and says
      ;; "(New file)" - and this used to fail with an error reading a file
      ;; that was not there, so `C-x C-f newfile.txt' could not make one.
      ;;--------------------------------------------------------------
      ;; The name is made absolute first, which is the first thing Emacs's
      ;; `find-file-noselect' does - `(setq filename (abbreviate-file-name
      ;; (expand-file-name filename)))'. A name that arrives from
      ;; `read-file-name' is absolute already, but one that does not - a
      ;; file named on the command line, which startup.el visits by name -
      ;; is not, and everything below reads its *directory*: the buffer's
      ;; `default-directory' is set from it, so `C-x C-f' in a buffer
      ;; visiting `foo' prompted with nothing at all, the directory part
      ;; of a bare name being the empty string. Emacs's
      ;; `abbreviate-file-name' - which shortens a name under the home
      ;; directory - is not implemented; there is no home directory here
      ;; to shorten against.
      (let ((path (expand-file-name path)))
      (if (file-directory-p path)
          ;; "To visit the directory, `find-file' runs
          ;; `find-directory-functions'." The C passes the truename when
          ;; `find-file-visit-truename' - nil by default, and truenames
          ;; are not ported - and otherwise the name itself.
          ;;
          ;; Without this a directory was read as a file: the editor said
          ;; `find-file: error loading <dir>', and there was no way to
          ;; reach Dired by visiting a directory at all.
          (or (and (*find-file-run-dired*)
                   (run-hook-with-args-until-success
                    (*find-directory-functions*)
                    path))
              (error "%s is a directory" path))
      (or
       ;; a file already visited is one buffer, not two - and it is
       ;; returned as it stands: Emacs's `find-file-noselect' does not
       ;; read the file again either, and reading it into the buffer it
       ;; is already in would *append* a second copy to it.
       (find-buffer-visiting path)
       (let* ((new? (not (file-exists-p path)))
              ;; The file's *bytes*, read before anything is decoded: what
              ;; coding system to use is a question about them, and the
              ;; answer cannot come from text that has already been read
              ;; as something.
              (bytes (if new?
                         #vu8()
                         (call-with-port (open-input-file path #:encoding #f)
                           get-bytevector-all)))
              (coding (coding-system-for-file path bytes))
              ;; Named by `create-file-buffer` (`files.el:2796`), which
              ;; takes the file's base name and lets uniquify make it
              ;; unique - the old `get-buffer-create` of the bare base
              ;; name would hand the second file of a name the first
              ;; file's buffer.
              (ed (create-file-buffer path)))
        ;; Visiting a file leaves nothing to undo, as in GNU Emacs: what
        ;; is in the buffer is not an edit the user made. Re-enabling
        ;; undo discards what the load recorded.
        (text-editor-undo-disable! ed)
        (unless new?
          (with-current-buffer ed
            (insert-from-string (decode-coding-bytes bytes coding))))
        (text-editor-undo-enable! ed)
        ;; The echo area says what Emacs's `after-find-file' says about a
        ;; file that was not there.
        (when new? (set!frame-message (*current-frame*) "(New file)"))
        ;; ... and what is in the buffer is what is in the file, so
        ;; there is nothing to save yet.
        (with-current-buffer ed (set-buffer-modified-p #f))
        ;; A file that cannot be written is visited read-only, so that
        ;; the edits which could not be saved are refused in the first
        ;; place rather than at the end.
        (set!buffer-read-only ed (file-write-protected? path))
        (set!buffer-file-read-only ed (file-write-protected? path))
        ;; and the echo area says so, which the C does from
        ;; `after-find-file' - in `find-file-noselect', not in the command.
        ;; A frame is needed to say it in, and a script has none.
        (when (*current-frame*) (note-file-read-only! (*current-frame*)))
        ;; The buffer remembers the file it came from - GNU Emacs's
        ;; `buffer-file-name' - and the name it was given when it was made
        ;; (a visiting buffer keeps the name it already had, which is what
        ;; Emacs does when it finds the file already in a buffer).
        (set!text-editor-file-name ed path)
        ;; and the file's modification time is recorded against the
        ;; buffer, which is what makes "has the file moved since?" a
        ;; question with an answer, and what the `(t . TIME)' undo mark
        ;; holds. It is recorded *after* the file name because that is
        ;; what it reads the time from.
        ;;
        ;; **Emacs records it inside `insert_file_contents'**
        ;; (`fileio.c:5155'), which its `find-file-noselect' reaches
        ;; through `insert-file-contents-literally'. This function reads
        ;; the file itself instead, which is a departure that predates
        ;; this line, so the recording is made here. A file that is not
        ;; there records `NONEXISTENT_MODTIME_NSECS' - the C's
        ;; `time_error_value' (`fileio.c:3972') - which is why
        ;; `(visited-file-modtime)' answers -1 for a buffer visiting a
        ;; file that has not been written yet.
        (with-current-buffer ed (set-visited-file-modtime (if new? -1 #f)))
        ;; and the coding system it was read with, which is the buffer's
        ;; rather than the frame's - so that this buffer saves the way it
        ;; was loaded however many other files have been visited since
        (set!buffer-file-coding-system ed coding)
        ;; and it is the coding system that was *used*, which Emacs
        ;; records separately because reading a file can resolve an
        ;; undecided one into a real choice that the buffer's variable was
        ;; never told about - GNU Emacs's `last-coding-system-used'.
        (unless new? (*last-coding-system-used* coding))
        ;; and the directory its file is in, which its relative file names
        ;; are relative to: GNU Emacs's `default-directory', buffer-local,
        ;; which `find-file-noselect' sets to the file's directory
        (set!buffer-default-directory ed (file-name-directory-part path))
        ;; and point starts at the beginning of what was read, which is
        ;; where GNU Emacs's `find-file-noselect' puts it - `point-min'.
        ;; It was `(text-editor-set-cursor ed 1 0)`, the engine's
        ;; invented line-and-column form; line 1 column 0 *is*
        ;; `point-min', so the plain position says it without the detour.
        (set-point ed (buffer-beg ed))
        ;; **GNU Emacs's `after-find-file' runs `normal-mode' and then
        ;; the visit-time final newline, in that order** - the mode is
        ;; what sets `require-final-newline' - and then the buffer is
        ;; marked unmodified. `normal-mode' is safe here because
        ;; `kill-all-local-variables' keeps the file name, the
        ;; directory and the coding system.
        (with-current-buffer ed (normal-mode #t))
        (with-current-buffer ed
          (ensure-final-newline-on-visit (file-write-protected? path)))
        ;; The C's last line of `after-find-file` (`files.el:3036`):
        ;; "Run the hook `find-file-hook`" - with the buffer current.
        (with-current-buffer ed (run-hooks (*find-file-hook*)))
        ed)))))

    (define *save-silently* (make-parameter #f))
    ;; ^ GNU Emacs's `save-silently' (files.el:830), nil by default: "If
    ;; non-nil, messages are suppressed when saving a file." It is read
    ;; by `files--message' below and by `basic-save-buffer'.

    (define (files--message format-string . args)
      ;; GNU Emacs's `files--message' (files.el:2538): "Like `message',
      ;; except sometimes don't show the message text. If the variable
      ;; `save-silently' is non-nil, the message will not be visible in
      ;; the echo area." The C is two statements - `(apply #'message
      ;; FORMAT ARGS)' and `(when save-silently (message nil))' - and
      ;; this is those two.
      ;;
      ;; FORMAT-STRING is `message''s, so it is an *Emacs* format
      ;; string: this used to hand the text to Guile's `format' instead,
      ;; which reads `~a' and prints a `%s' as itself - a departure that
      ;; made every `files--message' call site speak Guile rather than
      ;; Emacs. `pwd' below is the message that showed it.
      ;;--------------------------------------------------------------
      (apply message format-string args)
      (when (*save-silently*) (message #f)))

    ;;----------------------------------------------------------------
    ;; Reading a file into the buffer: `insert-file-contents'
    ;;------------------------------------------------------------------

    (define (insert-file-contents filename . args)
      ;; GNU Emacs's `insert-file-contents' (fileio.c:4057), the
      ;; primitive `insert-file' and `revert-buffer' rest on: "Insert
      ;; contents of file FILENAME after point." The optional VISIT
      ;; marks the buffer as visiting the file - and unmodified, which
      ;; is what a visit means - and REPLACE, when true, replaces the
      ;; buffer's whole contents instead of adding to them - the C's
      ;; replace-the-accessible-portion, which keeps markers either
      ;; side of what it changes. What is inserted is the file's text
      ;; decoded by the coding system the file declares, as
      ;; `find-file-noselect''s reading is; the buffer's
      ;; `buffer-file-coding-system' is not touched - the C sets it
      ;; through `after-insert-file-set-coding', which the visit-time
      ;; callers do. The answer is `(FILENAME SIZE)' - the C's, which
      ;; `insert-file-1' takes the second of.
      ;;
      ;; **FILENAME is expanded first**, as the C's `insert_file_contents'
      ;; does with `Fexpand_file_name (args[0], Qnil)`. Guile's
      ;; `open-input-file` expands nothing, so without it a name like
      ;; `~/.config/schemacs/transient/values.el` - which
      ;; `locate-user-emacs-file` answers, abbreviated, as in Emacs - was
      ;; handed to the OS as a literal directory named `~` and raised
      ;; "No such file or directory". Measured against Emacs:
      ;; `(insert-file-contents "~/nonexistent")` names
      ;; `/home/chris/nonexistent` in its error.
      ;;--------------------------------------------------------------
      (let* ((filename (expand-file-name filename))
             (visit (and (pair? args) (car args)))
             ;; Emacs's argument list is (FILENAME &optional VISIT BEG END
             ;; REPLACE); the port had read REPLACE out of BEG's slot.
             ;; BEG and END are 0-based *byte* offsets into the file
             ;; (measured: `(insert-file-contents FILE nil 1 3)' inserts
             ;; the second and third bytes), and VISIT admits neither.
             (beg (and (pair? args) (pair? (cdr args)) (cadr args)))
             (end (and (pair? args) (pair? (cdr args)) (pair? (cddr args))
                       (caddr args)))
             (replace (and (pair? args) (pair? (cdr args)) (pair? (cddr args))
                           (pair? (cdddr args)) (cadddr args))))
        (let ((handler (find-file-name-handler filename
                                               'insert-file-contents)))
          (if handler
              (handler 'insert-file-contents filename visit beg end replace)
              (let* ((bytes (call-with-port
                                 (open-input-file filename #:encoding #f)
                      get-bytevector-all))
             (bytes (begin
                      (when (and visit (or beg end))
                        (error "Attempt to visit less than an entire file"))
                      (for-each (lambda (x)
                                  (unless (and (integer? x) (<= 0 x))
                                    (error "Wrong type argument: file-offset, ~a" x)))
                                (list (or beg 0) (or end (bytevector-length bytes))))
                      (when (> (or beg 0) (or end (bytevector-length bytes)))
                        (error "Invalid file offset"))
                      (if (or beg end)
                          ;; `bytevector-copy` here is R6RS's and takes
                          ;; no range; the copy is the explicit one.
                          ;; END is clipped to the file's size as the C
                          ;; clips it (a maxlen past EOF is not an
                          ;; error; `insert-file-contents-literally'
                          ;; passes 256 for a small script).
                          (let* ((from (min (or beg 0) (bytevector-length bytes)))
                                 (to (min (or end (bytevector-length bytes))
                                          (bytevector-length bytes)))
                                 (out (make-bytevector (max 0 (- to from)) 0)))
                            ;; `(scheme base)`'s `bytevector-copy!` is
                            ;; R7RS's: destination first, then its
                            ;; offset, then the source and its range.
                            (bytevector-copy! out 0 bytes from to)
                            out)
                          bytes)))
             (coding (coding-system-for-file filename bytes))
             (decoded (decode-coding-bytes bytes coding))
             (ed (current-buffer))
             (entry-point (with-current-buffer ed (point))))
        (if visit
            (let ((insert-start #f))
              ;; `fileio.c:4904': `if (NILP (visit) && total > 0)
              ;; prepare_to_modify_buffer (...)' - a VISIT does no
              ;; preparation (no before-change hooks, no file locking,
              ;; no deactivate-mark), though the caches are still
              ;; invalidated.  The C still signals after-change when
              ;; REPLACE is non-nil (a revert).
              (parameterize ((*inhibit-modification-hooks* #t))
                (when replace
                  (erase-buffer)
                  ;; the whole buffer is the file's: the coding system is
                  ;; the file's again, as `revert-buffer-insert-file-
                  ;; contents' makes of it
                  (set!buffer-file-coding-system ed coding))
                (set! insert-start (with-current-buffer ed (point)))
                (with-current-buffer ed (insert-from-string decoded)))
              (when replace
                (with-current-buffer ed
                  (signal-after-change insert-start 0 (length decoded)))))
            (begin
              (when replace
                (erase-buffer)
                ;; the whole buffer is the file's: the coding system is
                ;; the file's again, as `revert-buffer-insert-file-
                ;; contents' makes of it
                (set!buffer-file-coding-system ed coding))
              (with-current-buffer ed (insert-from-string decoded))))
        ;; **The C reads the file into the gap at point and never moves
        ;; point**, so point is left *before* the inserted text -
        ;; measured on Emacs 31.1: `(insert-file-contents FILE)` at
        ;; point 3 leaves point 3, and a visit into an empty buffer
        ;; leaves point 1. This port inserted from a string, whose
        ;; insertion moves point to the end; restoring the entry point
        ;; is the C's rule. The REPLACE path is left alone: the C's
        ;; point there follows its common-prefix replacement (a
        ;; departure recorded in DEPARTURES.md).
        (unless replace
          (with-current-buffer ed (goto-char entry-point)))
        ;; the visit: the buffer is what the file is now, so there is
        ;; nothing in it the file does not have
        (when visit
          (with-current-buffer ed
            ;; The C's visit branch does two more things here
            ;; (`fileio.c:5152-5160'): it makes the buffer visit the file
            ;; it has just read - `bset_filename (current_buffer,
            ;; orig_filename)' - and it records the file's modification
            ;; time beside it. Both matter for what reaches this, which
            ;; is a revert: a revert that left the old time recorded
            ;; would believe the file had moved again the moment the
            ;; buffer was next changed, and every `(t . TIME)' mark older
            ;; than it would be treated as stale.
            (set!buffer-file-name ed filename)
            (set-visited-file-modtime)
            (set-buffer-modified-p #f)))
        (list filename (length decoded)))))))

    (define (insert-file-contents-literally filename . args)
      ;; GNU Emacs's `insert-file-contents-literally' (`files.el:2865'):
      ;; like `insert-file-contents', but reading literally -
      ;; `coding-system-for-read' and `coding-system-for-write' bound
      ;; to `no-conversion'.  The format-alist, after-insert-file-
      ;; functions and file-name-handler guards have nothing to bind
      ;; here (none is carried).
      (parameterize ((*coding-system-for-read* 'no-conversion)
                     (*coding-system-for-write* 'no-conversion))
        (apply insert-file-contents filename args)))

    (define (insert-file-1 filename insert-func)
      ;; GNU Emacs's `insert-file-1' (files.el:2836): the common shape
      ;; of `insert-file' and `insert-file-literally' - "a directory is
      ;; not a file to open" - and the note about a file already
      ;; visited and modified elsewhere.
      ;;--------------------------------------------------------------
      (when (directory-path? filename)
        (error "Opening input file: Is a directory" filename))
      (let* ((result (insert-func filename))
             (size (cadr result)))
        ;; Emacs's insert-file-1: `(push-mark (+ (point) (car (cdr tem))))'
        ;; - one argument, which leaves "Mark set" to show.
        (push-mark (+ (point) size))
        (let ((buffer
               (find-buffer-visiting
                (expand-file-name filename))))
          (when (and buffer (buffer-modified-p buffer))
            ;; the C's `(message "File %s already visited and modified in
            ;; buffer %s" ...)' - `message', not `files--message'
            (message
             "File %s already visited and modified in buffer %s"
             filename (buffer-name buffer))))))

    (define-command (insert-file filename)
      ;; GNU Emacs's `insert-file' (files.el:6627): "Insert contents of
      ;; file FILENAME into buffer after point. Set mark after the
      ;; inserted text." The `*' of the interactive spec is the
      ;; read-only check, made first.
      "Insert contents of file FILENAME into buffer after point.
Set mark after the inserted text."
      (interactive (list (read-file-name "Insert file: ")))
      (barf-if-buffer-read-only)
      (insert-file-1 filename
                     (lambda (name) (insert-file-contents name))))

    ;; `*confirm-nonexistent-file-or-buffer*' and
    ;; `confirm-nonexistent-file-or-buffer' are `files.el`'s (`:1898' and
    ;; `:1914') and live in `(schemacs minibuffer)' here, because
    ;; `read-buffer-to-switch' passes them and that function can only be
    ;; there; they are imported above, as `completing-read' is.

    ;;----------------------------------------------------------------
    ;; The other ways to visit a file
    ;;------------------------------------------------------------------

    (define (find-file--read-only mode filename wildcards)
      ;; GNU Emacs's `find-file--read-only' (files.el:2084): the shape
      ;; `find-file-read-only' and its window variants share - visit,
      ;; then turn read-only on. WILDCARDS are not ported; the buffer
      ;; is visited by the MODE given.
      ;;--------------------------------------------------------------
      (unless (file-exists-p filename)
        (error "~a does not exist" filename))
      (mode filename)
      ;; Emacs turns the flag on through `read-only-mode', not with
      ;; `setq buffer-read-only' - so `view-read-only' is honoured here
      ;; too, and `read-only-mode--state' is recorded.
      (with-current-buffer (current-buffer)
        (read-only-mode 1)))

    (define-command (find-file-read-only filename)
      ;; GNU Emacs's `find-file-read-only' (files.el:2095): "Edit file
      ;; FILENAME but don't allow changes. Like `find-file', but marks
      ;; buffer as read-only. Use `read-only-mode' to permit editing."
      "Edit file FILENAME but don't allow changes.
Like \\[find-file], but marks buffer as read-only.
Use \\[read-only-mode] to permit editing."
      (interactive (list (read-file-name "Find file read-only: ")))
      (find-file--read-only
       (lambda (name)
         (find-file name)
         (set!buffer-read-only (current-buffer) #t))
       filename #f))

    (define-command (find-file-other-window filename)
      ;; GNU Emacs's `find-file-other-window' (files.el:2003): "Edit
      ;; file FILENAME, in another window" - the same prompt, the
      ;; visit, and the buffer shown in the other window, which is
      ;; `switch-to-buffer-other-window''s work.
      "Edit file FILENAME, in another window."
      (interactive (list (read-file-name "Find file in other window: ")))
      (switch-to-buffer-other-window (find-file-noselect filename))
      (note-file-read-only! (*current-frame*))
      filename)

    (define-command (find-file-other-frame filename)
      ;; GNU Emacs's `find-file-other-frame' (files.el:2097): "Edit file
      ;; FILENAME, in another frame." - the same prompt and visit as
      ;; `find-file-other-window', with the buffer shown on another
      ;; frame (`switch-to-buffer-other-frame''s work).
      "Edit file FILENAME, in another frame."
      (interactive (list (read-file-name "Find file in other frame: ")))
      (switch-to-buffer-other-frame (find-file-noselect filename))
      (note-file-read-only! (*current-frame*))
      filename)

    (define-command (find-alternate-file filename)
      ;; GNU Emacs's `find-alternate-file' (files.el:2171): "Find file
      ;; FILENAME, select its buffer, kill previous buffer." The C's
      ;; way survives a failed visit: the old buffer is renamed `**lose**'
      ;; first, its file variables cleared, the new one visited, and on
      ;; failure the names are put back - an unwind-protect, which is
      ;; the dynamic-wind here. No indirect buffers, no wildcards, no
      ;; dired-directory (none of that is ported).
      "Find file FILENAME, select its buffer, kill previous buffer.
If the current buffer now contains an empty file that you just visited
\(presumably by mistake), use this command to visit the file you really want."
      ;; The C's interactive: the visited file's directory, its own name
      ;; as the read's INITIAL, and `confirm-nonexistent-file-or-buffer'
      ;; as the read's MUSTMATCH. The directory and the name are put in
      ;; the minibuffer with point at the start of the name, so the
      ;; command offers the file being visited for editing rather than
      ;; making the whole name be typed again. The C's `t' beside the
      ;; name is WILDCARDS, which this tree does not port.
      (interactive
       (let* ((file (buffer-file-name (current-buffer)))
              (name (and file (file-name-nondirectory-part file)))
              (dir (and file (file-name-directory-part file))))
         (list (read-file-name "Find alternate file: " dir #f
                               (confirm-nonexistent-file-or-buffer) name))))
      (unless (let loop ((rest (*kill-buffer-query-functions*)))
                (or (null? rest)
                    (and ((car rest)) (loop (cdr rest)))))
        (error "Aborted"))
      (when (and (buffer-modified-p (current-buffer))
                 (buffer-file-name (current-buffer))
                 (not (yes-or-no-p
                       (format #f "Kill and replace buffer `~a' without saving it? "
                               (buffer-name (current-buffer))))))
        (error "Aborted"))
      (let* ((obuf (current-buffer))
             (ofile (buffer-file-name obuf))
             (oname (buffer-name obuf)))
        ;; the kill-buffer hook the C runs here - the query functions
        ;; have been asked already; the buffer-local hook value is not
        ;; ported (no hooks yet)
        (when (get-buffer-create " **lose**")
          (%kill-buffer " **lose**"))
        (rename-buffer " **lose**")
        (unlock-buffer)
        (set!buffer-file-name obuf #f)
        (let ((newbuf
               (dynamic-wind
                 (lambda () #f)
                 (lambda ()
                   (let ((newbuf (find-file-noselect filename)))
                     (switch-to-buffer newbuf)
                     newbuf))
                 (lambda ()
                   ;; on failure the old buffer is put back, as the
                   ;; C's unwind-protect does
                   (unless (eq? (current-buffer) obuf)
                     #f)))))
          (unless (eq? (current-buffer) obuf)
            (let ((*kill-buffer-query-functions* '()))
              (%kill-buffer obuf)))
          newbuf)))

    ;;----------------------------------------------------------------
    ;; `revert-buffer'
    ;;------------------------------------------------------------------

    (define *before-revert-hook* (make-parameter '()))
    ;; ^ GNU Emacs's `before-revert-hook' (`files.el:7207`): "Normal hook
    ;; for `revert-buffer' to run before reverting. The function
    ;; `revert-buffer--default' runs this."
    (define *after-revert-hook* (make-parameter '()))
    ;; ^ GNU Emacs's `after-revert-hook' (`files.el:7212`): "Normal hook
    ;; for `revert-buffer' to run after reverting."
    ;;
    ;; Both are `files.el`'s `defvar`s and both are run by
    ;; `revert-buffer--default`; nor did the port run them. Auto-Revert
    ;; Tail Mode runs them around its append (`auto-revert-tail-handler`).

    ;; GNU Emacs's `revert-buffer-restore-functions` (`files.el:7232`):
    ;; functions called before reverting, each answering a restorer
    ;; lambda run after the revert. It is a defvar (not a defcustom),
    ;; used as a hook; a parameter here, with buffer-local additions via
    ;; `add-hook`'s LOCAL arm (the xref buffer adds its restore-point
    ;; function).
    (define *revert-buffer-restore-functions* (make-parameter '()))

    (define (revert-buffer-restore-read-only)
      "Preserve read-only state for `revert-buffer'."
      ;; Emacs's `(and (boundp 'read-only-mode--state) (list
      ;; read-only-mode--state))': here the state lives in a buffer local
      ;; slot set by `read-only-mode`, so presence is `local-variable-p`
      ;; (a #f state is still present).
      (let ((present (local-variable-p 'read-only-mode--state
                                       (current-buffer)))
            (state (buffer-local-value (current-buffer)
                                       'read-only-mode--state)))
        (if present
            (lambda ()
              (set!buffer-read-only (current-buffer) state)
              (set-buffer-local-value! (current-buffer)
                                       'read-only-mode--state state))
            #f)))
    (*revert-buffer-restore-functions*
     (list revert-buffer-restore-read-only))
    ;; ^ set after the function definition: a parameter's initial value
    ;; would otherwise be evaluated before the procedure exists.

    (define (revert-buffer--default ignore-auto noconfirm)
      ;; GNU Emacs's `revert-buffer--default' (files.el:7199): "Default
      ;; function for `revert-buffer'. The function returns non-nil if
      ;; it reverts the buffer, and signals an error if the buffer is
      ;; not associated with a file." The auto-save questions are not
      ;; ported (no auto-saving here); the confirmations are the C's
      ;; exact ones - a buffer that was edited is asked about, and so
      ;; is one that was not (`revert-without-query' is nil by
      ;; default, so the catch branch reduces to the question).
      ;;--------------------------------------------------------------
      (let ((file-name (buffer-file-name (current-buffer))))
        (cond
         ((not file-name)
          (error "Buffer does not seem to be associated with any file"))
         ((not (file-exists-p file-name))
          (error "Cannot revert nonexistent file ~a" file-name))
         ((not (file-writable-p file-name))
          ;; the C's test is `file-readable-p'; a file that cannot be
          ;; read cannot be reverted either, and the message is the
          ;; unreadable one
          (error "File ~a no longer readable!" file-name))
         ((or noconfirm
              (yes-or-no-p
               ;; Emacs's `(if (buffer-modified-p) (format "Discard ...")
               ;; (format "Revert ..."))' - the two `format' calls are
               ;; separate there and separate here, which is also what
               ;; lets the compiler check both format strings.
               (if (buffer-modified-p (current-buffer))
                   (format #f "Discard edits and reread from ~a? " file-name)
                   (format #f "Revert buffer from file ~a? " file-name))))
          ;; the re-read: the buffer's text becomes the file's, its
          ;; name and the variables it visits with standing
          (let* ((ed (current-buffer))
                 (old-point (point)))
            (with-current-buffer ed
              ;; The C runs `before-revert-hook' here (`files.el:7353`).
              (run-hooks *before-revert-hook*)
              (set!buffer-read-only ed #f)
              ;; Emacs's `revert-buffer-insert-file-contents--default-function`
              ;; (`files.el:7422`) is `(insert-file-contents file-name
              ;; (not auto-save-p) nil nil 'if-regular)` - VISIT and
              ;; REPLACE, with BEG and END nil. The port had passed
              ;; REPLACE in BEG's slot, which the argument-list fix
              ;; (2026-12-05) turned into an error; this is the C's call.
              (insert-file-contents file-name #t #f #f 'if-regular)
              (goto-char (min old-point (point-max)))
              ;; the visit-time messages and the read-only note, as
              ;; `after-find-file' does
              (set!buffer-read-only ed (file-write-protected? file-name))
              (set!buffer-file-read-only ed (file-write-protected? file-name))
              ;; ...and `after-revert-hook' once the text is in
              ;; (`files.el:7382`).
              (run-hooks *after-revert-hook*)
              ;; "Note: file is write protected" goes to the echo area,
              ;; which a frame owns; a caller with no frame (a script, a
              ;; headless suite) has no echo area to say it in.
              (when (*current-frame*)
                (note-file-read-only! (*current-frame*))))
            #t)
          #t))))

    (define *revert-buffer-in-progress* (make-parameter #f))
    ;; ^ GNU Emacs's `revert-buffer-in-progress` (`files.el:7223`):
    ;; "Non-nil if a `revert-buffer' operation is in progress, nil
    ;; otherwise."  A parameter because `revert-buffer` binds it.

    (define (buffer-stale--default-function . rest)
      ;; GNU Emacs's `buffer-stale--default-function' (`files.el:7164'):
      ;; "Return non-nil if the current buffer is visiting a readable
      ;; file whose modification time does not match that of the
      ;; buffer." It ignores its argument.
      ;;--------------------------------------------------------------
      (and (buffer-file-name)
           (file-readable-p (buffer-file-name))
           (not (buffer-modified-p (current-buffer)))
           (not (verify-visited-file-modtime (current-buffer)))))

    ;; GNU Emacs's `buffer-stale-function' (`files.el:7178') is a plain
    ;; `defvar' whose value modes make buffer-local with `setq-local'
    ;; (`dired-mode' does). A global variable cannot carry that here, so
    ;; the global lives beside the tree's buffer-local accessor pair -
    ;; the `page-delimiter' shape, minus the defcustom (Emacs `defvar's
    ;; this one).
    (define *buffer-stale-function* buffer-stale--default-function)

    (define (buffer-stale-function)
      ;; The buffer's `buffer-stale-function', or the global default.
      ;;--------------------------------------------------------------
      (buffer-local-value (current-buffer) 'buffer-stale-function
                          *buffer-stale-function*))

    (define (set!buffer-stale-function value)
      (set-buffer-local-value! (current-buffer) 'buffer-stale-function value))

    ;; GNU Emacs's `buffer-auto-revert-by-notification' (`files.el:7193')
    ;; is a `defvar-local': whether a non-file buffer can be watched
    ;; through its directory.
    (define (buffer-auto-revert-by-notification)
      (buffer-local-value (current-buffer) 'buffer-auto-revert-by-notification
                          #f))

    (define (set!buffer-auto-revert-by-notification value)
      (set-buffer-local-value! (current-buffer)
                               'buffer-auto-revert-by-notification value))

    (define-command (revert-buffer . args)
      ;; GNU Emacs's `revert-buffer' (files.el:7189): "Replace current
      ;; buffer text with the text of the visited file on disk. This
      ;; undoes all changes since the file was visited or saved." Its
      ;; parameters are Elisp's `&optional' three - IGNORE-AUTO,
      ;; NOCONFIRM, PRESERVE-MODES - which this tree's fixed-parameter
      ;; pattern cannot spell for a command Lisp calls with any number
      ;; of them, so the rest-list stands for it: the interactive
      ;; prefix argument's sense is reversed ("I admit it's odd"),
      ;; which the interactive form's doing. The buffer-local
      ;; `revert-buffer-function' runs instead when there is one - the
      ;; Buffer List's own refresh is that.
      "Replace current buffer text with the text of the visited file on disk.
This undoes all changes since the file was visited or saved.
With a prefix argument, offer to revert from latest auto-save file, if
that is more recent than the visited file."
      (interactive (list (not current-prefix-arg)))
      ;; the optional NOCONFIRM and PRESERVE-MODES are the Lisp call's;
      ;; interactively neither is given
      (let ((ignore-auto (if (pair? args) (car args) #f))
            (noconfirm (if (and (pair? args) (pair? (cdr args)))
                           (cadr args)
                           #f)))
        (parameterize ((*revert-buffer-in-progress* #t))
          (let ((fn (buffer-local-value (current-buffer)
                                        'revert-buffer-function))
                (restore-functions '()))
            (run-hook-wrapped
             *revert-buffer-restore-functions*
             (lambda (f)
               (set! restore-functions
                     (cons (funcall f) restore-functions))
               #f))
            (let ((result (if fn
                              (fn ignore-auto noconfirm)
                              (revert-buffer--default ignore-auto noconfirm))))
              ;; Emacs pushes each restorer then walks the reversed list
              ;; (`files.el:7307-7312`); nil entries are skipped.
              (for-each (lambda (restorer)
                          (when restorer (funcall restorer)))
                        restore-functions)
              result)))))

    ;;----------------------------------------------------------------
    ;; `not-modified'
    ;;------------------------------------------------------------------

    (define-command (not-modified arg)
      ;; GNU Emacs's `not-modified' (files.el:6591): "Mark current
      ;; buffer as unmodified, not needing to be saved. With prefix
      ;; ARG, mark buffer as modified, so `save-buffer' will save."
      "Mark current buffer as unmodified, not needing to be saved.
With prefix ARG, mark buffer as modified, so \\[save-buffer] will save."
      (interactive "P")
      (files--message
       (if arg "Modification-flag set" "Modification-flag cleared"))
      (set-buffer-modified-p (and arg #t))
      #f)

    (define-command (pwd insert?)
      ;; GNU Emacs's `pwd' (files.el:924): "Show the current default
      ;; directory. With prefix argument INSERT, insert the current
      ;; default directory at point instead."
      ;;
      ;; `(interactive "P")' is the raw prefix, so *any* prefix inserts -
      ;; `C-u M-x pwd' and `M-1 M-x pwd' both do, which is what testing
      ;; the argument for truth means in Elisp and what
      ;; `(current-prefix-arg)' answers here, a bare `C-u' being the list
      ;; `(4)'.
      ;;
      ;; The C's parameter is named INSERT, and it cannot be here: the
      ;; body calls editfns.c's `insert', and a parameter of that name
      ;; shadows the procedure - so `(insert (default-directory))' tried
      ;; to *apply* the prefix, "(4)", as a function. The `?' is the
      ;; tree's mark for a name the host language took, as
      ;; `font-lock--add-text-property''s `append?' is.
      "Show the current default directory.
With prefix argument INSERT, insert the current default directory
at point instead."
      (interactive (list (current-prefix-arg)))
      ;; `default-directory' is a *variable* in Emacs and a zero-argument
      ;; procedure here - it is buffer-local and answers from the buffer -
      ;; so the C's `default-directory' is `(default-directory)'. Without
      ;; the call the message reads "Directory #<procedure
      ;; default-directory ()>", which is how this was found.
      (if insert?
          (insert (default-directory))
          (message "Directory %s" (default-directory))))

    (define-custom *before-save-hook* '()
      "Normal hook that is run before a buffer is saved to its file.
Used only by `save-buffer'."
      :type 'hook :group 'files)

    (define-custom *after-save-hook* '()
      "Normal hook that is run after a buffer is saved to its file.
Used only by `save-buffer'."
      :type 'hook :group 'files)

    (define null-device "/dev/null")
    ;; ^ GNU Emacs's `null-device' (`files.el:234'): "The system null
    ;; device." Emacs's Windows build answers "NUL"; this tree runs on
    ;; Unix (the departure is named here rather than branched on).

    (define *write-file-functions* (make-parameter '()))
    ;; ^ GNU Emacs's `write-file-functions' (`files.el:624'). "List of
    ;; functions to be called for saving the buffer. Each function is
    ;; called with no argument; it is expected to perform the saving.
    ;; If it returns nil, `write-file-functions' is tried. If it
    ;; returns non-nil, `write-file-functions' are not tried; it is
    ;; assumed the function has saved the buffer. ... This variable is
    ;; marked permanent-local, so `kill-all-local-variables' does not
    ;; remove a buffer's local binding."
    ;;
    ;; **It is a `defvar' in Emacs, not a defcustom**, and it is a hook,
    ;; so it is a parameter here holding the list of procedures (the
    ;; `*before-save-hook*` shape). A buffer's own binding is a slot
    ;; keyed by this parameter, which `add-hook`'s LOCAL arm writes, and
    ;; `permanent-local` is what keeps `kill-all-local-variables` from
    ;; taking it - which is why Ediff's `ediff-set-merge-mode` survives
    ;; a mode change on the merge buffer.
    (put 'write-file-functions 'permanent-local #t)

    (define-custom *find-file-hook* '()
      "List of functions to be called after a buffer is loaded from a file.
The buffer's local variables (if any) will have been processed before the
functions are called.  This includes directory-local variables, if any,
for the file's directory."
      :group 'find-file
      :type 'hook)
    ;; ^ GNU Emacs's `find-file-hook' (`files.el:612'). Emacs runs it at
    ;; the end of `after-find-file` (`files.el:3036`), with the buffer
    ;; current, after `normal-mode`.
    ;;
    ;; **This closes a departure**: the port of `find-file-noselect`
    ;; ran `normal-mode` and the visit-time final newline but never the
    ;; hook, so nothing a user or a package put on `find-file-hook`
    ;; ever ran - which is where Auto-Revert records a file's visited
    ;; size (`auto-revert-find-file-function`) and where Global
    ;; Auto-Revert adopts a buffer.

    (define *after-set-visited-file-name-hook* (make-parameter '()))
    ;; ^ GNU Emacs's `after-set-visited-file-name-hook' (`files.el:5211`):
    ;; "Normal hook which is run after `set-visited-file-name'." It is
    ;; run at the end of `set-visited-file-name` (`files.el:5333`) and is
    ;; how Auto-Revert re-points a buffer's watch after `C-x C-w`.

    (define-command (save-buffer)
      ;; C-x C-s runs this. GNU Emacs's `save-buffer', which acts on
      ;; `(current-buffer)' and takes no argument but the prefix
      ;; argument that picks the backup behaviour - there are no backup
      ;; files here, so there is nothing for that to say and nothing to
      ;; pass. The file written is the buffer's own
      ;; `buffer-file-name', and the convention its own
      ;; `buffer-file-coding-system'; a buffer visiting no file asks
      ;; for one, which is what Emacs's `basic-save-buffer' does with
      ;; `(read-file-name "File to save in: ")'.
      ;;
      ;; Write the current buffer back to its file, encoding the line
      ;; breaks into the file's convention, and mark the buffer saved:
      ;; from here on there is nothing in it that the file does not
      ;; have, which is what clearing the modified flag means. The
      ;; error message around it is this project's rather than Emacs's:
      ;; Emacs signals, and the command loop reports.
      "Write the buffer back to its file."
      (interactive)
      (let ((frame (*current-frame*)))
        (guard (ex
                (else
                 (set!frame-message
                  frame (string-append
                         "; save-buffer: error writing "
                         (or (buffer-file-name (current-buffer)) "")))
                 #f))
          (let ((buffer (current-buffer))
                (path (or (buffer-file-name (current-buffer))
                          (let ((name (read-file-name "File to save in: ")))
                            (set!buffer-file-name (current-buffer) name)
                            name))))
            ;; Emacs settles the buffer's final line break before writing it.
            (ensure-final-newline-on-save! buffer)
            ;; `basic-save-buffer' (`files.el:6227'): "Don't let errors
            ;; prevent saving the buffer" - the hook runs before the
            ;; file name is settled and before the write.
            (guard (ex
                    ((quit-condition? ex) (raise ex))
                    (else (message "Before-save hook error: %s" ex)))
              (run-hooks (*before-save-hook*)))
            ;; `basic-save-buffer' (`files.el:6250'): "If a hook returned
            ;; t, file is already 'written'. Otherwise, write it the
            ;; usual way now." `write-contents-functions' comes before
            ;; this one in Emacs and is not ported (nothing here uses
            ;; it); the obsolete `local-write-file-hooks' alias is not
            ;; carried either.
            (unless (run-hook-with-args-until-success *write-file-functions*)
              ;; The buffer's own coding system, which is the character set
              ;; *and* the end of line - and the code points go out rather
              ;; than a string, because a buffer holding a byte character
              ;; has no string form.
              ;; `coding-system-for-write' first, as `write-region' does:
              ;; it is what C-x RET c sets for the following command.
              (let ((coding (or (*coding-system-for-write*)
                                (buffer-file-coding-system buffer))))
                (write-file-code-points path
                                        (buffer-text-to-code-points
                                         (text-editor-text buffer))
                                        coding)
                (*last-coding-system-used* coding))
              ;; The file has just been written, so its modification time
              ;; is new - and recording it is what makes every `(t . TIME)'
              ;; undo mark older than this save go stale, so that undoing
              ;; back to one of them no longer claims the buffer matches a
              ;; file that has moved on since. **Emacs does this inside
              ;; `write-region'** (`fileio.c:5828', from the `stat' it
              ;; makes after writing), not in `save-buffer'; there is no
              ;; `write-region' here yet, so the same recording is made at
              ;; the write's own door.
              (set-visited-file-modtime)
              ;; The message is `write-region`'s, and it is `files--message`
              ;; that says it: "Wrote %s" (`fileio.c:5864`, through
              ;; `message_with_string`, which logs) is the C's, and
              ;; `basic-save-buffer` reaches it the same way.
              ;;
              ;; **It was `set!frame-message` here**, which put the text in
              ;; the echo area and nowhere else - the frame's display is
              ;; `message1`'s half, and `message1` does not log
              ;; (`xdisp.c:12594`). So a save said "Wrote ..." and
              ;; `*Messages*` stayed empty.
              (files--message "Wrote %s" path))
            (set-buffer-modified-p #f)
            ;; "`after-save-hook' is run after the buffer has been
            ;; saved" (`files.el:6291'), and after the "Wrote" message
            ;; the write itself made, so a hook's message is the one
            ;; seen.
            (run-hooks (*after-save-hook*))
            path))))

    (define (set-visited-file-name filename . args)
      ;; GNU Emacs's `set-visited-file-name' (files.el:5146): "Change
      ;; name of file visited in current buffer to FILENAME. This also
      ;; renames the buffer to correspond to the new file. The next
      ;; time the buffer is saved it will go in the newly specified
      ;; file." FILENAME nil or the empty string marks the buffer as
      ;; visiting nothing. NO-QUERY - `write-file''s way of passing
      ;; `(not CONFIRM)' - leaves out the warning when another buffer
      ;; already visits the file. ALONG-WITH-FILE is Emacs's third
      ;; argument, for a file that has been renamed under the buffer -
      ;; and that argument is what decides whether the recorded
      ;; modification time is kept or cleared.
      ;;
      ;; Not ported: the file's truename and `buffer-file-number',
      ;; `buffer-backed-up' (there are no backups yet), and the flushing
      ;; of `write-file-functions' - there are no hooks here either.
      ;; `find-file-visit-truename' is not a variable here.
      ;;--------------------------------------------------------------
      (let ((no-query (if (pair? args) (car args) #f))
            (along-with-file (and (pair? args) (pair? (cdr args))
                                  (cadr args))))
        (let ((filename (and filename
                             (not (string=? filename ""))
                             (expand-file-name filename))))
          (when filename
            (unless (< 0 (string-length (file-name-nondirectory-part filename)))
              (error "Empty file name")))
          ;; A buffer already visiting the file is asked about, as
          ;; Emacs's `find-buffer-visiting' branch is.
          (let ((buffer (and filename (find-buffer-visiting filename))))
            (when (and buffer (not (eq? buffer (current-buffer))) (not no-query))
              (or (y-or-n-p
                   (string-append "A buffer is visiting " filename "; proceed? "))
                  (error "Aborted"))))
          (unless (equal? filename (buffer-file-name (current-buffer)))
            (when filename (lock-buffer filename))
            (unlock-buffer))
          (set!buffer-file-name (current-buffer) filename)
          ;; the buffer's name reflects the file's, as Emacs's does,
          ;; and so does its default directory
          (when filename
            (let ((new-name (file-name-nondirectory-part filename)))
              (set!buffer-default-directory
               (current-buffer) (file-name-directory-part filename))
              ;; If new-name == old-name, renaming would add a spurious
              ;; <2> and it's considered as a feature in rename-buffer.
              (unless (string=? new-name (buffer-name (current-buffer)))
                (rename-buffer new-name #t))))
          ;; `(or along-with-file (clear-visited-file-modtime))' - the
          ;; buffer is visiting some *other* file now, so what it recorded
          ;; about the old one says nothing about this one and is thrown
          ;; away. `write-file' passes no ALONG-WITH-FILE and so clears
          ;; it; the save that follows records the new file's time.
          (or along-with-file (clear-visited-file-modtime))
          ;; The C's last line of `set-visited-file-name` (`files.el:5333`).
          (run-hooks (*after-set-visited-file-name-hook*))
          filename)))

    (define (clear-visited-file-modtime)
      ;; GNU Emacs's `clear-visited-file-modtime' (files.el:6610):
      ;; "Clear out records of last mod time of visited file. Next attempt
      ;; to save will not complain of a discrepancy."
      ;;
      ;; The whole of it is `(set-visited-file-modtime 0)', and 0 is the
      ;; C's `UNKNOWN_MODTIME_NSECS' through
      ;; `buffer_visited_file_modtime' - "nothing is known", which is not
      ;; the same as -1, "the file is not there". A buffer that does not
      ;; know is believed rather than doubted: `verify-visited-file-modtime'
      ;; answers t for it.
      ;;--------------------------------------------------------------
      (set-visited-file-modtime 0))

    (define-command (write-file filename confirm)
      ;; GNU Emacs's `write-file' (files.el:5267): "Write current buffer
      ;; into file FILENAME. This makes the buffer visit that file, and
      ;; marks it as not modified." `save-buffer' can only write the
      ;; file a buffer already visits, so this is how a buffer gets a
      ;; new name to live in.
      ;;
      ;; Interactively the name is read, and - unless a prefix argument
      ;; was given - overwriting an existing file is confirmed with
      ;; `y-or-n-p'.
      ;;
      ;; Not ported: the executable bit Emacs copies from the file the
      ;; buffer visited before (`file-modes' / `set-file-modes' are not
      ;; here).
      ;;--------------------------------------------------------------
      "Write current buffer into file FILENAME."
      (interactive
       ;; The C's two reads, in the C's argument positions: DIR,
       ;; DEFAULT-FILENAME, MUSTMATCH, INITIAL. A buffer that visits
       ;; nothing is offered its own name in `default-directory'.
       (list (if (buffer-file-name (current-buffer))
                 (read-file-name "Write file: " #f #f #f #f)
                 (read-file-name
                  "Write file: " (default-directory)
                  (expand-file-name
                   (file-name-nondirectory-part (buffer-name (current-buffer)))
                   (default-directory))
                  #f #f))
             (not (current-prefix-arg))))
      (unless (or (not filename) (string=? filename ""))
        ;; If arg is a directory name, use the default file name, but
        ;; in that directory.
        (let ((filename
               (if (directory-name-p filename)
                   (string-append
                    filename
                    (file-name-nondirectory-part
                     (or (buffer-file-name (current-buffer))
                         (buffer-name (current-buffer)))))
                   filename)))
          (when (and confirm (file-exists-p filename))
            (or (y-or-n-p (string-append "File `" filename "' exists; overwrite? "))
                (error "Canceled")))
          (set-visited-file-name filename (not confirm)))
        (set-buffer-modified-p #t)
        ;; Make buffer writable if file is writable: a buffer that
        ;; could not write its old file was visited read-only, and the
        ;; new one is not to be.
        (when (and (buffer-file-name (current-buffer))
                   (file-writable-p (buffer-file-name (current-buffer))))
          (set!buffer-read-only (current-buffer) #f))
        (save-buffer)))

    ;;----------------------------------------------------------------
    ;; Keymaps
    ;;
    ;; The global map is built by the libraries that define the commands,
    ;; so a library binds the keys of the commands it defines. These are
    ;; the last things in the file, because the bindings hold the
    ;; commands' values, and Guile resolves a binding when the form is
    ;; evaluated - a `define-key' before its command's `define-command' would
    ;; find the name unbound.
    (define-key *default-keymap* (kbd "C-x C-f")
      find-file)
    (define-key *default-keymap* (kbd "C-x C-s")
      save-buffer)
    (define-key *default-keymap* (kbd "C-x C-w")
      write-file)
    (define-key *default-keymap* (kbd "C-x C-c")
      save-buffers-kill-terminal)
    ;; The window manager's request to close the frame arrives as the key
    ;; event `(delete-frame (FRAME))', which `keyboard.c:6238' makes and
    ;; `keyboard.c:14550' binds to `handle-delete-frame' in
    ;; `special-event-map'. Here the binding is made where the command is,
    ;; as every binding in this tree is.
    (define-key *special-event-map* (kbd "<delete-frame>")
      handle-delete-frame)
    (define-key *default-keymap* (kbd "C-x k")
      kill-buffer)
    ;; The rest of files.el's C-x map and M-~.
    (define-key *default-keymap* (kbd "C-x i")
      insert-file)
    (define-key *default-keymap* (kbd "C-x C-r")
      find-file-read-only)
    ;; `C-x 4 f' is `files.el''s own binding, into the *submap* `subr.el'
    ;; makes for the `C-x 4' prefix - `(define-key ctl-x-4-map "f"
    ;; #'find-file-other-window)'. It was written flat as `(kbd "C-x 4 f")'
    ;; on the global map because this tree's lookup could not descend into
    ;; a keymap-valued binding; it can now, which is what makes the key
    ;; `C-x 4' and this map the value.
    (define-key ctl-x-4-map (kbd "f") find-file-other-window)
    ;; `C-x 5 f' is `bindings.el''s `ctl-x-5-map' binding; this tree's
    ;; frame keys are flat (`frame.scm' binds `C-x 5 2', `C-x 5 0', ...),
    ;; so this one is flat too.
    (define-key *default-keymap* (kbd "C-x 5 f") find-file-other-frame)
    (define-key *default-keymap* (kbd "C-x C-v")
      find-alternate-file)
    (define-key *default-keymap* (kbd "M-~") not-modified)

    ;;----------------------------------------------------------------
    ;; insert-directory

    (define-custom *insert-directory-program* "ls"
      "Absolute or relative name of the `ls'-like program.
This is used by `insert-directory' and `dired-insert-directory'
(thus, also by `dired').  For Dired, this should ideally point to
GNU ls, or another version of ls that supports the \"--dired\"
flag.  See `dired-use-ls-dired'.

On GNU/Linux and other capable systems, the default is \"ls\".

On *BSD and macOS systems, the default \"ls\" does not support
the \"--dired\" flag.  Therefore, the default is to use the
\"gls\" executable on such machines, if it exists.  This means
that there should normally be no need to customize this when
installing GNU coreutils using something like ports or Homebrew."
      :type 'string :group 'dired :version "30.1")
    ;; ^ GNU Emacs's `insert-directory-program' (files.el): "The program
    ;; to use to list a directory."

    (define-custom *ls-lisp-use-insert-directory-program* #f
      "Non-nil causes ls-lisp to revert back to using `insert-directory-program'.
This is useful on platforms where ls-lisp is dumped into Emacs, such as
Microsoft Windows, but you would still like to use a program to list
the contents of a directory."
      :type 'boolean :group 'ls-lisp)
    ;; ^ GNU Emacs's `ls-lisp-use-insert-directory-program', whose own
    ;; default is `(not (memq system-type '(ms-dos windows-nt android)))'
    ;; - true on GNU/Linux, where Emacs runs `ls'. It is false here, and
    ;; that is the decision `ls-lisp.sld''s header records rather than an
    ;; accident: this editor lists directories with `ls-lisp' everywhere,
    ;; so that a listing needs no subprocess, no `--dired' parsing and no
    ;; coding-system round trip.

    (define (files--use-insert-directory-program-p)
      ;; GNU Emacs's `files--use-insert-directory-program-p' (files.el):
      ;; "Return non-nil if we should use `insert-directory-program'.
      ;; Return nil if we should prefer `ls-lisp' instead."
      ;;--------------------------------------------------------------
      (and (*ls-lisp-use-insert-directory-program*)
           (*insert-directory-program*)))

    (define *directory-files-no-dot-files-regexp* "[^.]\\|\\.\\.\\.")
    ;; ^ GNU Emacs's `directory-files-no-dot-files-regexp' (files.el:6768),
    ;; a `defconst': "Regexp matching any file name except \".\" and
    ;; \"..\". More precisely, it matches parts of any nonempty string
    ;; except those two."

    (define-custom *delete-by-moving-to-trash* #f
      "Specifies whether to use the system’s trash can.\nWhen non-nil, certain file deletion commands use the function\n‘move-file-to-trash’ instead of deleting files outright.\nThis includes interactive calls to ‘delete-file’ and\n‘delete-directory’ and the Dired deletion commands."
      :type 'boolean
      :group 'auto-save
      :version "23.1")
    ;; ^ GNU Emacs's `delete-by-moving-to-trash' (files.el), false by
    ;; default: "Non-nil means `delete-file' and `delete-directory'
    ;; move to the system trash instead of deleting."

    (define-custom *remote-file-name-inhibit-delete-by-moving-to-trash* #f
      "Whether remote files shall be moved to the Trash.
This overrules any setting of `delete-by-moving-to-trash'."
      :version "30.1"
      :group 'files
      :type 'boolean)
    ;; ^ GNU Emacs's `remote-file-name-inhibit-delete-by-moving-to-trash'
    ;; (`files.el:6933`): read by TRAMP's delete-file and delete-directory
    ;; skeletons.

    (define-custom *remote-file-name-access-timeout* #f
      "Timeout (in seconds) for `access-file'.
This timeout limits the time to check, whether a remote file is
accessible.  `access-file' returns an error after that time.  If
the value is 0 or nil, no timeout is used.

This applies only when there isn't time spent for other actions,
like reading passwords."
      :group 'files
      :group 'tramp
      :version "30.1"
      :type '(choice
              (natnum :tag "Timeout (seconds)")
              (const :tag "Do not use timeout" nil)))
    ;; ^ GNU Emacs's `remote-file-name-access-timeout'
    ;; (`files.el:1543`).

    (define-command (make-empty-file filename . rest)
      "Create an empty file FILENAME.
Optional arg PARENTS, if non-nil then creates parent dirs as needed.

If called interactively, then PARENTS is non-nil."
      (interactive "FCreate empty file: \np")
      ;; `files.el:6823'. The `excl` is crucial, in case someone else has
      ;; created the file in the meantime - and `write-region` carries it
      ;; (`O_EXCL`), which is why that arm had to be ported first.
      ;;--------------------------------------------------------------
      (let ((parents (and (pair? rest) (car rest))))
        (when parents
          (let ((paren-dir (file-name-directory-part filename)))
            (when paren-dir (make-directory paren-dir 'parents))))
        (write-region "" #f filename #f 0 #f 'excl)))

    (define (delete-file filename . rest)
      ;; GNU Emacs's `delete-file' (files.el): "Delete file named
      ;; FILENAME. If it is a symlink, remove the symlink. ... TRASH
      ;; non-nil means to trash the file instead of deleting, provided
      ;; `delete-by-moving-to-trash' is non-nil."
      ;;
      ;; The handler arm is nil here (no file name handlers), and the
      ;; trash arm is `move-file-to-trash`, as `files.el:6869`.
      ;;--------------------------------------------------------------
      (let ((trash (if (pair? rest) (car rest) #f)))
        (if (and (file-directory-p filename) (not (file-symlink-p filename)))
            (error "Removing old name: is a directory")
            (let* ((filename (expand-file-name filename))
                   (handler (find-file-name-handler filename 'delete-file)))
              (cond (handler
                     (handler 'delete-file filename trash))
                    ((and (*delete-by-moving-to-trash*) trash)
                     (move-file-to-trash filename))
                    (else (delete-file-internal filename)))))))

    (define (delete-directory directory . rest)
      ;; GNU Emacs's `delete-directory' (files.el): "Delete the directory
      ;; named DIRECTORY. Does not follow symlinks. If RECURSIVE is
      ;; non-nil, delete files in DIRECTORY as well, with no error if
      ;; something else is simultaneously deleting them."
      ;;
      ;; The C's `(files--force t #'directory-files ...)' is an
      ;; autoload-forcing call, which has no equivalent here, and its
      ;; `(files--force t #'delete-file file)' likewise; the calls are
      ;; made directly.
      ;;--------------------------------------------------------------
      (let* ((recursive (if (pair? rest) (car rest) #f))
             (trash (if (and (pair? rest) (pair? (cdr rest))) (cadr rest) #f))
             (directory (directory-file-name (expand-file-name directory))))
        (let ((handler (find-file-name-handler
                        directory 'delete-directory)))
          (if handler
              (handler 'delete-directory directory recursive trash)
              (cond
         ((and (*delete-by-moving-to-trash*) trash)
          ;; "Move non-empty dir to trash only if recursive deletion was
          ;; requested. ... As `move-file-to-trash' trashes directories
          ;; (empty or otherwise) as a unit, we do not need to recurse
          ;; here."
          (if (not (or recursive (directory-empty-p directory)))
              (error "Directory is not empty, not moving to trash")
              (move-file-to-trash directory)))
         (else
          ;; "Otherwise, call ourselves recursively if needed."
          (when (or (not recursive)
                    (file-symlink-p directory)
                    (let ((files (directory-files
                                  directory #t
                                  *directory-files-no-dot-files-regexp*)))
                      (for-each
                       (lambda (file)
                         ;; "This test is equivalent to but more efficient
                         ;; than (and (file-directory-p fn) (not
                         ;; (file-symlink-p fn)))."
                         (if (eq? #t (car (file-attributes file)))
                             (delete-directory file recursive)
                             (delete-file file)))
                       files)
                      #t))
            (delete-directory-internal directory)
            #f)))))))

    ;;----------------------------------------------------------------
    ;; Trashcan handling - `files.el:9128'.
    ;;----------------------------------------------------------------

    (define-custom *trash-directory* #f
      "Directory for `move-file-to-trash' to move files and directories to.\nThis directory is used only when the function `system-move-file-to-trash'\nis not defined.\nRelative paths are interpreted relative to `default-directory'.\nIf the value is nil, Emacs uses a freedesktop.org-style trashcan."
      :type '(choice (const nil) directory)
      :group 'auto-save
      :version "23.2")
    ;; ^ GNU Emacs's `trash-directory' (`files.el:9130'). A parameter
    ;; like every `define-custom'; the C's
    ;; `(connection-local-value trash-directory)` is this tree's plain
    ;; read, because there are no connection profiles here.

    (define trash--hexify-table #f)
    ;; ^ `(defvar trash--hexify-table)` (`files.el:9140'): built once, on
    ;; the first trashing, by `move-file-to-trash' itself.

    (define (directory-empty-p dir)
      ;; GNU Emacs's `directory-empty-p' (`files.el:1145'): "Return t if
      ;; DIR names an existing directory containing no other files.
      ;; Return nil if DIR does not name a directory, or if there was
      ;; trouble determining whether DIR is a directory or empty."
      ;;--------------------------------------------------------------
      (and (file-directory-p dir)
           (null? (directory-files dir #f
                                   *directory-files-no-dot-files-regexp*
                                   #t 1))))

    (define-command (move-file-to-trash filename)
      "Move the file (or directory) named FILENAME to the trash.
When `delete-by-moving-to-trash' is non-nil, this function is
called by `delete-file' and `delete-directory' instead of
deleting files outright.

If the function `system-move-file-to-trash' is defined, call it
 with FILENAME as an argument.
Otherwise, if `trash-directory' is non-nil, move FILENAME to that
 directory.
Otherwise, trash FILENAME using the freedesktop.org conventions,
 like the GNOME, KDE and XFCE desktop environments.  Emacs moves
 files only to \"home trash\", ignoring per-volume trashcans."
      (interactive "fMove file to trash: ")
      ;; GNU Emacs's `move-file-to-trash' (`files.el:9144'). The first
      ;; arm - `(fboundp 'system-move-file-to-trash)` - is the constant
      ;; #f here: that function is w32fns.c's and is not ported. The
      ;; other two arms are the C's, in its order.
      ;;--------------------------------------------------------------
      (cond
       ((*trash-directory*)
        ;; "If `trash-directory' is non-nil, move the file there."
        (let* ((trash-dir (expand-file-name (*trash-directory*)))
               (fn (directory-file-name (expand-file-name filename)))
               (new-fn (concat (file-name-as-directory trash-dir)
                               (file-name-nondirectory fn))))
          ;; "We can't trash a parent directory of trash-directory."
          (if (string-prefix-p fn trash-dir)
              (error "Trash directory `~a' is a subdirectory of `~a'"
                     trash-dir filename))
          (unless (file-directory-p trash-dir)
            (make-directory trash-dir #t))
          ;; "Ensure that the trashed file-name is unique."
          (if (file-attributes new-fn)
              (parameterize ((version-control #t)
                             (backup-directory-alist #f))
                (set! new-fn (car (find-backup-file-name new-fn)))))
          ;; A parameter is `parameterize`d, never `let`-bound: a `let`
          ;; would shadow the parameter object and `rename-file` would
          ;; still read the old value.
          (parameterize ((*delete-by-moving-to-trash* #f))
            (rename-file fn new-fn))))
       (else
        ;; "Otherwise, use the freedesktop.org method, as specified at
        ;; https://freedesktop.org/wiki/Specifications/trash-spec"
        (let* ((xdg-data-dir
                (directory-file-name
                 (expand-file-name "Trash"
                                   (or (getenv "XDG_DATA_HOME")
                                       "~/.local/share"))))
               (trash-files-dir (expand-file-name "files" xdg-data-dir))
               (trash-info-dir (expand-file-name "info" xdg-data-dir))
               (fn (directory-file-name (expand-file-name filename))))
          ;; "Check if we have permissions to delete."
          (unless (file-writable-p
                   (directory-file-name (file-name-directory fn)))
            (error "Cannot move ~a to trash: Permission denied" filename))
          ;; "The trashed file cannot be the trash dir or its parent."
          (if (string-prefix-p fn trash-files-dir)
              (error "The trash directory ~a is a subdirectory of ~a"
                     trash-files-dir filename))
          (if (string-prefix-p fn trash-info-dir)
              (error "The trash directory ~a is a subdirectory of ~a"
                     trash-info-dir filename))
          ;; "Ensure that the trash directory exists; otherwise, create
          ;; it."
          (with-file-modes #o700
            (unless (file-exists-p trash-files-dir)
              (make-directory trash-files-dir #t))
            (unless (file-exists-p trash-info-dir)
              (make-directory trash-info-dir #t)))
          ;; "Try to move to trash with .trashinfo undo information."
          (save-excursion
            (with-temp-buffer
              (set!buffer-file-coding-system (current-buffer) 'utf-8-unix)
              (insert "[Trash Info]\nPath=")
              ;; "Perform url-encoding on FN. For compatibility with
              ;; other programs (e.g. XFCE Thunar), allow literal \"/\"
              ;; for path separators."
              (unless trash--hexify-table
                (set! trash--hexify-table (make-vector 256 #f))
                (let ((unreserved
                       (map char->integer
                            (string->list
                             "/abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.!~*'()"))))
                  (let loop ((byte 0))
                    (if (< byte 256)
                        (begin
                          (vector-set! trash--hexify-table byte
                                       (if (memv byte unreserved)
                                           (string (integer->char byte))
                                           (string-append
                                            "%" (if (< byte 16) "0" "")
                                            (number->string byte 16))))
                          (loop (+ byte 1)))))))
              ;; Emacs maps over the UTF-8 *bytes* of FN; the string is
              ;; always multibyte here, so it always encodes.
              (let ((encoded (encode-coding-string
                              (list->u32vector
                               (map char->integer (string->list fn)))
                              'utf-8)))
                (let loop ((i 0))
                  (if (< i (bytevector-length encoded))
                      (begin
                        (insert (vector-ref trash--hexify-table
                                            (bytevector-u8-ref encoded i)))
                        (loop (+ i 1))))))
              (insert "\nDeletionDate="
                      (format-time-string "%Y-%m-%dT%T")
                      "\n")
              ;; "Make a .trashinfo file. Use O_EXCL, as per trash-spec
              ;; 1.0."
              (let* ((files-base (file-name-nondirectory fn))
                     (is-directory (and (file-directory-p fn)
                                        (not (file-symlink-p fn))))
                     (overwrite #f)
                     (info-fn #f))
                ;; "We're checking further down whether the info file
                ;; exists, but the file name may exist in the trash
                ;; directory even if there is no info file for it."
                (when (file-attributes
                       (file-name-concat trash-files-dir files-base))
                  (set! overwrite #t)
                  (set! files-base
                        (file-name-nondirectory
                         (make-temp-file
                          (file-name-concat trash-files-dir files-base)
                          is-directory))))
                (set! info-fn
                      (file-name-concat trash-info-dir
                                        (string-append files-base
                                                       ".trashinfo")))
                ;; "Re-check the existence (sort of)."
                (guard (e ((file-already-exists? e)
                           ;; "Uniquify new-fn. Some file managers do not
                           ;; like Emacs-style backup file names."
                           (set! info-fn
                                 (make-temp-file
                                  (file-name-concat trash-info-dir files-base)
                                  #f ".trashinfo"))
                           (set! files-base
                                 (substring (file-name-nondirectory info-fn)
                                            0
                                            (- (string-length ".trashinfo"))))
                           (write-region #f #f info-fn #f 'quiet info-fn #f))
                          (else (raise e)))
                  (write-region #f #f info-fn #f 'quiet info-fn 'excl))
                ;; "Finally, try to move the item to the trashcan. ...
                ;; Rather than worry about whether we're crossing
                ;; filesystems, just check if we've moving a directory
                ;; and the target directory already exists."
                (let ((new-fn (file-name-concat trash-files-dir files-base)))
                  (parameterize ((*delete-by-moving-to-trash* #f))
                  (if (or (not is-directory)
                          (not (file-attributes new-fn)))
                      (rename-file fn new-fn overwrite)
                      (begin
                        (copy-directory fn
                                        (file-name-as-directory new-fn)
                                        #t #f #t)
                        (delete-directory fn #t))))))))))))

    (define (file-size-human-readable file-size . rest)
      ;; GNU Emacs's `file-size-human-readable' (files.el:1689): "Produce
      ;; a string showing FILE-SIZE in human-readable form." FLAVOR is
      ;; nil, `si' or `iec'; SPACE goes between the number and the unit;
      ;; UNIT is the unit symbol.
      ;;--------------------------------------------------------------
      (let* ((flavor (if (pair? rest) (car rest) #f))
             (space (if (and (pair? rest) (pair? (cdr rest))) (cadr rest) #f))
             (unit (if (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest)))
                       (caddr rest)
                       #f))
             (power (if (or (not flavor) (eq? flavor 'iec)) 1024.0 1000.0))
             (prefixes '("" "k" "M" "G" "T" "P" "E" "Z" "Y" "R" "Q")))
        (let loop ((size (exact->inexact file-size)) (prefixes prefixes))
          ;; "while (and (>= file-size power) (cdr prefixes))"
          (if (and (>= size power) (pair? (cdr prefixes)))
              (loop (/ size power) (cdr prefixes))
              (let* ((prefix (car prefixes))
                     (prefixed-unit
                      (if (eq? flavor 'iec)
                          (string-append
                           (if (string=? prefix "k") "K" prefix)
                           (if (string=? prefix "") "" "i")
                           (or unit "B"))
                          (string-append prefix (or unit "")))))
                ;; "Mimic what GNU \"ls -lh\" does: If the formatted size
                ;; will have just one digit before the decimal ... and its
                ;; fractional part is not too small ... then emit one digit
                ;; after the decimal."
                ;; The C's own `(format "%.1f%s%s" ...)': `format' is
                ;; Guile's in this library, so editfns.c's is imported
                ;; under `ef:' for this - Guile's `~,0f' writes "0." where
                ;; C's `%.0f' writes "0", and ours writes C's.
                ;;
                ;; `(mod size 1.0)' is the fractional part; Guile's
                ;; `modulo' takes integers only.
                (ef:format (if (and (< size 10)
                                    (>= (- size (floor size)) 0.05)
                                    (< (- size (floor size)) 0.95))
                               "%.1f%s%s"
                               "%.0f%s%s")
                        size
                        (if (string=? prefixed-unit "") "" (or space ""))
                        prefixed-unit))))))

    (define (file-size-human-readable-iec size)
      ;; GNU Emacs's `file-size-human-readable-iec': "Human-readable
      ;; string for SIZE bytes, using IEC prefixes."
      ;;--------------------------------------------------------------
      (file-size-human-readable size 'iec " "))

    ;; GNU Emacs's `byte-count-to-string-function' (files.el:1740), a
    ;; `defcustom' whose default is `file-size-human-readable-iec'. The
    ;; declaration is here, after that function, because the *standard*
    ;; value must be the procedure itself: declared with a nil standard
    ;; and filled in by calling the parameter below, it read as "changed
    ;; outside Customize" to `customize-rogue' at startup.
    (define-custom *byte-count-to-string-function*
      file-size-human-readable-iec
      "Function that turns a number of bytes into a human-readable string.
It is for use when displaying file sizes and disk space where other
constraints do not force a specific format."
      :type '(radio (function-item file-size-human-readable-iec) (function-item file-size-human-readable) (function :tag "Custom function" :value number-to-string)) :group 'files :version "27.1")

    (define-custom *file-precious-flag* #f
      "Non-nil means protect against I/O errors while saving files.
Some modes set this non-nil in particular buffers."
      :type 'boolean :group 'files :version "21.1")

    (define-custom *large-file-warning-threshold* 10000000
      "Maximum size of file above which a confirmation is requested.
When nil, never request confirmation."
      :group 'files :group 'find-file :version "22.1"
      :type '(choice integer (const :tag "Never request confirmation" nil)))

    (define (files--ask-user-about-large-file-help-text op-type size)
      ;; GNU Emacs's `files--ask-user-about-large-file-help-text'
      ;; (`files.el:2501').
      (format #f
              "The file that you want to ~a is large (~a), which exceeds the
 threshold above which Emacs asks for confirmation (~a).

 Large files may be slow to edit or navigate so Emacs asks you
 before you try to ~a such files.

 You can press:
 'y' to ~a the file.
 'n' to abort, and not ~a the file.
 'l' (the letter ell) to ~a the file literally, which means that
 Emacs will ~a the file without doing any format or character code
 conversion and in Fundamental mode, without loading any potentially
 expensive features.

 You can customize the option `large-file-warning-threshold' to be the
 file size, in bytes, from which Emacs will ask for confirmation.  Set
 it to nil to never request confirmation."
              op-type size
              ((*byte-count-to-string-function*) (*large-file-warning-threshold*))
              op-type op-type op-type op-type op-type))

    (define (files--ask-user-about-large-file size op-type filename offer-raw)
      ;; GNU Emacs's `files--ask-user-about-large-file' (`files.el:2532').
      (let ((prompt (format #f "File ~a is large (~a), really ~a?"
                            (file-name-nondirectory filename)
                            ((*byte-count-to-string-function*) size)
                            op-type)))
        (if (not offer-raw)
            (if (y-or-n-p prompt) #f 'abort)
            (let ((choice
                   (car
                    (read-multiple-choice
                     prompt
                     (list (list #\y "yes") (list #\n "no")
                           (list #\l "literally"))
                     (files--ask-user-about-large-file-help-text
                      op-type ((*byte-count-to-string-function*) size))))))
              (cond ((eq? choice #\y) #f)
                    ((eq? choice #\l) 'raw)
                    (else 'abort))))))

    (define (abort-if-file-too-large size op-type filename . rest)
      ;; GNU Emacs's `abort-if-file-too-large' (`files.el:2557').
      (let ((offer-raw (if (pair? rest) (car rest) #f)))
        (let ((choice (and (*large-file-warning-threshold*) size
                           (> size (*large-file-warning-threshold*))
                           ;; No point in warning if we can't read it.
                           (file-readable-p filename)
                           (files--ask-user-about-large-file
                            size op-type filename offer-raw))))
          (when (eq? choice 'abort)
            (user-error "Aborted"))
          choice)))

    (define (get-free-disk-space dir)
      ;; GNU Emacs's `get-free-disk-space' (files.el:8242): "String
      ;; describing the amount of free space on DIR's file system. If
      ;; DIR's free space cannot be obtained, this function returns nil."
      ;;
      ;; It reads element 2 of `file-system-info' - the *available*
      ;; space - and passes it through `byte-count-to-string-function'.
      ;; `file-system-info' is fileio.c's and is NOT ported: Guile has no
      ;; `statvfs' at all (checked: neither `(guile)' nor any `ice-9'
      ;; module), so porting it means reaching `statvfs(3)' through FFI
      ;; and reading a `struct statvfs' by offset, which the GTK binding
      ;; in `pgtk.sld' shows how to do but which nothing here has done
      ;; yet. Until it is, this answers nil, which is the C's own answer
      ;; when the free space cannot be obtained.
      ;;--------------------------------------------------------------
      (let ((info (file-system-info dir)))
        (if (not info)
            #f
            (let ((avail (let loop ((rest info) (n 2))
                           (cond ((not (pair? rest)) #f)
                                 ((= n 0) (car rest))
                                 (else (loop (cdr rest) (- n 1)))))))
              (and avail ((*byte-count-to-string-function*) avail))))))

    (define (insert-directory-wildcard-in-dir-p dir)
      ;; GNU Emacs's `insert-directory-wildcard-in-dir-p' (`files.el:8378'):
      ;; "Return non-nil if DIR contains shell wildcards in its parent
      ;; directory part.  The return value is a cons (DIRECTORY . WILDCARD),
      ;; where DIRECTORY is the part of DIR up to and excluding the first
      ;; component that includes wildcard characters, and WILDCARD is the
      ;; rest of DIR's components.  The DIRECTORY part of the value includes
      ;; the trailing slash, to indicate that it is a directory.
      ;;
      ;; Valid wildcards are `*', `?', `[abc]' and `[a-z]'."
      ;;
      ;; `ls-lisp' is imported by this library, so `featurep 'ls-lisp' is
      ;; true here and the first arm checks `ls-lisp-support-shell-wildcards'
      ;; alone (the star rule's parameter is read by calling).
      ;;--------------------------------------------------------------
      (let ((wildcards "[?*"))
        (when (and (*ls-lisp-support-shell-wildcards*)
                   (string-match (concat "[" wildcards "]")
                                 (file-name-directory dir))
                   (not (file-exists-p dir))) ; Prefer existing file to wildcards.
          (let ((regexp (format #f "\\`\\([^~a]*/\\)\\([^~a]*[~a].*\\)"
                                wildcards wildcards wildcards)))
            (string-match regexp dir)
            (cons (match-string 1 dir) (match-string 2 dir))))))

    (define (insert-directory file switches . rest)
      ;; GNU Emacs's `insert-directory' (files.el): "Insert directory
      ;; listing for FILE, formatted according to SWITCHES. Leaves point
      ;; after the inserted text. SWITCHES may be a string of options, or
      ;; a list of strings representing individual options. Optional
      ;; third arg WILDCARD means treat FILE as shell wildcard. Optional
      ;; fourth arg FULL-DIRECTORY-P means file is a directory and
      ;; switches do not contain `d', so that a full listing is expected.
      ;;
      ;; Depending on the value of `ls-lisp-use-insert-directory-program'
      ;; this works either using a Lisp emulation of the "ls" program or
      ;; by running a directory listing program whose name is in the
      ;; variable `insert-directory-program'."
      ;;
      ;; Only the first arm is ported: `insert-directory-program', the
      ;; shell and the `--dired' parsing are the machinery this tree does
      ;; not have, and `files--use-insert-directory-program-p' is false
      ;; here, so that arm is the one a listing would not have taken.
      ;; Its place is kept rather than dropped, so that the day a
      ;; subprocess exists the shape is already Emacs's.
      ;;--------------------------------------------------------------
      (let ((wildcard (and (pair? rest) (car rest)))
            (full-directory-p (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        ;; "We need the directory in order to find the right handler."
        (let ((handler (find-file-name-handler (expand-file-name file)
                                               'insert-directory)))
          (cond
           (handler
            (handler 'insert-directory file switches wildcard full-directory-p))
           ((not (files--use-insert-directory-program-p))
            (ls-lisp--insert-directory file switches wildcard full-directory-p))
           (else
            (error "No `insert-directory-program' here: %s"
                   (*insert-directory-program*)))))))


    ;;----------------------------------------------------------------
    ;; The seam to `ls-lisp.sld'

    ;; `ls-lisp.sld' cannot import this library - this library is *its*
    ;; importer, and a Scheme library import cannot be circular, where
    ;; Emacs gets away with the same cycle because files.el only
    ;; `(require 'ls-lisp)' from inside a function body. So the two
    ;; files.el functions `ls-lisp' calls are handed to it here, once,
    ;; at the end of this library's load. A listing that somehow ran
    ;; before this line would say those functions were missing rather

    ;; than quietly draw something else.
    (install-ls-lisp-files! wildcard-to-regexp file-size-human-readable)

    ;;----------------------------------------------------------------
    ;; `cd' - the buffer's default directory
    ;;------------------------------------------------------------------

    (define *cd-path*
      ;; GNU Emacs's `cd-path' (`files.el:933'): "Value of the CDPATH
      ;; environment variable, as a list. Not actually set up until the
      ;; first time you use it." A parameter here for the same reason the
      ;; other defvars are - so a test can bind it.
      ;;--------------------------------------------------------------
      (make-parameter #f))

    (define (cd-path . args)
      ;; The value of the variable, which `cd' fills in on first use.
      ;; GNU Emacs's `cd-path' is a `defvar', so this is its reading face
      ;; and `set!cd-path' its writing one - the same pair the other
      ;; defvars here have.
      ;;--------------------------------------------------------------
      (*cd-path*))

    (define (set!cd-path value)
      (*cd-path* value))

    (define (parse-colon-path search-path)
      ;; GNU Emacs's `parse-colon-path' (`files.el:937'): "Explode a
      ;; search path into a list of directory names... For an empty path
      ;; element (i.e., a leading or trailing separator, or two adjacent
      ;; separators), return nil (meaning `default-directory') as the
      ;; associated list element."
      ;;
      ;; The names are runs of non-separator characters, each turned
      ;; into directory syntax, and each an environment-substituted
      ;; string first - which is `substitute-env-vars', called on the
      ;; whole path before it is split (`:946'). The C's
      ;; `double-slash-special-p' case is for Windows and Cygwin; the
      ;; leading-slash collapse here is the `1' branch.
      ;;--------------------------------------------------------------
      (if (not (string? search-path))
          #f
          (let ((spath (substitute-env-vars search-path)))
            (let loop ((i 0) (start 0) (acc '()))
              (cond
               ((= i (string-length spath))
                (reverse (let ((piece (substring spath start i)))
                           (cons (if (equal? "" piece)
                                     #f
                                     (let* ((dir (file-name-as-directory piece))
                                            ;; the whole run of leading
                                            ;; slashes collapses to one -
                                            ;; `(substring dir (1- (match-end 0)))'
                                            ;; for a run of `//+' on a
                                            ;; system where a double slash is
                                            ;; not special
                                            (run (let loop ((i 0))
                                                   (if (and (< i (string-length dir))
                                                            (char=? #\/ (string-ref dir i)))
                                                       (loop (+ i 1))
                                                       i))))
                                       (if (> run 1) (substring dir (- run 1)) dir)))
                                 acc))))
               ((char=? #\: (string-ref spath i))
                (loop (+ i 1) (+ i 1)
                      (cons (if (= start i)
                                #f
                                (file-name-as-directory (substring spath start i)))
                            acc)))
               (else (loop (+ i 1) start acc)))))))

    ;;----------------------------------------------------------------
    ;; `load-path`, `locate-library` and `read-library-name'
    ;;----------------------------------------------------------------
    ;; GNU Emacs's `locate-library` (`subr.el:3423`) searches `load-path`
    ;; with `locate-file` (`files.el:1113`) and the load suffixes. They
    ;; live here, beside `locate-file`, because `subr.scm` is below this
    ;; library and cannot hold them.
    ;;
    ;; **The variables are this tree's own values**: a library here is a
    ;; Guile module, found through Guile's `%load-path` and named with
    ;; `.scm`, where Emacs builds `load-path` from EMACSLOADPATH and looks
    ;; for `.so`/`.elc`/`.el`. The shape of every function is Emacs's; the
    ;; data is the runtime's.
    (define *load-path* (make-parameter %load-path))
    ;; ^ `load-path` (`lread.c`): "List of directories to search for files
    ;; to load." A parameter because Emacs programs `let`-bind it.

    (define *load-suffixes* (make-parameter '(".scm")))
    ;; ^ `load-suffixes` (`lread.c`): Emacs's default lists the dynamic
    ;; module suffix, `.elc` and `.el`; this tree's libraries are `.scm`.

    (define *load-file-rep-suffixes* (make-parameter '("")))
    ;; ^ `load-file-rep-suffixes` (`lread.c:5623`): "suffixes that
    ;; indicate representations of the same file. This list should
    ;; normally start with the empty string." No compression is ported
    ;; (jka-compr is not here), so the empty string is the whole list.

    (define (get-load-suffixes)
      ;; GNU Emacs's `get-load-suffixes` (`lread.c:961'): "Return the
      ;; suffixes that `load' should try if a suffix is required. This
      ;; uses the variables `load-suffixes' and `load-file-rep-suffixes'."
      ;; The C concatenates each suffix with each representation suffix;
      ;; the module-suffix exemption has no counterpart (there is no
      ;; module suffix here).
      ;;--------------------------------------------------------------
      (let loop ((suffixes (*load-suffixes*)))
        (if (null? suffixes)
            '()
            (append (map (lambda (extension)
                           (string-append (car suffixes) extension))
                         (*load-file-rep-suffixes*))
                    (loop (cdr suffixes))))))

    (define-custom *find-library-source-path* #f
      "Directory to search for Emacs Lisp source files.
If non-nil, `read-library-name' searches this directory instead of
`load-path'."
      :type '(choice (const :tag "Search `load-path'" nil) directory)
      :group 'find-function)

    (define-command (locate-library library . rest)
      ;; GNU Emacs's `locate-library` (`subr.el:3423`): "Show the precise
      ;; file name of Emacs library LIBRARY. ... Optional second arg
      ;; NOSUFFIX non-nil means don't add suffixes ... If the optional
      ;; third arg PATH is specified, that list of directories is used
      ;; instead of `load-path'. When run interactively ... the file name
      ;; is displayed in the echo area."
      ;;--------------------------------------------------------------
      (interactive (list (read-library-name) #f #f #t))
      (let ((nosuffix (and (pair? rest) (car rest)))
            (path (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (interactive-call (and (pair? rest) (pair? (cdr rest))
                                   (pair? (cddr rest)) (caddr rest))))
        (let ((file (locate-file library
                                 (or path (*load-path*))
                                 (append (if nosuffix
                                             '()
                                             (get-load-suffixes))
                                         (*load-file-rep-suffixes*)))))
          (when interactive-call
            (if file
                (message "Library is file %s" (abbreviate-file-name file))
                (message "No library %s in search path" library)))
          file)))

    (define (find-library-suffixes)
      ;; GNU Emacs's `find-library-suffixes` (`find-func.el:206'): the
      ;; load suffixes without the compiled ones ("elc").
      ;;--------------------------------------------------------------
      (let loop ((suffixes (get-load-suffixes)) (acc '()))
        (cond ((null? suffixes) (reverse acc))
              ((string-match "elc" (car suffixes)) (loop (cdr suffixes) acc))
              (else (loop (cdr suffixes) (cons (car suffixes) acc))))))

    (define (locate-file-completion-table dirs suffixes string predicate action)
      ;; GNU Emacs's `locate-file-completion-table` (`files.el:1197'):
      ;; "Do completion for file names passed to `locate-file'."
      ;;
      ;; The comment on the deduplication is the C's: "if we have files
      ;; like \"foo.el\" and \"foo.elc\" ... we try to diffuse this
      ;; tension by stripping the suffix, except when the result is a
      ;; single element".
      ;;--------------------------------------------------------------
      (cond
       ((file-name-absolute-p string)
        (completion-file-name-table string predicate action))
       ((and (pair? action) (eq? (car action) 'boundaries))
        (let* ((suffix (cdr action))
               (dir (file-name-directory-part suffix))
               (end (if dir (- (string-length dir) 1) (string-length suffix))))
          (cons 'boundaries
                (cons (string-length (file-name-directory-part string)) end))))
       (else
        (let* ((names '())
               (fullnames '())
               (suffix (string-append (regexp-opt suffixes #t) "\\'"))
               (string-dir (file-name-directory-part string))
               (string-file (file-name-nondirectory-part string)))
          (for-each
           (lambda (dir)
             (let ((dir (or dir (default-directory))))
               (if string-dir (set! dir (expand-file-name string-dir dir)))
               (when (file-directory-p dir)
                 (for-each
                  (lambda (file)
                    (if (not (string-match suffix file))
                        (set! names (cons file names))
                        (begin
                          (set! fullnames (cons file fullnames))
                          (set! names (cons (substring file 0 (match-beginning 0))
                                            names)))))
                  (file-name-all-completions string-file dir)))))
           dirs)
          ;; "filter out completion-regexp-list, so that M-x load-library
          ;; RET t/x.e TAB finds some files. Also remove elements from
          ;; `names' that matched `string' only when they still had their
          ;; suffix."
          (set! names (all-completions string-file names))
          ;; "Remove duplicates of the first element, so that we can
          ;; easily check if `names' really contains only a single
          ;; element."
          (when (pair? (cdr names))
            (set-cdr! names (delete (car names) (cdr names))))
          (unless (pair? (cdr names))
            (set! names (append names fullnames)))
          (completion-table-with-context
           string-dir names string-file predicate action)))))

    (define *thing-at-point-function* (make-parameter #f))
    ;; ^ The seam to `thing-at-point` (`thingatpt.el`), which
    ;; `read-library-name`'s default guess asks. **`(schemacs thingatpt)`
    ;; cannot be imported here**: it imports `(schemacs core
    ;; shorthands)`, which imports `lisp-mode`, which imports
    ;; `prog-mode`, which imports *this* library - so the compiler sees a
    ;; cycle. thingatpt.scm installs the real function as it loads, as
    ;; every seam with an upward name is installed.

    (define find-function--read-history-library (make<history> '()))
    ;; ^ `find-func.el`'s history for `read-library-name`; the command is
    ;; the only reader, so it is declared beside it (a placement note -
    ;; find-func.el is not ported).

    (define (read-library-name)
      ;; GNU Emacs's `read-library-name` (`find-func.el:338`): "Read and
      ;; return a library name, defaulting to the one near point."
      ;;
      ;; The `function-called-at-point` arm of the default is not
      ;; carried (there is no function obarray to ask); the symbol at
      ;; point is the guess.
      ;;--------------------------------------------------------------
      (let* ((dirs (or (*find-library-source-path*) (*load-path*)))
             (suffixes (find-library-suffixes))
             (guess (*thing-at-point-function*))
             (def (and guess (guess 'symbol)))
             (table (apply-partially locate-file-completion-table dirs suffixes)))
        (when (and def (not (test-completion def table)))
          (set! def #f))
        (completing-read (format-prompt "Library name" def)
                         table #f #f #f
                         find-function--read-history-library def)))
    (define (locate-file filename path . rest)
      ;; GNU Emacs's `locate-file' (`files.el:1113'): "Search for
      ;; FILENAME through PATH. If found, return the absolute file name
      ;; of FILENAME; otherwise return nil."
      ;;
      ;; The C wrapper's symbol forms of PREDICATE - `executable',
      ;; `readable', `writable', `exists' - are the `access' bits, which
      ;; is what `(lread.c:1582') spells with a logior. They are not
      ;; carried: the one caller here passes a procedure.
      ;;--------------------------------------------------------------
      (let ((suffixes (if (pair? rest) (car rest) '()))
            (predicate (if (and (pair? rest) (pair? (cdr rest)))
                           (cadr rest)
                           #f)))
        (locate-file-internal filename path suffixes predicate)))

    (define (exec-path)
      ;; GNU Emacs's `exec-path` (`files.el:1363`): "Return list of
      ;; directories to search programs to run in remote subprocesses.
      ;; ... If `default-directory' is a local directory, this function
      ;; returns the value of the variable `exec-path'."
      ;;
      ;; The variable is `*exec-path*`, `(schemacs process)`'s
      ;; parameter (`callproc.c`'s DEFVAR, the same place Emacs keeps
      ;; it).  A file-name handler on `default-directory` gets the first
      ;; look (`files.el:1369`).
      ;;--------------------------------------------------------------
      (let ((handler (find-file-name-handler (default-directory)
                                             'exec-path)))
        (if handler
            (handler 'exec-path)
            (*exec-path*))))

    (define *exec-suffixes*
      ;; GNU Emacs's `exec-suffixes` (`files.el`): "List of suffixes to
      ;; try for executables. ... used by `executable-find`." The
      ;; defcustom's POSIX value is the one empty suffix.
      ;;--------------------------------------------------------------
      (make-parameter '("")))

    (define (executable-find command . args)
      ;; GNU Emacs's `executable-find` (`files.el:1318`): "Search for
      ;; COMMAND in `exec-path` and return the absolute file name.
      ;; Return nil if COMMAND is not found anywhere in `exec-path`."
      ;;
      ;; The C's predicate is the integer `1` ("Use 1 rather than
      ;; file-executable-p to better match the behavior of call-process");
      ;; the access-bit form of `locate-file`'s predicate is not carried,
      ;; so `file-executable-p` asks the same question of a regular file.
      ;;--------------------------------------------------------------
      (let ((remote (and (pair? args) (car args))))
        (if (and remote (file-remote-p (default-directory)))
            (let ((res (locate-file
                        command
                        (mapcar (lambda (x)
                                  (concat (file-remote-p (default-directory))
                                          x))
                                (exec-path))
                        (*exec-suffixes*)
                        file-executable-p)))
              (if (stringp res) (file-local-name res) #f))
            (let ((default-directory
                   (file-name-quote (default-directory) 'top)))
              (locate-file command (*exec-path*) (*exec-suffixes*)
                           file-executable-p)))))

    (define (cd-absolute dir)
      ;; GNU Emacs's `cd-absolute' (`files.el:962'): "Change current
      ;; directory to given absolute file name DIR."
      ;;
      ;; "Put the name into directory syntax now, because otherwise
      ;; expand-file-name may give some bad results" - the C's own
      ;; comment, and the reason for the order of the first two lines.
      ;; `abbreviate-file-name' is deliberately not called; the C's note
      ;; says why: most buffers never go through here, so abbreviating
      ;; only some of them makes the directory look different for no
      ;; reason.
      ;;--------------------------------------------------------------
      (let* ((dir (file-name-as-directory dir))
             (dir (expand-file-name dir)))
        (if (not (file-directory-p dir))
            ;; the C's two messages (`files.el:973-976'), each built as
            ;; one string - `(error "a" dir)' would put DIR in the
            ;; irritants and print a message without it
            (error (if (file-exists-p dir)
                       (format #f "~a is not a directory" dir)
                       (format #f "~a: no such directory" dir)))
            ;; `(setq default-directory dir)' and `(setq
            ;; list-buffers-directory dir)' are the C's last two lines
            ;; (`files.el:980-981'), and they are Emacs's else *body* -
            ;; which is two forms, so it is a `begin' here. The second is
            ;; what `C-x C-b' shows in the File column for a buffer that
            ;; visits no file, which is why `cd' in `*scratch*' is visible
            ;; there at all. The variable is `menu-bar.el''s and needs no
            ;; definition: this tree's buffer-local variables are a
            ;; per-buffer table keyed by a symbol.
            (begin
              (set!buffer-default-directory (current-buffer) dir)
              (set-buffer-local-value! (current-buffer)
                                       'list-buffers-directory dir)))))

    (define-command (cd dir)
      "Make DIR become the current buffer's default directory.
If your environment includes a `CDPATH' variable, try each one of
that list of directories (separated by occurrences of
`path-separator') when resolving a relative directory name.
The path separator is colon in GNU and GNU-like systems."
      (interactive (list (read-directory-name "Change default directory: "
                                              (default-directory)
                                              (default-directory))))
      ;; The CDPATH list is filled in on first use, as `cd-path' says it
      ;; is, and both the interactive spec and the body need it - so it
      ;; is done here rather than twice.
      (unless (*cd-path*)
        (*cd-path* (or (parse-colon-path (getenv "CDPATH")) (list "./"))))
      (cd-absolute
       (or (locate-file dir (*cd-path*) '()
                        (lambda (f)
                          (and (file-directory-p f) 'dir-ok)))
           (if (getenv "CDPATH")
               (error (format #f
                              "No such directory found via CDPATH environment variable: ~a"
                              dir))
               (error (format #f "No such directory: ~a" dir))))))

    
    ;;----------------------------------------------------------------
    ;; Choosing the major mode: `normal-mode', `set-auto-mode' and the
    ;; four alists they read (files.el:3040-3910)
    ;;
    ;; The alists are Emacs 31.1's own values, emitted from a running
    ;; Emacs - the method `xterm.sld''s decode map and the charset
    ;; registry were transcribed by. Three departures are named here
    ;; rather than left to be found:
    ;;
    ;;   * an entry whose mode this tree has not ported is kept, and
    ;;     `set-auto-mode-0' says "Ignoring unknown mode" for it exactly
    ;;     as Emacs says it for a mode that is not a function. Emacs
    ;;     would have autoloaded it; there is no autoload here.
    ;;   * the entries whose value is a *file-name handler* list -
    ;;     `(nil jka-compr)' and its kin, which Emacs's
    ;;     `file-name-handler-alist' intercepts before `set-auto-mode' is
    ;;     reached - are not in the data: jka-compr is not ported.
    ;;   * the `doc-view' entry of `magic-fallback-mode-alist' carries a
    ;;     raw-byte PDF signature that no Scheme source file can hold
    ;;     without an escape this tree's two readers disagree about.
    ;;------------------------------------------------------------------

    (define-custom *auto-mode-case-fold* #t
      "Non-nil means to try second pass through `auto-mode-alist'.
This means that if the first case-sensitive search through the alist fails
to find a matching major mode, a second case-insensitive search is made.
On systems with case-insensitive file names, this variable is ignored,
since only a single case-insensitive search through the alist is made."
      :type 'boolean :group 'files :version "22.1")
    ;; ^ GNU Emacs's `auto-mode-case-fold' (files.el:3084): "Non-nil
    ;; means to try second pass through `auto-mode-alist'."

    ;; The four alists `set-auto-mode' reads, Emacs 31.1's own values.
    ;; `magic-mode-alist' is empty in Emacs's default too.

    (define *auto-mode-alist*
      (make-parameter (quote (
        ("\\.elc\\'" . elisp-byte-code-mode)
        ("\\.ya?ml\\'" . yaml-ts-mode-maybe)
        ("\\.vr[hi]?\\'" . vera-mode)
        ("\\.tsx\\'" . tsx-ts-mode-maybe)
        ("\\.ts\\'" . typescript-ts-mode-maybe)
        ("\\.rs\\'" . rust-ts-mode-maybe)
        ("\\(?:\\.\\(?:rbw?\\|ru\\|rake\\|thor\\|axlsx\\|jbuilder\\|rabl\\|gemspec\\|podspec\\)\\|/\\(?:Gem\\|Rake\\|Cap\\|Thor\\|Puppet\\|Berks\\|Brew\\|Fast\\|Vagrant\\|Guard\\|Pod\\)file\\)\\'" . ruby-mode)
        ("\\.re?st\\'" . rst-mode)
        ("/\\(?:Pipfile\\|\\.?flake8\\)\\'" . conf-mode)
        ("\\(?:\\.\\(?:p\\(?:th\\|y[iw]?\\)\\)\\|/\\(?:SCons\\(?:\\(?:crip\\|truc\\)t\\)\\)\\)\\'" . python-mode)
        ("/\\.php_cs\\(?:\\.dist\\)?\\'" . php-ts-mode-maybe)
        ("\\.\\(?:php\\|inc\\|stub\\)\\'" . php-ts-mode-maybe)
        ("\\.\\(?:php[s345]?\\|phtml\\)\\'" . php-ts-mode-maybe)
        ;; Emacs's entry here is `("\\.m\\'" . octave-maybe-mode)',
        ;; from octave.el's autoload. octave.el is not ported, and that
        ;; function is the one that decides Octave against Objective-C
        ;; (it looks for `function' at the buffer's start, then removes
        ;; its own entry and re-runs `set-auto-mode'). Without it the
        ;; `objc-mode' entry below is the first `.m' match, which is
        ;; what Emacs chooses for every `.m' file that is not Octave
        ;; code. A real Octave file opening in objc-mode is the
        ;; departure; measured on Emacs 31.1 for a non-Octave file,
        ;; `find-file' gives `objc-mode'.
        ("\\.lua\\'" . lua-mode)
        ("\\.less\\'" . less-css-mode)
        ("\\.[hl]?eex\\'" . heex-ts-mode-maybe)
        ("/go\\.work\\'" . go-work-ts-mode-maybe)
        ("/go\\.mod\\'" . go-mod-ts-mode-maybe)
        ("\\.go\\'" . go-ts-mode-maybe)
        ("mix\\.lock" . elixir-ts-mode-maybe)
        ("\\.exs\\'" . elixir-ts-mode-maybe)
        ("\\.ex\\'" . elixir-ts-mode-maybe)
        ("\\.elixir\\'" . elixir-ts-mode-maybe)
        ("\\.editorconfig\\'" . editorconfig-conf-mode)
        ("\\(?:\\(?:\\(?:Contain\\|Dock\\)erfile\\)\\(?:\\..*\\)?\\|\\.[Dd]ockerfile\\)\\'" . dockerfile-ts-mode-maybe)
        ("\\.scss\\'" . scss-mode)
        ("\\.cs\\'" . csharp-mode)
        ("\\(?:CMakeLists\\.txt\\|\\.cmake\\)\\'" . cmake-ts-mode-maybe)
        ("\\.awk\\'" . awk-mode)
        ("\\.\\(u?lpc\\|pike\\|pmod\\(\\.in\\)?\\)\\'" . pike-mode)
        ("\\.idl\\'" . idl-mode)
        ("\\.java\\'" . java-mode)
        ("\\.m\\'" . objc-mode)
        ("\\.ii\\'" . c++-mode)
        ("\\.i\\'" . c-mode)
        ("\\.lex\\'" . c-mode)
        ("\\.y\\(acc\\)?\\'" . c-mode)
        ("\\.h\\'" . c-or-c++-mode)
        ("\\.c\\'" . c-mode)
        ("\\.\\(CC?\\|HH?\\)\\'" . c++-mode)
        ("\\.[ch]\\(pp\\|xx\\|\\+\\+\\)\\'" . c++-mode)
        ("\\.\\(cc\\|hh\\)\\'" . c++-mode)
        ("\\.\\(bat\\|cmd\\)\\'" . bat-mode)
        ("\\.[sx]?html?\\(\\.[a-zA-Z_]+\\)?\\'" . mhtml-mode)
        ("\\.svgz?\\'" . image-mode)
        ("\\.svgz?\\'" . xml-mode)
        ("\\.x[bp]m\\'" . image-mode)
        ("\\.x[bp]m\\'" . c-mode)
        ("\\.p[bpgn]m\\'" . image-mode)
        ("\\.tiff?\\'" . image-mode)
        ("\\.gif\\'" . image-mode)
        ("\\.png\\'" . image-mode)
        ("\\.jpe?g\\'" . image-mode)
        ("\\.webp\\'" . image-mode)
        ("\\.te?xt\\'" . text-mode)
        ("\\.[tT]e[xX]\\'" . tex-mode)
        ("\\.ins\\'" . tex-mode)
        ("\\.ltx\\'" . latex-mode)
        ("\\.dtx\\'" . doctex-mode)
        ("\\.org\\'" . org-mode)
        ("\\.dir-locals\\(?:-2\\)?\\.el\\'" . lisp-data-mode)
        ("\\.eld\\'" . lisp-data-mode)
        ("eww-bookmarks\\'" . lisp-data-mode)
        ("tramp\\'" . lisp-data-mode)
        ("/archive-contents\\'" . lisp-data-mode)
        ("places\\'" . lisp-data-mode)
        ("\\.emacs-places\\'" . lisp-data-mode)
        ("\\.el\\'" . emacs-lisp-mode)
        ("Project\\.ede\\'" . emacs-lisp-mode)
        ("\\(?:\\.\\(?:scm\\|sls\\|sld\\|stk\\|ss\\|sch\\)\\|/\\.guile\\)\\'" . scheme-mode)
        ("\\.l\\'" . lisp-mode)
        ("\\.li?sp\\'" . lisp-mode)
        ("\\.[fF]\\'" . fortran-mode)
        ("\\.for\\'" . fortran-mode)
        ("\\.p\\'" . pascal-mode)
        ("\\.pas\\'" . pascal-mode)
        ("\\.\\(dpr\\|DPR\\)\\'" . opascal-mode)
        ("\\.\\([pP]\\([Llm]\\|erl\\|od\\)\\|al\\)\\'" . perl-mode)
        ("Imakefile\\'" . makefile-imake-mode)
        ("Makeppfile\\(?:\\.mk\\)?\\'" . makefile-makepp-mode)
        ("\\.makepp\\'" . makefile-makepp-mode)
        ("\\.mk\\'" . makefile-gmake-mode)
        ("\\.make\\'" . makefile-gmake-mode)
        ("[Mm]akefile\\'" . makefile-gmake-mode)
        ("\\.am\\'" . makefile-automake-mode)
        ("\\.texinfo\\'" . texinfo-mode)
        ("\\.te?xi\\'" . texinfo-mode)
        ("\\.[sS]\\'" . asm-mode)
        ("\\.asm\\'" . asm-mode)
        ("\\.css\\'" . css-mode)
        ("\\.mixal\\'" . mixal-mode)
        ("\\.gcov\\'" . compilation-mode)
        ("/[._]?[A-Za-z0-9-]*\\(?:gdbinit\\(?:\\.\\(?:ini?\\|loader\\)\\)?\\|gdb\\.ini\\)\\'" . gdb-script-mode)
        ("-gdb\\.gdb" . gdb-script-mode)
        ("[cC]hange\\.?[lL]og?\\'" . change-log-mode)
        ("[cC]hange[lL]og[-.][0-9]+\\'" . change-log-mode)
        ("\\$CHANGE_LOG\\$\\.TXT" . change-log-mode)
        ("\\.scm\\.[0-9]*\\'" . scheme-mode)
        ("\\.[ckz]?sh\\'\\|\\.shar\\'\\|/\\.z?profile\\'" . sh-mode)
        ("\\.bash\\'" . sh-mode)
        ("/bash-fc\\.[0-9A-Za-z]\\{6\\}\\'" . sh-mode)
        ("\\`/etc/profile\\'" . sh-mode)
        ("/PKGBUILD\\'" . sh-mode)
        ("\\(/\\|\\`\\)\\.\\(bash_\\(profile\\|history\\|log\\(in\\|out\\)\\)\\|z?log\\(in\\|out\\)\\)\\'" . sh-mode)
        ("\\(/\\|\\`\\)\\.\\(shrc\\|zshrc\\|m?kshrc\\|bashrc\\|t?cshrc\\|esrc\\)\\'" . sh-mode)
        ("\\(/\\|\\`\\)\\.\\([kz]shenv\\|xinitrc\\|startxrc\\|xsession\\)\\'" . sh-mode)
        ("\\.m?spec\\'" . sh-mode)
        ("\\.m[mes]\\'" . nroff-mode)
        ("\\.man\\'" . nroff-mode)
        ("\\.sty\\'" . latex-mode)
        ("\\.cl[so]\\'" . latex-mode)
        ("\\.bbl\\'" . latex-mode)
        ("\\.bib\\'" . bibtex-mode)
        ("\\.bst\\'" . bibtex-style-mode)
        ("\\.sql\\'" . sql-mode)
        ("\\(acinclude\\|aclocal\\|acsite\\)\\.m4\\'" . autoconf-mode)
        ("\\.m[4c]\\'" . m4-mode)
        ("\\.mf\\'" . metafont-mode)
        ("\\.mp\\'" . metapost-mode)
        ("\\.vhdl?\\'" . vhdl-mode)
        ("\\.article\\'" . text-mode)
        ("\\.letter\\'" . text-mode)
        ("\\.i?tcl\\'" . tcl-mode)
        ("\\.exp\\'" . tcl-mode)
        ("\\.itk\\'" . tcl-mode)
        ("\\.icn\\'" . icon-mode)
        ("\\.sim\\'" . simula-mode)
        ("\\.mss\\'" . scribe-mode)
        ("\\.f9[05]\\'" . f90-mode)
        ("\\.f0[38]\\'" . f90-mode)
        ("\\.srt\\'" . srecode-template-mode)
        ("\\.prolog\\'" . prolog-mode)
        ("\\.tar\\'" . tar-mode)
        ("\\.\\(arc\\|zip\\|lzh\\|lha\\|zoo\\|[jew]ar\\|xpi\\|rar\\|cbr\\|7z\\|squashfs\\|ARC\\|ZIP\\|LZH\\|LHA\\|ZOO\\|[JEW]AR\\|XPI\\|RAR\\|CBR\\|7Z\\|SQUASHFS\\)\\'" . archive-mode)
        ("\\.oxt\\'" . archive-mode)
        ("\\.\\(deb\\|[oi]pk\\)\\'" . archive-mode)
        ("\\`/tmp/Re" . text-mode)
        ("/Message[0-9]*\\'" . text-mode)
        ("\\`/tmp/fol/" . text-mode)
        ("\\.oak\\'" . scheme-mode)
        ("\\.sgml?\\'" . sgml-mode)
        ("\\.x[ms]l\\'" . xml-mode)
        ("\\.slnx\\'" . xml-mode)
        ("\\.dbk\\'" . xml-mode)
        ("\\.dtd\\'" . sgml-mode)
        ("\\.ds\\(ss\\)?l\\'" . dsssl-mode)
        ("\\.js[mx]?\\'" . javascript-mode)
        ("\\.har\\'" . javascript-mode)
        ("\\.json\\'" . js-json-mode)
        ("\\.[ds]?va?h?\\'" . verilog-mode)
        ("\\.by\\'" . bovine-grammar-mode)
        ("\\.wy\\'" . wisent-grammar-mode)
        ("\\.erts\\'" . erts-mode)
        ("[:/\\]\\..*\\(emacs\\|gnus\\|viper\\)\\'" . emacs-lisp-mode)
        ("\\`\\..*emacs\\'" . emacs-lisp-mode)
        ("[:/]_emacs\\'" . emacs-lisp-mode)
        ("/crontab\\.X*[0-9]+\\'" . shell-script-mode)
        ("\\.ml\\'" . lisp-mode)
        ("\\.ld[si]?\\'" . ld-script-mode)
        ("ld\\.?script\\'" . ld-script-mode)
        ("\\.xs\\'" . c-mode)
        ("\\.x[abdsru]?[cnw]?\\'" . ld-script-mode)
        ("\\.zone\\'" . dns-mode)
        ("\\.soa\\'" . dns-mode)
        ("\\.asd\\'" . lisp-mode)
        ("\\.\\(asn\\|mib\\|smi\\)\\'" . snmp-mode)
        ("\\.\\(as\\|mi\\|sm\\)2\\'" . snmpv2-mode)
        ("\\.\\(diffs?\\|patch\\|rej\\)\\'" . diff-mode)
        ("\\.\\(dif\\|pat\\)\\'" . diff-mode)
        ("\\.[eE]?[pP][sS]\\'" . ps-mode)
        ("\\.\\(?:PDF\\|EPUB\\|CBZ\\|FB2\\|O?XPS\\|DVI\\|OD[FGPST]\\|DOCX\\|XLSX?\\|PPTX?\\|pdf\\|epub\\|cbz\\|fb2\\|o?xps\\|djvu\\|dvi\\|od[fgpst]\\|docx\\|xlsx?\\|pptx?\\)\\'" . doc-view-mode-maybe)
        ("configure\\.\\(ac\\|in\\)\\'" . autoconf-mode)
        ("\\.s\\(v\\|iv\\|ieve\\)\\'" . sieve-mode)
        ("BROWSE\\'" . ebrowse-tree-mode)
        ("\\.ebrowse\\'" . ebrowse-tree-mode)
        ("#\\*mail\\*" . mail-mode)
        ("\\.g\\'" . antlr-mode)
        ("\\.g4\\'" . antlr-v4-mode)
        ("\\.mod\\'" . m2-mode)
        ("\\.ses\\'" . ses-mode)
        ("\\.docbook\\'" . sgml-mode)
        ("\\.com\\'" . dcl-mode)
        ("/config\\.\\(?:bat\\|log\\)\\'" . fundamental-mode)
        ("/\\.?\\(authinfo\\|netrc\\)\\'" . authinfo-mode)
        ("\\.\\(?:[iI][nN][iI]\\|[lL][sS][tT]\\|[rR][eE][gG]\\|[sS][yY][sS]\\)\\'" . conf-mode)
        ("\\.la\\'" . conf-unix-mode)
        ("\\.ppd\\'" . conf-ppd-mode)
        ("java.+\\.conf\\'" . conf-javaprop-mode)
        ("\\.properties\\(?:\\.[a-zA-Z0-9._-]+\\)?\\'" . conf-javaprop-mode)
        ("\\.toml\\'" . conf-toml-mode)
        ("\\.desktop\\'" . conf-desktop-mode)
        ("npmrc\\'" . conf-npmrc-mode)
        ("/\\.redshift\\.conf\\'" . conf-windows-mode)
        ("\\`/etc/\\(?:DIR_COLORS\\|ethers\\|.?fstab\\|.*hosts\\|lesskey\\|login\\.?de\\(?:fs\\|vperm\\)\\|magic\\|mtab\\|pam\\.d/.*\\|permissions\\(?:\\.d/.+\\)?\\|protocols\\|rpc\\|services\\)\\'" . conf-space-mode)
        ("\\`/etc/\\(?:acpid?/.+\\|aliases\\(?:\\.d/.+\\)?\\|default/.+\\|group-?\\|hosts\\..+\\|inittab\\|ksysguarddrc\\|opera6rc\\|passwd-?\\|shadow-?\\|sysconfig/.+\\)\\'" . conf-mode)
        ("[cC]hange[lL]og[-.][-0-9a-z]+\\'" . change-log-mode)
        ("/\\.?\\(?:gitconfig\\|gnokiirc\\|hgrc\\|kde.*rc\\|mime\\.types\\|wgetrc\\)\\'" . conf-mode)
        ("/\\.mailmap\\'" . conf-unix-mode)
        ("/\\.\\(?:asound\\|enigma\\|fetchmail\\|gltron\\|gtk\\|hxplayer\\|mairix\\|mbsync\\|msmtp\\|net\\|neverball\\|nvidia-settings-\\|offlineimap\\|qt/.+\\|realplayer\\|reportbug\\|rtorrent\\.\\|screen\\|scummvm\\|sversion\\|sylpheed/.+\\|xmp\\)rc\\'" . conf-mode)
        ("/\\.\\(?:gdbtkinit\\|grip\\|mpdconf\\|notmuch-config\\|orbital/.+txt\\|rhosts\\|tuxracer/options\\)\\'" . conf-mode)
        ("/\\.?X\\(?:default\\|resource\\|re\\)s\\>" . conf-xdefaults-mode)
        ("/X11.+app-defaults/\\|\\.ad\\'" . conf-xdefaults-mode)
        ("/X11.+locale/.+/Compose\\'" . conf-colon-mode)
        ("/X11.+locale/compose\\.dir\\'" . conf-javaprop-mode)
        ("[/.]c\\(?:on\\)?f\\(?:i?g\\)?\\(?:\\.[a-zA-Z0-9._-]+\\)?\\'" . conf-mode-maybe)
        ("\\.[1-9]\\'" . nroff-mode)
        ("\\.avif\\'" . image-mode)
        ("\\.art\\'" . image-mode)
        ("\\.avs\\'" . image-mode)
        ("\\.bmp\\'" . image-mode)
        ("\\.cmyk\\'" . image-mode)
        ("\\.cmyka\\'" . image-mode)
        ("\\.crw\\'" . image-mode)
        ("\\.dcm\\'" . image-mode)
        ("\\.dcr\\'" . image-mode)
        ("\\.dcx\\'" . image-mode)
        ("\\.dng\\'" . image-mode)
        ("\\.dpx\\'" . image-mode)
        ("\\.fax\\'" . image-mode)
        ("\\.heic\\'" . image-mode)
        ("\\.hrz\\'" . image-mode)
        ("\\.icb\\'" . image-mode)
        ("\\.icc\\'" . image-mode)
        ("\\.icm\\'" . image-mode)
        ("\\.ico\\'" . image-mode)
        ("\\.icon\\'" . image-mode)
        ("\\.jbg\\'" . image-mode)
        ("\\.jbig\\'" . image-mode)
        ("\\.jng\\'" . image-mode)
        ("\\.jnx\\'" . image-mode)
        ("\\.miff\\'" . image-mode)
        ("\\.mng\\'" . image-mode)
        ("\\.mvg\\'" . image-mode)
        ("\\.otb\\'" . image-mode)
        ("\\.p7\\'" . image-mode)
        ("\\.pcx\\'" . image-mode)
        ("\\.pdb\\'" . image-mode)
        ("\\.pfa\\'" . image-mode)
        ("\\.pfb\\'" . image-mode)
        ("\\.picon\\'" . image-mode)
        ("\\.pict\\'" . image-mode)
        ("\\.rgb\\'" . image-mode)
        ("\\.rgba\\'" . image-mode)
        ("\\.six\\'" . image-mode)
        ("\\.tga\\'" . image-mode)
        ("\\.wbmp\\'" . image-mode)
        ("\\.wmf\\'" . image-mode)
        ("\\.wpg\\'" . image-mode)
        ("\\.xcf\\'" . image-mode)
        ("\\.xmp\\'" . image-mode)
        ("\\.xwd\\'" . image-mode)
        ("\\.yuv\\'" . image-mode)
        ("\\.tgz\\'" . tar-mode)
        ("\\.tbz2?\\'" . tar-mode)
        ("\\.txz\\'" . tar-mode)
        ("\\.tzst\\'" . tar-mode)
        ))))

    (define *magic-fallback-mode-alist*
      (make-parameter (quote (
        (image-type-auto-detected-p . image-mode)
        ("\\(PK00\\)?[P]K" . archive-mode)
        ("\\(?:<\\?xml[ 	
]+[^>]*>\\)?[ 	
]*<\\(?:!--\\(?:[^-]\\|-[^-]\\)*-->[ 	
]*<\\)*\\(?:!DOCTYPE[ 	
]+[^>]*>[ 	
]*<[ 	
]*\\(?:!--\\(?:[^-]\\|-[^-]\\)*-->[ 	
]*<\\)*\\)?[Hh][Tt][Mm][Ll]" . mhtml-mode)
        ("<![Dd][Oo][Cc][Tt][Yy][Pp][Ee][ 	
]+[Hh][Tt][Mm][Ll]" . mhtml-mode)
        ("<\\?xml " . xml-mode)
        ("[ 	
]*<\\(?:!--\\(?:[^-]\\|-[^-]\\)*-->[ 	
]*<\\)*!DOCTYPE " . sgml-mode)
        ("%!PS" . ps-mode)
        ("# xmcd " . conf-unix-mode)
        ))))

    (define *interpreter-mode-alist*
      (make-parameter (quote (
        ("j?ruby\\(?:[0-9.]+\\)" . ruby-mode)
        ("jruby" . ruby-mode)
        ("rbx" . ruby-mode)
        ("ruby" . ruby-mode)
        ("python[0-9.]*" . python-mode)
        ("php\\(?:-?[34578]\\(?:\\.[0-9]+\\)*\\)?" . php-ts-mode-maybe)
        ("lua" . lua-mode)
        ("rhino" . js-mode)
        ("gjs" . js-mode)
        ("nodejs" . js-mode)
        ("node" . js-mode)
        ("gawk" . awk-mode)
        ("nawk" . awk-mode)
        ("mawk" . awk-mode)
        ("awk" . awk-mode)
        ("pike" . pike-mode)
        ("\\(mini\\)?perl5?" . perl-mode)
        ("wishx?" . tcl-mode)
        ("tcl\\(sh\\)?" . tcl-mode)
        ("expect" . tcl-mode)
        ("octave" . octave-mode)
        ("scm" . scheme-mode)
        ("[acjkwz]sh" . sh-mode)
        ("r?bash2?" . sh-mode)
        ("dash" . sh-mode)
        ("mksh" . sh-mode)
        ("\\(dt\\|pd\\|w\\)ksh" . sh-mode)
        ("es" . sh-mode)
        ("i?tcsh" . sh-mode)
        ("oash" . sh-mode)
        ("rc" . sh-mode)
        ("rpm" . sh-mode)
        ("sh5?" . sh-mode)
        ("tail" . text-mode)
        ("more" . text-mode)
        ("less" . text-mode)
        ("pg" . text-mode)
        ("make" . makefile-gmake-mode)
        ("guile" . scheme-mode)
        ("clisp" . lisp-mode)
        ("emacs" . emacs-lisp-mode)
        ))))

    ;; The `;;;###autoload' alist entries of the external modes this tree
    ;; carries. In Emacs the cookie sits on an `(add-to-list
    ;; 'auto-mode-alist ...)' form in the package's own file, and
    ;; `loaddefs.el' *executes* that form when the autoloads are built -
    ;; so the entry is in the alist before the mode itself is loaded.
    ;; Without the same arrangement here, `C-x C-f x.groovy' matched no
    ;; entry at all until something had loaded `groovy-mode': measured,
    ;; the buffer stayed in fundamental-mode on the first visit.
    ;; `groovy-mode.scm' still adds these when it loads, as its source
    ;; says; `add-to-list' dedupes them.
    (for-each (lambda (entry) (add-to-list *auto-mode-alist* entry))
              '(("\\.g\\(?:ant\\|roovy\\|radle\\)\\'" . groovy-mode)
                ("/Jenkinsfile\\'" . groovy-mode)))
    (for-each (lambda (entry) (add-to-list *interpreter-mode-alist* entry))
              '(("groovy" . groovy-mode)))


    (define *magic-mode-alist* (make-parameter '()))
    ;; ^ GNU Emacs's `magic-mode-alist' (files.el:3959): "Alist of regexp
    ;; or function versus major modes for `set-auto-mode' to match against
    ;; buffer contents at the start." It is empty in Emacs 31's default.

    (define *magic-mode-regexp-match-limit* (make-parameter 4000))
    ;; ^ GNU Emacs's `magic-mode-regexp-match-limit': "Limit on number of
    ;; characters scanned by `magic-mode-alist'."

    (define *auto-mode-interpreter-regexp*
      (make-parameter
      ;; GNU Emacs's `auto-mode-interpreter-regexp' (files.el:3936), the
      ;; C's `concat` written out - "Regexp matching interpreters, for
      ;; file mode determination."
      (string-append
       "#![ \t]*"
       "\\("
       "[^ \t\n]*/bin/env[ \t]*"
       "\\(?:"
       "\\(?:-[0a-z]*S[ \t]*\\|--split-string=\\)"
       "\\(?:-[^ \t\n]+[ \t]+\\)*"
       "\\(?:[^ \t\n]+=[^ \t\n]*[ \t]+\\)*"
       "\\)?"
       "\\)?"
       "\\([^ \t\n]+\\)")))

    (define *inhibit-local-variables-regexps*
      (make-parameter
      ;; GNU Emacs's `inhibit-local-variables-regexps' (files.el:3908).
      '("\\.tar\\'" "\\.t[bg]z\\'"
        "\\.arc\\'" "\\.zip\\'" "\\.lzh\\'" "\\.lha\\'"
        "\\.zoo\\'" "\\.[jew]ar\\'" "\\.xpi\\'" "\\.rar\\'"
        "\\.7z\\'"
        "\\.sx[dmicw]\\'" "\\.odt\\'"
        "\\.diff\\'" "\\.patch\\'"
        "\\.tiff?\\'" "\\.gif\\'" "\\.png\\'" "\\.jpe?g\\'")))

    (define *inhibit-local-variables-suffixes* (make-parameter '(".~" ".swp" ".swo" ".orig" ".rej")))
    (define *inhibit-local-variables-ignore-case* (make-parameter #f))
    (define-custom *enable-local-variables* #t
      "Control use of local variables in files you visit.
The value can be t, nil, :safe, :all, or something else.

A value of t means file local variables specifications are obeyed
if all the specified variable values are safe; if any values are
not safe, Emacs queries you, once, whether to set them all.
(When you say yes to certain values, they are remembered as safe.)

:safe means set the safe variables, and ignore the rest.
:all means set all variables, whether safe or not.
 (Don't set it permanently to :all.)
A value of nil means always ignore the file local variables.

Any other value means always query you once whether to set them all.
(When you say yes to certain values, they are remembered as safe, but
this has no effect when `enable-local-variables' is \"something else\".)

This variable also controls use of major modes specified in
a -*- line.

The command \\[normal-mode], when used interactively,
always obeys file local variable specifications and the -*- line,
and ignores this variable.

Also see the `permanently-enabled-local-variables' and
`safe-local-variable-directories' variables."
      :type '(choice (const :tag "Query Unsafe" t) (const :tag "Safe Only" :safe) (const :tag "Do all" :all) (const :tag "Ignore" nil) (other :tag "Query" other)) :group 'find-file)
    (define *local-enable-local-variables* (make-parameter #t))
    ;; ^ GNU Emacs's `inhibit-local-variables-suffixes' (`compile.el'? no:
    ;; files.el:3920), `inhibit-local-variables-ignore-case',
    ;; `enable-local-variables' (files.el:3990) and
    ;; `local-enable-local-variables' (files.el:4020). They are read by
    ;; `inhibit-local-variables-p' and by `set-auto-mode'.

    (define (inhibit-local-variables-p)
      ;; GNU Emacs's `inhibit-local-variables-p': "Return non-nil if file
      ;; local variables should be ignored."
      ;;--------------------------------------------------------------
      (let ((name (if (buffer-file-name)
                      (file-name-sans-versions (buffer-file-name))
                      (buffer-name)))
            (case-fold (*inhibit-local-variables-ignore-case*)))
        (parameterize ((*case-fold-search* case-fold))
          (let loop ((sufs (*inhibit-local-variables-suffixes*)))
            (cond ((null? sufs) #f)
                  ((string-match (car sufs) name)
                   (loop '()))
                  (else (loop (cdr sufs)))))
          (let loop ((temp (*inhibit-local-variables-regexps*)))
            (cond ((null? temp) #f)
                  ((string-match (car temp) name) temp)
                  (else (loop (cdr temp))))))))

    (define-custom *major-mode-remap-alist* '()
      "Alist mapping file-specified modes to alternative modes.
Each entry is of the form (MODE . FUNCTION) which means that in place
of activating the major mode MODE (specified via something like
`auto-mode-alist', file-local variables, ...) we actually call FUNCTION
instead.
FUNCTION is typically a major mode which \"does the same thing\" as
MODE, but can also be nil to hide other entries (either in this var or
in `major-mode-remap-defaults') and means that we should call MODE."
      :type '(alist :tag "Remappings" :key-type (symbol :tag "From major mode") :value-type (function :tag "To mode (or function)")))
    (define *major-mode-remap-defaults* (make-parameter '()))
    ;; ^ GNU Emacs's `major-mode-remap-alist' and
    ;; `major-mode-remap-defaults' (files.el:3786, :3800): "Alist mapping
    ;; file-specified modes to alternative modes."

    (define (major-mode-remap mode)
      ;; GNU Emacs's `major-mode-remap' (files.el:3805): "Return the
      ;; function to use to enable MODE."
      ;;--------------------------------------------------------------
      ;; Elisp's `(cdr nil)' is nil; `(cdr #f)' here is an error, so the
      ;; cell is tested before it is taken apart.
      (let ((cell (or (assq mode (*major-mode-remap-alist*))
                      (assq mode (*major-mode-remap-defaults*)))))
        (if cell (cdr cell) mode)))

    (define %mode-autoloads
      ;; **This tree's stand-in for an autoload cookie.** In Emacs every
      ;; mode `auto-mode-alist' can name is autoloadable: the mode file
      ;; carries `;;;###autoload', `loaddefs.el' turns it into an
      ;; `autoload' form, and `(functionp mode)' is true before the mode
      ;; is loaded. A library here is only reachable by importing it, so
      ;; the modes this tree has are named with the library their Emacs
      ;; file became, and `%mode-function' loads one on first use - the
      ;; same moment Emacs's autoload fires.
      ;;--------------------------------------------------------------
      '((git-rebase-mode . (schemacs external magit git-rebase))
        (c-mode . (schemacs progmodes cc-mode))
        (c++-mode . (schemacs progmodes cc-mode))
        (c-or-c++-mode . (schemacs progmodes cc-mode))
        (objc-mode . (schemacs progmodes cc-mode))
        (java-mode . (schemacs progmodes cc-mode))
        (idl-mode . (schemacs progmodes cc-mode))
        (pike-mode . (schemacs progmodes cc-mode))
        (awk-mode . (schemacs progmodes cc-mode))
        (scheme-mode . (schemacs progmodes scheme))
        (emacs-lisp-mode . (schemacs progmodes elisp-mode))
        (lisp-interaction-mode . (schemacs progmodes elisp-mode))
        (lisp-mode . (schemacs core lisp-mode))
        (lisp-data-mode . (schemacs core lisp-mode))
        ;; The Groovy modes are `schemacs/external' - an outside package
        ;; this tree carries, not part of the editor - and this is the
        ;; `;;;###autoload' cookie that makes `C-x C-f x.groovy' find the
        ;; mode, as Emacs's package autoloads do. `grails-mode' and
        ;; `groovy-electric-mode' are minor modes with no file-name
        ;; claim; a user's init imports their libraries, as it would
        ;; `require' them.
        (groovy-mode . (schemacs external groovy-modes groovy-mode))
        (text-mode . (schemacs textmodes text-mode))))

    (define (%autoload-mode mode)
      ;; Load the library MODE's autoload entry names, if there is one.
      ;; `resolve-module' loads a library that is not loaded yet - which
      ;; is what makes its `define-derived-mode' register the command.
      ;;--------------------------------------------------------------
      (let ((entry (assq mode %mode-autoloads)))
        (when entry
          (resolve-module (cdr entry)))
        entry))

    (define (%mode-function mode)
      ;; The procedure MODE names, or #f. Emacs's `(functionp mode)':
      ;; a mode is a symbol whose function cell is the command, and this
      ;; tree's command table is where a name resolves to one - after
      ;; its library has been loaded, if it is one this tree has.
      ;;--------------------------------------------------------------
      (cond ((procedure? mode) mode)
            ((symbol? mode)
             (or (let ((record (command-record-named mode)))
                   (and record (command-value-of record)))
                 (begin
                   (%autoload-mode mode)
                   (let ((record (command-record-named mode)))
                     (and record (command-value-of record))))))
            (else #f)))

    (define (%set-auto-mode-last)
      (buffer-local-value (current-buffer) 'set-auto-mode--last #f))
    (define (%set!set-auto-mode-last! value)
      (set-buffer-local-value! (current-buffer) 'set-auto-mode--last value))

    (define (set-auto-mode-0 mode keep-mode-if-same)
      ;; GNU Emacs's `set-auto-mode-0' (files.el:3815): "Apply MODE and
      ;; return it. If optional arg KEEP-MODE-IF-SAME is non-nil, MODE is
      ;; chased of any aliases and compared to current major mode. If they
      ;; are the same, do nothing and return `:keep'. Return nil if MODE
      ;; could not be applied."
      ;;
      ;; The C's alias chase is `(indirect-function mode)': two names for
      ;; one command compare equal. Here it is the two procedures, which
      ;; is what the command table resolved them to.
      ;;
      ;; **A name with no function gets Emacs's message**, "Ignoring
      ;; unknown mode" - with `%mode-autoloads` in place this fires only
      ;; for a mode this tree has not ported, since every name in Emacs's
      ;; own alist is autoloadable there.
      ;;--------------------------------------------------------------
      (if (not mode)
          #f
        (let ((last (%set-auto-mode-last)))
          (if (and keep-mode-if-same
                   (or (eq? (%mode-function mode) (%mode-function (major-mode)))
                       (and last
                            (eq? mode (car last))
                            (eq? (major-mode) (cdr last)))))
              'keep
              (let ((modefun (major-mode-remap mode)))
                (if (not (%mode-function modefun))
                    (begin
                      (message "Ignoring unknown mode `%s'%s"
                               mode
                               (if (eq? mode modefun)
                                   ""
                                   (format #f " (remapped to `~S')" modefun)))
                      #f)
                    (begin
                      ((%mode-function modefun))
                      (unless (or (eq? mode (major-mode))
                                  (buffer-local-value (current-buffer)
                                                      'set-auto-mode--last #f))
                        (%set!set-auto-mode-last! (cons mode (major-mode))))
                      mode)))))))

    (define *file-auto-mode-skip* "^\\\\(#!\\\\|'\\\\\\\\\"\\\\)")
    ;; ^ GNU Emacs's `file-auto-mode-skip' (files.el:3843): "Regexp of
    ;; lines to skip when looking for file-local settings."

    (define (set-auto-mode-1)
      ;; GNU Emacs's `set-auto-mode-1' (files.el:3848): "Find the -*-
      ;; spec in the buffer. Call with point at the place to start
      ;; searching from. If one is found, set point to the beginning and
      ;; return the position of the end. Otherwise, return nil."
      ;;--------------------------------------------------------------
      (let ((beg #f) (end #f))
        (and
         (not (inhibit-local-variables-p))
         (search-forward "-*-" (line-end-position
                                (if (looking-at *file-auto-mode-skip*) 2 1))
                         #t)
         (begin
           (skip-chars-forward " \t")
           (set! beg (point))
           (search-forward "-*-" (line-end-position) #t))
         (begin
           (forward-char -3)
           (skip-chars-backward " \t")
           (set! end (point))
           (set! beg (min beg end))
           (goto-char beg)
           end))))

    (define (set-auto-mode--from-matching-alist-entry alist name
                                                      case-insensitive
                                                      keep-mode-if-same
                                                      dir-local)
      ;; GNU Emacs's `set-auto-mode--from-matching-alist-entry'
      ;; (files.el:3568): "Find first matching entry in ALIST for file
      ;; NAME."
      ;;
      ;; The C's `(REGEXP MODE t)' third element is kept: such an entry
      ;; shortens NAME to the text before the match and goes round again,
      ;; which is what makes the entry *incremental*.
      ;;--------------------------------------------------------------
      (let ((was-set #f)
            (name name))
        (let loop ()
          (let* ((newmode
                  (if case-insensitive
                      (parameterize ((*case-fold-search* #t))
                        (assoc-default name alist string-match))
                      (or (parameterize ((*case-fold-search* #f))
                            (assoc-default name alist string-match))
                          (and (*auto-mode-case-fold*)
                               (parameterize ((*case-fold-search* #t))
                                 (assoc-default name alist string-match))))))
                 ;; **`and`, not `when`**: a `when` whose test fails
                 ;; answers the unspecified value, which is *true* in
                 ;; Scheme - so `(if mode-t (loop) ...)` below looped for
                 ;; ever on the first plain `(REGEXP . MODE)` entry.
                 (mode-t (and newmode
                              (not (procedure? newmode))
                              (pair? newmode)
                              (cadr newmode)
                              (begin
                                (set! name (substring name 0
                                                      (match-beginning 0)))
                                (car newmode))))
                 (mode (or mode-t newmode)))
            (when newmode
              (if (and dir-local (not (set-auto-mode--dir-local-valid-p mode)))
                  (message "Ignoring invalid mode `%S'" mode)
                  (begin
                    (set-auto-mode-0 mode keep-mode-if-same)
                    (set! was-set #t))))
            (if mode-t (loop) was-set)))))

    (define (set-auto-mode--dir-local-valid-p mode)
      ;; GNU Emacs's `set-auto-mode--dir-local-valid-p' (files.el:3628):
      ;; "Say whether MODE can be used in a .dir-local.el
      ;; `auto-mode-alist'." `provided-mode-derived-p' is not carried - a
      ;; mode's parent is not recorded here - so the `special-mode' half
      ;; answers false, which is the same answer for every mode that is a
      ;; command.
      ;;--------------------------------------------------------------
      (and (symbol? mode)
           (string-suffix-p "-mode" (symbol->string mode))
           (command-record-named mode)
           #t))

    (define (set-auto-mode--apply-alist alist keep-mode-if-same dir-local)
      ;; GNU Emacs's `set-auto-mode--apply-alist' (files.el:3605).
      ;;--------------------------------------------------------------
      (if (buffer-file-name)
          (let ((name (file-name-sans-versions (buffer-file-name))))
            (set-auto-mode--from-matching-alist-entry
             alist name
             (file-name-case-insensitive-p (buffer-file-name))
             keep-mode-if-same dir-local))
          #f))

    (define (set-auto-mode . rest)
      ;; GNU Emacs's `set-auto-mode' (files.el:3635): "Select major mode
      ;; appropriate for current buffer."
      ;;
      ;; The steps are the C's, in the C's order, with three named gaps:
      ;; the `auto-mode-alist' entry a `.dir-locals.scm' may supply, the
      ;; `Local Variables:` block (`hack-local-variables`, which needs a
      ;; Lisp value reader this tree has not got), and the
      ;; `narrow-to-region` around the magic alists' scan (there is no
      ;; narrowing here; `looking-at` would read past the limit, and the
      ;; default alists match a first line).
      ;;--------------------------------------------------------------
      (let ((keep-mode-if-same (if (pair? rest) (car rest) #f))
            (try-locals (not (inhibit-local-variables-p))))
        (let ((modes '()))
          ;; Look for -*-MODENAME-*- or -*- ... mode: MODENAME; ... -*-
          (save-excursion
            (goto-char (point-min))
            (skip-chars-forward " \t\n")
            (and (*enable-local-variables*)
                 try-locals
                 (let ((end (set-auto-mode-1)))
                   (when end
                     (if (save-excursion (search-forward ":" end #t))
                         (let loop ()
                           (when (parameterize ((*case-fold-search* #t))
                                   (or (and (looking-at "mode:")
                                            (goto-char (match-end 0)))
                                       (re-search-forward "[ \t;]mode:" end #t)))
                             (skip-chars-forward " \t")
                             (let ((beg (point)))
                               (if (search-forward ";" end #t)
                                   (forward-char -1)
                                   (goto-char end))
                               (skip-chars-backward " \t")
                               (set! modes
                                     (cons (string->symbol
                                            (string-append
                                             (downcase (buffer-substring beg (point)))
                                             "-mode"))
                                           modes)))
                             (loop)))
                         (if (< (point) end)
                             (set! modes
                                   (cons (string->symbol
                                          (string-append
                                           (downcase (buffer-substring (point) end))
                                           "-mode"))
                                         modes))))))))
          (or
           ;; If we found modes to use, invoke them now.
           (let ((done #f)
                 (modes (reverse modes)))
             (let loop ((rest modes))
               (unless (null? rest)
                 (unless (eq? done 'keep)
                   (let ((res (set-auto-mode-0 (car rest) keep-mode-if-same)))
                     (set! done (or res done))))
                 (loop (cdr rest))))
             done)
           ;; "Check for an `auto-mode-alist' entry in dir-locals" - not
           ;; carried: there are no directory-local variables.
           #f
           ;; The interpreter on the first line.
           (let* ((interp (save-excursion
                            (goto-char (point-min))
                            (if (looking-at (*auto-mode-interpreter-regexp*))
                                (match-string 2)
                                #f)))
                  (mode (and interp
                             (assoc-default
                              (file-name-nondirectory-part interp)
                              (map (lambda (e)
                                     (cons (format #f "\\`~a\\'" (car e)) (cdr e)))
                                   (*interpreter-mode-alist*))
                              string-match-p))))
             (set-auto-mode-0 mode keep-mode-if-same))
           ;; The buffer beginning against `magic-mode-alist'.
           (let ((mode (save-excursion
                         (goto-char (point-min))
                         (assoc-default
                          #f (*magic-mode-alist*)
                          (lambda (re dummy)
                            (cond ((procedure? re) (re))
                                  ((string? re)
                                   (parameterize ((*case-fold-search* #f))
                                     (looking-at re)))
                                  ;; "an element can also be a function to
                                  ;; call": a *symbol* names it in Elisp,
                                  ;; and the command table is this tree's
                                  ;; only name-to-procedure path. An
                                  ;; unported matcher (`image-type-auto-
                                  ;; detected-p', in the default
                                  ;; `magic-fallback-mode-alist') matches
                                  ;; nothing rather than erroring.
                                  ((symbol? re)
                                   (let ((f (%mode-function re)))
                                     (and f (f))))
                                  (else
                                   (error "Problem in magic-mode-alist with element %s" re))))))))
             (set-auto-mode-0 mode keep-mode-if-same))
           ;; The file name against `auto-mode-alist`.
           (set-auto-mode--apply-alist (*auto-mode-alist*) keep-mode-if-same #f)
           ;; The buffer beginning against `magic-fallback-mode-alist`.
           (let ((mode (save-excursion
                         (goto-char (point-min))
                         (assoc-default
                          #f (*magic-fallback-mode-alist*)
                          (lambda (re dummy)
                            (cond ((procedure? re) (re))
                                  ((string? re)
                                   (parameterize ((*case-fold-search* #f))
                                     (looking-at re)))
                                  ;; see the note on the same arm above
                                  ((symbol? re)
                                   (let ((f (%mode-function re)))
                                     (and f (f))))
                                  (else
                                   (error "Problem with magic-fallback-mode-alist element: %s" re))))))))
             (set-auto-mode-0 mode keep-mode-if-same))))))


    ;;----------------------------------------------------------------
    ;; File-local variables - `hack-local-variables' and its machinery
    ;;
    ;; The parser and the safety filter are Emacs's, step for step. Two
    ;; named departures: a value is read with Scheme's reader and the
    ;; local-variables text's `nil'/`t' are turned into this tree's
    ;; `#f'/`#t' (`%file-local-variable-datum') - that text is Emacs's
    ;; file format, not this tree's data; and `eval:' forms are not
    ;; applied at all, because evaluating Emacs Lisp is not something
    ;; this tree can do - the filter still classifies them, and applying
    ;; one says so. Directory-local variables (`.dir-locals.scm', whose
    ;; data is Scheme's) are ported below, after
    ;; `hack-local-variables'.
    ;;----------------------------------------------------------------

    (define-custom *enable-local-eval* #t
      "Control processing of the \"eval\" variable in local variable lists.
If t, process `eval' local variables without asking.
If nil, ignore `eval' local variables.
If anything else, ask the user before processing each."
      :type 'boolean
      :group 'find-file)

    (define-custom *safe-local-variable-values* '()
      "List of variable-value pairs that are considered safe.
Each element is a cons cell (VAR . VAL), where VAR is a variable
symbol and VAL is a value that is considered safe."
      :type 'alist
      :group 'find-file)

    (define-custom *ignored-local-variable-values* '()
      "List of variable-value pairs that should always be ignored."
      :type 'alist
      :group 'find-file)

    (define-custom *safe-local-eval-forms* '()
      "Expressions that are considered safe in an `eval:' local variable.
This tree cannot evaluate Emacs Lisp, so the list is carried for the
filter's shape and its members are never run."
      :type '(repeat sexp)
      :group 'find-file)

    (define-custom *safe-local-variable-directories* '()
      "A list of directories where local variables are always enabled.
Directory-local variables loaded from these directories, such as the
variables in .dir-locals.scm, will be enabled even if they are risky.
The names of the directories in the list must be absolute, and must
end in a slash.  Remote directories can be included if the
variable `enable-remote-dir-locals' is non-nil."
      :version "30.1"
      :type '(repeat string)
      :risky #t
      :group 'find-file)

    (define *ignored-local-variables*
      (make-parameter
       '(ignored-local-variables safe-local-variable-values
         file-local-variables-alist dir-local-variables-alist)))
    ;; ^ `files.el:3886`. The names are the symbols a *file* writes, which
    ;; is what the filter compares against; this tree's own parameters
    ;; carry the asterisks the convention gives them.
    ;;
    ;; **A parameter, not a plain define**: Magit's
    ;; `magit-hack-dir-local-variables` `let`-binds it around
    ;; `hack-dir-local-variables-non-file-buffer`, which is the test the
    ;; convention gives (a variable a ported `let` binds is a parameter
    ;; and cannot be anything else).

    (define (file-local-variables-alist . buffer)
      ;; GNU Emacs's buffer-local `file-local-variables-alist'
      ;; (`files.el:4002`): "Alist of file-local variable settings in the
      ;; current buffer." Empty is `'()` here, and every emptiness test
      ;; below is a `pair?` test - `'()` is true in Scheme.
      ;;--------------------------------------------------------------
      (buffer-local-value (or (and (pair? buffer) (car buffer)) (current-buffer))
                          'file-local-variables-alist '()))

    (define (set!file-local-variables-alist value . buffer)
      (set-buffer-local-value!
       (or (and (pair? buffer) (car buffer)) (current-buffer))
       'file-local-variables-alist value))

    (define (dir-local-variables-alist . buffer)
      ;; GNU Emacs's buffer-local `dir-local-variables-alist`
      ;; (`files.el:4012`): "Alist of directory-local variable settings
      ;; in the current buffer. Each element is of the form (VAR .
      ;; VALUE)." `hack-dir-local-variables` fills it; the filter reads
      ;; it when file-local settings override a dir-local of the same
      ;; name.
      ;;--------------------------------------------------------------
      (buffer-local-value (or (and (pair? buffer) (car buffer)) (current-buffer))
                          'dir-local-variables-alist '()))
    (define (set!dir-local-variables-alist value . buffer)
      (set-buffer-local-value!
       (or (and (pair? buffer) (car buffer)) (current-buffer))
       'dir-local-variables-alist value))

    (define *before-hack-local-variables-hook* (make-parameter '()))
    (define *hack-local-variables-hook* (make-parameter '()))
    ;; ^ `files.el:3892` and `:4018`, normal hooks.

    (define permanently-enabled-local-variables
      '(lexical-binding read-symbol-shorthands))
    ;; ^ `files.el:4028`.

    (define hack-local-variable-regexp
      ;; `files.el:4155`: "[ \t]*\\([^][;\"'?()\\ \t\n]+\\)[ \t]*:[ \t]*"
      ;; written as a Scheme string: the `\\` in the class is one literal
      ;; backslash, which is `\\\\` here.
      "[ \t]*\\([^][;\"'?()\\\\ \t\n]+\\)[ \t]*:[ \t]*")

    (define (%file-local-variable-datum datum)
      ;; Turn the datum a file's local-variables text carries into this
      ;; tree's object: the text writes Emacs Lisp's `nil' and `t', and
      ;; they are this tree's `#f' and `#t'; every other symbol is the
      ;; symbol it names. This is a data translation, not an Elisp
      ;; evaluator - and it is only for the `-*-' line and the
      ;; `Local Variables:' block, which are Emacs's *file format*.
      ;; Directory-local files are Scheme data and take no translation.
      ;; A Scheme reader cannot read Elisp's `?c' and `#<...>' forms;
      ;; they are named departures of the value reader.
      ;;--------------------------------------------------------------
      (cond ((eq? datum 'nil) #f)
            ((eq? datum 't) #t)
            ((pair? datum)
             (cons (%file-local-variable-datum (car datum))
                   (%file-local-variable-datum (cdr datum))))
            ((vector? datum)
             (list->vector (map %file-local-variable-datum
                                (vector->list datum))))
            (else datum)))

    (define (%read-local-variable-value string)
      ;; Emacs's `(read (current-buffer))' over the value text; the
      ;; second answer is how many characters it consumed, which is what
      ;; advancing point past the value needs (`read` moves the buffer's
      ;; point in Emacs). The port's column is that count - the text is
      ;; one line.
      ;;--------------------------------------------------------------
      (let* ((port (open-input-string string))
             (datum (read port)))
        (values (%file-local-variable-datum datum) (port-column port))))

    (define (hack-local-variables-prop-line . rest)
      ;; GNU Emacs's `hack-local-variables-prop-line' (`files.el:4159`):
      ;; "Return local variables specified in the -*- line." HANDLE-MODE
      ;; t asks only for the major mode.
      ;;--------------------------------------------------------------
      (let ((handle-mode (and (pair? rest) (car rest))))
        (save-excursion
          (goto-char (point-min))
          (let ((end (set-auto-mode-1)))
            (cond
             ((not end) #f)
             ((looking-at "[ \t]*\\([^ \t\n\r:;]+\\)\\([ \t]*-\\*-\\)")
              ;; "Simple form: \"-*- MODENAME -*-\"."
              (if (eq? handle-mode #t)
                  (string->symbol (string-append (match-string 1) "-mode"))
                  #f))
             (else
              ;; "Hairy form: '-*-' [ <variable> ':' <value> ';' ]* '-*-'."
              (let ((result '()))
                (let loop ()
                  (cond
                   ((or (and (eq? handle-mode #t) (pair? result))
                        (>= (point) end))
                    (if (pair? result) result #f))
                   ((not (looking-at hack-local-variable-regexp))
                    (message "Malformed mode-line: %S in buffer %S"
                             (buffer-substring-no-properties (point) end)
                             (buffer-name))
                    #f)
                   (else
                    (goto-char (match-end 0))
                    (let* ((key (string->symbol (match-string 1)))
                           (value-start (point)))
                      (let-values (((val n)
                                    (%read-local-variable-value
                                     (buffer-substring-no-properties
                                      (point) end))))
                      (goto-char (+ value-start n))
                      (let ((keyname (downcase (symbol->string key))))
                      (cond
                       ((eq? handle-mode #t)
                        (when (equal? keyname "mode")
                          (set! result
                                (list (string->symbol
                                       (string-append
                                        (downcase (symbol->string val))
                                        "-mode"))))))
                       ((equal? keyname "coding") #f)
                       (else
                        (when (or (not handle-mode)
                                  (not (equal? keyname "mode")))
                          ;; Emacs's `indirect-variable` follows a
                          ;; variable alias; there are no aliases here.
                          (set! result
                                (cons (cons (cond ((eq? key 'eval) 'eval)
                                                  ((equal? keyname "mode") 'mode)
                                                  (else key))
                                            val)
                                      result))))))
                      (skip-chars-forward " \t;")
                      (loop)))))))))))))

    (define (hack-local-variables--find-variables . rest)
      ;; GNU Emacs's `hack-local-variables--find-variables'
      ;; (`files.el:4260`): "Return all local variables in the current
      ;; buffer", from the `Local Variables:` block in the last page.
      ;;--------------------------------------------------------------
      (let ((handle-mode (and (pair? rest) (car rest))))
        (let ((result '()))
          (save-excursion
            (goto-char (point-max))
            (search-backward (string #\newline (integer->char 12))
                             (max (- (point-max) 3000) (point-min))
                             'move)
            (when (parameterize ((*case-fold-search* #t))
                    (search-forward "Local Variables:" #f #t))
              (skip-chars-forward " \t")
              ;; "suffix is what comes after \"local variables:\" in its
              ;; line. prefix is what comes before it."
              (let ((suffix (string-append
                             (regexp-quote
                              (buffer-substring-no-properties
                               (point) (line-end-position)))
                             "$"))
                    (prefix (string-append
                             "^"
                             (regexp-quote
                              (buffer-substring-no-properties
                               (line-beginning-position) (match-beginning 0))))))
                (forward-line 1)
                (let ((startpos (point))
                      (thisbuf (current-buffer))
                      (endpos #f))
                  (save-excursion
                    (unless (parameterize ((*case-fold-search* #t))
                              (re-search-forward
                               (string-append prefix "[ \t]*End:[ \t]*" suffix)
                               #f #t))
                      ;; "This used to be an error, but really all it
                      ;; means is that this may simply not be a
                      ;; local-variables section, so just ignore it."
                      (message "Local variables list is not properly terminated"))
                    (beginning-of-line)
                    (set! endpos (point)))
                  (with-temp-buffer
                    (insert-buffer-substring thisbuf startpos endpos)
                    (goto-char (point-min))
                    ;; `selective-display`'s CR substitution is not
                    ;; carried: a visited file's CRLFs are decoded before
                    ;; the text is here.
                    (let strip ()
                      (unless (eobp)
                        ;; "Discard the prefix."
                        (if (looking-at prefix)
                            (delete-region (point) (match-end 0))
                            (user-error "Local variables entry is missing the prefix"))
                        (end-of-line)
                        ;; "Discard the suffix."
                        (if (looking-back suffix (line-beginning-position))
                            (delete-region (match-beginning 0) (point))
                            (user-error "Local variables entry is missing the suffix"))
                        (forward-line 1)
                        (strip)))
                    (goto-char (point-min))
                    (let parse ()
                      (unless (eobp)
                        ;; "Find the variable name."
                        (unless (looking-at hack-local-variable-regexp)
                          (user-error "Malformed local variable line: %S"
                                      (buffer-substring-no-properties
                                       (point) (line-end-position))))
                        (goto-char (match-end 1))
                        (let* ((str (match-string 1))
                               (var (string->symbol str))
                               (var (if (equal? (downcase (symbol->string var))
                                                "mode")
                                        'mode
                                        var)))
                          ;; "Read the variable value."
                          (skip-chars-forward "^:")
                          (forward-char 1)
                          (let-values (((val n)
                                        (%read-local-variable-value
                                         (buffer-substring-no-properties
                                          (point) (line-end-position)))))
                            (goto-char (+ (point) n))
                            (cond
                             ((eq? handle-mode #t)
                              (when (eq? var 'mode)
                                (let* ((val2 (downcase (symbol->string val)))
                                       (mode (string->symbol
                                              (string-append val2 "-mode"))))
                                  (when (command-record-named
                                         (major-mode-remap mode))
                                    (set! result mode)))))
                             ((eq? var 'coding) #f)
                             ((eq? var 'lexical-binding)
                              (unless hack-local-variables--warned-lexical
                                (set! hack-local-variables--warned-lexical #t)
                                (message "%s: `lexical-binding' at end of file unreliable"
                                         (file-name-nondirectory-part
                                          (or (buffer-file-name thisbuf) "")))))
                             ((eq? var 'read-symbol-shorthands)
                              ;; "Sort automatically by shorthand length in
                              ;; descending order."
                              (set! val (sort val
                                              (lambda (sh1 sh2)
                                                (> (string-length (car sh1))
                                                   (string-length (car sh2))))))
                              (set! result
                                    (cons (cons 'read-symbol-shorthands val)
                                          result)))
                             ((and (eq? var 'mode) handle-mode) #f)
                             (else
                              (guard (ex (else #f))
                                (set! result
                                      (cons (cons (if (eq? var 'eval)
                                                      'eval
                                                      var)
                                                  val)
                                            result))))))
                          (forward-line 1)
                          (parse)))))))))
          result)))

    (define hack-local-variables--warned-lexical #f)
    ;; ^ `files.el:4262`, a `defvar` warning once per session.

    ;; GNU Emacs's `files.el:3982'-`:3995': the `safe-local-variable`
    ;; properties for the variables the C defines. **Without these every
    ;; `-*- lexical-binding: t -*-` and every `fill-column:` is "risky"**
    ;; and visiting the file asks a question Emacs never asks. Measured:
    ;; a custom file written by `custom-save-all' - whose first line is
    ;; that cookie - hung in `hack-local-variables-confirm' under the
    ;; test display, because the question has no one to answer it.
    (for-each
     (lambda (pair)
       (put (car pair) 'safe-local-variable (cdr pair)))
     (list (cons 'buffer-read-only boolean?)
           (cons 'default-directory string?)
           (cons 'fill-column exact-integer?)
           (cons 'indent-tabs-mode boolean?)
           (cons 'left-margin exact-integer?)
           (cons 'inhibit-compacting-font-caches boolean?)
           (cons 'no-update-autoloads boolean?)
           ;; **`no-byte-compile`'s property is `bytecomp.el`'s
           ;; `;;;###autoload(put ...)` (`bytecomp.el:2090`)**, and this
           ;; tree has no byte compiler, so visiting an Emacs
           ;; `.dir-locals.el` (whose header carries that -*- line) asked
           ;; "unsafe variable" here. Measured on Emacs 31.1:
           ;; `(get 'no-byte-compile 'safe-local-variable)` is
           ;; `booleanp` after loadup, from that cookie.
           (cons 'no-byte-compile boolean?)
           (cons 'lexical-binding boolean?)
           (cons 'tab-width exact-integer?)
           (cons 'truncate-lines boolean?)
           (cons 'word-wrap boolean?)
           (cons 'bidi-display-reordering boolean?)))
    (put 'c-set-style 'safe-local-eval-function #t)
    ;; ^ `files.el:4003`.
    (put 'bidi-paragraph-direction 'safe-local-variable
         ;; Emacs's `(memq v '(nil right-to-left left-to-right))'; this
         ;; tree has two nils, so both are accepted by name.
         (lambda (v)
           (or (not v) (null? v)
               (memq v '(right-to-left left-to-right)))))

    (define (safe-local-variable-p sym val)
      ;; GNU Emacs's `safe-local-variable-p' (`files.el:4402`): "Return
      ;; non-nil if SYM is safe as a file-local variable with value VAL."
      ;;--------------------------------------------------------------
      (or (member (cons sym val) (*safe-local-variable-values*))
          (let ((sv (get sym 'safe-local-variable)))
            (and sv
                 (if (procedure? sv) (sv val) #f)))))

    (define (risky-local-variable-p sym . ignored)
      ;; GNU Emacs's `risky-local-variable-p' (`files.el:3870`): "Non-nil
      ;; if SYM could be dangerous as a file-local variable."
      ;;--------------------------------------------------------------
      (or (get sym 'risky-local-variable)
          (string-match
           (string-append
            "-hooks?$\\|-functions?$\\|-forms?$\\|-program$\\|"
            "-commands?$\\|-predicates?$\\|font-lock-keywords$\\|"
            "font-lock-keywords-[0-9]+$\\|font-lock-syntactic-keywords$\\|"
            "-frame-alist$\\|-mode-alist$\\|"
            "-map$\\|-map-alist$\\|-bindat-spec$")
           (symbol->string sym))))

    (define (%list-ref-safe list n)
      ;; Emacs's `(nth N LIST)': nil when it runs out, which is what the
      ;; eval-safep `put` walk needs from a malformed form.
      ;;--------------------------------------------------------------
      (cond ((not (pair? list)) #f)
            ((<= n 0) (car list))
            (else (%list-ref-safe (cdr list) (- n 1)))))

    (define (hack-one-local-variable-quotep exp)
      ;; `files.el:3872`.
      (and (pair? exp) (eq? (car exp) 'quote) (pair? (cdr exp))))

    (define (hack-one-local-variable-eval-safep exp)
      ;; GNU Emacs's `hack-one-local-variable-eval-safep'
      ;; (`files.el:3878`): "Return non-nil if it is safe to eval EXP when
      ;; it is found in a file." The `put` forms and the safe-function
      ;; property are carried; `macroexp-const-p` is not (every Scheme
      ;; datum is constant here), and the `(mode)' forms are recognised by
      ;; their argument lists.
      ;;--------------------------------------------------------------
      (or (not (pair? exp))
          (and (eq? (car exp) 'put)
               (hack-one-local-variable-quotep (%list-ref-safe exp 1))
               (hack-one-local-variable-quotep (%list-ref-safe exp 2))
               (let* ((prop (%list-ref-safe (%list-ref-safe exp 2) 1))
                      (val (%list-ref-safe exp 3)))
                 (cond ((memq prop '(lisp-indent-hook
                                     lisp-indent-function
                                     scheme-indent-function))
                        (or (number? val)
                            (and (hack-one-local-variable-quotep val)
                                 (eq? (%list-ref-safe val 1) 'defun))))
                       (else #f))))
          (member exp (*safe-local-eval-forms*))
          (and (symbol? (car exp))
               (or (and (or (null? (cdr exp))
                            (member (cdr exp) '((1) (0) (-1))))
                        (string-match "-mode\\'" (symbol->string (car exp))))
                   (let ((prop (get (car exp) 'safe-local-eval-function)))
                     (cond ((eq? prop #t) #t)
                           ((procedure? prop) (prop exp))
                           ((pair? prop)
                            (let loop ((rest prop))
                              (cond ((null? rest) #f)
                                    ((and (procedure? (car rest))
                                          ((car rest) exp))
                                     #t)
                                    (else (loop (cdr rest))))))
                           (else #f)))))))

    (define (hack-local-variables-confirm all-vars unsafe-vars risky-vars dir-name)
      ;; GNU Emacs's `hack-local-variables-confirm' (`files.el:4040`):
      ;; "Get confirmation before setting up local variable values." The
      ;; *Local Variables* buffer and the choice loop are the C's; the
      ;; `!`/`i` answers update the lists in memory, where Emacs's
      ;; `customize-push-and-save` also writes them to the init file
      ;; (that machinery is not ported).
      ;;--------------------------------------------------------------
      (let* ((name (cond (dir-name dir-name)
                         ((buffer-file-name)
                          (file-name-nondirectory-part (buffer-file-name)))
                         (else (string-append "buffer " (buffer-name)))))
             (offer-save (and (eq? (*enable-local-variables*) #t)
                              (pair? unsafe-vars)))
             (buf (get-buffer-create "*Local Variables*")))
        (with-current-buffer buf
          (erase-buffer)
          (cond
           ((pair? unsafe-vars)
            (insert "The local variables list in " name
                    "\nor .dir-locals.scm contains values that may not be safe (*)"
                    (if (pair? risky-vars)
                        ", and variables that are risky (**)."
                        ".")))
           ((pair? risky-vars)
            (insert "The local variables list in " name
                    "\ncontains variables that are risky (**)."))
           (else
            (insert "A local variables list is specified in " name ".")))
          (insert "\n\nDo you want to apply it?  You can type
y  -- to apply the local variables list.
n  -- to ignore the local variables list.")
          (if offer-save
              (insert "
!  -- to apply the local variables list, and permanently mark these
      values (*) as safe (in the future, they will be set automatically.)
i  -- to ignore the local variables list, and permanently mark these
      values (*) as ignored

")
              (insert "\n\n"))
          (for-each
           (lambda (elt)
             (cond ((member elt unsafe-vars) (insert "  * "))
                   ((member elt risky-vars) (insert " ** "))
                   (else (insert "    ")))
             (insert (symbol->string (car elt)))
             (insert " : ")
             ;; Emacs's `princ` of the value; `~s` is the nearest this
             ;; tree has.
             (insert (format #f "~s" (cdr elt)))
             (insert "\n"))
           all-vars)
          (set!buffer-cursor-type buf #f)
          (set-buffer-modified-p #f)
          (goto-char (point-min)))
        (save-window-excursion
          (pop-to-buffer buf '(display-buffer--maybe-at-bottom))
          (let* ((exit-chars (append (list #\y #\n #\space)
                                     (if offer-save (list #\! #\i) '())))
                 (prompt (let ((n (line-number-at-pos (point-max)))
                               (h (window-body-height (selected-window))))
                           (if (< n h)
                               (format #f "Please type ~a: "
                                       (if offer-save "y, n, !, i" "y or n"))
                               (format #f "Please type ~a, or C-v/M-v to scroll: "
                                       (if offer-save "y, n, !, i" "y or n")))))
                 (char (read-char-choice prompt exit-chars)))
            (when (and offer-save
                       (or (eqv? char #\!) (eqv? char #\i))
                       (pair? unsafe-vars))
              (if (eqv? char #\!)
                  (*safe-local-variable-values*
                   (append unsafe-vars (*safe-local-variable-values*)))
                  (*ignored-local-variable-values*
                   (append unsafe-vars (*ignored-local-variable-values*)))))
            (let ((answer (memv char (list #\! #\space #\y))))
              (quit-window)
              answer)))))

    (define (hack-local-variables-filter variables dir-name)
      ;; GNU Emacs's `hack-local-variables-filter' (`files.el:4330`):
      ;; "Filter local variable settings, querying the user if
      ;; necessary." The results are added to `file-local-variables-alist'
      ;; without applying them.
      ;;--------------------------------------------------------------
      (let ((all-vars '()) (risky-vars '()) (unsafe-vars '()))
        (for-each
         (lambda (elt)
           (let ((var (car elt)) (val (cdr elt)))
             (cond
              ;; "Ignore any variable in `ignored-local-variables'."
              ((memq var (*ignored-local-variables*)) #f)
              ;; "Ignore variables with the specified values."
              ((member elt (*ignored-local-variable-values*)) #f)
              ;; "Obey `enable-local-eval'."
              ((eq? var 'eval)
               (when (*enable-local-eval*)
                 (let ((safe (or (hack-one-local-variable-eval-safep val)
                                 (safe-local-variable-p var val))))
                   (when (or safe (not (eq? (*enable-local-variables*) ':safe)))
                     (set! all-vars (cons elt all-vars))
                     (or (eq? (*enable-local-eval*) #t)
                         safe
                         (set! unsafe-vars (cons elt unsafe-vars)))))))
              ;; "Ignore duplicates (except `mode') in the present list."
              ((and (assq var all-vars) (not (eq? var 'mode))) #f)
              ;; "Accept known-safe variables."
              ((or (memq var '(mode unibyte coding))
                   (safe-local-variable-p var val))
               (set! all-vars (cons elt all-vars)))
              ;; "The variable is either risky or unsafe."
              ((not (eq? (*enable-local-variables*) ':safe))
               (set! all-vars (cons elt all-vars))
               (if (risky-local-variable-p var val)
                   (set! risky-vars (cons elt risky-vars))
                   (set! unsafe-vars (cons elt unsafe-vars)))))))
         variables)
        (when (and (pair? all-vars)
                   ;; "Query, unless all vars are safe or user wants no
                   ;; querying."
                   (or (and (eq? (*enable-local-variables*) #t)
                            (null? unsafe-vars) (null? risky-vars))
                       (memq (*enable-local-variables*) '(:all :safe))
                       ;; "Directories where local variables are always
                       ;; enabled" - the C's
                       ;; `(delq nil (mapcar (lambda (dir) (and dir-name
                       ;; dir (file-equal-p dir dir-name)))
                       ;; safe-local-variable-directories))'.
                       (let loop ((dirs (*safe-local-variable-directories*)))
                         (cond ((null? dirs) #f)
                               ((and dir-name (car dirs)
                                     (file-equal-p (car dirs) dir-name))
                                #t)
                               (else (loop (cdr dirs)))))
                       (hack-local-variables-confirm
                        all-vars unsafe-vars risky-vars dir-name)))
          (for-each
           (lambda (elt)
             (unless (memq (car elt) '(eval mode))
               ;; The C's `(unless dir-name (setq
               ;; dir-local-variables-alist ...))`: a *file's* setting
               ;; replaces a dir-local of the same name, while a
               ;; dir-local setting leaves the dir-local list alone.
               (unless dir-name
                 (set!dir-local-variables-alist
                  (assq-delete-all (car elt)
                                   (dir-local-variables-alist))))
               (set!file-local-variables-alist
                (assq-delete-all (car elt) (file-local-variables-alist)))))
           all-vars)
          (for-each
           (lambda (elt)
             (set!file-local-variables-alist
              (cons elt (file-local-variables-alist))))
           all-vars)
          #f)))

    (define (hack-one-local-variable var val)
      ;; GNU Emacs's `hack-one-local-variable' (`files.el:4247`): "Set
      ;; local variable VAR with value VAL. If VAR is `mode', call
      ;; `VAL-mode' as a function unless it's already the major mode."
      ;;--------------------------------------------------------------
      (cond
       ((eq? var 'mode)
        (set-auto-mode-0 (string->symbol
                          (string-append (downcase (symbol->string val))
                                         "-mode"))
                         #t))
       ((eq? var 'eval)
        ;; Emacs evaluates the form; there is no Emacs Lisp evaluator in
        ;; this tree (see `eval-expression`'s departure), so the setting
        ;; is reported rather than silently dropped.
        (message "Local variable `eval' not applied: Emacs Lisp evaluation is not ported"))
       (else
        ;; "Make sure the string has no text properties" has nothing to
        ;; do here - a string read by the value reader carries none - and
        ;; `custom-variable-p`'s `setopt--set-local` is the same slot
        ;; write this tree's variable readers use.
        (set-buffer-local-value! (current-buffer) var val)))
      #f)

    (define (hack-local-variables-apply)
      ;; GNU Emacs's `hack-local-variables-apply' (`files.el:4420`):
      ;; "Apply the elements of `file-local-variables-alist'."
      ;;--------------------------------------------------------------
      (when (pair? (file-local-variables-alist))
        ;; "Any 'evals must run in the Right sequence."
        (set!file-local-variables-alist
         (reverse (file-local-variables-alist)))
        (run-hooks (*before-hack-local-variables-hook*))
        (for-each (lambda (elt)
                    (hack-one-local-variable (car elt) (cdr elt)))
                  (file-local-variables-alist)))
      (run-hooks (*hack-local-variables-hook*))
      #f)

    (define (hack-local-variables . rest)
      ;; GNU Emacs's `hack-local-variables' (`files.el:4254`): "Parse and
      ;; put into effect this buffer's local variables spec." HANDLE-MODE
      ;; t asks only for the major mode; INHIBIT-LOCALS ignores the file's
      ;; settings. Connection-local variables are not ported (there is no
      ;; remote connection here for them to have criteria for).
      ;;--------------------------------------------------------------
      (let* ((handle-mode (and (pair? rest) (car rest)))
             (inhibit-locals (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (enable (and (not inhibit-locals)
                          (*local-enable-local-variables*)
                          (*enable-local-variables*))))
        (if (eq? handle-mode #t)
            ;; "We're looking just for the major mode setting."
            (and enable
                 (not (inhibit-local-variables-p))
                 (or (hack-local-variables-prop-line #t)
                     (hack-local-variables--find-variables #t)))
            ;; Emacs's `let` binding of `enable-local-variables` is a
            ;; `parameterize` of this tree's parameter, and it covers
            ;; `hack-dir-local-variables` as well as the file's own
            ;; settings - the C's comment: "We don't let
            ;; inhibit-local-variables-p influence the value of
            ;; enable-local-variables, because then it would affect
            ;; dir-local variables."
            (parameterize ((*enable-local-variables* enable))
              ;; "Normal handling of local variables."
              (set!file-local-variables-alist '())
              ;; "Note this is a no-op if enable-local-variables is nil."
              (with-demoted-errors "Directory-local variables error: %s"
                (hack-dir-local-variables))
              ;; Emacs's `append` treats nil as the empty list; a Scheme
              ;; `append` treats it as an improper tail, so the -*- line's
              ;; nil is spelled `'()` here.
              (let ((result (append (hack-local-variables--find-variables handle-mode)
                                    (or (hack-local-variables-prop-line handle-mode)
                                        '()))))
                (if (and enable (not (inhibit-local-variables-p)))
                    (begin
                      ;; "Set the variables."
                      (hack-local-variables-filter result #f)
                      (hack-local-variables-apply))
                    (begin
                      ;; "Handle `lexical-binding' and other special local
                      ;; variables."
                      (for-each
                       (lambda (variable)
                         (let ((elem (assq variable result)))
                           (when elem
                             (set!file-local-variables-alist
                              (cons elem (file-local-variables-alist))))))
                       permanently-enabled-local-variables)
                      (hack-local-variables-apply))))))))

    ;;----------------------------------------------------------------
    ;; Directory-local variables - `files.el:4700-5215'
    ;;
    ;; The registry of classes and directory instances, the reader that
    ;; turns a `.dir-locals.scm' into one, and the two functions
    ;; `hack-local-variables' calls. **The file is this tree's, and its
    ;; data is Scheme's**: it is read with Scheme's reader and written
    ;; with Scheme's `write', so `#f' is the all-modes key and `#t'/`#f'
    ;; are values. That is the departure from Emacs's `.dir-locals.el'
    ;; (Elisp syntax) - the same decision that makes the init file
    ;; `init.scm' and the custom file `custom.scm' rather than their
    ;; Emacs names. A named departure that remains: a merge of the two
    ;; dir-locals files keeps the first file's key order where Emacs's
    ;; `map-merge` goes through a hash table.
    ;;----------------------------------------------------------------

    (define *enable-dir-local-variables* (make-parameter #t))
    ;; ^ GNU Emacs's `enable-dir-local-variables' (`files.el:705'):
    ;; "Non-nil means enable use of directory-local variables. Some
    ;; modes may wish to set this to nil to prevent directory-local
    ;; settings being applied, but still respect file-local ones." A
    ;; parameter because Emacs `let`-binds it (`tutorial.el:796`,
    ;; `project.el:712`) around code that reads it below.

    (define-custom *enable-remote-dir-locals* #f
      "Non-nil means dir-local variables will be applied to remote files."
      :version "24.3"
      :type 'boolean
      :group 'find-file)

    (define dir-locals-class-alist '())
    ;; ^ `files.el:4702`: "Alist mapping directory-local variable
    ;; classes (symbols) to variable lists."

    (define dir-locals-directory-cache '())
    ;; ^ `files.el:4705`: a list of `(DIR CLASS MTIME)'. MTIME is a Lisp
    ;; time or nil, nil meaning the entry was assigned directly and is
    ;; always valid.

    (define (dir-locals-get-class-variables class)
      ;; GNU Emacs's `dir-locals-get-class-variables' (`files.el:4721`):
      ;; "Return the variable list for CLASS."
      ;;--------------------------------------------------------------
      (let ((entry (assq class dir-locals-class-alist)))
        (and entry (cdr entry))))

    (define (dir-locals-collect-mode-variables mode-variables variables)
      ;; GNU Emacs's `dir-locals-collect-mode-variables'
      ;; (`files.el:4726`): "Collect directory-local variables from
      ;; MODE-VARIABLES. VARIABLES is the initial list of variables.
      ;; Returns the new list."
      ;;
      ;; "If variables are specified more than once, use only the last.
      ;; The pseudo-variables mode and eval are different (bug#3430)."
      ;; The new cons is made before the `set-cdr!` for the same reason
      ;; the C's comment gives: a cons in a class's data must not be
      ;; rewritten by a collection.
      ;;--------------------------------------------------------------
      (for-each
       (lambda (pair)
         (let* ((variable (car pair))
                (value (cdr pair))
                (slot (assq variable variables)))
           (if (and slot (not (memq variable '(mode eval))))
               (set-cdr! slot value)
               (set! variables (cons (cons variable value) variables)))))
       mode-variables)
      variables)

    (define (dir-locals--load-mode-if-needed key alist)
      ;; GNU Emacs's `dir-locals--load-mode-if-needed' (`files.el:4741`):
      ;; "If KEY is an extra parent it may remain not loaded (hence with
      ;; some of its mode-specific vars missing their `safe-local-variable'
      ;; property), leading to spurious prompts about unsafe vars
      ;; (bug#68246)."
      ;;
      ;; The C guards on `(autoloadp (indirect-function key))`; here
      ;; `%mode-function` resolves the mode through the command table,
      ;; which loads its library on first use (`%autoload-mode`), and is
      ;; a no-op for a mode that is already there or that this tree does
      ;; not have.
      ;;--------------------------------------------------------------
      (when (symbol? key)
        (let ((unsafe #f))
          (for-each
           (lambda (entry)
             (let ((var (car entry)))
               (unless (or (memq var '(mode eval))
                           (get var 'safe-local-variable))
                 (set! unsafe #t))))
           alist)
          (when unsafe
            (ignore-errors (%mode-function key))))))

    (define (dir-locals-collect-variables class-variables root variables . rest)
      ;; GNU Emacs's `dir-locals-collect-variables' (`files.el:4751`):
      ;; "Collect entries from CLASS-VARIABLES into VARIABLES. ROOT is
      ;; the root directory of the project. Return the new variables
      ;; list. If PREDICATE is given, it is used to test a symbol key in
      ;; the alist to see whether it should be considered."
      ;;--------------------------------------------------------------
      (let* ((predicate (and (pair? rest) (car rest)))
             (file-name (or (buffer-file-name)
                            ;; "Handle non-file buffers, too."
                            (expand-file-name (default-directory))))
             (sub-file-name
              (and file-name
                   (file-name-absolute-p file-name)
                   ;; "FIXME: Why not use file-relative-name?"
                   (substring file-name (string-length root)))))
        (guard (err ((quit-condition? err) (raise err))
                    (else
                     ;; "The file's content might be invalid (e.g. have a
                     ;; merge conflict), but that shouldn't prevent the
                     ;; user from opening the file."
                     (message "%s error: %s" dir-locals-file
                              (error-message-string err))
                     #f))
          (for-each
           (lambda (entry)
             (let ((key (car entry)))
               (cond
                ((string? key)
                 ;; "Don't include this in the previous condition,
                 ;; because we want to filter all strings before the next
                 ;; condition."
                 (when (and sub-file-name
                            (>= (string-length sub-file-name)
                                (string-length key))
                            (string-prefix-p key sub-file-name))
                   (set! variables
                         (dir-locals-collect-variables
                          (cdr entry) root variables predicate))))
                ((if predicate
                     (predicate key)
                     (or (not key) (derived-mode-p key)))
                 (let* ((alist (cdr entry))
                        (subdirs (assq 'subdirs alist)))
                   (when (or (not subdirs)
                             (begin
                               (set! alist (delq subdirs alist))
                               (cdr-safe subdirs))
                             ;; "TODO someone might want to extend this to
                             ;; allow integer values for subdir, where N
                             ;; means variables apply to this directory and
                             ;; N levels below it (0 == nil)."
                             (equal? root
                                     (expand-file-name (default-directory))))
                     (dir-locals--load-mode-if-needed key alist)
                     (set! variables
                           (dir-locals-collect-mode-variables alist
                                                              variables))))))))
           class-variables)
          variables)))

    (define (dir-locals-set-directory-class directory class . rest)
      ;; GNU Emacs's `dir-locals-set-directory-class' (`files.el:4801`):
      ;; "Declare that the DIRECTORY root is an instance of CLASS.
      ;; DIRECTORY is the name of a directory, a string. CLASS is the
      ;; name of a project class, a symbol. MTIME is either the
      ;; modification time of the directory-local variables file that
      ;; defined this class, or nil."
      ;;--------------------------------------------------------------
      (set! directory (file-name-as-directory (expand-file-name directory)))
      (unless (assq class dir-locals-class-alist)
        ;; the C's `(error "No such class `%s'" (symbol-name class))'
        (error "No such class `~a'" (symbol->string class)))
      (set! dir-locals-directory-cache
            (cons (list directory class (and (pair? rest) (car rest)))
                  dir-locals-directory-cache)))

    (define (dir-locals-set-class-variables class variables)
      ;; GNU Emacs's `dir-locals-set-class-variables' (`files.el:4816`):
      ;; "Map the type CLASS to a list of variable settings."
      ;;
      ;; "An element in VARIABLES is either of the form `(MAJOR-MODE .
      ;; ALIST)` or `(DIRECTORY . LIST)`" - the docstring's rules are
      ;; `dir-locals-collect-variables`'.
      ;;
      ;; The C is `(setf (alist-get class dir-locals-class-alist)
      ;; variables)`: replace the existing entry in place, or add one.
      ;;--------------------------------------------------------------
      (let ((entry (assq class dir-locals-class-alist)))
        (if entry
            (set-cdr! entry variables)
            (set! dir-locals-class-alist
                  (cons (cons class variables) dir-locals-class-alist)))
        variables))

    (define dir-locals-file ".dir-locals.scm")
    ;; ^ `files.el:4852`'s defconst, "File that contains directory-local
    ;; variables. It has to be constant to enforce uniform values across
    ;; different environments and users." **The name is this tree's**:
    ;; the file's data is Scheme (see the section header), so it carries
    ;; the `.scm' extension `init.scm' and `custom.scm' do, and an Emacs
    ;; `.dir-locals.el' beside it is not read - it belongs to Emacs. The
    ;; `-2` file beside it is what a user overrides with.

    (define (dir-locals--file-names)
      ;; GNU Emacs's `dir-locals--file-names' (`files.el:4870`):
      ;; "Return the two file names that can hold directory local
      ;; variable settings. The returned list is sorted by increasing
      ;; priority: values specified in the second file ... take
      ;; precedence over those in the first."
      ;;
      ;; The C's MS-DOS `dosified-file-name` arm has no counterpart.
      ;;--------------------------------------------------------------
      (let* ((extension (file-name-extension dir-locals-file #t))
             (file-1 dir-locals-file)
             (file-2 (concat (file-name-sans-extension file-1)
                             "-2" extension)))
        (list file-1 file-2)))

    (define (dir-locals-file-p filename)
      ;; GNU Emacs's `dir-locals-file-p' (`files.el:4880`): "Return
      ;; non-nil if FILENAME appears to be a \"dir-locals\" file."
      ;;--------------------------------------------------------------
      (seq-some (lambda (elt) (string-suffix-p elt filename))
                (dir-locals--file-names)))

    (define (dir-locals--all-files directory . rest)
      ;; GNU Emacs's `dir-locals--all-files' (`files.el:4885`): "Return
      ;; a list of all readable dir-locals files in DIRECTORY. The
      ;; returned list is sorted by increasing priority."
      ;;
      ;; "Return nil if DIRECTORY does not exist."
      ;;--------------------------------------------------------------
      (let ((base-el-only (and (pair? rest) (car rest))))
        ;; The answer is `#f` rather than the `when`'s unspecified value
        ;; when the directory is unreadable: this is a predicate for
        ;; `locate-dominating-file`, and an unspecified value is true.
        (if (file-readable-p directory)
            (let* ((files (dir-locals--file-names))
                   (files (if base-el-only (seq-take files 1) files))
                   (paths (mapcar (lambda (elt)
                                    (expand-file-name elt directory))
                                  files)))
              (seq-filter (lambda (elt)
                            (and elt
                                 (file-readable-p elt)
                                 (file-regular-p elt)))
                          paths))
            #f)))

    (define (dir-locals--base-file directory)
      ;; GNU Emacs's `dir-locals--base-file' (`files.el:4903`): "Return
      ;; readable `dir-locals-file' in DIRECTORY, or nil."
      ;;--------------------------------------------------------------
      (dir-locals--all-files directory #t))

    (define (dir-locals-find-file file)
      ;; GNU Emacs's `dir-locals-find-file' (`files.el:4910`): "Find the
      ;; directory-local variables for FILE. This searches upward in the
      ;; directory tree from FILE. It stops at the first directory that
      ;; has been registered in `dir-locals-directory-cache' or contains
      ;; a `dir-locals-file'."
      ;;
      ;; It answers nil, a cache entry (a list), or the directory's full
      ;; path. The Windows `string-prefix-p` case-folding argument is not
      ;; carried (there is no `system-type` here), and neither is the
      ;; cache's case-insensitivity on those systems.
      ;;--------------------------------------------------------------
      (set! file (expand-file-name file))
      (let* ((locals-dir (locate-dominating-file
                          (file-name-directory-part file)
                          dir-locals--base-file))
             (dir-elt #f))
        ;; "`locate-dominating-file' may have abbreviated the name."
        (when locals-dir
          (set! locals-dir (expand-file-name locals-dir)))
        ;; "Find the best cached value in `dir-locals-directory-cache'."
        (for-each
         (lambda (elt)
           (when (and (string-prefix-p (car elt) file)
                      (> (string-length (car elt))
                         (if dir-elt
                             (string-length (car dir-elt))
                             0)))
             (set! dir-elt elt)))
         dir-locals-directory-cache)
        (if (and dir-elt
                 (or (not locals-dir)
                     (<= (string-length locals-dir)
                         (string-length (car dir-elt)))))
            ;; "Found a potential cache entry. Check validity."
            (if (or (not (%list-ref-safe dir-elt 2))
                    (let ((cached-files (dir-locals--all-files (car dir-elt))))
                      ;; "The entry MTIME should match the most recent
                      ;; MTIME among matching files." `pair?` and not
                      ;; `cached-files`: an empty list is Emacs's nil and
                      ;; true in Scheme.
                      (and (pair? cached-files)
                           (time-equal-p
                            (%list-ref-safe dir-elt 2)
                            (let ((latest 0))
                              (for-each
                               (lambda (f)
                                 (let ((f-time
                                        (file-attribute-modification-time
                                         (file-attributes
                                          (file-chase-links f)))))
                                   (if (time-less-p latest f-time)
                                       (set! latest f-time))))
                               cached-files)
                              latest)))))
                ;; "This cache entry is OK."
                dir-elt
                ;; "This cache entry is invalid; clear it."
                (begin
                  (set! dir-locals-directory-cache
                        (delq dir-elt dir-locals-directory-cache))
                  ;; "Return the first existing dir-locals file. Might be
                  ;; the same as dir-elt's, might not (eg latter might
                  ;; have been deleted)."
                  locals-dir))
            ;; "No cache entry."
            locals-dir)))

    (define (dir-locals--get-sort-score node)
      ;; GNU Emacs's `dir-locals--get-sort-score' (`files.el:4981`):
      ;; "Return a number used for sorting the definitions of dir
      ;; locals. ... If it is a mode then the depth of the mode (ie, how
      ;; many parents that mode has) will be returned. If it is a
      ;; string then the length of the string plus 1000 will be
      ;; returned. Otherwise it returns -1."
      ;;--------------------------------------------------------------
      (let ((key (car node)))
        (cond ((not key) -1)
              ((symbol? key) (length (derived-mode-all-parents key)))
              ((string? key) (+ 1000 (string-length key)))
              (else -2))))

    (define (dir-locals--sort-variables variables)
      ;; GNU Emacs's `dir-locals--sort-variables' (`files.el:5005`):
      ;; "Sort VARIABLES so that applying them in order has the right
      ;; effect." "Directory entries are then recursively sorted using
      ;; the same criteria."
      ;;
      ;; `sort` is stable here as it is in Emacs (`Fsort`'s docstring),
      ;; which is what keeps equal-score entries in their file's order.
      ;;--------------------------------------------------------------
      (set! variables
            (sort variables
                  (lambda (a b)
                    (< (dir-locals--get-sort-score a)
                       (dir-locals--get-sort-score b)))))
      (for-each (lambda (n)
                  (when (string? (car n))
                    (set-cdr! n (dir-locals--sort-variables (cdr n)))))
                variables)
      variables)

    (define (%dir-locals-merge-setting-lists old new)
      ;; The function `dir-locals-read-from-dir` hands to
      ;; `map-merge-with` (`files.el:5067`): "We want to make the
      ;; variable setting from newvars (the second .dir-locals file) take
      ;; precedence over the old variables, but we also want to preserve
      ;; all `eval' elements as is from both lists."
      ;;
      ;; Emacs groups each list by `(eq (car e) 'eval)` with
      ;; `seq-group-by`, merges the two non-eval groups with
      ;; `(map-merge 'list ...)` (the second wins) and appends the two
      ;; eval groups in order. `map-merge`'s answer comes out of a hash
      ;; table there, so its *order* is unspecified; this keeps the old
      ;; list's order and appends what is new, which reads the same.
      ;;--------------------------------------------------------------
      (let ((old-eval '()) (old-other '())
            (new-eval '()) (new-other '()))
        (for-each (lambda (e)
                    (if (eq? (car e) 'eval)
                        (set! old-eval (append old-eval (list e)))
                        (set! old-other (append old-other (list e)))))
                  old)
        (for-each (lambda (e)
                    (if (eq? (car e) 'eval)
                        (set! new-eval (append new-eval (list e)))
                        (set! new-other (append new-other (list e)))))
                  new)
        (append
         (append
          (seq-filter (lambda (e)
                        (not (assq (car e) new-other)))
                      old-other)
          new-other)
         old-eval
         new-eval)))

    (define (%dir-locals-merge-alists old new)
      ;; `map-merge-with 'list` over the two files' top-level alists
      ;; (`files.el:5064`): an entry in both is merged with the function
      ;; above, and an entry in one is carried as it stands. Emacs goes
      ;; through a hash table here too, so the key order is this tree's
      ;; choice - the first file's order, then the new keys.
      ;;--------------------------------------------------------------
      (let ((result '()))
        (for-each
         (lambda (entry)
           (let ((other (assoc (car entry) new)))
             (set! result
                   (cons (if other
                             (cons (car entry)
                                   (%dir-locals-merge-setting-lists
                                    (cdr entry) (cdr other)))
                             entry)
                         result))))
         old)
        (set! result (reverse result))
        (for-each
         (lambda (entry)
           (unless (assoc (car entry) old)
             (set! result (append result (list entry)))))
         new)
        result))

    (define (dir-locals-read-from-dir dir)
      ;; GNU Emacs's `dir-locals-read-from-dir' (`files.el:5022`):
      ;; "Load all variables files in DIR and register a new class and
      ;; instance. DIR is the absolute name of a directory, which must
      ;; contain at least one dir-local file (which is a file holding
      ;; variables to apply). Return the new class name, which is a
      ;; symbol named DIR."
      ;;
      ;; The C reads the first datum of each file with Elisp's reader
      ;; and `read-circle` nil ("As a defensive measure, we do not allow
      ;; circular data in the file/dir-local data"). The file here is
      ;; `.dir-locals.scm', so the datum is Scheme data read with
      ;; Scheme's reader and taken as it stands - no `nil'/`t'
      ;; translation, because there is no Elisp in the file. A read
      ;; error is demoted by the same `with-demoted-errors` the C uses,
      ;; and end of file is the nil the C's `(end-of-file nil)` answers.
      ;;--------------------------------------------------------------
      (let* ((class-name (string->symbol dir))
             (files (dir-locals--all-files dir))
             ;; "If there was a problem, use the values we could get but
             ;; don't let the cache prevent future reads."
             (latest 0)
             (success 0)
             (variables #f))
        (with-demoted-errors "Error reading dir-locals: %S"
          (for-each
           (lambda (file)
             (let ((file-time (file-attribute-modification-time
                               (file-attributes (file-chase-links file)))))
               (if (time-less-p latest file-time)
                   (set! latest file-time)))
             (with-temp-buffer
               (insert-file-contents file)
               (let* ((datum (read (open-input-string
                                    (buffer-substring-no-properties
                                     (point-min) (point-max)))))
                      (newvars (if (eof-object? datum) #f datum)))
                 (unless (or (not newvars) (null? newvars) (pair? newvars))
                   (message "Invalid data in %s: %s" file newvars)
                   (set! newvars #f))
                 (set! variables
                       ;; "Try and avoid loading `map' since that also
                       ;; loads cl-lib which then might hamper bytecomp
                       ;; warnings (bug#30635)."
                       (if (not (and (pair? newvars) (pair? variables)))
                           (if (pair? newvars) newvars
                               (if (pair? variables) variables #f))
                           (%dir-locals-merge-alists variables newvars))))))
           files)
          (set! success latest))
        (set! variables
              (dir-locals--sort-variables
               (if (pair? variables) variables '())))
        (dir-locals-set-class-variables class-name variables)
        (dir-locals-set-directory-class dir class-name success)
        class-name))

    (define hack-dir-local-variables--warned-coding #f)
    ;; ^ `files.el:5092`, "warn once per session".

    (define (hack-dir-local--get-variables . rest)
      ;; GNU Emacs's `hack-dir-local--get-variables' (`files.el:5094`):
      ;; "Read per-directory local variables for the current buffer.
      ;; Return a cons of the form (DIR . ALIST), where DIR is the
      ;; directory name (maybe nil) and ALIST is an alist of all
      ;; variables that might apply. ... PREDICATE is passed to
      ;; `dir-locals-collect-variables`."
      ;;--------------------------------------------------------------
      (let ((predicate (and (pair? rest) (car rest))))
        ;; `#f`, not the `when`'s unspecified value, when the feature is
        ;; off: `hack-dir-local-variables`' hook walk treats the answer as
        ;; a list of items, and an unspecified value is true.
        (if (and (*enable-local-variables*)
                 (*enable-dir-local-variables*)
                 (or (*enable-remote-dir-locals*)
                     (not (file-remote-p
                           (or (buffer-file-name) (default-directory))))))
            ;; "Find the variables file."
            (let* ((dir-or-cache (dir-locals-find-file
                                  (or (buffer-file-name)
                                      (default-directory))))
                   (class #f)
                   (dir-name #f))
              (cond
               ((string? dir-or-cache)
                (set! dir-name dir-or-cache)
                (set! class (dir-locals-read-from-dir dir-or-cache)))
               ((pair? dir-or-cache)
                (set! dir-name (%list-ref-safe dir-or-cache 0))
                (set! class (%list-ref-safe dir-or-cache 1))))
              (if class
                  (cons dir-name
                        (dir-locals-collect-variables
                         (dir-locals-get-class-variables class)
                         dir-name '() predicate))
                  #f))
            #f)))

    (define *hack-dir-local-get-variables-functions*
      (make-parameter (list hack-dir-local--get-variables)))
    ;; ^ GNU Emacs's `hack-dir-local-get-variables-functions'
    ;; (`files.el:5116`): "Special hook to compute the set of dir-local
    ;; variables." A parameter, so `add-hook` can reach it.

    (define (hack-dir-local-variables)
      ;; GNU Emacs's `hack-dir-local-variables' (`files.el:5136`):
      ;; "Read per-directory local variables for the current buffer.
      ;; Store the directory-local variables in
      ;; `dir-local-variables-alist` and `file-local-variables-alist`,
      ;; without applying them. This does nothing if either
      ;; `enable-local-variables` or `enable-dir-local-variables` are
      ;; nil."
      ;;--------------------------------------------------------------
      (let ((items '()))
        (when (and (*enable-local-variables*)
                   (*enable-dir-local-variables*)
                   (or (*enable-remote-dir-locals*)
                       (not (file-remote-p
                             (or (buffer-file-name) (default-directory))))))
          (run-hook-wrapped
           (*hack-dir-local-get-variables-functions*)
           (lambda (fun)
             (let ((res (fun)))
               (cond ((not res) #f)
                     ((pair? (car-safe res))
                      (set! items (append res items)))
                     (else (set! items (cons res items))))
               ;; the C's wrapper answers nil, so the hook walk goes on
               #f))))
        ;; "Sort the entries from nearest dir to furthest dir."
        (set! items
              (sort (reverse items)
                    (lambda (x y)
                      (> (let ((d (car-safe x)))
                           (if d (string-length d) 0))
                         (let ((d (car-safe y)))
                           (if d (string-length d) 0))))))
        ;; "Filter out duplicates, preferring the settings from the
        ;; nearest dir and from the first hook function."
        (let ((seen '()))
          (for-each
           (lambda (item)
             ;; "Special case seen=nil since it's the most common case."
             (when (pair? seen)
               (set-cdr! item
                         (seq-filter
                          (lambda (vv) (not (memq (car-safe vv) seen)))
                          (cdr item))))
             (set! seen (nconc (seq-difference (mapcar car (cdr item))
                                               '(eval mode))
                               seen)))
           items))
        ;; "Rather than a loop, maybe we should handle all the dirs
        ;; together, e.g. prompting the user only once." The C's loop is
        ;; kept: each dir's filter may ask its own question.
        (for-each
         (lambda (item)
           (let ((dir-name (car item))
                 (variables (cdr item)))
             (when (pair? variables)
               (for-each
                (lambda (elt)
                  (if (eq? (car elt) 'coding)
                      (unless hack-dir-local-variables--warned-coding
                        (set! hack-dir-local-variables--warned-coding #t)
                        (display-warning
                         'files "Coding cannot be specified by dir-locals"))
                      (begin
                        (unless (memq (car elt) '(eval mode))
                          (set!dir-local-variables-alist
                           (assq-delete-all (car elt)
                                            (dir-local-variables-alist))))
                        (set!dir-local-variables-alist
                         (cons elt (dir-local-variables-alist))))))
                variables)
               (hack-local-variables-filter variables dir-name))))
         items)))

    (define (hack-dir-local-variables-non-file-buffer)
      ;; GNU Emacs's `hack-dir-local-variables-non-file-buffer'
      ;; (`files.el:5192`): "Apply directory-local variables to a
      ;; non-file buffer. For non-file buffers, such as Dired buffers,
      ;; directory-local variables are looked for in `default-directory`
      ;; and its parent directories."
      ;;--------------------------------------------------------------
      (hack-dir-local-variables)
      (hack-local-variables-apply))

    (define (dir-locals--forget-directory-cache directory)
      ;; **This tree's seam for a `setq` that crosses libraries.** GNU
      ;; Emacs's `modify-dir-local-variable` (`files-x.el:571`) does
      ;;
      ;;   (setq dir-locals-directory-cache
      ;;         (assoc-delete-all (file-name-directory variables-file)
      ;;                           dir-locals-directory-cache))
      ;;
      ;; and `files-x.el` is a library of its own here. A `set!` on an
      ;; imported binding would shadow it rather than set it (the tree's
      ;; rule), so the body of that `setq` is this procedure, called by
      ;; `(schemacs files-x)`.
      ;;--------------------------------------------------------------
      (set! dir-locals-directory-cache
            (assoc-delete-all directory dir-locals-directory-cache)))

    (define (normal-mode . rest)
      ;; GNU Emacs's `normal-mode' (files.el:3040): "Choose the major mode
      ;; for this buffer automatically. Also sets up any specified local
      ;; variables of the file or its directory."
      ;;
      ;; "`delay-mode-hooks' being non-nil will have prevented the major
      ;; mode's call to `run-mode-hooks' from calling
      ;; `hack-local-variables'" - so the two calls below are Emacs's
      ;; `normal-mode` itself, after `set-auto-mode`.
      ;;--------------------------------------------------------------
      (let ((find-file (if (pair? rest) (car rest) #f)))
        (kill-all-local-variables)
        (unless (*delay-mode-hooks*)
          (run-hooks (*change-major-mode-after-body-hook*)
                     (*after-change-major-mode-hook*)))
        (let ((enable-local-variables (or (not find-file)
                                          (*enable-local-variables*))))
          (parameterize ((*enable-local-variables* enable-local-variables))
            (set-auto-mode)
            (hack-local-variables)))
        ;; "Turn font lock off and on, to make sure it takes account of
        ;; whatever file local variables are relevant to it" - the mode
        ;; has just been set, and `font-lock-mode' is re-turned-on by the
        ;; global mode's `after-change-major-mode-hook' entry.
        #t))

    (define-custom *initial-major-mode* 'lisp-interaction-mode
      "Major mode command symbol to use for the initial `*scratch*' buffer."
      :type 'function)
    ;; ^ GNU Emacs's `initial-major-mode' (`startup.el'): "Major mode
    ;; command to use for the `*scratch*' buffer."

    (define (set-buffer-major-mode buffer)
      ;; GNU Emacs's `set-buffer-major-mode' (`buffer.c:2283'): "Set an
      ;; appropriate major mode for BUFFER."
      ;;
      ;; **A placement departure**: the C function is `buffer.c`'s, but
      ;; it calls a mode *command* by name, and a name resolves through
      ;; this tree's command table - which is `(schemacs editor
      ;; command)`'s, above the buffer library. It lives here beside its
      ;; one caller instead, as `locate-file-internal' does in
      ;; `fileio.sld'.
      ;;--------------------------------------------------------------
      (let ((function
             (cond ((string=? (buffer-name buffer) "*scratch*")
                    (*initial-major-mode*))
                   (else
                    ;; "function = BVAR (&buffer_defaults, major_mode)"
                    ;; - the *default* value of `major-mode', which is
                    ;; `fundamental-mode' unless something has changed it.
                    ;; **The buffer-defaults table is not carried**; every
                    ;; reader in this tree spells that default out, and so
                    ;; does this. The C's two lines under it - "if nil,
                    ;; and the *current* buffer's mode has no `mode-class'
                    ;; property, use that mode" - are carried for shape,
                    ;; though nothing here can make the default nil.
                    ;;
                    ;; Reading the target buffer's own mode instead, which
                    ;; is what this did, made `C-x b fresh' in a Scheme
                    ;; buffer a Scheme buffer: measured on Emacs 31.1,
                    ;; `(window-normalize-buffer-to-switch-to "fresh")'
                    ;; from a `text-mode' buffer gives `fundamental-mode'.
                    (let ((default 'fundamental-mode))
                      (if default
                          default
                          (let ((current (buffer-local-value
                                          (current-buffer) 'major-mode
                                          'fundamental-mode)))
                            (and (not (get current 'mode-class)) current))))))))
        (if (not function)
            #f
            (with-current-buffer buffer
              ((%mode-function function))
              #t))))

    (define-command (rename-uniquely)
      ;; GNU Emacs's `rename-uniquely' (`files.el:6747'): "Rename current
      ;; buffer to a similar name not already taken. This function is
      ;; useful for creating multiple shell process buffers or multiple
      ;; mail buffers, etc."
      ;;
      ;; It is here, files.el's file, and it reads the current buffer
      ;; because that is what `rename-buffer' acts on.
      ;;--------------------------------------------------------------
      "Rename current buffer to a similar name not already taken.
This function is useful for creating multiple shell process buffers
or multiple mail buffers, etc."
      (interactive)
      (save-match-data
        (let ((base-name (buffer-name)))
          (and (string-match "<[0-9]+>\\'" base-name)
               (not (and (buffer-file-name)
                         (string=? base-name
                                   (file-name-nondirectory-part
                                    (buffer-file-name)))))
               ;; If the existing buffer name has a <NNN>,
               ;; which isn't part of the file name (if any),
               ;; then get rid of that.
               (set! base-name (substring base-name 0 (match-beginning 0))))
          (rename-buffer (generate-new-buffer-name base-name))
          (force-mode-line-update))))

    (*set-buffer-major-mode-function* set-buffer-major-mode)
    (*y-or-n-p-function* y-or-n-p)
    (*rename-uniquely-function* rename-uniquely)
    ;; ^ See the seam's comment in `replace.scm`: `occur-rename-buffer`
    ;; is Emacs's call and this is where the command it names is defined.
    ;; ^ The caller `buffer.c' has and this tree did not:
    ;; `window-normalize-buffer-to-switch-to' creates a buffer for a name
    ;; it has not seen and then runs the mode on it (`window.el:9519'), so
    ;; that a buffer made by `C-x b NAME' has a major mode - and therefore
    ;; gets everything that hangs off `after-change-major-mode-hook',
    ;; `global-tab-line-mode' and `global-font-lock-mode' among them. The
    ;; seam is `window.scm''s, because a mode command is found through the
    ;; command table and that library is below this one.

    (*interactive-read-file-name-function*
     (lambda (prompt must-match initial)
       ;; `f', `F' and `G' (`callint.c:514', `:518', `:522'): the C's
       ;; `read_file_name (callint_message, Qnil, DEFAULT, MUSTMATCH,
       ;; INITIAL, nil)' with this tree's DIR left to `default-directory'
       ;; - which is what the C's `Qnil' DIR means too.
       (read-file-name prompt #f #f must-match initial)))

    (*interactive-read-directory-name-function*
     (lambda (prompt)
       ;; `D' (`callint.c:509'): `read_file_name (BVAR (current_buffer,
       ;; directory), Qlambda, Qnil, Qfile_directory_p)'. Both the DEFAULT
       ;; and the PREDICATE are this library's, which is why the whole
       ;; call is the seam. The sixth argument is the predicate - the
       ;; former departure here ("PREDICATE is not carried") is closed;
       ;; a `D' prompt now completes directories only and refuses a file
       ;; name as Emacs does, and asks for a folder chooser rather than
       ;; a file chooser when it comes from a menu.
       (read-file-name prompt #f (default-directory) 'lambda #f
                       file-directory-p)))

    ;; ---------------------------------------------------------------
    ;; `small-temporary-file-directory' (`files.el:223'),
    ;; `temporary-file-directory' (`:1821') and `make-temp-file'
    ;; (`:1838').
    ;; ---------------------------------------------------------------
    (define-custom *small-temporary-file-directory* #f
      "The directory for writing small temporary files.
If non-nil, this directory is used instead of `temporary-file-directory'
by programs that create small temporary files.  This is for systems that
have fast storage with limited space, such as a RAM disk."
      :type '(choice (const nil) directory)
      :group 'files)

    (define-custom *mounted-file-systems*
      "^\\(?:/\\(?:afs/\\|m\\(?:edia/\\|nt\\)\\|\\(?:ne\\|tmp_mn\\)t/\\)\\)"
      "File systems that ought to be mounted."
      :group 'files
      :version "26.1"
      :type 'regexp)
    ;; ^ GNU Emacs's `mounted-file-systems' (`files.el:1808'). The
    ;; default is the GNU/Linux arm; Emacs's windows-nt/cygwin arm is dead
    ;; here. `temporary-file-directory' and Auto-Revert's notification
    ;; exclusion read it.

    (define-custom *temporary-file-directory*
      ;; The standard value `cus-start.el:283' computes. Its C variable
      ;; is `filelock.c`'s (`DEFVAR_LISP`, initialised nil); filelock
      ;; is not ported, so the variable lives here beside its Lisp
      ;; function and `make-temp-file'. The ms-dos arm needs
      ;; `system-type`, which this tree has not got.
      (let ((tmp (getenv "TMPDIR")))
        (file-name-as-directory
         (if (and tmp (not (string=? tmp ""))) tmp "/tmp")))
      "The directory for writing temporary files."
      :type 'directory
      :group 'files)

    (define (temporary-file-directory)
      ;; GNU Emacs's `temporary-file-directory' (`files.el:1821'): "The
      ;; directory for writing temporary files. ... For a non-remote and
      ;; non-mounted `default-directory', the value of the variable
      ;; `temporary-file-directory' is returned."
      ;;
      ;; A handler on `default-directory' gets the first look
      ;; (`files.el:1830`).
      (let ((handler (find-file-name-handler (default-directory)
                                             'temporary-file-directory)))
        (if handler
            (handler 'temporary-file-directory)
            (if (string-match (*mounted-file-systems*) (default-directory))
                (default-directory)
                (*temporary-file-directory*)))))

    ;; `call-process-region' needs the temp directory too, and
    ;; `callproc.c' reads the C variable Lisp sets here. `callproc.scm'
    ;; is below this library, so it holds a seam and this install is the
    ;; C's `Vtemporary_file_directory' write.
    (*temporary-file-directory-function* temporary-file-directory)

    (define (make-nearby-temp-file prefix . rest)
      ;; GNU Emacs's `make-nearby-temp-file' (`files.el:1858'): "Create
      ;; a temporary file as close as possible to `default-directory'.
      ;; Return the absolute file name of the created file. ... PREFIX,
      ;; DIR-FLAG and SUFFIX have the same meaning as in `make-temp-file'."
      ;;
      ;; The C's first arm is the file-name handler's.  The C's
      ;; `(let ((temporary-file-directory (temporary-file-directory)))'
      ;; re-reads the directory so a handler-influenced answer sticks;
      ;; `make-temp-file' reads it through the same function.
      ;;--------------------------------------------------------------
      (let ((dir-flag (and (pair? rest) (car rest)))
            (suffix (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (let ((handler (find-file-name-handler (default-directory)
                                               'make-nearby-temp-file)))
          (if (and handler (not (file-name-absolute-p (default-directory))))
              (funcall handler 'make-nearby-temp-file prefix dir-flag suffix)
              (make-temp-file prefix dir-flag suffix)))))

    (define (files--make-magic-temp-file absolute-prefix
                                           dir-flag suffix text)
      ;; GNU Emacs's `files--make-magic-temp-file` (`files.el:1863`):
      ;; the handler arm of `make-temp-file`.  Create temp files with
      ;; strict access rights, and retry when the file was created by
      ;; someone else between `make-temp-name' and `write-region`.
      ;;--------------------------------------------------------------
      (with-file-modes #o700
        (let ((contents (if (string? text) text ""))
              (file #f))
          (let loop ()
            (if (guard (e ((file-already-exists? e) #f))
                  (set! file (make-temp-name absolute-prefix))
                  (if suffix (set! file (concat file suffix)))
                  (if dir-flag
                      (make-directory file)
                      (write-region contents #f file #f 'silent #f 'excl))
                  #t)
                file
                (loop))))))

    (define (make-temp-file prefix . rest)
      ;; GNU Emacs's `make-temp-file' (`files.el:1838`): "Create a
      ;; temporary file. ... If DIR-FLAG is non-nil, create a new empty
      ;; directory instead of a file. If SUFFIX is non-nil, add that at
      ;; the end of the file name. If TEXT is a string, insert it into
      ;; the new file."
      ;;--------------------------------------------------------------
      (let ((dir-flag (if (pair? rest) (car rest) #f))
            (suffix (if (and (pair? rest) (pair? (cdr rest)))
                        (cadr rest) #f))
            (text (if (and (pair? rest) (pair? (cdr rest))
                           (pair? (cddr rest)))
                      (caddr rest) #f)))
        (let ((absolute-prefix
               (if (or (= (string-length prefix) 0)
                       (member prefix '("." "..")))
                   (string-append (file-name-as-directory
                                   (*temporary-file-directory*))
                                  prefix)
                   (expand-file-name prefix (*temporary-file-directory*)))))
          (if (find-file-name-handler absolute-prefix 'write-region)
              (files--make-magic-temp-file absolute-prefix
                                           dir-flag suffix text)
              (make-temp-file-internal absolute-prefix
                                       (if dir-flag #t #f)
                                       (or suffix "")
                                       text)))))

    ;;----------------------------------------------------------------
    ;; Auto-save file names (`files.el:394-441', `:7789'-`:7919')
    ;;----------------------------------------------------------------

    (define-custom *auto-save-default* #t
      "Non-nil says by default do auto-saving of every file-visiting buffer."
      :type 'boolean
      :group 'auto-save)

    (define-custom *auto-save-file-name-transforms*
      (list
       (list "\\`/[^/]*:\\([^/]*/\\)*\\([^/]*\\)\\'"
             (concat (*temporary-file-directory*) "\\2")
             #t))
      "Transforms to apply to buffer file name before making auto-save file name.

Each transform is a list (REGEXP REPLACEMENT UNIQUIFY):

REGEXP is a regular expression to match against the file name.
If it matches, `replace-match' is used to replace the
matching part with REPLACEMENT.

If the optional element UNIQUIFY is nil, Emacs does not check for
file name clashes, so using that is not recommended.  If UNIQUIFY
is one of the members of `secure-hash-algorithms', Emacs
constructs the nondirectory part of the auto-save file name by
applying that `secure-hash' to the buffer file name.  This avoids
any risk of excessively long file names.  Finally, if UNIQUIFY is
any other value the auto-save file name is constructed by taking
the directory part of the replaced file-name, concatenated with
the buffer file name with all directory separators changed to `!'
to prevent clashes.  This will not work correctly if your
filesystem truncates the resulting name.

All the transforms in the list are tried, in the order they are listed.
When one transform applies, its result is final;
no further transforms are tried.

The default value is set up to put the auto-save file into the
temporary directory (see the variable `temporary-file-directory') for
editing a remote file."
      :group 'auto-save
      :version "21.1"
      :type '(repeat (list regexp string boolean)))

    (define (files--transform-file-name filename transforms prefix suffix)
      "Transform FILENAME according to TRANSFORMS.
See `auto-save-file-name-transforms' for the format of
TRANSFORMS.  PREFIX is prepended to the non-directory portion of
the resulting file name, and SUFFIX is appended."
      ;; `files.el:7845'.  The MS-DOS/Windows arms are dead on this
      ;; platform (`system-type` is not imported here); the secure-hash
      ;; arm's digest primitive is not ported yet, so selecting one of
      ;; those algorithms signals rather than guessing.
      (save-match-data
        (let ((result #f)
              (uniq #f))
          ;; Apply user-specified translations to the file name.
          (while (and (pair? transforms) (not result))
            (let ((transform (car transforms)))
              (if (string-match (car transform) filename)
                  (begin
                    (set! result (replace-match (cadr transform) #t #f
                                                filename))
                    (set! uniq (and (pair? (cddr transform))
                                    (caddr transform)))))
              (set! transforms (cdr transforms))))
          (when result
            (set! filename
                  (cond
                   ((memq uniq (secure-hash-algorithms))
                    (error "secure-hash is not ported"))
                   (uniq
                    (concat (file-name-directory result)
                            (subst-char-in-string
                             #\/ #\!
                             (string-replace "!" "!!" filename))))
                   (else result))))
          (set! result
                (concat (file-name-directory filename)
                        prefix
                        (file-name-nondirectory filename)
                        suffix))
          ;; Make sure auto-save file names don't contain characters
          ;; invalid for the underlying filesystem.
          (expand-file-name result))))

    (define (make-auto-save-file-name)
      "Return file name to use for auto-saves of current buffer.
Does not consider `auto-save-visited-file-name' as that variable is checked
before calling this function.
See also `auto-save-file-name-p'."
      ;; `files.el:7789'.
      (if (buffer-file-name)
          (let ((handler (find-file-name-handler
                          (buffer-file-name) 'make-auto-save-file-name)))
            (if handler
                (handler 'make-auto-save-file-name)
                (files--transform-file-name
                 (buffer-file-name) (*auto-save-file-name-transforms*)
                 "#" "#")))
          ;; Deal with buffers that don't have any associated files.
          (let ((buffer-name (buffer-name))
                (limit 0)
                (file-name #f))
            (while (string-match "[^A-Za-z0-9_.~#+-]" buffer-name limit)
              (let* ((character (char->integer
                                 (string-ref buffer-name
                                             (match-beginning 0))))
                     (replacement (ef:format "%%%02X" character)))
                (set! buffer-name
                      (replace-match replacement #t #t buffer-name))
                (set! limit (+ 1 (match-end 0)))))
            (set! file-name
                  (make-temp-file
                   (let ((fname
                          (expand-file-name
                           (ef:format "#%s#" buffer-name)
                           (cond
                            ((file-writable-p (default-directory))
                             (default-directory))
                            ((file-writable-p "/var/tmp/") "/var/tmp/")
                            (else "~/")))))
                     fname)
                   #f "#"))
            ;; make-temp-file creates the file, but we don't want it to
            ;; exist until we do an auto-save.
            (condition-case nil
                (delete-file file-name)
              (file-error #f))
            file-name)))

    ;;----------------------------------------------------------------
    ;; Lock file names and the lock-file mode (`files.el:545', `:7909')
    ;;----------------------------------------------------------------

    (define-custom *lock-file-name-transforms* '()
      "Transforms to apply to buffer file name before making a lock file name.
This has the same syntax as `auto-save-file-name-transforms',
but applies to lock file names instead of auto-save file names.

By default, Emacs puts each lock file into the same directory as the
file it locks, prepending \".#\" to the base file name.

Note that changing this could break lock file functionality, e.g.:
if different users access the same file, using different lock file settings;
if accessing files on a shared file system from different hosts,
using a transform that puts the lock files on a local file system."
      :group 'files
      :type '(repeat (list regexp string boolean))
      :version "28.1")

    (define-custom *remote-file-name-inhibit-locks* #f
      "Whether to create file locks for remote files."
      :group 'files
      :group 'tramp
      :version "28.1"
      :type 'boolean)

    (define-minor-mode lock-file-mode
      "Toggle file locking in the current buffer (Lock File mode)."
      :version "28.1"
      (set!create-lockfiles
       (and (buffer-local-value (current-buffer) 'lock-file-mode #f) #t)))

    (define (make-lock-file-name filename)
      "Make a lock file name for FILENAME.
By default, this just prepends \".#\" to the non-directory part
of FILENAME, but the transforms in `lock-file-name-transforms'
are done first."
      ;; `files.el:7909'.
      (let ((handler (find-file-name-handler filename 'make-lock-file-name)))
        (if handler
            (handler 'make-lock-file-name filename)
            (files--transform-file-name filename
                                        (*lock-file-name-transforms*)
                                        ".#" ""))))

    (define (get-truename-buffer filename)
      "Return the buffer with `file-truename' equal to FILENAME (a string).
If there is no such live buffer, return nil.
See also `find-buffer-visiting'."
      ;; GNU Emacs's `get-truename-buffer' (`buffer.c:524'), placed here
      ;; because this tree has no per-buffer `buffer-file-truename' field;
      ;; the truename is computed from the visited name.
      (let loop ((rest (buffer-list)))
        (cond ((null? rest) #f)
              ((let ((file (buffer-file-name (car rest))))
                 (and file (string=? (file-truename file) filename)))
               (car rest))
              (else (loop (cdr rest))))))

    ;; Install the filelock seams (`filelock.c' calls these Lisp
    ;; functions through the obarray).
    (*make-lock-file-name-function* make-lock-file-name)
    (*get-truename-buffer-function* get-truename-buffer)
    (*buffer-file-truename-function*
     (lambda (buffer)
       (let ((file (buffer-file-name buffer)))
         (and file (file-truename file)))))

    (define (file-extended-attributes filename)
      "Return an alist of extended attributes of file FILENAME.

Extended attributes are platform-specific metadata about the file,
such as SELinux context, list of ACL entries, etc."
      ;; `files.el:5429'.
      (list (cons 'acl (file-acl filename))
            (cons 'selinux-context (file-selinux-context filename))))

    (define (set-file-extended-attributes filename attributes)
      "Set extended attributes of file FILENAME to ATTRIBUTES.

ATTRIBUTES must be an alist of file attributes as returned by
`file-extended-attributes'.
Value is t if the function succeeds in setting the attributes."
      ;; `files.el:5437'.
      (let ((result #f))
        (dolist (elt attributes)
          (let ((attr (car elt))
                (val (cdr elt))
                (rv #f))
            (cond ((eq? attr 'acl)
                   (set! rv (set-file-acl filename val)))
                  ((eq? attr 'selinux-context)
                   (set! rv (set-file-selinux-context filename val))))
            (set! result (or result rv))))
        result))

    (define locate-dominating-stop-dir-regexp
      "\\`\\(?:[\\/][\\/][^\\/]+[\\/]\\|/\\(?:net\\|afs\\|\\.\\.\\.\\)/\\)\\'"
      ;; "Regexp of directory names that stop the search in
      ;; `locate-dominating-file'.  Any directory whose name matches this
      ;; regexp will be treated like a kind of root directory by
      ;; `locate-dominating-file', which will stop its search when it
      ;; bumps into it."  (`files.el:1254'.)
      )

    (define (locate-dominating-file file name)
      ;; GNU Emacs's `locate-dominating-file' (`files.el:1264'):
      ;; "Starting at FILE, look up directory hierarchy for directory
      ;; containing NAME.  ...  Return the directory where we found NAME,
      ;; or nil if not found."
      ;;
      ;; **Represent /home/luser/foo as ~/foo** so that we don't try to
      ;; look for NAME in /home or in / (the C's comment).  NAME may be a
      ;; string or a predicate of one argument; the predicate is called
      ;; with every directory the walk examines, starting with FILE.
      ;;--------------------------------------------------------------
      (set! file (abbreviate-file-name (expand-file-name file)))
      (when (and (not (directory-name-p file))
                 (file-directory-p file))
        (set! file (file-name-as-directory file)))
      (let loop ((file file) (root #f))
        (cond ((or root
                   (not file)
                   (string-match locate-dominating-stop-dir-regexp file))
               (if root (file-name-as-directory root) #f))
              (else
               ;; `file-name-directory' is `file-name-directory-part' in
               ;; this tree (`fileio.scm:374'), the spelling every other
               ;; caller uses.
               (let* ((file (file-name-directory-part file))
                      (try (if (string? name)
                               (file-exists-p (expand-file-name name file))
                               (name file))))
                 ;; **A predicate's answer is Elisp truthiness**: `'()` is
                 ;; Emacs's nil and this tree's second nil, so a predicate
                 ;; that answers an empty list (`dir-locals--base-file`
                 ;; when the directory has no `.dir-locals.scm`) must not
                 ;; count as a match - it did, and `dir-locals-find-file`
                 ;; answered every directory it started in.
                 (cond
                  ((not (or (not try) (null? try))) (loop file file))
                  (else
                   ;; The C's `(equal file (setq file (file-name-directory
                   ;; (directory-file-name file))))` relies on `file` being
                   ;; read before the `setq`. Scheme's argument order is
                   ;; unspecified and the compiler evaluated the second
                   ;; operand first, so the comparison saw the *parent* and
                   ;; stopped the walk at the first directory it looked in.
                   ;; The two steps are spelled out here.
                   (let ((next (file-name-directory-part
                                (directory-file-name file))))
                     (if (equal? file next)
                         (loop #f root)
                         (loop next root))))))))))

    ;;================================================================
    ;; The backup machinery, symbolic file modes, and directory copying
    ;;
    ;; Ported 2026-11-30 for `dired-aux.el'. These are `files.el`'s, and
    ;; they are appended as one block rather than interleaved with the
    ;; rest of the file because this library is large and the group is
    ;; self-contained; each function names its `files.el` line.  Handler
    ;; arms are carried where the primitive exists; the MS-DOS/Windows
    ;; arms of `make-backup-file-name-1' and `copy-directory' are named
    ;; as not carried rather than faked.
    ;;================================================================

    (define-custom make-backup-files #t
      "Non-nil means make a backup of a file the first time it is saved.
This can be done by renaming the file or by copying.

Renaming means that Emacs renames the existing file so that it is a
backup file, then writes the buffer into a new file.  Any other names
that the old file had will now refer to the backup file.  The new file
is owned by you and its group is defaulted.

Copying means that Emacs copies the existing file into the backup
file, then writes the buffer on top of the existing file.  Any other
names that the old file had will now refer to the new (edited) file.

The file's owner and group are unchanged.

The choice of renaming or copying is controlled by the variables
`backup-by-copying', `backup-by-copying-when-linked',
`backup-by-copying-when-mismatch' and
`backup-by-copying-when-privileged-mismatch'.  Renaming is the default
choice.")
    ;; ^ GNU Emacs's `make-backup-files` (`files.el:96`).

    (define backup-inhibited (make-parameter #f))
    ;; ^ GNU Emacs's `backup-inhibited` (`files.el:119`): a defvar, so a
    ;;   dynamic variable and a parameter here.

    (define *find-file-not-found-functions* (make-parameter '()))
    ;; ^ GNU Emacs's `find-file-not-found-functions` (`files.el:602`):
    ;;   normal hook run by `find-file-noselect` when a file is missing.

    (define-custom version-control #f
      "Control use of version-numbered backup files.
When t, make numbered backup files unconditionally.
When nil, make them for files that already have numbered backups.
Any other value means to ask the user whether to make numbered backups.")
    ;; ^ `files.el:298'.

    (define-custom dired-kept-versions 2
      "When cleaning directory, number of versions of numbered backups to keep.
Overrides `kept-new-versions' in `dired-clean-directory'.")
    ;; ^ `files.el:313'.

    (define-custom kept-old-versions 2
      "Number of oldest versions to keep when a new numbered backup is made.
See `version-control' for how Emacs decides whether to make numbered backups.")
    ;; ^ `files.el:333'.

    (define-custom kept-new-versions 2
      "Number of newest versions to keep when a new numbered backup is made.
Includes the new backup.  Must be greater than 0.")
    ;; ^ `files.el:340'.

    (define-custom backup-directory-alist '()
      "Alist of file name patterns and backup directory names.
Each element looks like (REGEXP . DIRECTORY).  Backups of files with
names matching REGEXP will be made in DIRECTORY.  DIRECTORY may be
relative or absolute.  If it is absolute, so that all matching files
are backed up into the same directory, the file names in this
directory will be the full name of the file backed up with all
directory separators changed to `!' to prevent clashes.  This will not
work correctly if your filesystem truncates the resulting name.

For the common case of all backups going into one directory, the alist
should contain a single element pairing \".\" with the appropriate
directory name.

If this variable is nil, or it fails to match a file name, the backup
is made in the original file's directory.")
    ;; ^ `files.el:5776'.

    (define-custom copy-directory-create-symlink #f
      "This option influences the handling of symbolic links in `copy-directory'.
If non-nil, `copy-directory' will create a symbolic link if the
source directory is a symbolic link.  If nil, it'll follow the
symbolic link and copy the contents instead.")
    ;; ^ `files.el:6150'.

    ;; `make-backup-file-name-function` is a `define-custom` below, after
    ;; the default function whose procedure is its standard value.

    (define (make-backup-file-name file)
      "Create the non-numeric backup file name for FILE.
This calls the function that `make-backup-file-name-function' specifies,
with a single argument FILE."
      ;; `files.el:5829'.
      ;;--------------------------------------------------------------
      (funcall (or (make-backup-file-name-function)
                   make-backup-file-name--default-function)
               file))

    (define (make-backup-file-name--default-function file)
      "Default function for `make-backup-file-name'.
Normally this just returns FILE's name with `~' appended.
It searches for a match for FILE in `backup-directory-alist'.
If the directory for the backup doesn't exist, it is created."
      ;; `files.el:5837'. The C's MS-DOS long-name arm is not carried
      ;; (there is no `system-type' in this tree), so the Unix arm is the
      ;; whole of it.
      ;;--------------------------------------------------------------
      (string-append (make-backup-file-name-1 file) "~"))

    ;; **Defined after the function whose procedure is its standard
    ;; value.** GITE's `files.el:5757' makes this a defcustom whose
    ;; default is `#'make-backup-file-name--default-function'; a
    ;; `define-custom` evaluates its standard value at declaration, so
    ;; that function has to exist first (Emacs's `#'SYMBOL` is just the
    ;; symbol there, but a procedure here - a definition is a value).
    (define-custom make-backup-file-name-function
      make-backup-file-name--default-function
      "A function that `make-backup-file-name' uses to create backup file names.
The function receives a single argument, the original file name.

If you change this, you may need to change `backup-file-name-p' and
`file-name-sans-versions' too.

You could make this buffer-local to do something special for specific files.

For historical reasons, a value of nil means to use the default function.
This should not be relied upon.

See also `backup-directory-alist'."
      :version "24.4"
      :group 'backup
      :type '(choice (const :tag "Deprecated way to get the default function" #f)
                     (function :tag "Function")))

    (define (make-backup-file-name-1 file)
      "Subroutine of `make-backup-file-name--default-function'.
The function `find-backup-file-name' also uses this."
      ;; `files.el:5852'. The Windows/`file-remote-p' normalisation is
      ;; not carried; the Unix cases are the C's.
      ;;--------------------------------------------------------------
      (let loop ((alist (backup-directory-alist))
                 (backup-directory #f))
        (let ((elt (and (pair? alist) (car alist))))
          (cond
           ((and elt (string-match (car elt) file))
            (loop '() (cdr elt)))
           (elt (loop (cdr alist) backup-directory))
           (else
            (let ((abs-backup-directory
                   (if backup-directory
                       (expand-file-name backup-directory
                                         (file-name-directory-part file))
                       #f)))
              ;; "If the directory for the backup doesn't exist, it is
              ;; created" - and a directory that cannot be made means no
              ;; backup directory, the C's `condition-case`.
              (when (and abs-backup-directory
                         (not (file-exists-p abs-backup-directory))
                         (not (guard (e (#t #f))
                                (make-directory abs-backup-directory 'parents)
                                #t)))
                (set! backup-directory #f)
                (set! abs-backup-directory #f))
              (cond
               ((not backup-directory) file)
               ((file-name-absolute-p backup-directory)
                (expand-file-name
                 (subst-char-in-string #\/ #\!
                                       (string-replace "!" "!!" file))
                 backup-directory))
               (else
                (expand-file-name (file-name-nondirectory-part file)
                                  (file-name-as-directory
                                   abs-backup-directory))))))))))

    (define *backup-extract-version-start* (make-parameter #f))
    ;; ^ `backup-extract-version-start` (`files.el:5927'), a `defvar` the
    ;; C `let`-binds around a `mapcar` - so a parameter here.

    (define (backup-extract-version fn)
      "Given the name of a numeric backup file, FN, return the backup number.
Uses the free variable `backup-extract-version-start', whose value should be
the index in the name where the version number begins."
      ;; `files.el:5931'.
      ;;--------------------------------------------------------------
      (let ((start (*backup-extract-version-start*)))
        (if (and start
                 (string-match "[0-9]+~/?$" fn start)
                 (= (match-beginning 0) start))
            (string-to-number (substring fn start
                                         (- (string-length fn) 1)))
            0)))

    (define (find-backup-file-name fn)
      "Find a file name for a backup file FN, and suggestions for deletions.
Value is a list whose car is the name for the backup file
and whose cdr is a list of old versions to consider deleting now.
If the value is nil, don't make a backup.
Uses `backup-directory-alist' in the same way as
`make-backup-file-name--default-function' does."
      ;; `files.el:5936'.  The handler arm is below.  The C's
      ;; `condition-case' catches `file-error`; this tree has one error
      ;; condition, so the guard is broad - a named departure. The
      ;; MS-DOS arm is not carried.
      ;;--------------------------------------------------------------
      (let ((handler (find-file-name-handler fn 'find-backup-file-name)))
        (if handler
            (handler 'find-backup-file-name fn)
            (if (eq? (version-control) 'never)
                (list (make-backup-file-name fn))
                (let* ((basic-name (make-backup-file-name-1 fn))
                 (base-versions (string-append
                                 (file-name-nondirectory-part basic-name)
                                 ".~"))
                 (state
                  ;; `backup-extract-version` reads this parameter, so it
                  ;; must be a *dynamic* binding - a `let` of a parameter
                  ;; name binds the parameter object itself, which the
                  ;; reader then applies: "Wrong type to apply: 5".
                  (parameterize
                      ((*backup-extract-version-start*
                        (string-length base-versions)))
                    (guard (e (#t #f))
                      (let* ((possibilities
                                  (file-name-all-completions
                                   base-versions
                                   (file-name-directory-part basic-name)))
                                 (versions (sort
                                            (map backup-extract-version
                                                 possibilities)
                                            <))
                                 (high-water-mark (apply max 0 versions))
                                 (deserve-versions-p
                                  (or (version-control)
                                      (> high-water-mark 0)))
                                 (number-to-delete
                                  (- (length versions)
                                     (kept-old-versions)
                                     (kept-new-versions)
                                     -1)))
                            (list possibilities versions high-water-mark
                                  deserve-versions-p number-to-delete))))))
            (if (not state)
                (list (make-backup-file-name fn))
                (let ((possibilities (list-ref state 0))
                      (versions (list-ref state 1))
                      (high-water-mark (list-ref state 2))
                      (deserve-versions-p (list-ref state 3))
                      (number-to-delete (list-ref state 4)))
                  (if (not deserve-versions-p)
                      (list (make-backup-file-name fn))
                      (cons (string-append basic-name ".~"
                                           (number->string
                                            (+ 1 high-water-mark))
                                           "~")
                            (if (and (> number-to-delete 0)
                                     (>= (+ (kept-new-versions)
                                            (kept-old-versions)
                                            -1)
                                         0))
                                (map (lambda (n)
                                       (string-append basic-name ".~"
                                                      (number->string n)
                                                      "~"))
                                     (let ((v (nthcdr (kept-old-versions)
                                                      versions)))
                                       (set-cdr! (nthcdr (- number-to-delete 1)
                                                         v)
                                                 '())
                                       v))
                                '()))))))))))

    (define (file-newest-backup filename)
      "Return most recent backup file for FILENAME or nil if no backups exist."
      ;; `files.el:6721'.
      ;;--------------------------------------------------------------
      (car (file-backup-file-names filename)))

    (define (file-backup-file-names filename)
      "Return a list of backup files for FILENAME.
The list will be sorted by modification time so that the most
recent files are first."
      ;; `files.el:6725'. `file-name-all-completions` is dired.c's, and
      ;; its ALL-FLAG arm is what this asks for.
      ;;--------------------------------------------------------------
      (let* ((filename (file-name-sans-versions
                        (make-backup-file-name (expand-file-name filename))))
             (dir (file-name-directory-part filename)))
        (if (file-directory-p dir)
            ;; The C maps the names to full names *before* filtering
            ;; them (`(mapcar (lambda (file) (concat dir file)) ...)`),
            ;; and compares the sans-versions full name with FILENAME.
            (sort (let loop ((rest (map (lambda (file)
                                          (string-append dir file))
                                        (file-name-all-completions
                                         (file-name-nondirectory-part filename)
                                         dir)))
                             (acc '()))
                    (cond ((null? rest) (reverse acc))
                          ((and (backup-file-name-p (car rest))
                                (string=? (file-name-sans-versions (car rest))
                                          filename))
                           (loop (cdr rest) (cons (car rest) acc)))
                          (else (loop (cdr rest) acc))))
                  (lambda (a b) (file-newer-than-file-p a b)))
            '())))

    (define (%truename-or-expanded file)
      ;; `file-truename` answers even for a name that does not exist -
      ;; Emacs resolves the existing prefix and appends the rest. This
      ;; tree's is Guile's `canonicalize-path`, which raises instead, so
      ;; a *missing* tail under a symlinked directory is the one case
      ;; where this fallback differs; every existing path is exact.
      ;;--------------------------------------------------------------
      (guard (e (#t (expand-file-name file)))
        (file-truename file)))

    (define (file-equal-p file1 file2)
      "Return non-nil if files FILE1 and FILE2 name the same file.
If FILE1 or FILE2 does not exist, the return value is unspecified."
      ;; `files.el:6941'. The handler arm and the Haiku timestamp
      ;; exception are not carried.
      ;;--------------------------------------------------------------
      (let ((handler (or (find-file-name-handler file1 'file-equal-p)
                         (find-file-name-handler file2 'file-equal-p))))
        (if handler
            (handler 'file-equal-p file1 file2)
            (let ((f1-attr (file-attributes (%truename-or-expanded file1)))
                  (f2-attr (file-attributes (%truename-or-expanded file2))))
              (and f1-attr f2-attr (equal? f1-attr f2-attr))))))

    (define (file-in-directory-p file dir)
      "Return non-nil if DIR is a parent directory of FILE.
Value is non-nil if FILE is inside DIR or inside a subdirectory of DIR.
A directory is considered to be a \"parent\" of itself.
DIR must be an existing directory, otherwise the function returns nil."
      ;; `files.el:6964'. **An `if`, not a `when`**: a `when` whose test
      ;; fails answers the unspecified value, which is true, and this is
      ;; a predicate - a caller with DIR a file got "in the directory"
      ;; for everything.
      ;;--------------------------------------------------------------
      (let ((handler (or (find-file-name-handler file 'file-in-directory-p)
                         (find-file-name-handler dir 'file-in-directory-p))))
        (if handler
            (handler 'file-in-directory-p file dir)
            (if (file-directory-p dir)
                (let loop ((file (%truename-or-expanded file))
                           (dir (%truename-or-expanded dir))
                           (root (cond ((string-prefix? "//" file) "//")
                                       ((string-prefix? "/" file) "/")
                                       (else ""))))
                  (let ((ls1 (split-string file "/" #t))
                        (ls2 (split-string dir "/" #t)))
                    (let scan ((ls1 ls1) (ls2 ls2) (root root) (mismatch #f))
                      (cond
                       ((or (null? ls1) (null? ls2) mismatch)
                        (if mismatch #f (file-equal-p root dir)))
                       ((string=? (car ls1) (car ls2))
                        (scan (cdr ls1) (cdr ls2)
                              (string-append root (car ls1) "/")
                              #f))
                       (else (scan '() '() root #t))))))
                #f))))

    (define (copy-directory directory newname . rest)
      "Copy DIRECTORY to NEWNAME.  Both args must be strings.
This function always sets the file modes of the output files to match
the corresponding input file.

The third arg KEEP-TIME non-nil means give the output files the same
last-modified time as the old ones.  (This works on only some systems.)

A prefix arg makes KEEP-TIME non-nil.

Noninteractively, the PARENTS argument says whether to create
parent directories if they don't exist.  Interactively, this
happens by default.

If DIRECTORY is a symlink and `copy-directory-create-symlink' is
non-nil, create a symlink with the same target as DIRECTORY.

If NEWNAME is a directory name, copy DIRECTORY as a subdirectory
there.  However, if called from Lisp with a non-nil optional
argument COPY-CONTENTS, copy the contents of DIRECTORY directly
into NEWNAME instead."
      ;; `files.el:7017'. The handler arm and the Android timestamp arm
      ;; are not carried.
      ;;--------------------------------------------------------------
      (let* ((keep-time (and (pair? rest) (car rest)))
             (parents (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (copy-contents (and (pair? rest) (pair? (cdr rest))
                                 (pair? (cddr rest)) (caddr rest)))
             (directory (directory-file-name (expand-file-name directory)))
             (newname (expand-file-name newname)))
        (when (file-in-directory-p newname directory)
          (error "Cannot copy `~a' into its subdirectory `~a'"
                 directory newname))
        (let ((handler (or (find-file-name-handler directory 'copy-directory)
                           (find-file-name-handler newname 'copy-directory))))
          (if handler
              (handler 'copy-directory directory newname keep-time parents
                       copy-contents)
              (if (and (file-symlink-p directory) (copy-directory-create-symlink))
            (let ((target (car (file-attributes directory))))
              (if (directory-name-p newname)
                  (make-symbolic-link
                   target
                   (string-append newname
                                  (file-name-nondirectory-part directory))
                   #t)
                  (make-symbolic-link target newname #t)))
            (let ((follow
                   (if (not (directory-name-p newname))
                       ;; If NEWNAME is not a directory name, create it;
                       ;; that is where we will copy the files of
                       ;; DIRECTORY.
                       (make-directory newname parents)
                       ;; NEWNAME is a directory name.  If COPY-CONTENTS
                       ;; is non-nil, create NEWNAME if it is not already
                       ;; a directory; otherwise, create
                       ;; NEWNAME/[DIRECTORY-BASENAME].
                       (begin
                         (unless copy-contents
                           (set! newname
                                 (string-append
                                  newname
                                  (file-name-nondirectory-part directory))))
                         (guard (e (#t (if (file-directory-p newname)
                                            #f
                                            (raise e))))
                           (make-directory
                            (directory-file-name newname) parents))))))
              ;; Copy recursively.
              (for-each
               (lambda (file)
                 (let* ((target (string-append
                                 (file-name-as-directory newname)
                                 (file-name-nondirectory-part file)))
                        (filetype (car (file-attributes file))))
                   (cond
                    ((eq? filetype #t)      ; Directory but not a symlink.
                     (copy-directory file target keep-time parents #t))
                    ((string? filetype)     ; Symbolic link
                     (make-symbolic-link filetype target #t))
                    (else (copy-file file target #t keep-time)))))
               (directory-files directory 'full
                                directory-files-no-dot-files-regexp))
              ;; Set directory attributes.
              (let ((modes (file-modes directory))
                    (times (and keep-time
                                (file-attribute-modification-time
                                 (file-attributes directory)))))
                (when modes
                  (set-file-modes newname modes (unless follow 'nofollow)))
                (when times
                  (set-file-times newname times (unless follow 'nofollow))))))))))

    (define directory-files-no-dot-files-regexp
      "[^.]\\|\\.\\.\\.")
    ;; ^ `files.el:6836`: "Regexp matching any file name except `.` and
    ;; `..'."

    ;;----------------------------------------------------------------
    ;; Symbolic file modes (`files.el:8970`-`:9100`)
    ;;------------------------------------------------------------------

    (define (file-modes-char-to-who char)
      "Convert CHAR to a numeric bit-mask for extracting mode bits.
CHAR is in [ugoa] and represents the category of users (Owner, Group,
Others, or All) for whom to produce the mask.
The bit-mask that is returned extracts from mode bits the access rights
for the specified category of users."
      ;; `files.el:8970'.
      ;;--------------------------------------------------------------
      (cond ((char=? char #\u) #o4700)
            ((char=? char #\g) #o2070)
            ((char=? char #\o) #o1007)
            ((char=? char #\a) #o7777)
            (else (error "~a: Bad `who' character" char))))

    (define (file-modes-char-to-right char . rest)
      "Convert CHAR to a numeric value of mode bits.
CHAR is in [rwxXstugo] and represents symbolic access permissions.
If CHAR is in [Xugo], the value is taken from FROM (or 0 if omitted)."
      ;; `files.el:8982'. Emacs's `(eq char ?u)` arms follow.
      ;;--------------------------------------------------------------
      (let ((from (or (and (pair? rest) (car rest)) 0)))
        (cond ((char=? char #\r) #o0444)
              ((char=? char #\w) #o0222)
              ((char=? char #\x) #o0111)
              ((char=? char #\s) #o6000)
              ((char=? char #\t) #o1000)
              ;; Rights relative to the previous file modes.
              ((char=? char #\X) (if (= (logand from #o111) 0) 0 #o0111))
              ((char=? char #\u)
               (let ((uright (logand #o4700 from)))
                 (+ uright (quotient uright #o10)
                    (quotient uright #o100))))
              ((char=? char #\g)
               (let ((gright (logand #o2070 from)))
                 (+ gright (quotient gright #o10) (* gright #o10))))
              ((char=? char #\o)
               (let ((oright (logand #o1007 from)))
                 (+ oright (* oright #o10) (* oright #o100))))
              (else (error "~a: Bad right character" char)))))

    (define (file-modes-rights-to-number rights who-mask . rest)
      "Convert a symbolic mode string specification to an equivalent number.
RIGHTS is the symbolic mode spec, it should match \"([+=-][rwxXstugo]*)+\".
WHO-MASK is the bit-mask specifying the category of users to which to
apply the access permissions.  See `file-modes-char-to-who'.
FROM (or 0 if nil) gives the mode bits on which to base permissions if
RIGHTS request to add, remove, or set permissions based on existing ones,
as in \"og+rX-w\"."
      ;; `files.el:9005'. The C's `(pop list-rights)` walk is a named
      ;; `let` here.
      ;;--------------------------------------------------------------
      (let* ((num-rights (or (and (pair? rest) (car rest)) 0))
             (list-rights (string->list rights))
             (op (and (pair? list-rights) (car list-rights)))
             (list-rights (if (pair? list-rights) (cdr list-rights) '())))
        (let loop ((op op) (list-rights list-rights) (num-rights num-rights))
          (if (memq op '(#\+ #\- #\=))
              (let rights-loop ((rest list-rights) (num-right 0))
                (let ((char-right (and (pair? rest) (car rest))))
                  (if (memv char-right '(#\r #\w #\x #\X #\s #\t #\u #\g #\o))
                      (rights-loop
                       (cdr rest)
                       (logior num-right
                               (file-modes-char-to-right char-right
                                                         num-rights)))
                      (let ((num-right (logand who-mask num-right))
                            (next-op char-right))
                        (loop next-op
                              rest
                              (cond ((char=? op #\+)
                                     (logior num-rights num-right))
                                    ((char=? op #\-)
                                     (logand num-rights (lognot num-right)))
                                    (else
                                     (logior (logand num-rights
                                                     (lognot who-mask))
                                             num-right))))))))
              num-rights))))

    (define (default-file-modes)
      "Return the default file protection for created files.
The value is an integer."
      ;; `fileio.c:3734`: `(~ realmask) & 0777`. Guile has no reader for
      ;; the umask, only `(umask NEW)` answering the old value, so it is
      ;; read by setting 0 and restoring - a transient change no other
      ;; thread sees in practice here, and a named departure.
      ;;--------------------------------------------------------------
      (let ((old (umask 0)))
        (umask old)
        (logand (lognot old) #o777)))

    (define (file-modes-symbolic-to-number modes . rest)
      "Convert symbolic file modes to numeric file modes.
MODES is the string to convert, it should match
\"[ugoa]*([+=-][rwxXstugo]*)+,...\".
FROM (or 0 if nil) gives the mode bits on which to base permissions if
MODES request to add, remove, or set permissions based on existing ones,
as in \"og+rX-w\"."
      ;; `files.el:9073'.
      ;;--------------------------------------------------------------
      (let ((num-modes (or (and (pair? rest) (car rest)) 0)))
        (let loop ((modes modes) (num-modes num-modes))
          ;; `(string-to-char modes)` is 0 for the empty string in
          ;; Emacs; `string-ref` raises here, so the test is the length.
          (if (= (string-length modes) 0)
              num-modes
              (if (string-match "^\\([ugoa]*\\)\\([+=-][rwxXstugo]*\\)+\\(,\\|\\)"
                                modes)
                  (let ((num-who (apply logior 0
                                        (map file-modes-char-to-who
                                             (string->list
                                              (match-string 1 modes))))))
                    (when (= num-who 0)
                      (set! num-who (logior #o7000 (default-file-modes))))
                    (loop (substring modes (match-end 3))
                          (file-modes-rights-to-number
                           (substring modes (match-end 1))
                           num-who num-modes)))
                  (error "Parse error in modes near `~a'" modes))))))

    ;;----------------------------------------------------------------
    ;; The user's own directory, and the file names Emacs puts in it
    ;;------------------------------------------------------------------

    (define-custom user-emacs-directory-warning #t
      "Non-nil means warn if unable to access or create `user-emacs-directory'.
Set this to nil at your own risk, as it might lead to data loss
when Emacs tries to write something to a non-existent or
inaccessible location."
      :type 'boolean
      :group 'initialization
      :version "24.4")
    ;; ^ GNU Emacs's `user-emacs-directory-warning' (`files.el:1295').
    ;; Its `:initialize` is absent; startup re-evaluates it (Emacs's
    ;; `custom-reevaluate-setting` at `startup.el:1745`, which this
    ;; tree does not need - the standard is a constant).

    (define-syntax with-file-modes
      ;; GNU Emacs's `with-file-modes' (`subr.el:5804'): "Execute BODY
      ;; with default file permissions temporarily set to MODES.
      ;; MODES is as for `set-default-file-modes'."
      ;;
      ;; **Placement departure**: `subr.el` owns the macro, but its two
      ;; primitives - `default-file-modes' and `set-default-file-modes'
      ;; - are this library's and `fileio.scm`'s, and `subr.scm` is
      ;; below both (it cannot import them without a cycle). The C's
      ;; `unwind-protect` is the tree's `dynamic-wind`; the temporary
      ;; binding is the C's `let` of a gensym, and needs no gensym here
      ;; because the body is a `lambda` and cannot name it.
      (syntax-rules ()
        ((_ modes body ...)
         (let ((%umask (default-file-modes)))
           (dynamic-wind
            (lambda () (set-default-file-modes modes))
            (lambda () body ...)
            (lambda () (set-default-file-modes %umask)))))
        ((_ modes)
         (let ((%umask (default-file-modes)))
           (dynamic-wind
            (lambda () (set-default-file-modes modes))
            (lambda () #f)
            (lambda () (set-default-file-modes %umask)))))))

    (define (convert-standard-filename filename)
      "Convert a standard file's name to something suitable for the OS.
This means to guarantee valid names and perhaps to canonicalize
certain patterns.

FILENAME should be an absolute file name since the conversion rules
sometimes vary depending on the position in the file name.  E.g. c:/foo
is a valid DOS file name, but c:/bar/c:/foo is not.

This function's standard definition is trivial; it just returns
the argument.  However, on Windows and DOS, replace invalid
characters.  On DOS, make sure to obey the 8.3 limitations.
In the native Windows build, turn Cygwin names into native names.

See Info node `(elisp)Standard File Names' for more details."
      ;; `files.el:854'. The C's `cond` is
      ;;
      ;;   cygwin      - replace the characters Windows forbids with `!`
      ;;   windows-nt  - `w32-convert-standard-filename`
      ;;   ms-dos      - `dos-convert-standard-filename`
      ;;   t           - FILENAME, unchanged
      ;;
      ;; This tree's `system-type` is the constant `gnu/linux`
      ;; (`startup.scm`), where Emacs takes the `t` arm, and building
      ;; the interpreter for another platform is a build decision this
      ;; tree does not have. The three other arms are not carried; a
      ;; port that needs one has the C's body in `files.el` to take it
      ;; from.
      ;;--------------------------------------------------------------
      filename)

    (define (locate-user-emacs-file new-name . rest)
      "Return an absolute per-user Emacs-specific file name.
If NEW-NAME exists in `user-emacs-directory', return it.
Else if OLD-NAME is non-nil and ~/OLD-NAME exists, return ~/OLD-NAME.
Else return NEW-NAME in `user-emacs-directory', creating the
directory if it does not exist.

NEW-NAME can also be a list, in which case consider all names in that
list, from last to first, and use the first name that exists.  If none
of them exists, use the `car' of that list."
      ;; `files.el:1304'.
      ;;
      ;; The `home` Emacs builds is `(concat "~" (or init-file-user ""))`
      ;; - a `-u USER` can ask for another user's home. There is no
      ;; `-u` here (`init-file-user` is the boolean in `startup.scm`),
      ;; so the home is always the current user's, `"~"`.
      ;;
      ;; `dump-mode` is Emacs's build-time flag; there is no dump here,
      ;; so it is the constant `#f`. `noninteractive` is
      ;; `dispnew.scm`'s - a batch editor creates no directory, which
      ;; is the arm every suite takes.
      ;;--------------------------------------------------------------
      (let ((old-name (and (pair? rest) (car rest))))
        (convert-standard-filename
         (let* ((home "~")
                (at-home (and old-name (expand-file-name old-name home)))
                (bestname
                 (abbreviate-file-name
                  (if (listp new-name)
                      ;; Emacs's `(or (car (seq-filter ...)) (expand-file-name
                      ;; (car new-name) ...))'. `(car '())` is nil in Elisp;
                      ;; the empty list is true here, so `or` would take it -
                      ;; the `pair?` is the nil test.
                      (let ((found (seq-filter
                                    file-exists-p
                                    (mapcar
                                     (lambda (f)
                                       (expand-file-name f (*user-emacs-directory*)))
                                     (reverse new-name)))))
                        (if (pair? found)
                            (car found)
                            (expand-file-name (car new-name)
                                              (*user-emacs-directory*))))
                      (expand-file-name new-name (*user-emacs-directory*))))))
           (if (and at-home (not (file-readable-p bestname))
                    (file-readable-p at-home))
               at-home
               ;; "Make sure `user-emacs-directory' exists, unless we're
               ;; in batch mode or dumping Emacs."
               (unless (or noninteractive #f) ; dump-mode: no dump here
                 (let ((errtype #f))
                   (if (file-directory-p (*user-emacs-directory*))
                       (unless (file-accessible-directory-p
                                (*user-emacs-directory*))
                         (set! errtype "access"))
                       ;; "We don't want to create HOME if it doesn't
                       ;; exist."
                       (if (and (not (file-exists-p "~"))
                                (string-prefix-p
                                 (expand-file-name "~")
                                 (expand-file-name (*user-emacs-directory*))))
                           (set! errtype "create")
                           ;; "Create `user-emacs-directory'." The C's
                           ;; `condition-case nil ... (error)` is
                           ;; `ignore-errors`, which re-raises a quit
                           ;; as Emacs's handler leaves it to escape.
                           (unless (ignore-errors
                                     (with-file-modes #o700
                                       (make-directory
                                        (*user-emacs-directory*) #t)))
                             (set! errtype "create"))))
                   (when (and errtype
                              (user-emacs-directory-warning)
                              (not (get 'user-emacs-directory-warning
                                        'this-session)))
                     ;; "Warn only once per Emacs session."
                     (put 'user-emacs-directory-warning 'this-session #t)
                     (display-warning
                      'initialization
                      (string-append
                       "Unable to " errtype " `user-emacs-directory' ("
                       (*user-emacs-directory*) ").\n"
                       "Any data that would normally be written there may"
                       " be lost!\n"
                       "If you never want to see this message again,\n"
                       "customize the variable"
                       " `user-emacs-directory-warning'."))))
                 bestname))))))

    ;;----------------------------------------------------------------
    ;; Indirect buffers (`simple.el' in Emacs, placed here because the
    ;; commands display their result and `pop-to-buffer' /
    ;; `switch-to-buffer-other-window' are the window library's, which
    ;; this one is above - the `locate-file-internal' precedent).
    ;;------------------------------------------------------------------
    (define-command (clone-indirect-buffer newname display-flag . rest)
      "Create an indirect buffer that is a twin copy of the current buffer.
Give the indirect buffer name NEWNAME.  Interactively, read NEWNAME
from the minibuffer when invoked with a prefix arg.  If NEWNAME is nil
or if not called with a prefix arg, NEWNAME defaults to the current
buffer's name.  The name is modified by adding a `<N>' suffix to it
or by incrementing the N in an existing suffix.  Trying to clone a
buffer whose major mode symbol has a non-nil `no-clone-indirect'
property results in an error.

DISPLAY-FLAG non-nil means show the new buffer with `pop-to-buffer'.
This is always done when called interactively.

Optional third arg NORECORD non-nil means do not put this buffer at the
front of the list of recently selected ones.

Returns the newly created indirect buffer."
      (interactive
       (progn
         (if (get (major-mode) 'no-clone-indirect)
             (error "Cannot indirectly clone a buffer in %s mode" (mode-name)))
         (list (if (current-prefix-arg)
                   (read-buffer "Name of indirect buffer: " (current-buffer)))
               t)))
      (let ((norecord (if (pair? rest) (car rest) #f)))
        (let* ((newname* (if (or (not newname) (null? newname))
                             (buffer-name)
                             (if (bufferp newname)
                                 (buffer-name newname)
                                 newname))))
          (if (get (major-mode) 'no-clone-indirect)
              (error "Cannot indirectly clone a buffer in %s mode" (mode-name))
              (begin
                ;; `(if (string-match "<[0-9]+>\\'" newname) ...)'
                (when (string-match "<[0-9]+>\\'" newname*)
                  (set! newname* (substring newname* 0 (match-beginning 0))))
                (let* ((name (generate-new-buffer-name newname*))
                       (buffer (make-indirect-buffer (current-buffer) name #t)))
                  (when display-flag
                    (pop-to-buffer buffer #f norecord))
                  buffer))))))

    (define-command (clone-indirect-buffer-other-window newname display-flag . rest)
      "Like `clone-indirect-buffer' but display in another window.
If this command needs to split the current window, it by default obeys
the user options `split-height-threshold' and `split-width-threshold',
when it decides whether to split the window horizontally or vertically."
      (interactive
       (progn
         (if (get (major-mode) 'no-clone-indirect)
             (error "Cannot indirectly clone a buffer in %s mode" (mode-name)))
         (list (if (current-prefix-arg)
                   (read-buffer "Name of indirect buffer: " (current-buffer)))
               t)))
      (let ((buffer (clone-indirect-buffer newname #f
                                           (if (pair? rest) (car rest) #f))))
        (when display-flag
          (switch-to-buffer-other-window buffer
                                         (if (pair? rest) (car rest) #f)))
        buffer))

    (define (file-attribute-file-identifier attributes)
      ;; GNU Emacs's `file-attribute-file-identifier' (`files.el:9360`):
      ;; "The inode and device numbers in ATTRIBUTES returned by
      ;; `file-attributes'. The value is a list of the form (INODENUM
      ;; DEVICE), where DEVICE could be either a single number or a cons
      ;; cell of two numbers. This tuple of numbers uniquely identifies
      ;; the file."
      ;;--------------------------------------------------------------
      (nthcdr 10 attributes))

    ))
