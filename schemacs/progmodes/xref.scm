(define-library (schemacs progmodes xref)
  ;; GNU Emacs's `lisp/progmodes/xref.el' (version 1.8.0): the
  ;; location types and generics, the xref history, the xref buffer,
  ;; the match collection pipeline (`xref-matches-in-files') and
  ;; `xref-show-xrefs'.  This is the tranche `project.el`'s
  ;; `project-find-regexp' and `project-or-external-find-regexp` need;
  ;; the rest of xref.el is listed under **not carried** below.
  ;;
  ;; **Project seams.**  Emacs's xref.el `(require 'project)', while
  ;; project.el reaches xref lazily.  This tree imports one library at
  ;; a time and would get a cycle (project already imports xref for
  ;; `xref--find-ignores-arguments'), so xref's calls to the project
  ;; API go through parameter seams which project.scm installs at the
  ;; end of its library as it loads:
  ;;
  ;;   *xref--project-current-function*
  ;;   *xref--project-root-function*
  ;;   *xref--project-roots-function*
  ;;   *xref--project-combine-directories-function*
  ;;   *xref--project-external-roots-function*
  ;;   *xref--project-ignores-function*
  ;;
  ;; A session that loads xref without project (or a test that does
  ;; not parameterize the seam) has to install them itself before a
  ;; call that reaches the project API (`xref--analyze', the match
  ;; commands).
  ;;
  ;; **Representation departures**:
  ;;   * `cl-defstruct` structs are EIEIO classes (the tree's eieio
  ;;     shim) with the same constructor/accessor names; `cl-struct`
  ;;     pcase patterns become accessor `let`s.
  ;;   * `xref-current-item` is the parameter `*xref-current-item*`;
  ;;     options are starred `define-custom` parameters and `let`-bound
  ;;     variables are parameters (`*xref--last-file-buffer*`,
  ;;     `*xref--hits-remote-id*`, `*xref--hits-file-prefix*`).  The
  ;;     `xref--history` variable is a plain definition - it is only
  ;;     set, not let-bound.  `xref-after-jump-hook`'s default is a
  ;;     wrapper around `(recenter #f)` because `recenter` here takes
  ;;     its ARG required; `xref-history-storage`'s `define-custom` is
  ;;     placed after `xref-global-history` because it evaluates its
  ;;     standard procedure at declaration time.
  ;;   * the `defvar-local`s of the xref buffer (`xref-num-matches-found`,
  ;;     `xref--original-window-intent`, `xref--original-window`,
  ;;     `xref--fetcher`, `xref--temp-buffer-file-name`) are a parameter
  ;;     plus a buffer-local slot behind an accessor pair.
  ;;   * `xref--show-xref-buffer` writes `default-directory` directly
  ;;     (instead of the delayed timer), `xref--show-common-initialize`
  ;;     disables undo with `buffer-disable-undo` (no `buffer-undo-list`
  ;;     binding) and the mode is a real `define-derived-mode`; the
  ;;     display-buffer action functions are registered with
  ;;     `(schemacs window)` as the library loads.
  ;;   * `xref--alistify` compares group keys with `equal?` (Emacs's
  ;;     equal hash table); `xref--regexp-syntax-dependent-p`'s rx
  ;;     character literals are Scheme characters, and its result is a
  ;;     position or `#f` as Emacs's `string-match-p`; `xref--find-file-buffer`
  ;;     and `xref--apply-truncation` use explicit Emacs-nil tests.
  ;;   * match collection is carried both ways: `xref-matches-in-files`
  ;;     (grep/ripgrep/ugrep templates) and `xref-matches-in-directory`
  ;;     (the `find` + `grep` template).  `xref-references-in-directory`
  ;;     and its grep implementation are carried; the semantic
  ;;     implementation is a signalling placeholder and the default of
  ;;     `xref-references-in-directory-function` is the grep one (a
  ;;     departure from Emacs, which defaults to semantic).
  ;;
  ;; **Not carried** from xref.el: `xref-etags-mode`, the backend
  ;; finder's default etags backend (`etags--xref-backend` is not
  ;; ported), and `xref-references-in-directory-semantic` (signals:
  ;; semantic is not ported; `xref-references-in-directory-function`
  ;; defaults to the grep implementation instead of Emacs's semantic
  ;; one).  The pulse highlight is carried through `(schemacs pulse)`,
  ;; loaded on demand by `xref-pulse-momentarily` as Emacs's autoload
  ;; would; `xref-current-item` is declared before the hooks that name
  ;; the pulse function, a small placement departure from Emacs.

  ;; **Commands.**  The command surface is ported (`xref-find-definitions`,
  ;; its other-window/other-frame variants, `xref-find-references`,
  ;; `xref-find-apropos`, `xref-find-by-kind`, the mouse commands and
  ;; `xref-mouse-mode`).  There is no function obarray, so
  ;; `xref--create-fetcher` dispatches the four backend method names by a
  ;; `case` on the method symbol rather than `intern`-ing
  ;; `"xref-backend-NAME"`; `xref--prompt-p` compares this-command after
  ;; resolving a command record/procedure to its name symbol.  The
  ;; keybindings are flat in `*default-keymap*` (the tree has no
  ;; `esc-map`/`goto-map`/`ctl-x-4-map` objects).
  ;;
  ;; **Query replace and display alternatives.**  `xref-query-replace-in-results`
  ;; (`r` in the xref buffer), `xref-find-references-and-replace`,
  ;; `xref--buf-pairs-iterator`, `xref--outdated-p` and `xref--query-replace-1`
  ;; are carried; so are `xref-show-definitions-buffer-at-bottom`,
  ;; `xref-show-definitions-completing-read`, `xref-select-and-show-xref`,
  ;; the `xref-revert-buffer` alias and the xref mode's imenu/add-log hooks.
  ;; `xref--query-replace-1` binds `*query-replace-lazy-highlight*`,
  ;; `*isearch-filter-predicate*` and `*replace-re-search-function*` by
  ;; `parameterize` (Emacs's `let`), and the filter coerces match-data
  ;; markers through `%xref-position` because Scheme comparisons do not
  ;; accept markers.  `xref--buf-pairs-iterator` takes the quoted keywords
  ;; `':next` and `':cleanup` as its action argument.

  (import
    (scheme base)
    (scheme char)
    (only (guile) caddr cadddr cdddr cddddr string-join resolve-module module-ref)
    (only (scheme cxr) cadar)
    (only (oop goops) slot-ref)
    (only (schemacs custom) define-custom defgroup custom--standard-value)
    (only (schemacs core eieio) defclass cl-defgeneric cl-defmethod)
    (only (schemacs core derived) define-derived-mode derived-mode-p)
    (only (schemacs eval) funcall)
    (only (schemacs core cl-macs) cl-assert)
    (only (schemacs core syntax-macros) when-e unless-e while-e dolist dotimes)
    (only (schemacs core rx) rx)
    (only (schemacs core text-property-search)
          text-property-search-forward text-property-search-backward
          prop-match-beginning prop-match-end prop-match-value)
    (only (schemacs core warnings) display-warning)
    (only (schemacs subr)
          user-error run-hooks add-hook remove-hook kbd
          string-prefix-p string-suffix-p assoc-default
          run-hook-with-args-until-success replace-regexp-in-string
          with-temp-buffer with-silent-modifications run-mode-hooks
          apply-partially ignore-errors ignore
          *substitute-command-keys-function*
          error-message-string shell-quote-argument condition-case
          split-string)
    (only (schemacs core byte-run) define-obsolete-function-alias)
    (only (schemacs thingatpt) thing-at-point)
    (only (schemacs intervals) plist-member)
    (only (schemacs indent) back-to-indentation)
    (only (schemacs data) functionp stringp symbolp /=)
    (only (schemacs fns)
          mapcar mapcan mapconcat concat nth nthcdr elt string< string-equal
          string-search sort make-hash-table gethash puthash
          line-number-at-pos identity nconc substring-no-properties plist-get)
    (only (schemacs buffer)
          current-buffer set-buffer get-buffer get-buffer-create
          generate-new-buffer with-current-buffer buffer-live-p
          buffer-file-name set!buffer-file-name buffer-name set-buffer-local-value!
          buffer-local-value local-variable-p buffer-modified-p default-directory
          set!buffer-default-directory erase-buffer
          set!buffer-read-only *inhibit-read-only*
          use-local-map set-buffer-modified-p set!major-mode set!mode-name
          *inhibit-modification-hooks* *case-fold-search*)
    (only (schemacs insdel) *before-change-functions* *after-change-functions*)
    (only (schemacs editfns)
          point point-min point-max goto-char save-excursion
          forward-line line-beginning-position line-end-position
          pos-bol pos-eol buffer-substring
          buffer-substring-no-properties insert propertize format
          format-message message bobp eobp bolp eolp widen save-restriction
          point-marker *inhibit-message*)
    (only (schemacs marker)
          make-marker copy-marker move-marker marker-position
          marker-buffer markerp set-marker)
    (only (schemacs textprop)
          get-text-property get-char-property put-text-property
          add-text-properties remove-text-properties
          add-face-text-property text-properties-at
          next-single-char-property-change
          previous-single-char-property-change
          next-single-property-change previous-single-property-change)
    (only (schemacs intervals) get put)
    (only (schemacs search)
          string-match string-match-p re-search-forward search-forward
          looking-at replace-match regexp-quote match-beginning match-end
          match-string)
    (only (schemacs files)
          file-local-name file-name-unquote file-name-quoted-p
          find-file-noselect insert-file-contents get-file-buffer
          make-temp-file write-region delete-file set-auto-mode
          kill-buffer revert-buffer *revert-buffer-restore-functions*)
    (only (schemacs fileio) verify-visited-file-modtime file-name-as-directory
          file-name-absolute-p expand-file-name file-name-directory
          file-name-nondirectory directory-file-name directory-name-p)
    (only (schemacs xdisp) file-remote-p overlay-arrow-position
          fit-window-to-buffer force-mode-line-update)
    (only (schemacs window)
          display-buffer pop-to-buffer pop-up-frames switch-to-buffer
          quit-window get-buffer-window
          save-window-excursion save-selected-window
          with-selected-window register-display-buffer-action!)
    (only (schemacs frame)
          selected-frame window-frame select-frame-set-input-focus
          selected-window recenter window-parameter set-window-parameter
          window-buffer window-live-p select-window
          set-window-dedicated-p window-dedicated-p *post-command-hook*
          set-window-point window-height window-total-height)
    (only (schemacs simple)
          special-mode push-mark region-active-p next-error-found
          next-error-last-buffer *this-command* forward-char
          add-to-invisibility-spec buffer-disable-undo buffer-enable-undo
          widen-automatically
          next-error-function set!next-error-function)
    (only (schemacs minibuffer)
          completing-read format-prompt complete-with-action
          read-from-minibuffer make<history> history-entries set!history-entries)
    (only (schemacs minibuf) try-completion
          *read-buffer-completion-ignore-case* *completion-ignore-case*)
    (only (schemacs keymap) make-sparse-keymap define-key set-keymap-parent
          *default-keymap*)
    (only (schemacs command) define-command define-alias current-prefix-arg
          command-type? command-name command-record-of)
    (only (schemacs dispnew) noninteractive)
    (only (schemacs process) process-file process-file-shell-command)
    (only (schemacs callproc)
          call-process-region shell-file-name shell-command-switch)
    (only (schemacs progmodes grep)
          grep-expand-template grep-regexp-alist *grep-highlight-matches*
          *grep-find-template* grep-compute-defaults *find-name-arg*)
    (only (schemacs syntax) syntax-propertize syntax-ppss-flush-cache)
    (only (schemacs files-x) with-connection-local-variables)
    (only (schemacs faces) defface)
    (only (schemacs env) *process-environment*)
    (only (schemacs core rmc) read-multiple-choice)
    (only (schemacs core cl-seq) cl-find)
    (only (schemacs core easy-mmode)
          define-minor-mode define-globalized-minor-mode)
    (only (schemacs apropos) apropos-parse-pattern)
    (only (schemacs mouse) mouse-set-point)
    (only (schemacs replace)
          read-regexp query-replace-read-args perform-replace
          *multi-query-replace-map* *query-replace-read-from-default*
          *query-replace-lazy-highlight* *replace-re-search-function*
          occur-after-change-function)
    (only (schemacs isearch) *isearch-filter-predicate*)
    (only (schemacs imenu)
          set!imenu-prev-index-position-function
          set!imenu-extract-index-name-function)
    (only (schemacs vc add-log) set!add-log-current-defun-function))

  (export
   *xref-file-name-display*
   *xref-backend-functions*
   xref-file-location xref-make-file-location
   xref-file-location-file xref-file-location-line xref-file-location-column
   xref-buffer-location xref-make-buffer-location
   xref-buffer-location-buffer xref-buffer-location-position
   xref-bogus-location xref-make-bogus-location
   xref-bogus-location-message
   xref-location-marker xref-location-group xref-location-line
   xref-match-length
   xref-make xref-make-match
   xref-item-summary xref-item-location
   xref-match-item-summary xref-match-item-location xref-match-item-length
   xref-find-backend
   xref-backend-definitions xref-backend-references xref-backend-apropos
   xref-backend-identifier-at-point
   xref-backend-identifier-completion-table
   xref-backend-identifier-completion-predicate
   xref-backend-identifier-completion-ignore-case
   xref-backend-xref-kinds xref-backend-xrefs-by-kind
   xref--alistify xref--insert-propertized xref--search-property
   xref--history xref-global-history xref-window-local-history
   xref-push-marker-stack *xref--project-current-function*
   *xref--project-root-function* *xref--project-roots-function*
   *xref--project-combine-directories-function*
   *xref--project-external-roots-function*
   *xref--project-ignores-function*
   *xref-history-storage*
   *xref-current-item*
   *xref-after-jump-hook*
   *xref-after-return-hook*
   *xref-after-update-hook*
   *xref-auto-jump-to-first-definition* *xref-auto-jump-to-first-xref*
   *xref-prompt-for-identifier*
   xref-buffer-name *xref-truncation-width*
   xref--xref-buffer-mode xref--xref-buffer-mode-map
   xref--xref-buffer-mode-hook
   xref--transient-buffer-mode xref--transient-buffer-mode-map
   xref--transient-buffer-mode-hook
   xref-next-line xref-prev-line xref-next-group xref-prev-group
   xref-show-location-at-point xref-goto-xref xref-quit-and-goto-xref
   xref--item-at-point xref--set-arrow xref--show-location
   xref--show-xref-buffer xref-show-definitions-buffer
   xref-show-xrefs xref--show-xrefs
   *xref-show-xrefs-function* *xref-show-definitions-function*
   xref-show-definitions-buffer-at-bottom
   xref-show-definitions-completing-read xref--completing-read-group
   xref-select-and-show-xref xref-revert-buffer
   xref-edit--prepare-buffer-done xref-edit-mode-map xref-edit-mode-hook
   xref-edit-mode xref-change-to-xref-edit-mode xref-edit-save-changes
   xref-edit--before-change-function
   xref--add-log-current-defun xref--imenu-prev-index-position
   xref--imenu-extract-index-name xref-revert-buffer-restore-point
   xref--read-identifier-history xref--read-pattern-history
   xref--prompt-p xref-read-identifier
   xref--find-xrefs xref--find-definitions xref--create-fetcher
   xref--not-found-error
   xref-find-definitions xref-find-definitions-other-window
   xref-find-definitions-other-frame xref--read-kind xref-find-by-kind
   xref-find-references xref-find-definitions-at-mouse
   xref-find-references-at-mouse xref-mouse-mode-map xref-mouse-mode
   xref-query-replace-in-results xref--buf-pairs-iterator
   xref--outdated-p xref--query-replace-1
   xref-find-references-and-replace
   xref-mouse-mode-variable set!xref-mouse-mode-variable!
   global-xref-mouse-mode global-xref-mouse-mode-variable
   set!global-xref-mouse-mode-variable!
   xref-find-apropos xref-apropos-regexp
   xref-matches-in-files xref-matches-in-directory
   xref-references-in-directory xref-references-in-directory-grep
   xref-references-in-directory-semantic
   *xref-references-in-directory-function* xref--find-ignores-arguments
   xref--regexp-to-extended xref--regexp-syntax-dependent-p
   xref--parse-hits xref--sort-hits xref--convert-hits
   xref--collect-matches xref--collect-matches-1 xref--find-file-buffer
   xref--process-file-region
   xref--goto-char xref--goto-location xref-pop-to-location
   xref-go-back xref-go-forward xref-pulse-momentarily
   xref-clear-marker-stack xref-marker-stack-empty-p
   xref-forward-history-empty-p
   *xref--last-file-buffer* *xref--temp-buffer-file-name*
   *xref--hits-remote-id* *xref--hits-file-prefix*)

  (begin

    (defgroup xref ()
      "Cross-referencing commands."
      :version "25.1"
      :group 'tools)

    ;;----------------------------------------------------------------
    ;; Project seams (see the header)
    ;;----------------------------------------------------------------

    (define *xref--project-current-function* (make-parameter #f))
    (define *xref--project-root-function* (make-parameter #f))
    (define *xref--project-roots-function* (make-parameter #f))
    (define *xref--project-combine-directories-function* (make-parameter #f))
    (define *xref--project-external-roots-function* (make-parameter #f))
    (define *xref--project-ignores-function* (make-parameter #f))

    (define (%xref-project-current . args)
      (let ((f (*xref--project-current-function*)))
        (unless f (error "project-current has not been installed in xref"))
        (apply f args)))

    (define (%xref-project-root project)
      (if (*xref--project-root-function*)
          ((*xref--project-root-function*) project)
          (car ((*xref--project-roots-function*) project))))

    (define (%xref-project-roots project)
      ((*xref--project-roots-function*) project))

    (define (%xref-project-combine-directories . args)
      (apply (*xref--project-combine-directories-function*) args))

    (define (%xref-project-external-roots project)
      ((*xref--project-external-roots-function*) project))

    (define (%xref-project-ignores project dir)
      ((*xref--project-ignores-function*) project dir))

    ;;----------------------------------------------------------------
    ;; Locations
    ;;----------------------------------------------------------------

    (cl-defgeneric xref-location-marker (location)
      "Return the marker for LOCATION.")

    (cl-defgeneric xref-location-group (location)
      "Return a string used to group a set of locations.")

    (cl-defgeneric xref-location-line (_location)
      "Return the line number corresponding to the location."
      #f)

    (cl-defgeneric xref-match-length (_item)
      "Return the length of the match."
      #f)

    (define-custom *xref-file-name-display* 'project-relative
      "Style of file name display in *xref* buffers.

If the value is the symbol `abs', show the file names in their
full absolute form.

If `nondirectory', show only the nondirectory (a.k.a. \"base name\")
part of the file name.

If `project-relative', the default, show only the file name
relative to the current project root.  If there is no current
project, or if the file resides outside of its root, show that
particular file name in its full absolute form."
      :type '(choice (const :tag "absolute file name" abs)
                     (const :tag "nondirectory file name" nondirectory)
                     (const :tag "relative to project root" project-relative))
      :version "27.1")

    ;; `xref-file-location' is `cl-defstruct'; the tree's `cl-defstruct'
    ;; does not carry records or `:include', so the three types are
    ;; EIEIO classes with the same constructor, accessor and predicate
    ;; names.
    (defclass xref-file-location ()
      ((file :initarg :file :initform #f)
       (line :initarg :line :initform #f)
       (column :initarg :column :initform #f)))
    (define (xref-make-file-location file line column)
      (xref-file-location ':file file ':line line ':column column))
    (define (xref-file-location-file l) (slot-ref l 'file))
    (define (xref-file-location-line l) (slot-ref l 'line))
    (define (xref-file-location-column l) (slot-ref l 'column))

    (cl-defmethod xref-location-group ((l xref-file-location))
      (xref-file-location-file l))
    (cl-defmethod xref-location-line ((l xref-file-location))
      (xref-file-location-line l))
    (cl-defmethod xref-location-marker ((l xref-file-location))
      (let* ((file (xref-file-location-file l))
             (line (xref-file-location-line l))
             (column (xref-file-location-column l)))
        (with-current-buffer (find-file-noselect file)
          (save-restriction
            (widen)
            (save-excursion
              (goto-char (point-min))
              (ignore-errors
                (forward-line (- line 1))
                (forward-char column))
              (point-marker))))))

    (defclass xref-buffer-location ()
      ((buffer :initarg :buffer :initform #f)
       (position :initarg :position :initform #f)))
    (define (xref-make-buffer-location buffer position)
      (xref-buffer-location ':buffer buffer ':position position))
    (define (xref-buffer-location-buffer l) (slot-ref l 'buffer))
    (define (xref-buffer-location-position l) (slot-ref l 'position))

    (cl-defmethod xref-location-marker ((l xref-buffer-location))
      (let ((m (make-marker)))
        (move-marker m (xref-buffer-location-position l)
                     (xref-buffer-location-buffer l))
        m))
    (cl-defmethod xref-location-line ((l xref-buffer-location))
      (with-current-buffer (xref-buffer-location-buffer l)
        (line-number-at-pos (xref-buffer-location-position l))))
    (cl-defmethod xref-location-group ((l xref-buffer-location))
      (let ((buffer (xref-buffer-location-buffer l)))
        (or (buffer-file-name buffer)
            (format "(buffer %s)" (buffer-name buffer)))))

    (defclass xref-bogus-location ()
      ((message :initarg :message :initform #f)))
    (define (xref-make-bogus-location message)
      (xref-bogus-location ':message message))
    (define (xref-bogus-location-message l) (slot-ref l 'message))
    (cl-defmethod xref-location-marker ((l xref-bogus-location))
      (user-error "%s" (xref-bogus-location-message l)))
    (cl-defmethod xref-location-group ((_ xref-bogus-location)) "(No location)")

    (defclass xref-item ()
      ((summary :initarg :summary :initform #f)
       (location :initarg :location :initform #f)))
    (define (xref-make summary location)
      (xref-item ':summary summary ':location location))
    (define (xref-item-summary item) (slot-ref item 'summary))
    (define (xref-item-location item) (slot-ref item 'location))

    (defclass xref-match-item (xref-item)
      ((length :initarg :length :initform #f)))
    (define (xref-make-match summary location length)
      (xref-match-item ':summary summary ':location location
                       ':length length))
    (define (xref-match-item-summary item) (slot-ref item 'summary))
    (define (xref-match-item-location item) (slot-ref item 'location))
    (define (xref-match-item-length item) (slot-ref item 'length))
    (cl-defmethod xref-match-length ((item xref-match-item))
      "Return the length of the match."
      (xref-match-item-length item))

    ;;----------------------------------------------------------------
    ;; API
    ;;----------------------------------------------------------------

    (define *xref-backend-functions* (make-parameter '()))
    ;; ^ the special hook; `etags--xref-backend' is not ported, so no
    ;; default entry is added here.

    (define (xref-find-backend)
      (run-hook-with-args-until-success *xref-backend-functions*))

    (cl-defgeneric xref-backend-definitions (_backend _identifier)
      "Find definitions of IDENTIFIER."
      (xref--no-backend-available))
    (cl-defgeneric xref-backend-references (_backend identifier)
      "Find references of IDENTIFIER."
      (xref--no-backend-available))
    (cl-defgeneric xref-backend-apropos (_backend _pattern)
      "Find all symbols that match PATTERN string."
      (xref--no-backend-available))
    (cl-defgeneric xref-backend-identifier-at-point (_backend)
      "Return the relevant identifier at point."
      (let ((thing (thing-at-point 'symbol)))
        (and thing (substring-no-properties thing))))
    (cl-defgeneric xref-backend-identifier-completion-table (_backend)
      "Return the completion table for identifiers."
      #f)
    (cl-defgeneric xref-backend-identifier-completion-predicate
        (_backend &optional _kind)
      "Return the predicate for filtering candidates in identifier completion."
      #f)
    (cl-defgeneric xref-backend-identifier-completion-ignore-case (_backend)
      "Return t if case is not significant in identifier completion."
      (*read-buffer-completion-ignore-case*))
    (cl-defgeneric xref-backend-xref-kinds (backend)
      "Return list of descriptors for xref kinds supported by BACKEND."
      (if backend
          (user-error "Xref kinds not supported by the backend")
          (xref--no-backend-available)))
    (cl-defgeneric xref-backend-xrefs-by-kind (_backend _identifier _kind)
      "Return xrefs of KIND for IDENTIFIER."
      #f)

    ;;----------------------------------------------------------------
    ;; misc utilities
    ;;----------------------------------------------------------------

    (define (xref--alistify items key)
      ;; GNU Emacs's `xref--alistify`; the parameter is ITEMS because
      ;; `list` names the constructor in a Lisp-1.  Emacs's hash table
      ;; uses `equal`, so a string group key is compared by content.
      "Partition the elements of LIST into an alist.
KEY extracts the key from an element."
      (let loop ((rest items) (keys '()) (groups '()))
        (if (null? rest)
            (map (lambda (k)
                   (let ((entry (assoc k groups)))
                     (cons k (reverse (cdr entry)))))
                 (reverse keys))
            (let* ((e (car rest))
                   (k (key e))
                   (entry (assoc k groups)))
              (if entry
                  (loop (cdr rest) keys
                        (map (lambda (g)
                               (if (equal? (car g) k)
                                   (cons k (cons e (cdr g)))
                                   g))
                             groups))
                  (loop (cdr rest) (cons k keys)
                        (cons (cons k (list e)) groups)))))))

    (define (%xref-nil? x)
      ;; GNU Emacs's nil is two objects here: #f and '().
      (or (not x) (null? x)))

    (define (xref--no-backend-available)
      (user-error
       "No Xref backend.  Try `M-x eglot', `M-x visit-tags-table', or `M-x etags-regen-mode'."))

    (define (xref--insert-propertized props . strings)
      "Insert STRINGS with text properties PROPS."
      (let ((start (point)))
        (for-each insert strings)
        (add-text-properties start (point) props)))

    (define (xref--search-property property . rest)
      "Search the next text range where text property PROPERTY is non-nil.
Return the value of PROPERTY.  If BACKWARD is non-nil, search
backward."
      (let* ((backward (and (pair? rest) (car rest)))
             (next (if backward
                       previous-single-char-property-change
                       next-single-char-property-change))
             (start (point))
             (value #f))
        (while-e (begin
                   (goto-char (next (point) property))
                   (not (or (and (memq (get-char-property (point) 'invisible)
                                       '(ellipsis #f))
                                 (begin
                                   (set! value (get-text-property (point) property))
                                   value))
                            (eobp)
                            (bobp))))
          #f)
        (if value value (begin (goto-char start) #f))))

    ;;----------------------------------------------------------------
    ;; History
    ;;----------------------------------------------------------------

    (define-custom *xref-prompt-for-identifier*
      '(not xref-find-definitions xref-find-definitions-other-window
            xref-find-definitions-other-frame xref-find-by-kind)
      "If non-nil, prompt for the identifier to find.

When t, always prompt for the identifier name.

When nil, prompt only when there's no value at point we can use,
or when the command has been called with the prefix argument.

Otherwise, it's a list of xref commands which will always prompt,
with the identifier at point, if any, used as the default.
If the list starts with `not', the meaning of the rest of the
elements is negated: these commands will NOT prompt."
      :type '(choice (const :tag "Always prompt for identifier" t)
                     (const :tag "Prompt if no identifier at point" nil)
                     (set :menu-tag "Prompt according to command"
                          :tag "Prompt according to command"
                          :value (not)
                          (const :tag "Except for commands listed below" not)
                          (repeat :inline t (symbol :tag "command")))))

    (define *xref-current-item* (make-parameter #f))
    ;; ^ GNU Emacs's `xref-current-item`; a `let`-bound variable there.
    ;; `xref-pulse-momentarily' reads it, and `run-hooks' has no
    ;; `let`-binding for it, so it is a parameter and a caller
    ;; `parameterize`s it around the hook run.

    (define (xref-pulse-momentarily)
      "Highlight the current xref item briefly."
      ;; GNU Emacs's `xref-pulse-momentarily' (`xref.el:635').  The
      ;; pulse library is loaded on demand through `resolve-module`, as
      ;; Emacs reaches it through its autoload, so `pulse-flag` sees the
      ;; frame's colour state at first use rather than before the first
      ;; frame exists.
      ;;--------------------------------------------------------------
      (let ((beg-end
             (save-excursion
               (or (let ((length (xref-match-length (*xref-current-item*))))
                     (and length (cons (point) (+ (point) length))))
                   (begin
                     (back-to-indentation)
                     (if (eolp)
                         (cons (line-beginning-position) (+ (point) 1))
                         (cons (point) (line-end-position))))))))
        ((module-ref (resolve-module '(schemacs pulse))
                     'pulse-momentary-highlight-region)
         (car beg-end) (cdr beg-end) 'next-error)))

    (define-custom *xref-after-jump-hook*
      (list (lambda () (recenter #f)) xref-pulse-momentarily)
      "Functions called after jumping to an xref.
Also see `xref-current-item'."
      :type 'hook)

    (define-custom *xref-after-return-hook*
      (list xref-pulse-momentarily)
      "Functions called after returning to a pre-jump location."
      :type 'hook)

    (define-custom *xref-after-update-hook* '()
      "Functions called after the xref buffer is updated."
      :type 'hook
      :version "28.1"
      :package-version '(xref . "1.0.4"))

    (define-custom *xref-auto-jump-to-first-definition* #f
      "If t, `xref-find-definitions' always jumps to the first result."
      :type '(choice (const :tag "Jump" t)
                     (const :tag "Show" show)
                     (const :tag "Move point only" move)
                     (const :tag "No auto-jump" nil))
      :version "28.1"
      :package-version '(xref . "1.2.0"))

    (define-custom *xref-auto-jump-to-first-xref* #f
      "If t, `xref-find-references' always jumps to the first result."
      :type '(choice (const :tag "Jump" t)
                     (const :tag "Show" show)
                     (const :tag "Move point only" move)
                     (const :tag "No auto-jump" nil))
      :version "28.1"
      :package-version '(xref . "1.2.0"))

    (define-custom *xref-truncation-width* 400
      "The column to visually \"truncate\" each Xref buffer line to."
      :type '(choice
              (integer :tag "Number of columns")
              (const :tag "Disable truncation" nil)))

    (define xref--history (cons '() '()))
    ;; ^ GNU Emacs's `xref--history' (a (BACKWARD . FORWARD) pair).

    (define (xref-global-history . rest)
      "Return the xref history that is global for the current Emacs session.

Override existing value with NEW-VALUE if NEW-VALUE is set."
      (if (and (pair? rest) (car rest))
          (set! xref--history (car rest))
          xref--history))

    (define (xref-window-local-history . rest)
      "Return window-local xref history for the selected window."
      (let ((w (selected-window)))
        (if (and (pair? rest) (car rest))
            (set-window-parameter w 'xref--history (car rest))
            (or (window-parameter w 'xref--history)
                (let ((h (cons '() '())))
                  (set-window-parameter w 'xref--history h)
                  h)))))

    ;; Placed after its default procedure: `define-custom' evaluates its
    ;; standard at declaration, and Emacs's standard is the symbol
    ;; `xref-global-history' (resolved through the function obarray).
    (define-custom *xref-history-storage* xref-global-history
      "Function that returns xref history."
      :type '(radio
              (function-item :tag "Per-window history" xref-window-local-history)
              (function-item :tag "Global history for Emacs session"
                             xref-global-history)
              (function :tag "Other"))
      :version "29.1"
      :package-version '(xref . "1.6.0"))

    (define (xref--get-history)
      (funcall (*xref-history-storage*)))

    (define (xref--push-backward m)
      (let ((history (xref--get-history)))
        (let ((head (car history)))
          (unless (and (pair? head) (equal? m (car head)))
            (set-car! history (cons m head))))))

    (define (xref--push-forward m)
      (let ((history (xref--get-history)))
        (let ((head (cdr history)))
          (unless (and (pair? head) (equal? m (car head)))
            (set-cdr! history (cons m head))))))

    (define (xref-push-marker-stack . rest)
      "Add point M (defaults to `point-marker') to the marker stack."
      (xref--push-backward (if (and (pair? rest) (car rest))
                               (car rest) (point-marker)))
      (let ((history (xref--get-history)))
        (dolist (mk (cdr history))
          (set-marker mk #f #f))
        (set-cdr! history '())))

    (define (xref--switch-to-buffer buf)
      (pop-to-buffer buf '((display-buffer-same-window)
                           (category . xref-jump))))

    (define-command (xref-go-back)
      "Go back to the previous position in xref history."
      (interactive)
      (let ((history (xref--get-history)))
        (if (null? (car history))
            (user-error "At start of xref history")
            (let* ((marker (car (car history))))
              (set-car! history (cdr (car history)))
              (xref--push-forward (point-marker))
              (xref--switch-to-buffer
               (or (marker-buffer marker)
                   (user-error "The marked buffer has been deleted")))
              (goto-char (marker-position marker))
              (set-marker marker #f #f)
              (run-hooks *xref-after-return-hook*)))))

    (define-command (xref-go-forward)
      "Go to the point where a previous \\[xref-go-back] was invoked."
      (interactive)
      (let ((history (xref--get-history)))
        (if (null? (cdr history))
            (user-error "At end of xref history")
            (let* ((marker (car (cdr history))))
              (set-cdr! history (cdr (cdr history)))
              (xref--push-backward (point-marker))
              (xref--switch-to-buffer
               (or (marker-buffer marker)
                   (user-error "The marked buffer has been deleted")))
              (goto-char (marker-position marker))
              (set-marker marker #f #f)
              (run-hooks *xref-after-return-hook*)))))

    (define (xref-clear-marker-stack)
      "Discard all markers from the xref history."
      (let ((history (xref--get-history)))
        (for-each (lambda (l)
                    (for-each (lambda (m) (set-marker m #f #f)) l))
                  (list (car history) (cdr history)))
        (set-car! history '())
        (set-cdr! history '()))
      #f)

    (define (xref-marker-stack-empty-p)
      "Whether the xref back-history is empty."
      (null? (car (xref--get-history))))

    (define (xref-forward-history-empty-p)
      "Whether the xref forward history is empty."
      (null? (cdr (xref--get-history))))

    ;;----------------------------------------------------------------
    ;; Going to a location
    ;;----------------------------------------------------------------

    (define (xref--goto-char pos)
      (let ((pos (if (markerp pos) (marker-position pos) pos)))
        (cond
         ((and (<= (point-min) pos) (<= pos (point-max))) #f)
         (widen-automatically (widen))
         (else (user-error "Position is outside accessible part of buffer")))
        (goto-char pos)))

    (define (xref--goto-location location)
      "Set buffer and point according to LOCATION."
      (let ((marker (xref-location-marker location)))
        (set-buffer (marker-buffer marker))
        (xref--goto-char (marker-position marker))))

    (define (xref-pop-to-location item . rest)
      "Go to the location of ITEM and display the buffer."
      (let ((action (and (pair? rest) (car rest))))
        (let* ((marker (save-excursion
                         (xref-location-marker (xref-item-location item))))
               (buf (marker-buffer marker)))
          (cond
           ((not action) (xref--switch-to-buffer buf))
           ((eq? action 'window) (pop-to-buffer buf #t))
           ((eq? action 'frame)
            (parameterize ((pop-up-frames #t))
              (pop-to-buffer buf #t)))
           (else (error "Invalid action: ~a" action)))
          (xref--goto-char (marker-position marker)))
        (parameterize ((*xref-current-item* item))
          (run-hooks *xref-after-jump-hook*))))

    ;;----------------------------------------------------------------
    ;; Xref buffer
    ;;----------------------------------------------------------------

    (define xref-buffer-name "*xref*")

    (defface 'xref-file-header '((t :inherit compilation-info))
      "Face used to highlight file header in the xref buffer."
      ':version "27.1" ':group 'xref)
    (defface 'xref-line-number '((t :inherit compilation-line-number))
      "Face for displaying line numbers in the xref buffer."
      ':version "27.1" ':group 'xref)
    (defface 'xref-match '((t :inherit match))
      "Face used to highlight matches in the xref buffer."
      ':version "28.1" ':group 'xref)

    (define %xref--num-matches-found 0)
    (define (xref-num-matches-found)
      (let ((b (current-buffer)))
        (if (and b (local-variable-p 'xref-num-matches-found b))
            (buffer-local-value b 'xref-num-matches-found %xref--num-matches-found)
            %xref--num-matches-found)))
    (define (set!xref-num-matches-found v)
      (set-buffer-local-value! (current-buffer) 'xref-num-matches-found v))

    (define xref-num-matches-face 'compilation-info)
    (define xref-mode-line-matches
      (list " ["
            (list ':propertize
                  (list ':eval
                        (lambda () (number->string (xref-num-matches-found))))
                  'face xref-num-matches-face
                  'help-echo "Number of matches so far")
            "]"))

    ;; The `defvar-local`s of the xref buffer: a parameter (the default)
    ;; plus a buffer-local slot behind an accessor pair, as the tree's
    ;; convention for a variable a mode sets with `setq-local`.
    (define *xref--original-window-intent* (make-parameter #f))
    (define (xref--original-window-intent)
      (buffer-local-value (current-buffer) 'xref--original-window-intent
                          (*xref--original-window-intent*)))
    (define (set!xref--original-window-intent value)
      (set-buffer-local-value! (current-buffer) 'xref--original-window-intent
                               value))

    (define *xref--original-window* (make-parameter #f))
    (define (xref--original-window)
      (buffer-local-value (current-buffer) 'xref--original-window
                          (*xref--original-window*)))
    (define (set!xref--original-window value)
      (set-buffer-local-value! (current-buffer) 'xref--original-window value))

    (define *xref--fetcher* (make-parameter #f))
    (define (xref--fetcher)
      (buffer-local-value (current-buffer) 'xref--fetcher
                          (*xref--fetcher*)))
    (define (set!xref--fetcher value)
      (set-buffer-local-value! (current-buffer) 'xref--fetcher value))

    (define *xref-edit--prepare-buffer-done* (make-parameter #f))
    (define (xref-edit--prepare-buffer-done)
      (buffer-local-value (current-buffer) 'xref-edit--prepare-buffer-done
                          (*xref-edit--prepare-buffer-done*)))
    (define (set!xref-edit--prepare-buffer-done value)
      (set-buffer-local-value! (current-buffer)
                               'xref-edit--prepare-buffer-done value))

    (define-syntax %xref-with-dedicated-window
      (syntax-rules ()
        ((_ body ...)
         (let* ((xref-w (get-buffer-window xref-buffer-name))
                (xref-w-dedicated (and xref-w (window-dedicated-p xref-w))))
           (dynamic-wind
             (lambda () (when xref-w (set-window-dedicated-p xref-w 'soft)))
             (lambda () body ...)
             (lambda ()
               (when xref-w
                 (set-window-dedicated-p xref-w xref-w-dedicated))))))))

    (define (xref--show-pos-in-buf pos buf)
      "Goto and display position POS of buffer BUF in a window."
      (let* ((intent (xref--original-window-intent))
             (orig (xref--original-window))
             (action
              (cond ((eq? intent 'frame) #t)
                    ((eq? intent 'window)
                     `((xref--display-buffer-in-other-window)
                       (window . ,orig)))
                    ((and (window-live-p orig)
                          (or (not (window-dedicated-p orig))
                              (eq? (window-buffer orig) buf)))
                     `((xref--display-buffer-in-window)
                       (category . xref-jump)
                       (window . ,orig)))
                    (else `(nil (category . xref-jump))))))
        (parameterize ((pop-up-frames (or (eq? intent 'frame)
                                          (pop-up-frames))))
          (let ((w (display-buffer buf action)))
            (with-selected-window w
              (xref--goto-char pos)
              (run-hooks *xref-after-jump-hook*)
              (selected-window))))))

    (define (xref--display-buffer-in-other-window buffer alist)
      (let ((window (assoc-default 'window alist)))
        (unless window (error "No window"))
        (%xref-with-dedicated-window
         (with-selected-window window
           (display-buffer buffer #t)))))

    (define (xref--display-buffer-in-window buffer alist)
      (let ((window (assoc-default 'window alist)))
        (unless window (error "No window"))
        (with-selected-window window
          (display-buffer buffer '(display-buffer-same-window)))))

    (define (xref--show-location location . rest)
      "Help `xref-show-xref' and `xref-goto-xref' do their job.
Go to LOCATION and if SELECT is non-nil select its window.
If SELECT is `quit', also quit the *xref* window."
      (let ((select (and (pair? rest) (car rest))))
        (condition-case err
            (let* ((marker (xref-location-marker location))
                   (buf (marker-buffer marker))
                   (xref-buffer (current-buffer)))
              (cond
               (select
                (when (eq? select 'quit) (quit-window #f #f))
                (let* ((old-frame (selected-frame))
                       (window (with-current-buffer xref-buffer
                                 (xref--show-pos-in-buf marker buf)))
                       (frame (window-frame window)))
                  ;; If we chose another frame, make sure it gets input
                  ;; focus.
                  (unless (eq? frame old-frame)
                    (select-frame-set-input-focus frame))
                  (select-window window)))
               (else
                (save-selected-window
                  (%xref-with-dedicated-window
                   (xref--show-pos-in-buf marker buf))))))
          (user-error (message "%s" (error-message-string err))))))

    (define (xref--set-arrow)
      "Set the overlay arrow at the line at point."
      (set! overlay-arrow-position
            (set-marker (or overlay-arrow-position (make-marker))
                        (line-beginning-position))))

    (define (xref--item-at-point)
      (get-text-property (if (eolp) (- (point) 1) (point)) 'xref-item))

    (define-command (xref-show-location-at-point)
      "Display the source of xref at point in the appropriate window, if any."
      (interactive)
      (let ((xref (and (xref--item-at-point)))) ; returned value is item
        (when xref
          (parameterize ((*xref-current-item* xref))
            (xref--set-arrow)
            (xref--show-location (xref-item-location xref))))))

    (define-command (xref-next-line-no-show)
      "Move to the next xref but don't display its source."
      (interactive)
      (xref--search-property 'xref-item))

    (define-command (xref-next-line)
      "Move to the next xref and display its source in the appropriate window."
      (interactive)
      (xref-next-line-no-show)
      (xref-show-location-at-point))

    (define-command (xref-prev-line-no-show)
      "Move to the previous xref but don't display its source."
      (interactive)
      (xref--search-property 'xref-item #t))

    (define-command (xref-prev-line)
      "Move to the previous xref and display its source in the appropriate window."
      (interactive)
      (xref-prev-line-no-show)
      (xref-show-location-at-point))

    (define-command (xref-next-group)
      "Move to the first item of the next xref group and display its source."
      (interactive)
      (xref--search-property 'xref-group)
      (xref--search-property 'xref-item)
      (xref-show-location-at-point))

    (define-command (xref-prev-group)
      "Move to the first item of the previous xref group and display its source."
      (interactive)
      (unless (plist-member (text-properties-at (point)) 'xref-group)
        (xref--search-property 'xref-group #t))
      (xref--search-property 'xref-group #t)
      (xref--search-property 'xref-item)
      (xref-show-location-at-point))

    (define-command (xref-goto-xref . rest)
      "Jump to the xref on the current line and select its window.
If QUIT is non-nil (interactively, with prefix argument), also
quit the *xref* buffer."
      (interactive (list (current-prefix-arg)))
      (let* ((quit (and (pair? rest) (car rest)))
             (buffer (current-buffer))
             (xref (or (xref--item-at-point)
                       (user-error "Choose a reference to visit"))))
        (parameterize ((*xref-current-item* xref))
          (xref--set-arrow)
          (xref--show-location (xref-item-location xref)
                               (if quit 'quit #t))
          (next-error-found buffer (current-buffer)))))

    (define-command (xref-quit-and-goto-xref)
      "Quit *xref* buffer, then jump to xref on current line."
      (interactive)
      (xref-goto-xref #t))

    (define-command (xref-quit-and-pop-marker-stack)
      "Quit *xref* buffer, then pop the xref marker stack."
      (interactive)
      (quit-window)
      (xref-go-back))

    (define (%xref-position pos)
      ;; Emacs's arithmetic accepts markers (the filter predicate gets
      ;; match-data markers); Scheme's does not.
      (if (markerp pos) (marker-position pos) pos))

    (define-command (xref-query-replace-in-results from to)
      "Perform interactive replacement of FROM with TO in all displayed xrefs.

This function interactively replaces FROM with TO in the names of the
references displayed in the current *xref* buffer.

When called interactively, it uses '.*' as FROM, which means replace
the whole name, and prompts the user for TO.
If invoked with prefix argument, it prompts the user for both FROM and TO.

As each match is found, the user must type a character saying
what to do with it.  Type SPC or `y' to replace the match,
DEL or `n' to skip and go to the next match.  For more directions,
type \\[help-command] at that time.

Note that this function cannot be used in *xref* buffers that show
a partial list of all references, such as the *xref* buffer created
by \\[xref-find-definitions] and its variants, since those list only
some of the references to the identifiers."
      (interactive
       (let* ((fr
               (if (current-prefix-arg)
                   (read-regexp "Query-replace (regexp)" ".*")
                   ".*"))
              (prompt (if (current-prefix-arg)
                          (format "Query-replace (regexp) %s with: " fr)
                          "Query-replace all matches with: ")))
         (list fr (read-regexp prompt))))
      (let* ((xrefs '())
             (iter #f))
        (save-excursion
          (let loop ()
            (let ((item (xref--search-property 'xref-item)))
              (when item
                (when (xref-match-length item)
                  (set! xrefs (cons item xrefs)))
                (loop)))))
        (set! iter (xref--buf-pairs-iterator (reverse xrefs)))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (goto-char (point-min))
            (xref--query-replace-1 from to iter))
          (lambda ()
            (funcall iter ':cleanup)))))

    (define (xref--buf-pairs-iterator xrefs)
      "Return an iterator over xref buffer position pairs.
The iterator responds to `:next`, returning a pair of the buffer and
match position pairs for one file, and `:cleanup`, releasing markers."
      (let ((chunk-done #f)
            (item #f)
            (next-pair #f)
            (file-buf #f)
            (pairs '())
            (all-pairs '()))
        (lambda (action)
          (cond
           ((eq? action ':next)
            (if (or (pair? xrefs) next-pair)
              (begin
              (set! chunk-done #f)
              (when next-pair
                (set! file-buf (marker-buffer (car next-pair)))
                (set! pairs (list next-pair))
                (set! next-pair #f))
              (let loop ()
                (when (and (not chunk-done) (pair? xrefs))
                  (set! item (car xrefs))
                  (set! xrefs (cdr xrefs))
                  (save-excursion
                    (let* ((loc (xref-item-location item))
                           (beg (xref-location-marker loc))
                           (end (move-marker
                                 (make-marker)
                                 (+ (marker-position beg)
                                    (xref-match-length item))
                                 (marker-buffer beg)))
                           (pair (cons beg end)))
                      (set! all-pairs (cons pair all-pairs))
                      ;; Perform sanity check first.
                      (xref--goto-location loc)
                      (if (xref--outdated-p item)
                          (message "Search result out of date, skipping")
                          (cond
                           ((not file-buf)
                            (set! file-buf (marker-buffer beg))
                            (set! pairs (cons pair pairs)))
                           ((equal? file-buf (marker-buffer beg))
                            (set! pairs (cons pair pairs)))
                           (else
                            (set! chunk-done #t)
                            (set! next-pair pair))))))
                  (loop)))
              (cons file-buf (reverse pairs)))
              #f))
           ((eq? action ':cleanup)
            (dolist (pair all-pairs)
              (move-marker (car pair) #f)
              (move-marker (cdr pair) #f))
            #f)))))

    (define (xref--outdated-p item)
      "Check that the match location at current position is up-to-date.

ITEM is an xref item which is expected to be produced by a search
command and have summary that matches buffer contents near point.
Depending on whether it's the first of the matches on the line,
the summary should either start from bol, or only match after
point."
      ;; FIXME: The check should most likely be a generic function instead
      ;; of the assumption that all matches' summaries relate to the
      ;; buffer text in a particular way.
      (let* ((summary (xref-item-summary item))
             ;; Sometimes buffer contents include ^M, and sometimes Grep
             ;; output includes it, and they don't always match.
             (strip (lambda (s)
                      (if (string-suffix-p "\r" s)
                          (substring-no-properties s 0 -1)
                          s)))
             (stripped-summary (funcall strip summary))
             (lendpos (line-end-position))
             (check (lambda ()
                      (let ((comparison-end
                             (+ (point) (string-length stripped-summary))))
                        (and (>= lendpos comparison-end)
                             (string=?
                              stripped-summary
                              (buffer-substring-no-properties
                               (point) comparison-end)))))))
        (not
         (or
          ;; Either summary contains match text and after
          ;; (2nd+ match on the line)...
          (funcall check)
          ;; ...or it starts at bol, includes the match and after.
          (and (< (point) (+ (line-beginning-position)
                             (string-length stripped-summary)))
               (save-excursion
                 (forward-line 0)
                 (funcall check)))))))

    ;; FIXME: Write a nicer UI.
    (define (xref--query-replace-1 from to iter)
      (let* ((continue #t)
             (did-it-once #f)
             (buf-pairs #f)
             (pairs '())
             (current-beg #f)
             (current-end #f))
        (parameterize
            ((*query-replace-lazy-highlight* #f)
             ;; Counteract the "do the next match now" hack in
             ;; `perform-replace'.  And still, it'll report that those
             ;; matches were "filtered out" at the end.
             (*isearch-filter-predicate*
              (lambda (beg end)
                (and current-beg
                     (>= (%xref-position beg) (%xref-position current-beg))
                     (<= (%xref-position end) (%xref-position current-end)))))
             (*replace-re-search-function*
              (lambda (pattern . rest)
                (let ((noerror (and (pair? rest)
                                    (pair? (cdr rest))
                                    (cadr rest))))
                  (let ((found #f))
                    (while-e (and (not found) (pair? pairs))
                      (let ((pair (car pairs)))
                        (set! pairs (cdr pairs))
                        (set! current-beg (car pair))
                        (set! current-end (cdr pair))
                        (goto-char current-beg)
                        (when (re-search-forward pattern current-end noerror)
                          (set! found #t))))
                    found)))))
          (let loop ()
            (when (and continue
                       (begin
                         (set! buf-pairs (funcall iter ':next))
                         buf-pairs))
              (if did-it-once
                  ;; Reuse the same window for subsequent buffers.
                  (switch-to-buffer (car buf-pairs))
                  (begin
                    (%xref-with-dedicated-window
                     (pop-to-buffer (car buf-pairs)))
                    (set! did-it-once #t)))
              (set! pairs (cdr buf-pairs))
              (set! continue
                    (perform-replace from to #t #t #f #f
                                     *multi-query-replace-map*))
              (loop)))
          (unless did-it-once
            (user-error
             "Cannot perform global renaming of symbols using find-definition results"))
          (when (and continue (not buf-pairs))
            (message "All results processed")))))

    (define-command (xref-select-and-show-xref event)
      "Move point to the button and show the xref definition.
The window showing the xref buffer will be selected."
      (interactive "e")
      (mouse-set-point event)
      (forward-line 0)
      (or (get-text-property (point) 'xref-item)
          (xref--search-property 'xref-item))
      (xref-show-location-at-point))

    (define-obsolete-function-alias
      xref--mouse-2 xref-select-and-show-xref "28.1")

    (define xref--button-map
      (let ((map (make-sparse-keymap)))
        (define-key map (vector 'follow-link) 'mouse-face)
        (define-key map (vector 'mouse-2) xref-goto-xref)
        map))

    (define xref--xref-buffer-mode-map
      (let ((map (make-sparse-keymap)))
        (define-key map (kbd "n") xref-next-line)
        (define-key map (kbd "p") xref-prev-line)
        (define-key map (kbd "N") xref-next-group)
        (define-key map (kbd "P") xref-prev-group)
        (define-key map (kbd "r") xref-query-replace-in-results)
        (define-key map (kbd "RET") xref-goto-xref)
        (define-key map (kbd "TAB") xref-quit-and-goto-xref)
        (define-key map (kbd "C-o") xref-show-location-at-point)
        (define-key map (kbd ".") xref-next-line)
        (define-key map (kbd ",") xref-prev-line)
        (define-key map (kbd "M-,") xref-quit-and-pop-marker-stack)
        map))

    (define xref--transient-buffer-mode-map
      (let ((map (make-sparse-keymap)))
        (define-key map (kbd "RET") xref-quit-and-goto-xref)
        (set-keymap-parent map xref--xref-buffer-mode-map)
        map))

    (define (xref--imenu-prev-index-position)
      "Move point to previous line in `xref' buffer.
This function is used as a value for
`imenu-prev-index-position-function'."
      (if (bobp)
          #f
          (xref--search-property 'xref-group #t)))

    (define (xref--imenu-extract-index-name)
      "Return imenu name for line at point.
This function is used as a value for
`imenu-extract-index-name-function'.  Point should be at the
beginning of the line."
      (buffer-substring-no-properties (line-beginning-position)
                                      (line-end-position)))

    (define (xref--add-log-current-defun)
      "Return the string used to group a set of locations.
This function is used as a value for `add-log-current-defun-function'."
      (let ((item (xref--item-at-point)))
        (xref--group-name-for-display
         (if item
             (xref-location-group (xref-match-item-location item))
             (xref--imenu-extract-index-name))
         (let ((project (%xref-project-current)))
           (and project (expand-file-name (%xref-project-root project)))))))

    (define (xref--next-error-function n reset?)
      (when reset?
        (goto-char (point-min)))
      (let ((backward (< n 0))
            (n (abs n))
            (xref #f))
        (if (= n 0)
            (set! xref (get-text-property (point) 'xref-item))
            (dotimes (_ n)
              (set! xref (xref--search-property 'xref-item backward))))
        (cond
         (xref
          ;; Save the current position (when the buffer is visible,
          ;; it gets reset to that window's point from time to time).
          (let ((win (get-buffer-window (current-buffer))))
            (and win (set-window-point win (point))))
          (xref--set-arrow)
          (parameterize ((*xref-current-item* xref))
            (xref--show-location (xref-item-location xref) #t)))
         (else
          (user-error "No ~a xref" (if backward "previous" "next"))))))

    (define xref--xref-buffer-mode-hook (make-parameter '()))

    (define-derived-mode (xref--xref-buffer-mode special-mode "Xref"
                           xref--xref-buffer-mode-map
                           xref--xref-buffer-mode-hook)
      "Mode for displaying cross-references."
      (set!buffer-read-only (current-buffer) #t)
      (set!next-error-function xref--next-error-function)
      (set! next-error-last-buffer (current-buffer))
      (set!imenu-prev-index-position-function
       xref--imenu-prev-index-position)
      (set!imenu-extract-index-name-function
       xref--imenu-extract-index-name)
      (set!add-log-current-defun-function xref--add-log-current-defun)
      (set-buffer-local-value! (current-buffer)
                               'revert-buffer-function xref--revert-buffer)
      (add-hook *revert-buffer-restore-functions*
                xref-revert-buffer-restore-point #f #t))

    (define xref--transient-buffer-mode-hook (make-parameter '()))

    (define-derived-mode (xref--transient-buffer-mode xref--xref-buffer-mode
                           "Xref Transient"
                           xref--transient-buffer-mode-map
                           xref--transient-buffer-mode-hook))

    (define (xref--apply-truncation)
      (let ((bol (line-beginning-position))
            (eol (line-end-position))
            (pos #f) (adjusted-bol #f))
        (when (and (*xref-truncation-width*)
                   (> (- eol bol) (*xref-truncation-width*))
                   (or (and (%xref-nil? (get-text-property (- eol 1) 'invisible))
                            (%xref-nil? (get-text-property bol 'invisible)))
                       (get-text-property (point) 'invisible)))
          (set! adjusted-bol
                (cond
                 ((eq? (get-text-property bol 'face) 'xref-line-number)
                  (next-single-char-property-change bol 'face))
                 (else bol)))
          (parameterize ((*inhibit-read-only* #t))
            (cond
             ((< (- (point) bol) (*xref-truncation-width*))
              (set! pos (+ bol (*xref-truncation-width*)))
              (remove-text-properties bol pos '(invisible))
              (put-text-property pos eol 'invisible 'ellipsis))
             ((< (- eol (point)) (*xref-truncation-width*))
              (set! pos (- eol (*xref-truncation-width*)))
              (remove-text-properties pos eol '(invisible))
              (put-text-property adjusted-bol pos 'invisible 'ellipsis))
             (else
              (set! pos (- (point) (quotient (*xref-truncation-width*) 2)))
              (put-text-property adjusted-bol pos 'invisible 'ellipsis)
              (remove-text-properties pos (+ pos (*xref-truncation-width*))
                                      '(invisible))
              (put-text-property (+ pos (*xref-truncation-width*)) eol
                                 'invisible 'ellipsis)))))))

    (define (xref--insert-xrefs xref-alist)
      "Insert XREF-ALIST in the current buffer."
      (set!xref-num-matches-found 0)
      (let ((item-text-props
             (list 'mouse-face 'highlight
                   'keymap xref--button-map
                   'help-echo
                   (concat "mouse-2: display in another window, "
                           "RET or mouse-1: follow reference")))
            (prev-group #f)
            (prev-line #f))
        (for-each
         (lambda (pair)
           (let* ((group (car pair))
                  (xrefs (cdr pair))
                  (max-line #f))
             (for-each
              (lambda (x)
                (let ((line (xref-location-line
                             (xref-item-location x))))
                  (when (and line (or (not max-line) (> line max-line)))
                    (set! max-line line))))
              xrefs)
             (let ((line-format
                    (and max-line
                         (let* ((width (string-length (number->string max-line)))
                                (fmt (string-append
                                      "%" (number->string width) "d:"))
                                (n (string-length fmt)))
                           (add-text-properties
                            0 (- n 1) (list 'face 'xref-line-number) fmt)
                           (put-text-property (- n 1) n 'face 'shadow fmt)
                           fmt))))
               (xref--insert-propertized
                '(face xref-file-header xref-group #t)
                group "\n")
               (for-each
                (lambda (xref)
                  (set!xref-num-matches-found
                   (+ 1 (xref-num-matches-found)))
                  (let* ((summary (xref-item-summary xref))
                         (location (xref-item-location xref))
                         (line (xref-location-line location))
                         (prefix
                          (cond
                           ((not line) "  ")
                           ((and (equal? line prev-line)
                                 (equal? prev-group group))
                            "")
                           (else
                            (format line-format line)))))
                    (when (and (equal? prev-group group)
                               (or (not line) (not (equal? prev-line line))))
                      (insert "\n"))
                    (xref--insert-propertized
                     (nconc (list 'xref-item xref) item-text-props)
                     prefix summary)
                    (set! prev-line line)
                    (set! prev-group group)))
                xrefs)
               (insert "\n"))))
         xref-alist))
      (add-to-invisibility-spec '(ellipsis . t))
      (save-excursion
        (goto-char (point-min))
        (while-e (= 0 (forward-line 1))
          (xref--apply-truncation)))
      (run-hooks *xref-after-update-hook*))

    (define (xref--group-name-for-display group project-root)
      "Return GROUP formatted in the preferred style."
      (cond
       ((eq? (*xref-file-name-display*) 'abs)
        (if (file-name-absolute-p group) group (expand-file-name group)))
       ((eq? (*xref-file-name-display*) 'nondirectory)
        (file-name-nondirectory group))
       ((eq? (*xref-file-name-display*) 'project-relative)
        (if (and project-root (string-prefix-p project-root group))
            (substring group (string-length project-root))
            group))
       (else group)))

    (define (xref--analyze xrefs)
      "Find common groups in XREFS and format group names."
      (let* ((alist
              (xref--alistify xrefs
                              (lambda (x)
                                (xref-location-group
                                 (xref-item-location x)))))
             (project
              (and (eq? (*xref-file-name-display*) 'project-relative)
                   (%xref-project-current)))
             (project-root
              (and project (expand-file-name (%xref-project-root project)))))
        (mapcar
         (lambda (pair)
           (cons (xref--group-name-for-display (car pair) project-root)
                 (cdr pair)))
         alist)))

    (define (xref--ensure-default-directory dd buffer)
      ;; the C timer defers the assignment past a dynamic let; the
      ;; buffer-local slot can be written directly here.
      (with-current-buffer buffer
        (set!buffer-default-directory (current-buffer) dd)))

    (define (xref--show-xref-buffer fetcher alist)
      (cl-assert (functionp fetcher))
      (let* ((xrefs
              (or (assoc-default 'fetched-xrefs alist)
                  (funcall fetcher)))
             (xref-alist (xref--analyze xrefs))
             (dd (default-directory))
             (buf #f))
        (with-current-buffer (get-buffer-create xref-buffer-name)
          (xref--ensure-default-directory dd (current-buffer))
          (xref--xref-buffer-mode)
          (xref--show-common-initialize xref-alist fetcher alist)
          (set-buffer-local-value! (current-buffer) 'mode-line-process
                                   (list xref-mode-line-matches))
          (pop-to-buffer (current-buffer))
          (set! buf (current-buffer)))
        (xref--auto-jump-first buf (assoc-default 'auto-jump alist))
        buf))

    (define (xref--show-common-initialize xref-alist fetcher alist)
      (buffer-disable-undo (current-buffer))
      (parameterize ((*inhibit-read-only* #t)
                     (*inhibit-modification-hooks* #t))
        (erase-buffer)
        (set! overlay-arrow-position #f)
        (xref--insert-xrefs xref-alist)
        (add-hook *post-command-hook* xref--apply-truncation #f #t)
        (goto-char (point-min))
        (set!xref--original-window (assoc-default 'window alist))
        (set!xref--original-window-intent
         (assoc-default 'display-action alist))
        (set!xref--fetcher fetcher)))

    (define (xref--revert-buffer . _args)
      "Refresh the search results in the current buffer."
      (parameterize ((*inhibit-read-only* #t))
        (save-excursion
          (set!xref-edit--prepare-buffer-done #f)
          (condition-case err
              (let ((alist (xref--analyze ((xref--fetcher)))))
                (parameterize ((*inhibit-modification-hooks* #t))
                  (erase-buffer)
                  (xref--insert-xrefs alist)))
            (user-error
             (erase-buffer)
             (insert
              (propertize (error-message-string err) 'face 'error)))))))

    (define (xref-revert-buffer-restore-point)
      "Restore point on a previous item or group after reverting."
      (let* ((item (let ((it (xref--item-at-point)))
                     (and it (buffer-substring-no-properties
                              (pos-bol) (pos-eol)))))
             (group
              (save-excursion
                (when (or (get-text-property (point) 'xref-group)
                          (and item
                               (xref--search-property 'xref-group #t)
                               (get-text-property (point) 'xref-group)))
                  (buffer-substring-no-properties (pos-bol) (pos-eol))))))
        (if (or item group)
            (lambda ()
              (goto-char (point-min))
              (when (and group
                         (search-forward (concat "\n" group "\n") #f #t))
                (goto-char (pos-bol 0)))
              (when (and item
                         (search-forward (concat "\n" item "\n") #f #t))
                (goto-char (pos-bol 0))))
            #f)))

    (define (xref--auto-jump-first buf value)
      (when value
        (select-window (get-buffer-window buf))
        (goto-char (point-min)))
      (cond
       ((eq? value #t)
        (xref-next-line-no-show)
        (xref-goto-xref))
       ((eq? value 'show)
        (xref-next-line))
       ((eq? value 'move)
        (forward-line 1))))

    (define (xref-show-definitions-buffer fetcher alist)
      "Show the definitions list in a regular window.

When only one definition found, jump to it right away instead."
      (let ((xrefs (funcall fetcher))
            (buf #f))
        (cond
         ((and (pair? xrefs) (not (pair? (cdr xrefs))))
          (xref-pop-to-location (car xrefs)
                                (assoc-default 'display-action alist)))
         (else
          (set! buf
                (xref--show-xref-buffer
                 fetcher
                 (cons (cons 'fetched-xrefs xrefs) alist)))
          (xref--auto-jump-first buf (assoc-default 'auto-jump alist))
          buf))))

    (define (xref-show-definitions-buffer-at-bottom fetcher alist)
      "Show the definitions list in a window at the bottom.

When there is more than one definition, split the selected window
and show the list in a small window at the bottom.  And use a
local keymap that binds `RET' to `xref-quit-and-goto-xref'."
      (let* ((xrefs (funcall fetcher))
             (dd (default-directory))
             ;; XXX: Make percentage customizable maybe?
             (max-height (quotient (window-total-height) 2))
             (size-fun (lambda (window)
                         (fit-window-to-buffer window max-height)))
             (xref-alist #f)
             (buf #f))
        (cond
         ((not (pair? (cdr xrefs)))
          (xref-pop-to-location (car xrefs)
                                (assoc-default 'display-action alist)))
         (else
          ;; Call it here because it can call (project-current), and that
          ;; might depend on individual buffer, not just directory.
          (set! xref-alist (xref--analyze xrefs))
          (with-current-buffer (get-buffer-create xref-buffer-name)
            (xref--ensure-default-directory dd (current-buffer))
            (xref--transient-buffer-mode)
            (xref--show-common-initialize xref-alist fetcher alist)
            (pop-to-buffer (current-buffer)
                           (cons 'display-buffer-in-direction
                                 (list (cons 'direction 'below)
                                       (cons 'window-height size-fun))))
            (set! buf (current-buffer)))
          (xref--auto-jump-first buf (assoc-default 'auto-jump alist))
          buf))))

    (define-obsolete-function-alias
      xref--show-defs-buffer-at-bottom
      xref-show-definitions-buffer-at-bottom "28.1")

    (define (xref--completing-read-group cand transform)
      "Return group title of candidate CAND or TRANSFORM the candidate."
      (if transform
          (substring cand
                     (+ 1 (next-single-property-change
                           0 'xref--group cand)))
          (get-text-property 0 'xref--group cand)))

    (define (xref-show-definitions-completing-read fetcher alist)
      "Let the user choose the target definition with completion.

When there is more than one definition, let the user choose
between them by typing in the minibuffer with completion."
      (let* ((xrefs (funcall fetcher))
             (xref-alist (xref--analyze xrefs))
             (xref-alist-with-line-info '())
             (xref #f)
             (group-prefix-length
              ;; FIXME: Groups are not always file names, but they often
              ;; are.  At least this shouldn't make the other kinds of
              ;; groups look worse.
              (let ((common-prefix (try-completion "" xref-alist)))
                (if (> (string-length common-prefix) 0)
                    (string-length (file-name-directory common-prefix))
                    0))))
        (for-each
         (lambda (pair)
           (let ((group (car pair))
                 (xs (cdr pair)))
             (for-each
              (lambda (x)
                (let* ((summary (xref-item-summary x))
                       (location (xref-item-location x))
                       (line (xref-location-line location))
                       (line-fmt
                        (if line
                            (format (propertize "%d:" 'face 'xref-line-number)
                                    line)
                            ""))
                       (group-prefix
                        (substring group group-prefix-length))
                       (group-fmt
                        (propertize group-prefix
                                    'face 'xref-file-header
                                    'xref--group group-prefix))
                       (candidate
                        (format "%s:%s%s" group-fmt line-fmt summary)))
                  (set! xref-alist-with-line-info
                        (cons (cons candidate x) xref-alist-with-line-info))))
              xs)))
         xref-alist)
        (set! xref
              (if (not (pair? (cdr xrefs)))
                  (car xrefs)
                  (let* ((collection (reverse xref-alist-with-line-info))
                         (ctable
                          (lambda (string pred action)
                            (cond
                             ((eq? action 'metadata)
                              (cons 'metadata
                                    (list (cons 'category 'xref-location)
                                          (cons 'group-function
                                                xref--completing-read-group))))
                             (else
                              (complete-with-action action collection string
                                                    pred)))))
                         (def (car (car collection))))
                    (cdr (assoc
                          (completing-read "Choose definition: "
                                           ctable #f #t #f #f def)
                          collection)))))
        (xref-pop-to-location xref (assoc-default 'display-action alist))))

    (define-obsolete-function-alias
      xref--show-defs-minibuffer
      xref-show-definitions-completing-read "28.1")

    ;;----------------------------------------------------------------
    ;; Xref Edit mode (`xref.el:1550')
    ;;----------------------------------------------------------------

    (define (xref-edit--prepare-buffer)
      "Mark relevant regions read-only, and add the `occur-prefix' text property."
      (unless (xref-edit--prepare-buffer-done)
        (set!xref-edit--prepare-buffer-done #t)
        (save-excursion
          (with-silent-modifications
            (let ((match #f) (line-number-end #f))
              (goto-char (point-min))
              (while-e (begin (set! match (text-property-search-forward 'xref-group))
                            match)
                (add-text-properties (prop-match-beginning match)
                                     (prop-match-end match)
                                     '(read-only t front-sticky t)))
              (goto-char (point-min))
              (while-e (text-property-search-forward 'xref-item)
                (set! line-number-end
                      (save-excursion
                        (forward-line 0)
                        (and (looking-at " *[0-9]+:")
                             (match-end 0))))
                (when line-number-end
                  (add-text-properties
                   (pos-bol) line-number-end
                   '(read-only t occur-prefix t
                     front-sticky t rear-nonsticky t)))))))))

    (define xref-edit-mode-hook (make-parameter '()))
    ;; ^ GNU Emacs's `defvar` (`xref.el:1585').  A parameter rather than
    ;; a bare list because `run-mode-hooks` reads a hook's value and
    ;; `add-hook` writes through the parameter object.

    (define-command (xref-edit-save-changes)
      "Switch back to Xref mode."
      (interactive)
      (unless (derived-mode-p 'xref-edit-mode)
        (error "Not a Xref-Edit buffer"))
      (remove-hook *before-change-functions*
                   xref-edit--before-change-function #t)
      (remove-hook *after-change-functions*
                   occur-after-change-function #t)
      (use-local-map xref--xref-buffer-mode-map)
      (set!buffer-read-only (current-buffer) #t)
      (set!major-mode 'xref--xref-buffer-mode)
      (set!mode-name "Xref")
      (force-mode-line-update)
      (buffer-disable-undo)
      (message "Switching to Xref mode"))

    (define xref-edit-mode-map
      (let ((map (make-sparse-keymap)))
        (define-key map (kbd "C-c C-c") xref-edit-save-changes)
        (define-key map (kbd "RET") xref-goto-xref)
        (define-key map (kbd "M-,") xref-quit-and-pop-marker-stack)
        (define-key map (kbd "C-o") xref-show-location-at-point)
        map))

    (define-command (xref-edit-mode)
      "Major mode for editing *xref* buffers.
In this mode, changes to the *xref* buffer are applied to the
originating files.
\\<xref-edit-mode-map>
Type \\[xref-edit-save-changes] to exit Xref-Edit mode, return to Xref
mode.

The only editable texts in an Xref-Edit buffer are the match results."
      (interactive)
      (error "This mode can be enabled only by `xref-change-to-xref-edit-mode'"))
    (put 'xref-edit-mode 'mode-class 'special)

    (define-command (xref-change-to-xref-edit-mode)
      "Switch to `xref-edit-mode' to edit *xref* buffer."
      (interactive)
      (unless (derived-mode-p 'xref--xref-buffer-mode)
        (error "Not an Xref buffer"))
      (use-local-map xref-edit-mode-map)
      (xref-edit--prepare-buffer)
      (set!buffer-read-only (current-buffer) #f)
      (set!major-mode 'xref-edit-mode)
      (set!mode-name "Xref-Edit")
      (buffer-enable-undo)
      (set-buffer-modified-p #f)
      (add-hook *before-change-functions*
                xref-edit--before-change-function #f #t)
      (add-hook *after-change-functions*
                occur-after-change-function #f #t)
      (run-mode-hooks xref-edit-mode-hook)
      (message ((*substitute-command-keys-function*)
                "Editing: Type \\[xref-edit-save-changes] to return to Xref mode")))

    (define (xref-edit--before-change-function _beg _end)
      "Lazily set the `occur-target' text property per buffer."
      (save-excursion
        (with-silent-modifications
          (let ((group-match (text-property-search-backward 'xref-group)))
            (when (and group-match
                       (not (get-text-property
                             (prop-match-beginning group-match)
                             'xref-edit-ready)))
              (add-text-properties (prop-match-beginning group-match)
                                   (prop-match-end group-match)
                                   '(xref-edit-ready t))
              (let ((items-end
                     (save-excursion
                       (let ((next (text-property-search-forward
                                    'xref-group #f #f #t)))
                         (if next (prop-match-beginning next) (point-max))))))
                (let loop ()
                  (let ((match (text-property-search-forward 'xref-item)))
                    (when (and match (< (point) items-end))
                      (when (and (not (get-text-property (pos-bol)
                                                         'occur-target))
                                 (get-text-property (pos-bol)
                                                    'occur-prefix))
                        (let ((m (xref-location-marker
                                  (xref-item-location
                                   (prop-match-value match)))))
                          (add-text-properties
                           (pos-bol) (pos-eol)
                           (list 'occur-target (list (cons m m))))))
                      (loop))))))))))

    ;; Emacs puts this in `xref--xref-buffer-mode-map`'s definition
    ;; (`xref.el:1081`).  A Scheme keymap holds the command's procedure,
    ;; so the binding is here, after both exist.
    (define-key xref--xref-buffer-mode-map (kbd "e")
      xref-change-to-xref-edit-mode)

    (define-alias xref-revert-buffer revert-buffer)

    (define-custom *xref-show-xrefs-function* xref--show-xref-buffer
      "Function to display a list of search results.

It should accept two arguments: FETCHER and ALIST.

FETCHER is a function of no arguments that returns a list of xref
values.  It must not depend on the current buffer or selected
window.

ALIST can include, but is not limited to, the following keys:

WINDOW for the window that was selected before the current
command was called.

DISPLAY-ACTION indicates where the target location should be
displayed.  The possible values are nil, `window' meaning the
other window, or `frame' meaning the other frame."
      :type 'function
      :group 'xref)

    (define-custom *xref-show-definitions-function*
      xref-show-definitions-buffer
      "Function to handle the definition search results.

Accepts the same arguments as `xref-show-xrefs-function'.

Generally, it is expected to jump to the definition if there's
only one, and otherwise provide some way to choose among the
definitions."
      :type 'function
      :group 'xref)

    (define xref--read-identifier-history (make<history> '()))
    (define xref--read-pattern-history (make<history> '()))

    (define (xref-show-xrefs fetcher display-action)
      "Display some Xref values produced by FETCHER using DISPLAY-ACTION."
      (xref--show-xrefs fetcher display-action))

    (define (xref--show-xrefs fetcher display-action . rest)
      (unless (functionp fetcher)
        (let ((xrefs fetcher))
          (set! fetcher
                (lambda ()
                  (if (eq? xrefs 'called-already)
                      (user-error "Refresh is not supported")
                      (let ((r xrefs))
                        (set! xrefs 'called-already)
                        r))))))
      (let ((cb (current-buffer))
            (pt (point))
            (win (selected-window)))
        (let ((res ((*xref-show-xrefs-function*)
                    fetcher
                    `((window . ,win)
                      (display-action . ,display-action)
                      (auto-jump . ,(*xref-auto-jump-to-first-xref*))))))
          (xref--push-markers cb pt win)
          res)))

    (define (xref--show-defs xrefs display-action)
      (let ((cb (current-buffer))
            (pt (point))
            (win (selected-window)))
        (let ((res ((*xref-show-definitions-function*)
                    xrefs
                    `((window . ,win)
                      (display-action . ,display-action)
                      (auto-jump . ,(*xref-auto-jump-to-first-definition*))))))
          (xref--push-markers cb pt win)
          res)))

    (define (xref--push-markers buf pt win)
      (when (buffer-live-p buf)
        (save-window-excursion
          (when (window-live-p win)
            (select-window win))
          (save-excursion
            (set-buffer buf)
            (goto-char pt)
            (unless (region-active-p) (push-mark #f #t))
            (xref-push-marker-stack)))))


    ;;----------------------------------------------------------------
    ;; Commands - `xref.el`'s `xref-read-identifier` and `;;; Commands`
    ;;----------------------------------------------------------------

    (define (%xref-command-symbol command)
      ;; Emacs compares `this-command`, a symbol, with the symbols in
      ;; `xref-prompt-for-identifier`.  Here `*this-command*` is the
      ;; command record or its procedure, so resolve it to the name.
      (cond ((symbol? command) command)
            ((string? command) (string->symbol command))
            ((command-type? command)
             (let ((name (command-name command)))
               (and name (string->symbol name))))
            ((procedure? command)
             (let ((record (command-record-of command)))
               (and record
                    (let ((name (command-name record)))
                      (and name (string->symbol name))))))
            (else #f)))

    (define (xref--prompt-p command)
      "Whether COMMAND should prompt for an identifier."
      (let ((spec (*xref-prompt-for-identifier*))
            (sym (%xref-command-symbol command)))
        (or (eq? spec #t)
            (if (and (pair? spec) (eq? (car spec) 'not))
                (not (memq sym (cdr spec)))
                (and (pair? spec) (memq sym spec))))))

    (define (xref-read-identifier prompt . args)
      "Return the identifier at point or read it from the minibuffer.

Reads and returns the identifier to use as input for the command being
executed now.  If the current command should prompt, as defined in
`xref-prompt-for-identifier', it uses the result of
`xref-backend-identifier-at-point'.  Otherwise, it reads with completion
from the table returned by `xref-backend-identifier-completion-table',
together with `xref-backend-identifier-completion-predicate'.
The argument KIND is passed on to the latter function."
      (let* ((kind (if (pair? args) (car args) #f))
             (backend (xref-find-backend))
             (def (xref-backend-identifier-at-point backend))
             (completion-ignore-case
              (xref-backend-identifier-completion-ignore-case backend))
             (cut (string-match "[ :]+\\'" prompt))
             (bare-prompt (substring prompt 0 (or cut (string-length prompt)))))
        (parameterize ((*completion-ignore-case* completion-ignore-case))
          (cond ((or (current-prefix-arg)
                     (not def)
                     (xref--prompt-p (*this-command*)))
                 (let ((id
                        (completing-read
                         (format-prompt bare-prompt def)
                         (xref-backend-identifier-completion-table backend)
                         (xref-backend-identifier-completion-predicate backend kind)
                         #f #f
                         xref--read-identifier-history def #t)))
                   (if (equal? id "")
                       (or def (user-error "There is no default identifier"))
                       id)))
                (else def)))))

    (define (%xref-backend-method method)
      ;; Emacs interns "xref-backend-NAME"; there is no function obarray
      ;; here, so the four method names resolve through this selection.
      (let ((m (if (string? method) (string->symbol method) method)))
        (case m
          ((definitions) xref-backend-definitions)
          ((references) xref-backend-references)
          ((apropos) xref-backend-apropos)
          ((xrefs-by-kind) xref-backend-xrefs-by-kind)
          (else (error "No such xref backend method: ~a" method)))))

    (define (xref--find-xrefs input method arg display-action)
      (xref--show-xrefs
       (xref--create-fetcher input method method arg)
       display-action))

    (define (xref--find-definitions id display-action)
      (xref--show-defs
       (xref--create-fetcher id 'definitions "definitions" id)
       display-action))

    (define (xref--create-fetcher input method source-name . args)
      "Return an xref list fetcher function.

It revisits the saved position and delegates the finding logic to
the xref backend method indicated by METHOD and passes ARGS to it."
      (let* ((orig-buffer (current-buffer))
             (orig-position (point))
             (backend (xref-find-backend))
             (method-proc (%xref-backend-method method)))
        (lambda ()
          (save-excursion
            ;; Xref methods are generally allowed to depend on the text
            ;; around point, not just on their explicit arguments.
            ;;
            ;; There is only so much we can do, however, to recreate that
            ;; context, given that the user is free to change the buffer
            ;; contents freely in the meantime.
            (when (buffer-live-p orig-buffer)
              (set-buffer orig-buffer)
              (ignore-errors (goto-char orig-position)))
            (let ((xrefs (apply method-proc backend args)))
              (unless xrefs
                (xref--not-found-error source-name input))
              xrefs)))))

    (define (xref--not-found-error source-name input)
      (user-error "No %s found for: %s" source-name input))

    (define-command (xref-find-definitions identifier)
      "Find the definition of the identifier at point.
With prefix argument or when there's no identifier at point,
prompt for it.

If sufficient information is available to determine a unique
definition for IDENTIFIER, display it in the selected window.
Otherwise, display the list of the possible definitions in a
buffer where the user can select from the list.

Use \\[xref-go-back] to return back to where you invoked this command."
      (interactive (list (xref-read-identifier "Find definitions of: ")))
      (xref--find-definitions identifier #f))

    (define-command (xref-find-definitions-other-window identifier)
      "Like `xref-find-definitions' but switch to the other window.
If this command needs to split the current window, it by default obeys
the user options `split-height-threshold' and `split-width-threshold',
when it decides whether to split the window horizontally or vertically."
      (interactive (list (xref-read-identifier "Find definitions of: ")))
      (xref--find-definitions identifier 'window))

    (define-command (xref-find-definitions-other-frame identifier)
      "Like `xref-find-definitions' but switch to the other frame."
      (interactive (list (xref-read-identifier "Find definitions of: ")))
      (xref--find-definitions identifier 'frame))

    (define (xref--read-kind prompt)
      (let* ((descs (xref-backend-xref-kinds (xref-find-backend)))
             (choices
              (mapcar (lambda (desc)
                        (list (plist-get desc ':key) (plist-get desc ':name)))
                      descs))
             (key (nth 0 (read-multiple-choice prompt choices))))
        (cl-find key descs ':key
                 (lambda (desc) (plist-get desc ':key)))))

    (define-command (xref-find-by-kind identifier kind)
      "Find some certain kind of definitions of the identifier at point.

Prompt for KIND to search for.  With prefix argument or when there's no
identifier at point, prompt for the identifier too.

If only one location is found, display it in the selected window.
Otherwise, display the list of the possible definitions in a
buffer where the user can select from the list.

Use \\[xref-go-back] to return back to where you invoked this command.

When called programmatically, KIND should be one of supported symbols."
      (interactive
       (let* ((desc (xref--read-kind "Find by kind"))
              (kind (plist-get desc ':kind)))
         (unless desc (user-error "Have to choose the kind"))
         (list
          (xref-read-identifier
           (format-message (or (plist-get desc ':prompt-format) "Find %s")
                           (plist-get desc ':name))
           kind)
          kind)))
      (let ((kind-desc (cl-find kind (xref-backend-xref-kinds (xref-find-backend))
                                ':key
                                (lambda (desc) (plist-get desc ':kind)))))
        (xref--show-defs
         (xref--create-fetcher identifier 'xrefs-by-kind
                               (plist-get kind-desc ':name)
                               identifier kind)
         #f)))

    (define-command (xref-find-references identifier)
      "Find references to the identifier at point.
This command might prompt for the identifier as needed, perhaps
offering the symbol at point as the default.
With prefix argument, or if `xref-prompt-for-identifier' is t,
always prompt for the identifier.  If `xref-prompt-for-identifier'
is nil, prompt only if there's no usable symbol at point."
      (interactive (list (xref-read-identifier "Find references of: ")))
      (xref--find-xrefs identifier 'references identifier #f))

    (define-command (xref-find-references-and-replace from to)
      "Replace all references to identifier FROM with TO."
      (interactive
       (parameterize
           ((*query-replace-read-from-default*
             (lambda ()
               (xref-backend-identifier-at-point (xref-find-backend)))))
         (let* ((common
                 (query-replace-read-args "Query replace identifier" #f))
                (from (nth 0 common))
                (to (nth 1 common)))
           (list from to))))
      (with-current-buffer
          (parameterize
              ((*xref-show-xrefs-function*
                ;; Some future-proofing (bug#44905).
                (custom--standard-value '*xref-show-xrefs-function*))
               ;; Disable auto-jumping, it will mess up replacement logic.
               (*xref-auto-jump-to-first-xref* #f))
            (xref-find-references from))
        (xref-query-replace-in-results ".*" to)))

    (define-command (xref-find-definitions-at-mouse event)
      "Find the definition of identifier at or around mouse click.
This command is intended to be bound to a mouse event."
      (interactive "e")
      (let ((identifier
             (save-excursion
               (mouse-set-point event)
               (xref-backend-identifier-at-point (xref-find-backend)))))
        (if identifier
            (begin
              (mouse-set-point event)
              (xref-find-definitions identifier))
            (user-error "No identifier here"))))

    (define-command (xref-find-references-at-mouse event)
      "Find references to the identifier at or around mouse click.
This command is intended to be bound to a mouse event."
      (interactive "e")
      (let ((identifier
             (save-excursion
               (mouse-set-point event)
               (xref-backend-identifier-at-point (xref-find-backend)))))
        (if identifier
            (parameterize ((*xref-prompt-for-identifier* #f))
              (mouse-set-point event)
              (xref-find-references identifier))
            (user-error "No identifier here"))))

    ;; "Keymap for `xref-mouse-mode'": using "Control-Click" has been
    ;; popularized TextMate and its descendants (Sublime, Atom, VSCode)
    ;; and even other traditions such as Eclipse or IntelliJ.
    (define xref-mouse-mode-map
      (let ((map (make-sparse-keymap)))
        ;; Don't run `mouse-buffer-menu' on the down event.
        (define-key map (vector 'C-down-mouse-1) 'ignore)
        (define-key map (vector 'C-mouse-1) xref-find-definitions-at-mouse)
        map))

    (define-minor-mode xref-mouse-mode
      "Minor mode to bind Xref commands invoked using the mouse.
See `global-xref-mouse-mode' if you want to enable this minor mode in
all buffers."
      :version "31.1")

    (define-globalized-minor-mode global-xref-mouse-mode
      xref-mouse-mode xref-mouse-mode
      :version "31.1")

    (define-command (xref-find-apropos pattern)
      "Find all meaningful symbols that match PATTERN.
The argument has the same meaning as in `apropos'.
See `tags-apropos-additional-actions' for how to augment the
output of this command when the backend is etags."
      (interactive
       (list (read-from-minibuffer
              "Search for pattern (word list or regexp): "
              #f #f #f xref--read-pattern-history
              (xref-backend-identifier-at-point (xref-find-backend)))))
      (xref--find-xrefs pattern 'apropos pattern #f))

    (define (xref-apropos-regexp pattern)
      "Return an Emacs regexp from PATTERN similar to `apropos'."
      (apropos-parse-pattern
       (if (string-equal (regexp-quote pattern) pattern)
           ;; Split into words
           (let ((words (split-string pattern "[ \t]+" #t)))
             (if (pair? words) words (user-error "No word list given")))
           pattern)))

    ;; Key bindings - `xref.el`'s `;;;###autoload` `define-key`s, flat
    ;; in the one default map (this tree has no esc-map/goto-map/ctl-x-4
    ;; map objects).
    (define-key *default-keymap* (kbd "M-.") xref-find-definitions)
    (define-key *default-keymap* (kbd "M-,") xref-go-back)
    (define-key *default-keymap* (kbd "C-M-,") xref-go-forward)
    (define-key *default-keymap* (kbd "M-?") xref-find-references)
    (define-key *default-keymap* (kbd "C-M-.") xref-find-apropos)
    (define-key *default-keymap* (kbd "M-g .") xref-find-by-kind)
    (define-key *default-keymap* (kbd "M-g M-.") xref-find-by-kind)
    (define-key *default-keymap* (kbd "C-x 4 .")
      xref-find-definitions-other-window)
    (define-key *default-keymap* (kbd "C-x 5 .")
      xref-find-definitions-other-frame)

    ;;----------------------------------------------------------------
    ;; Match collection
    ;;----------------------------------------------------------------

    ;;----------------------------------------------------------------
    ;; References in a directory and matches in a directory
    ;; (`xref.el:2069'-`:2180', `:2355'-`:2373')
    ;;----------------------------------------------------------------

    (define (xref-references-in-directory-semantic symbol dir)
      "Find all references to SYMBOL in directory DIR.
Return a list of xref values.

This function uses the Semantic Symbol Reference API, see
`semantic-symref-tool-alist' for details on which tools are used,
and when."
      (error "semantic/symref is not ported"))

    (define (xref-references-in-directory-grep symbol dir)
      "Find all references to SYMBOL in directory DIR using find and grep.
Return a list of xref values.  The files in DIR are filtered according
to its project's list of ignore patterns (as returned by
`project-ignores'), or the default ignores if there is no project."
      (let ((ignores (%xref-project-ignores (%xref-project-current #f dir)
                                            dir)))
        (xref-matches-in-directory (regexp-quote symbol) "*" dir ignores
                                   'symbol)))

    (define-custom *xref-references-in-directory-function*
      xref-references-in-directory-grep
      "Function to find all references to a symbol in a directory.
It should take two string arguments: SYMBOL and DIR.
And return a list of xref values representing all code references to
SYMBOL in files under DIR."
      :type '(choice
              (const :tag "Using Grep via Find" xref-references-in-directory-grep)
              (const :tag "Using Semantic Symbol Reference API"
                     xref-references-in-directory-semantic)
              function)
      :version "31.1")

    (define (xref-references-in-directory symbol dir)
      "Find all references to SYMBOL in directory DIR.
See `xref-references-in-directory-function' for the implementation.
Return a list of xref values."
      (cl-assert (directory-name-p dir))
      ((*xref-references-in-directory-function*) symbol dir))

    (define-obsolete-function-alias
      xref-collect-references xref-references-in-directory "27.1")

    (define (xref-matches-in-directory regexp files dir ignores . rest)
      "Find all matches for REGEXP in directory DIR.
Return a list of xref values.
Only files matching some of FILES and none of IGNORES are searched.
FILES is a string with glob patterns separated by spaces.
IGNORES is a list of glob patterns for files to ignore.
If DELIMITED is `symbol', only select matches that span full symbols."
      (let ((delimited (if (pair? rest) (car rest) #f)))
        (grep-compute-defaults)
        (parameterize
            ((*grep-find-template*
              (replace-regexp-in-string
               "<C>" "<C> -E" (*grep-find-template*) #t #t))
             (*grep-highlight-matches* #f))
          (let* ((command (xref--rgrep-command
                           (xref--regexp-to-extended regexp)
                           files "." ignores))
                 (local-dir (directory-file-name
                             (file-name-unquote
                              (file-local-name (expand-file-name dir)))))
                 (hits-regexp (if (eq? delimited 'symbol)
                                  (format "\\_<%s\\_>" regexp)
                                  regexp))
                 (buf (get-buffer-create " *xref-grep*"))
                 (grep-entry (car grep-regexp-alist))
                 (grep-re (car grep-entry))
                 (file-group (cadr grep-entry))
                 (line-group (caddr grep-entry))
                 (status #f)
                 (hits #f))
            (with-current-buffer buf
              (erase-buffer)
              (set!buffer-default-directory (current-buffer) dir)
              (set! status
                    (process-file-shell-command command #f #t))
              (set! hits (xref--parse-hits grep-re line-group file-group
                                           status local-dir)))
            (xref--convert-hits (xref--sort-hits hits) hits-regexp)))))

    (define-obsolete-function-alias
      xref-collect-matches xref-matches-in-directory "27.1")

    (define-custom *xref-search-program-alist*
      '((grep . "xargs -0 grep <C> --null -snHE -e <R>")
        (ripgrep . "xargs -0 rg <C> --null -nH --no-heading --no-messages -g '!*/' -e <R>")
        (ugrep . "xargs -0 ugrep <C> --null -ns -e <R>"))
      "Association list mapping program identifiers to command templates."
      :type '(repeat
              (cons (symbol :tag "Program identifier")
                    (string :tag "Command template")))
      :version "29.1"
      :package-version '(xref . "1.0.4"))

    (define-custom *xref-search-program* 'grep
      "The program to use for regexp search inside files."
      :type '(choice
              (const :tag "Use Grep" grep)
              (const :tag "Use ripgrep" ripgrep)
              (const :tag "Use ugrep" ugrep)
              (symbol :tag "User defined"))
      :version "28.1"
      :package-version '(xref . "1.0.4"))

    (define-syntax xref--with-connection-local-variables
      (syntax-rules ()
        ((_ body ...)
         (with-connection-local-variables body ...))))

    (define *xref--last-file-buffer* (make-parameter #f))
    (define *xref--temp-buffer-file-name* (make-parameter #f))
    (define (xref--temp-buffer-file-name)
      (buffer-local-value (current-buffer) 'xref--temp-buffer-file-name
                          (*xref--temp-buffer-file-name*)))
    (define (set!xref--temp-buffer-file-name value)
      (set-buffer-local-value! (current-buffer) 'xref--temp-buffer-file-name
                               value))
    (define *xref--hits-remote-id* (make-parameter #f))
    (define *xref--hits-file-prefix* (make-parameter #f))
    ;; ^ `let`/`setq-local`-bound variables in Emacs; arguments to the
    ;; collection helpers here rather than true globals.

    (define (xref-matches-in-files regexp files)
      "Find all matches for REGEXP in FILES.
Return a list of xref values."
      (when (not (pair? files)) (error "`files' must be a non-empty list"))
      (let* ((output (get-buffer-create " *project grep output*"))
             (grep-re (car (car grep-regexp-alist)))
             (file-group (cadr (car grep-regexp-alist)))
             (line-group (caddr (car grep-regexp-alist)))
             (hits #f)
             (dir (if (file-name-absolute-p (car files))
                      (file-name-directory (car files))
                      (default-directory)))
             (remote-id (file-remote-p dir))
             (command
              (parameterize ((*grep-highlight-matches* #f))
                (grep-expand-template
                 (cdr (or (assoc (*xref-search-program*)
                                 (*xref-search-program-alist*))
                          (user-error "Unknown search program `%s'"
                                      (*xref-search-program*))))
                 (xref--regexp-to-extended regexp)))))
        (when remote-id
          (set! files (mapcar (if (string-prefix-p "/" dir)
                                  file-local-name
                                  file-local-name)
                              files)))
        (when (file-name-quoted-p (car files))
          (set! files (mapcar file-name-unquote files)))
        (with-current-buffer output
          (erase-buffer)
          (let ((status
                 (with-temp-buffer
                   (insert (mapconcat identity files "\0"))
                   (set!buffer-default-directory (current-buffer) dir)
                   (xref--with-connection-local-variables
                    (xref--process-file-region (point-min) (point-max)
                                               shell-file-name output #f
                                               shell-command-switch command)))))
            (set! hits (xref--parse-hits grep-re line-group file-group
                                         status)))
          (xref--convert-hits (xref--sort-hits hits) regexp))))

    (define (xref--parse-hits grep-re line-group file-group status . rest)
      (let ((parent-dir (and (pair? rest) (car rest)))
            (hits '()))
        (goto-char (point-min))
        (when (and (/= (point-min) (point-max))
                   (not (looking-at grep-re))
                   (not (looking-at ".*[bB]inary file.* matches")))
          (user-error "Search failed with status %d: %s" status
                      (buffer-substring (point-min) (line-end-position))))
        (while-e (re-search-forward grep-re #f #t)
          (set! hits
                (cons (list (string->number (match-string line-group))
                            (if parent-dir
                                (concat parent-dir
                                        (substring (match-string file-group) 1))
                                (match-string file-group))
                            (buffer-substring-no-properties
                             (point) (line-end-position)))
                      hits)))
        (reverse hits)))

    (define (xref--sort-hits hits)
      (sort hits
            (lambda (h1 h2)
              (string< (cadr h1) (cadr h2)))))

    (define (xref--process-file-region start end program . rest)
      (let* ((buffer (if (pair? rest) (car rest) #f))
             (display (if (and (pair? rest) (pair? (cdr rest)))
                          (cadr rest) #f))
             (args (if (and (pair? rest) (pair? (cdr rest))
                            (pair? (cddr rest)))
                       (cddr rest) '())))
        (if (not (file-remote-p (default-directory)))
            (apply call-process-region start end program #f buffer display args)
            (let ((infile (make-temp-file "ppfr")))
              (dynamic-wind
                (lambda () #f)
                (lambda ()
                  (write-region start end infile)
                  (apply process-file program infile buffer display args))
                (lambda () (delete-file infile)))))))

    (define (xref--rgrep-command regexp files dir ignores)
      (cl-assert (not (string-match-p "\\`~" dir)))
      ;; `shell-quote-argument' quotes the tilde as well.
      (grep-expand-template
       (*grep-find-template*)
       regexp
       (concat (shell-quote-argument "(")
               " " (*find-name-arg*) " "
               (mapconcat
                shell-quote-argument
                (split-string files)
                (concat " -o " (*find-name-arg*) " "))
               " "
               (shell-quote-argument ")"))
       (shell-quote-argument dir)
       (xref--find-ignores-arguments ignores dir)))

    (define (xref--find-ignores-arguments ignores dir)
      "Convert IGNORES and DIR to a list of arguments for `find'.
IGNORES is a list of glob patterns. DIR is an absolute
directory, used as the root of the ignore globs."
      (cl-assert (not (string-match-p "\\`~" dir)))
      (if (%xref-nil? ignores)
          ""
          (let ((dir (file-name-as-directory dir)))
            (concat
             (shell-quote-argument "(")
             " -path "
             (mapconcat
              (lambda (ignore)
                (when (string-match-p "/\\'" ignore)
                  (set! ignore (concat ignore "*")))
                (shell-quote-argument
                 (if (string-match "\\`\\./" ignore)
                     (replace-match dir #t #t ignore)
                     (if (string-prefix-p "*" ignore)
                         ignore
                         (concat "*/" ignore)))))
              ignores
              " -o -path ")
             " "
             (shell-quote-argument ")")
             " -prune -o "))))

    (define (xref--regexp-to-extended str)
      (replace-regexp-in-string
       (rx (zero-or-more "\\\\") (opt "\\" (any "[]"))
           (or (seq "[" (+? nonl) "]") (group (opt "\\") (any "(){|}"))))
       (lambda (str)
         (cond
          ((not (match-beginning 1)) str)
          ((= (string-length (match-string 1 str)) 2)
           (concat (substring str 0 (match-beginning 1))
                   (substring (match-string 1 str) 1 2)))
          (else
           (concat (substring str 0 (match-beginning 1))
                   "\\"
                   (match-string 1 str)))))
       str #t #t))

    (define (xref--regexp-syntax-dependent-p str)
      "Return non-nil when STR depends on the buffer's syntax."
      (parameterize ((*case-fold-search* #f))
        (string-match-p
         (rx (or string-start (not (in #\\)))
             (0+ (= 2 #\\))
             #\\
             (in #\b #\B #\< #\> #\w #\W #\_ #\s #\S))
         str)))

    (define (xref--convert-hits hits regexp)
      (let ((tmp-buffer (generate-new-buffer " *xref-temp*"))
            (syntax-needed (xref--regexp-syntax-dependent-p regexp)))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (parameterize ((*xref--last-file-buffer* #f)
                           (*xref--hits-remote-id*
                            (file-remote-p (default-directory)))
                           (*xref--hits-file-prefix*
                            (if (and (pair? hits)
                                     (file-name-absolute-p (cadar hits)))
                                (file-remote-p (default-directory))
                                (expand-file-name (default-directory)))))
              (mapcan (lambda (hit)
                        (xref--collect-matches hit regexp tmp-buffer
                                               syntax-needed))
                      hits)))
          (lambda () (kill-buffer tmp-buffer)))))

    (define (xref--collect-matches hit regexp tmp-buffer syntax-needed)
      (let* ((line (car hit))
             (file (cadr hit))
             (text (caddr hit))
             (file (and file (concat (*xref--hits-file-prefix*) file)))
             (buf (xref--find-file-buffer file)))
        (if buf
            (with-current-buffer buf
              (save-excursion
                (save-restriction
                  (widen)
                  (goto-char (point-min))
                  (forward-line (- line 1))
                  (xref--collect-matches-1
                   regexp file line (line-beginning-position)
                   (line-end-position) syntax-needed))))
            (with-current-buffer tmp-buffer
              (let ((*inhibit-modification-hooks* #t))
                (erase-buffer)
                (when (and syntax-needed
                           (not (equal? file (xref--temp-buffer-file-name))))
                  (insert-file-contents file #f 0 200)
                  (let ((old-name (buffer-file-name)))
                    (dynamic-wind
                      (lambda ()
                        (set!buffer-file-name (current-buffer) file))
                      (lambda ()
                        (parameterize ((*inhibit-message* #t))
                          (ignore-errors (set-auto-mode #t))))
                      (lambda ()
                        (set!buffer-file-name (current-buffer) old-name))))
                  (set!xref--temp-buffer-file-name file)
                  (set!buffer-read-only (current-buffer) #f)
                  (erase-buffer))
                (insert text))
              (goto-char (point-min))
              (when syntax-needed
                (syntax-ppss-flush-cache (point)))
              (xref--collect-matches-1
               regexp file line (point) (point-max) syntax-needed)))))

    (define (xref--collect-matches-1 regexp file line line-beg line-end
                                     syntax-needed)
      (let ((matches '())
            (stop #f)
            (beg #f)
            (end #f)
            (last-beg #f)
            (last-end #f)
            (summary-end #f))
        (when syntax-needed
          (syntax-propertize line-end))
        (while-e (not stop)
          (if (and
               (not (and last-beg (eqv? end line-beg)))
               (re-search-forward regexp line-end #t))
              (begin
                (set! beg (match-beginning 0))
                (set! end (match-end 0))
                (set! summary-end beg))
              (begin
                (set! stop #t)
                (set! summary-end line-end)))
          (when last-beg
            (let* ((beg-column (- last-beg line-beg))
                   (end-column (- last-end line-beg))
                   (summary-start (if (pair? matches) last-beg line-beg))
                   (summary (buffer-substring summary-start summary-end))
                   (loc (xref-make-file-location file line beg-column)))
              (add-face-text-property (- last-beg summary-start)
                                      (- last-end summary-start)
                                      'xref-match #t summary)
              (set! matches
                    (cons (xref-make-match
                           summary loc (- end-column beg-column))
                          matches))))
          (set! last-beg beg)
          (set! last-end end))
        (reverse matches)))

    (define (xref--find-file-buffer file)
      (let ((last (*xref--last-file-buffer*)))
        (unless (and (pair? last) (equal? (car last) file))
          (let ((buf (get-file-buffer file)))
          (when (and buf
                     (or (buffer-modified-p buf)
                         (unless (*xref--hits-remote-id*)
                           (not (verify-visited-file-modtime buf)))))
            (set! buf #f))
          (*xref--last-file-buffer* (cons file buf)))))
      (cdr (*xref--last-file-buffer*)))

    ;; `display-buffer' resolves the action functions in
    ;; `xref--show-pos-in-buf' through this registry.
    (register-display-buffer-action!
     'xref--display-buffer-in-other-window
     xref--display-buffer-in-other-window)
    (register-display-buffer-action!
     'xref--display-buffer-in-window xref--display-buffer-in-window)
    ))
