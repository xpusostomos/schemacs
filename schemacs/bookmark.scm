(define-library (schemacs bookmark)
  ;; GNU Emacs's `lisp/bookmark.el' (Emacs 31.1), ported whole.
  ;;
  ;; **Representation notes** (the tree's conventions, applied here):
  ;; * options are `define-custom` parameters, read by calling; hooks
  ;;   are hook parameters with Emacs's unstarred names;
  ;; * `bookmark-alist` and the counters are plain variables (nothing
  ;;   `let`-binds them); `bookmark-search-size` *is* `let`-bound by
  ;;   the record builder, so it is the parameter `*bookmark-search-size*`;
  ;; * `bookmark-current-bookmark` and `bookmark-make-record-function`
  ;;   are `defvar-local` in Emacs: buffer-local accessor pairs here,
  ;;   the second with `bookmark-make-record-default` as its default;
  ;; * `bookmark-history` is the tree's `<history>` record, taken from
  ;;   the minibuffer's registry under that symbol;
  ;; * a handler is a procedure here, not an autoloaded symbol, so
  ;;   `bookmark-type-from-full-record` reads the `bookmark-handler-type`
  ;;   property only for a symbol handler (Emacs first loads the autoload);
  ;; * `(read (current-buffer))` is `%bookmark-read-datum`, over
  ;;   `read-from-string` and point arithmetic;
  ;; * `setcar`/`setcdr` are Guile's `set-car!`/`set-cdr!`, `numberp`
  ;;   is `number?` and `make-symbol` is `gensym` (Emacs's uninterned
  ;;   symbols are Guile's gemsyms);
  ;; * `with-suppressed-warnings` and `declare` are compile-time forms
  ;;   with no Scheme counterpart and are not carried;
  ;; * `utf-8-emacs`, `undecided` and `select-safe-coding-system` are
  ;;   not carried by the coding layer; the file's stamp uses the base
  ;;   coding system as it stands (`%bookmark-coding-base`), and a
  ;;   coding system the layer cannot encode is not guarded against.
  (export *bookmark-use-annotations* *bookmark-save-flag*
          *bookmark-default-file* *bookmark-watch-bookmark-file*
          *bookmark-version-control* *bookmark-completion-ignore-case*
          *bookmark-sort-flag* *bookmark-menu-confirm-deletion*
          *bookmark-automatically-show-annotations*
          bookmark-bmenu-buffer bookmark-bmenu-marks-width
          *bookmark-bmenu-file-column* *bookmark-bmenu-type-column-width*
          *bookmark-bmenu-toggle-filenames* bookmark-menu-bookmark
          *bookmark-menu-length* *bookmark-search-delay*
          *bookmark-fringe-mark*
          bookmark-face bookmark-map bookmark-minibuffer-read-name-map
          bookmark-edit-annotation-mode-map bookmark-bmenu-mode-map
          bookmark-alist bookmark-bookmarks-timestamp
          bookmark-file-coding-system bookmark-current-bookmark
          set!bookmark-current-bookmark bookmark-alist-modification-count
          *bookmark-search-size* bookmark-current-buffer bookmark-yank-point
          bookmark-quit-flag bookmark-history
          with-buffer-modified-unmodified
          bookmark-name-from-full-record bookmark-type-from-full-record
          bookmark-all-names bookmark-get-bookmark bookmark-get-bookmark-record
          bookmark-set-name bookmark-prop-get bookmark-prop-set
          bookmark-get-annotation bookmark-set-annotation bookmark-get-filename
          bookmark-set-filename bookmark-get-position bookmark-set-position
          bookmark-get-front-context-string bookmark-set-front-context-string
          bookmark-get-rear-context-string bookmark-set-rear-context-string
          bookmark-get-handler bookmark-get-last-modified
          bookmark-update-last-modified bookmark--set-fringe-mark
          bookmark--remove-fringe-mark bookmark-maybe-sort-alist
          bookmark-completing-read bookmark-maybe-historicize-string
          bookmark-make-record-function set!bookmark-make-record-function
          bookmark-inhibit-context-functions bookmark-make-record
          bookmark-store bookmark-make-record-default
          bookmark-file-format-version bookmark-end-of-version-stamp-marker
          bookmark-alist-from-buffer bookmark-upgrade-version-0-alist
          bookmark-upgrade-file-format-from-0 bookmark-grok-file-format-version
          bookmark-maybe-upgrade-file-format
          bookmark-insert-file-format-version-stamp
          bookmark-set-internal bookmark-set bookmark-set-no-overwrite
          bookmark-kill-line bookmark-annotation-name
          set!bookmark-annotation-name
          bookmark--annotation-from-bookmark-list
          set!bookmark--annotation-from-bookmark-list
          bookmark-default-annotation-text bookmark-edit-annotation-text-func
          bookmark-insert-annotation bookmark-edit-annotation-cancel
          bookmark-edit-annotation-confirm bookmark-edit-annotation
          bookmark-buffer-name bookmark-yank-word bookmark-buffer-file-name
          bookmark-maybe-load-default-file bookmark-after-jump-hook
          bookmark--jump-via bookmark-jump bookmark-jump-other-window
          bookmark-jump-other-frame bookmark-handle-bookmark
          bookmark-default-handler bookmark-relocate bookmark-insert-location
          bookmark-location bookmark-rename bookmark-insert bookmark-delete
          bookmark-delete-all bookmark-time-to-save-p bookmark-write
          bookmark-save bookmark-write-file bookmark-import-new-list
          bookmark-maybe-rename bookmark-after-load-file-hook bookmark-load
          bookmark-bmenu-surreptitiously-rebuild-list bookmark-bmenu--revert
          bookmark-bmenu-get-buffer bookmark-bmenu-list
          bookmark-bmenu--name-predicate bookmark-bmenu--type-predicate
          bookmark-bmenu--file-predicate bookmark-bmenu-toggle-filenames
          bookmark-bmenu-show-filenames bookmark-bmenu-hide-filenames
          bookmark-bmenu-ensure-position bookmark-bmenu-bookmark
          bookmark-show-annotation bookmark-show-all-annotations
          bookmark-bmenu-mark bookmark-bmenu-mark-all bookmark-bmenu-select
          bookmark-bmenu-any-marks bookmark-bmenu-save bookmark-bmenu-load
          bookmark-bmenu-1-window bookmark-bmenu-2-window
          bookmark-bmenu-this-window bookmark-bmenu-other-window
          bookmark-bmenu-other-frame bookmark-bmenu-switch-other-window
          bookmark-bmenu-other-window-with-mouse
          bookmark-bmenu-show-annotation bookmark-bmenu-show-all-annotations
          bookmark-bmenu-edit-annotation bookmark-bmenu-unmark
          bookmark-bmenu-backup-unmark bookmark-bmenu-unmark-all
          bookmark-bmenu-delete bookmark-bmenu-delete-backwards
          bookmark-bmenu-delete-all bookmark-bmenu-execute-deletions
          bookmark-bmenu-rename bookmark-bmenu-locate bookmark-bmenu-relocate
          bookmark-bmenu-filter-alist-by-regexp bookmark-bmenu-search
          bookmark-bmenu-goto-bookmark bookmark-menu-popup-paned-menu
          menu-bar-bookmark-map bookmark-load-hook bookmark-exit-hook
          bookmark-exit-hook-internal bookmark-unload-function)

  (import
    (scheme base)
    (only (guile) make-parameter gensym caddr)
    (only (scheme write) write display)
    (only (schemacs custom) defgroup define-custom)
    (only (schemacs faces) defface)
    (only (schemacs fringe) define-fringe-bitmap fringe-custom-set-bitmap
          fringe-bitmap-p)
    (only (schemacs core byte-run) define-obsolete-variable-alias
          define-obsolete-function-alias)
    (only (schemacs core pp) pp pp-28 pp-default-function)
    (only (schemacs core tabulated-list) tabulated-list-mode
          tabulated-list-init-header tabulated-list-print
          tabulated-list-put-tag tabulated-list-get-id
          tabulated-list-entries set!tabulated-list-entries
          tabulated-list-format set!tabulated-list-format
          tabulated-list-sort-key set!tabulated-list-sort-key
          tabulated-list-mode-map tabulated-list-padding
          set!tabulated-list-padding
          tabulated-list-revert-hook set!tabulated-list-revert-hook)
    (only (schemacs core text-property-search) text-property-search-forward
          text-property-search-backward)
    (only (schemacs core syntax-macros) push dolist while-e prog1)
    (only (schemacs core derived) define-derived-mode derived-mode-p)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs core seq) seq-filter seq-some seq-find)
    (only (schemacs core easymenu) easy-menu-define)
    (only (schemacs core timer) run-with-idle-timer cancel-timer)
    (only (schemacs command) define-command define-alias call-interactively
          current-prefix-arg
          called-interactively? uarg->integer prefix-numeric-value)
    (only (schemacs subr) add-to-history delete-dups delq
          run-hook-with-args-until-success with-temp-buffer ignore-errors
          run-hooks user-error add-hook
          assq-delete-all
          ensure-list posn-window posn-point event-end make-progress-reporter
          progress-reporter-done)
    (only (schemacs fns) *use-dialog-box* use-file-dialog concat copy-alist copy-sequence %length %substring
          nth string-equal string-lessp nconc mapcar sort elt nreverse
          string-collate-lessp)
    (only (schemacs data) stringp natnump)
    (only (schemacs search) string-match string-match-p save-match-data
          re-search-forward looking-at search-forward search-backward
          match-beginning match-end)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs editfns) point point-min point-max goto-char
          buffer-substring-no-properties buffer-string insert format message
          format-message user-full-name user-login-name system-name
          pos-eol following-char forward-line
          save-excursion save-restriction widen line-beginning-position
          line-end-position delete-region region-beginning region-end
          pos-bol propertize eobp bolp forward-line)
    (only (schemacs cmds) delete-char forward-char)
    (only (schemacs syntax) forward-word)
    (only (schemacs help) substitute-command-keys)
    (only (schemacs textmodes text-mode) text-mode text-mode-map)
    (only (schemacs cmds) beginning-of-line end-of-line)
    (only (schemacs indentc) current-column)
    (only (schemacs buffer) other-buffer bury-buffer erase-buffer
          set!buffer-read-only
          current-buffer buffer-name buffer-file-name
          generate-new-buffer-name get-buffer get-buffer-create buffer-live-p
          buffer-list buffer-modified-p set-buffer-modified-p
          buffer-local-value set-buffer-local-value! with-current-buffer
          set-buffer make-overlay overlay-put overlay-get overlays-in
          delete-overlay *inhibit-read-only* buffer-read-only?
          save-current-buffer)
    (only (schemacs fileio) directory-file-name file-readable-p
          expand-file-name file-name-nondirectory
          file-name-directory file-directory-p file-name-as-directory
          visited-file-modtime
          set-visited-file-modtime)
    (only (schemacs files) locate-user-emacs-file find-file-noselect
          file-exists-p file-truename insert-file-contents
          write-region kill-buffer buffer-file-coding-system *kill-emacs-hook*
          save-buffer write-file revert-buffer read-file-name y-or-n-p
          abbreviate-file-name find-file)
    (only (schemacs diredc) file-attribute-modification-time file-attributes)
    (only (schemacs minibuffer) minibuffer-with-setup-hook minibuffer-contents
          completing-read format-prompt
          read-from-minibuffer read-string minibuffer-local-map
          completion-table-with-metadata assoc-string
          history-variable history-entries set!history-entries
          yes-or-no-p)
    (only (schemacs keymap) defvar-keymap define-keymap define-key
          make-sparse-keymap set-keymap-parent)
    (only (schemacs character) kbd)
    (only (schemacs keyboard) *last-nonmenu-event* *last-read-event*
          *menu-bar-final-items* set!*menu-bar-final-items*)
    (only (schemacs window) pop-up-frames pop-up-windows
          other-window save-selected-window delete-other-windows split-window
          switch-to-buffer switch-to-buffer-other-window
          switch-to-buffer-other-frame display-buffer quit-window
          delete-window one-window-p save-window-excursion pop-to-buffer
          pop-to-buffer-same-window get-buffer-window)
    (only (schemacs frame) *current-frame* window-list recenter
          set-window-point frame-height
          display-mouse-p selected-window window-buffer)
    (only (schemacs dispnew) noninteractive daemonp ding)
    (only (schemacs coding) coding-system-base
          *coding-system-for-write*)
    (only (schemacs timefns) time-less-p time-equal-p current-time
          current-time-string format-time-string float-time)
    (only (schemacs symbol-props) put get)
    (only (schemacs lread) read-from-string)
    (only (schemacs eval) funcall)
    (only (schemacs textprop) set-text-properties)
    (only (schemacs menu-bar) popup-menu)
    (only (schemacs menu) x-popup-menu)
    (only (schemacs simple) use-region-p push-mark)
    (rename (schemacs external cond-let cond-let)
            (cond-let--when-let* when-let*)
            (cond-let--when-let when-let)
            (cond-let--if-let if-let)))

  (begin
    ;;----------------------------------------------------------------
    ;; User Variables - `bookmark.el:48-225'
    ;;----------------------------------------------------------------

    (defgroup bookmark ()
      "Setting, annotation and jumping to bookmarks."
      :group 'matching)

    (define-custom *bookmark-use-annotations* #f
      "If non-nil, setting a bookmark queries for an annotation in a buffer."
      :type 'boolean)

    (define-custom *bookmark-save-flag* #t
      "Controls when Emacs saves bookmarks to a file."
      :type '(choice (const nil) integer (other t)))

    (define-custom *bookmark-default-file*
      (locate-user-emacs-file '("bookmarks.eld" "bookmarks") ".emacs.bmk")
      "File in which to save bookmarks by default."
      :type 'file)

    (define-obsolete-variable-alias bookmark-old-default-file
      *bookmark-default-file* "27.1")
    (define-obsolete-variable-alias bookmark-file
      *bookmark-default-file* "27.1")


    (define-custom *bookmark-watch-bookmark-file* #t
      "If non-nil reload the default bookmark file if it was changed."
      :type '(choice (const :tag "Suggest to reload bookmark file if changed" t)
                     (const :tag "Silently reload bookmark file if changed" silent)
                     (const :tag "Ignore changes of bookmark file" nil)))

    (define-custom *bookmark-version-control* 'nospecial
      "Whether or not to make numbered backups of the bookmark file."
      :type '(choice (const :tag "If existing" nil)
                     (const :tag "Never" never)
                     (const :tag "Use value of option `version-control'" nospecial)
                     (other :tag "Always" t)))

    (define-custom *bookmark-completion-ignore-case* #t
      "Non-nil means bookmark functions ignore case in completion."
      :type 'boolean)

    (define-custom *bookmark-sort-flag* #t
      "This controls the bookmark display sorting."
      :type '(choice (const :tag "By name" t)
                     (const :tag "By modified time" last-modified)
                     (const :tag "By creation time" nil)))

    (define-custom *bookmark-menu-confirm-deletion* #f
      "Non-nil means confirm before deleting bookmarks in a bookmark menu buffer."
      :type 'boolean)

    (define-custom *bookmark-automatically-show-annotations* #t
      "Non-nil means show annotations when jumping to a bookmark."
      :type 'boolean)

    (define bookmark-bmenu-buffer "*Bookmark List*")

    (define bookmark-bmenu-use-header-line #t)
    (define bookmark-bmenu-inline-header-height 2)
    (define bookmark-bmenu-marks-width 2)

    (define-custom *bookmark-bmenu-file-column* 30
      "Column at which to display filenames in a buffer listing bookmarks."
      :type 'natnum)

    (define-custom *bookmark-bmenu-type-column-width* 8
      "Column width for bookmark type in a buffer listing bookmarks."
      :type 'natnum)

    (define-custom *bookmark-bmenu-toggle-filenames* #t
      "Non-nil means show filenames when listing bookmarks."
      :type 'boolean)

    (defface 'bookmark-menu-bookmark
      '((#t (:weight bold)))
      "Face used to highlight bookmark names in bookmark menu buffers.")

    (define-custom *bookmark-menu-length* 70
      "Maximum length of a bookmark name displayed on a popup menu."
      :type 'natnum)

    (define-custom *bookmark-search-delay* 0.2
      "Time before `bookmark-bmenu-search' updates the display."
      :type 'number)

    (define-fringe-bitmap 'bookmark-mark
      (vector #b01111110 #b01111110 #b01111110 #b01111110
              #b01111110 #b01111110 #b01100110 #b01000010))

    (define-custom *bookmark-fringe-mark* 'bookmark-mark
      "The fringe bitmap to mark bookmarked lines with."
      :type '(choice (const nil) fringe-bitmap)
      :set fringe-custom-set-bitmap)

    (define-obsolete-variable-alias bookmark-set-fringe-mark
      *bookmark-fringe-mark* "29.1")


    (defface 'bookmark-face
      '((((class grayscale) (background light)) :foreground "DimGray")
        (((class grayscale) (background dark)) :foreground "LightGray")
        (((class color) (background light))
         :foreground "DarkOrange1" :distant-foreground "DarkOrange3")
        (((class color) (background dark))
         :foreground "DarkOrange1" :distant-foreground "Orange1"))
      "Face used to highlight current line.")

    ;;----------------------------------------------------------------
    ;; Keymap stuff - `bookmark.el:230-264'
    ;;
    ;; Emacs binds these in `ctl-x-r-map' through `;;;###autoload`
    ;; cookies; `ctl-x-r-map` is a tree keymap, and this library sits
    ;; above it, so the four bindings are made at the end of the file
    ;; (see `%bookmark-define-keys`).
    ;;----------------------------------------------------------------

    (defvar-keymap bookmark-map
      :doc "Keymap containing bindings to bookmark functions."
      "x" 'bookmark-set
      "m" 'bookmark-set
      "M" 'bookmark-set-no-overwrite
      "j" 'bookmark-jump
      "g" 'bookmark-jump
      "o" 'bookmark-jump-other-window
      "5" 'bookmark-jump-other-frame
      "i" 'bookmark-insert
      "e" 'edit-bookmarks
      "f" 'bookmark-insert-location
      "r" 'bookmark-rename
      "d" 'bookmark-delete
      "D" 'bookmark-delete-all
      "l" 'bookmark-load
      "w" 'bookmark-write
      "s" 'bookmark-save)

    ;;----------------------------------------------------------------
    ;; Core variables and data structures - `bookmark.el:267-354'
    ;;----------------------------------------------------------------

    (define bookmark-alist '())
    ;; Emacs's `bookmark-bookmarks-timestamp' is nil until a file is
    ;; loaded; nil here is #f, so `(car bookmark-bookmarks-timestamp)'
    ;; needs the pair test Emacs's `(car nil)' gets for free.
    (define bookmark-bookmarks-timestamp #f)
    (define (%bookmark-timestamp-file)
      (if (pair? bookmark-bookmarks-timestamp)
          (car bookmark-bookmarks-timestamp)
          #f))
    (define bookmark-file-coding-system #f)

    (define (bookmark-current-bookmark)
      (buffer-local-value (current-buffer) 'bookmark-current-bookmark #f))

    (define (set!bookmark-current-bookmark value)
      (set-buffer-local-value! (current-buffer) 'bookmark-current-bookmark value))

    (define bookmark-alist-modification-count 0)

    (define *bookmark-search-size* (make-parameter 16))

    (define bookmark-current-buffer #f)
    (define bookmark-yank-point 0)
    (define bookmark-quit-flag #f)

    ;;----------------------------------------------------------------
    ;; Helper functions and macros - `bookmark.el:356-500'
    ;;----------------------------------------------------------------

    (define-syntax with-buffer-modified-unmodified
      ;; GNU Emacs's `with-buffer-modified-unmodified': run BODY while
      ;; preserving the buffer's `buffer-modified-p' state. The C's
      ;; `unwind-protect' is `dynamic-wind' here (a library cannot use
      ;; `unwind-protect`).
      (syntax-rules ()
        ((_ body ...)
         (let ((was-modified (buffer-modified-p)))
           (dynamic-wind
             (lambda () #f)
             (lambda () body ...)
             (lambda () (set-buffer-modified-p was-modified)))))))

    (define (bookmark-name-from-full-record bookmark-record)
      "Return the name of BOOKMARK-RECORD."
      (car bookmark-record))

    (define (bookmark-type-from-full-record bookmark-record)
      "Return the type of BOOKMARK-RECORD."
      (let ((handler (bookmark-get-handler bookmark-record)))
        ;; Emacs loads an autoloaded symbol's function first; a handler
        ;; here is usually the procedure itself.
        (if (symbol? handler)
            (get handler 'bookmark-handler-type)
            "")))

    (define (bookmark-all-names)
      "Return a list of all current bookmark names."
      (bookmark-maybe-load-default-file)
      (mapcar bookmark-name-from-full-record bookmark-alist))

    (define (bookmark-get-bookmark bookmark-name-or-record . noerror-arg)
      "Return the bookmark record corresponding to BOOKMARK-NAME-OR-RECORD."
      (let ((noerror (and (pair? noerror-arg) (car noerror-arg))))
        (cond
         ((pair? bookmark-name-or-record) bookmark-name-or-record)
         ((string? bookmark-name-or-record)
          (let ((cell (assoc-string bookmark-name-or-record bookmark-alist
                                    (*bookmark-completion-ignore-case*))))
            (if cell
                cell
                (if noerror
                    #f
                    (error "Invalid bookmark ~a" bookmark-name-or-record)))))
         (else #f))))

    (define (bookmark-get-bookmark-record bookmark-name-or-record)
      "Return the record portion of BOOKMARK-NAME-OR-RECORD in `bookmark-alist'."
      ;; `(cdr nil)' is nil in Emacs; the getter answers #f for a
      ;; missing bookmark with NOERROR, so the nil case is written out.
      (let ((found (bookmark-get-bookmark bookmark-name-or-record)))
        (let ((alist (if (pair? found) (cdr found) '())))
          ;; The bookmark objects can either look like (NAME ALIST) or
          ;; (NAME . ALIST), so we have to distinguish the two here.
          (if (and (pair? alist) (null? (cdr alist)) (pair? (caar alist)))
              (car alist)
              alist))))

    (define (bookmark-set-name bookmark-name-or-record newname)
      "Set BOOKMARK-NAME-OR-RECORD's name to NEWNAME."
      (set-car! (bookmark-get-bookmark bookmark-name-or-record) newname))

    (define (bookmark-prop-get bookmark-name-or-record prop)
      "Return the property PROP of BOOKMARK-NAME-OR-RECORD, or nil if none."
      (let ((cell (assq prop (bookmark-get-bookmark-record bookmark-name-or-record))))
        (and cell (cdr cell))))

    (define (bookmark-prop-set bookmark-name-or-record prop val)
      "Set the property PROP of BOOKMARK-NAME-OR-RECORD to VAL."
      (let ((cell (assq prop (bookmark-get-bookmark-record
                              bookmark-name-or-record))))
        (if cell
            (set-cdr! cell val)
            (nconc (bookmark-get-bookmark-record bookmark-name-or-record)
                   (list (cons prop val))))))

    (define (bookmark-get-annotation bookmark-name-or-record)
      "Return the annotation of BOOKMARK-NAME-OR-RECORD, or nil if none."
      (bookmark-prop-get bookmark-name-or-record 'annotation))

    (define (bookmark-set-annotation bookmark-name-or-record ann)
      "Set the annotation of BOOKMARK-NAME-OR-RECORD to ANN."
      (bookmark-prop-set bookmark-name-or-record 'annotation ann))

    (define (bookmark-get-filename bookmark-name-or-record)
      "Return the full filename of BOOKMARK-NAME-OR-RECORD, or nil if none."
      (bookmark-prop-get bookmark-name-or-record 'filename))

    (define (bookmark-set-filename bookmark-name-or-record filename)
      "Set the full filename of BOOKMARK-NAME-OR-RECORD to FILENAME."
      (bookmark-prop-set bookmark-name-or-record 'filename filename))

    (define (bookmark-get-position bookmark-name-or-record)
      "Return the position (i.e.: point) of BOOKMARK-NAME-OR-RECORD."
      (bookmark-prop-get bookmark-name-or-record 'position))

    (define (bookmark-set-position bookmark-name-or-record position)
      "Set the position (i.e.: point) of BOOKMARK-NAME-OR-RECORD to POSITION."
      (bookmark-prop-set bookmark-name-or-record 'position position))

    (define (bookmark-get-front-context-string bookmark-name-or-record)
      "Return the front-context-string of BOOKMARK-NAME-OR-RECORD."
      (bookmark-prop-get bookmark-name-or-record 'front-context-string))

    (define (bookmark-set-front-context-string bookmark-name-or-record string)
      "Set the front-context-string of BOOKMARK-NAME-OR-RECORD to STRING."
      (bookmark-prop-set bookmark-name-or-record 'front-context-string string))

    (define (bookmark-get-rear-context-string bookmark-name-or-record)
      "Return the rear-context-string of BOOKMARK-NAME-OR-RECORD."
      (bookmark-prop-get bookmark-name-or-record 'rear-context-string))

    (define (bookmark-set-rear-context-string bookmark-name-or-record string)
      "Set the rear-context-string of BOOKMARK-NAME-OR-RECORD to STRING."
      (bookmark-prop-set bookmark-name-or-record 'rear-context-string string))

    (define (bookmark-get-handler bookmark-name-or-record)
      "Return the handler function for BOOKMARK-NAME-OR-RECORD, or nil if none."
      (bookmark-prop-get bookmark-name-or-record 'handler))

    (define (bookmark-get-last-modified bookmark-name-or-record)
      "Return the last-modified for BOOKMARK-NAME-OR-RECORD, or nil if none."
      (bookmark-prop-get bookmark-name-or-record 'last-modified))

    (define (bookmark-update-last-modified bookmark-name-or-record)
      "Update the last-modified date of BOOKMARK-NAME-OR-RECORD to now."
      (bookmark-prop-set bookmark-name-or-record 'last-modified (current-time)))

    (define bookmark-history (history-variable 'bookmark-history))

    (define (bookmark--set-fringe-mark)
      "Apply a colorized overlay to the bookmarked location."
      (let ((bm (make-overlay (pos-bol) (+ 1 (pos-bol)))))
        (overlay-put bm 'category 'bookmark)
        (overlay-put bm 'evaporate #t)
        (overlay-put bm 'before-string
                     (propertize
                      "x" 'display
                      (list 'left-fringe *bookmark-fringe-mark* 'bookmark-face)))))

    (define (bookmark--remove-fringe-mark bm)
      "Remove a bookmark's colorized overlay."
      (let ((filename (bookmark-prop-get bm 'filename))
            (pos (bookmark-prop-get bm 'position))
            (overlays '())
            (found #f)
            (temp #f))
        (when (and pos filename)
          (dolist (buf (buffer-list))
            (with-current-buffer buf
              (let ((bkmk-fname (ignore-errors (bookmark-buffer-file-name))))
                (when bkmk-fname
                  ;; Normalize both filenames before comparing.
                  (let ((this-fname-normalized (expand-file-name filename))
                        (bkmk-fname-normalized (expand-file-name bkmk-fname)))
                    (when (equal? this-fname-normalized bkmk-fname-normalized)
                      (set! overlays
                            (save-excursion
                              ;; Narrowing can exclude POS; widen first
                              ;; (bug #70019).
                              (save-restriction
                                (widen)
                                (goto-char pos)
                                (overlays-in (pos-bol) (+ 1 (pos-bol))))))
                      (while-e (and (not found) (pair? overlays))
                        (set! temp (car overlays))
                        (set! overlays (cdr overlays))
                        (when (eq? 'bookmark (overlay-get temp 'category))
                          (delete-overlay temp)
                          (set! found temp))))))))))))

    (define (bookmark-maybe-sort-alist)
      "Return `bookmark-alist' for display, sorted as the option says."
      (let ((copy (copy-alist bookmark-alist)))
        (cond ((eq? (*bookmark-sort-flag*) #t)
               (sort copy (lambda (x y) (string-lessp (car x) (car y)))))
              ((eq? (*bookmark-sort-flag*) 'last-modified)
               (sort copy (lambda (x y)
                            (let ((tx (bookmark-get-last-modified x))
                                  (ty (bookmark-get-last-modified y)))
                              (cond ((not tx) #f)
                                    ((not ty) #t)
                                    (else (time-less-p ty tx)))))))
              (else copy))))

    (define (bookmark-completing-read prompt . default-arg)
      "Prompting with PROMPT, read a bookmark name in completion."
      (let ((default (and (pair? default-arg) (car default-arg))))
        (bookmark-maybe-load-default-file) ; paranoia
        (if (pair? (*last-nonmenu-event*))
            (bookmark-menu-popup-paned-menu
             #t prompt
             (mapcar bookmark-name-from-full-record
                     (bookmark-maybe-sort-alist)))
            (let* ((default (unless (equal? "" default) default)))
              (completing-read (format-prompt prompt default)
                               (completion-table-with-metadata
                                bookmark-alist '((category . bookmark)))
                               #f 0 #f 'bookmark-history default)))))

    (define-syntax bookmark-maybe-historicize-string
      ;; GNU Emacs's `bookmark-maybe-historicize-string': put STRING
      ;; into the bookmark prompt history, if caller non-interactive.
      (syntax-rules ()
        ((_ string)
         (or (called-interactively? 'interactive)
             (set!history-entries
              bookmark-history
              (add-to-history (history-entries bookmark-history) string))))))

    (define (bookmark-make-record-function)
      (buffer-local-value (current-buffer) 'bookmark-make-record-function
                          bookmark-make-record-default))

    (define (set!bookmark-make-record-function value)
      (set-buffer-local-value! (current-buffer) 'bookmark-make-record-function
                               value))

    (define bookmark-inhibit-context-functions (make-parameter '()))

    (define (bookmark-make-record)
      "Return a new bookmark record (NAME . ALIST) for the current location."
      (parameterize ((*bookmark-search-size*
                      ;; Encrypted files must not leak context.
                      (if (and (buffer-file-name)
                               (run-hook-with-args-until-success
                                (bookmark-inhibit-context-functions)
                                (buffer-file-name)))
                          0
                          (*bookmark-search-size*))))
        (let* ((record (funcall (bookmark-make-record-function))))
          ;; Set up default name if the function does not provide one.
          (unless (string? (car record))
            (if (car record) (set! record (cons #f record)))
            (set-car! record (or (bookmark-current-bookmark)
                                 (bookmark-buffer-name))))
          ;; Set up defaults.
          (bookmark-prop-set
           record 'defaults
           (delq #f (delete-dups (append (or (bookmark-prop-get record 'defaults) '())
                                         (list (bookmark-current-bookmark)
                                               (car record)
                                               (bookmark-buffer-name))))))
          record)))

    (define (bookmark-store name alist no-overwrite)
      "Store the bookmark NAME with data ALIST."
      (bookmark-maybe-load-default-file)
      (let ((stripped-name (copy-sequence name)))
        (set-text-properties 0 (%length stripped-name) '() stripped-name)
        (if (and (not no-overwrite)
                 (bookmark-get-bookmark stripped-name 'noerror))
            ;; Existing bookmark: overwrite it.
            (let ((bm (bookmark-get-bookmark stripped-name)))
              (when (*bookmark-fringe-mark*)
                (bookmark--remove-fringe-mark bm))
              (set-cdr! bm alist))
            ;; Otherwise put it at the front (reverse order of creation).
            (set! bookmark-alist (cons (cons stripped-name alist) bookmark-alist)))
        (set!bookmark-current-bookmark stripped-name)
        (set! bookmark-alist-modification-count
              (+ 1 bookmark-alist-modification-count))
        (if (bookmark-time-to-save-p)
            (bookmark-save))
        (set!bookmark-current-bookmark stripped-name)
        (bookmark-bmenu-surreptitiously-rebuild-list)))

    (define (bookmark-make-record-default . args)
      "Return the record describing the location of a new bookmark."
      (let ((no-file (and (pair? args) (car args)))
            (no-context (and (pair? args) (pair? (cdr args)) (cadr args)))
            (posn (and (pair? args) (pair? (cdr args)) (pair? (cddr args))
                       (caddr args))))
        (append
         (if no-file '()
             (list (cons 'filename (bookmark-buffer-file-name))))
         (if no-context '()
             (list (cons 'front-context-string
                         (if (>= (- (point-max) (point)) (*bookmark-search-size*))
                             (buffer-substring-no-properties
                              (point) (+ (point) (*bookmark-search-size*)))
                             #f))))
         (if no-context '()
             (list (cons 'rear-context-string
                         (if (>= (- (point) (point-min)) (*bookmark-search-size*))
                             (buffer-substring-no-properties
                              (point) (- (point) (*bookmark-search-size*)))
                             #f))))
         (list (cons 'position (or posn (point)))
               (cons 'last-modified (current-time))))))
    
    ;;----------------------------------------------------------------
    ;; File format stuff - `bookmark.el:729-913'
    ;;----------------------------------------------------------------

    (define bookmark-file-format-version 1)

    (define bookmark-end-of-version-stamp-marker
      "-*- End Of Bookmark File Format Version Stamp -*-\n")

    (define (%bookmark-read-datum)
      ;; Emacs's `(read (current-buffer))': read one datum and leave
      ;; point after it.
      (let* ((start (point))
             (result (read-from-string
                      (buffer-substring-no-properties start (point-max)))))
        (goto-char (+ start (cdr result)))
        (car result)))

    (define (bookmark-alist-from-buffer)
      "Return a `bookmark-alist' from the current buffer."
      (save-excursion
        (goto-char (point-min))
        (if (search-forward bookmark-end-of-version-stamp-marker #f #t)
            (%bookmark-read-datum)
            (if (buffer-file-name)
                (error "File not in bookmark format: ~a" (buffer-file-name))
                (error "Buffer not in bookmark format: ~a" (buffer-name))))))

    (define (bookmark-upgrade-version-0-alist old-list)
      "Upgrade a version 0 alist OLD-LIST to the current version."
      (mapcar
       (lambda (bookmark)
         (let* ((name (car bookmark))
                (record (car (cdr bookmark)))
                (filename (nth 0 record))
                (front-str (nth 1 record))
                (rear-str (nth 2 record))
                (position (nth 3 record))
                (ann (nth 4 record)))
           (list
            name
            (list (cons 'filename filename)
                  (cons 'front-context-string (or front-str ""))
                  (cons 'rear-context-string (or rear-str ""))
                  (cons 'position position)
                  (cons 'annotation ann)))))
       old-list))

    (define (bookmark-upgrade-file-format-from-0)
      "Upgrade a bookmark file of format 0 to format 1."
      (let* ((reporter (make-progress-reporter
                        (format "Upgrading bookmark format from 0 to %d..."
                                bookmark-file-format-version)))
             (old-list (bookmark-alist-from-buffer))
             (new-list (bookmark-upgrade-version-0-alist old-list)))
        (delete-region (point-min) (point-max))
        (bookmark-insert-file-format-version-stamp bookmark-file-coding-system)
        (pp new-list (current-buffer))
        (save-buffer)
        (goto-char (point-min))
        (progress-reporter-done reporter)))

    (define (bookmark-grok-file-format-version)
      "Return an integer which is the file-format version of this bookmark file."
      (if (looking-at "^;;;;")
          (save-excursion
            (save-match-data
              (re-search-forward "[0-9]")
              (forward-char -1)
              (%bookmark-read-datum)))
          ;; Else this is format version 0, the original one.
          0))

    (define (bookmark-maybe-upgrade-file-format)
      "Check the file-format version of this bookmark file."
      (let ((version (bookmark-grok-file-format-version)))
        (cond
         ((= version bookmark-file-format-version)
          #f) ; home free -- version is current
         ((= version 0)
          (bookmark-upgrade-file-format-from-0))
         (else
          (error "Bookmark file format version strangeness")))))

    (define (%bookmark-coding-base coding)
      ;; `coding-system-base` of the coding system in hand; Emacs also
      ;; has `undecided` and `prefer-utf-8`, which this tree does not.
      (if (or (not coding) (eq? coding 'undecided))
          'undecided
          (coding-system-base coding)))

    (define (bookmark-insert-file-format-version-stamp coding)
      "Insert text indicating current version of bookmark file format."
      (let ((base (%bookmark-coding-base coding)))
        ;; Emacs substitutes `utf-8-emacs', which iconv has no
        ;; equivalent of; the tree's nearest is `utf-8-unix'.
        (let ((coding (if (memq base '(undecided prefer-utf-8))
                          'utf-8-unix
                          base)))
          (insert
           (format
            ";;;; Emacs Bookmark Format Version %d;;;; -*- coding: %S; mode: lisp-data -*-\n"
            bookmark-file-format-version
            (coding-system-base coding)))
          (insert ";;; This format is meant to be slightly human-readable;\n"
                  ";;; nevertheless, you probably don't want to edit it.\n"
                  ";;; "
                  bookmark-end-of-version-stamp-marker))))

    ;;----------------------------------------------------------------
    ;; Core code - `bookmark.el:916-1236'
    ;;----------------------------------------------------------------

    (define-obsolete-function-alias bookmark-maybe-message message "27.1")

    (defvar-keymap bookmark-minibuffer-read-name-map
      :parent minibuffer-local-map
      "C-w" 'bookmark-yank-word)

    (define (bookmark-set-internal prompt name overwrite-or-push)
      "Set a bookmark using specified NAME or prompting with PROMPT."
      (dynamic-wind
        (lambda () #f)
        (lambda ()
          (let* ((record (bookmark-make-record))
                 ;; `defaults' is a transient element of the extensible
                 ;; format; record functions use it for M-n defaults.
                 (defaults (bookmark-prop-get record 'defaults))
                 (default (if (pair? defaults) (car defaults) defaults)))
            (if defaults
                ;; Don't store default values in the record.
                (set! record (assq-delete-all 'defaults record))
                ;; When no defaults in the record, use its first element.
                (begin
                  (set! defaults (car record))
                  (set! default defaults)))
            (bookmark-maybe-load-default-file)
            ;; Don't set `bookmark-yank-point' and
            ;; `bookmark-current-buffer' if they have been already set
            ;; in another buffer. (e.g gnus-art).
            (unless (and bookmark-yank-point bookmark-current-buffer)
              (set! bookmark-yank-point (point))
              (set! bookmark-current-buffer (current-buffer)))
            (let ((str (or name
                           (read-from-minibuffer
                            (format-prompt prompt default)
                            #f
                            bookmark-minibuffer-read-name-map
                            #f #f #f defaults))))
              (and (string-equal str "") (set! str default))
              (cond
               ((not overwrite-or-push)
                (if (bookmark-get-bookmark str #t)
                    (error "A bookmark named \"~a\" already exists" str)
                    (bookmark-store str (cdr record) #f)))
               ((eq? overwrite-or-push 'overwrite)
                (bookmark-store str (cdr record) #f))
               ((eq? overwrite-or-push 'push)
                (bookmark-store str (cdr record) #t))
               (else
                (error "Unrecognized value for `overwrite-or-push': ~S"
                       overwrite-or-push)))
              ;; Ask for an annotation buffer for this bookmark.
              (when (*bookmark-use-annotations*)
                (bookmark-edit-annotation str))
              (when (*bookmark-fringe-mark*)
                (bookmark--set-fringe-mark)))))
        (lambda ()
          (set! bookmark-yank-point #f)
          (set! bookmark-current-buffer #f))))

    (define-command (bookmark-set . args)
      "Set a bookmark named NAME at the current location."
      (interactive (list #f (current-prefix-arg)))
      (let ((name (and (pair? args) (car args)))
            (no-overwrite (and (pair? args) (pair? (cdr args)) (cadr args))))
        (let ((prompt
               (if no-overwrite "Add bookmark named" "Set bookmark named")))
          (bookmark-set-internal prompt name
                                 (if no-overwrite 'push 'overwrite)))))

    (define-command (bookmark-set-no-overwrite . args)
      "Set a bookmark named NAME at the current location."
      (interactive (list #f (current-prefix-arg)))
      (let ((name (and (pair? args) (car args)))
            (push-bookmark (and (pair? args) (pair? (cdr args)) (cadr args))))
        (bookmark-set-internal "Set bookmark" name
                               (if push-bookmark 'push #f))))

    (define (bookmark-kill-line . newline-too-arg)
      "Kill from point to end of line."
      (let ((newline-too (and (pair? newline-too-arg) (car newline-too-arg)))
            (eol (pos-eol)))
        (delete-region (point) eol)
        (when (and newline-too (char=? (following-char) #\newline))
          (delete-char 1))))

    (define (bookmark-annotation-name)
      (buffer-local-value (current-buffer) 'bookmark-annotation-name #f))
    (define (set!bookmark-annotation-name value)
      (set-buffer-local-value! (current-buffer) 'bookmark-annotation-name value))

    (define (bookmark--annotation-from-bookmark-list)
      (buffer-local-value (current-buffer) 'bookmark--annotation-from-bookmark-list
                          #f))
    (define (set!bookmark--annotation-from-bookmark-list value)
      (set-buffer-local-value! (current-buffer)
                               'bookmark--annotation-from-bookmark-list value))

    (define (bookmark-default-annotation-text bookmark-name)
      "Return default annotation text for BOOKMARK-NAME."
      (concat (format-message
               "#  Type the annotation for bookmark `%s' here.\n"
               bookmark-name)
              (format-message
               "#  All lines which start with a `#' will be deleted.\n")
              (substitute-command-keys
               (concat
                "#  Type \\[bookmark-edit-annotation-confirm] when done.  Type "
                "\\[bookmark-edit-annotation-cancel] to cancel.\n#\n"))
              "#  Author: " (user-full-name) " <" (user-login-name) "@"
              (system-name) ">\n"
              "#  Date:   " (current-time-string) "\n"))

    (define bookmark-edit-annotation-text-func
      bookmark-default-annotation-text)

    (defvar-keymap bookmark-edit-annotation-mode-map
      :doc "Keymap for editing an annotation of a bookmark."
      :parent text-mode-map
      "C-c C-c" 'bookmark-edit-annotation-confirm
      "C-c C-k" 'bookmark-edit-annotation-cancel)

    (define (bookmark-insert-annotation bookmark-name-or-record)
      "Insert annotation for BOOKMARK-NAME-OR-RECORD at point."
      (when (not (bookmark-get-bookmark bookmark-name-or-record #t))
        (error "Invalid bookmark: ~a" bookmark-name-or-record))
      (insert (funcall bookmark-edit-annotation-text-func
                       bookmark-name-or-record))
      (let ((annotation (bookmark-get-annotation bookmark-name-or-record)))
        (if (and annotation (not (string-equal annotation "")))
            (insert annotation))))

    (define bookmark-edit-annotation-mode-hook (make-parameter '()))

    (define-derived-mode (bookmark-edit-annotation-mode text-mode
                          "Edit Bookmark Annotation"
                          bookmark-edit-annotation-mode-map
                          bookmark-edit-annotation-mode-hook)
      "Mode for editing the annotation of bookmarks.")

    (define-syntax bookmark-edit-annotation--maybe-display-list
      ;; GNU Emacs's `bookmark-edit-annotation--maybe-display-list':
      ;; display the bookmark list afterwards if appropriate.
      (syntax-rules ()
        ((_ body ...)
         (let ((from-bookmark-list (bookmark--annotation-from-bookmark-list))
               (old-buffer (current-buffer)))
           body ...
           #f
           (quit-window)
           (bookmark-bmenu-surreptitiously-rebuild-list)
           (when from-bookmark-list
             (pop-to-buffer (get-buffer bookmark-bmenu-buffer))
             (goto-char (point-min))
             (bookmark-bmenu-bookmark))
           (kill-buffer old-buffer)))))

    (define-command (bookmark-edit-annotation-cancel)
      "Cancel the current annotation edit."
      (interactive '())
      (bookmark-edit-annotation--maybe-display-list
       (message "Canceled by user")))

    (define-command (bookmark-edit-annotation-confirm)
      "Use buffer contents as annotation for a bookmark."
      (interactive '())
      (if (not (derived-mode-p 'bookmark-edit-annotation-mode))
          (error "Not in bookmark-edit-annotation-mode"))
      (goto-char (point-min))
      (while-e (< (point) (point-max))
        (if (char=? (following-char) #\#)
            (bookmark-kill-line #t)
            (forward-line 1)))
      ;; Take no chances with text properties.
      (bookmark-edit-annotation--maybe-display-list
       (let ((annotation (buffer-substring-no-properties (point-min)
                                                         (point-max)))
             (bookmark-name (bookmark-annotation-name)))
         (bookmark-set-annotation bookmark-name annotation)
         (bookmark-update-last-modified bookmark-name)
         (set! bookmark-alist-modification-count
               (+ 1 bookmark-alist-modification-count))
         (message "Annotation updated for \"~a\"" bookmark-name))))

    (define-command (bookmark-edit-annotation bookmark-name-or-record
                                             . from-list-arg)
      "Pop up a buffer for editing bookmark BOOKMARK-NAME-OR-RECORD's annotation."
      (interactive (list (bookmark-completing-read "Edit annotation for")))
      (let ((from-bookmark-list (and (pair? from-list-arg)
                                     (car from-list-arg))))
        (pop-to-buffer (generate-new-buffer-name "*Bookmark Annotation Compose*"))
        (bookmark-edit-annotation-mode)
        (bookmark-insert-annotation bookmark-name-or-record)
        (set!bookmark--annotation-from-bookmark-list from-bookmark-list)
        (set!bookmark-annotation-name bookmark-name-or-record)))

    (define (bookmark-buffer-name)
      "Return the name of the current buffer in a form usable as a bookmark name."
      (cond
       ;; Or are we a file?
       ((buffer-file-name) (file-name-nondirectory (buffer-file-name)))
       ;; Or are we a directory?
       ((let ((dir (buffer-local-value (current-buffer) 'dired-directory #f)))
          (and dir dir))
        (let* ((dirname (let ((dir (buffer-local-value
                                    (current-buffer) 'dired-directory #f)))
                          (if (string? dir) dir (car dir))))
               (idx (- (%length dirname) 1)))
          ;; Strip the trailing slash.
          (if (char=? #\/ (string-ref dirname idx))
              (file-name-nondirectory (substring dirname 0 idx))
              ;; Else return the current-buffer.
              (buffer-name (current-buffer)))))
       ;; If all else fails, use the buffer's name.
       (else (buffer-name (current-buffer)))))

    (define-command (bookmark-yank-word)
      "Get the next word from buffer `bookmark-current-buffer' and append it."
      (interactive '())
      (let ((string (with-current-buffer bookmark-current-buffer
                      (goto-char bookmark-yank-point)
                      (buffer-substring-no-properties
                       (point)
                       (begin
                         (forward-word 1)
                         (set! bookmark-yank-point (point)))))))
        (insert string)))

    (define (bookmark-buffer-file-name)
      "Return the current buffer's file in a way useful for bookmarks."
      ;; Abbreviate the path, both so it's shorter and so it's more
      ;; portable.
      (abbreviate-file-name
       (cond
        ((buffer-file-name) (buffer-file-name))
        ((let ((dir (buffer-local-value (current-buffer) 'dired-directory #f)))
           (and dir dir))
         (let ((dir (buffer-local-value (current-buffer) 'dired-directory #f)))
           (if (string? dir) dir (car dir))))
        (else (error "Buffer not visiting a file or directory")))))

    (define bookmark--watch-already-asked-mtime #f)

    (define (bookmark--watch-file-already-queried-p new-mtime)
      ;; Don't ask repeatedly if user already said "no" to reloading a
      ;; file with this mtime.
      (prog1 (time-equal-p new-mtime bookmark--watch-already-asked-mtime)
        (set! bookmark--watch-already-asked-mtime new-mtime)))

    
    ;;----------------------------------------------------------------
    ;; Loading and jumping - `bookmark.el:1237-1840'
    ;;----------------------------------------------------------------

    (define (bookmark-maybe-load-default-file)
      "If bookmarks have not been loaded from the default place, load them."
      (cond ((and (not bookmark-bookmarks-timestamp)
                  (null? bookmark-alist)
                  (file-readable-p (*bookmark-default-file*))
                  (bookmark-load (*bookmark-default-file*) #t #t))
             #t)
            ((and (*bookmark-watch-bookmark-file*)
                  bookmark-bookmarks-timestamp
                  (let* ((bfile (car bookmark-bookmarks-timestamp))
                         (new-mtime (nth 5 (file-attributes bfile)))
                         (old-mtime (cdr bookmark-bookmarks-timestamp)))
                    (and (not (time-equal-p new-mtime old-mtime))
                         (not (bookmark--watch-file-already-queried-p new-mtime))
                         (or (eq? 'silent (*bookmark-watch-bookmark-file*))
                             (yes-or-no-p
                              (format "Bookmarks %s changed on disk.  Reload? "
                                      bfile))))))
             (bookmark-load (car bookmark-bookmarks-timestamp) #t #t))
            (else #f)))

    (define bookmark-after-jump-hook (make-parameter '()))

    (define (bookmark--jump-via bookmark-name-or-record display-function)
      "Handle BOOKMARK-NAME-OR-RECORD, then call DISPLAY-FUNCTION."
      (let ((buf #f)
            (pt #f))
        (save-window-excursion
          (bookmark-handle-bookmark bookmark-name-or-record)
          (set! buf (current-buffer))
          (set! pt (point)))
        (funcall display-function buf)
        (when-let* ((win (get-buffer-window buf 0)))
          (set-window-point win pt))
        (when (*bookmark-fringe-mark*)
          (let ((overlays (overlays-in (pos-bol) (+ 1 (pos-bol))))
                (temp #f)
                (found #f))
            (while-e (and (not found) (pair? overlays))
              (set! temp (car overlays))
              (set! overlays (cdr overlays))
              (when (eq? 'bookmark (overlay-get temp 'category))
                (set! found #t)))
            (unless found
              (bookmark--set-fringe-mark))))
        (run-hooks bookmark-after-jump-hook)
        (when (*bookmark-automatically-show-annotations*)
          ;; if there is an annotation for this bookmark, show it.
          (bookmark-show-annotation bookmark-name-or-record))))

    (define-command (bookmark-jump bookmark . display-func-arg)
      "Jump to bookmark BOOKMARK (a point in some file)."
      (interactive
       (list (bookmark-completing-read "Jump to bookmark"
                                       (bookmark-current-bookmark))))
      (let ((display-func (and (pair? display-func-arg)
                               (car display-func-arg))))
        (unless bookmark
          (error "No bookmark specified"))
        (bookmark-maybe-historicize-string bookmark)
        ;; Don't use `switch-to-buffer' because it would let the
        ;; window-point override the bookmark's point.
        (bookmark--jump-via bookmark
                            (or display-func pop-to-buffer-same-window))))

    (define-command (bookmark-jump-other-window bookmark)
      "Jump to BOOKMARK in another window."
      (interactive
       (list (bookmark-completing-read "Jump to bookmark (in another window)"
                                       (bookmark-current-bookmark))))
      (bookmark-jump bookmark switch-to-buffer-other-window))

    (define-command (bookmark-jump-other-frame bookmark)
      "Jump to BOOKMARK in another frame."
      (interactive
       (list (bookmark-completing-read "Jump to bookmark (in another frame)"
                                       (bookmark-current-bookmark))))
      (parameterize ((pop-up-frames #t))
        (bookmark-jump-other-window bookmark)))

    (define-record-type <bookmark-error-no-filename>
      (make-bookmark-error-no-filename message)
      bookmark-error-no-filename?
      (message bookmark-error-no-filename-message))
    ;; ^ `(define-error 'bookmark-error-no-filename ...)': a record,
    ;; because this tree has one error type and no condition types.

    (define (bookmark-handle-bookmark bookmark-name-or-record)
      "Call BOOKMARK-NAME-OR-RECORD's handler or `bookmark-default-handler'."
      (guard (err
              ((bookmark-error-no-filename? err)
               ;; We were unable to find the marked file, so ask if the
               ;; user wants to relocate the bookmark, else remind them
               ;; to consider deletion.
               (when (stringp bookmark-name-or-record)
                 (let ((file (bookmark-get-filename bookmark-name-or-record)))
                   (when file ;Don't know how to relocate without a file.
                     ;; If file is not a dir, directory-file-name just
                     ;; returns file.
                     (let ((display-name (directory-file-name file)))
                       (ding)
                       ;; Suppress file dialogs when relocating (bug#4230).
                       (parameterize ((*use-dialog-box* #f)
                                      (use-file-dialog #f))
                         (if (y-or-n-p
                              (concat display-name " nonexistent.  Relocate \""
                                      bookmark-name-or-record "\"? "))
                             (begin
                               (bookmark-relocate bookmark-name-or-record)
                               ;; Try again.
                               (funcall (or (bookmark-get-handler
                                             bookmark-name-or-record)
                                            bookmark-default-handler)
                                        (bookmark-get-bookmark
                                         bookmark-name-or-record)))
                             (begin
                               (message
                                "Bookmark not relocated; consider removing it (~a)."
                                bookmark-name-or-record)
                               (raise err))))))))))
        (funcall (or (bookmark-get-handler bookmark-name-or-record)
                     bookmark-default-handler)
                 (bookmark-get-bookmark bookmark-name-or-record)))
      ;; Added by db.
      (when (stringp bookmark-name-or-record)
        (set!bookmark-current-bookmark bookmark-name-or-record))
      #f)

    (define (bookmark-default-handler bmk-record)
      "Default handler to jump to a particular bookmark location."
      (let ((file (bookmark-get-filename bmk-record))
            (buf (bookmark-prop-get bmk-record 'buffer))
            (forward-str (bookmark-get-front-context-string bmk-record))
            (behind-str (bookmark-get-rear-context-string bmk-record))
            (place (bookmark-get-position bmk-record)))
        (set-buffer
         (cond
          ((and file (file-readable-p file) (not (buffer-live-p buf)))
           (find-file-noselect file))
          ;; No file found.  See if buffer BUF has been created.
          ((and buf (get-buffer buf)))
          (else ;; If not, raise error.
           (raise (make-bookmark-error-no-filename
                   (if (stringp file)
                       "Bookmark has no associated file (or directory)"
                       "Bookmark has no associated file (or directory)"))))))
        (if place (goto-char place))
        ;; Go searching forward first.  Then, if forward-str exists and
        ;; was found in the file, we can search backward for behind-str.
        (when (and forward-str (search-forward forward-str (point-max) #t))
          (goto-char (match-beginning 0)))
        (when (and behind-str (search-backward behind-str (point-min) #t))
          (goto-char (match-end 0)))
        #f))

    (define-command (bookmark-relocate bookmark-name)
      "Relocate BOOKMARK-NAME to another file, reading file name with minibuffer."
      (interactive (list (bookmark-completing-read "Bookmark to relocate")))
      (bookmark-maybe-historicize-string bookmark-name)
      (bookmark-maybe-load-default-file)
      (let ((bmrk-filename (bookmark-get-filename bookmark-name)))
        (unless bmrk-filename
          (user-error "Cannot relocate bookmark of type \"~a\""
                      (bookmark-type-from-full-record
                       (bookmark-get-bookmark bookmark-name))))
        (let ((newloc (abbreviate-file-name
                       (expand-file-name
                        (read-file-name
                         (format "Relocate %s to: " bookmark-name)
                         (file-name-directory bmrk-filename))))))
          (bookmark-set-filename bookmark-name newloc)
          (bookmark-update-last-modified bookmark-name)
          (set! bookmark-alist-modification-count
                (+ 1 bookmark-alist-modification-count))
          (when (bookmark-time-to-save-p)
            (bookmark-save))
          (bookmark-bmenu-surreptitiously-rebuild-list))))

    (define-command (bookmark-insert-location bookmark-name . no-history-arg)
      "Insert the name of the file associated with BOOKMARK-NAME."
      (interactive (list (bookmark-completing-read "Insert bookmark location")))
      (let ((no-history (and (pair? no-history-arg) (car no-history-arg))))
        (or no-history (bookmark-maybe-historicize-string bookmark-name))
        (insert (bookmark-location bookmark-name))))

    (define-alias bookmark-locate bookmark-insert-location)

    (define (bookmark-location bookmark-name-or-record)
      "Return a description of the location of BOOKMARK-NAME-OR-RECORD."
      (bookmark-maybe-load-default-file)
      (or (bookmark-prop-get bookmark-name-or-record 'location)
          (bookmark-get-filename bookmark-name-or-record)
          "-- Unknown location --"))

    (define-command (bookmark-rename old-name . new-name-arg)
      "Change the name of OLD-NAME bookmark to NEW-NAME name."
      (interactive (list (bookmark-completing-read "Old bookmark name")))
      (let ((new-name (and (pair? new-name-arg) (car new-name-arg))))
        (bookmark-maybe-historicize-string old-name)
        (bookmark-maybe-load-default-file)
        (set! bookmark-yank-point (point))
        (set! bookmark-current-buffer (current-buffer))
        (let ((final-new-name
               (or new-name ; use second arg, if non-nil
                   (read-from-minibuffer
                    (format-prompt "Rename \"%s\" to" #f old-name)
                    #f
                    (define-keymap
                     ':parent minibuffer-local-map
                     "C-w" 'bookmark-yank-word)
                    #f 'bookmark-history))))
          (bookmark-set-name old-name final-new-name)
          (bookmark-update-last-modified final-new-name)
          (set!bookmark-current-bookmark final-new-name)
          (bookmark-bmenu-surreptitiously-rebuild-list)
          (set! bookmark-alist-modification-count
                (+ 1 bookmark-alist-modification-count))
          (if (bookmark-time-to-save-p)
              (bookmark-save)))))

    (define-command (bookmark-insert bookmark-name)
      "Insert the text of the file pointed to by bookmark BOOKMARK-NAME."
      (interactive (list (bookmark-completing-read "Insert bookmark contents")))
      (bookmark-maybe-historicize-string bookmark-name)
      (bookmark-maybe-load-default-file)
      (let ((handler (or (bookmark-get-handler bookmark-name)
                         bookmark-default-handler)))
        (if (and (symbol? handler)
                 (memq 'insert (get handler 'bookmark-inhibit)))
            (error "Insert not supported for bookmark ~a" bookmark-name)
            (let ((orig-point (point))
                  (str-to-insert
                   (save-current-buffer
                    (lambda ()
                      (bookmark-handle-bookmark bookmark-name)
                      (buffer-string)))))
              (insert str-to-insert)
              (push-mark)
              (goto-char orig-point)))))

    (define-command (bookmark-delete bookmark-name . batch-arg)
      "Delete BOOKMARK-NAME from the bookmark list."
      (interactive
       (list (bookmark-completing-read "Delete bookmark"
                                       (bookmark-current-bookmark))))
      (let ((batch (and (pair? batch-arg) (car batch-arg))))
        (bookmark-maybe-historicize-string bookmark-name)
        (bookmark-maybe-load-default-file)
        (let ((will-go (bookmark-get-bookmark bookmark-name 'noerror)))
          (bookmark--remove-fringe-mark will-go)
          (set! bookmark-alist (delq will-go bookmark-alist))
          ;; nil bookmark-current-bookmark if the last occurrence has
          ;; been deleted.
          (or (bookmark-get-bookmark (bookmark-current-bookmark) 'noerror)
              (set!bookmark-current-bookmark #f)))
        (unless batch
          (bookmark-bmenu-surreptitiously-rebuild-list))
        (set! bookmark-alist-modification-count
              (+ 1 bookmark-alist-modification-count))
        (when (bookmark-time-to-save-p)
          (bookmark-save))))

    (define-command (bookmark-delete-all . no-confirm-arg)
      "Permanently delete all bookmarks."
      (interactive (list (current-prefix-arg)))
      (let ((no-confirm (and (pair? no-confirm-arg) (car no-confirm-arg))))
        (when (or no-confirm
                  (yes-or-no-p "Permanently delete all bookmarks? "))
          (bookmark-maybe-load-default-file)
          (dolist (bm bookmark-alist)
            (bookmark--remove-fringe-mark bm))
          (set! bookmark-alist-modification-count
                (+ bookmark-alist-modification-count
                   (%length bookmark-alist)))
          (set! bookmark-alist '())
          (bookmark-bmenu-surreptitiously-rebuild-list)
          (when (bookmark-time-to-save-p)
            (bookmark-save)))))

    (define (bookmark-time-to-save-p . final-time-arg)
      "Return t if it is time to save bookmarks to disk, nil otherwise."
      (let ((final-time (and (pair? final-time-arg) (car final-time-arg))))
        (cond (final-time
               (and (> bookmark-alist-modification-count 0)
                    (*bookmark-save-flag*)))
              ((number? (*bookmark-save-flag*))
               (>= bookmark-alist-modification-count (*bookmark-save-flag*)))
              (else #f))))

    (define-command (bookmark-write)
      "Write bookmarks to a file (reading the file name with the minibuffer)."
      (interactive '())
      (bookmark-maybe-load-default-file)
      (bookmark-save #t))

    (define-command (bookmark-save . args)
      "Save currently defined bookmarks in FILE."
      (interactive
       (list (current-prefix-arg) #f (equal? '(16) (current-prefix-arg))))
      (let ((parg (and (pair? args) (car args)))
            (file (and (pair? args) (pair? (cdr args)) (cadr args)))
            (make-default (and (pair? args) (pair? (cdr args))
                               (pair? (cddr args)) (caddr args))))
        (bookmark-maybe-load-default-file)
        (unless file
          (set! file
                (let ((default (or (%bookmark-timestamp-file)
                                   (*bookmark-default-file*))))
                  (if parg
                      ;; This should be part of the `interactive' spec.
                      (read-file-name
                       (format "File to save bookmarks in: (%s) " default)
                       (file-name-directory default) default)
                      default))))
        (bookmark-write-file file)
        ;; Signal that we have synced the bookmark file by setting this
        ;; to 0. If there was an error at any point before, it will not
        ;; get set, which is what we want.
        (set! bookmark-alist-modification-count 0)
        (if make-default
            (let ((default (expand-file-name file)))
              (set! bookmark-bookmarks-timestamp
                    (cons default (nth 5 (file-attributes default)))))
            (let ((default (%bookmark-timestamp-file)))
              (if (string-equal default (expand-file-name file))
                  (set! bookmark-bookmarks-timestamp
                        (cons default (nth 5 (file-attributes default)))))))))

    (define (bookmark-write-file file)
      "Write `bookmark-alist' to FILE."
      (let ((reporter (make-progress-reporter
                       (format "Saving bookmarks to file %s..." file))))
        (with-current-buffer (get-buffer-create " *Bookmarks*")
          (goto-char (point-min))
          (delete-region (point-min) (point-max))
          (parameterize ((*coding-system-for-write*
                          (or (*coding-system-for-write*)
                              bookmark-file-coding-system
                              'utf-8-unix))
                         (pp-default-function pp-28))
            (insert "(")
            ;; Rather than a single call to `pp' we make one per
            ;; bookmark (bug#4485).
            (dolist (i bookmark-alist) (pp i (current-buffer)))
            (insert ")\n")
            ;; Emacs validates the coding system here with
            ;; `select-safe-coding-system' and `with-coding-priority';
            ;; neither is ported (a named deletion), so the chosen
            ;; coding system is used as it stands.
            (goto-char (point-min))
            (bookmark-insert-file-format-version-stamp
             (*coding-system-for-write*))
            (guard (e (else (message "Can't write %s" file) #f))
              (write-file file #f))
            (set! bookmark-file-coding-system (*coding-system-for-write*))
            (kill-buffer (current-buffer))
            (progress-reporter-done reporter)))))

    (define (bookmark-import-new-list new-list)
      "Add NEW-LIST of bookmarks to `bookmark-alist'."
      (let ((names (bookmark-all-names)))
        (dolist (full-record new-list)
          (bookmark-maybe-rename full-record names)
          (set! bookmark-alist (nconc bookmark-alist (list full-record)))
          (set! names (cons (bookmark-name-from-full-record full-record)
                            names)))))

    (define (bookmark-maybe-rename full-record names)
      "Rename bookmark FULL-RECORD if its current name is already used."
      (let ((found-name (bookmark-name-from-full-record full-record)))
        (if (member found-name names)
            ;; We've got a conflict, so generate a new name.
            (let ((count 2)
                  (new-name found-name))
              (while-e (member new-name names)
                (set! new-name (concat found-name (format "<%d>" count)))
                (set! count (+ 1 count)))
              (bookmark-set-name full-record new-name)))))

    (define bookmark-after-load-file-hook (make-parameter '()))

    (define-command (bookmark-load file . rest)
      "Load bookmarks from FILE (which must be in bookmark format)."
      (interactive
       (let* ((default (abbreviate-file-name
                        (or (%bookmark-timestamp-file)
                            (expand-file-name (*bookmark-default-file*)))))
              (prefix (current-prefix-arg)))
         (list (read-file-name (format "Load bookmarks from: (%s) " default)
                               (file-name-directory default) default 'confirm)
               prefix #f prefix)))
      (let ((overwrite (and (pair? rest) (car rest)))
            (no-msg (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (default (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                          (caddr rest))))
        (let* ((file (expand-file-name file))
               (afile (abbreviate-file-name file)))
          (unless (file-readable-p file)
            (user-error "Cannot read bookmark file ~a" afile))
          (let ((reporter (unless no-msg
                            (make-progress-reporter
                             (format "Loading bookmarks from %s..." file)))))
            (with-current-buffer (find-file-noselect file)
              (goto-char (point-min))
              (let ((blist (bookmark-alist-from-buffer)))
                (unless (list? blist)
                  (error "Invalid bookmark list in ~a" file))
                (if overwrite
                    (begin
                      (set! bookmark-alist blist)
                      (set! bookmark-alist-modification-count 0))
                    (begin
                      (bookmark-import-new-list blist)
                      (set! bookmark-alist-modification-count
                            (+ 1 bookmark-alist-modification-count))))
                (if (or default
                        (string-equal
                         file (or (%bookmark-timestamp-file)
                                  (expand-file-name (*bookmark-default-file*)))))
                    (set! bookmark-bookmarks-timestamp
                          (cons file (nth 5 (file-attributes file)))))
                (bookmark-bmenu-surreptitiously-rebuild-list)
                (set! bookmark-file-coding-system
                      (buffer-file-coding-system (current-buffer))))
              (kill-buffer (current-buffer)))
            (run-hooks bookmark-after-load-file-hook)
            (unless no-msg
              (progress-reporter-done reporter))))))

    
    ;;----------------------------------------------------------------
    ;; The dired-like bookmark list - `bookmark.el:1840-2528'
    ;;----------------------------------------------------------------

    (define bookmark-bmenu-mode-hook (make-parameter '()))

    (defvar-keymap bookmark-bmenu-mode-map
      :doc "Keymap for `bookmark-bmenu-mode'."
      :parent tabulated-list-mode-map
      "v" 'bookmark-bmenu-select
      "w" 'bookmark-bmenu-locate
      "5" 'bookmark-bmenu-other-frame
      "2" 'bookmark-bmenu-2-window
      "1" 'bookmark-bmenu-1-window
      "j" 'bookmark-bmenu-this-window
      "C-c C-c" 'bookmark-bmenu-this-window
      "f" 'bookmark-bmenu-this-window
      "C-m" 'bookmark-bmenu-this-window
      "o" 'bookmark-bmenu-other-window
      "C-o" 'bookmark-bmenu-switch-other-window
      "s" 'bookmark-bmenu-save
      "C-x C-s" 'bookmark-bmenu-save
      "k" 'bookmark-bmenu-delete
      "C-d" 'bookmark-bmenu-delete-backwards
      "x" 'bookmark-bmenu-execute-deletions
      "d" 'bookmark-bmenu-delete
      "D" 'bookmark-bmenu-delete-all
      "S-SPC" 'previous-line
      "SPC" 'next-line
      "DEL" 'bookmark-bmenu-backup-unmark
      "u" 'bookmark-bmenu-unmark
      "U" 'bookmark-bmenu-unmark-all
      "m" 'bookmark-bmenu-mark
      "M" 'bookmark-bmenu-mark-all
      "l" 'bookmark-bmenu-load
      "r" 'bookmark-bmenu-rename
      "R" 'bookmark-bmenu-relocate
      "t" 'bookmark-bmenu-toggle-filenames
      "a" 'bookmark-bmenu-show-annotation
      "A" 'bookmark-bmenu-show-all-annotations
      "e" 'bookmark-bmenu-edit-annotation
      "J" 'bookmark-jump
      "/" 'bookmark-bmenu-search
      "<mouse-2>" 'bookmark-bmenu-other-window-with-mouse)

    (easy-menu-define bookmark-menu bookmark-bmenu-mode-map
      "Menu for `bookmark-bmenu'."
      '("Bookmark"
        #("Select Bookmark in This Window" bookmark-bmenu-this-window t)
        #("Select Bookmark in Full-Frame Window" bookmark-bmenu-1-window t)
        #("Select Bookmark in Other Window" bookmark-bmenu-other-window t)
        #("Select Bookmark in Other Frame" bookmark-bmenu-other-frame t)
        #("Select Marked Bookmarks" bookmark-bmenu-select t)
        "---"
        #("Mark Bookmark" bookmark-bmenu-mark t)
        #("Mark all Bookmarks" bookmark-bmenu-mark-all t)
        #("Unmark Bookmark" bookmark-bmenu-unmark t)
        #("Unmark Backwards" bookmark-bmenu-backup-unmark t)
        #("Unmark all Bookmarks" bookmark-bmenu-unmark-all t)
        #("Toggle Display of Filenames" bookmark-bmenu-toggle-filenames t)
        #("Display Location of Bookmark" bookmark-bmenu-locate t)
        "---"
        ("Edit Bookmarks"
         #("Rename Bookmark" bookmark-bmenu-rename t)
         #("Relocate Bookmark's File" bookmark-bmenu-relocate t)
         #("Mark Bookmark for Deletion" bookmark-bmenu-delete t)
         #("Mark all Bookmarks for Deletion" bookmark-bmenu-delete-all t)
         #("Delete Marked Bookmarks" bookmark-bmenu-execute-deletions t))
        ("Annotations"
         #("Show Annotation for Current Bookmark" bookmark-bmenu-show-annotation t)
         #("Show Annotations for All Bookmarks" bookmark-bmenu-show-all-annotations t)
         #("Edit Annotation for Current Bookmark." bookmark-bmenu-edit-annotation t))
        "---"
        #("Save Bookmarks" bookmark-bmenu-save t)
        #("Load Bookmarks" bookmark-bmenu-load t)))

    (define (bookmark-bmenu-surreptitiously-rebuild-list)
      "Rebuild the Bookmark List if it exists."
      (if (get-buffer bookmark-bmenu-buffer)
          (save-excursion
            (save-window-excursion
              (bookmark-bmenu-list)))))

    (define (bookmark-bmenu--revert)
      "Re-populate `tabulated-list-entries'."
      (let ((entries '()))
        (dolist (full-record (bookmark-maybe-sort-alist))
          (let* ((name (bookmark-name-from-full-record full-record))
                 (type (bookmark-type-from-full-record full-record))
                 (annotation (bookmark-get-annotation full-record))
                 (location (bookmark-location full-record)))
            (set! entries
                  (cons (list
                         full-record
                         ;; Emacs builds the vector with the file
                         ;; column present only when filenames are
                         ;; shown, so its length is three or four.
                         (list->vector
                          (append
                           (list
                            (if (and annotation (not (string-equal annotation "")))
                                "*" "")
                            (if (display-mouse-p)
                                (propertize name
                                            'font-lock-face 'bookmark-menu-bookmark
                                            'mouse-face 'highlight
                                            'follow-link #t
                                            'help-echo "mouse-2: go to this bookmark in other window")
                                name)
                            (or type ""))
                           (if (*bookmark-bmenu-toggle-filenames*)
                               (list location)
                               '()))))
                        entries))))
        ;; The value of `bookmark-sort-flag' might have changed since the
        ;; last time the buffer contents were generated, so re-check it.
        (cond ((eq? (*bookmark-sort-flag*) #t)
               (set!tabulated-list-sort-key (cons "Bookmark Name" #f))
               (set!tabulated-list-entries entries))
              ((or (not (*bookmark-sort-flag*))
                   (eq? (*bookmark-sort-flag*) 'last-modified))
               (set!tabulated-list-sort-key #f)
               ;; Not sorting by name: show creation order, most recent
               ;; first.
               (set!tabulated-list-entries (reverse entries)))
              (else #f))
        ;; Generate the header only after `tabulated-list-sort-key' is
        ;; settled: the sort-direction indicator lives in the named column.
        (tabulated-list-init-header)
        (tabulated-list-print #t)))

    (define-command (bookmark-bmenu-get-buffer)
      "Return the Bookmark List, building it if it doesn't exist."
      (interactive '())
      (or (get-buffer bookmark-bmenu-buffer)
          (save-excursion
            (save-window-excursion
              (bookmark-bmenu-list)
              (get-buffer bookmark-bmenu-buffer)))))

    (define-command (bookmark-bmenu-list)
      "Display a list of existing bookmarks."
      (interactive '())
      (bookmark-maybe-load-default-file)
      (let ((buf (get-buffer-create bookmark-bmenu-buffer)))
        (if (called-interactively? 'interactive)
            (switch-to-buffer buf)
            (set-buffer buf)))
      (bookmark-bmenu-mode)
      (bookmark-bmenu--revert))

    (define-alias list-bookmarks bookmark-bmenu-list)
    (define-alias edit-bookmarks bookmark-bmenu-list)

    (define-obsolete-function-alias bookmark-bmenu-set-header
      tabulated-list-init-header "28.1")

    (define-derived-mode (bookmark-bmenu-mode tabulated-list-mode
                          "Bookmark Menu" bookmark-bmenu-mode-map
                          bookmark-bmenu-mode-hook)
      "Major mode for editing a list of bookmarks.
Letters do not insert themselves; instead, they are commands.
Bookmark names preceded by a \"*\" have annotations."
      (set-buffer-local-value! (current-buffer) 'truncate-lines #t)
      (set!buffer-read-only (current-buffer) #t)
      (set!tabulated-list-format
       (list->vector
        (append
         (list (list "" 1)) ;; "*" for a bookmark with an annotation
         (list (list "Bookmark Name"
                     (*bookmark-bmenu-file-column*)
                     bookmark-bmenu--name-predicate))
         (list (list "Type" (*bookmark-bmenu-type-column-width*)
                     bookmark-bmenu--type-predicate))
         (if (*bookmark-bmenu-toggle-filenames*)
             (list (list "File" 0 bookmark-bmenu--file-predicate))
             '()))))
      (set!tabulated-list-padding bookmark-bmenu-marks-width)
      (when (and (*bookmark-sort-flag*)
                 (not (eq? (*bookmark-sort-flag*) 'last-modified)))
        (set!tabulated-list-sort-key (cons "Bookmark Name" #f)))
      (add-hook tabulated-list-revert-hook bookmark-bmenu--revert #f #t)
      (set-buffer-local-value! (current-buffer) 'revert-buffer-function
                               bookmark-bmenu--revert)
      (tabulated-list-init-header))

    (define (bookmark-bmenu--name-predicate a b)
      "Predicate to sort \"*Bookmark List*\" buffer by the name column."
      (string-collate-lessp (caar a) (caar b) #f #t))

    (define (bookmark-bmenu--type-predicate a b)
      "Predicate to sort \"*Bookmark List*\" buffer by the type column."
      (string-collate-lessp (elt (cadr a) 2) (elt (cadr b) 2) #f #t))

    (define (bookmark-bmenu--file-predicate a b)
      "Predicate to sort \"*Bookmark List*\" buffer by the file column."
      (string-collate-lessp (bookmark-location (car a))
                            (bookmark-location (car b))
                            #f #t))

    (define-command (bookmark-bmenu-toggle-filenames . show-arg)
      "Toggle whether filenames are shown in the bookmark list."
      (interactive (list nil))
      (let ((show (and (pair? show-arg) (car show-arg))))
        (cond
         (show
          (*bookmark-bmenu-toggle-filenames* #t))
         ((*bookmark-bmenu-toggle-filenames*)
          (*bookmark-bmenu-toggle-filenames* #f))
         (else
          (*bookmark-bmenu-toggle-filenames* #t)))
        (bookmark-bmenu-surreptitiously-rebuild-list)))

    (define-command (bookmark-bmenu-show-filenames . _)
      "In an interactive bookmark list, show filenames along with bookmarks."
      (interactive (list nil))
      (*bookmark-bmenu-toggle-filenames* #t)
      (bookmark-bmenu-surreptitiously-rebuild-list))

    (define-command (bookmark-bmenu-hide-filenames . _)
      "In an interactive bookmark list, hide the filenames of the bookmarks."
      (interactive (list nil))
      (*bookmark-bmenu-toggle-filenames* #f)
      (bookmark-bmenu-surreptitiously-rebuild-list))

    (define (bookmark-bmenu-ensure-position)
      "If point is not on a bookmark line, move it to one."
      (cond ((and (bolp) (eobp))
             (beginning-of-line 0))
            (else #f)))

    (define (bookmark-bmenu-bookmark)
      "Return the bookmark for this line in an interactive bookmark list buffer."
      (bookmark-bmenu-ensure-position)
      (let* ((id (tabulated-list-get-id))
             (entry (and id (assoc id (tabulated-list-entries)))))
        (if entry
            (caar entry)
            "")))

    (define (bookmark-show-annotation bookmark-name-or-record)
      "Display the annotation for BOOKMARK-NAME-OR-RECORD in a buffer."
      (let ((annotation (bookmark-get-annotation bookmark-name-or-record)))
        (when (and annotation (not (string-equal annotation "")))
          (save-excursion
            (let ((old-buf (current-buffer)))
              (pop-to-buffer (get-buffer-create "*Bookmark Annotation*") #t)
              (parameterize ((*inhibit-read-only* #t))
                (erase-buffer)
                (insert annotation)
                (goto-char (point-min))
                (set-buffer-modified-p #f))
              (set!buffer-read-only (current-buffer) #t)
              (switch-to-buffer-other-window old-buf))))))

    (define (bookmark-show-all-annotations)
      "Display the annotations for all bookmarks in a buffer."
      (save-selected-window
       (pop-to-buffer (get-buffer-create "*Bookmark Annotation*") #t)
       (parameterize ((*inhibit-read-only* #t))
         (erase-buffer)
         (dolist (full-record (bookmark-maybe-sort-alist))
           (let* ((name (bookmark-name-from-full-record full-record))
                  (ann (bookmark-get-annotation full-record)))
             (insert (concat name ":\n"))
             (if (and ann (not (string-equal ann "")))
                 ;; insert the annotation, indented by 4 spaces.
                 (begin
                   (save-excursion
                     (insert ann)
                     (unless (bolp) (insert "\n")))
                   (while-e (< (point) (point-max))
                     (beginning-of-line) ; paranoia
                     (insert "    ")
                     (forward-line 1)
                     (end-of-line))))))
         (goto-char (point-min))
         (set-buffer-modified-p #f))
       (set!buffer-read-only (current-buffer) #t)))

    (define-command (bookmark-bmenu-mark)
      "Mark bookmark on this line to be displayed by `bookmark-bmenu-select'."
      (interactive '())
      (bookmark-bmenu-ensure-position)
      (tabulated-list-put-tag ">" #t))

    (define-command (bookmark-bmenu-mark-all)
      "Mark all listed bookmarks to be displayed."
      (interactive '())
      (save-excursion
        (goto-char (point-min))
        (bookmark-bmenu-ensure-position)
        (while-e (not (eobp))
          (tabulated-list-put-tag ">" #t))))

    (define-command (bookmark-bmenu-select)
      "Select this line's bookmark; also display bookmarks marked with `>'."
      (interactive '())
      (let ((bmrk (bookmark-bmenu-bookmark))
            (menu (current-buffer))
            (others '())
            (tem #f))
        (goto-char (point-min))
        (while-e (re-search-forward "^>" #f #t)
          (set! tem (bookmark-bmenu-bookmark))
          (parameterize ((*inhibit-read-only* #t))
            (delete-char -1)
            (insert #\space))
          (or (string-equal tem bmrk)
              (member tem others)
              (set! others (cons tem others))))
        (set! others (nreverse others))
        (set! tem (quotient (- (frame-height (*current-frame*)) 1) (+ 1 (%length others))))
        (delete-other-windows (selected-window))
        (bookmark-jump bmrk)
        (bury-buffer menu)
        (if (pair? others)
            (while-e (pair? others)
              (split-window #f tem)
              (other-window 1)
              (bookmark-jump (car others))
              (set! others (cdr others)))
            (other-window 1))))

    (define (bookmark-bmenu-any-marks)
      "Return non-nil if any bookmarks are marked in the marks column."
      (save-excursion
        (goto-char (point-min))
        (bookmark-bmenu-ensure-position)
        (let ((result #f))
          (guard (e (else #f))
            (call-with-current-continuation
             (lambda (found-mark)
               (while-e (not (eobp))
                 (beginning-of-line)
                 (if (looking-at "^\\S-")
                     (found-mark #t)
                     (forward-line 1)))
               #f)))
          result)))

    (define-command (bookmark-bmenu-save)
      "Save the current list into a bookmark file."
      (interactive '())
      (save-excursion
        (save-window-excursion
          (call-interactively bookmark-save)
          (set-buffer-modified-p #f))))

    (define-command (bookmark-bmenu-load)
      "Load bookmarks from a file and rebuild the bookmark menu-buffer."
      (interactive '())
      (bookmark-bmenu-ensure-position)
      (save-excursion
        (save-window-excursion
          ;; This will call `bookmark-bmenu-list'.
          (call-interactively bookmark-load))))

    (define-command (bookmark-bmenu-1-window)
      "Select this line's bookmark, alone, in full frame."
      (interactive '())
      (bookmark-jump (bookmark-bmenu-bookmark))
      (bury-buffer (other-buffer))
      (delete-other-windows (selected-window)))

    (define-command (bookmark-bmenu-2-window)
      "Select this line's bookmark, with previous buffer in second window."
      (interactive '())
      (let ((bmrk (bookmark-bmenu-bookmark))
            (menu (current-buffer)))
        (parameterize ((pop-up-windows #t))
          (delete-other-windows (selected-window))
          (switch-to-buffer (other-buffer) #f #t)
          (bookmark--jump-via bmrk pop-to-buffer)
          (bury-buffer menu))))

    (define-command (bookmark-bmenu-this-window)
      "Select this line's bookmark in this window."
      (interactive '())
      (bookmark-jump (bookmark-bmenu-bookmark)))

    (define-command (bookmark-bmenu-other-window)
      "Select this line's bookmark in other window, leaving bookmark menu visible."
      (interactive '())
      (let ((bookmark (bookmark-bmenu-bookmark)))
        (bookmark--jump-via bookmark switch-to-buffer-other-window)))

    (define-command (bookmark-bmenu-other-frame)
      "Select this line's bookmark in other frame."
      (interactive '())
      (let ((bookmark (bookmark-bmenu-bookmark)))
        (parameterize ((pop-up-frames #t))
          (bookmark-jump-other-window bookmark))))

    (define-command (bookmark-bmenu-switch-other-window)
      "Make the other window select this line's bookmark."
      (interactive '())
      (let ((bookmark (bookmark-bmenu-bookmark))
            (fun (lambda (b) (display-buffer b #t))))
        (bookmark--jump-via bookmark fun)))

    (define-command (bookmark-bmenu-other-window-with-mouse event)
      "Jump to bookmark at mouse EVENT position in other window."
      (interactive (list (*last-read-event*)))
      (with-current-buffer (window-buffer (posn-window (event-end event)))
        (save-excursion
          (goto-char (posn-point (event-end event)))
          (bookmark-bmenu-other-window))))

    (define-command (bookmark-bmenu-show-annotation)
      "Show the annotation for the current bookmark in another window."
      (interactive '())
      (let ((bookmark (bookmark-bmenu-bookmark)))
        (bookmark-show-annotation bookmark)))

    (define-command (bookmark-bmenu-show-all-annotations)
      "Show the annotation for all bookmarks in another window."
      (interactive '())
      (bookmark-show-all-annotations))

    (define-command (bookmark-bmenu-edit-annotation)
      "Edit the annotation for the current bookmark in another window."
      (interactive '())
      (let ((bookmark (bookmark-bmenu-bookmark)))
        (bookmark-edit-annotation bookmark #t)))

    (define-command (bookmark-bmenu-unmark . backup-arg)
      "Cancel all requested operations on bookmark on this line and move down."
      (interactive (list (current-prefix-arg)))
      (let ((backup (and (pair? backup-arg) (car backup-arg))))
        (bookmark-bmenu-ensure-position)
        (tabulated-list-put-tag " ")
        (forward-line (if backup -1 1))))

    (define-command (bookmark-bmenu-backup-unmark)
      "Move up and cancel all requested operations on bookmark on line above."
      (interactive '())
      (forward-line -1)
      (bookmark-bmenu-ensure-position)
      (bookmark-bmenu-unmark)
      (forward-line -1)
      (bookmark-bmenu-ensure-position))

    (define-command (bookmark-bmenu-unmark-all)
      "Cancel all requested operations on all listed bookmarks."
      (interactive '())
      (save-excursion
        (goto-char (point-min))
        (bookmark-bmenu-ensure-position)
        (while-e (not (eobp))
          (tabulated-list-put-tag " " #t))))

    (define-command (bookmark-bmenu-delete)
      "Mark bookmark on this line to be deleted."
      (interactive '())
      (bookmark-bmenu-ensure-position)
      (tabulated-list-put-tag "D" #t))

    (define-command (bookmark-bmenu-delete-backwards)
      "Mark bookmark on this line to be deleted, then move up one line."
      (interactive '())
      (bookmark-bmenu-delete)
      (forward-line -2))

    (define-command (bookmark-bmenu-delete-all)
      "Mark all listed bookmarks as to be deleted."
      (interactive '())
      (save-excursion
        (goto-char (point-min))
        (bookmark-bmenu-ensure-position)
        (while-e (not (eobp))
          (tabulated-list-put-tag "D" #t))))

    (define-command (bookmark-bmenu-execute-deletions)
      "Delete bookmarks flagged `D'."
      (interactive '())
      (if (and (*bookmark-menu-confirm-deletion*)
               (not (yes-or-no-p "Delete selected bookmarks? ")))
          (message "Bookmarks not deleted.")
          (let ((reporter (make-progress-reporter "Deleting bookmarks..."))
                (o-point (point))
                (o-str (save-excursion
                         (beginning-of-line)
                         ;; Emacs's `unless' answers nil when the test
                         ;; holds; Scheme's answers the unspecified value,
                         ;; which is true - say #f out loud.
                         (if (char=? (following-char) #\D)
                             #f
                             (buffer-substring-no-properties
                              (point)
                              (begin (end-of-line) (point))))))
                (o-col (current-column)))
            (goto-char (point-min))
            (while-e (re-search-forward "^D" (point-max) #t)
              (bookmark-delete (bookmark-bmenu-bookmark) #t)) ; BATCH arg
            (bookmark-bmenu-list)
            (if o-str
                (begin
                  (goto-char (point-min))
                  (search-forward o-str)
                  (beginning-of-line)
                  (forward-char o-col))
                (goto-char o-point))
            (beginning-of-line)
            (progress-reporter-done reporter))))

    (define-command (bookmark-bmenu-rename)
      "Rename bookmark on current line.  Prompts for a new name."
      (interactive '())
      (let ((bmrk (bookmark-bmenu-bookmark))
            (thispoint (point)))
        (bookmark-rename bmrk)
        (goto-char thispoint)))

    (define-command (bookmark-bmenu-locate)
      "Display the location of the bookmark for this line."
      (interactive '())
      (let ((bmrk (bookmark-bmenu-bookmark)))
        (message "%s" (bookmark-location bmrk))))

    (define-command (bookmark-bmenu-relocate)
      "Change the absolute file name of the bookmark on the current line."
      (interactive '())
      (let ((bmrk (bookmark-bmenu-bookmark))
            (thispoint (point)))
        (bookmark-relocate bmrk)
        (goto-char thispoint)))

    (define (bookmark-bmenu-filter-alist-by-regexp regexp)
      "Filter `bookmark-alist' with bookmarks matching REGEXP and rebuild list."
      ;; Emacs `let`-binds `bookmark-alist'; a plain variable cannot be
      ;; shadowed, so the binding is save/set/restore.
      (let ((saved bookmark-alist))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (set! bookmark-alist
                  (seq-filter (lambda (i) (string-match regexp (car i)))
                              bookmark-alist))
            (bookmark-bmenu-list))
          (lambda () (set! bookmark-alist saved)))))

    (define-command (bookmark-bmenu-search)
      "Incremental search of bookmarks, hiding the non-matches as we go."
      (interactive '())
      (let ((bmk (bookmark-bmenu-bookmark))
            (timer #f))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (minibuffer-with-setup-hook
             (lambda ()
               (set! timer
                     (run-with-idle-timer
                      (*bookmark-search-delay*) 'repeat
                      (lambda (buf)
                        (with-current-buffer buf
                          (bookmark-bmenu-filter-alist-by-regexp
                           (minibuffer-contents))))
                      (current-buffer))))
             (lambda ()
               (read-from-minibuffer "Pattern: ")
               (when timer (cancel-timer timer) (set! timer #f)))))
          (lambda ()
            (when timer ;; Signaled an error or a `quit'.
              (cancel-timer timer)
              (bookmark-bmenu-list)
              (bookmark-bmenu-goto-bookmark bmk))))))

    (define (bookmark-bmenu-goto-bookmark name)
      "Move point to bookmark with name NAME."
      (goto-char (point-min))
      (while-e (not (or (equal? name (bookmark-bmenu-bookmark))
                        (eobp)))
        (forward-line 1))
      (forward-line 0))

    ;;----------------------------------------------------------------
    ;; Menu bar stuff - `bookmark.el:2530-2632'
    ;;----------------------------------------------------------------

    (define (bookmark-menu-popup-paned-menu event name entries)
      "Pop up multi-paned menu at EVENT, return string chosen from ENTRIES."
      (let ((f-height (quotient (frame-height (*current-frame*)) 2))
            (pane-list '())
            (iter 0))
        (while-e (pair? entries)
          (let ((lst '())
                (count 0))
            (while-e (and (< count f-height) (pair? entries))
              (let ((str (car entries)))
                (set! lst (cons (cons
                                 (if (> (%length str) (*bookmark-menu-length*))
                                     (substring str 0 (*bookmark-menu-length*))
                                     str)
                                 str)
                                lst))
                (set! entries (cdr entries))
                (set! count (+ 1 count))))
            (set! iter (+ 1 iter))
            (set! pane-list
                  (cons (cons
                         (format "-*- %s (%d) -*-" name iter)
                         (nreverse lst))
                        pane-list))))
        (x-popup-menu event (cons (concat "-*- " name " -*-")
                                  (nreverse pane-list)))))

    (define menu-bar-bookmark-map
      (let ((map (make-sparse-keymap "Bookmark functions")))
        (define-key map (vector 'load)
          '(menu-item "Load a Bookmark File..." bookmark-load
                      :help "Load bookmarks from a bookmark file)"))
        (define-key map (vector 'write)
          '(menu-item "Save Bookmarks As..." bookmark-write
                      :help "Write bookmarks to a file"))
        (define-key map (vector 'save)
          '(menu-item "Save Bookmarks" bookmark-save
                      :help "Save currently defined bookmarks"))
        (define-key map (vector 'edit)
          '(menu-item "Edit Bookmark List" bookmark-bmenu-list
                      :help "Display a list of existing bookmarks"))
        (define-key map (vector 'delete)
          '(menu-item "Delete Bookmark..." bookmark-delete
                      :help "Delete a bookmark from the bookmark list"))
        (define-key map (vector 'delete-all)
          '(menu-item "Delete all Bookmarks..." bookmark-delete-all
                      :help "Delete all bookmarks from the bookmark list"))
        (define-key map (vector 'rename)
          '(menu-item "Rename Bookmark..." bookmark-rename
                      :help "Change the name of a bookmark"))
        (define-key map (vector 'locate)
          '(menu-item "Insert Location..." bookmark-locate
                      :help "Insert the name of the file associated with a bookmark"))
        (define-key map (vector 'insert)
          '(menu-item "Insert Contents..." bookmark-insert
                      :help "Insert the text of the file pointed to by a bookmark"))
        (define-key map (vector 'set)
          '(menu-item "Set Bookmark..." bookmark-set
                      :help "Set a bookmark named inside a file."))
        (define-key map (vector 'jump)
          '(menu-item "Jump to Bookmark..." bookmark-jump
                      :help "Jump to a bookmark (a point in some file)"))
        map))

    (define-alias menu-bar-bookmark-map menu-bar-bookmark-map)

    ;; Make bookmarks appear toward the right side of the menu.
    (unless (memq 'bookmark *menu-bar-final-items*)
      (set!*menu-bar-final-items* (cons 'bookmark *menu-bar-final-items*)))

    ;;----------------------------------------------------------------
    ;; Load and exit hooks - `bookmark.el:2624-2655'
    ;;----------------------------------------------------------------

    (define bookmark-load-hook (make-parameter '()))
    (define bookmark-exit-hook (make-parameter '()))

    (define (bookmark-exit-hook-internal)
      "Save bookmark state, if necessary, at Emacs exit time."
      (run-hooks bookmark-exit-hook)
      (and (bookmark-time-to-save-p #t)
           (bookmark-save)))

    (unless noninteractive
      (add-hook *kill-emacs-hook* bookmark-exit-hook-internal))

    (define (bookmark-unload-function)
      "Unload the Bookmark library."
      (when (*bookmark-save-flag*) (bookmark-save))
      ;; continue standard unloading
      #f)

    (run-hooks bookmark-load-hook)

    ;;----------------------------------------------------------------
    ;; Obsolete - `bookmark.el:2653-2656'
    ;;----------------------------------------------------------------

    (define-obsolete-function-alias bookmark-send-edited-annotation
      bookmark-edit-annotation-confirm "29.1")

    ))
