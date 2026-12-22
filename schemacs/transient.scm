(define-library (schemacs transient)
  ;; Port of GNU Emacs's built-in `lisp/transient.el' (v0.13.9-11-
  ;; gc851a68-builtin). Upstream: <https://github.com/magit/transient>.
  ;;
  ;; Transient is the keyboard-driven menu library Magit is built on;
  ;; it is ported because `magit-mode' and everything above it stand
  ;; on it. Tranche 1 was everything that needs no display and no
  ;; command loop: the options, the faces, the persistence of
  ;; values/levels/history, and the object class hierarchy. Tranche 2
  ;; is the Define section - the definition macros, the spec parser,
  ;; layout storage and the Edit commands - which still needs no
  ;; display. The rest of the file - the Variables, Identities and
  ;; Keymaps sections, the setup and display machinery, the infix
  ;; types and the pre-commands - follows in the file's own order in
  ;; later tranches.
  ;;
  ;; **Tranche 2's representation departure**: Emacs's parser
  ;; functions return `eval`able forms and the runtime entry points
  ;; `eval` them. Here the parser returns a *marked description* (see
  ;; the "Define" section) that the macros emit as an expression and
  ;; that `transient-parse-suffix' turns into values. Generated
  ;; commands keep Emacs's names and representation - interned
  ;; `transient:PREFIX:KEY[:N]' / `transient:PREFIX:ARGUMENT' symbols,
  ;; defined by top-level `define-command'/`define-alias' forms the
  ;; macro expansion emits beside the layout, since Scheme has no
  ;; function cells. The one residual is a runtime-parsed inline lambda
  ;; (a closure has no source for an interactive entry). Both are in
  ;; DEPARTURES.md.
  ;;
  ;; **Options are `define-custom' parameters with Emacs's names.** The
  ;; tree's convention (top of AGENTS.md): a user option's Emacs name is
  ;; what a user writes in an init file, so it keeps that name and is
  ;; *read by calling it* - `(transient-show-menu)', not
  ;; `transient-show-menu'. A `let' of one is a `parameterize'.
  ;;
  ;; **Plain `defvar's are plain defines.** `transient-values',
  ;; `transient-levels' and `transient-history' are defvars in Emacs,
  ;; only ever `setq'ed, so they are plain variables here.
  ;;
  ;; **The one Lisp-1 collision**: Emacs has an option
  ;; `transient-save-history' and a function of the same name. The
  ;; option keeps the name (it is the user interface); the function is
  ;; `transient--save-history' here.
  ;;
  ;; **`transient--pp-to-file''s `print-level'/`print-length' bindings
  ;; are not carried**: this tree's printer has no truncation
  ;; (`print.scm''s header says so), and the values written are small.
  ;; `pp-default-function` is a parameter, bound with `parameterize`,
  ;; and `fill-column`'s dynamic binding is the fill library's
  ;; `*fill-column-override*`.
  ;;
  ;; **`transient--with-emergency-exit`** is carried as a macro now
  ;; because the rest of the file is written around it; its
  ;; `transient--emergency-exit` arrives with the exit machinery, so a
  ;; use before then is an unbound variable, not a load error.

  (import (scheme base)
          (only (schemacs custom) define-custom defgroup
                custom-initialize-default)
          (only (guile) caddr cdddr datum->syntax eval current-module
                resolve-module gensym make-hash-table hashq-ref hashq-set!
                set-procedure-property! syntax syntax->datum
                quasisyntax syntax-case unsyntax unsyntax-splicing)
          (only (schemacs data) keywordp string-to-number stringp natnump
                default-boundp default-value)
          (only (schemacs buffer) current-buffer local-variable-p
                set-buffer-local-value! buffer-local-value hook-value
                buffer-file-name set!buffer-file-name set-buffer
                major-mode current-buffer
                kill-local-variable get-buffer with-current-buffer
                get-buffer-create erase-buffer buffer-live-p
                *case-fold-search*)
          (only (schemacs files)
                locate-user-emacs-file with-temp-file make-directory
                insert-file-contents *kill-emacs-hook*
                expand-file-name file-local-name kill-buffer
                read-file-name read-directory-name)
          (only (schemacs fileio) file-exists-p file-name-directory)
          (only (schemacs editfns) with-demoted-errors
                buffer-substring point point-min point-max format message
                propertize bobp goto-char insert save-excursion
                *inhibit-message*)
          (only (schemacs eval) funcall)
          (only (schemacs core subr-x) string-join string-remove-suffix
                when-let* if-let* and-let* thread-last)
          (only (schemacs font-lock) font-lock-add-keywords)
          (only (schemacs subr) error-message-string
                add-hook remove-hook run-hooks
                split-string ignore-errors string-replace string-trim-left
                with-temp-buffer delete-dups
                user-error car-safe string-suffix-p delq ensure-list all
                assq-delete-all remove
                butlast listify-key-sequence string-trim copy-tree
                *minor-mode-list* alist-get posn-point event-start
                string-prefix-p)
          (only (schemacs dispnew) noninteractive ding)
          (only (schemacs core byte-run) define-obsolete-variable-alias)
          (only (schemacs lread) read-from-string)
          (only (schemacs fns) sort string< copy-sequence take drop
                string-equal string-search
                mapcan mapc mapconcat nth nconc vconcat plist-get plist-put %assq
                concat symbol-name length= length> %length %substring
                delete buffer-line-statistics)
          (only (schemacs core pp) pp pp-28 pp-default-function)
          (only (schemacs textmodes fill) *fill-column-override*)
          (only (schemacs textmodes string-edit) string-edit)
          (only (schemacs faces) defface face-attribute facep face-foreground
                *window-system*)
          (only (schemacs core debug) debug)
          (only (schemacs core eieio) defclass cl-defgeneric cl-defmethod
                %eieio-class-constructor
                oref oset oref-default with-slots slot-value
                slot-boundp slot-exists-p slot-makeunbound child-of-class-p
                clone eieio-object-p eieio--unbound)
          (only (schemacs core easy-mmode) define-minor-mode)
          (only (schemacs core warnings) display-warning)
          (only (schemacs core cl-macs) cl-assert cl-typep
                cl-typecase cl-etypecase)
          (only (schemacs core cl-seq) cl-position cl-remove-if-not
                cl-find-if cl-substitute)
          (only (schemacs core nadvice) advice--cd*r
                advice-add advice-remove add-function remove-function)
          (only (schemacs keymap) defvar-keymap define-keymap
                make-sparse-keymap set-keymap-parent keymap-parent
                define-key keymap-set lookup-key keymapp
                make-composed-keymap key-description map-keymap-internal)
          (only (schemacs simple) *this-command* *real-this-command*
                *this-original-command* pending-uarg copy-region-as-kill
                scroll-up-command scroll-down-command)
          (only (schemacs keyboard) *overriding-terminal-local-map*
                *unread-command-events* *this-command-keys* sit-for
                this-command-keys this-single-command-keys
                this-command-keys-vector
                ;; The quit kludge's `add-function` place: Emacs reaches
                ;; the global through its obarray, and the nadvice port
                ;; resolves a place through the caller's *imports*
                ;; (nadvice.scm's `advice--variable-in`).
                command-error-function
                recursive-edit exit-recursive-edit
                internal-push-keymap internal-pop-keymap keymap-lookup
                function-key-translate)
          (only (schemacs frame) *pre-command-hook* *post-command-hook*
                selected-window select-window window-live-p
                set-window-parameter window-buffer window-parameter
                window-parent delete-frame frame-height window-frame
                window-height window-body-width window-body-height
                window-box-width window-box-height
                selected-frame window-list)
          (only (schemacs window) with-selected-window
                window-full-height-p
                *window-resize-pixelwise*
                display-buffer delete-window
                other-window quit-window set-window-configuration
                current-window-configuration *temp-buffer-window-setup-hook*)
          (only (schemacs minibuffer) minibuffer-depth
                minibuffer-selected-window *minibuffer-setup-hook*
                *minibuffer-exit-hook*
                read-from-minibuffer completing-read active-minibuffer-window
                make<history> history-entries
                register-history-parameter!
                read--expression
                *enable-recursive-minibuffers*)
          (only (schemacs core crm) completing-read-multiple)
          (only (schemacs mouse) mouse-event-p)
          (only (schemacs textprop) get-text-property text-property-not-all
                add-face-text-property)
          (only (schemacs core timer) run-at-time cancel-timer)
          (only (schemacs version) emacs-major-version)
          (only (schemacs core derived) derived-mode-p)
          (only (schemacs xdisp) *message-log-max* fit-window-to-buffer
                fit-frame-to-buffer fit-window-to-buffer-horizontally
                string-pixel-width)
          (only (schemacs eval) *debugger*)
          (only (schemacs core seq) seq-some seq-keep seq-difference
                seq-remove seq-set-equal-p)
          (only (schemacs core pcase) pcase-exhaustive pcase-let*)
          (only (schemacs core syntax-macros) prog1)
          (only (oop goops) <symbol> <string> <integer>)
          (only (schemacs print) prin1-to-string)
          (only (schemacs international mule-util) truncate-string-to-width)
          (only (schemacs doc) documentation)
          (only (schemacs format-spec) format-spec)
          (only (schemacs indentc) current-column)
          (only (schemacs button) define-button-type make-text-button
                forward-button backward-button button-at button-label)
          (only (schemacs face-remap) face-remap-reset-base
                face-remap-add-relative)
          (only (schemacs core cond-star) cond*)
          (only (schemacs search) string-match string-match-p match-string
                replace-match save-match-data looking-back
                re-search-forward match-beginning)
          (only (schemacs symbol-props) get put)
          (only (schemacs character) kbd event-basic-type char-to-string)
          (only (schemacs help) help-buffer with-help-window
                substitute-command-keys help-window-select)
          (only (schemacs help-fns) describe-function)
          (only (schemacs isearch) isearch)
          (only (schemacs core regexp-opt) regexp-opt)
          (only (schemacs custom) custom--setter)
          (only (schemacs command) quit-condition? define-alias define-command
                command-record-named command-record-of command-type?
                command-name command-doc-string
                command-advice-add! command-advice-remove!
                advice-eval-interactive-spec *last-command-event*
                current-prefix-arg))

  (export transient-version

          transient-show-menu
          transient-enable-menu-navigation
          transient-navigate-to-group-descriptions
          transient-describe-menu
          transient-select-menu-window
          transient-display-buffer-action
          transient-minimal-frame-width
          transient-mode-line-format
          transient-show-common-commands
          transient-show-during-minibuffer-read
          transient-show-docstring-format
          transient-read-with-initial-input
          transient-prefer-reading-value
          transient-highlight-mismatched-keys
          transient-highlight-higher-levels
          transient-substitute-key-function
          transient-semantic-coloring
          transient-detect-key-conflicts
          transient-error-on-insert-failure
          transient-align-variable-pitch
          transient-force-fixed-pitch
          transient-force-single-column
          transient-use-accessible-values
          transient-use-accessible-formats
          transient-default-level
          transient-levels-file
          transient-values-file
          transient-history-file
          transient-history-limit
          transient-save-history
          transient-show-popup transient-enable-popup-navigation
          transient--read-file-contents transient--pp-to-file

          transient-values transient-save-values
          transient-levels transient-save-levels
          transient-history transient--save-history
          transient-maybe-save-history

          transient-object <transient-object>
          transient-prefix <transient-prefix>
          transient-child <transient-child>
          transient-suffix <transient-suffix>
          transient-information <transient-information>
          transient-information* <transient-information*>
          transient-infix <transient-infix>
          transient-argument <transient-argument>
          transient-switch <transient-switch>
          transient-option <transient-option>
          transient-variable <transient-variable>
          transient-switches <transient-switches>
          transient-files <transient-files>
          transient-value-preset <transient-value-preset>
          transient-describe-target <transient-describe-target>
          transient-group <transient-group>
          transient-column <transient-column>
          transient-row <transient-row>
          transient-columns <transient-columns>
          transient-subgroups <transient-subgroups>

          transient-define-prefix transient-define-group
          transient-define-suffix transient-augment-suffix
          transient-define-infix transient-define-argument
          transient--expand-define-args
          transient--parse-child transient--parse-group
          transient--parse-suffix transient--derive-shortarg
          transient-command-completion-not-suffix-only-p
          transient--suffix-only
          transient--set-layout transient--get-layout
          transient--get-children transient-parse-suffix
          transient--symbol-value transient--suffixes
          transient-parse-suffixes
          transient--insert-suffix transient-insert-suffix
          transient-append-suffix transient-replace-suffix
          transient-inline-group transient-remove-suffix
          transient-suffix-put transient-get-suffix
          transient--suffix-props transient--locate-child
          transient--match-child transient--nth
          transient--suffix-key transient--command-key
          transient--suffix-prototype transient-set-default-level

          transient-current-prefix transient-current-command
          transient-current-suffixes
          *transient-exit-hook* *transient-post-exit-hook*
          *transient-setup-buffer-hook*
          transient-active-prefix transient-prefix-object
          transient-suffix-object
          transient-common-command-prefix transient-common-commands
          transient-base-map transient-map transient-edit-map
          transient-sticky-map transient-popup-navigation-map
          transient-button-map transient-resume-mode-map
          transient-predicate-map
          transient--suffix-predicate

          ;; Setup, Flow-Control and Pre-Commands
          transient-setup transient-setup-children
          transient--env-apply transient--init-transient
          transient--init-keymaps transient--init-objects
          transient--init-prefix transient--init-suffixes
          transient--flatten-suffixes transient--init-child
          transient--init-group transient--init-suffix
          transient--init-suffix-key transient--use-level-p
          transient--use-suffix-p transient--inapt-suffix-p
          transient--do-suffix-p transient--load-command-if-autoload
          transient--setup-transient transient--refresh-transient
          transient--pre-command transient--pre-exit transient--export
          transient--suspend-override transient--resume-override
          transient--recursive-edit transient--with-suspended-override
          transient--with-emergency-exit
          transient--wrap-command transient--advise-this-command
          transient--premature-post-command transient--post-command
          transient--post-exit transient--stack-push transient--stack-pop
          transient--stack-zap transient--redisplay
          transient--timer-start transient--timer-cancel
          transient--register-suffix!
          transient--debug transient--exit-and-debug
          transient--emergency-exit transient--quit-kludge
          transient--call-pre-command transient--get-pre-command
          transient--resolve-pre-command transient--do-stay
          transient--do-noop transient--do-warn transient--do-warn-inapt
          transient--do-call transient--do-return transient--do-exit
          transient--do-leave transient--do-push-button
          transient--do-recurse transient--do-stack transient--do-replace
          transient--do-suspend transient--do-quit-one
          transient--do-quit-all transient--do-move transient--do-scroll
          transient--do-mouse transient--do-minus

          transient-noop transient-undefined transient-inapt
          transient--invalid transient-inhibit-move
          transient-quit-all transient-quit-one transient-quit-seq
          transient-update transient-show transient-push-button
          transient-suspend transient-resume
          transient-resume-mode transient-resume-mode-variable
          set!transient-resume-mode-variable! transient-resume-mode-hook
          transient-help transient-describe
          transient-set-level transient-toggle-level-limit
          transient-set transient-set-and-exit transient-save
          transient-save-and-exit transient-reset
          transient-history-next transient-history-prev transient-preset
          transient-toggle-common transient-toggle-docstrings
          transient-toggle-debug transient-copy-menu-text
          transient-echo-arguments
          transient--showp transient--helpp transient--docsp
          transient--all-levels-p transient--refreshp
          transient--debug-enabled

          transient-init-value transient--extract-value
          transient-default-value transient-infix-read
          transient-read-file transient-read-existing-file
          transient-read-directory transient-read-existing-directory
          transient-read-number-N0 transient-read-number-N+
          transient--read-number-N transient-read-date
          transient-read-string-from-buffer transient-prompt
          transient-infix-set transient-prefix-set transient-set-value
          transient--maybe-set-value transient-save-value
          transient-reset-value transient-args transient-prefix-value
          transient-suffixes transient-get-value
          transient--get-extended-value transient--get-savable-value
          transient--get-wrapped-value transient-infix-value
          transient-arg-value
          transient-init-return transient-init-scope transient-scope
          transient--history-key transient--history-push
          transient--history-init
          ;; Format, and the Help/Menu Navigation/Compatibility pieces it
          ;; calls (`transient.el:4612'-`:5619').
          transient--format-hint transient-format transient-format-key
          transient-format-description transient-format-value
          transient-format-inapt transient-argument-face
          transient-value-face transient--insert-menu
          transient--mode-line-format transient--separator-line
          transient--prefix-color transient-with-shadowed-buffer
          transient--insert-groups transient--active-suffixes
          transient--insert-group transient--get-format
          transient--get-description transient--get-face
          transient--add-face transient--key-face
          transient--key-unreachable-p transient--lookup-key
          transient--maybe-pad-keys transient--column-stops
          transient--align-to transient-command-summary-or-name
          transient-get-summary transient--insert-help
          transient-buttonize transient--goto-button
          transient--match-button transient--button-help-echo
          transient--force-fixed-pitch transient--seq-reductions-from
          transient--mapn
          ;; Help, Menu Navigation and Compatibility
          ;; (`transient.el:5167'-`:5619').
          transient-show-help transient-with-help-window
          transient--display-help transient--describe-function
          transient--show-manual transient--show-manpage
          transient--goto-argument-description
          transient-scroll-up transient-scroll-down
          transient-backward-button transient-forward-button
          transient--button-move-echo
          transient-isearch-forward transient-isearch-backward
          transient--isearch-setup transient--isearch-exit
          transient--edebug-command-p
          transient--suspend-text-conversion-style
          transient--suspend-which-key-mode transient--resume-which-key-mode
          transient-bind-q-to-quit transient-rebind-quit-commands
          transient-font-lock-keywords
          transient-lisp-variable transient-cons-option
          *transient--max-group-level* *transient--pending-group*
          *transient--prefix*)

  (begin

    ;;----------------------------------------------------------------
    ;;;; Frontmatter
    ;;----------------------------------------------------------------

    (define transient-version "v0.13.9-11-gc851a68-builtin")

    (define (transient--exit-and-debug . args)
      ;; GNU Emacs's `transient--exit-and-debug` (`transient.el:82'):
      ;; "Exit the current transient command after an error occurred."
      ;; It is what `transient--with-emergency-exit` binds `debugger`
      ;; to, so that entering the debugger from inside a transient
      ;; tears the transient down first.
      (transient--emergency-exit ':debugger)
      (apply debug args))

    (define-syntax transient--with-emergency-exit
      ;; GNU Emacs's `transient--with-emergency-exit'
      ;; (`transient.el:70'): run BODY, and if an error escapes, exit
      ;; the transient before re-signalling. A quit is not an error in
      ;; Emacs and must not trigger the emergency exit; the tree's
      ;; `quit-condition?' is how that is asked here.
      ;;
      ;; The C takes an optional leading ID keyword, passed to
      ;; `transient--emergency-exit' for its message. ID is tested at
      ;; expansion time, as the C's `(keywordp id)' is. **The output is
      ;; built with `quasisyntax', not a backquoted datum**: a raw
      ;; symbol in a binding position (`parameterize' here) is
      ;; "encountered raw symbol in macro output" to psyntax.
      (lambda (stx)
        (define (id-keyword? x)
          (and (symbol? x) (keywordp x)))
        (syntax-case stx ()
          ((_ first rest ...) (id-keyword? (syntax->datum #'first))
           #`(guard (e ((quit-condition? e) (raise e))
                       (else (transient--emergency-exit (quote first))
                             (raise e)))
                (parameterize ((*debugger* transient--exit-and-debug))
                  rest ...)))
          ((_ body ...)
           #`(guard (e ((quit-condition? e) (raise e))
                       (else (transient--emergency-exit #f) (raise e)))
                (parameterize ((*debugger* transient--exit-and-debug))
                  body ...))))))

    ;;----------------------------------------------------------------
    ;;;; Options
    ;;----------------------------------------------------------------

    (defgroup transient ()
      "Transient commands."
      :group 'extensions)

    (define-custom transient-show-menu #t
      "Whether and when to show transient's menu in a buffer.

\\<transient-map>\\
- If t (the default), then show the buffer as soon as a transient
  prefix command is invoked.

- If nil, then do not show the buffer unless the user explicitly
  requests it, by pressing \\[transient-show] or a prefix key.

- If a number, then delay displaying the buffer and instead show
  a brief one-line summary.  If zero or negative, then suppress
  even showing that summary and display the pressed key only.

  Show the buffer once the user explicitly requests it by pressing
  \\[transient-show] or a prefix key.  Unless zero, then also show the buffer
  after that many seconds of inactivity (using the absolute value)."
      :package-version '(transient . "0.1.0")
      :group 'transient
      :type '(choice (const :tag "Instantly" #t)
                     (const :tag "On demand" #f)
                     (const :tag "On demand (no summary)" 0)
                     (number :tag "After delay" 1)))

    (define-custom transient-enable-menu-navigation 'verbose
      "Whether navigation commands are enabled in the menu buffer.

If the value is `verbose' (the default), show additional documentation
about the command at point in the echo area.  If this would result in
the same documentation, which is being displayed inside the menu buffer,
to be duplicated in the echo area, then `verbose' forgoes doing so.
Use `force-verbose' to echo even such documentation.  If `t', enable
navigation, but without echoing any documentation.

While a transient is active, the menu buffer is (by default) not the
current buffer, making it necessary to use dedicated commands to act
on that buffer itself.  If this option is non-nil, then the following
bindings are available:

\\<transient-popup-navigation-map>\\
- \\[transient-backward-button] moves the cursor to the previous suffix.
- \\[transient-forward-button] moves the cursor to the next suffix.
- \\[transient-push-button] invokes the suffix the cursor is on.
- \\`<mouse-1>' and \\`<mouse-2>' invoke the clicked on suffix.
- \\[transient-isearch-backward]\\
 and \\[transient-isearch-forward] start isearch in the menu buffer.

\\`<mouse-1>' and \\`<mouse-2>' are bound in `transient-button-map'.
All other bindings are in `transient-popup-navigation-map'.

Instead of \\`RET', \\`M-RET' is used to invoke the suffix command at point by
default, because if a transient allows the invocation of non-suffixes,
then it is likely that the user would want the former do what it would
do if no transient were active."
      :package-version '(transient . "0.7.8")
      :group 'transient
      :type '(choice
              (const :tag "Enable navigation and force showing summary" force-verbose)
              (const :tag "Enable navigation and enable showing summary" verbose)
              (const :tag "Enable navigation commands" #t)
              (const :tag "Disable navigation commands" #f)))

    (define-custom transient-navigate-to-group-descriptions #f
      "Whether menu navigation commands stop at group descriptions.

If `transient-enable-menu-navigation' is non-nil, which it is by default,
\\<transient-popup-navigation-map>\\
then \\[transient-backward-button] and \\[transient-forward-button] move \\
from suffix to suffix.  When this option is
non-nil as well, then they additionally stop at group descriptions.  This
is useful for visually impaired users, who use a braille or audio output
device."
      :package-version '(transient . "0.13.0")
      :group 'transient
      :type 'boolean)

    (define-custom transient-describe-menu #f
      "Whether to begin the menu buffer with a very short description.

When this is non-nil, then the menu buffer begins with a short
description.  Ideally this is a string written exactly for that
purpose, but because this is a new feature, most menu commands
do not provide that yet.  In that case the first line of the prefix
command's docstring is used as fallback.  If the value is `docstring',
then the docstring is used even if a description is available."
      :package-version '(transient . "0.13.0")
      :group 'transient
      :type '(choice (const :tag "Insert description" #t)
                     (const :tag "Insert docstring summary" docstring)
                     (const :tag "Do not insert description" #f)))

    (define-custom transient-select-menu-window #f
      "Whether to select the window displaying the transient menu.

Enabling this is discouraged, except for users of braille output
devises.  Note that enabling this, or alternatively selecting the
menu window on demand, are both unnecessary, to be able to move
the cursor in the menu.  See `transient-enable-menu-navigation'."
      :package-version '(transient . "0.13.0")
      :group 'transient
      :type 'boolean)

    (define-custom transient-display-buffer-action
      ;; Emacs's own default (`transient.el:195'): a SIDE window at the
      ;; bottom of the selected frame.  That is what makes the menu span
      ;; the frame's whole width when the main area is split left and
      ;; right; `display-buffer-below-selected' splits the selected
      ;; window instead and gave "the bottom bit of the current
      ;; window".  `display-buffer-in-side-window' and the side-window
      ;; machinery it needs are in `(schemacs window)'.
      '(display-buffer-in-side-window
        (side . bottom)
        (dedicated . #t)
        (inhibit-same-window . #t))
      "The action used to display transient's menu buffer.

The transient menu buffer is displayed in a window using

  (display-buffer BUFFER transient-display-buffer-action)

The value of this option has the form (FUNCTION . ALIST),
where FUNCTION is a function or a list of functions.  Each such
function should accept two arguments: a buffer to display and an
alist of the same form as ALIST.  See info node `(elisp)Choosing
Window' for details.

The default is:

  (display-buffer-in-side-window
    (side . bottom)
    (dedicated . t)
    (inhibit-same-window . t))

This displays the window at the bottom of the selected frame.
For alternatives see info node `(elisp)Display Action Functions'
and info node `(elisp)Buffer Display Action Alists'.

When you switch to a different ACTION, you should keep the ALIST
entries for `dedicated' and `inhibit-same-window' in most cases.
Do not drop them because you are unsure whether they are needed;
if you are unsure, then keep them.

Note that the buffer that was current before the transient buffer
is shown should remain the current buffer.  Many suffix commands
act on the thing at point, if appropriate, and if the transient
buffer became the current buffer, then that would change what is
at point.  To that effect `inhibit-same-window' ensures that the
selected window is not used to show the transient buffer.

The use of a horizontal split to display the menu window can lead
to incompatibilities and is thus discouraged.  Transient tries to
mitigate such issue but cannot proactively deal with all possible
configurations and combinations of third-party packages.

It may be possible to display the window in another frame, but
whether that works in practice depends on the window-manager.
If the window manager selects the new window (Emacs frame),
then that unfortunately changes which buffer is current.

If you change the value of this option, then you might also
want to change the value of `transient-mode-line-format'."
      :package-version '(transient . "0.7.5")
      :group 'transient
      :type '(cons (choice function (repeat :tag "Functions" function))
                   alist))

    (define-custom transient-minimal-frame-width 83
      "Minimal width of dedicated frame used to display transient menu.

This is only used if the transient menu is actually displayed in a
dedicated frame (see `transient-display-buffer-action').  The value
is in characters."
      :package-version '(transient . "0.8.1")
      :group 'transient
      :type 'natnum)

    (define-custom transient-mode-line-format 'line
      "The mode-line format for transient's menu buffer.

If nil, then the buffer has no mode-line.  If the buffer is not
displayed right above the echo area, then this probably is not
a good value.

If `line' (the default) or a natural number, then the buffer has no
mode-line, but a line is drawn in its place.  If a number is used,
that specifies the thickness of the line.  On termcap frames we
cannot draw lines, so there `line' and numbers are synonyms for nil.

The color of the line is used to indicate if non-suffixes are
allowed and whether they exit the transient.  The foreground
color of `transient-key-noop' (if non-suffixes are disallowed),
`transient-key-stay' (if allowed and transient stays active), or
`transient-key-exit' (if allowed and they exit the transient) is
used to draw the line.

Otherwise this can be any mode-line format.
See `mode-line-format' for details."
      :package-version '(transient . "0.2.0")
      :group 'transient
      :type '(choice (const :tag "Hide mode-line" #f)
                     (const :tag "Substitute thin line" line)
                     (number :tag "Substitute line with thickness")
                     (const :tag "Name of prefix command"
                            ("%e" mode-line-front-space
                             mode-line-buffer-identification))
                     (sexp :tag "Custom mode-line format")))

    (define-custom transient-show-common-commands #f
      "Whether to permanently show common suffix commands in transient menus.

By default these commands are only temporarily shown after typing their
shared prefix key \\
\\<transient--docstr-hint-1>\\[transient-common-command-prefix], \\
while a transient menu is active.  When the value
of this option is non-nil, then these commands are permanently shown.
To toggle the value for the current Emacs session only type \\
\\<transient--docstr-hint-2>\\[transient-toggle-common] while
any transient menu is active."
      :package-version '(transient . "0.1.0")
      :group 'transient
      :type 'boolean)

    (define-custom transient-show-during-minibuffer-read #f
      "Whether to show the transient menu while reading in the minibuffer.

This is only relevant to commands that do not close the menu, such as
commands that set infix arguments.  If a command exits the menu, and
uses the minibuffer, then the menu is always closed before the
minibuffer is entered, irrespective of the value of this option.

When nil (the default), hide the menu while the minibuffer is in use.
When t, keep showing the menu, but allow for the menu window to be
resized, to ensure that completion candidates can be displayed.

When `fixed', keep showing the menu and prevent it from being resized,
which may make it impossible to display the completion candidates.  If
that ever happens for you, consider using t or an integer, as described
below.

If the value is `fixed' and the menu window uses the full height of its
frame, then the former is ignored and resizing is allowed anyway.  This
is necessary because individual menus may use unusual display actions
different from what `transient-display-buffer-action' specifies (likely
to display that menu in a side-window).

When using a third-party mode, which automatically resizes windows
\\(e.g., by calling `balance-windows' on `post-command-hook'), then
`fixed' (or nil) is likely a better choice than t.

The value can also be an integer, in which case the behavior depends on
whether at least that many lines are left to display windows other than
the menu window.  If that is the case, display the menu and preserve the
size of that window.  Otherwise, allow resizing the menu window if the
number is positive, or hide the menu if the number is negative."
      :package-version '(transient . "0.8.0")
      :group 'transient
      :type '(choice
              (const :tag "Hide menu" #f)
              (const :tag "Show menu and preserve size" fixed)
              (const :tag "Show menu and allow resizing" #t)
              (natnum :tag "Show menu, allow resizing if less than N lines left"
                      :format "\n   %t: %v"
                      :value 20)
              (integer :tag "Show menu, except if less than N lines left"
                       :format "\n   %t: %v"
                       :value -20)))

    (define-custom transient-show-docstring-format "%s"
      "How to display suffix docstrings.

The command `transient-toggle-docstrings' toggles between showing suffix
descriptions as usual, and instead or additionally displaying the suffix
docstrings.  The format specified here controls how that is done.  %c is
the description and %s is the docstring.  Use \"%-14c %s\" or similar to
display both.

This command is not bound by default, see its docstring for instructions."
      :package-version '(transient . "0.8.4")
      :group 'transient
      :type 'string)

    (define-custom transient-read-with-initial-input #f
      "Whether to use the last history element as initial minibuffer input."
      :package-version '(transient . "0.2.0")
      :group 'transient
      :type 'boolean)

    (define-custom transient-prefer-reading-value #f
      "Whether to prefer reading new value over other value selection methods.

If this is nil (the default), then certain arguments are directly
disabled when they are invoked, while they have a non-nil value.  I.e.,
to switch from one non-nil value to another non-nil value, such commands
have to be invoked twice.  For other arguments, which happen to have a
small set of possible values, all values are displayed at all times,
using solely coloring to indicate which of the values is active.  When
such an infix command is invoked it cycles to the next value.

This default does not work for visually impaired user.  If this option
is non-nil, then more arguments immediately read the new value, instead
of being toggled off on first invocation, or instead of cycling through
values.

If you enable this, then `transient-use-accessible-values' should also
be enabled."
      :package-version '(transient . "0.13.0")
      :group 'transient
      :type 'boolean)

    (define-custom transient-highlight-mismatched-keys #f
      "Whether to highlight keys that do not match their argument.

This is mostly intended for authors of transient menus and disabled by
default.

This only affects infix arguments that represent command-line arguments.
When this option is non-nil, then the key binding for infix argument are
highlighted when only a long argument \\(e.g., \"--verbose\") is specified
but no shorthand \\(e.g., \"-v\"). In the rare case that a short-hand is
specified but does not match the key binding, then it is highlighted
differently.

The highlighting is done using `transient-mismatched-key'
and `transient-nonstandard-key'."
      :package-version '(transient . "0.1.0")
      :group 'transient
      :type 'boolean)

    (define-custom transient-highlight-higher-levels #f
      "Whether to highlight suffixes on higher levels.

This is primarily intended for package authors.

When non-nil then highlight the description of suffixes whose
level is above 4, the default of `transient-default-level'.
Assuming you have set that variable to 7, this highlights all
suffixes that won't be available to users without them making
the same customization."
      :package-version '(transient . "0.3.6")
      :group 'transient
      :type 'boolean)

    (define-custom transient-substitute-key-function #f
      "Function used to modify key bindings.

This function is called with one argument, the prefix object,
and must return a key binding description, either the existing
key description it finds in the `key' slot, or a substitution.

This is intended to let users replace certain prefix keys.  It
could also be used to make other substitutions, but that is
discouraged.

For example, \"=\" is hard to reach using my custom keyboard
layout, so I substitute \"(\" for that, which is easy to reach
using a layout optimized for Lisp.

  (setq transient-substitute-key-function
        (lambda (obj)
          (let ((key (oref obj key)))
            (if (string-match \"\\\\`\\\\(=\\\\)[a-zA-Z]\" key)
                (replace-match \"(\" t t key 1)
              key)))))"
      :package-version '(transient . "0.1.0")
      :group 'transient
      :type '(choice (const :tag "Transform no keys (nil)" #f) function))

    (define-custom transient-semantic-coloring #t
      "Whether to use colors to indicate transient behavior.

If non-nil, then the key binding of each suffix is colorized to
indicate whether it exits the transient state or not, and the
line that is drawn below transient's menu buffer is used to
indicate the behavior of non-suffix commands."
      :package-version '(transient . "0.5.0")
      :group 'transient
      :type 'boolean)

    (define-custom transient-detect-key-conflicts #f
      "Whether to detect key binding conflicts.

Conflicts are detected when a transient prefix command is invoked
and results in an error, which prevents the transient from being
used."
      :package-version '(transient . "0.1.0")
      :group 'transient
      :type 'boolean)

    (define-custom transient-error-on-insert-failure #f
      "Whether to signal an error when failing to insert a suffix.

When `transient-insert-suffix' and `transient-append-suffix' fail
to insert a suffix into an existing prefix, they usually just show
a warning.  If this is non-nil, they signal an error instead."
      :package-version '(transient . "0.8.8")
      :group 'transient
      :type 'boolean)

    (define-custom transient-align-variable-pitch #f
      "Whether to align columns pixel-wise in the menu buffer.

If this is non-nil, then columns are aligned pixel-wise to
support variable-pitch fonts.  Keys are not aligned, so you
should use a fixed-pitch font for the `transient-key' face.
Other key faces inherit from that face unless a theme is
used that breaks that relationship.

This option is intended for users who use a variable-pitch
font for the `default' face.

See also `transient-force-fixed-pitch'."
      :package-version '(transient . "0.4.0")
      :group 'transient
      :type 'boolean)

    (define-custom transient-force-fixed-pitch #f
      "Whether to force use of monospaced font in the menu buffer.

Even if you use a proportional font for the `default' face,
you might still want to use a monospaced font in transient's
menu buffer.  Setting this option to t causes `default' to
be remapped to `fixed-pitch' in that buffer.

See also `transient-align-variable-pitch'."
      :package-version '(transient . "0.2.0")
      :group 'transient
      :type 'boolean)

    (define-custom transient-force-single-column #f
      "Whether to force use of a single column to display suffixes.

This might be useful for users with low vision who use large text
and might otherwise have to scroll in two dimensions.  This is also
useful for blind users, because it causes suffixes to be navigated
in a more natural order."
      :package-version '(transient . "0.3.6")
      :group 'transient
      :type 'boolean)

    (define-custom transient-use-accessible-values #f
      "Whether to show values in a way that does not rely on coloring.

If this is nil (the default), then colors are used to communicate the
state of arguments.  For certain argument types the state is solely
communicated that way.  For example, an enabled command-line switch is
shown using some bright color, and disabling that argument, changes the
color to gray, without otherwise changing the displayed text.

This default does not work for visually impaired user.  If this option
is non-nil, then the state is additionally communicated through other
means.  A switch, for example, is either followed by \"is enabled\" or
\"is disabled\".  How exactly the state is communicated depends on the
type of the infix command.

Note that packages, which use Transient, can define their own infix
command types, which may or may not involve overriding Transient's
code, which honors this new option.  I.e., it will take some time until
everything respects this setting.

If you enable this, then `transient-prefer-reading-value' should also
be enabled.  Also consider enabling `transient-use-accessible-formats'."
      :package-version '(transient . "0.13.0")
      :group 'transient
      :type 'boolean)

    (define-custom transient-use-accessible-formats #f
      "Whether to use a more accessible format strings for menu elements.

If this is non-nil, then menu elements are displayed in a way, that I
hope, is more suitable for visually impaired users than the default.
Please provide feedback, so that we can together work on improving this.

By default the format specified by an element's `format' slot is used.
When this is non-nil, then the `accessible-format' slot is used instead.
One change implemented in the latter is that for an element representing
a command-line argument, the argument and its value are moved before the
description, giving quicker access to the current state, while still
allowing users to read the description, in case they don't know yet what
the argument in question does.

Enabling this also causes the string \"inapt\" to be added at the very
beginning of the text describing a command that currently cannot be
used.  When using the default format, the only visual clue that a
command is inapt, is that the complete text representing it is grayed
out.  (As an example of such an inapt command, consider the case of a
commands that can only act on the file at point, when there currently
isn't a file at point.)  Placing the string \"inapt\" at the very
beginning gives users the opportunity to immediately skip over unusable
commands, while still giving them the opportunity to read on.

Also consider enabling `transient-use-accessible-values'."
      :package-version '(transient . "0.13.0")
      :group 'transient
      :type 'boolean)

    (define transient--max-level 7)
    (define transient--default-child-level 1)
    (define transient--default-prefix-level 4)

    (define-custom transient-default-level transient--default-prefix-level
      "Control what suffix levels are made available by default.

Each suffix command is placed on a level and each menu has a level.
A suffix commands is available if its (non-zero) level is smaller or
equal to the level of the menu.  Valid levels are integers between 1
and 7.  As a special case, the level of a suffix can be 0, in which
case it is never shown, regardless of the menu's level.  The default
level for suffix commands is 1.

The default level for menus is controlled by this option and defaults
to 4.  To show more suffix commands increase the value of this option
or the level of an individual menu.  To show fewer suffixes increase
such a value.  Changing the value of this option affects the menus of
all packages, so you might want to only change the value of individual
menus.

To control which commands are shown for some menu, invoke it as usual,
and then press \\<transient--docstr-hint-2>\\[transient-set-level]. \\
You will be guided through the process.  This
allows you to change the level of the menu itself, and/or the levels
of individual suffix commands for even finer control.

The function `transient-set-default-level' can be used to change the
level of an individual suffix command across all menus, which feature
that command and provided no local value is specified.  This does not
work for all suffix commands, and is thus discouraged."
      :package-version '(transient . "0.1.0")
      :group 'transient
      :type '(choice (const :tag "1 - fewest suffixes" 1)
                     (const 2)
                     (const 3)
                     (const :tag "4 - default" 4)
                     (const 5)
                     (const 6)
                     (const :tag "7 - most suffixes" 7)))

    (define-custom transient-levels-file
      (locate-user-emacs-file "transient/levels.el")
      "File used to save levels of transients and their suffixes."
      :package-version '(transient . "0.1.0")
      :group 'transient
      :type 'file)

    (define-custom transient-values-file
      (locate-user-emacs-file "transient/values.el")
      "File used to save values of transients."
      :package-version '(transient . "0.1.0")
      :group 'transient
      :type 'file)

    (define-custom transient-history-file
      (locate-user-emacs-file "transient/history.el")
      "File used to save history of transients and their infixes."
      :package-version '(transient . "0.1.0")
      :group 'transient
      :type 'file)

    (define-custom transient-history-limit 10
      "Number of history elements to keep when saving to file."
      :package-version '(transient . "0.1.0")
      :group 'transient
      :type 'integer)

    (define-custom transient-save-history #t
      "Whether to save history of transient commands when exiting Emacs."
      :package-version '(transient . "0.1.0")
      :group 'transient
      :type 'boolean)

    ;; The two obsolete variable aliases of the renamed options. They
    ;; follow the options because the tree's alias macro shares the
    ;; *parameter object* with a `define', and the new name must exist
    ;; first (a named ordering departure; Emacs's `defvaralias' accepts
    ;; an undefined target).
    (define-obsolete-variable-alias
      transient-show-popup transient-show-menu "transient 0.13.0")
    (define-obsolete-variable-alias
      transient-enable-popup-navigation transient-enable-menu-navigation
      "transient 0.13.0")

    ;;----------------------------------------------------------------
    ;;;; Faces
    ;;----------------------------------------------------------------

    (defgroup transient-faces ()
      "Faces used by Transient."
      :group 'transient)

    (defface 'transient-heading
      '((#t :inherit font-lock-keyword-face))
      "Face used for headings."
      ':group 'transient-faces)

    (defface 'transient-argument
      '((#t :inherit font-lock-string-face :weight bold))
      "Face used for enabled arguments."
      ':group 'transient-faces)

    (defface 'transient-inactive-argument
      '((#t :inherit shadow))
      "Face used for inactive arguments."
      ':group 'transient-faces)

    (defface 'transient-inapt-argument
      '((#t :inherit shadow :weight bold))
      "Face used for inapt arguments with a (currently ignored) value.
Depending on the type this is used for the argument and/or value."
      ':group 'transient-faces)

    (defface 'transient-value
      '((#t :inherit font-lock-string-face :weight bold))
      "Face used for values."
      ':group 'transient-faces)

    (defface 'transient-inactive-value
      '((#t :inherit shadow))
      "Face used for inactive values."
      ':group 'transient-faces)

    (defface 'transient-unreachable
      '((#t :inherit shadow))
      "Face used for suffixes unreachable from the current prefix sequence."
      ':group 'transient-faces)

    (defface 'transient-inapt-suffix
      '((#t :inherit shadow :slant italic))
      "Face used for suffixes that are inapt at this time."
      ':group 'transient-faces)

    (defface 'transient-active-infix
      '((#t :inherit highlight))
      "Face used for the infix for which the value is being read."
      ':group 'transient-faces)

    (defface 'transient-enabled-suffix
      '((#t :background "green" :foreground "black" :weight bold))
      "Face used for enabled levels while editing suffix levels.
See info node `(transient)Enabling and Disabling Suffixes'."
      ':group 'transient-faces)

    (defface 'transient-disabled-suffix
      '((#t :background "red" :foreground "black" :weight bold))
      "Face used for disabled levels while editing suffix levels.
See info node `(transient)Enabling and Disabling Suffixes'."
      ':group 'transient-faces)

    (defface 'transient-higher-level
      (let* ((color (face-attribute 'shadow ':foreground #t #t))
             (color (if (eq? color 'unspecified) "grey60" color)))
        `((#t :box (:line-width (-1 . -1) :color ,color))))
      "Face optionally used to highlight suffixes on higher levels.
See also option `transient-highlight-higher-levels'."
      ':group 'transient-faces)

    (defface 'transient-delimiter
      '((#t :inherit shadow))
      "Face used for delimiters and separators.
This includes the parentheses around values and the pipe
character used to separate possible values from each other."
      ':group 'transient-faces)

    (defface 'transient-key
      '((#t :inherit font-lock-builtin-face))
      "Face used for keys."
      ':group 'transient-faces)

    (defface 'transient-key-stay
      '((((class color) (background light))
         :inherit transient-key
         :foreground "#22aa22")
        (((class color) (background dark))
         :inherit transient-key
         :foreground "#ddffdd"))
      "Face used for keys of suffixes that don't exit the menu."
      ':group 'transient-faces)

    (defface 'transient-key-noop
      '((((class color) (background light))
         :inherit transient-key
         :foreground "grey80")
        (((class color) (background dark))
         :inherit transient-key
         :foreground "grey30"))
      "Face used for keys of suffixes that currently cannot be invoked."
      ':group 'transient-faces)

    (defface 'transient-key-return
      '((((class color) (background light))
         :inherit transient-key
         :foreground "#aaaa11")
        (((class color) (background dark))
         :inherit transient-key
         :foreground "#ffffcc"))
      "Face used for keys of suffixes that return to the parent menu."
      ':group 'transient-faces)

    (defface 'transient-key-recurse
      '((((class color) (background light))
         :inherit transient-key
         :foreground "#2266ff")
        (((class color) (background dark))
         :inherit transient-key
         :foreground "#2299ff"))
      "Face used for keys of sub-menus whose suffixes return to the parent menu."
      ':group 'transient-faces)

    (defface 'transient-key-stack
      '((((class color) (background light))
         :inherit transient-key
         :foreground "#dd4488")
        (((class color) (background dark))
         :inherit transient-key
         :foreground "#ff6699"))
      "Face used for keys of sub-menus that exit the parent menu."
      ':group 'transient-faces)

    (defface 'transient-key-exit
      '((((class color) (background light))
         :inherit transient-key
         :foreground "#aa2222")
        (((class color) (background dark))
         :inherit transient-key
         :foreground "#ffdddd"))
      "Face used for keys of suffixes that exit the menu."
      ':group 'transient-faces)

    (defface 'transient-unreachable-key
      '((#t :inherit (shadow transient-key) :weight normal))
      "Face used for keys unreachable from the current prefix sequence."
      ':group 'transient-faces)

    (defface 'transient-nonstandard-key
      '((#t :box (:line-width (-1 . -1) :color "cyan")))
      "Face optionally used to highlight keys conflicting with short-argument.
See also option `transient-highlight-mismatched-keys'."
      ':group 'transient-faces)

    (defface 'transient-mismatched-key
      '((#t :box (:line-width (-1 . -1) :color "magenta")))
      "Face optionally used to highlight keys without a short-argument.
See also option `transient-highlight-mismatched-keys'."
      ':group 'transient-faces)

    ;;----------------------------------------------------------------
    ;;;; Persistence
    ;;----------------------------------------------------------------

    (define (transient--read-file-contents file)
      ;; Read one form from FILE, or answer nil when it does not exist
      ;; or cannot be read. `read-from-string' over the whole remaining
      ;; text is this tree's spelling of `(read (current-buffer))'.
      (with-demoted-errors "Transient error: %S"
        (and (file-exists-p file)
             (with-temp-buffer
               (insert-file-contents file)
               (car (read-from-string
                     (buffer-substring (point) (point-max))))))))

    (define (transient--pp-to-file value file)
      ;; Write VALUE, sorted by its keys, to FILE with `pp-28'. The
      ;; C's `print-level'/`print-length' bindings have no counterpart
      ;; here (the tree's printer does not truncate); `fill-column' is
      ;; the fill library's override parameter.
      (when (or value (file-exists-p file))
        (make-directory (file-name-directory file) #t)
        (let ((value (sort (copy-sequence value) ':lessp string< ':key car)))
          (with-temp-file file
            (parameterize ((pp-default-function pp-28)
                           (*fill-column-override* 999))
              (pp value (current-buffer)))))))

    (define transient-values
      (transient--read-file-contents (transient-values-file)))
    ;; "Values of transient commands. The value of this variable
    ;; persists between Emacs sessions and you usually should not change
    ;; it manually."

    (define (transient-save-values)
      (transient--pp-to-file transient-values (transient-values-file)))

    (define transient-levels
      (transient--read-file-contents (transient-levels-file)))
    ;; "Levels of transient commands. The value of this variable
    ;; persists between Emacs sessions and you usually should not change
    ;; it manually."

    (define (transient-save-levels)
      (transient--pp-to-file transient-levels (transient-levels-file)))

    (define transient-history
      (transient--read-file-contents (transient-history-file)))
    ;; "History of transient commands and infix arguments. The value of
    ;; this variable persists between Emacs sessions (unless
    ;; `transient-save-history' is nil) and you usually should not
    ;; change it manually."
    ;;
    ;; These three are plain `defvar's that a user's init file and the
    ;; save functions `set!' from *other* modules; without one
    ;; assignment in the defining library Guile's compiler treats each
    ;; read as a constant and folds it (the tree's compiled-defvar
    ;; rule; this suite failed at the default optimization level
    ;; because `transient-save-values' saw the value from load time).
    (set! transient-values transient-values)
    (set! transient-levels transient-levels)
    (set! transient-history transient-history)

    (define (transient--save-history)
      ;; Emacs's function is `transient-save-history', but the option of
      ;; that name is a parameter here and the two cannot share a name
      ;; in a Lisp-1; see the header.
      (set! transient-history
            (sort (map (lambda (entry)
                         (cons (car entry)
                               (take (transient-history-limit)
                                     (delete-dups (cdr entry)))))
                       transient-history)
                  ':lessp string< ':key car))
      (transient--pp-to-file transient-history (transient-history-file)))

    (define (transient-maybe-save-history)
      "Save the value of `transient-history'.
If `transient-save-history' is nil, then do nothing."
      (when (transient-save-history)
        (with-demoted-errors "Error saving transient history: %S"
          (transient--save-history))))

    (unless noninteractive
      (add-hook *kill-emacs-hook* transient-maybe-save-history))

    ;;----------------------------------------------------------------
    ;;;; Classes
    ;;;; Base
    ;;----------------------------------------------------------------

    (defclass transient-object () () :abstract #t)

    ;;;;; Prefix

    (defclass transient-prefix (transient-object)
      ((prototype   :initarg :prototype)
       (command     :initarg :command)
       (level       :initarg :level)
       (init-value  :initarg :init-value)
       (value)
       (default-value :initarg :value)
       (return      :initarg :return      :initform #f)
       (scope       :initarg :scope       :initform #f)
       (history     :initarg :history     :initform #f)
       (history-pos :initarg :history-pos :initform 0)
       (history-key :initarg :history-key :initform #f)
       (description :initarg :description :initform #f)
       (show-help   :initarg :show-help   :initform #f)
       (info-manual :initarg :info-manual :initform #f)
       (man-page    :initarg :man-page    :initform #f)
       (summary     :initarg :summary     :initform #f)
       (transient-suffix     :initarg :transient-suffix     :initform #f)
       (transient-non-suffix :initarg :transient-non-suffix :initform #f)
       (transient-switch-frame :initarg :transient-switch-frame)
       (refresh-suffixes     :initarg :refresh-suffixes     :initform #f)
       (remember-value       :initarg :remember-value       :initform #f)
       (environment          :initarg :environment          :initform #f)
       (incompatible         :initarg :incompatible         :initform #f)
       (suffix-description   :initarg :suffix-description)
       (display-action       :initarg :display-action       :initform #f)
       (mode-line-format     :initarg :mode-line-format)
       (variable-pitch       :initarg :variable-pitch       :initform #f)
       (column-widths        :initarg :column-widths        :initform #f)
       (unwind-suffix        :documentation "Internal use." :initform #f))
      "Transient prefix command.

Each transient prefix command consists of a command, which is
stored in a symbol's function slot and an object, which is
stored in the `transient--prefix' property of the same symbol.

When a transient prefix command is invoked, then a clone of that
object is stored in the global variable `transient--prefix' and
the prototype is stored in the clone's `prototype' slot.")

    ;;;;; Suffix

    (defclass transient-child (transient-object)
      ((parent
        :initarg :parent
        :initform #f
        :documentation "The parent group object.")
       (level
        :initarg :level
        :initform #f
        :documentation "Enable if level of prefix is equal or greater.")
       (inactive
        :initform #f)
       (if
        :initarg :if
        :initform #f
        :documentation "Enable if predicate returns non-nil.")
       (if-not
        :initarg :if-not
        :initform #f
        :documentation "Enable if predicate returns nil.")
       (if-non-nil
        :initarg :if-non-nil
        :initform #f
        :documentation "Enable if variable's value is non-nil.")
       (if-nil
        :initarg :if-nil
        :initform #f
        :documentation "Enable if variable's value is nil.")
       (if-mode
        :initarg :if-mode
        :initform #f
        :documentation "Enable if major-mode matches value.")
       (if-not-mode
        :initarg :if-not-mode
        :initform #f
        :documentation "Enable if major-mode does not match value.")
       (if-derived
        :initarg :if-derived
        :initform #f
        :documentation "Enable if major-mode derives from value.")
       (if-not-derived
        :initarg :if-not-derived
        :initform #f
        :documentation "Enable if major-mode does not derive from value.")
       (inapt
        :initform #f)
       (inapt-face
        :initarg :inapt-face
        :initform 'transient-inapt-suffix)
       (inapt-if
        :initarg :inapt-if
        :initform #f
        :documentation "Inapt if predicate returns non-nil.")
       (inapt-if-not
        :initarg :inapt-if-not
        :initform #f
        :documentation "Inapt if predicate returns nil.")
       (inapt-if-non-nil
        :initarg :inapt-if-non-nil
        :initform #f
        :documentation "Inapt if variable's value is non-nil.")
       (inapt-if-nil
        :initarg :inapt-if-nil
        :initform #f
        :documentation "Inapt if variable's value is nil.")
       (inapt-if-mode
        :initarg :inapt-if-mode
        :initform #f
        :documentation "Inapt if major-mode matches value.")
       (inapt-if-not-mode
        :initarg :inapt-if-not-mode
        :initform #f
        :documentation "Inapt if major-mode does not match value.")
       (inapt-if-derived
        :initarg :inapt-if-derived
        :initform #f
        :documentation "Inapt if major-mode derives from value.")
       (inapt-if-not-derived
        :initarg :inapt-if-not-derived
        :initform #f
        :documentation "Inapt if major-mode does not derive from value.")
       (advice
        :initarg :advice
        :initform #f
        :documentation "Advise applied to the command body.")
       (advice*
        :initarg :advice*
        :initform #f
        :documentation "Advise applied to the command body and interactive spec.")
       (summary
        :initarg :summary
        :initform #f))
      "Abstract superclass for group and suffix classes.

It is undefined which predicates are used if more than one `if*'
predicate slots or more than one `inapt-if*' slots are non-nil."
      :abstract #t)

    (defclass transient-suffix (transient-child)
      ((definition  :allocation :class    :initform #f)
       (key         :initarg :key)
       (command     :initarg :command)
       (transient   :initarg :transient)
       (format      :initarg :format      :initform " %k %d")
       (accessible-format
        :initarg :accessible-format       :initform "%i%k %d")
       (description :initarg :description :initform #f)
       (face        :initarg :face        :initform #f)
       (show-help   :initarg :show-help   :initform #f))
      "Superclass for suffix command.")

    (defclass transient-information (transient-suffix)
      ((key :initform " "))
      "Display-only information, aligned with suffix keys.
Technically a suffix object with no associated command.")

    (defclass transient-information* (transient-information)
      ((format :initform " %d"))
      "Display-only information, aligned with suffix descriptions.
Technically a suffix object with no associated command.")

    (defclass transient-infix (transient-suffix)
      ((transient                         :initform #t)
       (argument    :initarg :argument)
       (shortarg    :initarg :shortarg)
       (claim-argument
        :initarg :claim-argument          :initform #f)
       (value                             :initform #f)
       (init-value  :initarg :init-value)
       (unsavable   :initarg :unsavable   :initform #f)
       (multi-value :initarg :multi-value :initform #f)
       (always-read :initarg :always-read :initform #f)
       (allow-empty :initarg :allow-empty :initform #f)
       (history-key :initarg :history-key :initform #f)
       (reader      :initarg :reader      :initform #f)
       (prompt      :initarg :prompt      :initform #f)
       (choices     :initarg :choices     :initform #f)
       (format                            :initform " %k %d (%v)")
       (accessible-format                 :initform "%i%k %v (%d)"))
      "Transient infix command."
      :abstract #t)

    (defclass transient-argument (transient-infix) ()
      "Abstract superclass for infix arguments."
      :abstract #t)

    (defclass transient-switch (transient-argument) ()
      "Class used for command-line argument that can be turned on and off.")

    (defclass transient-option (transient-argument) ()
      "Class used for command-line argument that can take a value.")

    (defclass transient-variable (transient-infix)
      ((variable    :initarg :variable)
       (format                            :initform " %k %d %v")
       (accessible-format                 :initform "%i%k %v (%d)"))
      "Abstract superclass for infix commands that set a variable."
      :abstract #t)

    (defclass transient-switches (transient-argument)
      ((argument-format  :initarg :argument-format)
       (argument-regexp  :initarg :argument-regexp))
      "Class used for sets of mutually exclusive command-line switches.")

    (defclass transient-files (transient-option) ()
      ((key         :initform "--")
       (argument    :initform "--")
       (multi-value :initform 'rest)
       (reader      :initform 'transient-read-files))
      "Class used for the \"--\" argument or similar.
All remaining arguments are treated as files.
They become the value of this argument.")

    (defclass transient-value-preset (transient-suffix)
      ((transient :initform #t)
       (set :initarg := :initform #f))
      "Class used by the `transient-preset' suffix command.")

    (defclass transient-describe-target (transient-suffix)
      ((transient :initform 'transient--do-suspend)
       (helper :initarg :helper :initform #f)
       (target :initarg := :initform #f))
      "Class used by the `transient-describe' suffix command.")

    ;;;;; Group

    (defclass transient-group (transient-child)
      ((suffixes       :initarg :suffixes       :initform #f)
       (hide           :initarg :hide           :initform #f)
       (description    :initarg :description    :initform #f)
       (pad-keys       :initarg :pad-keys       :initform #f)
       (info-format    :initarg :info-format    :initform #f)
       (setup-children :initarg :setup-children))
      "Abstract superclass of all group classes."
      :abstract #t)

    (defclass transient-column (transient-group) ()
      "Group class that displays each element on a separate line.")

    (defclass transient-row (transient-group) ()
      "Group class that displays all elements on a single line.")

    (defclass transient-columns (transient-group) ()
      "Group class that displays elements organized in columns.
Direct elements have to be groups whose elements have to be
commands or strings.  Each subgroup represents a column.
This class takes care of inserting the subgroups' elements.")

    (defclass transient-subgroups (transient-group) ()
      "Group class that wraps other groups.

Direct elements have to be groups whose elements have to be
commands or strings.  This group inserts an empty line between
subgroups.  The subgroups are responsible for displaying their
elements themselves.")


    ;;----------------------------------------------------------------
    ;;;; Define
    ;;----------------------------------------------------------------

    ;; **The parse functions answer layout data, not `eval`able forms.**
    ;; Emacs's `transient--parse-group'/`-parse-suffix' return forms
    ;; that the definition macro splices in and the runtime entry
    ;; points `eval`. Here they return a *marked description* that the
    ;; macro emits as an expression: `%s-quote' is a literal datum,
    ;; `%s-expr' the caller's code, `%s-value' a value that is already
    ;; an object (a procedure handed to the runtime parser),
    ;; `%s-list'/`%s-vector'/`%s-cons' construct the layout.
    ;; `%spec-realize' turns a description into values for
    ;; `transient-parse-suffix' and friends. See DEPARTURES.md.

    (define %spec-tag (list 'transient-spec))

    (define (%s kind . args) (cons %spec-tag (cons kind args)))
    (define (%s? x) (and (pair? x) (eq? (car x) %spec-tag)))
    (define (%s-kind x) (cadr x))
    (define (%s-args x) (cddr x))

    (define (%s-expr datum) (%s 'expr datum))
    (define (%s-raw datum) (%s 'rawexpr datum))
    (define (%s-value datum) (%s 'value datum))
    (define (%s-quote datum) (%s 'quote datum))
    (define (%s-list . items) (apply %s 'list items))
    (define (%s-vector . items) (apply %s 'vector items))
    (define (%s-cons a b) (%s 'cons a b))

    ;; The caller's code in the emitted macro output.
    (define %u-tag (list 'transient-user))
    (define (%u datum) (cons %u-tag datum))
    (define (%u? x) (and (pair? x) (eq? (car x) %u-tag)))
    (define (%u-datum x) (cdr x))

    ;; Literal data in the emitted macro output.
    (define %lit-tag (list 'transient-literal))
    (define (%lit datum) (cons %lit-tag datum))
    (define (%lit? x) (and (pair? x) (eq? (car x) %lit-tag)))
    (define (%lit-datum x) (cdr x))

    ;; Code that must resolve in this library (the infix command
    ;; closure, the no-body prefix's `transient-setup' call).
    (define %raw-tag (list 'transient-library-code))
    (define (%raw datum) (cons %raw-tag datum))
    (define (%raw? x) (and (pair? x) (eq? (car x) %raw-tag)))
    (define (%raw-datum x) (cdr x))

    (define (%emit-lib ctx d)
      (cond ((symbol? d) (datum->syntax ctx d))
            ((pair? d) (cons (%emit-lib ctx (car d))
                             (%emit-lib ctx (cdr d))))
            ((vector? d) (list->vector
                          (map (lambda (x) (%emit-lib ctx x))
                               (vector->list d))))
            (else d)))

    (define (%emit user-ctx lib-ctx code)
      (cond ((%s? code) (%emit user-ctx lib-ctx (%spec->code code)))
            ((%u? code) (datum->syntax user-ctx (%u-datum code)))
            ((%lit? code) (datum->syntax lib-ctx (%lit-datum code)))
            ((%raw? code) (%emit-lib lib-ctx (%raw-datum code)))
            ((symbol? code) (datum->syntax lib-ctx code))
            ((pair? code) (cons (%emit user-ctx lib-ctx (car code))
                                (%emit user-ctx lib-ctx (cdr code))))
            ((vector? code)
             (list->vector
              (map (lambda (x) (%emit user-ctx lib-ctx x))
                   (vector->list code))))
            (else code)))

    (define (%spec->code form)
      ;; One marked description to code datum.
      (if (not (%s? form))
          form
          (let ((kind (%s-kind form)) (args (%s-args form)))
            (cond ((eq? kind 'expr) (%u (car args)))
                  ((eq? kind 'rawexpr) (%raw (car args)))
                  ((eq? kind 'value) (car args))
                  ((eq? kind 'quote)
                   ;; `(quote ())' cannot be emitted as a syntax
                   ;; object: Guile's `datum->syntax' of the empty list
                   ;; is the empty list, and `quote' would lose its
                   ;; datum. `(list)' is the same value by a call.
                   (if (null? (car args))
                       (list 'list)
                       (list 'quote (%lit (car args)))))
                  ((eq? kind 'list) (cons 'list (map %spec->code args)))
                  ((eq? kind 'vector) (cons 'vector (map %spec->code args)))
                  ((eq? kind 'cons)
                   (list 'cons (%spec->code (car args))
                         (%spec->code (cadr args))))
                  (else form)))))

    (define (%spec-realize form)
      ;; A marked description to values, for the runtime entry points.
      ;; Only a lambda *form* reaches the `expr' arms here; a caller
      ;; that builds specs programmatically passes procedures, which
      ;; the parser stores with `%s-value'.
      (if (not (%s? form))
          form
          (let ((kind (%s-kind form)) (args (%s-args form)))
            (cond ((eq? kind 'quote) (car args))
                  ((eq? kind 'value) (car args))
                  ((eq? kind 'expr) (eval (car args) (current-module)))
                  ((eq? kind 'rawexpr) (eval (car args) (current-module)))
                  ((eq? kind 'list) (map %spec-realize args))
                  ((eq? kind 'vector)
                   (list->vector (map %spec-realize args)))
                  ((eq? kind 'cons)
                   (cons (%spec-realize (car args))
                         (%spec-realize (cadr args))))
                  (else form)))))

    ;; **This flag is the port's addition.** Emacs has both phases
    ;; because a runtime parse simply `eval`s the forms a macro parse
    ;; would splice; a Scheme value (a procedure) cannot be a source
    ;; constant, so the parser must know which phase it is in and
    ;; store such a value as a value.
    (define *transient--parse-phase* (make-parameter 'expand))

    (define (%parse-runtime?) (eq? (*transient--parse-phase*) 'runtime))

    ;; A plist built as `(KEY . VALUE)' pairs while parsing; Emacs's
    ;; `plist-put' is what `%args-put' reproduces (replace in place,
    ;; else append at the end).
    (define (%args-put args key value)
      (let loop ((rest args) (acc '()))
        (cond ((null? rest)
               (append (reverse acc) (list (cons key value))))
              ((eq? (car (car rest)) key)
               (append (reverse acc)
                       (cons (cons key value) (cdr rest))))
              (else (loop (cdr rest) (cons (car rest) acc))))))

    (define (%args-get args key)
      (let ((cell (assq key args)))
        (and cell (cdr cell))))

    (define (%args->code args)
      ;; A plist expression: `(list (quote :k) VALUE ...)'.
      (if (null? args)
          (%s-quote '())
          (apply %s-list
                 (mapcan (lambda (cell)
                           (list (%s-quote (car cell))
                                 (cdr cell)))
                         args))))

    (define (%args->real args)
      ;; The same as a Scheme plist; Emacs's nil plist is this tree's
      ;; empty list.
      (let loop ((rest args) (acc '()))
        (if (null? rest)
            (reverse acc)
            (loop (cdr rest)
                  (cons (%spec-realize (cdr (car rest)))
                        (cons (car (car rest)) acc))))))

    ;; GNU Emacs's `macroexp-quote' (`macroexp.el'): a keyword, `t',
    ;; nil or a non-symbol is itself; any other symbol is quoted; a
    ;; cons that is not a `lambda' form (or the empty-named symbol's
    ;; form) is quoted data; a `lambda' form is an expression.
    (define (%macroexp-quote-code val)
      (cond ((procedure? val) (%s-value val))
            ((null? val) (%s-value #f))
            ((pair? val)
             (if (or (eq? (car val) 'lambda)
                     (equal? (car val) (string->symbol "")))
                 (%s-expr val)
                 (%s-quote val)))
            ((symbol? val)
             (if (or (keywordp val) (eq? val #t) (eq? val #f))
                 (%s-value val)
                 (%s-quote val)))
            (else (%s-value val))))

    ;; A raw code position in a spec (Emacs inserts the form itself,
    ;; not a quoted copy): a value only at run time, when a caller may
    ;; hand over a procedure.
    (define (%code-or-value-code val)
      (if (procedure? val)
          (%s-value val)
          (%s-expr val)))

    (define (%commandp thing)
      ;; Emacs's `commandp' as the parser needs it: a procedure, a
      ;; `lambda' form whose first non-docstring body form is an
      ;; `interactive' form, or a symbol naming a command in this
      ;; tree's table. There is no function obarray to ask, so a plain
      ;; `define'd procedure symbol is not a command - it would not be
      ;; one in Emacs either without an interactive form.
      (cond ((procedure? thing) #t)
            ((and (pair? thing) (eq? (car thing) 'lambda))
             (let scan ((body (cddr thing)))
               (cond ((null? body) #f)
                     ((string? (car body)) (scan (cdr body)))
                     ((and (pair? (car body))
                           (eq? (car (car body)) 'interactive))
                      #t)
                     (else #f))))
            ((symbol? thing)
             (not (not (command-record-named (symbol->string thing)))))
            (else #f)))

    (define (%comma-form? val)
      ;; Elisp's `\,FORM' escape: a two-element list whose car is the
      ;; one-character comma symbol, which Guile's reader spells
      ;; `#{,}#' (or `(string->symbol ",")').
      (and (pair? val)
           (symbol? (car val))
           (string=? (symbol->string (car val)) ",")))

    ;; The built-in classes (all defined above) resolve in this
    ;; library; a user's own class must resolve at the call site.
    (define (%class-code class)
      (if (memq class '(transient-object transient-prefix transient-child
                        transient-suffix transient-information
                        transient-information* transient-infix
                        transient-argument transient-switch transient-option
                        transient-variable transient-switches transient-files
                        transient-value-preset transient-describe-target
                        transient-group transient-column transient-row
                        transient-columns transient-subgroups
                        transient-cons-option transient-lisp-variable))
          class
          (%u class)))

    (define (%slots-code slots)
      ;; SLOTS is the flat (KEY VALUE ...) list `transient--expand-
      ;; define-args' answers; keys are constructor keywords (data) and
      ;; values the caller's expressions.
      (let loop ((rest slots) (acc '()))
        (if (null? rest)
            (reverse acc)
            (loop (cddr rest)
                  (cons (%u (cadr rest))
                        (cons (list 'quote (%lit (car rest))) acc))))))

    (define (%object-code class default-class slots name)
      ;; `(CLASS :command 'NAME KEY VALUE ...)' as a constructor call.
      ;;
      ;; **A quoted predicate name gets its calling closure, as in a
      ;; prefix's layout.** A `transient-define-infix'/`-suffix' slot is
      ;; an evaluated value (Emacs `funcall`s the symbol through its
      ;; obarray); here the symbol has no function cell, so the same
      ;; `transient--function' closure `%transient--parse-suffix' puts on
      ;; a layout's `:if' is put on it here, beside the definition.
      (let loop ((rest slots))
        (if (pair? rest)
            (begin
              (let ((key (car rest))
                    (val (cadr rest)))
                (when (and (memq key '(:if :if-not :inapt-if :inapt-if-not))
                           (pair? val)
                           (eq? (car val) 'quote)
                           (symbol? (cadr val)))
                  (let ((pred (cadr val)))
                    (%add-generated-definition!
                     (%put-code pred 'transient--function
                                (list 'lambda
                                      'transient--predicate-args
                                      (list 'apply (%u pred)
                                            'transient--predicate-args)))))))
              (loop (cddr rest)))))
      (append (list (%class-code (or class default-class)))
              (list (list 'quote (%lit ':command))
                    (list 'quote (%lit name)))
              (%slots-code slots)))

    (define (%put-code name prop value-code)
      (list 'put (list 'quote (%lit name))
            (list 'quote (%lit prop))
            value-code))

    (define (%quote-code datum)
      (list 'quote (%lit datum)))

    ;; ---------------------------------------------------------------
    ;; Generated command names - Emacs's `transient:...' symbols
    ;; ---------------------------------------------------------------
    ;;
    ;; Emacs interns a name for every inline command and every bare
    ;; argument (`transient.el:1454', `:1494'), aliases it to the
    ;; command (or to `transient--default-infix-command') and stores
    ;; the symbol in the layout. The components are Emacs's:
    ;; `transient:PREFIX:KEY[:N]', spaces removed from KEY, and
    ;; `transient:PREFIX:ARGUMENT' for an argument. `gensym-counter'
    ;; has no counterpart, so this library keeps its own counter; the
    ;; number only has to be unique.
    (define *transient--gensym-counter* 0)

    (define (%transient-next-gensym)
      (let ((n *transient--gensym-counter*))
        (set! *transient--gensym-counter* (+ n 1))
        n))

    (define *transient--generated-definitions* (make-parameter '()))

    ;; The definitions a macro expansion must emit at top level:
    ;; Scheme has no function cells, so Emacs's `defalias' inside the
    ;; layout expression is a `define-command'/`define-alias' beside it
    ;; here. See DEPARTURES.md.
    (define (%add-generated-definition! code)
      (*transient--generated-definitions*
       (append (*transient--generated-definitions*) (list code))))

    (define (%transient-strip-spaces string)
      (if (not (string? string))
          ""
          (list->string
           (let loop ((chars (string->list string)) (acc '()))
             (cond ((null? chars) (reverse acc))
                   ((char=? (car chars) #\space) (loop (cdr chars) acc))
                   (else (loop (cdr chars) (cons (car chars) acc))))))))

    (define (%transient-command-name prefix part)
      (format "transient:%s:%s" prefix part))

    (define (%transient-inline-command-name prefix key)
      (string-append (%transient-command-name prefix
                                              (%transient-strip-spaces key))
                     ":" (number->string (%transient-next-gensym))))

    (define (%define-generated-infix-command sym)
      (list 'begin
            (list 'define-alias (%u sym) 'transient--default-infix-command)
            (%put-code sym 'interactive-only (%quote-code #t))
            (%put-code sym 'completion-predicate
                       (%quote-code 'transient--suffix-only))))

    (define (%define-generated-inline-command sym lambda-form)
      (let* ((formals (cadr lambda-form))
             (body (cddr lambda-form))
             (doc (and (pair? body) (string? (car body)) (car body)))
             (body (if doc (cdr body) body))
             (interactive (car body))
             (rest (cdr body)))
        (list 'begin
              (append (list 'define-command (%u (cons sym formals)))
                      (if doc (list (%lit doc)) '())
                      (list (%u interactive))
                      (map %u rest))
              (%put-code sym 'interactive-only (%quote-code #t))
              (%put-code sym 'completion-predicate
                         (%quote-code 'transient--suffix-only)))))

    (define (%register-runtime-infix-command! prefix part)
      ;; Emacs `eval's the layout form, which defaliases the generated
      ;; name; the runtime parser here evaluates the same definition in
      ;; this library's module, where `define-alias' and
      ;; `transient--default-infix-command' are bound.
      (let ((sym (string->symbol (%transient-command-name prefix part))))
        (eval (list 'define-alias sym 'transient--default-infix-command)
              (resolve-module '(schemacs transient)))
        (put sym 'interactive-only #t)
        (put sym 'completion-predicate 'transient--suffix-only)
        sym))

    (define (transient--derive-shortarg arg)
      (save-match-data
        (and (string-match "\\`\\(-[a-zA-Z]\\)\\(\\'\\|=\\)" arg)
             (match-string 1 arg))))

    (define (transient-command-completion-not-suffix-only-p symbol buffer)
      "Say whether SYMBOL should be offered as a completion.
If the value of SYMBOL's `completion-predicate' property is
`transient--suffix-only', then return nil, otherwise return t.
This is the case when a command should only ever be used as a
suffix of a transient prefix command (as opposed to bindings
in regular keymaps or by using `execute-extended-command')."
      (not (eq? (get symbol 'completion-predicate)
                'transient--suffix-only)))

    (define (transient--suffix-only . args)
      "Ignore ARGUMENTS, do nothing, and return nil.
See also `transient-command-completion-not-suffix-only-p'.
Only use this alias as the value of the `completion-predicate'
symbol property."
      #f)

    ;; ---------------------------------------------------------------
    ;; `transient--expand-define-args' - `transient.el:1360'
    ;; ---------------------------------------------------------------

    ;; Emacs's nil is `'()' here, and `(car '())' signals in Scheme;
    ;; every read of a possibly-empty spec or argument list goes
    ;; through these three, as the C's `car' of nil is nil.
    ;; Emacs's nil is both `#f' and `'()' here; this is the `!NILP' test
    ;; the C uses wherever a property's value may be the empty list.
    (define (%non-nil? x) (and x (not (null? x))))

    (define (%car x) (and (pair? x) (car x)))
    (define (%cdr x) (if (pair? x) (cdr x) '()))
    (define (%cadr x) (%car (%cdr x)))
    (define (%cddr x) (%cdr (%cdr x)))

    ;; ---------------------------------------------------------------
    ;; `transient--expand-define-args' - `transient.el:1360'
    ;; ---------------------------------------------------------------

    (define (transient--expand-define-args args arglist form nobody)
      ;; ARGLIST and FORM are only optional for backward compatibility.
      (unless (list? arglist)
        (error "Mandatory ARGLIST is missing"))
      (let ((class #f) (keys '()) (suffixes '()) (docstr #f) (declare #f)
            (interactive-only #t))
        (when (string? (%car args))
          (set! docstr (car args))
          (set! args (cdr args)))
        (let loop-keywords ()
          (when (keywordp (%car args))
            (let ((k (car args))
                  (v (list-ref-safe args 1)))
              (set! args (%cddr args))
              (if (eq? k ':class)
                  (set! class v)
                  (begin (set! keys (cons k keys))
                         (set! keys (cons v keys))))
              (loop-keywords))))
        (let loop-suffixes ()
          (when (pair? args)
            (let ((taken (cond ((vector? (car args))
                                (let ((v (car args)))
                                  (set! args (cdr args)) v))
                               ((and (pair? (car args))
                                     (eq? (car (car args)) 'quote))
                                (let ((v (cadr (car args))))
                                  (set! args (cdr args)) v))
                               ((symbol? (car args))
                                (let ((v (car args)))
                                  (set! args (cdr args)) v))
                               (else #f))))
              (when taken
                (set! suffixes (cons taken suffixes))
                (loop-suffixes)))))
        (when (and (pair? args) (pair? (car args))
                   (eq? (car (car args)) 'declare))
          (set! declare (car args))
          (set! args (cdr args))
          (let ((int (%assq 'interactive-only declare)))
            (when int
              (set! interactive-only (cadr int))
              (set! declare (delq int declare))))
          (unless (pair? (cdr declare))
            (set! declare #f)))
        (cond ((not (pair? args)) #f)
              (nobody
               (error "~a: No function body allowed" form))
              ((not (and (pair? (nth (if declare 1 0) args))
                         (eq? (car (nth (if declare 1 0) args))
                              'interactive)))
               (error "~a: Interactive form missing" form)))
        (list (if (and (pair? class) (eq? (car class) 'quote))
                  (cadr class)
                  class)
              (reverse keys)
              (reverse suffixes)
              docstr
              (if declare (cons declare args) args)
              interactive-only)))

    (define (list-ref-safe lst n)
      (let loop ((l lst) (i n))
        (cond ((< i 0) #f)
              ((= i 0) (if (pair? l) (car l) #f))
              ((pair? l) (loop (cdr l) (- i 1)))
              (else #f))))

    ;; ---------------------------------------------------------------
    ;; `transient--parse-child' / `-parse-group' / `-parse-suffix'
    ;; `transient.el:1413'-`:1560'
    ;; ---------------------------------------------------------------

    (define (transient--parse-child prefix spec)
      (cond ((null? spec)
             (error "Invalid transient--parse-child spec: ~a" spec))
            ((symbol? spec) (list (%s-quote spec)))
            ((vector? spec)
             (let ((c (transient--parse-group prefix spec)))
               (and c (list c))))
            ((pair? spec)
             (let ((c (transient--parse-suffix prefix spec)))
               (and c (list c))))
            ((string? spec) (list spec))
            (else
             (error "Invalid transient--parse-child spec: ~a" spec))))

    (define (%register-predicate-definition! key val)
      ;; A bare *function* name in one of the predicate slots is Emacs's
      ;; symbol (its `funcall` resolves the obarray). Here the slot keeps
      ;; the symbol, as Emacs does, and the closure that calls the
      ;; caller's own binding of it is attached to the symbol - emitted
      ;; beside the layout, so it resolves where the transient is defined
      ;; and is late-bound if the function is defined further down the
      ;; same file. Groups take this path too: `magit-log' predicates its
      ;; infix group with one (`magit-log.el:487').
      (when (memq key '(:if :if-not :inapt-if :inapt-if-not))
        (let ((pred (if (and (pair? val) (eq? (car val) 'quote))
                        (cadr val)
                        val)))
          (when (and (symbol? pred)
                     (not (keywordp pred))
                     (not (eq? pred #t))
                     (not (eq? pred #f)))
            (%add-generated-definition!
             (%put-code pred 'transient--function
                        ;; A *rest* parameter: the predicate is called
                        ;; with no arguments
                        ;; (`transient--predicate-call').
                        (list 'lambda
                              'transient--predicate-args
                              (list 'apply (%u pred)
                                    'transient--predicate-args))))
            #t))))

    (define (transient--parse-group prefix spec)
      (let ((class #f) (args '()))
        (define (use key value) (set! args (%args-put args key value)))
        ;; Emacs's `(append spec nil)' accepts a vector (its elements
        ;; become the list); Scheme's `append' does not.
        (set! spec (if (vector? spec) (vector->list spec)
                       (append spec '())))
        (when (integer? (%car spec))
          (use ':level (%s-value (car spec)))
          (set! spec (cdr spec)))
        (when (string? (%car spec))
          (use ':description (%s-value (car spec)))
          (set! spec (cdr spec)))
        (let loop-keywords ()
          (when (keywordp (%car spec))
            (let* ((key (car spec))
                   (val (if (pair? (cdr spec))
                            (cadr spec)
                            (error "No value for `~a'" key))))
              (set! spec (%cddr spec))
              (if (eq? key ':class)
                  (set! class val)
                  (begin
                    (%register-predicate-definition! key val)
                    (use key (%macroexp-quote-code val))))
              (loop-keywords))))
        (unless (or (pair? spec) (%non-nil? class)
                    (not (%args-get args ':setup-children)))
          (message "WARNING: %s: When %s is used, %s must also be specified"
                   'transient-define-prefix ':setup-children ':class))
        (%s-vector
         (%s-quote (cond ((%non-nil? class) class)
                         ((or (vector? (%car spec))
                              (symbol? (%car spec)))
                          'transient-columns)
                         (else 'transient-column)))
         (%args->code args)
         (apply %s-list
                (mapcan (lambda (s)
                          (transient--parse-child prefix s))
                        spec)))))

    (define (transient--parse-suffix prefix spec)
      (let ((class #f) (args '()))
        (define (use key value) (set! args (%args-put args key value)))
        ;; level
        (when (integer? (%car spec))
          (use ':level (%s-value (car spec)))
          (set! spec (cdr spec)))
        ;; key
        (when (or (string? (%car spec)) (vector? (%car spec)))
          (use ':key (%s-quote (car spec)))
          (set! spec (cdr spec)))
        ;; description
        (cond ((or (string? (%car spec))
                   (and (pair? (%car spec))
                        (eq? (car (%car spec)) 'lambda)
                        (not (%commandp (%car spec)))))
               (use ':description
                    (if (string? (%car spec))
                        (%s-value (car spec))
                        (%code-or-value-code (car spec))))
               (set! spec (cdr spec)))
              ((and (symbol? (%car spec))
                    (not (keywordp (%car spec)))
                    (not (%commandp (%car spec)))
                    (pair? (%cdr spec))
                    (%commandp (%cadr spec)))
               (use ':description (%macroexp-quote-code (car spec)))
               (set! spec (cdr spec))))
        ;; command, argument, or one of the informational keywords
        (cond ((and (keywordp (%car spec))
                    (memq (%car spec) '(:info :info* :cons))) #f)
              ((keywordp (%car spec))
               (error "Need command, argument, `:info', `:info*' or `:cons'; got `~a'"
                      (car spec)))
              ((symbol? (%car spec))
               (use ':command (%macroexp-quote-code (car spec)))
               (set! spec (cdr spec)))
              ;; During macro-expansion this is a `lambda' form (source
              ;; code); at run time it may also be a procedure object.
              ((and (%commandp (%car spec)) (not (string? (%car spec))))
               (let ((cmd (car spec)))
                 (set! spec (cdr spec))
                 (cond
                  ;; A function object cannot declare an interactive form
                  ;; here; Emacs `defalias'es it and reads the form off
                  ;; the object, which a Scheme closure does not keep.
                  ((procedure? cmd) (use ':command (%s-value cmd)))
                  ;; A lambda form at run time becomes a closure; at
                  ;; expansion time it becomes a generated command, as
                  ;; Emacs's `defalias' does.
                  ((%parse-runtime?) (use ':command (%s-expr cmd)))
                  (else
                   (let* ((key (%marker-datum (%args-get args ':key)))
                          (sym (string->symbol
                                (%transient-inline-command-name prefix key))))
                     (%add-generated-definition!
                      (%define-generated-inline-command sym cmd))
                     (use ':command (%s-quote sym)))))))
              ((or (string? (%car spec))
                   (and (pair? (%car spec)) (not (null? (%car spec)))))
               (let ((arg (car spec)))
                 (set! spec (cdr spec))
                 (cond ((pair? arg)
                        (use ':shortarg (%s-value (car arg)))
                        (use ':argument (%s-value (cadr arg)))
                        (set! arg (cadr arg)))
                       (else
                        (let ((shortarg (transient--derive-shortarg arg)))
                          (when shortarg
                            (use ':shortarg (%s-value shortarg))))
                        (use ':argument (%s-value arg))))
                 (use ':command
                      (if (%parse-runtime?)
                          (%s-value (%register-runtime-infix-command!
                                     prefix arg))
                          (let ((sym (string->symbol
                                      (%transient-command-name prefix arg))))
                            (%add-generated-definition!
                             (%define-generated-infix-command sym))
                            (%s-quote sym))))
                 (cond ((and (pair? spec) (not (null? (car spec)))
                             (not (keywordp (car spec))))
                        (set! class 'transient-option)
                        (use ':reader (%macroexp-quote-code (car spec)))
                        (set! spec (cdr spec)))
                       ((and (string? arg)
                             (string-suffix-p "=" arg))
                        (set! class 'transient-option))
                       (else (set! class 'transient-switch)))))
              (else
               (error "Need command, argument, `:info' or `:info*'; got ~a"
                      (car spec))))
        ;; keyword options
        (let loop-keywords ()
          (when (keywordp (%car spec))
            (let* ((key (car spec))
                   (val (if (pair? (cdr spec))
                            (cadr spec)
                            (error "No value for `~a'" key))))
              (set! spec (%cddr spec))
              (cond ((eq? key ':class) (set! class val))
                    ((eq? key ':info)
                     (set! class 'transient-information)
                     (use ':description (%code-or-value-code val)))
                    ((eq? key ':info*)
                     (set! class 'transient-information*)
                     (use ':description (%code-or-value-code val)))
                    ((eq? key ':cons)
                     (set! class 'transient-cons-option)
                     (use ':command
                          (if (%parse-runtime?)
                              (%s-value (%register-runtime-infix-command!
                                         prefix val))
                              (let ((sym (string->symbol
                                          (%transient-command-name prefix val))))
                                (%add-generated-definition!
                                 (%define-generated-infix-command sym))
                                (%s-quote sym))))
                     (use ':argument (%code-or-value-code val)))
                    ((%comma-form? val)
                     (use key (%s-expr (cadr val))))
                    (else
                     ;; A bare function name in a predicate slot: see
                     ;; `%register-predicate-definition!`.
                     (%register-predicate-definition! key val)
                     (use key (%macroexp-quote-code val))))
              (loop-keywords))))
        (when (pair? spec)
          (error "Need keyword, got ~s" (car spec)))
        ;; The `{p}' key prefix, then the shortarg fallback.
        (let ((key (%args-get args ':key)))
          (cond ((and key
                      (string-match "\\`\\({p}\\)" (%marker-datum key)))
                 (use ':key
                      (%s-value (replace-match (transient-common-command-prefix)
                                               #t #t (%marker-datum key) 1))))
                ((and (not key) (%args-get args ':shortarg))
                 (use ':key (%args-get args ':shortarg)))))
        (%s-cons (%s-quote (or class 'transient-suffix))
                 (%args->code args))))

    (define (%marker-datum marker)
      ;; The datum a description marker stands for, for the `{p}' key
      ;; check.
      (if (%s? marker)
          (case (%s-kind marker)
            ((quote value expr rawexpr) (car (%s-args marker)))
            (else #f))
          marker))

    ;; The definition macros - `transient.el:1134'-`:1321'
    ;; ---------------------------------------------------------------

    (define (%command-body forms form-name)
      ;; Drop Emacs's `declare' (Scheme has none) and answer
      ;; (INTERACTIVE . BODY).
      (let ((forms (if (and (pair? forms) (pair? (car forms))
                            (eq? (car (car forms)) 'declare))
                       (cdr forms)
                       forms)))
        (if (and (pair? forms) (pair? (car forms))
                 (eq? (car (car forms)) 'interactive))
            (cons (car forms) (cdr forms))
            (error "~a: Interactive form missing" form-name))))

    (define (%form-code form)
      ;; A body form from the caller is user code; the generated no-body
      ;; forms are markers already (a `%raw' expression of this
      ;; library's).
      (if (or (%u? form) (%raw? form) (%lit? form) (%s? form))
          form
          (%u form)))

    (define (%transient-arglist-split arglist)
      ;; An Emacs lambda list to (values FIXED OPTIONALS REST): the
      ;; names before `&optional', the optional specs after it (a symbol
      ;; or `(var init [svar])'), and the name after `&rest' or #f.
      ;; `define-command' takes Scheme parameters, so an optional
      ;; argument is unpacked from a rest parameter in the body.
      ;;--------------------------------------------------------------
      (let loop ((ds arglist) (mode 'fixed) (fixed '()) (optionals '())
                 (rest #f))
        (cond
         ((null? ds) (values (reverse fixed) (reverse optionals) rest))
         ((eq? (car ds) '&optional)
          (if (eq? mode 'fixed)
              (loop (cdr ds) 'optional fixed optionals rest)
              (error "~s: misplaced &optional" arglist)))
         ((eq? (car ds) '&rest)
          (if (and (pair? (cdr ds)) (null? (cddr ds)) (symbol? (cadr ds)))
              (values (reverse fixed) (reverse optionals) (cadr ds))
              (error "~s: bad &rest" arglist)))
         ((eq? mode 'fixed)
          (loop (cdr ds) mode (cons (car ds) fixed) optionals rest))
         ((eq? mode 'optional)
          (cond ((symbol? (car ds))
                 (loop (cdr ds) mode fixed (cons (car ds) optionals) rest))
                ((and (pair? (car ds)) (symbol? (caar ds))
                      (<= (length (car ds)) 3))
                 (loop (cdr ds) mode fixed (cons (car ds) optionals) rest))
                (else
                 (error "~s: bad optional argument" (car ds)))))
         (else (error "~s: bad argument" (car ds))))))

    (define (%define-command-code name arglist docstr body form-name no-body)
      ;; `(define-command (NAME . ARGLIST) DOC (interactive ...) BODY
      ;; ...)'. NO-BODY generates Emacs's default prefix body,
      ;; `(transient-setup 'NAME)'.
      ;;
      ;; **`&optional'/`&rest' are unpacked from a rest parameter**:
      ;; `define-command` takes Scheme parameters, and Magit's suffix
      ;; commands write Emacs lambda lists (`(&optional args files)`).
      ;; The command's public procedure still takes the fixed
      ;; arguments positionally and the rest as a list, and the body
      ;; sees the Emacs names bound.
      ;;--------------------------------------------------------------
      (let* ((pair (if no-body
                       (cons (%raw (list 'interactive))
                             (list (%raw (list 'transient-setup
                                               (list 'quote name)))))
                       (%command-body body form-name)))
             (interactive (car pair))
             (rest (cdr pair))
             (args (if no-body '() arglist)))
        (call-with-values (lambda () (%transient-arglist-split args))
          (lambda (fixed optionals restpar)
            (if (and (null? optionals) (not restpar))
                (append (list 'define-command
                              (%u (cons name args)))
                        (if (string? docstr) (list (%lit docstr)) '())
                        (list (%form-code interactive))
                        (map %form-code rest))
                (let* ((rest-id (gensym "transient-args"))
                       (n (gensym "transient-n"))
                       ;; Every generated identifier is emitted with the
                       ;; call site's context, and with the same context
                       ;; at its binding and its uses - a library-context
                       ;; symbol of the same name would be unbound.
                       (opt-bindings
                        (let loop ((specs optionals) (i 0) (acc '()))
                          (cond
                           ((null? specs) (reverse acc))
                           (else
                            (let* ((spec (car specs))
                                   (var (if (pair? spec) (car spec) spec))
                                   (init (and (pair? spec) (pair? (cdr spec))
                                              (cadr spec)))
                                   (value (list 'if
                                                (list '> (%u n) i)
                                                (list 'list-ref (%u rest-id) i)
                                                (if init (%u init) #f))))
                              (loop (cdr specs) (+ i 1)
                                    (cons (list (%u var) value) acc)))))))
                       (bindings
                        (append
                         (list (list (%u n) (list 'length (%u rest-id))))
                         opt-bindings
                         (if restpar
                             (list (list (%u restpar)
                                         (list 'drop (length optionals)
                                               (%u rest-id))))
                             '())))
                       (params (append (cons name fixed) rest-id)))
                  (append
                   (list 'define-command (%u params))
                   (if (string? docstr) (list (%lit docstr)) '())
                   (list (%form-code interactive))
                   ;; `let*': a later optional's default may name an
                   ;; earlier one (`(&optional (a nil) (b a))'), and the
                   ;; `&rest' binding follows them all.
                   (list (cons 'let*
                               (cons bindings (map %form-code rest)))))))))))

    (define (%define-plain-function-code name arglist)
      ;; Emacs's `(lambda ARGLIST)' fallback for a bodyless suffix with
      ;; no class default: a function that answers nil and is not a
      ;; command (measured: `fboundp' t, `commandp' nil).
      (list 'define (%u (cons name arglist)) #f))

    (define-syntax transient-define-prefix
      ;; "Define NAME as a transient prefix command.
      ;;
      ;; ARGLIST are the arguments that command takes.
      ;; DOCSTRING is the documentation string and is optional.
      ;;
      ;; These arguments can optionally be followed by key-value pairs.
      ;; Each key has to be a keyword symbol, either `:class' or a
      ;; keyword argument supported by the constructor of that class.
      ;; The `transient-prefix' class is used if the class is not
      ;; specified explicitly.
      ;;
      ;; GROUPs add key bindings for infix and suffix commands and
      ;; specify how these bindings are presented in the menu buffer.
      ;; At least one GROUP has to be specified. See info node
      ;; `(transient)Binding Suffix and Infix Commands'.
      ;;
      ;; The BODY is optional. If it is omitted, then ARGLIST is also
      ;; ignored and the function definition becomes:
      ;;
      ;;   (lambda ()
      ;;     (interactive)
      ;;     (transient-setup 'NAME))"
      (lambda (stx)
        (let* ((args (cdr (syntax->datum stx)))
               (nm (list-ref-safe args 0))
               (al (list-ref-safe args 1))
               (rest (if (pair? (cdr args)) (cddr args) '())))
          (unless (list? al)
            (error "Mandatory ARGLIST is missing"))
          (let* ((parsed (transient--expand-define-args
                          rest al 'transient-define-prefix #f))
                 (class (list-ref parsed 0))
                 (slots (list-ref parsed 1))
                 (groups (list-ref parsed 2))
                 (docstr (list-ref parsed 3))
                 (body (list-ref parsed 4))
                 (interactive-only (list-ref parsed 5)))
            ;; Definitions for the generated commands a specification
            ;; produced; Scheme has no function cells, so they are
            ;; top-level forms beside the layout, not `defalias' calls
            ;; inside it.
            (parameterize ((*transient--generated-definitions* '()))
              (let* ((layout (cons 'list
                                   (mapcan (lambda (s)
                                             (transient--parse-child nm s))
                                           groups)))
                     (defs (*transient--generated-definitions*)))
                (%emit stx (syntax transient-define-prefix)
                       (append
                        (list
                         'begin
                         (%define-command-code nm al docstr body
                                               'transient-define-prefix
                                               (not (pair? body)))
                         (%put-code nm 'interactive-only
                                    (%quote-code interactive-only))
                         (%put-code nm 'function-documentation
                                    (%quote-code docstr))
                         (%put-code nm 'transient--prefix
                                    (%object-code class 'transient-prefix
                                                  slots nm)))
                        defs
                        (list (list 'transient--set-layout
                                    (%quote-code nm) layout))))))))))

    (define-syntax transient-define-group
      ;; "Define one or more groups and store them in symbol NAME.
      ;;
      ;; Groups defined using this macro, can be used inside the
      ;; definition of transient prefix commands, by using the symbol
      ;; NAME where a group vector is expected. GROUPS has the same
      ;; form as for `transient-define-prefix'."
      (lambda (stx)
        (let* ((args (cdr (syntax->datum stx)))
               (nm (list-ref-safe args 0))
               (groups (cdr args)))
          (parameterize ((*transient--generated-definitions* '()))
            (let* ((layout (cons 'list
                                 (mapcan (lambda (s)
                                           (transient--parse-child nm s))
                                         groups)))
                   (defs (*transient--generated-definitions*)))
              (%emit stx (syntax transient-define-group)
                     (cons 'begin
                           (append defs
                                   (list (list 'transient--set-layout
                                               (%quote-code nm) layout))))))))))

    (define-syntax transient-define-suffix
      ;; "Define NAME as a transient suffix command.
      ;;
      ;; ARGLIST are the arguments that the command takes.
      ;; DOCSTRING is the documentation string and is optional.
      ;;
      ;; These arguments can optionally be followed by key-value pairs.
      ;; Each key has to be a keyword symbol, either `:class' or a
      ;; keyword argument supported by the constructor of that class.
      ;; The `transient-suffix' class is used if the class is not
      ;; specified explicitly.
      ;;
      ;; The BODY must begin with an `interactive' form that matches
      ;; ARGLIST. The infix arguments are usually accessed by using
      ;; `transient-args' inside `interactive'."
      (lambda (stx)
        (let* ((args (cdr (syntax->datum stx)))
               (nm (list-ref-safe args 0))
               (al (list-ref-safe args 1))
               (rest (if (pair? (cdr args)) (cddr args) '())))
          (unless (list? al)
            (error "Mandatory ARGLIST is missing"))
          (parameterize ((*transient--generated-definitions* '()))
           (let* ((parsed (transient--expand-define-args
                          rest al 'transient-define-suffix #f))
                 (class (list-ref parsed 0))
                 (slots (list-ref parsed 1))
                 (docstr (list-ref parsed 3))
                 (body (list-ref parsed 4))
                 (interactive-only (list-ref parsed 5))
                 (command-code
                  (cond ((pair? body)
                         (%define-command-code nm al docstr body
                                               'transient-define-suffix #f))
                        ((and class (oref-default class definition))
                         (list 'define-alias (%u nm)
                               (list 'oref-default
                                     (list 'quote (%lit class))
                                     'definition)))
                        (else
                         (%define-plain-function-code nm al))))
                 (object (%object-code class 'transient-suffix slots nm))
                 (defs (*transient--generated-definitions*)))
            (%emit stx (syntax transient-define-suffix)
                   (append
                    (list
                     'begin
                     command-code
                     (%put-code nm 'interactive-only
                                (%quote-code interactive-only))
                     (%put-code nm 'function-documentation
                                (%quote-code docstr)))
                    defs
                    (list
                     (%put-code nm 'transient--suffix object)))))))))

    (define-syntax transient-augment-suffix
      ;; "Augment existing command NAME with a new transient suffix
      ;; object. Similar to `transient-define-suffix' but define a
      ;; suffix object only."
      (lambda (stx)
        (let* ((args (cdr (syntax->datum stx)))
               (nm (list-ref-safe args 0))
               (rest (cdr args)))
          (parameterize ((*transient--generated-definitions* '()))
            (let* ((parsed (transient--expand-define-args
                            rest '() 'transient-augment-suffix #t))
                   (class (list-ref parsed 0))
                   (slots (list-ref parsed 1))
                   (object (%object-code class 'transient-suffix slots nm))
                   (defs (*transient--generated-definitions*)))
              (%emit stx (syntax transient-augment-suffix)
                     (cons 'begin
                           (append defs
                                   (list (%put-code nm 'transient--suffix
                                                    object))))))))))

    (define-syntax transient-define-infix
      ;; "Define NAME as a transient infix command.
      ;;
      ;; ARGLIST is always ignored and reserved for future use.
      ;; DOCSTRING is the documentation string and is optional.
      ;;
      ;; At least one key-value pair is required. All transient infix
      ;; commands are equal to each other (but not eq). It is
      ;; meaning-less to define an infix command, without providing at
      ;; least one keyword argument (usually `:argument' or
      ;; `:variable', depending on the class). The suffix class
      ;; defaults to `transient-switch' and can be set using the
      ;; `:class' keyword."
      (lambda (stx)
        (let* ((args (cdr (syntax->datum stx)))
               (nm (list-ref-safe args 0))
               (al (list-ref-safe args 1))
               (rest (if (pair? (cdr args)) (cddr args) '())))
          (unless (list? al)
            (error "Mandatory ARGLIST is missing"))
          ;; The generated definitions are collected and spliced beside
          ;; the alias, as `transient-define-prefix' splices them: a
          ;; symbolic `:if' gets its calling closure `put` on the symbol
          ;; (`%put-code' in `transient--parse-suffix'), and that is a
          ;; top-level definition the caller's module must hold.
          (parameterize ((*transient--generated-definitions* '()))
            (let* ((parsed (transient--expand-define-args
                            rest al 'transient-define-infix #t))
                   (class (list-ref parsed 0))
                   (slots (list-ref parsed 1))
                   (docstr (list-ref parsed 3))
                   (interactive-only (list-ref parsed 5))
                   ;; The object code is built first: it may add a
                   ;; predicate's calling closure to the generated
                   ;; definitions, which must be collected afterwards.
                   (object (%object-code class 'transient-switch slots nm))
                   (defs (*transient--generated-definitions*)))
              (%emit stx (syntax transient-define-infix)
                     (append
                      (list
                       'begin
                       (list 'define-alias (%u nm)
                             'transient--default-infix-command)
                       (%put-code nm 'interactive-only
                                  (%quote-code interactive-only))
                       (%put-code nm 'completion-predicate
                                  (%quote-code 'transient--suffix-only))
                       (%put-code nm 'function-documentation
                                  (%quote-code docstr)))
                      defs
                      (list
                       (%put-code nm 'transient--suffix object)))))))))

    (define-syntax transient-define-argument
      ;; "Define NAME as a transient infix command.
      ;;
      ;; Only use this alias to define an infix command that actually
      ;; sets an infix argument. To define a infix command that, for
      ;; example, sets a variable, use `transient-define-infix'
      ;; instead."
      (syntax-rules ()
        ((_ name arglist args ...)
         (transient-define-infix name arglist args ...))))

    ;; `transient.el:1324' - the command every infix argument is an
    ;; alias of. Its body's four dependencies (`transient-suffix-object',
    ;; `transient-infix-read', `transient-infix-set' and
    ;; `transient--show') arrive with the runtime tranche; defining the
    ;; command now is what lets the generated argument commands be
    ;; aliases (and therefore symbols in the layout, as in Emacs).
    (define-command (transient--default-infix-command)
      "Cannot show any documentation for this transient infix command.

When you request help for an infix command using `transient-help', that
usually shows the respective man-page and tries to jump to the location
where the respective argument is being described.

If no man-page is specified for the containing transient menu, then the
docstring is displayed instead, if any.

If the infix command doesn't have a docstring, as is the case here, then
this docstring is displayed instead, because technically infix commands
are aliases for `transient--default-infix-command'.

`describe-function' also shows the docstring of the infix command,
falling back to that of the same aliased command."
      (interactive)
      (let ((obj (transient-suffix-object)))
        (transient-infix-set obj (transient-infix-read obj)))
      (transient--show))

    (put 'transient--default-infix-command 'interactive-only #t)
    (put 'transient--default-infix-command 'completion-predicate
         'transient--suffix-only)

    ;; ---------------------------------------------------------------
    ;; Layout storage - `transient.el:1583'-`:1660'
    ;; ---------------------------------------------------------------

    (define (transient--set-layout prefix layout)
      (put prefix 'transient--layout (vector 2 #f layout)))

    (define (%length=? x n)
      (if (vector? x) (= (vector-length x) n) (= (length x) n)))

    (define (%natnum? x) (and (exact-integer? x) (>= x 0)))

    (define (transient--get-layout prefix)
      (let ((layout (get prefix 'transient--layout)))
        ;; The legacy "layout in the symbol's value" migration arm has
        ;; no counterpart: a library binding has no `symbol-value'.
        ;; Named in DEPARTURES.md.
        (cond ((not layout)
               (error "Not a transient prefix command or group definition: ~a"
                      prefix))
              ((vector? layout)
               (let ((version (vector-ref layout 0)))
                 (if (= version 2)
                     layout
                     (error "Unsupported layout version ~a for ~a"
                            version prefix))))
              (else
               ;; Upgrade from version 1.
               (transient--set-layout
                prefix
                (let upgrade ((spec layout))
                  (cond
                   ((and (vector? spec) (%length=? spec 3))
                    ;; The format used by emoji.el from Emacs <= 29.4.
                    (vector (vector-ref spec 0) (vector-ref spec 1)
                            (map upgrade (vector-ref spec 2))))
                   ((vector? spec)
                    (vector (vector-ref spec 1)
                            (let ((args (vector-ref spec 2))
                                  (level (vector-ref spec 0)))
                              (if level
                                  (plist-put args ':level level)
                                  args))
                            (map upgrade (vector-ref spec 3))))
                   ((and (pair? spec) (%length=? spec 3)
                         (or (not (car spec)) (%natnum? (car spec)))
                         (symbol? (cadr spec)))
                    (let ((level (car spec))
                          (class (cadr spec))
                          (args (list-ref spec 2)))
                      (cons class
                            (if level
                                (plist-put args ':level level)
                                args))))
                   ((pair? spec) (map upgrade spec))
                   (else spec))))))))

    (define (transient--get-children prefix)
      (vector-ref (transient--get-layout prefix) 2))

    (define (transient-parse-suffix prefix suffix)
      "Parse SUFFIX, to be added to PREFIX.
PREFIX is a prefix command symbol or object.
SUFFIX is a suffix command or a group specification (of
  the same forms as expected by `transient-define-prefix').
Intended for use in a group's `:setup-children' function."
      (when (cl-typep prefix 'transient-prefix)
        (set! prefix (oref prefix command)))
      (parameterize ((*transient--parse-phase* 'runtime))
        (%spec-realize (car (transient--parse-child prefix suffix)))))

    (define (transient-parse-suffixes prefix suffixes)
      "Parse SUFFIXES, to be added to PREFIX.
PREFIX is a prefix command symbol or object.
SUFFIXES is a list of suffix command or a group specification
  (of the same forms as expected by `transient-define-prefix').
Intended for use in a group's `:setup-children' function."
      (when (cl-typep prefix 'transient-prefix)
        (set! prefix (oref prefix command)))
      (map (lambda (s) (transient-parse-suffix prefix s)) suffixes))

    ;; ---------------------------------------------------------------
    ;;;; Edit - `transient.el:1662'-`:1905'
    ;; ---------------------------------------------------------------

    ;; **Placed here, ahead of its Emacs section (`transient.el:2773',
    ;; the Predicates block), because `transient--insert-suffix' reads
    ;; it and that is in this section.** It is a pure read of a child's
    ;; properties.
    (define (transient--suffix-predicate spec)
      (let ((props (transient--suffix-props spec)))
        (seq-some (lambda (prop)
                    (let ((pred (plist-get props prop)))
                      (and (%non-nil? pred) (list prop pred))))
                  '( :if :if-not
                     :if-nil :if-non-nil
                     :if-mode :if-not-mode
                     :if-derived :if-not-derived
                     :inapt-if :inapt-if-not
                     :inapt-if-nil :inapt-if-non-nil
                     :inapt-if-mode :inapt-if-not-mode
                     :inapt-if-derived :inapt-if-not-derived))))

    (define (%insert-report error-format message-format . args)
      ;; Emacs's `(funcall (if transient-error-on-insert-failure
      ;; #'error #'message) FORMAT ...)'. The two reporters format
      ;; differently here - Guile's `format' takes `~a'/`~s', the
      ;; tree's `message' Emacs's `%s'/`%S' - so each has its own.
      (if (transient-error-on-insert-failure)
          (apply error error-format args)
          (apply message message-format args)))

    (define (transient--insert-suffix prefix loc suffix action . keep-other)
      (let* ((keep-other (let ((k (and (pair? keep-other) (car keep-other))))
                           ;; Emacs's optional argument nil is `'()' or
                           ;; `#f' here; both mean "no KEEP-OTHER".
                           (if (null? k) #f k)))
             (suf (cond ((vector? suffix)
                         (%spec-realize (transient--parse-group prefix suffix)))
                        ((pair? suffix)
                         (%spec-realize (transient--parse-suffix prefix suffix)))
                        (else suffix))))
        (let ((found (transient--locate-child prefix loc)))
          (let ((elt (car-safe found))
                (group (and (pair? found) (cadr found))))
            (cond
             ((not elt)
              (%insert-report "Cannot insert ~s into ~a; ~a not found"
                              "Cannot insert %S into %s; %s not found"
                              suffix prefix loc))
             ((or (and (vector? suffix) (not (vector? elt)))
                  (and (pair? suffix) (vector? elt))
                  (and (string? suffix) (vector? elt)))
              (%insert-report "Cannot place ~s into ~a at ~a; ~a"
                              "Cannot place %S into %s at %s; %s"
                              suffix prefix loc
                              "suffixes and groups cannot be siblings"))
             (else
              (let* ((key (and (pair? suf) (transient--suffix-key suf)))
                     (conflict-cell
                      (and (not (eq? keep-other 'always))
                           key
                           (transient--locate-child prefix key)))
                     (conflict (car-safe conflict-cell)))
                (when (and conflict
                           (not (and (eq? action 'replace)
                                     (eq? conflict elt)))
                           (or (not keep-other)
                               (eq? (plist-get (transient--suffix-props suf)
                                               ':command)
                                    (plist-get (transient--suffix-props conflict)
                                               ':command)))
                           (equal? (transient--suffix-predicate suf)
                                   (transient--suffix-predicate conflict)))
                  (transient-remove-suffix prefix key)
                  (set! found (transient--locate-child prefix loc))
                  (set! elt (car-safe found))
                  (set! group (and (pair? found) (cadr found)))))
              (let ((mem (memq elt (vector-ref group 2))))
                (case action
                  ((insert)
                   (set-cdr! mem (cons elt (cdr mem)))
                   (set-car! mem suf))
                  ((append)
                   (set-cdr! mem (cons suf (cdr mem))))
                  ((replace)
                   (set-car! mem suf))))))))))

    (define (transient-insert-suffix prefix loc suffix . keep-other)
      "Insert a SUFFIX into PREFIX before LOC.
PREFIX is a prefix command, a symbol.
SUFFIX is a suffix command or a group specification (of
  the same forms as expected by `transient-define-prefix').
LOC is a command, a key vector, a key description (a string
  as returned by `key-description'), or a coordination list
  (whose last element may also be a command or key).
Remove a conflicting binding unless optional KEEP-OTHER is
  non-nil.  When the conflict appears to be a false-positive,
  non-nil KEEP-OTHER may be ignored, which can be prevented
  by using `always'.
See info node `(transient)Modifying Existing Transients'."
      (transient--insert-suffix prefix loc suffix 'insert keep-other))

    (define (transient-append-suffix prefix loc suffix . keep-other)
      "Insert a SUFFIX into PREFIX after LOC.
PREFIX is a prefix command, a symbol.
SUFFIX is a suffix command or a group specification (of
  the same forms as expected by `transient-define-prefix').
LOC is a command, a key vector, a key description (a string
  as returned by `key-description'), or a coordination list
  (whose last element may also be a command or key).
Remove a conflicting binding unless optional KEEP-OTHER is
  non-nil.  When the conflict appears to be a false-positive,
  non-nil KEEP-OTHER may be ignored, which can be prevented
  by using `always'.
See info node `(transient)Modifying Existing Transients'."
      (transient--insert-suffix prefix loc suffix 'append keep-other))

    (define (transient-replace-suffix prefix loc suffix)
      "Replace the suffix at LOC in PREFIX with SUFFIX.
PREFIX is a prefix command, a symbol.
SUFFIX is a suffix command or a group specification (of
  the same forms as expected by `transient-define-prefix').
LOC is a command, a key vector, a key description (a string
  as returned by `key-description'), or a coordination list
  (whose last element may also be a command or key).
See info node `(transient)Modifying Existing Transients'."
      (transient--insert-suffix prefix loc suffix 'replace))

    (define (transient-inline-group prefix group)
      "Inline the included GROUP into PREFIX.
Replace the symbol GROUP with its expanded layout in the
layout of PREFIX."
      (cl-assert (symbol? group))
      (let ((found (transient--locate-child prefix group)))
        (let ((suffix (car-safe found)) (parent (and (pair? found) (cadr found))))
          (when suffix
            (let* ((siblings (vector-ref parent 2))
                   (pos (cl-position group siblings)))
              (vector-set! parent 2
                           (nconc (take pos siblings)
                                  (transient--get-children group)
                                  (drop (+ pos 1) siblings))))))))

    (define (transient-remove-suffix prefix loc)
      "Remove the suffix or group at LOC in PREFIX.
PREFIX is a prefix command, a symbol.
LOC is a command, a key vector, a key description (a string
  as returned by `key-description'), or a coordination list
  (whose last element may also be a command or key).
See info node `(transient)Modifying Existing Transients'."
      (let ((found (transient--locate-child prefix loc)))
        (let ((suffix (car-safe found)) (group (and (pair? found) (cadr found))))
          (when suffix
            (vector-set! group 2 (delq suffix (vector-ref group 2)))))))

    (define (transient-suffix-put prefix loc prop value)
      "Edit the suffix at LOC in PREFIX, setting PROP to VALUE.
PREFIX is a prefix command, a symbol.
SUFFIX is a suffix command or a group specification (of
  the same forms as expected by `transient-define-prefix').
LOC is a command, a key vector, a key description (a string
  as returned by `key-description'), or a coordination list
  (whose last element may also be a command or key).
See info node `(transient)Modifying Existing Transients'."
      (let ((child (transient-get-suffix prefix loc)))
        (if (vector? child)
            (vector-set! child 1 (plist-put (vector-ref child 1) prop value))
            (set-cdr! child (plist-put (transient--suffix-props child)
                                       prop value)))))

    (define (transient--suffix-props spec) (cdr spec))

    (define (transient-get-suffix prefix loc)
      "Return the suffix or group at LOC in PREFIX.
PREFIX is a prefix command, a symbol.
LOC is a command, a key vector, a key description (a string
  as returned by `key-description'), or a coordination list
  (whose last element may also be a command or key).
See info node `(transient)Modifying Existing Transients'."
      (let ((child (car-safe (transient--locate-child prefix loc))))
        (or child
            (error "~a not found in ~a" loc prefix))))

    (define (transient--locate-child group loc)
      (when (symbol? group)
        (set! group (transient--get-layout group)))
      (when (vector? loc)
        (set! loc (vector->list loc)))
      (if (not (pair? loc))
          (seq-some (lambda (child)
                      (transient--match-child group loc child))
                    (vector-ref group 2))
          (let ((match (transient--nth (car loc) (vector-ref group 2))))
            (set! loc (cdr loc))
            (if match
                (if (pair? loc)
                    (transient--locate-child
                     match
                     (cond ((or (string? (car loc)) (symbol? (car loc)))
                            (car loc))
                           ((symbol? match)
                            (vconcat (cons 0 loc)))
                           (else (vconcat loc))))
                    (list match group))
                #f))))

    (define (transient--match-child group loc child)
      (cond ((string? child) #f)
            ((symbol? child)
             (if (symbol? loc)
                 (and (eq? child loc) (list child group))
                 (let ((include (transient--get-layout child)))
                   (and include (transient--locate-child include loc)))))
            ((vector? child)
             (seq-some (lambda (subgroup)
                         (transient--locate-child subgroup loc))
                       (vector-ref group 2)))
            ((pair? child)
             (and (if (symbol? loc)
                      (eq? (plist-get (transient--suffix-props child) ':command)
                           loc)
                      (equal? (kbd (transient--suffix-key child))
                              (kbd loc)))
                  (list child group)))
            (else #f)))

    (define (transient--nth n list)
      (nth (if (< n 0) (- (length list) (abs n)) n) list))

    (define (transient--suffix-key spec)
      (let ((props (transient--suffix-props spec)))
        (or (plist-get props ':key)
            (transient--command-key
             (plist-get props ':command)))))

    (define (transient--command-key cmd)
      (let ((obj (transient--suffix-prototype cmd)))
        (and obj
             (cond ((slot-boundp obj 'key) (oref obj key))
                   ((slot-exists-p obj 'shortarg)
                    (if (slot-boundp obj 'shortarg)
                        (oref obj shortarg)
                        (transient--derive-shortarg (oref obj argument))))
                   (else #f)))))

    (define (transient--suffix-prototype command)
      ;; Emacs also walks `(function-alias-p command)'; that has no
      ;; counterpart here (no function obarray), so an alias's own
      ;; name is the only name looked up. Named in DEPARTURES.md.
      (and (symbol? command)
           (get command 'transient--suffix)))

    (define (transient-set-default-level command level)
      "Set the default level of suffix COMMAND to LEVEL.

See `transient-default-level' for an introduction to how levels work.

A suffix command is made available if its level is smaller than or
equal to the level of the menu.  The level of a suffix command is
determined as follows:

1. The default level for all suffix commands, which is always 1.

2. The level set when the suffix command was defined using
   `transient-define-suffix', `transient-define-infix' or
   `transient-define-argument'.

3. The level set using this function.  Use this to override the
   value set using (2) or the default from (1).  (4) and (5)
   override the value set here.  This function can only be used for
   commands defined using the functions mentioned in (2); else you
   have to use (5).  Unless a command appears in multiple menus, it
   is better to use (5).

4. The level set when binding the suffix command in a specific menu.
   Package authors should avoid this, and prefer (2); unless they
   want to place a command on different levels in different menus.

5. The level interactively set for an individual suffix command in an
   individual menu, using \\<transient--docstr-hint-2>\\[transient-set-level]."
      (let ((proto (transient--suffix-prototype command)))
        (if proto
            (begin (oset proto level level) level)
            (user-error "Cannot set level for `~a'; no prototype object exists"
                        command))))

    ;; ---------------------------------------------------------------
    ;;;; Variables - `transient.el:1899'-`:2007'
    ;; ---------------------------------------------------------------
    ;;
    ;; **Five of Emacs's `defvar's are `let'-bound there, so they are
    ;; parameters here** - the tree's test for a dynamically bound
    ;; variable (`AGENTS.md'): `transient--prefix' (bound by every
    ;; wrapper that must tell "the transient being set up" from "the one
    ;; this suffix was invoked from"), `transient--shadowed-buffer',
    ;; `transient--pending-suffix', `transient--pending-group' and
    ;; `transient--history'. Everything else is only read and `setq'ed,
    ;; so it is a plain `define' with its Emacs name.
    ;;
    ;; **Two names collide with functions in a Lisp-1** and each is
    ;; renamed on one side: `transient--pre-command' the variable is
    ;; `transient--selected-pre-command' (the hook function keeps the
    ;; Emacs name), and `transient--debug' the variable is
    ;; `transient--debug-enabled' (the logging function keeps it). See
    ;; DEPARTURES.md.
    ;;
    ;; The three hooks are parameters with the tree's star spelling;
    ;; `add-hook' takes the parameter object, and Emacs's `defvar' of a
    ;; hook is otherwise `make-parameter'.

    (define transient-current-prefix
      ;; "The transient from which this suffix command was invoked.
      ;; This is an object representing that transient, use
      ;; `transient-current-command' to get the respective command."
      #f)

    (define transient-current-command
      ;; "The transient from which this suffix command was invoked.
      ;; This is a symbol representing that transient, use
      ;; `transient-current-prefix' to get the respective object."
      #f)

    (define transient-current-suffixes
      ;; "The suffixes of the transient from which this suffix command
      ;; was invoked. This is a list of objects."
      #f)

    (define *transient-exit-hook* (make-parameter '()))
    ;; ^ "Hook run after exiting a transient menu. Unlike
    ;; `transient-post-exit-hook', this runs even if another transient
    ;; menu becomes active at the same time."

    (define *transient-post-exit-hook* (make-parameter '()))
    ;; ^ "Hook run after exiting all transient menus. Unlike
    ;; `transient-exit-hook', this does not run if another transient
    ;; menu becomes active at the same time."

    (define *transient-setup-buffer-hook* (make-parameter '()))
    ;; ^ "Hook run when setting up the transient buffer. That buffer is
    ;; current and empty when this hook runs."

    (define *transient--prefix* (make-parameter #f))
    (define transient--layout #f)
    (define transient--suffixes #f)

    (define transient--stay #t)     ; "Do not exit the transient."
    (define transient--exit #f)     ; "Do exit the transient."

    (define transient--exitp #f)    ; "Whether to exit the transient."
    (define transient--showp #f)    ; "Whether to show the transient menu buffer."
    (define transient--helpp #f)    ; "Whether help-mode is active."
    (define transient--docsp #f)    ; "Whether docstring-mode is active."
    (define transient--editp #f)    ; "Whether edit-mode is active."

    (define transient--refreshp #f)
    ;; ^ "Whether to refresh the transient completely."

    (define transient--selected-pre-command #f)
    ;; ^ Emacs's `transient--pre-command' variable: "The pre-command
    ;; selected for `this-command'." Renamed for the Lisp-1 collision
    ;; with the hook function of that name.

    (define transient--all-levels-p #f)
    ;; ^ "Whether temporary display of suffixes on all levels is active."

    (define transient--timer #f)

    (define transient--stack #f)

    (define transient--minibuffer-depth 0)

    (define transient--buffer-name " *transient*")
    ;; ^ "Name of the transient buffer."

    (define transient--buffer #f)
    ;; ^ "The transient menu buffer."

    (define transient--window #f)
    ;; ^ "The window used to display transient's menu buffer."

    (define transient--original-window #f)
    ;; ^ "The window that was selected before the transient was invoked.
    ;; Usually it remains selected while the transient is active."

    (define transient--original-buffer #f)
    ;; ^ "The buffer that was current before the transient was invoked.
    ;; Usually it remains current while the transient is active."

    (define transient--restore-winconf #f)
    ;; ^ "Window configuration to restore after exiting help."

    (define *transient--shadowed-buffer* (make-parameter #f))
    ;; ^ "The buffer that is temporarily shadowed by the transient
    ;; buffer. This is bound while the suffix predicate is being
    ;; evaluated and while drawing in the transient buffer."

    (define *transient--pending-suffix* (make-parameter #f))
    ;; ^ "The suffix that is currently being processed. This is bound
    ;; while the suffix predicate is being evaluated, and while
    ;; functions that return faces are being evaluated."

    (define transient--current-suffix #f)
    ;; ^ "The suffix currently being invoked using a mouse event. Do not
    ;; use this; instead use function `transient-suffix-object'."

    (define *transient--pending-group* (make-parameter #f))
    ;; ^ "The group that is currently being processed. This is bound
    ;; while the suffixes are drawn in the transient buffer."

    (define transient--debug-enabled #f)
    ;; ^ Emacs's `transient--debug' variable: "Whether to put debug
    ;; information into *Messages*." Renamed for the Lisp-1 collision
    ;; with the logging function of that name.

    (define *transient--history* (make-parameter #f))

    (define transient--quit-commands
      ;; Emacs's list of command symbols; the Flow-Control tranche
      ;; compares it with the running command, whose value here is the
      ;; command's procedure, so that comparison is resolved then.
      '(transient-quit-one transient-quit-all top-level))

    ;; ---------------------------------------------------------------
    ;;;; Identities - `transient.el:2008'-`:2145'
    ;; ---------------------------------------------------------------

    (define (transient-active-prefix . prefixes-arg)
      "Return the active transient object.

Return nil if there is no active transient, if the transient buffer
isn't shown, and while the active transient is suspended (e.g., while
the minibuffer is in use).

Unlike `transient-current-prefix', which is only ever non-nil in code
that is run directly by a command that is invoked while a transient
is current, this function is also suitable for use in asynchronous
code, such as timers and callbacks (this function's main use-case).

If optional PREFIXES is non-nil, it must be a prefix command symbol
or a list of symbols, in which case the active transient object is
only returned if it matches one of PREFIXES."
      (let ((prefixes (if (pair? prefixes-arg) (car prefixes-arg) #f)))
        (and (%non-nil? transient--showp)
             (%non-nil? (*transient--prefix*))
             (or (not (%non-nil? prefixes))
                 (memq (oref (*transient--prefix*) command)
                       (ensure-list prefixes)))
             ;; Emacs's `(memq 'transient--pre-command
             ;; pre-command-hook)', with a hook here being a parameter
             ;; whose buffer-local half `hook-value' merges in. The
             ;; second arm is Emacs's local-`t'-marker rule: the current
             ;; buffer's hook value names the global list.
             (or (memq transient--pre-command (hook-value *pre-command-hook*))
                 (and (local-variable-p *pre-command-hook* (current-buffer))
                      (let ((local (buffer-local-value (current-buffer)
                                                       *pre-command-hook*)))
                        (and (pair? local)
                             (memq #t local)
                             (memq transient--pre-command
                                   (*pre-command-hook*)))))
             (*transient--prefix*)))))

    (define (transient-prefix-object)
      "Return the current prefix as an object.

While a transient is being setup or refreshed (which involves
preparing its suffixes) the variable `transient--prefix' can be
used to access the prefix object.  Thus this is what has to be
used in suffix methods such as `transient-format-description',
and in object-specific functions that are stored in suffix slots
such as `description'.

When a suffix command is invoked (i.e., in its `interactive' form
and function body) then the variable `transient-current-prefix'
has to be used instead.

Two distinct variables are needed, because any prefix may itself
be used as a suffix of another prefix, and such sub-prefixes have
to be able to tell themselves apart from the prefix they were
invoked from.

Regular suffix commands, which are not prefixes, do not have to
concern themselves with this distinction, so they can use this
function instead.  In the context of a plain suffix, it always
returns the value of the appropriate variable."
      (or (*transient--prefix*) transient-current-prefix))

    (define (transient-suffix-object . command-arg)
      "Return the object associated with the current suffix command.

Each suffix commands is associated with an object, which holds
additional information about the suffix, such as its value (in
the case of an infix command, which is a kind of suffix command).

This function is intended to be called by infix commands, which
are usually aliases of `transient--default-infix-command', which
is defined like this:

  (defun transient--default-infix-command ()
    (interactive)
    (let ((obj (transient-suffix-object)))
      (transient-infix-set obj (transient-infix-read obj)))
    (transient--show))

\\(User input is read outside of `interactive' to prevent the
command from being added to `command-history'.  See #23.)

Such commands need to be able to access their associated object
to guide how `transient-infix-read' reads the new value and to
store the read value.  Other suffix commands (including non-infix
commands) may also need the object to guide their behavior.

This function attempts to return the object associated with the
current suffix command even if the suffix command was not invoked
from a transient.  (For some suffix command that is a valid thing
to do, for others it is not.)  In that case nil may be returned,
if the command was not defined using one of the macros intended
to define such commands.

The optional argument COMMAND is intended for internal use.  If
you are contemplating using it in your own code, then you should
probably use this instead:

  (get COMMAND 'transient--suffix)"
      (let ((command (if (pair? command-arg) (car command-arg) #f)))
        ;; Emacs: `(when command (cl-check-type command command))'.
        ;; `cl-check-type' is not carried (`cl-macs.scm`'s header); its
        ;; expansion is written out, with the same `commandp' answer the
        ;; parse functions use.
        (when command
          (unless (%commandp command)
            (error "Wrong type argument: ~s, ~s, ~s"
                   'command command 'command)))
        (cond
         ((%non-nil? (*transient--pending-suffix*))
          (*transient--pending-suffix*))
         ((%non-nil? transient--current-suffix)
          transient--current-suffix)
         (else
          ;; Emacs's `(bind* (this-command (advice--cd*r
          ;; this-command)))' falls through with `this-command' bound to
          ;; the unadvised function; here that is the command's
          ;; procedure.
          (let ((this-command (advice--cd*r (*this-command*))))
            (if (%non-nil? this-command)
                (if (or (%non-nil? (*transient--prefix*))
                        (%non-nil? transient-current-prefix))
                    (let ((suffixes
                           (cl-remove-if-not
                            (lambda (obj)
                              (eq? (oref obj command)
                                   (or command
                                       (if (or (eq? this-command
                                                    'transient-set-level)
                                               (and (procedure? this-command)
                                                    (eq? this-command
                                                         transient-set-level)))
                                           ;; How it looks up the level's
                                           ;; command; `this-command' may
                                           ;; hold a symbol (a symbol
                                           ;; binding) or the command's
                                           ;; procedure.
                                           (*real-this-command*)
                                           this-command))))
                            (if (%non-nil? transient--suffixes)
                                transient--suffixes
                                transient-current-suffixes))))
                      (cond
                       ((length= suffixes 1)
                        (car suffixes))
                       ((cl-find-if
                         (lambda (obj)
                           (equal? (listify-key-sequence (kbd (oref obj key)))
                                   (listify-key-sequence (this-command-keys))))
                         suffixes))
                       ((and (%non-nil? command) (pair? suffixes))
                        (car suffixes))
                       ((length> suffixes 1)
                        (error "BUG: Cannot unambiguously determine suffix object"))
                       (else #f)))
                    ;; `(bind-and* (proto ...) (obj (clone proto)))'
                    (let ((proto (transient--suffix-prototype
                                  (or command this-command))))
                      (if (%non-nil? proto)
                          (let ((obj (clone proto)))
                            (transient-init-scope obj)
                            (transient-init-value obj)
                            obj)
                          #f)))
                #f))))))

    ;; `transient--suffix-prototype' is ported above, ahead of its
    ;; Emacs section, because `transient--insert-suffix' reads it; its
    ;; docstring there names the `function-alias-p' arm that has no
    ;; counterpart here.

    ;; ---------------------------------------------------------------
    ;;;; Keymaps - `transient.el:2146'-`:2509'
    ;; ---------------------------------------------------------------

    (defvar-keymap transient-base-map
      :doc "Parent of other keymaps used by Transient.

This is the parent keymap of all the keymaps that are used in
all transients: `transient-map' (which in turn is the parent
of the transient-specific keymaps), `transient-edit-map' and
`transient-sticky-map'.

If you change a binding here, then you might also have to edit
`transient-sticky-map' and `transient-common-commands'.  While
the latter isn't a proper transient prefix command, it can be
edited using the same functions as used for transients.

If you add a new command here, then you must also add a binding
to `transient-predicate-map'."
      "ESC ESC ESC" #'transient-quit-all
      "C-g"     #'transient-quit-one
      "C-q"     #'transient-quit-all
      "C-z"     #'transient-suspend
      "C-v"     #'transient-scroll-up
      "C-M-v"   #'transient-scroll-down
      "<next>"  #'transient-scroll-up
      "<prior>" #'transient-scroll-down)

    (defvar-keymap transient-map
      :doc "Top-level keymap used by all transients.

If you add a new command here, then you must also add a binding
to `transient-predicate-map'.  See also `transient-base-map'."
      :parent transient-base-map
      "C-u"     #'universal-argument
      "C--"     #'negative-argument
      "C-t"     #'transient-show
      "?"       #'transient-help
      "C-h"     #'transient-help
      "C-x 5 5" #'other-frame-prefix
      "C-x 4 4" #'other-window-prefix
      ;; These have additional bindings in transient-common-commands.
      "C-M-p"   #'transient-history-prev
      "C-M-n"   #'transient-history-next)

    (defvar-keymap transient-edit-map
      :doc "Keymap that is active while a transient in is in \"edit mode\"."
      :parent transient-base-map
      "?"   #'transient-help
      "C-h" #'transient-help)

    (defvar-keymap transient-sticky-map
      :doc "Keymap that is active while an incomplete key sequence is active."
      :parent transient-base-map
      "C-g" #'transient-quit-seq)

    (define transient-common-commands
      ;; "Commands available in all transient menus.
      ;;
      ;; The same functions, that are used to change bindings in
      ;; transient prefix commands and transient groups (defined using
      ;; `transient-define-group'), should be used to modify these
      ;; bindings as well.  The actual layout is stored in the symbol's
      ;; `transient--layout' property.  The variable value is only used
      ;; when customizing `transient-common-command-prefix', which resets
      ;; the value of `transient--layout' based on the values of that
      ;; option and this variable."
      #(:hide (lambda ()
                (and (not (equal? (vconcat transient--redisplay-key)
                                 (kbd (transient-common-command-prefix))))
                     (not (transient-show-common-commands))))
        #("Value commands"
         ("{p} s  " "Set"            transient-set)
         ("{p} C-s" "Save"           transient-save)
         ("{p} C-k" "Reset"          transient-reset)
         ("{p} p  " "Previous value" transient-history-prev)
         ("{p} n  " "Next value"     transient-history-next))
        #("Sticky commands"
         ;; Like `transient-sticky-map' except that "C-g" has to be bound
         ;; to a different command.
         ("C-g" "Quit prefix or transient" transient-quit-one)
         ("C-q" "Quit transient stack"     transient-quit-all)
         ("C-z" "Suspend transient stack"  transient-suspend))
        #("Customize"
         ("{p} t" transient-toggle-common)
         ("{p} l" "Show/hide suffixes" transient-set-level)
         ("{p} a" transient-toggle-level-limit))))

    (define transient--docstr-hint-1 #f)
    ;; ^ Emacs's `transient--docstr-hint-1' defvar, implicit inside
    ;; `transient--init-common-commands'.

    (define transient--docstr-hint-2 #f)
    ;; ^ Emacs's `transient--docstr-hint-2' defvar.

    (define (transient--init-common-commands)
      (transient--set-layout
       'transient-common-commands
       (list
        (parameterize ((*transient--parse-phase* 'runtime))
          (%spec-realize
           (car (transient--parse-child 'transient-common-commands
                                        transient-common-commands))))))
      (set! transient--docstr-hint-1
            (define-keymap (transient-common-command-prefix)
              'transient-common-command-prefix))
      (set! transient--docstr-hint-2
            (define-keymap (string-append (transient-common-command-prefix) " t")
              'transient-toggle-common)))

    (define-custom transient-common-command-prefix "C-x"
      "The prefix key used for most commands common to all menus.

Some shared commands are available in all transient menus, most of
which share a common prefix specified by this option.  By default the
bindings for these shared commands are only shown after pressing that
prefix key and before following that up with a valid key binding.

For historic reasons `C-x' is used by default, but users are
encouraged to pick another key, preferably one that is not commonly used
in Emacs but is still convenient to them.  See info node `(transient)
Common Suffix Commands'."
      :package-version '(transient . "0.8.8")
      :group 'transient
      :type 'key
      :initialize (lambda (symbol exp)
                    (custom-initialize-default symbol exp)
                    (transient--init-common-commands))
      :set (lambda (symbol value)
             ((get symbol 'custom-writer) symbol value)
             (transient--init-common-commands)))

    (defvar-keymap transient-popup-navigation-map
      :doc "One of the keymaps used when menu navigation is enabled.
See `transient-enable-menu-navigation'."
      "<up>"   #'transient-backward-button
      "<down>" #'transient-forward-button
      "C-r"    #'transient-isearch-backward
      "C-s"    #'transient-isearch-forward
      "M-RET"  #'transient-push-button)

    (defvar-keymap transient-button-map
      :doc "One of the keymaps used when menu navigation is enabled.
See `transient-enable-menu-navigation'."
      "<mouse-1>" #'transient-push-button
      "<mouse-2>" #'transient-push-button)

    (defvar-keymap transient-resume-mode-map
      :doc "Keymap for `transient-resume-mode'.

This keymap remaps every command that would usually just quit the
documentation buffer to `transient-resume', which additionally
resumes the suspended transient."
      "<remap> <Man-quit>"    #'transient-resume
      "<remap> <Info-exit>"   #'transient-resume
      "<remap> <quit-window>" #'transient-resume)

    (defvar-keymap transient-predicate-map
      :doc "Base keymap used to map common commands to their transient behavior.

The \"transient behavior\" of a command controls, among other
things, whether invoking the command causes the transient to be
exited or not, and whether infix arguments are exported before
doing so.

Each \"key\" is a command that is common to all transients and
that is bound in `transient-map', `transient-edit-map',
`transient-sticky-map' and/or `transient-common-command'.

Each binding is a \"pre-command\", a function that controls the
transient behavior of the respective command.

For transient commands that are bound in individual transients,
the transient behavior is specified using the `transient' slot
of the corresponding object."
      "<transient-suspend>"           #'transient--do-suspend
      "<transient-help>"              #'transient--do-stay
      "<transient-set-level>"         #'transient--do-stay
      "<transient-history-prev>"      #'transient--do-stay
      "<transient-history-next>"      #'transient--do-stay
      "<universal-argument>"          #'transient--do-stay
      "<universal-argument-more>"     #'transient--do-stay
      "<negative-argument>"           #'transient--do-minus
      "<digit-argument>"              #'transient--do-stay
      "<other-frame-prefix>"          #'transient--do-stay
      "<other-window-prefix>"         #'transient--do-stay
      "<top-level>"                   #'transient--do-quit-all
      "<transient-quit-all>"          #'transient--do-quit-all
      "<transient-quit-one>"          #'transient--do-quit-one
      "<transient-quit-seq>"          #'transient--do-stay
      "<transient-show>"              #'transient--do-stay
      "<transient-update>"            #'transient--do-stay
      "<transient-set>"               #'transient--do-call
      "<transient-set-and-exit>"      #'transient--do-exit
      "<transient-save>"              #'transient--do-call
      "<transient-save-and-exit>"     #'transient--do-exit
      "<transient-reset>"             #'transient--do-call
      "<describe-key-briefly>"        #'transient--do-stay
      "<describe-key>"                #'transient--do-stay
      "<transient-scroll-up>"         #'transient--do-scroll
      "<transient-scroll-down>"       #'transient--do-scroll
      "<mwheel-scroll>"               #'transient--do-scroll
      "<scroll-bar-toolkit-scroll>"   #'transient--do-scroll
      "<transient-noop>"              #'transient--do-noop
      "<transient-mouse-push-button>" #'transient--do-move
      "<transient-push-button>"       #'transient--do-push-button
      "<transient-backward-button>"   #'transient--do-move
      "<transient-forward-button>"    #'transient--do-move
      "<transient-isearch-backward>"  #'transient--do-move
      "<transient-isearch-forward>"   #'transient--do-move
      "<mouse-set-point>"             #'transient--do-mouse
      "<mouse-set-region>"            #'transient--do-mouse
      "<mouse-drag-region>"           #'transient--do-mouse
      "<transient-copy-menu-text>"    #'transient--do-stay
      "<transient-toggle-docstrings>" #'transient--do-stay
      ;; If a valid but incomplete prefix sequence is followed by an
      ;; unbound key, then Emacs calls the `undefined' command but does
      ;; not set `this-command', `this-original-command' or
      ;; `real-this-command' accordingly.  Instead they are nil.
      "<nil>"                         #'transient--do-warn
      ;; Bound to the `mouse-movement' event, this command is similar
      ;; to `ignore'.
      "<ignore-preserving-kill-region>" #'transient--do-noop)

    (define transient--transient-map #f)
    (define transient--predicate-map #f)
    (define transient--redisplay-map #f)
    (define transient--redisplay-key #f)

    (define (transient--push-keymap map)
      ;; Emacs's `transient--push-keymap' takes the *variable* and reads
      ;; it with `symbol-value'; a Scheme binding cannot be reached by
      ;; name, so the map itself is the argument here (the same
      ;; adaptation `internal-push-keymap' makes, keyboard.scm).
      (transient--debug "     push %s%s" map (if map "" " VOID"))
      (when map
        (with-demoted-errors "transient--push-keymap: %S"
          (internal-push-keymap map))))

    (define (transient--pop-keymap map)
      (when map
        (transient--debug "     pop  %s" map)
        (with-demoted-errors "transient--pop-keymap: %S"
          (internal-pop-keymap map))))

    (define (transient--make-transient-map)
      (let ((map (make-sparse-keymap)))
        (cond (transient--editp
               (keymap-set map (string-append (transient-common-command-prefix)
                                              " l")
                           'transient-set-level)
               (set-keymap-parent map transient-edit-map))
              (else (set-keymap-parent map transient-map)))
        (for-each
         (lambda (obj)
           (let ((key (oref obj key)))
             (when (vector? key)
               (set! key (key-description key))
               (oset obj key key))
             (when (transient-substitute-key-function)
               (set! key
                     (save-match-data
                       ((transient-substitute-key-function) obj)))
               (oset obj key key))
             (let* ((key-seq (kbd key))
                    (cmd (oref obj command))
                    (alt (transient--lookup-key map key-seq)))
               (cond ((not alt)
                      (define-key map key-seq cmd))
                     ((eq? alt cmd) #f)
                     ((oref obj inactive) #f)
                     ((oref obj inapt) #f)
                     ((let ((alt-obj (and (%non-nil? alt)
                                          (transient-suffix-object alt))))
                        (and alt-obj
                             (or (oref alt-obj inactive)
                                 (oref alt-obj inapt))))
                      (define-key map key-seq cmd))
                     ((transient-detect-key-conflicts)
                      (error "Cannot bind ~S to ~a and also ~a"
                             (string-trim key) cmd alt))
                     (else (define-key map key-seq cmd))))))
         (if (%non-nil? transient--suffixes) transient--suffixes '()))
        (let ((b (keymap-lookup map "-")))
          (when b (keymap-set map "<kp-subtract>" b)))
        (let ((b (keymap-lookup map "=")))
          (when b (keymap-set map "<kp-equal>" b)))
        (let ((b (keymap-lookup map "+")))
          (when b (keymap-set map "<kp-add>" b)))
        (when (transient-enable-menu-navigation)
          ;; `transient--make-redisplay-map' maps only over bindings that
          ;; are directly in the base keymap, so that cannot be a
          ;; composed keymap.
          (set-keymap-parent
           map (make-composed-keymap
                (keymap-parent map)
                transient-popup-navigation-map)))
        map))

    (define (transient--make-predicate-map)
      (let* ((default (transient--resolve-pre-command
                       (oref (*transient--prefix*) transient-suffix)))
             (return (and (%non-nil? transient--stack)
                          (oref (*transient--prefix*) return)))
             (map (make-sparse-keymap)))
        (set-keymap-parent map transient-predicate-map)
        (let ((non-suffix (transient--resolve-pre-command
                           (oref (*transient--prefix*) transient-non-suffix))))
          (when (or (and (slot-boundp (*transient--prefix*)
                                      'transient-switch-frame)
                         (%non-nil?
                          (transient--resolve-pre-command
                           (not (%non-nil?
                                 (oref (*transient--prefix*)
                                       transient-switch-frame))))))
                    (or (not (%non-nil? non-suffix))
                        (memq non-suffix
                              '(transient--do-warn transient--do-noop))))
            (define-key map (vector 'handle-switch-frame)
              'transient--do-suspend)))
        (for-each
         (lambda (obj)
           (let* ((cmd (oref obj command))
                  (id (vector cmd))
                  (kind (cond ((and (symbol? cmd)
                                    (get cmd 'transient--prefix))
                               'prefix)
                              ((cl-typep obj 'transient-infix) 'infix)
                              (else 'suffix)))
                  (pre
                   (cond
                    ((oref obj inactive) #f)
                    ((oref obj inapt) 'transient--do-warn-inapt)
                    ((slot-boundp obj 'transient)
                     (let ((do (transient--resolve-pre-command
                                (oref obj transient) #f #t)))
                       ;; Emacs's `pcase' over `(list kind do return)',
                       ;; with this tree's two nils tested by
                       ;; `%non-nil?' rather than matched literally.
                       (cond
                        ((eq? kind 'prefix)
                         (if (%non-nil? do)
                             'transient--do-recurse
                             'transient--do-stack))
                        ((eq? kind 'infix)
                         (if (%non-nil? do)
                             'transient--do-stay
                             'transient--do-exit))
                        ((eq? kind 'suffix)
                         (cond ((%non-nil? do) 'transient--do-call)
                               ((%non-nil? return) 'transient--do-return)
                               (else 'transient--do-exit)))
                        (else
                         (if (%non-nil? do) do 'transient--do-exit)))))
                    ((not (lookup-key transient-predicate-map id))
                     (cond
                      ((eq? kind 'prefix)
                       (cond ((or (memq default
                                        '(transient--do-stay
                                          transient--do-call))
                                  (%non-nil? default))
                              'transient--do-recurse)
                             (else 'transient--do-stack)))
                      ((eq? kind 'infix) 'transient--do-stay)
                      ((eq? kind 'suffix)
                       (cond ((%non-nil? default) 'transient--do-call)
                             ((%non-nil? return) 'transient--do-return)
                             (else 'transient--do-exit)))
                      (else default)))
                    (else #f))))
             (when pre
               (let ((alt (lookup-key map id)))
                 (if alt
                     (unless (eq? alt pre)
                       (define-key map (vconcat (oref obj key) id) pre))
                     (define-key map id pre))))))
         (if (%non-nil? transient--suffixes) transient--suffixes '()))
        map))

    (define (transient--make-redisplay-map)
      (set! transient--redisplay-key
            (cond ((eq? (*this-command*) transient-update)
                   (set! transient--showp #t)
                   (let ((keys (listify-key-sequence (*this-command-keys*))))
                     ;; Emacs pushes `(t . KEY)' to keep the events out
                     ;; of input-method re-reading; there are no input
                     ;; methods here, so the bare events are pushed.
                     (*unread-command-events* keys)
                     keys))
                  ((eq? (*this-command*) transient-quit-seq)
                   (*unread-command-events*
                    (butlast (listify-key-sequence (*this-command-keys*)) 2))
                   (and transient--redisplay-key
                        (butlast transient--redisplay-key)))
                  (else #f)))
      (let ((topmap (make-sparse-keymap))
            (submap (make-sparse-keymap)))
        (when transient--redisplay-key
          (define-key topmap (vconcat transient--redisplay-key) submap)
          (set-keymap-parent submap transient-sticky-map))
        (let ((source
               (if transient--redisplay-key
                   (let ((key (vconcat transient--redisplay-key)))
                     (or (lookup-key transient--transient-map key)
                         (let ((regular (%transient--translate-key-sequence key)))
                           (and regular
                                (lookup-key transient--transient-map
                                            (vconcat regular))))))
                   transient--transient-map)))
          ;; Emacs's `map-keymap-internal' over nil is not an error - nil
          ;; is an empty keymap there; this tree's keymaps are records,
          ;; and #f is "no map yet".
          (when (keymapp source)
            (map-keymap-internal
             (lambda (key def)
               (when (and (not (and (integer? key) (= key 27)))
                          (keymapp def))
                 (define-key topmap
                   (vconcat transient--redisplay-key (vector key))
                   'transient-update)))
             source)))
        topmap))

    (define (%transient--translate-key-sequence key)
      ;; Emacs looks KEY up in `local-function-key-map' and then redoes
      ;; the lookup with the translation. This tree's equivalent is
      ;; `function-key-translate' over the events; nil when nothing is
      ;; translated.
      (let* ((events (vector->list key))
             (translated (map function-key-translate events)))
        (and (not (equal? events translated))
             (list->vector translated))))

    ;; ---------------------------------------------------------------
    ;;;; Setup - `transient.el:2510'-`:2793'
    ;; ---------------------------------------------------------------
    ;;
    ;; The runtime's first half. Emacs's later sections (Value, Scope,
    ;; Display, History) are called from here and are still to be
    ;; ported; those names are forward references, as they are in the
    ;; C, which does not care about definition order.

    ;; **The pre-command functions a predicate map names.** Emacs's map
    ;; holds symbols and `funcall` resolves them through the obarray;
    ;; this tree has no function obarray, so the library's own
    ;; `transient--do-*` functions are registered here as they are
    ;; defined (at the end, `;;;; Pre-Commands`). A symbol that is not
    ;; registered signals by name - the departure for a user function
    ;; symbol in `transient-non-suffix` and for `:if` predicates, whose
    ;; bindings the parser puts on the symbol at definition time.
    (define %transient-functions (make-hash-table))

    (define (transient--register-function! name procedure)
      (hashq-set! %transient-functions name procedure)
      #f)

    (define (transient--function-value name-or-procedure)
      ;; A symbol to its function, a procedure unchanged, #f otherwise.
      (cond ((procedure? name-or-procedure) name-or-procedure)
            ((symbol? name-or-procedure)
             (hashq-ref %transient-functions name-or-procedure))
            (else #f)))

    (define (%transient-command-symbol command)
      ;; The command *symbol* Emacs's `this-command` holds, from this
      ;; tree's value (a symbol from a map or menu, or the procedure a
      ;; keymap bound).
      (cond ((symbol? command) command)
            ((procedure? command)
             (let ((record (command-record-of command)))
               (and record
                    (string->symbol (command-name record)))))
            ((command-type? command)
             (string->symbol (command-name command)))
            (else #f)))

    (define (%transient-command-named? command name)
      ;; Emacs's `(eq this-command 'NAME)`, through the command's name.
      (or (eq? command name)
          (eq? (%transient-command-symbol command) name)))

    (define %transient-no-slot (list 'transient-no-slot))

    (define (transient--symbol-value symbol)
      ;; GNU Emacs's `symbol-value` for the variables transient's
      ;; `:if-nil`/`:if-non-nil` tests name. A Scheme binding cannot be
      ;; reached by name, so the three sources Magit's transients use
      ;; are read in turn: the current buffer's buffer-local slot (a
      ;; minor-mode variable), a `define-custom` option's recorded
      ;; reader, and `buffer-file-name` (a buffer field). Anything else
      ;; signals, naming the variable - `symbol-value`'s `void-variable`
      ;; in Emacs.
      (let ((value (if (current-buffer)
                       (buffer-local-value (current-buffer) symbol
                                           %transient-no-slot)
                       %transient-no-slot)))
        (cond ((not (eq? value %transient-no-slot)) value)
              ((get symbol 'custom-reader)
               ;; The reader takes the symbol and ignores it (the
               ;; `define-custom` convention, `custom.scm`); Emacs's
               ;; `symbol-value` takes none.
               ((get symbol 'custom-reader) symbol))
              ((eq? symbol 'buffer-file-name) (buffer-file-name))
              ;; A `:global` minor mode's variable is `default-value`'s
              ;; (`easy-mmode.scm`): Emacs's `symbol-value` of a global
              ;; `defvar`. `magit-wip-mode` is the first transient
              ;; predicate that names one.
              ((default-boundp symbol) (default-value symbol))
              ((and (procedure? *minor-mode-list*)
                    ;; `(memq SYMBOL minor-mode-list)': the parameter
                    ;; *read* - an extra pair of parens applied the list
                    ;; itself, and any `:if-nil'/`:if-non-nil' naming a
                    ;; symbol that got this far died with "Wrong type to
                    ;; apply: (magit-wip-mode ... abbrev-mode)".
                    (memq symbol (*minor-mode-list*)))
               #f)
              (else
               (error "No way to read the variable `~a' here" symbol)))))

    (define (transient--predicate-call predicate)
      ;; Emacs's `(funcall PREDICATE)`: a lambda the parser evaluated is
      ;; a procedure; a bare function name is the closure the parser
      ;; put on the symbol (`transient--parse-suffix`).
      (cond ((procedure? predicate) (predicate))
            ((symbol? predicate)
             (let ((function (get predicate 'transient--function)))
               (if function
                   (function)
                   (error "No function for transient predicate `~a'"
                          predicate))))
            (else (error "Invalid transient predicate: ~s" predicate))))

    (define (transient--load-command-if-autoload cmd)
      ;; GNU Emacs's `transient--load-command-if-autoload`
      ;; (`transient.el:2790'): a symbol whose function cell holds an
      ;; autoload is loaded. This tree's autoload table is
      ;; `%command-autoloads`, consulted by `command-record-named`,
      ;; which loads the library the name belongs to - the same moment
      ;; Emacs's autoload fires.
      ;;--------------------------------------------------------------
      (when (symbol? cmd)
        (command-record-named cmd))
      #f)

    ;; `transient--debug' is `;;;; Flow-Control`'s, as in the C; the
    ;; functions above call it before it is defined, which is legal for
    ;; a procedure reference.

    (define (transient-setup . args)
      "Setup the transient specified by NAME.

This function is called by transient prefix commands to setup the
transient.  In that case NAME is mandatory, LAYOUT and EDIT must
be nil and PARAMS may be (but usually is not) used to set, e.g.,
the \"scope\" of the transient (see `transient-define-prefix').

This function is also called internally, in which case LAYOUT and
EDIT may be non-nil."
      (transient--debug 'setup)
      (transient--with-emergency-exit :setup
        (let ((name (list-ref-safe args 0))
              (layout (list-ref-safe args 1))
              (edit (list-ref-safe args 2))
              (params (if (and (pair? args)
                               (pair? (cdr args))
                               (pair? (cddr args)))
                          (cdddr args)
                          '())))
          (cond
           ((not name)
            ;; Switching between regular and edit mode.
            (transient--pop-keymap transient--transient-map)
            (transient--pop-keymap transient--redisplay-map)
            (set! name (oref (*transient--prefix*) command))
            (set! params (list ':scope (oref (*transient--prefix*) scope))))
           ((*transient--prefix*)
            ;; Invoked as a ":transient-non-suffix 'transient--do-{stay,call}"
            ;; of an outer prefix.  Unlike the usual `transient--do-stack',
            ;; these predicates fail to clean up after the outer prefix.
            (transient--pop-keymap transient--transient-map)
            (transient--pop-keymap transient--redisplay-map))
           ((not (or layout                    ; resuming parent/suspended prefix
                     transient-current-command)) ; entering child prefix
            (transient--stack-zap))              ; replace suspended prefix, if any
           (edit
            ;; Returning from help to edit.
            (set! transient--editp #t)))
          (transient--env-apply
           (lambda ()
             (transient--init-transient name layout params)
             (transient--history-init (*transient--prefix*))
             (set! transient--original-window (selected-window))
             (set! transient--original-buffer (current-buffer))
             (set! transient--minibuffer-depth (minibuffer-depth))
             (transient--redisplay))
           (get name 'transient--prefix))
          (transient--suspend-text-conversion-style)
          (transient--setup-transient)
          (transient--suspend-which-key-mode))))

    (cl-defgeneric transient-setup-children (group children)
      "Setup the CHILDREN of GROUP.
If the value of the `setup-children' slot is non-nil, then call
that function with CHILDREN as the only argument and return the
value.  Otherwise return CHILDREN as is.")

    (cl-defmethod transient-setup-children ((group transient-group) children)
      (if (slot-boundp group 'setup-children)
          ((oref group setup-children) children)
          children))

    (define (transient--env-apply fn . prefix-arg)
      ;; `(if-let* ((env (oref (or prefix transient--prefix) environment)))
      ;;      (funcall env fn) (funcall fn))'
      (let* ((prefix (if (pair? prefix-arg)
                         (car prefix-arg)
                         (*transient--prefix*)))
             (env (and prefix (oref prefix environment))))
        (if (%non-nil? env) (env fn) (fn))))

    (define (transient--init-transient . args)
      ;; Set the prefix's value from suffix values, except during
      ;; initial setup (when NAME is non-nil) or when the invoked
      ;; suffix indicated that it just updated the prefix's value.
      (let ((name (list-ref-safe args 0))
            (layout (list-ref-safe args 1))
            (params (list-ref-safe args 2)))
        (unless (or name (eq? transient--refreshp 'updated-value))
          (oset (*transient--prefix*) value (transient--get-extended-value)))
        (transient--init-objects name layout params)
        (transient--init-keymaps)))

    (define (transient--init-keymaps)
      (set! transient--predicate-map (transient--make-predicate-map))
      (set! transient--transient-map (transient--make-transient-map))
      (set! transient--redisplay-map (transient--make-redisplay-map)))

    (define (transient--init-objects . args)
      (let ((name (list-ref-safe args 0))
            (layout (list-ref-safe args 1))
            (params (list-ref-safe args 2)))
        (if name
            ;; `(setq transient--prefix (transient--init-prefix ...))'
            ;; (`transient.el:2588'): the setter is the assignment. An
            ;; extra pair of parens here applies the *old* value (a
            ;; parameter's setter answers it) and every prefix setup
            ;; died with "Wrong type to apply: #f".
            (*transient--prefix* (transient--init-prefix name params))
            (set! name (oref (*transient--prefix*) command)))
        (set! transient--refreshp
              (oref (*transient--prefix*) refresh-suffixes))
        (set! transient--layout
              (or (and (not (%non-nil? transient--refreshp)) layout)
                  (transient--init-suffixes name)))
        (set! transient--suffixes
              (transient--flatten-suffixes transient--layout))
        (slot-makeunbound (*transient--prefix*) 'value)))

    (define (transient--init-prefix name . params-arg)
      (let* ((params (if (pair? params-arg) (car params-arg) '()))
             (proto (get name 'transient--prefix))
             (levels (or (alist-get name transient-levels) '()))
             (obj (apply clone proto
                         ':prototype proto
                         ':level (or (alist-get #t levels)
                                     (transient-default-level))
                         params)))
        (transient-init-value obj)
        (transient-init-return obj)
        (transient-init-scope obj)
        obj))

    (define (transient--init-suffixes name)
      (let ((levels (alist-get name transient-levels)))
        (mapcan (lambda (c) (transient--init-child levels c #f))
                (append (transient--get-children name)
                        (and (not transient--editp)
                             (transient--get-children
                              'transient-common-commands))))))

    (define (transient--flatten-suffixes layout)
      (reverse
       (let loop ((def layout))
         (cl-typecase def
           (string '())
           (transient-information '())
           (list (mapcan loop def))
           (transient-group (mapcan loop (oref def suffixes)))
           (transient-suffix (list def))))))

    (define (transient--init-child levels spec parent)
      (cl-etypecase spec
        (symbol (mapcan (lambda (c) (transient--init-child levels c parent))
                        (transient--get-children spec)))
        (vector (transient--init-group levels spec parent))
        (list (transient--init-suffix levels spec parent))
        (string (list spec))))

    (define (transient--init-group levels spec parent)
      ;; Emacs's `pcase-let*`: `[,class ,args ,children] spec' - a
      ;; three-element vector.
      (let* ((class (vector-ref spec 0))
             (args (vector-ref spec 1))
             (children (vector-ref spec 2))
             (level (or (plist-get args ':level)
                        transient--default-child-level)))
        ;; `and-let*' over the C's five bindings and the body.
        (and (transient--use-level-p level)
             (let ((obj (apply (%eieio-class-constructor class)
                               ':parent parent ':level level args)))
               (and (transient--use-suffix-p obj)
                    (begin
                      (when (transient--inapt-suffix-p obj)
                        (oset obj inapt #t))
                      #t)
                    (let ((suffixes
                           (mapcan (lambda (c)
                                     (transient--init-child levels c obj))
                                   (transient-setup-children obj children))))
                      (oset obj suffixes suffixes)
                      (list obj)))))))

    (define (transient--init-suffix levels spec parent)
      (let* ((class (car spec))
             (args (cdr spec))
             (cmd (plist-get args ':command)))
        (transient--load-command-if-autoload cmd)
        (let* ((key (plist-get args ':key))
               (key (and key (kbd key)))
               (proto (and cmd (transient--suffix-prototype cmd)))
               (level (or (alist-get (cons cmd key) levels #f #f equal?)
                          (alist-get cmd levels)
                          (plist-get args ':level)
                          (and proto (oref proto level))
                          transient--default-child-level))
               (args (plist-put (copy-sequence args) ':level level))
               (obj (if (child-of-class-p class 'transient-information)
                        (apply (%eieio-class-constructor class)
                               ':parent parent args)
                        (begin
                          (unless (and cmd (symbol? cmd))
                            (error "BUG: Non-symbolic suffix command: ~a" cmd))
                          (if proto
                              (apply clone proto ':parent parent args)
                              (apply (%eieio-class-constructor class)
                                     ':command cmd ':parent parent args)))))
               (active (and (transient--use-level-p level)
                            (transient--use-suffix-p obj)))
               (inapt (and active (transient--inapt-suffix-p obj)))
               (active (and active (not inapt))))
          (cond (inapt
                 (oset obj inapt #t))
                ((not active)
                 (oset obj inactive #t)))
          (cond ((not cmd) #f)
                ((%commandp cmd) #f)
                ((or (cl-typep obj 'transient-switch)
                     (cl-typep obj 'transient-option))
                 ;; As a temporary special case, if the package was compiled
                 ;; with an older version of Transient, then we must define
                 ;; "anonymous" switch and option commands here. Emacs
                 ;; `defalias'es the symbol; this tree's command table is
                 ;; keyed by name, so the alias is registered by evaluating
                 ;; the same `define-alias`.
                 (eval (list 'define-alias cmd
                             'transient--default-infix-command)
                       (current-module)))
                (active
                 (error "Suffix command ~a is not defined or autoloaded" cmd)))
          (unless (cl-typep obj 'transient-information)
            (transient--init-suffix-key obj)
            (transient-init-scope obj)
            (transient-init-value obj))
          (list obj))))

    (cl-defmethod transient--init-suffix-key ((obj transient-suffix))
      (unless (slot-boundp obj 'key)
        (error "No key for ~a" (oref obj command))))

    (cl-defmethod transient--init-suffix-key ((obj transient-argument))
      (if (transient-switches--eieio-childp obj)
          (cl-call-next-method obj)
          (begin
            (let ((argument (oref obj argument)))
              (when (and (not (slot-boundp obj 'shortarg))
                         (string? argument))
                (let ((shortarg (transient--derive-shortarg argument)))
                  (when shortarg
                    (oset obj shortarg shortarg)))))
            (unless (slot-boundp obj 'key)
              (if (slot-boundp obj 'shortarg)
                  (oset obj key (oref obj shortarg))
                  (error "No key for ~a" (oref obj command)))))))

    (define (transient--use-level-p level . edit-arg)
      (or transient--all-levels-p
          (and transient--editp
               (not (and (pair? edit-arg) (car edit-arg))))
          (and (>= level 1)
               (<= level (oref (*transient--prefix*) level)))))

    (define (transient--use-suffix-p obj)
      (parameterize ((*transient--shadowed-buffer* (current-buffer))
                     (*transient--pending-suffix* obj))
        (transient--do-suffix-p
         (oref obj if)
         (oref obj if-not)
         (oref obj if-nil)
         (oref obj if-non-nil)
         (oref obj if-mode)
         (oref obj if-not-mode)
         (oref obj if-derived)
         (oref obj if-not-derived)
         #t)))

    (define (transient--inapt-suffix-p obj)
      (or (let ((parent (oref obj parent)))
            (and parent (oref parent inapt)))
          (parameterize ((*transient--shadowed-buffer* (current-buffer))
                         (*transient--pending-suffix* obj))
            (transient--do-suffix-p
             (oref obj inapt-if)
             (oref obj inapt-if-not)
             (oref obj inapt-if-nil)
             (oref obj inapt-if-non-nil)
             (oref obj inapt-if-mode)
             (oref obj inapt-if-not-mode)
             (oref obj inapt-if-derived)
             (oref obj inapt-if-not-derived)
             #f))))

    (define (transient--do-suffix-p
             if-pred if-not if-nil if-non-nil if-mode if-not-mode
             if-derived if-not-derived default)
      ;; **The first parameter is `if-pred`, not Emacs's `if`**: a
      ;; formal named `if` shadows the conditional syntax in Scheme, and
      ;; the body's `(if ...)` forms become calls of the argument
      ;; (measured: operands are evaluated first, so the whole clause ran
      ;; and `memq` got a symbol where it wanted a list). The *slot*
      ;; names stay Emacs's.
      ;;
      ;; Emacs's `cond` tests `!NILP`, so every answer is normalised:
      ;; a predicate answering `'()` is nil there and must be #f here.
      (cond
       ((%non-nil? if-pred) (%non-nil? (transient--predicate-call if-pred)))
       ((%non-nil? if-not) (not (%non-nil? (transient--predicate-call if-not))))
       ((%non-nil? if-non-nil) (%non-nil? (transient--symbol-value if-non-nil)))
       ((%non-nil? if-nil) (not (%non-nil? (transient--symbol-value if-nil))))
       ((%non-nil? if-mode)
        (%non-nil? (if (pair? if-mode)
                       (memq (major-mode) if-mode)
                       (eq? (major-mode) if-mode))))
       ((%non-nil? if-not-mode)
        (not (%non-nil? (if (pair? if-not-mode)
                            (memq (major-mode) if-not-mode)
                            (eq? (major-mode) if-not-mode)))))
       ((%non-nil? if-derived)
        (%non-nil? (if (or (not (pair? if-derived))
                           (>= emacs-major-version 30))
                       (derived-mode-p if-derived)
                       (apply derived-mode-p if-derived))))
       ((%non-nil? if-not-derived)
        (not (%non-nil? (if (or (not (pair? if-not-derived))
                               (>= emacs-major-version 30))
                           (derived-mode-p if-not-derived)
                           (apply derived-mode-p if-not-derived)))))
       (else default)))

    (define (transient--suffix-predicate spec)
      (let ((props (transient--suffix-props spec)))
        (let loop ((names '( :if :if-not
                             :if-nil :if-non-nil
                             :if-mode :if-not-mode
                             :if-derived :if-not-derived
                             :inapt-if :inapt-if-not
                             :inapt-if-nil :inapt-if-non-nil
                             :inapt-if-mode :inapt-if-not-mode
                             :inapt-if-derived :inapt-if-not-derived)))
          (and (pair? names)
               (let ((pred (plist-get props (car names))))
                 (if (%non-nil? pred)
                     (list (car names) pred)
                     (loop (cdr names))))))))

    ;; ---------------------------------------------------------------
    ;;;; Flow-Control - `transient.el:2794'-`:3241'
    ;; ---------------------------------------------------------------

    (define (transient--setup-transient)
      (transient--debug 'setup-transient)
      (transient--push-keymap transient--transient-map)
      (transient--push-keymap transient--redisplay-map)
      (add-hook *pre-command-hook* transient--pre-command 99)
      (add-hook *post-command-hook* transient--post-command)
      (advice-add 'recursive-edit ':around transient--recursive-edit)
      (transient--quit-kludge 'enable)
      (when transient--exitp
        ;; This prefix command was invoked as the suffix of another.
        ;; Prevent `transient--post-command' from removing the hooks
        ;; that we just added.
        (set! transient--exitp 'replace)))

    (define (transient--refresh-transient)
      (transient--debug 'refresh-transient)
      (transient--pop-keymap transient--predicate-map)
      (transient--pop-keymap transient--transient-map)
      (transient--pop-keymap transient--redisplay-map)
      (transient--init-transient)
      (transient--push-keymap transient--transient-map)
      (transient--push-keymap transient--redisplay-map)
      (when (pending-uarg)
        ;; Emacs re-installs `universal-argument-map' as the transient
        ;; map. This tree's prefix digits are the command loop's state
        ;; (`pending-uarg`), not a keymap, so there is nothing to
        ;; re-install - named in DEPARTURES.md.
        #f)
      (transient--redisplay))

    (define (transient--pre-command)
      (transient--debug 'pre-command)
      (transient--with-emergency-exit :pre-command
        ;; The use of `overriding-terminal-local-map' does not prevent the
        ;; lookup of command remappings in the overridden maps, which can
        ;; lead to a suffix being remapped to a non-suffix. We have to undo
        ;; the remapping in that case. However, remapping a non-suffix to
        ;; another should remain possible.
        (when (and (transient--get-pre-command (*this-original-command*) #f
                                               'suffix)
                   (not (transient--get-pre-command (*this-command*) #f
                                                    'suffix)))
          (*this-command* (*this-original-command*)))
        (cond
         ((or (%transient-command-named? (*this-command*) 'transient-update)
              (%transient-command-named? (*this-command*) 'transient-quit-seq))
          (transient--pop-keymap transient--redisplay-map))
         ((and transient--helpp
               (not (let loop ((cmds transient--quit-commands))
                      (and (pair? cmds)
                           (or (%transient-command-named? (*this-command*)
                                                          (car cmds))
                               (loop (cdr cmds)))))))
          (cond
           ((transient-help)
            (transient--do-suspend)
            (*this-command* 'transient-suspend)
            (transient--pre-exit))
           ((not (transient--edebug-command-p))
            (*this-command* 'transient-undefined))))
         ((and transient--editp
               (transient-suffix-object)
               (not (or (%transient-command-named? (*this-command*)
                                                   'transient-help)
                        (let loop ((cmds transient--quit-commands))
                          (and (pair? cmds)
                               (or (%transient-command-named?
                                    (*this-command*) (car cmds))
                                   (loop (cdr cmds))))))))
          (*this-command* 'transient-set-level)
          (transient--wrap-command))
         (else
          (set! transient--exitp #f)
          (let ((exitp (eq? (transient--call-pre-command) transient--exit)))
            (transient--wrap-command)
            (when exitp
              (transient--maybe-set-value 'exit)
              (transient--pre-exit)))))
        (when (and (eq? (selected-window) transient--window)
                   (not (eq? transient--selected-pre-command
                             'transient--do-mouse)))
          (select-window transient--original-window))))

    (define (transient--pre-exit)
      (transient--debug 'pre-exit)
      (transient--delete-window)
      (transient--timer-cancel)
      (transient--pop-keymap transient--transient-map)
      (transient--pop-keymap transient--redisplay-map)
      (unless transient--showp
        (parameterize ((*message-log-max* #f))
          (message "")))
      (set! transient--transient-map #f)
      (set! transient--predicate-map #f)
      (set! transient--redisplay-map #f)
      (set! transient--redisplay-key #f)
      (set! transient--helpp #f)
      (unless (eq? transient--docsp 'permanent)
        (set! transient--docsp #f))
      (set! transient--editp #f)
      (set! transient--selected-pre-command #f)
      (*transient--prefix* #f)
      (set! transient--layout #f)
      (set! transient--suffixes #f)
      (set! transient--original-window #f)
      (set! transient--original-buffer #f)
      (set! transient--window #f))

    (define (transient--export)
      (set! transient-current-prefix (*transient--prefix*))
      (set! transient-current-command (oref (*transient--prefix*) command))
      (set! transient-current-suffixes transient--suffixes)
      (unless (transient--maybe-set-value 'export)
        (transient--history-push (*transient--prefix*))))

    (define (transient--suspend-override . nohide-arg)
      (let* ((nohide (if (pair? nohide-arg) (car nohide-arg) #f)))
        (transient--debug 'suspend-override)
        (transient--timer-cancel)
        (let ((show (transient--preserve-window-p nohide)))
          (cond ((not show)
                 (transient--delete-window))
                ((and (*transient--prefix*) transient--redisplay-key)
                 (set! transient--redisplay-key #f)
                 (when transient--showp
                   (let ((win (minibuffer-selected-window)))
                     (if win
                         (with-selected-window win (transient--show))
                         (transient--show))))))
          (when (and (window-live-p transient--window)
                     (and show
                          (or (not (eq? show 'fixed))
                              (window-full-height-p transient--window))))
            (set-window-parameter transient--window 'window-preserved-size
                                  (list (window-buffer transient--window)
                                        #f #f))))
        (transient--pop-keymap transient--transient-map)
        (transient--pop-keymap transient--redisplay-map)
        (remove-hook *pre-command-hook* transient--pre-command)
        (remove-hook *post-command-hook* transient--post-command)))

    (define (transient--resume-override . ignore)
      (transient--debug 'resume-override)
      (when (window-live-p transient--window)
        (transient--fit-window-to-buffer transient--window))
      (transient--push-keymap transient--transient-map)
      (transient--push-keymap transient--redisplay-map)
      (add-hook *pre-command-hook* transient--pre-command)
      (add-hook *post-command-hook* transient--post-command))

    (define (transient--recursive-edit fn)
      (transient--debug 'recursive-edit)
      (if (not (*transient--prefix*))
          (fn)
          (begin
            ;; `(bound-and-true-p edebug-active)`: Edebug is not ported,
            ;; so the test is false - the branch Emacs takes without it.
            (transient--suspend-override #f)
            (guard (err ((quit-condition? err) (raise err))
                        (else
                         (if (and (error-object? err)
                                  (string-prefix-p "Abort"
                                                   (error-object-message err)))
                             (message "%s" (error-object-message err))
                             ;; Emacs's `%S` prints the error data;
                             ;; `error-message-string` renders this
                             ;; tree's condition the same way the
                             ;; command loop's reporter does.
                             (message "transient--recursive-edit: %s"
                                      (error-message-string err)))))
              (dynamic-wind
               (lambda () #f)
               (lambda () (fn))
               (lambda ()
                 (cond
                  ((or (%transient-command-named? (*this-command*) 'top-level)
                       (%transient-command-named? (*this-command*)
                                                  'abort-recursive-edit))
                   (set! transient--exitp #t)
                   (transient--post-exit (*this-command*))
                   (transient--delete-window)
                   (transient--debug "     abort recursive-edit and menu "))
                  ((*transient--prefix*)
                   (transient--resume-override)
                   (transient--debug
                    "     exit recursive-edit and resumed menu")))))))))

    (define-syntax transient--with-suspended-override
      ;; GNU Emacs's `transient--with-suspended-override'
      ;; (`transient.el:2951'): run BODY, suspending the transient's
      ;; overriding keymap around a minibuffer read.
      ;;
      ;; **The two gensym'd identifiers are converted with
      ;; `datum->syntax`**: a raw symbol in macro output is refused by
      ;; psyntax ("encountered raw symbol in macro output"), and this
      ;; macro was not expanded anywhere until the Value section used
      ;; it. **And the `if` needs its ELSE branch** - BODY runs
      ;; unwrapped when no transient map is active, as the C has it.
      (lambda (stx)
        (syntax-case stx ()
          ((_ body ...)
           (let* ((depth (datum->syntax stx (gensym "depth")))
                  (setup (datum->syntax stx (gensym "setup")))
                  (exit (datum->syntax stx (gensym "exit"))))
             #`(if (and transient--transient-map
                        (memq transient--transient-map
                              *overriding-terminal-local-map*))
                   (let ((#,depth (+ 1 (minibuffer-depth))))
                     (letrec
                         ((#,setup
                           (lambda ()
                             (transient--debug 'minibuffer-setup)
                             (remove-hook *minibuffer-setup-hook* #,setup)
                             (transient--suspend-override)))
                          (#,exit
                           (lambda ()
                             (transient--debug 'minibuffer-exit)
                             (when (= (minibuffer-depth) #,depth)
                               (transient--resume-override)))))
                       (dynamic-wind
                        (lambda ()
                          (add-hook *minibuffer-setup-hook* #,setup)
                          (add-hook *minibuffer-exit-hook* #,exit))
                        (lambda () body ...)
                        (lambda ()
                          (remove-hook *minibuffer-setup-hook* #,setup)
                          (remove-hook *minibuffer-exit-hook* #,exit)))))
                   body ...))))))

    (define (transient--wrap-command)
      (transient--load-command-if-autoload (*this-command*))
      (letrec
          ((command (*this-command*))
           (suffix (transient-suffix-object (*this-command*)))
           (prefix (*transient--prefix*))
           (advice
            (lambda (fn . args)
              (dynamic-wind
               (lambda () #f)
               (lambda ()
                 (parameterize ((*debugger* transient--exit-and-debug))
                   (let* ((obj suffix)
                          (grp (and obj (oref obj parent)))
                          (adv (and obj
                                    (or (oref obj advice)
                                        (oref obj advice*)
                                        (and grp (oref grp advice))
                                        (and grp (oref grp advice*))))))
                     (if adv
                         (apply adv fn args)
                         (apply fn args)))))
               (lambda ()
                 (let ((unwind (and prefix (oref prefix unwind-suffix))))
                   (when (%non-nil? unwind)
                     (transient--debug 'unwind-command)
                     ((transient--function-value unwind) command)))
                 (when (symbol? command)
                   (command-advice-remove! command advice))
                 (when prefix
                   (oset prefix unwind-suffix #f)))))))
        ;; The interactive half: Emacs's `(interactive (lambda (spec)
        ;; ...))', carried as the advice's `interactive` property (see
        ;; DEPARTURES.md).
        (set-procedure-property!
         advice 'interactive
         (lambda (spec)
           (let ((abort #t))
             (dynamic-wind
              (lambda () #f)
              (lambda ()
                (let ((value
                       (parameterize ((*debugger* transient--exit-and-debug))
                         (let* ((obj suffix)
                                (grp (and obj (oref obj parent)))
                                (adv (and obj
                                          (or (oref obj advice*)
                                              (and grp (oref grp advice*))))))
                           (if adv
                               (adv advice-eval-interactive-spec spec)
                               (advice-eval-interactive-spec spec))))))
                  (set! abort #f)
                  value))
              (lambda ()
                (when abort
                  (let ((unwind (and prefix (oref prefix unwind-suffix))))
                    (when (%non-nil? unwind)
                      (transient--debug 'unwind-interactive)
                      ((transient--function-value unwind) command)))
                  (when (symbol? command)
                    (command-advice-remove! command advice))
                  (when prefix
                    (oset prefix unwind-suffix #f))))))))
        (transient--advise-this-command advice)))

    (define (transient--advise-this-command advice)
      "Add ADVICE around `this-command'.
If possible add the advice to the value of `this-command' instead of
the symbol directly, so the command's identity does not get obfuscated.
For primitive and anonymous functions that isn't possible, so fall back
to advising via the symbol in those cases."
      ;; Emacs advises the function cell (or the function object); this
      ;; tree's function cell for a command is its record, which
      ;; `command-advice-add!` reaches from the symbol or the procedure.
      (command-advice-add! (*this-command*) ':around advice
                           '((depth . -99))))

    (define (transient--premature-post-command)
      (and (equal? (this-command-keys-vector) (vector))
           (= (minibuffer-depth)
              (+ 1 transient--minibuffer-depth))
           (begin
             (transient--debug 'premature-post-command)
             (transient--suspend-override)
             (oset (or (*transient--prefix*)
                       transient-current-prefix)
                   unwind-suffix
                   (if transient--exitp
                       transient--post-exit
                       transient--resume-override))
             #t)))

    (define (transient--post-command)
      (unless (transient--premature-post-command)
        (transient--debug 'post-command)
        (transient--with-emergency-exit :post-command
          (cond (transient--exitp (transient--post-exit))
                ;; If `this-command' is the current transient prefix, then we
                ;; have already taken care of updating the transient buffer...
                ((and (%transient-command-named?
                       (*this-command*)
                       (oref (*transient--prefix*) command))
                      ;; ... but if `prefix-arg' is non-nil, then the values
                      ;; of `this-command' and `real-this-command' are untrue
                      ;; because `prefix-command-preserve-state' changes them.
                      ;; We cannot use `current-prefix-arg' because it is set
                      ;; too late (in `command-execute'), and if it were set
                      ;; earlier, then we likely still would not be able to
                      ;; rely on it, and `prefix-command-preserve-state-hook'
                      ;; would have to be used to record that a universal
                      ;; argument is in effect.
                      (not (pending-uarg)))
                 #f)
                (transient--refreshp
                 (transient--env-apply transient--refresh-transient))
                (else
                 (let ((old transient--redisplay-map)
                       (new (transient--make-redisplay-map)))
                   (unless (equal? old new)
                     (transient--pop-keymap transient--redisplay-map)
                     (set! transient--redisplay-map new)
                     (transient--push-keymap transient--redisplay-map))
                   (transient--env-apply transient--redisplay)))))
        (set! transient-current-prefix #f)
        (set! transient-current-command #f)
        (set! transient-current-suffixes #f)
        (set! transient--current-suffix #f)))

    (define (transient--post-exit . args)
      (let ((command (list-ref-safe args 0)))
        (transient--debug 'post-exit)
        (unless (and (eq? transient--exitp 'replace)
                     (or (*transient--prefix*)
                         ;; The current command could act as a prefix,
                         ;; but decided not to call `transient-setup',
                         ;; or it is prevented from doing so because it
                         ;; uses the minibuffer and the user aborted
                         ;; that.
                         (begin
                           (let ((obj (transient-suffix-object command)))
                             (if (and obj
                                      (slot-boundp obj 'transient)
                                      (oref obj transient))
                                 ;; This sub-prefix is a transient suffix;
                                 ;; go back to outer prefix, by calling
                                 ;; `transient--stack-pop' further down.
                                 (set! transient--exitp #f)
                                 (transient--stack-zap)))
                           #f)))
          (remove-hook *pre-command-hook* transient--pre-command)
          (remove-hook *post-command-hook* transient--post-command)
          (advice-remove 'recursive-edit transient--recursive-edit))
        (let ((replace (eq? transient--exitp 'replace))
              (resume (and transient--stack
                           (not (memq transient--exitp '(replace suspend))))))
          (unless (or resume replace)
            (set! transient--showp #f))
          (set! transient--exitp #f)
          (set! transient--helpp #f)
          (set! transient--editp #f)
          (set! transient--all-levels-p #f)
          (set! transient--minibuffer-depth 0)
          (run-hooks *transient-exit-hook*)
          (when command
            (set! transient-current-prefix #f)
            (set! transient-current-command #f)
            (set! transient-current-suffixes #f)
            (set! transient--current-suffix #f))
          (cond (resume (transient--stack-pop))
                ((not replace)
                 (transient--quit-kludge 'disable)
                 (run-hooks *transient-post-exit-hook*))))))

    (define (transient--stack-push)
      (transient--debug 'stack-push)
      (set! transient--stack
            (cons (list (oref (*transient--prefix*) command)
                        transient--layout
                        transient--editp
                        ':value (transient--get-extended-value)
                        ':return (oref (*transient--prefix*) return)
                        ':scope (oref (*transient--prefix*) scope))
                  transient--stack)))

    (define (transient--stack-pop)
      (transient--debug 'stack-pop)
      (and transient--stack
           (begin
             (let ((item (car transient--stack)))
               (set! transient--stack (cdr transient--stack))
               (apply transient-setup item))
             #t)))

    (define (transient--stack-zap)
      (transient--debug 'stack-zap)
      (set! transient--stack #f))

    (define (transient--redisplay)
      (cond
       ((or (eq? (transient-show-menu) #t)
            transient--showp)
        (unless (or (eq? transient--selected-pre-command 'transient--do-move)
                    (eq? transient--selected-pre-command 'transient--do-scroll)
                    (and (or (eq? transient--selected-pre-command
                                  'transient--do-mouse)
                             (eq? (event-basic-type (*last-command-event*))
                                  'mouse-movement))
                         (eq? (current-buffer) transient--buffer)))
          (transient--show))
        (when (and (transient-select-menu-window)
                   (not (eq? (selected-window) transient--window))
                   (not (eq? transient--selected-pre-command
                             'transient--do-mouse)))
          (select-window transient--window)))
       (else
        (when (and (number? (transient-show-menu))
                   (not (zero? (transient-show-menu)))
                   (not transient--timer))
          (transient--timer-start))
        (transient--show-hint))))

    (define (transient--timer-start)
      (set! transient--timer
            (run-at-time (abs (transient-show-menu)) #f
                         (lambda ()
                           (transient--timer-cancel)
                           (transient--show)
                           (parameterize ((*message-log-max* #f))
                             (message ""))))))

    (define (transient--timer-cancel)
      (when transient--timer
        (cancel-timer transient--timer)
        (set! transient--timer #f)))

    (define (transient--debug arg . args)
      (when transient--debug-enabled
        (parameterize ((*inhibit-message*
                        (not (eq? transient--debug-enabled 'message))))
          (if (symbol? arg)
              (begin
                (message "-- %-22s (cmd: %s, event: %s, exit: %s%s)"
                         arg
                         (cond ((and (symbol? (*this-command*))
                                     (*this-command*)))
                               (else (*this-command*)))
                         (key-description (this-command-keys-vector))
                         transient--exitp
                         (cond ((and (pair? args) (keywordp (car args)))
                                (format ", from: %s"
                                        (substring (symbol-name (car args))
                                                   1)))
                               ((and (pair? args) (string? (car args)))
                                (concat ", " (apply format (car args)
                                                    (cdr args))))
                               ((and (pair? args) (procedure? (car args)))
                                (concat ", " (apply (car args) (cdr args))))
                               (else ""))))
              (apply message arg args))))
      #f)

    (define (transient--emergency-exit . args)
      "Exit the current transient command after an error occurred.
When no transient is active (i.e., when `transient--prefix' is
nil) then only reset `inhibit-quit'.  Optional ID is a keyword
identifying the exit."
      (let ((id (list-ref-safe args 0)))
        (transient--debug 'emergency-exit id)
        (transient--quit-kludge 'disable)
        (when (*transient--prefix*)
          (set! transient--stack #f)
          (set! transient--exitp #t)
          (transient--pre-exit)
          (transient--post-exit (*this-command*)))))

    (define (transient--quit-kludge action)
      ;; Fixing the bug that makes this kludge necessary was proposed in
      ;; https://yhetil.org/emacs-bugs/m1ikl4iqtg.fsf@dancol.org/, but it
      ;; does not look like that's gonna get merged any time soon. See also
      ;; https://github.com/magit/transient/commit/45fbefdc5b112f0a15cd9365.
      ;;
      ;; Emacs 31.1 does not have `redisplay-can-quit`, so the advice arm
      ;; below is the one that runs there. The advice is added to the
      ;; *variable* `command-error-function` through `add-function`,
      ;; which is what transient does; DATA's car is `quit` for a quit
      ;; (see `command-error-default-function` in keyboard.scm).
      ;;--------------------------------------------------------------
      (cond
       ((eq? action 'enable)
        (let ((unreadp #f))
          (add-function :around command-error-function
                        (lambda (orig data context fn)
                          (cond ((not (and (pair? data) (eq? (car data) 'quit)))
                                 (orig data context fn)
                                 (set! unreadp #f))
                                (unreadp
                                 (remove-function command-error-function
                                                  "inhibit-quit")
                                 (orig data context fn))
                                (else
                                 (*unread-command-events*
                                  (cons 7 (*unread-command-events*)))
                                 (set! unreadp #t))))
                        '((name . "inhibit-quit")))))
       ((eq? action 'disable)
        (remove-function command-error-function "inhibit-quit"))
       (else
        (error "Unmatched action: ~s" action))))

    ;; ---------------------------------------------------------------
    ;;;; Pre-Commands - `transient.el:3242'-`:3441'
    ;; ---------------------------------------------------------------

    (define (transient--call-pre-command)
      (let ((fn (transient--get-pre-command (*this-command*)
                                            (this-command-keys-vector))))
        (cond
         (fn
          (set! transient--selected-pre-command fn)
          (let ((action ((transient--function-value fn))))
            (when (eq? action transient--exit)
              (set! transient--exitp (or transient--exitp #t)))
            action))
         ((let ((keys (this-command-keys-vector)))
            (= (vector-ref keys (- (length keys) 1)) 7))  ; ?\C-g
          (transient--do-noop))
         ((transient--edebug-command-p)
          (transient--do-stay))
         (else (transient--do-warn)))))

    (define (transient--get-pre-command . args)
      (let* ((cmd (list-ref-safe args 0))
             (key (list-ref-safe args 1))
             (enforce (list-ref-safe args 2))
             (cmd (and (not (eq? enforce 'non-suffix))
                       (%transient-command-symbol cmd))))
        (or (and cmd
                 (or (and key
                          (let ((def (lookup-key
                                      transient--predicate-map
                                      (vconcat key (vector cmd)))))
                            (and (symbol? def) def)))
                     (let ((def (lookup-key transient--predicate-map
                                            (vector cmd))))
                       (and (symbol? def) def))))
            (and (not (eq? enforce 'suffix))
                 (if (eq? (event-basic-type (*last-command-event*))
                          'mouse-movement)
                     ;; `this-command' is most likely the anonymous
                     ;; drag command defined inside `mouse-drag-track'.
                     'transient--do-mouse
                     (transient--resolve-pre-command
                      (oref (*transient--prefix*) transient-non-suffix)
                      #t))))))

    (define (transient--resolve-pre-command pre . args)
      (let ((resolve-boolean (list-ref-safe args 0))
            (correct (list-ref-safe args 1)))
        (set! pre
              (cond ((boolean? pre)
                     (if resolve-boolean
                         (if pre 'transient--do-stay 'transient--do-warn)
                         pre))
                    ((%non-nil? (and (string? pre)
                                     (string-match "--do-" pre)))
                     pre)
                    (else
                     (let ((sym (string->symbol
                                 (format "transient--do-%s" pre))))
                       (if (transient--function-value sym) sym pre)))))
        (cond ((not correct) pre)
              ((and (eq? pre 'transient--do-return)
                    (not transient--stack))
               'transient--do-exit)
              (else pre))))

    (define (transient--do-stay)
      "Call the command without exporting variables and stay transient."
      (set! transient--selected-pre-command 'transient--do-stay)
      transient--stay)

    (define (transient--do-noop)
      "Call `transient-noop' and stay transient."
      (set! transient--selected-pre-command 'transient--do-noop)
      (*this-command* 'transient-noop)
      transient--stay)

    (define (transient--do-warn)
      "Call `transient-undefined' and stay transient."
      (set! transient--selected-pre-command 'transient--do-warn)
      (*this-command* 'transient-undefined)
      transient--stay)

    (define (transient--do-warn-inapt)
      "Call `transient-inapt' and stay transient."
      (*this-command* 'transient-inapt)
      transient--stay)

    (define (transient--do-call)
      "Call the command after exporting variables and stay transient."
      (transient--export)
      transient--stay)

    (define (transient--do-return)
      "Call the command after exporting variables and return to parent prefix.
If there is no parent prefix, then behave like `transient--do-exit'."
      (if (not transient--stack)
          (transient--do-exit)
          (begin
            (transient--export)
            transient--exit)))

    (define (transient--do-exit)
      "Call the command after exporting variables and exit the transient."
      (transient--export)
      (transient--stack-zap)
      transient--exit)

    (define (transient--do-leave)
      "Call the command without exporting variables and exit the transient."
      (transient--stack-zap)
      transient--exit)

    (define (transient--do-push-button)
      "Call the command represented by the activated button.
Use that command's pre-command to determine transient behavior."
      (with-selected-window transient--window
        (let* ((event (*last-command-event*))
               (pos (if (mouse-event-p event)
                        (posn-point (event-start event))
                        (point)))
               (obj (and pos (get-text-property pos 'button-data))))
          (if (and obj
                   (cl-typep obj
                             '(and transient-suffix
                                   (not transient-information))))
              (begin
                (*this-command* (oref obj command))
                (set! transient--current-suffix obj)
                (transient--call-pre-command))
              transient--stay))))

    (define (transient--do-recurse)
      "Call the transient prefix command, preparing for return to outer transient.
If there is no parent prefix, then just call the command."
      (transient--do-stack))

    (define (transient--do-stack)
      "Call the transient prefix command, stacking the active transient.
Push the active transient to the transient stack."
      (transient--export)
      (transient--stack-push)
      (set! transient--exitp 'replace)
      transient--exit)

    (define (transient--do-replace)
      "Call the transient prefix command, replacing the active transient.
Do not push the active transient to the transient stack."
      (transient--export)
      (set! transient--exitp 'replace)
      transient--exit)

    (define (transient--do-suspend)
      "Suspend the active transient, saving the transient stack."
      ;; Export so that `transient-describe' instances can use
      ;; `transient-suffix-object' to get their respective object.
      (transient--export)
      (transient--stack-push)
      (set! transient--exitp 'suspend)
      transient--exit)

    (define (transient--do-quit-one)
      "If active, quit help or edit mode, else exit the active transient."
      (cond (transient--helpp
             (set! transient--helpp #f)
             transient--stay)
            (transient--editp
             (set! transient--editp #f)
             (transient-setup)
             transient--stay)
            ((pending-uarg)
             transient--stay)
            (else (transient--do-exit))))

    (define (transient--do-quit-all)
      "Exit all transients without saving the transient stack."
      (transient--stack-zap)
      transient--exit)

    (define (transient--do-move)
      "Call the command if `transient-enable-menu-navigation' is non-nil.
In that case behave like `transient--do-stay', otherwise similar
to `transient--do-warn'."
      (unless (transient-enable-menu-navigation)
        (*this-command* 'transient-inhibit-move))
      transient--stay)

    (define (transient--do-scroll)
      "Call the scroll command without exporting variables and stay transient."
      transient--stay)

    (define (transient--do-mouse)
      "Call the mouse command without exporting variables and stay transient."
      transient--stay)

    (define (transient--do-minus)
      "Call `negative-argument' or pivot to `transient-update'.
If `negative-argument' is invoked using \"-\" then preserve the
prefix argument and pivot to `transient-update'."
      (when (equal? (this-command-keys) "-")
        (*this-command* 'transient-update))
      transient--stay)

    ;; The predicate map holds these as *symbols*; `transient--function-value`
    ;; is how a symbol becomes the procedure to call (Emacs's `funcall`).
    (transient--register-function! 'transient--do-stay transient--do-stay)
    (transient--register-function! 'transient--do-noop transient--do-noop)
    (transient--register-function! 'transient--do-warn transient--do-warn)
    (transient--register-function! 'transient--do-warn-inapt
                                   transient--do-warn-inapt)
    (transient--register-function! 'transient--do-call transient--do-call)
    (transient--register-function! 'transient--do-return transient--do-return)
    (transient--register-function! 'transient--do-exit transient--do-exit)
    (transient--register-function! 'transient--do-leave transient--do-leave)
    (transient--register-function! 'transient--do-push-button
                                   transient--do-push-button)
    (transient--register-function! 'transient--do-recurse transient--do-recurse)
    (transient--register-function! 'transient--do-stack transient--do-stack)
    (transient--register-function! 'transient--do-replace transient--do-replace)
    (transient--register-function! 'transient--do-suspend transient--do-suspend)
    (transient--register-function! 'transient--do-quit-one
                                   transient--do-quit-one)
    (transient--register-function! 'transient--do-quit-all
                                   transient--do-quit-all)
    (transient--register-function! 'transient--do-move transient--do-move)
    (transient--register-function! 'transient--do-scroll transient--do-scroll)
    (transient--register-function! 'transient--do-mouse transient--do-mouse)
    (transient--register-function! 'transient--do-minus transient--do-minus)

    (put 'transient--do-stay       'transient-face 'transient-key-stay)
    (put 'transient--do-noop       'transient-face 'transient-key-noop)
    (put 'transient--do-warn       'transient-face 'transient-key-noop)
    (put 'transient--do-warn-inapt 'transient-face 'transient-key-noop)
    (put 'transient--do-call       'transient-face 'transient-key-stay)
    (put 'transient--do-return     'transient-face 'transient-key-return)
    (put 'transient--do-exit       'transient-face 'transient-key-exit)
    (put 'transient--do-leave      'transient-face 'transient-key-exit)

    (put 'transient--do-recurse    'transient-face 'transient-key-recurse)
    (put 'transient--do-stack      'transient-face 'transient-key-stack)
    (put 'transient--do-replace    'transient-face 'transient-key-exit)
    (put 'transient--do-suspend    'transient-face 'transient-key-exit)

    (put 'transient--do-quit-one   'transient-face 'transient-key-return)
    (put 'transient--do-quit-all   'transient-face 'transient-key-exit)
    (put 'transient--do-move       'transient-face 'transient-key-stay)
    (put 'transient--do-minus      'transient-face 'transient-key-stay)

    ;; ---------------------------------------------------------------
    ;;;; Commands - `transient.el:3443'-`:3762'
    ;; ---------------------------------------------------------------

    ;; ---------------------------------------------------------------
    ;;;;; Noop

    (define-command (transient-noop)
      "Do nothing at all."
      (interactive '())
      #f)

    (define-command (transient-undefined)
      "Warn the user that the pressed key is not bound to any suffix."
      (interactive '())
      (transient--invalid "Unbound suffix"))

    (define-command (transient-inapt)
      "Warn the user that the invoked command is inapt."
      (interactive '())
      (transient--invalid "Inapt command"))

    (define (transient--invalid msg)
      ;; `(ding)` first, then the message - `transient.el:3460`'s body.
      ;; `view-lossage` and `display-warning`'s inconsistent-state arm are
      ;; carried below only where their primitives exist -
      ;; `display-warning` is `(schemacs core warnings)`'s,
      ;; `other-window` is window.scm's.
      (ding)
      (message "%s: `%s' (Use `%s' to abort, `%s' for help)%s"
               msg
               (propertize (key-description (this-single-command-keys))
                           'face 'font-lock-warning-face)
               (propertize "C-g" 'face 'transient-key)
               (propertize "?"   'face 'transient-key)
               ;; `this-command' is `transient-undefined' or
               ;; `transient-inapt`. Show the command
               ;; (`this-original-command') the user actually tried to
               ;; invoke.
               (let ((cmd (or (%transient-command-symbol
                               (*this-original-command*))
                              (%transient-command-symbol (*this-command*)))))
                 (if cmd
                     (format " [%s]"
                             (propertize (symbol->string cmd)
                                         'face 'font-lock-warning-face))
                     "")))
      (unless (and transient--transient-map
                   (memq transient--transient-map
                         (or *overriding-terminal-local-map* '())))
        (let ((saved (*transient--prefix*)))
          (*transient--prefix* (or saved 'sic))
          (transient--emergency-exit)
          (*transient--prefix* saved))
        ;; `(view-lossage)` has no counterpart here (no keystroke log);
        ;; the window motion and the warning are carried.
        (other-window 1)
        (display-warning 'transient
                         (string-append
                          "Inconsistent transient state detected.\n"
                          "This should never happen.\n"
                          "Please open an issue and post the shown command log.")
                         ':error)))

    (define-command (transient-inhibit-move)
      "Warn the user that menu navigation is disabled."
      (interactive '())
      (message "To enable use of `%s', please customize `%s'"
               (or (%transient-command-symbol (*this-original-command*))
                   (*this-original-command*))
               'transient-enable-menu-navigation))

    ;; ---------------------------------------------------------------
    ;;;;; Core

    (define-command (transient-quit-all)
      "Exit all transients without saving the transient stack."
      (interactive '())
      #f)

    (define-command (transient-quit-one)
      "Exit the current transients, returning to outer transient, if any."
      (interactive '())
      #f)

    (define-command (transient-quit-seq)
      "Abort the current incomplete key sequence."
      (interactive '())
      #f)

    (define-command (transient-update)
      "Redraw the transient's state in the menu buffer."
      (interactive '())
      ;; `(setq prefix-arg current-prefix-arg)': the pending prefix is
      ;; the command loop's state here, and `current-prefix-arg' has
      ;; already been consumed by the time the command runs.
      #f)

    (define-command (transient-show)
      "Show the transient's state in the menu buffer."
      (interactive '())
      (set! transient--showp #t)
      #t)

    (define-command (transient-push-button)
      "Invoke the suffix command represented by this button."
      (interactive '())
      #f)

    ;; ---------------------------------------------------------------
    ;;;;; Suspend

    (define-command (transient-suspend)
      "Suspend the current transient.
It can later be resumed using `transient-resume', while no other
transient is active."
      (interactive '())
      #f)

    (define-minor-mode transient-resume-mode
      "Auxiliary minor-mode used to resume a transient after viewing help."
      #f)

    (define-command (transient-resume)
      "Resume a previously suspended stack of transients."
      (interactive '())
      (cond (transient--stack
             (let ((winconf (if (current-buffer)
                                (buffer-local-value
                                 (current-buffer)
                                 'transient--restore-winconf #f)
                                #f)))
               (kill-local-variable 'transient--restore-winconf)
               (when (transient-resume-mode-variable)
                 (transient-resume-mode -1)
                 (quit-window))
               (when winconf
                 (set-window-configuration winconf)))
             (transient--stack-pop))
            ((transient-resume-mode-variable)
             (kill-local-variable 'transient--restore-winconf)
             (transient-resume-mode -1)
             (quit-window))
            (else
             (message "No suspended transient command"))))

    ;; ---------------------------------------------------------------
    ;;;;; Help

    (define-command (transient-help . rest)
      ;; Emacs `(defun transient-help (&optional interactivep) ...)'; a
      ;; plain `define-command' takes Scheme parameters, so the optional
      ;; argument is the rest list's first element.
      "Show help for the active transient or one of its suffixes.

(fn)"
      (interactive (list #t))
      (let ((interactivep (list-ref-safe rest 0)))
        (cond
         (interactivep
          (set! transient--helpp #t)
          #t)
         ((lookup-key transient--transient-map (this-single-command-keys))
          (set! transient--helpp #f)
          (with-demoted-errors "transient-help: %S"
            (transient--display-help
             transient-show-help
             (if (%transient-command-named? (*this-original-command*)
                                            'transient-help)
                 (*transient--prefix*)
                 (or (transient-suffix-object)
                     (*this-original-command*)))))))))

    (define (transient--register-suffix! command class slots)
      ;; The runtime half of the `transient-define-suffix' expansion
      ;; (`%object-code' and the two `%put-code's), for the suffix
      ;; commands defined in this file itself. **A macro cannot be used
      ;; in the library that defines it**: `compile-file' expands a
      ;; library's forms without evaluating its `define's, so
      ;; `transient--expand-define-args' and the other transformer
      ;; helpers are unbound while such a form is expanded here. Emacs
      ;; has no such limitation, so its six suffix commands are
      ;; `transient-define-suffix' forms; ours are `define-command' plus
      ;; this call - a named departure in DEPARTURES.md.
      (let* ((record (command-record-of command))
             (name (string->symbol (command-name record))))
        (put name 'transient--suffix
             (apply (or class transient-suffix)
                    ':command name slots))
        (put name 'interactive-only #t)
        (put name 'function-documentation (command-doc-string record))
        name))
    (define-command (transient-describe)
      "From a transient menu, describe something in another buffer.

This command can be bound multiple times to describe different targets.
Each binding must specify the thing it describes, by setting the value
of its `target' slot, using the keyword argument `:='.

The `helper' slot specifies the low-level function used to describe the
target, and can be omitted, in which case `transient--describe-function'
is used for a symbol, `transient--show-manual' is used for a string
beginning with a parenthesis, and `transient--show-manpage' is used for
any other string.

For example:
  ([\"e\" \"about emacs\" transient-describe := \"(emacs)\")
   (\"g\" \"about git\"   transient-describe := \"git\")]"
      (interactive '())
      (with-slots (helper target) (transient-suffix-object)
        (transient--display-help helper target)))

    (transient--register-suffix! transient-describe
                                 transient-describe-target '())

    ;; ---------------------------------------------------------------
    ;;;;; Level

    (define-command (transient-set-level . rest)
      ;; Emacs `(&optional command level)'; a plain `define-command'
      ;; takes Scheme parameters, so the two are the rest list's first
      ;; two elements.
      "Set the level of the transient or one of its suffix commands."
      (interactive
       (let ((command (%transient-command-symbol (*this-original-command*)))
             (prefix (oref (*transient--prefix*) command)))
         (if (or (not (eq? command 'transient-set-level))
                 (and transient--editp
                      (begin (set! command prefix) #t)))
             (list command
                   (let ((keys (this-single-command-keys)))
                     (and (lookup-key transient--transient-map keys)
                          (begin
                            (transient--show)
                            (string-to-number
                             (transient--read-number-N
                              (format "Set level for `%s': " command)
                              #f #f
                              (not (eq? command prefix))))))))
             #f)))
      (let ((command (list-ref-safe rest 0))
            (level (list-ref-safe rest 1)))
        (cond
         ((not command)
          (set! transient--editp #t)
          (transient-setup))
       (level
        (let* ((prefix (oref (*transient--prefix*) command))
               (alist (or (alist-get prefix transient-levels) '()))
               (akey command))
          (cond ((eq? command prefix)
                 (oset (*transient--prefix*) level level)
                 (set! akey #t))
                (else
                 (oset (transient-suffix-object command) level level)
                 (when (pair? (cdr (cl-remove-if-not
                                    (lambda (obj)
                                      (eq? (oref obj command) command))
                                    transient--suffixes)))
                   (set! akey (cons command (this-command-keys))))))
          ;; `(setf (alist-get akey alist) level)', then the same on the
          ;; prefix's own entry: an existing pair is updated, a missing
          ;; one consed on the front - Emacs's `alist-get' place form.
          (let ((entry (assq akey alist)))
            (if entry
                (set-cdr! entry level)
                (set! alist (cons (cons akey level) alist))))
          ;; `transient-levels` is #f until a levels file exists
          ;; (`transient--read-file-contents' answers #f for a missing
          ;; file); Emacs's `assq' takes nil, Scheme's does not.
          (let ((pentry (assq prefix (or transient-levels '()))))
            (if pentry
                (set-cdr! pentry alist)
                (set! transient-levels
                      (cons (cons prefix alist) transient-levels))))
          (transient-save-levels)
          (transient--show)))
         (else
          (transient-undefined)))))

    (define-command (transient-toggle-level-limit)
      "Toggle whether to temporarily display suffixes on all levels."
      (interactive '())
      (set! transient--all-levels-p (not transient--all-levels-p))
      (set! transient--refreshp #t)
      #t)

    (transient--register-suffix!
     transient-toggle-level-limit #f
     (list ':description
           (lambda ()
             (cond
              (transient--all-levels-p
               (format "Hide suffix %s"
                       (propertize
                        (format "levels > %s"
                                (oref (transient-prefix-object) level))
                        'face 'transient-higher-level)))
              (else "Show all suffix levels")))
           ':transient #t))

    ;; ---------------------------------------------------------------
    ;;;;; Value

    (define-command (transient-set)
      "Set active transient's value for this Emacs session."
      (interactive '())
      (transient-set-value (transient-prefix-object)))

    (define-alias transient-set-and-exit transient-set)

    (define-command (transient-save)
      "Save active transient's value for this and future Emacs sessions."
      (interactive '())
      (transient-save-value (transient-prefix-object)))

    (define-alias transient-save-and-exit transient-save)

    (define-command (transient-reset)
      "Clear the set and saved values of the active transient."
      (interactive '())
      (transient-reset-value (transient-prefix-object)))

    (define-command (transient-history-next)
      "Switch to the next value used for the active transient."
      (interactive '())
      (let* ((obj (*transient--prefix*))
             (pos (- (oref obj history-pos) 1))
             (hst (oref obj history)))
        (if (< pos 0)
            (user-error "End of history")
            (begin
              (oset obj history-pos pos)
              (oset obj value (nth pos hst))
              (mapc transient-init-value transient--suffixes)))))

    (define-command (transient-history-prev)
      "Switch to the previous value used for the active transient."
      (interactive '())
      (let* ((obj (*transient--prefix*))
             (pos (+ (oref obj history-pos) 1))
             (hst (oref obj history))
             (len (length hst)))
        (if (> pos (- len 1))
            (user-error "End of history")
            (begin
              (oset obj history-pos pos)
              (oset obj value (nth pos hst))
              (mapc transient-init-value transient--suffixes)))))

    (define-command (transient-preset)
      "Put this preset into action."
      (interactive '())
      (transient-prefix-set (oref (transient-suffix-object) set)))

    (transient--register-suffix! transient-preset transient-value-preset '())

    ;; ---------------------------------------------------------------
    ;;;;; Auxiliary

    (define-command (transient-toggle-common)
      "Toggle whether common commands are permanently shown."
      (interactive '())
      (let ((value (not (transient-show-common-commands))))
        (transient-show-common-commands value)
        value))

    (transient--register-suffix!
     transient-toggle-common #f
     (list ':transient #t
           ':description (lambda ()
                           (if (transient-show-common-commands)
                               "Hide common commands"
                               "Show common permanently"))))

    (define-command (transient-toggle-docstrings . rest)
      ;; Emacs `(&optional permanent)'; the rest list's first element.
      "Toggle whether to show docstrings instead of suffix descriptions.

By default this is only enabled temporarily for the current transient
menu invocation.  With a prefix argument, enable this until explicitly
disabled again.

Infix arguments are not affected by this, because otherwise many menus
would likely become unreadable.  To make this command available in all
menus, bind it in `transient-map'.  `transient-show-docstring-format'
controls how the docstrings are displayed and whether descriptions are
also displayed."
      (interactive (list (current-prefix-arg)))
      (let* ((permanent (list-ref-safe rest 0))
             (value (if permanent 'permanent (not transient--docsp))))
        (set! transient--docsp value)
        value))

    (transient--register-suffix! transient-toggle-docstrings #f
                                 (list ':transient #t))

    (define-command (transient-toggle-debug)
      "Toggle debugging statements for transient commands."
      (interactive '())
      ;; The variable is `transient--debug-enabled' here (the logging
      ;; function keeps Emacs's name); see the tranche-3 note.
      (set! transient--debug-enabled (not transient--debug-enabled))
      (message "Debugging transient %s"
               (if transient--debug-enabled "enabled" "disabled")))

    (define-command (transient-copy-menu-text)
      "Copy the contents of the menu buffer to the kill ring.
To make this available in all menus, bind it in `transient-map'"
      (interactive '())
      (transient--show)
      (with-current-buffer (get-buffer transient--buffer-name)
        (copy-region-as-kill (point-min) (point-max))))

    (define-command (transient-echo-arguments arguments)
      "Show the transient's active ARGUMENTS in the echo area.
Intended for use in prefixes used for demonstration purposes,
such as when suggesting a new feature or reporting an issue."
      (interactive (list (transient-args transient-current-command)))
      (if (all string? arguments)
          (message "%s: %s" (key-description (this-command-keys))
                   (mapconcat (lambda (arg)
                                (propertize (if (string-match-p " " arg)
                                                (format "%S" arg)
                                                arg)
                                            'face 'transient-argument))
                              arguments " "))
          (message "%s: %S" (key-description (this-command-keys))
                   arguments)))

    (transient--register-suffix!
     transient-echo-arguments #f
     (list ':transient #t ':description "Echo arguments" ':key "x"))
    ;; ---------------------------------------------------------------
    ;;;; Value - `transient.el:3763'-`:4381'
    ;; ---------------------------------------------------------------
    ;;
    ;; **Method qualifiers (`:around', `:after') are emulated, not
    ;; carried as qualifiers** (DEPARTURES.md). GOOPS's method
    ;; combination is `next-method', not CLOS's separate
    ;; around/before/after chains:
    ;;
    ;;  - The one `transient-infix-set :after' is a method on
    ;;    `transient-argument' - a subclass of the class holding the
    ;;    primary - so `(cl-call-next-method)' runs the primary `oset'
    ;;    first and the cleanup follows. That is `:after' in GOOPS's
    ;;    own spelling.
    ;;  - The `:around' methods cannot be recovered that way: GOOPS
    ;;    dispatches to the *most specific* method, and a superclass
    ;;    method runs only when the subclass method calls
    ;;    `next-method` itself - by then it cannot wrap it. Emacs's two
    ;;    `transient-init-value' arounds (on the same class as the
    ;;    method they wrap, which GOOPS would replace) and
    ;;    `transient-infix-read`'s around (wrapping subclass primaries)
    ;;    are therefore inlined at the top of the applicable methods.
    ;;
    ;; **Function-valued slots resolve through `%transient-functions'**:
    ;; there is no function obarray, so a slot holding
    ;; `transient-read-number-N0' (a symbol, as Emacs stores it) is
    ;; looked up in this library's registry, which the readers below
    ;; fill in as they are defined.

    ;; ---------------------------------------------------------------
    ;;;;; Init

    (cl-defgeneric transient-init-value (obj)
      "Set the initial value of the prefix or suffix object OBJ.

This function is called for all prefix and suffix commands.

Third-party subclasses of `transient-infix' must implement a primary
method.")

    (cl-defmethod transient-init-value ((obj transient-prefix))
      ;; Emacs's `transient-init-value :around' and primary method on
      ;; `transient-prefix' in one: "If bound, use OBJ's `init-value'
      ;; function to set the value Then set OBJ's initial value to the
      ;; set, saved or default value."
      (if (slot-boundp obj 'init-value)
          (funcall (transient--function-value (oref obj init-value)) obj)
          (if (slot-boundp obj 'value)
              ;; Already set because the live object is cloned from the
              ;; prototype, where the set (if any) value is stored.
              (oref obj value)
              (oset obj value
                    (let ((saved (assq (oref obj command)
                                       (or transient-values '()))))
                      (if saved
                          (cdr saved)
                          (transient-default-value obj)))))))

    (cl-defmethod transient-init-value ((obj transient-suffix))
      "Non-infix suffixes usually don't have a value.
Call `transient-default-value' but because that is a noop for
`transient-suffix', this function is effectively also a noop."
      (let ((value (transient-default-value obj)))
        (if (eq? value eieio--unbound)
            #f
            (oset obj value value))))

    (cl-defmethod transient-init-value ((obj transient-switch))
      ;; Emacs's `transient-init-value :around' on `transient-infix'
      ;; (the `init-value' slot) inlined, then the primary method.
      (if (slot-boundp obj 'init-value)
          (funcall (transient--function-value (oref obj init-value)) obj)
          (oset obj value
                ;; A prefix that has never been set up has no `value'
                ;; yet; Emacs's nil, `'()` here, and `member` needs a list.
                (let ((memberp (member (oref obj argument)
                                       (or (oref (*transient--prefix*) value)
                                           '()))))
                  (and memberp (car memberp))))))

    (cl-defmethod transient-init-value ((obj transient-argument))
      ;; The `transient-infix' around method inlined, then the primary.
      (if (slot-boundp obj 'init-value)
          (funcall (transient--function-value (oref obj init-value)) obj)
          (let* ((args (or (oref (*transient--prefix*) value) '()))
                 (value
                  (pcase-exhaustive (oref obj multi-value)
                    ((or #t 'rest)
                     (let ((pair (assoc (oref obj argument) args)))
                       (and pair (cdr pair))))
                    ('repeat (seq-keep (transient--extract-value obj) args))
                    (#f (seq-some (transient--extract-value obj) args)))))
            (oset obj value value)
            (when (and value (oref obj claim-argument))
              (oset (*transient--prefix*) value
                    (seq-difference args (transient--get-wrapped-value obj)))))))

    (define (transient--extract-value obj)
      ;; Emacs writes this with `cond*' and `bind-and*'; the slot tests
      ;; are spelled out because an unbound slot raises here and
      ;; `ignore-error (invalid-slot-name unbound-slot)' has no direct
      ;; counterpart in GOOPS.
      (cond
       ((and (slot-exists-p obj 'argument-regexp)
             (slot-boundp obj 'argument-regexp)
             (oref obj argument-regexp))
        (let ((regexp (oref obj argument-regexp)))
          (lambda (arg)
            (and (stringp arg)
                 (parameterize ((*case-fold-search* #f))
                   (string-match regexp arg))
                 (match-string 1 arg)))))
       ((and (slot-exists-p obj 'argument)
             (slot-boundp obj 'argument)
             (oref obj argument))
        (let ((argument (oref obj argument)))
          (lambda (arg)
            (and (stringp arg)
                 (string-prefix-p argument arg)
                 (substring arg (%length argument))))))))

    ;; ---------------------------------------------------------------
    ;;;;; Default

    (cl-defgeneric transient-default-value (obj) "Return the default value.")

    (cl-defmethod transient-default-value ((obj transient-prefix))
      "Return the default value as specified by the `default-value' slot.
If the value of the `default-value' slot is a function, call it to
determine the value.  If the slot's value isn't a function, return
that.  If the slot is unbound, return nil."
      (let ((default (and (slot-boundp obj 'default-value)
                          (oref obj default-value))))
        (if default
            (let ((fn (transient--function-value default)))
              (if fn (funcall fn) default))
            #f)))

    (cl-defmethod transient-default-value ((_obj transient-suffix))
      "Return `eieio--unbound' to indicate that there is no default value.
Doing so causes `transient-init-value' to skip setting the `value' slot."
      eieio--unbound)

    ;; ---------------------------------------------------------------
    ;;;;; Read

    (cl-defgeneric transient-infix-read (obj)
      "Determine the new value of the infix object OBJ.

This function merely determines the value; `transient-infix-set'
is used to actually store the new value in the object.

For most infix classes this is done by reading a value from the
user using the reader specified by the `reader' slot (using the
method for `transient-infix', described below).

For some infix classes the value is changed without reading
anything in the minibuffer, i.e., the mere act of invoking the
infix command determines what the new value should be, based
on the previous value.")

    (define (transient--infix-read-around thunk)
      ;; Emacs's `transient-infix-read :around' on `transient-infix',
      ;; applied by each method below that is specialized on an infix
      ;; class (the shim has no `:around'; see the section's header).
      (transient--show)
      (transient--with-emergency-exit ':infix-read
        (transient--with-suspended-override (thunk))))

    (cl-defmethod transient-infix-read ((obj transient-infix))
      "Read a value while taking care of history."
      (transient--infix-read-around
       (lambda ()
         (with-slots (value multi-value always-read allow-empty choices) obj
           (if (and value
                    (not multi-value)
                    (not (transient-prefer-reading-value))
                    (not always-read)
                    (*transient--prefix*))
               (oset obj value #f)
               (let* ((reader (transient--function-value (oref obj reader)))
                      (choices (let ((c (oref obj choices)))
                                 (if (transient--function-value c)
                                     (funcall (transient--function-value c))
                                     c)))
                      (prompt (transient-prompt obj))
                      (value (if (and multi-value value)
                                 (string-join value ",")
                                 value))
                      (history-key (or (oref obj history-key)
                                       (oref obj command)))
                      ;; Emacs binds `transient--history' to the list and
                      ;; hands the minibuffer a `(SYMBOL . POS)' history
                      ;; specification; this tree's readers take a
                      ;; `<history>' record, so the list is wrapped and
                      ;; read back below.
                      (thistory (or (alist-get history-key transient-history)
                                    '()))
                      (thistory (if (or (not value) (equal? value (car thistory)))
                                    thistory
                                    (cons value thistory)))
                      (initial-input (or value
                                         (and (transient-read-with-initial-input)
                                              (car thistory))))
                      (history-spec (if initial-input
                                        (cons 'transient--history 1)
                                        'transient--history)))
                 ;; Emacs `let'-binds `transient--history' and hands the
                 ;; minibuffer the symbol (or `(symbol . 1)'); the
                 ;; parameter is that binding here, and the minibuffer
                 ;; writes through it.
                 (parameterize ((*transient--history* thistory))
                   (let ((value
                          (cond
                           (reader (funcall reader prompt initial-input history-spec))
                           (multi-value
                            (completing-read-multiple
                             prompt choices #f #f initial-input history-spec))
                           (choices
                            (completing-read prompt choices #f #t initial-input history-spec))
                           (else (read-from-minibuffer prompt initial-input #f history-spec)))))
                     (cond ((and (equal? value "") (not allow-empty))
                            (set! value #f))
                           ((and (equal? value "\"\"") allow-empty)
                            (set! value "")))
                     (when value
                       ;; ivy's text-property cleanup and the
                       ;; `bound-and-true-p ivy-mode' branch are not carried
                       ;; (ivy is not ported).
                       (let* ((entries (delete-dups (*transient--history*)))
                              (cell (assq history-key
                                          (or transient-history '()))))
                         (if cell
                             (set-cdr! cell entries)
                             (set! transient-history
                                   (cons (cons history-key entries)
                                         transient-history)))))
                     value))))))))


    (cl-defmethod transient-infix-read ((obj transient-switch))
      "Toggle the switch on or off."
      (transient--infix-read-around
       (lambda ()
         (let ((result (if (oref obj value) #f (oref obj argument))))
           (when (transient-prefer-reading-value)
             (message "%s is now %s"
                      (oref obj argument)
                      (if (oref obj value) "enabled" "disabled")))
           result))))

    (cl-defmethod transient-infix-read ((obj transient-switches))
      "Cycle through the mutually exclusive switches.
The last value is \"don't use any of these switches\"."
      (transient--infix-read-around
       (lambda ()
         (let ((choices (map (lambda (c)
                               (format (oref obj argument-format) c))
                             (oref obj choices))))
           (cond
            ((transient-prefer-reading-value)
             (let ((choice (completing-read (transient-prompt obj)
                                            choices #f #t)))
               (if (equal? choice "") #f choice)))
            ((oref obj value)
             (list-ref-safe (member (oref obj value) choices) 1))
            (else (car choices)))))))

    (cl-defmethod transient-infix-read ((command symbol))
      "Elsewhere use the reader of the infix command COMMAND.
Use this if you want to share an infix's history with a regular
stand-alone command."
      (let ((obj (transient--suffix-prototype command)))
        (if obj
            ;; Emacs also `cl-letf's `transient--show' to `ignore' here;
            ;; the shim's `cl-letf' has no `symbol-function' place, so
            ;; the menu may be shown before the reader runs (named
            ;; departure).
            (transient-infix-read obj)
            (error "Not a suffix command: `%s'" command))))

    ;; ---------------------------------------------------------------
    ;;;;; Readers

    (define (transient-read-file prompt initial-input history)
      "Read a file."
      (file-local-name (expand-file-name (read-file-name prompt))))

    (define (transient-read-existing-file prompt initial-input history)
      "Read an existing file."
      (file-local-name (expand-file-name (read-file-name prompt #f #f #t))))

    (define (transient-read-directory prompt initial-input history)
      "Read a directory."
      (file-local-name (expand-file-name (read-directory-name prompt))))

    (define (transient-read-existing-directory prompt initial-input history)
      "Read an existing directory."
      (file-local-name (expand-file-name (read-directory-name prompt #f #f #t))))

    (define (transient-read-number-N0 prompt initial-input history)
      "Read a natural number (including zero) and return it as a string."
      (transient--read-number-N prompt initial-input history #t))

    (define (transient-read-number-N+ prompt initial-input history)
      "Read a natural number (excluding zero) and return it as a string."
      (transient--read-number-N prompt initial-input history #f))

    (define (transient--read-number-N prompt initial-input history include-zero)
      (save-match-data
        (call/cc
         (lambda (return)
           (let loop ()
             (let ((str (read-from-minibuffer prompt initial-input #f history)))
               (if (or (equal? str "")
                       (parameterize ((*case-fold-search* #f))
                         (string-match-p
                          (if include-zero
                              "\\`\\(0\\|[1-9][0-9]*\\)\\'"
                              "\\`[1-9][0-9]*\\'")
                          str)))
                   (return str)
                   (begin
                     (message "Please enter a natural number (%s zero)."
                              (if include-zero "including" "excluding"))
                     (sit-for 1)
                     (loop)))))))))

    (define (transient-read-date prompt default-time history)
      "Read a date using `org-read-date' (which see)."
      ;; org is not ported; Emacs's `(require 'org)' has no counterpart.
      (error "transient-read-date: org is not ported"))

    (define (transient-read-string-from-buffer prompt value history)
      "Switch to a new buffer to edit STRING in a recursive edit.
Like `read-string-from-buffer' but accept an additional argument as
provided by `transient-infix-read' (but ignore it).  Only available
when using Emacs 29.1 or greater."
      ;; `string-edit.el` is ported; its keyword arguments are quoted
      ;; Scheme symbols (string-edit.scm's convention).
      (string-edit prompt (or value "")
                   (lambda (edited)
                     (set! value edited)
                     (exit-recursive-edit))
                   ':abort-callback exit-recursive-edit)
      (recursive-edit)
      value)

    ;; ---------------------------------------------------------------
    ;;;;; Prompt

    (cl-defgeneric transient-prompt (obj)
      "Return the prompt to be used to read infix object OBJ's value.")

    (cl-defmethod transient-prompt ((obj transient-infix))
      "Return the prompt to be used to read infix object OBJ's value."
      (cond
       ((and (slot-boundp obj 'prompt) (oref obj prompt))
        (let ((prompt (oref obj prompt)))
          (let ((prompt (let ((fn (transient--function-value prompt)))
                          (if fn (funcall fn obj) prompt))))
            (if (string? prompt)
                prompt
                "[BUG: invalid prompt]: "))))
       (else
        (let ((name (or (and (slot-exists-p obj 'argument)
                             (slot-boundp obj 'argument)
                             (oref obj argument))
                        (and (slot-exists-p obj 'variable)
                             (slot-boundp obj 'variable)
                             (oref obj variable)))))
          (cond
           ((not name) "[BUG: no prompt]: ")
           ((and (string? name) (string-suffix-p "=" name)) name)
           (else (format "%s: " name)))))))

    ;; ---------------------------------------------------------------
    ;;;;; Set

    (cl-defgeneric transient-infix-set (obj value)
      "Set the value of infix object OBJ to VALUE.")

    (cl-defmethod transient-infix-set ((obj transient-infix) value)
      "Set the value of infix object OBJ to VALUE."
      (oset obj value value))

    (cl-defmethod transient-infix-set ((obj transient-argument) value)
      ;; Emacs's `transient-infix-set :after' on `transient-argument'.
      ;; GOOPS's method combination is `next-method': this method is
      ;; more specific than the `transient-infix' primary, so calling
      ;; `next-method' runs the primary `(oset obj value value)' and
      ;; the cleanup follows - a CLOS `:after' in GOOPS' spelling.
      (prog1 (cl-call-next-method)
        (let ((val (transient-infix-value obj)))
          (when val
            (let* ((arg (if (slot-boundp obj 'argument)
                            (oref obj argument)
                          (oref obj argument-format)))
                   (incomp (oref (*transient--prefix*) incompatible))
                   (incomp
                    (and incomp
                         (nconc
                          (mapcan (lambda (i)
                                    (and (member arg i) (remove arg i)))
                                  incomp)
                          (and (not (equal? val arg))
                               (mapcan (lambda (i)
                                         (and (member val i) (remove val i)))
                                       incomp))))))
              (when incomp
                (for-each
                 (lambda (obj)
                   (when (and (cl-typep obj 'transient-argument)
                              (transient-infix-value obj)
                              (let* ((val (transient-infix-value obj))
                                     (arg (if (slot-boundp obj 'argument)
                                              (oref obj argument)
                                            (oref obj argument-format))))
                                (if (equal? val arg)
                                    (member arg incomp)
                                    (or (member val incomp)
                                        (member arg incomp)))))
                     (transient-infix-set obj #f)))
                 (or transient--suffixes '()))))))))

    (define (transient-prefix-set value)
      "Set the value of the active transient prefix to VALUE.
Intended for use by transient suffix commands."
      (oset (*transient--prefix*) value value)
      (set! transient--refreshp 'updated-value)
      'updated-value)

    (cl-defgeneric transient-set-value (obj)
      "Persist the value of the transient prefix OBJ.
Only intended for use by `transient-set'.
See also `transient-prefix-set'.")

    (cl-defmethod transient-set-value ((obj transient-prefix))
      (let ((value (transient--get-savable-value)))
        (oset (oref obj prototype) value value)
        (transient--history-push obj value)))

    (define (transient--maybe-set-value event)
      "Maybe set the value, subject to EVENT and the `remember-value' slot."
      (let* ((event (if (and (eq? event 'exit)
                             (memq (*this-command*) transient--quit-commands))
                        'quit
                        event))
             (spec (oref (*transient--prefix*) remember-value))
             (spec (cond ((list? spec) spec)
                         ((memq spec '(export exit quit)))
                         ;; Emacs's `(symbolp spec)':
                         ;; `(symbol-value nil)' is nil, so #f is nil
                         ;; here and must not reach the reader - it
                         ;; used to, and every exit asked "No way to
                         ;; read the variable `#f' here".
                         ((symbol? spec) (transient--symbol-value spec))
                         (else #f))))
        (and (list? spec)
             (memq event spec)
             (begin
               (if (memq 'save spec)
                   (transient-save-value (*transient--prefix*))
                   (transient-set-value (*transient--prefix*)))
               #t))))

    ;; ---------------------------------------------------------------
    ;;;;; Save

    (cl-defgeneric transient-save-value (obj)
      "Save the value of the transient prefix OBJ.")

    (cl-defmethod transient-save-value ((obj transient-prefix))
      (let ((value (transient--get-savable-value)))
        (oset (oref obj prototype) value value)
        (let ((cell (assq (oref obj command) (or transient-values '()))))
          (if cell
              (set-cdr! cell value)
              (set! transient-values
                    (cons (cons (oref obj command) value) transient-values))))
        (transient-save-values)
        (transient--history-push obj value)))

    ;; ---------------------------------------------------------------
    ;;;;; Reset

    (cl-defgeneric transient-reset-value (obj)
      "Clear the set and saved values of the transient prefix OBJ.")

    (cl-defmethod transient-reset-value ((obj transient-prefix))
      (let ((value (transient-default-value obj)))
        (oset obj value value)
        (oset (oref obj prototype) value value)
        (set! transient-values
              (assq-delete-all (oref obj command)
                               (or transient-values '())))
        (transient-save-values)
        (transient--history-push obj value))
      (mapc transient-init-value transient--suffixes))

    ;; ---------------------------------------------------------------
    ;;;;; Get

    (define (transient-args prefix)
      "Return the value of the transient prefix command PREFIX.

If the current command was invoked from the transient prefix command
PREFIX, then return the active infix arguments.  If the current command
was not invoked from PREFIX, then return the set, saved or default value
for PREFIX.

PREFIX may also be a list of prefixes.  If no prefix is active, the
fallback value of the first of these prefixes is used.

The generic function `transient-prefix-value' is used to determine the
returned value.

This function is intended to be used by suffix commands, whether they
are invoked from a menu or not.  It is not intended to be used when
setting up a menu and its suffixes, in which case `transient-get-value'
should be used."
      (when (list? prefix)
        (set! prefix (car (or (memq transient-current-command prefix) prefix))))
      (let ((obj (get prefix 'transient--prefix)))
        (if obj
            ;; This OBJ is only used for dispatch purposes; see below.
            (transient-prefix-value obj)
            (error "Not a transient prefix: ~a" prefix))))

    (cl-defgeneric transient-prefix-value (obj)
      "Return a list of the values of the suffixes of the specified prefix.

OBJ is a prototype object and is only used to select the appropriate
method of this generic function.  Transient itself only provides one
such method, which should be suitable for most prefixes.

This function is only intended to be used by `transient-args'.  It is
not defined as an internal function because third-party packages may
define their own methods.  That does not mean that it would be a good
idea to call it for any other purpose.")

    (cl-defmethod transient-prefix-value ((obj transient-prefix))
      "Return a list of the values of the suffixes of the specified prefix."
      (mapcan (lambda (obj)
                (and (not (oref obj inactive))
                     (not (oref obj inapt))
                     (transient--get-wrapped-value obj)))
              (transient-suffixes (oref obj command))))

    (define (transient-suffixes prefix)
      "Return the suffix objects of the transient prefix command PREFIX.

If PREFIX is not the current prefix, initialize the suffixes so that
they can be returned.  That does not cause the menu to be displayed."
      (if (eq? transient-current-command prefix)
          transient-current-suffixes
          (parameterize ((*transient--prefix* (transient--init-prefix prefix)))
            (transient--flatten-suffixes
             (transient--init-suffixes prefix)))))

    (define (transient-get-value)
      "Return the value of the extant prefix.

This function is intended to be used when setting up a menu and its
suffixes.  It is not intended to be used when a suffix command is
invoked, whether from a menu or not, in which case `transient-args'
should be used."
      (transient--with-emergency-exit :get-value
        (mapcan (lambda (obj)
                  (and (not (oref obj inactive))
                       (not (oref obj inapt))
                       (transient--get-wrapped-value obj)))
                transient--suffixes)))

    (define (transient--get-extended-value)
      "Return the extended value of the extant prefix.

Unlike `transient-get-value' also include the values of inactive and
inapt arguments.  This function is mainly intended for internal use.
It is used to preserve the full value when a menu is being refreshed,
including the presently ineffective parts."
      (transient--with-emergency-exit :get-extended-value
        (mapcan transient--get-wrapped-value transient--suffixes)))

    (define (transient--get-savable-value)
      "Return the value of the extant prefix, excluding unsavable parts.

This function is only intended for internal use.  It is used to save
the value."
      (transient--with-emergency-exit :get-savable-value
        (mapcan (lambda (obj)
                  (and (not (and (slot-exists-p obj 'unsavable)
                                 (oref obj unsavable)))
                       (transient--get-wrapped-value obj)))
                (or transient--suffixes transient-current-suffixes))))

    (define (transient--get-wrapped-value obj)
      "Return a list of the value(s) of suffix object OBJ.

Internally a suffix only ever has one value, stored in its `value'
slot, but callers of `transient-args' wish to treat the values of
certain suffixes as multiple values.  That translation is handled
here.  The object's `multi-value' slot specifies whether and how
to interpret the `value' as multiple values."
      (let ((value (transient-infix-value obj)))
        (and value
             (pcase-exhaustive (and (slot-exists-p obj 'multi-value)
                                    (oref obj multi-value))
               (#f (list value))
               ((or #t 'rest) (list value))
               ('repeat value)))))

    (cl-defgeneric transient-infix-value (obj)
      "Return the value of the suffix object OBJ.

By default this function is involved when determining the prefix's
overall value, returned by `transient-args' (which see),  so that
the invoked suffix command can use that.

Currently most values are strings, but that is not set in stone.
Nil is not a value, it means \"no value\".

Usually only infixes have a value, but see the method for
`transient-suffix'.")

    (cl-defmethod transient-infix-value ((_obj transient-suffix))
      "Return nil, which means \"no value\"."
      #f)

    (cl-defmethod transient-infix-value ((obj transient-infix))
      "Return the value of OBJ's `value' slot."
      (oref obj value))

    (cl-defmethod transient-infix-value ((obj transient-option))
      "Return ARGUMENT and VALUE as a unit or nil if the latter is nil."
      (let ((value (oref obj value)))
        (and value
             (let ((arg (oref obj argument)))
               (pcase-exhaustive (oref obj multi-value)
                 (#f (concat arg value))
                 ((or #t 'rest) (cons arg value))
                 ('repeat (map (lambda (v) (concat arg v)) value)))))))

    (cl-defmethod transient-infix-value ((_obj transient-variable))
      "Return nil, which means \"no value\"."
      #f)

    ;; ---------------------------------------------------------------
    ;;;;; Utilities

    (define (transient-arg-value arg args)
      "Return the value of ARG as it appears in ARGS.

For a switch return a boolean.  For an option return the value as
a string, using the empty string for the empty value, or nil if
the option does not appear in ARGS.

Append \"= to ARG to indicate that it is an option."
      (save-match-data
        ;; ARGS may be Emacs's nil, which is #f or `'()` here - a nil list
        ;; is not a pair, and `member` must not receive it.
        (let ((args (or args '())))
        (cond
         ((member arg args) #t)
         ((string-suffix-p "=" arg)
          (let* ((re (format "\\`%s\\(?:=\\(.+\\)\\)?\\'"
                             (%substring arg 0 -1)))
                 (match (parameterize ((*case-fold-search* #f))
                          (cl-find-if (lambda (a)
                                        (and (stringp a)
                                             (string-match re a)))
                                      args))))
            (and match (match-string 1 match))))
         (else #f)))))

    ;; The readers are resolved through the registry: a layout stores the
    ;; symbol (`transient-read-number-N0'), as Emacs does, and there is
    ;; no function obarray to `funcall' it through.
    (transient--register-function! 'transient-read-file transient-read-file)
    (transient--register-function! 'transient-read-existing-file
                                   transient-read-existing-file)
    (transient--register-function! 'transient-read-directory
                                   transient-read-directory)
    (transient--register-function! 'transient-read-existing-directory
                                   transient-read-existing-directory)
    (transient--register-function! 'transient-read-number-N0
                                   transient-read-number-N0)
    (transient--register-function! 'transient-read-number-N+
                                   transient-read-number-N+)
    (transient--register-function! 'transient-read-date transient-read-date)
    (transient--register-function! 'transient-read-string-from-buffer
                                   transient-read-string-from-buffer)
    ;; Transient's history is a variable Emacs `let'-binds per read; the
    ;; parameter is that variable, so the minibuffer writes through it.
    (register-history-parameter! 'transient--history *transient--history*)
    ;; ---------------------------------------------------------------
    ;;;; Return - `transient.el:4382'
    ;; ---------------------------------------------------------------

    (define (transient-init-return obj)
      (let* ((command (and transient--stack (oref obj command)))
             (suffix-obj (and command (transient-suffix-object command)))
             (transient-value
              (and suffix-obj
                   (if (slot-boundp suffix-obj 'transient)
                       (oref suffix-obj transient)
                       (and transient-current-prefix
                            (oref transient-current-prefix
                                  transient-suffix))))))
        (when (and transient--stack
                   command
                   suffix-obj
                   (memq transient-value
                         (list #t 'recurse transient--do-recurse)))
          (oset obj return #t))))

    ;; ---------------------------------------------------------------
    ;;;; Scope - `transient.el:4395'
    ;; ---------------------------------------------------------------
    ;;;;; Init

    (cl-defgeneric transient-init-scope (obj)
      "Set the scope of the prefix or suffix object OBJ.

The scope is actually a property of the transient prefix, not of
individual suffixes.  However it is possible to invoke a suffix
command directly instead of from a transient.  In that case, if
the suffix expects a scope, then it has to determine that itself
and store it in its `scope' slot.

This function is called for all prefix and suffix commands, but
unless a concrete method is implemented, this falls through to
a default implementation, which is a noop.")

    (cl-defmethod transient-init-scope ((_obj transient-prefix))
      "Noop." #f)

    (cl-defmethod transient-init-scope ((_obj transient-suffix))
      "Noop." #f)

    ;;;;; Get

    (define (transient-scope . rest)
      "Return the scope of the active or current transient prefix command.

If optional PREFIXES and CLASSES are both nil, return the scope of
the prefix currently being setup, making this variation useful, e.g.,
in `:if*' predicates.  If no prefix is being setup, but the current
command was invoked from some prefix, then return the scope of that.

If PREFIXES is non-nil, it must be a prefix command or a list of such
commands.  If CLASSES is non-nil, it must be a prefix class or a list
of such classes.  When this function is called from the body or the
`interactive' form of a suffix command, PREFIXES and/or CLASSES should
be non-nil.  If either is non-nil, try the following in order:

- If the current suffix command was invoked from a prefix, which
  appears in PREFIXES, return the scope of that prefix.

- If the current suffix command was invoked from a prefix, and its
  class derives from one of the CLASSES, return the scope of that
  prefix.

- If a prefix is being setup and it appears in PREFIXES, return its
  scope.

- If a prefix is being setup and its class derives from one of the
  CLASSES, return its scope.

- Finally try to return the default scope of the first command in
  PREFIXES.  This only works if that slot is set in the respective
  class definition or using its `transient-init-scope' method.

If no prefix matches, return nil."
      (let ((prefixes (list-ref-safe rest 0))
            (classes (list-ref-safe rest 1)))
        (cond
         ((or prefixes classes)
          (let* ((prefixes (ensure-list prefixes))
                 (classes (ensure-list classes))
                 (match (lambda (obj)
                          (and obj
                               (or (memq (oref obj command) prefixes)
                                   (let loop ((cs classes))
                                     (and (pair? cs)
                                          (or (cl-typep obj (car cs))
                                              (loop (cdr cs))))))
                               obj))))
            (let ((obj (or (match transient-current-prefix)
                           (match (*transient--prefix*)))))
              (cond
               (obj (oref obj scope))
               ((get (car prefixes) 'transient--prefix)
                (oref (transient--init-prefix (car prefixes)) scope))
               (else #f)))))
         (else
          (let ((obj (transient-prefix-object)))
            (and obj (oref obj scope)))))))

    ;; ---------------------------------------------------------------
    ;;;; History - `transient.el:4469'
    ;; ---------------------------------------------------------------

    (cl-defgeneric transient--history-key (obj) "Return OBJ's history key.")

    (cl-defmethod transient--history-key ((obj transient-prefix))
      "If the value of the `history-key' slot is non-nil, return that.
Otherwise return the value of the `command' slot."
      (or (oref obj history-key)
          (oref obj command)))

    (cl-defgeneric transient--history-push (obj value)
      "Push VALUE to OBJ's entry in `transient-history'.")

    (cl-defmethod transient--history-push
        ((obj transient-prefix) &optional (value (transient--get-savable-value)))
      (let* ((key (transient--history-key obj))
             (cell (assq key (or transient-history '())))
             (entries (if cell (cdr cell) '())))
        (if cell
            (set-cdr! cell (cons value (delete value entries)))
            (set! transient-history
                  (cons (cons key (cons value (delete value entries)))
                        (or transient-history '()))))))

    (cl-defgeneric transient--history-init (obj)
      "Initialize OBJ's `history' slot.
This is the transient-wide history; many individual infixes also
have a history of their own.")

    (cl-defmethod transient--history-init ((obj transient-prefix))
      "Initialize OBJ's `history' slot from the variable `transient-history'."
      (oset obj history
            (let* ((val (transient--get-extended-value))
                   (cell (assq (transient--history-key obj)
                               (or transient-history '())))
                   (entries (if cell (cdr cell) '())))
              (cons val (delete val entries)))))

    ;; ---------------------------------------------------------------
    ;;;; Display - `transient.el:4502'
    ;; ---------------------------------------------------------------

    (define (transient--show-hint)
      (let ((*message-log-max* #f))
        (message "%s" (transient--format-hint))))

    (define (%transient-action-param-set! params key value)
      ;; `(setf (alist-get 'KEY PARAMS) VALUE)` (`transient.el:4553').
      ;; PARAMS is the `pop-up-frame-parameters` entry of an action
      ;; alist, whose first element is the symbol and whose cdr is the
      ;; frame-parameter alist; `alist-get` walks it skipping non-cons
      ;; elements, and the `setf` replaces the pair's cdr, consing one
      ;; on when there is none.
      ;;--------------------------------------------------------------
      (let loop ((rest params))
        (cond ((null? rest)
               (set-cdr! params (cons (cons key value) (cdr params))))
              ((and (pair? (car rest)) (eq? (car (car rest)) key))
               (set-cdr! (car rest) value))
              (else (loop (cdr rest))))))

    (define (transient--show)
      (transient--timer-cancel)
      (set! transient--showp #t)
      (parameterize ((*transient--shadowed-buffer* (current-buffer)))
        (let ((setup (not (get-buffer transient--buffer-name)))
              (focus #f))
          (set! transient--buffer (get-buffer-create transient--buffer-name))
          (with-current-buffer transient--buffer
            (when (transient-enable-menu-navigation)
              (set! focus (or (get-text-property (point) 'button-data)
                              (and (not (bobp))
                                   (get-text-property (- (point) 1)
                                                      'button-data)))))
            (erase-buffer)
            (transient--insert-menu setup))
          (unless (window-live-p transient--window)
            (set! transient--window
                  (display-buffer transient--buffer
                                  (transient--display-action)))
            (with-selected-window transient--window
              ;; `(set-window-parameter nil ...)` - nil is the selected
              ;; window in Emacs; this library's takes a window object.
              (set-window-parameter (selected-window) 'prev--no-other-window
                                    (window-parameter (selected-window)
                                                      'no-other-window))))
          (when (window-live-p transient--window)
            (with-selected-window transient--window
              (unless (eq? (lookup-key transient-predicate-map
                                       (vector 'other-window))
                           'transient--do-move)
                (set-window-parameter (selected-window) 'no-other-window #t))
              (goto-char (point-min))
              (when (and focus (transient-enable-menu-navigation))
                (transient--goto-button focus))
              (transient--fit-window-to-buffer transient--window))))))

    (define (transient--display-action)
      (let ((action
             (cond ((oref (*transient--prefix*) display-action))
                   ((memq 'display-buffer-full-frame
                          (ensure-list
                           (car (transient-display-buffer-action))))
                    (user-error "%s disallowed in %s"
                                'display-buffer-full-frame
                                'transient-display-buffer-action))
                   (else (transient-display-buffer-action)))))
        (when (assq 'pop-up-frame-parameters (cdr action))
          (set! action (copy-tree action))
          (let ((stats (buffer-line-statistics transient--buffer))
                (params (assq 'pop-up-frame-parameters (cdr action))))
            (%transient-action-param-set! params 'height (car stats))
            (%transient-action-param-set! params 'width
                                          (max (cadr stats)
                                               (or (transient-minimal-frame-width)
                                                   0)))))
        action))

    (define (transient--fit-window-to-buffer window)
      (set-window-parameter window 'window-preserved-size #f)
      ;; Emacs also `let`-binds `window-size-fixed` to nil here. This
      ;; tree's readers take a buffer's missing slot as nil already, and
      ;; Emacs's `let` of a `defvar-local` does not override a buffer
      ;; that really sets one either - so there is nothing to bind.
      ;; `window-resize-pixelwise` is a parameter here (the ported
      ;; `let` in this very function is why), and
      ;; `fit-window-to-buffer-horizontally` is a `define-custom`.
      ;;--------------------------------------------------------------
      (parameterize ((fit-window-to-buffer-horizontally #t)
                     (*window-resize-pixelwise* #t))
        (cond ((not (window-parent window))
               (fit-frame-to-buffer (window-frame window) #f #f #f
                                    (transient-minimal-frame-width)))
              ((eq? (car (window-parameter window 'quit-restore)) 'other)
               ;; Grow but never shrink window that previously displayed
               ;; another buffer and is going to display that again.
               (fit-window-to-buffer window #f (window-height window)))
              (else (fit-window-to-buffer window #f 1))))
      (set-window-parameter window 'window-preserved-size
                            (list (window-buffer window)
                                  (window-box-width window)
                                  (window-box-height window))))

    ;; ---------------------------------------------------------------
    ;;;; Delete - `transient.el:4576'
    ;; ---------------------------------------------------------------

    (define (transient--delete-window)
      (when (window-live-p transient--window)
        (let ((win transient--window)
              (remain-in-minibuffer-window
               (and (minibuffer-selected-window)
                    (selected-window))))
          (cond
           ((eq? (car (window-parameter win 'quit-restore)) 'other)
            ;; Window used to display another buffer.
            (set-window-parameter win 'no-other-window
                                  (window-parameter win 'prev--no-other-window))
            (set-window-parameter win 'prev--no-other-window #f))
           ((with-demoted-errors "Error while exiting transient: %s"
              (if (window-parent win)
                  (delete-window win)
                  (delete-frame (window-frame win) #t)))))
          (with-demoted-errors "Error while exiting transient [1]: %s"
            (when remain-in-minibuffer-window
              (select-window remain-in-minibuffer-window)))))
      (with-demoted-errors "Error while exiting transient [2]: %s"
        (when (buffer-live-p transient--buffer)
          (kill-buffer transient--buffer)))
      (set! transient--buffer #f))

    (define (transient--preserve-window-p . nohide-arg)
      (let* ((nohide (and (pair? nohide-arg) (car nohide-arg)))
             (show (if nohide 'fixed (transient-show-during-minibuffer-read))))
        (when (and (integer? show)
                   (window-live-p transient--window)
                   (< (frame-height (window-frame transient--window))
                      (+ (abs show)
                         (window-height transient--window))))
          (set! show (natnump show)))
        show))

    ;; ---------------------------------------------------------------
    ;;;; Format - `transient.el:4612'
    ;; ---------------------------------------------------------------

    (define (transient--format-hint)
      (if (and (transient-show-menu)
               (<= (transient-show-menu) 0))
          (format "%s-" (key-description (this-command-keys)))
          (format
           "%s- [%s] %s"
           (key-description (this-command-keys))
           (oref (*transient--prefix*) command)
           (string-join
            (sort (seq-keep
                   (lambda (suffix)
                     (let ((key (kbd (oref suffix key))))
                       ;; Don't list any common commands. The map holds
                       ;; command *symbols* here, as `transient--make-
                       ;; transient-map' stores them, so the comparison
                       ;; is of symbols; the common commands are named
                       ;; as symbols for the same reason.
                       (and (not (memq (oref suffix command)
                                       (list (lookup-key transient-map key)
                                             (lookup-key transient-sticky-map key)
                                             'transient-set
                                             'transient-save
                                             'transient-history-prev
                                             'transient-history-next
                                             'transient-quit-one
                                             'transient-toggle-common
                                             'transient-set-level)))
                            (propertize (oref suffix key)
                                        'face 'transient-key))))
                   transient--suffixes)
            ':lessp string<)
            (propertize "|" 'face 'transient-delimiter)))))

    (define (transient--insert-menu setup)
      (when setup
        (when (transient-force-fixed-pitch)
          (transient--force-fixed-pitch))
        (when (let ((value (buffer-local-value (current-buffer)
                                               'tab-line-format #f)))
                (and value (not (null? value))))
          (set-buffer-local-value! (current-buffer) 'tab-line-format #f))
        ;; `header-line-format': there is no header line in this tree.
        (set-buffer-local-value!
         (current-buffer) 'mode-line-format
         (let ((format (transient--mode-line-format)))
           (if (or (natnump format) (eq? format 'line)) #f format)))
        (set-buffer-local-value! (current-buffer)
                                 'mode-line-buffer-identification
                                 (symbol-name
                                  (oref (*transient--prefix*) command)))
        (if (transient-enable-menu-navigation)
            (set-buffer-local-value! (current-buffer)
                                     'cursor-in-non-selected-windows 'box)
            (set-buffer-local-value! (current-buffer) 'cursor-type #f))
        ;; `display-line-numbers': the redisplay has no line numbers.
        (set-buffer-local-value! (current-buffer)
                                 'show-trailing-whitespace #f)
        (run-hooks *transient-setup-buffer-hook*))
      (when (transient-describe-menu)
        (let* ((command (oref (*transient--prefix*) command))
               (desc (propertize
                      (or (and (not (eq? (transient-describe-menu)
                                         'docstring))
                               (oref (*transient--prefix*) description))
                          (and-let* ((doc (documentation command)))
                            (car (split-string doc "\n")))
                          (symbol-name command))
                      'face 'transient-heading)))
          (when (string-suffix-p "." desc)
            (set! desc (%substring desc 0 -1)))
          (if (transient-navigate-to-group-descriptions)
              (insert (transient-buttonize desc (*transient--prefix*)))
              (insert desc))
          (insert "\n\n")))
      (transient--insert-groups)
      (when (or transient--helpp transient--editp)
        (transient--insert-help))
      (when-let* ((line (transient--separator-line)))
        (insert line)))

    (define (transient--mode-line-format)
      (if (slot-boundp (*transient--prefix*) 'mode-line-format)
          (oref (*transient--prefix*) mode-line-format)
          (transient-mode-line-format)))

    (define (transient--separator-line)
      ;; `(space :height (HEIGHT))' is Emacs's way of drawing a rule one
      ;; line tall; this renderer honours `(space :align-to N)' only, so
      ;; on a graphical frame the "__" is drawn in its own row instead
      ;; of being raised. Named in DEPARTURES.md.
      (and-let* ((format (transient--mode-line-format))
                 (height (cond ((not (*window-system*)) #f)
                               ((natnump format) format)
                               ((eq? format 'line) 1)))
                 (face (list ':background (transient--prefix-color)
                             ':extend #t)))
        (concat (propertize "__" 'face face
                            'display (list 'space ':height (list height)))
                (propertize "\n" 'face face 'line-height #t))))

    (define (transient--prefix-color)
      (or (face-foreground (transient--key-face #f #f 'non-suffix) #f #t)
          "#gray60"))

    (define-syntax transient-with-shadowed-buffer
      ;; GNU Emacs's `transient-with-shadowed-buffer' (`transient.el'
      ;; `:4663'): "While in the transient buffer, temporarily make the
      ;; shadowed buffer current."
      (syntax-rules ()
        ((_ body ...)
         (with-current-buffer (or (*transient--shadowed-buffer*)
                                  (current-buffer))
           body ...))))

    (define (transient--insert-groups)
      (let ((groups
             (mapcan (lambda (group)
                       (let ((hide (oref group hide)))
                         (if (and (procedure? hide)
                                  (transient-with-shadowed-buffer (hide)))
                             '()
                             (list group))))
                     transient--layout)))
        (let loop ((rest groups))
          (when (pair? rest)
            (when (transient--active-suffixes (car rest))
              (transient--insert-group (car rest))
              (when (pair? (cdr rest))
                (insert #\newline)))
            (loop (cdr rest))))))

    (define (transient--active-suffixes group)
      (seq-remove (lambda (suffix)
                    (and (cl-typep suffix 'transient-suffix)
                         (oref suffix inactive)))
                  (oref group suffixes)))

    (define *transient--max-group-level* (make-parameter 1))

    (cl-defgeneric transient--insert-group (group)
      "Format GROUP and its elements and insert the result.")

    (cl-defmethod transient--insert-group :around ((group transient-group)
                                                  &optional _)
      "Insert GROUP's description, if any."
      (when-let* ((desc (transient-with-shadowed-buffer
                          (transient-format-description group))))
        (insert desc)
        (insert #\newline))
      (parameterize ((*transient--max-group-level*
                      (max (oref group level)
                           (*transient--max-group-level*)))
                     (*transient--pending-group* group))
        (cl-call-next-method group)))

    (cl-defmethod transient--insert-group ((group transient-row))
      (transient--maybe-pad-keys group)
      (for-each
       (lambda (suffix)
         (insert (transient-with-shadowed-buffer (transient-format suffix)))
         (insert "   "))
       (transient--active-suffixes group))
      (insert #\newline))

    (cl-defmethod transient--insert-group ((group transient-column)
                                           &optional skip-empty)
      (transient--maybe-pad-keys group)
      (for-each
       (lambda (suffix)
         (let ((str (transient-with-shadowed-buffer
                      (transient-format suffix))))
           (unless (and (not skip-empty) (equal? str ""))
             (insert str)
             (unless (string-match-p ".\n\\'" str)
               (insert #\newline)))))
       (transient--active-suffixes group)))

    (cl-defmethod transient--insert-group ((group transient-columns))
      (if (or (transient-force-single-column) transient--docsp)
          (for-each (lambda (g) (transient--insert-group g #t))
                    (oref group suffixes))
          (let* ((columns
                  (map
                   (lambda (column)
                     (transient--maybe-pad-keys column group)
                     (transient-with-shadowed-buffer
                       (append
                        (let ((desc (transient-format-description column)))
                          (if desc (list desc) '()))
                        (parameterize ((*transient--pending-group* column))
                          (map (lambda (suffix) (transient-format suffix))
                               (transient--active-suffixes column))))))
                   (oref group suffixes)))
                 (stops (transient--column-stops columns)))
            (for-each
             (lambda (row)
               (let ((remaining stops))
                 (for-each
                  (lambda (cell)
                    (let ((stop (car remaining)))
                      (set! remaining (cdr remaining))
                      (when cell
                        (transient--align-to stop)
                        (insert cell))))
                  row))
               (insert #\newline))
             (apply transient--mapn list columns)))))

    (cl-defmethod transient--insert-group ((group transient-subgroups))
      (let ((subgroups (oref group suffixes)))
        (let loop ((rest subgroups))
          (when (pair? rest)
            (transient--maybe-pad-keys (car rest) group)
            (transient--insert-group (car rest))
            (when (pair? (cdr rest))
              (insert #\newline))
            (loop (cdr rest))))))

    (cl-defgeneric transient-format (obj)
      "Format and return OBJ for display.

When this function is called, then the current buffer is some
temporary buffer.")

    (cl-defmethod transient-format ((arg string))
      "Return the string ARG after applying the `transient-heading' face."
      (propertize arg 'face 'transient-heading))

    (cl-defmethod transient-format ((_arg null))
      "Return a string containing just the newline character."
      "\n")

    (cl-defmethod transient-format ((arg integer))
      "Return a string containing just the ARG character."
      (char-to-string arg))

    (cl-defmethod transient-format :around ((obj transient-suffix))
      "Add additional formatting if appropriate."
      (let ((str (cl-call-next-method obj)))
        (when (and (cl-typep obj 'transient-infix)
                   (eq? (oref obj command) (*this-original-command*))
                   (active-minibuffer-window))
          (set! str (transient--add-face str 'transient-active-infix)))
        (when transient--editp
          (set! str
                (concat
                 (let ((level (oref obj level)))
                   (propertize (format " %s " level)
                               'face (if (transient--use-level-p level #t)
                                         'transient-enabled-suffix
                                         'transient-disabled-suffix)))
                 str)))
        (transient-buttonize str obj)))

    (cl-defmethod transient-format ((obj transient-infix))
      "Return a string generated using OBJ's `format'."
      (format-spec (transient--get-format obj)
                   (list (cons #\k (transient-format-key obj))
                         (cons #\d (transient-format-description obj))
                         (cons #\v (transient-format-value obj))
                         (cons #\i (transient-format-inapt obj)))))

    (cl-defmethod transient-format ((obj transient-suffix))
      "Return a string generated using OBJ's `format'."
      (format-spec (transient--get-format obj)
                   (list (cons #\k (transient-format-key obj))
                         (cons #\d (transient-format-description obj))
                         (cons #\i (transient-format-inapt obj)))))

    (cl-defgeneric transient-format-key (obj)
      "Format OBJ's `key' for display and return the result.")

    (cl-defmethod transient-format-key ((obj transient-suffix))
      "Format OBJ's `key' for display and return the result."
      (let ((key (if (slot-boundp obj 'key) (oref obj key) ""))
            (cmd (and (slot-boundp obj 'command) (oref obj command))))
        (when-let* ((width (oref (*transient--pending-group*) pad-keys)))
          (set! key (truncate-string-to-width key width #f #\space)))
        (if transient--redisplay-key
            (let* ((len (%length transient--redisplay-key))
                   ;; Emacs's `edmacro-parse-keys' with NEED-VECTOR t is
                   ;; this tree's `kbd' (a vector), coerced to a list.
                   (seq (vector->list (kbd key))))
              (cond
               ((member (take len seq)
                        (list transient--redisplay-key
                              (thread-last transient--redisplay-key
                                (cl-substitute (char->integer #\-)
                                               'kp-subtract)
                                (cl-substitute (char->integer #\=)
                                               'kp-equal)
                                (cl-substitute (char->integer #\+)
                                               'kp-add))))
                (let ((pre (key-description (vconcat (take len seq))))
                      (suf (key-description (vconcat (drop len seq)))))
                  (set! pre (string-replace "RET" "C-m" pre))
                  (set! pre (string-replace "TAB" "C-i" pre))
                  (set! suf (string-replace "RET" "C-m" suf))
                  (set! suf (string-replace "TAB" "C-i" suf))
                  ;; Emacs drops the space it reinserted above when the
                  ;; key itself never had one ("-k", not "- k").
                  (unless (string-search " " key)
                    (set! pre (string-replace " " "" pre))
                    (set! suf (string-replace " " "" suf)))
                  (concat
                   (propertize pre 'face 'transient-unreachable-key)
                   (and (string-prefix-p (concat pre " ") key) " ")
                   (propertize suf 'face (transient--key-face cmd key))
                   (save-excursion
                     (and (string-match " +\\'" key)
                          (propertize (match-string 0 key)
                                      'face 'fixed-pitch))))))
               ((transient--lookup-key transient-sticky-map (kbd key))
                (propertize key 'face (transient--key-face cmd key)))
               (else
                (propertize key 'face 'transient-unreachable-key))))
            (propertize key 'face (transient--key-face cmd key)))))

    (cl-defmethod transient-format-key :around ((obj transient-argument))
      "Handle `transient-highlight-mismatched-keys'."
      (let ((key (cl-call-next-method obj)))
        (cond
         ((not (transient-highlight-mismatched-keys)) key)
         ((not (slot-boundp obj 'shortarg))
          (transient--add-face key 'transient-nonstandard-key))
         ((not (string-equal key (oref obj shortarg)))
          (transient--add-face key 'transient-mismatched-key))
         (else key))))

    (cl-defgeneric transient-format-description (obj)
      "Format OBJ's `description' for display and return the result.")

    (cl-defmethod transient-format-description ((obj transient-suffix))
      "The `description' slot may be a function, in which case that is
called inside the correct buffer and its value is returned."
      (transient--get-description obj))

    (cl-defmethod transient-format-description ((obj transient-value-preset))
      (pcase-let* (((eieio description key set) obj)
                   (value (transient--get-extended-value))
                   (active (seq-set-equal-p set value)))
        (format
         "%s %s"
         (propertize (or description (format "Preset %s" key))
                     'face (and active 'transient-argument))
         (format (propertize "(%s)" 'face 'transient-delimiter)
                 (mapconcat
                  (lambda (arg)
                    (propertize
                     arg 'face (cond (active 'transient-argument)
                                     ((member arg value)
                                      (list (list ':weight 'demibold)
                                            'transient-inactive-argument))
                                     (else 'transient-inactive-argument))))
                  set " ")))))

    (cl-defmethod transient-format-description ((obj transient-group))
      "Format the description by calling the next method."
      (and-let* ((desc (transient--get-description obj))
                 (desc (cond ((oref obj inapt)
                              (propertize desc 'face 'transient-inapt-suffix))
                             ((text-property-not-all 0 (%length desc)
                                                     'face #f desc)
                              desc)
                             (else
                              (propertize desc 'face 'transient-heading)))))
        (if (transient-navigate-to-group-descriptions)
            (transient-buttonize desc obj)
            desc)))

    (cl-defmethod transient-format-description :around ((obj transient-suffix))
      "Format the description by calling the next method."
      (let ((desc (or (cl-call-next-method obj)
                      (and (slot-boundp (*transient--prefix*)
                                        'suffix-description)
                           (funcall (oref (*transient--prefix*)
                                          suffix-description)
                                    obj)))))
        (when-let* ((_ transient--docsp)
                    (_ (slot-boundp obj 'command))
                    (cmd (oref obj command))
                    (_ (not (transient--default-infix-command-p cmd)))
                    (docstr (ignore-errors (documentation cmd)))
                    (docstr (string-trim
                             (%substring docstr 0
                                         (let ((i (string-match "\\.?\n"
                                                                docstr)))
                                           (if i i (%length docstr))))))
                    (_ (not (equal? docstr ""))))
          (set! desc (format-spec (transient-show-docstring-format)
                                  (list (cons #\c desc)
                                        (cons #\s docstr)))))
        (if desc
            (when-let* ((face (transient--get-face obj 'face)))
              (set! desc (transient--add-face desc face #t)))
            (set! desc (propertize "(BUG: no description)" 'face 'error)))
        (when (cond (transient--all-levels-p
                     (> (oref obj level) transient--default-prefix-level))
                    ((transient-highlight-higher-levels)
                     (> (max (oref obj level) (*transient--max-group-level*))
                        transient--default-prefix-level)))
          (set! desc (transient--add-face desc 'transient-higher-level)))
        (when-let* ((inapt-face (and (oref obj inapt)
                                     (transient--get-face obj 'inapt-face))))
          (set! desc (transient--add-face desc inapt-face)))
        (when (and (slot-boundp obj 'key)
                   (transient--key-unreachable-p obj))
          (set! desc (transient--add-face desc 'transient-unreachable)))
        desc))

    (cl-defgeneric transient-format-value (obj)
      "Format OBJ's value for display and return the result.")

    (cl-defmethod transient-format-value ((obj transient-suffix))
      (let ((argument (oref obj argument))
            (value (oref obj value))
            (inapt (oref obj inapt)))
        (concat (propertize argument 'face (transient-argument-face obj))
                (cond ((not (transient-use-accessible-values)) #f)
                      (inapt " is inapt")
                      (value " is enabled")
                      (else " is disabled")))))

    (cl-defmethod transient-format-value ((obj transient-option))
      (let ((argument (prin1-to-string (oref obj argument) #t))
            (aface (transient-argument-face obj))
            (vface (transient-value-face obj)))
        (if-let* ((value (oref obj value)))
            (pcase-exhaustive (oref obj multi-value)
              (#f
               (concat (propertize argument 'face aface)
                       (propertize value 'face vface)))
              ((or #t 'rest)
               (concat (propertize (if (string-suffix-p " " argument)
                                       argument
                                       (concat argument " "))
                                   'face aface)
                       (propertize (mapconcat (lambda (v) (prin1-to-string v))
                                              value " ")
                                   'face vface)))
              ('repeat
               (mapconcat (lambda (v)
                            (concat (propertize argument 'face aface)
                                    (propertize v 'face vface)))
                          value " ")))
            (concat (propertize (if (string-suffix-p "=" argument)
                                    (%substring argument 0 -1)
                                    argument)
                                'face aface)
                    (and (transient-use-accessible-values)
                         " is disabled")))))

    (cl-defmethod transient-format-value ((obj transient-switches))
      (pcase-let* (((eieio value argument-format choices) obj)
                   (face (transient-argument-face obj)))
        (cond
         ((not (transient-use-accessible-values))
          (format (propertize argument-format 'face face)
                  (format
                   (propertize "[%s]" 'face 'transient-delimiter)
                   (mapconcat
                    (lambda (choice)
                      (propertize
                       choice 'face
                       (transient-value-face
                        obj
                        (equal? (format argument-format choice) value))))
                    choices
                    (propertize "|" 'face 'transient-delimiter)))))
         (value (propertize value 'face face))
         (else
          (format "No %s argument is enabled"
                  (propertize (string-replace "%s" "*" argument-format)
                              'face face))))))

    (cl-defmethod transient-format-inapt ((obj transient-suffix))
      "If OBJ is currently inapt, return \"inapt \", else the empty string."
      (if (oref obj inapt) "inapt " ""))

    (define (transient-argument-face obj)
      (if (oref obj value)
          (if (oref obj inapt)
              'transient-inapt-argument
              'transient-argument)
          'transient-inactive-argument))

    (define (transient-value-face obj . active-arg)
      ;; Emacs's optional `(active nil sactive)': when SACTIVE is
      ;; non-nil the value of ACTIVE is used, else OBJ's own `value'.
      (let* ((active (if (pair? active-arg) (car active-arg) #f))
             (sactive (and (pair? active-arg) (pair? (cdr active-arg)) #t)))
        (if (if sactive active (oref obj value))
            (if (oref obj inapt)
                ;; `transient-inapt-value' does not exist.
                'transient-inapt-argument
                'transient-value)
            'transient-inactive-value)))

    (cl-defmethod transient--get-format ((obj transient-suffix))
      (if (transient-use-accessible-formats)
          (oref obj accessible-format)
          (oref obj format)))

    (cl-defmethod transient--get-description ((obj transient-child))
      (cond*
        ((bind* (desc (oref obj description))))
        ((procedure? desc)
         (guard (e (#t (funcall desc))) (funcall desc obj)))
        (desc)))

    (cl-defmethod transient--get-face ((obj transient-suffix) slot)
      ;; Emacs's `functionp' is `procedure?' here: a function value in a
      ;; slot is a Scheme procedure (the file's general rule).
      (cond*
        ((not (slot-boundp obj slot)) #f)
        ((bind* (face (slot-value obj slot))))
        ((facep face) face)
        ((procedure? face)
         (parameterize ((*transient--pending-suffix* obj))
           (guard (e (#t (funcall face))) (funcall face obj))))))

    (define (transient--add-face string face . args)
      (let* ((append? (and (pair? args) (car args)))
             (beg (and (pair? args) (pair? (cdr args)) (cadr args)))
             (end (and (pair? args) (pair? (cddr args)) (caddr args)))
             (str (copy-sequence string)))
        (add-face-text-property (or beg 0) (or end (%length str))
                                face append? str)
        str))

    (define (transient--key-face cmd key . enforce-arg)
      (let ((enforce-type (and (pair? enforce-arg) (car enforce-arg))))
        (or (and (transient-semantic-coloring)
                 (not transient--helpp)
                 (not transient--editp)
                 (get (transient--get-pre-command cmd key enforce-type)
                      'transient-face))
            (if cmd 'transient-key 'transient-key-noop))))

    (define (transient--key-unreachable-p obj)
      (and transient--redisplay-key
           (let ((key (oref obj key)))
             (not (or (equal? (take (%length transient--redisplay-key)
                                    (vector->list (kbd key)))
                              transient--redisplay-key)
                      (transient--lookup-key transient-sticky-map
                                             (kbd key)))))))

    (define (transient--lookup-key keymap key)
      (let ((val (lookup-key keymap key)))
        (and val (not (integer? val)) val)))

    (define (transient--maybe-pad-keys group . parent-arg)
      (let ((parent (and (pair? parent-arg) (car parent-arg))))
        (when-let* ((pad (or (oref group pad-keys)
                             (and parent (oref parent pad-keys)))))
          (oset group pad-keys
                (apply max
                       (cons (if (integer? pad) pad 0)
                             (seq-keep
                              (lambda (suffix)
                                (and (eieio-object-p suffix)
                                     (slot-boundp suffix 'key)
                                     (%length (oref suffix key))))
                              (oref group suffixes))))))))

    (define (transient--column-stops columns)
      (let* ((var-pitch (or (transient-align-variable-pitch)
                            (oref (*transient--prefix*) variable-pitch)))
             (char-width (and var-pitch (string-pixel-width " ")))
             (gap (* 2 (if var-pitch char-width 1))))
        (transient--seq-reductions-from
         (lambda (acc elt) (+ acc gap elt))
         (transient--mapn
          (lambda (cells min)
            (apply max
                   (cons (if min
                             (if var-pitch (* min char-width) min)
                             0)
                         (map (if var-pitch string-pixel-width %length)
                              cells))))
          columns
          (oref (*transient--prefix*) column-widths))
         0)))

    (define (transient--align-to stop)
      ;; Emacs's display spec is `(space :align-to (STOP))' - the value is
      ;; a list because the spec is evaluated; this renderer reads the
      ;; number itself (the tab bar's `:align-to' is written the same
      ;; way), so no list is wrapped around it here.
      (unless (zero? stop)
        (insert
         (if (or (transient-align-variable-pitch)
                 (oref (*transient--prefix*) variable-pitch))
             (propertize " " 'display (list 'space ':align-to stop))
             (make-string (max 0 (- stop (current-column))) #\space)))))

    (define (transient-command-summary-or-name obj)
      "Return the summary or name of the command represented by OBJ."
      (let ((command (oref obj command)))
        (if-let* ((doc (documentation command)))
            (propertize (car (split-string doc "\n"))
                        'face 'font-lock-doc-face)
            (propertize (symbol-name command)
                        'face 'font-lock-function-name-face))))

    (define (transient--default-infix-command-p command)
      ;; Emacs: `(memq 'transient--default-infix-command
      ;;               (function-alias-p cmd))'. `function-alias-p' walks
      ;; the function cell's alias chain, and there is no function
      ;; obarray here; a command alias shares its target's command
      ;; record, so comparing records is the same question. A non-symbol
      ;; command (a procedure) has no alias chain, as in Emacs.
      (let ((record (and (symbol? command)
                         (command-record-named command))))
        (if record
            (eq? record
                 (command-record-named 'transient--default-infix-command))
            #f)))

    ;; ---------------------------------------------------------------
    ;;;; Help - the piece `transient--insert-menu' calls,
    ;;;; `transient.el:5309'
    ;; ---------------------------------------------------------------

    (define (transient--insert-help)
      (unless (looking-back "\n\n" 2)
        (insert #\newline))
      (when transient--helpp
        (insert
         (format
          (propertize "\
Type a %s to show help for that suffix command, or %s to show manual.
Type %s to exit help.\n"
                      'face 'transient-heading)
          (propertize "<KEY>" 'face 'transient-key)
          (propertize "?" 'face 'transient-key)
          (propertize "C-g" 'face 'transient-key))))
      (when transient--editp
        (unless transient--helpp
          (insert
           (format
            (propertize "\
Type %s and then %s to put the respective suffix command on level %s.
Type %s and then %s to display suffixes up to level %s in this menu.
Type %s and then %s to describe the respective suffix command.\n"
                        'face 'transient-heading)
            (propertize "<KEY>" 'face 'transient-key)
            (propertize "<N>" 'face 'transient-key)
            (propertize " N " 'face 'transient-enabled-suffix)
            (propertize (concat (transient-common-command-prefix) " l")
                        'face 'transient-key)
            (propertize "<N>" 'face 'transient-key)
            (propertize " N " 'face 'transient-enabled-suffix)
            (propertize "C-h" 'face 'transient-key)
            (propertize "<KEY>" 'face 'transient-key))))
        (let ((level (oref (*transient--prefix*) level)))
          (insert
           (format
            (propertize "
The current level of this menu is %s, so
  commands on levels %s are displayed, and
  commands on levels %s and %s are not displayed.\n"
                        'face 'transient-heading)
            (propertize (format " %s " level)
                        'face 'transient-enabled-suffix)
            (propertize (format " 1..%s " level)
                        'face 'transient-enabled-suffix)
            (propertize (format " >= %s " (+ level 1))
                        'face 'transient-disabled-suffix)
            (propertize " 0 " 'face 'transient-disabled-suffix))))))

    ;; `transient-get-summary' is the Help section's (`transient.el'
    ;; `:5338'), placed here because the Menu Navigation button type
    ;; below names it in its `help-echo'.
    (cl-defgeneric transient-get-summary (obj)
      "Return brief summary about the menu element at point.")

    (cl-defmethod transient-get-summary ((obj transient-object))
      (cond*
        ((bind-and*
           (summary (cond*
                      ((bind* (summary (oref obj summary))))
                      ((procedure? summary)
                       (funcall summary obj))
                      (summary)
                      ((bind-and*
                         ;; Emacs's `ignore-error (invalid-slot-name
                         ;; unbound-slot)' - one error type here.
                         (command (ignore-errors (oref obj command)))
                         (_ (documentation command)))
                       (car (split-string (documentation command) "\n")))))
           (_ (stringp summary))
           (_ (not (equal? summary
                           (car (split-string
                                 (documentation
                                  'transient--default-infix-command)
                                 "\n"))))))
         (if (string-suffix-p "." summary)
             (%substring summary 0 -1)
             summary))
        ((eq? (transient-enable-menu-navigation) 'force-verbose)
         (transient--get-description obj))))

    ;; ---------------------------------------------------------------
    ;;;; Menu Navigation - the button machinery Format calls,
    ;;;; `transient.el:5436'
    ;; ---------------------------------------------------------------

    (define (transient--button-help-echo win buf pos)
      (with-selected-window win
        (with-current-buffer buf
          (transient-get-summary (get-text-property pos 'button-data)))))

    (define-button-type 'transient
      'face #f
      'keymap transient-button-map
      'help-echo transient--button-help-echo)

    (define (transient-buttonize string object)
      (if (transient-enable-menu-navigation)
          (make-text-button string #f 'type 'transient 'button-data object)
          string))

    (define (transient--goto-button object)
      (cl-etypecase object
        (transient-prefix (goto-char (point-min)))
        ((or transient-group transient-suffix)
         (let ((found (transient--match-button object)))
           ;; Emacs's `(while (and (not FOUND) (ignore-errors
           ;; (forward-button 1))))': `forward-button' signals at the
           ;; last button, and `ignore-errors' ends the walk.
           (let loop ()
             (when (and (not (funcall found))
                        (ignore-errors (forward-button 1)))
               (loop)))
           (unless (funcall found)
             (goto-char (point-min))
             (ignore-errors (forward-button 1))
             (unless (funcall found)
               (goto-char (point-min))))))))

    (define (transient--match-button object)
      (cl-etypecase object
        ((or transient-group transient-information)
         (let ((description (transient-format-description object)))
           (lambda ()
             (let ((obj (get-text-property (point) 'button-data)))
               (and (cl-typep obj '(or transient-group
                                       transient-information))
                    (equal? (string-trim-left (button-label
                                               (button-at (point))))
                            description))))))
        (transient-suffix
         (let ((key (oref object key)))
           (lambda ()
             (let ((obj (get-text-property (point) 'button-data)))
               (and (cl-typep obj 'transient-suffix)
                    (eq? (oref obj key) key))))))))

    ;; ---------------------------------------------------------------
    ;;;; Compatibility - the helpers Format calls, `transient.el:5608'
    ;; ---------------------------------------------------------------

    (define (transient--force-fixed-pitch)
      (face-remap-reset-base 'default)
      (face-remap-add-relative 'default 'fixed-pitch))

    (define (transient--seq-reductions-from function sequence initial-value)
      (let ((acc (list initial-value)))
        (for-each (lambda (elt)
                    (set! acc (cons (function (car acc) elt) acc)))
                  sequence)
        (reverse acc)))

    (define (transient--mapn function . lists)
      "Apply FUNCTION to elements of LISTS.
Like `cl-mapcar' but while that stops when the shortest list
is exhausted, continue until the longest list is, using nil
as stand-in for elements of exhausted lists."
      (let ((result '()))
        (let loop ((lists lists))
          ;; Continue while any list still has elements: a non-empty
          ;; list is a pair (`'()` is true in Scheme, so the C's
          ;; `(and l (throw ...))' is `pair?' here), and an exhausted
          ;; list's `cdr' is the empty list, as Elisp's `(cdr nil)'.
          (when (let found ((ls lists))
                  (and (pair? ls)
                       (or (pair? (car ls)) (found (cdr ls)))))
            (set! result
                  (cons (apply function (map car-safe lists)) result))
            (loop (map (lambda (l) (if (pair? l) (cdr l) '())) lists))))
        (reverse result)))

    ;; ---------------------------------------------------------------
    ;;;; Help - `transient.el:5167'-`:5337'
    ;; ---------------------------------------------------------------

    (cl-defgeneric transient-show-help (obj)
      "Show documentation for the command represented by OBJ.")

    (define (%transient-call-slot fn obj)
      ;; Emacs's `(funcall FN OBJ)` for a slot that holds a function. The
      ;; slot holds a procedure when the specification gave a lambda (the
      ;; parser evaluated it) or a symbol when it gave a bare function
      ;; name, whose calling closure the parser put on the symbol - the
      ;; two shapes `transient--predicate-call` resolves, here with an
      ;; argument.
      ;;--------------------------------------------------------------
      (cond ((procedure? fn) (funcall fn obj))
            ((symbol? fn)
             (let ((function (or (get fn 'transient--function)
                                 (transient--function-value fn))))
               (if function
                   (funcall function obj)
                   (error "No function for transient slot `~a'" fn))))
            (else (error "Invalid transient function: ~s" fn))))

    (cl-defmethod transient-show-help ((obj transient-prefix))
      "Call `show-help' if non-nil, else show `info-manual',
if non-nil, else show the `man-page' if non-nil, else use
`describe-function'."
      (with-slots (show-help info-manual man-page command) obj
        (cond ((%non-nil? show-help)
               (%transient-call-slot show-help obj))
              ((%non-nil? info-manual)
               (transient--show-manual info-manual))
              ((%non-nil? man-page)
               (transient--show-manpage man-page))
              (else (transient--describe-function command)))))

    (cl-defmethod transient-show-help ((obj transient-suffix))
      "Call `show-help' if non-nil, else use `describe-function'.
Also used to dispatch showing documentation for the current
prefix.  If the suffix is a sub-prefix, then also call the
prefix method."
      (let ((this-command (*this-command*)))
        (cond*
          ((%transient-command-named? this-command 'transient-help)
           (transient-show-help (*transient--prefix*)))
          ((bind-and* (prefix (get (oref obj command) 'transient--prefix))
                      (_ (not (eq? (oref (*transient--prefix*) command)
                                   (%transient-command-symbol
                                    this-command)))))
           (transient-show-help prefix))
          ((bind-and* (show-help (oref obj show-help)))
           (%transient-call-slot show-help obj))
          ((transient--describe-function this-command)))))

    (cl-defmethod transient-show-help ((obj transient-infix))
      "Call `show-help' if non-nil, else show the `man-page'
if non-nil, else use `describe-function'.  When showing the
manpage, then try to jump to the correct location."
      (cond*
        ((bind-and* (show-help (oref obj show-help)))
         (%transient-call-slot show-help obj))
        ((bind-and* (man-page (oref (*transient--prefix*) man-page))
                    (argument (let ((argument
                                     (and (slot-boundp obj 'argument)
                                          (oref obj argument))))
                                (and (%non-nil? argument) argument))))
         (transient--show-manpage man-page argument))
        ((transient--describe-function (*this-command*)))))

    ;; `cl-generic-generalizers' doesn't support `command' et al.
    (cl-defmethod transient-show-help (cmd)
      "Show the command doc-string."
      (transient--describe-function cmd))

    (define-syntax transient-with-help-window
      ;; GNU Emacs's `transient-with-help-window' (`transient.el:5230'):
      ;; "Evaluate BODY, send output to *Help* buffer, and display it
      ;; in a window. Select the help window, and make the help buffer
      ;; current and return it."
      ;;
      ;; `help-window-select' is `help.el`'s defcustom (this tree's
      ;; `with-help-window` reads it through `help-window-setup`), so a
      ;; `parameterize` of it is the C's `let`.
      ;;--------------------------------------------------------------
      (lambda (stx)
        (syntax-case stx ()
          ((_ body ...)
           #'(let ((buffer #f))
               (parameterize ((help-window-select #t))
                 (with-help-window (help-buffer)
                   body ...
                   (set! buffer (current-buffer)))
                 (set-buffer buffer)))))))

    (define (transient--display-help helper target)
      ;; GNU Emacs's `transient--display-help' (`transient.el:5243').
      ;;
      ;; The window configuration is recorded as a *buffer-local* slot
      ;; in the transient's buffer, which `transient-resume' reads when
      ;; the help window is quit.
      ;;--------------------------------------------------------------
      (let ((winconf (current-window-configuration)))
        (funcall
         (cond ((%non-nil? helper)
                (or (transient--function-value helper)
                    helper))
               ((symbol? target) transient--describe-function)
               ((string? target)
                (if (string-prefix-p "(" target)
                    transient--show-manual
                    transient--show-manpage))
               (else (error "Unknown how to show help for ~s" target)))
         target)
        (when (current-buffer)
          (set-buffer-local-value! (current-buffer)
                                   'transient--restore-winconf winconf)))
      ;; Emacs's `(fit-window-to-buffer nil (frame-height) (window-height))'
      ;; - its two no-argument defaults, the selected frame's and the
      ;; selected window's, are the accessors' explicit arguments here.
      (fit-window-to-buffer #f (frame-height (selected-frame))
                            (window-height (selected-window)))
      (transient-resume-mode)
      (message (substitute-command-keys
                "Type \\`q' to resume transient command.")))

    (define (transient--describe-function fn)
      ;; GNU Emacs's `transient--describe-function' (`transient.el:5260').
      ;; The help window is selected when `help-window-select' is t, and
      ;; the callback records the buffer `describe-function` was
      ;; showing, so a later command acts on it.
      ;;--------------------------------------------------------------
      (let ((buffer #f))
        (parameterize ((help-window-select #t)
                       (*temp-buffer-window-setup-hook*
                        (cons (lambda () (set! buffer (current-buffer)))
                              (*temp-buffer-window-setup-hook*))))
          (describe-function fn)
          (when buffer
            (set-buffer buffer)))))

    (define (transient--show-manual manual)
      ;; GNU Emacs's `(info MANUAL)' (`transient.el:5270'). **Info is
      ;; not ported**, so this signals, naming the gap, rather than
      ;; opening nothing.
      ;;--------------------------------------------------------------
      (error "transient--show-manual: Info is not ported; cannot show ~s"
             manual))

    (define (transient--show-manpage manpage . rest)
      ;; GNU Emacs's `transient--show-manpage' (`transient.el:5273'):
      ;; it requires `man', waits for the page, switches to the buffer
      ;; and jumps to the argument's description. **The `man' viewer is
      ;; not ported** (`process` and the man page formatter are), so
      ;; this signals, naming the gap. ARG is accepted for the C's
      ;; arity; `transient--goto-argument-description' is carried below
      ;; so it works the day a viewer arrives.
      ;;--------------------------------------------------------------
      (error "transient--show-manpage: the `man' viewer is not ported; cannot show ~s"
             manpage))

    (define (transient--goto-argument-description arg)
      ;; GNU Emacs's `transient--goto-argument-description'
      ;; (`transient.el:5289'): "Go to the description of ARG in the
      ;; current buffer." The two regexps are the C's.
      ;;--------------------------------------------------------------
      (goto-char (point-min))
      (parameterize ((*case-fold-search* #f))
        (let (
            ;; This matches preceding/proceeding options.  Options
            ;; such as "-a", "-S[<keyid>]", and "--grep=<pattern>"
            ;; are matched by this regex without the shy group.
            ;; The ". " in the shy group is for options such as
            ;; "-m parent-number", and the "-[^[:space:]]+ " is
            ;; for options such as "--mainline parent-number"
            (others "-\\(?:. \\|-[^[:space:]]+ \\)?[^[:space:]]+"))
        (when (re-search-forward
               (if (equal? arg "--")
                   ;; Special case.
                   "^[\t ]+\\(--\\(?: \\|$\\)\\|\\[--\\]\\)"
                 ;; Should start with whitespace and may have
                 ;; any number of options before and/or after.
                 (format
                  "^[\t ]+\\(?:%s, \\)*?\\(?1:%s\\)%s\\(?:, %s\\)*$"
                  others
                  ;; Options don't necessarily end in an "="
                  ;; (e.g., "--gpg-sign[=<keyid>]")
                  (string-remove-suffix "=" arg)
                  ;; Simple options don't end in an "=".  Splitting this
                  ;; into 2 cases should make getting false positives
                  ;; less likely.
                  (if (string-suffix-p "=" arg)
                      ;; "[^[:space:]]*[^.[:space:]]" matches the option
                      ;; value, which is usually after the option name
                      ;; and either '=' or '[='.  The value can't end in
                      ;; a period, as that means it's being used at the
                      ;; end of a sentence.  The space is for options
                      ;; such as '--mainline parent-number'.
                      "\\(?: \\|\\[?=\\)[^[:space:]]*[^.[:space:]]"
                      ;; Either this doesn't match anything (e.g., "-a"),
                      ;; or the option is followed by a value delimited
                      ;; by a "[", "<", or ":".  A space might appear
                      ;; before this value, as in "-f <file>".  The
                      ;; space alternative is for options such as
                      ;; "-m parent-number".
                      "\\(?:\\(?: \\| ?[\\[<:]\\)[^[:space:]]*[^.[:space:]]\\)?")
                  others))
               #f #t)
          (goto-char (match-beginning 1))))))

    ;; ---------------------------------------------------------------
    ;;;; Menu Navigation - `transient.el:5378'-`:5471'
    ;; ---------------------------------------------------------------
    ;; The button machinery (`transient--button-help-echo', the
    ;; `transient' button type, `transient-buttonize',
    ;; `transient--goto-button' and `transient--match-button') is ported
    ;; above, under Format, because the Format section names them; these
    ;; are the commands and the echo the C has beside them.

    (define-command (transient-scroll-up . rest)
      "Scroll text of transient's menu window upward ARG lines.
If ARG is nil scroll near full screen.  This is a wrapper
around `scroll-up-command' (which see)."
      (interactive (list (current-prefix-arg)))
      (with-selected-window transient--window
        (scroll-up-command (if (pair? rest) (car rest) #f))))

    (define-command (transient-scroll-down . rest)
      "Scroll text of transient's menu window down ARG lines.
If ARG is nil scroll near full screen.  This is a wrapper
around `scroll-down-command' (which see)."
      (interactive (list (current-prefix-arg)))
      (with-selected-window transient--window
        (scroll-down-command (if (pair? rest) (car rest) #f))))

    (define-command (transient-backward-button n)
      "Move to the previous button in transient's menu buffer.
See `backward-button' for information about N."
      (interactive "p")
      (with-selected-window transient--window
        (backward-button n #t)
        (transient--button-move-echo)))

    (define-command (transient-forward-button n)
      "Move to the next button in transient's menu buffer.
See `forward-button' for information about N."
      (interactive "p")
      (with-selected-window transient--window
        (forward-button n #t)
        (transient--button-move-echo)))

    (define (transient--button-move-echo)
      (let ((obj (and (memq (transient-enable-menu-navigation)
                            '(verbose force-verbose))
                      (get-text-property (point) 'button-data))))
        (when obj
          (parameterize ((*message-log-max* #f))
            (message "%s" (or (transient-get-summary obj) ""))))))

    ;; ---------------------------------------------------------------
    ;;;; Compatibility - `transient.el:5474'-`:5619'
    ;; ---------------------------------------------------------------

    ;;;;; Menu Isearch

    ;; GNU Emacs's `transient--isearch-mode-map' is a copy of
    ;; `isearch-mode-map' parented on it, with RET and the three abort
    ;; keys remapped to the `transient-isearch-*' commands.
    ;;
    ;; **Not carried**: this tree's isearch reads its own keys in a loop
    ;; and does not consult a keymap (`isearch.scm`'s header), so there
    ;; is no map to parent and no key to remap, and `isearch-exit',
    ;; `isearch-cancel' and `isearch-abort' are not commands here - they
    ;; are codes the loop answers. The wrappers below therefore resume
    ;; the transient when the search returns, whichever key ended it,
    ;; which is the effect the three exit commands have in Emacs. A
    ;; departure, named in DEPARTURES.md.

    (define (transient--isearch-run forward? regexp-p)
      (transient--isearch-setup)
      (dynamic-wind (lambda () #f)
                    (lambda () (isearch forward? regexp-p #f))
                    (lambda () (transient--isearch-exit))))

    (define-command (transient-isearch-backward . rest)
      "Do incremental search backward.
With a prefix argument, do an incremental regular expression
search instead."
      (interactive (list (current-prefix-arg)))
      (transient--isearch-run #f (and (pair? rest) (car rest) #t)))

    (define-command (transient-isearch-forward . rest)
      "Do incremental search forward.
With a prefix argument, do an incremental regular expression
search instead."
      (interactive (list (current-prefix-arg)))
      (transient--isearch-run #t (and (pair? rest) (car rest) #t)))

    (define (transient--isearch-setup)
      (select-window transient--window)
      (transient--suspend-override #t))

    (define (transient--isearch-exit)
      (select-window transient--original-window)
      (transient--resume-override))

    ;;;;; Edebug

    (define (transient--edebug-command-p)
      ;; GNU Emacs's `transient--edebug-command-p'
      ;; (`transient.el:5563'): `(and (bound-and-true-p edebug-active)
      ;; (or (memq this-command '(top-level abort-recursive-edit))
      ;; (string-prefix-p "edebug" (symbol-name this-command))))'.
      ;; **Edebug is not ported**, so `edebug-active` is nil in every
      ;; session and the answer is nil - the branch Emacs takes without
      ;; it.
      ;;--------------------------------------------------------------
      #f)

    ;;;;; Miscellaneous

    ;; GNU Emacs's `(cl-pushnew ... 'lisp-imenu-generic-expression)'
    ;; adds a `transient-define-*' entry to the elisp mode's imenu
    ;; pattern list. **Not carried**: `lisp-imenu-generic-expression` is
    ;; not ported (`lisp-mode.scm` names it), so there is no list to add
    ;; to; `imenu.el`'s menu-bar half is here, the pattern table is not.

    (define (transient--suspend-text-conversion-style)
      ;; GNU Emacs's `transient--suspend-text-conversion-style'
      ;; (`transient.el:5583'). Its `when` tests `text-conversion-style`
      ;; and `overriding-text-conversion-style`; **neither exists
      ;; here** - this tree has no text-conversion support - so the
      ;; body never runs, which is the branch Emacs takes on a system
      ;; without it.
      ;;--------------------------------------------------------------
      #f)

    (define (transient--suspend-which-key-mode)
      ;; GNU Emacs's `transient--suspend-which-key-mode'
      ;; (`transient.el:5594'). **which-key is not ported**, so
      ;; `which-key-mode` is unbound and the C's `when` is false; the
      ;; exit-hook entry it adds can never be added here.
      ;;--------------------------------------------------------------
      #f)

    (define (transient--resume-which-key-mode)
      ;; GNU Emacs's `transient--resume-which-key-mode'
      ;; (`transient.el:5599'): "unless a transient is active, turn
      ;; which-key back on". There is no which-key to turn on; the hook
      ;; removal is kept so a stale entry cannot accumulate.
      ;;--------------------------------------------------------------
      (unless (*transient--prefix*)
        (remove-hook *transient-exit-hook*
                     transient--resume-which-key-mode)))

    (define (transient-bind-q-to-quit)
      "Modify some keymaps to bind \\`q' to the appropriate quit command.

\\`C-g' is the default binding for such commands now, but Transient's
predecessor Magit-Popup used \\`q' instead.  If you would like to get
that binding back, then call this function in your init file like so:

  (with-eval-after-load \\='transient
    (transient-bind-q-to-quit))

Individual transients may already bind \\`q' to something else
and such a binding would shadow the quit binding.  If that is the
case then \\`Q' is bound to whatever \\`q' would have been bound
to, by setting `transient-substitute-key-function' to a function
that does that.  Of course \\`Q' may already be bound to something
else, so that function binds \\`M-q' to that command instead.
Of course \\`M-q' may already be bound to something else, but
we stop there."
      (keymap-set transient-base-map "q" transient-quit-one)
      (keymap-set transient-sticky-map "q" transient-quit-seq)
      (transient-substitute-key-function transient-rebind-quit-commands))

    (define (transient-rebind-quit-commands obj)
      "See `transient-bind-q-to-quit'."
      (let ((key (oref obj key)))
        (cond ((string-equal key "q") "Q")
              ((string-equal key "Q") "M-q")
              (else key))))

    ;; `transient--force-fixed-pitch', `transient--seq-reductions-from'
    ;; and `transient--mapn' are the rest of this subsection; they are
    ;; ported above, under Format, because Format's column arithmetic
    ;; calls them.

    ;; ---------------------------------------------------------------
    ;;;; Font-Lock - `transient.el:5611'-`:5627'
    ;; ---------------------------------------------------------------

    (define transient-font-lock-keywords
      ;; GNU Emacs's `transient-font-lock-keywords'
      ;; (`transient.el:5613').
      ;;--------------------------------------------------------------
      (list
       (list
        (concat "("
                (regexp-opt (list "transient-define-prefix"
                                  "transient-define-group"
                                  "transient-define-infix"
                                  "transient-define-argument"
                                  "transient-define-suffix")
                            #t)
                "\\_>[ \t'(]*"
                "\\(\\(?:\\sw\\|\\s_\\)+\\)?")
        (list 1 'font-lock-keyword-face)
        (list 2 'font-lock-function-name-face #f #t))))

    ;; `(font-lock-add-keywords 'emacs-lisp-mode
    ;; transient-font-lock-keywords)' (`transient.el:5646'): the list is
    ;; registered for the mode, and applied when an elisp buffer sets up.
    (font-lock-add-keywords 'emacs-lisp-mode transient-font-lock-keywords)

    ;; ---------------------------------------------------------------
    ;;;; Auxiliary Classes - `transient.el:5630'-`:5737'
    ;; ---------------------------------------------------------------

    ;;;;; `transient-lisp-variable'

    (define (transient--set-symbol-value! symbol value)
      ;; The write half of `transient--symbol-value' - Emacs's `set',
      ;; which that function's comment says this tree reaches in three
      ;; ways. A buffer-local slot is written when one exists;
      ;; otherwise a `define-custom' option's recorded writer, or the
      ;; buffer's `buffer-file-name` field; anything else signals,
      ;; naming the variable, rather than writing some global by
      ;; accident.
      ;;--------------------------------------------------------------
      (let ((slot (if (current-buffer)
                      (buffer-local-value (current-buffer) symbol
                                          %transient-no-slot)
                      %transient-no-slot)))
        (cond ((not (eq? slot %transient-no-slot))
               (set-buffer-local-value! (current-buffer) symbol value)
               value)
              ((custom--setter symbol)
               ((custom--setter symbol) symbol value))
              ((eq? symbol 'buffer-file-name)
               (set!buffer-file-name (current-buffer) value))
              (else
               (error "No way to set the variable `~a' here" symbol)))))

    (defclass transient-lisp-variable (transient-variable)
      ((reader :initform 'transient-lisp-variable--reader)
       (always-read :initform #t)
       (set-value :initarg :set-value
                  :initform 'transient--set-symbol-value!))
      "[Experimental] Class used for Lisp variables.")

    (cl-defmethod transient-init-value ((obj transient-lisp-variable))
      (oset obj value (transient--symbol-value (oref obj variable))))

    (cl-defmethod transient-infix-set ((obj transient-lisp-variable) value)
      (funcall (transient--function-value (oref obj set-value))
               (oref obj variable)
               (oset obj value value)))

    (cl-defmethod transient-format-description ((obj transient-lisp-variable))
      (let ((next (cl-call-next-method obj)))
        (if (%non-nil? next)
            next
            (symbol-name (oref obj variable)))))

    (cl-defmethod transient-format-value ((obj transient-lisp-variable))
      (propertize (prin1-to-string (oref obj value))
                  'face 'transient-value))

    (cl-defmethod transient-prompt ((obj transient-lisp-variable))
      (let ((prompt (and (slot-boundp obj 'prompt)
                         (oref obj prompt))))
        (if (%non-nil? prompt)
            (cl-call-next-method obj)
            (format "Set %s: " (oref obj variable)))))

    (define (transient-lisp-variable--reader prompt initial-input _history)
      ;; GNU Emacs's `transient-lisp-variable--reader'
      ;; (`transient.el:5710'): `(read--expression prompt initial-input)'.
      ;; **This tree's `read--expression` takes only PROMPT** - the
      ;; initial contents were not carried with it - so `initial-input`
      ;; is ignored: a named departure.
      ;;--------------------------------------------------------------
      (read--expression prompt))

    ;; The reader and the writer are resolved through
    ;; `%transient-functions` (the slot holds a symbol, as Emacs's would
    ;; hold the function object).
    (transient--register-function! 'transient-lisp-variable--reader
                                   transient-lisp-variable--reader)
    (transient--register-function! 'transient--set-symbol-value!
                                   transient--set-symbol-value!)

    ;;;;; `transient-cons-option'

    (defclass transient-cons-option (transient-option)
      ((format            :initform " %k %d: %v")
       (accessible-format :initform "%i%k %d is %v"))
      "[Experimental] Class used for unencoded key-value pairs.")

    (cl-defmethod transient-infix-value ((obj transient-cons-option))
      "Return ARGUMENT and VALUE as a cons-cell or nil if the latter is nil."
      (let ((value (oref obj value)))
        (and (%non-nil? value)
             (cons (oref obj argument) value))))

    (cl-defmethod transient-format-description ((obj transient-cons-option))
      (let ((description (oref obj description)))
        (if (%non-nil? description)
            description
            (let ((description (prin1-to-string (oref obj argument) #t)))
              (if (string-prefix-p ":" description)
                  (%substring description 1)
                  description)))))

    (cl-defmethod transient-format-value ((obj transient-cons-option))
      (with-slots (value) obj
        (if (or (%non-nil? value)
                (not (transient-use-accessible-values)))
            (propertize (prin1-to-string value #t)
                        'face (transient-argument-face obj))
            "unset")))

    ;; GNU Emacs's `(add-to-list 'customize-package-emacs-version-alist
    ;; '(transient ...))' at `transient.el:5717' is **not carried**: this
    ;; tree's `add-to-list` takes the parameter object rather than a
    ;; symbol (there is no `symbol-value`), and
    ;; `customize-package-emacs-version-alist` is a plain variable of
    ;; `cus-edit.scm`. The data only feeds Customize's "version this
    ;; was introduced in" line, and editing another library's variable
    ;; from here is worse than the absence.

)
)
